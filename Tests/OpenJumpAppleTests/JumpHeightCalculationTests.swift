import Foundation
import XCTest
import OpenJumpCore
@testable import OpenJumpApple

final class JumpHeightCalculationTests: XCTestCase {
    private func mark(_ kind: JumpEventKind, _ us: Int64) -> JumpEventMark {
        JumpEventMark(kind: kind, frameIndex: kind == .landing ? 101 : 65, ptsUs: us,
                      previousPtsUs: nil, nextPtsUs: nil)
    }

    private func height(_ value: Double) throws -> SavedMetric {
        try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: value, ordinal: 0)
    }

    func testSpanishFormulaUsesOriginalTimesAndStandardGravity() throws {
        let calculation = try XCTUnwrap(JumpHeightCalculation(
            events: [mark(.takeoff, 1_083_333), mark(.landing, 1_683_333)],
            metrics: [try height(44.129925)], locale: Locale(identifier: "es_ES")
        ))
        XCTAssertEqual(calculation.flightSeconds, "0,600")
        XCTAssertEqual(calculation.timeDifference, "1,683333 s − 1,083333 s")
        XCTAssertEqual(calculation.numerator, "9,80665 × 0,600²")
        XCTAssertEqual(calculation.timeEquation, "t = 1,683333 s − 1,083333 s = 0,600 s")
        XCTAssertEqual(calculation.heightEquation, "h = 9,80665 × 0,600² / 8")
        XCTAssertEqual(calculation.meters, "0,441299 m")
    }

    func testDoesNotSubstituteRoundedMillisecondsOrForeignResults() throws {
        let events = [mark(.takeoff, 200_000), mark(.landing, 783_333)]
        let result = try JumpMath.computeFlight(takeoffUs: 200_000, landingUs: 783_333)
        let metrics = [try height(result.heightCm)]
        let locale = Locale(identifier: "en_US")
        let calculation = try XCTUnwrap(JumpHeightCalculation(events: events, metrics: metrics, locale: locale))
        XCTAssertEqual(calculation.numerator, "9.80665 × 0.583333²")
        XCTAssertEqual(calculation.heightEquation, "h = 9.80665 × 0.583333² / 8")
        XCTAssertNil(JumpHeightCalculation(events: [], metrics: metrics, locale: locale))
        XCTAssertNil(JumpHeightCalculation(events: events, metrics: [try height(10)], locale: locale))
    }
}
