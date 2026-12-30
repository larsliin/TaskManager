import Foundation

// MARK: - Devices, containers and volumes

/// The role macOS assigns to an APFS volume (from `diskutil apfs list`).
nonisolated enum APFSVolumeRole: String, Sendable, Hashable, Codable {
    case system
    case data
    case preboot
    case recovery
    case vm
    case update
    case hardware
    case xart
    /// A user-created volume without a system role.
    case none
    case other

    init(diskutilRoles roles: [String]) {
        guard let first = roles.first else {
            self = .none
            return
        }
        switch first.lowercased() {
        case "system": self = .system
        case "data": self = .data
        case "preboot": self = .preboot
        case "recovery": self = .recovery
        case "vm": self = .vm
        case "update": self = .update
        case "hardware": self = .hardware
        case "xart": self = .xart
        default: self = .other
        }
    }

    /// Volumes that hold the operating system or support booting it, rather than user data.
    var isSystemRelated: Bool {
        switch self {
        case .system, .preboot, .recovery, .vm, .update, .hardware, .xart: true
        case .data, .none, .other: false
        }
    }

    var localizedName: String {
        switch self {
        case .system: String(localized: "System", comment: "APFS volume role")
        case .data: String(localized: "Data", comment: "APFS volume role")
        case .preboot: String(localized: "Preboot", comment: "APFS volume role")
        case .recovery: String(localized: "Recovery", comment: "APFS volume role")
        case .vm: String(localized: "Virtual Memory", comment: "APFS volume role")
        case .update: String(localized: "Update", comment: "APFS volume role")
        case .hardware: String(localized: "Hardware", comment: "APFS volume role")
        case .xart: String(localized: "Secure Storage (xART)", comment: "APFS volume role")
        case .none: String(localized: "None", comment: "APFS volume role: user volume without a role")
        case .other: String(localized: "Other", comment: "APFS volume role")
        }
    }

    /// What the role is for, for help text.
    var explanation: String {
        switch self {
        case .system: String(localized: "The sealed, read-only macOS system.", comment: "APFS role explanation")
        case .data: String(localized: "Your apps, documents, settings and other writable data.", comment: "APFS role explanation")
        case .preboot: String(localized: "Files needed to start up, such as boot policies and cryptographic material.", comment: "APFS role explanation")
        case .recovery: String(localized: "macOS Recovery.", comment: "APFS role explanation")
        case .vm: String(localized: "Swap files and the sleep image used by virtual memory.", comment: "APFS role explanation")
        case .update: String(localized: "Staging area for software updates.", comment: "APFS role explanation")
        case .hardware: String(localized: "Hardware-specific firmware data.", comment: "APFS role explanation")
        case .xart: String(localized: "Secure Enclave data.", comment: "APFS role explanation")
        case .none, .other: String(localized: "A volume without a system role.", comment: "APFS role explanation")
        }
    }
}

/// One APFS volume. Volumes in a container share its free space, so their sizes are space in
/// use, never separate allocations.
nonisolated struct APFSVolumeInfo: Sendable, Identifiable, Hashable {
    let deviceIdentifier: String
    let name: String
    let role: APFSVolumeRole
    /// Bytes this volume occupies in its container (including its snapshots).
    let capacityInUse: Int64
    let quota: Int64
    let reserve: Int64
    let isEncrypted: Bool
    let isLocked: Bool
    var mountPoint: String?

    var id: String { deviceIdentifier }
}

/// An APFS container: one pool of space shared by its volumes.
nonisolated struct APFSContainerInfo: Sendable, Identifiable, Hashable {
    let reference: String
    let capacity: Int64
    let free: Int64
    let physicalStores: [String]
    let volumes: [APFSVolumeInfo]

    var id: String { reference }
    var used: Int64 { max(capacity - free, 0) }
    /// Space the container uses beyond what its volumes report (metadata, allocation overhead).
    var overhead: Int64 { max(used - volumes.reduce(0) { $0 + $1.capacityInUse }, 0) }

    /// The container holding the running system.
    var isStartupContainer: Bool {
        volumes.contains { $0.mountPoint == "/" || $0.mountPoint == "/System/Volumes/Data" }
    }

    func volumes(with role: APFSVolumeRole) -> [APFSVolumeInfo] {
        volumes.filter { $0.role == role }
    }
}

/// A whole disk: a physical device, or a disk image presented as one.
nonisolated struct PhysicalDiskInfo: Sendable, Identifiable, Hashable {
    let deviceIdentifier: String
    var mediaName: String?
    var busProtocol: String?
    var isInternal: Bool
    var isRemovable: Bool
    var isSolidState: Bool?
    var size: Int64
    /// Partition scheme, e.g. "GUID_partition_scheme".
    var content: String?
    /// "Verified", "Failing" or "Not Supported", when macOS reports it.
    var smartStatus: String?
    /// NVMe "Percentage Used" as reported by the drive itself, when available.
    var reportedWearPercent: Int?
    var isDiskImage: Bool
    /// APFS containers stored on this disk.
    var containerReferences: [String] = []

    var id: String { deviceIdentifier }

    var displayName: String { mediaName ?? deviceIdentifier }

    var connectionDescription: String {
        let location = isInternal
            ? String(localized: "Internal", comment: "Disk location")
            : String(localized: "External", comment: "Disk location")
        guard let busProtocol, !busProtocol.isEmpty else { return location }
        return String(localized: "\(location), \(busProtocol)", comment: "Disk connection, e.g. 'External, USB'")
    }
}

/// A mounted file system, as the user sees it.
nonisolated struct MountedVolumeInfo: Sendable, Identifiable, Hashable {
    let mountPoint: String
    let name: String
    /// BSD device, e.g. "disk3s5" (snapshot suffixes removed).
    let deviceIdentifier: String?
    /// Localized description, e.g. "APFS" or "ExFAT".
    let fileSystem: String
    let total: Int64
    let available: Int64
    /// Available including purgeable space macOS can free on demand.
    let availableForImportantUsage: Int64?
    let isInternal: Bool?
    let isRemovable: Bool
    let isEjectable: Bool
    let isLocal: Bool
    let isReadOnly: Bool
    let isBrowsable: Bool
    let uuid: String?

    var id: String { mountPoint }
    var used: Int64 { max(total - available, 0) }
    var url: URL { URL(filePath: mountPoint, directoryHint: .isDirectory) }

    /// Space marked purgeable (e.g. cached iCloud files) that macOS frees when needed.
    var purgeable: Int64? {
        availableForImportantUsage.map { max($0 - available, 0) }
    }

    /// External, user-visible volumes (not system mounts).
    var isExternal: Bool {
        isInternal == false || isRemovable || isEjectable || !isLocal
    }
}

/// The result of inspecting disks, containers and mounts.
nonisolated struct StorageDevicesSnapshot: Sendable {
    var date: Date
    var physicalDisks: [PhysicalDiskInfo]
    var containers: [APFSContainerInfo]
    var volumes: [MountedVolumeInfo]
    /// Number of local (Time Machine and system) snapshots on the startup volume, if readable.
    var localSnapshotCount: Int?
    var swap: SwapUsage?

    static let empty = StorageDevicesSnapshot(date: .distantPast, physicalDisks: [], containers: [], volumes: [])

    var startupContainer: APFSContainerInfo? { containers.first(where: \.isStartupContainer) }
    var startupVolume: MountedVolumeInfo? { volumes.first { $0.mountPoint == "/" } }
    /// Physical storage devices (disk images excluded).
    var deviceCount: Int { physicalDisks.filter { !$0.isDiskImage }.count }
    /// Volumes the user would recognize (browsable ones, plus the startup volume).
    var userVisibleVolumes: [MountedVolumeInfo] { volumes.filter { $0.isBrowsable || $0.mountPoint == "/" } }
}

/// Swap file usage (`vm.swapusage`).
nonisolated struct SwapUsage: Sendable, Hashable {
    var total: Int64
    var used: Int64
}

/// Live capacity of the startup volume, cheap enough to read often.
nonisolated struct CapacityReading: Sendable, Hashable {
    var date: Date
    var total: Int64
    var available: Int64
    var availableForImportantUsage: Int64?

    var used: Int64 { max(total - available, 0) }
    var purgeable: Int64 { availableForImportantUsage.map { max($0 - available, 0) } ?? 0 }
    var availableFraction: Double { total > 0 ? Double(available) / Double(total) : 0 }
}

// MARK: - Categories

/// Segments of the storage breakdown, in display order.
nonisolated enum StorageCategory: String, Sendable, Hashable, Codable, CaseIterable, Identifiable, CodingKeyRepresentable {
    case system
    case applications
    case documents
    case media
    case developer
    case otherIdentified
    case unclassified
    case available

    var id: Self { self }

    /// Categories measured by scanning (as opposed to APFS volume figures or free space).
    static let scanned: [StorageCategory] = [.applications, .documents, .media, .developer, .otherIdentified]

    var localizedName: String {
        switch self {
        case .system: String(localized: "macOS & System", comment: "Storage category")
        case .applications: String(localized: "Applications", comment: "Storage category")
        case .documents: String(localized: "Documents", comment: "Storage category")
        case .media: String(localized: "Photos & Media", comment: "Storage category")
        case .developer: String(localized: "Developer", comment: "Storage category")
        case .otherIdentified: String(localized: "Other User Data", comment: "Storage category: identified data that fits no other category")
        case .unclassified: String(localized: "System Data", comment: "Storage category: data that couldn't be classified")
        case .available: String(localized: "Available", comment: "Storage category: free space")
        }
    }

    var systemImage: String {
        switch self {
        case .system: "apple.logo"
        case .applications: "app.badge"
        case .documents: "doc"
        case .media: "photo.on.rectangle"
        case .developer: "hammer"
        case .otherIdentified: "folder"
        case .unclassified: "questionmark.folder"
        case .available: "circle.dashed"
        }
    }

    var summary: String {
        switch self {
        case .system:
            String(localized: "The macOS system volume, startup and recovery volumes, virtual memory, and shared system support files in /Library.", comment: "Storage category summary")
        case .applications:
            String(localized: "App bundles in /Applications and ~/Applications. App support data is listed separately.", comment: "Storage category summary")
        case .documents:
            String(localized: "Files in Documents, Desktop, Downloads, iCloud Drive and the Shared folder.", comment: "Storage category summary")
        case .media:
            String(localized: "Pictures, Movies and Music, including photo and media libraries.", comment: "Storage category summary")
        case .developer:
            String(localized: "Xcode data, simulators, device support files and package manager caches.", comment: "Storage category summary")
        case .otherIdentified:
            String(localized: "Everything else Taskmanager found in your home folder, such as app support files, caches and logs.", comment: "Storage category summary")
        case .unclassified:
            String(localized: "Used space that couldn’t be attributed to a category: protected or other users’ files, system files outside your home folder, local snapshots and data changed since the last analysis.", comment: "Storage category summary")
        case .available:
            String(localized: "Free space in the startup disk’s container.", comment: "Storage category summary")
        }
    }
}

// MARK: - Scan results

/// Size of a directory tree, as measured by the scanner.
nonisolated struct DirectorySummary: Sendable, Hashable, Codable {
    /// Allocated bytes. Hard-linked files are counted once; APFS clones are counted per file
    /// (see `sharedCloneBytes`).
    var bytes: Int64 = 0
    var fileCount: Int = 0
    var folderCount: Int = 0
    /// Bytes in files whose blocks are shared with APFS clones (stored once on disk, but counted
    /// in `bytes` for every clone).
    var sharedCloneBytes: Int64 = 0
    /// Some contents couldn't be read, so the figures are a lower bound.
    var isIncomplete = false
    var modified: Date?

    mutating func add(_ other: DirectorySummary) {
        bytes += other.bytes
        fileCount += other.fileCount
        folderCount += other.folderCount
        sharedCloneBytes += other.sharedCloneBytes
        isIncomplete = isIncomplete || other.isIncomplete
    }
}

/// What a measured location is, for labels and Cleanup relevance.
nonisolated enum StorageLocationKind: String, Sendable, Hashable, Codable {
    case homeOther
    case documents
    case desktop
    case downloads
    case iCloudDrive
    case sharedFolder
    case pictures
    case movies
    case music
    case applications
    case userApplications
    case derivedData
    case archives
    case deviceSupport
    case simulators
    case xcodeCaches
    case developerOther
    case packageCaches
    case commandLineTools
    case userCaches
    case userLogs
    case trash
    case systemLibrary
    case systemCaches
    case systemLogs
    case temporaryFiles
    case externalVolume

    var localizedName: String {
        switch self {
        case .homeOther: String(localized: "Other Files in Home Folder", comment: "Storage location")
        case .documents: String(localized: "Documents", comment: "Storage location")
        case .desktop: String(localized: "Desktop", comment: "Storage location")
        case .downloads: String(localized: "Downloads", comment: "Storage location")
        case .iCloudDrive: String(localized: "iCloud Drive (Downloaded Files)", comment: "Storage location")
        case .sharedFolder: String(localized: "Shared Folder", comment: "Storage location")
        case .pictures: String(localized: "Pictures", comment: "Storage location")
        case .movies: String(localized: "Movies", comment: "Storage location")
        case .music: String(localized: "Music", comment: "Storage location")
        case .applications: String(localized: "Applications", comment: "Storage location")
        case .userApplications: String(localized: "Applications in Home Folder", comment: "Storage location")
        case .derivedData: String(localized: "Xcode Derived Data", comment: "Storage location")
        case .archives: String(localized: "Xcode Archives", comment: "Storage location")
        case .deviceSupport: String(localized: "Device Support Files", comment: "Storage location")
        case .simulators: String(localized: "Simulators", comment: "Storage location")
        case .xcodeCaches: String(localized: "Xcode Caches", comment: "Storage location")
        case .developerOther: String(localized: "Other Developer Data", comment: "Storage location")
        case .packageCaches: String(localized: "Package Manager Caches", comment: "Storage location")
        case .commandLineTools: String(localized: "Command-Line Tools", comment: "Storage location")
        case .userCaches: String(localized: "App Caches", comment: "Storage location")
        case .userLogs: String(localized: "App Logs", comment: "Storage location")
        case .trash: String(localized: "Trash", comment: "Storage location")
        case .systemLibrary: String(localized: "System Support Files", comment: "Storage location: /Library")
        case .systemCaches: String(localized: "System Caches", comment: "Storage location")
        case .systemLogs: String(localized: "System Logs", comment: "Storage location")
        case .temporaryFiles: String(localized: "Temporary Files", comment: "Storage location")
        case .externalVolume: String(localized: "External Volume", comment: "Storage location")
        }
    }

    /// Data that may be removable; the Cleanup feature is the place to act on it.
    var isPotentiallyRemovable: Bool {
        switch self {
        case .derivedData, .deviceSupport, .xcodeCaches, .packageCaches, .userCaches, .userLogs, .trash, .systemCaches, .systemLogs, .temporaryFiles:
            true
        default:
            false
        }
    }
}

/// A measured location (folder), with its category.
nonisolated struct MeasuredLocation: Sendable, Hashable, Codable, Identifiable {
    let path: String
    let kind: StorageLocationKind
    /// The category its size counts toward, or `nil` when it is part of unclassified System Data.
    let category: StorageCategory?
    /// Size of the whole folder.
    var summary: DirectorySummary
    /// Size excluding nested measured locations (what this location adds to its category).
    var ownBytes: Int64

    var id: String { path }
    var url: URL { URL(filePath: path, directoryHint: .isDirectory) }
}

/// File type groups for the Documents and Photos & Media breakdowns.
nonisolated enum FileTypeGroup: String, Sendable, Hashable, Codable, CaseIterable, Identifiable, CodingKeyRepresentable {
    case pdf
    case images
    case videos
    case audio
    case archives
    case documents
    case libraries
    case applications
    case other

    var id: Self { self }

    var localizedName: String {
        switch self {
        case .pdf: String(localized: "PDF", comment: "File type group")
        case .images: String(localized: "Images", comment: "File type group")
        case .videos: String(localized: "Videos", comment: "File type group")
        case .audio: String(localized: "Audio", comment: "File type group")
        case .archives: String(localized: "Archives & Disk Images", comment: "File type group")
        case .documents: String(localized: "Documents", comment: "File type group")
        case .libraries: String(localized: "Media Libraries", comment: "File type group")
        case .applications: String(localized: "Applications", comment: "File type group")
        case .other: String(localized: "Other Files", comment: "File type group")
        }
    }

    var systemImage: String {
        switch self {
        case .pdf: "doc.richtext"
        case .images: "photo"
        case .videos: "film"
        case .audio: "music.note"
        case .archives: "archivebox"
        case .documents: "doc.text"
        case .libraries: "books.vertical"
        case .applications: "app"
        case .other: "doc"
        }
    }
}

/// File size ranges for the Documents breakdown.
nonisolated enum FileSizeBucket: String, Sendable, Hashable, Codable, CaseIterable, Identifiable, CodingKeyRepresentable {
    case small
    case medium
    case large
    case huge

    var id: Self { self }

    init(bytes: Int64) {
        switch bytes {
        case ..<1_000_000: self = .small
        case ..<100_000_000: self = .medium
        case ..<1_000_000_000: self = .large
        default: self = .huge
        }
    }

    var localizedName: String {
        switch self {
        case .small: String(localized: "Under 1 MB", comment: "File size range")
        case .medium: String(localized: "1 MB to 100 MB", comment: "File size range")
        case .large: String(localized: "100 MB to 1 GB", comment: "File size range")
        case .huge: String(localized: "Over 1 GB", comment: "File size range")
        }
    }
}

/// Last-modified ranges for the Documents breakdown.
nonisolated enum FileAgeBucket: String, Sendable, Hashable, Codable, CaseIterable, Identifiable, CodingKeyRepresentable {
    case lastMonth
    case lastYear
    case older

    var id: Self { self }

    init(modified: Date, now: Date) {
        let age = now.timeIntervalSince(modified)
        switch age {
        case ..<(30 * 86_400): self = .lastMonth
        case ..<(365 * 86_400): self = .lastYear
        default: self = .older
        }
    }

    var localizedName: String {
        switch self {
        case .lastMonth: String(localized: "Modified in the Last 30 Days", comment: "File age range")
        case .lastYear: String(localized: "Modified in the Last Year", comment: "File age range")
        case .older: String(localized: "Not Modified for Over a Year", comment: "File age range")
        }
    }
}

/// Count and size of a group of files.
nonisolated struct FileStats: Sendable, Hashable, Codable {
    var bytes: Int64 = 0
    var count: Int = 0

    mutating func add(_ bytes: Int64) {
        self.bytes += bytes
        count += 1
    }
}

/// How the files of a category divide up by type, size and age.
nonisolated struct FileBreakdown: Sendable, Hashable, Codable {
    var byType: [FileTypeGroup: FileStats] = [:]
    var bySize: [FileSizeBucket: FileStats] = [:]
    var byAge: [FileAgeBucket: FileStats] = [:]

    var isEmpty: Bool { byType.isEmpty }
}

/// A large file or package (library, app), for the Largest Files list.
nonisolated struct LargeItem: Sendable, Hashable, Codable, Identifiable {
    let path: String
    let bytes: Int64
    let modified: Date?
    let typeGroup: FileTypeGroup
    /// The item is a package (app, library, bundle document) measured as a whole.
    let isPackage: Bool
    /// The category of the location it was found in.
    let category: StorageCategory?
    /// Location kind of the measured folder containing it, if any.
    let locationKind: StorageLocationKind?

    var id: String { path }
    var url: URL { URL(filePath: path) }
    var name: String { (path as NSString).lastPathComponent }
    var parentPath: String { (path as NSString).deletingLastPathComponent }
    var fileExtension: String { (path as NSString).pathExtension.lowercased() }
}

/// An installed application and its storage footprint.
nonisolated struct ApplicationStorage: Sendable, Hashable, Codable, Identifiable {
    let path: String
    var name: String
    var bundleIdentifier: String?
    var version: String?
    /// Size of the app bundle alone.
    var bundle: DirectorySummary
    /// Identifiable support data elsewhere (Application Support, Caches, …), by location.
    var supportItems: [SupportItem] = []

    var id: String { path }
    var url: URL { URL(filePath: path, directoryHint: .isDirectory) }
    var supportBytes: Int64 { supportItems.reduce(0) { $0 + $1.bytes } }
    var location: String { (path as NSString).deletingLastPathComponent }

    var bundleSortKey: Int64 { bundle.bytes }
    var supportSortKey: Int64 { supportBytes }
    var nameSortKey: String { name }
    var versionSortKey: String { version ?? "" }
    var locationSortKey: String { location }

    nonisolated struct SupportItem: Sendable, Hashable, Codable, Identifiable {
        let path: String
        let kind: SupportKind
        let bytes: Int64

        var id: String { path }
    }
}

/// Places where apps keep data outside their bundle.
nonisolated enum SupportKind: String, Sendable, Hashable, Codable, CaseIterable {
    case applicationSupport
    case caches
    case containers
    case httpStorage
    case logs
    case preferences
    case savedState
    case webKit

    /// Path below `~/Library`.
    var libraryPath: String {
        switch self {
        case .applicationSupport: "Application Support"
        case .caches: "Caches"
        case .containers: "Containers"
        case .httpStorage: "HTTPStorages"
        case .logs: "Logs"
        case .preferences: "Preferences"
        case .savedState: "Saved Application State"
        case .webKit: "WebKit"
        }
    }

    var localizedName: String {
        switch self {
        case .applicationSupport: String(localized: "Application Support", comment: "App support data location")
        case .caches: String(localized: "Caches", comment: "App support data location")
        case .containers: String(localized: "Container", comment: "App support data location")
        case .httpStorage: String(localized: "Web Storage", comment: "App support data location")
        case .logs: String(localized: "Logs", comment: "App support data location")
        case .preferences: String(localized: "Preferences", comment: "App support data location")
        case .savedState: String(localized: "Saved State", comment: "App support data location")
        case .webKit: String(localized: "WebKit Data", comment: "App support data location")
        }
    }
}

/// The result of a deep storage analysis. Persisted, so categories are available after relaunch.
nonisolated struct StorageScanResult: Sendable, Codable {
    var date: Date
    var duration: TimeInterval
    /// Bytes per scanned category (`StorageCategory.scanned`, plus `.system` for /Library).
    var categoryBytes: [StorageCategory: Int64]
    var locations: [MeasuredLocation]
    var applications: [ApplicationStorage]
    var documentBreakdown: FileBreakdown
    var mediaBreakdown: FileBreakdown
    /// Media library packages (Photos, Music, Final Cut, …).
    var mediaLibraries: [LargeItem]
    /// Largest files and packages, largest first.
    var largeItems: [LargeItem]
    /// Directory sizes to the configured scan depth, keyed by path.
    var directories: [String: DirectorySummary]
    var sharedCloneBytes: Int64
    /// Folders that couldn't be read.
    var inaccessibleCount: Int
    /// Paths skipped by the user's exclusions or because they are protected app containers.
    var skippedPaths: [String]
    /// Roots scanned on other volumes (external volumes, when enabled).
    var additionalRoots: [String]

    func bytes(for category: StorageCategory) -> Int64 {
        categoryBytes[category] ?? 0
    }

    func locations(in category: StorageCategory) -> [MeasuredLocation] {
        locations.filter { $0.category == category }
    }

    func location(_ kind: StorageLocationKind) -> [MeasuredLocation] {
        locations.filter { $0.kind == kind }
    }

    /// Whether any measured location of a category is incomplete.
    func isIncomplete(_ category: StorageCategory) -> Bool {
        locations.contains { $0.category == category && $0.summary.isIncomplete }
    }
}

/// One segment of the startup disk breakdown.
nonisolated struct StorageSegment: Sendable, Hashable, Identifiable {
    let category: StorageCategory
    let bytes: Int64
    /// Measured by the last analysis rather than live (may be out of date).
    let isFromAnalysis: Bool

    var id: StorageCategory { category }
}

// MARK: - Explorer

/// One item in the Storage Explorer.
nonisolated struct ExplorerItem: Sendable, Hashable, Identifiable {
    enum Kind: Sendable, Hashable {
        case folder
        case package
        case file
        case symbolicLink
    }

    let path: String
    let name: String
    let kind: Kind
    let modified: Date?
    /// Known immediately for files and links; measured asynchronously for folders and packages.
    var summary: DirectorySummary?
    /// The item couldn't be read at all.
    var isInaccessible = false

    var id: String { path }
    var url: URL { URL(filePath: path, directoryHint: kind == .file ? .notDirectory : .checkFileSystem) }
    var isNavigable: Bool { kind == .folder && !isInaccessible }
    var parentPath: String { (path as NSString).deletingLastPathComponent }

    var sizeSortKey: Int64 { summary?.bytes ?? -1 }
    var nameSortKey: String { name }
    var modifiedSortKey: Date { modified ?? .distantPast }
    var fileCountSortKey: Int { summary?.fileCount ?? -1 }
    var folderCountSortKey: Int { summary?.folderCount ?? -1 }
}
