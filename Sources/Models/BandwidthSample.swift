import Foundation

/// Throughput measured over one sampling period (or the average of several, once aggregated).
nonisolated struct BandwidthSample: TimeSeriesSample, Hashable {
    /// End of the measured period.
    let date: Date
    /// Download rate in bytes per second.
    let bytesInPerSecond: Double
    /// Upload rate in bytes per second.
    let bytesOutPerSecond: Double

    var id: Date { date }

    static func zero(at date: Date) -> BandwidthSample {
        BandwidthSample(date: date, bytesInPerSecond: 0, bytesOutPerSecond: 0)
    }

    static func average(of samples: ArraySlice<BandwidthSample>, at date: Date) -> BandwidthSample {
        let count = Double(samples.count)
        return BandwidthSample(
            date: date,
            bytesInPerSecond: samples.reduce(0) { $0 + $1.bytesInPerSecond } / count,
            bytesOutPerSecond: samples.reduce(0) { $0 + $1.bytesOutPerSecond } / count
        )
    }
}
