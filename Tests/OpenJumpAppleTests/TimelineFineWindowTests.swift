import XCTest
@testable import OpenJumpApple

final class TimelineFineWindowTests: XCTestCase {
    func testIsUsefulRespectsMinimumDuration() {
        let shortFrames: [Int64] = (0..<288).map { Int64($0) * 4_167 } // ~1.2 s at 240 fps
        XCTAssertFalse(TimelineFineWindow.isUseful(frameTimesUs: shortFrames))
        XCTAssertFalse(TimelineFineWindow.isUseful(durationUs: 1_200_000))

        let longFrames: [Int64] = (0..<720).map { Int64($0) * 4_167 } // ~3.0 s at 240 fps
        XCTAssertTrue(TimelineFineWindow.isUseful(frameTimesUs: longFrames))
        XCTAssertTrue(TimelineFineWindow.isUseful(durationUs: 3_000_000))
    }

    func test240FpsLongRecordingWindowsAndRoundTrip() throws {
        // 8,854 frames at ~240 fps (~36.9 s) matching the audit capture.
        let stepUs: Int64 = 4_167
        let frames: [Int64] = (0..<8_854).map { Int64($0) * stepUs }

        let middle = try XCTUnwrap(TimelineFineWindow.centered(frameTimesUs: frames, aroundIndex: 4_000))
        XCTAssertTrue(middle.contains(index: 4_000))
        let middleSpan = middle.endPtsUs - middle.startPtsUs
        XCTAssertGreaterThan(middleSpan, 980_000)
        XCTAssertLessThanOrEqual(middleSpan, 1_000_000)

        let middleFrac = middle.fraction(forIndex: 4_000)
        XCTAssertEqual(middle.index(forFraction: middleFrac), 4_000)
        XCTAssertEqual(middle.index(forFraction: 0.0), middle.startIndex)
        XCTAssertEqual(middle.index(forFraction: 1.0), middle.endIndex)

        let start = try XCTUnwrap(TimelineFineWindow.centered(frameTimesUs: frames, aroundIndex: 5))
        XCTAssertEqual(start.startIndex, 0)
        XCTAssertGreaterThan(start.endPtsUs - start.startPtsUs, 980_000)

        let end = try XCTUnwrap(TimelineFineWindow.centered(frameTimesUs: frames, aroundIndex: 8_850))
        XCTAssertEqual(end.endIndex, 8_853)
        XCTAssertGreaterThan(end.endPtsUs - end.startPtsUs, 980_000)
    }
}
