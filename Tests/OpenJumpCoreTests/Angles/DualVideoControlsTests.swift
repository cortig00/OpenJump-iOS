import XCTest
@testable import OpenJumpCore

final class DualVideoControlsTests: XCTestCase {
    private func sample() -> DualVideoNavigation {
        var nav = DualVideoNavigation()
        nav.setTimes([100, 120, 140, 180, 240, 280, 300], for: .a)
        nav.setTimes([500, 530, 560, 610], for: .b)
        nav.select(.adjustA)
        nav.seek(3)
        nav.select(.adjustB)
        nav.seek(1)
        return nav
    }

    func testDraftCanBeRestoredAndOffsetExcludesContainerOrigins() {
        var nav = sample()
        XCTAssertEqual(nav.offsetUs, -50)
        nav.syncHere()
        let previous = nav
        nav.seek(0)
        nav.select(.adjustB)
        nav.seek(3)
        XCTAssertEqual(nav.offsetUs, 110)
        nav = previous
        nav.seek(6)
        XCTAssertEqual(nav.offsetUs, -50)
        nav.returnToSync()
        XCTAssertEqual(nav.indexA, 3)
        XCTAssertEqual(nav.indexB, 1)
    }

    func testCommonIntervalUsesRealPTSAndIncludesExactEdges() {
        var nav = sample()
        nav.syncHere()
        XCTAssertEqual(nav.commonRange, 3...4)
        nav.setCommonOnly(true)
        XCTAssertEqual(nav.playbackRange, 3...4)
        nav.seek(0)
        XCTAssertEqual(nav.playbackStart, 3)
        nav.seek(4)
        XCTAssertEqual(nav.playbackStart, 3)
        nav.setTimes([0, 40, 100], for: .b)
        XCTAssertEqual(nav.commonRange, 3...5)
        XCTAssertFalse(nav.commonOnly)
    }

    func testRangeCannotInvertAndDoesNotRestrictIndependentAdjustment() {
        var nav = sample()
        nav.syncHere()
        nav.seek(2)
        nav.markStart()
        nav.seek(5)
        nav.markEnd()
        nav.repeating = true
        XCTAssertEqual(nav.playbackRange, 2...5)
        nav.seek(1)
        nav.markEnd()
        XCTAssertEqual(nav.playbackRange, 2...5)
        nav.select(.adjustB)
        XCTAssertEqual(nav.playbackRange, 0...3)
        XCTAssertFalse(nav.shouldRepeat)
        nav.select(.locked)
        XCTAssertTrue(nav.shouldRepeat)
        nav.setCommonOnly(true)
        XCTAssertEqual(nav.playbackRange, 3...4)
        nav.resetPlaybackRange()
        XCTAssertEqual(nav.playbackRange, 0...6)
        XCTAssertFalse(nav.shouldRepeat)
    }

    func testSingleCommonFrameCannotLoopAndReplacementClearsRange() {
        var nav = sample()
        nav.syncHere()
        nav.markStart()
        nav.repeating = true
        nav.setTimes([0, 1], for: .b)
        XCTAssertEqual(nav.commonRange, 3...3)
        XCTAssertFalse(nav.shouldRepeat)
        XCTAssertNil(nav.startMark)
        nav.setCommonOnly(true)
        XCTAssertFalse(nav.commonOnly)
    }

    func testRangeForBOnlyAndSingleStepLoop() {
        var nav = DualVideoNavigation()
        nav.setTimes([0, 100, 120, 300], for: .b)
        nav.seek(1)
        nav.markStart()
        nav.seek(2)
        nav.markEnd()
        nav.repeating = true
        XCTAssertEqual(nav.playbackStart, 1)
        XCTAssertEqual(nav.playbackRange, 1...2)
        XCTAssertTrue(nav.shouldRepeat)
        nav.seek(0)
        XCTAssertEqual(nav.playbackStart, 1)
        nav.setTimes([0, 100], for: .a)
        XCTAssertNil(nav.endMark)
        XCTAssertFalse(nav.shouldRepeat)
    }

    func testSlowPreviewDoesNotChangeOtherSpeedPolicies() {
        XCTAssertEqual(DualVideoNavigation.hostDelayUs(50_000, rate: 0.1), 500_000)
        XCTAssertEqual(DualVideoNavigation.hostDelayUs(50_000, rate: 0.25), 200_000)
        XCTAssertFalse(PlaybackSpeed.isSupported(0.1))
    }

    func testZoomAndPanStayIndependentAcrossResizeAndReset() {
        var views = DualVideoViewports()
        let size = CGSize(width: 200, height: 300)
        views[.a].pinch(scale: 2, start: CGPoint(x: 50, y: 150), current: CGPoint(x: 50, y: 150), in: size)
        XCTAssertEqual(views[.a].zoom, 2)
        XCTAssertEqual(views[.a].offset(in: size).width, 50)
        XCTAssertEqual(views[.b].zoom, 1)
        XCTAssertEqual(views[.b].offset(in: size), .zero)
        views[.b].pinch(scale: 9, start: .zero, current: .zero, in: size)
        XCTAssertEqual(views[.b].zoom, 6)
        views[.b].move(by: CGSize(width: 10, height: 20), in: size)
        views[.b] = .init()
        XCTAssertEqual(views[.a].offset(in: CGSize(width: 400, height: 300)).width, 100)
        XCTAssertEqual(views[.b].zoom, 1)
    }
}
