import XCTest
@testable import OpenJumpCore

/// Port of `HorizontalJumpMeasurementTest.kt` onto the Slice 2B core API.
final class HorizontalJumpMeasurementTests: XCTestCase {
    private func calibrated(
        _ a: ImagePoint,
        _ b: ImagePoint,
        _ lengthM: Double
    ) throws -> HorizontalJumpDraft {
        try HorizontalJumpDraft()
            .markCalibrationPoint(point: a, frameIndex: 0)
            .markCalibrationPoint(point: b, frameIndex: 0)
            .confirmCalibration(referenceLengthM: lengthM)
    }

    func testProjectsJumpOntoCalibrationAxisAndIgnoresPerpendicularOffset() throws {
        let draft = try calibrated(ImagePoint(x: 0, y: 0), ImagePoint(x: 100, y: 0), 0.5)
            .markNextPoint(point: ImagePoint(x: 10, y: 30), frameIndex: 2, ptsUs: 100_000)
            .markNextPoint(point: ImagePoint(x: 496, y: 80), frameIndex: 20, ptsUs: 700_000)

        XCTAssertEqual(try draft.distanceMeters(), 2.43, accuracy: 1e-9)
        XCTAssertEqual(try draft.distanceCentimeters(), 243, accuracy: 1e-7)
        XCTAssertNil(draft.validationError())
        XCTAssertEqual(draft.stage, .complete)
    }

    func testProjectionIsPositiveWhenJumpRunsOppositeToAB() throws {
        let draft = try calibrated(ImagePoint(x: 100, y: 0), ImagePoint(x: 0, y: 0), 1.0)
            .markNextPoint(point: ImagePoint(x: 300, y: 10), frameIndex: 1, ptsUs: 100)
            .markNextPoint(point: ImagePoint(x: 57, y: 80), frameIndex: 2, ptsUs: 200)

        XCTAssertEqual(try draft.distanceMeters(), 2.43, accuracy: 1e-9)
    }

    func testLandingMustFollowStartAndHaveProgressOnCalibratedAxis() throws {
        let unordered = try calibrated(ImagePoint(x: 0, y: 0), ImagePoint(x: 100, y: 0), 1.0)
            .markNextPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 5, ptsUs: 500)
            .markNextPoint(point: ImagePoint(x: 100, y: 0), frameIndex: 4, ptsUs: 400)
        let perpendicular = try calibrated(ImagePoint(x: 0, y: 0), ImagePoint(x: 100, y: 0), 1.0)
            .markNextPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 1, ptsUs: 100)
            .markNextPoint(point: ImagePoint(x: 0, y: 100), frameIndex: 2, ptsUs: 200)

        XCTAssertEqual(unordered.validationIssue(), .eventOrder)
        XCTAssertEqual(unordered.validationError(), "El aterrizaje debe estar después de la salida.")
        XCTAssertEqual(perpendicular.validationIssue(), .geometry)
        XCTAssertThrowsError(try perpendicular.distanceMeters())
    }

    func testValidationIssuesDescribeEachIncompleteStage() throws {
        let empty = HorizontalJumpDraft()
        let pointA = try empty.markCalibrationPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 0)
        let calibratedDraft = try pointA
            .markCalibrationPoint(point: ImagePoint(x: 100, y: 0), frameIndex: 0)
            .confirmCalibration(referenceLengthM: 1.0)
        let started = try calibratedDraft.markNextPoint(
            point: ImagePoint(x: 0, y: 0), frameIndex: 1, ptsUs: 100
        )

        XCTAssertEqual(empty.validationIssue(), .calibration)
        XCTAssertEqual(pointA.validationIssue(), .calibration)
        XCTAssertEqual(calibratedDraft.validationIssue(), .startPoint)
        XCTAssertEqual(started.validationIssue(), .landingHeel)
        XCTAssertEqual(empty.stage, .calibration)
        XCTAssertEqual(calibratedDraft.stage, .startPoint)
        XCTAssertEqual(started.stage, .landingHeel)
    }

    func testNewCalibrationFrameResetsPreviousPoints() throws {
        let firstPoint = try HorizontalJumpDraft().markCalibrationPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 2)
        let reset = try firstPoint.markCalibrationPoint(point: ImagePoint(x: 10, y: 10), frameIndex: 3)

        XCTAssertEqual(reset.calibrationPointA, ImagePoint(x: 10, y: 10))
        XCTAssertEqual(reset.calibrationFrameIndex, 3)
        XCTAssertNil(reset.calibrationPointB)
    }

    func testRecalibrationClearsCalibrationAndJumpMarks() throws {
        let complete = try calibrated(ImagePoint(x: 0, y: 0), ImagePoint(x: 100, y: 0), 1.0)
            .markNextPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 2, ptsUs: 100_000)
            .markNextPoint(point: ImagePoint(x: 200, y: 0), frameIndex: 20, ptsUs: 700_000)
        XCTAssertEqual(complete.stage, .complete)

        // Re-marking a calibration point resets calibration and both marks.
        let restarted = try complete.markCalibrationPoint(point: ImagePoint(x: 5, y: 5), frameIndex: 0)
        XCTAssertEqual(restarted.stage, .calibration)
        XCTAssertNil(restarted.calibration)
        XCTAssertNil(restarted.startPoint)
        XCTAssertNil(restarted.landingHeel)
        XCTAssertEqual(restarted.calibrationPointA, ImagePoint(x: 5, y: 5))
        XCTAssertNil(restarted.calibrationPointB)
    }

    func testMovingCalibrationAndJumpMarkersKeepsFramesAndSiblings() throws {
        let unconfirmed = try HorizontalJumpDraft()
            .markCalibrationPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 1)
            .markCalibrationPoint(point: ImagePoint(x: 100, y: 0), frameIndex: 1)
            .moveCalibrationPoint(isPointA: true, point: ImagePoint(x: 10, y: 2))
            .moveCalibrationPoint(isPointA: false, point: ImagePoint(x: 210, y: 2))
        XCTAssertEqual(unconfirmed.calibrationPointA, ImagePoint(x: 10, y: 2))
        XCTAssertEqual(unconfirmed.calibrationPointB, ImagePoint(x: 210, y: 2))
        XCTAssertEqual(unconfirmed.calibrationFrameIndex, 1)

        let complete = try unconfirmed
            .confirmCalibration(referenceLengthM: 1.0)
            .markNextPoint(point: ImagePoint(x: 10, y: 0), frameIndex: 5, ptsUs: 100_000)
            .markNextPoint(point: ImagePoint(x: 410, y: 0), frameIndex: 40, ptsUs: 600_000)
            .moveStartPoint(point: ImagePoint(x: 20, y: 0))
            .moveLandingHeel(point: ImagePoint(x: 520, y: 0))

        XCTAssertEqual(complete.startPoint?.frameIndex, 5)
        XCTAssertEqual(complete.startPoint?.ptsUs, 100_000)
        XCTAssertEqual(complete.landingHeel?.frameIndex, 40)
        XCTAssertEqual(complete.landingHeel?.ptsUs, 600_000)
        XCTAssertEqual(try complete.distanceMeters(), 2.5, accuracy: 1e-9)
    }

    func testFlightTimeMeanVelocityAndShortReferenceWarningObeyBounds() throws {
        let plausible = try calibrated(ImagePoint(x: 0, y: 0), ImagePoint(x: 200, y: 0), 1.0)
            .markNextPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 2, ptsUs: 100_000)
            .markNextPoint(point: ImagePoint(x: 480, y: 0), frameIndex: 62, ptsUs: 700_000)
        XCTAssertEqual(plausible.flightTimeMsOrNull() ?? .nan, 600, accuracy: 1e-9)
        XCTAssertEqual(plausible.meanHorizontalVelocityMpsOrNull() ?? .nan, 4.0, accuracy: 1e-9)
        XCTAssertFalse(plausible.isReferenceShortWarning)

        let shortRef = try calibrated(ImagePoint(x: 0, y: 0), ImagePoint(x: 100, y: 0), 0.5)
            .markNextPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 2, ptsUs: 100_000)
            .markNextPoint(point: ImagePoint(x: 500, y: 0), frameIndex: 62, ptsUs: 700_000)
        XCTAssertTrue(shortRef.isReferenceShortWarning)

        let tooLongDelay = try calibrated(ImagePoint(x: 0, y: 0), ImagePoint(x: 200, y: 0), 1.0)
            .markNextPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 1, ptsUs: 100_000)
            .markNextPoint(point: ImagePoint(x: 480, y: 0), frameIndex: 300, ptsUs: 3_100_000)
        XCTAssertNil(tooLongDelay.flightTimeMsOrNull())
        XCTAssertNil(tooLongDelay.meanHorizontalVelocityMpsOrNull())
    }

    func testTransitionsFailClosedOnMissingCalibrationAndInvalidFrames() throws {
        // Confirming without both points.
        XCTAssertThrowsError(try HorizontalJumpDraft().confirmCalibration(referenceLengthM: 1.0)) {
            XCTAssertEqual($0 as? HorizontalJumpError, .calibrationPointsMissing)
        }
        // Marking jump points before calibration is confirmed.
        XCTAssertThrowsError(try HorizontalJumpDraft().markNextPoint(
            point: ImagePoint(x: 0, y: 0), frameIndex: 0, ptsUs: 0
        )) { XCTAssertEqual($0 as? HorizontalJumpError, .calibrationIncomplete) }
        // Negative frames fail closed everywhere.
        XCTAssertThrowsError(try HorizontalJumpDraft().markCalibrationPoint(
            point: ImagePoint(x: 0, y: 0), frameIndex: -1
        )) { XCTAssertEqual($0 as? HorizontalJumpError, .invalidFrameIndex) }
        let ready = try calibrated(ImagePoint(x: 0, y: 0), ImagePoint(x: 100, y: 0), 1.0)
        XCTAssertThrowsError(try ready.markNextPoint(
            point: ImagePoint(x: 0, y: 0), frameIndex: -2, ptsUs: 0
        )) { XCTAssertEqual($0 as? HorizontalJumpError, .invalidFrameIndex) }
        // A completed measurement accepts no further marks.
        let complete = try ready
            .markNextPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 1, ptsUs: 100)
            .markNextPoint(point: ImagePoint(x: 100, y: 0), frameIndex: 2, ptsUs: 200)
        XCTAssertThrowsError(try complete.markNextPoint(
            point: ImagePoint(x: 0, y: 0), frameIndex: 3, ptsUs: 300
        )) { XCTAssertEqual($0 as? HorizontalJumpError, .measurementComplete) }
        // Too-close calibration points surface the typed scale error.
        let close = try HorizontalJumpDraft()
            .markCalibrationPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 0)
            .markCalibrationPoint(point: ImagePoint(x: 3, y: 0), frameIndex: 0)
        XCTAssertThrowsError(try close.confirmCalibration(referenceLengthM: 1.0)) {
            XCTAssertEqual($0 as? MetricCalibrationError, .referenceTooClose)
        }
    }

    func testClearOperationsResetDownstreamState() throws {
        let complete = try calibrated(ImagePoint(x: 0, y: 0), ImagePoint(x: 100, y: 0), 1.0)
            .markNextPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 1, ptsUs: 100)
            .markNextPoint(point: ImagePoint(x: 100, y: 0), frameIndex: 2, ptsUs: 200)

        let noLanding = complete.clearLandingHeel()
        XCTAssertEqual(noLanding.stage, .landingHeel)
        XCTAssertNotNil(noLanding.startPoint)

        let noStart = complete.clearStartPoint()
        XCTAssertEqual(noStart.stage, .startPoint)
        XCTAssertNil(noStart.landingHeel)

        XCTAssertEqual(complete.clearCalibration(), HorizontalJumpDraft())
    }
}
