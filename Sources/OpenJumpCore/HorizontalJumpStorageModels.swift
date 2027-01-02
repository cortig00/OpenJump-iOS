import Foundation

/// Persisted floor-calibration of one horizontal measurement
/// (Slice 5A storage model over the v5 `assessment_calibrations` row).
public struct SavedHorizontalCalibration: Equatable, Sendable {
    public let frameIndex: Int
    public let pointA: ImagePoint
    public let pointB: ImagePoint
    public let referenceLengthM: Double
    public let metersPerPixel: Double

    public init(
        frameIndex: Int,
        pointA: ImagePoint,
        pointB: ImagePoint,
        referenceLengthM: Double,
        metersPerPixel: Double
    ) throws {
        // Reuse the shared calibration validation (frame, finite points,
        // positive finite reference length and scale).
        _ = try MetricCalibration(
            frameIndex: frameIndex, pointA: pointA, pointB: pointB,
            referenceLengthM: referenceLengthM, metersPerPixel: metersPerPixel
        )
        self.frameIndex = frameIndex
        self.pointA = pointA
        self.pointB = pointB
        self.referenceLengthM = referenceLengthM
        self.metersPerPixel = metersPerPixel
    }

    public init(calibration: MetricCalibration, pointA: ImagePoint, pointB: ImagePoint) {
        self.frameIndex = calibration.frameIndex
        self.pointA = pointA
        self.pointB = pointB
        self.referenceLengthM = calibration.referenceLengthM
        self.metersPerPixel = calibration.metersPerPixel
    }

    /// Rebuilds the shared two-point calibration for distance projection.
    public func metricCalibration() throws -> MetricCalibration {
        try MetricCalibration(
            frameIndex: frameIndex, pointA: pointA, pointB: pointB,
            referenceLengthM: referenceLengthM, metersPerPixel: metersPerPixel
        )
    }
}

/// One persisted spatial mark (takeoff point or landing heel).
public struct SavedSpatialMark: Equatable, Sendable {
    public let type: SpatialMarkType
    public let frameIndex: Int
    public let ptsUs: Int64
    public let point: ImagePoint

    public init(type: SpatialMarkType, frameIndex: Int, ptsUs: Int64, point: ImagePoint) throws {
        guard frameIndex >= 0, ptsUs >= 0, point.x.isFinite, point.y.isFinite else {
            throw StoreError.invalidMeasurement
        }
        self.type = type
        self.frameIndex = frameIndex
        self.ptsUs = ptsUs
        self.point = point
    }

    init(draftMark: SpatialMark) {
        self.type = draftMark.type
        self.frameIndex = draftMark.frameIndex
        self.ptsUs = draftMark.ptsUs
        self.point = draftMark.point
    }
}

/// Calibration + spatial marks of one horizontal measurement.
public struct SavedHorizontalSpatialData: Equatable, Sendable {
    public let measurementID: UUID
    public let calibration: SavedHorizontalCalibration
    public let marks: [SavedSpatialMark]

    public init(measurementID: UUID, calibration: SavedHorizontalCalibration, marks: [SavedSpatialMark]) {
        self.measurementID = measurementID
        self.calibration = calibration
        self.marks = marks
    }
}
