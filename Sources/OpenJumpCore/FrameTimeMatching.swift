import Foundation

/// Timing tolerance helpers for matching video frames requested with rounded
/// microsecond PTS values against AVFoundation's native CMTime actual times.
///
/// Canonical frame timestamps are rounded to microseconds (±0.5 µs from the
/// native sample time), so comparing a requested µs CMTime for exact equality
/// with an `AVAssetImageGenerator` actual CMTime fails whenever the track
/// timescale does not divide 1,000,000 (600, 15360, 24000, 30000, …). A small
/// tolerance accepts the native rounding while staying far below one frame at
/// high frame rates (1 ms vs 2.08 ms at 480 fps).
public enum FrameTimeMatching {
    /// 1 ms: exceeds µs-rounding error by ~1000× and stays below half a frame
    /// at 480 fps (2.08 ms) and one frame at 240 fps (4.17 ms).
    public static let shareKeyPhotoToleranceUs: Int64 = 1_000

    /// 1 µs offset applied to the request time for AVAssetImageGenerator.
    /// The generator selects the frame covering the requested time
    /// (at-or-before), so a mark rounded DOWN by <1 µs falls inside the
    /// previous frame's interval and yields the wrong frame even with a small
    /// tolerance window (observed on iPhone XR / iOS 16.0.2: mark 683333 µs
    /// returned 666667 µs). Requesting mark + 1 µs places the request inside
    /// the intended frame's presentation interval; it remains far below one
    /// frame duration at any supported capture rate.
    public static let shareKeyPhotoRequestOffsetUs: Int64 = 1

    /// Returns the CMTime microsecond request for a canonical rounded mark,
    /// or nil when the mark is negative or the offset would overflow.
    public static func keyPhotoRequestUs(forMarkUs markUs: Int64) -> Int64? {
        guard markUs >= 0, markUs <= Int64.max - shareKeyPhotoRequestOffsetUs else { return nil }
        return markUs + shareKeyPhotoRequestOffsetUs
    }

    /// Absolute tolerance match; negative inputs or tolerance are rejected.
    /// Difference is computed without overflow (non-negative operands).
    public static func matches(
        actualUs: Int64,
        requestedUs: Int64,
        toleranceUs: Int64 = shareKeyPhotoToleranceUs
    ) -> Bool {
        guard actualUs >= 0, requestedUs >= 0, toleranceUs >= 0 else { return false }
        let difference = actualUs >= requestedUs
            ? actualUs - requestedUs
            : requestedUs - actualUs
        return difference <= toleranceUs
    }
}
