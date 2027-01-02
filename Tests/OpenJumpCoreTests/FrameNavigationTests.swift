import XCTest
@testable import OpenJumpCore

final class FrameNavigationTests: XCTestCase {
    private let times: [Int64] = (0..<40).map { Int64($0) * 16_667 }

    func testNearestIndexChoosesClosestAndEarlierOnTie() {
        XCTAssertNil(FrameNavigation.nearestIndex(ptsUs: 0, frameTimesUs: []))
        XCTAssertEqual(FrameNavigation.nearestIndex(ptsUs: 0, frameTimesUs: times), 0)
        XCTAssertEqual(FrameNavigation.nearestIndex(ptsUs: 16_667, frameTimesUs: times), 1)
        XCTAssertEqual(FrameNavigation.nearestIndex(ptsUs: 16_666, frameTimesUs: times), 1)
        XCTAssertEqual(FrameNavigation.nearestIndex(ptsUs: 8_333, frameTimesUs: times), 0)
        // Exact tie between frame 0 and frame 1 resolves to earlier. With an
        // even interval, 8,333 is exactly halfway; 8,334 is closer to frame 1.
        XCTAssertEqual(FrameNavigation.nearestIndex(ptsUs: 8_333, frameTimesUs: [0, 16_666]), 0)
        XCTAssertEqual(FrameNavigation.nearestIndex(ptsUs: 8_334, frameTimesUs: [0, 16_666]), 1)
        // Duplicate timestamps resolve to the first frame carrying the time.
        XCTAssertEqual(
            FrameNavigation.nearestIndex(ptsUs: 150, frameTimesUs: [0, 100, 100, 200]), 1
        )
        XCTAssertEqual(
            FrameNavigation.nearestIndex(ptsUs: 100, frameTimesUs: [0, 100, 100, 200]), 1
        )
        // Clamps beyond the ends.
        XCTAssertEqual(FrameNavigation.nearestIndex(ptsUs: -100, frameTimesUs: times), 0)
        XCTAssertEqual(FrameNavigation.nearestIndex(ptsUs: 1_000_000, frameTimesUs: times), 39)
    }

    func testSteppingMovesExactlyTenFramesAndClamps() {
        let start = times[12]
        XCTAssertEqual(
            FrameNavigation.steppedIndex(currentPtsUs: start, frameTimesUs: times, by: 10), 22
        )
        XCTAssertEqual(
            FrameNavigation.steppedIndex(currentPtsUs: start, frameTimesUs: times, by: -10), 2
        )
        XCTAssertEqual(
            FrameNavigation.steppedPtsUs(currentPtsUs: start, frameTimesUs: times, by: 10), times[22]
        )
        XCTAssertEqual(
            FrameNavigation.steppedPtsUs(currentPtsUs: start, frameTimesUs: times, by: -10), times[2]
        )
        XCTAssertEqual(
            FrameNavigation.steppedIndex(currentPtsUs: times[35], frameTimesUs: times, by: 10), 39
        )
        XCTAssertEqual(
            FrameNavigation.steppedIndex(currentPtsUs: times[3], frameTimesUs: times, by: -10), 0
        )
        XCTAssertNil(FrameNavigation.steppedIndex(currentPtsUs: 0, frameTimesUs: [], by: 10))
        XCTAssertNil(FrameNavigation.steppedPtsUs(currentPtsUs: 0, frameTimesUs: [], by: 10))
        // Extreme deltas clamp instead of trapping on Int overflow.
        XCTAssertEqual(FrameNavigation.steppedIndex(currentPtsUs: 0, frameTimesUs: times, by: Int.max), 39)
        XCTAssertEqual(FrameNavigation.steppedIndex(currentPtsUs: times[39], frameTimesUs: times, by: Int.min), 0)
        XCTAssertFalse(FrameNavigation.canStep(currentPtsUs: times[39], frameTimesUs: times, by: Int.max))
        XCTAssertTrue(FrameNavigation.canStep(currentPtsUs: 39, frameTimesUs: times, by: Int.max))
    }

    func testMidFramePlayheadSnapsToNearestThenStepsTen() {
        // Playhead halfway between frames 20 and 21 with a slight bias to 20.
        XCTAssertEqual(
            FrameNavigation.steppedPtsUs(
                currentPtsUs: times[20] + 6_000, frameTimesUs: times, by: 10
            ),
            times[30]
        )
        // Closer to 21.
        XCTAssertEqual(
            FrameNavigation.steppedPtsUs(
                currentPtsUs: times[20] + 11_000, frameTimesUs: times, by: 10
            ),
            times[31]
        )
    }

    func testCanStepReflectsBoundaries() {
        XCTAssertTrue(FrameNavigation.canStep(currentPtsUs: times[0], frameTimesUs: times, by: 10))
        XCTAssertFalse(FrameNavigation.canStep(currentPtsUs: times[0], frameTimesUs: times, by: -10))
        XCTAssertTrue(FrameNavigation.canStep(currentPtsUs: times[35], frameTimesUs: times, by: 10))
        XCTAssertFalse(FrameNavigation.canStep(currentPtsUs: times[39], frameTimesUs: times, by: 10))
        XCTAssertTrue(FrameNavigation.canStep(currentPtsUs: times[35], frameTimesUs: times, by: -10))
        XCTAssertFalse(FrameNavigation.canStep(currentPtsUs: times[0], frameTimesUs: times, by: -1))
        XCTAssertFalse(FrameNavigation.canStep(currentPtsUs: times[5], frameTimesUs: times, by: 0))
        XCTAssertFalse(FrameNavigation.canStep(currentPtsUs: 0, frameTimesUs: [], by: 10))
        XCTAssertFalse(FrameNavigation.canStep(currentPtsUs: times[5], frameTimesUs: [times[5]], by: 10))
    }
}
