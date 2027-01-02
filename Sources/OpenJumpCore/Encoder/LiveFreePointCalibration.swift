import Foundation

/// Pure state rules for Live Encoder free-point calibration: A/B reference
/// taps, a third target tap, reference length bounds and reticle sizing.
/// Android parity: tap 1 sets A, tap 2 sets B (>=16 px apart), tap 3 locks the
/// target/reticle and builds an `A→B` metric calibration; target taps clamp to
/// `2...(dimension - 3)`; reticle diameter is `clamp(0.10·min(w,h), 20...56)`.
public enum LiveFreePointCalibration {
    public static let validReferenceLengthCm: ClosedRange<Double> = 10.0...300.0
    public static let defaultReferenceLengthCm: Double = 100.0
    public static let presetReferenceLengthsCm: [Double] = [45.0, 50.0, 100.0]
    public static let minimumSeparationPx: Double = 16.0
    public static let targetInsetPx: Double = 2.0
    public static let minimumReticleDiameterPx: Double = 20.0
    public static let maximumReticleDiameterPx: Double = 56.0

    public static func isValidReferenceLengthCm(_ value: Double) -> Bool {
        value.isFinite && validReferenceLengthCm.contains(value)
    }

    /// Tapping the camera during a free-point track may only re-lock when the
    /// tracker is actually LOST; taps during a healthy track must not inject a
    /// new seed/template (which would look like a sudden bar displacement).
    public static func canRelockFreePoint(isTracking: Bool, isLost: Bool) -> Bool {
        isTracking && isLost
    }

    /// Clamps a target point into `[2, dimension - 3]` (requires dimensions > 4).
    public static func clampTarget(_ point: ImagePoint, width: Int, height: Int) -> ImagePoint? {
        guard width > 4, height > 4, point.x.isFinite, point.y.isFinite else { return nil }
        let maxX = Double(width) - 3.0
        let maxY = Double(height) - 3.0
        return ImagePoint(
            x: min(max(point.x, targetInsetPx), maxX),
            y: min(max(point.y, targetInsetPx), maxY)
        )
    }

    /// Reticle diameter in pixels for the target tracker window: 10% of the
    /// shorter frame side clamped to 20...56 px.
    public static func reticleDiameterPx(width: Int, height: Int) -> Double {
        let shortSide = Double(min(width, height))
        guard shortSide.isFinite, shortSide > 0 else { return minimumReticleDiameterPx }
        return min(max(shortSide * 0.10, minimumReticleDiameterPx), maximumReticleDiameterPx)
    }

    /// Builds the frame-0 two-point calibration for free tracking. `nil` when
    /// the reference length, point separation or inputs are invalid.
    public static func makeCalibration(
        pointA: ImagePoint,
        pointB: ImagePoint,
        referenceLengthCm: Double
    ) -> MetricCalibration? {
        guard isValidReferenceLengthCm(referenceLengthCm) else { return nil }
        guard pointA.x.isFinite, pointA.y.isFinite, pointB.x.isFinite, pointB.y.isFinite else { return nil }
        guard hypot(pointB.x - pointA.x, pointB.y - pointA.y) >= minimumSeparationPx else { return nil }
        return try? MetricScale.create(
            frameIndex: 0,
            pointA: pointA,
            pointB: pointB,
            referenceLengthM: referenceLengthCm / 100.0
        )
    }

    public static func displayReferenceValue(cm: Double, isImperial: Bool) -> Double {
        isImperial ? cm / 2.54 : cm
    }

    public static func referenceLengthCm(fromDisplayValue value: Double, isImperial: Bool) -> Double {
        isImperial ? value * 2.54 : value
    }

    /// Computes live geometric diagnostics for an A→B reference segment:
    /// pixel span, scale (mm/px), deviation from vertical/horizontal axis,
    /// and precision tier relative to frame resolution.
    public static func diagnose(
        pointA: ImagePoint,
        pointB: ImagePoint,
        referenceLengthM: Double?,
        frameWidth: Int,
        frameHeight: Int,
        minimumSeparationPx: Double = MetricScale.minimumReferencePixels
    ) -> ABCalibrationDiagnostics {
        let dx = abs(pointB.x - pointA.x)
        let dy = abs(pointB.y - pointA.y)
        let dist = (dx.isFinite && dy.isFinite) ? hypot(dx, dy) : 0.0
        let angleFromH = dist >= 1e-6 ? atan2(dy, dx) * 180.0 / .pi : 45.0
        let devV = abs(90.0 - angleFromH)
        let devH = angleFromH
        let deviationFromAxisDeg = min(devV, devH)
        let alignment: ABCalibrationAxisAlignment
        if dist < 1e-6 {
            alignment = .diagonal
        } else if devV <= 2.5 {
            alignment = .vertical
        } else if devH <= 2.5 {
            alignment = .horizontal
        } else {
            alignment = .diagonal
        }

        let mmPerPx: Double?
        if dist >= minimumSeparationPx, let ref = referenceLengthM, ref.isFinite, ref > 0.0 {
            mmPerPx = (ref * 1000.0) / dist
        } else {
            mmPerPx = nil
        }

        let shortSide = Double(min(max(frameWidth, 0), max(frameHeight, 0)))
        let lowPrecisionThreshold = max(48.0, shortSide * 0.08)
        let precisionTier: ABCalibrationPrecisionTier
        if dist < minimumSeparationPx {
            precisionTier = .tooShort
        } else if dist < lowPrecisionThreshold {
            precisionTier = .lowPrecision
        } else {
            precisionTier = .good
        }

        return ABCalibrationDiagnostics(
            pixelDistance: dist,
            millimetersPerPixel: mmPerPx,
            deviationFromAxisDeg: deviationFromAxisDeg,
            alignment: alignment,
            precisionTier: precisionTier
        )
    }
}

public enum ABCalibrationPrecisionTier: String, Equatable, Sendable {
    case tooShort
    case lowPrecision
    case good
}

public enum ABCalibrationAxisAlignment: String, Equatable, Sendable {
    case vertical
    case horizontal
    case diagonal
}

public struct ABCalibrationDiagnostics: Equatable, Sendable {
    public let pixelDistance: Double
    public let millimetersPerPixel: Double?
    public let deviationFromAxisDeg: Double
    public let alignment: ABCalibrationAxisAlignment
    public let precisionTier: ABCalibrationPrecisionTier

    public var isAlignedToAxis: Bool { alignment != .diagonal }

    public init(
        pixelDistance: Double,
        millimetersPerPixel: Double?,
        deviationFromAxisDeg: Double,
        alignment: ABCalibrationAxisAlignment,
        precisionTier: ABCalibrationPrecisionTier
    ) {
        self.pixelDistance = pixelDistance
        self.millimetersPerPixel = millimetersPerPixel
        self.deviationFromAxisDeg = deviationFromAxisDeg
        self.alignment = alignment
        self.precisionTier = precisionTier
    }
}

public enum FreePointTapOutcome: Equatable, Sendable {
    case pointA(ImagePoint)
    case pointB(ImagePoint)
    case tooClose
    case target(center: ImagePoint, calibration: MetricCalibration, reticleDiameterPx: Double)
    case invalid
}

/// Applies one calibration tap. Once A and B exist, the next tap locks the
/// free-tracking target/reticle and builds the calibration.
public func freePointTap(
    _ rawPoint: ImagePoint,
    pointA: ImagePoint?,
    pointB: ImagePoint?,
    frameWidth: Int,
    frameHeight: Int,
    referenceLengthCm: Double
) -> FreePointTapOutcome {
    guard let clamped = LiveFreePointCalibration.clampTarget(
        rawPoint, width: frameWidth, height: frameHeight
    ) else { return .invalid }
    if pointA == nil {
        return .pointA(clamped)
    }
    guard let pointA else { return .invalid }
    guard let pointB else {
        guard hypot(clamped.x - pointA.x, clamped.y - pointA.y) >= LiveFreePointCalibration.minimumSeparationPx else {
            return .tooClose
        }
        return .pointB(clamped)
    }
    guard let calibration = LiveFreePointCalibration.makeCalibration(
        pointA: pointA, pointB: pointB, referenceLengthCm: referenceLengthCm
    ) else { return .invalid }
    return .target(
        center: clamped,
        calibration: calibration,
        reticleDiameterPx: LiveFreePointCalibration.reticleDiameterPx(width: frameWidth, height: frameHeight)
    )
}
