import SwiftUI

/// Processes by memory footprint, from the Processor's process table.
struct MemoryProcessesView: View {
    @Environment(ProcessorMonitor.self) private var processor
    @Environment(MemoryMonitor.self) private var memory
    @Environment(AppSettings.self) private var settings
    /// Background processes use memory too, so they're included by default here.
    @SceneStorage("memoryIncludesBackgroundProcesses") private var includesBackgroundProcesses = true
    @SceneStorage("showsMemoryInspector") private var showsInspector = true
    @SceneStorage("memoryTableColumns") private var columnCustomization = TableColumnCustomization<ProcessEntry>()
    @State private var searchText = ""
    @State private var sortOrder = [KeyPathComparator(\ProcessEntry.memorySortKey, order: .reverse)]
    @State private var selection: ProcessIdentity?
    @State private var actions = ProcessActionController()

    var body: some View {
        let rows = filteredProcesses
        VStack(spacing: 0) {
            table(rows)
            Divider()
            footer(rows)
        }
        .inspector(isPresented: inspectorPresented) {
            ProcessInspectorView(entry: selection.flatMap(processor.process(with:)), actions: actions)
                .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
        }
        .searchable(text: $searchText, placement: .toolbar, prompt: Text("Name, PID, user or bundle ID"))
        .toolbar {
            ToolbarItem {
                Menu {
                    Toggle("Include Background Processes", isOn: $includesBackgroundProcesses)
                } label: {
                    Label("Filter Processes", systemImage: "line.3.horizontal.decrease")
                }
                .menuIndicator(.hidden)
                .foregroundStyle(includesBackgroundProcesses ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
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

    private func table(_ rows: [ProcessEntry]) -> some View {
        let formatter = settings.memoryFormatter
        return Table(rows, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columnCustomization) {
            TableColumn("Application", value: \.applicationSortKey) { entry in
                HStack(spacing: 6) {
                    ProcessIcon(entry: entry)
                    Text(entry.displayApplicationName).lineLimit(1)
                }
            }
            .width(min: 120, ideal: 160)
            .customizationID("application")

            TableColumn("Process", value: \.nameSortKey) { entry in
                Text(entry.name).lineLimit(1).truncationMode(.middle)
            }
            .width(min: 90, ideal: 130)
            .customizationID("process")

            TableColumn("Memory", value: \.memorySortKey) { entry in
                restricted(entry.memoryFootprint.map(formatter.string) ?? ProcessFormat.unavailable, entry)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 70, ideal: 84)
            .customizationID("memory")

            TableColumn("Resident", value: \.residentSortKey) { entry in
                restricted(entry.residentSize.map(formatter.string) ?? ProcessFormat.unavailable, entry)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 70, ideal: 84)
            .customizationID("resident")
            .defaultVisibility(.hidden)

            TableColumn("Virtual Size", value: \.virtualSortKey) { entry in
                restricted(entry.virtualSize.map(formatter.string) ?? ProcessFormat.unavailable, entry)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 76, ideal: 90)
            .customizationID("virtual")
            .defaultVisibility(.hidden)

            TableColumn("% CPU", value: \.cpuSortKey) { entry in
                restricted(ProcessFormat.cpu(entry), entry)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 56, ideal: 64)
            .customizationID("cpu")

            TableColumn("Threads", value: \.threadSortKey) { entry in
                restricted(ProcessFormat.threads(entry), entry)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 50, ideal: 56)
            .customizationID("threads")

            TableColumn("PID", value: \.pidSortKey) { entry in
                Text(String(entry.pid))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 44, ideal: 52)
            .customizationID("pid")

            TableColumn("User", value: \.userSortKey) { entry in
                Text(entry.user).lineLimit(1).foregroundStyle(.secondary)
            }
            .width(min: 56, ideal: 76)
            .customizationID("user")
        }
        .contextMenu(forSelectionType: ProcessIdentity.self) { identities in
            if let identity = identities.first, let entry = processor.process(with: identity) {
                ProcessActionMenuItems(entry: entry, controller: actions)
            }
        } primaryAction: { identities in
            if let identity = identities.first {
                selection = identity
                inspectorPresented.wrappedValue = true
            }
        }
        .overlay {
            if processor.processesUpdated == nil {
                ProgressView()
            } else if rows.isEmpty {
                ContentUnavailableView("No Matching Processes", systemImage: "magnifyingglass", description: Text("Try a different search or filter."))
            }
        }
    }

    @ViewBuilder
    private func restricted(_ value: String, _ entry: ProcessEntry) -> some View {
        if entry.hasDetails {
            Text(value).monospacedDigit()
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
            Text("Memory is each process’s physical footprint. Processes share memory, so footprints don’t add up to memory used (\(settings.memoryFormatter.string(memory.current.used))). Virtual size is reserved address space, not RAM.", comment: "Memory table footer")
                .lineLimit(1)
                .truncationMode(.tail)
                .help(Text("Memory is each process’s physical footprint, as in Activity Monitor. Processes share memory and the kernel uses memory of its own, so footprints don’t add up to memory used. Virtual size is reserved address space, most of which isn’t backed by RAM."))
            Spacer()
            Text("\(rows.count) of \(processor.processes.count) processes")
                .monospacedDigit()
                .fixedSize()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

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

    private var filteredProcesses: [ProcessEntry] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        return processor.processes
            .filter { includesBackgroundProcesses || $0.isRegularApplication }
            .filter { entry in
                guard !query.isEmpty else { return true }
                return [entry.name, entry.applicationName ?? "", entry.bundleIdentifier ?? "", entry.user, String(entry.pid)]
                    .contains { $0.localizedCaseInsensitiveContains(query) }
            }
            .sortedForTable(using: sortOrder)
    }
}

#Preview {
    MemoryProcessesView()
        .appEnvironment(AppEnvironment.shared)
        .frame(width: 1000, height: 700)
}
