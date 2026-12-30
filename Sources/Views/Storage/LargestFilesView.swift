import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Size thresholds for Largest Files.
enum LargeFileThreshold: Hashable, Identifiable {
    case mb100
    case mb500
    case gb1
    case gb5
    case custom

    var id: Self { self }

    static let presets: [LargeFileThreshold] = [.mb100, .mb500, .gb1, .gb5]

    var bytes: Int64? {
        switch self {
        case .mb100: 100_000_000
        case .mb500: 500_000_000
        case .gb1: 1_000_000_000
        case .gb5: 5_000_000_000
        case .custom: nil
        }
    }

    var rawValue: String {
        switch self {
        case .mb100: "mb100"
        case .mb500: "mb500"
        case .gb1: "gb1"
        case .gb5: "gb5"
        case .custom: "custom"
        }
    }

    init(rawValue: String) {
        self = [.mb100, .mb500, .gb1, .gb5, .custom].first { $0.rawValue == rawValue } ?? .mb100
    }
}

/// The largest files and packages found by the last analysis.
struct LargestFilesView: View {
    @Environment(StorageMonitor.self) private var storage
    @Environment(AppSettings.self) private var settings
    @Environment(\.openSidebarItem) private var openSidebarItem
    @SceneStorage("largestFilesThreshold") private var thresholdRaw = LargeFileThreshold.mb100.rawValue
    /// Custom threshold in megabytes (at least the 50 MB the analysis records).
    @SceneStorage("largestFilesCustomMB") private var customMegabytes = 250
    @State private var sortOrder = [KeyPathComparator(\LargeItemRow.bytes, order: .reverse)]
    @State private var selection: Set<LargeItemRow.ID> = []
    @State private var searchText = ""

    private var threshold: LargeFileThreshold { LargeFileThreshold(rawValue: thresholdRaw) }

    private var minimumBytes: Int64 {
        threshold.bytes ?? Int64(max(customMegabytes, 50)) * 1_000_000
    }

    var body: some View {
        if storage.scanResult == nil {
            AnalysisRequiredView()
        } else {
            content
        }
    }

    private var content: some View {
        let rows = filteredRows
        return VStack(spacing: 0) {
            filterBar
            Divider()
            Table(rows, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.name) { row in
                    HStack(spacing: 6) {
                        FileIcon(path: row.item.path)
                        Text(row.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if row.isPotentiallyRemovable {
                            Image(systemName: "sparkles")
                                .imageScale(.small)
                                .foregroundStyle(.secondary)
                                .help(Text(row.removableReason))
                        }
                    }
                }
                .width(min: 160, ideal: 240)
                TableColumn("Size", value: \.bytes) { row in
                    SizeText(bytes: row.bytes)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 70, ideal: 84)
                TableColumn("Kind", value: \.kind) { row in
                    Text(row.kind).foregroundStyle(.secondary).lineLimit(1)
                }
                .width(min: 80, ideal: 130)
                TableColumn("Location", value: \.location) { row in
                    Text(verbatim: row.location).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                .width(min: 100, ideal: 220)
                TableColumn("Modified", value: \.modified) { row in
                    Text(row.item.modified.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "—")
                        .foregroundStyle(.secondary)
                }
                .width(min: 80, ideal: 100)
            }
            .contextMenu(forSelectionType: LargeItemRow.ID.self) { ids in
                if let id = ids.first {
                    Button("Show in Finder") { Finder.reveal(id) }
                    Button("Show in Explorer") {
                        storage.explorerRequestedPath = (id as NSString).deletingLastPathComponent
                        openSidebarItem(.explorer)
                    }
                    Button("Copy Path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(id, forType: .string)
                    }
                }
            } primaryAction: { ids in
                if let id = ids.first { Finder.reveal(id) }
            }
            .overlay {
                if rows.isEmpty {
                    ContentUnavailableView("No Large Files", systemImage: "doc", description: Text("Nothing larger than \(settings.storageFormatter.string(minimumBytes)) was found."))
                }
            }
            Divider()
            footer(rows)
        }
        .searchable(text: $searchText, placement: .toolbar, prompt: Text("Name or location"))
    }

    private var filterBar: some View {
        HStack(spacing: 12) {
            Picker("Larger Than", selection: $thresholdRaw) {
                ForEach(LargeFileThreshold.presets) { preset in
                    // Thresholds are round decimal sizes, so they're labeled as such ("100 MB").
                    Text((preset.bytes ?? 0).formattedBytes).tag(preset.rawValue)
                }
                Text("Custom").tag(LargeFileThreshold.custom.rawValue)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            if threshold == .custom {
                Stepper(value: $customMegabytes, in: 50...1_000_000, step: 50) {
                    HStack(spacing: 4) {
                        TextField("Megabytes", value: $customMegabytes, format: .number)
                            .frame(width: 70)
                            .multilineTextAlignment(.trailing)
                        Text("MB", comment: "Unit after the custom size threshold field")
                    }
                }
                .fixedSize()
            }
            Spacer()
            AnalysisStatusView()
                .frame(maxWidth: 420)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func footer(_ rows: [LargeItemRow]) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
            Text("Packages such as apps and libraries are listed as one item. Items marked ✦ may be removable — review them in Finder. Nothing is deleted here.")
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            Text("\(rows.count) items · \(settings.storageFormatter.string(rows.reduce(0) { $0 + $1.bytes }))", comment: "Count and total size of listed large items")
                .monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private var filteredRows: [LargeItemRow] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let minimum = minimumBytes
        return (storage.scanResult?.largeItems ?? [])
            .filter { $0.bytes >= minimum }
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.parentPath.localizedCaseInsensitiveContains(query) }
            .map { LargeItemRow($0) }
            .sorted(using: sortOrder)
    }
}

/// A large item with display values precomputed for sorting.
struct LargeItemRow: Identifiable {
    let item: LargeItem
    let name: String
    let kind: String
    let location: String

    var id: String { item.path }
    var bytes: Int64 { item.bytes }
    var modified: Date { item.modified ?? .distantPast }

    init(_ item: LargeItem) {
        self.item = item
        name = item.name
        location = abbreviated(item.parentPath)
        let type = UTType(filenameExtension: item.fileExtension, conformingTo: item.isPackage ? .package : .data)
        kind = type.flatMap { $0.isDynamic ? nil : $0.localizedDescription }.map { $0.prefix(1).uppercased() + $0.dropFirst() }
            ?? (item.isPackage ? String(localized: "Package", comment: "File kind") : item.typeGroup.localizedName)
    }

    /// Downloads, disk images, archives and developer or cache data are often removable.
    var isPotentiallyRemovable: Bool {
        if item.locationKind?.isPotentiallyRemovable == true { return true }
        if item.locationKind == .downloads { return true }
        return item.typeGroup == .archives
    }

    var removableReason: String {
        if let kind = item.locationKind, kind.isPotentiallyRemovable {
            return String(localized: "In \(kind.localizedName), which can often be removed or regenerated.", comment: "Why a large file may be removable")
        }
        if item.locationKind == .downloads {
            return String(localized: "In Downloads; you may no longer need it.", comment: "Why a large file may be removable")
        }
        return String(localized: "Archives and disk images are often kept after their contents were installed or extracted.", comment: "Why a large file may be removable")
    }
}

#Preview {
    LargestFilesView()
        .appEnvironment(AppEnvironment.shared)
        .frame(width: 900, height: 600)
}
