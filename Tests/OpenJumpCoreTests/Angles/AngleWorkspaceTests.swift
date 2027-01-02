import XCTest
@testable import OpenJumpCore

final class AngleWorkspaceTests: XCTestCase {
    func testScrubKeepsOriginAndUsesSourceFrames() {
        XCTAssertEqual(AngleWorkspace.scrub(from: 100, translation: -50, width: 200, count: 401, zoom: 2), 150)
        XCTAssertEqual(AngleWorkspace.scrub(from: 4, translation: 500, width: 200, count: 401, zoom: 1), 0)
        XCTAssertEqual(AngleWorkspace.scrub(from: 399, translation: -500, width: 200, count: 401, zoom: 4), 400)
        XCTAssertEqual(AngleWorkspace.scrub(from: 0, translation: -5, width: 0, count: 1, zoom: 1), 0)
    }

    func testFourthTapRequiresExplicitNewMeasurement() {
        XCTAssertTrue(AngleWorkspace.acceptsPoint(completed: 0, pending: 0, adding: false))
        XCTAssertFalse(AngleWorkspace.acceptsPoint(completed: 1, pending: 0, adding: false))
        XCTAssertTrue(AngleWorkspace.acceptsPoint(completed: 1, pending: 0, adding: true))
        XCTAssertTrue(AngleWorkspace.acceptsPoint(completed: 1, pending: 2, adding: false))
    }

    func testOnlyComparableReadingsInSourceOrder() {
        let rows = AngleWorkspace.observations([
            (80, "Knee", 72), (10, "Knee", 104), (20, "Hip", 80), (30, "Knee", .nan)
        ], named: "Knee")
        XCTAssertEqual(rows.map(\.index), [10, 80])
        XCTAssertEqual(rows.map(\.degrees), [104, 72])
        XCTAssertTrue(AngleWorkspace.observations([(5,"A",90),(5,"A",80)], named: "A").isEmpty)
    }
}
