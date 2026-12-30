import Darwin
import Foundation
import UniformTypeIdentifiers

/// Identifies a measured folder during a scan.
nonisolated struct ScanRule: Sendable, Hashable {
    let kind: StorageLocationKind
    /// `nil`: measured for explanation only; its bytes stay in unclassified System Data.
    let category: StorageCategory?
}

/// What a scan records besides the total size.
nonisolated struct ScanConfiguration: Sendable {
    /// Folders to measure, keyed by absolute path. Rules may be nested; each location's
    /// `ownBytes` excludes nested measured locations, so category totals never double count.
    var rules: [String: ScanRule] = [:]
    /// Folders that are never entered.
    var excluded: Set<String> = []
    /// Folder levels below the root whose sizes are recorded (0 = the root only).
    var recordDepth = 0
    /// Files and packages at least this large are reported as large items.
    var largeItemThreshold: Int64 = .max
    var maxLargeItems = 1000
    /// `~/Library` folders where apps keep support data, keyed by path.
    var supportParents: [String: SupportKind] = [:]
}

/// Everything one scanned root produced.
nonisolated struct ScanOutput: Sendable {
    var root = DirectorySummary()
    var locations: [MeasuredLocation] = []
    var directories: [String: DirectorySummary] = [:]
    var largeItems: [LargeItem] = []
    /// `.app` bundles in the Applications category, with their sizes.
    var applicationBundles: [String: DirectorySummary] = [:]
    /// Support data by location and item name (folder or file name).
    var support: [SupportKind: [String: Int64]] = [:]
    var documentBreakdown = FileBreakdown()
    var mediaBreakdown = FileBreakdown()
    var mediaLibraries: [LargeItem] = []
    var inaccessibleCount = 0
    var skippedPaths: [String] = []
    var wasCancelled = false
}

/// Walks a directory tree with `fts` and measures it.
///
/// - Sizes are allocated bytes (`st_blocks`), so sparse files and evicted iCloud files count
///   only what is actually on disk.
/// - Symbolic links are never followed (`FTS_PHYSICAL`) and other volumes are never entered
///   (`FTS_XDEV`), which also prevents counting firmlinked or mounted data twice.
/// - Hard-linked files are counted once per scan, by device and inode.
/// - APFS clones share blocks but report their full size each. For files of 1 MB or more the
///   unshared ("private") size is read, and the shared remainder is reported separately in
///   `sharedCloneBytes` rather than silently double counted.
/// - Packages (apps, libraries, bundle documents) are measured as a whole; their contents are
///   never reported as individual files.
/// - Unreadable folders mark their ancestors incomplete instead of failing the scan.
nonisolated final class StorageScanner {
    typealias Progress = @Sendable (_ itemCount: Int, _ currentPath: String) -> Void

    private struct Frame {
        let path: String
        let level: Int
        var summary = DirectorySummary()
        /// Bytes of nested measured locations (subtracted to get this location's own bytes).
        var nestedRuleBytes: Int64 = 0
        let rule: ScanRule?
        let category: StorageCategory?
        let locationKind: StorageLocationKind?
        /// Set on the outermost package frame.
        let packageGroup: FileTypeGroup?
        /// This frame is a package or inside one.
        let insidePackage: Bool
        /// The parent is a support data location.
        let supportKind: SupportKind?
        /// This folder is a support data location.
        let supportParentKind: SupportKind?
        let recordsSummary: Bool
    }

    private struct InodeKey: Hashable {
        let device: Int32
        let inode: UInt64
    }

    private struct TypeInfo {
        let group: FileTypeGroup
        let isPackage: Bool
    }

    private let configuration: ScanConfiguration
    private let now = Date.now
    private var seenInodes: Set<InodeKey> = []
    /// Keyed by extension, separately for directories and files (types resolve differently).
    private var typeCache: [String: TypeInfo] = [:]
    private var directoryTypeCache: [String: TypeInfo] = [:]
    private var output = ScanOutput()

    /// Files at least this large have their APFS private (unshared) size read.
    private static let privateSizeThreshold: Int64 = 1_000_000
    private static let libraryExtensions: Set<String> = [
        "photoslibrary", "photolibrary", "migratedphotolibrary", "aplibrary", "musiclibrary",
        "tvlibrary", "fcpbundle", "imovielibrary", "theater",
    ]

    init(configuration: ScanConfiguration = ScanConfiguration()) {
        self.configuration = configuration
    }

    /// Measures the tree at `root`. Hard links are tracked across calls on the same scanner.
    func scan(root: String, progress: Progress? = nil) -> ScanOutput {
        output = ScanOutput()
        var stack: [Frame] = []
        var itemCount = 0
        var lastProgress = ContinuousClock.now

        let options = FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV
        let handle: UnsafeMutablePointer<FTS>? = root.withCString { rootPointer in
            let mutableRoot = UnsafeMutablePointer(mutating: rootPointer)
            var paths: [UnsafeMutablePointer<CChar>?] = [mutableRoot, nil]
            return paths.withUnsafeMutableBufferPointer { fts_open($0.baseAddress, options, nil) }
        }
        guard let handle else {
            output.root.isIncomplete = true
            output.inaccessibleCount = 1
            return output
        }
        defer { fts_close(handle) }

        while let entry = fts_read(handle) {
            itemCount += 1
            if itemCount & 0x7FF == 0 {
                if Task.isCancelled {
                    output.wasCancelled = true
                    break
                }
                let now = ContinuousClock.now
                if let progress, now - lastProgress >= .milliseconds(250) {
                    lastProgress = now
                    progress(itemCount, stack.last?.path ?? root)
                }
            }

            let info = Int32(entry.pointee.fts_info)
            let level = Int(entry.pointee.fts_level)
            switch info {
            case FTS_D:
                let path = String(cString: entry.pointee.fts_path)
                if level > 0, configuration.excluded.contains(path) {
                    output.skippedPaths.append(path)
                    fts_set(handle, entry, FTS_SKIP)
                    continue
                }
                stack.append(makeFrame(path: path, level: level, parent: stack.last, stat: entry.pointee.fts_statp))

            case FTS_DP:
                guard let frame = stack.last, frame.level == level else { continue }
                stack.removeLast()
                finish(frame, into: &stack)

            case FTS_DNR:
                // An unreadable folder: reported instead of its contents (no FTS_DP follows).
                output.inaccessibleCount += 1
                if var frame = stack.last, frame.level == level {
                    stack.removeLast()
                    frame.summary.isIncomplete = true
                    finish(frame, into: &stack)
                } else if !stack.isEmpty {
                    stack[stack.count - 1].summary.isIncomplete = true
                }

            case FTS_ERR, FTS_NS:
                if stack.isEmpty {
                    output.root.isIncomplete = true
                } else {
                    stack[stack.count - 1].summary.isIncomplete = true
                }

            case FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT:
                addFile(entry, isRegular: info == FTS_F, stack: &stack)

            default:
                // FTS_DC (cycle), FTS_DOT, FTS_NSOK: nothing to measure.
                break
            }
        }

        // A cancelled scan leaves frames open; fold them up so partial totals stay consistent.
        while let frame = stack.popLast() {
            var frame = frame
            frame.summary.isIncomplete = frame.summary.isIncomplete || output.wasCancelled
            finish(frame, into: &stack)
        }
        if output.largeItems.count > configuration.maxLargeItems {
            trimLargeItems()
        }
        return output
    }

    // MARK: - Frames

    private func makeFrame(path: String, level: Int, parent: Frame?, stat: UnsafeMutablePointer<stat>?) -> Frame {
        let rule = configuration.rules[path]
        let parentInsidePackage = parent?.insidePackage ?? false
        var packageGroup: FileTypeGroup?
        if !parentInsidePackage, level > 0, let ext = Self.pathExtension(path), let type = typeInfo(for: ext, isDirectory: true), type.isPackage {
            packageGroup = type.group
        }
        var frame = Frame(
            path: path,
            level: level,
            rule: rule,
            category: rule.map(\.category) ?? parent?.category,
            locationKind: rule?.kind ?? parent?.locationKind,
            packageGroup: packageGroup,
            insidePackage: parentInsidePackage || packageGroup != nil,
            supportKind: parent?.supportParentKind,
            supportParentKind: configuration.supportParents[path],
            recordsSummary: !parentInsidePackage && level <= configuration.recordDepth
        )
        if let stat {
            frame.summary.modified = Self.date(stat.pointee.st_mtimespec)
        }
        return frame
    }

    private func finish(_ frame: Frame, into stack: inout [Frame]) {
        let summary = frame.summary

        if let rule = frame.rule {
            output.locations.append(MeasuredLocation(
                path: frame.path,
                kind: rule.kind,
                category: rule.category,
                summary: summary,
                ownBytes: max(summary.bytes - frame.nestedRuleBytes, 0)
            ))
        }
        if frame.recordsSummary {
            output.directories[frame.path] = summary
        }
        if let group = frame.packageGroup {
            let item = LargeItem(
                path: frame.path,
                bytes: summary.bytes,
                modified: summary.modified,
                typeGroup: group,
                isPackage: true,
                category: frame.category,
                locationKind: frame.locationKind
            )
            if summary.bytes >= configuration.largeItemThreshold {
                output.largeItems.append(item)
            }
            addToBreakdown(category: frame.category, group: group, bytes: summary.bytes, modified: summary.modified)
            if group == .libraries, frame.category == .media || frame.category == .documents {
                output.mediaLibraries.append(item)
            }
            if group == .applications, frame.category == .applications {
                output.applicationBundles[frame.path] = summary
            }
        }
        if let kind = frame.supportKind {
            output.support[kind, default: [:]][(frame.path as NSString).lastPathComponent, default: 0] += summary.bytes
        }

        if stack.isEmpty {
            output.root = summary
        } else {
            let index = stack.count - 1
            stack[index].summary.add(summary)
            stack[index].summary.folderCount += 1
            stack[index].nestedRuleBytes += frame.rule != nil ? summary.bytes : frame.nestedRuleBytes
        }
    }

    // MARK: - Files

    private func addFile(_ entry: UnsafeMutablePointer<FTSENT>, isRegular: Bool, stack: inout [Frame]) {
        guard let stat = entry.pointee.fts_statp?.pointee else {
            if !stack.isEmpty { stack[stack.count - 1].summary.isIncomplete = true }
            return
        }

        var allocated = Int64(stat.st_blocks) * 512
        if stat.st_nlink > 1, !seenInodes.insert(InodeKey(device: stat.st_dev, inode: stat.st_ino)).inserted {
            // Another hard link to an already counted file.
            allocated = 0
        }

        var shared: Int64 = 0
        var path: String?
        if isRegular, allocated >= Self.privateSizeThreshold {
            let filePath = String(cString: entry.pointee.fts_path)
            path = filePath
            if let privateSize = Self.privateSize(of: filePath) {
                shared = max(allocated - privateSize, 0)
            }
        }

        guard !stack.isEmpty else {
            // The root itself is a file or link.
            output.root.bytes += allocated
            output.root.fileCount += 1
            output.root.sharedCloneBytes += shared
            return
        }

        let index = stack.count - 1
        stack[index].summary.bytes += allocated
        stack[index].summary.fileCount += 1
        stack[index].summary.sharedCloneBytes += shared

        let frame = stack[index]
        if let kind = frame.supportParentKind {
            let name = path.map { ($0 as NSString).lastPathComponent } ?? Self.name(of: entry)
            output.support[kind, default: [:]][name, default: 0] += allocated
        }
        guard !frame.insidePackage else { return }

        let modified = Self.date(stat.st_mtimespec)
        if frame.category == .documents || frame.category == .media {
            let group = Self.pathExtension(fromEntry: entry).flatMap { typeInfo(for: $0)?.group } ?? .other
            addToBreakdown(category: frame.category, group: group, bytes: allocated, modified: modified)
        }
        if allocated >= configuration.largeItemThreshold {
            let filePath = path ?? String(cString: entry.pointee.fts_path)
            let group = Self.pathExtension(filePath).flatMap { typeInfo(for: $0)?.group } ?? .other
            output.largeItems.append(LargeItem(
                path: filePath,
                bytes: allocated,
                modified: modified,
                typeGroup: group,
                isPackage: false,
                category: frame.category,
                locationKind: frame.locationKind
            ))
            if output.largeItems.count > configuration.maxLargeItems * 4 {
                trimLargeItems()
            }
        }
    }

    private func addToBreakdown(category: StorageCategory?, group: FileTypeGroup, bytes: Int64, modified: Date?) {
        switch category {
        case .documents:
            add(to: &output.documentBreakdown, group: group, bytes: bytes, modified: modified)
        case .media:
            add(to: &output.mediaBreakdown, group: group, bytes: bytes, modified: modified)
        default:
            break
        }
    }

    private func add(to breakdown: inout FileBreakdown, group: FileTypeGroup, bytes: Int64, modified: Date?) {
        breakdown.byType[group, default: FileStats()].add(bytes)
        breakdown.bySize[FileSizeBucket(bytes: bytes), default: FileStats()].add(bytes)
        if let modified {
            breakdown.byAge[FileAgeBucket(modified: modified, now: now), default: FileStats()].add(bytes)
        }
    }

    private func trimLargeItems() {
        output.largeItems.sort { $0.bytes > $1.bytes }
        output.largeItems.removeSubrange(min(configuration.maxLargeItems, output.largeItems.count)...)
    }

    // MARK: - Types

    /// The type of an extension. Directories must be resolved as directory types: bundle types
    /// such as `.app` don't conform to `public.data`, the default for `UTType(filenameExtension:)`.
    private func typeInfo(for fileExtension: String, isDirectory: Bool = false) -> TypeInfo? {
        if let cached = isDirectory ? directoryTypeCache[fileExtension] : typeCache[fileExtension] { return cached }
        let info: TypeInfo
        if Self.libraryExtensions.contains(fileExtension) {
            info = TypeInfo(group: .libraries, isPackage: true)
        } else if let type = UTType(filenameExtension: fileExtension, conformingTo: isDirectory ? .directory : .data), !type.isDynamic {
            info = TypeInfo(group: Self.group(for: type), isPackage: isDirectory && type.conforms(to: .package))
        } else {
            info = TypeInfo(group: .other, isPackage: false)
        }
        if isDirectory {
            directoryTypeCache[fileExtension] = info
        } else {
            typeCache[fileExtension] = info
        }
        return info
    }

    private static func group(for type: UTType) -> FileTypeGroup {
        if type.conforms(to: .applicationBundle) { return .applications }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .images }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .videos }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .archive) || type.conforms(to: .diskImage) { return .archives }
        if type.conforms(to: .text) || type.conforms(to: .presentation) || type.conforms(to: .spreadsheet)
            || type.conforms(to: .compositeContent) || type.conforms(to: .rtfd) {
            return .documents
        }
        return .other
    }

    /// The type group for a file extension, for display (e.g. in Largest Files).
    static func typeGroup(forExtension fileExtension: String, isDirectory: Bool = false) -> FileTypeGroup {
        if libraryExtensions.contains(fileExtension) { return .libraries }
        guard let type = UTType(filenameExtension: fileExtension, conformingTo: isDirectory ? .directory : .data) else { return .other }
        return group(for: type)
    }

    // MARK: - Helpers

    /// Unshared bytes of a file on APFS (`ATTR_CMNEXT_PRIVATESIZE`); `nil` where unsupported.
    static func privateSize(of path: String) -> Int64? {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        // Read the packed result inside the same buffer: u_int32_t length, then off_t private size.
        return withUnsafeTemporaryAllocation(byteCount: 32, alignment: 8) { raw -> Int64? in
            guard getattrlist(path, &list, raw.baseAddress, raw.count, UInt32(FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED)) == 0 else { return nil }
            let length = raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
            guard length >= 12 else { return nil }
            return raw.loadUnaligned(fromByteOffset: 4, as: Int64.self)
        }
    }

    private static func date(_ time: timespec) -> Date {
        Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9)
    }

    /// Lowercased extension of the last path component, if it has a short one.
    static func pathExtension(_ path: String) -> String? {
        let ext = (path as NSString).pathExtension
        guard !ext.isEmpty, ext.utf8.count <= 24 else { return nil }
        return ext.lowercased()
    }

    /// The extension of an fts entry's name, read without building the full path string.
    private static func pathExtension(fromEntry entry: UnsafeMutablePointer<FTSENT>) -> String? {
        guard let path = entry.pointee.fts_path else { return nil }
        let length = Int(entry.pointee.fts_pathlen)
        var index = length - 1
        let dot = UInt8(ascii: "."), slash = UInt8(ascii: "/")
        return path.withMemoryRebound(to: UInt8.self, capacity: length) { bytes in
            while index > 0, length - index <= 25 {
                let byte = bytes[index]
                if byte == slash { return nil }
                if byte == dot {
                    guard index < length - 1, bytes[index - 1] != slash else { return nil }
                    let buffer = UnsafeBufferPointer(start: bytes + index + 1, count: length - index - 1)
                    return String(decoding: buffer, as: UTF8.self).lowercased()
                }
                index -= 1
            }
            return nil
        }
    }

    private static func name(of entry: UnsafeMutablePointer<FTSENT>) -> String {
        guard let path = entry.pointee.fts_path else { return "" }
        return (String(cString: path) as NSString).lastPathComponent
    }

    // MARK: - Single items

    /// Measures one folder or package (used by the Explorer).
    static func measure(_ path: String) -> DirectorySummary {
        StorageScanner().scan(root: path).root
    }
}
