import Charts
import SwiftUI

/// Details, recent CPU history and actions for the selected process.
struct ProcessInspectorView: View {
    let entry: ProcessEntry?
    let actions: ProcessActionController

    var body: some View {
        if let entry {
            ScrollView {
                ProcessInspectorContent(entry: entry, actions: actions)
                    .padding(16)
            }
        } else {
            ContentUnavailableView(
                "No Process Selected",
                systemImage: "cpu",
                description: Text("Select a process to see its details.")
            )
        }
    }
}

private struct ProcessInspectorContent: View {
    let entry: ProcessEntry
    let actions: ProcessActionController

    @Environment(ProcessorMonitor.self) private var processor

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header

            if !entry.hasDetails {
                Label {
                    Text("This process belongs to \(entry.user). macOS doesn’t allow reading the CPU time, threads or memory of other users’ processes.")
                } icon: {
                    Image(systemName: "lock")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            if entry.hasDetails {
                VStack(alignment: .leading, spacing: 8) {
                    Text("CPU Usage")
                        .font(.headline)
                    ProcessCPUHistoryChart(points: processor.history(for: entry.identity))
                        .frame(height: 110)
                    Text("Last \(Duration.seconds(ProcessorMonitor.processHistoryDuration).formatted(.units(allowed: [.minutes], width: .wide))), relative to one core", comment: "Process CPU history caption")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            StatGroup("Usage") {
                DetailRow(title: "% CPU", value: ProcessFormat.cpu(entry))
                Divider()
                DetailRow(title: "CPU Time", value: ProcessFormat.cpuTime(entry))
                Divider()
                DetailRow(title: "Threads", value: ProcessFormat.threads(entry))
                Divider()
                DetailRow(title: "Memory", value: ProcessFormat.memory(entry))
                    .help(Text("Physical memory footprint, as shown in Activity Monitor."))
                Divider()
                DetailRow(title: "Resident Memory", value: entry.residentSize?.formattedBytes ?? ProcessFormat.unavailable)
                    .help(Text("Pages currently in RAM, including memory shared with other processes."))
                Divider()
                DetailRow(title: "Virtual Size", value: entry.virtualSize?.formattedBytes ?? ProcessFormat.unavailable)
                    .help(Text("Reserved address space. Most of it isn’t backed by RAM, so it isn’t memory in use."))
            }

            StatGroup("Process") {
                DetailRow(title: "PID", value: String(entry.pid))
                Divider()
                DetailRow(title: "Parent PID", value: String(entry.parentPID))
                Divider()
                DetailRow(title: "User", value: entry.user)
                Divider()
                DetailRow(title: "State", value: entry.state.localizedName)
                Divider()
                DetailRow(title: "Started", value: entry.startDate.formatted(date: .abbreviated, time: .shortened))
            }

            VStack(alignment: .leading, spacing: 10) {
                if let bundleIdentifier = entry.bundleIdentifier {
                    PathRow(title: "Bundle Identifier", value: bundleIdentifier)
                }
                if let path = entry.executablePath {
                    PathRow(title: "Executable", value: path)
                }
            }

            actionButtons
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: 12) {
            ProcessIcon(entry: entry, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.displayApplicationName)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
                    .textSelection(.enabled)
                if entry.name != entry.displayApplicationName {
                    Text(entry.name)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var actionButtons: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(entry.isRegularApplication ? "Show Application" : "Open Application") { actions.open(entry) }
                    .disabled(!ProcessActions.canOpen(entry))
                Button("Show in Finder") { ProcessActions.revealInFinder(entry) }
                    .disabled(!ProcessActions.canReveal(entry))
            }
            HStack {
                Button("Quit") { actions.quit(entry) }
                Button("Force Quit…") { actions.confirmForceQuit(entry) }
            }
            .disabled(!ProcessActions.canQuit(entry))
            if !ProcessActions.canQuit(entry) {
                Text(quitUnavailableReason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .controlSize(.regular)
    }

    private var quitUnavailableReason: LocalizedStringKey {
        if entry.pid == ProcessInfo.processInfo.processIdentifier {
            "Use Quit Taskmanager to quit this app."
        } else if entry.state == .zombie {
            "The process has already exited."
        } else {
            "Only your own processes can be quit."
        }
    }
}

/// Caption above a selectable, wrapping monospaced value (for long identifiers and paths).
private struct PathRow: View {
    let title: LocalizedStringKey
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Recent CPU usage of one process, as a fraction of one core.
struct ProcessCPUHistoryChart: View {
    let points: [ProcessCPUPoint]

    @Environment(AppSettings.self) private var settings

    var body: some View {
        let now = points.last?.date ?? .now
        let domain = now.addingTimeInterval(-ProcessorMonitor.processHistoryDuration)...now
        // Scale to at least one full core so a mostly idle process isn't magnified.
        let yMax = max(1, ((points.map(\.usage).max() ?? 0) * 1.1 * 2).rounded(.up) / 2)

        Chart(points) { point in
            LiveChart.band(CPUSeries.user, at: point.date, from: 0, to: point.usage, settings: settings)
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...yMax)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, yMax]) { value in
                if settings.showsChartGrid {
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                }
                AxisValueLabel {
                    if let fraction = value.as(Double.self) {
                        Text(fraction.formattedPercent())
                            .monospacedDigit()
                    }
                }
            }
        }
        .chartPlotStyle { $0.clipped() }
        .overlay {
            if points.count < 2 {
                Text("Collecting…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel(Text("Process CPU history"))
        .accessibilityValue(Text((points.last?.usage ?? 0).formattedPercent(fractionDigits: 1)))
    }
}
