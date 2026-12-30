import Foundation

/// How often a deep storage analysis runs automatically.
nonisolated enum StorageScanFrequency: String, CaseIterable, Identifiable, Sendable {
    case manual
    case daily
    case weekly

    var id: Self { self }

    var interval: TimeInterval? {
        switch self {
        case .manual: nil
        case .daily: 86_400
        case .weekly: 7 * 86_400
        }
    }

    var localizedName: String {
        switch self {
        case .manual: String(localized: "Only When Requested", comment: "Storage scan frequency")
        case .daily: String(localized: "Daily", comment: "Storage scan frequency")
        case .weekly: String(localized: "Weekly", comment: "Storage scan frequency")
        }
    }
}

/// How often a lightweight capacity snapshot is stored for Storage History.
nonisolated enum StorageSnapshotInterval: Int, CaseIterable, Identifiable, Sendable {
    case fifteenMinutes = 900
    case hour = 3600
    case sixHours = 21_600
    case day = 86_400

    var id: Self { self }
    var seconds: TimeInterval { TimeInterval(rawValue) }

    var localizedName: String {
        switch self {
        case .fifteenMinutes: String(localized: "Every 15 Minutes", comment: "Storage snapshot interval")
        case .hour: String(localized: "Hourly", comment: "Storage snapshot interval")
        case .sixHours: String(localized: "Every 6 Hours", comment: "Storage snapshot interval")
        case .day: String(localized: "Daily", comment: "Storage snapshot interval")
        }
    }
}

/// How long storage snapshots are kept.
nonisolated enum StorageHistoryRetention: Int, CaseIterable, Identifiable, Sendable {
    case days30 = 30
    case days90 = 90
    case year = 365

    var id: Self { self }

    var localizedName: String {
        switch self {
        case .days30: String(localized: "30 Days", comment: "Retention option")
        case .days90: String(localized: "90 Days", comment: "Retention option")
        case .year: String(localized: "1 Year", comment: "Retention option")
        }
    }
}

/// Decimal (1 GB = 1,000,000,000 bytes, as Finder shows) or binary (1 GiB = 1,073,741,824 bytes) units.
nonisolated enum StorageUnitBase: String, CaseIterable, Identifiable, Sendable {
    case decimal
    case binary

    var id: Self { self }

    var localizedName: String {
        switch self {
        case .decimal: String(localized: "Decimal (1 GB = 1000³ bytes, like Finder)", comment: "Storage unit base option")
        case .binary: String(localized: "Binary (1 GiB = 1024³ bytes)", comment: "Storage unit base option")
        }
    }
}

/// Whether large sizes switch to TB or always use GB.
nonisolated enum StorageUnitScale: String, CaseIterable, Identifiable, Sendable {
    case automatic
    case gigabytes

    var id: Self { self }

    var localizedName: String {
        switch self {
        case .automatic: String(localized: "Automatic (MB, GB or TB)", comment: "Storage unit scale option")
        case .gigabytes: String(localized: "Always GB", comment: "Storage unit scale option")
        }
    }
}

/// Time ranges for Storage History.
nonisolated enum StorageHistoryRange: Int, CaseIterable, Identifiable, Sendable {
    case day = 1
    case week = 7
    case month = 30
    case quarter = 90

    var id: Self { self }
    var seconds: TimeInterval { TimeInterval(rawValue) * 86_400 }

    var localizedName: String {
        switch self {
        case .day: String(localized: "24 Hours", comment: "Storage history range")
        case .week: String(localized: "7 Days", comment: "Storage history range")
        case .month: String(localized: "30 Days", comment: "Storage history range")
        case .quarter: String(localized: "90 Days", comment: "Storage history range")
        }
    }
}
