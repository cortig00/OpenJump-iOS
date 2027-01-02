import XCTest
@testable import OpenJumpCore

final class FrameTimeMatchingTests: XCTestCase {
    func testRoundedMicrosecondTimesMatchNativeActualTimes() {
        // Fixture variable cadence at 600 timescale: native 10/600 = 16666.667 µs
        // is rounded to 16667; 50/600 = 83333.333 µs to 83333. Exact CMTime
        // equality against the native actual time would reject both.
        XCTAssertTrue(FrameTimeMatching.matches(actualUs: 16_667, requestedUs: 16_667))
        XCTAssertTrue(FrameTimeMatching.matches(actualUs: 83_333, requestedUs: 83_333))
        // ±1 µs rounding difference is accepted (native 16666.4 -> 16666).
        XCTAssertTrue(FrameTimeMatching.matches(actualUs: 16_666, requestedUs: 16_667))
        XCTAssertTrue(FrameTimeMatching.matches(actualUs: 16_668, requestedUs: 16_667))
        // 30 fps native 33333.333 + 240 fps 4166.667 round consistently.
        XCTAssertTrue(FrameTimeMatching.matches(actualUs: 33_333, requestedUs: 33_333))
        XCTAssertTrue(FrameTimeMatching.matches(actualUs: 4_167, requestedUs: 4_167))
        // Beyond tolerance (e.g. adjacent frame or wrong sample) is rejected.
        XCTAssertFalse(FrameTimeMatching.matches(actualUs: 16_667 + 1_001, requestedUs: 16_667))
        XCTAssertFalse(FrameTimeMatching.matches(actualUs: 0, requestedUs: 16_667))
        XCTAssertFalse(FrameTimeMatching.matches(actualUs: 4_167, requestedUs: 8_334))
        XCTAssertTrue(FrameTimeMatching.matches(actualUs: 16_667, requestedUs: 16_667, toleranceUs: 0))
        XCTAssertFalse(FrameTimeMatching.matches(actualUs: 16_668, requestedUs: 16_667, toleranceUs: 0))
    }

    func testKeyPhotoRequestOffsetMovesRoundedDownMarksIntoIntendedFrame() {
        // Rounded-down 50/600 frame PTS (83,333.333 -> 83,333 µs) must be
        // requested just after the native sample so at-or-before selection
        // yields the intended frame, not the previous one.
        XCTAssertEqual(FrameTimeMatching.keyPhotoRequestUs(forMarkUs: 83_333), 83_334)
        XCTAssertEqual(FrameTimeMatching.keyPhotoRequestUs(forMarkUs: 0), 1)
        XCTAssertEqual(FrameTimeMatching.keyPhotoRequestUs(forMarkUs: 16_667), 16_668)
        // The offset stays far inside the actual-time tolerance and is a
        // no-op for negative or overflowing marks.
        XCTAssertEqual(FrameTimeMatching.shareKeyPhotoRequestOffsetUs, 1)
        XCTAssertLessThan(FrameTimeMatching.shareKeyPhotoRequestOffsetUs, FrameTimeMatching.shareKeyPhotoToleranceUs)
        XCTAssertNil(FrameTimeMatching.keyPhotoRequestUs(forMarkUs: -1))
        XCTAssertNil(FrameTimeMatching.keyPhotoRequestUs(forMarkUs: Int64.max))
        XCTAssertEqual(FrameTimeMatching.keyPhotoRequestUs(forMarkUs: Int64.max - 1), Int64.max)
    }

    func testInvalidAndExtremeInputsAreSafe() {
        XCTAssertFalse(FrameTimeMatching.matches(actualUs: -1, requestedUs: 10))
        XCTAssertFalse(FrameTimeMatching.matches(actualUs: 10, requestedUs: -1))
        XCTAssertFalse(FrameTimeMatching.matches(actualUs: 10, requestedUs: 10, toleranceUs: -1))
        XCTAssertTrue(FrameTimeMatching.matches(actualUs: Int64.max, requestedUs: Int64.max - 5))
        XCTAssertFalse(FrameTimeMatching.matches(actualUs: Int64.max, requestedUs: 0))
    }
}
