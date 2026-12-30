import Foundation

/// Progress of a running analysis.
nonisolated struct StorageScanProgress: Sendable, Hashable {
    /// Index of the location being scanned, and how many there are.
    var step: Int
    var stepCount: Int
    var itemCount: Int
    var currentPath: String
    var startDate: Date
}

/// Options for a deep analysis, taken from the user's settings.
nonisolated struct StorageAnalysisOptions: Sendable {
    var recordDepth: Int
    var excludedFolders: [String]
    var scansAppContainers: Bool
    /// Mount points of external volumes to scan as well.
    var externalVolumes: [String]
    /// Smallest item kept for Largest Files.
    var largeItemThreshold: Int64 = 50_000_000
}

/// Runs a deep storage analysis: decides what to scan and what each location counts as, runs
/// `StorageScanner` over each root, and assembles a `StorageScanResult`.
///
/// Locations are measured once and attributed to exactly one category (nested locations are
/// subtracted from their parents), so categories never double count each other.
nonisolated struct StorageAnalyzer: Sendable {
    let options: StorageAnalysisOptions

    private let home = NSHomeDirectory()

    /// Folders that hold other apps' private data. macOS asks the user before another app reads
    /// them, so they're skipped unless the user opts in.
    private var appContainerFolders: [String] {
        ["Library/Containers", "Library/Group Containers", "Library/Daemon Containers"].map { home + "/" + $0 }
    }

    @concurrent
    func run(progress: @escaping @Sendable (StorageScanProgress) -> Void) async -> StorageScanResult? {
        let start = Date.now
        let roots = scanRoots()
        var configuration = ScanConfiguration()
        configuration.rules = rules()
        configuration.excluded = Set(options.excludedFolders + (options.scansAppContainers ? [] : appContainerFolders))
        configuration.recordDepth = options.recordDepth
        configuration.largeItemThreshold = options.largeItemThreshold
        configuration.supportParents = Dictionary(uniqueKeysWithValues: SupportKind.allCases.map { (home + "/Library/" + $0.libraryPath, $0) })
        // One scanner for all roots, so hard links between them are counted once.
        let scanner = StorageScanner(configuration: configuration)

        var merged = ScanOutput()
        for (index, root) in roots.enumerated() {
            guard !Task.isCancelled else { return nil }
            progress(StorageScanProgress(step: index + 1, stepCount: roots.count, itemCount: 0, currentPath: root.path, startDate: start))
            var output = scanner.scan(root: root.path) { count, path in
                progress(StorageScanProgress(step: index + 1, stepCount: roots.count, itemCount: count, currentPath: path, startDate: start))
            }
            guard !output.wasCancelled else { return nil }
            // The root of an external volume isn't covered by a rule, so record it here.
            if root.rule == nil {
                output.locations.append(MeasuredLocation(path: root.path, kind: .externalVolume, category: nil, summary: output.root, ownBytes: output.root.bytes))
            }
            merge(output, into: &merged)
        }

        merged.largeItems.sort { $0.bytes > $1.bytes }
        if merged.largeItems.count > configuration.maxLargeItems {
            merged.largeItems.removeSubrange(configuration.maxLargeItems...)
        }

        var categoryBytes: [StorageCategory: Int64] = [:]
        for location in merged.locations {
            guard let category = location.category else { continue }
            categoryBytes[category, default: 0] += location.ownBytes
        }

        return StorageScanResult(
            date: .now,
            duration: Date.now.timeIntervalSince(start),
            categoryBytes: categoryBytes,
            locations: merged.locations.sorted { $0.summary.bytes > $1.summary.bytes },
            applications: applications(from: merged),
            documentBreakdown: merged.documentBreakdown,
            mediaBreakdown: merged.mediaBreakdown,
            mediaLibraries: merged.mediaLibraries.sorted { $0.bytes > $1.bytes },
            largeItems: merged.largeItems,
            directories: merged.directories,
            sharedCloneBytes: merged.root.sharedCloneBytes,
            inaccessibleCount: merged.inaccessibleCount,
            skippedPaths: merged.skippedPaths,
            additionalRoots: options.externalVolumes
        )
    }

    // MARK: - Plan

    private struct Root {
        let path: String
        let rule: ScanRule?
    }

    /// Top-level locations to scan. They never contain each other.
    private func scanRoots() -> [Root] {
        let rules = rules()
        var paths = [
            home,
            "/Applications",
            "/Library",
            "/Users/Shared",
            "/opt/homebrew",
            "/usr/local",
            temporaryDirectory,
            "/private/var/log",
        ]
        paths.removeAll { options.excludedFolders.contains($0) }
        var roots = paths
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { Root(path: $0, rule: rules[$0]) }
        roots += options.externalVolumes.map { Root(path: $0, rule: nil) }
        return roots
    }

    /// The current user's temporary and cache folder (`/private/var/folders/…`).
    private var temporaryDirectory: String {
        URL(filePath: NSTemporaryDirectory()).resolvingSymlinksInPath().deletingLastPathComponent().path(percentEncoded: false)
            .trimmingSuffix("/")
    }

    /// What each measured folder is. Nested rules take their bytes out of the enclosing rule.
    private func rules() -> [String: ScanRule] {
        var rules: [String: ScanRule] = [:]
        func add(_ path: String, _ kind: StorageLocationKind, _ category: StorageCategory?) {
            rules[path] = ScanRule(kind: kind, category: category)
        }
        func addHome(_ relative: String, _ kind: StorageLocationKind, _ category: StorageCategory?) {
            add(home + "/" + relative, kind, category)
        }

        add(home, .homeOther, .otherIdentified)
        addHome("Documents", .documents, .documents)
        addHome("Desktop", .desktop, .documents)
        addHome("Downloads", .downloads, .documents)
        addHome("Library/Mobile Documents", .iCloudDrive, .documents)
        add("/Users/Shared", .sharedFolder, .documents)

        addHome("Pictures", .pictures, .media)
        addHome("Movies", .movies, .media)
        addHome("Music", .music, .media)

        add("/Applications", .applications, .applications)
        addHome("Applications", .userApplications, .applications)

        addHome("Library/Developer", .developerOther, .developer)
        addHome("Library/Developer/Xcode/DerivedData", .derivedData, .developer)
        addHome("Library/Developer/Xcode/Archives", .archives, .developer)
        for platform in ["iOS", "watchOS", "tvOS", "visionOS", "macOS"] {
            addHome("Library/Developer/Xcode/\(platform) DeviceSupport", .deviceSupport, .developer)
        }
        addHome("Library/Developer/CoreSimulator", .simulators, .developer)
        addHome("Library/Caches/com.apple.dt.Xcode", .xcodeCaches, .developer)
        for cache in ["Library/Caches/org.swift.swiftpm", "Library/org.swift.swiftpm", "Library/Caches/CocoaPods",
                      "Library/Caches/Homebrew", "Library/Caches/pip", "Library/Caches/Yarn", ".npm", ".gradle",
                      ".m2", ".cargo", ".rustup", ".cocoapods", ".pub-cache", ".bun", ".nvm", ".pyenv", "go/pkg"] {
            addHome(cache, .packageCaches, .developer)
        }
        add("/Library/Developer", .developerOther, .developer)
        add("/opt/homebrew", .commandLineTools, .developer)
        add("/usr/local", .commandLineTools, .developer)

        addHome("Library/Caches", .userCaches, .otherIdentified)
        addHome("Library/Logs", .userLogs, .otherIdentified)
        addHome(".Trash", .trash, .otherIdentified)

        add("/Library", .systemLibrary, .system)
        add("/Library/Caches", .systemCaches, .system)
        add("/Library/Logs", .systemLogs, .system)

        // Measured to explain System Data; they stay part of it.
        add(temporaryDirectory, .temporaryFiles, nil)
        add("/private/var/log", .systemLogs, nil)
        return rules
    }

    // MARK: - Assembly

    private func merge(_ output: ScanOutput, into merged: inout ScanOutput) {
        merged.root.add(output.root)
        merged.locations += output.locations
        merged.directories.merge(output.directories) { first, _ in first }
        merged.largeItems += output.largeItems
        merged.applicationBundles.merge(output.applicationBundles) { first, _ in first }
        for (kind, items) in output.support {
            merged.support[kind, default: [:]].merge(items, uniquingKeysWith: +)
        }
        merge(output.documentBreakdown, into: &merged.documentBreakdown)
        merge(output.mediaBreakdown, into: &merged.mediaBreakdown)
        merged.mediaLibraries += output.mediaLibraries
        merged.inaccessibleCount += output.inaccessibleCount
        merged.skippedPaths += output.skippedPaths
    }

    private func merge(_ breakdown: FileBreakdown, into merged: inout FileBreakdown) {
        for (key, stats) in breakdown.byType {
            merged.byType[key, default: FileStats()].bytes += stats.bytes
            merged.byType[key, default: FileStats()].count += stats.count
        }
        for (key, stats) in breakdown.bySize {
            merged.bySize[key, default: FileStats()].bytes += stats.bytes
            merged.bySize[key, default: FileStats()].count += stats.count
        }
        for (key, stats) in breakdown.byAge {
            merged.byAge[key, default: FileStats()].bytes += stats.bytes
            merged.byAge[key, default: FileStats()].count += stats.count
        }
    }

    /// Installed apps with bundle metadata and identifiable support data. Support data is
    /// matched by bundle identifier (and by app name for folders that use it); unmatched data
    /// is never attributed to an app.
    private func applications(from output: ScanOutput) -> [ApplicationStorage] {
        output.applicationBundles.map { path, summary in
            let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist") as? [String: Any]
            let identifier = info?["CFBundleIdentifier"] as? String
            let displayName = FileManager.default.displayName(atPath: path)
            let name = displayName.hasSuffix(".app") ? String(displayName.dropLast(4)) : displayName
            let version = (info?["CFBundleShortVersionString"] as? String) ?? (info?["CFBundleVersion"] as? String)

            var support: [ApplicationStorage.SupportItem] = []
            for kind in SupportKind.allCases {
                let items = output.support[kind] ?? [:]
                var candidates: [String] = []
                if let identifier {
                    switch kind {
                    case .preferences: candidates.append(identifier + ".plist")
                    case .savedState: candidates.append(identifier + ".savedState")
                    case .httpStorage: candidates += [identifier, identifier + ".binarycookies"]
                    default: candidates.append(identifier)
                    }
                }
                if kind == .applicationSupport || kind == .logs || kind == .caches {
                    candidates.append(name)
                }
                for candidate in Set(candidates) {
                    if let bytes = items[candidate], bytes > 0 {
                        support.append(.init(path: home + "/Library/" + kind.libraryPath + "/" + candidate, kind: kind, bytes: bytes))
                    }
                }
            }

            return ApplicationStorage(
                path: path,
                name: name,
                bundleIdentifier: identifier,
                version: version,
                bundle: summary,
                supportItems: support.sorted { $0.bytes > $1.bytes }
            )
        }
        .sorted { $0.bundle.bytes > $1.bundle.bytes }
    }
}

extension String {
    nonisolated func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) && count > suffix.count ? String(dropLast(suffix.count)) : self
    }
}
