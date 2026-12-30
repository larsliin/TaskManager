import SwiftUI

/// Details for each storage category: what it contains, where, and how large.
struct DiskStorageView: View {
    @Environment(StorageMonitor.self) private var storage
    @Environment(AppSettings.self) private var settings

    private var categories: [StorageCategory] {
        StorageCategory.allCases.filter { $0 != .available && ($0 != .developer || settings.storageShowsDeveloperCategory) }
    }

    var body: some View {
        @Bindable var storage = storage
        VStack(spacing: 0) {
            HStack {
                Picker("Category", selection: $storage.focusedCategory) {
                    ForEach(categories) { category in
                        Text(category.localizedName).tag(category)
                    }
                }
                .pickerStyle(.menu)
                .fixedSize()
                Spacer()
                AnalysisStatusView()
                    .frame(maxWidth: 480)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            Divider()

            if storage.focusedCategory == .system || storage.focusedCategory == .unclassified || storage.scanResult != nil {
                content(for: storage.focusedCategory)
            } else {
                AnalysisRequiredView()
            }
        }
        .onAppear {
            if !categories.contains(storage.focusedCategory) { storage.focusedCategory = .system }
        }
        .task {
            if storage.devices.date == .distantPast { await storage.refreshDevices() }
        }
    }

    @ViewBuilder
    private func content(for category: StorageCategory) -> some View {
        switch category {
        case .applications:
            ApplicationsCategoryView()
        default:
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    CategoryIntro(category: category)
                    switch category {
                    case .system: SystemCategoryContent()
                    case .documents: DocumentsCategoryContent()
                    case .media: MediaCategoryContent()
                    case .developer: DeveloperCategoryContent()
                    case .otherIdentified: OtherCategoryContent()
                    case .unclassified: SystemDataContent()
                    case .applications, .available: EmptyView()
                    }
                }
                .pageContent(padding: 24)
            }
        }
    }
}

// MARK: - Shared pieces

private struct CategoryIntro: View {
    let category: StorageCategory

    @Environment(StorageMonitor.self) private var storage
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let segment = storage.segments().first { $0.category == category }
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                CategoryHeading(title: LocalizedStringKey(category.localizedName), systemImage: category.systemImage)
                Spacer()
                if let segment {
                    Text(settings.storageFormatter.string(segment.bytes))
                        .font(.title3.monospacedDigit())
                }
            }
            Text(category.summary)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let result = storage.scanResult, StorageCategory.scanned.contains(category), result.isIncomplete(category) {
                Label("Some folders couldn’t be read, so sizes in this category are lower bounds.", systemImage: "lock")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A measured folder with its size, location and actions.
struct LocationRow: View {
    let location: MeasuredLocation
    /// Show the bytes this location adds to its category (excluding nested measured folders).
    var showsOwnBytes = true

    @Environment(StorageMonitor.self) private var storage
    @Environment(AppSettings.self) private var settings
    @Environment(\.openSidebarItem) private var openSidebarItem

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            FileIcon(path: location.path, size: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(location.kind.localizedName)
                        .lineLimit(1)
                    if location.kind.isPotentiallyRemovable {
                        RemovableHint()
                    }
                }
                Text(verbatim: abbreviated(location.path))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if showsOwnBytes, location.ownBytes < location.summary.bytes {
                    Text("\(settings.storageFormatter.string(location.summary.bytes)) in total; the rest is listed separately", comment: "Folder total vs. its own share")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 2) {
                SizeText(bytes: showsOwnBytes ? location.ownBytes : location.summary.bytes, isIncomplete: location.summary.isIncomplete)
                Text("\(location.summary.fileCount.formatted()) files", comment: "File count")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
            Menu {
                Button("Show in Finder") { Finder.reveal(location.path) }
                Button("Show in Explorer") {
                    storage.explorerRequestedPath = location.path
                    openSidebarItem(.explorer)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(!Finder.exists(location.path))
            .accessibilityLabel(Text("Actions"))
        }
        .padding(.vertical, 6)
        .contextMenu {
            Button("Show in Finder") { Finder.reveal(location.path) }
            Button("Show in Explorer") {
                storage.explorerRequestedPath = location.path
                openSidebarItem(.explorer)
            }
        }
    }
}

/// "~/Documents" for paths in the home folder.
func abbreviated(_ path: String) -> String {
    (path as NSString).abbreviatingWithTildeInPath
}

private struct LocationList: View {
    let locations: [MeasuredLocation]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(locations.enumerated()), id: \.element.id) { index, location in
                if index > 0 { Divider() }
                LocationRow(location: location)
            }
        }
    }
}

/// Type, size and age breakdown of a category's files.
private struct BreakdownSections: View {
    let breakdown: FileBreakdown
    var typeOrder: [FileTypeGroup] = FileTypeGroup.allCases
    var tint: Color

    var body: some View {
        let total = breakdown.byType.values.reduce(0) { $0 + $1.bytes }
        StatColumns(columnWidth: 300) {
            StatGroup("By Type") {
                ForEach(typeOrder.filter { (breakdown.byType[$0]?.bytes ?? 0) > 0 }) { group in
                    let stats = breakdown.byType[group] ?? FileStats()
                    ProportionRow(title: group.localizedName, systemImage: group.systemImage, bytes: stats.bytes, total: total, count: stats.count, tint: tint)
                }
            }
            StatGroup("By File Size") {
                ForEach(FileSizeBucket.allCases.reversed()) { bucket in
                    let stats = breakdown.bySize[bucket] ?? FileStats()
                    ProportionRow(title: bucket.localizedName, bytes: stats.bytes, total: total, count: stats.count, tint: tint)
                }
            }
            StatGroup("By Last Modified") {
                ForEach(FileAgeBucket.allCases) { bucket in
                    let stats = breakdown.byAge[bucket] ?? FileStats()
                    ProportionRow(title: bucket.localizedName, bytes: stats.bytes, total: total, count: stats.count, tint: tint)
                }
            }
        }
    }
}

// MARK: - macOS & System

private struct SystemCategoryContent: View {
    @Environment(StorageMonitor.self) private var storage
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let container = storage.devices.startupContainer
        VStack(alignment: .leading, spacing: 24) {
            DashboardSection("System Volumes") {
                EmptyView()
            } content: {
                if let container {
                    VStack(spacing: 0) {
                        ForEach(Array(container.volumes.filter(\.role.isSystemRelated).enumerated()), id: \.element.id) { index, volume in
                            if index > 0 { Divider() }
                            SizeRow(
                                title: volume.name == volume.role.localizedName ? volume.name : "\(volume.name) (\(volume.role.localizedName))",
                                bytes: volume.capacityInUse,
                                caption: volume.role.explanation + (volume.mountPoint.map { " · " + $0 } ?? ""),
                                help: volume.deviceIdentifier
                            )
                        }
                    }
                    Text("These volumes share the free space of the startup disk’s APFS container. Each size is space actually in use, so together with the Data volume they add up to the container’s used space without double counting.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if storage.isLoadingDevices || storage.devices.date == .distantPast {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Reading volumes…")
                    }
                    .foregroundStyle(.secondary)
                } else {
                    Text("APFS volume information isn’t available.")
                        .foregroundStyle(.secondary)
                }
            }

            DashboardSection("System Support Files") {
                EmptyView()
            } content: {
                if let result = storage.scanResult {
                    LocationList(locations: result.locations(in: .system).sorted { $0.ownBytes > $1.ownBytes })
                    Text("Shared files in /Library on the Data volume, used by macOS and installed software for all users (fonts, plug-ins, shared app support). Taskmanager can’t read all of it without administrator access.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Analyze storage to measure system support files in /Library.")
                        .foregroundStyle(.secondary)
                }
            }

            DashboardSection("Virtual Memory") {
                EmptyView()
            } content: {
                VStack(spacing: 0) {
                    SizeRow(title: String(localized: "VM Volume"), bytes: container?.volumes(with: .vm).first?.capacityInUse,
                            caption: String(localized: "Swap files and the sleep image"))
                    Divider()
                    SizeRow(title: String(localized: "Swap in Use"), bytes: storage.devices.swap?.used)
                    Divider()
                    SizeRow(title: String(localized: "Swap Allocated"), bytes: storage.devices.swap?.total)
                }
                .frame(maxWidth: 560)
            }
        }
    }
}

// MARK: - System Data (unclassified)

private struct SystemDataContent: View {
    @Environment(StorageMonitor.self) private var storage
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let container = storage.devices.startupContainer
        let capacity = storage.capacity
        let unclassified = storage.segments().first { $0.category == .unclassified }?.bytes
        let virtualMemory = container.map { $0.volumes(with: .vm).reduce(0) { $0 + $1.capacityInUse } }
        let macOSVolumes = container.map { $0.volumes.filter { $0.role.isSystemRelated && $0.role != .vm }.reduce(0) { $0 + $1.capacityInUse } }
        let overhead = container?.overhead
        // Container metadata is part of used space but not of any volume, so it ends up in the
        // System Data remainder; show the rest of the remainder separately.
        let unattributed = unclassified.map { max($0 - (overhead ?? 0), 0) }

        VStack(alignment: .leading, spacing: 24) {
            DashboardSection("Where System Storage Goes") {
                EmptyView()
            } content: {
                VStack(alignment: .leading, spacing: 0) {
                    SizeRow(title: String(localized: "macOS Volumes"), bytes: macOSVolumes,
                            caption: String(localized: "System, Preboot, Recovery and Update volumes · in macOS & System"))
                    Divider()
                    SizeRow(title: String(localized: "Virtual Memory"), bytes: virtualMemory,
                            caption: String(localized: "Swap files and the sleep image · in macOS & System"))
                    Divider()
                    SizeRow(title: String(localized: "Container Metadata"), bytes: overhead,
                            caption: String(localized: "APFS bookkeeping for the startup disk · in System Data"))
                    Divider()
                    SizeRow(title: String(localized: "Unattributed Data"), bytes: unattributed,
                            caption: String(localized: "Used space on the Data volume that no analyzed folder accounts for · in System Data"))
                    if let purgeable = capacity?.purgeable, purgeable > 0 {
                        Text("Purgeable space (\(settings.storageFormatter.string(purgeable))) can be in any category; macOS frees it automatically when space is needed.", comment: "Purgeable note on System Data")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10)
                    }
                }
                .frame(maxWidth: 640)
            }

            DashboardSection("Identified Within System Data") {
                EmptyView()
            } content: {
                VStack(alignment: .leading, spacing: 0) {
                    if let result = storage.scanResult {
                        LocationList(locations: result.locations.filter { $0.category == nil && $0.kind != .externalVolume })
                        Divider()
                    }
                    DetailRow(title: "Local Snapshots", value: storage.devices.localSnapshotCount.map { $0.formatted() } ?? "—")
                        .help(Text("macOS doesn’t report the size of individual snapshots. Their space is part of the Data volume."))
                }
                .frame(maxWidth: 640)
            }

            DashboardSection("Why Some Storage Can’t Be Classified") {
                EmptyView()
            } content: {
                VStack(alignment: .leading, spacing: 8) {
                    bullet("Protected folders, such as Mail, Messages and Safari data, can’t be read without Full Disk Access.")
                    bullet("Other users’ home folders and most system files outside your home folder belong to other accounts.")
                    if let result = storage.scanResult {
                        if !settings.storageScansAppContainers {
                            bullet("Other apps’ data containers are skipped unless you allow them in Settings, because macOS asks for permission to read them.")
                        }
                        if result.inaccessibleCount > 0 {
                            bullet("\(result.inaccessibleCount.formatted()) folders couldn’t be read during the last analysis.")
                        }
                        if !result.skippedPaths.isEmpty {
                            bullet("\(result.skippedPaths.count.formatted()) folders were skipped by your exclusions.")
                        }
                    }
                    bullet("Local snapshots keep deleted and changed files until macOS removes them.")
                    bullet("Files created or deleted since the last analysis.")
                    bullet("Not all of this is reserved by macOS: caches, logs and app support files here are often removable.")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            if let result = storage.scanResult {
                LargestFoldersSection(result: result)
            }
        }
    }

    private func bullet(_ text: LocalizedStringKey) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "circle.fill").font(.system(size: 4))
        }
    }
}

/// The largest folders recorded by the analysis, preferring the most specific folder: a folder
/// is skipped when one of its subfolders holds most of its size.
private struct LargestFoldersSection: View {
    let result: StorageScanResult

    @Environment(StorageMonitor.self) private var storage
    @Environment(\.openSidebarItem) private var openSidebarItem

    var body: some View {
        DashboardSection("Largest Folders on Disk") {
            Text("All categories, to the depth of the last analysis")
                .font(.caption)
                .foregroundStyle(.tertiary)
        } content: {
            VStack(spacing: 0) {
                ForEach(Array(folders.enumerated()), id: \.element.path) { index, folder in
                    if index > 0 { Divider() }
                    HStack(spacing: 10) {
                        FileIcon(path: folder.path, size: 20)
                        Text(verbatim: abbreviated(folder.path))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 12)
                        SizeText(bytes: folder.summary.bytes, isIncomplete: folder.summary.isIncomplete)
                        Button("Explore") {
                            storage.explorerRequestedPath = folder.path
                            openSidebarItem(.explorer)
                        }
                        .controlSize(.small)
                    }
                    .padding(.vertical, 6)
                    .contextMenu {
                        Button("Show in Finder") { Finder.reveal(folder.path) }
                    }
                }
            }
            .frame(maxWidth: 760)
        }
    }

    private var folders: [(path: String, summary: DirectorySummary)] {
        let rulePaths = Set(result.locations.map(\.path))
        var largestChild: [String: Int64] = [:]
        for (path, summary) in result.directories {
            let parent = (path as NSString).deletingLastPathComponent
            largestChild[parent] = max(largestChild[parent] ?? 0, summary.bytes)
        }
        return result.directories
            .filter { path, summary in
                !rulePaths.contains(path) && summary.bytes > 0 && (largestChild[path] ?? 0) < summary.bytes * 8 / 10
            }
            .sorted { $0.value.bytes > $1.value.bytes }
            .prefix(15)
            .map { ($0.key, $0.value) }
    }
}

// MARK: - Documents

private struct DocumentsCategoryContent: View {
    @Environment(StorageMonitor.self) private var storage

    var body: some View {
        if let result = storage.scanResult {
            VStack(alignment: .leading, spacing: 24) {
                DashboardSection("Locations") {
                    EmptyView()
                } content: {
                    LocationList(locations: result.locations(in: .documents).sorted { $0.ownBytes > $1.ownBytes })
                }
                BreakdownSections(
                    breakdown: result.documentBreakdown,
                    typeOrder: [.documents, .pdf, .images, .videos, .audio, .archives, .libraries, .applications, .other],
                    tint: StorageCategory.documents.color
                )
                Text("Packages such as Pages documents and libraries count as one item. Files in iCloud Drive that aren’t downloaded take no space and aren’t counted.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Photos & Media

private struct MediaCategoryContent: View {
    @Environment(StorageMonitor.self) private var storage
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if let result = storage.scanResult {
            let breakdown = result.mediaBreakdown
            let total = breakdown.byType.values.reduce(0) { $0 + $1.bytes }
            VStack(alignment: .leading, spacing: 24) {
                StatColumns(columnWidth: 300) {
                    StatGroup("Media") {
                        ForEach([FileTypeGroup.images, .videos, .audio, .libraries, .other], id: \.self) { group in
                            let stats = breakdown.byType[group] ?? FileStats()
                            ProportionRow(title: mediaName(group), systemImage: group.systemImage, bytes: stats.bytes, total: total, count: stats.count, tint: StorageCategory.media.color)
                        }
                    }
                    StatGroup("Locations") {
                        ForEach(result.locations(in: .media).sorted { $0.ownBytes > $1.ownBytes }) { location in
                            ProportionRow(title: location.kind.localizedName, bytes: location.ownBytes, total: max(total, 1), tint: StorageCategory.media.color)
                        }
                    }
                }

                DashboardSection("Libraries") {
                    EmptyView()
                } content: {
                    if result.mediaLibraries.isEmpty {
                        Text("No photo or media libraries were found in your Pictures, Movies or Music folders.")
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(result.mediaLibraries.enumerated()), id: \.element.id) { index, library in
                                if index > 0 { Divider() }
                                HStack(spacing: 10) {
                                    FileIcon(path: library.path, size: 24)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(library.name).lineLimit(1)
                                        Text(verbatim: abbreviated(library.parentPath))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    SizeText(bytes: library.bytes)
                                    RevealButton(path: library.path, label: "Show")
                                        .labelStyle(.titleOnly)
                                        .controlSize(.small)
                                }
                                .padding(.vertical, 6)
                            }
                        }
                    }
                    Text("Libraries are measured as a whole and never modified. The Photos library may be partly unreadable without Full Disk Access, in which case its size is a lower bound. Voice Memos recordings are kept in an app container and aren’t included.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func mediaName(_ group: FileTypeGroup) -> String {
        switch group {
        case .images: String(localized: "Photos & Images", comment: "Media group")
        case .videos: String(localized: "Videos", comment: "Media group")
        case .audio: String(localized: "Music & Audio Recordings", comment: "Media group")
        case .libraries: String(localized: "Media Libraries", comment: "Media group")
        default: String(localized: "Other Files", comment: "Media group")
        }
    }
}

// MARK: - Developer

private struct DeveloperCategoryContent: View {
    @Environment(StorageMonitor.self) private var storage

    var body: some View {
        if let result = storage.scanResult {
            let locations = result.locations(in: .developer).filter { $0.summary.bytes > 0 }.sorted { $0.ownBytes > $1.ownBytes }
            VStack(alignment: .leading, spacing: 16) {
                if locations.isEmpty {
                    Text("No developer data was found.")
                        .foregroundStyle(.secondary)
                } else {
                    LocationList(locations: locations)
                }
                Text("Derived Data, device support files and package caches are regenerated when needed. Review them in Finder; Taskmanager doesn’t delete anything from Storage.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Other user data

private struct OtherCategoryContent: View {
    @Environment(StorageMonitor.self) private var storage

    var body: some View {
        if let result = storage.scanResult {
            VStack(alignment: .leading, spacing: 24) {
                DashboardSection("Locations") {
                    EmptyView()
                } content: {
                    LocationList(locations: result.locations(in: .otherIdentified).sorted { $0.ownBytes > $1.ownBytes })
                    if let volumes = storage.devices.startupContainer?.volumes.filter({ $0.role == .none || $0.role == .other }), !volumes.isEmpty {
                        ForEach(volumes) { volume in
                            Divider()
                            SizeRow(title: volume.name, bytes: volume.capacityInUse, caption: String(localized: "Additional volume in the startup container"))
                        }
                    }
                }
                LargestFoldersSection(result: result)
            }
        }
    }
}

// MARK: - Applications

private struct ApplicationsCategoryView: View {
    @Environment(StorageMonitor.self) private var storage
    @Environment(AppSettings.self) private var settings
    @State private var sortOrder = [KeyPathComparator(\ApplicationStorage.bundleSortKey, order: .reverse)]
    @State private var selection: ApplicationStorage.ID?
    @State private var searchText = ""

    var body: some View {
        let apps = filtered
        HSplitView {
            VStack(spacing: 0) {
                Table(apps, selection: $selection, sortOrder: $sortOrder) {
                    TableColumn("Application", value: \.nameSortKey) { app in
                        HStack(spacing: 6) {
                            FileIcon(path: app.path)
                            Text(app.name).lineLimit(1)
                        }
                    }
                    .width(min: 120, ideal: 180)
                    TableColumn("Version", value: \.versionSortKey) { app in
                        Text(app.version ?? "—").foregroundStyle(.secondary).lineLimit(1)
                    }
                    .width(min: 50, ideal: 70)
                    TableColumn("App Size", value: \.bundleSortKey) { app in
                        SizeText(bytes: app.bundle.bytes, isIncomplete: app.bundle.isIncomplete)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(min: 70, ideal: 84)
                    TableColumn("Support Data", value: \.supportSortKey) { app in
                        SizeText(bytes: app.supportItems.isEmpty ? nil : app.supportBytes)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(min: 80, ideal: 96)
                    TableColumn("Location", value: \.locationSortKey) { app in
                        Text(verbatim: abbreviated(app.location)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    .width(min: 80, ideal: 120)
                }
                .contextMenu(forSelectionType: ApplicationStorage.ID.self) { ids in
                    if let id = ids.first {
                        Button("Show in Finder") { Finder.reveal(id) }
                    }
                }
                Divider()
                HStack {
                    Text("App Size is the bundle alone. Support Data is identifiable data the app keeps in your Library folder.")
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer()
                    Text("\(apps.count) apps", comment: "Number of applications")
                        .monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
            }
            .frame(minWidth: 420, maxHeight: .infinity)

            ApplicationDetail(app: apps.first { $0.id == selection })
                .frame(minWidth: 240, idealWidth: 270, maxWidth: 340, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .searchable(text: $searchText, placement: .toolbar, prompt: Text("Application name or bundle ID"))
    }

    private var filtered: [ApplicationStorage] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let apps = (storage.scanResult?.applications ?? []).filter { app in
            query.isEmpty || app.name.localizedCaseInsensitiveContains(query) || (app.bundleIdentifier ?? "").localizedCaseInsensitiveContains(query)
        }
        return apps.sorted(using: sortOrder)
    }
}

private struct ApplicationDetail: View {
    let app: ApplicationStorage?

    @Environment(AppSettings.self) private var settings

    var body: some View {
        if let app {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        FileIcon(path: app.path, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name).font(.title3.weight(.semibold))
                            if let version = app.version {
                                Text("Version \(version)", comment: "App version").foregroundStyle(.secondary)
                            }
                        }
                    }
                    StatGroup("Storage") {
                        SizeRow(title: String(localized: "App Bundle"), bytes: app.bundle.bytes, isIncomplete: app.bundle.isIncomplete)
                        Divider()
                        SizeRow(title: String(localized: "Support Data"), bytes: app.supportBytes)
                        if app.bundle.sharedCloneBytes > 0 {
                            Divider()
                            SizeRow(title: String(localized: "Shared with Clones"), bytes: app.bundle.sharedCloneBytes,
                                    help: String(localized: "Part of the bundle shares storage with APFS clones and may be stored only once."))
                        }
                    }
                    if !app.supportItems.isEmpty {
                        StatGroup("Support Data") {
                            ForEach(Array(app.supportItems.enumerated()), id: \.element.id) { index, item in
                                if index > 0 { Divider() }
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.kind.localizedName)
                                        Text(verbatim: abbreviated(item.path))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                    SizeText(bytes: item.bytes)
                                }
                                .padding(.vertical, 5)
                                .contextMenu { Button("Show in Finder") { Finder.reveal(item.path) } }
                            }
                        }
                    }
                    Text("Support data is matched by the app’s bundle identifier or name. Data in shared or differently named folders isn’t attributed, and other apps’ containers are only included when allowed in Settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let identifier = app.bundleIdentifier {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Bundle Identifier").font(.caption).foregroundStyle(.secondary)
                            Text(identifier).font(.callout.monospaced()).textSelection(.enabled)
                        }
                    }
                    RevealButton(path: app.path)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ContentUnavailableView("No Application Selected", systemImage: "app.dashed", description: Text("Select an app to see its storage."))
        }
    }
}

#Preview {
    DiskStorageView()
        .appEnvironment(AppEnvironment.shared)
        .frame(width: 1000, height: 760)
}

#Preview("Applications") {
    let environment = AppEnvironment.shared
    environment.storage.focusedCategory = .applications
    return DiskStorageView()
        .appEnvironment(environment)
        .frame(width: 1000, height: 640)
}

#Preview("System Data") {
    let environment = AppEnvironment.shared
    environment.storage.focusedCategory = .unclassified
    return DiskStorageView()
        .appEnvironment(environment)
        .frame(width: 1000, height: 1100)
}
