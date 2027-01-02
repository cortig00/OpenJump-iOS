import Foundation
import XCTest
@testable import OpenJumpCore

final class AngleKinoveaToolsTests: XCTestCase {
    private func makeGeometry(width: Int = 1000, height: Int = 800) throws -> VideoPresentationGeometry {
        try VideoPresentationGeometry(width: width, height: height)
    }

    // MARK: - 2-tap inclination

    func testCompleteInclinationReturnsNilForThreePointTool() throws {
        let geometry = try makeGeometry()
        let a = AnglePoint(x: 400, y: 200)
        let b = AnglePoint(x: 450, y: 500)
        XCTAssertNil(AngleKinoveaMath.completeInclination(a: a, b: b, tool: .angle3Point, geometry: geometry))
    }

    func testCompleteInclinationHorizontalProducesHorizontalRay() throws {
        let geometry = try makeGeometry()
        let a = AnglePoint(x: 500, y: 200)
        let b = AnglePoint(x: 450, y: 500)
        let c = try XCTUnwrap(
            AngleKinoveaMath.completeInclination(a: a, b: b, tool: .inclinationHorizontal, geometry: geometry)
        )
        XCTAssertEqual(c.y, b.y, accuracy: 1e-9)
        XCTAssertNotEqual(c.x, b.x)
        XCTAssertEqual(AngleDrawingTool.inclinationHorizontal.requiredTaps, 2)
    }

    func testCompleteInclinationVerticalProducesVerticalRay() throws {
        let geometry = try makeGeometry()
        let a = AnglePoint(x: 600, y: 300)
        let b = AnglePoint(x: 400, y: 500)
        let c = try XCTUnwrap(
            AngleKinoveaMath.completeInclination(a: a, b: b, tool: .inclinationVertical, geometry: geometry)
        )
        XCTAssertEqual(c.x, b.x, accuracy: 1e-9)
        XCTAssertNotEqual(c.y, b.y)
        XCTAssertEqual(AngleDrawingTool.inclinationVertical.requiredTaps, 2)
    }

    func testCompleteInclinationRejectsDegeneratePoints() throws {
        let geometry = try makeGeometry()
        let same = AnglePoint(x: 300, y: 300)
        XCTAssertNil(AngleKinoveaMath.completeInclination(a: same, b: same, tool: .inclinationHorizontal, geometry: geometry))
    }

    // MARK: - Reference overlay clamping

    func testReferenceOverlayClampsNormalizedCoordinatesAndDivisions() {
        var overlay = AngleReferenceOverlay(
            showPlumbVertical: true,
            gridDivisions: 40,
            plumbNormalizedX: -0.5,
            plumbNormalizedY: 2.0
        )
        XCTAssertTrue(overlay.isActive)
        XCTAssertTrue(overlay.hasPlumb)
        XCTAssertEqual(overlay.gridDivisions, 16)
        XCTAssertEqual(overlay.plumbNormalizedX, 0.0, accuracy: 1e-9)
        XCTAssertEqual(overlay.plumbNormalizedY, 1.0, accuracy: 1e-9)
        overlay.setGridDivisions(1)
        XCTAssertEqual(overlay.gridDivisions, 2)
        overlay.setPlumb(normalizedX: .nan, normalizedY: 0.25)
        XCTAssertEqual(overlay.plumbNormalizedX, 0.5, accuracy: 1e-9)
        XCTAssertEqual(overlay.plumbNormalizedY, 0.25, accuracy: 1e-9)
        overlay.resetPlumbCenter()
        XCTAssertEqual(overlay.plumbNormalizedX, 0.5, accuracy: 1e-9)
        XCTAssertEqual(overlay.plumbNormalizedY, 0.5, accuracy: 1e-9)
    }

    // MARK: - Stopwatch

    func testStopwatchDeltaFormattingAndConsecutiveDeltas() {
        let en = Locale(identifier: "en_US_POSIX")
        XCTAssertEqual(AngleStopwatch.deltaSeconds(fromPtsUs: 1_000_000, toPtsUs: 1_250_000), 0.25, accuracy: 1e-9)
        XCTAssertEqual(AngleStopwatch.formatDelta(fromPtsUs: 1_000_000, toPtsUs: 1_142_000, locale: en), "+0.142 s")
        XCTAssertEqual(AngleStopwatch.formatDelta(fromPtsUs: 1_142_000, toPtsUs: 1_000_000, locale: en), "−0.142 s")
        XCTAssertEqual(AngleStopwatch.formatDelta(fromPtsUs: 1_000_000, toPtsUs: 1_000_100, locale: en), "0.000 s")

        let consecutive = AngleStopwatch.consecutiveDeltasUs(ptsUs: [100_000, 350_000, 500_000])
        XCTAssertEqual(consecutive, [nil, 250_000, 150_000])
        XCTAssertTrue(AngleStopwatch.consecutiveDeltasUs(ptsUs: []).isEmpty)
    }

    // MARK: - Dual video sync

    func testDualVideoSyncMatchesMixedFrameRatesAndClamps() {
        // Video A: 60 fps (~16,667 µs step), 10 frames starting at 0.
        let timesA: [Int64] = (0..<10).map { Int64($0) * 16_667 }
        // Video B: 240 fps (~4,167 µs step), 25 frames starting at 0 (total ~100 ms).
        let timesB: [Int64] = (0..<25).map { Int64($0) * 4_167 }

        // Sync frame 2 of A (~33.3 ms) with frame 8 of B (~33.3 ms).
        XCTAssertEqual(
            DualVideoSyncTimeline.pairedIndex(
                forPrimaryIndex: 2, primaryTimesUs: timesA, primarySyncIndex: 2,
                secondaryTimesUs: timesB, secondarySyncIndex: 8
            ),
            8
        )
        // +1 frame in A (+16,667 µs) maps to +4 frames in B (frame 12).
        XCTAssertEqual(
            DualVideoSyncTimeline.pairedIndex(
                forPrimaryIndex: 3, primaryTimesUs: timesA, primarySyncIndex: 2,
                secondaryTimesUs: timesB, secondarySyncIndex: 8
            ),
            12
        )
        // Negative offset (-2 frames in A = -33,334 µs) maps to frame 0 of B.
        XCTAssertEqual(
            DualVideoSyncTimeline.pairedIndex(
                forPrimaryIndex: 0, primaryTimesUs: timesA, primarySyncIndex: 2,
                secondaryTimesUs: timesB, secondarySyncIndex: 8
            ),
            0
        )
        // Beyond end of B clamps cleanly and flags isSecondaryClamped.
        XCTAssertEqual(
            DualVideoSyncTimeline.pairedIndex(
                forPrimaryIndex: 9, primaryTimesUs: timesA, primarySyncIndex: 2,
                secondaryTimesUs: timesB, secondarySyncIndex: 8
            ),
            24
        )
        XCTAssertTrue(
            DualVideoSyncTimeline.isSecondaryClamped(
                forPrimaryIndex: 9, primaryTimesUs: timesA, primarySyncIndex: 2,
                secondaryTimesUs: timesB, secondarySyncIndex: 8
            )
        )
        XCTAssertFalse(
            DualVideoSyncTimeline.isSecondaryClamped(
                forPrimaryIndex: 3, primaryTimesUs: timesA, primarySyncIndex: 2,
                secondaryTimesUs: timesB, secondarySyncIndex: 8
            )
        )
        XCTAssertEqual(
            DualVideoSyncTimeline.relativeTimeUs(frameIndex: 4, frameTimesUs: timesA, syncIndex: 2),
            33_334
        )
        XCTAssertEqual(
            DualVideoSyncTimeline.pairedIndex(
                forPrimaryIndex: 0, primaryTimesUs: [], primarySyncIndex: 0,
                secondaryTimesUs: timesB, secondarySyncIndex: 0
            ),
            0
        )
    }

    // MARK: - Export schedule

    func testVideoExportScheduleWithoutKeyframesIsStrictlyMonotonic() {
        let times: [Int64] = (0..<5).map { Int64($0) * 33_333 }
        let schedule = AngleVideoExportSchedule.build(
            sourceFrameTimesUs: times,
            keyframes: [],
            playbackRate: 1.0
        )
        XCTAssertEqual(schedule.frames.count, 5)
        XCTAssertEqual(schedule.matchedKeyframeCount, 0)
        for pair in zip(schedule.frames, schedule.frames.dropFirst()) {
            XCTAssertGreaterThan(pair.1.outputPtsUs, pair.0.outputPtsUs)
        }
        XCTAssertGreaterThan(schedule.totalOutputDurationUs, schedule.frames.last!.outputPtsUs)
    }

    func testVideoExportScheduleInsertsHoldFramesAndScalesSlowMotion() {
        let times: [Int64] = (0..<6).map { Int64($0) * 33_333 }
        let keyframes = [
            AngleExportKeyframe(frameIndex: 1, sourcePtsUs: times[1], holdDurationUs: 1_000_000),
            AngleExportKeyframe(frameIndex: 4, sourcePtsUs: times[4] + 500, holdDurationUs: 500_000),
        ]
        let schedule = AngleVideoExportSchedule.build(
            sourceFrameTimesUs: times,
            keyframes: keyframes,
            playbackRate: 0.5,
            holdFps: 30.0
        )
        XCTAssertEqual(schedule.matchedKeyframeCount, 2)
        let holdFrames = schedule.frames.filter(\.isHoldFrame)
        XCTAssertEqual(holdFrames.count, 30 + 15)
        for pair in zip(schedule.frames, schedule.frames.dropFirst()) {
            XCTAssertGreaterThan(pair.1.outputPtsUs, pair.0.outputPtsUs)
        }
        // Normal playback delta at 0.5x is 2x source delta (~66,666 µs).
        XCTAssertEqual(schedule.frames[1].outputPtsUs - schedule.frames[0].outputPtsUs, 66_666)
    }

    func testClipBoundsForKeyframesClampsToVideoBounds() {
        let times: [Int64] = (0..<100).map { Int64($0) * 33_333 } // 0 ... ~3.3 s
        let bounds = AngleVideoExportSchedule.clipBoundsForKeyframes(
            sourceFrameTimesUs: times,
            keyframes: [AngleExportKeyframe(frameIndex: 10, sourcePtsUs: times[10], holdDurationUs: 1_000_000)],
            marginUs: 750_000
        )
        XCTAssertEqual(bounds?.startUs, 0)
        XCTAssertEqual(bounds?.endUs, times[10] + 750_000)
    }
}
