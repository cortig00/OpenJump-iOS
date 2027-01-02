import XCTest
@testable import OpenJumpCore

final class DualVideoTimelineTests: XCTestCase {
    private func sample() -> DualVideoNavigation {
        var nav = DualVideoNavigation()
        nav.setTimes([100, 200, 300, 400, 500, 600], for: .a)
        nav.setTimes([800, 850, 900, 1100], for: .b)
        nav.seek(2)
        nav.select(.adjustB)
        nav.seek(2)
        nav.syncHere()
        return nav
    }

    func testTracksShareCursorAndTimeScaleAndShowClipEdges() throws {
        var nav = sample()
        nav.seek(3)
        let a = try XCTUnwrap(nav.track(.a, zoom: 1))
        let b = try XCTUnwrap(nav.track(.b, zoom: 1))
        XCTAssertEqual(a.clip, 0...1)
        XCTAssertEqual(b.clip, 0.2...0.8)
        XCTAssertEqual(a.cursor, 0.6)
        XCTAssertEqual(a.cursor, b.cursor)
        XCTAssertEqual(a.anchor, b.anchor)
        XCTAssertEqual(b.anchor, 0.4)
        XCTAssertEqual(b.index(at: 0.8), 4)
        XCTAssertEqual(b.index(at: 1), 5)
    }

    func testIndividualAdjustmentUsesFullBAndItsOwnVariableCadence() throws {
        var nav = sample()
        nav.select(.adjustB)
        let b = try XCTUnwrap(nav.track(.b, zoom: 1))
        XCTAssertEqual(b.clip, 0...1)
        XCTAssertEqual(b.index(at: 0.2), 1)
        XCTAssertEqual(b.index(at: 0.5), 2)
        XCTAssertEqual(b.index(at: 0.9), 3)
        nav.seek(b.index(at: 0.9))
        XCTAssertEqual(nav.indexA, 2)
        XCTAssertEqual(nav.indexB, 3)
    }

    func testZoomKeepsWindowInBoundsAndRangesAligned() throws {
        var nav = sample()
        nav.seek(1)
        nav.markStart()
        nav.seek(3)
        nav.markEnd()
        let a = try XCTUnwrap(nav.track(.a, zoom: 2))
        let b = try XCTUnwrap(nav.track(.b, zoom: 2))
        XCTAssertEqual(a.cursor, 0.5)
        XCTAssertEqual(b.cursor, 0.5)
        XCTAssertEqual(a.selection, b.selection)
        XCTAssertEqual(a.selection?.upperBound, 0.5)
        XCTAssertEqual(a.index(at: 0.5), 3)
        nav.seek(5)
        XCTAssertEqual(try XCTUnwrap(nav.track(.a, zoom: 3)).cursor, 1, accuracy: 1e-12)
        nav.seek(0)
        XCTAssertEqual(nav.track(.a, zoom: 3)?.cursor, 0)
    }

    func testBFirstAndNearestFrameTie() throws {
        var nav = DualVideoNavigation()
        nav.setTimes([800, 900, 1000], for: .b)
        XCTAssertNil(nav.track(.a, zoom: 1))
        let b = try XCTUnwrap(nav.track(.b, zoom: 1))
        XCTAssertEqual(b.index(at: 0.25), 0)
        XCTAssertEqual(b.index(at: -1), 0)
        XCTAssertEqual(b.index(at: 2), 2)
    }

    func testDragFromBDoesNotMoveTheZoomedWindowUnderTheFinger() throws {
        let initial = sample()
        var nav = initial
        let track = try XCTUnwrap(nav.track(.b, zoom: 2))
        nav.seek(track.index(at: 0.9))
        let frozen = try XCTUnwrap(nav.track(.a, zoom: 2, centeredOn: initial))
        XCTAssertEqual(frozen.startUs, track.startUs)
        XCTAssertEqual(frozen.cursor, 0.9)
        XCTAssertEqual(frozen.index(at: 0.1), 1)
        XCTAssertEqual(nav.track(.b, zoom: 2)?.cursor, 0.5)
    }

    func testLongerSecondaryExtendsBeyondBothEndsAndRemainsAccessible() throws {
        var nav = DualVideoNavigation()
        nav.setTimes([100, 150, 200], for: .a, startingAt: 1)
        nav.setTimes([0, 100, 150, 200, 300], for: .b)
        nav.select(.adjustB)
        nav.seek(2)
        nav.syncHere()
        let linked = try XCTUnwrap(nav.track(.b, zoom: 1))
        XCTAssertEqual(linked.clip, -1...2)
        XCTAssertEqual(linked.index(at: 1), 2)
        nav.select(.adjustB)
        let independent = try XCTUnwrap(nav.track(.b, zoom: 1))
        XCTAssertEqual(independent.index(at: 1), 4)
        XCTAssertEqual(independent.clip, 0...1)
    }

    func testSingleFrameClipIsSeekable() throws {
        var nav = DualVideoNavigation()
        nav.setTimes([100], for: .a)
        let track = try XCTUnwrap(nav.track(.a, zoom: 12))
        XCTAssertEqual(track.index(at: 0.5), 0)
        XCTAssertEqual(track.cursor, 0)
        XCTAssertEqual(track.clip, 0...1)
    }

    func testDetailSamplesUseVisibleSourceTimeAndSkipEmptySpace() throws {
        var nav = sample()
        XCTAssertNil(nav.track(.b, zoom: 1)?.detailRange)
        let a = try XCTUnwrap(nav.track(.a, zoom: 5)?.detailRange)
        let b = try XCTUnwrap(nav.track(.b, zoom: 5)?.detailRange)
        XCTAssertEqual(a, 0.3...0.5)
        XCTAssertEqual(b.lowerBound, 1.0 / 6, accuracy: 1e-10)
        XCTAssertEqual(b.upperBound, 0.5, accuracy: 1e-10)
        nav.seek(0)
        XCTAssertNil(nav.track(.b, zoom: 10)?.detailRange)
        nav.seek(1)
        let edge = try XCTUnwrap(nav.track(.b, zoom: 5)?.detailRange)
        XCTAssertEqual(edge.lowerBound, 0)
        XCTAssertEqual(edge.upperBound, 1.0 / 6, accuracy: 1e-10)
    }
}
