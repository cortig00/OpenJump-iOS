import XCTest
@testable import OpenJumpCore

final class AnglePrecisionGeometryTests: XCTestCase {
    private let geometry = try! VideoPresentationGeometry(width: 100, height: 100)

    func testEdgeSnapMagnetizesOnlyNearEdges() {
        let threshold = AngleEdgeSnap.threshold(geometry: geometry)
        XCTAssertEqual(threshold, 8.0, accuracy: 0.001)
        XCTAssertEqual(AngleEdgeSnap.snap(point: AnglePoint(x: 3, y: 42), geometry: geometry), AnglePoint(x: 0, y: 42))
        XCTAssertEqual(AngleEdgeSnap.snap(point: AnglePoint(x: 40, y: 98), geometry: geometry), AnglePoint(x: 40, y: 99))
        let center = AnglePoint(x: 50, y: 50)
        XCTAssertEqual(AngleEdgeSnap.snap(point: center, geometry: geometry), center)
        // A corner snaps both axes.
        XCTAssertEqual(AngleEdgeSnap.snap(point: AnglePoint(x: 97, y: 2), geometry: geometry), AnglePoint(x: 99, y: 0))
        // Out-of-image input clamps to the nearest edge.
        XCTAssertEqual(AngleEdgeSnap.snap(point: AnglePoint(x: -20, y: 140), geometry: geometry), AnglePoint(x: 0, y: 99))
        // Threshold can be disabled by passing 0.
        XCTAssertEqual(AngleEdgeSnap.snap(point: AnglePoint(x: 3, y: 42), geometry: geometry, threshold: 0), AnglePoint(x: 3, y: 42))
    }

    func testReferenceEndpointHorizontalVerticalAndReuse() throws {
        let b = AnglePoint(x: 20, y: 20)
        let a = AnglePoint(x: 20, y: 40)
        let horizontal = try XCTUnwrap(AngleReferenceGeometry.endpoint(
            a: a, b: b, horizontal: true, geometry: geometry
        ))
        XCTAssertEqual(horizontal.y, 20, accuracy: 0.001)
        XCTAssertEqual(horizontal.x, 49.7, accuracy: 0.001)

        let vertical = try XCTUnwrap(AngleReferenceGeometry.endpoint(
            a: a, b: b, horizontal: false, geometry: geometry
        ))
        XCTAssertEqual(vertical.x, 20, accuracy: 0.001)
        XCTAssertEqual(vertical.y, 49.7, accuracy: 0.001)

        let reuse = AngleMarkers(
            a: AnglePoint(x: 1, y: 1),
            b: AnglePoint(x: 10, y: 10),
            c: AnglePoint(x: 10, y: 20)
        )
        let reused = try XCTUnwrap(AngleReferenceGeometry.endpoint(
            a: a, b: b, horizontal: false, reuse: reuse, geometry: geometry
        ))
        XCTAssertEqual(reused.x, 20, accuracy: 0.001)
        XCTAssertEqual(reused.y, 49.7, accuracy: 0.001)
    }

    func testReferenceEndpointRejectsDegenerateInputs() {
        let b = AnglePoint(x: 20, y: 20)
        XCTAssertNil(AngleReferenceGeometry.endpoint(
            a: b, b: b, horizontal: true, geometry: geometry
        ))
        XCTAssertNil(AngleReferenceGeometry.endpoint(
            a: AnglePoint(x: 20, y: 40), b: b, horizontal: true,
            reuse: AngleMarkers(
                a: AnglePoint(x: 1, y: 1), b: AnglePoint(x: 5, y: 5), c: AnglePoint(x: 5, y: 5)
            ),
            geometry: geometry
        ))
    }

    func testComparisonDeltaIsBaselineMinusOtherAndUsesDisplayedRounding() {
        // Selected 120°, other 130° -> −10°, not +10°.
        XCTAssertEqual(AngleComparisonMath.delta(baselineDegrees: 120, otherDegrees: 130), -10)
        XCTAssertEqual(AngleComparisonMath.delta(baselineDegrees: 130, otherDegrees: 120), 10)
        // 10.04 displays as 10.0°, 10.06 displays as 10.1° -> −0.1°, not 0°.
        XCTAssertEqual(AngleComparisonMath.roundedDisplayDegrees(10.04), 10.0)
        XCTAssertEqual(AngleComparisonMath.roundedDisplayDegrees(10.06), 10.1)
        XCTAssertEqual(AngleComparisonMath.delta(baselineDegrees: 10.04, otherDegrees: 10.06), -0.1)
        XCTAssertNil(AngleComparisonMath.roundedDisplayDegrees(.nan))
        XCTAssertNil(AngleComparisonMath.delta(baselineDegrees: .infinity, otherDegrees: 10))
    }
}
