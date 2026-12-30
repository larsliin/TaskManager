import Foundation

/// System-wide processor utilization over one sampling period (or the average of several).
///
/// Values are fractions of the machine's total capacity (all logical processors), 0…1.
nonisolated struct CPUSample: TimeSeriesSample, Hashable {
    /// End of the measured period.
    let date: Date
    /// Time spent running user code (including niced processes).
    let user: Double
    /// Time spent in the kernel on behalf of processes.
    let system: Double

    var id: Date { date }

    var total: Double { min(user + system, 1) }
    var idle: Double { max(1 - total, 0) }

    static func zero(at date: Date) -> CPUSample {
        CPUSample(date: date, user: 0, system: 0)
    }

    static func average(of samples: ArraySlice<CPUSample>, at date: Date) -> CPUSample {
        let count = Double(samples.count)
        return CPUSample(
            date: date,
            user: samples.reduce(0) { $0 + $1.user } / count,
            system: samples.reduce(0) { $0 + $1.system } / count
        )
    }
}

/// Cumulative processor ticks, as reported by the kernel. Utilization is derived from the
/// difference between two readings.
nonisolated struct CPUTicks: Sendable, Hashable {
    var user: UInt64
    var system: UInt64
    var idle: UInt64
    var nice: UInt64

    /// Utilization between `earlier` and `self`, or `nil` when no time elapsed or the
    /// counters went backwards (which the kernel does not do, but is guarded against).
    func usage(since earlier: CPUTicks) -> (user: Double, system: Double)? {
        guard user >= earlier.user, system >= earlier.system, idle >= earlier.idle, nice >= earlier.nice else { return nil }
        let userDelta = Double(user - earlier.user) + Double(nice - earlier.nice)
        let systemDelta = Double(system - earlier.system)
        let idleDelta = Double(idle - earlier.idle)
        let total = userDelta + systemDelta + idleDelta
        guard total > 0 else { return nil }
        return (userDelta / total, systemDelta / total)
    }
}

/// Static description of the machine's processor.
nonisolated struct ProcessorDetails: Sendable, Hashable {
    /// Marketing name, e.g. "Apple M3 Pro" or "Intel(R) Core(TM) i7-9750H".
    var model: String?
    /// Machine architecture, e.g. "arm64" or "x86_64".
    var architecture: String?
    var physicalCores: Int
    var logicalProcessors: Int
    /// Core clusters on Apple silicon (e.g. performance and efficiency cores), largest first.
    var coreClusters: [CoreCluster]

    struct CoreCluster: Sendable, Hashable {
        /// Kernel-reported name, e.g. "Performance" or "Efficiency".
        let name: String
        let cores: Int
    }
}

/// Process and thread totals for the whole system.
nonisolated struct SystemLoad: Sendable, Hashable {
    var processCount: Int
    var threadCount: Int
}
