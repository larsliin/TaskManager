import AppKit
import Foundation

/// Helpers shared by the monitors' sampling loops.
enum Sampling {
    /// Advances a periodic `deadline` by `interval` and sleeps until it. If the loop fell behind
    /// (e.g. the process was suspended), it skips ahead instead of bursting to catch up.
    nonisolated static func sleep(untilNext deadline: inout ContinuousClock.Instant, every interval: Duration) async throws {
        deadline = deadline.advanced(by: interval)
        let now = ContinuousClock.now
        if deadline < now { deadline = now.advanced(by: interval) }
        try await Task.sleep(until: deadline, tolerance: interval / 10, clock: .continuous)
    }

    /// Difference between two readings of a cumulative counter. A decrease means the counter
    /// was reset (e.g. an interface re-attached), so nothing is attributed to that interval.
    nonisolated static func delta(from old: UInt64, to new: UInt64) -> UInt64 {
        new >= old ? new - old : 0
    }

    /// Calls `onSleep` / `onWake` (on the main actor) as the system sleeps and wakes.
    /// Keep the returned observers alive for as long as the callbacks are needed.
    static func observeSleepAndWake(
        onSleep: @escaping @MainActor () -> Void,
        onWake: @escaping @MainActor () -> Void
    ) -> [NSObjectProtocol] {
        let center = NSWorkspace.shared.notificationCenter
        return [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { onSleep() }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { onWake() }
            },
        ]
    }
}
