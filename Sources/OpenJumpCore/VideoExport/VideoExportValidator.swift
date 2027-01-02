import Foundation

/// Pre-export validation (Slice 10A spec): H.264-friendly even dimensions
/// capped at a 1920 px long edge, duration ≤ 180 s, sane fps, plus
/// bitrate/size estimation for the export budget. (Kotlin additionally
/// post-validates encoded files; the spec-scoped validator here runs
/// before encoding, which is what the studio UI needs.)
public enum VideoExportValidationError: Error, Equatable, Sendable {
    case invalidDimensions
    case invalidFps
    case durationTooLong
    case durationTooShort
    case invalidDuration
}

public enum VideoExportValidator {
    public static let maxLongEdgePx = 1920
    public static let maxDurationUs: Int64 = 180_000_000
    public static let minDurationUs: Int64 = VideoExportClipRange.minDurationUs
    public static let maxFps = 480.0

    /// Scales down (preserving aspect) so the long edge ≤ maxLongEdgePx,
    /// then floors both sides to even numbers ≥ 2 (H.264 requirement).
    public static func evenDimensions(width: Int, height: Int, maxLongEdge: Int = maxLongEdgePx) -> (width: Int, height: Int) {
        let w = max(width, 1)
        let h = max(height, 1)
        let longEdge = max(w, h)
        let scale = longEdge > maxLongEdge ? Double(maxLongEdge) / Double(longEdge) : 1.0
        let scaledW = max(2, Int((Double(w) * scale).rounded(.down)))
        let scaledH = max(2, Int((Double(h) * scale).rounded(.down)))
        return (evenDown(scaledW), evenDown(scaledH))
    }

    private static func evenDown(_ value: Int) -> Int {
        let even = value - (value % 2)
        return max(even, 2)
    }

    public static func validate(width: Int, height: Int, fps: Double, durationUs: Int64) throws {
        guard width > 0, height > 0 else { throw VideoExportValidationError.invalidDimensions }
        guard fps.isFinite, fps > 0, fps <= maxFps else { throw VideoExportValidationError.invalidFps }
        guard durationUs > 0 else { throw VideoExportValidationError.invalidDuration }
        guard durationUs <= maxDurationUs else { throw VideoExportValidationError.durationTooLong }
        guard durationUs >= minDurationUs else { throw VideoExportValidationError.durationTooShort }
    }

    /// Conservative H.264 bitrate estimate: 0.20 bits per pixel per frame
    /// for high-motion sports video, clamped to a delivery-safe range.
    public static func estimatedBitrateBps(width: Int, height: Int, fps: Double) -> Int64 {
        let bitsPerPixelFrame = 0.20
        let raw = Double(max(width, 0)) * Double(max(height, 0)) * max(fps, 0) * bitsPerPixelFrame
        let clamped = min(max(raw, 500_000), 40_000_000)
        return Int64(clamped.rounded())
    }

    /// Estimated maximum output size in bytes (bitrate × duration + 10%
    /// container overhead), used as the export budget guard.
    public static func estimatedMaxBytes(width: Int, height: Int, fps: Double, durationUs: Int64) -> Int64 {
        let bitrate = estimatedBitrateBps(width: width, height: height, fps: fps)
        let seconds = Double(max(durationUs, 0)) / 1_000_000.0
        return Int64((Double(bitrate) * seconds / 8.0 * 1.10).rounded())
    }
}
