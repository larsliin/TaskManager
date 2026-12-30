import AppKit
import Darwin
import Foundation
import UniformTypeIdentifiers

/// Turns kernel process records into `ProcessEntry` values: resolves owning applications,
/// bundle identifiers, user names and icons. Everything that doesn't change for a process
/// (bundle metadata, user names, icons) is cached.
final class ProcessIdentityResolver {
    private struct BundleMetadata {
        let name: String?
        let identifier: String?
    }

    private var runningApplications: [Int32: NSRunningApplication] = [:]
    private var bundles: [String: BundleMetadata] = [:]
    private var userNames: [UInt32: String] = [:]
    private var icons: [String: NSImage] = [:]

    /// Call once per refresh, before resolving entries.
    func beginUpdate() {
        runningApplications = Dictionary(
            NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    func entry(for record: ProcessRecord, cpuUsage: Double?) -> ProcessEntry {
        let path = record.executablePath
        let runningApp = runningApplications[record.pid]
        // Helpers live inside their app (e.g. "Browser.app/…/Browser Helper.app"); attributing
        // them to the outermost bundle identifies which application is using the CPU.
        let outerBundle = path.flatMap { Self.bundlePath(in: $0, outermost: true) }
        // A bundle identifier describes the process only when it is that bundle's main executable.
        let innerBundle = path.flatMap { path in
            Self.bundlePath(in: path, outermost: false).flatMap { bundle in
                (path as NSString).deletingLastPathComponent == bundle + "/Contents/MacOS" ? bundle : nil
            }
        }
        let applicationName = runningApp?.activationPolicy == .regular
            ? runningApp?.localizedName
            : outerBundle.flatMap { metadata(forBundleAt: $0).name } ?? runningApp?.localizedName

        let name = path.map { ($0 as NSString).lastPathComponent }.flatMap { $0.isEmpty ? nil : $0 } ?? record.name

        return ProcessEntry(
            identity: record.identity,
            parentPID: record.parentPID,
            name: name,
            applicationName: applicationName,
            applicationPath: outerBundle ?? runningApp?.bundleURL?.path,
            bundleIdentifier: runningApp?.bundleIdentifier ?? innerBundle.flatMap { metadata(forBundleAt: $0).identifier },
            executablePath: path,
            uid: record.uid,
            user: userName(for: record.uid),
            state: record.state,
            threadCount: record.threadCount,
            memoryFootprint: record.memoryFootprint,
            residentSize: record.residentSize,
            virtualSize: record.virtualSize,
            cpuTime: record.cpuTimeNanoseconds.map { Double($0) / 1e9 },
            cpuUsage: cpuUsage,
            isRegularApplication: runningApp?.activationPolicy == .regular,
            startDate: record.startDate
        )
    }

    /// The owning application's icon, or the generic executable icon for other processes.
    func icon(for entry: ProcessEntry) -> NSImage {
        guard let path = entry.applicationPath else { return Self.executableIcon }
        if let cached = icons[path] { return cached }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icons[path] = icon
        return icon
    }

    private static let executableIcon = NSWorkspace.shared.icon(for: .unixExecutable)

    // MARK: - Helpers

    private func metadata(forBundleAt path: String) -> BundleMetadata {
        if let cached = bundles[path] { return cached }
        let bundle = Bundle(path: path)
        let displayName = FileManager.default.displayName(atPath: path)
        let name = displayName.hasSuffix(".app") ? String(displayName.dropLast(4)) : displayName
        let metadata = BundleMetadata(name: name.isEmpty ? nil : name, identifier: bundle?.bundleIdentifier)
        bundles[path] = metadata
        return metadata
    }

    private func userName(for uid: UInt32) -> String {
        if let cached = userNames[uid] { return cached }
        var entry = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 1024)
        let name: String
        if getpwuid_r(uid, &entry, &buffer, buffer.count, &result) == 0, result != nil, let raw = entry.pw_name {
            name = String(cString: raw)
        } else {
            name = String(uid)
        }
        userNames[uid] = name
        return name
    }

    /// The path of the outermost (or innermost) `.app` bundle containing `path`, if any.
    nonisolated static func bundlePath(in path: String, outermost: Bool) -> String? {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        let indices = components.indices.filter { components[$0].hasSuffix(".app") }
        guard let index = outermost ? indices.first : indices.last else { return nil }
        return components[...index].joined(separator: "/")
    }
}
