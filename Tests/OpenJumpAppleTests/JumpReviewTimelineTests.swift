import XCTest
import OpenJumpCore
@testable import OpenJumpApple

final class JumpReviewTimelineTests: XCTestCase {
    private func mark(_ kind: JumpEventKind, _ pts: Int64) -> JumpEventMark {
        JumpEventMark(kind: kind, frameIndex: 0, ptsUs: pts, previousPtsUs: nil, nextPtsUs: nil)
    }

    func testFlightStaysAtSourceTimesWithOptionalContact() {
        let flight = [mark(.takeoff, 200_000), mark(.landing, 785_000)]
        let jump = JumpReviewTimeline(events: flight)
        XCTAssertEqual(jump.intervals.map(\.start), [200_000])
        XCTAssertEqual(jump.intervals.map(\.end), [785_000])
        let drop = JumpReviewTimeline(events: flight + [mark(.initialContact, 125_000)])
        XCTAssertEqual(drop.intervals.map(\.kind), [.initialContact, .takeoff])
        XCTAssertEqual(drop.intervals.map(\.end), [200_000, 785_000])
    }

    func testUnknownAndIncompleteMeasurementsDoNotInventFlight() {
        XCTAssertTrue(JumpReviewTimeline(events: []).intervals.isEmpty)
        XCTAssertTrue(JumpReviewTimeline(events: [mark(.landing, 100)]).intervals.isEmpty)
        XCTAssertTrue(JumpReviewTimeline(events: [mark(.takeoff, 200), mark(.landing, 100)]).intervals.isEmpty)
    }

    func testScrubbingSnapsToSourceFramesAndStepsFromLastRequestedTime() {
        let times: [Int64] = [10_000, 20_000, 46_000, 81_000]
        let current = JumpReviewTimeline.snap(32_000, times: times)
        XCTAssertEqual(current, 20_000)
        XCTAssertEqual(FrameNavigation.steppedPtsUs(currentPtsUs: current, frameTimesUs: times, by: 1), 46_000)
        XCTAssertEqual(JumpReviewTimeline.snap(95_000, times: times), 81_000)
        XCTAssertEqual(JumpReviewTimeline.snap(35_000, times: []), 35_000)
    }

    func testActiveMarkMatchesExactAndNearestFrame() {
        let times: [Int64] = [100_000, 116_667, 133_333, 150_000]
        let takeoff = mark(.takeoff, 116_667)
        let landing = mark(.landing, 150_000)
        let timeline = JumpReviewTimeline(events: [takeoff, landing])

        // Exact match works with or without frame times.
        XCTAssertEqual(timeline.activeMark(at: 116_667, times: [])?.kind, .takeoff)
        XCTAssertEqual(timeline.activeMark(at: 150_000, times: times)?.kind, .landing)

        // Small rounding offset mapping to the same canonical frame still matches.
        XCTAssertEqual(timeline.activeMark(at: 116_900, times: times)?.kind, .takeoff)

        // Different frame does not match any mark.
        XCTAssertNil(timeline.activeMark(at: 133_333, times: times))
        XCTAssertNil(timeline.activeMark(at: 116_900, times: []))
    }

    func testActiveIntervalExcludesBoundariesAndMatchesPhases() {
        let timeline = JumpReviewTimeline(events: [
            mark(.initialContact, 100_000),
            mark(.takeoff, 250_000),
            mark(.landing, 700_000),
        ])

        XCTAssertNil(timeline.activeInterval(at: 99_999))
        XCTAssertNil(timeline.activeInterval(at: 100_000))
        XCTAssertEqual(timeline.activeInterval(at: 150_000)?.kind, .initialContact)
        XCTAssertEqual(timeline.activeInterval(at: 150_000)?.durationUs, 150_000)
        XCTAssertNil(timeline.activeInterval(at: 250_000))
        XCTAssertEqual(timeline.activeInterval(at: 400_000)?.kind, .takeoff)
        XCTAssertEqual(timeline.activeInterval(at: 400_000)?.durationUs, 450_000)
        XCTAssertNil(timeline.activeInterval(at: 700_000))
        XCTAssertNil(timeline.activeInterval(at: 750_000))

        let cmj = JumpReviewTimeline(events: [
            mark(.movementStart, 50_000),
            mark(.takeoff, 300_000),
            mark(.landing, 600_000),
        ])
        XCTAssertEqual(cmj.activeInterval(at: 150_000)?.kind, .movementStart)
    }

    func testStartAndIsAtEndHelpers() {
        let times: [Int64] = [20_000, 100_000, 500_000, 516_667]
        XCTAssertEqual(JumpReviewTimeline.startPtsUs(times: times), 20_000)
        XCTAssertEqual(JumpReviewTimeline.startPtsUs(times: []), 0)

        XCTAssertFalse(JumpReviewTimeline.isAtEnd(ptsUs: 516_667, durationUs: 0, times: times))
        XCTAssertFalse(JumpReviewTimeline.isAtEnd(ptsUs: 100_000, durationUs: 516_667, times: times))
        XCTAssertTrue(JumpReviewTimeline.isAtEnd(ptsUs: 500_000, durationUs: 516_667, times: times))
        XCTAssertTrue(JumpReviewTimeline.isAtEnd(ptsUs: 516_667, durationUs: 516_667, times: times))

        // Without frame times, falls back to durationUs and 50 ms tolerance.
        XCTAssertFalse(JumpReviewTimeline.isAtEnd(ptsUs: 900_000, durationUs: 1_000_000, times: []))
        XCTAssertTrue(JumpReviewTimeline.isAtEnd(ptsUs: 960_000, durationUs: 1_000_000, times: []))

        // Very short clip whose endPts <= tolerance only triggers at or past endPts.
        let shortTimes: [Int64] = [0, 16_667, 33_333]
        XCTAssertFalse(JumpReviewTimeline.isAtEnd(ptsUs: 0, durationUs: 33_333, times: shortTimes))
        XCTAssertTrue(JumpReviewTimeline.isAtEnd(ptsUs: 33_333, durationUs: 33_333, times: shortTimes))
    }

    func testFallbackSeekPtsUsClearsTimescale600Truncation() {
        XCTAssertEqual(JumpReviewTimeline.fallbackSeekPtsUs(for: 0), 0)
        XCTAssertEqual(JumpReviewTimeline.fallbackSeekPtsUs(for: -50), 0)

        // 120 fps on timescale 600: frame 1 = 5/600s = 8333.333... us, frame 2 = 10/600s = 16666.666... us.
        let frame1ExactUs = 5.0 * 1_000_000.0 / 600.0
        let frame2ExactUs = 10.0 * 1_000_000.0 / 600.0
        let frame3ExactUs = 15.0 * 1_000_000.0 / 600.0

        let seek1 = JumpReviewTimeline.fallbackSeekPtsUs(for: 8_333)
        let seek2 = JumpReviewTimeline.fallbackSeekPtsUs(for: 16_666)
        XCTAssertEqual(seek1, 8_334)
        XCTAssertEqual(seek2, 16_667)
        XCTAssertGreaterThan(Double(seek1), frame1ExactUs)
        XCTAssertLessThan(Double(seek1), frame2ExactUs)
        XCTAssertGreaterThan(Double(seek2), frame2ExactUs)
        XCTAssertLessThan(Double(seek2), frame3ExactUs)
    }

    func testRepeatingStepCadenceAcceleratesForFineAndCoarseSteps() {
        XCTAssertEqual(RepeatingStepCadence.initialDelayMs, 280)
        XCTAssertEqual(RepeatingStepCadence.intervalMs(stepCount: 0, isCoarse: false), 95)
        XCTAssertEqual(RepeatingStepCadence.intervalMs(stepCount: 5, isCoarse: false), 95)
        XCTAssertEqual(RepeatingStepCadence.intervalMs(stepCount: 6, isCoarse: false), 60)
        XCTAssertEqual(RepeatingStepCadence.intervalMs(stepCount: 20, isCoarse: false), 60)
        XCTAssertEqual(RepeatingStepCadence.intervalMs(stepCount: 0, isCoarse: true), 135)
        XCTAssertEqual(RepeatingStepCadence.intervalMs(stepCount: 5, isCoarse: true), 135)
        XCTAssertEqual(RepeatingStepCadence.intervalMs(stepCount: 6, isCoarse: true), 95)
        XCTAssertEqual(RepeatingStepCadence.intervalMs(stepCount: 20, isCoarse: true), 95)
    }
}
