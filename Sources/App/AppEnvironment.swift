import AppKit
import Observation
import SwiftUI

/// Owns the app's long-lived services. Created once; shared by every scene so the menu bar
/// and the main window observe the same monitoring engine.
@Observable
final class AppEnvironment {
    static let shared = AppEnvironment()

    let settings: AppSettings
    let log: DiagnosticLog
    let usageStore: UsageStore
    let monitor: NetworkMonitor
    let processor: ProcessorMonitor
    let memory: MemoryMonitor
    let storageHistory: StorageHistoryService
    let storage: StorageMonitor
    let warnings: StorageWarningCenter
    let launchAtLogin: LaunchAtLogin

    /// True at launch when the user chose not to open the main window automatically;
    /// the window dismisses itself on first appearance and clears this flag.
    var suppressInitialWindow: Bool

    private init() {
        let settings = AppSettings()
        let log = DiagnosticLog()
        log.isEnabled = settings.diagnosticLogging
        let usageStore = UsageStore(log: log)

        self.settings = settings
        self.log = log
        self.usageStore = usageStore
        self.monitor = NetworkMonitor(settings: settings, usageStore: usageStore, log: log)
        self.processor = ProcessorMonitor(settings: settings, log: log)
        let memory = MemoryMonitor(settings: settings, log: log)
        let storageHistory = StorageHistoryService(log: log)
        let storage = StorageMonitor(settings: settings, history: storageHistory, log: log)
        self.memory = memory
        self.storageHistory = storageHistory
        self.storage = storage
        self.warnings = StorageWarningCenter(settings: settings, storage: storage, memory: memory, log: log)
        self.launchAtLogin = LaunchAtLogin()
        self.suppressInitialWindow = !settings.openWindowAtLaunch
    }

    /// Called once the application has finished launching.
    func applicationDidLaunch() {
        applySettings()
        observeSettings()
        usageStore.applyRetention(settings.retention)
        storageHistory.applyRetention(settings.storageHistoryRetention)
        if settings.startMonitoringAutomatically {
            monitor.start()
            processor.start()
            memory.start()
            storage.start()
        }
    }

    func applicationWillTerminate() {
        monitor.stop()
        processor.stop()
        memory.stop()
        storage.stop()
        storage.cancelAnalysis()
        usageStore.flush()
    }

    // MARK: - Dock presence

    /// Number of open regular windows (main window, Settings window).
    private var openWindowCount = 0

    /// The Dock icon (and app menu / Command-Tab entry) is shown only while a regular
    /// window (main or Settings) is open; with them closed the app lives in the menu bar alone.
    /// Switching policy while a window is visible would deactivate the app, so the
    /// policy only changes as windows open or close. Each regular window calls
    /// `windowDidOpen()` / `windowDidClose()` as it appears and disappears.
    func windowDidOpen() {
        openWindowCount += 1
        Self.activateAsRegularApp()
    }

    /// Shows the app in the Dock and brings it to the front. A menu-bar-only (accessory) app
    /// would otherwise open new windows behind other apps.
    static func activateAsRegularApp() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate()
    }

    func windowDidClose() {
        openWindowCount = max(0, openWindowCount - 1)
        if openWindowCount == 0, NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    // MARK: - Settings side effects

    private func applySettings() {
        switch settings.appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }

        log.isEnabled = settings.diagnosticLogging
    }

    /// Re-applies app-level settings whenever one of them changes.
    private func observeSettings() {
        withObservationTracking {
            _ = settings.appearance
            _ = settings.diagnosticLogging
            _ = settings.retention
            _ = settings.storageHistoryRetention
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.applySettings()
                self.usageStore.applyRetention(self.settings.retention)
                self.storageHistory.applyRetention(self.settings.storageHistoryRetention)
                self.observeSettings()
            }
        }
    }
}

/// Bridges AppKit lifecycle events into `AppEnvironment`.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppEnvironment.shared.applicationDidLaunch()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppEnvironment.shared.applicationWillTerminate()
    }

    /// Monitoring continues in the menu bar after the main window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

extension View {
    /// Injects the shared services into a scene's view hierarchy.
    func appEnvironment(_ environment: AppEnvironment) -> some View {
        self
            .environment(environment)
            .environment(environment.settings)
            .environment(environment.monitor)
            .environment(environment.processor)
            .environment(environment.memory)
            .environment(environment.storage)
            .environment(environment.storageHistory)
            .environment(environment.warnings)
            .environment(environment.usageStore)
            .environment(environment.launchAtLogin)
    }
}
