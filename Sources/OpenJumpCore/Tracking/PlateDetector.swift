import Foundation

public enum PlateDetectionMode: String, Equatable, Codable, Sendable {
    case auto = "AUTO"
    case assisted = "ASSISTED"
    case manual = "MANUAL"
}

public enum PlateDetectionSource: String, Equatable, Codable, Sendable {
    case contourEllipse = "CONTOUR_ELLIPSE"
    case arcEllipse = "ARC_ELLIPSE"
    case gradientCircle = "GRADIENT_CIRCLE"
}

/// Detected barbell plate geometry in pixel coordinates (pure Swift port of
/// Android v1.6 `PlateDetection.kt`).
public struct PlateDetection: Equatable, Sendable {
    public let center: TrackingPoint
    public let diameterPx: Double
    public let confidence: Double
    public let perspectiveRatio: Double
    public let mode: PlateDetectionMode
    public let ellipseMajorAxisPx: Double
    public let ellipseMinorAxisPx: Double
    public let ellipseAngleRadians: Double
    public let autoCalibrationAccepted: Bool
    public let source: PlateDetectionSource
    public let edgeSupport: Double
    public let edgeAlignment: Double
    public let coveredSectors: Int

    public init(
        center: TrackingPoint, diameterPx: Double, confidence: Double,
        perspectiveRatio: Double, mode: PlateDetectionMode,
        ellipseMajorAxisPx: Double, ellipseMinorAxisPx: Double,
        ellipseAngleRadians: Double, autoCalibrationAccepted: Bool,
        source: PlateDetectionSource = .contourEllipse,
        edgeSupport: Double = 0.0, edgeAlignment: Double = 0.0,
        coveredSectors: Int = 0
    ) {
        self.center = center
        self.diameterPx = max(diameterPx, 1)
        self.confidence = min(max(confidence, 0), 1)
        self.perspectiveRatio = min(max(perspectiveRatio, 0), 1)
        self.mode = mode
        self.ellipseMajorAxisPx = max(ellipseMajorAxisPx, 1)
        self.ellipseMinorAxisPx = min(max(ellipseMinorAxisPx, 1), max(ellipseMajorAxisPx, 1))
        self.ellipseAngleRadians = ellipseAngleRadians.isFinite ? ellipseAngleRadians : 0
        self.autoCalibrationAccepted = autoCalibrationAccepted
        self.source = source
        self.edgeSupport = min(max(edgeSupport, 0), 1)
        self.edgeAlignment = min(max(edgeAlignment, 0), 1)
        self.coveredSectors = min(max(coveredSectors, 0), 12)
    }

    public var ellipseTarget: PlateEllipseTarget {
        PlateEllipseTarget(
            semiMajorPx: ellipseMajorAxisPx * 0.5,
            semiMinorPx: ellipseMinorAxisPx * 0.5,
            angleRadians: ellipseAngleRadians
        )
    }

    public var estimatedTiltDegrees: Double {
        acos(min(max(perspectiveRatio, 0.0), 1.0)) * 180.0 / .pi
    }

    /// Affine perspective model induced by this detected ellipse, or `nil` for circle-only fallbacks.
    public func perspectiveModel() -> PlanePerspectiveModel? {
        if source == .gradientCircle || perspectiveRatio <= 0.0 { return nil }
        let major = max(ellipseMajorAxisPx, ellipseMinorAxisPx)
        let minor = min(ellipseMajorAxisPx, ellipseMinorAxisPx)
        return try? PlanePerspectiveModel(
            majorAxisPx: major,
            minorAxisPx: minor,
            angleRadians: ellipseAngleRadians
        )
    }

    /// Maps detector geometry across anisotropic pixel coordinate scales without relaxing rejection.
    public func scaled(
        scaleX: Double,
        scaleY: Double,
        minimumPerspectiveRatioForCalibration: Double = PlateDetectorConfig().minimumPerspectiveRatioForCalibration
    ) -> PlateDetection {
        guard scaleX.isFinite, scaleX > 0.0, scaleY.isFinite, scaleY > 0.0 else { return self }
        if scaleX == 1.0 && scaleY == 1.0 { return self }
        let major = max(ellipseMajorAxisPx, ellipseMinorAxisPx)
        let minor = min(ellipseMajorAxisPx, ellipseMinorAxisPx)
        let scaledEllipse = try? PlanePerspectiveModel(
            majorAxisPx: major,
            minorAxisPx: minor,
            angleRadians: ellipseAngleRadians
        ).scaled(scaleX: scaleX, scaleY: scaleY)
        let mappedMajor = scaledEllipse?.majorAxisPx ?? (major * 0.5 * (scaleX + scaleY))
        let mappedMinor = scaledEllipse?.minorAxisPx ?? (minor * 0.5 * (scaleX + scaleY))
        let mappedAngle = scaledEllipse?.angleRadians ?? ellipseAngleRadians
        let mappedAxisRatio = scaledEllipse?.perspectiveRatio ?? min(max(mappedMinor / max(mappedMajor, 1e-9), 0.0), 1.0)
        let mappedPerspectiveRatio = min(perspectiveRatio, mappedAxisRatio)
        return PlateDetection(
            center: TrackingPoint(x: center.x * scaleX, y: center.y * scaleY),
            diameterPx: diameterPx * 0.5 * (scaleX + scaleY),
            confidence: confidence,
            perspectiveRatio: mappedPerspectiveRatio,
            mode: mode,
            ellipseMajorAxisPx: mappedMajor,
            ellipseMinorAxisPx: mappedMinor,
            ellipseAngleRadians: mappedAngle,
            autoCalibrationAccepted: autoCalibrationAccepted &&
                mappedPerspectiveRatio >= minimumPerspectiveRatioForCalibration,
            source: source,
            edgeSupport: edgeSupport,
            edgeAlignment: edgeAlignment,
            coveredSectors: coveredSectors
        )
    }

    /// Creates a metric calibration from this plate detection, attaching affine perspective
    /// rectification whenever the detection comes from an elliptical fit.
    public func makeCalibration(frameIndex: Int, referenceLengthM: Double) throws -> MetricCalibration {
        if let perspective = perspectiveModel() {
            return try MetricScale.createFromEllipse(
                frameIndex: frameIndex,
                center: ImagePoint(x: center.x, y: center.y),
                perspective: perspective,
                referenceLengthM: referenceLengthM,
                endpointAngleRadians: ellipseAngleRadians
            )
        }
        let (pA, pB) = calibrationEndpoints()
        return try MetricScale.create(
            frameIndex: frameIndex,
            pointA: ImagePoint(x: pA.x, y: pA.y),
            pointB: ImagePoint(x: pB.x, y: pB.y),
            referenceLengthM: referenceLengthM
        )
    }

    public func calibrationEndpoints() -> (TrackingPoint, TrackingPoint) {
        let half = diameterPx * 0.5
        let dx = cos(ellipseAngleRadians) * half
        let dy = sin(ellipseAngleRadians) * half
        return (
            TrackingPoint(x: center.x - dx, y: center.y - dy),
            TrackingPoint(x: center.x + dx, y: center.y + dy)
        )
    }

    /// Returns an interactively edited copy of this detection. The center and
    /// axes are preserved as geometry; a `gradientCircle` fallback is promoted
    /// to `contourEllipse` so the edited ellipse keeps its perspective model
    /// instead of silently losing it. `angleRadians` defaults to the current
    /// orientation; pass a new angle when rotating the ellipse.
    public func withGeometry(
        center: TrackingPoint,
        majorAxisPx: Double,
        minorAxisPx: Double,
        angleRadians: Double? = nil
    ) -> PlateDetection {
        let minimum = PlateProposalGeometry.minimumDiameterPx
        let major = max(majorAxisPx, minimum)
        let minor = min(max(minorAxisPx, minimum), major)
        let ratio = min(max(minor / major, 0), 1)
        let resolvedAngle = angleRadians.map(PlateProposalGeometry.normalizeEllipseAngleRadians) ?? ellipseAngleRadians
        let resolvedSource: PlateDetectionSource = source == .gradientCircle ? .contourEllipse : source
        return PlateDetection(
            center: center, diameterPx: major, confidence: confidence,
            perspectiveRatio: ratio, mode: .manual,
            ellipseMajorAxisPx: major, ellipseMinorAxisPx: minor,
            ellipseAngleRadians: resolvedAngle,
            autoCalibrationAccepted: ratio >= PlateDetectorConfig().minimumPerspectiveRatioForCalibration,
            source: resolvedSource, edgeSupport: edgeSupport,
            edgeAlignment: edgeAlignment, coveredSectors: coveredSectors
        )
    }
}

public struct PlateDetectorConfig: Equatable, Sendable {
    public var assistedTightRadiusFraction: Double = 0.18
    public var minimumAssistedTightRadiusPx: Int = 110
    public var maximumAssistedTightRadiusPx: Int = 380
    public var assistedWideRadiusFraction: Double = 0.34
    public var minimumAssistedWideRadiusPx: Int = 180
    public var maximumAssistedWideRadiusPx: Int = 560
    public var minimumDiameterFraction: Double = 0.045
    public var maximumDiameterFraction: Double = 0.68
    public var minimumContourPoints: Int = 28
    public var minimumPerspectiveRatioForDetection: Double = 0.52
    public var minimumPerspectiveRatioForCalibration: Double = 0.68
    public var minimumAssistedConfidence: Double = 0.62
    public var minimumAutomaticConfidence: Double = 0.70
    public var automaticAmbiguityMargin: Double = 0.08
    public var maximumTapEllipseDistance: Double = 1.05
    public var maximumStackCenterOffsetFraction: Double = 0.16
    public var minimumStackCenterOffsetPx: Double = 6.0

    public init() {}
}

public enum PlateDetectionOutcome: Equatable, Sendable {
    case found(detection: PlateDetection, candidateCount: Int)
    case ambiguous(candidateCount: Int, bestConfidence: Double)
    case notFound(reason: String, candidateCount: Int)

    public var detection: PlateDetection? {
        if case .found(let d, _) = self { return d }
        return nil
    }
}

/// Zero-dependency pure Swift port of Android v1.6 `GeometricPlateDetector`:
/// 1. Quantile-threshold external contour ellipse fitting (`CONTOUR_ELLIPSE`)
/// 2. Canny curved-arc splitting + mutually-concave pairing (`ARC_ELLIPSE`)
/// 3. Gradient-normal circular voting assisted fallback (`GRADIENT_CIRCLE`)
/// 4. Low-light CLAHE second pass when raw detection fails or degrades.
public enum GeometricPlateDetector {
    private static let sectorCount = 12
    private static let maxArcsRetained = 40
    private static let maxArcsForPairing = 24
    private static let maxHypothesesToRefine = 12
    private static let gradientCircleMaxTapDistance = 0.92
    private static let cos96: [Double] = (0..<96).map { cos(2.0 * .pi * Double($0) / 96.0) }
    private static let sin96: [Double] = (0..<96).map { sin(2.0 * .pi * Double($0) / 96.0) }

    public static func enhanceLowLightIfNeeded(_ frame: GrayscaleFrame) -> GrayscaleFrame {
        LowLightContrastEnhancer.enhanceIfNeeded(frame)
    }

    public static func detectAuto(
        frame: GrayscaleFrame,
        config: PlateDetectorConfig = PlateDetectorConfig(),
        motionActivity: [UInt8]? = nil
    ) -> PlateDetection? {
        detectAutoOutcome(frame: frame, config: config, motionActivity: motionActivity).detection
    }

    public static func detectAutoOutcome(
        frame: GrayscaleFrame,
        config: PlateDetectorConfig = PlateDetectorConfig(),
        motionActivity: [UInt8]? = nil
    ) -> PlateDetectionOutcome {
        guard frame.width >= 32, frame.height >= 32 else {
            return .notFound(reason: "Frame too small", candidateCount: 0)
        }
        let roi = PlateRoi(left: 0, top: 0, width: frame.width, height: frame.height)
        return detect(frame: frame, mode: .auto, tap: nil, roi: roi, config: config, motionActivity: motionActivity)
    }

    public static func detectAssisted(
        frame: GrayscaleFrame,
        hintCenter: TrackingPoint,
        expectedRadiusRangePx: ClosedRange<Double>? = nil,
        config: PlateDetectorConfig = PlateDetectorConfig()
    ) -> PlateDetection? {
        detectAssistedOutcome(frame: frame, hintCenter: hintCenter, expectedRadiusRangePx: expectedRadiusRangePx, config: config).detection
    }

    public static func detectAssistedOutcome(
        frame: GrayscaleFrame,
        hintCenter: TrackingPoint,
        expectedRadiusRangePx: ClosedRange<Double>? = nil,
        config: PlateDetectorConfig = PlateDetectorConfig()
    ) -> PlateDetectionOutcome {
        guard frame.width >= 32, frame.height >= 32 else {
            return .notFound(reason: "Frame too small", candidateCount: 0)
        }
        let clampedTap = TrackingPoint(
            x: min(max(hintCenter.x, 0), Double(frame.width - 1)),
            y: min(max(hintCenter.y, 0), Double(frame.height - 1))
        )
        var effectiveConfig = config
        if let range = expectedRadiusRangePx {
            let minDim = Double(min(frame.width, frame.height))
            effectiveConfig.minimumDiameterFraction = max(0.03, (range.lowerBound * 2.0) / max(minDim, 1))
            effectiveConfig.maximumDiameterFraction = min(0.95, (range.upperBound * 2.0) / max(minDim, 1))
        }
        let minDim = Double(min(frame.width, frame.height))
        let tightRadius = min(
            min(max(minDim * effectiveConfig.assistedTightRadiusFraction, Double(effectiveConfig.minimumAssistedTightRadiusPx)),
                Double(effectiveConfig.maximumAssistedTightRadiusPx)),
            minDim * 0.5
        )
        let tight = detectInTapWindow(frame: frame, tap: clampedTap, radiusPx: tightRadius, config: effectiveConfig)
        if case .found(let det, _) = tight,
           det.source != .gradientCircle,
           det.edgeSupport >= 0.55 {
            return tight
        }
        let wideRadius = min(
            min(max(minDim * effectiveConfig.assistedWideRadiusFraction, Double(effectiveConfig.minimumAssistedWideRadiusPx)),
                Double(effectiveConfig.maximumAssistedWideRadiusPx)),
            minDim * 0.5
        )
        if wideRadius <= tightRadius { return tight }
        let wide = detectInTapWindow(frame: frame, tap: clampedTap, radiusPx: wideRadius, config: effectiveConfig)
        switch (tight, wide) {
        case (.notFound, .found):
            return wide
        case (.found(let td, _), .found(let wd, _)):
            let tightIsEllipse = td.source != .gradientCircle
            let wideIsEllipse = wd.source != .gradientCircle
            if wideIsEllipse != tightIsEllipse {
                return wideIsEllipse ? wide : tight
            }
            return wideIsEllipse || wd.confidence > td.confidence ? wide : tight
        default:
            return tight
        }
    }

    // MARK: - Internal types

    private struct Candidate {
        let center: TrackingPoint
        let diameterPx: Double
        let confidence: Double
        let perspectiveRatio: Double
        let majorAxisPx: Double
        let minorAxisPx: Double
        let angleRadians: Double
        let tapDistance: Double
        let source: PlateDetectionSource
        let edgeSupport: Double
        let edgeAlignment: Double
        let coveredSectors: Int

        func toDetection(mode: PlateDetectionMode, config: PlateDetectorConfig) -> PlateDetection {
            let isEllipseSource = source == .contourEllipse || source == .arcEllipse
            let arcCalibrationSafe = source != .arcEllipse ||
                (coveredSectors >= 6 && edgeSupport >= 0.45 && edgeAlignment >= 0.72)
            return PlateDetection(
                center: center,
                diameterPx: diameterPx,
                confidence: confidence,
                perspectiveRatio: perspectiveRatio,
                mode: mode,
                ellipseMajorAxisPx: majorAxisPx,
                ellipseMinorAxisPx: minorAxisPx,
                ellipseAngleRadians: angleRadians,
                autoCalibrationAccepted: isEllipseSource
                    && arcCalibrationSafe
                    && perspectiveRatio >= config.minimumPerspectiveRatioForCalibration,
                source: source,
                edgeSupport: edgeSupport,
                edgeAlignment: edgeAlignment,
                coveredSectors: coveredSectors
            )
        }
    }

    private struct RimEdgeScan {
        let inlierPoints: [TrackingPoint]
        let inlierWeights: [Double]
        let support: Double
        let meanAlignment: Double
        let coveredSectors: Int
        let medianResidualPx: Double
        let conditioningRatio: Double
    }

    private struct VerifiedEllipse {
        let ellipse: EllipseHypothesis
        let edgeSupport: Double
        let edgeAlignment: Double
        let coveredSectors: Int
        let medianResidualPx: Double
        let conditioningRatio: Double
    }

    private struct CurvedArc {
        let points: [TrackingPoint]
        let midpoint: TrackingPoint
        let inwardNormal: TrackingPoint
        let minX: Double
        let maxX: Double
        let minY: Double
        let maxY: Double
        let totalTurnRad: Double
        let meanGradient: Double
    }

    // MARK: - Orchestration

    private static func detectInTapWindow(
        frame: GrayscaleFrame,
        tap: TrackingPoint,
        radiusPx: Double,
        config: PlateDetectorConfig
    ) -> PlateDetectionOutcome {
        let minDim = min(frame.width, frame.height)
        let side = min(max(Int((radiusPx * 2.0).rounded()), 32), minDim)
        let left = min(max(Int((tap.x - Double(side) * 0.5).rounded()), 0), frame.width - side)
        let top = min(max(Int((tap.y - Double(side) * 0.5).rounded()), 0), frame.height - side)
        return detect(frame: frame, mode: .assisted, tap: tap, roi: PlateRoi(left: left, top: top, width: side, height: side), config: config)
    }

    private static func detect(
        frame: GrayscaleFrame,
        mode: PlateDetectionMode,
        tap: TrackingPoint?,
        roi: PlateRoi,
        config: PlateDetectorConfig,
        motionActivity: [UInt8]? = nil
    ) -> PlateDetectionOutcome {
        let rawOutcome = detectSinglePass(frame: frame, mode: mode, tap: tap, roi: roi, config: config, motionActivity: motionActivity)
        let needsLowLightPass: Bool
        switch rawOutcome {
        case .found(let det, _):
            needsLowLightPass = mode == .assisted && det.source == .gradientCircle
        case .notFound:
            needsLowLightPass = true
        case .ambiguous:
            needsLowLightPass = false
        }
        let shouldRunClahe: Bool
        if !needsLowLightPass {
            shouldRunClahe = false
        } else if mode == .assisted {
            shouldRunClahe = LowLightContrastEnhancer.hasUsableContrast(frame: frame, roi: roi)
        } else {
            shouldRunClahe = LowLightContrastEnhancer.shouldEnhance(frame: frame, roi: roi)
                || LowLightContrastEnhancer.hasDarkShadowRegion(frame: frame, roi: roi)
        }
        guard shouldRunClahe else {
            return rawOutcome
        }
        let enhanced = LowLightContrastEnhancer.enhanceFrame(frame: frame, roi: roi)
        let enhancedOutcome = detectSinglePass(frame: enhanced, mode: mode, tap: tap, roi: roi, config: config, motionActivity: motionActivity)
        switch (rawOutcome, enhancedOutcome) {
        case (.notFound, .found):
            return enhancedOutcome
        case (.found(let rd, _), .found(let ed, _)):
            let enhancedIsEllipse = ed.source != .gradientCircle
            return (enhancedIsEllipse || ed.confidence > rd.confidence) ? enhancedOutcome : rawOutcome
        default:
            return rawOutcome
        }
    }

    private static func detectSinglePass(
        frame: GrayscaleFrame,
        mode: PlateDetectionMode,
        tap: TrackingPoint?,
        roi: PlateRoi,
        config: PlateDetectorConfig,
        motionActivity: [UInt8]? = nil
    ) -> PlateDetectionOutcome {
        let thresholds = quantileThresholds(frame: frame, roi: roi)
        guard !thresholds.isEmpty else {
            return .notFound(reason: "Insufficient contrast", candidateCount: 0)
        }
        let roiGrad = RoiGradients.compute(frame: frame, roi: roi)

        var contourCandidates: [Candidate] = []
        for threshold in thresholds {
            contourCandidates.append(contentsOf: candidatesAtThreshold(
                frame: frame, roi: roi, roiGrad: roiGrad, threshold: threshold,
                belowThreshold: true, tap: tap, config: config
            ))
            contourCandidates.append(contentsOf: candidatesAtThreshold(
                frame: frame, roi: roi, roiGrad: roiGrad, threshold: threshold,
                belowThreshold: false, tap: tap, config: config
            ))
        }
        let arcCandidates = arcEllipseCandidates(
            frame: frame, roi: roi, roiGrad: roiGrad, mode: mode, tap: tap, config: config
        )
        let voteCandidates = gradientVoteEllipseCandidates(
            frame: frame, roi: roi, roiGrad: roiGrad, mode: mode, tap: tap, config: config
        )

        let primaryDistinct = collapseEquivalentCandidates(contourCandidates + arcCandidates + voteCandidates, config: config)
            .sorted { a, b in
                if a.confidence != b.confidence { return a.confidence > b.confidence }
                return a.diameterPx > b.diameterPx
            }

        let hasEligiblePrimary: Bool
        switch mode {
        case .assisted:
            hasEligiblePrimary = primaryDistinct.contains {
                $0.tapDistance <= config.maximumTapEllipseDistance && $0.confidence >= config.minimumAssistedConfidence
            }
        case .auto:
            hasEligiblePrimary = !primaryDistinct.isEmpty
        case .manual:
            hasEligiblePrimary = false
        }

        let allCandidates: [Candidate]
        if mode == .assisted, let tap, !hasEligiblePrimary {
            allCandidates = primaryDistinct + assistedCircleCandidates(
                frame: frame, roi: roi, roiGrad: roiGrad, tap: tap, config: config
            )
        } else {
            allCandidates = primaryDistinct
        }
        let distinct = collapseEquivalentCandidates(allCandidates, config: config)
            .sorted { a, b in
                if a.confidence != b.confidence { return a.confidence > b.confidence }
                return a.diameterPx > b.diameterPx
            }

        guard !distinct.isEmpty else {
            return .notFound(reason: "No reliable circular or elliptical contour found", candidateCount: 0)
        }

        switch mode {
        case .assisted:
            let eligible = distinct.filter {
                $0.tapDistance <= config.maximumTapEllipseDistance && $0.confidence >= config.minimumAssistedConfidence
            }
            guard let best = selectBestAssistedCandidate(eligible, config: config) else {
                return .notFound(reason: "No consistent plate around tap", candidateCount: distinct.count)
            }
            return .found(detection: best.toDetection(mode: mode, config: config), candidateCount: distinct.count)
        case .auto:
            let reliable = distinct.filter { c in
                guard c.source != .gradientCircle else { return false }
                if c.source == .contourEllipse { return true }
                return c.edgeSupport >= 0.48 && c.coveredSectors >= 7 && c.edgeAlignment >= 0.72
            }
            let eligible = reliable.filter { $0.confidence >= config.minimumAutomaticConfidence }
            guard !eligible.isEmpty else {
                return .notFound(reason: "Best geometry below confidence threshold", candidateCount: distinct.count)
            }

            let finalists: [Candidate]
            if let motion = motionActivity, motion.count == frame.width * frame.height {
                let scored = eligible.map { c in
                    (candidate: c, motion: candidateMotion(c, frameWidth: frame.width, frameHeight: frame.height, motionActivity: motion))
                }
                let maxMotion = scored.map(\.motion).max() ?? 0.0
                if maxMotion >= 12.0 {
                    let moving = scored.filter { $0.motion >= maxMotion * 0.45 }.map(\.candidate)
                    if !moving.isEmpty {
                        finalists = moving
                    } else {
                        finalists = scored.filter { $0.motion >= maxMotion * 0.30 }.map(\.candidate)
                    }
                } else {
                    finalists = eligible
                }
            } else {
                finalists = eligible
            }

            guard let best = finalists.sorted(by: { a, b in
                if a.confidence != b.confidence { return a.confidence > b.confidence }
                return a.diameterPx > b.diameterPx
            }).first else {
                return .notFound(reason: "Best geometry below confidence threshold", candidateCount: distinct.count)
            }
            let competing = finalists.first { other in
                other.center != best.center
                    && !sameLoadedStack(best, other, config: config)
                    && other.confidence >= best.confidence - config.automaticAmbiguityMargin
            }
            if competing != nil {
                return .ambiguous(candidateCount: finalists.count, bestConfidence: best.confidence)
            }
            return .found(detection: best.toDetection(mode: mode, config: config), candidateCount: distinct.count)
        case .manual:
            return .notFound(reason: "Manual mode does not run detector", candidateCount: 0)
        }
    }

    private static func selectBestAssistedCandidate(_ eligible: [Candidate], config: PlateDetectorConfig) -> Candidate? {
        let containing = eligible.filter { $0.tapDistance <= config.maximumTapEllipseDistance }
        guard !containing.isEmpty else { return nil }
        let wellCentered = containing.filter { $0.tapDistance <= 0.78 }
        let pool = wellCentered.isEmpty ? containing : wellCentered
        guard let strongest = pool.max(by: { a, b in
            let aE = a.source != .gradientCircle ? 1 : 0
            let bE = b.source != .gradientCircle ? 1 : 0
            if aE != bE { return aE < bE }
            if a.confidence != b.confidence { return a.confidence < b.confidence }
            if a.edgeSupport != b.edgeSupport { return a.edgeSupport < b.edgeSupport }
            return a.tapDistance > b.tapDistance
        }) else { return nil }

        let competitiveLarger = containing.filter { c in
            let offset = hypot(c.center.x - strongest.center.x, c.center.y - strongest.center.y)
            return c.diameterPx >= strongest.diameterPx * 1.20
                && offset <= c.diameterPx * 0.25
                && c.confidence >= strongest.confidence - 0.12
                && (strongest.edgeSupport <= 0.0 || c.edgeSupport >= strongest.edgeSupport - 0.16 || (c.edgeSupport >= 0.75 && c.coveredSectors >= 10))
        }
        return competitiveLarger.max(by: { a, b in
            if a.diameterPx != b.diameterPx { return a.diameterPx < b.diameterPx }
            return a.confidence < b.confidence
        }) ?? strongest
    }

    // MARK: - CONTOUR_ELLIPSE

    private static func candidatesAtThreshold(
        frame: GrayscaleFrame,
        roi: PlateRoi,
        roiGrad: RoiGradients,
        threshold: Int,
        belowThreshold: Bool,
        tap: TrackingPoint?,
        config: PlateDetectorConfig
    ) -> [Candidate] {
        let contours = ExternalContourTracer.trace(
            frame: frame, roi: roi, threshold: threshold,
            belowThreshold: belowThreshold, minimumPoints: config.minimumContourPoints
        )
        var out: [Candidate] = []
        for points in contours {
            if ExternalContourTracer.touchesBorder(points, width: roi.width, height: roi.height) { continue }
            let perimeter = ExternalContourTracer.polygonPerimeter(points)
            let area = ExternalContourTracer.polygonArea(points)
            guard perimeter > 0, area > 0 else { continue }
            let step = max(points.count / 360, 1)
            var sampled: [TrackingPoint] = []
            sampled.reserveCapacity((points.count + step - 1) / step)
            var idx = 0
            while idx < points.count {
                sampled.append(TrackingPoint(x: Double(points[idx].0 + roi.left), y: Double(points[idx].1 + roi.top)))
                idx += step
            }
            guard let initial = DirectEllipseFitter.fitTrimmed(points: sampled) else { continue }
            if let cand = contourEllipseCandidate(
                initial: initial, contour: sampled, perimeter: perimeter, area: area,
                frame: frame, tap: tap, minRimGrad: roiGrad.rimMinGrad, config: config
            ) {
                out.append(cand)
            }
        }
        return out
    }

    private static func contourEllipseCandidate(
        initial: EllipseHypothesis,
        contour: [TrackingPoint],
        perimeter: Double,
        area: Double,
        frame: GrayscaleFrame,
        tap: TrackingPoint?,
        minRimGrad: Double,
        config: PlateDetectorConfig
    ) -> Candidate? {
        var hyp = initial
        let frameMin = Double(min(frame.width, frame.height))
        let minDiam = max(18.0, frameMin * config.minimumDiameterFraction)
        let maxDiam = frameMin * config.maximumDiameterFraction
        guard hyp.majorRadius * 2.0 >= minDiam, hyp.majorRadius * 2.0 <= maxDiam else { return nil }
        guard hyp.isWithinFrame(width: frame.width, height: frame.height, edgeTolerancePx: 2.0) else { return nil }
        guard hyp.perspectiveRatio >= config.minimumPerspectiveRatioForDetection else { return nil }

        if let tap, hyp.normalizedDistance(x: tap.x, y: tap.y) > config.maximumTapEllipseDistance * 1.15 {
            return nil
        }

        let fitError = contour.reduce(0.0) { $0 + abs(hyp.normalizedDistance(x: $1.x, y: $1.y) - 1.0) } / Double(contour.count)
        let fitScore = min(max(1.0 - fitError / 0.24, 0), 1)
        let ellipseArea = .pi * hyp.majorRadius * hyp.minorRadius
        let fillScore = min(max(1.0 - abs(area / ellipseArea - 1.0) / 0.38, 0), 1)
        let expectedPerim = ellipsePerimeter(a: hyp.majorRadius, b: hyp.minorRadius)
        let perimRatio = min(expectedPerim, perimeter) / max(max(expectedPerim, perimeter), 1e-6)
        let shapeScore = min(max(perimRatio / 0.88, 0), 1)
        guard fitScore >= 0.42, fillScore >= 0.35, shapeScore >= 0.45 else { return nil }

        let scan = scanEllipticalRimEdges(
            frame: frame, ellipse: hyp,
            searchBand: max(2.5, min(5.0, hyp.minorRadius * 0.09)),
            minGrad: minRimGrad
        )
        var edgeSupport = scan?.support ?? 0.0
        var edgeAlignment = scan?.meanAlignment ?? 0.0
        var coveredSectors = scan?.coveredSectors ?? 0
        var finalInliers = scan?.inlierPoints ?? []

        if let scan, scan.support >= 0.55, scan.coveredSectors >= 7, scan.inlierPoints.count >= 18 {
            if let snapped = fitWeightedAndRefine(prior: hyp, points: scan.inlierPoints, weights: scan.inlierWeights),
               snapped.majorRadius * 2.0 >= minDiam,
               snapped.majorRadius * 2.0 <= maxDiam,
               snapped.perspectiveRatio >= config.minimumPerspectiveRatioForDetection,
               snapped.isWithinFrame(width: frame.width, height: frame.height, edgeTolerancePx: 2.0),
               hypot(snapped.center.x - hyp.center.x, snapped.center.y - hyp.center.y) <= max(6.0, hyp.minorRadius * 0.14) {
                hyp = snapped
                if let rescanned = scanEllipticalRimEdges(
                    frame: frame, ellipse: snapped,
                    searchBand: max(2.5, min(4.0, snapped.minorRadius * 0.07)),
                    minGrad: minRimGrad
                ) {
                    edgeSupport = rescanned.support
                    edgeAlignment = rescanned.meanAlignment
                    coveredSectors = rescanned.coveredSectors
                    finalInliers = rescanned.inlierPoints
                }
            }
        }

        guard edgeSupport >= 0.35, coveredSectors >= 5 else { return nil }
        if isLikelyStraightPolygon(frame: frame, ellipse: hyp, minGrad: minRimGrad, hits: finalInliers) {
            return nil
        }

        let major = hyp.majorRadius * 2.0
        let minor = hyp.minorRadius * 2.0
        let sizeScore = diameterSizeScore(diameterPx: major, frameMin: frameMin, config: config)
        let edgeQualityScore: Double = edgeSupport > 0
            ? min(max(0.60 * min(max(edgeSupport / 0.85, 0), 1) + 0.40 * min(max((edgeAlignment - 0.55) / 0.40, 0), 1), 0), 1)
            : 0.0
        let hubBonus = 0.06 * measureConcentricHubScore(frame: frame, ellipse: hyp, minHubGrad: max(7.0, minRimGrad * 1.15))
        let confidence = min(max(
            0.34 * fitScore + 0.24 * shapeScore + 0.22 * edgeQualityScore + 0.12 * fillScore + 0.08 * sizeScore + hubBonus,
            0
        ), 1)
        let tapDist = tap.map { hyp.normalizedDistance(x: $0.x, y: $0.y) } ?? .infinity

        return Candidate(
            center: hyp.center, diameterPx: major, confidence: confidence,
            perspectiveRatio: hyp.perspectiveRatio, majorAxisPx: major, minorAxisPx: minor,
            angleRadians: hyp.angleRadians, tapDistance: tapDist, source: .contourEllipse,
            edgeSupport: edgeSupport, edgeAlignment: edgeAlignment, coveredSectors: coveredSectors
        )
    }

    // MARK: - ARC_ELLIPSE

    private static func arcEllipseCandidates(
        frame: GrayscaleFrame,
        roi: PlateRoi,
        roiGrad: RoiGradients,
        mode: PlateDetectionMode,
        tap: TrackingPoint?,
        config: PlateDetectorConfig
    ) -> [Candidate] {
        guard roi.width >= 32, roi.height >= 32 else { return [] }
        let segments = CannyEdgeDetector.detectSegments(frame: frame, roi: roi, lowFraction: 0.06, highFraction: 0.18)
        var arcs: [CurvedArc] = []
        for seg in segments {
            splitSegmentIntoCurvedArcs(raw: seg, roi: roi, roiGrad: roiGrad, output: &arcs)
        }
        arcs.sort { Double($0.points.count) * $0.meanGradient > Double($1.points.count) * $1.meanGradient }
        if arcs.count > maxArcsRetained { arcs = Array(arcs.prefix(maxArcsRetained)) }
        guard !arcs.isEmpty else { return [] }

        let frameMin = Double(min(frame.width, frame.height))
        let minDiam = max(18.0, frameMin * config.minimumDiameterFraction)
        let maxDiam = frameMin * config.maximumDiameterFraction
        var rawHypotheses: [EllipseHypothesis] = []

        // 1. Single long curved arcs (>= 72 deg span)
        for arc in arcs where arc.points.count >= 20 && abs(arc.totalTurnRad) >= 1.15 {
            let sampled = uniformSample(arc.points, maxCount: 48)
            guard let fit = fitAlgebraicAndValidate(points: sampled, frame: frame, minDiam: minDiam, maxDiam: maxDiam, tap: tap, config: config) else { continue }
            if medianNormalizedError(points: arc.points, hyp: fit) <= 0.11 {
                rawHypotheses.append(fit)
            }
        }

        // 2. Mutually-concave arc pairs (e.g. left & right plate rims split by a rack upright)
        let pairLimit = min(arcs.count, maxArcsForPairing)
        for i in 0..<pairLimit {
            for j in (i + 1)..<pairLimit {
                let a = arcs[i], b = arcs[j]
                guard arcsAreCompatible(a, b, minDiam: minDiam, maxDiam: maxDiam, tap: tap) else { continue }
                let combined = uniformSample(a.points, maxCount: 32) + uniformSample(b.points, maxCount: 32)
                guard let fit = fitAlgebraicAndValidate(points: combined, frame: frame, minDiam: minDiam, maxDiam: maxDiam, tap: tap, config: config) else { continue }
                if medianNormalizedError(points: a.points, hyp: fit) <= 0.11 && medianNormalizedError(points: b.points, hyp: fit) <= 0.11 {
                    rawHypotheses.append(fit)
                }
            }
        }
        guard !rawHypotheses.isEmpty else { return [] }

        let rankedHypotheses = deduplicateHypotheses(rawHypotheses).map { hyp -> (EllipseHypothesis, Double) in
            var consensus = 0
            for arc in arcs where medianNormalizedError(points: arc.points, hyp: hyp) <= 0.10 {
                consensus += arc.points.count
            }
            let bonus: Double = (tap.map { hyp.normalizedDistance(x: $0.x, y: $0.y) <= 1.0 } ?? false) ? 1.25 : 1.0
            return (hyp, Double(consensus) * bonus)
        }
        .sorted { $0.1 > $1.1 }
        .prefix(maxHypothesesToRefine)
        .map(\.0)

        var candidates: [Candidate] = []
        let minSupport = mode == .auto ? 0.56 : 0.42
        let minSectors = mode == .auto ? 8 : 5
        let minAlignment = mode == .auto ? 0.78 : 0.70

        for hyp in rankedHypotheses {
            var consensusPts: [TrackingPoint] = []
            for arc in arcs where medianNormalizedError(points: arc.points, hyp: hyp) <= 0.10 {
                consensusPts.append(contentsOf: uniformSample(arc.points, maxCount: 32))
            }
            let refinedInit = consensusPts.count >= 16
                ? (DirectEllipseFitter.refineGeometric(initial: hyp, points: consensusPts) ?? hyp)
                : hyp

            guard let verified = verifyAndRefineEllipseEdges(
                frame: frame, initial: refinedInit, minDiam: minDiam, maxDiam: maxDiam,
                roiGradThreshold: min(max(roiGrad.rimMinGrad, Double(roiGrad.edgeThreshold) * 0.10), 16.0),
                config: config
            ) else { continue }

            guard verified.edgeSupport >= minSupport,
                  verified.coveredSectors >= minSectors,
                  verified.edgeAlignment >= minAlignment,
                  verified.conditioningRatio >= 0.12 else { continue }

            let tapDist = tap.map { verified.ellipse.normalizedDistance(x: $0.x, y: $0.y) } ?? .infinity
            if tap != nil && tapDist > config.maximumTapEllipseDistance { continue }

            let major = verified.ellipse.majorRadius * 2.0
            let minor = verified.ellipse.minorRadius * 2.0
            let ratio = verified.ellipse.perspectiveRatio
            guard ratio >= config.minimumPerspectiveRatioForDetection else { continue }

            let supportScore = min(max(verified.edgeSupport / 0.85, 0), 1)
            let sectorScore = min(max(Double(verified.coveredSectors) / 10.0, 0), 1)
            let alignScore = min(max((verified.edgeAlignment - 0.55) / 0.40, 0), 1)
            let residualScore = min(max(1.0 - verified.medianResidualPx / max(2.2, verified.ellipse.minorRadius * 0.055), 0), 1)
            let sizeScore = diameterSizeScore(diameterPx: major, frameMin: frameMin, config: config)
            let hubBonus = 0.06 * measureConcentricHubScore(frame: frame, ellipse: verified.ellipse, minHubGrad: max(7.0, roiGrad.rimMinGrad * 1.15))
            let confidence = min(max(
                0.34 * supportScore + 0.24 * sectorScore + 0.20 * alignScore + 0.14 * residualScore + 0.08 * sizeScore + hubBonus,
                0
            ), 1)

            candidates.append(Candidate(
                center: verified.ellipse.center, diameterPx: major, confidence: confidence,
                perspectiveRatio: ratio, majorAxisPx: major, minorAxisPx: minor,
                angleRadians: verified.ellipse.angleRadians, tapDistance: tapDist,
                source: .arcEllipse, edgeSupport: verified.edgeSupport,
                edgeAlignment: verified.edgeAlignment, coveredSectors: verified.coveredSectors
            ))
        }
        return candidates
    }

    private static func splitSegmentIntoCurvedArcs(
        raw: [(Int, Int)], roi: PlateRoi, roiGrad: RoiGradients, output: inout [CurvedArc]
    ) {
        var sampled: [(Int, Int)] = []
        sampled.reserveCapacity(raw.count / 2 + 2)
        var i = 0
        while i < raw.count {
            sampled.append(raw[i])
            i += 2
        }
        let count = sampled.count
        guard count >= 6 else { return }

        let k = 4
        var turnAngles = [Double](repeating: 0, count: count)
        if count > k * 2 {
            for idx in k..<(count - k) {
                let prev = sampled[idx - k], cur = sampled[idx], next = sampled[idx + k]
                let inAng = atan2(Double(cur.1 - prev.1), Double(cur.0 - prev.0))
                let outAng = atan2(Double(next.1 - cur.1), Double(next.0 - cur.0))
                turnAngles[idx] = wrapAngle(outAng - inAng)
            }
        }

        // Strip truly straight segments (rack uprights, bench rails) while preserving
        // large circular rims (R = 80..220 px) whose local turn angle is gentle.
        var isStraight = [Bool](repeating: false, count: count)
        let straightRunMin = 9
        var runStart = -1
        func markIfTrulyStraight(from startIdx: Int, to endExclusive: Int) {
            let len = endExclusive - startIdx
            guard len >= straightRunMin else { return }
            let p0 = sampled[startIdx]
            let p1 = sampled[endExclusive - 1]
            let chordDx = Double(p1.0 - p0.0)
            let chordDy = Double(p1.1 - p0.1)
            let chordLen = hypot(chordDx, chordDy)
            var runTotalTurn = 0.0
            var prevAng: Double?
            var maxSagitta = 0.0
            for j in startIdx..<endExclusive {
                let cur = sampled[j]
                if j > startIdx {
                    let prev = sampled[j - 1]
                    let ang = atan2(Double(cur.1 - prev.1), Double(cur.0 - prev.0))
                    if let prevAng { runTotalTurn += wrapAngle(ang - prevAng) }
                    prevAng = ang
                }
                if chordLen > 1e-6 {
                    let sag = abs(Double(cur.0 - p0.0) * (-chordDy) + Double(cur.1 - p0.1) * chordDx) / chordLen
                    if sag > maxSagitta { maxSagitta = sag }
                }
            }
            if abs(runTotalTurn) < 0.10 && maxSagitta < 1.1 {
                for j in startIdx..<endExclusive { isStraight[j] = true }
            }
        }
        if count > k * 2 {
            for idx in k..<(count - k) {
                if abs(turnAngles[idx]) < 0.045 {
                    if runStart < 0 { runStart = idx }
                } else {
                    if runStart >= 0 {
                        markIfTrulyStraight(from: runStart, to: idx)
                    }
                    runStart = -1
                }
            }
            if runStart >= 0 {
                markIfTrulyStraight(from: runStart, to: count - k)
            }
        }

        var start = -1
        var dominantSign = 0
        var oppositeStreak = 0
        func flush(_ endInclusive: Int) {
            if start >= 0 && endInclusive - start + 1 >= 6,
               let arc = buildCurvedArc(sampled: sampled, startIdx: start, endIdx: endInclusive, roi: roi, roiGrad: roiGrad) {
                output.append(arc)
            }
            start = -1
            dominantSign = 0
            oppositeStreak = 0
        }

        for idx in 0..<count {
            if isStraight[idx] {
                flush(idx - 1)
                continue
            }
            let turn = turnAngles[idx]
            let absTurn = abs(turn)
            let sharpCorner = idx >= k && idx < count - k
                && absTurn > 0.52
                && absTurn >= abs(turnAngles[idx - 1])
                && absTurn >= abs(turnAngles[idx + 1])
            if sharpCorner {
                flush(idx - 1)
                continue
            }
            if start < 0 { start = idx }
            let sign = turn > 0.08 ? 1 : (turn < -0.08 ? -1 : 0)
            if sign != 0 {
                if dominantSign == 0 {
                    dominantSign = sign
                } else if sign != dominantSign {
                    oppositeStreak += 1
                    if oppositeStreak >= 2 {
                        flush(idx - 2)
                        start = idx
                        dominantSign = sign
                        oppositeStreak = 0
                    }
                } else {
                    oppositeStreak = 0
                }
            }
        }
        flush(count - 1)
    }

    private static func buildCurvedArc(
        sampled: [(Int, Int)], startIdx: Int, endIdx: Int, roi: PlateRoi, roiGrad: RoiGradients
    ) -> CurvedArc? {
        let len = endIdx - startIdx + 1
        guard len >= 6 else { return nil }
        let pStart = sampled[startIdx], pEnd = sampled[endIdx]
        let chordDx = Double(pEnd.0 - pStart.0)
        let chordDy = Double(pEnd.1 - pStart.1)
        let chord = hypot(chordDx, chordDy)
        let isNearlyClosed = chord < 8.0 && len >= 14

        var pts: [TrackingPoint] = []
        pts.reserveCapacity(len)
        var minX = Double.infinity, maxX = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity
        var sumX = 0.0, sumY = 0.0, gradSum = 0.0
        var maxSignedSagitta = 0.0, maxAbsSagitta = 0.0
        let cnX = chord > 1e-6 ? -chordDy / chord : 0.0
        let cnY = chord > 1e-6 ? chordDx / chord : 0.0

        for idx in startIdx...endIdx {
            let pt = sampled[idx]
            let gx = Double(pt.0 + roi.left)
            let gy = Double(pt.1 + roi.top)
            pts.append(TrackingPoint(x: gx, y: gy))
            minX = min(minX, gx); maxX = max(maxX, gx)
            minY = min(minY, gy); maxY = max(maxY, gy)
            sumX += gx; sumY += gy
            if pt.0 >= 1 && pt.0 < roi.width - 1 && pt.1 >= 1 && pt.1 < roi.height - 1 {
                gradSum += Double(roiGrad.magnitude[pt.1 * roi.width + pt.0])
            }
            if !isNearlyClosed && chord > 1e-6 {
                let sd = Double(pt.0 - pStart.0) * cnX + Double(pt.1 - pStart.1) * cnY
                if abs(sd) > maxAbsSagitta {
                    maxAbsSagitta = abs(sd)
                    maxSignedSagitta = sd
                }
            }
        }

        var totalTurn = 0.0
        var prevAng: Double?
        for idx in (startIdx + 1)...endIdx {
            let a = sampled[idx - 1], b = sampled[idx]
            let ang = atan2(Double(b.1 - a.1), Double(b.0 - a.0))
            if let prevAng { totalTurn += wrapAngle(ang - prevAng) }
            prevAng = ang
        }

        if !isNearlyClosed {
            if chord < 8.0 || abs(totalTurn) < 0.22 || maxAbsSagitta / chord < 0.024 { return nil }
        } else if abs(totalTurn) < 1.2 {
            return nil
        }

        let midPt = pts[pts.count / 2]
        let centroid = TrackingPoint(x: sumX / Double(len), y: sumY / Double(len))
        let inward: TrackingPoint
        if isNearlyClosed {
            let dx = centroid.x - midPt.x, dy = centroid.y - midPt.y
            let d = hypot(dx, dy)
            inward = d > 1e-6 ? TrackingPoint(x: dx / d, y: dy / d) : TrackingPoint(x: 0, y: 0)
        } else {
            let sign = maxSignedSagitta >= 0 ? -1.0 : 1.0
            inward = TrackingPoint(x: cnX * sign, y: cnY * sign)
        }

        return CurvedArc(
            points: pts, midpoint: midPt, inwardNormal: inward,
            minX: minX, maxX: maxX, minY: minY, maxY: maxY,
            totalTurnRad: totalTurn, meanGradient: gradSum / Double(len)
        )
    }

    private static func arcsAreCompatible(
        _ a: CurvedArc, _ b: CurvedArc, minDiam: Double, maxDiam: Double, tap: TrackingPoint?
    ) -> Bool {
        let combSpan = max(max(a.maxX, b.maxX) - min(a.minX, b.minX), max(a.maxY, b.maxY) - min(a.minY, b.minY))
        guard combSpan >= minDiam * 0.45, combSpan <= maxDiam * 1.15 else { return false }
        if let tap {
            let midX = 0.5 * (min(a.minX, b.minX) + max(a.maxX, b.maxX))
            let midY = 0.5 * (min(a.minY, b.minY) + max(a.maxY, b.maxY))
            if hypot(midX - tap.x, midY - tap.y) > max(combSpan, minDiam) * 0.90 { return false }
        }
        let abX = b.midpoint.x - a.midpoint.x
        let abY = b.midpoint.y - a.midpoint.y
        let dist = hypot(abX, abY)
        guard dist >= minDiam * 0.25 else { return false }
        let dotA = (abX * a.inwardNormal.x + abY * a.inwardNormal.y) / dist
        let dotB = (-abX * b.inwardNormal.x - abY * b.inwardNormal.y) / dist
        return dotA > 0.12 && dotB > 0.12
    }

    private static func fitAlgebraicAndValidate(
        points: [TrackingPoint], frame: GrayscaleFrame,
        minDiam: Double, maxDiam: Double, tap: TrackingPoint?, config: PlateDetectorConfig
    ) -> EllipseHypothesis? {
        guard points.count >= 10, let hyp = DirectEllipseFitter.fitAlgebraic(points: points) else { return nil }
        let major = hyp.majorRadius * 2.0
        guard major >= minDiam, major <= maxDiam,
              hyp.perspectiveRatio >= config.minimumPerspectiveRatioForDetection,
              hyp.isWithinFrame(width: frame.width, height: frame.height, edgeTolerancePx: 3.0) else { return nil }
        if let tap, hyp.normalizedDistance(x: tap.x, y: tap.y) > config.maximumTapEllipseDistance { return nil }
        return hyp
    }

    private static func fitWeightedAndRefine(
        prior: EllipseHypothesis, points: [TrackingPoint], weights: [Double]
    ) -> EllipseHypothesis? {
        let start = DirectEllipseFitter.fitAlgebraic(points: points, weights: weights) ?? prior
        return DirectEllipseFitter.refineGeometric(initial: start, points: points, maxIterations: 8) ?? start
    }

    // MARK: - Sub-pixel elliptical rim edge scan & concentric hub

    private static func verifyAndRefineEllipseEdges(
        frame: GrayscaleFrame, initial: EllipseHypothesis,
        minDiam: Double, maxDiam: Double, roiGradThreshold: Double, config: PlateDetectorConfig,
        coarseInit: Bool = false
    ) -> VerifiedEllipse? {
        var current = initial
        let bands: [Double] = coarseInit
            ? [
                max(4.0, min(14.0, current.minorRadius * 0.18)),
                max(3.0, min(8.0, current.minorRadius * 0.10)),
                max(2.5, min(5.0, current.minorRadius * 0.06)),
            ]
            : [
                max(3.0, min(7.0, current.minorRadius * 0.13)),
                max(2.5, min(5.0, current.minorRadius * 0.08)),
            ]
        let lastPass = bands.count - 1
        for pass in 0...lastPass {
            guard let scan = scanEllipticalRimEdges(frame: frame, ellipse: current, searchBand: bands[pass], minGrad: roiGradThreshold) else {
                return nil
            }
            if pass < lastPass {
                if scan.inlierPoints.count >= 16 && scan.coveredSectors >= 5,
                   let fitted = fitWeightedAndRefine(prior: current, points: scan.inlierPoints, weights: scan.inlierWeights),
                   fitted.majorRadius * 2.0 >= minDiam,
                   fitted.majorRadius * 2.0 <= maxDiam,
                   fitted.perspectiveRatio >= config.minimumPerspectiveRatioForDetection,
                   fitted.isWithinFrame(width: frame.width, height: frame.height, edgeTolerancePx: 2.0) {
                    current = fitted
                }
            } else {
                guard current.isWithinFrame(width: frame.width, height: frame.height, edgeTolerancePx: 2.0) else {
                    return nil
                }
                let verified = VerifiedEllipse(
                    ellipse: current, edgeSupport: scan.support, edgeAlignment: scan.meanAlignment,
                    coveredSectors: scan.coveredSectors, medianResidualPx: scan.medianResidualPx,
                    conditioningRatio: scan.conditioningRatio
                )
                if isLikelyStraightPolygon(frame: frame, ellipse: current, minGrad: roiGradThreshold, hits: scan.inlierPoints) {
                    return nil
                }
                return verified
            }
        }
        return nil
    }

    /// Rejects false-positive ellipses inscribed inside straight rectangular frames
    /// (such as squat rack cells or wall tiles) by walking along each hit point's
    /// *actual* image gradient tangent. A true plate rim curves well off its
    /// tangent line within `d`, while a straight beam continues with the same
    /// signed gradient normal in at least one direction.
    private static func isLikelyStraightPolygon(
        frame: GrayscaleFrame,
        ellipse: EllipseHypothesis,
        minGrad: Double,
        hits: [TrackingPoint]
    ) -> Bool {
        guard hits.count >= 8 else { return false }
        let d = max(13.0, min(44.0, ellipse.minorRadius * 0.52))

        func sampleGradient(at x: Double, y: Double) -> (gx: Double, gy: Double, mag: Double)? {
            guard let left = sampleBilinear(frame, x: x - 1.0, y: y),
                  let right = sampleBilinear(frame, x: x + 1.0, y: y),
                  let up = sampleBilinear(frame, x: x, y: y - 1.0),
                  let down = sampleBilinear(frame, x: x, y: y + 1.0) else { return nil }
            let gx = right - left
            let gy = down - up
            let magSq = gx * gx + gy * gy
            guard magSq >= minGrad * minGrad else { return nil }
            return (gx, gy, magSq.squareRoot())
        }

        func hasSameEdge(at x: Double, y: Double, nx: Double, ny: Double) -> Bool {
            for off in [-0.5, 0.0, 0.5] {
                guard let g = sampleGradient(at: x + off * nx, y: y + off * ny) else { continue }
                let signedAlign = (g.gx * nx + g.gy * ny) / g.mag
                if signedAlign >= 0.88 { return true }
            }
            return false
        }

        var evaluatedHits = 0
        var straightHits = 0
        for pt in hits {
            guard let g0 = sampleGradient(at: pt.x, y: pt.y) else { continue }
            evaluatedHits += 1
            let nx = g0.gx / g0.mag
            let ny = g0.gy / g0.mag
            let tx = -ny
            let ty = nx
            let forwardStraight = hasSameEdge(at: pt.x + 0.5 * d * tx, y: pt.y + 0.5 * d * ty, nx: nx, ny: ny)
                && hasSameEdge(at: pt.x + d * tx, y: pt.y + d * ty, nx: nx, ny: ny)
            let backwardStraight = hasSameEdge(at: pt.x - 0.5 * d * tx, y: pt.y - 0.5 * d * ty, nx: nx, ny: ny)
                && hasSameEdge(at: pt.x - d * tx, y: pt.y - d * ty, nx: nx, ny: ny)
            if forwardStraight || backwardStraight {
                straightHits += 1
            }
        }
        guard evaluatedHits >= 8 else { return false }
        return Double(straightHits) / Double(evaluatedHits) >= 0.55
    }

    private static func scanEllipticalRimEdges(
        frame: GrayscaleFrame, ellipse: EllipseHypothesis, searchBand: Double, minGrad: Double
    ) -> RimEdgeScan? {
        let samples = 48
        let cosPhi = cos(ellipse.angleRadians)
        let sinPhi = sin(ellipse.angleRadians)
        let a = ellipse.majorRadius
        let b = ellipse.minorRadius
        let cx = ellipse.center.x
        let cy = ellipse.center.y

        struct Hit {
            let rayIndex: Int
            let sector: Int
            let point: TrackingPoint
            let normalX: Double
            let normalY: Double
            let offsetPx: Double
            let signedGrad: Double
            let alignment: Double
        }

        var rawHits: [Hit] = []
        rawHits.reserveCapacity(samples)
        var posSum = 0.0, negSum = 0.0

        for i in 0..<samples {
            let t = 2.0 * .pi * Double(i) / Double(samples)
            let cosT = cos(t), sinT = sin(t)
            let lx = a * cosT, ly = b * sinT
            let px = cx + lx * cosPhi - ly * sinPhi
            let py = cy + lx * sinPhi + ly * cosPhi
            let nLocalX = b * cosT, nLocalY = a * sinT
            let nLen = max(hypot(nLocalX, nLocalY), 1e-9)
            let nuX = nLocalX / nLen, nuY = nLocalY / nLen
            let nx = nuX * cosPhi - nuY * sinPhi
            let ny = nuX * sinPhi + nuY * cosPhi

            let steps = max(Int((2.0 * searchBand).rounded()), 2)
            var bestScore = 0.0, bestIdx = -1, bestSigned = 0.0, bestAlign = 0.0
            var grads = [Double](repeating: 0, count: steps + 1)
            var offsets = [Double](repeating: 0, count: steps + 1)

            for s in 0...steps {
                let off = -searchBand + (2.0 * searchBand) * Double(s) / Double(steps)
                offsets[s] = off
                let sx = px + off * nx, sy = py + off * ny
                guard let left = sampleBilinear(frame, x: sx - 1.0, y: sy),
                      let right = sampleBilinear(frame, x: sx + 1.0, y: sy),
                      let up = sampleBilinear(frame, x: sx, y: sy - 1.0),
                      let down = sampleBilinear(frame, x: sx, y: sy + 1.0) else { continue }
                let gx = right - left, gy = down - up
                let magSq = gx * gx + gy * gy
                guard magSq >= minGrad * minGrad else { continue }
                let mag = magSq.squareRoot()
                let g = gx * nx + gy * ny
                let align = abs(g) / mag
                guard align >= 0.68 else { continue }
                grads[s] = g
                let normDist = off / searchBand
                let score = abs(g) * align * (1.0 - 0.15 * normDist * normDist)
                if score > bestScore {
                    bestScore = score
                    bestIdx = s
                    bestSigned = g
                    bestAlign = align
                }
            }
            guard bestIdx >= 0 else { continue }
            var refinedOff = offsets[bestIdx]
            if bestIdx >= 1 && bestIdx < steps {
                let g0 = abs(grads[bestIdx - 1]), g1 = abs(grads[bestIdx]), g2 = abs(grads[bestIdx + 1])
                let denom = g0 - 2.0 * g1 + g2
                if denom < -1e-6 {
                    let stepSize = (2.0 * searchBand) / Double(steps)
                    refinedOff = offsets[bestIdx] + min(max(0.5 * (g0 - g2) / denom, -0.5), 0.5) * stepSize
                }
            }
            rawHits.append(Hit(
                rayIndex: i, sector: (i * 12) / samples,
                point: TrackingPoint(x: px + refinedOff * nx, y: py + refinedOff * ny),
                normalX: nx, normalY: ny, offsetPx: abs(refinedOff),
                signedGrad: bestSigned, alignment: bestAlign
            ))
            if bestSigned > 0 { posSum += abs(bestSigned) } else { negSum += abs(bestSigned) }
        }

        guard !rawHits.isEmpty else { return nil }
        let wantPositive = posSum >= negSum
        let dominantHits = rawHits.filter { wantPositive ? $0.signedGrad > 0 : $0.signedGrad < 0 }
        guard dominantHits.count >= 8 else { return nil }

        let inlierTol = max(2.0, b * 0.055)
        // Retain opposite-polarity hits only when they form coherent contiguous arcs (>= 3 rays)
        var minorityMap = [Hit?](repeating: nil, count: samples)
        var minorityCount = 0
        for hit in rawHits {
            let isMinority = wantPositive ? hit.signedGrad < 0 : hit.signedGrad > 0
            if isMinority && hit.alignment >= 0.76 && hit.offsetPx <= inlierTol {
                minorityMap[hit.rayIndex] = hit
                minorityCount += 1
            }
        }
        var coherentMinority: [Hit] = []
        if minorityCount >= 3 {
            var visited = [Bool](repeating: false, count: samples)
            for start in 0..<samples where minorityMap[start] != nil && !visited[start] {
                var cluster: [Hit] = []
                var queue: [Int] = [start]
                visited[start] = true
                var head = 0
                while head < queue.count {
                    let idx = queue[head]; head += 1
                    if let h = minorityMap[idx] { cluster.append(h) }
                    for step in [-2, -1, 1, 2] {
                        let nb = (idx + step + samples) % samples
                        if minorityMap[nb] != nil && !visited[nb] {
                            visited[nb] = true
                            queue.append(nb)
                        }
                    }
                }
                if cluster.count >= 3 { coherentMinority.append(contentsOf: cluster) }
            }
        }

        let polFiltered = coherentMinority.isEmpty ? dominantHits : dominantHits + coherentMinority
        guard polFiltered.count >= 10 else { return nil }
        let closeInliers = polFiltered.filter { $0.offsetPx <= inlierTol }
        let inliers = closeInliers.isEmpty ? polFiltered : closeInliers

        var sectors = [Bool](repeating: false, count: sectorCount)
        var hxx = 0.0, hxy = 0.0, hyy = 0.0, alignSum = 0.0
        var residuals: [Double] = []
        var pts: [TrackingPoint] = []
        var weights: [Double] = []
        residuals.reserveCapacity(inliers.count)
        pts.reserveCapacity(inliers.count)
        weights.reserveCapacity(inliers.count)

        for hit in inliers {
            sectors[hit.sector] = true
            hxx += hit.normalX * hit.normalX
            hxy += hit.normalX * hit.normalY
            hyy += hit.normalY * hit.normalY
            alignSum += hit.alignment
            residuals.append(hit.offsetPx)
            pts.append(hit.point)
            weights.append(abs(hit.signedGrad) * hit.alignment)
        }
        residuals.sort()
        let traceHalf = 0.5 * (hxx + hyy)
        let disc = hypot(0.5 * (hxx - hyy), hxy)
        let lamMax = max(traceHalf + disc, 1e-9)
        let lamMin = max(traceHalf - disc, 0.0)

        return RimEdgeScan(
            inlierPoints: pts, inlierWeights: weights,
            support: Double(inliers.count) / Double(samples),
            meanAlignment: alignSum / Double(inliers.count),
            coveredSectors: sectors.filter { $0 }.count,
            medianResidualPx: residuals[residuals.count / 2],
            conditioningRatio: lamMin / lamMax
        )
    }

    private static func measureConcentricHubScore(
        frame: GrayscaleFrame, ellipse: EllipseHypothesis, minHubGrad: Double = 14.0
    ) -> Double {
        let a = ellipse.majorRadius, b = ellipse.minorRadius
        guard b >= 20.0 else { return 0.0 }
        let cosPhi = cos(ellipse.angleRadians), sinPhi = sin(ellipse.angleRadians)
        var best = 0.0
        for frac in [0.14, 0.19] {
            let ha = a * frac, hb = b * frac
            guard hb >= 3.0 else { continue }
            var hits = 0
            let samples = 24
            for i in 0..<samples {
                let t = 2.0 * .pi * Double(i) / Double(samples)
                let ct = cos(t), st = sin(t)
                let lx = ha * ct, ly = hb * st
                let px = ellipse.center.x + lx * cosPhi - ly * sinPhi
                let py = ellipse.center.y + lx * sinPhi + ly * cosPhi
                let nlx = hb * ct, nly = ha * st
                let nLen = max(hypot(nlx, nly), 1e-9)
                let nx = (nlx / nLen) * cosPhi - (nly / nLen) * sinPhi
                let ny = (nlx / nLen) * sinPhi + (nly / nLen) * cosPhi
                guard let left = sampleBilinear(frame, x: px - 1.0, y: py),
                      let right = sampleBilinear(frame, x: px + 1.0, y: py),
                      let up = sampleBilinear(frame, x: px, y: py - 1.0),
                      let down = sampleBilinear(frame, x: px, y: py + 1.0) else { continue }
                let gx = right - left, gy = down - up
                let magSq = gx * gx + gy * gy
                if magSq >= minHubGrad * minHubGrad && abs(gx * nx + gy * ny) / magSq.squareRoot() >= 0.72 {
                    hits += 1
                }
            }
            best = max(best, Double(hits) / Double(samples))
        }
        return best
    }

    // MARK: - Coarse-grid elliptical gradient voting + radial rim raycaster

    private static func gradientVoteEllipseCandidates(
        frame: GrayscaleFrame,
        roi: PlateRoi,
        roiGrad: RoiGradients,
        mode: PlateDetectionMode,
        tap: TrackingPoint?,
        config: PlateDetectorConfig
    ) -> [Candidate] {
        guard roi.width >= 32, roi.height >= 32 else { return [] }
        let frameMin = Double(min(frame.width, frame.height))
        let minDiam = max(18.0, frameMin * config.minimumDiameterFraction)
        let maxDiam = frameMin * config.maximumDiameterFraction
        let minR = max(Int((minDiam * 0.5).rounded()), 9)
        let maxR = min(Int((maxDiam * 0.5).rounded()), min(frame.width, frame.height) / 2 - 2)
        guard maxR > minR else { return [] }

        let cell = 4
        let gridW = (roi.width + cell - 1) / cell
        let gridH = (roi.height + cell - 1) / cell
        guard gridW >= 4, gridH >= 4 else { return [] }
        var votes = [Int](repeating: 0, count: gridW * gridH)

        let voteMinMag = max(Int32(Double(roiGrad.edgeThreshold) * 0.65), 14)
        let rStep = max((maxR - minR) / 24, 4)

        for ly in stride(from: 2, to: roi.height - 2, by: 2) {
            let row = ly * roi.width
            for lx in stride(from: 2, to: roi.width - 2, by: 2) {
                let idx = row + lx
                let mag = roiGrad.magnitude[idx]
                guard mag >= voteMinMag else { continue }
                let invMag = 1.0 / Double(mag)
                let ux = Double(roiGrad.gradientX[idx]) * invMag
                let uy = Double(roiGrad.gradientY[idx]) * invMag
                let w = min(max(Int(mag) / 16, 1), 8)
                var r = minR
                while r <= maxR {
                    let dr = Double(r)
                    let px1 = Double(lx) + ux * dr
                    let py1 = Double(ly) + uy * dr
                    let gx1 = Int(px1) / cell
                    let gy1 = Int(py1) / cell
                    if gx1 >= 0 && gx1 < gridW && gy1 >= 0 && gy1 < gridH {
                        if let tap {
                            if hypot(px1 + Double(roi.left) - tap.x, py1 + Double(roi.top) - tap.y) <= dr * 1.12 {
                                votes[gy1 * gridW + gx1] += w
                            }
                        } else {
                            votes[gy1 * gridW + gx1] += w
                        }
                    }
                    let px2 = Double(lx) - ux * dr
                    let py2 = Double(ly) - uy * dr
                    let gx2 = Int(px2) / cell
                    let gy2 = Int(py2) / cell
                    if gx2 >= 0 && gx2 < gridW && gy2 >= 0 && gy2 < gridH {
                        if let tap {
                            if hypot(px2 + Double(roi.left) - tap.x, py2 + Double(roi.top) - tap.y) <= dr * 1.12 {
                                votes[gy2 * gridW + gx2] += w
                            }
                        } else {
                            votes[gy2 * gridW + gx2] += w
                        }
                    }
                    r += rStep
                }
            }
        }

        // 3×3 box smooth merges oblique-ellipse evolute votes into one peak.
        var smooth = [Int](repeating: 0, count: gridW * gridH)
        for gy in 0..<gridH {
            let y0 = max(gy - 1, 0), y1 = min(gy + 1, gridH - 1)
            for gx in 0..<gridW {
                let x0 = max(gx - 1, 0), x1 = min(gx + 1, gridW - 1)
                var sum = 0
                for sy in y0...y1 {
                    let sRow = sy * gridW
                    for sx in x0...x1 {
                        sum += votes[sRow + sx]
                    }
                }
                smooth[gy * gridW + gx] = sum
            }
        }

        let maxPeaks = mode == .auto ? 8 : 6
        let minPeakSep = max(12.0, Double(minR) * 0.55)
        let sortedIndices = smooth.indices.filter { smooth[$0] > 0 }
            .sorted { smooth[$0] > smooth[$1] }
            .prefix(400)

        var centers: [TrackingPoint] = []
        centers.reserveCapacity(maxPeaks + 1)
        for idx in sortedIndices {
            if centers.count >= maxPeaks { break }
            let gx = idx % gridW
            let gy = idx / gridW
            let cx = Double(roi.left + min(gx * cell + cell / 2, roi.width - 1))
            let cy = Double(roi.top + min(gy * cell + cell / 2, roi.height - 1))
            if !centers.contains(where: { hypot($0.x - cx, $0.y - cy) < minPeakSep }) {
                centers.append(TrackingPoint(x: cx, y: cy))
            }
        }
        if mode == .assisted, let tap {
            if !centers.contains(where: { hypot($0.x - tap.x, $0.y - tap.y) < 8.0 }) {
                centers.append(tap)
            }
        }
        guard !centers.isEmpty else { return [] }

        let rimMinGrad = min(max(roiGrad.rimMinGrad, Double(roiGrad.edgeThreshold) * 0.10), 16.0)
        var out: [Candidate] = []
        for center in centers {
            out.append(contentsOf: radialRimCandidates(
                frame: frame, center: center, minR: minR, maxR: maxR,
                minDiam: minDiam, maxDiam: maxDiam, minGrad: rimMinGrad,
                mode: mode, tap: tap, config: config
            ))
        }
        return out
    }

    private static func radialRimCandidates(
        frame: GrayscaleFrame,
        center: TrackingPoint,
        minR: Int,
        maxR: Int,
        minDiam: Double,
        maxDiam: Double,
        minGrad: Double,
        mode: PlateDetectionMode,
        tap: TrackingPoint?,
        config: PlateDetectorConfig
    ) -> [Candidate] {
        let samples = 48
        let binStep = 2
        let binCount = max((maxR - minR) / binStep + 1, 1)
        var radHist = [Double](repeating: 0, count: binCount)

        var cosT = [Double](repeating: 0, count: samples)
        var sinT = [Double](repeating: 0, count: samples)
        for i in 0..<samples {
            let t = 2.0 * .pi * Double(i) / Double(samples)
            cosT[i] = cos(t)
            sinT[i] = sin(t)
        }

        // Accumulate aligned radial edge energy into 1D radius histogram.
        for i in 0..<samples {
            let rx = cosT[i], ry = sinT[i]
            for b in 0..<binCount {
                let r = Double(minR + b * binStep)
                let sx = center.x + rx * r
                let sy = center.y + ry * r
                guard let left = sampleBilinear(frame, x: sx - 1.0, y: sy),
                      let right = sampleBilinear(frame, x: sx + 1.0, y: sy),
                      let up = sampleBilinear(frame, x: sx, y: sy - 1.0),
                      let down = sampleBilinear(frame, x: sx, y: sy + 1.0) else { continue }
                let gx = right - left, gy = down - up
                let magSq = gx * gx + gy * gy
                guard magSq >= minGrad * minGrad else { continue }
                let mag = magSq.squareRoot()
                let align = abs(gx * rx + gy * ry) / mag
                if align >= 0.62 {
                    radHist[b] += align * min(mag, 80.0)
                }
            }
        }

        // Smooth across ±2 bins (±4 px) so oblique ellipses merge into clear peaks.
        var smoothHist = [Double](repeating: 0, count: binCount)
        for b in 0..<binCount {
            let lo = max(b - 2, 0), hi = min(b + 2, binCount - 1)
            var sum = 0.0
            for k in lo...hi { sum += radHist[k] }
            smoothHist[b] = sum
        }
        guard let maxEnergy = smoothHist.max(), maxEnergy > 0 else { return [] }

        // Select up to 2 dominant radial peaks (including outermost strong rim peak).
        var localPeaks: [(radius: Double, energy: Double)] = []
        for b in 0..<binCount {
            let e = smoothHist[b]
            guard e >= maxEnergy * 0.35 else { continue }
            let leftOk = b == 0 || e >= smoothHist[b - 1]
            let rightOk = b == binCount - 1 || e >= smoothHist[b + 1]
            if leftOk && rightOk {
                localPeaks.append((radius: Double(minR + b * binStep), energy: e))
            }
        }
        guard !localPeaks.isEmpty else { return [] }
        localPeaks.sort { $0.energy > $1.energy }
        var selectedRadii: [Double] = []
        for pk in localPeaks {
            if selectedRadii.count >= 2 { break }
            if !selectedRadii.contains(where: { abs($0 - pk.radius) < max(10.0, max($0, pk.radius) * 0.18) }) {
                selectedRadii.append(pk.radius)
            }
        }
        // Always include the outermost strong peak when distinct (prefers outer bumper rim).
        if let outer = localPeaks.max(by: { $0.radius < $1.radius }),
           !selectedRadii.contains(where: { abs($0 - outer.radius) < max(10.0, max($0, outer.radius) * 0.18) }),
           outer.energy >= maxEnergy * 0.45 {
            if selectedRadii.count >= 2 {
                selectedRadii[1] = outer.radius
            } else {
                selectedRadii.append(outer.radius)
            }
        }

        let frameMin = Double(min(frame.width, frame.height))
        let minSupport = mode == .auto ? 0.48 : 0.42
        let minSectors = mode == .auto ? 7 : 5
        let minAlignment = mode == .auto ? 0.72 : 0.70

        struct RayHit {
            let rayIndex: Int
            let sector: Int
            let point: TrackingPoint
            let signedGrad: Double
            let alignment: Double
        }

        var candidates: [Candidate] = []
        for r0 in selectedRadii {
            let rLo = max(Double(minR), r0 * 0.68)
            let rHi = min(Double(maxR), r0 * 1.32)
            guard rHi > rLo else { continue }
            var hits: [RayHit] = []
            hits.reserveCapacity(samples)
            var posSum = 0.0, negSum = 0.0

            for i in 0..<samples {
                let rx = cosT[i], ry = sinT[i]
                var bestScore = 0.0, bestR = -1.0, bestSigned = 0.0, bestAlign = 0.0
                var r = rLo
                while r <= rHi {
                    let sx = center.x + rx * r
                    let sy = center.y + ry * r
                    if let left = sampleBilinear(frame, x: sx - 1.0, y: sy),
                       let right = sampleBilinear(frame, x: sx + 1.0, y: sy),
                       let up = sampleBilinear(frame, x: sx, y: sy - 1.0),
                       let down = sampleBilinear(frame, x: sx, y: sy + 1.0) {
                        let gx = right - left, gy = down - up
                        let magSq = gx * gx + gy * gy
                        if magSq >= minGrad * minGrad {
                            let mag = magSq.squareRoot()
                            let g = gx * rx + gy * ry
                            let align = abs(g) / mag
                            if align >= 0.62 {
                                let normDist = (r - r0) / max(r0 * 0.32, 1.0)
                                let score = abs(g) * align * (1.0 - 0.12 * normDist * normDist)
                                if score > bestScore {
                                    bestScore = score
                                    bestR = r
                                    bestSigned = g
                                    bestAlign = align
                                }
                            }
                        }
                    }
                    r += 1.5
                }
                if bestR > 0 {
                    hits.append(RayHit(
                        rayIndex: i, sector: (i * sectorCount) / samples,
                        point: TrackingPoint(x: center.x + rx * bestR, y: center.y + ry * bestR),
                        signedGrad: bestSigned, alignment: bestAlign
                    ))
                    if bestSigned > 0 { posSum += abs(bestSigned) } else { negSum += abs(bestSigned) }
                }
            }
            guard !hits.isEmpty else { continue }
            let wantPositive = posSum >= negSum
            let dominant = hits.filter { wantPositive ? $0.signedGrad > 0 : $0.signedGrad < 0 }

            // Retain opposite-polarity hits only when forming coherent contiguous arcs (>= 3 rays).
            var minMap = [RayHit?](repeating: nil, count: samples)
            var minCount = 0
            for hit in hits {
                let isMin = wantPositive ? hit.signedGrad < 0 : hit.signedGrad > 0
                if isMin && hit.alignment >= 0.72 {
                    minMap[hit.rayIndex] = hit
                    minCount += 1
                }
            }
            var coherentMin: [RayHit] = []
            if minCount >= 3 {
                var visited = [Bool](repeating: false, count: samples)
                for start in 0..<samples where minMap[start] != nil && !visited[start] {
                    var cluster: [RayHit] = []
                    var queue: [Int] = [start]
                    visited[start] = true
                    var head = 0
                    while head < queue.count {
                        let idx = queue[head]; head += 1
                        if let h = minMap[idx] { cluster.append(h) }
                        for step in [-2, -1, 1, 2] {
                            let nb = (idx + step + samples) % samples
                            if minMap[nb] != nil && !visited[nb] {
                                visited[nb] = true
                                queue.append(nb)
                            }
                        }
                    }
                    if cluster.count >= 3 { coherentMin.append(contentsOf: cluster) }
                }
            }

            let filtered = coherentMin.isEmpty ? dominant : dominant + coherentMin
            guard filtered.count >= 14 else { continue }
            var sectorMask = 0
            for h in filtered { sectorMask |= 1 << h.sector }
            guard sectorMask.nonzeroBitCount >= 6 else { continue }

            let fitPts = filtered.map(\.point)
            let initial: EllipseHypothesis
            if let fitted = DirectEllipseFitter.fitTrimmed(points: fitPts),
               fitted.majorRadius * 2.0 >= minDiam,
               fitted.majorRadius * 2.0 <= maxDiam,
               fitted.perspectiveRatio >= config.minimumPerspectiveRatioForDetection,
               fitted.isWithinFrame(width: frame.width, height: frame.height, edgeTolerancePx: 3.0) {
                initial = fitted
            } else {
                initial = EllipseHypothesis(center: center, majorRadius: r0, minorRadius: r0, angleRadians: 0)
            }

            guard let verified = verifyAndRefineEllipseEdges(
                frame: frame, initial: initial, minDiam: minDiam, maxDiam: maxDiam,
                roiGradThreshold: minGrad, config: config, coarseInit: true
            ) else { continue }

            guard verified.edgeSupport >= minSupport,
                  verified.coveredSectors >= minSectors,
                  verified.edgeAlignment >= minAlignment,
                  verified.conditioningRatio >= 0.12 else { continue }

            let major = verified.ellipse.majorRadius * 2.0
            let minor = verified.ellipse.minorRadius * 2.0
            let ratio = verified.ellipse.perspectiveRatio
            guard major >= minDiam, major <= maxDiam,
                  ratio >= config.minimumPerspectiveRatioForDetection else { continue }

            let tapDist = tap.map { verified.ellipse.normalizedDistance(x: $0.x, y: $0.y) } ?? .infinity
            if tap != nil && tapDist > config.maximumTapEllipseDistance { continue }

            let supportScore = min(max(verified.edgeSupport / 0.85, 0), 1)
            let sectorScore = min(max(Double(verified.coveredSectors) / 10.0, 0), 1)
            let alignScore = min(max((verified.edgeAlignment - 0.55) / 0.40, 0), 1)
            let residualScore = min(max(1.0 - verified.medianResidualPx / max(2.2, verified.ellipse.minorRadius * 0.055), 0), 1)
            let sizeScore = diameterSizeScore(diameterPx: major, frameMin: frameMin, config: config)
            let hubBonus = 0.06 * measureConcentricHubScore(frame: frame, ellipse: verified.ellipse, minHubGrad: max(7.0, minGrad * 1.15))
            let confidence = min(max(
                0.34 * supportScore + 0.24 * sectorScore + 0.20 * alignScore + 0.14 * residualScore + 0.08 * sizeScore + hubBonus,
                0
            ), 1)

            candidates.append(Candidate(
                center: verified.ellipse.center, diameterPx: major, confidence: confidence,
                perspectiveRatio: ratio, majorAxisPx: major, minorAxisPx: minor,
                angleRadians: verified.ellipse.angleRadians, tapDistance: tapDist,
                source: .arcEllipse, edgeSupport: verified.edgeSupport,
                edgeAlignment: verified.edgeAlignment, coveredSectors: verified.coveredSectors
            ))
        }
        return candidates
    }

    private static func candidateMotion(
        _ candidate: Candidate,
        frameWidth: Int,
        frameHeight: Int,
        motionActivity: [UInt8]
    ) -> Double {
        let a = candidate.majorAxisPx * 0.5
        let b = candidate.minorAxisPx * 0.5
        let cosPhi = cos(candidate.angleRadians)
        let sinPhi = sin(candidate.angleRadians)
        var sum = 0.0
        var count = 0
        for ring in [0.5, 0.9] {
            for i in 0..<8 {
                let t = 2.0 * .pi * Double(i) / 8.0
                let lx = a * ring * cos(t)
                let ly = b * ring * sin(t)
                let px = Int((candidate.center.x + lx * cosPhi - ly * sinPhi).rounded())
                let py = Int((candidate.center.y + lx * sinPhi + ly * cosPhi).rounded())
                guard px >= 0 && px < frameWidth && py >= 0 && py < frameHeight else { continue }
                sum += Double(motionActivity[py * frameWidth + px])
                count += 1
            }
        }
        return count > 0 ? sum / Double(count) : 0.0
    }

    // MARK: - GRADIENT_CIRCLE fallback (assisted only)

    private static func assistedCircleCandidates(
        frame: GrayscaleFrame, roi: PlateRoi, roiGrad: RoiGradients, tap: TrackingPoint, config: PlateDetectorConfig
    ) -> [Candidate] {
        let frameMin = Double(min(frame.width, frame.height))
        let minDiam = max(18.0, frameMin * config.minimumDiameterFraction)
        let maxDiam = frameMin * config.maximumDiameterFraction
        let minR = max(Int((minDiam * 0.5).rounded()), 9)
        let maxR = min(Int((maxDiam * 0.5).rounded()), min(roi.width, roi.height) / 2 - 2)
        guard maxR > minR else { return [] }
        let rStep = max((maxR - minR) / 42, 3)
        var votes = [Int](repeating: 0, count: roi.width * roi.height)

        func vote(ex: Int, ey: Int, ux: Double, uy: Double, r: Int) {
            let cx = Int((Double(ex) + ux * Double(r)).rounded())
            let cy = Int((Double(ey) + uy * Double(r)).rounded())
            guard cx >= 1 && cx < roi.width - 1 && cy >= 1 && cy < roi.height - 1 else { return }
            let gx = Double(cx + roi.left), gy = Double(cy + roi.top)
            if hypot(gx - tap.x, gy - tap.y) <= Double(r) * gradientCircleMaxTapDistance {
                votes[cy * roi.width + cx] += 1
            }
        }

        for ly in stride(from: 2, to: roi.height - 2, by: 2) {
            for lx in stride(from: 2, to: roi.width - 2, by: 2) {
                let idx = ly * roi.width + lx
                let mag = roiGrad.magnitude[idx]
                guard mag >= roiGrad.edgeThreshold else { continue }
                let ux = Double(roiGrad.gradientX[idx]) / Double(mag)
                let uy = Double(roiGrad.gradientY[idx]) / Double(mag)
                var r = minR
                while r <= maxR {
                    vote(ex: lx, ey: ly, ux: ux, uy: uy, r: r)
                    vote(ex: lx, ey: ly, ux: -ux, uy: -uy, r: r)
                    r += rStep
                }
            }
        }

        let topIndices = votes.indices.filter { votes[$0] > 0 }
            .sorted { votes[$0] > votes[$1] }
            .prefix(1200)
        var peaks: [Int] = []
        for idx in topIndices {
            if peaks.count >= 40 { break }
            let x = idx % roi.width, y = idx / roi.width
            if !peaks.contains(where: { hypot(Double($0 % roi.width - x), Double($0 / roi.width - y)) < 8.0 }) {
                peaks.append(idx)
            }
        }

        var out: [Candidate] = []
        for peak in peaks {
            let cx = peak % roi.width, cy = peak / roi.width
            let globalCenter = TrackingPoint(x: Double(cx + roi.left), y: Double(cy + roi.top))
            let tapDistSq = pow(globalCenter.x - tap.x, 2) + pow(globalCenter.y - tap.y, 2)
            var bestR = 0, bestSupport = 0.0, bestAlign = 0.0, bestSectors = 0
            var r = minR
            while r <= maxR {
                let maxTapDist = Double(r) * gradientCircleMaxTapDistance
                if globalCenter.x - Double(r) >= -2 && globalCenter.x + Double(r) <= Double(frame.width - 1) + 2
                    && globalCenter.y - Double(r) >= -2 && globalCenter.y + Double(r) <= Double(frame.height - 1) + 2
                    && tapDistSq <= maxTapDist * maxTapDist {
                    var supported = 0, posHits = 0, negHits = 0, alignSum = 0.0
                    var posMask = 0, negMask = 0
                    for sIdx in 0..<96 {
                        let rx = cos96[sIdx], ry = sin96[sIdx]
                        var bestMag: Int32 = 0, bestIdx = -1
                        for off in -2...2 {
                            let x = Int((Double(cx) + rx * Double(r + off)).rounded())
                            let y = Int((Double(cy) + ry * Double(r + off)).rounded())
                            guard x >= 1 && x < roi.width - 1 && y >= 1 && y < roi.height - 1 else { continue }
                            let idx = y * roi.width + x
                            if roiGrad.magnitude[idx] > bestMag {
                                bestMag = roiGrad.magnitude[idx]
                                bestIdx = idx
                            }
                        }
                        if bestMag >= roiGrad.edgeThreshold && bestIdx >= 0 {
                            let invMag = 1.0 / Double(max(roiGrad.magnitude[bestIdx], 1))
                            let dot = (Double(roiGrad.gradientX[bestIdx]) * rx + Double(roiGrad.gradientY[bestIdx]) * ry) * invMag
                            let align = abs(dot)
                            if align >= 0.55 {
                                supported += 1
                                alignSum += align
                                let bit = 1 << ((sIdx * 12) / 96)
                                if dot >= 0 { posHits += 1; posMask |= bit } else { negHits += 1; negMask |= bit }
                            }
                        }
                    }
                    let dom = max(posHits, negHits)
                    let polCons = supported == 0 ? 0.0 : Double(dom) / Double(supported)
                    let cov = (posHits >= negHits ? posMask : negMask).nonzeroBitCount
                    let sup = Double(dom) / 96.0
                    let aln = supported == 0 ? 0.0 : alignSum / Double(supported)
                    if polCons >= 0.65 && cov >= 6 && (sup * 0.72 + aln * 0.28) > (bestSupport * 0.72 + bestAlign * 0.28) {
                        bestR = r; bestSupport = sup; bestAlign = aln; bestSectors = cov
                    }
                }
                r += 2
            }
            guard bestR > 0 else { continue }
            let tapDist = hypot(globalCenter.x - tap.x, globalCenter.y - tap.y) / Double(bestR)
            guard tapDist <= gradientCircleMaxTapDistance else { continue }
            let voteScore = min(max(Double(votes[peak]) / 20.0, 0), 1)
            let conf = min(max(bestSupport * 0.62 + bestAlign * 0.23 + voteScore * 0.15, 0), 1)
            guard bestSupport >= 0.42, bestAlign >= 0.58, bestSectors >= 6, conf >= config.minimumAssistedConfidence else { continue }
            let diam = Double(bestR) * 2.0
            let circleHyp = EllipseHypothesis(center: globalCenter, majorRadius: Double(bestR), minorRadius: Double(bestR), angleRadians: 0)
            let upgradeGrad = min(max(roiGrad.rimMinGrad, Double(roiGrad.edgeThreshold) * 0.10), 16.0)
            if let verified = verifyAndRefineEllipseEdges(
                frame: frame, initial: circleHyp, minDiam: minDiam, maxDiam: maxDiam,
                roiGradThreshold: upgradeGrad, config: config, coarseInit: true
            ),
               verified.edgeSupport >= 0.42,
               verified.coveredSectors >= 5,
               verified.edgeAlignment >= 0.70,
               verified.conditioningRatio >= 0.12,
               verified.ellipse.perspectiveRatio >= config.minimumPerspectiveRatioForDetection {
                let major = verified.ellipse.majorRadius * 2.0
                let minor = verified.ellipse.minorRadius * 2.0
                let vTapDist = verified.ellipse.normalizedDistance(x: tap.x, y: tap.y)
                if vTapDist <= config.maximumTapEllipseDistance {
                    let supportScore = min(max(verified.edgeSupport / 0.85, 0), 1)
                    let sectorScore = min(max(Double(verified.coveredSectors) / 10.0, 0), 1)
                    let alignScore = min(max((verified.edgeAlignment - 0.55) / 0.40, 0), 1)
                    let residualScore = min(max(1.0 - verified.medianResidualPx / max(2.2, verified.ellipse.minorRadius * 0.055), 0), 1)
                    let sizeScore = diameterSizeScore(diameterPx: major, frameMin: frameMin, config: config)
                    let hubBonus = 0.06 * measureConcentricHubScore(frame: frame, ellipse: verified.ellipse, minHubGrad: max(7.0, upgradeGrad * 1.15))
                    let eConf = min(max(
                        0.34 * supportScore + 0.24 * sectorScore + 0.20 * alignScore + 0.14 * residualScore + 0.08 * sizeScore + hubBonus,
                        0
                    ), 1)
                    out.append(Candidate(
                        center: verified.ellipse.center, diameterPx: major, confidence: eConf,
                        perspectiveRatio: verified.ellipse.perspectiveRatio, majorAxisPx: major, minorAxisPx: minor,
                        angleRadians: verified.ellipse.angleRadians, tapDistance: vTapDist,
                        source: .arcEllipse, edgeSupport: verified.edgeSupport,
                        edgeAlignment: verified.edgeAlignment, coveredSectors: verified.coveredSectors
                    ))
                    continue
                }
            }
            out.append(Candidate(
                center: globalCenter, diameterPx: diam, confidence: conf,
                perspectiveRatio: 0.0, majorAxisPx: diam, minorAxisPx: diam,
                angleRadians: 0.0, tapDistance: tapDist, source: .gradientCircle,
                edgeSupport: bestSupport, edgeAlignment: bestAlign, coveredSectors: bestSectors
            ))
        }
        return out
    }

    // MARK: - Selection & helpers

    private static func collapseEquivalentCandidates(_ candidates: [Candidate], config: PlateDetectorConfig) -> [Candidate] {
        var groups: [[Candidate]] = []
        for candidate in candidates.sorted(by: { $0.confidence > $1.confidence }) {
            if let idx = groups.firstIndex(where: { group in group.contains { sameLoadedStack($0, candidate, config: config) } }) {
                groups[idx].append(candidate)
            } else {
                groups.append([candidate])
            }
        }
        return groups.map { group in
            let coherent = group.filter { $0.confidence >= config.minimumAssistedConfidence }
            let pool = coherent.isEmpty ? group : coherent
            let strongest = pool.max { a, b in
                let aE = a.source != .gradientCircle ? 1 : 0
                let bE = b.source != .gradientCircle ? 1 : 0
                if aE != bE { return aE < bE }
                if a.confidence != b.confidence { return a.confidence < b.confidence }
                return a.edgeSupport < b.edgeSupport
            }!
            let competitiveLarger = pool.filter { c in
                let stackedOuter = c.diameterPx >= strongest.diameterPx * 1.20
                    && c.confidence >= strongest.confidence - 0.12
                    && (strongest.edgeSupport <= 0.0 || c.edgeSupport >= strongest.edgeSupport - 0.16)
                let strongOuterRimOverLip = c.diameterPx >= strongest.diameterPx * 1.12
                    && c.confidence >= strongest.confidence - 0.05
                    && c.edgeSupport >= 0.75
                    && c.coveredSectors >= 10
                return stackedOuter || strongOuterRimOverLip
            }
            return competitiveLarger.max { a, b in
                if a.diameterPx != b.diameterPx { return a.diameterPx < b.diameterPx }
                return a.confidence < b.confidence
            } ?? strongest
        }
    }

    private static func sameLoadedStack(_ a: Candidate, _ b: Candidate, config: PlateDetectorConfig) -> Bool {
        let dist = hypot(a.center.x - b.center.x, a.center.y - b.center.y)
        let tol = max(config.minimumStackCenterOffsetPx, max(a.diameterPx, b.diameterPx) * config.maximumStackCenterOffsetFraction)
        return dist <= tol
    }

    private static func deduplicateHypotheses(_ hyps: [EllipseHypothesis]) -> [EllipseHypothesis] {
        var kept: [EllipseHypothesis] = []
        for h in hyps {
            let dup = kept.contains { e in
                let d = hypot(e.center.x - h.center.x, e.center.y - h.center.y)
                let tol = max(6.0, max(e.majorRadius, h.majorRadius) * 0.14)
                let majDiff = abs(e.majorRadius - h.majorRadius) / max(e.majorRadius, h.majorRadius)
                let minDiff = abs(e.minorRadius - h.minorRadius) / max(e.minorRadius, h.minorRadius)
                return d <= tol && majDiff <= 0.14 && minDiff <= 0.16
            }
            if !dup { kept.append(h) }
        }
        return kept
    }

    private static func quantileThresholds(frame: GrayscaleFrame, roi: PlateRoi) -> [Int] {
        var hist = [Int](repeating: 0, count: 256)
        let p = frame.luma
        let s = frame.stride
        for ly in 0..<roi.height {
            let row = (roi.top + ly) * s + roi.left
            for lx in 0..<roi.width {
                hist[Int(p[row + lx])] += 1
            }
        }
        let total = roi.width * roi.height
        guard total > 0 else { return [] }
        var seen = Set<Int>()
        var result: [Int] = []
        for q in [0.02, 0.05, 0.10, 0.20, 0.35, 0.50, 0.65, 0.80, 0.90, 0.95, 0.98] {
            let target = Int(Double(total) * q)
            var acc = 0
            var found = 0
            for v in 0..<256 {
                acc += hist[v]
                if acc >= target { found = v; break }
            }
            if found >= 4 && found <= 251 && !seen.contains(found) {
                seen.insert(found)
                result.append(found)
            }
        }
        return result
    }

    private static func diameterSizeScore(diameterPx: Double, frameMin: Double, config: PlateDetectorConfig) -> Double {
        let frac = diameterPx / max(frameMin, 1)
        if frac < 0.10 {
            return min(max((frac - config.minimumDiameterFraction) / 0.035, 0), 1)
        }
        if frac > 0.55 {
            return min(max((config.maximumDiameterFraction - frac) / 0.13, 0), 1)
        }
        return 1.0
    }

    private static func ellipsePerimeter(a: Double, b: Double) -> Double {
        let denom = max((a + b) * (a + b), 1e-9)
        let h = ((a - b) * (a - b)) / denom
        return .pi * (a + b) * (1.0 + (3.0 * h) / (10.0 + max(4.0 - 3.0 * h, 0).squareRoot()))
    }

    private static func medianNormalizedError(points: [TrackingPoint], hyp: EllipseHypothesis) -> Double {
        guard !points.isEmpty else { return .infinity }
        var errs = points.map { abs(hyp.normalizedDistance(x: $0.x, y: $0.y) - 1.0) }
        errs.sort()
        return errs[errs.count / 2]
    }

    private static func uniformSample(_ points: [TrackingPoint], maxCount: Int) -> [TrackingPoint] {
        guard points.count > maxCount, maxCount > 0 else { return points }
        return (0..<maxCount).map { i in
            let idx = (i * (points.count - 1)) / max(maxCount - 1, 1)
            return points[idx]
        }
    }

    private static func wrapAngle(_ delta: Double) -> Double {
        var a = delta
        while a > .pi { a -= 2.0 * .pi }
        while a < -.pi { a += 2.0 * .pi }
        return a
    }

    private static func sampleBilinear(_ frame: GrayscaleFrame, x: Double, y: Double) -> Double? {
        guard x >= 0, y >= 0, x <= Double(frame.width) - 1.001, y <= Double(frame.height) - 1.001 else { return nil }
        let x0 = Int(x), y0 = Int(y)
        let fx = x - Double(x0), fy = y - Double(y0)
        let row0 = y0 * frame.stride + x0
        let row1 = row0 + frame.stride
        let v00 = Double(frame.luma[row0])
        let v10 = Double(frame.luma[row0 + 1])
        let v01 = Double(frame.luma[row1])
        let v11 = Double(frame.luma[row1 + 1])
        let top = v00 + (v10 - v00) * fx
        let bot = v01 + (v11 - v01) * fx
        return top + (bot - top) * fy
    }
}
