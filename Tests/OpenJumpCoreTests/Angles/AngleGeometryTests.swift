import XCTest
@testable import OpenJumpCore

/// Port of `AngleGeometryTest.kt`: B is the vertex, unrounded interior angle.
final class AngleGeometryTests: XCTestCase {
    private func p(_ x: Double, _ y: Double) -> AnglePoint { AnglePoint(x: x, y: y) }

    private func measured(_ a: AnglePoint, _ b: AnglePoint, _ c: AnglePoint) -> Double {
        switch AngleGeometry.measure(a: a, b: b, c: c) {
        case .measured(let degrees): return degrees
        case .invalid(let reason): XCTFail("expected measurable, got invalid \(reason)"); return .nan
        }
    }

    private func invalidReason(_ a: AnglePoint, _ b: AnglePoint, _ c: AnglePoint) -> AngleInvalidReason {
        switch AngleGeometry.measure(a: a, b: b, c: c) {
        case .invalid(let reason): return reason
        case .measured(let degrees): XCTFail("expected invalid, got \(degrees)"); return .nonFinitePoint
        }
    }

    func testReferenceAngles() {
        XCTAssertEqual(measured(p(10, 0), p(0, 0), p(5, 0)), 0.0, accuracy: 1e-12)
        XCTAssertEqual(measured(p(1, 0), p(0, 0), p(1, 1)), 45.0, accuracy: 1e-12)
        XCTAssertEqual(measured(p(1, 0), p(0, 0), p(0, 1)), 90.0, accuracy: 1e-12)
        XCTAssertEqual(measured(p(0, -3), p(0, 0), p(3, 0)), 90.0, accuracy: 1e-12)
        XCTAssertEqual(measured(p(4, 5), p(4, 1), p(8, 1)), 90.0, accuracy: 1e-12)
        XCTAssertEqual(measured(p(1, 0), p(0, 0), p(-1, 1)), 135.0, accuracy: 1e-12)
        XCTAssertEqual(measured(p(1, 0), p(0, 0), p(-1, 0)), 180.0, accuracy: 0.0)
        // The core does not round to one decimal.
        XCTAssertEqual(measured(p(1, 0), p(0, 0), p(1, 0.5)), 26.56505117707799, accuracy: 1e-12)
        XCTAssertEqual(measured(p(1, 0), p(0, 0), p(1, 0.25)), 14.036243467926477, accuracy: 1e-12)
    }

    func testEqualAAndCGivesZeroDegrees() {
        let result = AngleGeometry.measure(markers: AngleMarkers(a: p(5, 5), b: p(1, 1), c: p(5, 5)))
        guard case .measured(let degrees) = result else { return XCTFail("expected measured, got \(result)") }
        XCTAssertEqual(degrees, 0.0, accuracy: 0.0)
    }

    func testCoincidentVertexIsInvalidNeverZero() {
        XCTAssertEqual(invalidReason(p(2, 3), p(2, 3), p(9, 9)), .coincidentVertex)
        XCTAssertEqual(invalidReason(p(9, 9), p(2, 3), p(2, 3)), .coincidentVertex)
        XCTAssertEqual(invalidReason(p(-0.0, -0.0), p(0.0, 0.0), p(4, 4)), .coincidentVertex)
    }

    func testNonFiniteCoordinatesAreInvalid() {
        let cases: [AngleInvalidReason] = [
            invalidReason(p(.nan, 0), p(0, 0), p(1, 1)),
            invalidReason(p(0, .nan), p(0, 0), p(1, 1)),
            invalidReason(p(1, 0), p(.infinity, 0), p(1, 1)),
            invalidReason(p(1, 0), p(0, -Double.infinity), p(1, 1)),
            invalidReason(p(1, 0), p(0, 0), p(.nan, 1)),
            invalidReason(p(1, 0), p(0, 0), p(1, .infinity)),
        ]
        XCTAssertTrue(cases.allSatisfy { $0 == .nonFinitePoint })
    }

    func testOverflowingDifferencesAndLengthsAreInvalid() {
        XCTAssertEqual(
            invalidReason(p(1.7e308, 0), p(-1.7e308, 0), p(1, 1)),
            .vectorOutOfRange
        )
        XCTAssertEqual(
            invalidReason(p(1.7e308, 1.7e308), p(0, 0), p(1, 0)),
            .vectorOutOfRange
        )
    }

    func testNearlyStraightAndNearlyZeroKeepDeviation() {
        let nearlyStraight = measured(p(1, 0), p(0, 0), p(-1, 1e-9))
        XCTAssertLessThan(nearlyStraight, 180.0)
        XCTAssertEqual(nearlyStraight, 180.0, accuracy: 1e-6)

        let nearlyZero = measured(p(1, 0), p(0, 0), p(1, 1e-12))
        XCTAssertGreaterThan(nearlyZero, 0.0)
        XCTAssertEqual(nearlyZero, 0.0, accuracy: 1e-9)
        XCTAssertTrue(nearlyZero.isFinite)
    }

    func testExtremeMagnitudesKeepCorrectAngle() {
        XCTAssertEqual(measured(p(1e-300, 0), p(0, 0), p(0, 1e-300)), 90.0, accuracy: 1e-12)
        XCTAssertEqual(measured(p(1e300, 0), p(0, 0), p(0, 1e300)), 90.0, accuracy: 1e-12)
    }

    func testTranslationUniformScaleAndSwapInvariance() {
        let base = measured(p(1, 0), p(0, 0), p(1, 1))
        XCTAssertEqual(base, 45.0, accuracy: 1e-12)
        XCTAssertEqual(measured(p(1 + 12345.5, -987.25), p(12345.5, -987.25), p(1 + 12345.5, 1 - 987.25)), base, accuracy: 1e-9)
        XCTAssertEqual(measured(p(2.5, 0), p(0, 0), p(2.5, 2.5)), base, accuracy: 1e-12)
        XCTAssertEqual(measured(p(0.001, 0), p(0, 0), p(0.001, 0.001)), base, accuracy: 1e-12)

        let straight = measured(p(1, 0), p(0, 0), p(-1, 1))
        XCTAssertEqual(straight, 135.0, accuracy: 1e-12)
        XCTAssertEqual(measured(p(-1, 1), p(0, 0), p(1, 0)), straight, accuracy: 0.0)
    }

    func testNonUniformScaleChangesAngle() {
        let degrees = measured(p(2, 0), p(0, 0), p(2, 0.5))
        XCTAssertEqual(degrees, 14.036243467926477, accuracy: 1e-12)
        XCTAssertNotEqual(degrees, 45.0, accuracy: 1.0)
    }

    func testMarkersModelIsReusableAndOverloadEquivalent() {
        let right = AngleMarkers(a: p(1, 0), b: p(0, 0), c: p(0, 1))
        let acute = AngleMarkers(a: p(1, 0), b: p(0, 0), c: p(1, 1))
        XCTAssertNotEqual(right, acute)
        XCTAssertEqual(measured(right.a, right.b, right.c), 90.0, accuracy: 1e-12)
        XCTAssertEqual(measured(acute.a, acute.b, acute.c), 45.0, accuracy: 1e-12)
        XCTAssertEqual(measured(right.a, right.b, right.c), 90.0, accuracy: 0.0)
        XCTAssertEqual(AngleGeometry.measure(markers: right), AngleGeometry.measure(a: right.a, b: right.b, c: right.c))
    }

    func testMeasuredAnglesAreAlwaysFiniteAndInRange() {
        let samples = [
            measured(p(1, 0), p(0, 0), p(1, 0)),
            measured(p(1, 0), p(0, 0), p(-1, 0)),
            measured(p(3, 4), p(-7, 2), p(0.5, -9)),
        ]
        XCTAssertTrue(samples.allSatisfy { $0.isFinite && $0 >= 0.0 && $0 <= 180.0 })
    }
}
