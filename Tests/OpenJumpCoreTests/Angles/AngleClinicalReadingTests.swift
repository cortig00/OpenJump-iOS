import XCTest
@testable import OpenJumpCore

/// Port of `AngleClinicalReadingTest.kt`.
final class AngleClinicalReadingTests: XCTestCase {
    private func triangleWithInterior(degrees: Double, markersA: AnglePoint? = nil) -> AngleMarkers {
        let b = AnglePoint(x: 200, y: 200)
        let a = markersA ?? AnglePoint(x: 300, y: 200)
        let rad = degrees * Double.pi / 180.0
        let c = AnglePoint(x: 200.0 + 100.0 * cos(rad), y: 200.0 - 100.0 * sin(rad))
        return AngleMarkers(a: a, b: b, c: c)
    }

    private func measuredDegrees(_ markers: AngleMarkers) -> Double {
        switch AngleGeometry.measure(markers: markers) {
        case .measured(let degrees): return degrees
        case .invalid(let reason): XCTFail("expected measurable, got \(reason)"); return .nan
        }
    }

    func testDirectSupplementaryAnd90OffsetFormulas() {
        let shoulder = AngleClinicalMath.evaluate(markers: triangleWithInterior(degrees: 160), rawInteriorDegrees: 160, formula: .direct)
        XCTAssertEqual(shoulder.displayDegrees, 160.0, accuracy: 1e-6)
        XCTAssertEqual(shoulder.mobilityValue, 160.0, accuracy: 1e-6)
        XCTAssertEqual(shoulder.qualifier, .none)

        for (raw, expected) in [(48.0, 132.0), (65.0, 115.0), (38.0, 142.0), (160.0, 20.0), (53.0, 127.0)] {
            XCTAssertEqual(
                AngleClinicalMath.evaluate(markers: triangleWithInterior(degrees: raw), rawInteriorDegrees: raw, formula: .supplementary180).mobilityValue,
                expected, accuracy: 1e-6
            )
        }
        XCTAssertEqual(
            AngleClinicalMath.evaluate(markers: triangleWithInterior(degrees: 136), rawInteriorDegrees: 136, formula: .excessOver90FromC).mobilityValue,
            46.0, accuracy: 1e-6
        )
        XCTAssertEqual(
            AngleClinicalMath.evaluate(markers: triangleWithInterior(degrees: 82), rawInteriorDegrees: 82, formula: .excessOver90FromC).mobilityValue,
            0.0, accuracy: 1e-6
        )
        XCTAssertEqual(
            AngleClinicalMath.evaluate(markers: triangleWithInterior(degrees: 136), rawInteriorDegrees: 136, formula: .excessOver90).mobilityValue,
            46.0, accuracy: 1e-6
        )
        XCTAssertEqual(
            AngleClinicalMath.evaluate(markers: triangleWithInterior(degrees: 124), rawInteriorDegrees: 124, formula: .excessOver90).mobilityValue,
            34.0, accuracy: 1e-6
        )
        XCTAssertEqual(
            AngleClinicalMath.evaluate(markers: triangleWithInterior(degrees: 60), rawInteriorDegrees: 60, formula: .deficitBelow90).mobilityValue,
            30.0, accuracy: 1e-6
        )
        XCTAssertEqual(
            AngleClinicalMath.evaluate(markers: triangleWithInterior(degrees: 95), rawInteriorDegrees: 95, formula: .deficitBelow90).mobilityValue,
            0.0, accuracy: 1e-6
        )
    }

    func testKneeExtensionDeficitVsHyperextensionBothOrientations() {
        let deficitRight = AngleMarkers(
            a: AnglePoint(x: 100, y: 200), b: AnglePoint(x: 200, y: 185), c: AnglePoint(x: 300, y: 200)
        )
        let rawDeficit = measuredDegrees(deficitRight)
        let resDeficitR = AngleClinicalMath.evaluate(markers: deficitRight, rawInteriorDegrees: rawDeficit, formula: .kneeExtensionSigned)
        XCTAssertEqual(resDeficitR.qualifier, .none)
        XCTAssertGreaterThan(resDeficitR.displayDegrees, 10.0)
        XCTAssertEqual(resDeficitR.displayDegrees, resDeficitR.mobilityValue, accuracy: 1e-6)

        let hyperRight = AngleMarkers(
            a: AnglePoint(x: 100, y: 200), b: AnglePoint(x: 200, y: 215), c: AnglePoint(x: 300, y: 200)
        )
        let rawHyper = measuredDegrees(hyperRight)
        let resHyperR = AngleClinicalMath.evaluate(markers: hyperRight, rawInteriorDegrees: rawHyper, formula: .kneeExtensionSigned)
        XCTAssertEqual(resHyperR.qualifier, .hyperextension)
        XCTAssertLessThan(resHyperR.displayDegrees, -10.0)
        XCTAssertEqual(resHyperR.mobilityValue, 0.0, accuracy: 1e-6)

        let deficitLeft = AngleMarkers(
            a: AnglePoint(x: 300, y: 200), b: AnglePoint(x: 200, y: 185), c: AnglePoint(x: 100, y: 200)
        )
        let resDeficitL = AngleClinicalMath.evaluate(markers: deficitLeft, rawInteriorDegrees: rawDeficit, formula: .kneeExtensionSigned)
        XCTAssertEqual(resDeficitL.qualifier, .none)
        XCTAssertEqual(resDeficitL.displayDegrees, resDeficitR.displayDegrees, accuracy: 1e-6)

        let hyperLeft = AngleMarkers(
            a: AnglePoint(x: 300, y: 200), b: AnglePoint(x: 200, y: 215), c: AnglePoint(x: 100, y: 200)
        )
        let resHyperL = AngleClinicalMath.evaluate(markers: hyperLeft, rawInteriorDegrees: rawHyper, formula: .kneeExtensionSigned)
        XCTAssertEqual(resHyperL.qualifier, .hyperextension)
        XCTAssertEqual(resHyperL.displayDegrees, resHyperR.displayDegrees, accuracy: 1e-6)
        XCTAssertEqual(resHyperL.mobilityValue, 0.0, accuracy: 1e-6)
    }

    func testModifiedThomasSignedBothOrientationsAndFlippedA() {
        func check(_ markers: AngleMarkers, qualifier: AngleClinicalQualifier, display: Double, mobility: Double) {
            let raw = measuredDegrees(markers)
            let result = AngleClinicalMath.evaluate(markers: markers, rawInteriorDegrees: raw, formula: .modifiedThomasSigned)
            XCTAssertEqual(result.qualifier, qualifier)
            XCTAssertEqual(result.displayDegrees, display, accuracy: 0.05)
            XCTAssertEqual(result.mobilityValue, mobility, accuracy: 0.05)
        }
        check(
            AngleMarkers(a: AnglePoint(x: 400, y: 200), b: AnglePoint(x: 200, y: 200), c: AnglePoint(x: 300, y: 173.205)),
            qualifier: .aboveHorizontal, display: 15.0, mobility: 15.0
        )
        check(
            AngleMarkers(a: AnglePoint(x: 400, y: 200), b: AnglePoint(x: 200, y: 200), c: AnglePoint(x: 300, y: 217.633)),
            qualifier: .belowHorizontal, display: -10.0, mobility: 0.0
        )
        check(
            AngleMarkers(a: AnglePoint(x: 100, y: 200), b: AnglePoint(x: 300, y: 200), c: AnglePoint(x: 200, y: 173.205)),
            qualifier: .aboveHorizontal, display: 15.0, mobility: 15.0
        )
        check(
            AngleMarkers(a: AnglePoint(x: 100, y: 200), b: AnglePoint(x: 300, y: 200), c: AnglePoint(x: 200, y: 217.633)),
            qualifier: .belowHorizontal, display: -10.0, mobility: 0.0
        )
        // A placed toward the head: magnitude stays acute (+15, not 165).
        check(
            AngleMarkers(a: AnglePoint(x: 100, y: 200), b: AnglePoint(x: 300, y: 200), c: AnglePoint(x: 400, y: 173.205)),
            qualifier: .aboveHorizontal, display: 15.0, mobility: 15.0
        )
    }

    func testAutoAxisPlacementAndAlignment() throws {
        let downB = AnglePoint(x: 500, y: 300)
        let downA = try XCTUnwrap(AngleClinicalMath.computeAutoAxisPoint(
            axis: .verticalDown, vertexB: downB, referenceC: AnglePoint(x: 550, y: 420),
            imageWidth: 1080, imageHeight: 1920
        ))
        XCTAssertEqual(downA.x, downB.x, accuracy: 1e-6)
        XCTAssertGreaterThan(downA.y, downB.y + 30.0)
        XCTAssertTrue(AngleClinicalMath.isAlignedWithAutoAxis(pointA: downA, vertexB: downB, axis: .verticalDown))
        XCTAssertFalse(AngleClinicalMath.isAlignedWithAutoAxis(
            pointA: AnglePoint(x: downB.x + 20, y: downB.y + 100), vertexB: downB, axis: .verticalDown
        ))

        let upB = AnglePoint(x: 400, y: 500)
        let upA = try XCTUnwrap(AngleClinicalMath.computeAutoAxisPoint(
            axis: .verticalUp, vertexB: upB, referenceC: nil, imageWidth: 1080, imageHeight: 1920
        ))
        XCTAssertEqual(upA.x, upB.x, accuracy: 1e-6)
        XCTAssertLessThan(upA.y, upB.y - 30.0)
        XCTAssertTrue(AngleClinicalMath.isAlignedWithAutoAxis(pointA: upA, vertexB: upB, axis: .verticalUp))

        let thomasB = AnglePoint(x: 400, y: 600)
        let thomasA = try XCTUnwrap(AngleClinicalMath.computeAutoAxisPoint(
            axis: .horizontalTowardC, vertexB: thomasB, referenceC: AnglePoint(x: 260, y: 620),
            imageWidth: 1080, imageHeight: 1920
        ))
        XCTAssertEqual(thomasA.y, thomasB.y, accuracy: 1e-6)
        XCTAssertLessThan(thomasA.x, thomasB.x - 30.0)
        XCTAssertTrue(AngleClinicalMath.isAlignedWithAutoAxis(pointA: thomasA, vertexB: thomasB, axis: .horizontalTowardC))

        // Border clamping keeps A inside the image with a >=24px arm, and
        // returns nil when the axis direction has no room near an edge.
        let nearBottom = AnglePoint(x: 500, y: 1880)
        let nearBottomA = try XCTUnwrap(AngleClinicalMath.computeAutoAxisPoint(
            axis: .verticalDown, vertexB: nearBottom, referenceC: nil, imageWidth: 1080, imageHeight: 1920
        ))
        XCTAssertNotEqual(nearBottom, nearBottomA)
        XCTAssertLessThanOrEqual(nearBottomA.y, 1919.0)
        XCTAssertGreaterThanOrEqual(
            hypot(nearBottomA.x - nearBottom.x, nearBottomA.y - nearBottom.y), 24.0
        )
        XCTAssertNil(AngleClinicalMath.computeAutoAxisPoint(
            axis: .verticalDown, vertexB: AnglePoint(x: 500, y: 1915), referenceC: nil,
            imageWidth: 1080, imageHeight: 1920
        ))
        XCTAssertNil(AngleClinicalMath.computeAutoAxisPoint(
            axis: .verticalUp, vertexB: AnglePoint(x: 500, y: 10), referenceC: nil,
            imageWidth: 1080, imageHeight: 1920
        ))
        XCTAssertNil(AngleClinicalMath.computeAutoAxisPoint(
            axis: .horizontalTowardC, vertexB: AnglePoint(x: 5, y: 600),
            referenceC: AnglePoint(x: 0, y: 600), imageWidth: 1080, imageHeight: 1920
        ))
        XCTAssertNil(AngleClinicalMath.computeAutoAxisPoint(
            axis: .none, vertexB: downB, referenceC: nil, imageWidth: 1080, imageHeight: 1920
        ))
    }

    func testNonFiniteRawFailsToZeroReadingAndEvaluateFromAngle() throws {
        let reading = AngleClinicalMath.evaluate(
            markers: triangleWithInterior(degrees: 90), rawInteriorDegrees: .nan, formula: .direct
        )
        XCTAssertEqual(reading.displayDegrees, 0.0, accuracy: 0.0)
        XCTAssertEqual(reading.mobilityValue, 0.0, accuracy: 0.0)

        let angle = try Angle(
            id: AngleId(uncheckedValue: 1),
            name: "Angle 1",
            colorArgb: 0,
            visible: true,
            markers: triangleWithInterior(degrees: 90)
        )
        XCTAssertEqual(
            AngleClinicalMath.evaluate(angle: angle, formula: .direct)?.mobilityValue ?? .nan,
            90.0, accuracy: 1e-9
        )
    }
}
