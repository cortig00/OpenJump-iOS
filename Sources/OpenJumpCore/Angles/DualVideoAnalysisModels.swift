import Foundation

/// Quick non-persisted angle drawn inside the dual-video comparator using
/// video presentation pixels (post-rotation) so zoom/pan/mirror stay accurate.
public struct DualVideoQuickAngle: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let slot: DualVideoNavigation.Slot
    public let frameIndex: Int
    public let a: AnglePoint
    public let b: AnglePoint
    public let c: AnglePoint
    public let colorArgb: Int32
    public let label: String?

    public init(
        id: UUID = UUID(),
        slot: DualVideoNavigation.Slot,
        frameIndex: Int,
        a: AnglePoint,
        b: AnglePoint,
        c: AnglePoint,
        colorArgb: Int32,
        label: String? = nil
    ) {
        self.id = id
        self.slot = slot
        self.frameIndex = frameIndex
        self.a = a
        self.b = b
        self.c = c
        self.colorArgb = colorArgb
        self.label = label
    }

    public var degrees: Double? {
        if case .measured(let deg) = AngleGeometry.measure(a: a, b: b, c: c) {
            return deg
        }
        return nil
    }

    public func toCoreAngle(localID: Int64 = 1) -> Angle? {
        let safeID = max(1, localID)
        let title = (label?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? (slot == .a ? "A" : "B")
        return try? Angle(
            id: AngleId(safeID),
            name: title,
            colorArgb: colorArgb,
            visible: true,
            markers: AngleMarkers(a: a, b: b, c: c)
        )
    }
}

/// Summary delta between the latest valid quick angle on A and B.
public struct DualVideoAngleComparison: Equatable, Sendable {
    public let degreesA: Double
    public let degreesB: Double
    public var deltaDegrees: Double { degreesB - degreesA }

    public init(degreesA: Double, degreesB: Double) {
        self.degreesA = degreesA
        self.degreesB = degreesB
    }

    public static func summarize(
        anglesA: [DualVideoQuickAngle],
        anglesB: [DualVideoQuickAngle]
    ) -> DualVideoAngleComparison? {
        guard let lastA = anglesA.compactMap(\.degrees).last,
              let lastB = anglesB.compactMap(\.degrees).last else { return nil }
        return DualVideoAngleComparison(degreesA: lastA, degreesB: lastB)
    }
}

/// Stable reference to an archived or bundled video usable in saved comparisons.
public enum DualVideoSavedSource: Codable, Equatable, Sendable {
    case archivedJump(UUID)
    case archivedEncoder(UUID)
    case demo
}

/// Serializable comparison setup (anchors, phase normalization, mirror, layout).
public struct DualVideoComparisonPreset: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let savedAt: Date
    public let title: String
    public let sourceA: DualVideoSavedSource?
    public let sourceB: DualVideoSavedSource?
    public let labelA: String?
    public let labelB: String?
    public let syncIndexA: Int
    public let syncIndexB: Int
    public let phaseEndIndexA: Int?
    public let phaseEndIndexB: Int?
    public let phaseNormalized: Bool
    public let masterIsB: Bool
    public let mirroredA: Bool
    public let mirroredB: Bool
    public let startMark: Int?
    public let endMark: Int?
    public let commonOnly: Bool
    public let layoutRaw: String
    public let overlayBlendRaw: String
    public let opacity: Double
    public let wipeFraction: Double

    public init(
        id: UUID = UUID(),
        savedAt: Date = Date(),
        title: String,
        sourceA: DualVideoSavedSource?,
        sourceB: DualVideoSavedSource?,
        labelA: String?,
        labelB: String?,
        syncIndexA: Int,
        syncIndexB: Int,
        phaseEndIndexA: Int?,
        phaseEndIndexB: Int?,
        phaseNormalized: Bool,
        masterIsB: Bool,
        mirroredA: Bool,
        mirroredB: Bool,
        startMark: Int?,
        endMark: Int?,
        commonOnly: Bool,
        layoutRaw: String,
        overlayBlendRaw: String,
        opacity: Double,
        wipeFraction: Double
    ) {
        self.id = id
        self.savedAt = savedAt
        self.title = title
        self.sourceA = sourceA
        self.sourceB = sourceB
        self.labelA = labelA
        self.labelB = labelB
        self.syncIndexA = syncIndexA
        self.syncIndexB = syncIndexB
        self.phaseEndIndexA = phaseEndIndexA
        self.phaseEndIndexB = phaseEndIndexB
        self.phaseNormalized = phaseNormalized
        self.masterIsB = masterIsB
        self.mirroredA = mirroredA
        self.mirroredB = mirroredB
        self.startMark = startMark
        self.endMark = endMark
        self.commonOnly = commonOnly
        self.layoutRaw = layoutRaw
        self.overlayBlendRaw = overlayBlendRaw
        self.opacity = opacity
        self.wipeFraction = wipeFraction
    }
}

/// One output frame slot for dual-video MP4 export.
public struct DualVideoExportFrame: Equatable, Sendable {
    public let indexA: Int?
    public let indexB: Int?
    public let outputPtsUs: Int64
    public let relativeTimeUs: Int64
    public let phaseProgress: Double?

    public init(
        indexA: Int?,
        indexB: Int?,
        outputPtsUs: Int64,
        relativeTimeUs: Int64,
        phaseProgress: Double?
    ) {
        self.indexA = indexA
        self.indexB = indexB
        self.outputPtsUs = outputPtsUs
        self.relativeTimeUs = relativeTimeUs
        self.phaseProgress = phaseProgress
    }
}

/// Pure output sizing helper ensuring MP4 exports scale up point-based
/// SwiftUI canvas sizes cleanly while preserving aspect ratio and even pixels.
public enum DualVideoExportSizing {
    public static func outputDimensions(for canvasSize: CGSize, maxSide: CGFloat = 1280) -> CGSize {
        let safeW = max(2, canvasSize.width.isFinite ? canvasSize.width : 720)
        let safeH = max(2, canvasSize.height.isFinite ? canvasSize.height : 720)
        let safeMax = max(64, maxSide.isFinite ? maxSide : 1280)
        let scale = safeMax / max(safeW, safeH)
        let w = max(2, Int((safeW * scale).rounded()) & ~1)
        let h = max(2, Int((safeH * scale).rounded()) & ~1)
        return CGSize(width: w, height: h)
    }

    /// Converts a top-down UIKit rect to bottom-up CoreImage coordinates.
    public static func ciRect(fromUIRect rect: CGRect, canvasHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: canvasHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// Pure frame scheduler for dual-video MP4 exports, respecting master track,
/// phase normalization, playback rate, and a maximum output frame rate.
public enum DualVideoExportSchedule {
    public struct Plan: Equatable, Sendable {
        public let frames: [DualVideoExportFrame]
        public let totalOutputDurationUs: Int64
        public let effectiveFps: Double

        public init(frames: [DualVideoExportFrame], totalOutputDurationUs: Int64, effectiveFps: Double) {
            self.frames = frames
            self.totalOutputDurationUs = totalOutputDurationUs
            self.effectiveFps = effectiveFps
        }
    }

    public static func build(
        navigation: DualVideoNavigation,
        timesA: [Int64],
        timesB: [Int64],
        playbackRate: Double,
        maxOutputFps: Double = 60.0
    ) -> Plan {
        let hasA = !timesA.isEmpty
        let hasB = !timesB.isEmpty
        guard hasA || hasB else {
            return Plan(frames: [], totalOutputDurationUs: 0, effectiveFps: 30)
        }

        let safeRate = min(2.0, max(0.1, playbackRate.isFinite ? playbackRate : 1.0))
        let safeMaxFps = max(1.0, min(60.0, maxOutputFps.isFinite ? maxOutputFps : 60.0))
        let minOutputStepUs = Int64((1_000_000.0 / safeMaxFps).rounded())

        var cursor = navigation
        if cursor.mode != .locked { cursor.select(.locked) }
        let range = cursor.playbackRange
        let masterTimes = cursor.controlsB ? timesB : timesA
        guard range.lowerBound < masterTimes.count else {
            return Plan(frames: [], totalOutputDurationUs: 0, effectiveFps: 30)
        }
        let upper = min(range.upperBound, masterTimes.count - 1)
        guard range.lowerBound <= upper else {
            return Plan(frames: [], totalOutputDurationUs: 0, effectiveFps: 30)
        }

        let startSourcePts = masterTimes[range.lowerBound]
        var frames: [DualVideoExportFrame] = []
        var lastOutputPtsUs: Int64?

        for masterIdx in range.lowerBound...upper {
            let sourceDeltaUs = masterTimes[masterIdx] - startSourcePts
            let outPtsUs = max(0, Int64((Double(sourceDeltaUs) / safeRate).rounded()))
            let isFirst = masterIdx == range.lowerBound
            let isLast = masterIdx == upper
            if !isFirst && !isLast, let prev = lastOutputPtsUs, outPtsUs - prev < minOutputStepUs {
                continue
            }
            if let prev = lastOutputPtsUs, outPtsUs <= prev {
                continue
            }
            cursor.seek(masterIdx)
            frames.append(DualVideoExportFrame(
                indexA: hasA ? cursor.indexA : nil,
                indexB: hasB ? cursor.indexB : nil,
                outputPtsUs: outPtsUs,
                relativeTimeUs: cursor.relativeTimeUs,
                phaseProgress: cursor.isPhaseNormalizedActive ? cursor.phaseProgress : nil
            ))
            lastOutputPtsUs = outPtsUs
        }

        let durationUs: Int64
        let fps: Double
        if frames.count >= 2, let last = frames.last {
            let span = max(1, last.outputPtsUs)
            let avgStep = max(1, span / Int64(frames.count - 1))
            durationUs = span + avgStep
            fps = min(safeMaxFps, max(1.0, Double(frames.count - 1) * 1_000_000.0 / Double(span)))
        } else {
            durationUs = 33_333
            fps = 30.0
        }

        return Plan(frames: frames, totalOutputDurationUs: durationUs, effectiveFps: fps)
    }
}
