import AppKit
import Foundation
import Observation

/// Periodically refreshes the list of sockets while the Connections screen is visible.
@Observable
final class ConnectionsModel {
    private(set) var connections: [NetworkConnection] = []
    private(set) var lastUpdated: Date?
    private(set) var isAvailable = true

    @ObservationIgnored private let reader = ConnectionsReader()
    @ObservationIgnored private var processNames: [Int32: String?] = [:]

    static let refreshInterval: Duration = .seconds(2)

    /// Refreshes until the calling task is cancelled (use from `.task`).
    func run() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: Self.refreshInterval, tolerance: .milliseconds(250))
        }
    }

    func refresh() async {
        var result = await reader.readInBackground()
        guard !Task.isCancelled else { return }

        let livePIDs = Set(result.map(\.pid))
        processNames = processNames.filter { livePIDs.contains($0.key) }
        for index in result.indices {
            result[index].processName = processName(for: result[index].pid)
        }
        connections = result
        isAvailable = !result.isEmpty
        lastUpdated = .now
    }

    /// Resolves a PID to an app name. Names come only from apps known to `NSWorkspace`, never
    /// guessed for other processes.
    private func processName(for pid: Int32) -> String? {
        guard pid > 0 else { return nil }
        if let cached = processNames[pid] { return cached }
        let name: String?
        if pid == ProcessInfo.processInfo.processIdentifier {
            name = ProcessInfo.processInfo.processName
        } else {
            name = NSRunningApplication(processIdentifier: pid)?.localizedName
        }
        processNames[pid] = name
        return name
    }
}
