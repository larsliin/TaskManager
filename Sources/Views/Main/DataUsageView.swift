import Charts
import SwiftUI

/// Long-term transfer totals from persisted hourly records.
struct DataUsageView: View {
    @Environment(UsageStore.self) private var usageStore
    @Environment(NetworkMonitor.self) private var monitor

    @SceneStorage("usagePeriod") private var period: UsagePeriod = .last7Days
    @State private var customStart = Calendar.current.date(byAdding: .day, value: -13, to: .now) ?? .now
    @State private var customEnd = Date.now
    @State private var points: [UsagePoint] = []
    @State private var monthly: [UsagePoint] = []
    @State private var selectedDate: Date?

    private var interval: DateInterval {
        period.interval(customStart: customStart, customEnd: customEnd)
    }

    /// Single-day ranges are shown by hour, longer ranges by day.
    private var granularity: Calendar.Component {
        interval.duration <= 86_400 * 2 ? .hour : .day
    }

    var body: some View {
        let totalIn = points.reduce(Int64(0)) { $0 + $1.bytesReceived }
        let totalOut = points.reduce(Int64(0)) { $0 + $1.bytesSent }

        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if period == .custom {
                    HStack(spacing: 12) {
                        DatePicker("From", selection: $customStart, in: ...Date.now, displayedComponents: .date)
                        DatePicker("To", selection: $customEnd, in: ...Date.now, displayedComponents: .date)
                        Spacer()
                    }
                    .datePickerStyle(.compact)
                    .fixedSize()
                }

                HStack(alignment: .bottom, spacing: 40) {
                    UsageTotal(title: "Downloaded", bytes: totalIn, direction: .download)
                    UsageTotal(title: "Uploaded", bytes: totalOut, direction: .upload)
                    UsageTotal(title: "Combined", bytes: totalIn + totalOut, direction: nil)
                    Spacer()
                }

                DashboardSection(granularity == .hour ? "Hourly Usage" : "Daily Usage") {
                    ChartLegend<TrafficDirection>()
                } content: {
                    UsageBarChart(points: points, unit: granularity, domain: interval, selectedDate: $selectedDate)
                        .adaptiveChartHeight(min: 260, fraction: 0.36)
                }

                Divider()

                DashboardSection("Monthly Usage") {
                    Text("Last 12 months")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } content: {
                    UsageBarChart(points: monthly, unit: .month, domain: monthlyInterval, selectedDate: .constant(nil))
                        .adaptiveChartHeight(min: 180, fraction: 0.22)
                }

                Divider()

                DashboardSection("Since Launch") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 40) {
                            StatValue(title: "Downloaded", value: monitor.sessionReceived.formattedBytes, series: TrafficDirection.download)
                            StatValue(title: "Uploaded", value: monitor.sessionSent.formattedBytes, series: TrafficDirection.upload)
                            StatValue(title: "Started", value: monitor.sessionStart.formatted(date: .abbreviated, time: .shortened))
                        }
                        .frame(maxWidth: 640)
                        Text("Session totals reset when Taskmanager quits. Historical usage above is stored on this Mac and covers only the time Taskmanager was running.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .pageContent()
        }
        .toolbar {
            ToolbarItem {
                Picker("Period", selection: $period) {
                    ForEach(UsagePeriod.allCases) { period in
                        if period == .custom { Divider() }
                        Text(period.localizedName).tag(period)
                    }
                }
                .pickerStyle(.menu)
                .fixedSize()
                .help(Text("Choose the period to show"))
            }
        }
        .task(id: QueryKey(period: period, start: customStart, end: customEnd, revision: usageStore.revision)) {
            reload()
        }
    }

    private var monthlyInterval: DateInterval {
        let calendar = Calendar.current
        let thisMonth = calendar.dateInterval(of: .month, for: .now) ?? DateInterval(start: .now, duration: 0)
        let start = calendar.date(byAdding: .month, value: -11, to: thisMonth.start) ?? thisMonth.start
        return DateInterval(start: start, end: thisMonth.end)
    }

    private func reload() {
        points = usageStore.points(in: interval, by: granularity)
        monthly = usageStore.points(in: monthlyInterval, by: .month)
    }

    private struct QueryKey: Equatable {
        let period: UsagePeriod
        let start: Date
        let end: Date
        let revision: Int
    }
}

private struct UsageTotal: View {
    let title: LocalizedStringKey
    let bytes: Int64
    let direction: TrafficDirection?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if let direction {
                    Image(systemName: direction.systemImage)
                        .foregroundStyle(direction.color)
                        .fontWeight(.semibold)
                }
                Text(title)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            Text(bytes.formattedBytes)
                .font(.system(size: 28, weight: .regular).monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }
}

/// Stacked download/upload bars with hover inspection.
private struct UsageBarChart: View {
    let points: [UsagePoint]
    let unit: Calendar.Component
    let domain: DateInterval
    @Binding var selectedDate: Date?

    @Environment(AppSettings.self) private var settings

    var body: some View {
        let maximum = max(points.map(\.total).max() ?? 0, 1)
        Chart {
            ForEach(points) { point in
                BarMark(
                    x: .value("Date", point.start, unit: unit),
                    y: .value("Bytes", point.bytesReceived)
                )
                .foregroundStyle(TrafficDirection.download.color)

                BarMark(
                    x: .value("Date", point.start, unit: unit),
                    y: .value("Bytes", point.bytesSent)
                )
                .foregroundStyle(TrafficDirection.upload.color)
            }

            if let selected = selectedPoint {
                RuleMark(x: .value("Date", selected.start, unit: unit))
                    .foregroundStyle(Color.secondary.opacity(0.15))
                    .lineStyle(StrokeStyle(lineWidth: 12))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        ChartTooltip(
                            title: tooltipTitle(for: selected),
                            download: selected.bytesReceived.formattedBytes,
                            upload: selected.bytesSent.formattedBytes
                        )
                    }
            }
        }
        .chartXScale(domain: domain.start...domain.end)
        .chartYScale(domain: 0...Double(maximum) * 1.1)
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: unit == .hour ? 8 : 10)) { _ in
                AxisValueLabel(format: axisFormat, centered: unit != .hour)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                if settings.showsChartGrid {
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                }
                AxisValueLabel {
                    if let bytes = value.as(Double.self) {
                        Text(Int64(bytes).formattedBytes)
                    }
                }
            }
        }
        .chartXSelection(value: $selectedDate)
        .overlay {
            if points.allSatisfy({ $0.total == 0 }) {
                Text("No usage recorded for this period")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var axisFormat: Date.FormatStyle {
        switch unit {
        case .hour: .dateTime.hour()
        case .month: .dateTime.month(.abbreviated)
        default: .dateTime.day().month(.abbreviated)
        }
    }

    private func tooltipTitle(for point: UsagePoint) -> String {
        switch unit {
        case .hour: point.start.formatted(.dateTime.weekday().hour())
        case .month: point.start.formatted(.dateTime.month(.wide).year())
        default: point.start.formatted(.dateTime.weekday().day().month())
        }
    }

    private var selectedPoint: UsagePoint? {
        guard let selectedDate else { return nil }
        let calendar = Calendar.current
        return points.first { calendar.dateInterval(of: unit, for: $0.start)?.contains(selectedDate) ?? false }
    }
}

#Preview {
    DataUsageView()
        .appEnvironment(AppEnvironment.shared)
        .frame(width: 960, height: 760)
}
