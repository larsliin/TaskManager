import Charts
import SwiftUI

/// Building blocks shared by the live time charts (`TrafficChart`, `CPUChart`) and the
/// process CPU history.
enum LiveChart {
    /// A series' line, and (in the area style) the shaded band from `low` up to it.
    @ChartContentBuilder
    static func band(
        _ series: some ChartSeries,
        at date: Date,
        from low: Double,
        to high: Double,
        settings: AppSettings,
        compact: Bool = false,
        areaOpacity: Double = 0.14
    ) -> some ChartContent {
        let interpolation: InterpolationMethod = settings.smoothsCharts ? .monotone : .linear
        if settings.chartStyle == .area {
            AreaMark(
                x: .value("Time", date),
                yStart: .value("Value", low),
                yEnd: .value("Value", high),
                series: .value("Series", series.title)
            )
            .foregroundStyle(series.color.opacity(compact ? areaOpacity - 0.02 : areaOpacity))
            .interpolationMethod(interpolation)
        }
        LineMark(
            x: .value("Time", date),
            y: .value("Value", high),
            series: .value("Series", series.title)
        )
        .foregroundStyle(series.color)
        .lineStyle(StrokeStyle(lineWidth: compact ? 1.5 : 2, lineCap: .round, lineJoin: .round))
        .interpolationMethod(interpolation)
    }

    /// The vertical rule marking the hovered sample.
    static func selectionRule(at date: Date) -> some ChartContent {
        RuleMark(x: .value("Time", date))
            .foregroundStyle(Color.secondary.opacity(0.35))
            .lineStyle(StrokeStyle(lineWidth: 1))
    }

    /// A dot on a series at the hovered sample.
    static func selectionPoint(at date: Date, value: Double, color: Color) -> some ChartContent {
        PointMark(x: .value("Time", date), y: .value("Value", value))
            .foregroundStyle(color)
            .symbolSize(40)
    }

    /// Tooltip time format: with seconds for windows up to 15 minutes.
    static func timeFormat(for domain: ClosedRange<Date>) -> Date.FormatStyle {
        domain.upperBound.timeIntervalSince(domain.lowerBound) <= 900
            ? .dateTime.hour().minute().second()
            : .dateTime.hour().minute()
    }
}

extension Array where Element: TimeSeriesSample {
    /// The samples to draw, padded with zero points before the first real sample so the chart
    /// starts as a flat, full-width baseline instead of growing in from one side.
    func paddedForChart(in domain: ClosedRange<Date>) -> [Element] {
        guard let first else {
            return [.zero(at: domain.lowerBound), .zero(at: domain.upperBound)]
        }
        guard first.date > domain.lowerBound else { return self }
        // End the flat run one sample interval before the first real sample, so the line
        // stays flat until data begins rather than sloping across the whole gap.
        let spacing = count > 1 ? self[1].date.timeIntervalSince(first.date) : 1
        let flatEnd = Swift.max(domain.lowerBound, first.date.addingTimeInterval(-Swift.max(spacing, 0.001)))
        var padding: [Element] = [.zero(at: domain.lowerBound)]
        if flatEnd > domain.lowerBound {
            padding.append(.zero(at: flatEnd))
        }
        return padding + self
    }

    /// The sample inside `domain` nearest to `date`.
    func nearest(to date: Date?, in domain: ClosedRange<Date>) -> Element? {
        guard let date else { return nil }
        return filter { domain.contains($0.date) }
            .min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }
}

extension View {
    /// Axes, hover selection, delayed tooltip and empty-state placeholder shared by the live
    /// time charts.
    ///
    /// - Parameters:
    ///   - yMax: Top of the value axis; labels are drawn at 0, half and `yMax`.
    ///   - yWidestLabel: The widest possible value label, reserved so the plot area doesn't
    ///     shift sideways when the scale changes.
    ///   - compact: Hides axes and inspection (used for the popover sparklines).
    func liveChartStyle(
        domain: ClosedRange<Date>,
        yMax: Double,
        yLabel: @escaping (Double) -> String,
        yWidestLabel: String,
        compact: Bool,
        isEmpty: Bool,
        selectedDate: Binding<Date?>,
        showsTooltip: Binding<Bool>
    ) -> some View {
        modifier(LiveChartStyle(
            domain: domain,
            yMax: yMax,
            yLabel: yLabel,
            yWidestLabel: yWidestLabel,
            compact: compact,
            isEmpty: isEmpty,
            selectedDate: selectedDate,
            showsTooltip: showsTooltip
        ))
    }
}

private struct LiveChartStyle: ViewModifier {
    let domain: ClosedRange<Date>
    let yMax: Double
    let yLabel: (Double) -> String
    let yWidestLabel: String
    let compact: Bool
    let isEmpty: Bool
    @Binding var selectedDate: Date?
    @Binding var showsTooltip: Bool

    @Environment(AppSettings.self) private var settings

    /// How long the pointer must hover before the tooltip appears.
    private static let tooltipDelay: Duration = .milliseconds(400)

    func body(content: Content) -> some View {
        content
            .chartXScale(domain: domain)
            .chartYScale(domain: 0...yMax)
            .chartLegend(.hidden)
            .chartXAxis {
                if compact {
                    AxisMarks { _ in }
                } else {
                    // Grid lines and labels sit at fixed fractions of the visible window, so they
                    // stay put on screen while the data scrolls underneath. Labels show time
                    // relative to now ("−50s" … "Now") rather than clock time, which would change
                    // every sample.
                    AxisMarks(values: gridDates) { value in
                        if settings.showsChartGrid {
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        }
                        if let date = value.as(Date.self) {
                            // Pin the edge labels inside the plot so they aren't clipped or nudged.
                            let anchor: UnitPoint = value.index == 0 ? .topLeading
                                : value.index == value.count - 1 ? .topTrailing : .top
                            AxisValueLabel(anchor: anchor, collisionResolution: .disabled) {
                                relativeLabel(for: date)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
            .chartYAxis {
                if compact {
                    AxisMarks { _ in }
                } else {
                    AxisMarks(position: .leading, values: [0, yMax / 2, yMax]) { value in
                        if settings.showsChartGrid {
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        }
                        AxisValueLabel {
                            if let number = value.as(Double.self) {
                                ZStack(alignment: .trailing) {
                                    Text(yWidestLabel).hidden()
                                    Text(yLabel(number))
                                }
                                .monospacedDigit()
                            }
                        }
                    }
                }
            }
            .chartXSelection(value: compact ? .constant(nil) : $selectedDate)
            // Keyed on the hovered position: every pointer move hides the tooltip and restarts the
            // delay, so it only reappears once the pointer has come to rest (or never, if it left).
            .task(id: selectedDate) {
                showsTooltip = false
                guard selectedDate != nil else { return }
                try? await Task.sleep(for: Self.tooltipDelay)
                if !Task.isCancelled { showsTooltip = true }
            }
            .chartPlotStyle { plot in
                plot.clipped()
            }
            .overlay {
                if isEmpty, !compact {
                    Text("Waiting for data…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
    }

    /// Evenly spaced dates relative to the domain (not the clock), giving a stationary grid.
    private var gridDates: [Date] {
        let divisions = 6
        let span = domain.upperBound.timeIntervalSince(domain.lowerBound)
        return (0...divisions).map { domain.lowerBound.addingTimeInterval(span * Double($0) / Double(divisions)) }
    }

    /// Axis label for a grid date: "Now" at the right edge, otherwise the time before now
    /// (e.g. "−50s", "−2m 30s", "−4h").
    private func relativeLabel(for date: Date) -> Text {
        let seconds = domain.upperBound.timeIntervalSince(date).rounded()
        guard seconds > 0 else {
            return Text("Now", comment: "Chart axis label for the current time")
        }
        let duration = Duration.seconds(seconds)
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
        return Text("−\(duration)", comment: "Chart axis label: time before now, e.g. −50s")
    }
}
