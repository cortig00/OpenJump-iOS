import XCTest
@testable import OpenJumpCore

final class JumpBridgeTests: XCTestCase {
    func testPureSwiftJumpCoreReturnsExpectedMetrics() throws {
        let result = try JumpCore().calculate(startUs: 100_000, takeoffUs: 400_000, landingUs: 900_000)
        XCTAssertEqual(result.heightCm, 30.64578125, accuracy: 1e-10)
        XCTAssertEqual(result.takeoffVelocityMs, 2.4516625, accuracy: 1e-10)
        XCTAssertEqual(result.rsiMod, 1.0215260416666666, accuracy: 1e-10)
        XCTAssertEqual(result.flightTimeMs, 500.0, accuracy: 1e-10)
    }

    func testInvalidMarkersThrowJumpMathInvalidTimes() {
        XCTAssertThrowsError(try JumpCore().calculate(startUs: 100_000, takeoffUs: 400_000, landingUs: 449_999)) { error in
            XCTAssertTrue(error is JumpMath.InvalidTimes)
        }
        XCTAssertThrowsError(try JumpMath.compute(movementStartUs: 400_000, takeoffUs: 400_000, landingUs: 900_000)) { error in
            XCTAssertTrue(error is JumpMath.InvalidTimes)
        }
        XCTAssertThrowsError(try JumpMath.computeFlight(takeoffUs: 500_000, landingUs: 500_000)) { error in
            XCTAssertTrue(error is JumpMath.InvalidTimes)
        }
        XCTAssertThrowsError(try JumpMath.contactTimeSeconds(contactUs: 300_000, takeoffUs: 300_000)) { error in
            XCTAssertTrue(error is JumpMath.InvalidTimes)
        }
    }

    func testComputeFlightAndContactMatchPhysicalModel() throws {
        let flight = try JumpMath.computeFlight(takeoffUs: 1_000_000, landingUs: 1_600_000)
        XCTAssertEqual(flight.flightTimeS, 0.6, accuracy: 1e-12)
        XCTAssertEqual(flight.flightTimeMs, 600.0, accuracy: 1e-10)
        XCTAssertEqual(flight.heightM, 9.80665 * 0.36 / 8.0, accuracy: 1e-12)
        XCTAssertEqual(flight.heightCm, flight.heightM * 100.0, accuracy: 1e-12)
        XCTAssertEqual(flight.takeoffVelocityMS, 9.80665 * 0.6 / 2.0, accuracy: 1e-12)

        let contactS = try JumpMath.contactTimeSeconds(contactUs: 750_000, takeoffUs: 1_000_000)
        XCTAssertEqual(contactS, 0.25, accuracy: 1e-12)
    }
}
