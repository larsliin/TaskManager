import Foundation

/// Formats throughput values with automatic unit scaling (KB/s → TB/s, or Kbps → Tbps).
///
/// The smallest unit is kilo (KB/s, Kbps): small rates read "0.3 KB/s" rather than "300 B/s",
/// which keeps the label length steady as traffic fluctuates around idle.
/// Numbers use the current locale's decimal separator; unit labels are localizable.
nonisolated struct RateFormatter: Sendable {
    var unit: SpeedUnit = .bytes
    /// Fraction digits shown for every value.
    var precision: Int = 1

    struct Parts: Sendable, Hashable {
        let value: String
        let unit: String
    }

    func parts(_ bytesPerSecond: Double) -> Parts {
        let safeValue = bytesPerSecond.isFinite ? max(bytesPerSecond, 0) : 0
        let base = unit == .bits ? safeValue * 8 : safeValue
        let labels = unitLabels

        // Start at kilo; there is no base-unit (B/s, bps) step.
        var scaled = base / 1000
        var step = 0
        while scaled >= 1000, step < labels.count - 1 {
            scaled /= 1000
            step += 1
        }

        // Rounding can push "999.95" to "1000.0"; move up a unit instead.
        let rounded = (scaled * pow(10, Double(precision))).rounded() / pow(10, Double(precision))
        if rounded >= 1000, step < labels.count - 1 {
            scaled = rounded / 1000
            step += 1
        }

        let number = scaled.formatted(.number.precision(.fractionLength(precision)).grouping(.never))
        return Parts(value: number, unit: labels[step])
    }

    func string(_ bytesPerSecond: Double) -> String {
        let parts = parts(bytesPerSecond)
        return String(localized: "\(parts.value) \(parts.unit)", comment: "Data rate: value then unit, e.g. '1.2 MB/s'")
    }

    /// A string as wide as the widest value this formatter can produce, for layout reservation.
    var widestSample: String {
        let widestUnit = unitLabels.max { $0.count < $1.count } ?? ""
        return "\(widestValue) \(widestUnit)"
    }

    /// A number as wide as the widest value `parts(_:)` can produce (with monospaced digits),
    /// using the current locale's decimal separator.
    var widestValue: String {
        888.0.formatted(.number.precision(.fractionLength(precision)).grouping(.never))
    }

    /// Every unit label this formatter can produce, e.g. for reserving the widest one's width.
    var unitLabels: [String] {
        unit == .bits ? Self.bitLabels : Self.byteLabels
    }

    private static let byteLabels = [
        String(localized: "KB/s", comment: "Unit: kilobytes per second"),
        String(localized: "MB/s", comment: "Unit: megabytes per second"),
        String(localized: "GB/s", comment: "Unit: gigabytes per second"),
        String(localized: "TB/s", comment: "Unit: terabytes per second"),
    ]

    private static let bitLabels = [
        String(localized: "Kbps", comment: "Unit: kilobits per second"),
        String(localized: "Mbps", comment: "Unit: megabits per second"),
        String(localized: "Gbps", comment: "Unit: gigabits per second"),
        String(localized: "Tbps", comment: "Unit: terabits per second"),
    ]
}

extension BinaryInteger {
    /// Locale-aware byte count, e.g. "1.2 GB".
    nonisolated var formattedBytes: String {
        Int64(clamping: self).formatted(.byteCount(style: .decimal, spellsOutZero: false))
    }
}

extension UInt64 {
    /// Link speed in bits per second, e.g. "1 Gbps".
    nonisolated var formattedLinkSpeed: String {
        RateFormatter(unit: .bits, precision: 0).string(Double(self) / 8)
    }
}

extension TimeInterval {
    /// Compact elapsed time, e.g. "2h 14m".
    nonisolated var formattedElapsed: String {
        let seconds = Swift.max(self, 0)
        let units: NSCalendar.Unit = seconds >= 86_400 ? [.day, .hour] : seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = units
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter.string(from: seconds) ?? ""
    }
}

extension Double {
    /// Locale-aware percentage of a fraction, e.g. 0.237 → "23.7 %" (or "23,7 %").
    nonisolated func formattedPercent(fractionDigits: Int = 0) -> String {
        let safe = isFinite ? Swift.max(self, 0) : 0
        return safe.formatted(.percent.precision(.fractionLength(fractionDigits)))
    }
}

/// Splits a utilization fraction into number and unit for large readouts (e.g. "23" + "%").
nonisolated enum PercentParts {
    static let unit = String(localized: "%", comment: "Percent sign shown after a large utilization value")
    /// As wide as the widest value (with monospaced digits).
    static var widestValue: String { 100.formatted(.number.grouping(.never)) }

    static func parts(_ fraction: Double) -> RateFormatter.Parts {
        let safe = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        let value = (safe * 100).rounded().formatted(.number.precision(.fractionLength(0)).grouping(.never))
        return RateFormatter.Parts(value: value, unit: unit)
    }
}

/// Splits a byte count into number and unit for large readouts (e.g. "831.5" + "MB"), using the
/// locale's own byte-count formatting.
nonisolated enum ByteCountParts {
    static func parts(_ bytes: Int64) -> RateFormatter.Parts {
        let attributed = bytes.formatted(.byteCount(style: .decimal, spellsOutZero: false).attributed)
        var value = ""
        var unit = ""
        for run in attributed.runs {
            let text = String(attributed[run.range].characters)
            switch run.byteCount {
            case .value?: value += text
            case .unit?: unit += text
            default: break
            }
        }
        // Fall back to the whole string if the formatter didn't attribute its parts.
        guard !value.isEmpty else { return RateFormatter.Parts(value: bytes.formattedBytes, unit: "") }
        return RateFormatter.Parts(value: value, unit: unit)
    }

    /// The current value and unit, as a width reservation for `MetricReadout`.
    static func reservation(_ bytes: Int64) -> (value: String, units: [String]) {
        let parts = parts(bytes)
        return (parts.value, [parts.unit])
    }
}
