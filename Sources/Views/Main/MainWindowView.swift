import SwiftUI

enum SidebarItem: String, Hashable, Identifiable {
    case overview
    case activity
    case interfaces
    case usage
    case connections
    case processor
    case storage
    case storageCategories
    case explorer
    case largestFiles
    case devices
    case storageHistory
    case memory
    case memoryProcesses

    var id: Self { self }

    var isMemory: Bool { self == .memory || self == .memoryProcesses }

    var title: LocalizedStringKey {
        switch self {
        case .overview: "Overview"
        case .activity: "Network Activity"
        case .interfaces: "Interfaces"
        case .usage: "Data Usage"
        case .connections: "Connections"
        case .processor: "Processor"
        case .storage: "Storage"
        case .storageCategories: "Categories"
        case .explorer: "Explorer"
        case .largestFiles: "Largest Files"
        case .devices: "Devices & Volumes"
        case .storageHistory: "Storage History"
        case .memory: "Memory"
        case .memoryProcesses: "Memory by Process"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .activity: "waveform.path.ecg"
        case .interfaces: "network"
        case .usage: "chart.bar.xaxis"
        case .connections: "point.3.filled.connected.trianglepath.dotted"
        case .processor: "cpu"
        case .storage: "internaldrive"
        case .storageCategories: "square.grid.2x2"
        case .explorer: "folder"
        case .largestFiles: "arrow.up.doc"
        case .devices: "externaldrive.connected.to.line.below"
        case .storageHistory: "chart.line.uptrend.xyaxis"
        case .memory: "memorychip"
        case .memoryProcesses: "list.bullet.rectangle"
        }
    }
}

struct MainWindowView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismissWindow) private var dismissWindow
    @SceneStorage("sidebarSelection") private var selection: SidebarItem = .overview

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section {
                    row(.overview)
                }
                Section("Network") {
                    row(.activity)
                    row(.interfaces)
                    row(.usage)
                    row(.connections)
                }
                Section("Processor") {
                    row(.processor)
                }
                Section("Storage") {
                    row(.storage)
                    row(.storageCategories)
                    row(.explorer)
                    row(.largestFiles)
                    row(.devices)
                    row(.storageHistory)
                }
                if settings.showsMemory {
                    Section("Memory") {
                        row(.memory)
                        row(.memoryProcesses)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            detail
                .navigationTitle(Text(selection.title))
                .frame(minWidth: 620, minHeight: 480)
        }
        .environment(\.openSidebarItem, OpenSidebarItemAction { item in
            selection = item
        })
        .environment(\.storageFormatter, settings.storageFormatter)
        .onChange(of: settings.showsMemory) { _, showsMemory in
            // Leave the Memory section when it's hidden.
            if !showsMemory, selection.isMemory { selection = .storage }
        }
        .onAppear {
            // Honors "Open main window at launch" when it's turned off.
            if app.suppressInitialWindow {
                app.suppressInitialWindow = false
                dismissWindow(id: WindowID.main)
            } else {
                app.windowDidOpen()
            }
        }
        .onDisappear {
            app.windowDidClose()
        }
    }

    private func row(_ item: SidebarItem) -> some View {
        Label(item.title, systemImage: item.systemImage)
            .tag(item)
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .overview:
            OverviewView()
        case .activity:
            ActivityView()
        case .interfaces:
            InterfacesView()
        case .usage:
            DataUsageView()
        case .connections:
            ConnectionsView()
        case .processor:
            ProcessorView()
        case .storage:
            StorageOverviewView()
        case .storageCategories:
            DiskStorageView()
        case .explorer:
            StorageExplorerView()
        case .largestFiles:
            LargestFilesView()
        case .devices:
            StorageDevicesView()
        case .storageHistory:
            StorageHistoryView()
        case .memory:
            MemoryOverviewView()
        case .memoryProcesses:
            MemoryProcessesView()
        }
    }
}

#Preview {
    MainWindowView()
        .appEnvironment(AppEnvironment.shared)
        .frame(width: 1040, height: 700)
}
