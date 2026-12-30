import SwiftUI

/// A plotted series with a consistent color, symbol and name across charts, legends and readouts.
protocol ChartSeries: Hashable {
    var title: String { get }
    var systemImage: String { get }
    var color: Color { get }
}

/// Traffic direction, used for consistent symbols, colors and labels.
enum TrafficDirection: ChartSeries, CaseIterable {
    case download
    case upload

    var title: String {
        switch self {
        case .download: String(localized: "Download", comment: "Traffic direction")
        case .upload: String(localized: "Upload", comment: "Traffic direction")
        }
    }

    var systemImage: String {
        switch self {
        case .download: "arrow.down"
        case .upload: "arrow.up"
        }
    }

    var color: Color {
        switch self {
        case .download: .downloadSeries
        case .upload: .uploadSeries
        }
    }
}

/// One live value for a `SpeedPanel` or `MetricReadout`: what is measured, its value, and an
/// optional detail line.
struct SpeedPanelItem: Identifiable {
    /// What is displayed: a data rate, or a utilization percentage.
    enum Value {
        case rate(bytesPerSecond: Double)
        /// A fraction (0…1) shown as a whole-number percentage.
        case percent(Double)
        /// A transferred amount, e.g. "831.5 MB".
        case bytes(Int64)
    }

    let id: String
    let title: Text
    let systemImage: String
    var tint: Color?
    let value: Value
    var detail: Text?

    init(id: String, title: Text, systemImage: String, tint: Color? = nil, value: Value, detail: Text? = nil) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.value = value
        self.detail = detail
    }

    init(_ direction: TrafficDirection, bytesPerSecond: Double, detail: Text? = nil) {
        self.init(series: direction, value: .rate(bytesPerSecond: bytesPerSecond), detail: detail)
    }

    init(_ series: CPUSeries, fraction: Double, detail: Text? = nil) {
        self.init(series: series, value: .percent(fraction), detail: detail)
    }

    private init(series: some ChartSeries, value: Value, detail: Text?) {
        self.init(id: series.title, title: Text(series.title), systemImage: series.systemImage, tint: series.color, value: value, detail: detail)
    }
}

/// Live values as equal-width, leading-aligned columns separated by hairlines.
///
/// The panel always spans the available width, so it reads as one unit at any window size.
/// When the columns get too narrow for the preferred type size it steps down to a smaller one
/// rather than wrapping. Column widths are based on the widest possible value, so the layout
/// never switches size just because a number changed.
struct SpeedPanel: View {
    let items: [SpeedPanelItem]
    var size: MetricReadout.Size = .large

    var body: some View {
        if size == .large {
            ViewThatFits(in: .horizontal) {
                row(.large)
                row(.medium)
            }
        } else {
            row(size)
        }
    }

    private func row(_ size: MetricReadout.Size) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Divider()
                        .padding(.horizontal, size == .large ? 24 : 18)
                }
                MetricReadout(item: item, size: size)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A prominent live value with its caption, e.g. "↓ Download" above "12.4 MB/s".
///
/// A hidden placeholder as wide as the widest number and the widest unit reserves the space,
/// so the view never changes width as values update.
struct MetricReadout: View {
    let item: SpeedPanelItem
    var size: Size = .large
    /// Leading for panel columns; trailing for right-aligned readouts.
    var alignment: HorizontalAlignment = .leading

    enum Size {
        case large
        case medium
        /// For the menu bar panel.
        case small
    }

    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let formatter = settings.rateFormatter
        let parts = self.parts(formatter)
        let widest = self.widest(formatter)
        let valueFont = Font.system(size: valueSize, weight: .regular).monospacedDigit()
        let unitFont: Font = size == .large ? .title3 : .callout

        VStack(alignment: alignment, spacing: size == .large ? 4 : 2) {
            HStack(spacing: 5) {
                Image(systemName: item.systemImage)
                    .foregroundStyle(item.tint ?? .secondary)
                    .fontWeight(.semibold)
                item.title
            }
            .font(size == .large ? .subheadline : .caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)

            // The hidden widest value fixes the ideal width; the live value is aligned on top of it.
            ZStack(alignment: Alignment(horizontal: alignment, vertical: .firstTextBaseline)) {
                valueLine(Text(widest.value), unit: ZStack {
                    ForEach(widest.units, id: \.self) { Text($0) }
                }, valueFont: valueFont, unitFont: unitFont)
                .hidden()

                valueLine(
                    Text(parts.value)
                        .contentTransition(reduceMotion ? .identity : .numericText(value: numericValue)),
                    unit: Text(parts.unit).foregroundStyle(.secondary),
                    valueFont: valueFont,
                    unitFont: unitFont
                )
            }
            .lineLimit(1)
            // A brief digit roll; off with Reduce Motion, where values simply change in place.
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: parts)

            if let detail = item.detail {
                detail
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityValue(accessibilityValue(formatter))
        .accessibilityHint(item.detail ?? Text(verbatim: ""))
    }

    private var valueSize: CGFloat {
        switch size {
        case .large: 34
        case .medium: 24
        case .small: 22
        }
    }

    private var numericValue: Double {
        switch item.value {
        case .rate(let bytesPerSecond): bytesPerSecond
        case .percent(let fraction): fraction
        case .bytes(let bytes): Double(bytes)
        }
    }

    private func parts(_ formatter: RateFormatter) -> RateFormatter.Parts {
        switch item.value {
        case .rate(let bytesPerSecond): formatter.parts(bytesPerSecond)
        case .percent(let fraction): PercentParts.parts(fraction)
        case .bytes(let bytes): ByteCountParts.parts(bytes)
        }
    }

    private func widest(_ formatter: RateFormatter) -> (value: String, units: [String]) {
        switch item.value {
        case .rate: (formatter.widestValue, formatter.unitLabels)
        case .percent: (PercentParts.widestValue, [PercentParts.unit])
        // Totals change rarely and their digit count varies by unit, so no extra width is reserved.
        case .bytes(let bytes): ByteCountParts.reservation(bytes)
        }
    }

    private func accessibilityValue(_ formatter: RateFormatter) -> String {
        switch item.value {
        case .rate(let bytesPerSecond): formatter.string(bytesPerSecond)
        case .percent(let fraction): fraction.formattedPercent()
        case .bytes(let bytes): bytes.formattedBytes
        }
    }

    private func valueLine(_ value: some View, unit: some View, valueFont: Font, unitFont: Font) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            value.font(valueFont)
            unit.font(unitFont)
        }
    }
}

/// A secondary statistic: small caption (with the series' symbol, if any) above a value.
struct StatValue: View {
    let title: LocalizedStringKey
    let value: String
    var series: (any ChartSeries)?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                if let series {
                    Image(systemName: series.systemImage)
                        .foregroundStyle(series.color)
                        .imageScale(.small)
                }
                Text(title)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Text(value)
                .font(.title3.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A restrained section: small header, content, and generous spacing.
struct DashboardSection<Content: View, Accessory: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder accessory: () -> Accessory = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Title and accessory share a row when there's room; in narrow windows the
            // accessory moves below the title instead of being compressed.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    titleText
                    Spacer(minLength: 16)
                    accessory
                }
                VStack(alignment: .leading, spacing: 8) {
                    titleText
                    accessory
                }
            }
            content
        }
    }

    private var titleText: some View {
        Text(title)
            .font(.headline)
            .lineLimit(1)
    }
}

/// A chart's legend beside its time-range picker, or below it when space is tight.
struct ChartRangeControls<Series: ChartSeries & CaseIterable>: View {
    @Binding var range: GraphTimeRange
    var ranges: [GraphTimeRange] = GraphTimeRange.allCases

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) {
                ChartLegend<Series>()
                picker
            }
            VStack(alignment: .leading, spacing: 8) {
                picker
                ChartLegend<Series>()
            }
        }
    }

    private var picker: some View {
        Picker("Time Range", selection: $range) {
            ForEach(ranges) { range in
                Text(range.localizedName).tag(range)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
    }
}

/// Shared layout metrics for the main window's scrolling pages.
enum PageLayout {
    /// Widest the page content grows; beyond this it is centered so lines stay readable
    /// in large windows and full screen.
    static let maxContentWidth: CGFloat = 1400
}

extension View {
    /// Pads scrolling page content, caps it at a readable width and centers it horizontally.
    func pageContent(padding: CGFloat = 28) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: PageLayout.maxContentWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
    }

    /// Sizes a chart relative to the visible height of its enclosing scroll view, so charts
    /// grow with the window (e.g. in full screen) but never shrink below `minHeight`.
    func adaptiveChartHeight(min minHeight: CGFloat, fraction: CGFloat) -> some View {
        containerRelativeFrame(.vertical) { length, _ in
            max(minHeight, (length * fraction).rounded())
        }
    }
}

/// Groups of statistics in as many equal-width columns as fit (e.g. 3 → 2 → 1), wrapping
/// the rest onto further rows.
struct StatColumns<Content: View>: View {
    var spacing: CGFloat = 36
    /// Minimum column width that decides how many columns fit. When `nil`, the widest group's
    /// ideal width is used; set it for groups whose content changes live, so the column count
    /// depends only on the available width and doesn't jump as values change.
    var columnWidth: CGFloat?
    @ViewBuilder var content: Content

    var body: some View {
        AdaptiveColumnsLayout(columnSpacing: spacing, rowSpacing: 24, fixedColumnWidth: columnWidth) {
            content
        }
    }
}

/// Lays subviews out in equal-width columns. The column count is the largest that keeps every
/// column at least as wide as the widest subview's ideal width; rows are top-aligned.
struct AdaptiveColumnsLayout: Layout {
    var columnSpacing: CGFloat
    var rowSpacing: CGFloat
    /// Overrides the measured minimum column width (see `StatColumns.columnWidth`).
    var fixedColumnWidth: CGFloat?

    struct Arrangement {
        var columns: Int
        var columnWidth: CGFloat
        var rowHeights: [CGFloat]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let arrangement = arrange(width: proposal.width, subviews: subviews)
        let width = CGFloat(arrangement.columns) * arrangement.columnWidth
            + CGFloat(arrangement.columns - 1) * columnSpacing
        let height = arrangement.rowHeights.reduce(0, +)
            + CGFloat(arrangement.rowHeights.count - 1) * rowSpacing
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let arrangement = arrange(width: bounds.width, subviews: subviews)
        var y = bounds.minY
        for (row, rowHeight) in arrangement.rowHeights.enumerated() {
            for column in 0..<arrangement.columns {
                let index = row * arrangement.columns + column
                guard index < subviews.count else { break }
                let x = bounds.minX + CGFloat(column) * (arrangement.columnWidth + columnSpacing)
                subviews[index].place(
                    at: CGPoint(x: x, y: y),
                    proposal: ProposedViewSize(width: arrangement.columnWidth, height: rowHeight)
                )
            }
            y += rowHeight + rowSpacing
        }
    }

    private func arrange(width: CGFloat?, subviews: Subviews) -> Arrangement {
        let count = subviews.count
        let minimumColumnWidth = fixedColumnWidth ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0

        let columns: Int
        let columnWidth: CGFloat
        if let width, width.isFinite {
            // As many columns as fit at their minimum width, but never more than there are views.
            let fitting = Int((width + columnSpacing) / (minimumColumnWidth + columnSpacing))
            columns = max(1, min(count, fitting))
            columnWidth = max(0, (width - CGFloat(columns - 1) * columnSpacing) / CGFloat(columns))
        } else {
            // Ideal size: everything side by side.
            columns = count
            columnWidth = minimumColumnWidth
        }

        let rows = (count + columns - 1) / columns
        let rowHeights = (0..<rows).map { row in
            (0..<columns).compactMap { column -> CGFloat? in
                let index = row * columns + column
                guard index < count else { return nil }
                return subviews[index].sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height
            }.max() ?? 0
        }
        return Arrangement(columns: columns, columnWidth: columnWidth, rowHeights: rowHeights)
    }
}

/// Key–value row with a subtle separator, for detail lists.
struct DetailRow: View {
    let title: LocalizedStringKey
    let value: String
    var monospaced = false
    /// Truncates a value that doesn't fit (showing the full value on hover) instead of letting
    /// it overflow; use inside fixed-width columns for values of unbounded length.
    var truncatesValue = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 16)
            Text(value)
                .font(monospaced ? .body.monospaced() : .body.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .truncationMode(.middle)
                .fixedSize(horizontal: !truncatesValue, vertical: false)
                .textSelection(.enabled)
                .help(truncatesValue ? Text(verbatim: value) : Text(verbatim: ""))
                .layoutPriority(1)
        }
        .padding(.vertical, 6)
    }
}

/// Legend entry: color swatch beside a text-colored label.
private struct LegendItem: View {
    let series: any ChartSeries

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(series.color)
                .frame(width: 10, height: 3)
            Text(series.title)
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .lineLimit(1)
        .fixedSize()
    }
}

/// A legend for every case of a series type, e.g. `ChartLegend<TrafficDirection>()`.
struct ChartLegend<Series: ChartSeries & CaseIterable>: View {
    var body: some View {
        HStack(spacing: 14) {
            ForEach(Array(Series.allCases), id: \.self) { series in
                LegendItem(series: series)
            }
        }
    }
}

/// Hover callout for charts: a caption followed by download and upload values.
struct ChartTooltip: View {
    let title: String
    let download: String
    let upload: String

    var body: some View {
        SeriesTooltip(title: title, rows: [
            .init(TrafficDirection.download, value: download),
            .init(TrafficDirection.upload, value: upload),
        ])
    }
}

/// Hover callout for charts: a caption followed by one row per series.
struct SeriesTooltip: View {
    struct Row: Identifiable {
        let systemImage: String
        let color: Color
        /// Optional series name shown before the value.
        var label: String?
        let value: String

        var id: String { systemImage + (label ?? "") }

        init(systemImage: String, color: Color, label: String? = nil, value: String) {
            self.systemImage = systemImage
            self.color = color
            self.label = label
            self.value = value
        }

        init(_ series: some ChartSeries, label: String? = nil, value: String) {
            self.init(systemImage: series.systemImage, color: series.color, label: label, value: value)
        }
    }

    let title: String
    let rows: [Row]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(rows) { row in
                HStack(spacing: 6) {
                    Image(systemName: row.systemImage)
                        .foregroundStyle(row.color)
                        .fontWeight(.semibold)
                    if let label = row.label {
                        Text(label)
                            .foregroundStyle(.secondary)
                    }
                    Text(row.value)
                        .monospacedDigit()
                }
                .font(.callout)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(.separator, lineWidth: 0.5)
        }
    }
}

#Preview("Speed Panel") {
    VStack(alignment: .leading, spacing: 32) {
        SpeedPanel(items: [
            SpeedPanelItem(.download, bytesPerSecond: 12_400_000, detail: Text(verbatim: "Peak 48,2 MB/s")),
            SpeedPanelItem(.upload, bytesPerSecond: 860_000, detail: Text(verbatim: "Peak 3,1 MB/s")),
            SpeedPanelItem(id: "total", title: Text(verbatim: "Combined"), systemImage: "arrow.up.arrow.down", value: .rate(bytesPerSecond: 13_260_000)),
        ])
        SpeedPanel(items: [
            SpeedPanelItem(.download, bytesPerSecond: 12_400_000),
            SpeedPanelItem(.upload, bytesPerSecond: 860_000),
        ], size: .medium)
        ChartLegend<TrafficDirection>()
    }
    .padding(32)
    .frame(width: 720)
    .environment(AppSettings())
}
