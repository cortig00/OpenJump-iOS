import XCTest
@testable import OpenJumpCore

final class CameraHorizonTests: XCTestCase {
    private let en = Locale(identifier: "en_US")

    func testNormalizesRollIntoMinus180To180() {
        XCTAssertEqual(CameraHorizonLevel.normalizedRoll(0), 0)
        XCTAssertEqual(CameraHorizonLevel.normalizedRoll(359), -1)
        XCTAssertEqual(CameraHorizonLevel.normalizedRoll(360), 0)
        XCTAssertEqual(CameraHorizonLevel.normalizedRoll(-359), 1)
        XCTAssertEqual(CameraHorizonLevel.normalizedRoll(181), -179)
        XCTAssertEqual(CameraHorizonLevel.normalizedRoll(-181), 179)
        XCTAssertEqual(CameraHorizonLevel.normalizedRoll(180), 180)
        XCTAssertNil(CameraHorizonLevel.normalizedRoll(.nan))
        XCTAssertNil(CameraHorizonLevel.normalizedRoll(.infinity))
    }

    func testLevelToleranceAndTiltDirection() {
        XCTAssertTrue(CameraHorizonLevel.isLevel(rollDegrees: 0))
        XCTAssertTrue(CameraHorizonLevel.isLevel(rollDegrees: 2.0))
        XCTAssertTrue(CameraHorizonLevel.isLevel(rollDegrees: -2.0))
        XCTAssertFalse(CameraHorizonLevel.isLevel(rollDegrees: 2.01))
        XCTAssertTrue(CameraHorizonLevel.isLevel(rollDegrees: 359.5))
        XCTAssertFalse(CameraHorizonLevel.isLevel(rollDegrees: 357.0))
        XCTAssertFalse(CameraHorizonLevel.isLevel(rollDegrees: .nan))
        XCTAssertTrue(CameraHorizonLevel.isLevel(rollDegrees: 3.0, toleranceDegrees: 3.0))
        XCTAssertFalse(CameraHorizonLevel.isLevel(rollDegrees: 3.1, toleranceDegrees: 3.0))

        XCTAssertEqual(CameraHorizonLevel.tilt(rollDegrees: 0), .level)
        XCTAssertEqual(CameraHorizonLevel.tilt(rollDegrees: -2), .level)
        XCTAssertEqual(CameraHorizonLevel.tilt(rollDegrees: 5), .right)
        XCTAssertEqual(CameraHorizonLevel.tilt(rollDegrees: -5), .left)
        XCTAssertEqual(CameraHorizonLevel.tilt(rollDegrees: 359), .level)
        XCTAssertEqual(CameraHorizonLevel.tilt(rollDegrees: 355), .left)
        XCTAssertEqual(CameraHorizonLevel.tilt(rollDegrees: .nan), .unknown)
    }

    func testTiltTextFormatsLocalizedTemplates() {
        XCTAssertEqual(
            CameraHorizonLevel.tiltText(
                rollDegrees: 1.5, locale: en,
                levelText: "Level", leftFormat: "%@° left", rightFormat: "%@° right"
            ),
            "Level"
        )
        XCTAssertEqual(
            CameraHorizonLevel.tiltText(
                rollDegrees: -3.24, locale: en,
                levelText: "Level", leftFormat: "%@° left", rightFormat: "%@° right"
            ),
            "3.2° left"
        )
        XCTAssertEqual(
            CameraHorizonLevel.tiltText(
                rollDegrees: 12.6, locale: en,
                levelText: "Level", leftFormat: "%@° left", rightFormat: "%@° right"
            ),
            "13° right"
        )
        XCTAssertEqual(
            CameraHorizonLevel.tiltText(
                rollDegrees: 2.01, locale: en,
                levelText: "Level", leftFormat: "%@° left", rightFormat: "%@° right"
            ),
            "2.01° right"
        )
        XCTAssertEqual(
            CameraHorizonLevel.tiltText(
                rollDegrees: -2.04, locale: en,
                levelText: "Level", leftFormat: "%@° left", rightFormat: "%@° right"
            ),
            "2.04° left"
        )
        XCTAssertNil(CameraHorizonLevel.tiltText(
            rollDegrees: .nan, locale: en,
            levelText: "Level", leftFormat: "%@° left", rightFormat: "%@° right"
        ))
    }
}
