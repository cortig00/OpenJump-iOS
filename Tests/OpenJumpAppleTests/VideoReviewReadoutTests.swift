import Foundation
import XCTest
@testable import OpenJumpApple

final class VideoReviewReadoutTests: XCTestCase {
    func testClockUsesHundredthsAndLocale() {
        let es = Locale(identifier: "es_ES")
        XCTAssertEqual(VideoReviewReadout.clock(816_667, locale: es), "0:00,82")
        XCTAssertEqual(VideoReviewReadout.clock(59_999_999, locale: es), "1:00,00")
        XCTAssertEqual(VideoReviewReadout.clock(-1, locale: Locale(identifier: "en_US")), "0:00.00")
    }

    func testFrameAndStepAvailabilityFollowActualTimestamps() {
        let times: [Int64] = [0, 15_000, 55_000]
        let first = VideoReviewReadout(ptsUs: 0, times: times)
        XCTAssertEqual(first.frameLabel, "F 1 / 3")
        XCTAssertFalse(first.canStep(-1))
        XCTAssertTrue(first.canStep(10))
        let middle = VideoReviewReadout(ptsUs: 32_000, times: times)
        XCTAssertEqual(middle.frameLabel, "F 2 / 3")
        let last = VideoReviewReadout(ptsUs: 70_000, times: times)
        XCTAssertEqual(last.frameLabel, "F 3 / 3")
        XCTAssertTrue(last.canStep(-10))
        XCTAssertFalse(last.canStep(1))
        let empty = VideoReviewReadout(ptsUs: 0, times: [])
        XCTAssertNil(empty.frameLabel)
        XCTAssertFalse(empty.canStep(1))
    }
}
