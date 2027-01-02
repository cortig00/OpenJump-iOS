import XCTest
@testable import OpenJumpCore

/// Port of `MetricCalibrationTest.kt` (encoder) onto the Slice 2B pure core
/// API. The Kotlin `MetricCalibrator.transform` facade is reproduced here as
/// a local oracle over `displacementToMeters`/`metersPerPixel`.
final class MetricCalibrationTests: XCTestCase {
    private func transform(
        point: ImagePoint,
        origin: ImagePoint,
        calibration: MetricCalibration
    ) -> ImagePoint {
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        if let perspective = calibration.perspective {
            let meters = perspective.displacementToMeters(
                dxPx: dx, dyPx: dy, referenceLengthM: calibration.referenceLengthM
            )
            return ImagePoint(x: meters.x, y: meters.y)
        }
        return ImagePoint(
            x: dx * calibration.metersPerPixel,
            y: -dy * calibration.metersPerPixel
        )
    }

    func testCalibrationMapsPixelsToMetersWithAscentPositive() throws {
        let calibration = try MetricScale.create(
            frameIndex: 4, pointA: ImagePoint(x: 0, y: 0), pointB: ImagePoint(x: 100, y: 0),
            referenceLengthM: 0.5
        )
        let point = transform(
            point: ImagePoint(x: 120, y: 80),
            origin: ImagePoint(x: 100, y: 100),
            calibration: calibration
        )
        XCTAssertEqual(calibration.metersPerPixel, 0.005, accuracy: 1e-9)
        XCTAssertEqual(point.x, 0.10, accuracy: 1e-9)
        XCTAssertEqual(point.y, 0.10, accuracy: 1e-9)
    }

    func testSharedScaleProjectsOntoABInsteadOfEuclideanOffset() throws {
        let calibration = try MetricScale.create(
            frameIndex: 0, pointA: ImagePoint(x: 0, y: 0), pointB: ImagePoint(x: 100, y: 0),
            referenceLengthM: 0.5
        )
        let distance = try MetricScale.projectedDistanceMeters(
            start: ImagePoint(x: 10, y: 30), end: ImagePoint(x: 496, y: 80),
            calibration: calibration
        )
        XCTAssertEqual(distance, 2.43, accuracy: 1e-9)
    }

    func testProjectionFollowsAngledCalibrationAxis() throws {
        let calibration = try MetricScale.create(
            frameIndex: 0, pointA: ImagePoint(x: 0, y: 0), pointB: ImagePoint(x: 100, y: 100),
            referenceLengthM: 1.0
        )
        let distance = try MetricScale.projectedDistanceMeters(
            start: ImagePoint(x: 0, y: 0), end: ImagePoint(x: 50, y: 150),
            calibration: calibration
        )
        XCTAssertEqual(distance, 1.0, accuracy: 1e-9)
    }

    func testCreateRejectsInvalidInputsFailClosed() {
        // Coincident / too-close points (< 8 px minimum reference).
        XCTAssertThrowsError(try MetricScale.create(
            frameIndex: 0, pointA: ImagePoint(x: 10, y: 10), pointB: ImagePoint(x: 12, y: 10),
            referenceLengthM: 0.45
        )) { XCTAssertEqual($0 as? MetricCalibrationError, .referenceTooClose) }
        XCTAssertThrowsError(try MetricScale.create(
            frameIndex: 0, pointA: ImagePoint(x: 0, y: 0), pointB: ImagePoint(x: 7, y: 0),
            referenceLengthM: 0.45
        )) { XCTAssertEqual($0 as? MetricCalibrationError, .referenceTooClose) }
        // Reference length must be finite and positive.
        for bad in [0.0, -1.0, .nan, .infinity] {
            XCTAssertThrowsError(try MetricScale.create(
                frameIndex: 0, pointA: ImagePoint(x: 0, y: 0), pointB: ImagePoint(x: 100, y: 0),
                referenceLengthM: bad
            )) { XCTAssertEqual($0 as? MetricCalibrationError, .invalidReferenceLength) }
        }
        // Negative frame and non-finite points fail closed (no precondition).
        XCTAssertThrowsError(try MetricScale.create(
            frameIndex: -1, pointA: ImagePoint(x: 0, y: 0), pointB: ImagePoint(x: 100, y: 0),
            referenceLengthM: 0.5
        )) { XCTAssertEqual($0 as? MetricCalibrationError, .invalidFrameIndex) }
        XCTAssertThrowsError(try MetricScale.create(
            frameIndex: 0, pointA: ImagePoint(x: .nan, y: 0), pointB: ImagePoint(x: 100, y: 0),
            referenceLengthM: 0.5
        )) { XCTAssertEqual($0 as? MetricCalibrationError, .invalidPoint) }
    }

    func testPureYawPerspectiveRectifiesHorizontalForeshortening() throws {
        let yawRad = 30.0 * Double.pi / 180.0
        let diameterPx = 100.0
        let plateDiameterM = 0.45
        let model = try PlanePerspectiveModel(
            majorAxisPx: diameterPx,
            minorAxisPx: diameterPx * cos(yawRad),
            angleRadians: Double.pi / 2.0
        )
        let calibration = try MetricScale.createFromEllipse(
            frameIndex: 0, center: ImagePoint(x: 200, y: 200),
            perspective: model, referenceLengthM: plateDiameterM
        )

        XCTAssertEqual(model.effectiveVerticalDiameterPx, diameterPx, accuracy: 1e-9)
        XCTAssertEqual(calibration.metersPerPixel, plateDiameterM / diameterPx, accuracy: 1e-12)

        let up = transform(
            point: ImagePoint(x: 200, y: 100),
            origin: ImagePoint(x: 200, y: 200),
            calibration: calibration
        )
        XCTAssertEqual(up.x, 0.0, accuracy: 1e-9)
        XCTAssertEqual(up.y, plateDiameterM, accuracy: 1e-9)

        let side = transform(
            point: ImagePoint(x: 200.0 + diameterPx * cos(yawRad), y: 200),
            origin: ImagePoint(x: 200, y: 200),
            calibration: calibration
        )
        XCTAssertEqual(side.x, plateDiameterM, accuracy: 1e-9)
        XCTAssertEqual(side.y, 0.0, accuracy: 1e-9)
    }

    func testPurePitchPerspectiveUsesForeshortenedVerticalMinorAxis() throws {
        let pitchRad = 25.0 * Double.pi / 180.0
        let diameterPx = 120.0
        let plateDiameterM = 0.45
        let model = try PlanePerspectiveModel(
            majorAxisPx: diameterPx,
            minorAxisPx: diameterPx * cos(pitchRad),
            angleRadians: 0.0
        )
        let calibration = try MetricScale.createFromEllipse(
            frameIndex: 0, center: ImagePoint(x: 200, y: 200),
            perspective: model, referenceLengthM: plateDiameterM
        )

        XCTAssertEqual(model.effectiveVerticalDiameterPx, diameterPx * cos(pitchRad), accuracy: 1e-9)
        let up = transform(
            point: ImagePoint(x: 200, y: 200.0 - diameterPx * cos(pitchRad)),
            origin: ImagePoint(x: 200, y: 200),
            calibration: calibration
        )
        XCTAssertEqual(up.x, 0.0, accuracy: 1e-9)
        XCTAssertEqual(up.y, plateDiameterM, accuracy: 1e-9)
    }

    func testCombinedYawPitchDecouplesShearForBothYawSigns() throws {
        let scalePxPerM = 200.0
        let plateDiameterM = 0.45
        let radiusM = plateDiameterM / 2.0
        let pitchRad = 20.0 * Double.pi / 180.0

        for yawDeg in [30.0, -30.0] {
            let yawRad = yawDeg * Double.pi / 180.0
            let l11 = scalePxPerM * radiusM * cos(yawRad)
            let l21 = -scalePxPerM * radiusM * sin(pitchRad) * sin(yawRad)
            let l22 = scalePxPerM * radiusM * cos(pitchRad)
            let sXX = l11 * l11
            let sXY = l11 * l21
            let sYY = l21 * l21 + l22 * l22
            let traceHalf = 0.5 * (sXX + sYY)
            let disc = hypot(0.5 * (sXX - sYY), sXY)
            let major = 2.0 * sqrt(traceHalf + disc)
            let minor = 2.0 * sqrt(traceHalf - disc)
            let phi = 0.5 * atan2(2.0 * sXY, sXX - sYY)

            let model = try PlanePerspectiveModel(
                majorAxisPx: major, minorAxisPx: minor, angleRadians: phi
            )
            XCTAssertEqual(model.l11, l11, accuracy: 1e-9)
            XCTAssertEqual(model.l21, l21, accuracy: 1e-9)
            XCTAssertEqual(model.l22, l22, accuracy: 1e-9)

            let calibration = try MetricScale.createFromEllipse(
                frameIndex: 0, center: ImagePoint(x: 300, y: 300),
                perspective: model, referenceLengthM: plateDiameterM
            )

            func project(dX: Double, dY: Double) -> ImagePoint {
                ImagePoint(
                    x: 300.0 + scalePxPerM * cos(yawRad) * dX,
                    y: 300.0 - scalePxPerM * sin(pitchRad) * sin(yawRad) * dX
                        - scalePxPerM * cos(pitchRad) * dY
                )
            }

            let horiz = transform(point: project(dX: 0.25, dY: 0), origin: ImagePoint(x: 300, y: 300), calibration: calibration)
            XCTAssertEqual(horiz.x, 0.25, accuracy: 1e-9, "yaw=\(yawDeg) horizontal dX")
            XCTAssertEqual(horiz.y, 0.0, accuracy: 1e-9, "yaw=\(yawDeg) horizontal dY leak")

            let vert = transform(point: project(dX: 0, dY: 1.0), origin: ImagePoint(x: 300, y: 300), calibration: calibration)
            XCTAssertEqual(vert.x, 0.0, accuracy: 1e-9, "yaw=\(yawDeg) vertical dX")
            XCTAssertEqual(vert.y, 1.0, accuracy: 1e-9, "yaw=\(yawDeg) vertical dY")

            let combined = transform(point: project(dX: 0.12, dY: 0.65), origin: ImagePoint(x: 300, y: 300), calibration: calibration)
            XCTAssertEqual(combined.x, 0.12, accuracy: 1e-9, "yaw=\(yawDeg) combined dX")
            XCTAssertEqual(combined.y, 0.65, accuracy: 1e-9, "yaw=\(yawDeg) combined dY")
        }
    }

    func testCircularModelIsAngleIndependentAndMatchesIsotropic() throws {
        let isotropic = try MetricScale.create(
            frameIndex: 2, pointA: ImagePoint(x: 100, y: 200), pointB: ImagePoint(x: 200, y: 200),
            referenceLengthM: 0.45
        )
        for angle in [0.0, 0.4, 1.1, -0.8, Double.pi / 2.0] {
            let elliptical = try MetricScale.createFromEllipse(
                frameIndex: 2, center: ImagePoint(x: 150, y: 200),
                perspective: try PlanePerspectiveModel.circular(diameterPx: 100, angleRadians: angle),
                referenceLengthM: 0.45,
                endpointAngleRadians: angle
            )
            let isoPt = transform(point: ImagePoint(x: 185, y: 123), origin: ImagePoint(x: 150, y: 200), calibration: isotropic)
            let ellPt = transform(point: ImagePoint(x: 185, y: 123), origin: ImagePoint(x: 150, y: 200), calibration: elliptical)
            XCTAssertEqual(isoPt.x, ellPt.x, accuracy: 1e-12)
            XCTAssertEqual(isoPt.y, ellPt.y, accuracy: 1e-12)
            XCTAssertEqual(isotropic.metersPerPixel, elliptical.metersPerPixel, accuracy: 1e-12)
        }
    }

    func testAxisAlignedHalfExtentsOfRotatedEllipse() throws {
        let yawRad = 30.0 * Double.pi / 180.0
        let verticalMajor = try PlanePerspectiveModel(
            majorAxisPx: 100, minorAxisPx: 100 * cos(yawRad), angleRadians: Double.pi / 2.0
        )
        let extents = verticalMajor.axisAlignedHalfExtents()
        XCTAssertEqual(extents.halfWidthPx, 50 * cos(yawRad), accuracy: 1e-9)
        XCTAssertEqual(extents.halfHeightPx, 50, accuracy: 1e-9)

        let circular = try PlanePerspectiveModel.circular(diameterPx: 100, angleRadians: 0.7)
        XCTAssertEqual(circular.axisAlignedHalfExtents().halfWidthPx, 50, accuracy: 1e-12)
        XCTAssertEqual(circular.axisAlignedHalfExtents().halfHeightPx, 50, accuracy: 1e-12)
    }

    func testAnisotropicScalingRoundTripsAndValidatesScales() throws {
        let original = try PlanePerspectiveModel(majorAxisPx: 120, minorAxisPx: 88, angleRadians: 0.55)
        let scaled = try original.scaled(scaleX: 1.5, scaleY: 0.75)
        let roundTrip = try scaled.scaled(scaleX: 1.0 / 1.5, scaleY: 1.0 / 0.75)

        XCTAssertEqual(original.majorAxisPx, roundTrip.majorAxisPx, accuracy: 1e-9)
        XCTAssertEqual(original.minorAxisPx, roundTrip.minorAxisPx, accuracy: 1e-9)
        XCTAssertEqual(original.effectiveVerticalDiameterPx, roundTrip.effectiveVerticalDiameterPx, accuracy: 1e-9)
        XCTAssertEqual(original.effectiveHorizontalDiameterPx, roundTrip.effectiveHorizontalDiameterPx, accuracy: 1e-9)

        for (sx, sy) in [(0.0, 1.0), (1.0, -1.0), (Double.nan, 1.0), (1.0, Double.infinity)] {
            XCTAssertThrowsError(try original.scaled(scaleX: sx, scaleY: sy)) {
                XCTAssertEqual($0 as? MetricCalibrationError, .invalidScale)
            }
        }
    }

    func testPerspectiveModelRejectsInvalidAxesAndAngles() {
        XCTAssertThrowsError(try PlanePerspectiveModel(majorAxisPx: 0, minorAxisPx: 10, angleRadians: 0)) {
            XCTAssertEqual($0 as? MetricCalibrationError, .invalidPerspectiveModel)
        }
        XCTAssertThrowsError(try PlanePerspectiveModel(majorAxisPx: 100, minorAxisPx: 101, angleRadians: 0))
        XCTAssertThrowsError(try PlanePerspectiveModel(majorAxisPx: 100, minorAxisPx: 50, angleRadians: .nan))
        XCTAssertThrowsError(try PlanePerspectiveModel.circular(diameterPx: -5))
    }

    func testMetricCalibrationCodableRoundTripAndFailClosedDecode() throws {
        let calibration = try MetricScale.createFromEllipse(
            frameIndex: 3, center: ImagePoint(x: 200, y: 200),
            perspective: try PlanePerspectiveModel.circular(diameterPx: 120, angleRadians: 0.3),
            referenceLengthM: 0.45
        )
        let data = try JSONEncoder().encode(calibration)
        XCTAssertEqual(try JSONDecoder().decode(MetricCalibration.self, from: data), calibration)

        // A persisted negative scale must not decode into a usable model.
        let invalid = #"{"frameIndex":0,"pointA":{"x":0,"y":0},"pointB":{"x":100,"y":0},"referenceLengthM":0.5,"metersPerPixel":-1}"#
        XCTAssertThrowsError(try JSONDecoder().decode(MetricCalibration.self, from: Data(invalid.utf8)))
    }

    func testProjectedDistanceRejectsDegenerateGeometry() throws {
        let calibration = try MetricScale.create(
            frameIndex: 0, pointA: ImagePoint(x: 0, y: 0), pointB: ImagePoint(x: 100, y: 0),
            referenceLengthM: 1.0
        )
        // Pure perpendicular displacement: zero progress on the axis.
        XCTAssertThrowsError(try MetricScale.projectedDistanceMeters(
            start: ImagePoint(x: 0, y: 0), end: ImagePoint(x: 0, y: 100), calibration: calibration
        )) { XCTAssertEqual($0 as? MetricCalibrationError, .invalidProjectedDistance) }
    }
}
