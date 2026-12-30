import SwiftUI
import UniformTypeIdentifiers

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, menuBar, appearance, data, storage, advanced

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .menuBar: "Menu Bar"
        case .appearance: "Appearance"
        case .data: "Data"
        case .storage: "Storage"
        case .advanced: "Advanced"
        }
    }

    @ViewBuilder
    var content: some View {
        switch self {
        case .general: GeneralSettingsPane()
        case .menuBar: MenuBarSettingsPane()
        case .appearance: AppearanceSettingsPane()
        case .data: DataSettingsPane()
        case .storage: StorageSettingsPane()
        case .advanced: AdvancedSettingsPane()
        }
    }
}

/// The app's Settings window (Taskmanager ▸ Settings…, ⌘,), with a pane switcher at the top.
struct SettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @AppStorage("selectedSettingsPane") private var selection: SettingsPane = .general

    var body: some View {
        VStack(spacing: 0) {
            Picker("Settings Section", selection: $selection) {
                ForEach(SettingsPane.allCases) { pane in
                    Text(pane.title).tag(pane)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.top, 12)

            selection.content
                // Each pane is as tall as its content, so the window fits it like a native
                // Settings window rather than leaving empty space below short panes.
                .scrollDisabled(true)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 560, alignment: .top)
        .onAppear {
            app.windowDidOpen()
        }
        .onDisappear {
            app.windowDidClose()
        }
    }
}

// MARK: - Panes

struct GeneralSettingsPane: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LaunchAtLogin.self) private var launchAtLogin

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { launchAtLogin.isEnabled || launchAtLogin.requiresApproval },
                    set: { launchAtLogin.setEnabled($0) }
                ))
                if launchAtLogin.requiresApproval {
                    LabeledContent {
                        Button("Open Login Items…") { launchAtLogin.openSystemSettings() }
                    } label: {
                        Text("Approval required in System Settings.")
                            .foregroundStyle(.secondary)
                    }
                }
                if let error = launchAtLogin.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Start monitoring automatically", isOn: $settings.startMonitoringAutomatically)
                Toggle("Open main window at launch", isOn: $settings.openWindowAtLaunch)
            } footer: {
                Text("Taskmanager keeps running in the menu bar when its window is closed, and appears in the Dock only while its window is open.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Speed units", selection: $settings.speedUnit) {
                    ForEach(SpeedUnit.allCases) { Text($0.localizedName).tag($0) }
                }
            } footer: {
                Text("Used for speeds in the menu bar and the main window.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin.refresh() }
    }
}

struct MenuBarSettingsPane: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Display", selection: $settings.menuBarDisplay) {
                    ForEach(MenuBarDisplayMode.allCases) { Text($0.localizedName).tag($0) }
                }
                if settings.menuBarDisplay == .numbers {
                    Picker("Numeric precision", selection: $settings.menuBarPrecision) {
                        Text("Whole numbers (12 MB/s)").tag(0)
                        Text("One decimal (12.3 MB/s)").tag(1)
                        Text("Two decimals (12.34 MB/s)").tag(2)
                    }
                }
            }
            Section {
                Toggle("Show CPU usage", isOn: $settings.menuBarShowsCPU)
            } footer: {
                Text("Adds total processor usage next to the network information in the menu bar.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct AppearanceSettingsPane: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Appearance", selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.localizedName).tag($0) }
                }
            }
            Section("Graphs") {
                Picker("Style", selection: $settings.chartStyle) {
                    ForEach(ChartStyle.allCases) { Text($0.localizedName).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Smooth curves", isOn: $settings.smoothsCharts)
                Toggle("Show grid lines", isOn: $settings.showsChartGrid)
            }
        }
        .formStyle(.grouped)
    }
}

struct DataSettingsPane: View {
    @Environment(AppSettings.self) private var settings
    @Environment(UsageStore.self) private var usageStore
    @Environment(NetworkMonitor.self) private var monitor

    @State private var isConfirmingClear = false
    @State private var isExporting = false
    @State private var exportDocument = CSVDocument(text: "")
    @State private var exportError: String?

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Keep history for", selection: $settings.retention) {
                    ForEach(RetentionPeriod.allCases) { Text($0.localizedName).tag($0) }
                }
                if let first = usageStore.firstRecordDate {
                    LabeledContent("Recorded since", value: first.formatted(date: .abbreviated, time: .omitted))
                }
            } footer: {
                Text("Hourly totals are stored locally on this Mac. Older records are removed automatically.")
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent {
                    Button("Reset") { monitor.resetSession() }
                } label: {
                    Text("Reset usage counters")
                    Text("Resets session totals and peak speeds.")
                }
                LabeledContent {
                    Button("Export…") {
                        exportDocument = CSVDocument(text: usageStore.exportCSV())
                        isExporting = true
                    }
                } label: {
                    Text("Export statistics")
                    Text("Saves hourly history as a CSV file.")
                }
                LabeledContent {
                    Button("Clear…", role: .destructive) { isConfirmingClear = true }
                } label: {
                    Text("Clear historical statistics")
                    Text("Permanently deletes all stored usage history.")
                }
            }
            if let exportError {
                Text(exportError)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Clear all historical statistics?", isPresented: $isConfirmingClear) {
            Button("Clear History", role: .destructive) { usageStore.clearAll() }
        } message: {
            Text("This permanently deletes all stored usage history. This can’t be undone.")
        }
        .fileExporter(
            isPresented: $isExporting,
            document: exportDocument,
            contentType: .commaSeparatedText,
            defaultFilename: String(localized: "Network Usage", comment: "Default export file name")
        ) { result in
            if case .failure(let error) = result {
                exportError = error.localizedDescription
            } else {
                exportError = nil
            }
        }
    }
}

struct AdvancedSettingsPane: View {
    @Environment(AppSettings.self) private var settings
    @Environment(NetworkMonitor.self) private var monitor

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Measured interface", selection: $settings.preferredInterface) {
                    Text("Automatic (all physical interfaces)").tag(String?.none)
                    Divider()
                    ForEach(monitor.interfaces.filter(\.kind.isPhysical)) { interface in
                        Text(interface.nameWithIdentifier).tag(Optional(interface.bsdName))
                    }
                    if let preferred = settings.preferredInterface, !monitor.interfaces.contains(where: { $0.bsdName == preferred }) {
                        Text("\(preferred) (Unavailable)").tag(Optional(preferred))
                    }
                }
            } footer: {
                Text("Automatic sums all physical adapters and ignores virtual interfaces, such as VPN tunnels, that would count the same traffic twice.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Sampling interval", selection: $settings.samplingInterval) {
                    ForEach(AppSettings.samplingIntervalOptions, id: \.self) { seconds in
                        Text(Duration.milliseconds(Int(seconds * 1000)).formatted(.units(allowed: [.seconds, .milliseconds], width: .wide))).tag(seconds)
                    }
                }
                Picker("Display refresh", selection: $settings.updateInterval) {
                    ForEach(AppSettings.updateIntervalOptions, id: \.self) { seconds in
                        Text(Duration.seconds(seconds).formatted(.units(allowed: [.seconds], width: .wide))).tag(seconds)
                    }
                }
            } header: {
                Text("Timing")
            } footer: {
                Text("Sampling reads the network counters; display refresh controls how often shown speeds update, averaged over that period. Longer intervals use less energy.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Enable diagnostic logging", isOn: $settings.diagnosticLogging)
            } footer: {
                Text("Writes detailed monitoring events to the system log. View them in Console by filtering for Taskmanager.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Plain-text CSV wrapper for `fileExporter`.
struct CSVDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        text = configuration.file.regularFileContents.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

#Preview {
    SettingsView()
        .appEnvironment(AppEnvironment.shared)
}
