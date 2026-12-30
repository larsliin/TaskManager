import AppKit
import SwiftUI

/// Storage and memory preferences: scanning, history, display and warnings.
struct StorageSettingsPane: View {
    @Environment(AppSettings.self) private var settings
    @Environment(StorageHistoryService.self) private var history
    @Environment(StorageWarningCenter.self) private var warnings
    @State private var isEditingExclusions = false
    @State private var isConfirmingClear = false

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Analyze automatically", selection: $settings.storageScanFrequency) {
                    ForEach(StorageScanFrequency.allCases) { Text($0.localizedName).tag($0) }
                }
                Picker("Folder levels remembered", selection: $settings.storageScanDepth) {
                    ForEach(AppSettings.storageScanDepthOptions, id: \.self) { Text($0.formatted()).tag($0) }
                }
                .help(Text("Folder sizes are kept this many levels deep, so the Explorer shows them instantly. More levels use more memory."))
                Toggle("Include external volumes", isOn: $settings.storageIncludesExternalVolumes)
                Toggle("Include other apps’ data containers", isOn: $settings.storageScansAppContainers)
                LabeledContent {
                    Button("Edit…") { isEditingExclusions = true }
                } label: {
                    Text("Exclusions")
                    Text(exclusionSummary)
                }
            } header: {
                Text("Scanning")
            } footer: {
                Text("Automatic analyses start only after you’ve analyzed storage once. When including app containers, macOS asks for permission to read each app’s data.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Take a snapshot", selection: $settings.storageSnapshotInterval) {
                    ForEach(StorageSnapshotInterval.allCases) { Text($0.localizedName).tag($0) }
                }
                Picker("Keep history for", selection: $settings.storageHistoryRetention) {
                    ForEach(StorageHistoryRetention.allCases) { Text($0.localizedName).tag($0) }
                }
                LabeledContent {
                    Button("Clear…", role: .destructive) { isConfirmingClear = true }
                } label: {
                    Text("Clear storage history")
                }
            } header: {
                Text("History")
            } footer: {
                Text("Snapshots record capacity and free space, which is cheap. Category sizes are added each time storage is analyzed.")
                    .foregroundStyle(.secondary)
            }

            Section("Display") {
                Picker("Units", selection: $settings.storageUnitBase) {
                    ForEach(StorageUnitBase.allCases) { Text($0.localizedName).tag($0) }
                }
                Picker("Large sizes", selection: $settings.storageUnitScale) {
                    ForEach(StorageUnitScale.allCases) { Text($0.localizedName).tag($0) }
                }
                Toggle("Show developer files as a separate category", isOn: $settings.storageShowsDeveloperCategory)
                Toggle("Show memory information", isOn: $settings.showsMemory)
            }

            Section {
                Picker("Warn when available space is below", selection: $settings.lowStorageThreshold) {
                    ForEach(AppSettings.lowStorageThresholdOptions, id: \.self) { percent in
                        Text((Double(percent) / 100).formattedPercent()).tag(percent)
                    }
                }
                Picker("Warn when storage grows in a day by", selection: $settings.storageGrowthThreshold) {
                    ForEach(AppSettings.storageGrowthThresholdOptions, id: \.self) { gigabytes in
                        Text(settings.storageFormatter.string(Int64(gigabytes) * 1_000_000_000)).tag(gigabytes)
                    }
                }
                Toggle("Notify about high memory pressure", isOn: $settings.notifiesMemoryPressure)
                Toggle("Notify about rapid storage growth", isOn: $settings.notifiesStorageGrowth)
            } header: {
                Text("Warnings")
            } footer: {
                Text("Warnings appear in Storage and Memory. Notifications are sent at most once every few hours. Nothing is ever cleaned up automatically.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: settings.notifiesMemoryPressure) { _, enabled in
            if enabled { warnings.requestNotificationAuthorization() }
        }
        .onChange(of: settings.notifiesStorageGrowth) { _, enabled in
            if enabled { warnings.requestNotificationAuthorization() }
        }
        .confirmationDialog("Clear all storage history?", isPresented: $isConfirmingClear) {
            Button("Clear History", role: .destructive) { history.clearAll() }
        } message: {
            Text("This permanently deletes all stored storage snapshots. This can’t be undone.")
        }
        .sheet(isPresented: $isEditingExclusions) {
            StorageExclusionsSheet()
        }
    }

    private var exclusionSummary: String {
        let folders = settings.storageExcludedFolders.count
        let volumes = settings.storageExcludedVolumes.count
        if folders == 0, volumes == 0 {
            return String(localized: "No folders or volumes excluded", comment: "Storage exclusions summary")
        }
        return String(localized: "\(folders) folders, \(volumes) volumes excluded", comment: "Storage exclusions summary")
    }
}

/// Folders and volumes never scanned.
private struct StorageExclusionsSheet: View {
    @Environment(AppSettings.self) private var settings
    @Environment(StorageMonitor.self) private var storage
    @Environment(\.dismiss) private var dismiss
    @State private var selectedFolder: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Excluded from Analysis")
                .font(.headline)

            Text("Folders")
                .font(.subheadline.weight(.medium))
            List(settings.storageExcludedFolders, id: \.self, selection: $selectedFolder) { path in
                HStack {
                    FileIcon(path: path)
                    Text(verbatim: abbreviated(path)).lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(height: 140)
            .overlay {
                if settings.storageExcludedFolders.isEmpty {
                    Text("No excluded folders").foregroundStyle(.secondary)
                }
            }
            HStack {
                Button("Add Folder…") { addFolder() }
                Button("Remove") {
                    settings.storageExcludedFolders.removeAll { $0 == selectedFolder }
                    selectedFolder = nil
                }
                .disabled(selectedFolder == nil)
            }

            Text("Volumes")
                .font(.subheadline.weight(.medium))
            let volumes = storage.devices.userVisibleVolumes.filter { $0.mountPoint != "/" }
            if volumes.isEmpty {
                Text("No other volumes are mounted.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(volumes) { volume in
                    Toggle(isOn: Binding(
                        get: { settings.storageExcludedVolumes.contains(volume.mountPoint) },
                        set: { excluded in
                            if excluded {
                                settings.storageExcludedVolumes.append(volume.mountPoint)
                            } else {
                                settings.storageExcludedVolumes.removeAll { $0 == volume.mountPoint }
                            }
                        }
                    )) {
                        Text("Exclude \(volume.name)", comment: "Toggle to exclude a volume from analysis")
                    }
                }
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Exclude", comment: "Open panel button for excluding folders")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            let path = url.path(percentEncoded: false).trimmingSuffix("/")
            if !settings.storageExcludedFolders.contains(path) {
                settings.storageExcludedFolders.append(path)
            }
        }
    }
}
