import Foundation
import Observation

/// User preferences, persisted in `UserDefaults` and observable by SwiftUI and the monitor.
@Observable
final class AppSettings {
    private enum Key {
        static let startMonitoringAutomatically = "startMonitoringAutomatically"
        static let openWindowAtLaunch = "openWindowAtLaunch"
        static let menuBarDisplay = "menuBarDisplay"
        static let menuBarPrecision = "menuBarPrecision"
        static let menuBarShowsCPU = "menuBarShowsCPU"
        static let speedUnit = "speedUnit"
        static let updateInterval = "updateInterval"
        static let samplingInterval = "samplingInterval"
        static let appearance = "appearance"
        static let chartStyle = "chartStyle"
        static let smoothsCharts = "smoothsCharts"
        static let showsChartGrid = "showsChartGrid"
        static let retention = "retention"
        static let preferredInterface = "preferredInterface"
        static let diagnosticLogging = "diagnosticLogging"
        static let storageScanDepth = "storageScanDepth"
        static let storageScanFrequency = "storageScanFrequency"
        static let storageIncludesExternalVolumes = "storageIncludesExternalVolumes"
        static let storageExcludedFolders = "storageExcludedFolders"
        static let storageExcludedVolumes = "storageExcludedVolumes"
        static let storageScansAppContainers = "storageScansAppContainers"
        static let storageHistoryRetention = "storageHistoryRetention"
        static let storageSnapshotInterval = "storageSnapshotInterval"
        static let storageUnitBase = "storageUnitBase"
        static let storageUnitScale = "storageUnitScale"
        static let storageShowsDeveloperCategory = "storageShowsDeveloperCategory"
        static let showsMemory = "showsMemory"
        static let lowStorageThreshold = "lowStorageThreshold"
        static let notifiesMemoryPressure = "notifiesMemoryPressure"
        static let notifiesStorageGrowth = "notifiesStorageGrowth"
        static let storageGrowthThreshold = "storageGrowthThreshold"
    }

    /// Display refresh choices (seconds).
    static let updateIntervalOptions: [Double] = [1, 2, 5]
    /// Sampling choices (seconds).
    static let samplingIntervalOptions: [Double] = [0.5, 1, 2, 5]
    /// Folder levels below each scanned location whose sizes are kept for the Explorer.
    static let storageScanDepthOptions = [2, 3, 4, 5, 6]
    /// Low-space warning thresholds (percent of capacity available).
    static let lowStorageThresholdOptions = [5, 10, 15, 20]
    /// Growth warning thresholds (GB per 24 hours).
    static let storageGrowthThresholdOptions = [5, 10, 20, 50]

    @ObservationIgnored private let defaults: UserDefaults

    var startMonitoringAutomatically: Bool { didSet { defaults.set(startMonitoringAutomatically, forKey: Key.startMonitoringAutomatically) } }
    var openWindowAtLaunch: Bool { didSet { defaults.set(openWindowAtLaunch, forKey: Key.openWindowAtLaunch) } }
    var menuBarDisplay: MenuBarDisplayMode { didSet { defaults.set(menuBarDisplay.rawValue, forKey: Key.menuBarDisplay) } }
    /// Fraction digits for menu bar values (0–2).
    var menuBarPrecision: Int { didSet { defaults.set(menuBarPrecision, forKey: Key.menuBarPrecision) } }
    /// Whether the menu bar item also shows total CPU usage.
    var menuBarShowsCPU: Bool { didSet { defaults.set(menuBarShowsCPU, forKey: Key.menuBarShowsCPU) } }
    var speedUnit: SpeedUnit { didSet { defaults.set(speedUnit.rawValue, forKey: Key.speedUnit) } }
    /// How often displayed speeds refresh, in seconds.
    var updateInterval: Double { didSet { defaults.set(updateInterval, forKey: Key.updateInterval) } }
    /// How often counters are sampled, in seconds.
    var samplingInterval: Double { didSet { defaults.set(samplingInterval, forKey: Key.samplingInterval) } }
    var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) } }
    var chartStyle: ChartStyle { didSet { defaults.set(chartStyle.rawValue, forKey: Key.chartStyle) } }
    var smoothsCharts: Bool { didSet { defaults.set(smoothsCharts, forKey: Key.smoothsCharts) } }
    var showsChartGrid: Bool { didSet { defaults.set(showsChartGrid, forKey: Key.showsChartGrid) } }
    var retention: RetentionPeriod { didSet { defaults.set(retention.rawValue, forKey: Key.retention) } }
    /// BSD name of the interface to measure, or `nil` to sum all physical interfaces.
    var preferredInterface: String? { didSet { defaults.set(preferredInterface, forKey: Key.preferredInterface) } }
    var diagnosticLogging: Bool { didSet { defaults.set(diagnosticLogging, forKey: Key.diagnosticLogging) } }

    // MARK: Storage

    var storageScanDepth: Int { didSet { defaults.set(storageScanDepth, forKey: Key.storageScanDepth) } }
    var storageScanFrequency: StorageScanFrequency { didSet { defaults.set(storageScanFrequency.rawValue, forKey: Key.storageScanFrequency) } }
    /// Also analyze mounted external volumes (Largest Files and Explorer sizes).
    var storageIncludesExternalVolumes: Bool { didSet { defaults.set(storageIncludesExternalVolumes, forKey: Key.storageIncludesExternalVolumes) } }
    /// Folder paths never scanned.
    var storageExcludedFolders: [String] { didSet { defaults.set(storageExcludedFolders, forKey: Key.storageExcludedFolders) } }
    /// Mount points of volumes never scanned.
    var storageExcludedVolumes: [String] { didSet { defaults.set(storageExcludedVolumes, forKey: Key.storageExcludedVolumes) } }
    /// Scan other apps' data containers (macOS asks for permission when these are read).
    var storageScansAppContainers: Bool { didSet { defaults.set(storageScansAppContainers, forKey: Key.storageScansAppContainers) } }
    var storageHistoryRetention: StorageHistoryRetention { didSet { defaults.set(storageHistoryRetention.rawValue, forKey: Key.storageHistoryRetention) } }
    var storageSnapshotInterval: StorageSnapshotInterval { didSet { defaults.set(storageSnapshotInterval.rawValue, forKey: Key.storageSnapshotInterval) } }
    var storageUnitBase: StorageUnitBase { didSet { defaults.set(storageUnitBase.rawValue, forKey: Key.storageUnitBase) } }
    var storageUnitScale: StorageUnitScale { didSet { defaults.set(storageUnitScale.rawValue, forKey: Key.storageUnitScale) } }
    /// Shows developer files as their own category; otherwise they count as Other User Data.
    var storageShowsDeveloperCategory: Bool { didSet { defaults.set(storageShowsDeveloperCategory, forKey: Key.storageShowsDeveloperCategory) } }
    /// Shows the Memory section in the sidebar.
    var showsMemory: Bool { didSet { defaults.set(showsMemory, forKey: Key.showsMemory) } }
    /// Warn when less than this percentage of the startup disk is available.
    var lowStorageThreshold: Int { didSet { defaults.set(lowStorageThreshold, forKey: Key.lowStorageThreshold) } }
    var notifiesMemoryPressure: Bool { didSet { defaults.set(notifiesMemoryPressure, forKey: Key.notifiesMemoryPressure) } }
    var notifiesStorageGrowth: Bool { didSet { defaults.set(notifiesStorageGrowth, forKey: Key.notifiesStorageGrowth) } }
    /// Warn when used storage grows by more than this many GB within 24 hours.
    var storageGrowthThreshold: Int { didSet { defaults.set(storageGrowthThreshold, forKey: Key.storageGrowthThreshold) } }

    /// Formatter for storage sizes, in the user's chosen units.
    var storageFormatter: StorageFormatter { StorageFormatter(base: storageUnitBase, scale: storageUnitScale) }

    /// Formatter for memory sizes. RAM is specified in binary units, so memory always uses them
    /// (GiB), which keeps e.g. 16 GiB of RAM from reading as "17.2 GB".
    var memoryFormatter: StorageFormatter { StorageFormatter(base: .binary, scale: storageUnitScale) }

    /// The interval at which displayed values refresh; never faster than sampling.
    var effectiveUpdateInterval: Double { max(updateInterval, samplingInterval) }

    var samplingDuration: Duration { .seconds(samplingInterval) }

    /// Longest plausible gap between two samples. A longer one means sleep, suspension or a
    /// stalled loop; monitors then restart their baseline rather than averaging over the gap.
    var maximumSampleGap: TimeInterval { max(samplingInterval * 4, 10) }

    /// Formatter for speeds shown in the app, in the user's chosen unit.
    var rateFormatter: RateFormatter { RateFormatter(unit: speedUnit) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.startMonitoringAutomatically: true,
            Key.openWindowAtLaunch: true,
            Key.menuBarDisplay: MenuBarDisplayMode.icon.rawValue,
            Key.menuBarPrecision: 1,
            Key.menuBarShowsCPU: false,
            Key.speedUnit: SpeedUnit.bytes.rawValue,
            Key.updateInterval: 1.0,
            Key.samplingInterval: 1.0,
            Key.appearance: AppearanceMode.system.rawValue,
            Key.chartStyle: ChartStyle.area.rawValue,
            Key.smoothsCharts: true,
            Key.showsChartGrid: true,
            Key.retention: RetentionPeriod.year.rawValue,
            Key.diagnosticLogging: false,
            Key.storageScanDepth: 3,
            Key.storageScanFrequency: StorageScanFrequency.manual.rawValue,
            Key.storageIncludesExternalVolumes: false,
            Key.storageScansAppContainers: false,
            Key.storageHistoryRetention: StorageHistoryRetention.days90.rawValue,
            Key.storageSnapshotInterval: StorageSnapshotInterval.hour.rawValue,
            Key.storageUnitBase: StorageUnitBase.decimal.rawValue,
            Key.storageUnitScale: StorageUnitScale.automatic.rawValue,
            Key.storageShowsDeveloperCategory: true,
            Key.showsMemory: true,
            Key.lowStorageThreshold: 10,
            Key.notifiesMemoryPressure: false,
            Key.notifiesStorageGrowth: false,
            Key.storageGrowthThreshold: 10,
        ])

        startMonitoringAutomatically = defaults.bool(forKey: Key.startMonitoringAutomatically)
        openWindowAtLaunch = defaults.bool(forKey: Key.openWindowAtLaunch)
        menuBarDisplay = MenuBarDisplayMode(rawValue: defaults.string(forKey: Key.menuBarDisplay) ?? "") ?? .icon
        menuBarPrecision = min(max(defaults.integer(forKey: Key.menuBarPrecision), 0), 2)
        menuBarShowsCPU = defaults.bool(forKey: Key.menuBarShowsCPU)
        speedUnit = SpeedUnit(rawValue: defaults.string(forKey: Key.speedUnit) ?? "") ?? .bytes
        updateInterval = Self.validated(defaults.double(forKey: Key.updateInterval), in: Self.updateIntervalOptions)
        samplingInterval = Self.validated(defaults.double(forKey: Key.samplingInterval), in: Self.samplingIntervalOptions)
        appearance = AppearanceMode(rawValue: defaults.string(forKey: Key.appearance) ?? "") ?? .system
        chartStyle = ChartStyle(rawValue: defaults.string(forKey: Key.chartStyle) ?? "") ?? .area
        smoothsCharts = defaults.bool(forKey: Key.smoothsCharts)
        showsChartGrid = defaults.bool(forKey: Key.showsChartGrid)
        retention = RetentionPeriod(rawValue: defaults.integer(forKey: Key.retention)) ?? .year
        preferredInterface = defaults.string(forKey: Key.preferredInterface)
        diagnosticLogging = defaults.bool(forKey: Key.diagnosticLogging)

        let depth = defaults.integer(forKey: Key.storageScanDepth)
        storageScanDepth = Self.storageScanDepthOptions.contains(depth) ? depth : 3
        storageScanFrequency = StorageScanFrequency(rawValue: defaults.string(forKey: Key.storageScanFrequency) ?? "") ?? .manual
        storageIncludesExternalVolumes = defaults.bool(forKey: Key.storageIncludesExternalVolumes)
        storageExcludedFolders = defaults.stringArray(forKey: Key.storageExcludedFolders) ?? []
        storageExcludedVolumes = defaults.stringArray(forKey: Key.storageExcludedVolumes) ?? []
        storageScansAppContainers = defaults.bool(forKey: Key.storageScansAppContainers)
        storageHistoryRetention = StorageHistoryRetention(rawValue: defaults.integer(forKey: Key.storageHistoryRetention)) ?? .days90
        storageSnapshotInterval = StorageSnapshotInterval(rawValue: defaults.integer(forKey: Key.storageSnapshotInterval)) ?? .hour
        storageUnitBase = StorageUnitBase(rawValue: defaults.string(forKey: Key.storageUnitBase) ?? "") ?? .decimal
        storageUnitScale = StorageUnitScale(rawValue: defaults.string(forKey: Key.storageUnitScale) ?? "") ?? .automatic
        storageShowsDeveloperCategory = defaults.bool(forKey: Key.storageShowsDeveloperCategory)
        showsMemory = defaults.bool(forKey: Key.showsMemory)
        let lowThreshold = defaults.integer(forKey: Key.lowStorageThreshold)
        lowStorageThreshold = Self.lowStorageThresholdOptions.contains(lowThreshold) ? lowThreshold : 10
        notifiesMemoryPressure = defaults.bool(forKey: Key.notifiesMemoryPressure)
        notifiesStorageGrowth = defaults.bool(forKey: Key.notifiesStorageGrowth)
        let growth = defaults.integer(forKey: Key.storageGrowthThreshold)
        storageGrowthThreshold = Self.storageGrowthThresholdOptions.contains(growth) ? growth : 10
    }

    private static func validated(_ value: Double, in options: [Double]) -> Double {
        options.contains(value) ? value : 1
    }
}
