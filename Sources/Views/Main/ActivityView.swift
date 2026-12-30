import SwiftUI

/// Detailed throughput history for the current monitoring session.
struct ActivityView: View {
    @Environment(NetworkMonitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @SceneStorage("activityRange") private var range: GraphTimeRange = .fiveMinutes

    var body: some View {
        let now = monitor.samples.last?.date ?? .now
        let series = monitor.series(for: range, now: now)
        let stats = RangeStatistics(monitor: monitor, range: range, now: now)
        let formatter = settings.rateFormatter

        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                SpeedPanel(items: [
                    SpeedPanelItem(
                        .download,
                        bytesPerSecond: monitor.downloadRate,
                        detail: Text("Average \(formatter.string(stats.averageIn)) in range", comment: "Average rate over the selected time range")
                    ),
                    SpeedPanelItem(
                        .upload,
                        bytesPerSecond: monitor.uploadRate,
                        detail: Text("Average \(formatter.string(stats.averageOut)) in range", comment: "Average rate over the selected time range")
                    ),
                ])

                DashboardSection("Throughput") {
                    ChartRangeControls<TrafficDirection>(range: $range)
                } content: {
                    TrafficChart(samples: series, domain: range.domain(endingAt: now))
                        .adaptiveChartHeight(min: 300, fraction: 0.45)
                    if range.seconds > now.timeIntervalSince(monitor.sessionStart) {
                        Text("History covers the current session, which began at \(monitor.sessionStart.formatted(date: .omitted, time: .shortened)).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()

                StatColumns {
                    StatGroup("Selected Range") {
                        DetailRow(title: "Average Download", value: formatter.string(stats.averageIn))
                        Divider()
                        DetailRow(title: "Average Upload", value: formatter.string(stats.averageOut))
                        Divider()
                        DetailRow(title: "Peak Download", value: formatter.string(stats.peakIn))
                        Divider()
                        DetailRow(title: "Peak Upload", value: formatter.string(stats.peakOut))
                    }
                    StatGroup("This Session") {
                        DetailRow(title: "Average Download", value: formatter.string(monitor.averageDownload))
                        Divider()
                        DetailRow(title: "Average Upload", value: formatter.string(monitor.averageUpload))
                        Divider()
                        DetailRow(title: "Peak Download", value: formatter.string(monitor.peakDownload))
                        Divider()
                        DetailRow(title: "Peak Upload", value: formatter.string(monitor.peakUpload))
                    }
                    StatGroup("Transferred This Session") {
                        DetailRow(title: "Downloaded", value: monitor.sessionReceived.formattedBytes)
                        Divider()
                        DetailRow(title: "Uploaded", value: monitor.sessionSent.formattedBytes)
                        Divider()
                        DetailRow(title: "Total", value: (monitor.sessionReceived + monitor.sessionSent).formattedBytes)
                        Divider()
                        DetailRow(title: "Measured Time", value: monitor.measuredDuration.formattedElapsed)
                    }
                }
            }
            .pageContent()
        }
    }
}

/// Averages and peaks over a graph time range, from the full-resolution history.
private struct RangeStatistics {
    var averageIn = 0.0
    var averageOut = 0.0
    var peakIn = 0.0
    var peakOut = 0.0

    init(monitor: NetworkMonitor, range: GraphTimeRange, now: Date) {
        let start = range.domain(endingAt: now).lowerBound
        // Fine samples cover the last hour; minute averages cover the rest of the day.
        let fine = monitor.samples.filter { $0.date >= start }
        let coarse = range.seconds > NetworkMonitor.fineHistoryDuration
            ? monitor.minuteSamples.filter { $0.date >= start && $0.date < (fine.first?.date ?? now) }
            : []
        let all = coarse + fine
        guard !all.isEmpty else { return }

        // Weight averages by time: coarse samples each represent a minute.
        let fineInterval = fine.count > 1
            ? (fine.last?.date.timeIntervalSince(fine.first?.date ?? now) ?? 0) / Double(fine.count - 1)
            : 1
        let weightedIn = coarse.reduce(0) { $0 + $1.bytesInPerSecond * 60 } + fine.reduce(0) { $0 + $1.bytesInPerSecond * fineInterval }
        let weightedOut = coarse.reduce(0) { $0 + $1.bytesOutPerSecond * 60 } + fine.reduce(0) { $0 + $1.bytesOutPerSecond * fineInterval }
        let totalTime = Double(coarse.count) * 60 + Double(fine.count) * fineInterval
        if totalTime > 0 {
            averageIn = weightedIn / totalTime
            averageOut = weightedOut / totalTime
        }
        peakIn = all.map(\.bytesInPerSecond).max() ?? 0
        peakOut = all.map(\.bytesOutPerSecond).max() ?? 0
    }
}

#Preview {
    ActivityView()
        .appEnvironment(AppEnvironment.shared)
        .frame(width: 900, height: 700)
}
