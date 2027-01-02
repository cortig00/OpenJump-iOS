import Foundation

/// Pre-calibration trim draft holding frame indices (ported from Android 1.6
/// `EncoderTrackingRange.kt`).
public struct EncoderTrimDraft: Equatable, Sendable {
    public var startFrameIndex: Int
    public var endFrameIndex: Int?

    public init(startFrameIndex: Int = 0, endFrameIndex: Int? = nil) {
        self.startFrameIndex = startFrameIndex
        self.endFrameIndex = endFrameIndex
    }
}

/// Resolved tracking window over indexed canonical frame timestamps.
public struct EncoderTrackingRange: Equatable, Sendable {
    public let startFrameIndex: Int
    public let endFrameIndex: Int
    public let lastFrameIndex: Int
    public let startPtsUs: Int64
    public let endPtsUs: Int64
    public let customEnd: Bool

    public init(
        startFrameIndex: Int, endFrameIndex: Int, lastFrameIndex: Int,
        startPtsUs: Int64, endPtsUs: Int64, customEnd: Bool
    ) {
        self.startFrameIndex = startFrameIndex
        self.endFrameIndex = endFrameIndex
        self.lastFrameIndex = lastFrameIndex
        self.startPtsUs = startPtsUs
        self.endPtsUs = endPtsUs
        self.customEnd = customEnd
    }

    public var customStart: Bool { startFrameIndex > 0 }
    public var isTrimmed: Bool { customStart || customEnd }
    public var durationUs: Int64 { max(endPtsUs - startPtsUs, 0) }
}

public enum EncoderTrackingRangePolicy {
    /// Resolves a pre-calibration trim draft against indexed frame timestamps.
    /// Returns nil for empty or single-frame videos.
    public static func resolvePreCalibration(
        draft: EncoderTrimDraft,
        frameTimesUs: [Int64]?
    ) -> EncoderTrackingRange? {
        guard let times = frameTimesUs, times.count >= 2 else { return nil }
        let last = times.count - 1
        let start = min(max(draft.startFrameIndex, 0), last - 1)
        let customEnd: Bool
        let end: Int
        if let requestedEnd = draft.endFrameIndex, requestedEnd > start, requestedEnd < last {
            customEnd = true
            end = requestedEnd
        } else {
            customEnd = false
            end = last
        }
        guard end > start else { return nil }
        return EncoderTrackingRange(
            startFrameIndex: start,
            endFrameIndex: end,
            lastFrameIndex: last,
            startPtsUs: times[start],
            endPtsUs: times[end],
            customEnd: customEnd
        )
    }

    /// Resolves a ready tracking window given seed and optional end frame index.
    public static func resolve(
        seedFrameIndex: Int?,
        endFrameIndex: Int?,
        frameTimesUs: [Int64]?
    ) -> EncoderTrackingRange? {
        guard let times = frameTimesUs, !times.isEmpty,
              let seed = seedFrameIndex,
              seed >= 0, seed < times.count else { return nil }
        let last = times.count - 1
        let custom: Bool
        let end: Int
        if let requestedEnd = endFrameIndex, requestedEnd > seed, requestedEnd <= last {
            custom = requestedEnd < last
            end = requestedEnd
        } else {
            custom = false
            end = last
        }
        guard end > seed else { return nil }
        return EncoderTrackingRange(
            startFrameIndex: seed,
            endFrameIndex: end,
            lastFrameIndex: last,
            startPtsUs: times[seed],
            endPtsUs: times[end],
            customEnd: custom
        )
    }

    /// Guard for automatic plate re-lock when moving the start frame: accepts
    /// only detections within ±35% of the calibrated plate diameter and
    /// confidence >= 0.40.
    public static func isAutoRelockPlateConsistent(
        detectedDiameterPx: Double,
        referenceDiameterPx: Double?,
        confidence: Double
    ) -> Bool {
        guard detectedDiameterPx.isFinite, detectedDiameterPx > 0,
              confidence.isFinite, confidence >= 0.40 else { return false }
        guard let ref = referenceDiameterPx, ref.isFinite, ref > 0 else { return true }
        let ratio = detectedDiameterPx / ref
        return (0.65...1.35).contains(ratio)
    }
}
