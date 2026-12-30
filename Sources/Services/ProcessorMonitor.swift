import AppKit
import Foundation
import Observation

/// The processor monitoring engine, shared by the menu bar and the main window. Independent of
/// `NetworkMonitor`; both are owned by `AppEnvironment`.
///
/// - System-wide utilization is sampled continuously while monitoring runs (cheap Mach calls),
///   at the user's sampling interval, keeping one hour of history.
/// - The process table is more expensive to read, so it is sampled only while at least one
///   view needs it (see `trackProcesses()`). Per-process CPU usage is the change in cumulative
///   CPU time divided by the elapsed wall-clock time between two readings.
@Observable
final class ProcessorMonitor {
    // MARK: System-wide values

    private(set) var isRunning = false
    /// Displayed utilization (fractions of total capacity), refreshed at the update interval.
    private(set) var current = CPUSample.zero(at: .now)
    private(set) var peakTotal: Double = 0
    /// Fine-grained samples for the last hour, at the sampling interval.
    private(set) var samples: [CPUSample] = []
    private(set) var load: SystemLoad?
    let details: ProcessorDetails

    // MARK: Processes

    /// Live processes; empty until processes are tracked. CPU usage needs two readings, so the
    /// first reading after tracking starts has `cpuUsage == nil`.
    private(set) var processes: [ProcessEntry] = []
    private(set) var processesUpdated: Date?

    // MARK: Dependencies & internals

    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored let log: DiagnosticLog

    @ObservationIgnored private let cpuReader = CPUStatsReader()
    @ObservationIgnored private let processReader = ProcessListReader()
    @ObservationIgnored private var previousTicks: (ticks: CPUTicks, timestamp: ContinuousClock.Instant)?
    @ObservationIgnored private var samplingTask: Task<Void, Never>?
    @ObservationIgnored private var displayAccumulator = UsageAccumulator()
    @ObservationIgnored private var sleepWakeObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var resumeAfterWake = false

    @ObservationIgnored private var processDemand = 0
    @ObservationIgnored private var processTask: Task<Void, Never>?
    /// When the previous process table was read; `nil` until there is a baseline.
    @ObservationIgnored private var previousProcessReading: ContinuousClock.Instant?
    @ObservationIgnored private var cpuTimes: [ProcessIdentity: UInt64] = [:]
    @ObservationIgnored private var processHistory: [ProcessIdentity: [ProcessCPUPoint]] = [:]
    @ObservationIgnored private let identities = ProcessIdentityResolver()

    static let historyDuration: TimeInterval = 3600
    /// How much CPU history is kept per process.
    static let processHistoryDuration: TimeInterval = 300
    static let processRefreshInterval: Duration = .seconds(2)
    /// Time ranges offered for processor graphs (history covers one hour).
    static let timeRanges: [GraphTimeRange] = [.minute, .fiveMinutes, .fifteenMinutes, .hour]

    init(settings: AppSettings, log: DiagnosticLog) {
        self.settings = settings
        self.log = log
        self.details = cpuReader.readDetails()
        self.load = cpuReader.readLoad()
        sleepWakeObservers = Sampling.observeSleepAndWake(
            onSleep: { [weak self] in self?.handleSleep() },
            onWake: { [weak self] in self?.handleWake() }
        )
    }

    // MARK: - Control

    func start() {
        guard !isRunning else { return }
        isRunning = true
        log.info("Processor monitoring started")
        startSampling()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        suspendSampling()
        log.info("Processor monitoring stopped")
    }

    /// Samples the process table until the calling task is cancelled. Call from `.task` in
    /// every view that shows processes; sampling stops when no such view is visible.
    func trackProcesses() async {
        processDemand += 1
        if processDemand == 1 { startProcessSampling() }
        // Suspend until the view disappears (the task is cancelled).
        let (stream, continuation) = AsyncStream<Never>.makeStream()
        await withTaskCancellationHandler {
            for await _ in stream {}
        } onCancel: {
            continuation.finish()
        }
        processDemand -= 1
        if processDemand == 0 { stopProcessSampling() }
    }

    // MARK: - Derived values

    /// Chart-ready samples for a time range, downsampled to at most `maxPoints`.
    func series(for range: GraphTimeRange, now: Date = .now, maxPoints: Int = 300) -> [CPUSample] {
        samples.downsampled(in: range.domain(endingAt: now), maxPoints: maxPoints)
    }

    func process(with identity: ProcessIdentity) -> ProcessEntry? {
        processes.first { $0.identity == identity }
    }

    /// Processes ordered by current CPU usage, highest first.
    func topProcesses(_ count: Int) -> [ProcessEntry] {
        Array(processes.filter { ($0.cpuUsage ?? 0) > 0 }.sorted { $0.cpuSortKey > $1.cpuSortKey }.prefix(count))
    }

    /// Recent CPU usage of one process (up to `processHistoryDuration`, while tracked).
    func history(for identity: ProcessIdentity) -> [ProcessCPUPoint] {
        processHistory[identity] ?? []
    }

    func icon(for entry: ProcessEntry) -> NSImage {
        identities.icon(for: entry)
    }

    /// Average utilization over the samples in a range.
    func statistics(for range: GraphTimeRange, now: Date = .now) -> (averageUser: Double, averageSystem: Double, peakTotal: Double) {
        let start = now.addingTimeInterval(-range.seconds)
        let visible = samples.filter { $0.date >= start }
        guard !visible.isEmpty else { return (0, 0, 0) }
        let count = Double(visible.count)
        return (
            visible.reduce(0) { $0 + $1.user } / count,
            visible.reduce(0) { $0 + $1.system } / count,
            visible.map(\.total).max() ?? 0
        )
    }

    // MARK: - System sampling

    private func startSampling() {
        samplingTask?.cancel()
        previousTicks = nil
        displayAccumulator = UsageAccumulator()
        samplingTask = Task { [weak self] in
            var deadline = ContinuousClock.now
            while !Task.isCancelled {
                guard let interval = self?.settings.samplingDuration else { return }
                // Take the baseline immediately, then sample on schedule.
                if self?.previousTicks != nil {
                    do {
                        try await Sampling.sleep(untilNext: &deadline, every: interval)
                    } catch {
                        return
                    }
                }
                guard let reader = self?.cpuReader else { return }
                let timestamp = ContinuousClock.now
                let reading = await reader.readInBackground()
                guard !Task.isCancelled else { return }
                self?.process(ticks: reading.ticks, load: reading.load, timestamp: timestamp)
            }
        }
    }

    private func suspendSampling() {
        samplingTask?.cancel()
        samplingTask = nil
        previousTicks = nil
        current = .zero(at: .now)
    }

    private func process(ticks: CPUTicks?, load: SystemLoad?, timestamp: ContinuousClock.Instant) {
        if let load, load != self.load { self.load = load }
        guard let ticks else { return }
        defer { previousTicks = (ticks, timestamp) }
        guard let previous = previousTicks else { return }

        let elapsed = previous.timestamp.duration(to: timestamp) / .seconds(1)
        guard elapsed > 0, elapsed <= settings.maximumSampleGap else { return }
        guard let usage = ticks.usage(since: previous.ticks) else { return }

        let sample = CPUSample(date: .now, user: usage.user, system: usage.system)
        appendSample(sample)
        if sample.total > peakTotal { peakTotal = sample.total }

        displayAccumulator.add(sample, seconds: elapsed)
        if displayAccumulator.seconds >= settings.effectiveUpdateInterval * 0.95 {
            current = displayAccumulator.average(at: sample.date)
            displayAccumulator = UsageAccumulator()
        }
    }

    private func appendSample(_ sample: CPUSample) {
        samples.append(sample)
        samples.trimHistory(before: sample.date.addingTimeInterval(-Self.historyDuration))
    }

    // MARK: - Process sampling

    private func startProcessSampling() {
        processTask?.cancel()
        processTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let knownPaths = Set(self.processes.filter { $0.executablePath != nil }.map(\.identity))
                let snapshot = await self.processReader.readInBackground(knownPaths: knownPaths)
                guard !Task.isCancelled else { return }
                let hadBaseline = self.previousProcessReading != nil
                self.apply(snapshot)
                // The first reading only establishes a baseline; follow it up quickly so CPU
                // usage appears without waiting a full refresh interval.
                let delay: Duration = hadBaseline ? Self.processRefreshInterval : .seconds(1)
                do {
                    try await Task.sleep(for: delay, tolerance: .milliseconds(200))
                } catch {
                    return
                }
            }
        }
    }

    private func stopProcessSampling() {
        processTask?.cancel()
        processTask = nil
        // Keep the last table for an instant redisplay, but drop the baseline: usage from a
        // stale baseline would average over the time nobody was looking.
        previousProcessReading = nil
    }

    private func apply(_ snapshot: ProcessSnapshot) {
        let elapsedNanoseconds: Double? = previousProcessReading.map {
            let seconds = $0.duration(to: snapshot.timestamp) / .seconds(1)
            return seconds > 0 && seconds <= 10 ? seconds * 1e9 : 0
        }
        let existingPaths = Dictionary(processes.map { ($0.identity, $0.executablePath) }, uniquingKeysWith: { first, _ in first })
        identities.beginUpdate()

        var newCPUTimes: [ProcessIdentity: UInt64] = [:]
        newCPUTimes.reserveCapacity(snapshot.records.count)
        var entries: [ProcessEntry] = []
        entries.reserveCapacity(snapshot.records.count)

        for var record in snapshot.records {
            if record.executablePath == nil, let known = existingPaths[record.identity] {
                record.executablePath = known
            }
            var usage: Double?
            if let cpuTime = record.cpuTimeNanoseconds {
                newCPUTimes[record.identity] = cpuTime
                if let elapsed = elapsedNanoseconds, elapsed > 0, let before = cpuTimes[record.identity] {
                    usage = Double(Sampling.delta(from: before, to: cpuTime)) / elapsed
                }
            }
            entries.append(identities.entry(for: record, cpuUsage: usage))
        }

        cpuTimes = newCPUTimes
        previousProcessReading = snapshot.timestamp
        recordHistory(entries, at: snapshot.date)
        processes = entries
        processesUpdated = snapshot.date
    }

    private func recordHistory(_ entries: [ProcessEntry], at date: Date) {
        let cutoff = date.addingTimeInterval(-Self.processHistoryDuration)
        var updated: [ProcessIdentity: [ProcessCPUPoint]] = [:]
        updated.reserveCapacity(entries.count)
        for entry in entries {
            guard let usage = entry.cpuUsage else { continue }
            var points = processHistory[entry.identity] ?? []
            points.append(ProcessCPUPoint(date: date, usage: usage))
            if let first = points.first, first.date < cutoff {
                points.removeAll { $0.date < cutoff }
            }
            updated[entry.identity] = points
        }
        // Exited processes drop out here.
        processHistory = updated
    }

    // MARK: - Sleep and wake

    private func handleSleep() {
        resumeAfterWake = isRunning
        if isRunning { suspendSampling() }
        previousProcessReading = nil
    }

    private func handleWake() {
        guard resumeAfterWake, isRunning else { return }
        resumeAfterWake = false
        startSampling()
    }
}

/// Accumulates CPU samples, weighted by duration, for the displayed average.
private nonisolated struct UsageAccumulator {
    var user = 0.0
    var system = 0.0
    var seconds = 0.0

    mutating func add(_ sample: CPUSample, seconds: Double) {
        user += sample.user * seconds
        system += sample.system * seconds
        self.seconds += seconds
    }

    func average(at date: Date) -> CPUSample {
        guard seconds > 0 else { return .zero(at: date) }
        return CPUSample(date: date, user: user / seconds, system: system / seconds)
    }
}
