import Foundation

/// Identifies one process instance. PIDs are reused, so the start time is part of the identity.
nonisolated struct ProcessIdentity: Sendable, Hashable {
    let pid: Int32
    /// Start time in microseconds since 1970, from the kernel.
    let startTime: UInt64
}

/// Kernel scheduling state of a process.
nonisolated enum ProcessState: Sendable, Hashable {
    /// At least one thread is running or runnable.
    case running
    /// All threads are waiting.
    case sleeping
    case stopped
    /// Exited, but not yet reaped by its parent.
    case zombie
    /// Being created.
    case starting
    /// Alive and not stopped; thread-level detail isn't accessible (processes of other users).
    case active

    var localizedName: String {
        switch self {
        case .running: String(localized: "Running", comment: "Process state")
        case .sleeping: String(localized: "Sleeping", comment: "Process state")
        case .stopped: String(localized: "Stopped", comment: "Process state")
        case .zombie: String(localized: "Zombie", comment: "Process state: exited but not yet reaped")
        case .starting: String(localized: "Starting", comment: "Process state")
        case .active: String(localized: "Active", comment: "Process state when thread details are unavailable")
        }
    }
}

/// One process as read from the kernel, before CPU usage is derived.
nonisolated struct ProcessRecord: Sendable {
    let identity: ProcessIdentity
    var parentPID: Int32
    var uid: UInt32
    /// Short command name (`p_comm`, at most 16 characters) or the longer `pbi_name` when readable.
    var name: String
    var executablePath: String?
    var state: ProcessState
    /// The following are `nil` when the kernel denies access (processes owned by other users).
    var threadCount: Int?
    /// Cumulative user + system CPU time, in nanoseconds.
    var cpuTimeNanoseconds: UInt64?
    /// Physical memory footprint in bytes (the figure Activity Monitor shows as "Memory").
    var memoryFootprint: UInt64?
    /// Resident memory (pages currently in RAM, including shared pages).
    var residentSize: UInt64?
    /// Virtual address space reserved by the process. Not physical memory.
    var virtualSize: UInt64?

    var pid: Int32 { identity.pid }
    var startDate: Date { Date(timeIntervalSince1970: Double(identity.startTime) / 1_000_000) }
}

/// A full reading of the process table.
nonisolated struct ProcessSnapshot: Sendable {
    let timestamp: ContinuousClock.Instant
    let date: Date
    let records: [ProcessRecord]
}

/// A process as presented in the UI: kernel data, derived CPU usage, and app identity.
nonisolated struct ProcessEntry: Sendable, Identifiable, Hashable {
    let identity: ProcessIdentity
    var parentPID: Int32
    /// Process name: the executable's file name when known, otherwise the kernel's name.
    var name: String
    /// Name of the application the process belongs to (an app, or a helper inside an app bundle).
    var applicationName: String?
    /// Path of the outermost `.app` bundle containing the executable.
    var applicationPath: String?
    /// Bundle identifier of the innermost bundle containing the executable, or of the running app.
    var bundleIdentifier: String?
    var executablePath: String?
    var uid: UInt32
    var user: String
    var state: ProcessState
    var threadCount: Int?
    /// Physical memory footprint: memory attributable to the process (Activity Monitor's "Memory").
    var memoryFootprint: UInt64?
    /// Resident memory, including pages shared with other processes.
    var residentSize: UInt64?
    /// Virtual address space size. Mostly reserved, unbacked ranges; not RAM in use.
    var virtualSize: UInt64?
    /// Cumulative CPU time since the process started, in seconds.
    var cpuTime: TimeInterval?
    /// Current utilization as a fraction of one logical processor (1 = 100 %, can exceed 1),
    /// derived from the CPU-time difference over the last sampling interval.
    var cpuUsage: Double?
    /// Whether the process is a regular app known to `NSWorkspace` (can be activated or quit).
    var isRegularApplication: Bool
    var startDate: Date

    var id: ProcessIdentity { identity }
    var pid: Int32 { identity.pid }
    var hasDetails: Bool { cpuTime != nil }

    /// Application name for display; processes outside app bundles use their own name.
    var displayApplicationName: String { applicationName ?? name }

    // Non-optional sort keys for `KeyPathComparator`; unavailable values sort lowest.
    var cpuSortKey: Double { cpuUsage ?? -1 }
    var cpuTimeSortKey: Double { cpuTime ?? -1 }
    var memorySortKey: Int64 { memoryFootprint.map { Int64(clamping: $0) } ?? -1 }
    var residentSortKey: Int64 { residentSize.map { Int64(clamping: $0) } ?? -1 }
    var virtualSortKey: Int64 { virtualSize.map { Int64(clamping: $0) } ?? -1 }
    var threadSortKey: Int { threadCount ?? -1 }
    var pidSortKey: Int { Int(pid) }
    var nameSortKey: String { name.lowercased() }
    var applicationSortKey: String { displayApplicationName.lowercased() }
    var userSortKey: String { user.lowercased() }
    var stateSortKey: String { state.localizedName }
}

extension Array where Element == ProcessEntry {
    /// Sorts by the table's `KeyPathComparator`s without going through `KeyPathComparator`'s
    /// generic comparison, which is ~10× slower for strings (a header click re-sorts every
    /// process). Ties fall back to the PID so the order is stable between refreshes.
    nonisolated func sortedForTable(using sortOrder: [KeyPathComparator<ProcessEntry>]) -> [ProcessEntry] {
        guard let comparator = sortOrder.first else { return self }
        let ascending = comparator.order == .forward

        func ordered<T: Comparable>(_ key: (ProcessEntry) -> T) -> [ProcessEntry] {
            let keyed = map { (key: key($0), entry: $0) }
            return keyed.sorted { lhs, rhs in
                if lhs.key != rhs.key { return ascending ? lhs.key < rhs.key : lhs.key > rhs.key }
                return lhs.entry.pid < rhs.entry.pid
            }.map(\.entry)
        }

        func orderedText(_ key: (ProcessEntry) -> String) -> [ProcessEntry] {
            let keyed = map { (key: key($0), entry: $0) }
            return keyed.sorted { lhs, rhs in
                // Case-insensitive, numeric-aware Finder ordering.
                switch lhs.key.localizedStandardCompare(rhs.key) {
                case .orderedAscending: return ascending
                case .orderedDescending: return !ascending
                case .orderedSame: return lhs.entry.pid < rhs.entry.pid
                }
            }.map(\.entry)
        }

        switch comparator.keyPath {
        case \ProcessEntry.cpuSortKey: return ordered(\.cpuSortKey)
        case \ProcessEntry.cpuTimeSortKey: return ordered(\.cpuTimeSortKey)
        case \ProcessEntry.memorySortKey: return ordered(\.memorySortKey)
        case \ProcessEntry.residentSortKey: return ordered(\.residentSortKey)
        case \ProcessEntry.virtualSortKey: return ordered(\.virtualSortKey)
        case \ProcessEntry.threadSortKey: return ordered(\.threadSortKey)
        case \ProcessEntry.pidSortKey: return ordered(\.pidSortKey)
        case \ProcessEntry.nameSortKey: return orderedText(\.name)
        case \ProcessEntry.applicationSortKey: return orderedText(\.displayApplicationName)
        case \ProcessEntry.userSortKey: return orderedText(\.user)
        case \ProcessEntry.stateSortKey: return orderedText(\.stateSortKey)
        default: return sorted(using: sortOrder)
        }
    }
}

/// One point of a single process's CPU history.
nonisolated struct ProcessCPUPoint: Sendable, Identifiable, Hashable {
    let date: Date
    /// Fraction of one logical processor.
    let usage: Double

    var id: Date { date }
}
