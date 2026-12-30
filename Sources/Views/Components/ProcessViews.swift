import AppKit
import Observation
import SwiftUI

/// Display strings for process values. Unavailable values (processes of other users) are "—".
enum ProcessFormat {
    static let unavailable = "—"

    /// CPU usage relative to one logical processor, e.g. "112.4 %".
    static func cpu(_ entry: ProcessEntry) -> String {
        entry.cpuUsage.map { $0.formattedPercent(fractionDigits: 1) } ?? unavailable
    }

    /// Cumulative CPU time, e.g. "1:02:03.45".
    static func cpuTime(_ entry: ProcessEntry) -> String {
        guard let seconds = entry.cpuTime else { return unavailable }
        return Duration.milliseconds(Int64((seconds * 1000).rounded()))
            .formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 1, fractionalSecondsLength: 2)))
    }

    static func memory(_ entry: ProcessEntry) -> String {
        entry.memoryFootprint?.formattedBytes ?? unavailable
    }

    static func threads(_ entry: ProcessEntry) -> String {
        entry.threadCount.map { $0.formatted() } ?? unavailable
    }
}

/// A process's application icon (or the generic executable icon).
struct ProcessIcon: View {
    let entry: ProcessEntry
    var size: CGFloat = 16

    @Environment(ProcessorMonitor.self) private var processor

    var body: some View {
        Image(nsImage: processor.icon(for: entry))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Runs process actions and owns their confirmation and error state.
@Observable
final class ProcessActionController {
    /// The process awaiting force-quit confirmation.
    var pendingForceQuit: ProcessEntry?
    var errorMessage: String?

    func open(_ entry: ProcessEntry) {
        Task {
            do {
                try await ProcessActions.open(entry)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func quit(_ entry: ProcessEntry) {
        perform { try ProcessActions.quit(entry) }
    }

    func confirmForceQuit(_ entry: ProcessEntry) {
        pendingForceQuit = entry
    }

    func forceQuit(_ entry: ProcessEntry) {
        perform { try ProcessActions.forceQuit(entry) }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Menu items for a process, for context menus.
struct ProcessActionMenuItems: View {
    let entry: ProcessEntry
    let controller: ProcessActionController

    var body: some View {
        Button(entry.isRegularApplication ? "Show Application" : "Open Application") { controller.open(entry) }
            .disabled(!ProcessActions.canOpen(entry))
        Button("Show in Finder") { ProcessActions.revealInFinder(entry) }
            .disabled(!ProcessActions.canReveal(entry))
        Divider()
        Button("Quit") { controller.quit(entry) }
            .disabled(!ProcessActions.canQuit(entry))
        Button("Force Quit…") { controller.confirmForceQuit(entry) }
            .disabled(!ProcessActions.canQuit(entry))
        Divider()
        Button("Copy PID") { copy(String(entry.pid)) }
        if let path = entry.executablePath {
            Button("Copy Executable Path") { copy(path) }
        }
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}

extension View {
    /// Attaches the force-quit confirmation and the action error alert.
    func processActionDialogs(_ controller: ProcessActionController) -> some View {
        @Bindable var controller = controller
        return self
            .confirmationDialog(
                Text("Force quit “\(controller.pendingForceQuit?.displayApplicationName ?? "")”?", comment: "Force quit confirmation title"),
                isPresented: Binding(
                    get: { controller.pendingForceQuit != nil },
                    set: { if !$0 { controller.pendingForceQuit = nil } }
                ),
                presenting: controller.pendingForceQuit
            ) { entry in
                Button("Force Quit", role: .destructive) { controller.forceQuit(entry) }
            } message: { entry in
                Text("Process \(entry.name) (PID \(String(entry.pid))) will stop immediately. Any unsaved changes will be lost.", comment: "Force quit confirmation message")
            }
            .alert(
                Text("The action couldn’t be completed."),
                isPresented: Binding(
                    get: { controller.errorMessage != nil },
                    set: { if !$0 { controller.errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(controller.errorMessage ?? "")
            }
    }
}
