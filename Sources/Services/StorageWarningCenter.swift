import Foundation
import Observation
import UserNotifications

/// A storage or memory condition worth pointing out.
nonisolated struct StorageWarning: Sendable, Hashable, Identifiable {
    enum Kind: String, Sendable, Hashable {
        case lowDiskSpace
        case rapidGrowth
        case largeTemporaryData
        case highMemoryPressure
        case increasingSwap
    }

    /// Where "Show" leads.
    enum Destination: Sendable, Hashable {
        case storage
        case largestFiles
        case storageHistory
        case categories(StorageCategory)
        case memory
        case memoryProcesses
    }

    let kind: Kind
    let title: String
    let message: String
    let systemImage: String
    let destination: Destination

    var id: Kind { kind }

    var isMemoryRelated: Bool { kind == .highMemoryPressure || kind == .increasingSwap }
}

/// Evaluates storage and memory warnings against the user's thresholds, and posts (rate-limited,
/// opt-in) notifications for memory pressure and storage growth. Warnings only inform; nothing
/// is ever cleaned up automatically.
@Observable
final class StorageWarningCenter {
    private(set) var warnings: [StorageWarning] = []

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let storage: StorageMonitor
    @ObservationIgnored private let memory: MemoryMonitor
    @ObservationIgnored private let log: DiagnosticLog
    @ObservationIgnored private var lastNotified: [StorageWarning.Kind: Date] = [:]

    /// The same kind of notification is posted at most this often.
    static let notificationInterval: TimeInterval = 6 * 3600
    /// Temporary files above this size are pointed out.
    static let temporaryDataThreshold: Int64 = 10_000_000_000

    init(settings: AppSettings, storage: StorageMonitor, memory: MemoryMonitor, log: DiagnosticLog) {
        self.settings = settings
        self.storage = storage
        self.memory = memory
        self.log = log
        storage.onUpdate = { [weak self] in self?.evaluate() }
        memory.onPressureChange = { [weak self] level in self?.memoryPressureChanged(level) }
    }

    func evaluate() {
        var found: [StorageWarning] = []
        let formatter = settings.storageFormatter

        if let capacity = storage.capacity, capacity.total > 0,
           capacity.availableFraction * 100 < Double(settings.lowStorageThreshold) {
            found.append(StorageWarning(
                kind: .lowDiskSpace,
                title: String(localized: "Startup Disk Almost Full", comment: "Storage warning title"),
                message: String(localized: "Only \(formatter.string(capacity.available)) (\(capacity.availableFraction.formattedPercent())) is available. Low space can slow down your Mac and prevent updates.", comment: "Storage warning message"),
                systemImage: "externaldrive.badge.exclamationmark",
                destination: .largestFiles
            ))
        }

        if let growth = dailyGrowth(), growth >= Int64(settings.storageGrowthThreshold) * 1_000_000_000 {
            found.append(StorageWarning(
                kind: .rapidGrowth,
                title: String(localized: "Storage Growing Quickly", comment: "Storage warning title"),
                message: String(localized: "Used space grew by \(formatter.string(growth)) in the last 24 hours.", comment: "Storage warning message"),
                systemImage: "chart.line.uptrend.xyaxis",
                destination: .storageHistory
            ))
            notify(.rapidGrowth, enabled: settings.notifiesStorageGrowth,
                   title: String(localized: "Storage Growing Quickly", comment: "Notification title"),
                   body: String(localized: "Used space on your startup disk grew by \(formatter.string(growth)) in the last 24 hours.", comment: "Notification body"))
        }

        if let temporary = storage.scanResult?.location(.temporaryFiles).first,
           temporary.summary.bytes >= Self.temporaryDataThreshold {
            found.append(StorageWarning(
                kind: .largeTemporaryData,
                title: String(localized: "Large Temporary Files", comment: "Storage warning title"),
                message: String(localized: "Temporary files and caches use \(formatter.string(temporary.summary.bytes)). macOS usually removes them on restart.", comment: "Storage warning message"),
                systemImage: "clock.badge.exclamationmark",
                destination: .categories(.unclassified)
            ))
        }

        if let pressure = memory.current.pressure, pressure >= .warning {
            found.append(StorageWarning(
                kind: .highMemoryPressure,
                title: pressure == .critical
                    ? String(localized: "Memory Pressure Is Critical", comment: "Memory warning title")
                    : String(localized: "Memory Pressure Is High", comment: "Memory warning title"),
                message: pressure.explanation,
                systemImage: pressure.systemImage,
                destination: .memoryProcesses
            ))
        }

        if let growth = memory.swapGrowth(over: 900), growth > 512_000_000,
           let swap = memory.current.swap, swap.used > 1_000_000_000 {
            let formatter = settings.memoryFormatter
            found.append(StorageWarning(
                kind: .increasingSwap,
                title: String(localized: "Swap Usage Increasing", comment: "Memory warning title"),
                message: String(localized: "Swap grew by \(formatter.string(growth)) in the last 15 minutes, to \(formatter.string(swap.used)). Your Mac is short of memory.", comment: "Memory warning message"),
                systemImage: "arrow.up.arrow.down.square",
                destination: .memory
            ))
        }

        if found != warnings { warnings = found }
    }

    func warnings(memoryRelated: Bool) -> [StorageWarning] {
        warnings.filter { $0.isMemoryRelated == memoryRelated }
    }

    /// Asks for permission to post notifications (when the user enables one).
    func requestNotificationAuthorization() {
        Task {
            do {
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            } catch {
                log.error("Notification authorization failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Helpers

    private func memoryPressureChanged(_ level: MemoryPressureLevel) {
        evaluate()
        guard level >= .warning else { return }
        notify(.highMemoryPressure, enabled: settings.notifiesMemoryPressure,
               title: level == .critical
                ? String(localized: "Memory Pressure Is Critical", comment: "Notification title")
                : String(localized: "Memory Pressure Is High", comment: "Notification title"),
               body: level.explanation)
    }

    /// Growth of used space over the last 24 hours, from stored snapshots.
    private func dailyGrowth() -> Int64? {
        guard let capacity = storage.capacity,
              let earlier = storage.history.point(atOrBefore: capacity.date.addingTimeInterval(-86_400)),
              capacity.date.timeIntervalSince(earlier.date) < 2 * 86_400
        else { return nil }
        return capacity.used - earlier.used
    }

    private func notify(_ kind: StorageWarning.Kind, enabled: Bool, title: String, body: String) {
        guard enabled else { return }
        let now = Date.now
        if let last = lastNotified[kind], now.timeIntervalSince(last) < Self.notificationInterval { return }
        lastNotified[kind] = now

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: "storage.\(kind.rawValue)", content: content, trigger: nil)
        Task {
            do {
                try await UNUserNotificationCenter.current().add(request)
            } catch {
                log.error("Posting notification failed: \(error.localizedDescription)")
            }
        }
    }
}
