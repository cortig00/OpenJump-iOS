import XCTest
@testable import OpenJumpCore

final class LiveFreePointCalibrationTests: XCTestCase {
    func testReferenceLengthBoundsPresetsAndDefault() {
        XCTAssertEqual(LiveFreePointCalibration.validReferenceLengthCm, 10.0...300.0)
        XCTAssertEqual(LiveFreePointCalibration.defaultReferenceLengthCm, 100.0)
        XCTAssertEqual(LiveFreePointCalibration.presetReferenceLengthsCm, [45.0, 50.0, 100.0])
        XCTAssertTrue(LiveFreePointCalibration.isValidReferenceLengthCm(10.0))
        XCTAssertTrue(LiveFreePointCalibration.isValidReferenceLengthCm(300.0))
        XCTAssertFalse(LiveFreePointCalibration.isValidReferenceLengthCm(9.99))
        XCTAssertFalse(LiveFreePointCalibration.isValidReferenceLengthCm(300.01))
        XCTAssertFalse(LiveFreePointCalibration.isValidReferenceLengthCm(.nan))
        XCTAssertFalse(LiveFreePointCalibration.isValidReferenceLengthCm(.infinity))
    }

    func testTargetClampAndReticleSizing() {
        XCTAssertEqual(
            LiveFreePointCalibration.clampTarget(ImagePoint(x: -20, y: 10_000), width: 640, height: 480),
            ImagePoint(x: 2, y: 477)
        )
        XCTAssertEqual(
            LiveFreePointCalibration.clampTarget(ImagePoint(x: 320, y: 240), width: 640, height: 480),
            ImagePoint(x: 320, y: 240)
        )
        XCTAssertNil(LiveFreePointCalibration.clampTarget(ImagePoint(x: 1, y: 1), width: 4, height: 480))
        XCTAssertNil(LiveFreePointCalibration.clampTarget(ImagePoint(x: .nan, y: 1), width: 640, height: 480))

        XCTAssertEqual(LiveFreePointCalibration.reticleDiameterPx(width: 640, height: 480), 48)
        XCTAssertEqual(LiveFreePointCalibration.reticleDiameterPx(width: 100, height: 80), 20)
        XCTAssertEqual(LiveFreePointCalibration.reticleDiameterPx(width: 2000, height: 1500), 56)
        XCTAssertEqual(LiveFreePointCalibration.reticleDiameterPx(width: 0, height: 0), 20)
    }

    func testPointSeparationAndCalibrationReference() throws {
        let a = ImagePoint(x: 100, y: 100)
        let exactly16 = ImagePoint(x: 116, y: 100)
        let tooClose = ImagePoint(x: 115.9, y: 100)
        XCTAssertNotNil(LiveFreePointCalibration.makeCalibration(pointA: a, pointB: exactly16, referenceLengthCm: 100))
        XCTAssertNil(LiveFreePointCalibration.makeCalibration(pointA: a, pointB: tooClose, referenceLengthCm: 100))
        XCTAssertNil(LiveFreePointCalibration.makeCalibration(pointA: a, pointB: exactly16, referenceLengthCm: 301))
        XCTAssertNil(LiveFreePointCalibration.makeCalibration(pointA: a, pointB: exactly16, referenceLengthCm: 9))
        let cal = try XCTUnwrap(LiveFreePointCalibration.makeCalibration(
            pointA: a, pointB: ImagePoint(x: 300, y: 100), referenceLengthCm: 100
        ))
        XCTAssertEqual(cal.frameIndex, 0)
        XCTAssertEqual(cal.pointA, a)
        XCTAssertEqual(cal.pointB, ImagePoint(x: 300, y: 100))
        XCTAssertEqual(cal.referenceLengthM, 1.0, accuracy: 1e-12)
        XCTAssertEqual(cal.metersPerPixel, 1.0 / 200.0, accuracy: 1e-12)
        XCTAssertNil(cal.perspective)
    }

    func testTapStateMachineAThenBThenTarget() throws {
        let frameW = 640, frameH = 480
        let first = freePointTap(
            ImagePoint(x: 100, y: 100), pointA: nil, pointB: nil,
            frameWidth: frameW, frameHeight: frameH, referenceLengthCm: 100
        )
        guard case .pointA(let a) = first else { return XCTFail("expected point A") }
        XCTAssertEqual(a, ImagePoint(x: 100, y: 100))

        let tooClose = freePointTap(
            ImagePoint(x: 115, y: 100), pointA: a, pointB: nil,
            frameWidth: frameW, frameHeight: frameH, referenceLengthCm: 100
        )
        XCTAssertEqual(tooClose, .tooClose)

        let second = freePointTap(
            ImagePoint(x: 300, y: 100), pointA: a, pointB: nil,
            frameWidth: frameW, frameHeight: frameH, referenceLengthCm: 100
        )
        guard case .pointB(let b) = second else { return XCTFail("expected point B") }
        XCTAssertEqual(b, ImagePoint(x: 300, y: 100))

        let third = freePointTap(
            ImagePoint(x: 1_000, y: -5), pointA: a, pointB: b,
            frameWidth: frameW, frameHeight: frameH, referenceLengthCm: 100
        )
        guard case .target(let center, let calibration, let reticle) = third else {
            return XCTFail("expected target lock")
        }
        XCTAssertEqual(center, ImagePoint(x: 637, y: 2), "third tap clamps into 2...(dimension-3)")
        XCTAssertEqual(reticle, 48)
        XCTAssertEqual(calibration.metersPerPixel, 1.0 / 200.0, accuracy: 1e-12)
        XCTAssertEqual(calibration.pointA, a)
        XCTAssertEqual(calibration.pointB, b)

        // Changing reference length before the third tap scales the calibration.
        let scaled = freePointTap(
            ImagePoint(x: 320, y: 240), pointA: a, pointB: b,
            frameWidth: frameW, frameHeight: frameH, referenceLengthCm: 45
        )
        guard case .target(_, let calibration45, _) = scaled else { return XCTFail("expected target") }
        XCTAssertEqual(calibration45.metersPerPixel, 0.45 / 200.0, accuracy: 1e-12)
    }

    func testTapInvalidFramesAndCoordinates() {
        XCTAssertEqual(
            freePointTap(
                ImagePoint(x: 1, y: 1), pointA: nil, pointB: nil,
                frameWidth: 4, frameHeight: 480, referenceLengthCm: 100
            ),
            .invalid
        )
        XCTAssertEqual(
            freePointTap(
                ImagePoint(x: .nan, y: 1), pointA: nil, pointB: nil,
                frameWidth: 640, frameHeight: 480, referenceLengthCm: 100
            ),
            .invalid
        )
    }

    func testRelockIsOnlyAllowedWhileTrackingIsLost() {
        XCTAssertTrue(LiveFreePointCalibration.canRelockFreePoint(isTracking: true, isLost: true))
        XCTAssertFalse(LiveFreePointCalibration.canRelockFreePoint(isTracking: true, isLost: false))
        XCTAssertFalse(LiveFreePointCalibration.canRelockFreePoint(isTracking: false, isLost: true))
        XCTAssertFalse(LiveFreePointCalibration.canRelockFreePoint(isTracking: false, isLost: false))
    }

    func testCalibrationRebuildsAfterReferenceChange() throws {
        let a = ImagePoint(x: 100, y: 100)
        let b = ImagePoint(x: 300, y: 100)
        let target = ImagePoint(x: 320, y: 240)
        let initial = try XCTUnwrap(LiveFreePointCalibration.makeCalibration(
            pointA: a, pointB: b, referenceLengthCm: 100
        ))
        let target2 = try XCTUnwrap(LiveFreePointCalibration.clampTarget(target, width: 640, height: 480))
        XCTAssertEqual(target2, target)
        let rebuilt = try XCTUnwrap(LiveFreePointCalibration.makeCalibration(
            pointA: a, pointB: b, referenceLengthCm: 45
        ))
        XCTAssertEqual(initial.metersPerPixel, 1.0 / 200.0, accuracy: 1e-12)
        XCTAssertEqual(rebuilt.metersPerPixel, 0.45 / 200.0, accuracy: 1e-12)
    }

    func testABCalibrationDiagnosticsTiersAndAxisAlignment() throws {
        let tooShort = LiveFreePointCalibration.diagnose(
            pointA: ImagePoint(x: 100, y: 100),
            pointB: ImagePoint(x: 105, y: 100),
            referenceLengthM: 1.0,
            frameWidth: 640,
            frameHeight: 480
        )
        XCTAssertEqual(tooShort.precisionTier, .tooShort)
        XCTAssertNil(tooShort.millimetersPerPixel)

        let lowPrecision = LiveFreePointCalibration.diagnose(
            pointA: ImagePoint(x: 100, y: 100),
            pointB: ImagePoint(x: 100, y: 130),
            referenceLengthM: 1.0,
            frameWidth: 640,
            frameHeight: 480
        )
        XCTAssertEqual(lowPrecision.precisionTier, .lowPrecision)
        XCTAssertEqual(lowPrecision.alignment, .vertical)
        XCTAssertTrue(lowPrecision.isAlignedToAxis)
        XCTAssertEqual(try XCTUnwrap(lowPrecision.millimetersPerPixel), 1000.0 / 30.0, accuracy: 1e-9)

        let goodVertical = LiveFreePointCalibration.diagnose(
            pointA: ImagePoint(x: 200, y: 50),
            pointB: ImagePoint(x: 204, y: 250),
            referenceLengthM: 1.0,
            frameWidth: 640,
            frameHeight: 480
        )
        XCTAssertEqual(goodVertical.precisionTier, .good)
        XCTAssertEqual(goodVertical.alignment, .vertical)
        XCTAssertLessThanOrEqual(goodVertical.deviationFromAxisDeg, 2.5)

        let goodHorizontal = LiveFreePointCalibration.diagnose(
            pointA: ImagePoint(x: 100, y: 200),
            pointB: ImagePoint(x: 300, y: 205),
            referenceLengthM: 0.45,
            frameWidth: 640,
            frameHeight: 480
        )
        XCTAssertEqual(goodHorizontal.precisionTier, .good)
        XCTAssertEqual(goodHorizontal.alignment, .horizontal)
        XCTAssertTrue(goodHorizontal.isAlignedToAxis)

        let diagonal = LiveFreePointCalibration.diagnose(
            pointA: ImagePoint(x: 100, y: 100),
            pointB: ImagePoint(x: 250, y: 250),
            referenceLengthM: 1.0,
            frameWidth: 640,
            frameHeight: 480
        )
        XCTAssertEqual(diagonal.precisionTier, .good)
        XCTAssertEqual(diagonal.alignment, .diagonal)
        XCTAssertFalse(diagonal.isAlignedToAxis)
        XCTAssertEqual(diagonal.deviationFromAxisDeg, 45.0, accuracy: 1e-9)
    }

    func testImperialMetricReferenceLengthConversionRoundTrip() {
        for cm in [45.0, 50.0, 100.0, 150.0, 225.5] {
            let inches = LiveFreePointCalibration.displayReferenceValue(cm: cm, isImperial: true)
            let roundTrip = LiveFreePointCalibration.referenceLengthCm(fromDisplayValue: inches, isImperial: true)
            XCTAssertEqual(roundTrip, cm, accuracy: 1e-9)
            XCTAssertEqual(LiveFreePointCalibration.displayReferenceValue(cm: cm, isImperial: false), cm)
            XCTAssertEqual(LiveFreePointCalibration.referenceLengthCm(fromDisplayValue: cm, isImperial: false), cm)
        }
    }
}
