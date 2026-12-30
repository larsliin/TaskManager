import Foundation

/// A dated measurement in a live history (`BandwidthSample`, `CPUSample`).
nonisolated protocol TimeSeriesSample: Sendable, Identifiable {
    /// End of the measured period.
    var date: Date { get }
    /// A sample with every value zero.
    static func zero(at date: Date) -> Self
    /// The component-wise mean of `samples` (never empty), dated `date`.
    static func average(of samples: ArraySlice<Self>, at date: Date) -> Self
}

extension Array where Element: TimeSeriesSample {
    /// Averages samples into fixed-width time buckets so charts never draw more points than needed.
    ///
    /// - Parameters:
    ///   - range: The time window to keep. Samples outside it are dropped, except the last
    ///     sample before the window, which is kept as a leading anchor so the line continues
    ///     past the chart's left edge instead of dropping to zero there.
    ///   - maxPoints: Upper bound on the number of returned points (excluding the anchor).
    nonisolated func downsampled(in range: ClosedRange<Date>, maxPoints: Int) -> [Element] {
        let leading = last { $0.date < range.lowerBound }.map { [$0] } ?? []
        let visible = filter { range.contains($0.date) }
        guard visible.count > maxPoints, maxPoints > 0 else { return leading + visible }

        let bucketWidth = range.upperBound.timeIntervalSince(range.lowerBound) / Double(maxPoints)
        func bucket(_ sample: Element) -> Int {
            Int(sample.date.timeIntervalSince(range.lowerBound) / bucketWidth)
        }

        var result: [Element] = []
        result.reserveCapacity(maxPoints)
        var start = visible.startIndex
        while start < visible.endIndex {
            let index = bucket(visible[start])
            let end = visible[start...].firstIndex { bucket($0) != index } ?? visible.endIndex
            let members = visible[start..<end]
            result.append(.average(of: members, at: members.last?.date ?? range.lowerBound))
            start = end
        }
        return leading + result
    }

    /// Drops samples older than `cutoff`. Trims in batches (once a minute's worth is stale)
    /// so the array isn't shifted on every append.
    nonisolated mutating func trimHistory(before cutoff: Date) {
        guard let first, first.date < cutoff.addingTimeInterval(-60) else { return }
        removeSubrange(..<(firstIndex { $0.date >= cutoff } ?? endIndex))
    }
}
