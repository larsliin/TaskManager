import SwiftUI

/// Memory (RAM): live usage, pressure, the activity graph and detailed statistics.
struct MemoryOverviewView: View {
    @Environment(MemoryMonitor.self) private var memory
    @Environment(StorageWarningCenter.self) private var warnings
    @Environment(AppSettings.self) private var settings
    @Environment(\.openSidebarItem) private var openSidebarItem
    @SceneStorage("memoryRange") private var range: GraphTimeRange = .fiveMinutes

    var body: some View {
        let current = memory.current
        let formatter = settings.memoryFormatter
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                WarningBanners(warnings: warnings.warnings(memoryRelated: true))

                HStack(alignment: .top, spacing: 20) {
                    PressureReadout(level: current.pressure)
                    Divider()
                    StorageReadout(title: "Memory Used", systemImage: "memorychip", bytes: Int64(clamping: current.used),
                                   detail: Text("of \(formatter.string(current.physical)) installed", comment: "Installed memory"), formatter: formatter)
                    Divider()
                    StorageReadout(title: "Cached Files", systemImage: "doc.on.doc", bytes: Int64(clamping: current.cachedFiles),
                                   detail: Text("Reclaimable when apps need memory"), formatter: formatter)
                    Divider()
                    StorageReadout(title: "Swap Used", systemImage: SwapSeries.swap.systemImage, bytes: current.swap.map(\.used),
                                   detail: current.swap.map { Text("of \(formatter.string($0.total)) allocated", comment: "Swap allocated") }, formatter: formatter)
                }
                .fixedSize(horizontal: false, vertical: true)

                DashboardSection("Memory Activity") {
                    HStack(spacing: 16) {
                        ChartLegend<MemorySeries>()
                        SwapLegendItem()
                        Picker("Time Range", selection: $range) {
                            ForEach(MemoryMonitor.timeRanges) { Text($0.localizedName).tag($0) }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .fixedSize()
                    }
                } content: {
                    let now = memory.samples.last?.date ?? .now
                    VStack(alignment: .leading, spacing: 8) {
                        MemoryChart(samples: memory.series(for: range, now: now), domain: range.domain(endingAt: now), physicalMemory: current.physical)
                            .adaptiveChartHeight(min: 220, fraction: 0.4)
                        HStack {
                            PressureLegend()
                            Spacer()
                            pressureHistorySummary(now: now)
                        }
                    }
                }

                Divider()

                StatColumns(columnWidth: 260) {
                    StatGroup("Memory") {
                        DetailRow(title: "Installed", value: formatter.string(current.physical))
                        Divider()
                        DetailRow(title: "Used", value: formatter.string(current.used))
                            .help(Text("App memory + wired + compressed, as in Activity Monitor."))
                        Divider()
                        DetailRow(title: "App Memory", value: formatter.string(current.app))
                        Divider()
                        DetailRow(title: "Wired", value: formatter.string(current.wired))
                            .help(Text("Memory the kernel keeps in RAM; it can’t be compressed or swapped."))
                        Divider()
                        DetailRow(title: "Compressed", value: formatter.string(current.compressed))
                            .help(Text("RAM occupied by compressed data (not its uncompressed size)."))
                        Divider()
                        DetailRow(title: "Available", value: formatter.string(current.available))
                            .help(Text("Memory not used by apps, wired or compressed data. Includes cached files, which macOS reclaims when needed."))
                    }
                    StatGroup("Page States") {
                        DetailRow(title: "Active", value: formatter.string(current.active))
                        Divider()
                        DetailRow(title: "Inactive", value: formatter.string(current.inactive))
                        Divider()
                        DetailRow(title: "Cached Files", value: formatter.string(current.cachedFiles))
                        Divider()
                        DetailRow(title: "Purgeable", value: formatter.string(current.purgeable))
                        Divider()
                        DetailRow(title: "Free", value: formatter.string(current.free))
                    }
                    StatGroup("Swap") {
                        DetailRow(title: "Used", value: current.swap.map { formatter.string($0.used) } ?? "—")
                        Divider()
                        DetailRow(title: "Allocated", value: current.swap.map { formatter.string($0.total) } ?? "—")
                        Divider()
                        DetailRow(title: "Swap-Ins", value: current.swapIns.formatted())
                            .help(Text("Pages read back from swap since startup."))
                        Divider()
                        DetailRow(title: "Swap-Outs", value: current.swapOuts.formatted())
                            .help(Text("Pages written to swap since startup."))
                        Divider()
                        DetailRow(title: "Peak Used This Session", value: formatter.string(memory.peakUsed))
                    }
                }

                Text("Page states overlap the categories above (for example, app memory can be active or inactive), so they don’t add up to memory used. Memory sizes are in binary units (1 GiB = 1024³ bytes), as RAM is specified.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                DashboardSection("About Memory Pressure") {
                    Button("Show Memory by Process") { openSidebarItem(.memoryProcesses) }
                        .buttonStyle(.link)
                } content: {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(MemoryPressureLevel.allCases) { level in
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(level.localizedName).font(.body.weight(.medium))
                                    Text(level.explanation)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            } icon: {
                                Image(systemName: level.systemImage).foregroundStyle(level.color)
                            }
                        }
                        Text("Pressure comes from macOS itself, not from free memory: macOS deliberately fills spare memory with cached files, so little free memory doesn’t mean memory is short.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                }
            }
            .pageContent()
        }
        .onAppear {
            if !MemoryMonitor.timeRanges.contains(range) { range = .fiveMinutes }
        }
    }

    private func pressureHistorySummary(now: Date) -> some View {
        let share = memory.pressureShare(for: range, now: now)
        let elevated = (share[.warning] ?? 0) + (share[.critical] ?? 0)
        return Text(elevated > 0
                    ? "Elevated \(elevated.formattedPercent()) of the time in range"
                    : "Normal throughout the range")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// The current memory pressure level, with symbol, color and name.
private struct PressureReadout: View {
    let level: MemoryPressureLevel?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "gauge.with.dots.needle.50percent")
                    .fontWeight(.semibold)
                Text("Memory Pressure")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                if let level {
                    Image(systemName: level.systemImage)
                        .foregroundStyle(level.color)
                        .font(.title)
                    Text(level.localizedName)
                        .font(.system(size: 30))
                } else {
                    Text(verbatim: "—").font(.system(size: 30))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Text("Reported by macOS")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Legend entry for the dashed swap line.
private struct SwapLegendItem: View {
    var body: some View {
        HStack(spacing: 6) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1.5))
                path.addLine(to: CGPoint(x: 12, y: 1.5))
            }
            .stroke(Color.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
            .frame(width: 12, height: 3)
            Text(SwapSeries.swap.title)
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .fixedSize()
    }
}

#Preview {
    MemoryOverviewView()
        .appEnvironment(AppEnvironment.shared)
        .frame(width: 1000, height: 800)
}
