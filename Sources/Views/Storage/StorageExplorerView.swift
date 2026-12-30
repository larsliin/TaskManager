import AppKit
import Observation
import SwiftUI

/// Lists one folder at a time and measures its subfolders in the background.
///
/// Only the visible folder is listed; subfolder sizes are measured concurrently (a few at a
/// time) and cached for the session, and sizes from the last analysis are used when known. So
/// browsing never scans the whole file system.
@Observable
final class ExplorerModel {
    private(set) var path: String
    private(set) var items: [ExplorerItem] = []
    private(set) var isListing = false
    private(set) var errorMessage: String?
    private(set) var measuringCount = 0
    private(set) var backStack: [String] = []

    @ObservationIgnored private var task: Task<Void, Never>?

    /// Subfolders measured at the same time.
    static let concurrentMeasurements = 3

    init(path: String = NSHomeDirectory()) {
        self.path = path
    }

    var total: DirectorySummary {
        var summary = DirectorySummary()
        for item in items {
            if let itemSummary = item.summary {
                summary.add(itemSummary)
            } else if item.kind != .symbolicLink {
                summary.isIncomplete = true
            }
        }
        return summary
    }

    func open(_ newPath: String, storage: StorageMonitor, recordingHistory: Bool = true) {
        if recordingHistory, newPath != path { backStack.append(path) }
        path = newPath
        load(storage: storage)
    }

    func goBack(storage: StorageMonitor) {
        guard let previous = backStack.popLast() else { return }
        path = previous
        load(storage: storage)
    }

    func goUp(storage: StorageMonitor) {
        guard path != "/" else { return }
        open((path as NSString).deletingLastPathComponent, storage: storage)
    }

    /// Lists the current folder, then measures every subfolder whose size isn't known yet.
    func load(storage: StorageMonitor, remeasure: Bool = false) {
        task?.cancel()
        if remeasure { storage.clearMeasurements(under: path) }
        let folder = path
        isListing = true
        errorMessage = nil
        items = []
        measuringCount = 0

        task = Task { [weak self] in
            let listing = await Self.list(folder)
            guard let self, !Task.isCancelled else { return }
            self.isListing = false
            switch listing {
            case .failure(let error):
                self.errorMessage = error.localizedDescription
                return
            case .success(var listed):
                for index in listed.indices where listed[index].summary == nil {
                    listed[index].summary = storage.cachedSummary(for: listed[index].path)
                }
                self.items = listed
            }

            let pending = self.items.filter { $0.summary == nil && !$0.isInaccessible }.map(\.path)
            self.measuringCount = pending.count
            await withTaskGroup(of: (String, DirectorySummary).self) { group in
                var iterator = pending.makeIterator()
                for _ in 0..<Self.concurrentMeasurements {
                    guard let next = iterator.next() else { break }
                    group.addTask { (next, await Self.measure(next)) }
                }
                for await (measuredPath, summary) in group {
                    guard !Task.isCancelled else { break }
                    storage.storeMeasurement(summary, for: measuredPath)
                    if let index = self.items.firstIndex(where: { $0.path == measuredPath }) {
                        self.items[index].summary = summary
                    }
                    self.measuringCount -= 1
                    if let next = iterator.next() {
                        group.addTask { (next, await Self.measure(next)) }
                    }
                }
                group.cancelAll()
            }
        }
    }

    func cancel() {
        task?.cancel()
    }

    // MARK: - Background work

    @concurrent
    private nonisolated static func measure(_ path: String) async -> DirectorySummary {
        StorageScanner.measure(path)
    }

    @concurrent
    private nonisolated static func list(_ folder: String) async -> Result<[ExplorerItem], Error> {
        let keys: [URLResourceKey] = [
            .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .contentModificationDateKey,
            .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isReadableKey,
        ]
        do {
            let urls = try FileManager.default.contentsOfDirectory(
                at: URL(filePath: folder, directoryHint: .isDirectory),
                includingPropertiesForKeys: keys,
                options: []
            )
            let items = urls.compactMap { url -> ExplorerItem? in
                // The file may have disappeared since the listing; skip it.
                guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
                let path = url.path(percentEncoded: false).trimmingSuffix("/")
                let kind: ExplorerItem.Kind
                if values.isSymbolicLink == true {
                    kind = .symbolicLink
                } else if values.isPackage == true {
                    kind = .package
                } else if values.isDirectory == true {
                    kind = .folder
                } else {
                    kind = .file
                }
                var item = ExplorerItem(path: path, name: url.lastPathComponent, kind: kind, modified: values.contentModificationDate)
                if kind == .file || kind == .symbolicLink {
                    let bytes = values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0
                    item.summary = DirectorySummary(bytes: Int64(bytes), fileCount: 1, modified: values.contentModificationDate)
                } else if values.isReadable == false {
                    item.isInaccessible = true
                    item.summary = DirectorySummary(isIncomplete: true)
                }
                return item
            }
            return .success(items)
        } catch {
            return .failure(error)
        }
    }
}

/// Browse folders and see what uses the most space.
struct StorageExplorerView: View {
    @Environment(StorageMonitor.self) private var storage
    @Environment(AppSettings.self) private var settings
    @State private var model = ExplorerModel()
    @State private var searchText = ""
    @State private var selection: Set<ExplorerItem.ID> = []
    @State private var sortOrder = [KeyPathComparator(\ExplorerItem.sizeSortKey, order: .reverse)]
    @SceneStorage("explorerTableColumns") private var columnCustomization = TableColumnCustomization<ExplorerItem>()

    var body: some View {
        let rows = filteredItems
        let folderTotal = model.total
        VStack(spacing: 0) {
            pathBar
            Divider()
            Table(rows, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columnCustomization) {
                TableColumn("Name", value: \.nameSortKey) { item in
                    HStack(spacing: 6) {
                        FileIcon(path: item.path)
                        Text(item.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if item.kind == .symbolicLink {
                            Image(systemName: "arrowshape.turn.up.right")
                                .imageScale(.small)
                                .foregroundStyle(.secondary)
                                .help(Text("Symbolic link — not followed, so its target isn’t counted here."))
                        }
                        if item.isInaccessible {
                            Image(systemName: "lock")
                                .imageScale(.small)
                                .foregroundStyle(.secondary)
                                .help(Text("Taskmanager doesn’t have permission to read this folder."))
                        }
                    }
                }
                .width(min: 160, ideal: 260)
                .customizationID("name")

                TableColumn("Size", value: \.sizeSortKey) { item in
                    sizeCell(item)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 74, ideal: 90)
                .customizationID("size")

                TableColumn("Share") { item in
                    ShareBar(fraction: (item.summary?.bytes ?? 0).fraction(of: folderTotal.bytes))
                }
                .width(min: 50, ideal: 80)
                .customizationID("share")

                TableColumn("Files", value: \.fileCountSortKey) { item in
                    Text(item.kind == .folder || item.kind == .package ? (item.summary?.fileCount.formatted() ?? "") : "")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 50, ideal: 64)
                .customizationID("files")

                TableColumn("Folders", value: \.folderCountSortKey) { item in
                    Text(item.kind == .folder || item.kind == .package ? (item.summary?.folderCount.formatted() ?? "") : "")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 50, ideal: 64)
                .customizationID("folders")

                TableColumn("Modified", value: \.modifiedSortKey) { item in
                    Text(item.modified.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .width(min: 110, ideal: 140)
                .customizationID("modified")

                TableColumn("Location") { item in
                    Text(verbatim: abbreviated(item.parentPath))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .width(min: 100, ideal: 180)
                .customizationID("location")
                .defaultVisibility(.hidden)
            }
            .contextMenu(forSelectionType: ExplorerItem.ID.self) { ids in
                if let id = ids.first, let item = model.items.first(where: { $0.id == id }) {
                    if item.isNavigable {
                        Button("Open") { open(item.path) }
                    }
                    Button("Show in Finder") { Finder.reveal(item.path) }
                    Button("Copy Path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.path, forType: .string)
                    }
                }
            } primaryAction: { ids in
                guard let id = ids.first, let item = model.items.first(where: { $0.id == id }) else { return }
                if item.isNavigable {
                    open(item.path)
                } else {
                    Finder.reveal(item.path)
                }
            }
            .overlay {
                if model.isListing {
                    ProgressView()
                } else if let error = model.errorMessage {
                    ContentUnavailableView("Can’t Open Folder", systemImage: "lock", description: Text(error))
                } else if rows.isEmpty {
                    ContentUnavailableView(searchText.isEmpty ? "Empty Folder" : "No Matching Items", systemImage: "folder")
                }
            }
            Divider()
            footer(folderTotal)
        }
        .searchable(text: $searchText, placement: .toolbar, prompt: Text("Search this folder"))
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    model.goBack(storage: storage)
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .disabled(model.backStack.isEmpty)
                .help(Text("Go back"))
                Button {
                    model.goUp(storage: storage)
                } label: {
                    Label("Enclosing Folder", systemImage: "chevron.up")
                }
                .disabled(model.path == "/")
                .help(Text("Go to the enclosing folder"))
            }
            ToolbarItem {
                Menu {
                    Button("Home Folder") { open(NSHomeDirectory()) }
                    Button("Startup Disk") { open("/") }
                    let externals = storage.devices.userVisibleVolumes.filter { $0.mountPoint != "/" }
                    if !externals.isEmpty {
                        Divider()
                        ForEach(externals) { volume in
                            Button(volume.name) { open(volume.mountPoint) }
                        }
                    }
                    Divider()
                    Button("Choose Folder…") { chooseFolder() }
                } label: {
                    Label("Location", systemImage: "externaldrive")
                }
                .help(Text("Choose a location to explore"))
            }
            ToolbarItem {
                Button {
                    model.load(storage: storage, remeasure: true)
                } label: {
                    Label("Measure Again", systemImage: "arrow.clockwise")
                }
                .help(Text("Measure the sizes in this folder again"))
            }
        }
        .onAppear {
            if let requested = storage.explorerRequestedPath {
                storage.explorerRequestedPath = nil
                model.open(requested, storage: storage)
            } else if model.items.isEmpty {
                model.load(storage: storage)
            }
        }
        .onChange(of: storage.explorerRequestedPath) { _, requested in
            guard let requested else { return }
            storage.explorerRequestedPath = nil
            model.open(requested, storage: storage)
        }
        .onDisappear { model.cancel() }
    }

    // MARK: - Pieces

    private var pathBar: some View {
        HStack(spacing: 4) {
            let components = pathComponents
            ForEach(Array(components.enumerated()), id: \.offset) { index, component in
                if index > 0 {
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .foregroundStyle(.tertiary)
                }
                Button {
                    open(component.path)
                } label: {
                    HStack(spacing: 4) {
                        if index == 0 { FileIcon(path: component.path, size: 14) }
                        Text(component.name).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(index == components.count - 1 ? .primary : .secondary)
            }
            Spacer()
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private var pathComponents: [(name: String, path: String)] {
        var result: [(String, String)] = [(FileManager.default.displayName(atPath: "/"), "/")]
        var current = ""
        for component in model.path.split(separator: "/") {
            current += "/" + component
            result.append((FileManager.default.displayName(atPath: current), current))
        }
        return result
    }

    @ViewBuilder
    private func sizeCell(_ item: ExplorerItem) -> some View {
        if let summary = item.summary {
            SizeText(bytes: item.isInaccessible ? nil : summary.bytes, isIncomplete: summary.isIncomplete)
        } else {
            ProgressView()
                .controlSize(.mini)
        }
    }

    private func footer(_ total: DirectorySummary) -> some View {
        HStack(spacing: 8) {
            if model.measuringCount > 0 {
                ProgressView().controlSize(.mini)
                Text("Measuring \(model.measuringCount) folders…", comment: "Explorer progress")
            } else {
                Image(systemName: "info.circle")
                Text("Hard links are counted once; symbolic links aren’t followed; packages count as one item.")
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
            Text("\(model.items.count) items", comment: "Explorer item count")
            Text(verbatim: "·")
            SizeText(bytes: total.bytes, isIncomplete: total.isIncomplete)
            if total.sharedCloneBytes > 0 {
                Text("(\(settings.storageFormatter.string(total.sharedCloneBytes)) shared by clones)", comment: "Bytes shared with APFS clones")
                    .help(Text("APFS clones share storage. These bytes are counted for each clone, but may be stored only once."))
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private var filteredItems: [ExplorerItem] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let items = query.isEmpty ? model.items : model.items.filter { $0.name.localizedCaseInsensitiveContains(query) }
        return items.sorted(using: sortOrder)
    }

    private func open(_ path: String) {
        selection = []
        model.open(path, storage: storage)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(filePath: model.path)
        if panel.runModal() == .OK, let url = panel.url {
            open(url.path(percentEncoded: false).trimmingSuffix("/"))
        }
    }
}

/// A thin horizontal proportion bar for table cells.
private struct ShareBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.12))
                Capsule().fill(Color.accentColor.opacity(0.8))
                    .frame(width: fraction > 0 ? max(2, proxy.size.width * min(fraction, 1)) : 0)
            }
        }
        .frame(height: 5)
        .help(Text(fraction.formattedPercent(fractionDigits: 1)))
        .accessibilityLabel(Text("Share of folder"))
        .accessibilityValue(Text(fraction.formattedPercent(fractionDigits: 1)))
    }
}

#Preview {
    StorageExplorerView()
        .appEnvironment(AppEnvironment.shared)
        .frame(width: 900, height: 600)
}
