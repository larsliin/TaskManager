import SwiftUI

/// Processor monitoring: live utilization, CPU activity history, and the process table with
/// an inspector for the selected process.
struct ProcessorView: View {
    @Environment(ProcessorMonitor.self) private var processor
    @Environment(AppSettings.self) private var settings
    /// Off by default: only applications are listed, which keeps the table short. Background
    /// processes (agents, daemons, helpers, system services) are opt-in.
    @SceneStorage("includesBackgroundProcesses") private var includesBackgroundProcesses = false
    @SceneStorage("showsProcessInspector") private var showsInspector = true
    @State private var searchText = ""
    @State private var sortOrder = [KeyPathComparator(\ProcessEntry.cpuSortKey, order: .reverse)]
    /// Column visibility and order, changed from the table header's context menu.
    @SceneStorage("processTableColumns") private var columnCustomization = TableColumnCustomization<ProcessEntry>()
    @State private var selection: ProcessIdentity?
    @State private var actions = ProcessActionController()

    var body: some View {
        // Filtered and sorted once per update; the table, overlay and footer share it.
        let rows = filteredProcesses
        VSplitView {
            ScrollView {
                // A separate view, so per-second chart updates don't re-sort the process table.
                ProcessorSummary()
                    .pageContent(padding: 24)
            }
            .frame(minHeight: 180, idealHeight: 400)

            VStack(spacing: 0) {
                table(rows)
                Divider()
                footer(rows)
            }
            .frame(minHeight: 200, idealHeight: 320)
        }
        .inspector(isPresented: inspectorPresented) {
            ProcessInspectorView(entry: selectedEntry, actions: actions)
                .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
        }
        .searchable(text: $searchText, placement: .toolbar, prompt: Text("Name, PID, user or bundle ID"))
        .toolbar {
            ToolbarItem {
                // A filter menu like Finder's and Mail's: plain glyph, no disclosure chevron; the
                // toggle renders as a checkmark item. Tinted while the list isn't the default.
                Menu {
                    Toggle("Include Background Processes", isOn: $includesBackgroundProcesses)
                } label: {
                    Label("Filter Processes", systemImage: "line.3.horizontal.decrease")
                }
                .menuIndicator(.hidden)
                .foregroundStyle(includesBackgroundProcesses ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .help(Text("Choose which processes to list"))
            }
            ToolbarItem {
                Toggle(isOn: inspectorPresented) {
                    Label("Process Inspector", systemImage: "sidebar.trailing")
                }
                .help(Text("Show or hide details for the selected process"))
            }
        }
        .processActionDialogs(actions)
        .task {
            await processor.trackProcesses()
        }
    }

    // MARK: - Table

    /// The default columns fit a default-size window with the inspector open, so the table doesn't
    /// scroll horizontally. Threads, User and State (also shown in the inspector) start hidden and
    /// can be shown from the header's context menu.
    private func table(_ rows: [ProcessEntry]) -> some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columnCustomization) {
            TableColumn("Application", value: \.applicationSortKey) { entry in
                HStack(spacing: 6) {
                    ProcessIcon(entry: entry)
                    Text(entry.displayApplicationName)
                        .lineLimit(1)
                }
            }
            .width(min: 120, ideal: 160)
            .customizationID("application")

            TableColumn("Process", value: \.nameSortKey) { entry in
                let name = Text(entry.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let path = entry.executablePath {
                    name.help(Text(verbatim: path))
                } else {
                    name
                }
            }
            .width(min: 90, ideal: 130)
            .customizationID("process")

            TableColumn("% CPU", value: \.cpuSortKey) { entry in
                restricted(ProcessFormat.cpu(entry), entry)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 56, ideal: 64)
            .customizationID("cpu")

            TableColumn("CPU Time", value: \.cpuTimeSortKey) { entry in
                restricted(ProcessFormat.cpuTime(entry), entry)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 76, ideal: 88)
            .customizationID("cpuTime")

            TableColumn("Threads", value: \.threadSortKey) { entry in
                restricted(ProcessFormat.threads(entry), entry)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 50, ideal: 56)
            .customizationID("threads")
            .defaultVisibility(.hidden)

            TableColumn("Memory", value: \.memorySortKey) { entry in
                restricted(ProcessFormat.memory(entry), entry)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 64, ideal: 74)
            .customizationID("memory")

            TableColumn("PID", value: \.pidSortKey) { entry in
                Text(String(entry.pid))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 44, ideal: 52)
            .customizationID("pid")

            TableColumn("User", value: \.userSortKey) { entry in
                Text(entry.user)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
            .width(min: 56, ideal: 76)
            .customizationID("user")
            .defaultVisibility(.hidden)

            TableColumn("State", value: \.stateSortKey) { entry in
                Text(entry.state.localizedName)
                    .foregroundStyle(entry.state == .running ? .primary : .secondary)
            }
            .width(min: 56, ideal: 68)
            .customizationID("state")
            .defaultVisibility(.hidden)
        }
        .contextMenu(forSelectionType: ProcessIdentity.self) { identities in
            if let identity = identities.first, let entry = processor.process(with: identity) {
                ProcessActionMenuItems(entry: entry, controller: actions)
            }
        } primaryAction: { identities in
            // Double-click opens the inspector for the process.
            if let identity = identities.first {
                selection = identity
                inspectorPresented.wrappedValue = true
            }
        }
        .overlay {
            if processor.processesUpdated == nil {
                ProgressView()
            } else if rows.isEmpty {
                ContentUnavailableView(
                    "No Matching Processes",
                    systemImage: "magnifyingglass",
                    description: Text("Try a different search or filter.")
                )
            }
        }
    }

    /// A numeric cell that explains, on hover, why a value is unavailable. Tooltips are only
    /// attached where needed; one per cell adds up across hundreds of rows.
    @ViewBuilder
    private func restricted(_ value: String, _ entry: ProcessEntry) -> some View {
        if entry.hasDetails {
            Text(value)
                .monospacedDigit()
        } else {
            Text(value)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
                .help(Text("macOS doesn’t allow reading details of processes owned by other users."))
        }
    }

    private func footer(_ rows: [ProcessEntry]) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text("% CPU is relative to one core, so busy processes can exceed 100 %.")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(Text("% CPU is relative to one core, so busy processes can exceed 100 %. Details of other users’ processes aren’t accessible."))
            Spacer()
            Text("\(rows.count) of \(processor.processes.count) processes")
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize()
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    // MARK: - Data

    /// Shows and hides the inspector without animation: sliding it resizes the CPU chart and
    /// the process table on every frame, which stutters.
    private var inspectorPresented: Binding<Bool> {
        Binding(
            get: { showsInspector },
            set: { newValue in
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { showsInspector = newValue }
            }
        )
    }

    private var selectedEntry: ProcessEntry? {
        selection.flatMap(processor.process(with:))
    }

    private var filteredProcesses: [ProcessEntry] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        return processor.processes
            .filter { includesBackgroundProcesses || $0.isRegularApplication }
            .filter { entry in
                guard !query.isEmpty else { return true }
                return [
                    entry.name,
                    entry.applicationName ?? "",
                    entry.bundleIdentifier ?? "",
                    entry.user,
                    String(entry.pid),
                ].contains { $0.localizedCaseInsensitiveContains(query) }
            }
            .sortedForTable(using: sortOrder)
    }
}

/// Live utilization, CPU activity history and processor details. Kept separate from the
/// process table so its per-sample updates don't re-evaluate (and re-sort) the table.
struct ProcessorSummary: View {
    @Environment(ProcessorMonitor.self) private var processor
    @SceneStorage("processorRange") private var range: GraphTimeRange = .fiveMinutes

    var body: some View {
        let now = processor.samples.last?.date ?? .now
        let stats = processor.statistics(for: range, now: now)
        VStack(alignment: .leading, spacing: 24) {
            ProcessorSpeedPanel(
                totalDetail: Text("Peak \(stats.peakTotal.formattedPercent()) in range", comment: "Highest CPU usage over the selected time range"),
                userDetail: Text("Average \(stats.averageUser.formattedPercent()) in range", comment: "Average over the selected time range"),
                systemDetail: Text("Average \(stats.averageSystem.formattedPercent()) in range", comment: "Average over the selected time range")
            )

            DashboardSection("CPU Activity") {
                ChartRangeControls<CPUSeries>(range: $range, ranges: ProcessorMonitor.timeRanges)
            } content: {
                CPUChart(samples: processor.series(for: range, now: now), domain: range.domain(endingAt: now))
                    .adaptiveChartHeight(min: 200, fraction: 0.5)
            }

            Divider()

            StatColumns {
                ProcessorDetailsGroup()
                StatGroup("Activity") {
                    SystemLoadRows()
                    Divider()
                    DetailRow(title: "Peak This Session", value: processor.peakTotal.formattedPercent())
                }
            }
        }
        .onAppear {
            // The 24-hour range is network-only; fall back if it was restored.
            if !ProcessorMonitor.timeRanges.contains(range) { range = .fiveMinutes }
        }
    }
}

/// Total, user, system and idle utilization as a `SpeedPanel`.
struct ProcessorSpeedPanel: View {
    var totalDetail: Text?
    var userDetail: Text?
    var systemDetail: Text?
    var showsIdle = true

    @Environment(ProcessorMonitor.self) private var processor

    var body: some View {
        let current = processor.current
        var items = [
            SpeedPanelItem.cpuTotal(current.total, detail: totalDetail),
            SpeedPanelItem(.user, fraction: current.user, detail: userDetail),
            SpeedPanelItem(.system, fraction: current.system, detail: systemDetail),
        ]
        if showsIdle {
            items.append(SpeedPanelItem(
                id: "cpu-idle",
                title: Text("Idle", comment: "Idle CPU percentage"),
                systemImage: "moon.zzz",
                value: .percent(current.idle)
            ))
        }
        return SpeedPanel(items: items)
    }
}

extension SpeedPanelItem {
    /// Total CPU usage (0…1).
    static func cpuTotal(_ fraction: Double, detail: Text? = nil) -> SpeedPanelItem {
        SpeedPanelItem(id: "cpu-total", title: Text("CPU", comment: "Total CPU usage"), systemImage: "cpu", value: .percent(fraction), detail: detail)
    }
}

/// Process and thread totals as detail rows.
struct SystemLoadRows: View {
    @Environment(ProcessorMonitor.self) private var processor

    var body: some View {
        DetailRow(title: "Processes", value: processor.load.map { $0.processCount.formatted() } ?? ProcessFormat.unavailable)
        Divider()
        DetailRow(title: "Threads", value: processor.load.map { $0.threadCount.formatted() } ?? ProcessFormat.unavailable)
    }
}

/// Processor model, architecture and core counts.
struct ProcessorDetailsGroup: View {
    @Environment(ProcessorMonitor.self) private var processor

    var body: some View {
        let details = processor.details
        StatGroup("Processor") {
            DetailRow(title: "Model", value: details.model ?? ProcessFormat.unavailable)
            Divider()
            DetailRow(title: "Architecture", value: details.architecture ?? ProcessFormat.unavailable)
            Divider()
            DetailRow(title: "Cores", value: coresDescription(details))
            Divider()
            DetailRow(title: "Logical Processors", value: details.logicalProcessors.formatted())
        }
    }

    /// "10 (4 Performance, 6 Efficiency)" on Apple silicon, otherwise just the count.
    private func coresDescription(_ details: ProcessorDetails) -> String {
        let total = details.physicalCores.formatted()
        guard details.coreClusters.count > 1 else { return total }
        let clusters = details.coreClusters
            .map { String(localized: "\($0.cores) \($0.name)", comment: "Core cluster, e.g. '4 Performance'") }
            .formatted(.list(type: .and, width: .narrow))
        return String(localized: "\(total) (\(clusters))", comment: "Core count with cluster breakdown")
    }
}

#Preview {
    ProcessorView()
        .appEnvironment(AppEnvironment.shared)
        .frame(width: 1000, height: 760)
}
