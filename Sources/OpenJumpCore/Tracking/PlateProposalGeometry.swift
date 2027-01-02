import Foundation

/// A fitted ellipse in presentation-frame pixel coordinates
/// (`majorAxisPx >= minorAxisPx`, `angleRadians` in `(-π/2, π/2]`).
public struct FittedPlateEllipse: Equatable, Sendable {
    public let center: ImagePoint
    public let majorAxisPx: Double
    public let minorAxisPx: Double
    public let angleRadians: Double

    public init(center: ImagePoint, majorAxisPx: Double, minorAxisPx: Double, angleRadians: Double) {
        self.center = center
        self.majorAxisPx = majorAxisPx
        self.minorAxisPx = minorAxisPx
        self.angleRadians = angleRadians
    }
}

/// One interactively editable ellipse geometry (freeze a snapshot before a drag
/// so crossing 1:1 does not jump).
public struct PlateEllipseGeometry: Equatable, Sendable {
    public let center: ImagePoint
    public let majorAxisPx: Double
    public let minorAxisPx: Double
    public let angleRadians: Double

    public init(center: ImagePoint, majorAxisPx: Double, minorAxisPx: Double, angleRadians: Double) {
        self.center = center
        self.majorAxisPx = majorAxisPx
        self.minorAxisPx = minorAxisPx
        self.angleRadians = angleRadians
    }
}

public enum PlateDragMode: Equatable, Sendable {
    case center
    case handle
    case minorHandle
}

/// Offset captured on pointer-down so a drag continues from the grabbed radius
/// or angle instead of snapping the outline to the finger.
public struct PlateHandleGrabOffsets: Equatable, Sendable {
    public let radiusOffsetPx: Double
    public let angleOffsetRadians: Double
    public let minorOffsetPx: Double

    public init(radiusOffsetPx: Double, angleOffsetRadians: Double, minorOffsetPx: Double) {
        self.radiusOffsetPx = radiusOffsetPx
        self.angleOffsetRadians = angleOffsetRadians
        self.minorOffsetPx = minorOffsetPx
    }
}

/// Pure geometry port of Android `PlateProposalGeometry.kt`. Frame coordinates
/// end at `dimension - 1`, including at maximum diameter; degenerate geometry
/// returns `nil` instead of throwing or clamping to a misleading result.
public enum PlateProposalGeometry {
    public static let minimumDiameterPx: Double = 8.0
    public static let minimumProposalDiameterPx: Double = 8.0
    public static let minimumProposalSeparationPx: Double = 4.0
    public static let minimumCrossAreaFraction: Double = 0.22
    public static let minimumEigenvalue: Double = 16.0
    public static let minimumPerspectiveRatio: Double = 0.45
    public static let angleSnapToleranceRadians: Double = 0.061
    public static let snappedRightAngleRadians: Double = Double.pi / 2.0

    /// Clamps a proposed circle inside the frame; returns `nil` when the frame
    /// cannot hold the 8 px minimum or any input is non-finite.
    public static func boundedProposalGeometry(
        center: ImagePoint,
        requestedDiameterPx: Double,
        width: Int,
        height: Int
    ) -> (center: ImagePoint, diameterPx: Double)? {
        let maximumDiameter = min(Double(width), Double(height)) - 1.0
        guard maximumDiameter >= minimumDiameterPx,
              requestedDiameterPx.isFinite, requestedDiameterPx > 0.0,
              center.x.isFinite, center.y.isFinite else { return nil }
        let diameter = min(max(requestedDiameterPx, minimumDiameterPx), maximumDiameter)
        let radius = diameter / 2.0
        return (
            ImagePoint(
                x: min(max(center.x, radius), Double(width) - 1.0 - radius),
                y: min(max(center.y, radius), Double(height) - 1.0 - radius)
            ),
            diameter
        )
    }

    /// Clamps a rotated plate ellipse inside `[0, width - 1] × [0, height - 1]`
    /// while preserving its perspective ratio when possible.
    public static func boundedEllipseGeometry(
        center: ImagePoint,
        requestedMajorAxisPx: Double,
        requestedMinorAxisPx: Double,
        angleRadians: Double,
        width: Int,
        height: Int
    ) -> (center: ImagePoint, majorAxisPx: Double, minorAxisPx: Double)? {
        let maxWidth = Double(width) - 1.0
        let maxHeight = Double(height) - 1.0
        guard min(maxWidth, maxHeight) >= minimumDiameterPx,
              center.x.isFinite, center.y.isFinite,
              requestedMajorAxisPx.isFinite, requestedMajorAxisPx > 0.0,
              requestedMinorAxisPx.isFinite, requestedMinorAxisPx > 0.0,
              angleRadians.isFinite else { return nil }

        let cosA = cos(angleRadians)
        let sinA = sin(angleRadians)
        let ratio = min(max(requestedMinorAxisPx / requestedMajorAxisPx, minimumPerspectiveRatio), 1.0)
        let unitWidth = max(hypot(cosA, ratio * sinA), 1e-6)
        let unitHeight = max(hypot(sinA, ratio * cosA), 1e-6)
        let maxMajor = min(maxWidth / unitWidth, maxHeight / unitHeight)
        guard maxMajor >= minimumDiameterPx else { return nil }

        let major = min(max(requestedMajorAxisPx, minimumDiameterPx), maxMajor)
        let minor = min(max(major * ratio, min(minimumDiameterPx, major)), major)
        let extentX = min(hypot((major / 2.0) * cosA, (minor / 2.0) * sinA), maxWidth / 2.0)
        let extentY = min(hypot((major / 2.0) * sinA, (minor / 2.0) * cosA), maxHeight / 2.0)
        let clampedCenter = ImagePoint(
            x: min(max(center.x, extentX), maxWidth - extentX),
            y: min(max(center.y, extentY), maxHeight - extentY)
        )
        return (clampedCenter, major, minor)
    }

    /// Wraps an ellipse axis orientation into `(-π/2, π/2]` (an ellipse is
    /// symmetric under +π).
    public static func normalizeEllipseAngleRadians(_ angleRadians: Double) -> Double {
        guard angleRadians.isFinite else { return 0.0 }
        var a = angleRadians.truncatingRemainder(dividingBy: .pi)
        if a <= -.pi / 2.0 { a += .pi }
        if a > .pi / 2.0 { a -= .pi }
        return abs(a) < 1e-9 ? 0.0 : a
    }

    /// Gently snaps an interactively rotated ellipse to horizontal (`0°`) or
    /// vertical (`±90°`) within `toleranceRadians` (~3.5° by default).
    public static func snapPlateAngleRadians(
        _ angleRadians: Double,
        toleranceRadians: Double = 0.061
    ) -> Double {
        let safeTolerance = toleranceRadians.isFinite ? max(0.0, toleranceRadians) : 0.061
        let norm = normalizeEllipseAngleRadians(angleRadians)
        if abs(norm) <= safeTolerance { return 0.0 }
        if abs(abs(norm) - .pi / 2.0) <= safeTolerance { return .pi / 2.0 }
        return norm
    }

    /// Normalizes two perpendicular diameter axes so the result always has
    /// `major >= minor` and an angle in `(-π/2, π/2]`. Input diameters below
    /// 8 px are lifted to 8 px.
    public static func normalizeEllipseAxes(
        axis1DiameterPx: Double,
        axis2DiameterPx: Double,
        axis1AngleRadians: Double
    ) -> (majorAxisPx: Double, minorAxisPx: Double, angleRadians: Double) {
        let safe1 = axis1DiameterPx.isFinite ? max(axis1DiameterPx, minimumDiameterPx) : minimumDiameterPx
        let safe2 = axis2DiameterPx.isFinite ? max(axis2DiameterPx, minimumDiameterPx) : minimumDiameterPx
        if safe1 >= safe2 {
            return (safe1, safe2, normalizeEllipseAngleRadians(axis1AngleRadians))
        }
        return (safe2, safe1, normalizeEllipseAngleRadians(axis1AngleRadians + .pi / 2.0))
    }

    /// Conjugate-diameter Apollonius fit from four boundary points ordered
    /// around their centroid. Returns `nil` for collinear/near-degenerate taps.
    public static func fitEllipseFromFourBoundaryPoints(
        _ points: [ImagePoint],
        frameWidth: Int,
        frameHeight: Int
    ) -> FittedPlateEllipse? {
        guard points.count >= 4, frameWidth >= 16, frameHeight >= 16,
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let n = Double(points.count)
        let cx = points.reduce(0.0) { $0 + $1.x } / n
        let cy = points.reduce(0.0) { $0 + $1.y } / n
        let ordered = points.sorted { atan2($0.y - cy, $0.x - cx) < atan2($1.y - cy, $1.x - cx) }
        let selected: [ImagePoint]
        if ordered.count == 4 {
            selected = ordered
        } else {
            // 5+ fallback: pick four angularly spread points around the
            // centroid instead of depending on input order.
            let count = ordered.count
            selected = [0, count / 4, count / 2, (3 * count) / 4].map { ordered[$0] }
        }
        let p0 = selected[0], p1 = selected[1], p2 = selected[2], p3 = selected[3]
        let ux = (p2.x - p0.x) * 0.5
        let uy = (p2.y - p0.y) * 0.5
        let vx = (p3.x - p1.x) * 0.5
        let vy = (p3.y - p1.y) * 0.5
        let uLen = hypot(ux, uy)
        let vLen = hypot(vx, vy)
        guard uLen >= minimumProposalSeparationPx, vLen >= minimumProposalSeparationPx else { return nil }
        let crossArea = abs(ux * vy - uy * vx)
        guard crossArea >= uLen * vLen * minimumCrossAreaFraction else { return nil }

        let center = ImagePoint(
            x: 0.25 * (p0.x + p1.x + p2.x + p3.x),
            y: 0.25 * (p0.y + p1.y + p2.y + p3.y)
        )
        let sXX = ux * ux + vx * vx
        let sYY = uy * uy + vy * vy
        let sXY = ux * uy + vx * vy
        let traceHalf = 0.5 * (sXX + sYY)
        let diffHalf = 0.5 * (sXX - sYY)
        let disc = hypot(diffHalf, sXY)
        let lam1 = max(traceHalf + disc, minimumEigenvalue)
        let lam2 = max(traceHalf - disc, minimumEigenvalue)
        let semiMajor = sqrt(lam1)
        let semiMinor = sqrt(min(lam1, lam2))
        let angle = disc <= 1e-6 ? 0.0 : 0.5 * atan2(2.0 * sXY, sXX - sYY)
        guard let clamped = boundedEllipseGeometry(
            center: center,
            requestedMajorAxisPx: semiMajor * 2.0,
            requestedMinorAxisPx: semiMinor * 2.0,
            angleRadians: angle,
            width: frameWidth,
            height: frameHeight
        ) else { return nil }
        return FittedPlateEllipse(
            center: clamped.center,
            majorAxisPx: clamped.majorAxisPx,
            minorAxisPx: clamped.minorAxisPx,
            angleRadians: normalizeEllipseAngleRadians(angle)
        )
    }

    /// Fits a bounded plate ellipse from 4+ tapped rim points.
    ///
    /// - Exactly 4 points: Apollonius conjugate-diameter closed form.
    /// - 5+ points: least-squares algebraic fit when at least 6 points are
    ///   available (DirectEllipseFitter); otherwise/apart from a valid fit,
    ///   falls back to the first four points' Apollonius fit.
    public static func fitPlateEllipseFromBoundaryPoints(
        _ points: [ImagePoint],
        frameWidth: Int,
        frameHeight: Int
    ) -> FittedPlateEllipse? {
        guard points.count >= 4, frameWidth >= 16, frameHeight >= 16 else { return nil }
        guard points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        if points.count >= 5 {
            let trackingPoints = points.map { TrackingPoint(x: $0.x, y: $0.y) }
            if let fit = DirectEllipseFitter.fitAlgebraic(points: trackingPoints),
               fit.majorRadius * 2.0 > 8.0, fit.minorRadius * 2.0 > 8.0,
               fit.center.x.isFinite, fit.center.y.isFinite, fit.angleRadians.isFinite,
               algebraicFitCoversPoints(fit, points: points) {
                if let clamped = boundedEllipseGeometry(
                    center: ImagePoint(x: fit.center.x, y: fit.center.y),
                    requestedMajorAxisPx: fit.majorRadius * 2.0,
                    requestedMinorAxisPx: fit.minorRadius * 2.0,
                    angleRadians: fit.angleRadians,
                    width: frameWidth,
                    height: frameHeight
                ) {
                    // Re-check coverage against the bounded geometry that will
                    // actually be presented: degenerate/near-collinear fits
                    // collapse to a full-frame ellipse whose residuals are huge.
                    let presented = EllipseHypothesis(
                        center: TrackingPoint(x: clamped.center.x, y: clamped.center.y),
                        majorRadius: clamped.majorAxisPx / 2.0,
                        minorRadius: clamped.minorAxisPx / 2.0,
                        angleRadians: fit.angleRadians
                    )
                    if algebraicFitCoversPoints(presented, points: points) {
                        return FittedPlateEllipse(
                            center: clamped.center,
                            majorAxisPx: clamped.majorAxisPx,
                            minorAxisPx: clamped.minorAxisPx,
                            angleRadians: normalizeEllipseAngleRadians(fit.angleRadians)
                        )
                    }
                }
            }
        }
        // 4 points, or a rejected/noisy algebraic fit: angularly spread
        // Apollonius fallback.
        return fitEllipseFromFourBoundaryPoints(
            points, frameWidth: frameWidth, frameHeight: frameHeight
        )
    }

    /// Rejects algebraic fits whose normalized point residuals are far from
    /// the unit ellipse (near-collinear/noisy outliers collapse onto a
    /// full-frame ellipse after ratio clamping). At least two thirds of points
    /// must lie in the `0.6...1.5` normalized-distance band.
    private static func algebraicFitCoversPoints(
        _ fit: EllipseHypothesis,
        points: [ImagePoint]
    ) -> Bool {
        let covered = points.filter { point in
            let d = fit.normalizedDistance(x: point.x, y: point.y)
            return d.isFinite && (0.6...1.5).contains(d)
        }.count
        return covered >= max(4, (points.count * 2 + 2) / 3)
    }

    // MARK: - Interactive drag math (ported from PlateCalibrationOverlay)

    public static func handlePoint(_ geometry: PlateEllipseGeometry) -> ImagePoint {
        let a = geometry.majorAxisPx / 2.0
        return ImagePoint(
            x: geometry.center.x + a * cos(geometry.angleRadians),
            y: geometry.center.y + a * sin(geometry.angleRadians)
        )
    }

    /// The minor-axis handle sits on the perpendicular axis endpoint.
    public static func minorHandlePoint(_ geometry: PlateEllipseGeometry) -> ImagePoint {
        let b = geometry.minorAxisPx / 2.0
        return ImagePoint(
            x: geometry.center.x + b * sin(geometry.angleRadians),
            y: geometry.center.y - b * cos(geometry.angleRadians)
        )
    }

    /// Hit-test order matches Android: minor handle, then major handle/center
    /// with center winning only when it is closer than the handle.
    public static func dragMode(
        start: ImagePoint,
        center: ImagePoint,
        handle: ImagePoint,
        minorHandle: ImagePoint?,
        hitRadiusPx: Double,
        outerRadiusPx: Double = 0.0
    ) -> PlateDragMode? {
        guard start.x.isFinite, start.y.isFinite, hitRadiusPx.isFinite, hitRadiusPx >= 0.0,
              outerRadiusPx.isFinite, outerRadiusPx >= 0.0 else { return nil }
        let handleDist = hypot(start.x - handle.x, start.y - handle.y)
        let centerDist = hypot(start.x - center.x, start.y - center.y)
        if let minorHandle {
            let minorDist = hypot(start.x - minorHandle.x, start.y - minorHandle.y)
            if minorDist <= hitRadiusPx, minorDist < handleDist, minorDist < centerDist {
                return .minorHandle
            }
        }
        if handleDist <= hitRadiusPx, handleDist < centerDist { return .handle }
        if centerDist <= max(hitRadiusPx, outerRadiusPx) { return .center }
        if handleDist <= hitRadiusPx { return .handle }
        return nil
    }

    public static func grabOffsets(
        geometry: PlateEllipseGeometry,
        grabPoint: ImagePoint
    ) -> PlateHandleGrabOffsets {
        let dx = grabPoint.x - geometry.center.x
        let dy = grabPoint.y - geometry.center.y
        let distance = hypot(dx, dy)
        let rawAngle = atan2(dy, dx)
        var deltaAngle = geometry.angleRadians - rawAngle
        while deltaAngle > .pi { deltaAngle -= 2.0 * .pi }
        while deltaAngle < -.pi { deltaAngle += 2.0 * .pi }
        let cosPhi = cos(geometry.angleRadians)
        let sinPhi = sin(geometry.angleRadians)
        let minorProjection = abs(-dx * sinPhi + dy * cosPhi)
        return PlateHandleGrabOffsets(
            radiusOffsetPx: geometry.majorAxisPx / 2.0 - distance,
            angleOffsetRadians: deltaAngle,
            minorOffsetPx: geometry.minorAxisPx / 2.0 - minorProjection
        )
    }

    /// Dragging the primary handle changes major length and rotates the
    /// ellipse around its center; the perpendicular diameter stays fixed.
    public static func draggedMajorHandle(
        start: PlateEllipseGeometry,
        dragPoint: ImagePoint,
        offsets: PlateHandleGrabOffsets,
        snapToleranceRadians: Double = 0.061
    ) -> PlateEllipseGeometry {
        let vx = dragPoint.x - start.center.x
        let vy = dragPoint.y - start.center.y
        let rawAngle = atan2(vy, vx) + offsets.angleOffsetRadians
        let snappedAngle = snapPlateAngleRadians(rawAngle, toleranceRadians: snapToleranceRadians)
        let fixedPerp = max(start.minorAxisPx, minimumDiameterPx)
        let minAxis = max(minimumDiameterPx, fixedPerp * minimumPerspectiveRatio)
        let maxAxis = fixedPerp / minimumPerspectiveRatio
        let axis1 = min(max(2.0 * (hypot(vx, vy) + offsets.radiusOffsetPx), minAxis), maxAxis)
        let normalized = normalizeEllipseAxes(
            axis1DiameterPx: axis1,
            axis2DiameterPx: fixedPerp,
            axis1AngleRadians: snappedAngle
        )
        return PlateEllipseGeometry(
            center: start.center,
            majorAxisPx: normalized.majorAxisPx,
            minorAxisPx: normalized.minorAxisPx,
            angleRadians: normalized.angleRadians
        )
    }

    /// Dragging the secondary handle changes only the perpendicular diameter.
    public static func draggedMinorHandle(
        start: PlateEllipseGeometry,
        dragPoint: ImagePoint,
        offsets: PlateHandleGrabOffsets
    ) -> PlateEllipseGeometry {
        let dx = dragPoint.x - start.center.x
        let dy = dragPoint.y - start.center.y
        let cosPhi = cos(start.angleRadians)
        let sinPhi = sin(start.angleRadians)
        let projection = abs(-dx * sinPhi + dy * cosPhi)
        let fixedMajor = max(start.majorAxisPx, minimumDiameterPx)
        let minAxis = max(minimumDiameterPx, fixedMajor * minimumPerspectiveRatio)
        let maxAxis = fixedMajor / minimumPerspectiveRatio
        let axis2 = min(max(2.0 * (projection + offsets.minorOffsetPx), minAxis), maxAxis)
        let normalized = normalizeEllipseAxes(
            axis1DiameterPx: fixedMajor,
            axis2DiameterPx: axis2,
            axis1AngleRadians: start.angleRadians
        )
        return PlateEllipseGeometry(
            center: start.center,
            majorAxisPx: normalized.majorAxisPx,
            minorAxisPx: normalized.minorAxisPx,
            angleRadians: normalized.angleRadians
        )
    }

    public static func draggedCenter(
        start: PlateEllipseGeometry,
        delta: ImagePoint
    ) -> PlateEllipseGeometry {
        PlateEllipseGeometry(
            center: ImagePoint(x: start.center.x + delta.x, y: start.center.y + delta.y),
            majorAxisPx: start.majorAxisPx,
            minorAxisPx: start.minorAxisPx,
            angleRadians: start.angleRadians
        )
    }
}

/// Review/provenance policy for a plate proposal, independent of SwiftUI.
public enum PlateProposalProvenance: String, Equatable, Codable, Sendable, CaseIterable {
    case autoDetected = "AUTO_DETECTED"
    case assisted = "ASSISTED"
    case manualCircle = "MANUAL_CIRCLE"
    case manualTap = "MANUAL_TAP"
    case fourPoint = "FOUR_POINT"
    case adjusted = "ADJUSTED"
    case freePoint = "FREE_POINT"
}

public struct PlateProposalReview: Equatable, Sendable {
    /// Center and full ellipse extents lie inside the frame (1 px tolerance).
    public let withinPresentationBounds: Bool
    /// Perspective is strong enough that the detector would not auto-accept.
    public let isOblique: Bool
    public let obliqueConfirmed: Bool
    public let autoCalibrationAccepted: Bool
    public let adjusted: Bool
    /// Untouched detector contour/arc proposal whose perspective fell below
    /// the automatic-calibration threshold. Only these may be confirmed with
    /// the explicit oblique override; manual circles/taps and gradient-circle
    /// fallbacks must be adjusted or explicitly accepted as adjusted.
    public let obliqueOverrideEligible: Bool
    public let provenance: PlateProposalProvenance

    public var requiresAdjustment: Bool { !autoCalibrationAccepted }
    public var obliqueWarning: Bool { isOblique && !obliqueConfirmed && !autoCalibrationAccepted }
    /// Any proposal outside the frame is rejected until adjusted back inside.
    public var canConfirm: Bool {
        guard withinPresentationBounds else { return false }
        if autoCalibrationAccepted || adjusted { return true }
        return obliqueOverrideEligible && obliqueConfirmed
    }

    public init(
        withinPresentationBounds: Bool,
        isOblique: Bool,
        obliqueConfirmed: Bool,
        autoCalibrationAccepted: Bool,
        adjusted: Bool,
        obliqueOverrideEligible: Bool = false,
        provenance: PlateProposalProvenance
    ) {
        self.withinPresentationBounds = withinPresentationBounds
        self.isOblique = isOblique
        self.obliqueConfirmed = obliqueConfirmed
        self.autoCalibrationAccepted = autoCalibrationAccepted
        self.adjusted = adjusted
        self.obliqueOverrideEligible = obliqueOverrideEligible
        self.provenance = provenance
    }
}

public enum PlateProposalPolicy {
    /// Evaluates a detection/proposal against the frame and review overrides.
    /// `adjusted` means the user changed the geometry after detection; it may
    /// bypass the oblique warning but never the frame-bounds check.
    public static func review(
        detection: PlateDetection,
        frameWidth: Int,
        frameHeight: Int,
        obliqueConfirmed: Bool,
        adjusted: Bool = false,
        provenance: PlateProposalProvenance? = nil
    ) -> PlateProposalReview {
        let fit = EllipseHypothesis(
            center: detection.center,
            majorRadius: max(detection.ellipseMajorAxisPx, detection.ellipseMinorAxisPx) * 0.5,
            minorRadius: min(detection.ellipseMajorAxisPx, detection.ellipseMinorAxisPx) * 0.5,
            angleRadians: detection.ellipseAngleRadians
        )
        let within = fit.isWithinFrame(width: frameWidth, height: frameHeight, edgeTolerancePx: 1.0)
        let minimumRatio = PlateDetectorConfig().minimumPerspectiveRatioForCalibration
        let isOblique = detection.perspectiveModel() != nil && detection.perspectiveRatio < minimumRatio
        let resolvedProvenance: PlateProposalProvenance
        if let provenance {
            resolvedProvenance = provenance
        } else if adjusted {
            resolvedProvenance = .adjusted
        } else {
            switch detection.mode {
            case .auto: resolvedProvenance = .autoDetected
            case .assisted: resolvedProvenance = .assisted
            case .manual: resolvedProvenance = .manualTap
            }
        }
        let detectorSource = detection.source == .contourEllipse || detection.source == .arcEllipse
        let provenanceEligible = resolvedProvenance == .autoDetected || resolvedProvenance == .assisted
        let eligible = !adjusted
            && !detection.autoCalibrationAccepted
            && isOblique
            && detectorSource
            && detection.mode != .manual
            && detection.perspectiveModel() != nil
            && detection.perspectiveRatio > 0.0
            && detection.confidence.isFinite
            && provenanceEligible
        return PlateProposalReview(
            withinPresentationBounds: within,
            isOblique: isOblique,
            obliqueConfirmed: obliqueConfirmed,
            autoCalibrationAccepted: detection.autoCalibrationAccepted,
            adjusted: adjusted,
            obliqueOverrideEligible: eligible,
            provenance: resolvedProvenance
        )
    }

    /// Clamps a detector result inside the presentation frame while preserving
    /// its detection mode, source and confidence. Automatic acceptance is
    /// recomputed from the clamped axis ratio. Returns the unchanged detection
    /// when it already fits. Detectors accept a few working-frame pixels of
    /// overhang; this turns that into a bounded, reviewable geometry instead of
    /// blocking analysis on the stricter review bounds.
    public static func clampedDetection(
        _ detection: PlateDetection,
        frameWidth: Int,
        frameHeight: Int
    ) -> PlateDetection? {
        guard frameWidth >= 16, frameHeight >= 16,
              let clamped = PlateProposalGeometry.boundedEllipseGeometry(
                  center: ImagePoint(x: detection.center.x, y: detection.center.y),
                  requestedMajorAxisPx: detection.ellipseMajorAxisPx,
                  requestedMinorAxisPx: detection.ellipseMinorAxisPx,
                  angleRadians: detection.ellipseAngleRadians,
                  width: frameWidth,
                  height: frameHeight
              ) else { return nil }
        let unchanged = abs(clamped.center.x - detection.center.x) < 1e-6
            && abs(clamped.center.y - detection.center.y) < 1e-6
            && abs(clamped.majorAxisPx - detection.ellipseMajorAxisPx) < 1e-6
            && abs(clamped.minorAxisPx - detection.ellipseMinorAxisPx) < 1e-6
        let ratio = min(max(clamped.minorAxisPx / max(clamped.majorAxisPx, 1e-9), 0.0), 1.0)
        let accepted = detection.autoCalibrationAccepted
            && ratio >= PlateDetectorConfig().minimumPerspectiveRatioForCalibration
        if unchanged && accepted == detection.autoCalibrationAccepted { return detection }
        return PlateDetection(
            center: TrackingPoint(x: clamped.center.x, y: clamped.center.y),
            diameterPx: clamped.majorAxisPx,
            confidence: detection.confidence,
            perspectiveRatio: ratio,
            mode: detection.mode,
            ellipseMajorAxisPx: clamped.majorAxisPx,
            ellipseMinorAxisPx: clamped.minorAxisPx,
            ellipseAngleRadians: PlateProposalGeometry.normalizeEllipseAngleRadians(detection.ellipseAngleRadians),
            autoCalibrationAccepted: accepted,
            source: detection.source,
            edgeSupport: detection.edgeSupport,
            edgeAlignment: detection.edgeAlignment,
            coveredSectors: detection.coveredSectors
        )
    }

    /// Builds a bounded ellipse detection from fitted geometry (4-point fit or
    /// manual ellipse edit). Returns `nil` when the fit is invalid or outside
    /// the frame.
    public static func detection(
        from fitted: FittedPlateEllipse,
        frameWidth: Int,
        frameHeight: Int,
        mode: PlateDetectionMode = .manual,
        confidence: Double = 0.9,
        provenance: PlateProposalProvenance = .fourPoint
    ) -> PlateDetection? {
        guard fitted.center.x.isFinite, fitted.center.y.isFinite,
              fitted.majorAxisPx.isFinite, fitted.minorAxisPx.isFinite,
              fitted.angleRadians.isFinite,
              let clamped = PlateProposalGeometry.boundedEllipseGeometry(
                  center: fitted.center,
                  requestedMajorAxisPx: fitted.majorAxisPx,
                  requestedMinorAxisPx: fitted.minorAxisPx,
                  angleRadians: fitted.angleRadians,
                  width: frameWidth,
                  height: frameHeight
              ) else { return nil }
        let ratio = min(max(clamped.minorAxisPx / max(clamped.majorAxisPx, 1e-9), 0.0), 1.0)
        let accepted = ratio >= PlateDetectorConfig().minimumPerspectiveRatioForCalibration
            && provenance != .freePoint
        return PlateDetection(
            center: TrackingPoint(x: clamped.center.x, y: clamped.center.y),
            diameterPx: clamped.majorAxisPx,
            confidence: confidence,
            perspectiveRatio: ratio,
            mode: mode,
            ellipseMajorAxisPx: clamped.majorAxisPx,
            ellipseMinorAxisPx: clamped.minorAxisPx,
            ellipseAngleRadians: PlateProposalGeometry.normalizeEllipseAngleRadians(fitted.angleRadians),
            autoCalibrationAccepted: accepted,
            source: .contourEllipse
        )
    }
}
