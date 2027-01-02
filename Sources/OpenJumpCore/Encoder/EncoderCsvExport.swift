import Foundation

/// Stored-sample CSV export (Slice 9B), ported from Kotlin
/// `EncoderSamplesCsvWriter`: fixed public header contract, one row per
/// stored sample in ordinal order, no resampling/reconstruction, missing
/// values as empty cells (never zero-filled), RFC4180 quoting with the
/// shared formula-injection hardening (`AppleDataExport.csvText`).
/// A non-finite numeric anywhere fails the whole export (preflight).
public enum EncoderCsvExport {
    public static let header: [String] = [
        "ordinal", "frame_index", "source_pts_us", "physical_time_us",
        "raw_pixel_x", "raw_pixel_y", "smoothed_metric_x_m", "smoothed_metric_y_m",
        "velocity_x_mps", "velocity_y_mps", "confidence", "tracking_status",
        "observation_kind", "fit_residual_m", "gap_before_us",
    ]

    public static func write(samples: [EncoderSample]) throws -> String {
        guard !samples.isEmpty else {
            throw EncoderInputError("There are no stored samples to export.")
        }
        for sample in samples {
            for value in [sample.rawPixelPoint?.x, sample.rawPixelPoint?.y,
                          sample.smoothedMetricPoint?.x, sample.smoothedMetricPoint?.y,
                          sample.velocityXMps, sample.velocityYMps,
                          sample.confidence, sample.fitResidualM] {
                if let value, !value.isFinite {
                    throw EncoderInputError("CSV value must be finite")
                }
            }
        }
        var out = header.map(AppleDataExport.csvText).joined(separator: ",") + "\r\n"
        for sample in samples.sorted(by: { $0.ordinal < $1.ordinal }) {
            out += row(sample) + "\r\n"
        }
        return out
    }

    private static func row(_ sample: EncoderSample) -> String {
        let cells: [String] = [
            String(sample.ordinal),
            String(sample.frameIndex),
            String(sample.sourcePtsUs),
            sample.physicalTimeUs.map(String.init) ?? "",
            sample.rawPixelPoint.map { number($0.x) } ?? "",
            sample.rawPixelPoint.map { number($0.y) } ?? "",
            sample.smoothedMetricPoint.map { number($0.x) } ?? "",
            sample.smoothedMetricPoint.map { number($0.y) } ?? "",
            sample.velocityXMps.map(number) ?? "",
            sample.velocityYMps.map(number) ?? "",
            number(sample.confidence),
            AppleDataExport.csvText(csvStatusName(sample.trackingStatus)),
            AppleDataExport.csvText(sample.observationKind.rawValue),
            sample.fitResidualM.map(number) ?? "",
            sample.gapBeforeUs.map(String.init) ?? "",
        ]
        return cells.joined(separator: ",")
    }

    private static func number(_ value: Double) -> String {
        String(value)
    }

    /// Kotlin `TrackingStatus` names (TRACKING/UNCERTAIN/LOST); the Swift
    /// tracker's REANCHORED is a measured tracking state.
    public static func csvStatusName(_ status: TrackingStatus) -> String {
        switch status {
        case .tracked, .reanchored: return "TRACKING"
        case .uncertain: return "UNCERTAIN"
        case .lost: return "LOST"
        }
    }

    public static func parseCsvStatusName(_ name: String) -> TrackingStatus? {
        switch name {
        case "TRACKING": return .tracked
        case "UNCERTAIN": return .uncertain
        case "LOST": return .lost
        default: return nil
        }
    }
}
