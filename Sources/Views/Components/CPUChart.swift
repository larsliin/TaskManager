import Charts
import SwiftUI

/// The two components of CPU utilization, with consistent colors, symbols and labels.
enum CPUSeries: ChartSeries, CaseIterable {
    case user
    case system

    var title: String {
        switch self {
        case .user: String(localized: "User", comment: "CPU time spent in user code")
        case .system: String(localized: "System", comment: "CPU time spent in the kernel")
        }
    }

    var systemImage: String {
        switch self {
        case .user: "person.fill"
        case .system: "gearshape.fill"
        }
    }

    var color: Color {
        switch self {
        case .user: .cpuUserSeries
        case .system: .cpuSystemSeries
        }
    }
}

/// Live CPU utilization chart, styled like `TrafficChart`. System time is drawn at the bottom
/// with user time stacked on top, so the upper edge is total utilization.
struct CPUChart: View {
    let samples: [CPUSample]
    let domain: ClosedRange<Date>
    /// Compact mode hides axes and inspection (used for the popover sparkline).
    var compact = false

    @Environment(AppSettings.self) private var settings
    @State private var selectedDate: Date?
    @State private var showsTooltip = false

    var body: some View {
        Chart {
            ForEach(samples.paddedForChart(in: domain)) { sample in
                LiveChart.band(CPUSeries.system, at: sample.date, from: 0, to: sample.system, settings: settings, compact: compact, areaOpacity: 0.18)
                LiveChart.band(CPUSeries.user, at: sample.date, from: sample.system, to: sample.system + sample.user, settings: settings, compact: compact)
            }

            if !compact, let selected = samples.nearest(to: selectedDate, in: domain) {
                LiveChart.selectionRule(at: selected.date)
                LiveChart.selectionPoint(at: selected.date, value: selected.system, color: CPUSeries.system.color)
                LiveChart.selectionPoint(at: selected.date, value: selected.total, color: CPUSeries.user.color)
                    .annotation(
                        position: .automatic,
                        spacing: 8,
                        overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))
                    ) {
                        if showsTooltip {
                            SeriesTooltip(title: selected.date.formatted(LiveChart.timeFormat(for: domain)), rows: [
                                .init(systemImage: "cpu", color: .secondary, label: String(localized: "Total", comment: "Total CPU usage"), value: selected.total.formattedPercent(fractionDigits: 1)),
                                .init(CPUSeries.user, label: CPUSeries.user.title, value: selected.user.formattedPercent(fractionDigits: 1)),
                                .init(CPUSeries.system, label: CPUSeries.system.title, value: selected.system.formattedPercent(fractionDigits: 1)),
                            ])
                        }
                    }
            }
        }
        .liveChartStyle(
            domain: domain,
            yMax: 1,
            yLabel: { $0.formattedPercent() },
            yWidestLabel: 1.0.formattedPercent(),
            compact: compact,
            isEmpty: samples.isEmpty,
            selectedDate: $selectedDate,
            showsTooltip: $showsTooltip
        )
        .accessibilityLabel(Text("CPU activity graph"))
        .accessibilityValue(accessibilitySummary)
    }

    private var accessibilitySummary: Text {
        let visible = samples.filter { domain.contains($0.date) }
        let peak = visible.map(\.total).max() ?? 0
        let latest = visible.last?.total ?? 0
        return Text("Current \(latest.formattedPercent()), peak \(peak.formattedPercent())", comment: "CPU graph accessibility summary")
    }
}

#Preview {
    let now = Date.now
    let samples = (0..<60).map { offset in
        let x = Double(offset)
        return CPUSample(
            date: now.addingTimeInterval(-60 + x),
            user: 0.25 + 0.15 * sin(x / 6),
            system: 0.08 + 0.04 * cos(x / 9)
        )
    }
    return CPUChart(samples: samples, domain: now.addingTimeInterval(-60)...now)
        .frame(width: 640, height: 240)
        .padding()
        .environment(AppSettings())
}
