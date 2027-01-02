import Foundation

/// One frame sample along a Kinovea-style tracked point trajectory.
/// Coordinates are normalized `[0, 1]` fractions of the presentation image so
/// tracks remain resolution-independent across preview, 4K frames, and export.
public struct AngleTrackedSample: Equatable, Sendable {
    public let frameIndex: Int
    public let ptsUs: Int64
    public let normalizedX: Double
    public let normalizedY: Double
    public let confidence: Double
    public let isManual: Bool

    public init(
        frameIndex: Int,
        ptsUs: Int64,
        normalizedX: Double,
        normalizedY: Double,
        confidence: Double,
        isManual: Bool
    ) {
        self.frameIndex = max(0, frameIndex)
        self.ptsUs = max(0, ptsUs)
        self.normalizedX = Self.clampedUnit(normalizedX, fallback: 0.5)
        self.normalizedY = Self.clampedUnit(normalizedY, fallback: 0.5)
        self.confidence = Self.clampedUnit(confidence, fallback: 0.0)
        self.isManual = isManual
    }

    public var normalizedPoint: AnglePoint {
        AnglePoint(x: normalizedX, y: normalizedY)
    }

    private static func clampedUnit(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(1.0, max(0.0, value))
    }
}

/// Trail visualization mode for tracked points.
public enum AngleTrailMode: String, CaseIterable, Equatable, Sendable {
    case tail
    case full
    case all

    public var titleKey: String {
        switch self {
        case .tail: return "angles.track.mode.tail"
        case .full: return "angles.track.mode.full"
        case .all: return "angles.track.mode.all"
        }
    }
}

/// A named, colored point trajectory tracked across video frames using KLT
/// optical flow with manual per-frame correction support.
public struct AnglePointTrack: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var colorArgb: Int32
    public var visible: Bool
    public private(set) var samples: [AngleTrackedSample]

    public init(
        id: UUID = UUID(),
        name: String,
        colorArgb: Int32,
        visible: Bool = true,
        samples: [AngleTrackedSample] = []
    ) {
        self.id = id
        self.name = name
        self.colorArgb = colorArgb
        self.visible = visible
        self.samples = Self.normalize(samples)
    }

    /// Binary-search lookup by exact frame index.
    public func sample(atFrameIndex frameIndex: Int) -> AngleTrackedSample? {
        guard !samples.isEmpty else { return nil }
        var low = 0
        var high = samples.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let current = samples[mid].frameIndex
            if current == frameIndex {
                return samples[mid]
            } else if current < frameIndex {
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return nil
    }

    /// Exact or linearly interpolated normalized position at `ptsUs`.
    /// Returns `nil` when `ptsUs` falls outside `[first.ptsUs, last.ptsUs]`.
    public func interpolatedNormalizedPoint(atPtsUs ptsUs: Int64) -> AnglePoint? {
        guard let first = samples.first, let last = samples.last else { return nil }
        guard ptsUs >= first.ptsUs && ptsUs <= last.ptsUs else { return nil }
        if samples.count == 1 || ptsUs == first.ptsUs {
            return first.normalizedPoint
        }
        if ptsUs == last.ptsUs {
            return last.normalizedPoint
        }
        var low = 0
        var high = samples.count - 1
        while low < high {
            let mid = (low + high) / 2
            if samples[mid].ptsUs < ptsUs {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let after = samples[low]
        if after.ptsUs == ptsUs || low == 0 {
            return after.normalizedPoint
        }
        let before = samples[low - 1]
        let span = after.ptsUs - before.ptsUs
        guard span > 0 else { return after.normalizedPoint }
        let t = Double(ptsUs - before.ptsUs) / Double(span)
        return AnglePoint(
            x: before.normalizedX + (after.normalizedX - before.normalizedX) * t,
            y: before.normalizedY + (after.normalizedY - before.normalizedY) * t
        )
    }

    /// Samples to draw for the current timestamp and trail mode.
    /// Uses binary search bounds (`O(log N + K)`) since `samples` is sorted.
    public func trailSamples(
        atPtsUs ptsUs: Int64,
        mode: AngleTrailMode,
        tailDurationUs: Int64 = 800_000
    ) -> [AngleTrackedSample] {
        guard !samples.isEmpty else { return [] }
        switch mode {
        case .all:
            return samples
        case .full:
            let end = upperBoundIndex(forPtsUs: ptsUs)
            return end > 0 ? Array(samples[0..<end]) : []
        case .tail:
            let window = max(0, tailDurationUs)
            let startUs = ptsUs >= window ? ptsUs - window : 0
            let start = lowerBoundIndex(forPtsUs: startUs)
            let end = upperBoundIndex(forPtsUs: ptsUs)
            return start < end ? Array(samples[start..<end]) : []
        }
    }

    private func lowerBoundIndex(forPtsUs target: Int64) -> Int {
        var low = 0
        var high = samples.count
        while low < high {
            let mid = (low + high) / 2
            if samples[mid].ptsUs < target {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    private func upperBoundIndex(forPtsUs target: Int64) -> Int {
        var low = 0
        var high = samples.count
        while low < high {
            let mid = (low + high) / 2
            if samples[mid].ptsUs <= target {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    /// Inserts or replaces a manually corrected sample at `frameIndex`.
    public mutating func setManualPoint(
        frameIndex: Int,
        ptsUs: Int64,
        normalizedX: Double,
        normalizedY: Double
    ) {
        let replacement = AngleTrackedSample(
            frameIndex: frameIndex,
            ptsUs: ptsUs,
            normalizedX: normalizedX,
            normalizedY: normalizedY,
            confidence: 1.0,
            isManual: true
        )
        if let idx = samples.firstIndex(where: { $0.frameIndex == replacement.frameIndex }) {
            samples[idx] = replacement
        } else {
            samples.append(replacement)
            samples.sort { $0.frameIndex < $1.frameIndex }
        }
    }

    /// Keeps samples strictly before `startFrameIndex` and replaces the tail
    /// with newly tracked samples from `startFrameIndex` onward.
    public mutating func mergeTrackedTail(
        _ newSamples: [AngleTrackedSample],
        fromFrameIndex startFrameIndex: Int
    ) {
        let prefix = samples.filter { $0.frameIndex < startFrameIndex }
        let suffix = newSamples.filter { $0.frameIndex >= startFrameIndex }
        samples = Self.normalize(prefix + suffix)
    }

    private static func normalize(_ raw: [AngleTrackedSample]) -> [AngleTrackedSample] {
        guard raw.count > 1 else { return raw }
        // Deduplicate by frameIndex keeping the latest entry.
        var byIndex: [Int: AngleTrackedSample] = [:]
        byIndex.reserveCapacity(raw.count)
        for sample in raw {
            byIndex[sample.frameIndex] = sample
        }
        return byIndex.values.sorted { $0.frameIndex < $1.frameIndex }
    }
}

/// Exact 2D affine mapping between normalized presentation coordinates
/// (top-left origin `[0, 1]`) and raw `CVPixelBuffer` Vision coordinates
/// (`orientation: .up`, bottom-left origin `[0, 1]`), supporting all rotations
/// (`0°/90°/180°/270°`) as well as mirrored transforms (`det < 0`).
public struct AngleVideoAffineMapping: Equatable, Sendable {
    public let naturalWidth: Double
    public let naturalHeight: Double
    public let a: Double
    public let b: Double
    public let c: Double
    public let d: Double
    public let tx: Double
    public let ty: Double
    private let minX: Double
    private let minY: Double
    private let presW: Double
    private let presH: Double
    private let det: Double
    private let isValid: Bool

    public init(
        naturalWidth: Double,
        naturalHeight: Double,
        a: Double,
        b: Double,
        c: Double,
        d: Double,
        tx: Double,
        ty: Double
    ) {
        self.naturalWidth = naturalWidth
        self.naturalHeight = naturalHeight
        self.a = a
        self.b = b
        self.c = c
        self.d = d
        self.tx = tx
        self.ty = ty

        let det = a * d - b * c
        self.det = det
        let allFinite = naturalWidth.isFinite && naturalHeight.isFinite
            && a.isFinite && b.isFinite && c.isFinite && d.isFinite
            && tx.isFinite && ty.isFinite && det.isFinite
        if allFinite && naturalWidth > 0 && naturalHeight > 0 && abs(det) >= 1e-9 {
            let p0x = tx
            let p0y = ty
            let p1x = a * naturalWidth + tx
            let p1y = b * naturalWidth + ty
            let p2x = c * naturalHeight + tx
            let p2y = d * naturalHeight + ty
            let p3x = a * naturalWidth + c * naturalHeight + tx
            let p3y = b * naturalWidth + d * naturalHeight + ty
            let loX = min(min(p0x, p1x), min(p2x, p3x))
            let hiX = max(max(p0x, p1x), max(p2x, p3x))
            let loY = min(min(p0y, p1y), min(p2y, p3y))
            let hiY = max(max(p0y, p1y), max(p2y, p3y))
            self.minX = loX
            self.minY = loY
            self.presW = max(hiX - loX, 1e-9)
            self.presH = max(hiY - loY, 1e-9)
            self.isValid = true
        } else {
            self.minX = 0
            self.minY = 0
            self.presW = max(naturalWidth, 1)
            self.presH = max(naturalHeight, 1)
            self.isValid = false
        }
    }

    private static func clampUnit(_ value: Double) -> Double {
        guard value.isFinite else { return 0.5 }
        return min(1.0, max(0.0, value))
    }

    /// Maps normalized presentation `[0, 1]` (top-left origin) to raw Vision
    /// `[0, 1]` (bottom-left origin, `orientation: .up`).
    public func presentationToVisionRaw(_ point: AnglePoint) -> AnglePoint {
        let nx = Self.clampUnit(point.x)
        let ny = Self.clampUnit(point.y)
        guard isValid else {
            return AnglePoint(x: nx, y: 1.0 - ny)
        }
        let px = minX + nx * presW
        let py = minY + ny * presH
        let dx = px - tx
        let dy = py - ty
        let rx = (d * dx - c * dy) / det
        let ry = (-b * dx + a * dy) / det
        return AnglePoint(
            x: Self.clampUnit(rx / naturalWidth),
            y: Self.clampUnit(1.0 - ry / naturalHeight)
        )
    }

    /// Maps raw Vision `[0, 1]` (bottom-left origin, `orientation: .up`) to
    /// normalized presentation `[0, 1]` (top-left origin).
    public func visionRawToPresentation(_ point: AnglePoint) -> AnglePoint {
        let vx = Self.clampUnit(point.x)
        let vy = Self.clampUnit(point.y)
        guard isValid else {
            return AnglePoint(x: vx, y: 1.0 - vy)
        }
        let rx = vx * naturalWidth
        let ry = (1.0 - vy) * naturalHeight
        let px = a * rx + c * ry + tx
        let py = b * rx + d * ry + ty
        return AnglePoint(
            x: Self.clampUnit((px - minX) / presW),
            y: Self.clampUnit((py - minY) / presH)
        )
    }
}

/// Pure coordinate-mapping and frame-decimation helpers for hardware Vision
/// object tracking (`VNTrackObjectRequest` on raw `CVPixelBuffer`s with
/// `orientation: .up`).
public enum AngleTrackVisionMapping: Sendable {
    /// Normalized Vision bounding box (bottom-left origin) plus offset back to
    /// the exact user seed point so seeds near frame borders never jump.
    public struct InitialVisionBox: Equatable, Sendable {
        public let x: Double
        public let y: Double
        public let width: Double
        public let height: Double
        public let centerOffsetX: Double
        public let centerOffsetY: Double

        public init(
            x: Double,
            y: Double,
            width: Double,
            height: Double,
            centerOffsetX: Double,
            centerOffsetY: Double
        ) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.centerOffsetX = centerOffsetX
            self.centerOffsetY = centerOffsetY
        }
    }

    private static func normalizedRotation(_ degrees: Int) -> Int {
        let r = ((degrees % 360) + 360) % 360
        switch r {
        case 90, 180, 270: return r
        default: return 0
        }
    }

    private static func clampUnit(_ value: Double) -> Double {
        guard value.isFinite else { return 0.5 }
        return min(1.0, max(0.0, value))
    }

    /// Maps normalized presentation coordinates `[0, 1]` (top-left origin) to
    /// raw `CVPixelBuffer` Vision coordinates (`orientation: .up`, bottom-left origin).
    public static func presentationToVisionRaw(_ point: AnglePoint, rotationDegrees: Int) -> AnglePoint {
        let px = clampUnit(point.x)
        let py = clampUnit(point.y)
        switch normalizedRotation(rotationDegrees) {
        case 90:
            return AnglePoint(x: py, y: px)
        case 180:
            return AnglePoint(x: 1.0 - px, y: py)
        case 270:
            return AnglePoint(x: 1.0 - py, y: 1.0 - px)
        default:
            return AnglePoint(x: px, y: 1.0 - py)
        }
    }

    /// Exact inverse of `presentationToVisionRaw` (all 4 rotations are involutions).
    public static func visionRawToPresentation(_ point: AnglePoint, rotationDegrees: Int) -> AnglePoint {
        let vx = clampUnit(point.x)
        let vy = clampUnit(point.y)
        switch normalizedRotation(rotationDegrees) {
        case 90:
            return AnglePoint(x: clampUnit(vy), y: clampUnit(vx))
        case 180:
            return AnglePoint(x: clampUnit(1.0 - vx), y: clampUnit(vy))
        case 270:
            return AnglePoint(x: clampUnit(1.0 - vy), y: clampUnit(1.0 - vx))
        default:
            return AnglePoint(x: clampUnit(vx), y: clampUnit(1.0 - vy))
        }
    }

    /// Computes a tight pixel-square normalized Vision tracking box centered on
    /// `center` (raw Vision coordinates, bottom-left origin) and clamped inside `[0, 1]`.
    public static func initialVisionBox(
        center: AnglePoint,
        rawWidth: Int,
        rawHeight: Int,
        relativeSide: Double = 0.065
    ) -> InitialVisionBox {
        let safeW = Double(max(rawWidth, 1))
        let safeH = Double(max(rawHeight, 1))
        let sidePx = min(max(min(safeW, safeH) * relativeSide, 44.0), 84.0)
        let width = min(0.14, max(0.035, sidePx / safeW))
        let height = min(0.14, max(0.035, sidePx / safeH))
        let cx = clampUnit(center.x)
        let cy = clampUnit(center.y)
        let x = min(max(cx - width * 0.5, 0.0), max(0.0, 1.0 - width))
        let y = min(max(cy - height * 0.5, 0.0), max(0.0, 1.0 - height))
        return InitialVisionBox(
            x: x,
            y: y,
            width: width,
            height: height,
            centerOffsetX: cx - (x + width * 0.5),
            centerOffsetY: cy - (y + height * 0.5)
        )
    }

    /// Decimates high-fps video streams to ~`1 / minStepUs` Hz (~60 Hz default)
    /// while guaranteeing both the seed frame and the final frame of the clip are sampled.
    public static func shouldSampleFrame(
        timestampUs: Int64,
        lastSampledPtsUs: Int64?,
        lastVideoPtsUs: Int64?,
        minStepUs: Int64 = 15_000
    ) -> Bool {
        guard let lastSampledPtsUs else { return true }
        if timestampUs - lastSampledPtsUs >= minStepUs {
            return true
        }
        if let lastVideoPtsUs,
           timestampUs >= lastVideoPtsUs - 2_000,
           timestampUs > lastSampledPtsUs {
            return true
        }
        return false
    }

    /// Zero-phase symmetric 3-tap smoothing `[0.2, 0.6, 0.2]` on interior
    /// auto-tracked samples when adjacent timestamps are within 120 ms.
    /// Never moves endpoints or manual samples.
    public static func smoothTrajectory(_ samples: [AngleTrackedSample]) -> [AngleTrackedSample] {
        guard samples.count >= 3 else { return samples }
        let maxGapUs: Int64 = 120_000
        var output = samples
        for i in 1..<(samples.count - 1) {
            let curr = samples[i]
            guard !curr.isManual else { continue }
            let prev = samples[i - 1]
            let next = samples[i + 1]
            let prevGap = curr.ptsUs - prev.ptsUs
            let nextGap = next.ptsUs - curr.ptsUs
            guard prevGap >= 0, prevGap <= maxGapUs,
                  nextGap >= 0, nextGap <= maxGapUs else { continue }
            let sx = 0.2 * prev.normalizedX + 0.6 * curr.normalizedX + 0.2 * next.normalizedX
            let sy = 0.2 * prev.normalizedY + 0.6 * curr.normalizedY + 0.2 * next.normalizedY
            output[i] = AngleTrackedSample(
                frameIndex: curr.frameIndex,
                ptsUs: curr.ptsUs,
                normalizedX: sx,
                normalizedY: sy,
                confidence: curr.confidence,
                isManual: false
            )
        }
        return output
    }
}
