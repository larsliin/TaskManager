import Darwin
import Foundation

/// The `statfs` struct (the name alone also refers to the `statfs` function).
private typealias FileSystemStatistics = Darwin.statfs

/// Reads disks, APFS containers, volumes and capacity.
///
/// - Capacity of the startup volume comes from `URLResourceValues` (cheap; used for live updates).
/// - Mounted volumes come from `getfsstat` plus `URLResourceValues`.
/// - APFS structure, physical disks and SMART status come from `diskutil … -plist`, Apple's
///   supported interface for this information. Those reads are slower and run on demand only.
nonisolated struct StorageDeviceService: Sendable {
    private static let diskutil = "/usr/sbin/diskutil"

    // MARK: - Capacity (cheap)

    /// Capacity of the volume containing `path` (the startup volume by default).
    func readCapacity(of path: String = "/") -> CapacityReading? {
        let url = URL(filePath: path, directoryHint: .isDirectory)
        guard let values = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ]), let total = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity
        else { return nil }
        return CapacityReading(
            date: .now,
            total: Int64(total),
            available: Int64(available),
            availableForImportantUsage: values.volumeAvailableCapacityForImportantUsage
        )
    }

    @concurrent
    func readCapacityInBackground() async -> CapacityReading? {
        readCapacity()
    }

    static func readSwap() -> SwapUsage? {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else { return nil }
        return SwapUsage(total: Int64(clamping: swap.xsu_total), used: Int64(clamping: swap.xsu_used))
    }

    // MARK: - Full inspection

    @concurrent
    func readDevices() async -> StorageDevicesSnapshot {
        let volumes = mountedVolumes()
        let mountPoints = Dictionary(
            volumes.compactMap { volume in volume.deviceIdentifier.map { ($0, volume.mountPoint) } },
            uniquingKeysWith: { first, _ in first }
        )
        let containers = apfsContainers(mountPoints: mountPoints)
        var disks = physicalDisks()
        for index in disks.indices {
            let identifier = disks[index].deviceIdentifier
            disks[index].containerReferences = containers
                .filter { $0.physicalStores.contains { Self.wholeDisk(of: $0) == identifier } }
                .map(\.reference)
        }
        let dataVolume = containers.first(where: \.isStartupContainer)?.volumes(with: .data).first
        return StorageDevicesSnapshot(
            date: .now,
            physicalDisks: disks,
            containers: containers,
            volumes: volumes,
            localSnapshotCount: dataVolume.flatMap { snapshotCount(of: $0.deviceIdentifier) },
            swap: Self.readSwap()
        )
    }

    // MARK: - Mounted volumes

    func mountedVolumes() -> [MountedVolumeInfo] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        var buffer = Array(repeating: FileSystemStatistics(), count: Int(count) + 4)
        let filled = buffer.withUnsafeMutableBufferPointer { pointer in
            getfsstat(pointer.baseAddress, Int32(pointer.count * MemoryLayout<FileSystemStatistics>.stride), MNT_NOWAIT)
        }
        guard filled > 0 else { return [] }

        let networkTypes: Set<String> = ["smbfs", "afpfs", "nfs", "webdav", "ftp", "cifs"]
        return buffer.prefix(Int(filled)).compactMap { entry in
            let mountPoint = Self.string(entry.f_mntonname)
            let source = Self.string(entry.f_mntfromname)
            let type = Self.string(entry.f_fstypename)
            let isDevice = source.hasPrefix("/dev/disk")
            guard isDevice || networkTypes.contains(type) else { return nil }

            let flags = UInt32(entry.f_flags)
            let url = URL(filePath: mountPoint, directoryHint: .isDirectory)
            let values = try? url.resourceValues(forKeys: [
                .volumeLocalizedNameKey, .volumeLocalizedFormatDescriptionKey, .volumeTotalCapacityKey,
                .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeIsInternalKey,
                .volumeIsRemovableKey, .volumeIsEjectableKey, .volumeUUIDStringKey,
            ])
            let blockSize = Int64(entry.f_bsize)
            let total = values?.volumeTotalCapacity.map(Int64.init) ?? Int64(entry.f_blocks) * blockSize
            let available = values?.volumeAvailableCapacity.map(Int64.init) ?? Int64(entry.f_bavail) * blockSize

            return MountedVolumeInfo(
                mountPoint: mountPoint,
                name: values?.volumeLocalizedName ?? (mountPoint as NSString).lastPathComponent,
                deviceIdentifier: isDevice ? Self.volumeIdentifier(fromDevicePath: source) : nil,
                fileSystem: values?.volumeLocalizedFormatDescription ?? type.uppercased(),
                total: total,
                available: available,
                availableForImportantUsage: values?.volumeAvailableCapacityForImportantUsage,
                isInternal: values?.volumeIsInternal,
                isRemovable: values?.volumeIsRemovable ?? false,
                isEjectable: values?.volumeIsEjectable ?? false,
                isLocal: flags & UInt32(MNT_LOCAL) != 0,
                isReadOnly: flags & UInt32(MNT_RDONLY) != 0,
                isBrowsable: flags & UInt32(MNT_DONTBROWSE) == 0,
                uuid: values?.volumeUUIDString
            )
        }
    }

    // MARK: - APFS

    func apfsContainers(mountPoints: [String: String]) -> [APFSContainerInfo] {
        guard let plist = Self.runPlist(Self.diskutil, ["apfs", "list", "-plist"]),
              let containers = plist["Containers"] as? [[String: Any]]
        else { return [] }

        return containers.compactMap { container in
            guard let reference = container["ContainerReference"] as? String else { return nil }
            let stores = (container["PhysicalStores"] as? [[String: Any]] ?? []).compactMap { $0["DeviceIdentifier"] as? String }
            let volumes = (container["Volumes"] as? [[String: Any]] ?? []).compactMap { volume -> APFSVolumeInfo? in
                guard let identifier = volume["DeviceIdentifier"] as? String else { return nil }
                return APFSVolumeInfo(
                    deviceIdentifier: identifier,
                    name: volume["Name"] as? String ?? identifier,
                    role: APFSVolumeRole(diskutilRoles: volume["Roles"] as? [String] ?? []),
                    capacityInUse: Self.int64(volume["CapacityInUse"]),
                    quota: Self.int64(volume["CapacityQuota"]),
                    reserve: Self.int64(volume["CapacityReserve"]),
                    isEncrypted: (volume["FileVault"] as? Bool ?? false) || (volume["Encryption"] as? Bool ?? false),
                    isLocked: volume["Locked"] as? Bool ?? false,
                    mountPoint: mountPoints[identifier]
                )
            }
            return APFSContainerInfo(
                reference: reference,
                capacity: Self.int64(container["CapacityCeiling"]),
                free: Self.int64(container["CapacityFree"]),
                physicalStores: stores,
                volumes: volumes.sorted { Self.volumeOrder($0.role) < Self.volumeOrder($1.role) }
            )
        }
    }

    private func snapshotCount(of volume: String) -> Int? {
        guard let plist = Self.runPlist(Self.diskutil, ["apfs", "listSnapshots", "-plist", volume]),
              let snapshots = plist["Snapshots"] as? [Any]
        else { return nil }
        return snapshots.count
    }

    // MARK: - Physical disks

    func physicalDisks() -> [PhysicalDiskInfo] {
        guard let plist = Self.runPlist(Self.diskutil, ["list", "-plist"]),
              let disks = plist["AllDisksAndPartitions"] as? [[String: Any]]
        else { return [] }

        return disks.compactMap { disk -> PhysicalDiskInfo? in
            // Synthesized APFS container disks are described under Containers.
            guard disk["APFSPhysicalStores"] == nil, let identifier = disk["DeviceIdentifier"] as? String else { return nil }
            let info = Self.runPlist(Self.diskutil, ["info", "-plist", identifier]) ?? [:]
            let bus = info["BusProtocol"] as? String
            let smart = info["SMARTStatus"] as? String
            let smartKeys = info["SMARTDeviceSpecificKeysMayVaryNotGuaranteed"] as? [String: Any]
            return PhysicalDiskInfo(
                deviceIdentifier: identifier,
                mediaName: (info["MediaName"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                busProtocol: bus,
                isInternal: info["Internal"] as? Bool ?? false,
                isRemovable: (info["RemovableMediaOrExternalDevice"] as? Bool) ?? (info["Removable"] as? Bool) ?? false,
                isSolidState: info["SolidState"] as? Bool,
                size: Self.int64(info["TotalSize"] ?? disk["Size"]),
                content: (disk["Content"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                smartStatus: smart.flatMap { $0.isEmpty ? nil : $0 },
                reportedWearPercent: (smartKeys?["PERCENTAGE_USED"] as? NSNumber)?.intValue,
                isDiskImage: bus == "Disk Image" || (info["VirtualOrPhysical"] as? String) == "Virtual"
            )
        }
    }

    // MARK: - Helpers

    /// Runs a command-line tool and parses its property-list output. Gives up after `timeout`
    /// (diskutil can block on unresponsive disks).
    static func runPlist(_ tool: String, _ arguments: [String], timeout: TimeInterval = 15) -> [String: Any]? {
        guard let data = run(tool, arguments, timeout: timeout) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    static func run(_ tool: String, _ arguments: [String], timeout: TimeInterval = 15) -> Data? {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let deadline = DispatchWorkItem { [process] in
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: deadline)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
        return data
    }

    /// "/dev/disk3s1s1" → "disk3s1": mounted APFS system snapshots map to their volume.
    static func volumeIdentifier(fromDevicePath path: String) -> String {
        let name = path.hasPrefix("/dev/") ? String(path.dropFirst(5)) : path
        guard name.hasPrefix("disk") else { return name }
        let parts = name.dropFirst(4).split(separator: "s")
        guard parts.count == 3 else { return name }
        return "disk\(parts[0])s\(parts[1])"
    }

    /// "disk0s2" → "disk0".
    static func wholeDisk(of identifier: String) -> String {
        guard identifier.hasPrefix("disk"), let number = identifier.dropFirst(4).split(separator: "s").first else { return identifier }
        return "disk\(number)"
    }

    private static func volumeOrder(_ role: APFSVolumeRole) -> Int {
        switch role {
        case .system: 0
        case .data: 1
        case .none, .other: 2
        case .preboot: 3
        case .recovery: 4
        case .vm: 5
        case .update: 6
        case .hardware: 7
        case .xart: 8
        }
    }

    private static func int64(_ value: Any?) -> Int64 {
        (value as? NSNumber)?.int64Value ?? 0
    }

    private static func string<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
