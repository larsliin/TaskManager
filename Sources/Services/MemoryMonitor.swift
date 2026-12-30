import AppKit
import Darwin
import Foundation
import Observation

/// Reads system memory statistics with Mach and sysctl calls (cheap enough to sample every second).
nonisolated struct MemoryStatsReader: Sendable {
    private let pageSize: UInt64 = {
        var size: vm_size_t = 0
        return host_page_size(mach_host_self(), &size) == KERN_SUCCESS && size > 0 ? UInt64(size) : 16_384
    }()

    func read() -> MemoryStatistics? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let page = pageSize
        func bytes(_ pages: some BinaryInteger) -> UInt64 { UInt64(pages) &* page }
        let purgeable = bytes(stats.purgeable_count)
        let anonymous = bytes(stats.internal_page_count)

        return MemoryStatistics(
            physical: ProcessInfo.processInfo.physicalMemory,
            // Activity Monitor's definitions: app memory is anonymous memory that isn't purgeable;
            // cached files are file-backed pages plus purgeable memory.
            app: anonymous > purgeable ? anonymous - purgeable : 0,
            wired: bytes(stats.wire_count),
            compressed: bytes(stats.compressor_page_count),
            cachedFiles: bytes(stats.external_page_count) + purgeable,
            free: bytes(stats.free_count),
            active: bytes(stats.active_count),
            inactive: bytes(stats.inactive_count),
            speculative: bytes(stats.speculative_count),
            purgeable: purgeable,
            swap: StorageDeviceService.readSwap(),
            pressure: Self.sysctlInt32("kern.memorystatus_vm_pressure_level").flatMap(MemoryPressureLevel.init(kernelValue:)),
            availablePercent: Self.sysctlInt32("kern.memorystatus_level").map(Int.init),
            swapIns: stats.swapins,
            swapOuts: stats.swapouts
        )
    }

    @concurrent
    func readInBackground() async -> MemoryStatistics? {
        read()
    }

    private static func sysctlInt32(_ name: String) -> Int32? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }
}

/// The memory monitoring engine. Independent of the other monitors; owned by `AppEnvironment`.
///
/// Samples system-wide memory at the user's sampling interval while monitoring runs and keeps
/// one hour of history. Per-process memory comes from `ProcessorMonitor`'s process table.
@Observable
final class MemoryMonitor {
    private(set) var isRunning = false
    private(set) var current = MemoryStatistics.zero
    /// Samples for the last hour, at the sampling interval.
    private(set) var samples: [MemorySample] = []
    private(set) var peakUsed: UInt64 = 0
    /// Swap used at the start of the session, for growth detection.
    private(set) var sessionStartSwap: Int64?

    /// Called when the pressure level changes (for warnings and notifications).
    @ObservationIgnored var onPressureChange: ((MemoryPressureLevel) -> Void)?

    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored private let log: DiagnosticLog
    @ObservationIgnored private let reader = MemoryStatsReader()
    @ObservationIgnored private var samplingTask: Task<Void, Never>?
    @ObservationIgnored private var sleepWakeObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var resumeAfterWake = false

    static let historyDuration: TimeInterval = 3600
    /// Time ranges offered for memory graphs (history covers one hour).
    static let timeRanges: [GraphTimeRange] = [.minute, .fiveMinutes, .fifteenMinutes, .hour]

    init(settings: AppSettings, log: DiagnosticLog) {
        self.settings = settings
        self.log = log
        if let statistics = reader.read() { current = statistics }
        sleepWakeObservers = Sampling.observeSleepAndWake(
            onSleep: { [weak self] in self?.handleSleep() },
            onWake: { [weak self] in self?.handleWake() }
        )
    }

    // MARK: - Control

    func start() {
        guard !isRunning else { return }
        isRunning = true
        log.info("Memory monitoring started")
        startSampling()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        samplingTask?.cancel()
        samplingTask = nil
        log.info("Memory monitoring stopped")
    }

    // MARK: - Derived values

    func series(for range: GraphTimeRange, now: Date = .now, maxPoints: Int = 300) -> [MemorySample] {
        samples.downsampled(in: range.domain(endingAt: now), maxPoints: maxPoints)
    }

    /// Swap growth over the last `seconds`, in bytes (positive when growing).
    func swapGrowth(over seconds: TimeInterval, now: Date = .now) -> Double? {
        guard let latest = samples.last,
              let earlier = samples.first(where: { $0.date >= now.addingTimeInterval(-seconds) }),
              latest.date.timeIntervalSince(earlier.date) >= seconds / 2
        else { return nil }
        return latest.swapUsed - earlier.swapUsed
    }

    /// The share of the last `range` spent at each pressure level.
    func pressureShare(for range: GraphTimeRange, now: Date = .now) -> [MemoryPressureLevel: Double] {
        let visible = samples.filter { $0.date >= now.addingTimeInterval(-range.seconds) }
        guard !visible.isEmpty else { return [:] }
        var counts: [MemoryPressureLevel: Int] = [:]
        for sample in visible {
            if let level = sample.pressureLevel { counts[level, default: 0] += 1 }
        }
        return counts.mapValues { Double($0) / Double(visible.count) }
    }

    // MARK: - Sampling

    private func startSampling() {
        samplingTask?.cancel()
        samplingTask = Task { [weak self] in
            var deadline = ContinuousClock.now
            while !Task.isCancelled {
                guard let reader = self?.reader else { return }
                if let statistics = await reader.readInBackground() {
                    guard !Task.isCancelled else { return }
                    self?.apply(statistics)
                }
                guard let interval = self?.settings.samplingDuration else { return }
                do {
                    try await Sampling.sleep(untilNext: &deadline, every: interval)
                } catch {
                    return
                }
            }
        }
    }

    private func apply(_ statistics: MemoryStatistics) {
        let previousPressure = current.pressure
        current = statistics
        if statistics.used > peakUsed { peakUsed = statistics.used }
        if sessionStartSwap == nil { sessionStartSwap = statistics.swap?.used }

        let sample = MemorySample(statistics, at: .now)
        samples.append(sample)
        samples.trimHistory(before: sample.date.addingTimeInterval(-Self.historyDuration))

        if let pressure = statistics.pressure, pressure != previousPressure {
            log.info("Memory pressure: \(pressure.localizedName)")
            onPressureChange?(pressure)
        }
    }

    // MARK: - Sleep and wake

    private func handleSleep() {
        resumeAfterWake = isRunning
        samplingTask?.cancel()
        samplingTask = nil
    }

    private func handleWake() {
        guard resumeAfterWake, isRunning else { return }
        resumeAfterWake = false
        startSampling()
    }
}
