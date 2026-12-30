import SwiftUI

/// Lists detected network adapters and shows statistics for the selected one.
struct InterfacesView: View {
    @Environment(NetworkMonitor.self) private var monitor
    @AppStorage("showsVirtualInterfaces") private var showsVirtualInterfaces = false
    @State private var selection: String?

    var body: some View {
        HStack(spacing: 0) {
            List(visibleInterfaces, selection: $selection) { interface in
                InterfaceRow(interface: interface, status: status(of: interface), rate: monitor.interfaceRates[interface.bsdName])
                    .tag(interface.bsdName)
            }
            .listStyle(.inset)
            .frame(width: 270)
            .overlay {
                if visibleInterfaces.isEmpty {
                    ContentUnavailableView("No Interfaces", systemImage: "network.slash")
                }
            }

            Divider()

            Group {
                if let selected = visibleInterfaces.first(where: { $0.bsdName == selection }) {
                    InterfaceDetailView(interface: selected, status: status(of: selected))
                        .id(selected.bsdName)
                } else {
                    ContentUnavailableView(
                        "No Interface Selected",
                        systemImage: "network",
                        description: Text("Select an interface to see its details.")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItem {
                Toggle(isOn: $showsVirtualInterfaces) {
                    Label("Show Virtual Interfaces", systemImage: "square.stack.3d.up")
                }
                .help(Text("Show virtual interfaces such as tunnels, bridges and AWDL"))
            }
        }
        .onAppear(perform: selectDefault)
        .onChange(of: visibleInterfaces.map(\.bsdName)) { selectDefault() }
    }

    private var visibleInterfaces: [NetworkInterfaceInfo] {
        monitor.interfaces.filter { showsVirtualInterfaces || $0.kind.isPhysical }
    }

    private func status(of interface: NetworkInterfaceInfo) -> InterfaceStatus {
        if interface.bsdName == monitor.activeInterface?.bsdName, monitor.status == .connected { return .active }
        guard interface.isUp, interface.isRunning else { return .inactive }
        return interface.hasAddress ? .connected : .noAddress
    }

    private func selectDefault() {
        guard selection == nil || !visibleInterfaces.contains(where: { $0.bsdName == selection }) else { return }
        selection = monitor.activeInterface?.bsdName ?? visibleInterfaces.first?.bsdName
    }
}

private struct InterfaceRow: View {
    let interface: NetworkInterfaceInfo
    let status: InterfaceStatus
    let rate: BandwidthSample?

    @Environment(AppSettings.self) private var settings

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: interface.kind.systemImage)
                .font(.title3)
                .foregroundStyle(status == .inactive ? .tertiary : .secondary)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(interface.displayName)
                        .lineLimit(1)
                    if status == .active {
                        Text("Active")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                    }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        guard status != .inactive, let rate else {
            // The "Active" badge already states the status.
            return status == .active ? interface.bsdName : "\(interface.bsdName) · \(status.localizedName)"
        }
        let formatter = settings.rateFormatter
        return "\(interface.bsdName) · ↓ \(formatter.string(rate.bytesInPerSecond))  ↑ \(formatter.string(rate.bytesOutPerSecond))"
    }
}

/// Statistics for a single interface, with a short rolling graph built while the view is visible.
private struct InterfaceDetailView: View {
    let interface: NetworkInterfaceInfo
    let status: InterfaceStatus

    @Environment(NetworkMonitor.self) private var monitor
    @State private var history: [BandwidthSample] = []

    var body: some View {
        let rate = monitor.interfaceRates[interface.bsdName]
        let counters = monitor.interfaceCounters[interface.bsdName]

        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header

                SpeedPanel(items: [
                    SpeedPanelItem(
                        .download,
                        bytesPerSecond: rate?.bytesInPerSecond ?? 0,
                        detail: Text("\((counters?.bytesReceived ?? 0).formattedBytes) received", comment: "Total bytes received by the interface")
                    ),
                    SpeedPanelItem(
                        .upload,
                        bytesPerSecond: rate?.bytesOutPerSecond ?? 0,
                        detail: Text("\((counters?.bytesSent ?? 0).formattedBytes) sent", comment: "Total bytes sent by the interface")
                    ),
                ], size: .medium)

                let now = history.last?.date ?? .now
                TrafficChart(samples: history, domain: now.addingTimeInterval(-60)...now)
                    .adaptiveChartHeight(min: 140, fraction: 0.35)

                StatColumns(spacing: 32) {
                    StatGroup("Details") {
                        DetailRow(title: "Identifier", value: interface.bsdName, monospaced: true)
                        Divider()
                        DetailRow(title: "Type", value: interface.kind.localizedName)
                        Divider()
                        DetailRow(title: "Status", value: status.localizedName)
                        Divider()
                        DetailRow(title: "Link Speed", value: interface.linkSpeed?.formattedLinkSpeed ?? "—")
                    }
                    StatGroup("Addresses") {
                        DetailRow(title: "IPv4", value: interface.ipv4Addresses.isEmpty ? "—" : interface.ipv4Addresses.joined(separator: "\n"), monospaced: true)
                        Divider()
                        DetailRow(title: "IPv6", value: interface.ipv6Addresses.isEmpty ? "—" : interface.ipv6Addresses.joined(separator: "\n"), monospaced: true)
                        Divider()
                        DetailRow(title: "MAC Address", value: interface.hardwareAddress ?? "—", monospaced: true)
                    }
                    StatGroup("Totals Since Interface Started") {
                        DetailRow(title: "Bytes Received", value: (counters?.bytesReceived ?? 0).formattedBytes)
                        Divider()
                        DetailRow(title: "Bytes Transmitted", value: (counters?.bytesSent ?? 0).formattedBytes)
                        Divider()
                        DetailRow(title: "Packets Received", value: (counters?.packetsReceived ?? 0).formatted())
                        Divider()
                        DetailRow(title: "Packets Transmitted", value: (counters?.packetsSent ?? 0).formatted())
                    }
                }

                if !monitor.isMeasured(interface.bsdName) {
                    Text("This interface isn’t included in overall totals, to avoid counting the same traffic twice.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .pageContent(padding: 24)
        }
        .onChange(of: rate?.date) {
            guard let rate else { return }
            history.append(rate)
            if history.count > 120 { history.removeFirst(history.count - 120) }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: interface.kind.systemImage)
                .font(.system(size: 26))
                .foregroundStyle(.secondary)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(interface.displayName)
                    .font(.title2.weight(.semibold))
                Text("\(interface.bsdName) · \(status.localizedName)")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

#Preview {
    InterfacesView()
        .appEnvironment(AppEnvironment.shared)
        .frame(width: 900, height: 640)
}
