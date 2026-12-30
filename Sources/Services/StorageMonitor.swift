import AppKit
import Foundation
import Observation

/// The storage monitoring engine, owned by `AppEnvironment`.
///
/// Live monitoring and deep analysis are kept apart:
/// - Live: the startup volume's capacity is read once a minute (a cheap volume query), which
///   feeds the overview, warnings and the scheduled history snapshots.
/// - Devices: disks, APFS containers and volumes are inspected on demand and when volumes mount
///   or unmount.
/// - Analysis: a deep scan of the file system runs only when the user asks for it, or on the
///   user's schedule once a first analysis exists. Its result is cached on disk.
@Observable
final class StorageMonitor {
    // MARK: Live values

    private(set) var isRunning = false
    private(set) var capacity: CapacityReading?
    private(set) var devices = StorageDevicesSnapshot.empty
    private(set) var isLoadingDevices = false

    // MARK: Analysis

    private(set) var scanResult: StorageScanResult?
    private(set) var scanProgress: StorageScanProgress?
    var isScanning: Bool { scanProgress != nil }

    // MARK: Navigation between storage views

    /// The category the Categories view should show (set when navigating from the overview).
    var focusedCategory: StorageCategory = .system
    /// A folder the Explorer should open (set by "Show in Explorer").
    var explorerRequestedPath: String?

    // MARK: Dependencies & internals

    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored let history: StorageHistoryService
    @ObservationIgnored private let log: DiagnosticLog
    @ObservationIgnored private let service = StorageDeviceService()
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var lastSnapshotDate: Date?
    /// Folder sizes measured by the Explorer this session.
    @ObservationIgnored private var measuredFolders: [String: DirectorySummary] = [:]

    /// Called after every live update (for warnings).
    @ObservationIgnored var onUpdate: (() -> Void)?

    static let liveInterval: Duration = .seconds(60)

    init(settings: AppSettings, history: StorageHistoryService, log: DiagnosticLog) {
        self.settings = settings
        self.history = history
        self.log = log
        capacity = service.readCapacity()
        lastSnapshotDate = history.lastSnapshotDate
        observeWorkspace()
        Task { [weak self] in
            let cached = await Self.loadCachedResult()
            guard let self, self.scanResult == nil else { return }
            self.scanResult = cached
        }
    }

    // MARK: - Control

    func start() {
        guard !isRunning else { return }
        isRunning = true
        log.info("Storage monitoring started")
        loopTask = Task { [weak self] in
            await self?.refreshDevices()
            var deadline = ContinuousClock.now
            while !Task.isCancelled {
                await self?.liveUpdate()
                guard self != nil else { return }
                do {
                    try await Sampling.sleep(untilNext: &deadline, every: Self.liveInterval)
                } catch {
                    return
                }
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        loopTask?.cancel()
        loopTask = nil
        log.info("Storage monitoring stopped")
    }

    /// Re-reads capacity now (e.g. when a storage view appears).
    func refreshCapacity() async {
        if let reading = await service.readCapacityInBackground() {
            capacity = reading
        }
    }

    func refreshDevices() async {
        guard !isLoadingDevices else { return }
        isLoadingDevices = true
        devices = await service.readDevices()
        isLoadingDevices = false
    }

    // MARK: - Analysis

    /// Starts a deep analysis (no-op while one is running).
    func analyze() {
        guard scanTask == nil else { return }
        let options = StorageAnalysisOptions(
            recordDepth: settings.storageScanDepth,
            excludedFolders: settings.storageExcludedFolders,
            scansAppContainers: settings.storageScansAppContainers,
            externalVolumes: settings.storageIncludesExternalVolumes
                ? devices.userVisibleVolumes
                    .filter { $0.isExternal && $0.isLocal && $0.mountPoint != "/" }
                    .map(\.mountPoint)
                    .filter { !settings.storageExcludedVolumes.contains($0) }
                : []
        )
        scanProgress = StorageScanProgress(step: 0, stepCount: 1, itemCount: 0, currentPath: "", startDate: .now)
        log.info("Storage analysis started")

        let report: @Sendable (StorageScanProgress) -> Void = { [weak self] progress in
            guard let monitor = self else { return }
            Task { @MainActor in
                // Updates that arrive after the analysis ended are dropped.
                guard monitor.scanProgress != nil else { return }
                monitor.scanProgress = progress
            }
        }
        scanTask = Task { [weak self] in
            let result = await StorageAnalyzer(options: options).run(progress: report)
            guard let self else { return }
            self.scanTask = nil
            self.scanProgress = nil
            guard let result else {
                self.log.info("Storage analysis cancelled")
                return
            }
            self.log.info("Storage analysis finished in \(Int(result.duration)) s")
            self.scanResult = result
            self.measuredFolders.removeAll()
            await self.refreshCapacity()
            if let capacity = self.capacity {
                self.history.record(capacity, categories: self.segmentTotals(for: result))
                self.lastSnapshotDate = capacity.date
            }
            await Self.saveCachedResult(result)
            self.onUpdate?()
        }
    }

    func cancelAnalysis() {
        scanTask?.cancel()
    }

    // MARK: - Breakdown

    /// The startup disk divided into categories. Segments always add up to the capacity:
    /// whatever used space isn't measured is shown as unclassified System Data.
    func segments() -> [StorageSegment] {
        guard let capacity else { return [] }
        let used = capacity.used
        let container = devices.startupContainer

        var bytes: [StorageCategory: Int64] = [:]
        if let container {
            bytes[.system] = container.volumes.filter(\.role.isSystemRelated).reduce(0) { $0 + $1.capacityInUse }
            // Additional user volumes in the startup container.
            bytes[.otherIdentified] = container.volumes.filter { $0.role == .none || $0.role == .other }.reduce(0) { $0 + $1.capacityInUse }
        }
        if let scanResult {
            bytes[.system, default: 0] += scanResult.bytes(for: .system)
            for category in StorageCategory.scanned {
                bytes[category, default: 0] += scanResult.bytes(for: category)
            }
            if !settings.storageShowsDeveloperCategory {
                bytes[.otherIdentified, default: 0] += bytes[.developer] ?? 0
                bytes[.developer] = nil
            }
        }
        let identified = bytes.values.reduce(0, +)
        bytes[.unclassified] = max(used - identified, 0)
        bytes[.available] = capacity.available

        return StorageCategory.allCases.compactMap { category in
            guard let value = bytes[category] else { return nil }
            let fromAnalysis = StorageCategory.scanned.contains(category)
            return StorageSegment(category: category, bytes: value, isFromAnalysis: fromAnalysis)
        }
    }

    /// How much the measured categories exceed the used space (clones and compression are
    /// counted at full size by file-level measurement), if they do.
    func measuredExcess() -> Int64 {
        guard let capacity else { return 0 }
        let identified = segments().filter { $0.category != .unclassified && $0.category != .available }.reduce(0) { $0 + $1.bytes }
        return max(identified - capacity.used, 0)
    }

    private func segmentTotals(for result: StorageScanResult) -> StorageSegmentTotals {
        let systemVolumes = devices.startupContainer?.volumes.filter(\.role.isSystemRelated).reduce(0) { $0 + $1.capacityInUse } ?? 0
        return StorageSegmentTotals(
            applications: result.bytes(for: .applications),
            userData: result.bytes(for: .documents) + result.bytes(for: .media) + result.bytes(for: .otherIdentified),
            developer: result.bytes(for: .developer),
            system: systemVolumes + result.bytes(for: .system)
        )
    }

    // MARK: - Explorer cache

    /// A known size for a folder: measured this session, or from the last analysis.
    func cachedSummary(for path: String) -> DirectorySummary? {
        measuredFolders[path] ?? scanResult?.directories[path]
    }

    func storeMeasurement(_ summary: DirectorySummary, for path: String) {
        measuredFolders[path] = summary
    }

    func clearMeasurements(under path: String) {
        let prefix = path.hasSuffix("/") ? path : path + "/"
        measuredFolders = measuredFolders.filter { $0.key != path && !$0.key.hasPrefix(prefix) }
    }

    // MARK: - Live loop

    private func liveUpdate() async {
        await refreshCapacity()
        guard let capacity else { return }

        let interval = settings.storageSnapshotInterval.seconds
        if lastSnapshotDate.map({ capacity.date.timeIntervalSince($0) >= interval * 0.98 }) ?? true {
            history.record(capacity)
            lastSnapshotDate = capacity.date
            history.applyRetention(settings.storageHistoryRetention)
        }

        // Scheduled analyses only follow a first analysis the user started, so the permission
        // prompts for protected folders never appear unexpectedly.
        if let interval = settings.storageScanFrequency.interval, let scanResult,
           Date.now.timeIntervalSince(scanResult.date) >= interval, !isScanning {
            log.info("Starting scheduled storage analysis")
            analyze()
        }
        onUpdate?()
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification]
        observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    Task { await self.refreshDevices() }
                }
            }
        }
        observers += Sampling.observeSleepAndWake(
            onSleep: {},
            onWake: { [weak self] in
                // Volumes may have changed while asleep.
                guard let self else { return }
                Task {
                    await self.refreshDevices()
                    await self.refreshCapacity()
                }
            }
        )
    }

    // MARK: - Cache file

    private nonisolated static var cacheURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = base.appending(path: Bundle.main.bundleIdentifier ?? "TaskManager", directoryHint: .isDirectory)
        return folder.appending(path: "StorageAnalysis.json")
    }

    @concurrent
    private nonisolated static func loadCachedResult() async -> StorageScanResult? {
        guard let url = cacheURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(StorageScanResult.self, from: data)
    }

    @concurrent
    private nonisolated static func saveCachedResult(_ result: StorageScanResult) async {
        guard let url = cacheURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(result) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
