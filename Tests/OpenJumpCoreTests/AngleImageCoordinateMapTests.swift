import XCTest
@testable import OpenJumpCore

final class AngleImageCoordinateMapTests: XCTestCase {
    func testSourceScaleRecoversOriginalPixelRatio() {
        let scale = AngleImageCoordinateMap.sourceScale(
            decodedWidth: 2048, decodedHeight: 1536,
            sourceWidth: 4032, sourceHeight: 3024
        )
        XCTAssertEqual(scale?.x ?? 0, 4032.0 / 2048.0, accuracy: 1e-9)
        XCTAssertEqual(scale?.y ?? 0, 3024.0 / 1536.0, accuracy: 1e-9)
        XCTAssertNil(AngleImageCoordinateMap.sourceScale(
            decodedWidth: 0, decodedHeight: 10, sourceWidth: 10, sourceHeight: 10
        ))
        XCTAssertNil(AngleImageCoordinateMap.sourceScale(
            decodedWidth: 10, decodedHeight: 10, sourceWidth: 10, sourceHeight: 0
        ))
    }

    func testMarkersStayInSourceSpaceWhenImageIsDownsampled() {
        // Source PNG 4032×3024 decoded at 2048×1536. A marker at the source
        // center must still land at the drawn center (the R1 regression).
        let center = AnglePoint(x: 2016, y: 1512)
        let mapped = AngleImageCoordinateMap.canvasPoint(
            center, sourceWidth: 4032, sourceHeight: 3024,
            originX: 10, originY: 20, drawnWidth: 800, drawnHeight: 600
        )
        XCTAssertEqual(mapped.x, 410, accuracy: 1e-9)
        XCTAssertEqual(mapped.y, 320, accuracy: 1e-9)
        // If decoded dimensions were mistakenly used as source, the same
        // point would land at the far right/bottom edge (x ≈ 10 + 2016/2048*800).
        XCTAssertGreaterThan(10 + 2016.0 / 2048.0 * 800.0, 790)

        // Corners and clamping inputs.
        let origin = AngleImageCoordinateMap.canvasPoint(
            AnglePoint(x: 0, y: 0), sourceWidth: 4032, sourceHeight: 3024,
            originX: 10, originY: 20, drawnWidth: 800, drawnHeight: 600
        )
        XCTAssertEqual(origin.x, 10, accuracy: 1e-9)
        XCTAssertEqual(origin.y, 20, accuracy: 1e-9)
        let edge = AngleImageCoordinateMap.canvasPoint(
            AnglePoint(x: 4032, y: 3024), sourceWidth: 4032, sourceHeight: 3024,
            originX: 10, originY: 20, drawnWidth: 800, drawnHeight: 600
        )
        XCTAssertEqual(edge.x, 810, accuracy: 1e-9)
        XCTAssertEqual(edge.y, 620, accuracy: 1e-9)
        // Degenerate source size falls back to rect origin (no NaN).
        let degenerate = AngleImageCoordinateMap.canvasPoint(
            AnglePoint(x: 1, y: 1), sourceWidth: 0, sourceHeight: 0,
            originX: 5, originY: 6, drawnWidth: 10, drawnHeight: 10
        )
        XCTAssertEqual(degenerate.x, 5, accuracy: 1e-9)
        XCTAssertEqual(degenerate.y, 6, accuracy: 1e-9)
    }
}
