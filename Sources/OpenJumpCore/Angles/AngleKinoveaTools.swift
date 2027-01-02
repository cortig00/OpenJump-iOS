import Foundation

/// Drawing mode in Angle Studio. Inclination tools map cleanly onto the
/// existing 3-point A–B–C `Angle` model so SQLite schema v10 and Android
/// backups remain 100% unchanged.
public enum AngleDrawingTool: String, CaseIterable, Equatable, Sendable {
    case angle3Point
    case inclinationHorizontal
    case inclinationVertical

    public var requiredTaps: Int {
        isInclination ? 2 : 3
    }

    public var isInclination: Bool {
        self != .angle3Point
    }

    public var titleKey: String {
        switch self {
        case .angle3Point: return "angles.tool.angle3Point"
        case .inclinationHorizontal: return "angles.tool.inclinationHorizontal"
        case .inclinationVertical: return "angles.tool.inclinationVertical"
        }
    }
}

/// Pure helpers for tactile Kinovea-style angle creation.
public enum AngleKinoveaMath {
    /// Computes the synthetic reference endpoint `C` from placed points `A`
    /// and vertex `B` when using a 2-tap inclination tool. Returns `nil` for
    /// `.angle3Point` or degenerate inputs (`a == b` or out-of-bounds `b`).
    public static func completeInclination(
        a: AnglePoint,
        b: AnglePoint,
        tool: AngleDrawingTool,
        geometry: VideoPresentationGeometry
    ) -> AnglePoint? {
        guard tool.isInclination else { return nil }
        return AngleReferenceGeometry.endpoint(
            a: a,
            b: b,
            horizontal: tool == .inclinationHorizontal,
            reuse: nil,
            geometry: geometry
        )
    }
}

/// Non-destructive visual reference overlay (vertical plumb line, horizontal
/// level line, and uniform grid) drawn over video/frozen frames and optionally
/// included in exported cards and annotated clips.
public struct AngleReferenceOverlay: Equatable, Sendable {
    public var showPlumbVertical: Bool
    public var showPlumbHorizontal: Bool
    public var showGrid: Bool
    public var gridDivisions: Int
    public var plumbNormalizedX: Double
    public var plumbNormalizedY: Double

    public init(
        showPlumbVertical: Bool = false,
        showPlumbHorizontal: Bool = false,
        showGrid: Bool = false,
        gridDivisions: Int = 6,
        plumbNormalizedX: Double = 0.5,
        plumbNormalizedY: Double = 0.5
    ) {
        self.showPlumbVertical = showPlumbVertical
        self.showPlumbHorizontal = showPlumbHorizontal
        self.showGrid = showGrid
        self.gridDivisions = Self.clampedDivisions(gridDivisions)
        self.plumbNormalizedX = Self.clampedFraction(plumbNormalizedX)
        self.plumbNormalizedY = Self.clampedFraction(plumbNormalizedY)
    }

    public var hasPlumb: Bool {
        showPlumbVertical || showPlumbHorizontal
    }

    public var isActive: Bool {
        showPlumbVertical || showPlumbHorizontal || showGrid
    }

    public mutating func setPlumb(normalizedX: Double, normalizedY: Double) {
        plumbNormalizedX = Self.clampedFraction(normalizedX)
        plumbNormalizedY = Self.clampedFraction(normalizedY)
    }

    public mutating func setGridDivisions(_ value: Int) {
        gridDivisions = Self.clampedDivisions(value)
    }

    public mutating func resetPlumbCenter() {
        plumbNormalizedX = 0.5
        plumbNormalizedY = 0.5
    }

    private static func clampedFraction(_ value: Double) -> Double {
        guard value.isFinite else { return 0.5 }
        return min(1.0, max(0.0, value))
    }

    private static func clampedDivisions(_ value: Int) -> Int {
        min(16, max(2, value))
    }
}

/// Exact microsecond stopwatch arithmetic between keyframes using container PTS.
public enum AngleStopwatch {
    public static func deltaSeconds(fromPtsUs start: Int64, toPtsUs end: Int64) -> Double {
        Double(end - start) / 1_000_000.0
    }

    public static func formatDelta(fromPtsUs start: Int64, toPtsUs end: Int64, locale: Locale) -> String {
        let delta = deltaSeconds(fromPtsUs: start, toPtsUs: end)
        let formatted = abs(delta).formatted(
            .number.precision(.fractionLength(3)).locale(locale)
        )
        if abs(delta) < 0.0005 {
            return "\(formatted) s"
        }
        return (delta > 0 ? "+" : "−") + "\(formatted) s"
    }

    public static func consecutiveDeltasUs(ptsUs: [Int64]) -> [Int64?] {
        guard !ptsUs.isEmpty else { return [] }
        var result: [Int64?] = [nil]
        result.reserveCapacity(ptsUs.count)
        for index in 1..<ptsUs.count {
            result.append(ptsUs[index] - ptsUs[index - 1])
        }
        return result
    }
}

/// Pure temporal synchronization mapping between two videos with potentially
/// different frame rates. Both timelines align at their respective sync frames.
public enum DualVideoSyncTimeline {
    public static func pairedIndex(
        forPrimaryIndex indexA: Int,
        primaryTimesUs: [Int64],
        primarySyncIndex: Int,
        secondaryTimesUs: [Int64],
        secondarySyncIndex: Int
    ) -> Int {
        guard !primaryTimesUs.isEmpty, !secondaryTimesUs.isEmpty else { return 0 }
        let clampedA = clamped(indexA, count: primaryTimesUs.count)
        let clampedSyncA = clamped(primarySyncIndex, count: primaryTimesUs.count)
        let clampedSyncB = clamped(secondarySyncIndex, count: secondaryTimesUs.count)
        let deltaUs = primaryTimesUs[clampedA] - primaryTimesUs[clampedSyncA]
        let targetUs = secondaryTimesUs[clampedSyncB] + deltaUs
        return nearestIndex(targetUs: targetUs, in: secondaryTimesUs)
    }

    public static func relativeTimeUs(
        frameIndex: Int,
        frameTimesUs: [Int64],
        syncIndex: Int
    ) -> Int64 {
        guard !frameTimesUs.isEmpty else { return 0 }
        let clampedIndex = clamped(frameIndex, count: frameTimesUs.count)
        let clampedSync = clamped(syncIndex, count: frameTimesUs.count)
        return frameTimesUs[clampedIndex] - frameTimesUs[clampedSync]
    }

    public static func isSecondaryClamped(
        forPrimaryIndex indexA: Int,
        primaryTimesUs: [Int64],
        primarySyncIndex: Int,
        secondaryTimesUs: [Int64],
        secondarySyncIndex: Int
    ) -> Bool {
        guard !primaryTimesUs.isEmpty, !secondaryTimesUs.isEmpty,
              let firstB = secondaryTimesUs.first,
              let lastB = secondaryTimesUs.last else { return false }
        let clampedA = clamped(indexA, count: primaryTimesUs.count)
        let clampedSyncA = clamped(primarySyncIndex, count: primaryTimesUs.count)
        let clampedSyncB = clamped(secondarySyncIndex, count: secondaryTimesUs.count)
        let deltaUs = primaryTimesUs[clampedA] - primaryTimesUs[clampedSyncA]
        let targetUs = secondaryTimesUs[clampedSyncB] + deltaUs
        return targetUs < firstB || targetUs > lastB
    }

    private static func clamped(_ index: Int, count: Int) -> Int {
        min(max(0, index), count - 1)
    }

    static func nearestIndex(targetUs: Int64, in timesUs: [Int64]) -> Int {
        guard let first = timesUs.first, let last = timesUs.last else { return 0 }
        if targetUs <= first { return 0 }
        if targetUs >= last { return timesUs.count - 1 }
        var low = 0
        var high = timesUs.count - 1
        while low < high {
            let mid = (low + high) / 2
            if timesUs[mid] < targetUs {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let after = timesUs[low]
        let before = timesUs[low - 1]
        // Tie-break to the earlier frame for deterministic step behavior.
        return (targetUs - before) <= (after - targetUs) ? (low - 1) : low
    }
}

/// Keyframe pause specification for annotated video export.
public struct AngleExportKeyframe: Equatable, Sendable {
    public let frameIndex: Int
    public let sourcePtsUs: Int64
    public let holdDurationUs: Int64

    public init(frameIndex: Int, sourcePtsUs: Int64, holdDurationUs: Int64) {
        self.frameIndex = frameIndex
        self.sourcePtsUs = sourcePtsUs
        self.holdDurationUs = max(0, holdDurationUs)
    }
}

/// One output video frame slot in the scheduled annotated clip.
public struct AngleExportOutputFrame: Equatable, Sendable {
    public let sourceFrameIndex: Int
    public let sourcePtsUs: Int64
    public let outputPtsUs: Int64
    public let keyframeIndex: Int?
    public let isHoldFrame: Bool

    public init(
        sourceFrameIndex: Int,
        sourcePtsUs: Int64,
        outputPtsUs: Int64,
        keyframeIndex: Int?,
        isHoldFrame: Bool
    ) {
        self.sourceFrameIndex = sourceFrameIndex
        self.sourcePtsUs = sourcePtsUs
        self.outputPtsUs = outputPtsUs
        self.keyframeIndex = keyframeIndex
        self.isHoldFrame = isHoldFrame
    }
}

/// Pure timeline planner interleaving normal playback frames with pause/hold
/// segments at annotated keyframes.
public enum AngleVideoExportSchedule {
    public struct Schedule: Equatable, Sendable {
        public let frames: [AngleExportOutputFrame]
        public let totalOutputDurationUs: Int64
        public let matchedKeyframeCount: Int

        public init(
            frames: [AngleExportOutputFrame],
            totalOutputDurationUs: Int64,
            matchedKeyframeCount: Int
        ) {
            self.frames = frames
            self.totalOutputDurationUs = totalOutputDurationUs
            self.matchedKeyframeCount = matchedKeyframeCount
        }
    }

    public static func clipBoundsForKeyframes(
        sourceFrameTimesUs: [Int64],
        keyframes: [AngleExportKeyframe],
        marginUs: Int64 = 750_000
    ) -> (startUs: Int64, endUs: Int64)? {
        guard let videoStart = sourceFrameTimesUs.first,
              let videoEnd = sourceFrameTimesUs.last,
              !keyframes.isEmpty else { return nil }
        let safeMargin = max(0, marginUs)
        let minPts = keyframes.map(\.sourcePtsUs).min()!
        let maxPts = keyframes.map(\.sourcePtsUs).max()!
        let startUs = max(videoStart, minPts - safeMargin)
        let endUs = min(videoEnd, maxPts + safeMargin)
        guard startUs <= endUs else { return (videoStart, videoEnd) }
        return (startUs, endUs)
    }

    public static func build(
        sourceFrameTimesUs: [Int64],
        keyframes: [AngleExportKeyframe],
        playbackRate: Double,
        clipStartUs: Int64? = nil,
        clipEndUs: Int64? = nil,
        holdFps: Double = 30.0
    ) -> Schedule {
        guard !sourceFrameTimesUs.isEmpty else {
            return Schedule(frames: [], totalOutputDurationUs: 0, matchedKeyframeCount: 0)
        }
        let lowerBound = clipStartUs ?? sourceFrameTimesUs.first!
        let upperBound = clipEndUs ?? sourceFrameTimesUs.last!
        let selected: [(index: Int, ptsUs: Int64)] = sourceFrameTimesUs.enumerated().compactMap { index, pts in
            guard pts >= lowerBound && pts <= upperBound else { return nil }
            return (index, pts)
        }
        guard !selected.isEmpty else {
            return Schedule(frames: [], totalOutputDurationUs: 0, matchedKeyframeCount: 0)
        }

        let safeRate = PlaybackSpeed.normalized(playbackRate)
        let safeHoldFps = (holdFps.isFinite && holdFps > 0) ? holdFps : 30.0
        let holdStepUs = max(1, Int64((1_000_000.0 / safeHoldFps).rounded()))
        let baseStepUs = medianStepUs(selected.map(\.ptsUs))
        let normalStepOutUs = max(1, PlaybackSpeed.outputUs(sourceRelativeUs: baseStepUs, rate: safeRate))

        // Match each keyframe to at most one selected source frame (exact PTS
        // preferred, else nearest within 1,500 µs).
        var matchedBySourceIndex: [Int: (keyframeIndex: Int, holdDurationUs: Int64)] = [:]
        var usedKeyframeIndices = Set<Int>()
        for (kfIdx, kf) in keyframes.enumerated() {
            guard !usedKeyframeIndices.contains(kfIdx) else { continue }
            var bestCandidate: (sourceIndex: Int, distance: Int64)?
            for item in selected where matchedBySourceIndex[item.index] == nil {
                let distance = abs(item.ptsUs - kf.sourcePtsUs)
                if distance == 0 {
                    bestCandidate = (item.index, 0)
                    break
                }
                if distance <= 1_500 {
                    if let current = bestCandidate {
                        if distance < current.distance {
                            bestCandidate = (item.index, distance)
                        }
                    } else {
                        bestCandidate = (item.index, distance)
                    }
                }
            }
            if let bestCandidate {
                matchedBySourceIndex[bestCandidate.sourceIndex] = (kfIdx, kf.holdDurationUs)
                usedKeyframeIndices.insert(kfIdx)
            }
        }

        var outputFrames: [AngleExportOutputFrame] = []
        var currentOffsetUs: Int64 = 0
        var previousSourcePtsUs: Int64?

        for item in selected {
            let outputPtsUs: Int64
            if let prev = previousSourcePtsUs {
                let rawDelta = max(1, item.ptsUs - prev)
                let scaledDelta = max(1, PlaybackSpeed.outputUs(sourceRelativeUs: rawDelta, rate: safeRate))
                currentOffsetUs += scaledDelta
                outputPtsUs = currentOffsetUs
            } else {
                outputPtsUs = 0
                currentOffsetUs = 0
            }
            previousSourcePtsUs = item.ptsUs

            let match = matchedBySourceIndex[item.index]
            outputFrames.append(AngleExportOutputFrame(
                sourceFrameIndex: item.index,
                sourcePtsUs: item.ptsUs,
                outputPtsUs: outputPtsUs,
                keyframeIndex: match?.keyframeIndex,
                isHoldFrame: false
            ))

            if let match, match.holdDurationUs > 0 {
                let holdCount = max(1, Int((Double(match.holdDurationUs) / Double(holdStepUs)).rounded()))
                for _ in 0..<holdCount {
                    currentOffsetUs += holdStepUs
                    outputFrames.append(AngleExportOutputFrame(
                        sourceFrameIndex: item.index,
                        sourcePtsUs: item.ptsUs,
                        outputPtsUs: currentOffsetUs,
                        keyframeIndex: match.keyframeIndex,
                        isHoldFrame: true
                    ))
                }
            }
        }

        let totalDurationUs = (outputFrames.last?.outputPtsUs ?? 0) + normalStepOutUs
        return Schedule(
            frames: outputFrames,
            totalOutputDurationUs: totalDurationUs,
            matchedKeyframeCount: usedKeyframeIndices.count
        )
    }

    private static func medianStepUs(_ ptsUs: [Int64]) -> Int64 {
        guard ptsUs.count >= 2 else { return 33_333 }
        let deltas = zip(ptsUs.dropFirst(), ptsUs)
            .map { max($0.0 - $0.1, 1) }
            .sorted()
        return deltas[deltas.count / 2]
    }
}
