import XCTest
import OpenJumpCore
@testable import OpenJumpApple

final class JumpFlowRouteTests: XCTestCase {
    func testHorizontalIsReadableInHistoryButUnavailableForNewJumpSessions() {
        XCTAssertEqual(SavedProtocol(rawValue: "HORIZONTAL"), .horizontal)
        XCTAssertEqual(TemporalJumpDraft.supportedProtocols, [.cmj, .sj, .abalakov, .unilateral, .dropJump])
    }

    func testLandingGuidanceFollowsPlaybackAndTakeoff() {
        XCTAssertEqual(JumpLandingHint.key(playing: true, frame: 9, takeoff: 10), "jumps.action.pauseForLanding")
        XCTAssertEqual(JumpLandingHint.key(playing: false, frame: 10, takeoff: 10), "jumps.action.advanceToLanding")
        XCTAssertEqual(JumpLandingHint.key(playing: false, frame: 9, takeoff: 10), "jumps.action.advanceToLanding")
        XCTAssertEqual(JumpLandingHint.key(playing: false, frame: 11, takeoff: 10), "jumps.selector.hint.LANDING")
    }

    func testBackFromResultReturnsToEditorThenCatalogWithoutCamera() {
        var path = JumpFlowRoute.resumePath(hasManifest: true, hasResult: true)
        XCTAssertEqual(path.popLast(), .result)
        XCTAssertEqual(path.popLast(), .analyse)
        XCTAssertTrue(path.isEmpty)
    }

    func testResumeOnlyOpensAnIndexedVideo() {
        XCTAssertEqual(JumpFlowRoute.resumePath(hasManifest: false, hasResult: false), [])
        XCTAssertEqual(JumpFlowRoute.resumePath(hasManifest: false, hasResult: true), [])
        XCTAssertEqual(JumpFlowRoute.resumePath(hasManifest: true, hasResult: false), [.analyse])
    }

    func testNewSourceAdvancesFromAnyVisibleRouteOnlyWhenAppearedAndActive() {
        // Visible + active: a newly indexed source opens its analysis from
        // the catalog, the camera, or an editor/result it replaces.
        let routes: [JumpFlowRoute?] = [nil, .camera, .analyse, .result]
        for route in routes {
            XCTAssertTrue(JumpFlowRoute.shouldOpenAnalysis(isVisible: true, isActiveScene: true, from: route))
            // Hidden completions and backgrounded completions never yank.
            XCTAssertFalse(JumpFlowRoute.shouldOpenAnalysis(isVisible: false, isActiveScene: true, from: route))
            XCTAssertFalse(JumpFlowRoute.shouldOpenAnalysis(isVisible: true, isActiveScene: false, from: route))
            XCTAssertFalse(JumpFlowRoute.shouldOpenAnalysis(isVisible: false, isActiveScene: false, from: route))
        }
    }
}
