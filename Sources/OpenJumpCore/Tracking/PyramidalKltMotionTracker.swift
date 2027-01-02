import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

public enum FreePointSeedQualityLevel: String, Equatable, Sendable {
    case good
    case fair
    case weak
}

public enum FreePointSeedIssue: String, Equatable, Sendable {
    case tooCloseToBorder
    case lowContrast
    case fewFeatures
    case oneDimensionalEdge
}

public struct FreePointSeedQuality: Equatable, Sendable {
    public let level: FreePointSeedQualityLevel
    public let cornerCount: Int
    public let templateScore: Double?
    public let issue: FreePointSeedIssue?

    public init(
        level: FreePointSeedQualityLevel,
        cornerCount: Int,
        templateScore: Double?,
        issue: FreePointSeedIssue?
    ) {
        self.level = level
        self.cornerCount = cornerCount
        self.templateScore = templateScore
        self.issue = issue
    }
}

/// Immutable snapshot of a healthy free-point tracker's template and
/// illumination LUT, safe to search asynchronously on a background queue.
public struct FreePointReacquireSnapshot: Sendable {
    public let seedTemplate: FreePointTemplate
    public let recentTemplate: FreePointTemplate?
    public let lumaGainLut: [UInt8]?

    public init(
        seedTemplate: FreePointTemplate,
        recentTemplate: FreePointTemplate?,
        lumaGainLut: [UInt8]?
    ) {
        self.seedTemplate = seedTemplate
        self.recentTemplate = recentTemplate
        self.lumaGainLut = lumaGainLut
    }

    /// Searches for the anchored point around `anchor` within `searchRadiusPx`.
    /// When `lumaGainLut` is present, only the local search crop is tone-mapped
    /// so wide-radius live re-acquisition remains fast.
    public func search(
        in frame: GrayscaleFrame,
        around anchor: TrackingPoint,
        searchRadiusPx: Int = 48,
        minScore: Double = 0.84
    ) -> (center: TrackingPoint, confidence: Double)? {
        guard anchor.x.isFinite, anchor.y.isFinite else { return nil }
        let searchFrame: GrayscaleFrame
        let localAnchor: TrackingPoint
        let offsetX: Int
        let offsetY: Int

        if let lut = lumaGainLut {
            let maxHalf = max(seedTemplate.halfSize, recentTemplate?.halfSize ?? 0)
            let pad = searchRadiusPx + maxHalf + 6
            let x0 = Int(floor(anchor.x - Double(pad))).clamped(to: 0...(frame.width - 1))
            let y0 = Int(floor(anchor.y - Double(pad))).clamped(to: 0...(frame.height - 1))
            let x1 = Int(ceil(anchor.x + Double(pad))).clamped(to: (x0 + 1)...frame.width)
            let y1 = Int(ceil(anchor.y + Double(pad))).clamped(to: (y0 + 1)...frame.height)
            let cropW = x1 - x0
            let cropH = y1 - y0
            var cropLuma = [UInt8](repeating: 0, count: cropW * cropH)
            for y in 0..<cropH {
                let srcRow = (y0 + y) * frame.stride + x0
                let dstRow = y * cropW
                for x in 0..<cropW {
                    cropLuma[dstRow + x] = lut[Int(frame.luma[srcRow + x])]
                }
            }
            guard let cropped = try? GrayscaleFrame(width: cropW, height: cropH, luma: cropLuma) else {
                return nil
            }
            searchFrame = cropped
            localAnchor = TrackingPoint(x: anchor.x - Double(x0), y: anchor.y - Double(y0))
            offsetX = x0
            offsetY = y0
        } else {
            searchFrame = frame
            localAnchor = anchor
            offsetX = 0
            offsetY = 0
        }

        func passes2DGuard(_ match: FreePointTemplate.Match) -> Bool {
            min(match.weightX, match.weightY) >= 0.25
                || (match.score >= 0.88 && max(match.weightX, match.weightY) >= 0.50)
        }

        if let seedMatch = seedTemplate.reacquire(
            frame: searchFrame,
            around: [localAnchor],
            searchRadiusPx: searchRadiusPx,
            minScore: minScore,
            minAxisSharpnessWeight: 0.42
        ), passes2DGuard(seedMatch) {
            return (
                center: TrackingPoint(
                    x: seedMatch.refinedCenter.x + Double(offsetX),
                    y: seedMatch.refinedCenter.y + Double(offsetY)
                ),
                confidence: seedMatch.score
            )
        }

        if let recent = recentTemplate,
           let recentMatch = recent.reacquire(
               frame: searchFrame,
               around: [localAnchor],
               searchRadiusPx: searchRadiusPx,
               minScore: max(minScore + 0.03, 0.87),
               minAxisSharpnessWeight: 0.48
           ), passes2DGuard(recentMatch) {
            return (
                center: TrackingPoint(
                    x: recentMatch.refinedCenter.x + Double(offsetX),
                    y: recentMatch.refinedCenter.y + Double(offsetY)
                ),
                confidence: recentMatch.score
            )
        }
        return nil
    }
}

/// Pyramidal Lucas–Kanade motion tracker (Slice 9A), spec-scoped port of
/// the Kotlin `PyramidalKltMotionTracker` behavior: Gaussian pyramid
/// (5-tap blur + 2× downsample), iterative LK with forward–backward
/// verification, robust median/MAD aggregation (`RobustMotionEstimator`),
/// ZNCC free-point template re-anchoring (`FreePointTemplate`), feature
/// replenishment, and the uncertain→lost budgets from Kotlin `Config`.
/// Fully deterministic: same input frames produce identical outputs.
public final class PyramidalKltMotionTracker {
    public let config: TrackingConfig
    private let absoluteMinimumFeatures = 4

    private struct LevelTemplate {
        let vals: [Double]
        let ix: [Double]
        let iy: [Double]
        let aXX: Double
        let aXY: Double
        let aYY: Double
        let invDet: Double
    }

    private struct FeatureTrack {
        var position: TrackingPoint
        var age: Int
        var templates: [LevelTemplate?]
    }

    private var tracks: [FeatureTrack] = []
    private var pyramidA: [PyramidLevel] = []
    private var pyramidB: [PyramidLevel] = []
    private var hasPreviousPyramid = false
    private var previousIsA = true
    private var blurScratch: [Float] = []
    private var prevValScratch: [Double] = []
    private var ixScratch: [Double] = []
    private var iyScratch: [Double] = []
    private var patchScratch: [Double] = []
    private var gradXXScratch: [Float] = []
    private var gradXYScratch: [Float] = []
    private var gradYYScratch: [Float] = []
    private var smoothXXScratch: [Float] = []
    private var smoothXYScratch: [Float] = []
    private var smoothYYScratch: [Float] = []
    private var scoreScratch: [Float] = []
    private var center: TrackingPoint?
    private var template: FreePointTemplate?
    private var recentTemplate: FreePointTemplate?
    private var lastRecentTemplateFrame: Int = 0
    private var plateTarget: PlateEllipseTarget?
    private var rimSignature: EllipticalRimSignature?
    private var lastTimestampUs: Int64?
    private var regionHalfWidth: Double = 55.0
    private var regionHalfHeight: Double = 55.0
    private var seedCoreLuma: Double?
    private var seedCoreSpan: Int = 255
    private var velocityXPxPerSec: Double = 0.0
    private var velocityYPxPerSec: Double = 0.0
    private var hasVelocityEstimate = false
    private var trackedFrameCount = 0
    private var lastDisplacement = TrackingPoint(x: 0, y: 0)
    private var uncertainFrames = 0
    private var uncertainStartUs: Int64?
    private var lost = false
    /// Fixed monotonic contrast-gain mapping locked for the whole set when
    /// the seeded ROI is genuinely dim (Android `lumaGainLut` parity).
    internal private(set) var lumaGainLut: [UInt8]?
    private var lumaGainFloatLut: [Float]?

    public init(config: TrackingConfig = TrackingConfig()) {
        self.config = config
    }

    /// Currently active feature positions (diagnostics/tests).
    public var activeFeaturePoints: [TrackingPoint] { tracks.map(\.position) }

    /// Learned elliptical plate rim signature for the active plate track, if any.
    public var plateRimSignature: EllipticalRimSignature? { rimSignature }

    public func reset() {
        tracks = []
        pyramidA.removeAll()
        pyramidB.removeAll()
        hasPreviousPyramid = false
        previousIsA = true
        blurScratch.removeAll()
        prevValScratch.removeAll()
        ixScratch.removeAll()
        iyScratch.removeAll()
        patchScratch.removeAll()
        gradXXScratch.removeAll()
        gradXYScratch.removeAll()
        gradYYScratch.removeAll()
        smoothXXScratch.removeAll()
        smoothXYScratch.removeAll()
        smoothYYScratch.removeAll()
        scoreScratch.removeAll()
        center = nil
        template = nil
        recentTemplate = nil
        lastRecentTemplateFrame = 0
        plateTarget = nil
        rimSignature = nil
        lastTimestampUs = nil
        lastDisplacement = TrackingPoint(x: 0, y: 0)
        regionHalfWidth = 55.0
        regionHalfHeight = 55.0
        seedCoreLuma = nil
        seedCoreSpan = 255
        velocityXPxPerSec = 0.0
        velocityYPxPerSec = 0.0
        hasVelocityEstimate = false
        trackedFrameCount = 0
        uncertainFrames = 0
        uncertainStartUs = nil
        lost = false
        lumaGainLut = nil
        lumaGainFloatLut = nil
    }

    /// Locks one monotonic contrast-gain mapping for the whole set when the
    /// seeded region is genuinely dim. Bright/normal scenes and flat seeds
    /// stay untouched (`nil`). Android `computeDimSceneGainLut` parity:
    /// 1) uniform dim scene → linear stretch over the ROI; 2) dark garment
    /// core against a bright gym → piecewise-linear shadow boost.
    private func computeDimSceneGainLut(
        frame: GrayscaleFrame,
        center: TrackingPoint,
        halfWidth: Double,
        halfHeight: Double,
        isFreePoint: Bool
    ) -> [UInt8]? {
        let regionW = halfWidth * 2.0
        let regionH = halfHeight * 2.0
        let halfW = regionW / 2.0 + 12.0
        let halfH = regionH / 2.0 + 12.0
        let x0 = Int(floor(center.x - halfW)).clamped(to: 0...(frame.width - 1))
        let y0 = Int(floor(center.y - halfH)).clamped(to: 0...(frame.height - 1))
        let x1 = Int(ceil(center.x + halfW)).clamped(to: (x0 + 1)...frame.width)
        let y1 = Int(ceil(center.y + halfH)).clamped(to: (y0 + 1)...frame.height)
        var minV = 255
        var maxV = 0
        for y in y0..<y1 {
            let row = y * frame.stride
            for x in x0..<x1 {
                let v = Int(frame.luma[row + x])
                if v < minV { minV = v }
                if v > maxV { maxV = v }
            }
        }
        let span = maxV - minV
        if (10...95).contains(span) && maxV < 150 {
            let offset = max(minV - 4, 0)
            let gain = min(max(190.0 / Double(span), 1.25), 4.5)
            return (0..<256).map { v in
                UInt8(min(max(Int((Double(v - offset) * gain)), 0), 255))
            }
        }
        guard isFreePoint else { return nil }
        let coreHalfW = max(regionW * 0.23, 8.0)
        let coreHalfH = max(regionH * 0.23, 8.0)
        let cx0 = Int(floor(center.x - coreHalfW)).clamped(to: 0...(frame.width - 1))
        let cy0 = Int(floor(center.y - coreHalfH)).clamped(to: 0...(frame.height - 1))
        let cx1 = Int(ceil(center.x + coreHalfW)).clamped(to: (cx0 + 1)...frame.width)
        let cy1 = Int(ceil(center.y + coreHalfH)).clamped(to: (cy0 + 1)...frame.height)
        var histogram = [Int](repeating: 0, count: 256)
        var count = 0
        for y in cy0..<cy1 {
            let row = y * frame.stride
            for x in cx0..<cx1 {
                histogram[Int(frame.luma[row + x])] += 1
                count += 1
            }
        }
        guard count >= 64 else { return nil }
        let p5 = Self.histogramPercentile(histogram, total: count, q: 0.05)
        let p50 = Self.histogramPercentile(histogram, total: count, q: 0.50)
        let p95 = Self.histogramPercentile(histogram, total: count, q: 0.95)
        let coreSpan = p95 - p5
        guard p50 < 85, p95 < 115, (6...75).contains(coreSpan) else { return nil }
        let floorIn = max(p5 - 8, 0)
        let kneeIn = min(max(p95 + 18, floorIn + 36), 135)
        let kneeOut = 165.0
        let lowSlope = min(max(kneeOut / Double(kneeIn - floorIn), 1.4), 2.4)
        let kneeY = min(Double(kneeIn - floorIn) * lowSlope, 195.0)
        let highSpan = Double(max(255 - kneeIn, 1))
        return (0..<256).map { v in
            let mapped: Double
            if v <= floorIn {
                mapped = 0
            } else if v <= kneeIn {
                mapped = Double(v - floorIn) * lowSlope
            } else {
                mapped = kneeY + Double(v - kneeIn) / highSpan * (255.0 - kneeY)
            }
            return UInt8(min(max(Int(mapped.rounded()), 0), 255))
        }
    }

    private func applyingLumaGain(frame: GrayscaleFrame) -> GrayscaleFrame {
        guard let lut = lumaGainLut else { return frame }
        var luma = frame.luma
        for index in luma.indices {
            luma[index] = lut[Int(luma[index])]
        }
        return (try? GrayscaleFrame(
            width: frame.width, height: frame.height, luma: luma, stride: frame.stride
        )) ?? frame
    }

    private static func histogramPercentile(_ histogram: [Int], total: Int, q: Double) -> Int {
        let target = min(max(Int(Double(total) * q), 1), total)
        var accumulated = 0
        for value in 0..<256 {
            accumulated += histogram[value]
            if accumulated >= target { return value }
        }
        return 255
    }

    private func localPatchSpan(
        frame: GrayscaleFrame, x: Double, y: Double, halfRadius: Int, lut: [UInt8]? = nil
    ) -> Int {
        let cx = Int(x.rounded())
        let cy = Int(y.rounded())
        let x0 = min(max(cx - halfRadius, 0), frame.width - 1)
        let y0 = min(max(cy - halfRadius, 0), frame.height - 1)
        let x1 = min(max(cx + halfRadius, x0), frame.width - 1)
        let y1 = min(max(cy + halfRadius, y0), frame.height - 1)
        var mn = 255
        var mx = 0
        for py in y0...y1 {
            let row = py * frame.stride
            for px in x0...x1 {
                let raw = Int(frame.luma[row + px])
                let v = lut.map { Int($0[raw]) } ?? raw
                if v < mn { mn = v }
                if v > mx { mx = v }
            }
        }
        return max(mx - mn, 0)
    }

    private func localPatchMean(
        frame: GrayscaleFrame, x: Double, y: Double, halfRadius: Int, lut: [UInt8]? = nil
    ) -> Double {
        let cx = Int(x.rounded())
        let cy = Int(y.rounded())
        let x0 = min(max(cx - halfRadius, 0), frame.width - 1)
        let y0 = min(max(cy - halfRadius, 0), frame.height - 1)
        let x1 = min(max(cx + halfRadius, x0), frame.width - 1)
        let y1 = min(max(cy + halfRadius, y0), frame.height - 1)
        var sum = 0
        var count = 0
        for py in y0...y1 {
            let row = py * frame.stride
            for px in x0...x1 {
                let raw = Int(frame.luma[row + px])
                sum += lut.map { Int($0[raw]) } ?? raw
                count += 1
            }
        }
        return count > 0 ? Double(sum) / Double(count) : 128.0
    }

    private func coreLumaStats(
        frame: GrayscaleFrame, center: TrackingPoint
    ) -> (median: Double, rawSpan: Int) {
        let cx = Int(center.x.rounded())
        let cy = Int(center.y.rounded())
        let x0 = min(max(cx - 7, 0), frame.width - 1)
        let y0 = min(max(cy - 7, 0), frame.height - 1)
        let x1 = min(max(cx + 8, x0 + 1), frame.width)
        let y1 = min(max(cy + 8, y0 + 1), frame.height)
        var histogram = [Int](repeating: 0, count: 256)
        var count = 0
        for y in y0..<y1 {
            let row = y * frame.stride
            for x in x0..<x1 {
                histogram[Int(frame.luma[row + x])] += 1
                count += 1
            }
        }
        guard count > 0 else { return (128.0, 255) }
        let p5 = Self.histogramPercentile(histogram, total: count, q: 0.05)
        let p50 = Self.histogramPercentile(histogram, total: count, q: 0.50)
        let p95 = Self.histogramPercentile(histogram, total: count, q: 0.95)
        return (Double(p50), p95 - p5)
    }

    private func rawCoreSpan(frame: GrayscaleFrame, center: TrackingPoint) -> Int {
        let cx = Int(center.x.rounded())
        let cy = Int(center.y.rounded())
        let x0 = min(max(cx - 7, 0), frame.width - 1)
        let y0 = min(max(cy - 7, 0), frame.height - 1)
        let x1 = min(max(cx + 8, x0 + 1), frame.width)
        let y1 = min(max(cy + 8, y0 + 1), frame.height)
        var histogram = [Int](repeating: 0, count: 256)
        var count = 0
        for y in y0..<y1 {
            let row = y * frame.stride
            for x in x0..<x1 {
                histogram[Int(frame.luma[row + x])] += 1
                count += 1
            }
        }
        guard count > 0 else { return 255 }
        return Self.histogramPercentile(histogram, total: count, q: 0.95)
            - Self.histogramPercentile(histogram, total: count, q: 0.05)
    }

    private func clampedRegion(
        center: TrackingPoint, halfWidth: Double, halfHeight: Double,
        frameWidth: Int, frameHeight: Int
    ) -> TrackingPoint {
        let x = min(max(center.x, halfWidth), max(halfWidth, Double(frameWidth - 1) - halfWidth))
        let y = min(max(center.y, halfHeight), max(halfHeight, Double(frameHeight - 1) - halfHeight))
        return TrackingPoint(x: x, y: y)
    }

    public func initialize(
        frame: GrayscaleFrame,
        timestampUs: Int64,
        seed: TrackingPoint,
        plateTarget: PlateEllipseTarget? = nil
    ) -> TrackingObservation {
        reset()
        let resolvedPlate = plateTarget.flatMap { $0.semiMinorPx >= 10.0 ? $0 : nil }
        self.plateTarget = resolvedPlate

        let maxW = max(Double(frame.width) - 4.0, 1.0)
        let maxH = max(Double(frame.height) - 4.0, 1.0)
        let regionW: Double
        let regionH: Double
        if let plate = resolvedPlate {
            let c = abs(cos(plate.angleRadians))
            let s = abs(sin(plate.angleRadians))
            let bboxW = 2.0 * (plate.semiMajorPx * plate.semiMajorPx * c * c
                + plate.semiMinorPx * plate.semiMinorPx * s * s).squareRoot()
            let bboxH = 2.0 * (plate.semiMajorPx * plate.semiMajorPx * s * s
                + plate.semiMinorPx * plate.semiMinorPx * c * c).squareRoot()
            regionW = min(max(bboxW, 32.0), min(maxW, 240.0))
            regionH = min(max(bboxH, 32.0), min(maxH, 240.0))
        } else {
            let side = min(max(min(Double(frame.width), Double(frame.height)) * 0.16, 48.0), 96.0)
            let clamped = min(side, min(maxW, maxH))
            regionW = clamped
            regionH = clamped
        }
        regionHalfWidth = regionW / 2.0
        regionHalfHeight = regionH / 2.0
        // Keep the user's seed as the reference point even near a border; the
        // region may extend outside the frame while feature extraction is
        // clipped to the image. (Android clamps the region center, which would
        // add a static offset to the first sample.)
        let initialCenter = seed
        center = initialCenter

        lumaGainLut = computeDimSceneGainLut(
            frame: frame, center: initialCenter,
            halfWidth: regionHalfWidth, halfHeight: regionHalfHeight,
            isFreePoint: resolvedPlate == nil
        )
        lumaGainFloatLut = lumaGainLut?.map { Float($0) }
        let workingFrame = applyingLumaGain(frame: frame)
        if let resolvedPlate {
            rimSignature = EllipticalPlateReanchor.learnSignature(
                frame: frame, seedCenter: initialCenter, target: resolvedPlate
            )
            template = nil
            seedCoreLuma = nil
            seedCoreSpan = 255
        } else {
            template = FreePointTemplate.capture(frame: workingFrame, seed: initialCenter)
            let stats = coreLumaStats(frame: workingFrame, center: initialCenter)
            seedCoreLuma = stats.median
            seedCoreSpan = rawCoreSpan(frame: frame, center: initialCenter)
        }
        buildPyramid(frame: workingFrame, into: &pyramidA)
        hasPreviousPyramid = !pyramidA.isEmpty
        previousIsA = true

        tracks = seedFeatures(
            frame: workingFrame,
            pyramid: pyramidA,
            center: initialCenter,
            halfWidth: regionHalfWidth,
            halfHeight: regionHalfHeight,
            existing: [],
            plate: resolvedPlate
        )
        // Universal free-point resilience (empty barbell, pull-ups, dark gym clothing):
        // if the tight initial ROI found too few corners, widen the search window
        // once (1.45×, capped at 136 px) before giving up (Android parity).
        if resolvedPlate == nil && tracks.count < config.minimumFeatures {
            let expandedW = min(max(regionW * 1.45, regionW), min(maxW, 136.0))
            let expandedH = min(max(regionH * 1.45, regionH), min(maxH, 136.0))
            if expandedW > regionW + 1.0 || expandedH > regionH + 1.0 {
                regionHalfWidth = expandedW / 2.0
                regionHalfHeight = expandedH / 2.0
                let added = seedFeatures(
                    frame: workingFrame,
                    pyramid: pyramidA,
                    center: initialCenter,
                    halfWidth: regionHalfWidth,
                    halfHeight: regionHalfHeight,
                    existing: tracks.map(\.position),
                    plate: nil
                )
                tracks.append(contentsOf: added)
            }
        }

        let featurePoints = tracks.map(\.position)
        let activeW = regionHalfWidth * 2.0
        let activeH = regionHalfHeight * 2.0
        let coverage = RobustMotionEstimator.spatialCoverage(
            of: featurePoints, width: activeW, height: activeH
        )
        let effectiveCoverage: Double
        if resolvedPlate == nil {
            let span = RobustMotionEstimator.linearSpanCoverage(
                of: featurePoints, width: activeW, height: activeH
            )
            effectiveCoverage = max(coverage, span * 0.22)
        } else {
            effectiveCoverage = coverage
        }
        let support = min(max(Double(featurePoints.count) / Double(config.minimumFeatures), 0.0), 1.0)
        let coverageScore = min(max(
            effectiveCoverage / 0.15,
            resolvedPlate == nil ? 0.18 : 0.0
        ), 1.0)
        let rawConfidence = pow(min(max(support * coverageScore, 0.0), 1.0), 0.5)
        let rimBackedInit = rimSignature != nil && featurePoints.count < absoluteMinimumFeatures
        let templateBackedInit: Bool = {
            guard resolvedPlate == nil,
                  featurePoints.count < absoluteMinimumFeatures,
                  let activeTemplate = template,
                  let match = activeTemplate.refineCenter(
                      frame: workingFrame,
                      predictedCenter: initialCenter,
                      searchRadiusPx: 2,
                      minScore: 0.95
                  ) else { return false }
            return max(match.weightX, match.weightY) >= 0.35
        }()
        let confidence = (rimBackedInit || templateBackedInit) ? max(rawConfidence, 0.45) : rawConfidence
        let status: TrackingStatus
        if rimBackedInit || templateBackedInit {
            status = .uncertain
        } else if featurePoints.count < absoluteMinimumFeatures {
            status = .lost
        } else if featurePoints.count < config.minimumFeatures || confidence < config.trackingConfidenceThreshold {
            status = .uncertain
        } else {
            status = .tracked
        }
        uncertainFrames = status == .uncertain ? 1 : 0
        uncertainStartUs = status == .uncertain ? timestampUs : nil
        lastTimestampUs = timestampUs
        lost = status == .lost
        if lost {
            return TrackingObservation(
                timestampUs: timestampUs, point: nil, confidence: 0, status: .lost
            )
        }
        return TrackingObservation(
            timestampUs: timestampUs, point: initialCenter, confidence: confidence,
            status: status, kind: .klt
        )
    }

    public func track(frame: GrayscaleFrame, timestampUs: Int64) -> TrackingObservation {
        if lost {
            return TrackingObservation(timestampUs: timestampUs, point: nil, confidence: 0, status: .lost)
        }
        guard let previousCenter = center, hasPreviousPyramid else {
            lost = true
            return TrackingObservation(timestampUs: timestampUs, point: nil, confidence: 0, status: .lost)
        }
        guard frame.width == pyramidA.first?.width ?? frame.width, frame.height == pyramidA.first?.height ?? frame.height else {
            lost = true
            tracks = []
            return TrackingObservation(timestampUs: timestampUs, point: nil, confidence: 0, status: .lost)
        }
        if let previousTimestamp = lastTimestampUs, timestampUs <= previousTimestamp {
            lost = true
            tracks = []
            return TrackingObservation(timestampUs: timestampUs, point: nil, confidence: 0, status: .lost)
        }
        let previousTimestamp = lastTimestampUs ?? timestampUs
        let dtSec = min(max(Double(timestampUs - previousTimestamp) / 1_000_000.0, 1e-4), 0.25)

        // Kinematic displacement prediction bounded to physically plausible motion.
        // Free-point barbell/pull-up lifts can move 30+ px/frame at 30 fps.
        let maxPredStepPx: Double = {
            if let plate = plateTarget {
                return max(14.0, plate.semiMajorPx * 0.65)
            }
            return max(24.0, min(Double(frame.width), Double(frame.height)) * 0.14)
        }()
        let rawPredDx = hasVelocityEstimate ? velocityXPxPerSec * dtSec : 0.0
        let rawPredDy = hasVelocityEstimate ? velocityYPxPerSec * dtSec : 0.0
        let predNorm = hypot(rawPredDx, rawPredDy)
        let predScale = (predNorm > maxPredStepPx && predNorm > 1e-9) ? maxPredStepPx / predNorm : 1.0
        let predDx = rawPredDx * predScale
        let predDy = rawPredDy * predScale
        let predictedCenter = TrackingPoint(
            x: min(max(previousCenter.x + predDx, 0.0), Double(max(frame.width - 1, 0))),
            y: min(max(previousCenter.y + predDy, 0.0), Double(max(frame.height - 1, 0)))
        )

        var cachedWorkingFrame: GrayscaleFrame?
        func resolveWorkingFrame() -> GrayscaleFrame {
            if let cachedWorkingFrame { return cachedWorkingFrame }
            let computed = applyingLumaGain(frame: frame)
            cachedWorkingFrame = computed
            return computed
        }
        if previousIsA {
            buildPyramid(frame: frame, into: &pyramidB, applyGainLut: lumaGainFloatLut != nil)
        } else {
            buildPyramid(frame: frame, into: &pyramidA, applyGainLut: lumaGainFloatLut != nil)
        }
        defer { previousIsA.toggle() }

        let attempted = tracks.count
        var rawMotions: [RobustMotionEstimator.FeatureMotion] = []
        var rawMotionIndices: [Int] = []
        var rawPositions: [TrackingPoint] = []
        rawMotions.reserveCapacity(attempted)
        rawMotionIndices.reserveCapacity(attempted)
        rawPositions.reserveCapacity(attempted)
        let guessDx = hasVelocityEstimate ? predDx : lastDisplacement.x
        let guessDy = hasVelocityEstimate ? predDy : lastDisplacement.y
        let forwardToleranceSq = config.forwardBackwardTolerancePx * config.forwardBackwardTolerancePx
        for (index, track) in tracks.enumerated() {
            let start = track.position
            let guess = TrackingPoint(
                x: start.x + guessDx, y: start.y + guessDy
            )
            let fwdResult: TrackingPoint? = previousIsA
                ? trackForward(track: track, current: pyramidB, guess: guess)
                : trackForward(track: track, current: pyramidA, guess: guess)
            guard let result = fwdResult else { continue }
            let bwdResult: TrackingPoint? = previousIsA
                ? trackPoint(previous: pyramidB, current: pyramidA, start: result, guess: start)
                : trackPoint(previous: pyramidA, current: pyramidB, start: result, guess: start)
            guard let back = bwdResult else { continue }
            let dx = back.x - start.x
            let dy = back.y - start.y
            guard dx * dx + dy * dy <= forwardToleranceSq else { continue }
            rawMotions.append(RobustMotionEstimator.FeatureMotion(from: start, to: result))
            rawMotionIndices.append(index)
            rawPositions.append(result)
        }

        // Free-point flat-patch guard: 7x7 patch span >= 9 px (Android v1.6).
        var motions: [RobustMotionEstimator.FeatureMotion] = []
        var motionIndices: [Int] = []
        var trackedPositions: [TrackingPoint] = []
        var trackedSpans: [Int] = []
        motions.reserveCapacity(rawMotions.count)
        motionIndices.reserveCapacity(rawMotions.count)
        trackedPositions.reserveCapacity(rawMotions.count)
        trackedSpans.reserveCapacity(rawMotions.count)
        if plateTarget == nil {
            for i in rawMotions.indices {
                let span = localPatchSpan(
                    frame: frame, x: rawPositions[i].x, y: rawPositions[i].y, halfRadius: 3, lut: lumaGainLut
                )
                if span >= 9 {
                    motions.append(rawMotions[i])
                    motionIndices.append(rawMotionIndices[i])
                    trackedPositions.append(rawPositions[i])
                    trackedSpans.append(span)
                }
            }
        } else {
            motions = rawMotions
            motionIndices = rawMotionIndices
            trackedPositions = rawPositions
            trackedSpans = [Int](repeating: 28, count: rawMotions.count)
        }
        let matureMask: [Bool] = motionIndices.map {
            tracks.indices.contains($0) && tracks[$0].age >= 2
        }
        var featureWeights: [Double]?
        var coreMask: [Bool]?
        if plateTarget == nil && !motions.isEmpty {
            let halfExtent = min(regionHalfWidth, regionHalfHeight)
            let sigma = max(halfExtent * 0.85, 12.0)
            let coreRadius = halfExtent * 0.62
            let coreLumaRef = seedCoreLuma
            let uniformCore = seedCoreSpan < 55
            var weights = [Double](repeating: 1.0, count: motions.count)
            var core = [Bool](repeating: false, count: motions.count)
            for i in motions.indices {
                let motion = motions[i]
                let dist = hypot(
                    motion.from.x - previousCenter.x, motion.from.y - previousCenter.y
                )
                let radialWeight = exp(-0.5 * (dist / sigma) * (dist / sigma))
                let ageWeight: Double = (tracks.indices.contains(motionIndices[i])
                    && tracks[motionIndices[i]].age >= 2) ? 1.35 : 1.0
                let contrastWeight = min(max(Double(trackedSpans[i]) / 28.0, 0.35), 1.25)
                var affinityWeight = 1.0
                if uniformCore, let coreLumaRef, dist > halfExtent * 0.52 {
                    let lumaDiff = abs(localPatchMean(
                        frame: frame, x: motion.from.x, y: motion.from.y, halfRadius: 2, lut: lumaGainLut
                    ) - coreLumaRef)
                    if lumaDiff > 75.0 {
                        affinityWeight = 0.20
                    } else if lumaDiff > 45.0 {
                        affinityWeight = 0.55
                    }
                }
                weights[i] = radialWeight * ageWeight * contrastWeight * affinityWeight
                core[i] = dist <= coreRadius
            }
            featureWeights = weights
            coreMask = core
        }

        let estimate = RobustMotionEstimator.estimate(
            attemptedFeatures: attempted,
            motions: motions,
            regionWidth: regionHalfWidth * 2.0,
            regionHeight: regionHalfHeight * 2.0,
            minimumSupport: config.minimumFeatures,
            plateEllipse: plateTarget,
            plateCenter: previousCenter,
            predictedDx: predDx,
            predictedDy: predDy,
            hasVelocityPrediction: hasVelocityEstimate,
            matureMask: matureMask,
            featureWeights: featureWeights,
            coreMask: coreMask
        )
        lastTimestampUs = timestampUs
        trackedFrameCount += 1

        let activeRim = rimSignature
        let activeTemplate = template

        // Loss path: try calibrated rim fallback (plate) or ZNCC template fallback
        // (free point) within the 5-frame / 250 ms budget.
        if estimate == nil
            || (estimate?.inliers.count ?? 0) < absoluteMinimumFeatures
            || (estimate?.confidence ?? 0.0) < config.lostConfidenceThreshold {
            if let sig = activeRim {
                let expandedBand = max(6.0, min(22.0, sig.semiMajorPx * 0.34))
                let maxCorr = max(10.0, sig.semiMajorPx * 0.42)
                var rimFallback = EllipticalPlateReanchor.refineCenter(
                    frame: frame, predictedCenter: predictedCenter, signature: sig,
                    maxCorrectionPx: maxCorr, searchBandOverride: expandedBand,
                    minSupportOverride: 0.45, minSectorsOverride: 6,
                    requireWellConditioned: true
                )
                if rimFallback == nil && predNorm >= 1.0 {
                    rimFallback = EllipticalPlateReanchor.refineCenter(
                        frame: frame, predictedCenter: previousCenter, signature: sig,
                        maxCorrectionPx: maxCorr, searchBandOverride: expandedBand,
                        minSupportOverride: 0.45, minSectorsOverride: 6,
                        requireWellConditioned: true
                    )
                }
                if let rimFallback {
                    let strongRimLock = rimFallback.supportFraction >= 0.55
                        && rimFallback.coveredSectors >= 7
                        && rimFallback.medianResidualPx <= 1.2
                    let withinBudget: Bool
                    if strongRimLock {
                        uncertainFrames = 0
                        uncertainStartUs = nil
                        withinBudget = true
                    } else {
                        if uncertainStartUs == nil { uncertainStartUs = timestampUs }
                        uncertainFrames += 1
                        let elapsedUs = timestampUs - (uncertainStartUs ?? timestampUs)
                        withinBudget = uncertainFrames < config.maximumUncertainFrames
                            || elapsedUs <= config.maximumUncertainDurationUs
                    }
                    if withinBudget {
                        let recovered = TrackingPoint(
                            x: min(max(rimFallback.center.x, 0.0), Double(max(frame.width - 1, 0))),
                            y: min(max(rimFallback.center.y, 0.0), Double(max(frame.height - 1, 0)))
                        )
                        updateKinematicVelocity(
                            from: previousCenter, to: recovered, dtSec: dtSec,
                            alpha: strongRimLock ? 0.50 : 0.35
                        )
                        lastDisplacement = TrackingPoint(
                            x: recovered.x - previousCenter.x, y: recovered.y - previousCenter.y
                        )
                        center = recovered
                        tracks = previousIsA
                            ? seedFeatures(
                                frame: resolveWorkingFrame(), pyramid: pyramidB, center: recovered,
                                halfWidth: regionHalfWidth, halfHeight: regionHalfHeight,
                                existing: [], plate: plateTarget
                            )
                            : seedFeatures(
                                frame: resolveWorkingFrame(), pyramid: pyramidA, center: recovered,
                                halfWidth: regionHalfWidth, halfHeight: regionHalfHeight,
                                existing: [], plate: plateTarget
                            )
                        let rimConfidence = strongRimLock
                            ? min(max(rimFallback.supportFraction * 0.95, 0.65), 0.88)
                            : min(max(rimFallback.supportFraction * 0.85, 0.35), 0.75)
                        return TrackingObservation(
                            timestampUs: timestampUs, point: recovered,
                            confidence: rimConfidence,
                            status: strongRimLock ? .tracked : .uncertain,
                            kind: .templateReanchor
                        )
                    }
                }
            }
            if activeRim == nil, let activeTemplate {
                let wf = resolveWorkingFrame()
                let recoveryRadius = min(32, max(18, Int((regionHalfWidth * 0.65).rounded())))
                let anchors = predNorm >= 2.0 ? [predictedCenter, previousCenter] : [predictedCenter]
                let match = activeTemplate.reacquire(
                    frame: wf,
                    around: anchors,
                    searchRadiusPx: recoveryRadius,
                    minScore: 0.78,
                    minAxisSharpnessWeight: 0.40
                ) ?? recentTemplate?.reacquire(
                    frame: wf,
                    around: anchors,
                    searchRadiusPx: recoveryRadius,
                    minScore: 0.84,
                    minAxisSharpnessWeight: 0.45
                )
                if let match {
                    let strongTemplateLock = (match.score >= 0.86 && min(match.weightX, match.weightY) >= 0.30)
                        || (match.score >= 0.88 && max(match.weightX, match.weightY) >= 0.50)
                    let withinBudget: Bool
                    if strongTemplateLock {
                        uncertainFrames = 0
                        uncertainStartUs = nil
                        withinBudget = true
                    } else {
                        if uncertainStartUs == nil { uncertainStartUs = timestampUs }
                        uncertainFrames += 1
                        let elapsedUs = timestampUs - (uncertainStartUs ?? timestampUs)
                        withinBudget = uncertainFrames < config.maximumUncertainFrames
                            || elapsedUs <= config.maximumUncertainDurationUs
                    }
                    if withinBudget {
                        let recovered: TrackingPoint
                        if strongTemplateLock {
                            recovered = TrackingPoint(
                                x: min(max(match.refinedCenter.x, 0.0), Double(max(frame.width - 1, 0))),
                                y: min(max(match.refinedCenter.y, 0.0), Double(max(frame.height - 1, 0)))
                            )
                        } else {
                            recovered = match.fuseWithPrediction(
                                predictedCenter: predictedCenter, baseBlend: 0.90,
                                maxStepPx: Double(recoveryRadius),
                                frameWidth: frame.width, frameHeight: frame.height
                            )
                        }
                        updateKinematicVelocity(
                            from: previousCenter, to: recovered, dtSec: dtSec,
                            alpha: strongTemplateLock ? 0.50 : 0.35
                        )
                        lastDisplacement = TrackingPoint(
                            x: recovered.x - previousCenter.x, y: recovered.y - previousCenter.y
                        )
                        center = recovered
                        tracks = previousIsA
                            ? seedFeatures(
                                frame: wf, pyramid: pyramidB, center: recovered,
                                halfWidth: regionHalfWidth, halfHeight: regionHalfHeight,
                                existing: [], plate: plateTarget
                            )
                            : seedFeatures(
                                frame: wf, pyramid: pyramidA, center: recovered,
                                halfWidth: regionHalfWidth, halfHeight: regionHalfHeight,
                                existing: [], plate: plateTarget
                            )
                        let templateConfidence = strongTemplateLock
                            ? min(max(match.score * 0.92, 0.55), 0.90)
                            : min(max(match.score * 0.72, 0.30), 0.70)
                        return TrackingObservation(
                            timestampUs: timestampUs, point: recovered,
                            confidence: templateConfidence,
                            status: strongTemplateLock ? .reanchored : .uncertain,
                            kind: .templateReanchor
                        )
                    }
                }
            }
            lost = true
            tracks = []
            return TrackingObservation(timestampUs: timestampUs, point: nil, confidence: 0, status: .lost)
        }

        let resolvedEstimate = estimate!
        let baseCenter = TrackingPoint(
            x: min(max(previousCenter.x + resolvedEstimate.dx, 0.0), Double(max(frame.width - 1, 0))),
            y: min(max(previousCenter.y + resolvedEstimate.dy, 0.0), Double(max(frame.height - 1, 0)))
        )
        var nextCenter = baseCenter
        let weak = resolvedEstimate.inliers.count < config.minimumFeatures
            || resolvedEstimate.confidence < config.trackingConfidenceThreshold
            || resolvedEstimate.spatialCoverage < 0.05
        var rimAnchoredStrongly = false
        var templateAnchoredStrongly = false

        if let sig = activeRim,
           weak || trackedFrameCount % max(config.reanchorIntervalFrames, 1) == 0 {
            if let rimEstimate = EllipticalPlateReanchor.refineCenter(
                frame: frame, predictedCenter: nextCenter, signature: sig
            ) {
                let kltPrecision: Double = weak
                    ? max(2.0, Double(resolvedEstimate.inliers.count) * 0.30)
                    : max(6.0, Double(resolvedEstimate.inliers.count) * 0.75 * resolvedEstimate.confidence)
                nextCenter = rimEstimate.fuseWithPrediction(
                    predictedCenter: nextCenter,
                    kltPrecision: kltPrecision,
                    maxStepPx: max(6.0, sig.semiMajorPx * 0.24),
                    frameWidth: frame.width, frameHeight: frame.height
                )
                rimAnchoredStrongly = rimEstimate.supportFraction >= 0.45
                    && rimEstimate.coveredSectors >= 6
            }
        } else if let activeTemplate,
                  let match = activeTemplate.refineCenter(
                      frame: resolveWorkingFrame(), predictedCenter: nextCenter,
                      searchRadiusPx: weak ? 10 : 5, minScore: weak ? 0.78 : 0.82
                  ) {
            nextCenter = match.fuseWithPrediction(
                predictedCenter: nextCenter,
                baseBlend: weak ? 0.45 : 0.20,
                maxStepPx: weak ? 6.0 : 2.5,
                frameWidth: frame.width, frameHeight: frame.height
            )
            templateAnchoredStrongly = match.score >= 0.86 && max(match.weightX, match.weightY) >= 0.45
        }

        let correctionX = nextCenter.x - baseCenter.x
        let correctionY = nextCenter.y - baseCenter.y
        updateKinematicVelocity(
            from: previousCenter, to: nextCenter, dtSec: dtSec,
            alpha: weak ? 0.30 : 0.55
        )
        lastDisplacement = TrackingPoint(
            x: nextCenter.x - previousCenter.x, y: nextCenter.y - previousCenter.y
        )

        if weak && !rimAnchoredStrongly && !templateAnchoredStrongly {
            if uncertainStartUs == nil { uncertainStartUs = timestampUs }
            uncertainFrames += 1
        } else {
            uncertainFrames = 0
            uncertainStartUs = nil
        }
        let uncertainElapsedUs = uncertainStartUs.map { timestampUs - $0 } ?? 0
        let exceededUncertainBudget = uncertainFrames >= config.maximumUncertainFrames
            && uncertainElapsedUs > config.maximumUncertainDurationUs
        if exceededUncertainBudget {
            lost = true
            tracks = []
            return TrackingObservation(
                timestampUs: timestampUs, point: nil,
                confidence: resolvedEstimate.confidence, status: .lost
            )
        }

        // Retain mature inlier tracks locked to their own physical corners
        // (do NOT shift features by center re-anchor correction, matching Android).
        var nextTracks: [FeatureTrack] = []
        nextTracks.reserveCapacity(motions.count)
        for (i, motion) in motions.enumerated() {
            let originalIndex = motionIndices[i]
            let tracked = trackedPositions[i]
            let isInlier = resolvedEstimate.inliers.contains {
                $0.from == motion.from && $0.to == motion.to
            }
            let outsidePlate = plateTarget.map {
                $0.normalizedDistance(point: tracked, center: nextCenter) > 1.08
            } ?? false
            if isInlier && !outsidePlate, tracks.indices.contains(originalIndex) {
                var kept = tracks[originalIndex]
                kept.position = tracked
                kept.age = min(kept.age + 1, 1_000_000)
                nextTracks.append(kept)
            }
        }
        tracks = nextTracks
        center = nextCenter

        let replenishThreshold = min(max(
            Int(Double(config.targetFeatures) * config.replenishmentRatio),
            config.minimumFeatures
        ), config.targetFeatures)
        if weak || tracks.count < replenishThreshold {
            let existingPoints = tracks.map(\.position)
            let wf = resolveWorkingFrame()
            let added = previousIsA
                ? seedFeatures(
                    frame: wf, pyramid: pyramidB, center: nextCenter,
                    halfWidth: regionHalfWidth, halfHeight: regionHalfHeight,
                    existing: existingPoints, plate: plateTarget
                )
                : seedFeatures(
                    frame: wf, pyramid: pyramidA, center: nextCenter,
                    halfWidth: regionHalfWidth, halfHeight: regionHalfHeight,
                    existing: existingPoints, plate: plateTarget
                )
            tracks.append(contentsOf: added)
        }

        // Conservatively refresh a secondary recent template during clean,
        // high-confidence frames without ever overwriting the immutable seed.
        if plateTarget == nil && !weak
            && resolvedEstimate.inliers.count >= config.minimumFeatures
            && resolvedEstimate.confidence >= 0.78
            && resolvedEstimate.spatialCoverage >= 0.08
            && trackedFrameCount - lastRecentTemplateFrame >= 10 {
            if let captured = FreePointTemplate.capture(frame: resolveWorkingFrame(), seed: nextCenter) {
                recentTemplate = captured
                lastRecentTemplateFrame = trackedFrameCount
            }
        }

        let effectiveWeak = weak && !rimAnchoredStrongly && !templateAnchoredStrongly
        let correctionStep = hypot(correctionX, correctionY)
        let status: TrackingStatus
        if effectiveWeak {
            status = .uncertain
        } else if (rimAnchoredStrongly || activeRim == nil) && correctionStep > 0.5 {
            status = .reanchored
        } else {
            status = .tracked
        }
        let confidence = (rimAnchoredStrongly || templateAnchoredStrongly)
            ? max(resolvedEstimate.confidence, 0.72)
            : resolvedEstimate.confidence
        return TrackingObservation(
            timestampUs: timestampUs, point: nextCenter,
            confidence: min(max(confidence, 0.0), 1.0), status: status,
            kind: correctionStep > 0.5 ? .templateReanchor : .klt
        )
    }

    /// Exports a Sendable template + illumination LUT snapshot for
    /// background free-point re-acquisition after brief occlusion or blur.
    public func freePointReacquireSnapshot() -> FreePointReacquireSnapshot? {
        guard plateTarget == nil, let seedTemplate = template else { return nil }
        return FreePointReacquireSnapshot(
            seedTemplate: seedTemplate,
            recentTemplate: recentTemplate,
            lumaGainLut: lumaGainLut
        )
    }

    /// Re-anchors free-point tracking at `newCenter`. When
    /// `preserveSeedTemplate` is true, retains the original immutable seed
    /// template, secondary recent template, and locked illumination LUT so
    /// appearance consistency holds across the entire set.
    public func reanchorFreePoint(
        frame: GrayscaleFrame,
        timestampUs: Int64,
        center newCenter: TrackingPoint,
        preserveSeedTemplate: Bool = true
    ) -> TrackingObservation {
        guard preserveSeedTemplate, plateTarget == nil else {
            let initObs = initialize(frame: frame, timestampUs: timestampUs, seed: newCenter, plateTarget: nil)
            if initObs.status != .lost, let pt = initObs.point {
                return TrackingObservation(
                    timestampUs: timestampUs, point: pt,
                    confidence: initObs.confidence, status: .reanchored, kind: .templateReanchor
                )
            }
            return initObs
        }

        let savedSeed = template
        let savedRecent = recentTemplate
        let savedRecentFrame = lastRecentTemplateFrame
        let savedLut = lumaGainLut
        let savedFloatLut = lumaGainFloatLut
        let savedCoreLuma = seedCoreLuma
        let savedCoreSpan = seedCoreSpan

        let initObs = initialize(frame: frame, timestampUs: timestampUs, seed: newCenter, plateTarget: nil)

        // Restore immutable seed metadata and rebuild pyramid/features on the
        // locked illumination mapping when a LUT was active for this set.
        if savedLut != nil {
            template = savedSeed
            recentTemplate = savedRecent
            lastRecentTemplateFrame = savedRecentFrame
            lumaGainLut = savedLut
            lumaGainFloatLut = savedFloatLut
            seedCoreLuma = savedCoreLuma
            seedCoreSpan = savedCoreSpan
            center = newCenter
            let workingFrame = applyingLumaGain(frame: frame)
            buildPyramid(frame: workingFrame, into: &pyramidA)
            hasPreviousPyramid = !pyramidA.isEmpty
            previousIsA = true
            tracks = seedFeatures(
                frame: workingFrame,
                pyramid: pyramidA,
                center: newCenter,
                halfWidth: regionHalfWidth,
                halfHeight: regionHalfHeight,
                existing: [],
                plate: nil
            )
            let count = tracks.count
            let templateBacked = savedSeed.flatMap {
                $0.refineCenter(frame: workingFrame, predictedCenter: newCenter, searchRadiusPx: 3, minScore: 0.80)
            } != nil
            if count >= absoluteMinimumFeatures || templateBacked {
                let conf = min(max(Double(count) / Double(max(config.minimumFeatures, 1)), templateBacked ? 0.65 : 0.45), 0.90)
                uncertainFrames = count >= config.minimumFeatures ? 0 : 1
                uncertainStartUs = count >= config.minimumFeatures ? nil : timestampUs
                lastTimestampUs = timestampUs
                lost = false
                return TrackingObservation(
                    timestampUs: timestampUs, point: newCenter,
                    confidence: conf, status: .reanchored, kind: .templateReanchor
                )
            }
            lost = true
            tracks = []
            return TrackingObservation(timestampUs: timestampUs, point: nil, confidence: 0, status: .lost)
        }

        if let savedSeed {
            template = savedSeed
        }
        if let savedRecent {
            recentTemplate = savedRecent
            lastRecentTemplateFrame = savedRecentFrame
        }
        if initObs.status != .lost, let pt = initObs.point {
            return TrackingObservation(
                timestampUs: timestampUs, point: pt,
                confidence: initObs.confidence, status: .reanchored, kind: .templateReanchor
            )
        }
        return initObs
    }

    /// Lightweight trackability pre-check evaluated on a local crop around
    /// `seed` so the UI can warn before starting an analysis on a flat or
    /// border-clipped target.
    public static func evaluateSeedQuality(
        frame: GrayscaleFrame,
        seed: TrackingPoint
    ) -> FreePointSeedQuality {
        guard seed.x.isFinite, seed.y.isFinite else {
            return FreePointSeedQuality(level: .weak, cornerCount: 0, templateScore: nil, issue: .lowContrast)
        }
        let borderMargin = 18.0
        if seed.x < borderMargin || seed.y < borderMargin
            || seed.x > Double(frame.width - 1) - borderMargin
            || seed.y > Double(frame.height - 1) - borderMargin {
            return FreePointSeedQuality(level: .weak, cornerCount: 0, templateScore: nil, issue: .tooCloseToBorder)
        }

        let evalFrame: GrayscaleFrame
        let evalSeed: TrackingPoint
        if max(frame.width, frame.height) > 200 {
            let halfCrop = 80
            let x0 = Int(floor(seed.x - Double(halfCrop))).clamped(to: 0...(frame.width - 1))
            let y0 = Int(floor(seed.y - Double(halfCrop))).clamped(to: 0...(frame.height - 1))
            let x1 = Int(ceil(seed.x + Double(halfCrop))).clamped(to: (x0 + 1)...frame.width)
            let y1 = Int(ceil(seed.y + Double(halfCrop))).clamped(to: (y0 + 1)...frame.height)
            let cropW = x1 - x0
            let cropH = y1 - y0
            var cropLuma = [UInt8](repeating: 0, count: cropW * cropH)
            for y in 0..<cropH {
                let srcRow = (y0 + y) * frame.stride + x0
                let dstRow = y * cropW
                for x in 0..<cropW {
                    cropLuma[dstRow + x] = frame.luma[srcRow + x]
                }
            }
            guard let cropped = try? GrayscaleFrame(width: cropW, height: cropH, luma: cropLuma) else {
                return FreePointSeedQuality(level: .weak, cornerCount: 0, templateScore: nil, issue: .lowContrast)
            }
            evalFrame = cropped
            evalSeed = TrackingPoint(x: seed.x - Double(x0), y: seed.y - Double(y0))
        } else {
            evalFrame = frame
            evalSeed = seed
        }

        let probe = PyramidalKltMotionTracker()
        _ = probe.initialize(frame: evalFrame, timestampUs: 0, seed: evalSeed, plateTarget: nil)
        let cornerCount = probe.tracks.count
        let workingFrame = probe.applyingLumaGain(frame: evalFrame)
        let template = probe.template
        let selfMatch = template?.refineCenter(
            frame: workingFrame, predictedCenter: evalSeed, searchRadiusPx: 2, minScore: 0.70
        )
        let maxSharpness = selfMatch.map { max($0.weightX, $0.weightY) } ?? 0.0
        let templateScore = selfMatch?.score

        if cornerCount >= 8 && template != nil && maxSharpness >= 0.40 {
            return FreePointSeedQuality(level: .good, cornerCount: cornerCount, templateScore: templateScore, issue: nil)
        }
        if (cornerCount >= 4 && template != nil) || cornerCount >= 8 || (template != nil && maxSharpness >= 0.45) {
            let issue: FreePointSeedIssue? = template == nil ? .lowContrast : (cornerCount < 8 ? .fewFeatures : nil)
            return FreePointSeedQuality(level: .fair, cornerCount: cornerCount, templateScore: templateScore, issue: issue)
        }
        let issue: FreePointSeedIssue
        if template == nil {
            issue = .lowContrast
        } else if maxSharpness < 0.35 {
            issue = .oneDimensionalEdge
        } else {
            issue = .fewFeatures
        }
        return FreePointSeedQuality(level: .weak, cornerCount: cornerCount, templateScore: templateScore, issue: issue)
    }

    private func updateKinematicVelocity(
        from previous: TrackingPoint, to next: TrackingPoint, dtSec: Double, alpha: Double
    ) {
        let instVx = (next.x - previous.x) / dtSec
        let instVy = (next.y - previous.y) / dtSec
        guard instVx.isFinite, instVy.isFinite else { return }
        if !hasVelocityEstimate {
            velocityXPxPerSec = instVx
            velocityYPxPerSec = instVy
            hasVelocityEstimate = true
        } else {
            velocityXPxPerSec = velocityXPxPerSec * (1.0 - alpha) + instVx * alpha
            velocityYPxPerSec = velocityYPxPerSec * (1.0 - alpha) + instVy * alpha
        }
    }

    // MARK: - Pyramid

    private struct PyramidLevel {
        var width: Int
        var height: Int
        var pixels: [Float] // row-major, no stride (dense)
    }

    private func buildPyramid(frame: GrayscaleFrame, into levels: inout [PyramidLevel], applyGainLut: Bool = false) {
        let w0 = frame.width
        let h0 = frame.height
        let count0 = w0 * h0
        if levels.isEmpty {
            levels.append(PyramidLevel(width: w0, height: h0, pixels: [Float](repeating: 0, count: count0)))
        } else if levels[0].width != w0 || levels[0].height != h0 || levels[0].pixels.count != count0 {
            levels[0] = PyramidLevel(width: w0, height: h0, pixels: [Float](repeating: 0, count: count0))
        }

        let floatLut = applyGainLut ? lumaGainFloatLut : nil
        frame.luma.withUnsafeBufferPointer { src in
            levels[0].pixels.withUnsafeMutableBufferPointer { dst in
                guard let srcBase = src.baseAddress, let dstBase = dst.baseAddress else { return }
                if let floatLut, floatLut.count == 256 {
                    floatLut.withUnsafeBufferPointer { lutBuf in
                        guard let lut = lutBuf.baseAddress else { return }
                        if frame.stride == w0 {
                            for i in 0..<count0 {
                                dstBase[i] = lut[Int(srcBase[i])]
                            }
                        } else {
                            for y in 0..<h0 {
                                let srcRow = srcBase + y * frame.stride
                                let dstRow = dstBase + y * w0
                                for x in 0..<w0 {
                                    dstRow[x] = lut[Int(srcRow[x])]
                                }
                            }
                        }
                    }
                    return
                }
                #if canImport(Accelerate)
                if frame.stride == w0 {
                    vDSP_vfltu8(srcBase, 1, dstBase, 1, vDSP_Length(count0))
                } else {
                    let rowLen = vDSP_Length(w0)
                    for y in 0..<h0 {
                        vDSP_vfltu8(srcBase + y * frame.stride, 1, dstBase + y * w0, 1, rowLen)
                    }
                }
                #else
                if frame.stride == w0 {
                    for i in 0..<count0 {
                        dstBase[i] = Float(srcBase[i])
                    }
                } else {
                    for y in 0..<h0 {
                        let srcRow = srcBase + y * frame.stride
                        let dstRow = dstBase + y * w0
                        for x in 0..<w0 {
                            dstRow[x] = Float(srcRow[x])
                        }
                    }
                }
                #endif
            }
        }

        let targetLevels = max(1, config.pyramidLevels)
        let minDim = max(config.minPyramidDimension, 12)
        let k0: Float = 1.0 / 16.0
        let k1: Float = 4.0 / 16.0
        let k2: Float = 6.0 / 16.0
        var builtCount = 1
        while builtCount < targetLevels {
            let w = levels[builtCount - 1].width
            let h = levels[builtCount - 1].height
            let nw = max(1, w / 2)
            let nh = max(1, h / 2)
            if nw < 3 || nh < 3 || min(nw, nh) < minDim { break }

            let blurCount = nw * h
            if blurScratch.count < blurCount {
                blurScratch = [Float](repeating: 0, count: blurCount)
            }
            let nextCount = nw * nh
            if builtCount >= levels.count {
                levels.append(PyramidLevel(width: nw, height: nh, pixels: [Float](repeating: 0, count: nextCount)))
            } else if levels[builtCount].width != nw || levels[builtCount].height != nh || levels[builtCount].pixels.count != nextCount {
                levels[builtCount] = PyramidLevel(width: nw, height: nh, pixels: [Float](repeating: 0, count: nextCount))
            }

            // Even-column-only horizontal separable [1 4 6 4 1]/16 with edge clamping.
            levels[builtCount - 1].pixels.withUnsafeBufferPointer { src in
                blurScratch.withUnsafeMutableBufferPointer { dst in
                    guard let srcBase = src.baseAddress, let dstBase = dst.baseAddress else { return }
                    let lastX = nw - 1
                    let sxLast = lastX << 1
                    let sxLastM2 = max(sxLast - 2, 0)
                    let sxLastM1 = max(sxLast - 1, 0)
                    let sxLastP1 = min(sxLast + 1, w - 1)
                    let sxLastP2 = min(sxLast + 2, w - 1)
                    #if canImport(Accelerate)
                    var wk0 = k0, wk1 = k1, wk2 = k2
                    let innerLen = lastX - 1
                    let innerN = vDSP_Length(max(innerLen, 0))
                    #endif
                    for y in 0..<h {
                        let sRow = srcBase + y * w
                        let dRow = dstBase + y * nw
                        // x = 0 (sx = 0), nw >= 3 guarantees w >= 6.
                        dRow[0] = (k0 + k1 + k2) * sRow[0] + k1 * sRow[1] + k0 * sRow[2]
                        #if canImport(Accelerate)
                        if innerLen > 0 {
                            let out = dRow + 1
                            vDSP_vsmul(sRow, 2, &wk0, out, 1, innerN)
                            vDSP_vsma(sRow + 1, 2, &wk1, out, 1, out, 1, innerN)
                            vDSP_vsma(sRow + 2, 2, &wk2, out, 1, out, 1, innerN)
                            vDSP_vsma(sRow + 3, 2, &wk1, out, 1, out, 1, innerN)
                            vDSP_vsma(sRow + 4, 2, &wk0, out, 1, out, 1, innerN)
                        }
                        #else
                        for x in 1..<lastX {
                            let sx = x << 1
                            dRow[x] = k0 * sRow[sx - 2] + k1 * sRow[sx - 1]
                                + k2 * sRow[sx] + k1 * sRow[sx + 1] + k0 * sRow[sx + 2]
                        }
                        #endif
                        dRow[lastX] = k0 * sRow[sxLastM2] + k1 * sRow[sxLastM1]
                            + k2 * sRow[sxLast] + k1 * sRow[sxLastP1] + k0 * sRow[sxLastP2]
                    }
                }
            }

            // Contiguous unit-stride vertical separable [1 4 6 4 1]/16 with edge clamping.
            blurScratch.withUnsafeBufferPointer { src in
                levels[builtCount].pixels.withUnsafeMutableBufferPointer { dst in
                    guard let srcBase = src.baseAddress, let dstBase = dst.baseAddress else { return }
                    #if canImport(Accelerate)
                    var wk0 = k0, wk1 = k1, wk2 = k2
                    let rowN = vDSP_Length(nw)
                    #endif
                    for y in 0..<nh {
                        let baseY = y << 1
                        let rM2 = srcBase + max(baseY - 2, 0) * nw
                        let rM1 = srcBase + max(baseY - 1, 0) * nw
                        let r0 = srcBase + min(baseY, h - 1) * nw
                        let rP1 = srcBase + min(baseY + 1, h - 1) * nw
                        let rP2 = srcBase + min(baseY + 2, h - 1) * nw
                        let dRow = dstBase + y * nw
                        #if canImport(Accelerate)
                        vDSP_vsmul(rM2, 1, &wk0, dRow, 1, rowN)
                        vDSP_vsma(rM1, 1, &wk1, dRow, 1, dRow, 1, rowN)
                        vDSP_vsma(r0, 1, &wk2, dRow, 1, dRow, 1, rowN)
                        vDSP_vsma(rP1, 1, &wk1, dRow, 1, dRow, 1, rowN)
                        vDSP_vsma(rP2, 1, &wk0, dRow, 1, dRow, 1, rowN)
                        #else
                        for x in 0..<nw {
                            dRow[x] = k0 * rM2[x] + k1 * rM1[x]
                                + k2 * r0[x] + k1 * rP1[x] + k0 * rP2[x]
                        }
                        #endif
                    }
                }
            }
            builtCount += 1
        }
        if levels.count > builtCount {
            levels.removeLast(levels.count - builtCount)
        }
    }

    @inline(__always)
    private func sampleBuffer(_ pixels: UnsafeBufferPointer<Float>, width: Int, height: Int, x: Double, y: Double) -> Double {
        let cx = min(max(x, 0.0), Double(width - 1))
        let cy = min(max(y, 0.0), Double(height - 1))
        let x0 = Int(cx)
        let y0 = Int(cy)
        let x1 = x0 + 1 < width ? x0 + 1 : x0
        let y1 = y0 + 1 < height ? y0 + 1 : y0
        let fx = cx - Double(x0)
        let fy = cy - Double(y0)
        let r0 = y0 * width
        let r1 = y1 * width
        let top = Double(pixels[r0 + x0]) * (1.0 - fx) + Double(pixels[r0 + x1]) * fx
        let bottom = Double(pixels[r1 + x0]) * (1.0 - fx) + Double(pixels[r1 + x1]) * fx
        return top * (1.0 - fy) + bottom * fy
    }

    private func extractTemplates(
        at point: TrackingPoint, from pyramid: [PyramidLevel]
    ) -> [LevelTemplate?]? {
        guard !pyramid.isEmpty else { return nil }
        let r = config.windowRadius
        let rd = Double(r)
        let winSide = 2 * r + 1
        let winCount = winSide * winSide
        var result = [LevelTemplate?](repeating: nil, count: pyramid.count)
        for levelIndex in pyramid.indices {
            let level = pyramid[levelIndex]
            let invScale = Double(1 << levelIndex)
            let scale = 1.0 / invScale
            let px = point.x * scale
            let py = point.y * scale
            guard px.isFinite, py.isFinite,
                  px - rd - 1 >= 0, py - rd - 1 >= 0,
                  px + rd + 1 < Double(level.width),
                  py + rd + 1 < Double(level.height) else {
                continue
            }
            var vals = [Double](repeating: 0, count: winCount)
            var ixArr = [Double](repeating: 0, count: winCount)
            var iyArr = [Double](repeating: 0, count: winCount)
            var aXX = 0.0, aXY = 0.0, aYY = 0.0
            let pw = level.width
            let ph = level.height
            level.pixels.withUnsafeBufferPointer { buf in
                var k = 0
                for dy in -r...r {
                    let sy = py + Double(dy)
                    for dx in -r...r {
                        let sx = px + Double(dx)
                        let val = sampleBuffer(buf, width: pw, height: ph, x: sx, y: sy)
                        let ix = (sampleBuffer(buf, width: pw, height: ph, x: sx + 1.0, y: sy)
                            - sampleBuffer(buf, width: pw, height: ph, x: sx - 1.0, y: sy)) * 0.5
                        let iy = (sampleBuffer(buf, width: pw, height: ph, x: sx, y: sy + 1.0)
                            - sampleBuffer(buf, width: pw, height: ph, x: sx, y: sy - 1.0)) * 0.5
                        vals[k] = val
                        ixArr[k] = ix
                        iyArr[k] = iy
                        aXX += ix * ix
                        aXY += ix * iy
                        aYY += iy * iy
                        k += 1
                    }
                }
            }
            let det = aXX * aYY - aXY * aXY
            guard det.isFinite, abs(det) > 1e-6 else { continue }
            result[levelIndex] = LevelTemplate(
                vals: vals, ix: ixArr, iy: iyArr,
                aXX: aXX, aXY: aXY, aYY: aYY, invDet: 1.0 / det
            )
        }
        guard result[0] != nil else { return nil }
        return result
    }

    private func trackForward(
        track: FeatureTrack, current: [PyramidLevel], guess: TrackingPoint
    ) -> TrackingPoint? {
        let levelCount = min(track.templates.count, current.count)
        guard levelCount > 0, track.templates[0] != nil else { return nil }
        let r = config.windowRadius
        let winSide = 2 * r + 1
        let winCount = winSide * winSide
        let rd = Double(r)
        let epsSq = config.convergenceEpsilon * config.convergenceEpsilon

        var topLevel = -1
        for lvl in stride(from: levelCount - 1, through: 0, by: -1) {
            guard track.templates[lvl] != nil else { continue }
            let scale = 1.0 / Double(1 << lvl)
            let curr = current[lvl]
            let gx = guess.x * scale
            let gy = guess.y * scale
            if gx.isFinite, gy.isFinite,
               gx - rd >= 0, gy - rd >= 0,
               gx + rd < Double(curr.width - 1), gy + rd < Double(curr.height - 1) {
                topLevel = lvl
                break
            }
        }
        guard topLevel >= 0 else { return nil }

        var point = guess
        for levelIndex in stride(from: topLevel, through: 0, by: -1) {
            guard let tpl = track.templates[levelIndex] else { continue }
            let invScale = Double(1 << levelIndex)
            let scale = 1.0 / invScale
            let currLevel = current[levelIndex]
            let cw = currLevel.width
            let ch = currLevel.height
            let maxX = Double(cw - 1)
            let maxY = Double(ch - 1)
            var gx = point.x * scale
            var gy = point.y * scale
            var outOfBounds = false
            currLevel.pixels.withUnsafeBufferPointer { currBuf in
                tpl.vals.withUnsafeBufferPointer { valBuf in
                    tpl.ix.withUnsafeBufferPointer { ixBuf in
                        tpl.iy.withUnsafeBufferPointer { iyBuf in
                            guard let currPtr = currBuf.baseAddress,
                                  let pValPtr = valBuf.baseAddress,
                                  let ixPtr = ixBuf.baseAddress,
                                  let iyPtr = iyBuf.baseAddress else { return }
                            for _ in 0..<config.maxIterations {
                                guard gx.isFinite, gy.isFinite,
                                      gx - rd >= 0, gy - rd >= 0,
                                      gx + rd < maxX, gy + rd < maxY else {
                                    outOfBounds = true
                                    break
                                }
                                let bx0 = Int(gx)
                                let by0 = Int(gy)
                                let fx = gx - Double(bx0)
                                let fy = gy - Double(by0)
                                let omx = 1.0 - fx
                                let omy = 1.0 - fy
                                let w00 = omx * omy
                                let w10 = fx * omy
                                let w01 = omx * fy
                                let w11 = fx * fy
                                let xStart = bx0 - r
                                let yStart = by0 - r
                                var gX = 0.0, gY = 0.0
                                var k = 0
                                for wy in 0..<winSide {
                                    let r0 = currPtr + (yStart + wy) * cw + xStart
                                    let r1 = r0 + cw
                                    for wx in 0..<winSide {
                                        let sample = w00 * Double(r0[wx]) + w10 * Double(r0[wx + 1])
                                            + w01 * Double(r1[wx]) + w11 * Double(r1[wx + 1])
                                        let it = sample - pValPtr[k]
                                        gX += ixPtr[k] * it
                                        gY += iyPtr[k] * it
                                        k += 1
                                    }
                                }
                                let deltaX = -(tpl.aYY * gX - tpl.aXY * gY) * tpl.invDet
                                let deltaY = -(-tpl.aXY * gX + tpl.aXX * gY) * tpl.invDet
                                gx += deltaX
                                gy += deltaY
                                if deltaX * deltaX + deltaY * deltaY < epsSq {
                                    break
                                }
                            }
                        }
                    }
                }
            }
            if outOfBounds || !gx.isFinite || !gy.isFinite { return nil }
            // BoofCV `maxPerPixelError` check at level 0 rejects occluders & drift.
            if levelIndex == 0 {
                if gx - rd < 0 || gy - rd < 0 || gx + rd >= maxX || gy + rd >= maxY {
                    return nil
                }
                var absErrSum = 0.0
                currLevel.pixels.withUnsafeBufferPointer { currBuf in
                    tpl.vals.withUnsafeBufferPointer { valBuf in
                        guard let currPtr = currBuf.baseAddress,
                              let pValPtr = valBuf.baseAddress else { return }
                        let bx0 = Int(gx)
                        let by0 = Int(gy)
                        let fx = gx - Double(bx0)
                        let fy = gy - Double(by0)
                        let omx = 1.0 - fx
                        let omy = 1.0 - fy
                        let w00 = omx * omy
                        let w10 = fx * omy
                        let w01 = omx * fy
                        let w11 = fx * fy
                        let xStart = bx0 - r
                        let yStart = by0 - r
                        var k = 0
                        for wy in 0..<winSide {
                            let r0 = currPtr + (yStart + wy) * cw + xStart
                            let r1 = r0 + cw
                            for wx in 0..<winSide {
                                let sample = w00 * Double(r0[wx]) + w10 * Double(r0[wx + 1])
                                    + w01 * Double(r1[wx]) + w11 * Double(r1[wx + 1])
                                absErrSum += abs(sample - pValPtr[k])
                                k += 1
                            }
                        }
                    }
                }
                let meanAbsErr = absErrSum / Double(winCount)
                guard meanAbsErr.isFinite, meanAbsErr <= config.maxPerPixelError else {
                    return nil
                }
            }
            point = TrackingPoint(x: gx * invScale, y: gy * invScale)
        }
        return point
    }

    private func trackPoint(
        previous: [PyramidLevel], current: [PyramidLevel],
        start: TrackingPoint, guess: TrackingPoint
    ) -> TrackingPoint? {
        guard previous.count == current.count, !previous.isEmpty else { return nil }
        let r = config.windowRadius
        let winSide = 2 * r + 1
        let winCount = winSide * winSide
        let patchSide = winSide + 2
        let patchCount = patchSide * patchSide
        if prevValScratch.count < winCount {
            prevValScratch = [Double](repeating: 0, count: winCount)
            ixScratch = [Double](repeating: 0, count: winCount)
            iyScratch = [Double](repeating: 0, count: winCount)
        }
        if patchScratch.count < patchCount {
            patchScratch = [Double](repeating: 0, count: patchCount)
        }

        let epsSq = config.convergenceEpsilon * config.convergenceEpsilon
        let rd = Double(r)
        var point = guess
        var topLevel = -1
        for lvl in stride(from: previous.count - 1, through: 0, by: -1) {
            let scale = 1.0 / Double(1 << lvl)
            let prevLevel = previous[lvl]
            let px = start.x * scale
            let py = start.y * scale
            if px - rd - 1 >= 0, py - rd - 1 >= 0,
               px + rd + 1 < Double(prevLevel.width),
               py + rd + 1 < Double(prevLevel.height) {
                topLevel = lvl
                break
            }
        }
        guard topLevel >= 0 else { return nil }
        for levelIndex in stride(from: topLevel, through: 0, by: -1) {
            let invScale = Double(1 << levelIndex)
            let scale = 1.0 / invScale
            let prevLevel = previous[levelIndex]
            let currLevel = current[levelIndex]
            let px = start.x * scale
            let py = start.y * scale
            var gx = point.x * scale
            var gy = point.y * scale
            // Window must fit with a 1px gradient margin.
            guard px - rd - 1 >= 0, py - rd - 1 >= 0,
                  px + rd + 1 < Double(prevLevel.width),
                  py + rd + 1 < Double(prevLevel.height) else { return nil }

            // Inverse compositional LK: precompute template intensity, gradients
            // and 2x2 Hessian ONCE per level on prevLevel.
            var aXX = 0.0, aXY = 0.0, aYY = 0.0
            let pw = prevLevel.width
            let ph = prevLevel.height
            let basePX0 = Int(px)
            let basePY0 = Int(py)
            let useInteriorFast = basePX0 - r - 1 >= 0 && basePX0 + r + 2 < pw
                && basePY0 - r - 1 >= 0 && basePY0 + r + 2 < ph

            prevLevel.pixels.withUnsafeBufferPointer { prevBuf in
                prevValScratch.withUnsafeMutableBufferPointer { prevValBuf in
                    ixScratch.withUnsafeMutableBufferPointer { ixBuf in
                        iyScratch.withUnsafeMutableBufferPointer { iyBuf in
                            guard let pValPtr = prevValBuf.baseAddress,
                                  let ixPtr = ixBuf.baseAddress,
                                  let iyPtr = iyBuf.baseAddress else { return }
                            if useInteriorFast, let prevPtr = prevBuf.baseAddress {
                                let pfx = px - Double(basePX0)
                                let pfy = py - Double(basePY0)
                                let omx = 1.0 - pfx
                                let omy = 1.0 - pfy
                                let w00 = omx * omy
                                let w10 = pfx * omy
                                let w01 = omx * pfy
                                let w11 = pfx * pfy
                                let xStart = basePX0 - r - 1
                                let yStart = basePY0 - r - 1
                                patchScratch.withUnsafeMutableBufferPointer { patchBuf in
                                    guard let patchPtr = patchBuf.baseAddress else { return }
                                    for pyOff in 0..<patchSide {
                                        let r0 = prevPtr + (yStart + pyOff) * pw + xStart
                                        let r1 = r0 + pw
                                        let pRow = patchPtr + pyOff * patchSide
                                        for pxOff in 0..<patchSide {
                                            pRow[pxOff] = w00 * Double(r0[pxOff]) + w10 * Double(r0[pxOff + 1])
                                                + w01 * Double(r1[pxOff]) + w11 * Double(r1[pxOff + 1])
                                        }
                                    }
                                    var k = 0
                                    for wy in 0..<winSide {
                                        let pRow = patchPtr + (wy + 1) * patchSide + 1
                                        let pUp = pRow - patchSide
                                        let pDn = pRow + patchSide
                                        for wx in 0..<winSide {
                                            let ix = (pRow[wx + 1] - pRow[wx - 1]) * 0.5
                                            let iy = (pDn[wx] - pUp[wx]) * 0.5
                                            pValPtr[k] = pRow[wx]
                                            ixPtr[k] = ix
                                            iyPtr[k] = iy
                                            aXX += ix * ix
                                            aXY += ix * iy
                                            aYY += iy * iy
                                            k += 1
                                        }
                                    }
                                }
                            } else {
                                var k = 0
                                for dy in -r...r {
                                    let sy = py + Double(dy)
                                    for dx in -r...r {
                                        let sx = px + Double(dx)
                                        let val = sampleBuffer(prevBuf, width: pw, height: ph, x: sx, y: sy)
                                        let ix = (sampleBuffer(prevBuf, width: pw, height: ph, x: sx + 1.0, y: sy)
                                            - sampleBuffer(prevBuf, width: pw, height: ph, x: sx - 1.0, y: sy)) * 0.5
                                        let iy = (sampleBuffer(prevBuf, width: pw, height: ph, x: sx, y: sy + 1.0)
                                            - sampleBuffer(prevBuf, width: pw, height: ph, x: sx, y: sy - 1.0)) * 0.5
                                        pValPtr[k] = val
                                        ixPtr[k] = ix
                                        iyPtr[k] = iy
                                        aXX += ix * ix
                                        aXY += ix * iy
                                        aYY += iy * iy
                                        k += 1
                                    }
                                }
                            }
                        }
                    }
                }
            }
            let det = aXX * aYY - aXY * aXY
            guard abs(det) > 1e-9 else { return nil }
            let invDet = 1.0 / det

            let cw = currLevel.width
            let ch = currLevel.height
            let maxX = Double(cw - 1)
            let maxY = Double(ch - 1)
            var outOfBounds = false
            currLevel.pixels.withUnsafeBufferPointer { currBuf in
                prevValScratch.withUnsafeBufferPointer { prevValBuf in
                    ixScratch.withUnsafeBufferPointer { ixBuf in
                        iyScratch.withUnsafeBufferPointer { iyBuf in
                            guard let currPtr = currBuf.baseAddress,
                                  let pValPtr = prevValBuf.baseAddress,
                                  let ixPtr = ixBuf.baseAddress,
                                  let iyPtr = iyBuf.baseAddress else { return }
                            for _ in 0..<config.maxIterations {
                                // NaN comparisons are all false and Int(NaN)
                                // traps; reject non-finite guesses before any
                                // bounds check or integer conversion.
                                guard gx.isFinite, gy.isFinite else {
                                    outOfBounds = true
                                    break
                                }
                                if gx - rd < 0 || gy - rd < 0 || gx + rd >= maxX || gy + rd >= maxY {
                                    outOfBounds = true
                                    break
                                }
                                let bx0 = Int(gx)
                                let by0 = Int(gy)
                                let fx = gx - Double(bx0)
                                let fy = gy - Double(by0)
                                let omx = 1.0 - fx
                                let omy = 1.0 - fy
                                let w00 = omx * omy
                                let w10 = fx * omy
                                let w01 = omx * fy
                                let w11 = fx * fy
                                let xStart = bx0 - r
                                let yStart = by0 - r
                                var gX = 0.0, gY = 0.0
                                var k = 0
                                for wy in 0..<winSide {
                                    let r0 = currPtr + (yStart + wy) * cw + xStart
                                    let r1 = r0 + cw
                                    for wx in 0..<winSide {
                                        let sample = w00 * Double(r0[wx]) + w10 * Double(r0[wx + 1])
                                            + w01 * Double(r1[wx]) + w11 * Double(r1[wx + 1])
                                        let it = sample - pValPtr[k]
                                        gX += ixPtr[k] * it
                                        gY += iyPtr[k] * it
                                        k += 1
                                    }
                                }
                                let deltaX = -(aYY * gX - aXY * gY) * invDet
                                let deltaY = -(-aXY * gX + aXX * gY) * invDet
                                gx += deltaX
                                gy += deltaY
                                if deltaX * deltaX + deltaY * deltaY < epsSq {
                                    break
                                }
                            }
                        }
                    }
                }
            }
            if outOfBounds { return nil }
            point = TrackingPoint(x: gx * invScale, y: gy * invScale)
        }
        return point
    }

    // MARK: - Feature seeding (Android v1.6)
    private struct CornerCandidate {
        let point: TrackingPoint
        let score: Double
    }

    /// Sobel 3×3 + separable 7-tap Gaussian-weighted Shi-Tomasi with radius-3
    /// Non-Maximum Suppression (BoofCV `FactoryDerivative.sobel` +
    /// `ConfigShiTomasi(radius: 3, weighted: true)` + `ConfigGeneralDetector(radius: 3)` parity).
    private func shiTomasiCandidates(
        frame: GrayscaleFrame,
        center: TrackingPoint,
        halfWidth: Double,
        halfHeight: Double,
        minScore: Double = 1.0
    ) -> [CornerCandidate] {
        let pad = 8
        let x0 = Int(floor(center.x - halfWidth - Double(pad))).clamped(to: 0...(frame.width - 1))
        let y0 = Int(floor(center.y - halfHeight - Double(pad))).clamped(to: 0...(frame.height - 1))
        let x1 = Int(ceil(center.x + halfWidth + Double(pad))).clamped(to: (x0 + 1)...frame.width)
        let y1 = Int(ceil(center.y + halfHeight + Double(pad))).clamped(to: (y0 + 1)...frame.height)
        let roiW = x1 - x0
        let roiH = y1 - y0
        guard roiW >= 9, roiH >= 9 else { return [] }
        let roiCount = roiW * roiH
        if gradXXScratch.count < roiCount { gradXXScratch = [Float](repeating: 0, count: roiCount) }
        if gradXYScratch.count < roiCount { gradXYScratch = [Float](repeating: 0, count: roiCount) }
        if gradYYScratch.count < roiCount { gradYYScratch = [Float](repeating: 0, count: roiCount) }
        if smoothXXScratch.count < roiCount { smoothXXScratch = [Float](repeating: 0, count: roiCount) }
        if smoothXYScratch.count < roiCount { smoothXYScratch = [Float](repeating: 0, count: roiCount) }
        if smoothYYScratch.count < roiCount { smoothYYScratch = [Float](repeating: 0, count: roiCount) }
        if scoreScratch.count < roiCount { scoreScratch = [Float](repeating: 0, count: roiCount) }
        for i in 0..<roiCount {
            gradXXScratch[i] = 0
            gradXYScratch[i] = 0
            gradYYScratch[i] = 0
            smoothXXScratch[i] = 0
            smoothXYScratch[i] = 0
            smoothYYScratch[i] = 0
            scoreScratch[i] = 0
        }
        let strideLen = frame.stride

        // 1. Normalized 3×3 Sobel gradients (divisor 4) over ROI.
        frame.luma.withUnsafeBufferPointer { lumaBuf in
            guard let base = lumaBuf.baseAddress else { return }
            for ry in 1..<(roiH - 1) {
                let row = (y0 + ry) * strideLen
                let rowUp = row - strideLen
                let rowDn = row + strideLen
                let gRow = ry * roiW
                for rx in 1..<(roiW - 1) {
                    let sx = x0 + rx
                    let tl = Float(base[rowUp + sx - 1])
                    let tc = Float(base[rowUp + sx])
                    let tr = Float(base[rowUp + sx + 1])
                    let ml = Float(base[row + sx - 1])
                    let mr = Float(base[row + sx + 1])
                    let bl = Float(base[rowDn + sx - 1])
                    let bc = Float(base[rowDn + sx])
                    let br = Float(base[rowDn + sx + 1])
                    let ix = (-tl + tr - 2.0 * ml + 2.0 * mr - bl + br) * 0.25
                    let iy = (-tl - 2.0 * tc - tr + bl + 2.0 * bc + br) * 0.25
                    let idx = gRow + rx
                    gradXXScratch[idx] = ix * ix
                    gradXYScratch[idx] = ix * iy
                    gradYYScratch[idx] = iy * iy
                }
            }
        }

        // 2. Separable 7-tap Gaussian smoothing [1, 6, 15, 20, 15, 6, 1] / 64.
        let w0: Float = 1.0 / 64.0, w1: Float = 6.0 / 64.0, w2: Float = 15.0 / 64.0, w3: Float = 20.0 / 64.0
        for ry in 1..<(roiH - 1) {
            let row = ry * roiW
            for rx in 3..<(roiW - 3) {
                let i = row + rx
                smoothXXScratch[i] = w0 * (gradXXScratch[i - 3] + gradXXScratch[i + 3]) + w1 * (gradXXScratch[i - 2] + gradXXScratch[i + 2]) + w2 * (gradXXScratch[i - 1] + gradXXScratch[i + 1]) + w3 * gradXXScratch[i]
                smoothXYScratch[i] = w0 * (gradXYScratch[i - 3] + gradXYScratch[i + 3]) + w1 * (gradXYScratch[i - 2] + gradXYScratch[i + 2]) + w2 * (gradXYScratch[i - 1] + gradXYScratch[i + 1]) + w3 * gradXYScratch[i]
                smoothYYScratch[i] = w0 * (gradYYScratch[i - 3] + gradYYScratch[i + 3]) + w1 * (gradYYScratch[i - 2] + gradYYScratch[i + 2]) + w2 * (gradYYScratch[i - 1] + gradYYScratch[i + 1]) + w3 * gradYYScratch[i]
            }
        }
        for ry in 3..<(roiH - 3) {
            let row = ry * roiW
            for rx in 3..<(roiW - 3) {
                let i = row + rx
                let sXX = w0 * (smoothXXScratch[i - 3 * roiW] + smoothXXScratch[i + 3 * roiW])
                    + w1 * (smoothXXScratch[i - 2 * roiW] + smoothXXScratch[i + 2 * roiW])
                    + w2 * (smoothXXScratch[i - roiW] + smoothXXScratch[i + roiW]) + w3 * smoothXXScratch[i]
                let sXY = w0 * (smoothXYScratch[i - 3 * roiW] + smoothXYScratch[i + 3 * roiW])
                    + w1 * (smoothXYScratch[i - 2 * roiW] + smoothXYScratch[i + 2 * roiW])
                    + w2 * (smoothXYScratch[i - roiW] + smoothXYScratch[i + roiW]) + w3 * smoothXYScratch[i]
                let sYY = w0 * (smoothYYScratch[i - 3 * roiW] + smoothYYScratch[i + 3 * roiW])
                    + w1 * (smoothYYScratch[i - 2 * roiW] + smoothYYScratch[i + 2 * roiW])
                    + w2 * (smoothYYScratch[i - roiW] + smoothYYScratch[i + roiW]) + w3 * smoothYYScratch[i]
                let trace = sXX + sYY
                let diff = sXX - sYY
                let disc = (diff * diff + 4.0 * sXY * sXY).squareRoot()
                scoreScratch[i] = 0.5 * (trace - disc)
            }
        }

        // 3. Radius-3 (7×7) Non-Maximum Suppression + threshold.
        let minScoreF = Float(minScore)
        var candidates: [CornerCandidate] = []
        candidates.reserveCapacity(min((roiW * roiH) / 16, 1500))
        for ry in 3..<(roiH - 3) {
            let row = ry * roiW
            for rx in 3..<(roiW - 3) {
                let centerIdx = row + rx
                let s = scoreScratch[centerIdx]
                guard s >= minScoreF else { continue }
                var isMax = true
                for dy in -3...3 {
                    let nRow = (ry + dy) * roiW
                    for dx in -3...3 {
                        if dx == 0 && dy == 0 { continue }
                        let nIdx = nRow + (rx + dx)
                        let ns = scoreScratch[nIdx]
                        if ns > s || (ns == s && nIdx < centerIdx) {
                            isMax = false
                            break
                        }
                    }
                    if !isMax { break }
                }
                if isMax {
                    candidates.append(CornerCandidate(
                        point: TrackingPoint(x: Double(x0 + rx), y: Double(y0 + ry)),
                        score: Double(s)
                    ))
                }
            }
        }
        candidates.sort { $0.score > $1.score }
        if candidates.count > 1500 {
            candidates.removeLast(candidates.count - 1500)
        }
        return candidates
    }

    /// Port of Android v1.6 `seedFeatures`: ellipse-masked plate interior
    /// (<=0.88, rim pass <=1.04), free-point flat-patch guard, contrast/affinity
    /// ordering, low-contrast ROI stretch pass, persistent multi-level templates,
    /// and gradual support growth.
    private func seedFeatures(
        frame: GrayscaleFrame,
        pyramid: [PyramidLevel],
        center: TrackingPoint,
        halfWidth: Double,
        halfHeight: Double,
        existing: [TrackingPoint],
        plate: PlateEllipseTarget?
    ) -> [FeatureTrack] {
        guard let target = try? TrackingRegion(
            center: center, width: max(halfWidth * 2.0, 1.0), height: max(halfHeight * 2.0, 1.0)
        ) else { return [] }
        let budget = config.targetFeatures - existing.count
        guard budget > 0 else { return [] }
        let maximumNew = existing.isEmpty ? config.targetFeatures : min(budget, existing.count)
        guard maximumNew > 0 else { return [] }

        var selected = existing
        var spawned: [FeatureTrack] = []
        spawned.reserveCapacity(maximumNew)
        let spacing = config.featureSpacingPx
        let spacingSq = max(spacing, 1.0) * max(spacing, 1.0)
        let uniformCore = plate == nil && seedCoreSpan < 55 && seedCoreLuma != nil
        let halfSide = min(halfWidth, halfHeight)
        let margin = 6.0
        let coreLumaRef = seedCoreLuma

        func addCandidates(
            from source: GrayscaleFrame,
            maxPlateNormDist: Double,
            allowOuterContrastMismatch: Bool,
            minScore: Double,
            regionMargin: Double = 6.0
        ) {
            guard spawned.count < maximumNew else { return }
            var candidates = shiTomasiCandidates(
                frame: source, center: center, halfWidth: halfWidth, halfHeight: halfHeight, minScore: minScore
            )
            candidates = candidates.filter { candidate in
                let point = candidate.point
                guard target.contains(point, margin: regionMargin) else { return false }
                if let plate,
                   plate.normalizedDistance(point: point, center: center) > maxPlateNormDist {
                    return false
                }
                if plate == nil {
                    if localPatchSpan(
                        frame: frame, x: point.x, y: point.y, halfRadius: 3
                    ) < 10 { return false }
                    if !allowOuterContrastMismatch, uniformCore, let coreLumaRef {
                        let dist = hypot(point.x - center.x, point.y - center.y)
                        if dist > halfSide * 0.58 {
                            let mean = localPatchMean(
                                frame: frame, x: point.x, y: point.y, halfRadius: 2
                            )
                            if abs(mean - coreLumaRef) > 75.0 { return false }
                        }
                    }
                }
                return true
            }
            if let plate {
                let center = center
                let keyed = candidates.map { ($0, plate.normalizedDistance(point: $0.point, center: center)) }
                    .sorted { lhs, rhs in
                        if abs(lhs.1 - rhs.1) > 1e-9 { return lhs.1 < rhs.1 }
                        return lhs.0.score > rhs.0.score
                    }
                candidates = keyed.map(\.0)
            } else {
                let uniform = uniformCore
                let ref = coreLumaRef
                func metric(_ point: TrackingPoint) -> Double {
                    let dist = hypot(point.x - center.x, point.y - center.y)
                    var value = dist
                    if uniform, let ref, dist > halfSide * 0.45 {
                        let mean = localPatchMean(
                            frame: frame, x: point.x, y: point.y, halfRadius: 2
                        )
                        value += max(abs(mean - ref) - 45.0, 0.0) * 0.55
                    }
                    let span = localPatchSpan(
                        frame: frame, x: point.x, y: point.y, halfRadius: 3
                    )
                    if span < 18 {
                        value += Double(18 - span) * 1.2
                    }
                    return value
                }
                candidates = candidates.map { ($0, metric($0.point)) }
                    .sorted { $0.1 < $1.1 }
                    .map(\.0)
            }
            for candidate in candidates {
                let point = candidate.point
                let tooClose = selected.contains { existingPoint in
                    let dx = existingPoint.x - point.x
                    let dy = existingPoint.y - point.y
                    return dx * dx + dy * dy < spacingSq
                }
                if tooClose { continue }
                guard let templates = extractTemplates(at: point, from: pyramid) else { continue }
                selected.append(point)
                spawned.append(FeatureTrack(position: point, age: 1, templates: templates))
                if spawned.count >= maximumNew { break }
            }
        }

        addCandidates(
            from: frame, maxPlateNormDist: 0.88,
            allowOuterContrastMismatch: !uniformCore,
            minScore: 1.0
        )
        if uniformCore && selected.count < config.minimumFeatures {
            addCandidates(
                from: frame, maxPlateNormDist: 0.88,
                allowOuterContrastMismatch: true,
                minScore: 1.0
            )
        }

        // Low-light / low-contrast pass: linearly stretch the ROI dynamic range
        // to [0..255] so dark plates and dark garments reveal corners.
        var stretched: GrayscaleFrame?
        let pad = 8
        let rx0 = Int(floor(center.x - halfWidth - Double(pad))).clamped(to: 0...(frame.width - 1))
        let ry0 = Int(floor(center.y - halfHeight - Double(pad))).clamped(to: 0...(frame.height - 1))
        let rx1 = Int(ceil(center.x + halfWidth + Double(pad))).clamped(to: (rx0 + 1)...frame.width)
        let ry1 = Int(ceil(center.y + halfHeight + Double(pad))).clamped(to: (ry0 + 1)...frame.height)
        var minValue = 255
        var maxValue = 0
        for y in ry0..<ry1 {
            let row = y * frame.stride
            for x in rx0..<rx1 {
                let value = Int(frame.luma[row + x])
                if value < minValue { minValue = value }
                if value > maxValue { maxValue = value }
            }
        }
        let contrastSpan = maxValue - minValue
        if selected.count < config.minimumFeatures, (8...150).contains(contrastSpan) {
            var luma = frame.luma
            let scale = 255.0 / Double(contrastSpan)
            for y in ry0..<ry1 {
                let row = y * frame.stride
                for x in rx0..<rx1 {
                    let raw = Int(frame.luma[row + x])
                    let mapped = Int((Double(raw - minValue) * scale).rounded())
                    luma[row + x] = UInt8(min(max(mapped, 0), 255))
                }
            }
            if let stretchedFrame = try? GrayscaleFrame(
                width: frame.width, height: frame.height, luma: luma, stride: frame.stride
            ) {
                stretched = stretchedFrame
                addCandidates(
                    from: stretchedFrame, maxPlateNormDist: 0.88,
                    allowOuterContrastMismatch: true,
                    minScore: 0.5
                )
            }
        }

        if plate != nil && selected.count < config.minimumFeatures {
            addCandidates(
                from: stretched ?? frame, maxPlateNormDist: 1.04,
                allowOuterContrastMismatch: true,
                minScore: 0.5,
                regionMargin: min(margin, 2.0)
            )
        }
        return spawned
    }


}
