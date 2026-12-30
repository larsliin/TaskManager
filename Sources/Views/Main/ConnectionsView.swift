import SwiftUI

/// Active sockets from the kernel's TCP/UDP tables, with sorting, filtering and search.
struct ConnectionsView: View {
    @State private var model = ConnectionsModel()
    @State private var searchText = ""
    @State private var sortOrder = [KeyPathComparator(\NetworkConnection.processSortKey)]
    @State private var selection: Set<NetworkConnection.ID> = []
    @SceneStorage("connectionsProtocol") private var protocolFilter: ProtocolFilter = .all
    @SceneStorage("connectionsState") private var stateFilter: StateFilter = .all

    enum ProtocolFilter: String, CaseIterable, Identifiable {
        case all, tcp, udp
        var id: Self { self }
        var title: LocalizedStringKey {
            switch self {
            case .all: "All Protocols"
            case .tcp: "TCP"
            case .udp: "UDP"
            }
        }
    }

    enum StateFilter: String, CaseIterable, Identifiable {
        case all, established, listening
        var id: Self { self }
        var title: LocalizedStringKey {
            switch self {
            case .all: "All States"
            case .established: "Established"
            case .listening: "Listening"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            table
            Divider()
            footer
        }
        .searchable(text: $searchText, placement: .toolbar, prompt: Text("Process, address or port"))
        .toolbar {
            ToolbarItemGroup {
                Picker("Protocol", selection: $protocolFilter) {
                    ForEach(ProtocolFilter.allCases) { Text($0.title).tag($0) }
                }
                .help(Text("Filter by protocol"))
                Picker("State", selection: $stateFilter) {
                    ForEach(StateFilter.allCases) { Text($0.title).tag($0) }
                }
                .help(Text("Filter by connection state"))
            }
        }
        .task {
            await model.run()
        }
    }

    private var table: some View {
        Table(filteredConnections, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Process", value: \.processSortKey) { connection in
                Text(connection.processName ?? "—")
                    .foregroundStyle(connection.processName == nil ? .secondary : .primary)
                    .lineLimit(1)
            }
            .width(min: 110, ideal: 140)

            TableColumn("PID", value: \.pidSortKey) { connection in
                Text(connection.pid > 0 ? String(connection.pid) : "—")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 45, ideal: 55)

            TableColumn("Protocol", value: \.protocolSortKey) { connection in
                Text(verbatim: "\(connection.transport.rawValue) · \(connection.family.rawValue)")
            }
            .width(min: 75, ideal: 85)

            TableColumn("Local Address", value: \.localSortKey) { connection in
                Text(connection.localAddress)
                    .font(.body.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .width(min: 100, ideal: 140)

            TableColumn("Local Port", value: \.localPortSortKey) { connection in
                Text(portText(connection.localPort))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 60, ideal: 76)

            TableColumn("Remote Address", value: \.remoteSortKey) { connection in
                Text(connection.remoteAddress)
                    .font(.body.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .width(min: 100, ideal: 160)

            TableColumn("Remote Port", value: \.remotePortSortKey) { connection in
                Text(portText(connection.remotePort))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 60, ideal: 90)

            TableColumn("State", value: \.stateName) { connection in
                Text(connection.stateName)
                    .foregroundStyle(connection.tcpState == .established ? .primary : .secondary)
            }
            .width(min: 75, ideal: 95)
        }
        .overlay {
            if model.lastUpdated != nil, filteredConnections.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty ? "No Connections" : "No Matching Connections",
                    systemImage: "point.3.filled.connected.trianglepath.dotted",
                    description: Text(model.isAvailable ? "Try adjusting the filters." : "Socket information isn’t available on this system.")
                )
            } else if model.lastUpdated == nil {
                ProgressView()
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text("Process names are shown for apps only. Taskmanager doesn’t measure bandwidth per app or per connection.")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(Text("Process names are shown for apps only. Taskmanager doesn’t measure bandwidth per app or per connection."))
            Spacer()
            Text("\(filteredConnections.count) of \(model.connections.count) sockets")
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize()
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private var filteredConnections: [NetworkConnection] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        return model.connections
            .filter { connection in
                switch protocolFilter {
                case .all: true
                case .tcp: connection.transport == .tcp
                case .udp: connection.transport == .udp
                }
            }
            .filter { connection in
                switch stateFilter {
                case .all: true
                case .established: connection.tcpState == .established || (connection.transport == .udp && connection.remotePort != 0)
                case .listening: connection.isListening
                }
            }
            .filter { connection in
                guard !query.isEmpty else { return true }
                return [
                    connection.processName ?? "",
                    connection.localAddress,
                    connection.remoteAddress,
                    String(connection.localPort),
                    String(connection.remotePort),
                    String(connection.pid),
                    connection.stateName,
                ].contains { $0.localizedCaseInsensitiveContains(query) }
            }
            .sorted(using: sortOrder)
    }

    private func portText(_ port: UInt16) -> String {
        port == 0 ? "*" : String(port)
    }
}

#Preview {
    ConnectionsView()
        .frame(width: 960, height: 600)
}
