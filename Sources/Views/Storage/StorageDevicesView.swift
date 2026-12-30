import SwiftUI

/// Physical disks, the APFS containers on them, and mounted volumes — kept distinct, since
/// APFS volumes share their container's space.
struct StorageDevicesView: View {
    @Environment(StorageMonitor.self) private var storage
    @Environment(AppSettings.self) private var settings
    @SceneStorage("devicesShowsSystemVolumes") private var showsSystemVolumes = false

    var body: some View {
        let devices = storage.devices
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                if devices.date == .distantPast {
                    ProgressView("Reading devices…")
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    physicalDisks(devices)
                    Divider()
                    containers(devices)
                    Divider()
                    volumes(devices)
                }
            }
            .pageContent()
        }
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await storage.refreshDevices() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(storage.isLoadingDevices)
                .help(Text("Read disks and volumes again"))
            }
        }
        .task { await storage.refreshDevices() }
    }

    // MARK: - Physical disks

    private func physicalDisks(_ devices: StorageDevicesSnapshot) -> some View {
        let disks = devices.physicalDisks.filter { !$0.isDiskImage }
        let images = devices.physicalDisks.filter(\.isDiskImage)
        return VStack(alignment: .leading, spacing: 16) {
            CategoryHeading(title: "Physical Devices", systemImage: "internaldrive")
            StatColumns(columnWidth: 320) {
                ForEach(disks) { disk in
                    DiskCard(disk: disk, containers: devices.containers.filter { disk.containerReferences.contains($0.reference) })
                }
            }
            if !images.isEmpty {
                Text("Also attached: ^[\(images.count) disk image](inflect: true) (\(images.map(\.deviceIdentifier).formatted(.list(type: .and)))).", comment: "Number of mounted disk images")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("Health is shown only when macOS reports it. macOS doesn’t expose reliable SSD wear or remaining-lifespan figures for every drive, so none are estimated.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Containers

    private func containers(_ devices: StorageDevicesSnapshot) -> some View {
        let containers = devices.containers
            .filter { showsSystemVolumes || $0.isStartupContainer || $0.volumes.contains { !$0.role.isSystemRelated } }
            .filter { container in
                // Containers on disk images (e.g. developer cryptexes) are system plumbing.
                showsSystemVolumes || !devices.physicalDisks.contains { $0.isDiskImage && $0.containerReferences.contains(container.reference) }
            }
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                CategoryHeading(title: "APFS Containers", systemImage: "shippingbox")
                Spacer()
                Toggle("Show System Containers", isOn: $showsSystemVolumes)
                    .toggleStyle(.checkbox)
            }
            Text("An APFS container is one pool of space. Its volumes share the container’s free space, so a volume’s size is the space it uses — volume sizes are never added up as separate storage.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(containers) { container in
                ContainerSection(container: container, devices: devices)
            }
        }
    }

    // MARK: - Volumes

    private func volumes(_ devices: StorageDevicesSnapshot) -> some View {
        let visible = showsSystemVolumes ? devices.volumes : devices.userVisibleVolumes
        return VStack(alignment: .leading, spacing: 16) {
            CategoryHeading(title: "Mounted Volumes", systemImage: "externaldrive")
            Table(visible) {
                TableColumn("Name") { volume in
                    HStack(spacing: 6) {
                        FileIcon(path: volume.mountPoint)
                        Text(volume.name).lineLimit(1)
                    }
                }
                .width(min: 120, ideal: 160)
                TableColumn("Mount Point") { volume in
                    Text(volume.mountPoint).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                .width(min: 100, ideal: 170)
                TableColumn("File System") { volume in
                    Text(volume.fileSystem).foregroundStyle(.secondary).lineLimit(1)
                }
                .width(min: 70, ideal: 110)
                TableColumn("Capacity") { volume in
                    SizeText(bytes: volume.total).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 70, ideal: 80)
                TableColumn("Used") { volume in
                    SizeText(bytes: volume.used).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 70, ideal: 80)
                TableColumn("Available") { volume in
                    SizeText(bytes: volume.available).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 70, ideal: 80)
                TableColumn("Type") { volume in
                    Text(kind(of: volume)).foregroundStyle(.secondary).lineLimit(1)
                }
                .width(min: 70, ideal: 100)
            }
            .contextMenu(forSelectionType: MountedVolumeInfo.ID.self) { ids in
                if let id = ids.first { Button("Show in Finder") { Finder.reveal(id) } }
            }
            .frame(minHeight: CGFloat(max(visible.count, 2)) * 26 + 34)
            Text("Volumes in the same APFS container report the container’s capacity and free space. Used space for those volumes is shared, so it isn’t added up.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func kind(of volume: MountedVolumeInfo) -> String {
        if !volume.isLocal { return String(localized: "Network", comment: "Volume type") }
        if volume.mountPoint == "/" { return String(localized: "Startup", comment: "Volume type") }
        if volume.isInternal == true { return String(localized: "Internal", comment: "Volume type") }
        if volume.isRemovable || volume.isEjectable { return String(localized: "External", comment: "Volume type") }
        return String(localized: "Other", comment: "Volume type")
    }
}

/// One physical disk with its identity, connection and health.
private struct DiskCard: View {
    let disk: PhysicalDiskInfo
    let containers: [APFSContainerInfo]

    @Environment(AppSettings.self) private var settings

    var body: some View {
        StatGroup(LocalizedStringKey(disk.displayName)) {
            DetailRow(title: "Capacity", value: settings.storageFormatter.string(disk.size))
            Divider()
            DetailRow(title: "Connection", value: disk.connectionDescription, truncatesValue: true)
            Divider()
            DetailRow(title: "Type", value: diskType)
            Divider()
            DetailRow(title: "Partition Scheme", value: scheme, truncatesValue: true)
            Divider()
            DetailRow(title: "Device", value: disk.deviceIdentifier, monospaced: true)
            Divider()
            DetailRow(title: "Health (SMART)", value: health)
                .help(Text("The drive’s own SMART status, as reported by macOS. “Not reported” means macOS doesn’t provide it for this drive."))
            if let wear = disk.reportedWearPercent {
                Divider()
                DetailRow(title: "Reported Wear", value: (Double(wear) / 100).formattedPercent())
                    .help(Text("The drive’s own “percentage used” estimate. Drives calculate it differently; it isn’t a lifespan prediction."))
            }
            if !containers.isEmpty {
                Divider()
                DetailRow(title: "APFS Containers", value: containers.map(\.reference).formatted(.list(type: .and, width: .narrow)), truncatesValue: true)
            }
        }
    }

    private var diskType: String {
        switch disk.isSolidState {
        case true?: String(localized: "Solid-State Drive", comment: "Disk type")
        case false?: String(localized: "Hard Disk", comment: "Disk type")
        case nil: String(localized: "Unknown", comment: "Disk type")
        }
    }

    private var scheme: String {
        switch disk.content {
        case "GUID_partition_scheme"?: String(localized: "GUID Partition Map", comment: "Partition scheme")
        case "FDisk_partition_scheme"?: String(localized: "Master Boot Record", comment: "Partition scheme")
        case let other?: other
        case nil: "—"
        }
    }

    private var health: String {
        switch disk.smartStatus {
        case "Verified"?: String(localized: "Verified", comment: "SMART status")
        case "Failing"?: String(localized: "Failing — back up now", comment: "SMART status")
        case "Not Supported"?, nil: String(localized: "Not reported", comment: "SMART status unavailable")
        case let other?: other
        }
    }
}

/// A container's capacity, its volumes and roles.
private struct ContainerSection: View {
    let container: APFSContainerInfo
    let devices: StorageDevicesSnapshot

    @Environment(AppSettings.self) private var settings

    var body: some View {
        let formatter = settings.storageFormatter
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(container.isStartupContainer
                     ? String(localized: "\(container.reference) — Startup Container", comment: "Container title")
                     : container.reference)
                    .font(.headline)
                Spacer()
                Text("\(formatter.string(container.used)) used of \(formatter.string(container.capacity)) · \(formatter.string(container.free)) free", comment: "Container usage")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            usageBar
            Text("Physical store: \(container.physicalStores.formatted(.list(type: .and)))", comment: "Physical partitions holding the container")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(spacing: 0) {
                HStack {
                    Text("Volume").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Role").frame(width: 150, alignment: .leading)
                    Text("Mount Point").frame(width: 200, alignment: .leading)
                    Text("Used").frame(width: 90, alignment: .trailing)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
                Divider()
                ForEach(Array(container.volumes.enumerated()), id: \.element.id) { index, volume in
                    if index > 0 { Divider() }
                    HStack {
                        HStack(spacing: 6) {
                            Text(volume.name).lineLimit(1)
                            if volume.isEncrypted {
                                Image(systemName: "lock.fill")
                                    .imageScale(.small)
                                    .foregroundStyle(.secondary)
                                    .help(Text("Encrypted"))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(volume.role.localizedName)
                            .foregroundStyle(.secondary)
                            .frame(width: 150, alignment: .leading)
                            .help(Text(volume.role.explanation))
                        Text(volume.mountPoint ?? String(localized: "Not mounted", comment: "Volume mount point"))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(width: 200, alignment: .leading)
                        SizeText(bytes: volume.capacityInUse)
                            .frame(width: 90, alignment: .trailing)
                    }
                    .padding(.vertical, 5)
                }
                if container.overhead > 0 {
                    Divider()
                    HStack {
                        Text("Container metadata and overhead").foregroundStyle(.secondary)
                        Spacer()
                        SizeText(bytes: container.overhead).frame(width: 90, alignment: .trailing)
                    }
                    .padding(.vertical, 5)
                }
            }
        }
    }

    /// Container usage: each volume's share of the container (in use) and free space.
    private var usageBar: some View {
        GeometryReader { proxy in
            let total = max(container.capacity, 1)
            HStack(spacing: 2) {
                ForEach(container.volumes.filter { $0.capacityInUse > 0 }) { volume in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(volume.role == .data || volume.role == .none ? Color.accentColor : StorageCategory.system.color)
                        .frame(width: max(2, proxy.size.width * Double(volume.capacityInUse) / Double(total)))
                        .help(Text(verbatim: "\(volume.name): \(settings.storageFormatter.string(volume.capacityInUse))"))
                }
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(StorageCategory.available.color)
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}

#Preview {
    StorageDevicesView()
        .appEnvironment(AppEnvironment.shared)
        .frame(width: 1000, height: 800)
}
