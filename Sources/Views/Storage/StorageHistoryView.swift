import Charts
import SwiftUI

/// Storage history series, with colors matching their categories.
enum StorageHistorySeries: ChartSeries, CaseIterable {
    case applications
    case userData
    case developer
    case system

    var metric: StorageHistoryMetric {
        switch self {
        case .applications: .applications
        case .userData: .userData
        case .developer: .developer
        case .system: .system
        }
    }

    var title: String { metric.localizedName }

    var systemImage: String {
        switch self {
        case .applications: StorageCategory.applications.systemImage
        case .userData: StorageCategory.documents.systemImage
        case .developer: StorageCategory.developer.systemImage
        case .system: StorageCategory.system.systemImage
        }
    }

    var color: Color {
        switch self {
        case .applications: .storageApplications
        case .userData: .storageDocuments
        case .developer: .storageDeveloper
        case .system: .storageSystem
        }
    }
}

/// Used storage over time, category growth between analyses, and comparisons with earlier
/// measurements. Routine snapshots are cheap capacity readings; category values come from
/// deep analyses only.
struct StorageHistoryView: View {
    @Environment(StorageMonitor.self) private var storage
    @Environment(StorageHistoryService.self) private var history
    @Environment(AppSettings.self) private var settings
    @SceneStorage("storageHistoryRange") private var range: StorageHistoryRange = .week
    @State private var points: [StoragePoint] = []
    @State private var comparison: ComparisonPeriod = .week

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                usedChart
                categoryChart
                Divider()
                StatColumns(columnWidth: 340) {
                    compareSection
                    increasesSection
                }
                Text("Snapshots are taken \(settings.storageSnapshotInterval.localizedName.lowercased()) and kept for \(settings.storageHistoryRetention.localizedName.lowercased()); change these in Settings.", comment: "Storage history caption")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .pageContent()
        }
        .task(id: "\(history.revision)-\(range.rawValue)") {
            points = history.points(in: range)
        }
    }

    // MARK: - Used storage

    /// Stored snapshots in range, followed by the live reading so the chart reaches "now".
    private var chartPoints: [StoragePoint] {
        guard let capacity = storage.capacity else { return points }
        if let last = points.last, capacity.date.timeIntervalSince(last.date) < 60 { return points }
        return points + [StoragePoint(date: capacity.date, capacity: capacity.total, used: capacity.used,
                                      available: capacity.available, purgeable: capacity.purgeable)]
    }

    private var usedChart: some View {
        let formatter = settings.storageFormatter
        let chartPoints = chartPoints
        let first = chartPoints.first
        let last = chartPoints.last
        return DashboardSection("Used Storage") {
            Picker("Time Range", selection: $range) {
                ForEach(StorageHistoryRange.allCases) { Text($0.localizedName).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                if let first, let last {
                    HStack(spacing: 28) {
                        StatValue(title: "Now", value: formatter.string(last.used))
                        StatValue(title: "Change in Range", value: formatter.change(last.used - first.used))
                        StatValue(title: "Available Now", value: formatter.string(last.available))
                    }
                    .frame(maxWidth: 640, alignment: .leading)
                }
                UsedStorageChart(points: chartPoints, range: range)
                    .adaptiveChartHeight(min: 220, fraction: 0.35)
            }
        }
    }

    // MARK: - Categories

    private var categoryChart: some View {
        let analyzed = points.filter(\.hasCategories)
        return DashboardSection("Categories") {
            if analyzed.count >= 2 { ChartLegend<StorageHistorySeries>() }
        } content: {
            if analyzed.count < 2 {
                Text(analyzed.isEmpty
                     ? "Category history is recorded each time storage is analyzed. Analyze storage, or schedule regular analyses in Settings, to track it."
                     : "One analysis in this range. Category growth appears after the next analysis.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
            } else {
                CategoryHistoryChart(points: analyzed)
                    .frame(height: 200)
            }
        }
    }

    // MARK: - Comparison

    enum ComparisonPeriod: Hashable, CaseIterable, Identifiable {
        case day, week, month, quarter, first

        var id: Self { self }

        var localizedName: String {
            switch self {
            case .day: String(localized: "24 Hours Ago", comment: "Storage comparison")
            case .week: String(localized: "7 Days Ago", comment: "Storage comparison")
            case .month: String(localized: "30 Days Ago", comment: "Storage comparison")
            case .quarter: String(localized: "90 Days Ago", comment: "Storage comparison")
            case .first: String(localized: "First Measurement", comment: "Storage comparison")
            }
        }

        func date(now: Date, first: Date?) -> Date? {
            switch self {
            case .day: now.addingTimeInterval(-86_400)
            case .week: now.addingTimeInterval(-7 * 86_400)
            case .month: now.addingTimeInterval(-30 * 86_400)
            case .quarter: now.addingTimeInterval(-90 * 86_400)
            case .first: first
            }
        }
    }

    private var compareSection: some View {
        let formatter = settings.storageFormatter
        let now = Date.now
        let then = comparison.date(now: now, first: history.firstRecordDate).flatMap { history.point(atOrBefore: $0.addingTimeInterval(1)) }
        let latest = history.point(atOrBefore: now)
        let allRecent = history.analyzedPoints()
        let latestAnalyzed = allRecent.last(where: \.hasCategories)
        let thenAnalyzed = then.flatMap { reference in allRecent.last { $0.hasCategories && $0.date <= reference.date } }

        return StatGroup("Compare") {
            Picker("Compare with", selection: $comparison) {
                ForEach(ComparisonPeriod.allCases) { Text($0.localizedName).tag($0) }
            }
            .fixedSize()
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let then, let latest {
                Text("Measured \(then.date.formatted(date: .abbreviated, time: .shortened))", comment: "Date of the earlier measurement")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(StorageHistoryMetric.allCases) { metric in
                    let reference = metric.isLive ? then : thenAnalyzed
                    let current = metric.isLive ? latest : latestAnalyzed
                    if let old = reference.flatMap(metric.value(of:)), let new = current.flatMap(metric.value(of:)) {
                        Divider()
                        HStack {
                            Text(metric.localizedName).foregroundStyle(.secondary)
                            Spacer()
                            Text(formatter.string(new)).monospacedDigit()
                            Text(formatter.change(new - old))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 80, alignment: .trailing)
                        }
                        .padding(.vertical, 5)
                    }
                }
            } else {
                Text("No measurement that old yet.")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Increases

    private var increasesSection: some View {
        let formatter = settings.storageFormatter
        let increases = significantIncreases
        return StatGroup("Significant Increases") {
            if increases.isEmpty {
                Text("No increase of \(formatter.string(Self.significantIncrease)) or more between snapshots in this range.", comment: "No significant storage increases")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(Array(increases.enumerated()), id: \.offset) { index, increase in
                    if index > 0 { Divider() }
                    HStack {
                        Text(increase.date.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(formatter.change(increase.bytes)).monospacedDigit()
                    }
                    .padding(.vertical, 5)
                }
            }
        }
    }

    /// Growth between consecutive snapshots of at least this much is listed.
    static let significantIncrease: Int64 = 2_000_000_000

    private var significantIncreases: [(date: Date, bytes: Int64)] {
        guard points.count > 1 else { return [] }
        return zip(points, points.dropFirst())
            .map { (date: $1.date, bytes: $1.used - $0.used) }
            .filter { $0.bytes >= Self.significantIncrease }
            .sorted { $0.date > $1.date }
            .prefix(8)
            .map { $0 }
    }
}

/// Used space over time with the capacity as the scale; hover for values.
private struct UsedStorageChart: View {
    let points: [StoragePoint]
    let range: StorageHistoryRange

    @Environment(AppSettings.self) private var settings
    @State private var selectedDate: Date?

    var body: some View {
        let now = Date.now
        let domain = now.addingTimeInterval(-range.seconds)...now
        let capacity = Double(points.last?.capacity ?? 1)
        let formatter = settings.storageFormatter
        let interpolation: InterpolationMethod = settings.smoothsCharts ? .monotone : .linear

        Chart {
            ForEach(points) { point in
                if settings.chartStyle == .area {
                    AreaMark(x: .value("Time", point.date), y: .value("Used", Double(point.used)))
                        .foregroundStyle(Color.storageApplications.opacity(0.14))
                        .interpolationMethod(interpolation)
                }
                LineMark(x: .value("Time", point.date), y: .value("Used", Double(point.used)))
                    .foregroundStyle(Color.storageApplications)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(interpolation)
            }
            RuleMark(y: .value("Capacity", capacity))
                .foregroundStyle(Color.secondary.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .annotation(position: .bottom, alignment: .leading, spacing: 4) {
                    Text("Capacity \(formatter.string(capacity))", comment: "Chart label for disk capacity")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            if let last = points.last, nearest == nil {
                PointMark(x: .value("Time", last.date), y: .value("Used", Double(last.used)))
                    .foregroundStyle(Color.storageApplications)
                    .symbolSize(40)
            }
            if let selected = nearest {
                LiveChart.selectionRule(at: selected.date)
                LiveChart.selectionPoint(at: selected.date, value: Double(selected.used), color: .storageApplications)
                    .annotation(position: .automatic, spacing: 8, overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                        SeriesTooltip(title: selected.date.formatted(date: .abbreviated, time: .shortened), rows: [
                            .init(systemImage: "chart.pie", color: .storageApplications, label: String(localized: "Used"), value: formatter.string(selected.used)),
                            .init(systemImage: "circle.dashed", color: .secondary, label: String(localized: "Available"), value: formatter.string(selected.available)),
                        ])
                    }
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...capacity * 1.05)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, capacity / 2, capacity]) { value in
                if settings.showsChartGrid { AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)) }
                AxisValueLabel {
                    if let bytes = value.as(Double.self) { Text(formatter.string(bytes)).monospacedDigit() }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                if settings.showsChartGrid { AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)) }
                AxisValueLabel(format: range == .day ? .dateTime.hour() : .dateTime.month(.abbreviated).day())
            }
        }
        .chartXSelection(value: $selectedDate)
        .chartPlotStyle { $0.clipped() }
        .overlay {
            if points.isEmpty {
                Text("No snapshots in this range yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if points.count < 3 {
                Text("History builds up as snapshots are taken.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .background(.background.opacity(0.8), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .accessibilityLabel(Text("Used storage history"))
        .accessibilityValue(Text(points.last.map { formatter.string($0.used) } ?? ""))
    }

    private var nearest: StoragePoint? {
        guard let selectedDate else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate)) }
    }
}

/// Category sizes at each analysis.
private struct CategoryHistoryChart: View {
    let points: [StoragePoint]

    @Environment(AppSettings.self) private var settings
    @State private var selectedDate: Date?

    var body: some View {
        let formatter = settings.storageFormatter
        let maxValue = Double(points.flatMap { point in StorageHistorySeries.allCases.compactMap { $0.metric.value(of: point) } }.max() ?? 1)
        Chart {
            ForEach(StorageHistorySeries.allCases, id: \.self) { series in
                ForEach(points) { point in
                    if let value = series.metric.value(of: point) {
                        LineMark(x: .value("Time", point.date), y: .value("Size", Double(value)), series: .value("Series", series.title))
                            .foregroundStyle(series.color)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        PointMark(x: .value("Time", point.date), y: .value("Size", Double(value)))
                            .foregroundStyle(series.color)
                            .symbolSize(30)
                    }
                }
            }
            if let selected = nearest {
                LiveChart.selectionRule(at: selected.date)
                    .annotation(position: .automatic, spacing: 8, overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                        SeriesTooltip(
                            title: selected.date.formatted(date: .abbreviated, time: .shortened),
                            rows: StorageHistorySeries.allCases.compactMap { series in
                                series.metric.value(of: selected).map { .init(series, label: series.title, value: formatter.string($0)) }
                            }
                        )
                    }
            }
        }
        .chartLegend(.hidden)
        .chartYScale(domain: 0...maxValue * 1.1)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, maxValue / 2, maxValue]) { value in
                if settings.showsChartGrid { AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)) }
                AxisValueLabel {
                    if let bytes = value.as(Double.self) { Text(formatter.string(bytes)).monospacedDigit() }
                }
            }
        }
        .chartXSelection(value: $selectedDate)
        .accessibilityLabel(Text("Storage category history"))
    }

    private var nearest: StoragePoint? {
        guard let selectedDate else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate)) }
    }
}

#Preview {
    StorageHistoryView()
        .appEnvironment(AppEnvironment.shared)
        .frame(width: 1000, height: 800)
}
