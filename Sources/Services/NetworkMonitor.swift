import Foundation
import Network
import Observation

/// Overall reachability, derived from `NWPathMonitor`.
nonisolated enum ConnectionStatus: Sendable, Hashable {
    case unknown
    case connected
    case disconnected
    case requiresConnection

    var localizedName: String {
        switch self {
        case .unknown: String(localized: "Checking…", comment: "Connection status")
        case .connected: String(localized: "Connected", comment: "Connection status")
        case .disconnected: String(localized: "Not Connected", comment: "Connection status")
        case .requiresConnection: String(localized: "Waiting for Connection", comment: "Connection status")
        }
    }

    var systemImage: String {
        switch self {
        case .connected: "checkmark.circle.fill"
        case .disconnected: "xmark.circle.fill"
        case .unknown, .requiresConnection: "ellipsis.circle.fill"
        }
    }
}

/// The shared monitoring engine used by the menu bar and the main window.
///
/// Samples 64-bit interface byte counters on a Swift Concurrency loop, derives throughput from
/// counter differences over measured elapsed time, keeps bounded in-memory history for the
/// session, and forwards transferred bytes to `UsageStore` for long-term statistics.
@Observable
final class NetworkMonitor {
    // MARK: Live values

    private(set) var isRunning = false
    /// Displayed download/upload rates (bytes per second), refreshed at the update interval.
    private(set) var downloadRate: Double = 0
    private(set) var uploadRate: Double = 0
    private(set) var peakDownload: Double = 0
    private(set) var peakUpload: Double = 0

    // MARK: Session totals

    private(set) var sessionReceived: UInt64 = 0
    private(set) var sessionSent: UInt64 = 0
    private(set) var sessionStart = Date.now
    /// Total time with valid measurements, used for session averages.
    private(set) var measuredDuration: TimeInterval = 0

    // MARK: History

    /// Fine-grained samples for the last hour, at the sampling interval.
    private(set) var samples: [BandwidthSample] = []
    /// One-minute averages for the last 24 hours.
    private(set) var minuteSamples: [BandwidthSample] = []

    // MARK: Interfaces & connectivity

    private(set) var interfaces: [NetworkInterfaceInfo] = []
    /// Most recent per-interface rates, keyed by BSD name.
    private(set) var interfaceRates: [String: BandwidthSample] = [:]
    /// Most recent kernel counters, keyed by BSD name.
    private(set) var interfaceCounters: [String: InterfaceCounters] = [:]
    private(set) var status: ConnectionStatus = .unknown
    private(set) var primaryInterfaceName: String?
    private(set) var connectedSince: Date?

    // MARK: Dependencies & internals

    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored let usageStore: UsageStore
    @ObservationIgnored let log: DiagnosticLog

    @ObservationIgnored private let reader = InterfaceCountersReader()
    @ObservationIgnored private let infoProvider = InterfaceInfoProvider()
    @ObservationIgnored private var previous: CountersSnapshot?
    @ObservationIgnored private var samplingTask: Task<Void, Never>?
    @ObservationIgnored private var pathTask: Task<Void, Never>?
    @ObservationIgnored private var infoTask: Task<Void, Never>?
    @ObservationIgnored private var lastInfoRefresh = ContinuousClock.Instant.now
    @ObservationIgnored private var sleepWakeObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var resumeAfterWake = false

    // Accumulators for the displayed rate and minute aggregation.
    @ObservationIgnored private var displayAccumulator = RateAccumulator()
    @ObservationIgnored private var minuteAccumulator = RateAccumulator()
    @ObservationIgnored private var currentMinute: Date?

    static let fineHistoryDuration: TimeInterval = 3600
    static let coarseHistoryDuration: TimeInterval = 86_400
    /// Rates above this are treated as measurement glitches (≈ 800 Gbit/s).
    private static let implausibleRate: Double = 100e9
    private static let infoRefreshInterval: Duration = .seconds(15)

    init(settings: AppSettings, usageStore: UsageStore, log: DiagnosticLog) {
        self.settings = settings
        self.usageStore = usageStore
        self.log = log
        sleepWakeObservers = Sampling.observeSleepAndWake(
            onSleep: { [weak self] in self?.handleSleep() },
            onWake: { [weak self] in self?.handleWake() }
        )
        observePath()
        let initial = reader.read()
        interfaceCounters = initial.interfaces
        refreshInterfaceInfo(using: initial.interfaces)
    }

    // MARK: - Control

    func start() {
        guard !isRunning else { return }
        isRunning = true
        previous = nil
        displayAccumulator = RateAccumulator()
        // Keep sampling on schedule while the app has no visible windows, without preventing sleep.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: String(localized: "Monitoring network throughput", comment: "Process activity reason")
        )
        log.info("Monitoring started (sampling every \(settings.samplingInterval)s)")
        startSampling()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        suspendSampling()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        log.info("Monitoring stopped")
    }

    /// Resets session totals and peaks ("Reset Usage Counters").
    func resetSession() {
        sessionReceived = 0
        sessionSent = 0
        peakDownload = 0
        peakUpload = 0
        measuredDuration = 0
        sessionStart = .now
        log.info("Session counters reset")
    }

    // MARK: - Derived values

    var combinedRate: Double { downloadRate + uploadRate }

    var averageDownload: Double { measuredDuration > 0 ? Double(sessionReceived) / measuredDuration : 0 }
    var averageUpload: Double { measuredDuration > 0 ? Double(sessionSent) / measuredDuration : 0 }

    /// The interface carrying the default route, or the preferred interface when one is chosen.
    var activeInterface: NetworkInterfaceInfo? {
        if let preferred = settings.preferredInterface, let match = interfaces.first(where: { $0.bsdName == preferred }) {
            return match
        }
        guard let primaryInterfaceName else { return nil }
        return interfaces.first { $0.bsdName == primaryInterfaceName }
    }

    /// Whether `name` is included in the aggregate totals.
    func isMeasured(_ name: String) -> Bool {
        if let preferred = settings.preferredInterface, interfaceCounters[preferred] != nil {
            return name == preferred
        }
        return InterfaceCountersReader.countsTowardTotals(name)
    }

    /// Chart-ready samples for a time range, downsampled to at most `maxPoints`.
    func series(for range: GraphTimeRange, now: Date = .now, maxPoints: Int = 300) -> [BandwidthSample] {
        let source = range.seconds > Self.fineHistoryDuration ? minuteSamples + [currentMinuteSample].compactMap(\.self) : samples
        return source.downsampled(in: range.domain(endingAt: now), maxPoints: maxPoints)
    }

    // MARK: - Sampling

    private func startSampling() {
        samplingTask?.cancel()
        samplingTask = Task { [weak self] in
            var deadline = ContinuousClock.now
            while !Task.isCancelled {
                guard let interval = self?.settings.samplingDuration else { return }
                do {
                    try await Sampling.sleep(untilNext: &deadline, every: interval)
                } catch {
                    return
                }
                guard let reader = self?.reader else { return }
                let snapshot = await reader.readInBackground()
                guard !Task.isCancelled else { return }
                self?.process(snapshot)
            }
        }
    }

    private func suspendSampling() {
        samplingTask?.cancel()
        samplingTask = nil
        previous = nil
        downloadRate = 0
        uploadRate = 0
        interfaceRates = [:]
        flushMinute()
        usageStore.flush()
    }

    private func process(_ snapshot: CountersSnapshot) {
        let interfaceNamesChanged = Set(snapshot.interfaces.keys) != Set(interfaceCounters.keys)
        interfaceCounters = snapshot.interfaces
        defer { previous = snapshot }

        if interfaceNamesChanged || ContinuousClock.now - lastInfoRefresh > Self.infoRefreshInterval {
            if interfaceNamesChanged { log.info("Interface set changed: \(snapshot.interfaces.keys.sorted())") }
            refreshInterfaceInfo(using: snapshot.interfaces)
        }

        guard let previous else { return }
        let elapsed = previous.timestamp.duration(to: snapshot.timestamp) / .seconds(1)
        guard elapsed > 0 else { return }

        // Don't attribute a whole gap's traffic (sleep, suspension) to one sample.
        guard elapsed <= settings.maximumSampleGap else {
            log.info("Skipping sample after \(elapsed)s gap")
            return
        }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        var rates: [String: BandwidthSample] = [:]
        rates.reserveCapacity(snapshot.interfaces.count)

        for (name, now) in snapshot.interfaces {
            // New interfaces have no baseline yet; they contribute from the next sample.
            guard let before = previous.interfaces[name], before.index == now.index else { continue }
            var bytesIn = Sampling.delta(from: before.bytesReceived, to: now.bytesReceived)
            var bytesOut = Sampling.delta(from: before.bytesSent, to: now.bytesSent)
            if Double(bytesIn) / elapsed > Self.implausibleRate || Double(bytesOut) / elapsed > Self.implausibleRate {
                log.info("Discarding implausible delta on \(name)")
                bytesIn = 0
                bytesOut = 0
            }

            rates[name] = BandwidthSample(
                date: snapshot.date,
                bytesInPerSecond: Double(bytesIn) / elapsed,
                bytesOutPerSecond: Double(bytesOut) / elapsed
            )
            if isMeasured(name) {
                totalIn += bytesIn
                totalOut += bytesOut
            }
        }
        interfaceRates = rates

        sessionReceived += totalIn
        sessionSent += totalOut
        measuredDuration += elapsed
        usageStore.record(received: totalIn, sent: totalOut, at: snapshot.date)

        let sample = BandwidthSample(
            date: snapshot.date,
            bytesInPerSecond: Double(totalIn) / elapsed,
            bytesOutPerSecond: Double(totalOut) / elapsed
        )
        appendSample(sample)

        if sample.bytesInPerSecond > peakDownload { peakDownload = sample.bytesInPerSecond }
        if sample.bytesOutPerSecond > peakUpload { peakUpload = sample.bytesOutPerSecond }

        displayAccumulator.add(bytesIn: totalIn, bytesOut: totalOut, seconds: elapsed)
        if displayAccumulator.seconds >= settings.effectiveUpdateInterval * 0.95 {
            downloadRate = displayAccumulator.rateIn
            uploadRate = displayAccumulator.rateOut
            displayAccumulator = RateAccumulator()
        }

        log.debug("Sample ↓\(Int(sample.bytesInPerSecond)) B/s ↑\(Int(sample.bytesOutPerSecond)) B/s over \(elapsed)s")
    }

    private func appendSample(_ sample: BandwidthSample) {
        samples.append(sample)
        samples.trimHistory(before: sample.date.addingTimeInterval(-Self.fineHistoryDuration))

        let minute = Calendar.current.dateInterval(of: .minute, for: sample.date)?.start ?? sample.date
        if currentMinute != minute {
            flushMinute()
            currentMinute = minute
        }
        minuteAccumulator.add(bytesIn: UInt64(sample.bytesInPerSecond), bytesOut: UInt64(sample.bytesOutPerSecond), seconds: 1)
    }

    /// Closes the current minute bucket and appends it to the 24-hour history.
    private func flushMinute() {
        guard let sample = currentMinuteSample else { return }
        minuteSamples.append(sample)
        minuteAccumulator = RateAccumulator()
        currentMinute = nil
        minuteSamples.trimHistory(before: sample.date.addingTimeInterval(-Self.coarseHistoryDuration))
    }

    /// The in-progress minute, so the 24-hour graph reaches the present.
    private var currentMinuteSample: BandwidthSample? {
        guard let currentMinute, minuteAccumulator.seconds > 0 else { return nil }
        return BandwidthSample(date: currentMinute, bytesInPerSecond: minuteAccumulator.rateIn, bytesOutPerSecond: minuteAccumulator.rateOut)
    }

    // MARK: - Interface information

    private func refreshInterfaceInfo(using counters: [String: InterfaceCounters]) {
        lastInfoRefresh = .now
        infoTask?.cancel()
        infoTask = Task { [weak self, infoProvider] in
            async let info = infoProvider.interfaces(for: counters)
            async let primary = infoProvider.primaryInterfaceName()
            let (interfaces, primaryName) = await (info, primary)
            guard !Task.isCancelled, let self else { return }
            if self.interfaces != interfaces { self.interfaces = interfaces }
            if let primaryName, self.primaryInterfaceName != primaryName {
                self.log.info("Primary interface is now \(primaryName)")
                self.primaryInterfaceName = primaryName
            }
        }
    }

    // MARK: - Connectivity

    private func observePath() {
        let updates = Self.pathUpdates()
        pathTask = Task { [weak self] in
            for await state in updates {
                self?.apply(state)
            }
        }
    }

    private func apply(_ path: PathState) {
        let newStatus = path.status
        if newStatus != status {
            log.info("Connection status: \(newStatus.localizedName)")
            if newStatus == .connected {
                connectedSince = .now
            } else if newStatus == .disconnected {
                connectedSince = nil
            }
            status = newStatus
        }
        if newStatus == .disconnected {
            primaryInterfaceName = nil
        } else if let first = path.interfaceNames.first, primaryInterfaceName == nil {
            primaryInterfaceName = first
        }
        // Addresses and the primary interface usually change with the path; re-read them.
        refreshInterfaceInfo(using: interfaceCounters.isEmpty ? reader.read().interfaces : interfaceCounters)
    }

    /// Sendable summary of an `NWPath`.
    private nonisolated struct PathState: Sendable {
        let status: ConnectionStatus
        let interfaceNames: [String]

        init(_ path: NWPath) {
            switch path.status {
            case .satisfied: status = .connected
            case .unsatisfied: status = .disconnected
            case .requiresConnection: status = .requiresConnection
            @unknown default: status = .unknown
            }
            interfaceNames = path.availableInterfaces.filter { $0.type != .loopback }.map(\.name)
        }
    }

    /// Bridges `NWPathMonitor` callbacks (delivered on a private queue) into an async sequence.
    private nonisolated static func pathUpdates() -> AsyncStream<PathState> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                continuation.yield(PathState(path))
            }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "NetworkMonitor.path", qos: .utility))
        }
    }

    // MARK: - Sleep and wake

    private func handleSleep() {
        log.info("System will sleep")
        resumeAfterWake = isRunning
        if isRunning { suspendSampling() }
    }

    private func handleWake() {
        log.info("System did wake")
        guard resumeAfterWake, isRunning else { return }
        resumeAfterWake = false
        // The first post-wake read becomes the new baseline, so traffic during sleep isn't shown as a spike.
        previous = nil
        displayAccumulator = RateAccumulator()
        startSampling()
        refreshInterfaceInfo(using: reader.read().interfaces)
    }
}

/// Accumulates bytes over time to compute an average rate.
private nonisolated struct RateAccumulator {
    var bytesIn: Double = 0
    var bytesOut: Double = 0
    var seconds: Double = 0

    mutating func add(bytesIn: UInt64, bytesOut: UInt64, seconds: Double) {
        self.bytesIn += Double(bytesIn)
        self.bytesOut += Double(bytesOut)
        self.seconds += seconds
    }

    var rateIn: Double { seconds > 0 ? bytesIn / seconds : 0 }
    var rateOut: Double { seconds > 0 ? bytesOut / seconds : 0 }
}
