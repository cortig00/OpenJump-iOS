import Foundation

/// Typed failures for metric calibration. External/marked data must never
/// reach a `precondition`/`fatalError`: every invalid calibration input
/// fails closed with one of these cases. Messages mirror the Kotlin
/// `MetricScale` requirements (Spanish, as in Android).
public enum MetricCalibrationError: Error, Equatable, CustomStringConvertible, Sendable {
    case invalidFrameIndex
    case invalidPoint
    case invalidReferenceLength
    case referenceTooClose
    case invalidMetersPerPixel
    case invalidPerspectiveModel
    case invalidScale
    case invalidCalibrationAxis
    case invalidProjectedDistance

    public var description: String {
        switch self {
        case .invalidFrameIndex: return "El índice de fotograma no es válido."
        case .invalidPoint: return "Los puntos de calibración no son válidos."
        case .invalidReferenceLength: return "La longitud de referencia debe ser positiva."
        case .referenceTooClose: return "Los puntos de calibración están demasiado juntos."
        case .invalidMetersPerPixel: return "La escala métrica no es válida."
        case .invalidPerspectiveModel: return "El modelo de perspectiva no es válido."
        case .invalidScale: return "La escala debe ser finita y positiva."
        case .invalidCalibrationAxis: return "La referencia de calibración no es válida."
        case .invalidProjectedDistance:
            return "La salida y el talón no producen una distancia válida sobre el eje calibrado."
        }
    }
}

/// A point in full-resolution presentation image coordinates (x right,
/// y down). Pure Swift port of the Android `tracking.ImagePoint`.
public struct ImagePoint: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Affine metric model induced by a circular reference (e.g. an olympic
/// barbell plate) of known physical diameter lying in the plane of motion.
///
/// The projected image ellipse with axes major >= minor > 0 and major-axis
/// orientation `angleRadians` in image coordinates (+x right, +y down)
/// defines the unit-disk covariance Σ = R(φ) diag(a², b²) R(φ)ᵀ. Assuming
/// camera roll ≈ 0° (world vertical maps to image −y), the unique
/// lower-triangular Cholesky factor L of Σ (Σ = L Lᵀ, L11 > 0, L22 > 0)
/// recovers the exact weak-perspective mapping from plate-plane metric
/// coordinates (X right, Y up) to image pixels:
///
///     dx = (L11 / R) · ΔX
///     dy = (L21 / R) · ΔX − (L22 / R) · ΔY
///
/// Inverting L rectifies yaw, pitch, and combined yaw+pitch (including
/// X-to-Y shear decoupling) without camera intrinsics. When a == b it
/// reduces identically to isotropic scaling. Pure Swift port of the Android
/// `PlanePerspectiveModel`; construction failures throw
/// `MetricCalibrationError` instead of Kotlin `require`.
public struct PlanePerspectiveModel: Codable, Equatable, Sendable {
    public let majorAxisPx: Double
    public let minorAxisPx: Double
    public let angleRadians: Double

    public init(majorAxisPx: Double, minorAxisPx: Double, angleRadians: Double) throws {
        guard majorAxisPx.isFinite, majorAxisPx > 0.0,
              minorAxisPx.isFinite, minorAxisPx > 0.0,
              minorAxisPx <= majorAxisPx + 1e-6,
              angleRadians.isFinite else {
            throw MetricCalibrationError.invalidPerspectiveModel
        }
        self.majorAxisPx = majorAxisPx
        self.minorAxisPx = minorAxisPx
        self.angleRadians = angleRadians
    }

    public var semiMajorPx: Double { majorAxisPx / 2.0 }
    public var semiMinorPx: Double { min(minorAxisPx, majorAxisPx) / 2.0 }
    public var perspectiveRatio: Double {
        min(1.0, max(0.0, min(minorAxisPx, majorAxisPx) / majorAxisPx))
    }

    private var cosPhi: Double { cos(angleRadians) }
    private var sinPhi: Double { sin(angleRadians) }
    private var sigmaXX: Double {
        semiMajorPx * semiMajorPx * cosPhi * cosPhi
            + semiMinorPx * semiMinorPx * sinPhi * sinPhi
    }
    private var sigmaYY: Double {
        semiMajorPx * semiMajorPx * sinPhi * sinPhi
            + semiMinorPx * semiMinorPx * cosPhi * cosPhi
    }
    private var sigmaXY: Double {
        (semiMajorPx * semiMajorPx - semiMinorPx * semiMinorPx) * sinPhi * cosPhi
    }

    /// Lower-triangular Cholesky factor L of Σ = L Lᵀ.
    public var l11: Double { sqrt(max(sigmaXX, 1e-12)) }
    public var l21: Double { sigmaXY / l11 }
    public var l22: Double { (semiMajorPx * semiMinorPx) / l11 }

    /// Projected pixel diameter of a purely vertical displacement equal to
    /// the physical reference diameter.
    public var effectiveVerticalDiameterPx: Double { 2.0 * l22 }
    /// Projected pixel diameter of a purely horizontal displacement equal
    /// to the physical reference diameter.
    public var effectiveHorizontalDiameterPx: Double { 2.0 * l11 }

    /// Converts an image pixel displacement (dxPx right, dyPx down) into
    /// rectified plate-plane metric coordinates (ΔX right, ΔY up) in meters.
    public func displacementToMeters(
        dxPx: Double,
        dyPx: Double,
        referenceLengthM: Double
    ) -> (x: Double, y: Double) {
        let radiusM = referenceLengthM / 2.0
        let metricX = radiusM * (dxPx / l11)
        let metricY = radiusM * ((l21 / l11) * dxPx - dyPx) / l22
        return (metricX, metricY)
    }

    /// Exact axis-aligned bounding-box half-extents (halfWidthPx, halfHeightPx)
    /// of the rotated ellipse.
    public func axisAlignedHalfExtents() -> (halfWidthPx: Double, halfHeightPx: Double) {
        (sqrt(max(sigmaXX, 0.0)), sqrt(max(sigmaYY, 0.0)))
    }

    /// Transforms this ellipse covariance under anisotropic coordinate
    /// scaling (scaleX, scaleY).
    public func scaled(scaleX: Double, scaleY: Double) throws -> PlanePerspectiveModel {
        guard scaleX.isFinite, scaleX > 0.0, scaleY.isFinite, scaleY > 0.0 else {
            throw MetricCalibrationError.invalidScale
        }
        let sXX = sigmaXX * scaleX * scaleX
        let sYY = sigmaYY * scaleY * scaleY
        let sXY = sigmaXY * scaleX * scaleY
        let traceHalf = 0.5 * (sXX + sYY)
        let diffHalf = 0.5 * (sXX - sYY)
        let disc = hypot(diffHalf, sXY)
        let lambda1 = max(traceHalf + disc, 1e-12)
        let lambda2 = max(traceHalf - disc, 1e-12)
        let newMajor = 2.0 * sqrt(lambda1)
        let newMinor = 2.0 * sqrt(min(lambda1, lambda2))
        let newAngle = disc <= 1e-12 ? angleRadians : 0.5 * atan2(2.0 * sXY, sXX - sYY)
        return try PlanePerspectiveModel(
            majorAxisPx: max(newMajor, newMinor),
            minorAxisPx: min(newMajor, newMinor),
            angleRadians: newAngle
        )
    }

    public static func circular(diameterPx: Double, angleRadians: Double = 0.0) throws -> PlanePerspectiveModel {
        try PlanePerspectiveModel(
            majorAxisPx: diameterPx,
            minorAxisPx: diameterPx,
            angleRadians: angleRadians
        )
    }

    // Fail-closed decoding: stored models re-run the same validation as the
    // throwing initializer instead of trusting persisted numbers.
    private enum CodingKeys: String, CodingKey {
        case majorAxisPx, minorAxisPx, angleRadians
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let majorAxisPx = try container.decode(Double.self, forKey: .majorAxisPx)
        let minorAxisPx = try container.decode(Double.self, forKey: .minorAxisPx)
        let angleRadians = try container.decode(Double.self, forKey: .angleRadians)
        try self.init(majorAxisPx: majorAxisPx, minorAxisPx: minorAxisPx, angleRadians: angleRadians)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(majorAxisPx, forKey: .majorAxisPx)
        try container.encode(minorAxisPx, forKey: .minorAxisPx)
        try container.encode(angleRadians, forKey: .angleRadians)
    }
}

/// Two-point metric scale in full-resolution presentation coordinates, with
/// optional planar perspective rectification. Pure Swift port of the
/// Android `MetricCalibration`.
public struct MetricCalibration: Codable, Equatable, Sendable {
    public let frameIndex: Int
    public let pointA: ImagePoint
    public let pointB: ImagePoint
    public let referenceLengthM: Double
    public let metersPerPixel: Double
    public let perspective: PlanePerspectiveModel?

    public init(
        frameIndex: Int,
        pointA: ImagePoint,
        pointB: ImagePoint,
        referenceLengthM: Double,
        metersPerPixel: Double,
        perspective: PlanePerspectiveModel? = nil
    ) throws {
        guard frameIndex >= 0 else {
            throw MetricCalibrationError.invalidFrameIndex
        }
        guard pointA.x.isFinite, pointA.y.isFinite, pointB.x.isFinite, pointB.y.isFinite else {
            throw MetricCalibrationError.invalidPoint
        }
        guard referenceLengthM.isFinite, referenceLengthM > 0.0 else {
            throw MetricCalibrationError.invalidReferenceLength
        }
        guard metersPerPixel.isFinite, metersPerPixel > 0.0 else {
            throw MetricCalibrationError.invalidMetersPerPixel
        }
        self.frameIndex = frameIndex
        self.pointA = pointA
        self.pointB = pointB
        self.referenceLengthM = referenceLengthM
        self.metersPerPixel = metersPerPixel
        self.perspective = perspective
    }

    // Fail-closed decoding through the validating initializer.
    private enum CodingKeys: String, CodingKey {
        case frameIndex, pointA, pointB, referenceLengthM, metersPerPixel, perspective
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let frameIndex = try container.decode(Int.self, forKey: .frameIndex)
        let pointA = try container.decode(ImagePoint.self, forKey: .pointA)
        let pointB = try container.decode(ImagePoint.self, forKey: .pointB)
        let referenceLengthM = try container.decode(Double.self, forKey: .referenceLengthM)
        let metersPerPixel = try container.decode(Double.self, forKey: .metersPerPixel)
        let perspective = try container.decodeIfPresent(PlanePerspectiveModel.self, forKey: .perspective)
        try self.init(
            frameIndex: frameIndex,
            pointA: pointA,
            pointB: pointB,
            referenceLengthM: referenceLengthM,
            metersPerPixel: metersPerPixel,
            perspective: perspective
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(frameIndex, forKey: .frameIndex)
        try container.encode(pointA, forKey: .pointA)
        try container.encode(pointB, forKey: .pointB)
        try container.encode(referenceLengthM, forKey: .referenceLengthM)
        try container.encode(metersPerPixel, forKey: .metersPerPixel)
        try container.encodeIfPresent(perspective, forKey: .perspective)
    }
}

/// Factory/projection operations over `MetricCalibration`. Pure Swift port
/// of the Android `MetricScale` object; every Kotlin `require` becomes a
/// thrown `MetricCalibrationError`.
public enum MetricScale {
    public static let minimumReferencePixels = 8.0

    public static func create(
        frameIndex: Int,
        pointA: ImagePoint,
        pointB: ImagePoint,
        referenceLengthM: Double
    ) throws -> MetricCalibration {
        guard referenceLengthM.isFinite, referenceLengthM > 0.0 else {
            throw MetricCalibrationError.invalidReferenceLength
        }
        // MetricCalibration's initializer validates frame/points; check the
        // separation first so coincident points report referenceTooClose.
        guard pointA.x.isFinite, pointA.y.isFinite, pointB.x.isFinite, pointB.y.isFinite else {
            throw MetricCalibrationError.invalidPoint
        }
        let distancePixels = hypot(pointB.x - pointA.x, pointB.y - pointA.y)
        guard distancePixels >= minimumReferencePixels else {
            throw MetricCalibrationError.referenceTooClose
        }
        return try MetricCalibration(
            frameIndex: frameIndex,
            pointA: pointA,
            pointB: pointB,
            referenceLengthM: referenceLengthM,
            metersPerPixel: referenceLengthM / distancePixels
        )
    }

    /// Creates a perspective-rectified calibration from a projected circular
    /// plate ellipse. `metersPerPixel` stores the effective vertical
    /// scale (`referenceLengthM / (2·L22)`) so scalar displays remain
    /// consistent, while `perspective` supplies the full affine rectification.
    public static func createFromEllipse(
        frameIndex: Int,
        center: ImagePoint,
        perspective: PlanePerspectiveModel,
        referenceLengthM: Double,
        endpointAngleRadians: Double? = nil
    ) throws -> MetricCalibration {
        guard referenceLengthM.isFinite, referenceLengthM > 0.0 else {
            throw MetricCalibrationError.invalidReferenceLength
        }
        guard center.x.isFinite, center.y.isFinite else {
            throw MetricCalibrationError.invalidPoint
        }
        if let endpointAngleRadians, !endpointAngleRadians.isFinite {
            throw MetricCalibrationError.invalidPoint
        }
        let verticalDiameterPx = perspective.effectiveVerticalDiameterPx
        guard verticalDiameterPx >= minimumReferencePixels else {
            throw MetricCalibrationError.referenceTooClose
        }
        let half = verticalDiameterPx / 2.0
        let offset: (dx: Double, dy: Double)
        if let endpointAngleRadians,
           abs(perspective.majorAxisPx - perspective.minorAxisPx) <= 1e-6 {
            offset = (cos(endpointAngleRadians) * half, sin(endpointAngleRadians) * half)
        } else {
            // Vertical chord through the ellipse center: strictly contained
            // within the ellipse because extentY = sqrt(l21² + l22²) >= l22.
            offset = (0.0, half)
        }
        return try MetricCalibration(
            frameIndex: frameIndex,
            pointA: ImagePoint(x: center.x - offset.dx, y: center.y - offset.dy),
            pointB: ImagePoint(x: center.x + offset.dx, y: center.y + offset.dy),
            referenceLengthM: referenceLengthM,
            metersPerPixel: referenceLengthM / verticalDiameterPx,
            perspective: perspective
        )
    }

    /// Absolute progress from `start` to `end` projected onto the calibrated
    /// A→B floor axis.
    public static func projectedDistanceMeters(
        start: ImagePoint,
        end: ImagePoint,
        calibration: MetricCalibration
    ) throws -> Double {
        let axisX = calibration.pointB.x - calibration.pointA.x
        let axisY = calibration.pointB.y - calibration.pointA.y
        let axisLengthPixels = hypot(axisX, axisY)
        guard axisLengthPixels >= minimumReferencePixels else {
            throw MetricCalibrationError.invalidCalibrationAxis
        }
        let projectedPixels = abs(
            (end.x - start.x) * axisX / axisLengthPixels
                + (end.y - start.y) * axisY / axisLengthPixels
        )
        let distanceMeters = projectedPixels * calibration.metersPerPixel
        guard distanceMeters.isFinite, distanceMeters > 0.0 else {
            throw MetricCalibrationError.invalidProjectedDistance
        }
        return distanceMeters
    }
}
