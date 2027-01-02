import XCTest
@testable import OpenJumpCore

final class ImageDownsamplePolicyTests: XCTestCase {
    func testFittedSizePreservesAspectAndNeverUpscales() {
        XCTAssertNil(ImageDownsamplePolicy.fittedSize(sourceWidth: 0, sourceHeight: 1080))
        XCTAssertNil(ImageDownsamplePolicy.fittedSize(sourceWidth: 1080, sourceHeight: -1))
        // Small images stay at source size.
        XCTAssertEqual(
            ImageDownsamplePolicy.fittedSize(sourceWidth: 640, sourceHeight: 480, maxPixel: 2048),
            ImagePixelSize(width: 640, height: 480)
        )
        // 4032×3024 (12 MP) at 2048 → 2048×1536.
        XCTAssertEqual(
            ImageDownsamplePolicy.fittedSize(sourceWidth: 4032, sourceHeight: 3024, maxPixel: 2048),
            ImagePixelSize(width: 2048, height: 1536)
        )
        // Portrait 3024×4032 at 512 → 384×512.
        XCTAssertEqual(
            ImageDownsamplePolicy.fittedSize(sourceWidth: 3024, sourceHeight: 4032, maxPixel: 512),
            ImagePixelSize(width: 384, height: 512)
        )
        // Extreme aspect ratio keeps at least one pixel on the short edge.
        let pano = ImageDownsamplePolicy.fittedSize(sourceWidth: 10_000, sourceHeight: 2, maxPixel: 512)
        XCTAssertEqual(pano?.width, 512)
        XCTAssertEqual(pano?.height, 1)
        // Invalid maxPixel falls back to the display cap.
        XCTAssertEqual(
            ImageDownsamplePolicy.fittedSize(sourceWidth: 4000, sourceHeight: 2000, maxPixel: 0),
            ImagePixelSize(width: 2048, height: 1024)
        )
    }

    func testBoundedMaxPixelClampsToSource() {
        XCTAssertEqual(
            ImageDownsamplePolicy.boundedMaxPixel(2048, sourceWidth: 640, sourceHeight: 480), 640
        )
        XCTAssertEqual(
            ImageDownsamplePolicy.boundedMaxPixel(512, sourceWidth: 4032, sourceHeight: 3024), 512
        )
        XCTAssertEqual(
            ImageDownsamplePolicy.boundedMaxPixel(-10, sourceWidth: 4032, sourceHeight: 3024), 2048
        )
        XCTAssertEqual(
            ImageDownsamplePolicy.boundedMaxPixel(0, sourceWidth: 0, sourceHeight: 0), 1
        )
    }

    func testCacheCostAndBudgetBoundaries() {
        XCTAssertEqual(ImageDownsamplePolicy.cacheCostBytes(width: 0, height: 100), 0)
        XCTAssertEqual(ImageDownsamplePolicy.cacheCostBytes(width: 2048, height: 1536), 2048 * 1536 * 4)
        XCTAssertEqual(ImageDownsamplePolicy.cacheCostBytes(width: 1_000_000, height: 1_000_000), 4_000_000_000_000)
        XCTAssertEqual(ImageDownsamplePolicy.cacheCostBytes(width: 4_000_000_000, height: 1_000_000_000), Int.max)
        XCTAssertEqual(ImageDownsamplePolicy.cacheCostBytes(width: Int.max, height: 2), Int.max)
        let within = ImageDownsamplePolicy.fittedSize(sourceWidth: 4032, sourceHeight: 3024, maxPixel: 2048)!
        XCTAssertTrue(ImageDownsamplePolicy.shouldCache(width: within.width, height: within.height))
        // 2048×2048 RGBA = 16 MB; 4K square = 64 MB exceeds the 32 MB budget.
        XCTAssertTrue(ImageDownsamplePolicy.shouldCache(width: 2048, height: 2048))
        XCTAssertFalse(ImageDownsamplePolicy.shouldCache(width: 4096, height: 4096))
        XCTAssertFalse(ImageDownsamplePolicy.shouldCache(width: 100, height: 100, limitBytes: 100))
        XCTAssertFalse(ImageDownsamplePolicy.shouldCache(width: 0, height: 100))
    }
}
