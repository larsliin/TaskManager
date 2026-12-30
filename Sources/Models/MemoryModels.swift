import Foundation

/// The kernel's memory pressure level (`kern.memorystatus_vm_pressure_level`).
nonisolated enum MemoryPressureLevel: Int, Sendable, Hashable, Comparable, CaseIterable, Identifiable {
    case normal = 1
    case warning = 2
    case critical = 4

    var id: Self { self }

    init?(kernelValue: Int32) {
        switch kernelValue {
        case 1: self = .normal
        case 2: self = .warning
        case 4: self = .critical
        default: return nil
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    var localizedName: String {
        switch self {
        case .normal: String(localized: "Normal", comment: "Memory pressure level")
        case .warning: String(localized: "Warning", comment: "Memory pressure level")
        case .critical: String(localized: "Critical", comment: "Memory pressure level")
        }
    }

    var systemImage: String {
        switch self {
        case .normal: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .critical: "xmark.octagon.fill"
        }
    }

    var explanation: String {
        switch self {
        case .normal:
            String(localized: "Memory is used efficiently. macOS keeps otherwise unused memory filled with cached files and compressed data, so little free memory is normal.", comment: "Memory pressure explanation")
        case .warning:
            String(localized: "macOS is compressing memory and may be swapping to disk to make room. Apps can slow down; quitting apps you don’t need helps.", comment: "Memory pressure explanation")
        case .critical:
            String(localized: "Memory is exhausted. macOS is swapping heavily and may ask you to quit apps. Quit apps or add memory.", comment: "Memory pressure explanation")
        }
    }
}

/// System-wide memory usage at one moment, using Activity Monitor's definitions.
///
/// The categories overlap the raw page states (active, inactive, …) and must not be summed with
/// them. `used` = app + wired + compressed.
nonisolated struct MemoryStatistics: Sendable, Hashable {
    var physical: UInt64
    /// Anonymous memory used by apps (internal pages minus purgeable).
    var app: UInt64
    /// Memory that can't be compressed or paged out (kernel and drivers).
    var wired: UInt64
    /// Memory occupied by the compressor (compressed data, not its uncompressed size).
    var compressed: UInt64
    /// File-backed pages and purgeable memory that macOS can reclaim immediately.
    var cachedFiles: UInt64
    var free: UInt64
    var active: UInt64
    var inactive: UInt64
    var speculative: UInt64
    var purgeable: UInt64
    var swap: SwapUsage?
    var pressure: MemoryPressureLevel?
    /// The kernel's estimate of the share of memory that is available (`kern.memorystatus_level`).
    var availablePercent: Int?
    /// Cumulative pages swapped in and out since startup.
    var swapIns: UInt64
    var swapOuts: UInt64

    var used: UInt64 { app + wired + compressed }
    /// Memory not used by apps, wired or compressed data (includes reclaimable cached files).
    var available: UInt64 { physical > used ? physical - used : 0 }

    static let zero = MemoryStatistics(
        physical: ProcessInfo.processInfo.physicalMemory,
        app: 0, wired: 0, compressed: 0, cachedFiles: 0, free: 0, active: 0, inactive: 0,
        speculative: 0, purgeable: 0, swap: nil, pressure: nil, availablePercent: nil, swapIns: 0, swapOuts: 0
    )
}

/// One point of memory history.
nonisolated struct MemorySample: TimeSeriesSample, Hashable {
    let date: Date
    let app: Double
    let wired: Double
    let compressed: Double
    let swapUsed: Double
    /// Highest pressure level in the sampled period (raw value of `MemoryPressureLevel`, 0 if unknown).
    let pressure: Int

    var id: Date { date }
    var used: Double { app + wired + compressed }
    var pressureLevel: MemoryPressureLevel? { MemoryPressureLevel(rawValue: pressure) }

    init(date: Date, app: Double, wired: Double, compressed: Double, swapUsed: Double, pressure: Int) {
        self.date = date
        self.app = app
        self.wired = wired
        self.compressed = compressed
        self.swapUsed = swapUsed
        self.pressure = pressure
    }

    init(_ statistics: MemoryStatistics, at date: Date) {
        self.init(
            date: date,
            app: Double(statistics.app),
            wired: Double(statistics.wired),
            compressed: Double(statistics.compressed),
            swapUsed: Double(statistics.swap?.used ?? 0),
            pressure: statistics.pressure?.rawValue ?? 0
        )
    }

    static func zero(at date: Date) -> MemorySample {
        MemorySample(date: date, app: 0, wired: 0, compressed: 0, swapUsed: 0, pressure: 0)
    }

    /// Means of the amounts; the highest pressure level, so brief spikes stay visible.
    static func average(of samples: ArraySlice<MemorySample>, at date: Date) -> MemorySample {
        let count = Double(samples.count)
        return MemorySample(
            date: date,
            app: samples.reduce(0) { $0 + $1.app } / count,
            wired: samples.reduce(0) { $0 + $1.wired } / count,
            compressed: samples.reduce(0) { $0 + $1.compressed } / count,
            swapUsed: samples.reduce(0) { $0 + $1.swapUsed } / count,
            pressure: samples.map(\.pressure).max() ?? 0
        )
    }
}
