import XCTest
@testable import OpenJumpCore

final class DualVideoNavigationTests: XCTestCase {
    func testOpeningFromEditorAndImportingBPreservesCurrentA() {
        var nav = DualVideoNavigation()
        nav.setTimes([100, 120, 160, 180], for: .a, startingAt: 2)
        nav.setTimes([900, 930, 960, 990], for: .b)
        XCTAssertEqual(nav.indexA, 2)
        XCTAssertEqual(nav.indexB, 2)
        XCTAssertEqual(nav.relativeTimeUs, 60)
        XCTAssertEqual(nav.mode, .locked)
    }

    func testOnlyBSupportsTransportAndClamps() {
        var nav = DualVideoNavigation()
        nav.setTimes([800, 900, 1000], for: .b)
        XCTAssertTrue(nav.controlsB)
        nav.seek(10)
        XCTAssertEqual(nav.activeIndex, 2)
        XCTAssertEqual(nav.relativeTimeUs, 200)
        nav.seek(-1)
        XCTAssertEqual(nav.indexB, 0)
    }

    func testRelockingDiscardsUnconfirmedAdjustmentImmediately() {
        var nav = DualVideoNavigation()
        nav.setTimes([0, 100, 120, 300], for: .a)
        nav.setTimes([0, 100, 120, 300], for: .b)
        nav.seek(2)
        nav.select(.adjustB)
        nav.seek(1)
        XCTAssertEqual(nav.indexA, 2)
        XCTAssertEqual(nav.indexB, 1)
        nav.select(.locked)
        XCTAssertEqual(nav.indexB, 2)
        nav.select(.adjustA)
        nav.seek(3)
        XCTAssertEqual(nav.indexB, 2)
        nav.select(.locked)
        XCTAssertEqual(nav.indexB, 3)
    }

    func testSyncHereAndReplacementResetOnlyAffectedAnchor() {
        var nav = DualVideoNavigation()
        nav.setTimes([0, 40, 80, 120], for: .a)
        nav.setTimes([100, 120, 140, 160, 180, 200], for: .b)
        nav.seek(1)
        nav.select(.adjustB)
        nav.seek(1)
        nav.syncHere()
        XCTAssertEqual(nav.mode, .locked)
        XCTAssertEqual(nav.relativeTimeUs, 0)
        nav.seek(2)
        XCTAssertEqual(nav.indexB, 3)
        nav.setTimes([400, 440], for: .b)
        XCTAssertEqual(nav.syncIndexA, 1)
        XCTAssertEqual(nav.syncIndexB, 0)
        XCTAssertEqual(nav.indexB, 1)
    }

    func testNativeSecondaryUsesContinuousTimeAndHoldsAtBothEnds() throws {
        var nav = DualVideoNavigation()
        nav.setTimes([0, 100_000, 120_000, 300_000], for: .a)
        nav.setTimes([500_000, 550_000, 650_000], for: .b)
        nav.seek(1)
        nav.select(.adjustB)
        nav.seek(1)
        nav.syncHere()
        let early = try XCTUnwrap(nav.secondaryPosition(atPrimaryUs: 0))
        XCTAssertEqual(early.timeUs, 500_000)
        XCTAssertEqual(early.delayUs, 50_000)
        XCTAssertEqual(early.limit, .before)
        let middle = try XCTUnwrap(nav.secondaryPosition(atPrimaryUs: 120_000))
        XCTAssertEqual(middle.timeUs, 570_000)
        XCTAssertEqual(middle.limit, .inside)
        XCTAssertEqual(nav.secondaryPosition(atPrimaryUs: 200_000)?.limit, .inside)
        let late = try XCTUnwrap(nav.secondaryPosition(atPrimaryUs: 300_000))
        XCTAssertEqual(late.timeUs, 650_000)
        XCTAssertEqual(late.limit, .after)
        nav.seek(2)
        XCTAssertEqual(nav.indexB, 1)
        nav.seek(3)
        XCTAssertEqual(nav.indexB, 2)
    }

    func testPairedPrefetchFollowsMixedRatesAndSkipsRepeats() {
        var nav = DualVideoNavigation()
        nav.setTimes([0, 40, 80], for: .a)
        nav.setTimes((0...8).map { Int64($0 * 10) }, for: .b)
        nav.seek(1)
        XCTAssertEqual(nav.neighbors(for: .b), [8, 0])
        nav.setTimes([0, 200], for: .b)
        XCTAssertTrue(nav.neighbors(for: .b).isEmpty)
        nav.select(.adjustB)
        XCTAssertEqual(nav.neighbors(for: .b), [1])
        XCTAssertTrue(nav.neighbors(for: .a).isEmpty)
    }
}
