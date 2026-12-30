import Foundation
import SwiftData

/// A stored measurement of the startup disk, for Storage History.
///
/// Capacity figures come from cheap volume queries and are recorded on a schedule. Category
/// figures are only known after a deep analysis, so they are `nil` in routine snapshots.
@Model
final class StorageSnapshotRecord {
    @Attribute(.unique) var date: Date
    var capacity: Int64
    var used: Int64
    var available: Int64
    var purgeable: Int64
    var applications: Int64?
    var userData: Int64?
    var developer: Int64?
    var system: Int64?

    init(date: Date, capacity: Int64, used: Int64, available: Int64, purgeable: Int64,
         applications: Int64? = nil, userData: Int64? = nil, developer: Int64? = nil, system: Int64? = nil) {
        self.date = date
        self.capacity = capacity
        self.used = used
        self.available = available
        self.purgeable = purgeable
        self.applications = applications
        self.userData = userData
        self.developer = developer
        self.system = system
    }
}

/// A plain value copy of `StorageSnapshotRecord` for charts.
nonisolated struct StoragePoint: Sendable, Hashable, Identifiable {
    let date: Date
    let capacity: Int64
    let used: Int64
    let available: Int64
    let purgeable: Int64
    var applications: Int64?
    var userData: Int64?
    var developer: Int64?
    var system: Int64?

    var id: Date { date }
    var hasCategories: Bool { applications != nil }
}

/// The measures tracked in Storage History.
nonisolated enum StorageHistoryMetric: String, CaseIterable, Identifiable, Sendable {
    case used
    case available
    case applications
    case userData
    case developer
    case system

    var id: Self { self }

    /// Measured by every snapshot (rather than only by deep analyses).
    var isLive: Bool { self == .used || self == .available }

    var localizedName: String {
        switch self {
        case .used: String(localized: "Used", comment: "Storage history metric")
        case .available: String(localized: "Available", comment: "Storage history metric")
        case .applications: String(localized: "Applications", comment: "Storage history metric")
        case .userData: String(localized: "User Data", comment: "Storage history metric: documents, media and other user files")
        case .developer: String(localized: "Developer", comment: "Storage history metric")
        case .system: String(localized: "macOS & System", comment: "Storage history metric")
        }
    }

    func value(of point: StoragePoint) -> Int64? {
        switch self {
        case .used: point.used
        case .available: point.available
        case .applications: point.applications
        case .userData: point.userData
        case .developer: point.developer
        case .system: point.system
        }
    }
}
