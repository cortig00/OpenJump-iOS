import Foundation

/// Clip window for video export (Slice 10A, spec API): a
/// `[startUs, endUs]` source window clamped into `[0, durationUs]` with
/// minimum/maximum duration guards and relative-PTS rebasing. Inverted,
/// empty or out-of-domain windows are rejected (nil), never repaired
/// silently beyond clamping to the container bounds.
public struct VideoExportClipRange: Equatable, Sendable {
    public let startUs: Int64
    public let endUs: Int64

    public static let minDurationUs: Int64 = 500_000
    public static let maxDurationUs: Int64 = 180_000_000

    public var durationUs: Int64 { endUs - startUs }

    /// Clamps both bounds into `[0, durationUs]`; returns nil when the
    /// clamped window is empty/inverted, shorter than the minimum, or the
    /// source duration itself is not positive.
    public init?(startUs: Int64, endUs: Int64, durationUs: Int64) {
        guard durationUs > 0 else { return nil }
        let clampedStart = min(max(startUs, 0), durationUs)
        let clampedEnd = min(max(endUs, 0), durationUs)
        guard clampedEnd > clampedStart else { return nil }
        let span = clampedEnd - clampedStart
        guard span >= Self.minDurationUs, span <= Self.maxDurationUs else { return nil }
        self.startUs = clampedStart
        self.endUs = clampedEnd
    }

    /// Direct init for already-validated windows (frame-resolved ranges).
    public init(validatedStartUs: Int64, validatedEndUs: Int64) {
        precondition(validatedEndUs > validatedStartUs && validatedStartUs >= 0)
        self.startUs = validatedStartUs
        self.endUs = validatedEndUs
    }

    /// Rebases a source PTS onto the clip timeline (0 at clip start).
    /// Values before the clip clamp to 0; values after the clip clamp to
    /// the clip duration so overlays never extrapolate past the cut.
    public func relativeTimeUs(_ sourcePtsUs: Int64) -> Int64 {
        min(max(sourcePtsUs - startUs, 0), durationUs)
    }

    public func contains(_ sourcePtsUs: Int64) -> Bool {
        sourcePtsUs >= startUs && sourcePtsUs < endUs
    }
}

/// Frame-resolved clip range (Kotlin `VideoExportClipRange` semantics):
/// inclusive frame indices resolved onto a real `VideoFrameIndex`.
public struct VideoExportFrameRange: Equatable, Sendable {
    public let firstFrameIndex: Int
    public let lastFrameIndex: Int
    public let repNumber: Int
    public let mcvMps: Double

    public var frameCount: Int { lastFrameIndex - firstFrameIndex + 1 }
}

/// One VALID repetition candidate for a "best rep" clipped export.
public struct VideoExportRepClipSelection: Equatable, Sendable {
    public let repNumber: Int
    public let startPtsUs: Int64
    public let endPtsUs: Int64
    public let mcvMps: Double?

    public init(repNumber: Int, startPtsUs: Int64, endPtsUs: Int64, mcvMps: Double?) {
        self.repNumber = repNumber; self.startPtsUs = startPtsUs
        self.endPtsUs = endPtsUs; self.mcvMps = mcvMps
    }

    var eligibleMcv: Double? {
        mcvMps.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }
}

/// Best-repetition / jump-event clip resolution (Kotlin
/// `VideoExportClipSelector` port): padding snapped outward to real
/// frames, whole-video ranges rejected instead of silently exporting
/// the full video unclipped.
public enum VideoExportClipSelector {
    public static let preRollUs: Int64 = 300_000
    public static let postRollUs: Int64 = 250_000
    public static let jumpPreRollUs: Int64 = 1_000_000
    public static let jumpPostRollUs: Int64 = 1_000_000
    public static let minClipFrames = 2

    /// Highest MCV among eligible repetitions; earlier repNumber wins ties.
    public static func bestRep(_ repetitions: [VideoExportRepClipSelection]) -> VideoExportRepClipSelection? {
        var best: VideoExportRepClipSelection?
        for candidate in repetitions.sorted(by: { $0.repNumber < $1.repNumber }) {
            guard let mcv = candidate.eligibleMcv else { continue }
            if best == nil || mcv > (best!.eligibleMcv ?? -.infinity) {
                best = candidate
            }
        }
        return best
    }

    public static func resolve(
        index: VideoFrameIndex, selection: VideoExportRepClipSelection
    ) -> VideoExportFrameRange? {
        guard let mcv = selection.eligibleMcv, index.frameTimesUs.count >= minClipFrames else { return nil }
        let startPts = index.frameTimesUs[index.indexOfNearest(timeUs: selection.startPtsUs)]
        let endPts = index.frameTimesUs[index.indexOfNearest(timeUs: selection.endPtsUs)]
        guard endPts >= startPts else { return nil }
        return paddedRange(
            index: index, startPtsUs: startPts, endPtsUs: endPts,
            preRollUs: preRollUs, postRollUs: postRollUs,
            repNumber: selection.repNumber, mcvMps: mcv
        )
    }

    public static func resolveJumpClip(
        index: VideoFrameIndex, firstEventPtsUs: Int64, lastEventPtsUs: Int64
    ) -> VideoExportFrameRange? {
        guard index.frameTimesUs.count >= minClipFrames else { return nil }
        let lo = min(firstEventPtsUs, lastEventPtsUs)
        let hi = max(firstEventPtsUs, lastEventPtsUs)
        let startPts = index.frameTimesUs[index.indexOfNearest(timeUs: lo)]
        let endPts = index.frameTimesUs[index.indexOfNearest(timeUs: hi)]
        return paddedRange(
            index: index, startPtsUs: startPts, endPtsUs: endPts,
            preRollUs: jumpPreRollUs, postRollUs: jumpPostRollUs,
            repNumber: 0, mcvMps: 0.0
        )
    }

    public static func resolveTrackedRange(
        index: VideoFrameIndex, firstFrameIndex: Int, lastFrameIndex: Int
    ) -> VideoExportFrameRange? {
        let count = index.frameTimesUs.count
        guard count >= minClipFrames else { return nil }
        let first = min(max(firstFrameIndex, 0), count - 1)
        let last = min(max(lastFrameIndex, first), count - 1)
        guard last - first + 1 >= minClipFrames else { return nil }
        guard !(first == 0 && last == count - 1) else { return nil }
        return VideoExportFrameRange(firstFrameIndex: first, lastFrameIndex: last, repNumber: 0, mcvMps: 0.0)
    }

    private static func paddedRange(
        index: VideoFrameIndex, startPtsUs: Int64, endPtsUs: Int64,
        preRollUs: Int64, postRollUs: Int64, repNumber: Int, mcvMps: Double
    ) -> VideoExportFrameRange? {
        let times = index.frameTimesUs
        guard !times.isEmpty else { return nil }
        let paddedStart = max(startPtsUs - preRollUs, times[0])
        let paddedEnd = min(endPtsUs + postRollUs, times[times.count - 1])
        guard let first = times.firstIndex(where: { $0 >= paddedStart }),
              let last = times.lastIndex(where: { $0 <= paddedEnd }) else { return nil }
        guard last - first + 1 >= minClipFrames else { return nil }
        guard !(first == 0 && last == times.count - 1) else { return nil }
        return VideoExportFrameRange(
            firstFrameIndex: first, lastFrameIndex: last, repNumber: repNumber, mcvMps: mcvMps)
    }

    /// Source PTS where the clipped export starts (overlay anchor).
    public static func clipStartPtsUs(index: VideoFrameIndex, range: VideoExportFrameRange) -> Int64 {
        index.frameTimesUs[range.firstFrameIndex]
    }

    /// Exclusive clip end: next real frame, or last frame + median delta.
    public static func clipEndPtsUsExclusive(index: VideoFrameIndex, range: VideoExportFrameRange) -> Int64 {
        if range.lastFrameIndex + 1 < index.frameTimesUs.count {
            return index.frameTimesUs[range.lastFrameIndex + 1]
        }
        return index.frameTimesUs[range.lastFrameIndex]
            + max(index.temporalContinuity.medianDeltaUs, 0)
    }
}
