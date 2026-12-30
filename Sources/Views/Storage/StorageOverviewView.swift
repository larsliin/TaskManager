import SwiftUI

/// The Storage landing page: startup disk capacity, the category breakdown, and key figures for
/// devices, system storage and memory.
struct StorageOverviewView: View {
    @Environment(StorageMonitor.self) private var storage
    @Environment(StorageWarningCenter.self) private var warnings
    @Environment(MemoryMonitor.self) private var memory
    @Environment(AppSettings.self) private var settings
    @Environment(\.openSidebarItem) private var openSidebarItem
    @State private var selection: StorageCategory?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                WarningBanners(warnings: warnings.warnings(memoryRelated: false))
                header
                readouts
                breakdown
                Divider()
                statistics
                Text(settings.storageFormatter.unitDescription)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .pageContent()
        }
        .task {
            await storage.refreshCapacity()
            if storage.devices.date == .distantPast { await storage.refreshDevices() }
        }
    }

    // MARK: - Header

    private var header: some View {
        let volume = storage.devices.startupVolume
        let disk = storage.devices.physicalDisks.first { disk in
            storage.devices.startupContainer.map { disk.containerReferences.contains($0.reference) } ?? false
        }
        return VStack(alignment: .leading, spacing: 4) {
            CategoryHeading(title: "Startup Disk", systemImage: "internaldrive")
            Text(headerDetail(volume: volume, disk: disk))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private func headerDetail(volume: MountedVolumeInfo?, disk: PhysicalDiskInfo?) -> String {
        var parts: [String] = []
        if let volume { parts.append(volume.name); parts.append(volume.fileSystem) }
        if let disk { parts.append(disk.displayName) }
        return parts.isEmpty ? "—" : parts.formatted(.list(type: .and, width: .narrow))
            .replacingOccurrences(of: ", ", with: " · ")
    }

    // MARK: - Readouts

    private var readouts: some View {
        let capacity = storage.capacity
        let formatter = settings.storageFormatter
        return HStack(alignment: .top, spacing: 20) {
            StorageReadout(title: "Capacity", systemImage: "internaldrive", bytes: capacity?.total,
                           detail: physicalSizeDetail)
            Divider()
            StorageReadout(title: "Used", systemImage: "chart.pie", bytes: capacity?.used,
                           detail: capacity.map { Text("\(($0.used.fraction(of: $0.total)).formattedPercent()) of capacity", comment: "Share of disk capacity used") })
            Divider()
            StorageReadout(title: "Available", systemImage: "circle.dashed", bytes: capacity?.available,
                           detail: capacity?.availableForImportantUsage.map { Text("\(formatter.string($0)) with purgeable space", comment: "Available space including purgeable data, as Finder shows it") })
            Divider()
            StorageReadout(title: "Purgeable", systemImage: "arrow.3.trianglepath", bytes: capacity?.purgeable,
                           detail: Text("Freed automatically when needed"))
                .help(Text("Data macOS removes automatically when space is needed, such as downloaded iCloud files and caches. It’s counted as used here; Finder counts it as available."))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var physicalSizeDetail: Text? {
        guard let container = storage.devices.startupContainer,
              let disk = storage.devices.physicalDisks.first(where: { $0.containerReferences.contains(container.reference) })
        else { return nil }
        return Text("APFS container on a \(settings.storageFormatter.string(disk.size)) disk", comment: "Startup container's physical disk size")
    }

    // MARK: - Breakdown

    private var breakdown: some View {
        let segments = storage.segments()
        return DashboardSection("Storage Breakdown") {
            AnalysisStatusView()
                .frame(maxWidth: 520)
        } content: {
            VStack(alignment: .leading, spacing: 16) {
                if segments.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 60)
                } else {
                    StorageBreakdownBar(segments: segments, selection: $selection, isAnalyzed: storage.scanResult != nil)
                }
                if let selection, let segment = segments.first(where: { $0.category == selection }) {
                    CategorySummaryPanel(segment: segment, total: segments.reduce(0) { $0 + $1.bytes })
                } else {
                    Text("Select a category to see what it contains.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                let excess = storage.measuredExcess()
                if excess > 0 {
                    Label {
                        Text("Measured folders add up to \(settings.storageFormatter.string(excess)) more than the space in use, because APFS clones and compressed files are counted at their full size. The categories are scaled within the bar; System Data is shown as zero.", comment: "Note when file measurements exceed used space")
                    } icon: {
                        Image(systemName: "info.circle")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Statistics

    private var statistics: some View {
        let devices = storage.devices
        let container = devices.startupContainer
        let formatter = settings.storageFormatter
        return StatColumns(columnWidth: 230) {
            StatGroup("Devices") {
                DetailRow(title: "Mounted Volumes", value: devices.date == .distantPast ? "—" : devices.userVisibleVolumes.count.formatted())
                    .help(Text("Volumes you can see in Finder, including the startup disk."))
                Divider()
                DetailRow(title: "Physical Devices", value: devices.date == .distantPast ? "—" : devices.deviceCount.formatted())
                Divider()
                DetailRow(title: "Local Snapshots", value: devices.localSnapshotCount.map { $0.formatted() } ?? "—")
                    .help(Text("Snapshots of the data volume, such as Time Machine local snapshots. Their size is part of System Data."))
                Divider()
                Button("Show Devices & Volumes") { openSidebarItem(.devices) }
                    .buttonStyle(.link)
                    .padding(.vertical, 6)
            }
            StatGroup("System Storage") {
                DetailRow(title: "macOS (System Volume)", value: bytes(container?.volumes(with: .system), formatter))
                Divider()
                DetailRow(title: "Startup & Recovery", value: bytes(container.map { $0.volumes(with: .preboot) + $0.volumes(with: .recovery) + $0.volumes(with: .update) }, formatter))
                Divider()
                DetailRow(title: "Virtual Memory Volume", value: bytes(container?.volumes(with: .vm), formatter))
                    .help(Text("Swap files and the sleep image."))
                Divider()
                DetailRow(title: "Swap in Use", value: devices.swap.map { formatter.string($0.used) } ?? "—")
            }
            if settings.showsMemory {
                StatGroup("Memory") {
                    DetailRow(title: "Installed", value: settings.memoryFormatter.string(memory.current.physical))
                    Divider()
                    DetailRow(title: "Used", value: settings.memoryFormatter.string(memory.current.used))
                    Divider()
                    DetailRow(title: "Pressure", value: memory.current.pressure?.localizedName ?? "—")
                    Divider()
                    Button("Show Memory") { openSidebarItem(.memory) }
                        .buttonStyle(.link)
                        .padding(.vertical, 6)
                }
            }
        }
    }

    private func bytes(_ volumes: [APFSVolumeInfo]?, _ formatter: StorageFormatter) -> String {
        guard let volumes, !volumes.isEmpty else { return "—" }
        return formatter.string(volumes.reduce(0) { $0 + $1.capacityInUse })
    }
}

/// What a selected breakdown category contains, with its largest parts and a link to details.
private struct CategorySummaryPanel: View {
    let segment: StorageSegment
    let total: Int64

    @Environment(StorageMonitor.self) private var storage
    @Environment(AppSettings.self) private var settings
    @Environment(\.openSidebarItem) private var openSidebarItem

    var body: some View {
        let category = segment.category
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label {
                    Text(category.localizedName)
                        .font(.headline)
                } icon: {
                    Image(systemName: category.systemImage)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(settings.storageFormatter.string(segment.bytes)) · \(segment.bytes.fraction(of: total).formattedPercent())", comment: "Category size and share")
                    .monospacedDigit()
            }
            Text(category.summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if segment.isFromAnalysis, let result = storage.scanResult {
                Text("Measured by the analysis \(result.date.formatted(.relative(presentation: .named))). Changes since then appear in System Data.", comment: "Category measurement date")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            let parts = topParts(category)
            if !parts.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                        if index > 0 { Divider() }
                        SizeRow(title: part.title, bytes: part.bytes, isIncomplete: part.isIncomplete)
                    }
                }
                .frame(maxWidth: 520)
            }

            if category != .available {
                Button("Show Details") {
                    storage.focusedCategory = category
                    openSidebarItem(.storageCategories)
                }
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private struct Part {
        let title: String
        let bytes: Int64
        var isIncomplete = false
    }

    private func topParts(_ category: StorageCategory) -> [Part] {
        let result = storage.scanResult
        switch category {
        case .system:
            var parts = (storage.devices.startupContainer?.volumes.filter(\.role.isSystemRelated) ?? [])
                .map { Part(title: $0.role.localizedName, bytes: $0.capacityInUse) }
            if let library = result?.locations(in: .system) {
                parts += library.map { Part(title: $0.kind.localizedName, bytes: $0.ownBytes, isIncomplete: $0.summary.isIncomplete) }
            }
            return Array(parts.sorted { $0.bytes > $1.bytes }.prefix(5))
        case .applications:
            return (result?.applications.prefix(5) ?? []).map { Part(title: $0.name, bytes: $0.bundle.bytes) }
        case .documents, .media, .developer, .otherIdentified:
            let locations = result?.locations(in: category) ?? []
            return Array(locations.sorted { $0.ownBytes > $1.ownBytes }.prefix(5))
                .map { Part(title: $0.kind.localizedName, bytes: $0.ownBytes, isIncomplete: $0.summary.isIncomplete) }
        case .unclassified:
            return (result?.locations.filter { $0.category == nil && $0.kind != .externalVolume } ?? [])
                .map { Part(title: $0.kind.localizedName, bytes: $0.summary.bytes, isIncomplete: $0.summary.isIncomplete) }
        case .available:
            return []
        }
    }
}

#Preview {
    StorageOverviewView()
        .appEnvironment(AppEnvironment.shared)
        .frame(width: 1000, height: 800)
}
