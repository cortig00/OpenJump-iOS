import XCTest
import OpenJumpCore
@testable import OpenJumpApple

final class OnboardingJumpPreviewTests: XCTestCase {
    func testReplayHoldsBothContactFramesAndLoopsAfterResults() {
        let samples = stride(from: 0, through: 11_000, by: 100).map {
            OnboardingJumpFrame(milliseconds: CGFloat($0))
        }
        let phases = samples.map(\.phase)
        XCTAssertEqual(phases.enumerated().compactMap { i, phase in
            i == 0 || phase != phases[i - 1] ? phase : nil
        }, [.record, .mark, .takeoff, .flight, .landing, .results, .record])
        XCTAssertGreaterThanOrEqual(samples.filter { $0.phase == .takeoff && $0.frame == 50 }.count, 10)
        XCTAssertGreaterThanOrEqual(samples.filter { $0.phase == .landing && $0.frame == 79 }.count, 10)
        let replay = samples.filter { $0.phase != .record && $0.phase != .results }.map(\.frame)
        XCTAssertEqual(replay, replay.sorted())
        XCTAssertEqual(samples.last?.frame, 0)
    }

    func testMeasurementMatchesDemoPresentationTimestamps() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/OpenJumpApple/Resources/Raw/demo_cmj_sample.mp4")
        let index = try XCTUnwrap(Mp4FastFrameIndexer.index(data: Data(contentsOf: url)))
        let expected = try JumpMath.computeFlight(takeoffUs: index.frameTimesUs[50], landingUs: index.frameTimesUs[79])
        XCTAssertEqual(OnboardingJumpFrame.result, expected)
    }
}
