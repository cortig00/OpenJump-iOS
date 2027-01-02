#if os(iOS)
import CoreVideo
import XCTest
@testable import OpenJumpApple
@testable import OpenJumpCore

/// `EncoderVideoTracker.lumaFrame` geometry: rotation (0/90/180/270) and
/// nearest-neighbour downsampling must agree with the logical transform of
/// the source grid, honouring `bytesPerRow`. Runs on iOS only (CVPixelBuffer);
/// values encode (y, x) so any axis swap is visible in the output.
final class EncoderVideoTrackerTests: XCTestCase {
    private func makeBuffer(width: Int, height: Int, value: (Int, Int) -> UInt8) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_OneComponent8, nil, &buffer)
        XCTAssertEqual(status, kCVReturnSuccess)
        let buf = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(buf, [])
        defer { CVPixelBufferUnlockBaseAddress(buf, []) }
        let base = CVPixelBufferGetBaseAddressOfPlane(buf, 0)!.assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(buf, 0)
        XCTAssertGreaterThanOrEqual(bytesPerRow, width)
        for y in 0..<height {
            for x in 0..<width {
                base[y * bytesPerRow + x] = value(x, y)
            }
        }
        return buf
    }

    private func grid(_ frame: GrayscaleFrame?) throws -> [[UInt8]] {
        let frame = try XCTUnwrap(frame)
        return (0..<frame.height).map { y in
            (0..<frame.width).map { x in frame.luma[y * frame.width + x] }
        }
    }

    /// Source 4x3, value = y*10 + x:
    ///   0  1  2  3
    ///  10 11 12 13
    ///  20 21 22 23
    private func smallSource() throws -> CVPixelBuffer {
        try makeBuffer(width: 4, height: 3) { x, y in UInt8(y * 10 + x) }
    }

    func testRotation0KeepsGridAndHonoursBytesPerRow() throws {
        let out = try grid(EncoderVideoTracker.lumaFrame(from: try smallSource(), rotation: 0))
        XCTAssertEqual(out, [[0, 1, 2, 3], [10, 11, 12, 13], [20, 21, 22, 23]])
    }

    func testRotation90IsClockwise() throws {
        let out = try grid(EncoderVideoTracker.lumaFrame(from: try smallSource(), rotation: 90))
        XCTAssertEqual(out, [[20, 10, 0], [21, 11, 1], [22, 12, 2], [23, 13, 3]])
    }

    func testRotation270IsCounterClockwise() throws {
        let out = try grid(EncoderVideoTracker.lumaFrame(from: try smallSource(), rotation: 270))
        XCTAssertEqual(out, [[3, 13, 23], [2, 12, 22], [1, 11, 21], [0, 10, 20]])
    }

    func testRotation180FlipsBothAxes() throws {
        let out = try grid(EncoderVideoTracker.lumaFrame(from: try smallSource(), rotation: 180))
        XCTAssertEqual(out, [[23, 22, 21, 20], [13, 12, 11, 10], [3, 2, 1, 0]])
    }

    func testDownsampledRotation0PicksNearestPlanSamples() throws {
        let source = try makeBuffer(width: 8, height: 6) { x, y in UInt8(y * 10 + x) }
        let out = try grid(EncoderVideoTracker.lumaFrame(
            from: source, rotation: 0, targetWidth: 4, targetHeight: 3))
        XCTAssertEqual(out, [[0, 2, 4, 6], [20, 22, 24, 26], [40, 42, 44, 46]])
    }

    func testDownsampledRotation90MatchesRotatedGridSampling() throws {
        let source = try makeBuffer(width: 8, height: 6) { x, y in UInt8(y * 10 + x) }
        // Presentation grid is 6x8 (rotated); plan samples x at 0,2,4 and
        // y at 0,2,4,6 of the rotated grid.
        let expected: [[UInt8]] = [[50, 30, 10], [52, 32, 12], [54, 34, 14], [56, 36, 16]]
        let direct = try grid(EncoderVideoTracker.lumaFrame(
            from: source, rotation: 90, targetWidth: 3, targetHeight: 4))
        XCTAssertEqual(direct, expected)
        // A prebuilt plan for the same geometry must produce identical output.
        let plan = EncoderVideoTracker.DownsamplePlan(presW: 6, presH: 8, dstW: 3, dstH: 4)
        let planned = try grid(EncoderVideoTracker.lumaFrame(
            from: source, rotation: 90, targetWidth: 3, targetHeight: 4, plan: plan))
        XCTAssertEqual(planned, expected)
    }

    func testFrameIndexLookupUsesNearestCanonicalPts() {
        let times: [Int64] = [0, 16_667, 33_333, 50_000]
        XCTAssertEqual(EncoderVideoTracker.frameIndex(forTimestampUs: 0, in: times), 0)
        XCTAssertEqual(EncoderVideoTracker.frameIndex(forTimestampUs: 16_666, in: times), 1)
        XCTAssertEqual(EncoderVideoTracker.frameIndex(forTimestampUs: 25_000, in: times), 1)
        XCTAssertEqual(EncoderVideoTracker.frameIndex(forTimestampUs: 33_334, in: times), 2)
        XCTAssertEqual(EncoderVideoTracker.frameIndex(forTimestampUs: 99_999, in: times), 3)
        XCTAssertNil(EncoderVideoTracker.frameIndex(forTimestampUs: 0, in: nil))
        XCTAssertNil(EncoderVideoTracker.frameIndex(forTimestampUs: 0, in: []))
    }
}
#endif
