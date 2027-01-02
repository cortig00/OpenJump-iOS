import Foundation

/// Typed failures for `VideoFrameIndex` construction. External container
/// data must never reach a `fatalError`/`precondition`: every invalid index
/// fails closed with one of these cases.
public enum VideoFrameIndexError: Error, Equatable, Sendable {
    case emptyFrameTimes
    case tooManyFrames
    case unorderedOrDuplicateFrameTimes
    case invalidDimensions
    case invalidRotation
    case invalidNominalFrameRate
    case invalidMetadataCaptureFrameRate
    case invalidAverageBitrate
    case negativeMaxBackwardPtsSpan
    case frameMismatch
    case invalidSubRange
}

/// Fixed resource envelope for video metadata. Pure Swift port of the
/// Android `VideoFrameSafety` limits used by `VideoFrameIndex`.
public enum VideoFrameSafety {
    public static let maxFrameCount = 250_000
    public static let maxDimension = 16_384
    public static let maxFrameArea: Int64 = 12_000_000

    /// Validates dimensions and returns their exact area. Throws
    /// `VideoFrameIndexError.invalidDimensions` for non-positive or
    /// oversized dimensions — including any width×height that would
    /// overflow.
    public static func checkedArea(width: Int, height: Int) throws -> Int64 {
        guard (1...maxDimension).contains(width), (1...maxDimension).contains(height) else {
            throw VideoFrameIndexError.invalidDimensions
        }
        let (area, overflow) = Int64(width).multipliedReportingOverflow(by: Int64(height))
        guard !overflow, area <= maxFrameArea else {
            throw VideoFrameIndexError.invalidDimensions
        }
        return area
    }
}

/// Continuity observed exclusively in PTS. A gap exceeds twice the median
/// delta: it does not invalidate calculations (which keep using real PTS),
/// but warns that the recording did not deliver a continuous cadence.
public struct TemporalContinuity: Equatable, Sendable {
    public let medianDeltaUs: Int64
    public let gapThresholdUs: Int64
    public let gapCount: Int
    public let largestGapUs: Int64

    public var hasGaps: Bool { gapCount > 0 }

    public init(medianDeltaUs: Int64, gapThresholdUs: Int64, gapCount: Int, largestGapUs: Int64) {
        self.medianDeltaUs = medianDeltaUs
        self.gapThresholdUs = gapThresholdUs
        self.gapCount = gapCount
        self.largestGapUs = largestGapUs
    }
}

/// Frame index of a video based on the **real presentation timestamps** of
/// every sample. It never depends on a nominal FPS: measurement always uses
/// these timestamps. Pure Swift port of the Android `VideoFrameIndex`
/// model (the Android-only extractor tiers and color metadata are out of
/// scope for this Foundation-only core type).
public struct VideoFrameIndex: Equatable, Sendable {
    public static let maxFrameCount = VideoFrameSafety.maxFrameCount

    /// Presentation timestamps (µs), strictly ascending, no duplicates.
    public let frameTimesUs: [Int64]
    public let durationUs: Int64
    public let width: Int
    public let height: Int
    public let rotationDegrees: Int
    public let mimeType: String?
    /// FPS declared by the track. Informational only; never replaces PTS.
    public let nominalFrameRate: Double?
    /// Original capture FPS exposed by the container, when present.
    public let metadataCaptureFrameRate: Double?
    /// Average bitrate declared by the track; informational only.
    public let averageBitrate: Int?
    public let hasAudio: Bool
    /// Largest backward displacement between decode order and presentation
    /// order (the reorder window of B-frames), in µs. Zero when the
    /// container already delivers PTS in presentation order.
    public let maxBackwardPtsSpanUs: Int64
    /// PTS continuity, computed once at construction from the sorted deltas.
    public let temporalContinuity: TemporalContinuity
    /// Media timescale (ticks per second) of the source track when the
    /// indexer knows it (MP4 `mdhd`); nil for indices built from already
    /// scaled µs values. Lets callers reconstruct exact CMTimes: a ptsUs
    /// value maps losslessly back to ticks iff `1_000_000 % mediaTimescale
    /// == 0` (or the value is an exact multiple of the µs-per-tick step).
    public let mediaTimescale: Int64?
    /// Exact presentation timestamps in native `mediaTimescale` ticks,
    /// strictly ascending and aligned 1:1 with `frameTimesUs`. Nil when
    /// unavailable or when multi-segment cross-timescale edit lists prevent
    /// exact single-timescale tick representation.
    public let frameTimesTicks: [Int64]?

    public init(
        frameTimesUs: [Int64],
        durationUs: Int64,
        width: Int,
        height: Int,
        rotationDegrees: Int,
        mimeType: String? = nil,
        nominalFrameRate: Double? = nil,
        metadataCaptureFrameRate: Double? = nil,
        averageBitrate: Int? = nil,
        hasAudio: Bool = false,
        maxBackwardPtsSpanUs: Int64 = 0,
        mediaTimescale: Int64? = nil,
        frameTimesTicks: [Int64]? = nil
    ) throws {
        guard maxBackwardPtsSpanUs >= 0 else {
            throw VideoFrameIndexError.negativeMaxBackwardPtsSpan
        }
        guard !frameTimesUs.isEmpty else {
            throw VideoFrameIndexError.emptyFrameTimes
        }
        guard frameTimesUs.count <= Self.maxFrameCount else {
            throw VideoFrameIndexError.tooManyFrames
        }
        _ = try VideoFrameSafety.checkedArea(width: width, height: height)
        guard rotationDegrees == 0 || rotationDegrees == 90
            || rotationDegrees == 180 || rotationDegrees == 270 else {
            throw VideoFrameIndexError.invalidRotation
        }
        for index in 1..<frameTimesUs.count {
            let (delta, overflow) = frameTimesUs[index]
                .subtractingReportingOverflow(frameTimesUs[index - 1])
            guard !overflow, delta > 0 else {
                throw VideoFrameIndexError.unorderedOrDuplicateFrameTimes
            }
        }
        if let nominalFrameRate, !(nominalFrameRate.isFinite && nominalFrameRate > 0.0) {
            throw VideoFrameIndexError.invalidNominalFrameRate
        }
        if let metadataCaptureFrameRate,
           !(metadataCaptureFrameRate.isFinite && metadataCaptureFrameRate > 0.0) {
            throw VideoFrameIndexError.invalidMetadataCaptureFrameRate
        }
        if let averageBitrate, averageBitrate <= 0 {
            throw VideoFrameIndexError.invalidAverageBitrate
        }
        if let frameTimesTicks {
            guard frameTimesTicks.count == frameTimesUs.count else {
                throw VideoFrameIndexError.unorderedOrDuplicateFrameTimes
            }
            for index in 1..<frameTimesTicks.count {
                let (delta, overflow) = frameTimesTicks[index]
                    .subtractingReportingOverflow(frameTimesTicks[index - 1])
                guard !overflow, delta > 0 else {
                    throw VideoFrameIndexError.unorderedOrDuplicateFrameTimes
                }
            }
        }

        self.frameTimesUs = frameTimesUs
        self.durationUs = durationUs
        self.width = width
        self.height = height
        self.rotationDegrees = rotationDegrees
        self.mimeType = mimeType
        self.nominalFrameRate = nominalFrameRate
        self.metadataCaptureFrameRate = metadataCaptureFrameRate
        self.averageBitrate = averageBitrate
        self.hasAudio = hasAudio
        self.maxBackwardPtsSpanUs = maxBackwardPtsSpanUs
        self.temporalContinuity = Self.computeContinuity(frameTimesUs: frameTimesUs)
        self.mediaTimescale = mediaTimescale
        self.frameTimesTicks = frameTimesTicks
    }

    public var frameCount: Int { frameTimesUs.count }

    /// Playback duration after removing a non-zero media timeline origin,
    /// when present.
    public var playbackDurationUs: Int64 {
        let firstPtsUs = frameTimesUs[0]
        if firstPtsUs > 0, durationUs >= frameTimesUs[frameTimesUs.count - 1] {
            return max(0, durationUs - firstPtsUs)
        }
        return durationUs
    }

    /// FPS detected from the median PTS delta; information only, never the
    /// source of a measurement.
    public var detectedFps: Int {
        let median = temporalContinuity.medianDeltaUs
        guard median > 0 else { return 0 }
        return Int((1_000_000.0 / Double(median)).rounded())
    }

    /// Adjacent real PTS before an exact indexed frame.
    public func previousPtsUs(frameIndex: Int, ptsUs: Int64) throws -> Int64? {
        guard frameTimesUs.indices.contains(frameIndex), frameTimesUs[frameIndex] == ptsUs else {
            throw VideoFrameIndexError.frameMismatch
        }
        return frameIndex > 0 ? frameTimesUs[frameIndex - 1] : nil
    }

    /// Adjacent real PTS after an exact indexed frame.
    public func nextPtsUs(frameIndex: Int, ptsUs: Int64) throws -> Int64? {
        guard frameTimesUs.indices.contains(frameIndex), frameTimesUs[frameIndex] == ptsUs else {
            throw VideoFrameIndexError.frameMismatch
        }
        return frameIndex + 1 < frameTimesUs.count ? frameTimesUs[frameIndex + 1] : nil
    }

    /// Sub-range `[firstFrameInclusive, lastFrameInclusive]` keeping the
    /// absolute PTS and track metadata. The container duration is recomputed
    /// as the last frame of the range plus one (median) step so that
    /// `playbackDurationUs` is the real span. The original index is never
    /// altered and PTS are never normalised to zero.
    public func subRange(
        firstFrameInclusive: Int,
        lastFrameInclusive: Int
    ) throws -> VideoFrameIndex {
        guard firstFrameInclusive >= 0,
              firstFrameInclusive < frameCount,
              lastFrameInclusive >= firstFrameInclusive,
              lastFrameInclusive < frameCount else {
            throw VideoFrameIndexError.invalidSubRange
        }
        let slice = Array(frameTimesUs[firstFrameInclusive...lastFrameInclusive])
        let stepUs: Int64
        if slice.count >= 2 {
            stepUs = Self.medianDelta(of: slice)
        } else {
            stepUs = max(0, temporalContinuity.medianDeltaUs)
        }
        let (newDuration, overflow) = slice[slice.count - 1].addingReportingOverflow(stepUs)
        guard !overflow else {
            throw VideoFrameIndexError.invalidSubRange
        }
        return try VideoFrameIndex(
            frameTimesUs: slice,
            durationUs: newDuration,
            width: width,
            height: height,
            rotationDegrees: rotationDegrees,
            mimeType: mimeType,
            nominalFrameRate: nominalFrameRate,
            metadataCaptureFrameRate: metadataCaptureFrameRate,
            averageBitrate: averageBitrate,
            hasAudio: hasAudio,
            maxBackwardPtsSpanUs: maxBackwardPtsSpanUs,
            mediaTimescale: mediaTimescale
        )
    }

    /// Index of the frame whose timestamp is closest to `timeUs`; ties
    /// resolve to the previous frame (mirrors the Kotlin binary search).
    public func indexOfNearest(timeUs: Int64) -> Int {
        var lo = 0
        var hi = frameTimesUs.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if frameTimesUs[mid] < timeUs {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        guard lo > 0 else { return 0 }
        // Compare distances without trapping on extreme timestamps.
        let toPrevious = Self.timestampDistance(from: frameTimesUs[lo - 1], to: timeUs)
        let toCurrent = Self.timestampDistance(from: timeUs, to: frameTimesUs[lo])
        return toPrevious <= toCurrent ? lo - 1 : lo
    }

    // MARK: - Median / continuity (overflow-safe)

    /// Median of the sorted consecutive deltas of an ascending series.
    /// Callers guarantee the series is non-empty; a single frame yields 0.
    static func medianDelta(of frameTimesUs: [Int64]) -> Int64 {
        guard frameTimesUs.count >= 2 else { return 0 }
        let deltas = sortedDeltas(of: frameTimesUs)
        return medianOfSorted(deltas)
    }

    /// Continuity for a bare PTS array (public so the iOS video service's
    /// AVAssetReader fallback can report the same facts without building a
    /// full index).
    public static func computeContinuity(frameTimesUs: [Int64]) -> TemporalContinuity {
        guard frameTimesUs.count >= 2 else {
            return TemporalContinuity(medianDeltaUs: 0, gapThresholdUs: 0, gapCount: 0, largestGapUs: 0)
        }
        let deltas = sortedDeltas(of: frameTimesUs)
        let median = medianOfSorted(deltas)
        let (threshold, overflow) = median.multipliedReportingOverflow(by: 2)
        let gapThreshold = overflow ? Int64.max : threshold
        var gaps = 0
        for delta in deltas where delta > gapThreshold {
            gaps += 1
        }
        return TemporalContinuity(
            medianDeltaUs: median,
            gapThresholdUs: gapThreshold,
            gapCount: gaps,
            largestGapUs: deltas[deltas.count - 1]
        )
    }

    private static func sortedDeltas(of frameTimesUs: [Int64]) -> [Int64] {
        // Construction guarantees strictly ascending values whose deltas do
        // not overflow, so plain subtraction cannot trap here.
        var deltas: [Int64] = []
        deltas.reserveCapacity(frameTimesUs.count - 1)
        for index in 1..<frameTimesUs.count {
            deltas.append(frameTimesUs[index] - frameTimesUs[index - 1])
        }
        deltas.sort()
        return deltas
    }

    private static func medianOfSorted(_ values: [Int64]) -> Int64 {
        if values.count % 2 == 1 {
            return values[values.count / 2]
        }
        let lower = values[values.count / 2 - 1]
        let upper = values[values.count / 2]
        // Equivalent to (lower + upper) / 2 for lower <= upper, without
        // overflowing when both approach Int64.max.
        return lower + (upper - lower) / 2
    }

    private static func timestampDistance(from smaller: Int64, to larger: Int64) -> Int64 {
        let (delta, overflow) = larger.subtractingReportingOverflow(smaller)
        return overflow ? Int64.max : max(0, delta)
    }
}

/// Converts decode-order iteration (which may not be presentation order for
/// B-frames) into presentation order. Duplicate PTS are invalid and are
/// rejected rather than hidden. Internal mirror of the Android
/// `PresentationTimestampNormalizer`, used by the MP4 indexer.
enum PresentationTimestampNormalizer {
    static func normalize(_ rawTimestampsUs: [Int64]) throws -> [Int64] {
        guard rawTimestampsUs.count <= VideoFrameSafety.maxFrameCount else {
            throw VideoFrameIndexError.tooManyFrames
        }
        var collector = BoundedTimestampCollector(maximumCount: VideoFrameSafety.maxFrameCount)
        for value in rawTimestampsUs {
            try collector.add(value)
        }
        return try collector.sortedUnique()
    }
}

/// Bounded, sorting collector for presentation timestamps (Android
/// `BoundedTimestampCollector`): rejects growth past the frame limit and
/// duplicate timestamps.
struct BoundedTimestampCollector {
    let maximumCount: Int
    private var values: [Int64] = []

    init(maximumCount: Int) {
        self.maximumCount = maximumCount
    }

    mutating func add(_ value: Int64) throws {
        guard values.count < maximumCount else {
            throw VideoFrameIndexError.tooManyFrames
        }
        values.append(value)
    }

    func sortedUnique() throws -> [Int64] {
        guard !values.isEmpty else {
            throw VideoFrameIndexError.emptyFrameTimes
        }
        let sorted = values.sorted()
        for index in 1..<sorted.count where sorted[index - 1] >= sorted[index] {
            throw VideoFrameIndexError.unorderedOrDuplicateFrameTimes
        }
        return sorted
    }
}

/// Accumulates the largest negative excursion between a PTS and the maximum
/// already seen while samples arrive in decode order — the real reorder
/// window width of the clip. Pure mirror of the Android
/// `DecodeOrderPtsTracker`.
struct DecodeOrderPtsTracker {
    private var highWatermarkUs: Int64 = 0

    private(set) var maxBackwardSpanUs: Int64 = 0

    mutating func accept(presentationTimeUs: Int64) throws {
        guard presentationTimeUs >= 0 else {
            throw VideoFrameIndexError.frameMismatch
        }
        let (backwardSpanUs, overflow) = highWatermarkUs
            .subtractingReportingOverflow(presentationTimeUs)
        if !overflow, backwardSpanUs > maxBackwardSpanUs {
            maxBackwardSpanUs = backwardSpanUs
        }
        if presentationTimeUs > highWatermarkUs {
            highWatermarkUs = presentationTimeUs
        }
    }
}
