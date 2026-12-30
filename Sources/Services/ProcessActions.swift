import AppKit
import Darwin
import Foundation

/// Actions on a process: open, reveal, quit and force quit.
///
/// Quitting is only offered for processes owned by the current user (the kernel refuses
/// signals to other users' processes), and never for Taskmanager itself or launchd.
/// Before signalling, the PID is re-checked against the process's start time so a reused
/// PID can never receive a signal meant for an exited process.
enum ProcessActions {
    enum ActionError: LocalizedError {
        case exited
        case notPermitted
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .exited:
                String(localized: "The process is no longer running.", comment: "Process action error")
            case .notPermitted:
                String(localized: "You don’t have permission to quit this process.", comment: "Process action error")
            case .failed(let reason):
                reason
            }
        }
    }

    static func canOpen(_ entry: ProcessEntry) -> Bool {
        entry.applicationPath != nil
    }

    static func canReveal(_ entry: ProcessEntry) -> Bool {
        (entry.applicationPath ?? entry.executablePath) != nil
    }

    static func canQuit(_ entry: ProcessEntry) -> Bool {
        entry.pid > 1
            && entry.pid != ProcessInfo.processInfo.processIdentifier
            && entry.uid == getuid()
            && entry.state != .zombie
    }

    /// Brings a running app to the front, or launches the application bundle.
    static func open(_ entry: ProcessEntry) async throws {
        if entry.isRegularApplication, let app = NSRunningApplication(processIdentifier: entry.pid) {
            app.activate()
            return
        }
        guard let path = entry.applicationPath else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: configuration)
        } catch {
            throw ActionError.failed(error.localizedDescription)
        }
    }

    /// Selects the application bundle (or the executable, for other processes) in Finder.
    static func revealInFinder(_ entry: ProcessEntry) {
        guard let path = entry.applicationPath ?? entry.executablePath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// Asks the process to quit: apps receive a standard quit request (so they can save
    /// documents), other processes `SIGTERM`.
    static func quit(_ entry: ProcessEntry) throws {
        try ensureStillRunning(entry)
        if entry.isRegularApplication, let app = NSRunningApplication(processIdentifier: entry.pid) {
            if !app.terminate() {
                throw ActionError.failed(String(localized: "The application didn’t accept the request to quit.", comment: "Process action error"))
            }
            return
        }
        try signal(entry, SIGTERM)
    }

    /// Terminates the process immediately; unsaved changes are lost.
    static func forceQuit(_ entry: ProcessEntry) throws {
        try ensureStillRunning(entry)
        if entry.isRegularApplication, let app = NSRunningApplication(processIdentifier: entry.pid), app.forceTerminate() {
            return
        }
        try signal(entry, SIGKILL)
    }

    // MARK: - Helpers

    private static func signal(_ entry: ProcessEntry, _ signal: Int32) throws {
        guard canQuit(entry) else { throw ActionError.notPermitted }
        guard kill(entry.pid, signal) == 0 else {
            switch errno {
            case ESRCH: throw ActionError.exited
            case EPERM: throw ActionError.notPermitted
            default: throw ActionError.failed(String(cString: strerror(errno)))
            }
        }
    }

    /// Confirms the PID still belongs to the same process (same start time).
    private static func ensureStillRunning(_ entry: ProcessEntry) throws {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, entry.pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0, size > 0,
              info.identity == entry.identity
        else { throw ActionError.exited }
    }
}
