import SwiftUI

enum SidebarItem: String, Hashable, Identifiable {
    case overview
    case activity
    case interfaces
    case usage
    case connections
    case processor

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .overview: "Overview"
        case .activity: "Network Activity"
        case .interfaces: "Interfaces"
        case .usage: "Data Usage"
        case .connections: "Connections"
        case .processor: "Processor"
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
        }
    }
}

struct MainWindowView: View {
    @Environment(AppEnvironment.self) private var app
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
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            detail
                .navigationTitle(Text(selection.title))
                .frame(minWidth: 620, minHeight: 480)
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
        }
    }
}

#Preview {
    MainWindowView()
        .appEnvironment(AppEnvironment.shared)
        .frame(width: 1040, height: 700)
}
