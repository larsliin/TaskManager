import Charts
import SwiftUI

/// The components of used memory, with consistent colors, symbols and labels.
enum MemorySeries: ChartSeries, CaseIterable {
    case wired
    case app
    case compressed

    var title: String {
        switch self {
        case .wired: String(localized: "Wired", comment: "Memory category")
        case .app: String(localized: "App Memory", comment: "Memory category")
        case .compressed: String(localized: "Compressed", comment: "Memory category")
        }
    }

    var systemImage: String {
        switch self {
        case .wired: "pin.fill"
        case .app: "app.fill"
        case .compressed: "rectangle.compress.vertical"
        }
    }

    var color: Color {
        switch self {
        case .wired: .memoryWired
        case .app: .memoryApp
        case .compressed: .memoryCompressed
        }
    }
}

/// Swap, drawn as a dashed neutral line (same unit and axis as memory).
enum SwapSeries: ChartSeries, CaseIterable {
    case swap

    var title: String { String(localized: "Swap Used", comment: "Memory chart series") }
    var systemImage: String { "arrow.up.arrow.down" }
    var color: Color { .secondary }
}

/// Live memory usage, styled like `CPUChart`: wired at the bottom, app memory and compressed
/// stacked on top (so the upper edge is memory used), and swap as a dashed line. Below it, a
/// strip shows the memory pressure level over the same time.
struct MemoryChart: View {
    let samples: [MemorySample]
    let domain: ClosedRange<Date>
    let physicalMemory: UInt64

    @Environment(AppSettings.self) private var settings
    @State private var selectedDate: Date?
    @State private var showsTooltip = false

    var body: some View {
        let formatter = settings.memoryFormatter
        let yMax = Double(physicalMemory)
        VStack(spacing: 6) {
            Chart {
                // Not padded with zeros like the CPU chart: memory is never zero, so a padded
                // baseline would suggest a jump that never happened.
                ForEach(samples) { sample in
                    LiveChart.band(MemorySeries.wired, at: sample.date, from: 0, to: sample.wired, settings: settings, areaOpacity: 0.2)
                    LiveChart.band(MemorySeries.app, at: sample.date, from: sample.wired, to: sample.wired + sample.app, settings: settings, areaOpacity: 0.16)
                    LiveChart.band(MemorySeries.compressed, at: sample.date, from: sample.wired + sample.app, to: sample.used, settings: settings, areaOpacity: 0.16)
                }
                ForEach(samples.filter { domain.contains($0.date) }) { sample in
                    LineMark(x: .value("Time", sample.date), y: .value("Value", sample.swapUsed), series: .value("Series", SwapSeries.swap.title))
                        .foregroundStyle(Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }

                if let selected = samples.nearest(to: selectedDate, in: domain) {
                    LiveChart.selectionRule(at: selected.date)
                    LiveChart.selectionPoint(at: selected.date, value: selected.used, color: MemorySeries.compressed.color)
                        .annotation(position: .automatic, spacing: 8, overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) {
                            if showsTooltip {
                                SeriesTooltip(title: selected.date.formatted(LiveChart.timeFormat(for: domain)), rows: [
                                    .init(systemImage: "memorychip", color: .secondary, label: String(localized: "Used", comment: "Memory used"), value: formatter.string(selected.used)),
                                    .init(MemorySeries.app, label: MemorySeries.app.title, value: formatter.string(selected.app)),
                                    .init(MemorySeries.wired, label: MemorySeries.wired.title, value: formatter.string(selected.wired)),
                                    .init(MemorySeries.compressed, label: MemorySeries.compressed.title, value: formatter.string(selected.compressed)),
                                    .init(SwapSeries.swap, label: SwapSeries.swap.title, value: formatter.string(selected.swapUsed)),
                                ] + (selected.pressureLevel.map { level in
                                    [.init(systemImage: level.systemImage, color: level.color, label: String(localized: "Pressure", comment: "Memory pressure"), value: level.localizedName)]
                                } ?? []))
                            }
                        }
                }
            }
            .liveChartStyle(
                domain: domain,
                yMax: yMax,
                yLabel: { formatter.string($0) },
                yWidestLabel: formatter.string(yMax),
                compact: false,
                isEmpty: samples.isEmpty,
                selectedDate: $selectedDate,
                showsTooltip: $showsTooltip
            )

            PressureStrip(samples: samples, domain: domain)
                .frame(height: 8)
                .padding(.leading, 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Memory activity graph"))
        .accessibilityValue(Text("Used \(formatter.string(samples.last?.used ?? 0)), swap \(formatter.string(samples.last?.swapUsed ?? 0))", comment: "Memory graph accessibility summary"))
    }
}

/// Memory pressure over time as colored bands. Colors are paired with symbols and names in
/// `PressureLegend`, so the level is never conveyed by color alone.
struct PressureStrip: View {
    let samples: [MemorySample]
    let domain: ClosedRange<Date>

    var body: some View {
        let visible = samples.filter { domain.contains($0.date) }
        Chart {
            ForEach(Array(zip(visible, visible.dropFirst())), id: \.0.date) { sample, next in
                if let level = sample.pressureLevel {
                    RectangleMark(
                        xStart: .value("Start", sample.date),
                        xEnd: .value("End", next.date),
                        yStart: .value("Bottom", 0),
                        yEnd: .value("Top", 1)
                    )
                    .foregroundStyle(level.color.opacity(level == .normal ? 0.45 : 0.85))
                }
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...1)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 2))
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .accessibilityHidden(true)
    }
}

/// Legend for the pressure strip: symbol, color and name for each level.
struct PressureLegend: View {
    var body: some View {
        HStack(spacing: 14) {
            Text("Pressure:", comment: "Legend title for memory pressure levels")
                .foregroundStyle(.secondary)
            ForEach(MemoryPressureLevel.allCases) { level in
                HStack(spacing: 4) {
                    Image(systemName: level.systemImage)
                        .foregroundStyle(level.color)
                    Text(level.localizedName)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.caption)
        .fixedSize()
    }
}

#Preview {
    let now = Date.now
    let gb = 1_000_000_000.0
    let samples = (0..<60).map { offset in
        let x = Double(offset)
        return MemorySample(
            date: now.addingTimeInterval(-60 + x),
            app: 5 * gb + gb * sin(x / 8),
            wired: 2.5 * gb,
            compressed: 2 * gb + 0.5 * gb * cos(x / 10),
            swapUsed: 0.4 * gb,
            pressure: offset > 40 ? 2 : 1
        )
    }
    return MemoryChart(samples: samples, domain: now.addingTimeInterval(-60)...now, physicalMemory: 16 * 1_073_741_824)
        .frame(width: 640, height: 260)
        .padding()
        .environment(AppSettings())
}
