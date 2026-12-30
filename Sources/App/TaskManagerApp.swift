import SwiftUI

@main
struct TaskManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    /// Single shared environment (monitor, settings, persistence), injected into every scene.
    @State private var environment = AppEnvironment.shared

    var body: some Scene {
        Window(Text("Taskmanager", comment: "Main window title"), id: WindowID.main) {
            MainWindowView()
                .appEnvironment(environment)
        }
        .defaultSize(width: 1040, height: 700)
        .windowToolbarStyle(.unified)
        .commands {
            SidebarCommands()
            CommandGroup(replacing: .newItem) {}
            SettingsCommands()
        }

        MenuBarExtra {
            MenuBarPopover()
                .appEnvironment(environment)
        } label: {
            MenuBarLabel()
                .appEnvironment(environment)
        }
        .menuBarExtraStyle(.window)

        // A regular window rather than a `Settings` scene: the `Settings` scene always adds
        // its own app-menu item (with a gear icon) that can't be replaced or hidden.
        Window(Text("Taskmanager Settings", comment: "Settings window title"), id: WindowID.settings) {
            SettingsView()
                .appEnvironment(environment)
        }
        .windowResizability(.contentSize)
        .commandsRemoved()
    }
}

enum WindowID {
    static let main = "main"
    static let settings = "settings"
}

/// The app menu's "Settings…" item (⌘,), which opens the Settings window.
private struct SettingsCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button {
                openWindow(id: WindowID.settings)
            } label: {
                Text("Settings…", comment: "App menu item that opens the Settings window")
            }
            .keyboardShortcut(",")
        }
    }
}
