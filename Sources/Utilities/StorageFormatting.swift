import Foundation

/// Formats storage sizes in decimal (GB, like Finder) or binary (GiB) units, either scaling
/// automatically or always in gigabytes. Numbers are locale-aware; unit labels are localizable.
nonisolated struct StorageFormatter: Sendable, Hashable {
    var base: StorageUnitBase = .decimal
    var scale: StorageUnitScale = .automatic

    struct Parts: Sendable, Hashable {
        let value: String
        let unit: String
    }

    private var multiplier: Double { base == .binary ? 1024 : 1000 }

    private var unitLabels: [String] {
        switch base {
        case .decimal:
            [
                String(localized: "bytes", comment: "Storage unit"),
                String(localized: "KB", comment: "Storage unit: kilobytes (1000)"),
                String(localized: "MB", comment: "Storage unit: megabytes (1000²)"),
                String(localized: "GB", comment: "Storage unit: gigabytes (1000³)"),
                String(localized: "TB", comment: "Storage unit: terabytes (1000⁴)"),
                String(localized: "PB", comment: "Storage unit: petabytes (1000⁵)"),
            ]
        case .binary:
            [
                String(localized: "bytes", comment: "Storage unit"),
                String(localized: "KiB", comment: "Storage unit: kibibytes (1024)"),
                String(localized: "MiB", comment: "Storage unit: mebibytes (1024²)"),
                String(localized: "GiB", comment: "Storage unit: gibibytes (1024³)"),
                String(localized: "TiB", comment: "Storage unit: tebibytes (1024⁴)"),
                String(localized: "PiB", comment: "Storage unit: pebibytes (1024⁵)"),
            ]
        }
    }

    func parts(_ bytes: Int64) -> Parts {
        let labels = unitLabels
        let magnitude = Double(bytes.magnitude)
        let sign: Double = bytes < 0 ? -1 : 1

        var step: Int
        if scale == .gigabytes, magnitude >= pow(multiplier, 2) {
            step = 3
        } else {
            step = 0
            var scaled = magnitude
            // Move up a unit at 1000 even for binary units, so values never need four integer
            // digits ("0.98 GiB" rather than "1,002.7 MiB").
            while scaled >= 1000, step < labels.count - 1 {
                scaled /= multiplier
                step += 1
            }
            if scale == .gigabytes { step = min(step, 3) }
        }

        let scaled = magnitude / pow(multiplier, Double(step))
        // Bytes and kilobytes are whole numbers; larger units get one or two decimals.
        let fractionDigits = step <= 1 ? 0 : (scaled < 10 ? 2 : 1)
        let value = (sign * scaled).formatted(.number.precision(.fractionLength(fractionDigits)))
        return Parts(value: value, unit: labels[step])
    }

    func string(_ bytes: Int64) -> String {
        let parts = parts(bytes)
        return String(localized: "\(parts.value) \(parts.unit)", comment: "Storage size: value then unit, e.g. '12.4 GB'")
    }

    func string(_ bytes: UInt64) -> String {
        string(Int64(clamping: bytes))
    }

    func string(_ bytes: Double) -> String {
        string(Int64(bytes.isFinite ? bytes : 0))
    }

    /// A signed change, e.g. "+1.2 GB" or "−300 MB".
    func change(_ bytes: Int64) -> String {
        let magnitude = string(Int64(bytes.magnitude))
        if bytes > 0 {
            return String(localized: "+\(magnitude)", comment: "Storage increase, e.g. '+1.2 GB'")
        } else if bytes < 0 {
            return String(localized: "−\(magnitude)", comment: "Storage decrease, e.g. '−300 MB'")
        }
        return magnitude
    }

    /// A short description of the units in use, for captions.
    var unitDescription: String {
        switch base {
        case .decimal: String(localized: "Sizes in decimal units (1 GB = 1,000,000,000 bytes).", comment: "Storage unit caption")
        case .binary: String(localized: "Sizes in binary units (1 GiB = 1,073,741,824 bytes).", comment: "Storage unit caption")
        }
    }
}

extension Int64 {
    /// A fraction of `total`, or 0 when `total` isn't positive.
    nonisolated func fraction(of total: Int64) -> Double {
        total > 0 ? Double(self) / Double(total) : 0
    }
}
