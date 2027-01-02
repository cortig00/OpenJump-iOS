import Foundation

/// Typed failures for horizontal-jump draft transitions, mirroring the
/// Kotlin `require`/`check`/`error` failures of `HorizontalJumpDraft`.
public enum HorizontalJumpError: Error, Equatable, CustomStringConvertible, Sendable {
    case invalidFrameIndex
    case calibrationPointsMissing
    case calibrationIncomplete
    case measurementComplete
    case validationFailed(String)

    public var description: String {
        switch self {
        case .invalidFrameIndex: return "El índice de fotograma no es válido."
        case .calibrationPointsMissing: return "Marca los puntos de calibración."
        case .calibrationIncomplete: return "Completa primero la calibración."
        case .measurementComplete: return "La medición ya está completa."
        case .validationFailed(let message): return message
        }
    }
}

/// Kind of spatial mark in a standing long jump. Pure Swift port of the
/// Android `SpatialMarkType` (storage keys preserved).
public enum SpatialMarkType: String, Codable, Equatable, Sendable {
    case startPoint = "START_POINT"
    case landingHeel = "LANDING_HEEL"
}

public struct SpatialMark: Equatable, Sendable {
    public let type: SpatialMarkType
    public let point: ImagePoint
    public let frameIndex: Int
    public let ptsUs: Int64

    public init(type: SpatialMarkType, point: ImagePoint, frameIndex: Int, ptsUs: Int64) throws {
        guard frameIndex >= 0 else {
            throw HorizontalJumpError.invalidFrameIndex
        }
        self.type = type
        self.point = point
        self.frameIndex = frameIndex
        self.ptsUs = ptsUs
    }

    private init(uncheckedType type: SpatialMarkType, point: ImagePoint, frameIndex: Int, ptsUs: Int64) {
        self.type = type
        self.point = point
        self.frameIndex = frameIndex
        self.ptsUs = ptsUs
    }

    /// Same mark at a moved point (frame/timestamps preserved), mirroring
    /// Kotlin `copy(point = ...)`; the frame was validated at construction.
    func moved(to point: ImagePoint) -> SpatialMark {
        SpatialMark(uncheckedType: type, point: point, frameIndex: frameIndex, ptsUs: ptsUs)
    }
}

public enum HorizontalJumpStage: Equatable, Sendable {
    case calibration
    case startPoint
    case landingHeel
    case complete
}

/// Structured reason a horizontal draft cannot be measured yet. Pure Swift
/// analogue of Android `MeasurementValidationIssue.HORIZONTAL_*` values.
public enum HorizontalValidationIssue: Equatable, Sendable {
    case calibration
    case startPoint
    case landingHeel
    case eventOrder
    case geometry
}

/// Manual standing-long-jump measurement draft: two-point floor calibration
/// plus takeoff/landing-heel marks measured in real PTS. Pure Swift port of
/// the Android `HorizontalJumpDraft` (value semantics: every transition
/// returns a new draft and resets downstream state exactly like Kotlin).
/// The `.horizontal` temporal protocol is intentionally NOT enabled by this
/// slice; this type is the pure engine for a later UI slice.
public struct HorizontalJumpDraft: Equatable, Sendable {
    public let calibrationPointA: ImagePoint?
    public let calibrationPointB: ImagePoint?
    public let calibrationFrameIndex: Int?
    public let calibration: MetricCalibration?
    public let startPoint: SpatialMark?
    public let landingHeel: SpatialMark?

    public init(
        calibrationPointA: ImagePoint? = nil,
        calibrationPointB: ImagePoint? = nil,
        calibrationFrameIndex: Int? = nil,
        calibration: MetricCalibration? = nil,
        startPoint: SpatialMark? = nil,
        landingHeel: SpatialMark? = nil
    ) {
        self.calibrationPointA = calibrationPointA
        self.calibrationPointB = calibrationPointB
        self.calibrationFrameIndex = calibrationFrameIndex
        self.calibration = calibration
        self.startPoint = startPoint
        self.landingHeel = landingHeel
    }

    public static let minPlausibleFlightTimeMs = 100.0
    public static let maxPlausibleFlightTimeMs = 1_200.0
    public static let minPlausibleHorizontalVelocityMps = 0.5
    public static let maxPlausibleHorizontalVelocityMps = 12.0
    public static let shortReferenceRatioThreshold = 0.35
    public static let minManualDistanceM = 0.10
    public static let maxManualDistanceM = 6.00

    public var stage: HorizontalJumpStage {
        if calibration == nil { return .calibration }
        if startPoint == nil { return .startPoint }
        if landingHeel == nil { return .landingHeel }
        return .complete
    }

    public func markCalibrationPoint(point: ImagePoint, frameIndex: Int) throws -> HorizontalJumpDraft {
        guard frameIndex >= 0 else {
            throw HorizontalJumpError.invalidFrameIndex
        }
        // Kotlin: restart at point A on a new frame or when both points are
        // already marked; otherwise fill point B on the same frame. Every
        // (re)mark invalidates calibration and jump marks downstream.
        if calibrationPointA == nil || calibrationFrameIndex != frameIndex || calibrationPointB != nil {
            return HorizontalJumpDraft(
                calibrationPointA: point,
                calibrationPointB: nil,
                calibrationFrameIndex: frameIndex,
                calibration: nil,
                startPoint: nil,
                landingHeel: nil
            )
        }
        return HorizontalJumpDraft(
            calibrationPointA: calibrationPointA,
            calibrationPointB: point,
            calibrationFrameIndex: calibrationFrameIndex,
            calibration: nil,
            startPoint: nil,
            landingHeel: nil
        )
    }

    public func confirmCalibration(referenceLengthM: Double) throws -> HorizontalJumpDraft {
        guard let pointA = calibrationPointA, let pointB = calibrationPointB,
              let frameIndex = calibrationFrameIndex else {
            throw HorizontalJumpError.calibrationPointsMissing
        }
        let scale = try MetricScale.create(
            frameIndex: frameIndex,
            pointA: pointA,
            pointB: pointB,
            referenceLengthM: referenceLengthM
        )
        return HorizontalJumpDraft(
            calibrationPointA: calibrationPointA,
            calibrationPointB: calibrationPointB,
            calibrationFrameIndex: calibrationFrameIndex,
            calibration: scale,
            startPoint: nil,
            landingHeel: nil
        )
    }

    public func markNextPoint(point: ImagePoint, frameIndex: Int, ptsUs: Int64) throws -> HorizontalJumpDraft {
        guard calibration != nil else {
            throw HorizontalJumpError.calibrationIncomplete
        }
        switch stage {
        case .calibration:
            throw HorizontalJumpError.calibrationIncomplete
        case .complete:
            throw HorizontalJumpError.measurementComplete
        case .startPoint:
            let mark = try SpatialMark(type: .startPoint, point: point, frameIndex: frameIndex, ptsUs: ptsUs)
            return HorizontalJumpDraft(
                calibrationPointA: calibrationPointA,
                calibrationPointB: calibrationPointB,
                calibrationFrameIndex: calibrationFrameIndex,
                calibration: calibration,
                startPoint: mark,
                landingHeel: nil
            )
        case .landingHeel:
            let mark = try SpatialMark(type: .landingHeel, point: point, frameIndex: frameIndex, ptsUs: ptsUs)
            return HorizontalJumpDraft(
                calibrationPointA: calibrationPointA,
                calibrationPointB: calibrationPointB,
                calibrationFrameIndex: calibrationFrameIndex,
                calibration: calibration,
                startPoint: startPoint,
                landingHeel: mark
            )
        }
    }

    public func moveCalibrationPoint(isPointA: Bool, point: ImagePoint) -> HorizontalJumpDraft {
        guard let frameIndex = calibrationFrameIndex else { return self }
        if isPointA {
            guard calibrationPointA != nil else { return self }
            return HorizontalJumpDraft(
                calibrationPointA: point,
                calibrationPointB: calibrationPointB,
                calibrationFrameIndex: frameIndex,
                calibration: nil,
                startPoint: nil,
                landingHeel: nil
            )
        }
        guard calibrationPointB != nil else { return self }
        return HorizontalJumpDraft(
            calibrationPointA: calibrationPointA,
            calibrationPointB: point,
            calibrationFrameIndex: frameIndex,
            calibration: nil,
            startPoint: nil,
            landingHeel: nil
        )
    }

    public func moveStartPoint(point: ImagePoint) -> HorizontalJumpDraft {
        guard let current = startPoint else { return self }
        return HorizontalJumpDraft(
            calibrationPointA: calibrationPointA,
            calibrationPointB: calibrationPointB,
            calibrationFrameIndex: calibrationFrameIndex,
            calibration: calibration,
            startPoint: current.moved(to: point),
            landingHeel: landingHeel
        )
    }

    public func moveLandingHeel(point: ImagePoint) -> HorizontalJumpDraft {
        guard let current = landingHeel else { return self }
        return HorizontalJumpDraft(
            calibrationPointA: calibrationPointA,
            calibrationPointB: calibrationPointB,
            calibrationFrameIndex: calibrationFrameIndex,
            calibration: calibration,
            startPoint: startPoint,
            landingHeel: current.moved(to: point)
        )
    }

    public func clearCalibration() -> HorizontalJumpDraft {
        HorizontalJumpDraft()
    }

    public func clearStartPoint() -> HorizontalJumpDraft {
        HorizontalJumpDraft(
            calibrationPointA: calibrationPointA,
            calibrationPointB: calibrationPointB,
            calibrationFrameIndex: calibrationFrameIndex,
            calibration: calibration,
            startPoint: nil,
            landingHeel: nil
        )
    }

    public func clearLandingHeel() -> HorizontalJumpDraft {
        HorizontalJumpDraft(
            calibrationPointA: calibrationPointA,
            calibrationPointB: calibrationPointB,
            calibrationFrameIndex: calibrationFrameIndex,
            calibration: calibration,
            startPoint: startPoint,
            landingHeel: nil
        )
    }

    /// Flight duration in ms between takeoff and first heel contact when
    /// both marks sit inside a plausible standing-long-jump window
    /// (100–1200 ms); nil otherwise, so implausible speeds are never
    /// fabricated.
    public func flightTimeMsOrNull() -> Double? {
        guard let start = startPoint, let landing = landingHeel else { return nil }
        let (deltaUs, overflow) = landing.ptsUs.subtractingReportingOverflow(start.ptsUs)
        guard !overflow, deltaUs > 0 else { return nil }
        let flightMs = Double(deltaUs) / 1_000.0
        guard (Self.minPlausibleFlightTimeMs...Self.maxPlausibleFlightTimeMs).contains(flightMs) else {
            return nil
        }
        return flightMs
    }

    /// Mean horizontal velocity across flight (D / t_flight) when both
    /// distance and flight time are plausible.
    public func meanHorizontalVelocityMpsOrNull() -> Double? {
        guard let flightMs = flightTimeMsOrNull(),
              let distanceM = try? distanceMeters() else { return nil }
        let velocity = distanceM / (flightMs / 1_000.0)
        guard velocity.isFinite,
              (Self.minPlausibleHorizontalVelocityMps...Self.maxPlausibleHorizontalVelocityMps)
                .contains(velocity) else {
            return nil
        }
        return velocity
    }

    /// Ratio of calibrated reference length to measured jump distance
    /// (higher = less extrapolation error).
    public func referenceToJumpRatio() -> Double? {
        guard let calibration,
              let distanceM = try? distanceMeters(), distanceM > 0.0 else { return nil }
        let ratio = calibration.referenceLengthM / distanceM
        guard ratio.isFinite, ratio > 0.0 else { return nil }
        return ratio
    }

    /// True when the calibrated floor reference is shorter than 35% of the
    /// measured jump.
    public var isReferenceShortWarning: Bool {
        (referenceToJumpRatio() ?? .infinity) < Self.shortReferenceRatioThreshold
    }

    public func validationIssue() -> HorizontalValidationIssue? {
        guard let calibration else { return .calibration }
        guard let start = startPoint else { return .startPoint }
        guard let landing = landingHeel else { return .landingHeel }
        if landing.ptsUs <= start.ptsUs { return .eventOrder }
        do {
            _ = try MetricScale.projectedDistanceMeters(
                start: start.point, end: landing.point, calibration: calibration
            )
            return nil
        } catch {
            return .geometry
        }
    }

    public func validationError() -> String? {
        switch validationIssue() {
        case nil:
            return nil
        case .calibration:
            return "Falta confirmar la calibración."
        case .startPoint:
            return "Falta marcar el punto de salida."
        case .landingHeel:
            return "Falta marcar el talón del aterrizaje."
        case .eventOrder:
            return "El aterrizaje debe estar después de la salida."
        case .geometry:
            // The typed geometry failure carries the same message.
            guard let start = startPoint, let landing = landingHeel, let calibration else {
                return nil
            }
            do {
                _ = try MetricScale.projectedDistanceMeters(
                    start: start.point, end: landing.point, calibration: calibration
                )
                return nil
            } catch {
                return String(describing: error)
            }
        }
    }

    /// Calibrated horizontal jump distance in metres. Fails closed with
    /// `HorizontalJumpError.validationFailed` (carrying `validationError()`)
    /// or the underlying `MetricCalibrationError`.
    public func distanceMeters() throws -> Double {
        guard validationIssue() == nil else {
            throw HorizontalJumpError.validationFailed(
                validationError() ?? "La medición horizontal no es válida."
            )
        }
        // validationIssue() == nil guarantees all three are present.
        guard let start = startPoint, let landing = landingHeel, let calibration else {
            throw HorizontalJumpError.validationFailed(
                validationError() ?? "La medición horizontal no es válida."
            )
        }
        return try MetricScale.projectedDistanceMeters(
            start: start.point,
            end: landing.point,
            calibration: calibration
        )
    }

    public func distanceCentimeters() throws -> Double {
        try distanceMeters() * 100.0
    }
}
