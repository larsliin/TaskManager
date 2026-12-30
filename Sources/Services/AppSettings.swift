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
    }

    /// Display refresh choices (seconds).
    static let updateIntervalOptions: [Double] = [1, 2, 5]
    /// Sampling choices (seconds).
    static let samplingIntervalOptions: [Double] = [0.5, 1, 2, 5]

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
    }

    private static func validated(_ value: Double, in options: [Double]) -> Double {
        options.contains(value) ? value : 1
    }
}
