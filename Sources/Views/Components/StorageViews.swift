import AppKit
import SwiftUI

// MARK: - Colors

extension StorageCategory {
    /// Validated for color-vision deficiencies and contrast in light and dark mode. The two
    /// neutrals (system, unclassified) are told apart by lightness, labels and a hatch pattern.
    var color: Color {
        switch self {
        case .system: .storageSystem
        case .applications: .storageApplications
        case .documents: .storageDocuments
        case .media: .storageMedia
        case .developer: .storageDeveloper
        case .otherIdentified: .storageOther
        case .unclassified: .storageUnclassified
        case .available: Color.secondary.opacity(0.18)
        }
    }

    /// Estimated (unclassified) space is hatched, so it never reads as a measured category.
    var isHatched: Bool { self == .unclassified }
}

extension MemoryPressureLevel {
    /// Status colors, always shown with the level's symbol and name.
    var color: Color {
        switch self {
        case .normal: .green
        case .warning: .yellow
        case .critical: .red
        }
    }
}

// MARK: - Navigation

/// Switches the main window's sidebar selection. Call it like a function: `openSidebarItem(.storage)`.
struct OpenSidebarItemAction {
    var handler: (SidebarItem) -> Void = { _ in }

    func callAsFunction(_ item: SidebarItem) {
        handler(item)
    }
}

extension EnvironmentValues {
    /// Set by `MainWindowView`.
    @Entry var openSidebarItem = OpenSidebarItemAction()
    /// The user's storage units, as a plain value. Views inside `Table` cells read this rather
    /// than `@Environment(AppSettings.self)`: cells can be updated while their hosting view is
    /// being torn down, when observable environment objects are no longer available.
    @Entry var storageFormatter = StorageFormatter()
}

extension StorageWarning.Destination {
    var sidebarItem: SidebarItem {
        switch self {
        case .storage: .storage
        case .largestFiles: .largestFiles
        case .storageHistory: .storageHistory
        case .categories: .storageCategories
        case .memory: .memory
        case .memoryProcesses: .memoryProcesses
        }
    }
}

// MARK: - Finder

enum Finder {
    /// Selects the item in a Finder window. Never modifies anything.
    static func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
    }

    static func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }
}

/// File and folder icons, cached by path.
@MainActor
enum FileIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for path: String) -> NSImage {
        if let cached = cache[path] { return cached }
        let icon = NSWorkspace.shared.icon(forFile: path)
        if cache.count > 2000 { cache.removeAll() }
        cache[path] = icon
        return icon
    }
}

struct FileIcon: View {
    let path: String
    var size: CGFloat = 16

    var body: some View {
        Image(nsImage: FileIcons.icon(for: path))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// "Show in Finder" for a path.
struct RevealButton: View {
    let path: String
    var label: LocalizedStringKey = "Show in Finder"

    var body: some View {
        Button(label, systemImage: "magnifyingglass") { Finder.reveal(path) }
            .disabled(!Finder.exists(path))
            .help(Text(verbatim: path))
    }
}

/// Marks data that may be removable. Taskmanager never deletes anything from Storage.
struct RemovableHint: View {
    var body: some View {
        Label("May be removable", systemImage: "sparkles")
            .font(.caption)
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
            .help(Text("This data can often be removed or regenerated. Review it in Finder; Taskmanager doesn’t delete anything from Storage."))
    }
}

// MARK: - Readouts

/// A large storage figure: caption with symbol above a value and unit.
struct StorageReadout: View {
    let title: LocalizedStringKey
    let systemImage: String
    let bytes: Int64?
    var tint: Color?
    var detail: Text?
    /// Defaults to the user's storage units; memory passes its binary formatter.
    var formatter: StorageFormatter?

    @Environment(AppSettings.self) private var settings

    var body: some View {
        let formatter = formatter ?? settings.storageFormatter
        let parts = bytes.map { formatter.parts($0) }
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .foregroundStyle(tint ?? .secondary)
                    .fontWeight(.semibold)
                Text(title)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(parts?.value ?? "—")
                    .font(.system(size: 30, weight: .regular).monospacedDigit())
                if let unit = parts?.unit {
                    Text(unit)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)

            if let detail {
                detail
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A key–value row whose value is a storage size, optionally with a caption below the title.
struct SizeRow: View {
    let title: String
    let bytes: Int64?
    var caption: String?
    var isIncomplete = false
    var help: String?

    @Environment(AppSettings.self) private var settings

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let caption {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 16)
            SizeText(bytes: bytes, isIncomplete: isIncomplete)
                .layoutPriority(1)
        }
        .padding(.vertical, 6)
        .help(help.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
    }
}

/// A size, marked "at least" when the measurement is incomplete.
struct SizeText: View {
    let bytes: Int64?
    var isIncomplete = false

    @Environment(\.storageFormatter) private var formatter

    var body: some View {
        if let bytes {
            let value = formatter.string(bytes)
            Group {
                if isIncomplete {
                    Text("≥ \(value)", comment: "Size that is a lower bound because some files couldn't be read")
                        .help(Text("Some items couldn’t be read, so this is a lower bound."))
                } else {
                    Text(value)
                }
            }
            .monospacedDigit()
        } else {
            Text(verbatim: "—")
                .foregroundStyle(.tertiary)
        }
    }
}

/// A labeled proportion: name, size and share, with a thin bar (one hue — it encodes magnitude).
struct ProportionRow: View {
    let title: String
    var systemImage: String?
    let bytes: Int64
    let total: Int64
    var count: Int?
    var tint: Color = .accentColor

    @Environment(AppSettings.self) private var settings

    var body: some View {
        let fraction = bytes.fraction(of: total)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                }
                Text(title)
                    .lineLimit(1)
                if let count {
                    Text("\(count) items", comment: "Number of files in a group")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
                Spacer(minLength: 12)
                Text(settings.storageFormatter.string(bytes))
                    .monospacedDigit()
                Text(fraction.formattedPercent())
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 40, alignment: .trailing)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.12))
                    Capsule().fill(tint)
                        .frame(width: max(fraction > 0 ? 3 : 0, proxy.size.width * min(fraction, 1)))
                }
            }
            .frame(height: 4)
            .accessibilityHidden(true)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Breakdown bar

/// Diagonal hatching that marks estimated space.
struct HatchPattern: View {
    var color: Color

    var body: some View {
        Canvas { context, size in
            var path = Path()
            let spacing: CGFloat = 5
            var x: CGFloat = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += spacing
            }
            context.stroke(path, with: .color(color), lineWidth: 1.5)
        }
    }
}

/// The startup disk as one horizontal bar of category segments, with a legend. Selecting a
/// segment or legend row reveals details about that category.
struct StorageBreakdownBar: View {
    let segments: [StorageSegment]
    @Binding var selection: StorageCategory?
    /// Shown for the unclassified segment before any analysis exists.
    var isAnalyzed: Bool

    @Environment(AppSettings.self) private var settings
    @State private var hovered: StorageCategory?

    private var total: Int64 { segments.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            bar
                .frame(height: 28)
            legend
        }
    }

    private var bar: some View {
        GeometryReader { proxy in
            let visible = segments.filter { $0.bytes > 0 }
            // 2 pt gaps between segments.
            let gap: CGFloat = 2
            let available = max(proxy.size.width - gap * CGFloat(max(visible.count - 1, 0)), 0)
            let widths = Self.widths(for: visible, total: total, available: available)
            HStack(spacing: gap) {
                ForEach(visible) { segment in
                    let width = widths[segment.category] ?? 0
                    segmentShape(segment)
                        .frame(width: width)
                        .opacity(selection == nil || selection == segment.category ? 1 : 0.35)
                        .overlay {
                            if hovered == segment.category {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.5), lineWidth: 1)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { toggle(segment.category) }
                        .onHover { hovered = $0 ? segment.category : (hovered == segment.category ? nil : hovered) }
                        .help(Text(verbatim: "\(name(of: segment.category)): \(settings.storageFormatter.string(segment.bytes))"))
                        .accessibilityElement()
                        .accessibilityLabel(Text(name(of: segment.category)))
                        .accessibilityValue(Text(verbatim: "\(settings.storageFormatter.string(segment.bytes)), \(segment.bytes.fraction(of: total).formattedPercent())"))
                        .accessibilityAddTraits(selection == segment.category ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { toggle(segment.category) }
                }
            }
        }
        .animation(.snappy(duration: 0.2), value: selection)
    }

    /// Proportional widths, with a minimum so tiny segments stay visible; the space that takes
    /// comes out of the widest segment, so the bar never overflows.
    private static func widths(for segments: [StorageSegment], total: Int64, available: CGFloat) -> [StorageCategory: CGFloat] {
        let minimum: CGFloat = 3
        var widths: [StorageCategory: CGFloat] = Dictionary(uniqueKeysWithValues: segments.map { ($0.category, max(available * CGFloat($0.bytes.fraction(of: total)), minimum)) })
        let excess = widths.values.reduce(0, +) - available
        if excess > 0, let widest = widths.max(by: { $0.value < $1.value })?.key {
            widths[widest] = max((widths[widest] ?? 0) - excess, minimum)
        }
        return widths
    }

    @ViewBuilder
    private func segmentShape(_ segment: StorageSegment) -> some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        if segment.category == .available {
            shape.fill(segment.category.color)
                .overlay(shape.strokeBorder(Color.secondary.opacity(0.35), lineWidth: 0.5))
        } else if segment.category.isHatched {
            shape.fill(segment.category.color.opacity(0.55))
                .overlay(HatchPattern(color: segment.category.color).clipShape(shape))
        } else {
            shape.fill(segment.category.color)
        }
    }

    private var legend: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 18, alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(segments.filter { $0.bytes > 0 || $0.category == .available }) { segment in
                Button {
                    toggle(segment.category)
                } label: {
                    HStack(spacing: 8) {
                        swatch(segment.category)
                        Text(name(of: segment.category))
                            .lineLimit(1)
                            .foregroundStyle(.primary)
                            .layoutPriority(1)
                        Spacer(minLength: 6)
                        Text(settings.storageFormatter.string(segment.bytes))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                        Text(segment.bytes.fraction(of: total).formattedPercent())
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                    .font(.callout)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 6)
                    .background {
                        if selection == segment.category {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.accentColor.opacity(0.12))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == segment.category ? .isSelected : [])
            }
        }
    }

    private func swatch(_ category: StorageCategory) -> some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        return Group {
            if category.isHatched {
                shape.fill(category.color.opacity(0.55))
                    .overlay(HatchPattern(color: category.color).clipShape(shape))
            } else {
                shape.fill(category.color)
                    .overlay(shape.strokeBorder(Color.secondary.opacity(category == .available ? 0.4 : 0), lineWidth: 0.5))
            }
        }
        .frame(width: 12, height: 12)
    }

    private func name(of category: StorageCategory) -> String {
        if category == .unclassified, !isAnalyzed {
            return String(localized: "Used (Not Yet Analyzed)", comment: "Storage segment before an analysis has run")
        }
        return category.localizedName
    }

    private func toggle(_ category: StorageCategory) {
        selection = selection == category ? nil : category
    }
}

// MARK: - Analysis status

/// When the last analysis ran, progress of a running one, and the button to start one.
struct AnalysisStatusView: View {
    @Environment(StorageMonitor.self) private var storage

    var body: some View {
        HStack(spacing: 10) {
            if let progress = storage.scanProgress {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Analyzing… \(progress.itemCount.formatted()) items (\(progress.step) of \(progress.stepCount))", comment: "Storage analysis progress")
                        .monospacedDigit()
                    Text(verbatim: progress.currentPath)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.callout)
                Spacer(minLength: 8)
                Button("Stop") { storage.cancelAnalysis() }
            } else {
                // Keep the status beside its button at the trailing edge.
                Spacer(minLength: 0)
                if let result = storage.scanResult {
                    Text("Analyzed \(result.date.formatted(.relative(presentation: .named)))", comment: "When storage was last analyzed")
                        .foregroundStyle(.secondary)
                        .help(Text("Analysis took \(Duration.seconds(result.duration).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated))).", comment: "Analysis duration"))
                } else {
                    Text("Not analyzed yet")
                        .foregroundStyle(.secondary)
                }
                Button(storage.scanResult == nil ? "Analyze Storage" : "Analyze Again") { storage.analyze() }
                    .help(Text("Measures folders on your startup disk. macOS may ask for permission to read protected folders such as Documents and Desktop."))
            }
        }
        .font(.callout)
    }
}

/// Shown where category details need an analysis first.
struct AnalysisRequiredView: View {
    @Environment(StorageMonitor.self) private var storage

    var body: some View {
        ContentUnavailableView {
            Label("Storage Not Analyzed", systemImage: "internaldrive")
        } description: {
            Text("Analyze storage to measure apps, documents, media and other data. The analysis runs in the background; macOS may ask for permission to read folders such as Documents and Desktop.")
        } actions: {
            if storage.isScanning {
                AnalysisStatusView()
                    .frame(maxWidth: 420)
            } else {
                Button("Analyze Storage") { storage.analyze() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

// MARK: - Warnings

/// Active warnings as unobtrusive banners, each with a link to the relevant view.
struct WarningBanners: View {
    let warnings: [StorageWarning]

    @Environment(StorageMonitor.self) private var storage
    @Environment(\.openSidebarItem) private var openSidebarItem

    var body: some View {
        if !warnings.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(warnings) { warning in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: warning.systemImage)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(warning.title)
                                .font(.body.weight(.medium))
                            Text(warning.message)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Button("Show") { open(warning.destination) }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }

    private func open(_ destination: StorageWarning.Destination) {
        if case .categories(let category) = destination {
            storage.focusedCategory = category
        }
        openSidebarItem(destination.sidebarItem)
    }
}
