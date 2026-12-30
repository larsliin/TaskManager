import SwiftUI

/// The primary dashboard: Network and Processor side by side (or stacked in narrow windows),
/// each with its live values and the last minute of activity, followed by key statistics.
struct OverviewView: View {
    @Environment(NetworkMonitor.self) private var monitor
    @Environment(ProcessorMonitor.self) private var processor
    @Environment(UsageStore.self) private var usageStore
    @Environment(AppSettings.self) private var settings
    @State private var contentWidth: CGFloat = 0

    /// Content width from which Network and Processor are shown side by side.
    private static let sideBySideWidth: CGFloat = 940

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if monitor.status == .disconnected {
                    StatusBanner(
                        systemImage: "wifi.slash",
                        title: "Not Connected",
                        message: "No network connection is available. Monitoring will resume automatically."
                    )
                }

                categories
                Divider()
                statistics
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
            .pageContent()
        }
        .task {
            // Top processes need the process table.
            await processor.trackProcesses()
        }
    }

    // MARK: - Categories

    private var isSideBySide: Bool { contentWidth >= Self.sideBySideWidth }

    /// Network and Processor with identical structure and equal weight.
    @ViewBuilder
    private var categories: some View {
        if isSideBySide {
            HStack(alignment: .top, spacing: 40) {
                networkCategory
                processorCategory
            }
        } else {
            VStack(alignment: .leading, spacing: 32) {
                networkCategory
                processorCategory
            }
        }
    }

    private var networkCategory: some View {
        VStack(alignment: .leading, spacing: 20) {
            CategoryHeading(title: "Network", systemImage: "network")
            liveSpeeds
            liveGraph
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var processorCategory: some View {
        let minute = processor.statistics(for: .minute)
        return VStack(alignment: .leading, spacing: 20) {
            CategoryHeading(title: "Processor", systemImage: "cpu")
            ProcessorSpeedPanel(
                totalDetail: Text("Peak \(processor.peakTotal.formattedPercent()) this session", comment: "Highest CPU usage since launch"),
                userDetail: Text("Average \(minute.averageUser.formattedPercent()) last minute", comment: "Average CPU usage over the last minute"),
                systemDetail: Text("Average \(minute.averageSystem.formattedPercent()) last minute", comment: "Average CPU usage over the last minute"),
                showsIdle: false
            )
            cpuGraph
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var chartHeight: (min: CGFloat, fraction: CGFloat) {
        isSideBySide ? (240, 0.42) : (200, 0.3)
    }

    // MARK: - Live speeds

    /// Download, upload and combined rates as one full-width panel. Each column carries a
    /// secondary figure underneath so the related numbers stay together.
    private var liveSpeeds: some View {
        let formatter = settings.rateFormatter
        return SpeedPanel(items: [
            SpeedPanelItem(
                .download,
                bytesPerSecond: monitor.downloadRate,
                detail: Text("Peak \(formatter.string(monitor.peakDownload))", comment: "Highest rate this session")
            ),
            SpeedPanelItem(
                .upload,
                bytesPerSecond: monitor.uploadRate,
                detail: Text("Peak \(formatter.string(monitor.peakUpload))", comment: "Highest rate this session")
            ),
            SpeedPanelItem(
                id: "combined",
                title: Text("Combined"),
                systemImage: "arrow.up.arrow.down",
                value: .rate(bytesPerSecond: monitor.combinedRate),
                detail: Text("\((monitor.sessionReceived + monitor.sessionSent).formattedBytes) this session", comment: "Total bytes transferred since launch")
            ),
        ])
    }

    // MARK: - Graph

    private var liveGraph: some View {
        DashboardSection("Live Traffic") {
            lastMinuteCaption(ChartLegend<TrafficDirection>())
        } content: {
            let now = monitor.samples.last?.date ?? .now
            TrafficChart(samples: monitor.series(for: .minute, now: now), domain: GraphTimeRange.minute.domain(endingAt: now))
                .adaptiveChartHeight(min: chartHeight.min, fraction: chartHeight.fraction)
        }
    }

    private var cpuGraph: some View {
        DashboardSection("CPU Activity") {
            lastMinuteCaption(ChartLegend<CPUSeries>())
        } content: {
            let now = processor.samples.last?.date ?? .now
            CPUChart(samples: processor.series(for: .minute, now: now), domain: GraphTimeRange.minute.domain(endingAt: now))
                .adaptiveChartHeight(min: chartHeight.min, fraction: chartHeight.fraction)
        }
    }

    private func lastMinuteCaption(_ legend: some View) -> some View {
        HStack(spacing: 16) {
            legend
            Text("Last 60 seconds")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: - Statistics

    private var statistics: some View {
        let today = usageStore.today
        // A fixed column width keeps the column count stable while values (such as top
        // process names) change; long values truncate instead of widening their column.
        return StatColumns(columnWidth: 220) {
            StatGroup("Today") {
                DetailRow(title: "Downloaded", value: today.bytesReceived.formattedBytes)
                Divider()
                DetailRow(title: "Uploaded", value: today.bytesSent.formattedBytes)
            }
            StatGroup("This Session") {
                DetailRow(title: "Downloaded", value: monitor.sessionReceived.formattedBytes)
                Divider()
                DetailRow(title: "Uploaded", value: monitor.sessionSent.formattedBytes)
                Divider()
                DetailRow(title: "Started", value: monitor.sessionStart.formatted(date: .omitted, time: .shortened))
            }
            StatGroup("Connection") {
                DetailRow(title: "Type", value: monitor.activeInterface?.kind.localizedName ?? "—")
                Divider()
                DetailRow(title: "Interface", value: activeInterfaceName, truncatesValue: true)
                Divider()
                DetailRow(title: "Link Speed", value: monitor.activeInterface?.linkSpeed?.formattedLinkSpeed ?? "—")
                Divider()
                DetailRow(title: "Connected For", value: uptime)
                    .help(Text("Measured since Taskmanager last observed the connection becoming available."))
            }
            StatGroup("Top Processes") {
                TopProcessesList(count: 5)
            }
            StatGroup("Processor") {
                DetailRow(title: "Model", value: processor.details.model ?? ProcessFormat.unavailable, truncatesValue: true)
                Divider()
                DetailRow(title: "Cores", value: processor.details.physicalCores.formatted())
                Divider()
                SystemLoadRows()
            }
        }
    }

    private var activeInterfaceName: String {
        guard monitor.status != .disconnected, let interface = monitor.activeInterface else { return "—" }
        return interface.nameWithIdentifier
    }

    private var uptime: String {
        guard let since = monitor.connectedSince else { return "—" }
        return Date.now.timeIntervalSince(since).formattedElapsed
    }
}

/// Heading for a monitoring category (Network, Processor) on the Overview.
struct CategoryHeading: View {
    let title: LocalizedStringKey
    let systemImage: String

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
        }
        .font(.title3.weight(.semibold))
        .accessibilityAddTraits(.isHeader)
    }
}

/// The processes using the most CPU right now, as detail rows with app icons.
struct TopProcessesList: View {
    let count: Int

    @Environment(ProcessorMonitor.self) private var processor

    var body: some View {
        let top = processor.topProcesses(count)
        if top.isEmpty {
            DetailRow(title: processor.processesUpdated == nil ? "Measuring…" : "No Activity", value: "")
        } else {
            ForEach(Array(top.enumerated()), id: \.element.id) { index, entry in
                if index > 0 { Divider() }
                HStack(spacing: 6) {
                    ProcessIcon(entry: entry)
                    Text(entry.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(Text(entry.displayApplicationName))
                    Spacer(minLength: 16)
                    Text(ProcessFormat.cpu(entry))
                        .monospacedDigit()
                        .layoutPriority(1)
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A titled column of detail rows.
struct StatGroup<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
                .padding(.bottom, 2)
            VStack(spacing: 0) {
                content
            }
        }
        .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
    }
}

/// An unobtrusive inline notice for the disconnected state.
struct StatusBanner: View {
    let systemImage: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

#Preview {
    OverviewView()
        .appEnvironment(AppEnvironment.shared)
        .frame(width: 900, height: 700)
}
