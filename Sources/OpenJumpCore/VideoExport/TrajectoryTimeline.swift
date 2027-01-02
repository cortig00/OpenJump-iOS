import Foundation

/// Trajectory sample aligned to the source presentation timeline
/// (Slice 10A). `point` is in presentation pixels; nil = lost/missing.
public struct TrajectorySample: Equatable, Sendable {
    public let ptsUs: Int64
    public let point: TrackingPoint?
    public let velocityMps: Double?
    public let status: TrackingStatus
    /// True when this sample starts a new path segment (LOST, frame gap, or
    /// a PTS jump beyond 1.5× the source median delta — Kotlin rule).
    public let breaksPathBefore: Bool

    public init(ptsUs: Int64, point: TrackingPoint?, velocityMps: Double? = nil,
                status: TrackingStatus, breaksPathBefore: Bool = false) {
        self.ptsUs = ptsUs; self.point = point; self.velocityMps = velocityMps
        self.status = status; self.breaksPathBefore = breaksPathBefore
    }

    public var x: Double? { point?.x }
    public var y: Double? { point?.y }
}

/// Immutable PTS-mapped trajectory index with floor sampling, linear
/// interpolation and trail (estela) extraction. Ported from Kotlin
/// `TrajectoryTimeline` plus the Slice-10 spec interpolation/trail APIs.
public struct TrajectoryTimeline: Sendable {
    public let samples: [TrajectorySample]
    public let medianDeltaUs: Int64

    public init(samples: [TrajectorySample]) throws {
        guard !samples.isEmpty else {
            throw EncoderInputError("No trajectory to export.")
        }
        guard samples.contains(where: { $0.point != nil && $0.status != .lost }) else {
            throw EncoderInputError("Tracking produced no exportable position.")
        }
        for i in 1..<samples.count where samples[i].ptsUs <= samples[i - 1].ptsUs {
            throw EncoderInputError("Trajectory samples must be strictly increasing in PTS.")
        }
        let deltas = zip(samples, samples.dropFirst()).map { $1.ptsUs - $0.ptsUs }
        let median = Self.medianLong(deltas) ?? Int64.max
        self.medianDeltaUs = median
        // Recompute break flags with the Kotlin gap rule when not preset:
        // samples built by factories already carry flags; direct samples get
        // breaks from LOST status and >1.5× median gaps.
        self.samples = samples.enumerated().map { index, sample in
            if sample.breaksPathBefore { return sample }
            var breaks = sample.status == .lost
            if index > 0 {
                let gap = sample.ptsUs - samples[index - 1].ptsUs
                if gap > Self.multiply1p5(median) { breaks = true }
            }
            if breaks == sample.breaksPathBefore { return sample }
            return TrajectorySample(
                ptsUs: sample.ptsUs, point: sample.point, velocityMps: sample.velocityMps,
                status: sample.status, breaksPathBefore: breaks
            )
        }
    }

    private static func multiply1p5(_ value: Int64) -> Int64 {
        value > Int64.max / 3 * 2 ? Int64.max : value * 3 / 2
    }

    private static func medianLong(_ values: [Int64]) -> Int64? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }

    /// Index of the newest sample at or before `ptsUs`, or nil before the seed.
    public func indexAtOrBefore(_ ptsUs: Int64) -> Int? {
        var low = 0
        var high = samples.count - 1
        var answer: Int?
        while low <= high {
            let mid = (low + high) / 2
            if samples[mid].ptsUs <= ptsUs {
                answer = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return answer
    }

    /// Floor sampling (Kotlin parity): newest measured state visible at `ptsUs`.
    public func sampleAtOrBefore(_ ptsUs: Int64) -> TrajectorySample? {
        indexAtOrBefore(ptsUs).map { samples[$0] }
    }

    /// Linear interpolation between bracketing measured samples. Falls back
    /// to the floor sample when the bracket crosses a path break or a lost
    /// sample; nil before the first sample.
    public func interpolated(atSourcePtsUs ptsUs: Int64) -> TrajectorySample? {
        guard let floorIndex = indexAtOrBefore(ptsUs) else { return nil }
        let floor = samples[floorIndex]
        guard floorIndex + 1 < samples.count else { return floor }
        let next = samples[floorIndex + 1]
        guard !next.breaksPathBefore,
              let a = floor.point, let b = next.point,
              floor.status != .lost, next.status != .lost,
              next.ptsUs > floor.ptsUs else { return floor }
        let fraction = Double(ptsUs - floor.ptsUs) / Double(next.ptsUs - floor.ptsUs)
        let point = TrackingPoint(
            x: a.x + (b.x - a.x) * fraction,
            y: a.y + (b.y - a.y) * fraction
        )
        let velocity: Double?
        if let va = floor.velocityMps, let vb = next.velocityMps {
            velocity = va + (vb - va) * fraction
        } else {
            velocity = floor.velocityMps ?? next.velocityMps
        }
        return TrajectorySample(
            ptsUs: ptsUs, point: point, velocityMps: velocity,
            status: floor.status, breaksPathBefore: false
        )
    }

    /// Trail (estela): measured samples in `[ptsUs - windowUs, ptsUs]`,
    /// oldest first, stopping at the last path break.
    public func trail(atSourcePtsUs ptsUs: Int64, windowUs: Int64) -> [TrajectorySample] {
        guard windowUs > 0, let endIndex = indexAtOrBefore(ptsUs) else { return [] }
        var result: [TrajectorySample] = []
        var index = endIndex
        while index >= 0 {
            let sample = samples[index]
            if sample.ptsUs < ptsUs - windowUs { break }
            // A lost/missing sample ends the visible trail (never bridged).
            if sample.status == .lost || sample.point == nil { break }
            result.append(sample)
            if sample.breaksPathBefore { break }
            index -= 1
        }
        return result.reversed()
    }

    /// Builds a timeline from persisted encoder samples mapped onto a
    /// `VideoFrameIndex` (Kotlin `fromEncoderSamples` parity): samples are
    /// filtered to indexed frames, sorted/deduped, and PTS comes from the
    /// index so export overlays align with the container timeline.
    public static func fromEncoderSamples(
        index: VideoFrameIndex,
        encoderSamples: [EncoderSample]
    ) -> TrajectoryTimeline? {
        if encoderSamples.isEmpty { return nil }
        var byFrame: [Int: EncoderSample] = [:]
        for sample in encoderSamples
        where sample.frameIndex >= 0 && sample.frameIndex < index.frameTimesUs.count {
            if byFrame[sample.frameIndex] == nil { byFrame[sample.frameIndex] = sample }
        }
        let mapped = byFrame.keys.sorted().map { frameIndex -> TrajectorySample in
            let sample = byFrame[frameIndex]!
            let point = sample.rawPixelPoint
            return TrajectorySample(
                ptsUs: index.frameTimesUs[frameIndex],
                point: point,
                velocityMps: sample.velocityYMps,
                status: point == nil ? .lost : sample.trackingStatus
            )
        }
        return try? TrajectoryTimeline(samples: mapped)
    }
}

/// One incremental path step (Kotlin `trajectoryPathStep`): a LOST sample
/// never yields a usable endpoint; a break discards the carried point.
public struct TrajectoryPathStep: Equatable, Sendable {
    public let lineFrom: TrackingPoint?
    public let lineTo: TrackingPoint?
    public let nextPreviousPoint: TrackingPoint?
    public init(lineFrom: TrackingPoint?, lineTo: TrackingPoint?, nextPreviousPoint: TrackingPoint?) {
        self.lineFrom = lineFrom; self.lineTo = lineTo; self.nextPreviousPoint = nextPreviousPoint
    }
}

public func trajectoryPathStep(
    previousPoint: TrackingPoint?,
    sample: TrajectorySample
) -> TrajectoryPathStep {
    let usable = sample.status == .lost ? nil : sample.point
    let from = sample.breaksPathBefore ? nil : previousPoint
    if let from, let usable {
        return TrajectoryPathStep(lineFrom: from, lineTo: usable, nextPreviousPoint: usable)
    }
    return TrajectoryPathStep(lineFrom: nil, lineTo: nil, nextPreviousPoint: usable)
}
