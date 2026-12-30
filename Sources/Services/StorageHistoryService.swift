import Foundation
import Observation
import SwiftData

/// Persists storage snapshots for Storage History, in its own SwiftData store (separate from the
/// network usage store).
@Observable
final class StorageHistoryService {
    /// Incremented whenever stored data changes, so views can re-query.
    private(set) var revision = 0

    @ObservationIgnored private let container: ModelContainer?
    @ObservationIgnored private var context: ModelContext? { container?.mainContext }
    @ObservationIgnored private let log: DiagnosticLog

    init(log: DiagnosticLog) {
        self.log = log
        let schema = Schema([StorageSnapshotRecord.self])
        do {
            container = try ModelContainer(for: schema, configurations: ModelConfiguration("StorageHistory", schema: schema))
        } catch {
            log.error("Could not open storage history: \(error.localizedDescription)")
            container = try? ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        }
    }

    // MARK: - Recording

    /// The most recent snapshot's date, used to schedule the next one.
    var lastSnapshotDate: Date? {
        guard let context else { return nil }
        var descriptor = FetchDescriptor<StorageSnapshotRecord>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor).first)?.date
    }

    /// Stores a capacity snapshot, with category totals when a deep analysis just finished.
    func record(_ capacity: CapacityReading, categories: StorageSegmentTotals? = nil) {
        guard let context else { return }
        context.insert(StorageSnapshotRecord(
            date: capacity.date,
            capacity: capacity.total,
            used: capacity.used,
            available: capacity.available,
            purgeable: capacity.purgeable,
            applications: categories?.applications,
            userData: categories?.userData,
            developer: categories?.developer,
            system: categories?.system
        ))
        save("Recorded storage snapshot")
    }

    // MARK: - Queries

    /// Snapshots in a range, oldest first, thinned to at most `maxPoints` (keeping every
    /// snapshot that carries category totals).
    func points(in range: StorageHistoryRange, now: Date = .now, maxPoints: Int = 400) -> [StoragePoint] {
        let start = now.addingTimeInterval(-range.seconds)
        return points(from: start, maxPoints: maxPoints)
    }

    func points(from start: Date, maxPoints: Int = 400) -> [StoragePoint] {
        guard let context else { return [] }
        let descriptor = FetchDescriptor<StorageSnapshotRecord>(
            predicate: #Predicate { $0.date >= start },
            sortBy: [SortDescriptor(\.date)]
        )
        let records = (try? context.fetch(descriptor)) ?? []
        let all = records.map { Self.point($0) }
        guard all.count > maxPoints, maxPoints > 1 else { return all }
        let stride = Double(all.count) / Double(maxPoints)
        var thinned: [StoragePoint] = []
        thinned.reserveCapacity(maxPoints + 16)
        var next = 0.0
        for (index, point) in all.enumerated() {
            if Double(index) >= next || point.hasCategories || index == all.count - 1 {
                thinned.append(point)
                if Double(index) >= next { next += stride }
            }
        }
        return thinned
    }

    /// Snapshots that carry category totals (recorded after deep analyses), oldest first.
    func analyzedPoints() -> [StoragePoint] {
        guard let context else { return [] }
        let descriptor = FetchDescriptor<StorageSnapshotRecord>(
            predicate: #Predicate { $0.applications != nil },
            sortBy: [SortDescriptor(\.date)]
        )
        return ((try? context.fetch(descriptor)) ?? []).map { Self.point($0) }
    }

    /// The snapshot closest to (at or before) `date`.
    func point(atOrBefore date: Date) -> StoragePoint? {
        guard let context else { return nil }
        var descriptor = FetchDescriptor<StorageSnapshotRecord>(
            predicate: #Predicate { $0.date <= date },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor).first).flatMap { $0 }.map { Self.point($0) }
    }

    var firstRecordDate: Date? {
        guard let context else { return nil }
        var descriptor = FetchDescriptor<StorageSnapshotRecord>(sortBy: [SortDescriptor(\.date)])
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor).first)?.date
    }

    // MARK: - Maintenance

    func applyRetention(_ retention: StorageHistoryRetention) {
        guard let context, let cutoff = Calendar.current.date(byAdding: .day, value: -retention.rawValue, to: .now) else { return }
        do {
            try context.delete(model: StorageSnapshotRecord.self, where: #Predicate { $0.date < cutoff })
            save("Applied storage history retention")
        } catch {
            log.error("Storage history retention failed: \(error.localizedDescription)")
        }
    }

    func clearAll() {
        guard let context else { return }
        do {
            try context.delete(model: StorageSnapshotRecord.self)
            save("Cleared storage history")
        } catch {
            log.error("Clearing storage history failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Helpers

    private func save(_ message: String) {
        do {
            try context?.save()
            revision += 1
            log.debug(message)
        } catch {
            log.error("Saving storage history failed: \(error.localizedDescription)")
        }
    }

    private static func point(_ record: StorageSnapshotRecord) -> StoragePoint {
        StoragePoint(
            date: record.date,
            capacity: record.capacity,
            used: record.used,
            available: record.available,
            purgeable: record.purgeable,
            applications: record.applications,
            userData: record.userData,
            developer: record.developer,
            system: record.system
        )
    }
}

/// Category totals stored with a snapshot after a deep analysis.
nonisolated struct StorageSegmentTotals: Sendable, Hashable {
    var applications: Int64
    var userData: Int64
    var developer: Int64
    var system: Int64
}
