import Charts
import SwiftUI

/// Live download/upload throughput chart with interactive inspection.
struct TrafficChart: View {
    let samples: [BandwidthSample]
    let domain: ClosedRange<Date>
    /// Compact mode hides axes and inspection (used for the popover sparkline).
    var compact = false

    @Environment(AppSettings.self) private var settings
    @State private var selectedDate: Date?
    /// Becomes true once the pointer has rested on the chart for a moment.
    @State private var showsTooltip = false

    var body: some View {
        let visible = samples.filter { domain.contains($0.date) }
        let yMax = Self.niceMaximum(for: visible.map { max($0.bytesInPerSecond, $0.bytesOutPerSecond) }.max() ?? 0)
        let axisFormatter = RateFormatter(unit: settings.speedUnit, precision: 0)

        Chart {
            ForEach(samples.paddedForChart(in: domain)) { sample in
                LiveChart.band(TrafficDirection.download, at: sample.date, from: 0, to: sample.bytesInPerSecond, settings: settings, compact: compact)
                LiveChart.band(TrafficDirection.upload, at: sample.date, from: 0, to: sample.bytesOutPerSecond, settings: settings, compact: compact)
            }

            if !compact, let selected = samples.nearest(to: selectedDate, in: domain) {
                LiveChart.selectionRule(at: selected.date)
                LiveChart.selectionPoint(at: selected.date, value: selected.bytesInPerSecond, color: TrafficDirection.download.color)
                LiveChart.selectionPoint(at: selected.date, value: selected.bytesOutPerSecond, color: TrafficDirection.upload.color)
                if showsTooltip {
                    // The tooltip is pinned to the higher of the two dots so it never covers the
                    // other one, and is kept inside the plot area (which is clipped).
                    PointMark(x: .value("Time", selected.date), y: .value("Value", max(selected.bytesInPerSecond, selected.bytesOutPerSecond)))
                        .opacity(0)
                        .annotation(
                            position: .automatic,
                            spacing: 8,
                            overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))
                        ) {
                            ChartTooltip(
                                title: selected.date.formatted(LiveChart.timeFormat(for: domain)),
                                download: settings.rateFormatter.string(selected.bytesInPerSecond),
                                upload: settings.rateFormatter.string(selected.bytesOutPerSecond)
                            )
                        }
                }
            }
        }
        .liveChartStyle(
            domain: domain,
            yMax: yMax,
            yLabel: axisFormatter.string,
            yWidestLabel: axisFormatter.widestSample,
            compact: compact,
            isEmpty: samples.isEmpty,
            selectedDate: $selectedDate,
            showsTooltip: $showsTooltip
        )
        .accessibilityLabel(Text("Network activity graph"))
        .accessibilityValue(accessibilitySummary(visible))
    }

    private func accessibilitySummary(_ visible: [BandwidthSample]) -> Text {
        let formatter = settings.rateFormatter
        let peakIn = visible.map(\.bytesInPerSecond).max() ?? 0
        let peakOut = visible.map(\.bytesOutPerSecond).max() ?? 0
        return Text("Peak download \(formatter.string(peakIn)), peak upload \(formatter.string(peakOut))")
    }

    /// Rounds a maximum up to a 1–2–5 step so axis labels are tidy; never below 1 KB/s.
    private static func niceMaximum(for value: Double) -> Double {
        // 2 KB/s keeps the midpoint axis label (1 KB/s) whole, since rates never show B/s.
        let floorValue = 2000.0
        let target = max(value * 1.1, floorValue)
        let magnitude = pow(10, floor(log10(target)))
        for step in [1.0, 2.0, 5.0, 10.0] where step * magnitude >= target {
            return step * magnitude
        }
        return 10 * magnitude
    }
}

#Preview {
    let now = Date.now
    let samples = (0..<60).map { offset in
        let x = Double(offset)
        return BandwidthSample(
            date: now.addingTimeInterval(-60 + x),
            bytesInPerSecond: 2_000_000 + 1_500_000 * sin(x / 6) + Double(offset % 7) * 120_000,
            bytesOutPerSecond: 300_000 + 200_000 * cos(x / 9)
        )
    }
    return TrafficChart(samples: samples, domain: now.addingTimeInterval(-60)...now)
        .frame(width: 640, height: 240)
        .padding()
        .environment(AppSettings())
}
