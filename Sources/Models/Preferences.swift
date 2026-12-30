import Foundation

/// What the menu bar item shows.
nonisolated enum MenuBarDisplayMode: String, CaseIterable, Identifiable, Sendable {
    /// Raw value kept from the earlier live-graph mode so existing choices carry over.
    case icon = "graph"
    /// Raw value kept from the earlier "download and upload" mode so existing choices carry over.
    case numbers = "downloadAndUpload"

    var id: Self { self }

    var localizedName: String {
        switch self {
        case .icon: String(localized: "Icon", comment: "Menu bar display mode: static app icon")
        case .numbers: String(localized: "Numbers", comment: "Menu bar display mode: download and upload speeds")
        }
    }
}

/// Whether rates are shown in bytes or bits per second.
nonisolated enum SpeedUnit: String, CaseIterable, Identifiable, Sendable {
    case bytes
    case bits

    var id: Self { self }

    var localizedName: String {
        switch self {
        case .bytes: String(localized: "Bytes per Second (MB/s)", comment: "Speed unit option")
        case .bits: String(localized: "Bits per Second (Mbps)", comment: "Speed unit option")
        }
    }
}

nonisolated enum AppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: Self { self }

    var localizedName: String {
        switch self {
        case .system: String(localized: "Follow System", comment: "Appearance option")
        case .light: String(localized: "Light", comment: "Appearance option")
        case .dark: String(localized: "Dark", comment: "Appearance option")
        }
    }
}

nonisolated enum ChartStyle: String, CaseIterable, Identifiable, Sendable {
    case area
    case line

    var id: Self { self }

    var localizedName: String {
        switch self {
        case .area: String(localized: "Area", comment: "Graph style option")
        case .line: String(localized: "Line", comment: "Graph style option")
        }
    }
}

/// How long hourly usage records are kept.
nonisolated enum RetentionPeriod: Int, CaseIterable, Identifiable, Sendable {
    case days30 = 30
    case days90 = 90
    case year = 365
    case years2 = 730
    case forever = 0

    var id: Self { self }

    var localizedName: String {
        switch self {
        case .days30: String(localized: "30 Days", comment: "Retention option")
        case .days90: String(localized: "90 Days", comment: "Retention option")
        case .year: String(localized: "1 Year", comment: "Retention option")
        case .years2: String(localized: "2 Years", comment: "Retention option")
        case .forever: String(localized: "Forever", comment: "Retention option")
        }
    }
}

/// Visible window for throughput graphs.
nonisolated enum GraphTimeRange: Int, CaseIterable, Identifiable, Sendable {
    case minute = 60
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case hour = 3600
    case day = 86400

    var id: Self { self }
    var seconds: TimeInterval { TimeInterval(rawValue) }

    /// The visible window of a graph whose right edge is `now`.
    func domain(endingAt now: Date) -> ClosedRange<Date> {
        now.addingTimeInterval(-seconds)...now
    }

    var localizedName: String {
        switch self {
        case .minute: String(localized: "1 Min", comment: "Graph time range")
        case .fiveMinutes: String(localized: "5 Min", comment: "Graph time range")
        case .fifteenMinutes: String(localized: "15 Min", comment: "Graph time range")
        case .hour: String(localized: "1 Hour", comment: "Graph time range")
        case .day: String(localized: "24 Hours", comment: "Graph time range")
        }
    }
}

/// Period selector for the Data Usage screen.
nonisolated enum UsagePeriod: String, CaseIterable, Identifiable, Sendable {
    case today
    case yesterday
    case last7Days
    case last30Days
    case thisMonth
    case custom

    var id: Self { self }

    var localizedName: String {
        switch self {
        case .today: String(localized: "Today", comment: "Usage period")
        case .yesterday: String(localized: "Yesterday", comment: "Usage period")
        case .last7Days: String(localized: "Last 7 Days", comment: "Usage period")
        case .last30Days: String(localized: "Last 30 Days", comment: "Usage period")
        case .thisMonth: String(localized: "This Month", comment: "Usage period")
        case .custom: String(localized: "Custom Range", comment: "Usage period")
        }
    }

    /// The date interval for this period. `custom` uses the supplied bounds (inclusive days).
    func interval(now: Date = .now, customStart: Date, customEnd: Date, calendar: Calendar = .current) -> DateInterval {
        let startOfToday = calendar.startOfDay(for: now)
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now
        switch self {
        case .today:
            return DateInterval(start: startOfToday, end: startOfTomorrow)
        case .yesterday:
            let start = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
            return DateInterval(start: start, end: startOfToday)
        case .last7Days:
            let start = calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday
            return DateInterval(start: start, end: startOfTomorrow)
        case .last30Days:
            let start = calendar.date(byAdding: .day, value: -29, to: startOfToday) ?? startOfToday
            return DateInterval(start: start, end: startOfTomorrow)
        case .thisMonth:
            let month = calendar.dateInterval(of: .month, for: now) ?? DateInterval(start: startOfToday, end: startOfTomorrow)
            return month
        case .custom:
            let start = calendar.startOfDay(for: min(customStart, customEnd))
            let endDay = calendar.startOfDay(for: max(customStart, customEnd))
            let end = calendar.date(byAdding: .day, value: 1, to: endDay) ?? endDay
            return DateInterval(start: start, end: end)
        }
    }
}
