import XCTest
@testable import OpenJumpCore

final class VideoPreflightReportTests: XCTestCase {
    private func cfrTimes(count: Int, fps: Double) -> [Int64] {
        let interval = Int64((1_000_000.0 / fps).rounded())
        return (0..<count).map { Int64($0) * interval }
    }

    func testCleanSixtyFpsJumpAndThirtyFpsEncoderVideos() {
        let jump = VideoPreflightEvaluator.evaluate(
            width: 1080, height: 1920, durationUs: 3_000_000,
            frameTimesUs: cfrTimes(count: 180, fps: 60), profile: .jump
        )
        XCTAssertTrue(jump.findings.isEmpty)
        XCTAssertTrue(jump.canAnalyze)
        XCTAssertEqual(jump.status, .clean)
        XCTAssertFalse(jump.hasIssues)
        XCTAssertEqual(jump.frameCount, 180)
        XCTAssertEqual(jump.medianFps, 60, accuracy: 0.05)
        XCTAssertEqual(jump.durationUs, 3_000_060)
        XCTAssertEqual(jump.resolutionText, "1080 × 1920")

        let encoder = VideoPreflightEvaluator.evaluate(
            width: 1280, height: 720, durationUs: 10_000_000,
            frameTimesUs: cfrTimes(count: 300, fps: 30), profile: .encoder
        )
        XCTAssertTrue(encoder.findings.isEmpty)
        XCTAssertTrue(encoder.canAnalyze)
        XCTAssertEqual(encoder.status, .clean)
        XCTAssertEqual(encoder.medianFps, 30, accuracy: 0.05)
    }

    func testFrameRateBoundariesAndTolerance() {
        // 15.0 fps rounded interval (66,667 us) yields 14.999925 fps and must
        // not be a blocker; 14.99 fps must be a blocker.
        let exactFifteen = VideoPreflightEvaluator.evaluate(
            width: 1280, height: 720, durationUs: 2_000_000,
            frameTimesUs: cfrTimes(count: 30, fps: 15.0), profile: .encoder
        )
        XCTAssertTrue(exactFifteen.blockers.isEmpty)
        XCTAssertEqual(exactFifteen.findings.map(\.code), [.lowFrameRate])
        XCTAssertEqual(exactFifteen.findings.first?.severity, .warning)
        XCTAssertEqual(exactFifteen.status, .checks)
        XCTAssertTrue(exactFifteen.canAnalyze)

        let below = VideoPreflightEvaluator.evaluate(
            width: 1280, height: 720, durationUs: 2_000_000,
            frameTimesUs: cfrTimes(count: 30, fps: 14.99), profile: .encoder
        )
        XCTAssertEqual(below.blockers.map(\.code), [.lowFrameRate])
        XCTAssertEqual(below.findings.first?.threshold, 15.0)
        XCTAssertEqual(below.status, .blocked)

        let above = VideoPreflightEvaluator.evaluate(
            width: 1280, height: 720, durationUs: 2_000_000,
            frameTimesUs: cfrTimes(count: 30, fps: 15.01), profile: .encoder
        )
        XCTAssertTrue(above.blockers.isEmpty)
        XCTAssertEqual(above.findings.first?.severity, .warning)

        // 29.99/30.0/29.9 at encoder recommended 30 fps.
        for (fps, shouldWarn) in [(30.0, false), (29.99, false), (29.9, true)] {
            let report = VideoPreflightEvaluator.evaluate(
                width: 1280, height: 720, durationUs: 2_000_000,
                frameTimesUs: cfrTimes(count: 60, fps: fps), profile: .encoder
            )
            XCTAssertEqual(report.findings.contains { $0.code == .lowFrameRate }, shouldWarn, "fps \(fps)")
            XCTAssertTrue(report.blockers.isEmpty)
        }

        let slowJump = VideoPreflightEvaluator.evaluate(
            width: 1080, height: 1920, durationUs: 2_000_000,
            frameTimesUs: cfrTimes(count: 60, fps: 30), profile: .jump
        )
        XCTAssertEqual(slowJump.warnings.map(\.code), [.lowFrameRate])
        XCTAssertTrue(slowJump.canAnalyze)
        XCTAssertEqual(slowJump.findings.first?.measured ?? 0, 30, accuracy: 0.1)
        XCTAssertEqual(slowJump.findings.first?.threshold, 60)
        XCTAssertEqual(slowJump.findings.first?.metric, .frameRate)
    }

    func testLowResolutionReportsFailingDimensionAndThreshold() {
        let tiny = VideoPreflightEvaluator.evaluate(
            width: 200, height: 200, durationUs: 2_000_000,
            frameTimesUs: cfrTimes(count: 60, fps: 30), profile: .encoder
        )
        XCTAssertEqual(tiny.blockers.map(\.code), [.lowResolution])
        XCTAssertEqual(tiny.findings.first?.measured, 200)
        XCTAssertEqual(tiny.findings.first?.threshold, 240)
        XCTAssertEqual(tiny.findings.first?.metric, .shortSidePx)
        XCTAssertFalse(tiny.canAnalyze)
        XCTAssertEqual(tiny.status, .blocked)

        let shortWarning = VideoPreflightEvaluator.evaluate(
            width: 640, height: 352, durationUs: 2_000_000,
            frameTimesUs: cfrTimes(count: 60, fps: 30), profile: .encoder
        )
        XCTAssertEqual(shortWarning.findings.map(\.code), [.lowResolution])
        XCTAssertEqual(shortWarning.findings.first?.severity, .warning)
        XCTAssertEqual(shortWarning.findings.first?.measured, 352)
        XCTAssertEqual(shortWarning.findings.first?.threshold, 360)
        XCTAssertEqual(shortWarning.findings.first?.metric, .shortSidePx)

        // Short side meets 360 but the long side fails 640: report the long side.
        let longSideOnly = VideoPreflightEvaluator.evaluate(
            width: 480, height: 360, durationUs: 2_000_000,
            frameTimesUs: cfrTimes(count: 60, fps: 30), profile: .encoder
        )
        XCTAssertEqual(longSideOnly.findings.map(\.code), [.lowResolution])
        XCTAssertEqual(longSideOnly.findings.first?.measured, 480)
        XCTAssertEqual(longSideOnly.findings.first?.threshold, 640)
        XCTAssertEqual(longSideOnly.findings.first?.metric, .longSidePx)

        let boundary = VideoPreflightEvaluator.evaluate(
            width: 640, height: 360, durationUs: 2_000_000,
            frameTimesUs: cfrTimes(count: 60, fps: 30), profile: .encoder
        )
        XCTAssertTrue(boundary.findings.isEmpty)

        let zero = VideoPreflightEvaluator.evaluate(
            width: 0, height: 720, durationUs: 2_000_000,
            frameTimesUs: cfrTimes(count: 60, fps: 30), profile: .encoder
        )
        XCTAssertEqual(zero.blockers.map(\.code), [.invalidDimensions])
        XCTAssertFalse(zero.canAnalyze)
    }

    func testTimestampContinuityFailuresAreBlockers() {
        let duplicateAndBackwards = VideoPreflightEvaluator.evaluate(
            width: 1080, height: 1920, durationUs: 2_000_000,
            frameTimesUs: [0, 16_667, 16_667, 50_001, 40_000, 56_667], profile: .jump
        )
        XCTAssertTrue(duplicateAndBackwards.blockers.contains { $0.code == .duplicateTimestamps })
        XCTAssertTrue(duplicateAndBackwards.blockers.contains { $0.code == .nonMonotonicTimestamps })
        XCTAssertFalse(duplicateAndBackwards.canAnalyze)
        XCTAssertEqual(duplicateAndBackwards.status, .blocked)
        XCTAssertEqual(
            duplicateAndBackwards.blockers.first { $0.code == .duplicateTimestamps }?.count, 1
        )
        XCTAssertEqual(
            duplicateAndBackwards.blockers.first { $0.code == .nonMonotonicTimestamps }?.count, 1
        )

        let duplicateOnly = VideoPreflightEvaluator.evaluate(
            width: 1280, height: 720, durationUs: 2_000_000,
            frameTimesUs: [0, 33_333, 33_333, 66_666, 100_000, 133_333, 166_666], profile: .encoder
        )
        XCTAssertEqual(duplicateOnly.blockers.map(\.code), [.duplicateTimestamps])
        XCTAssertEqual(duplicateOnly.status, .blocked)

        let backwardsOnly = VideoPreflightEvaluator.evaluate(
            width: 1280, height: 720, durationUs: 2_000_000,
            frameTimesUs: [0, 33_333, 66_666, 50_000, 83_333, 116_666], profile: .encoder
        )
        XCTAssertEqual(backwardsOnly.blockers.map(\.code), [.nonMonotonicTimestamps])

        // Blockers sort before warnings; order is stable within a severity.
        let severities = duplicateAndBackwards.findings.map(\.severity)
        XCTAssertEqual(severities, severities.sorted(by: >))

        let oneFrame = VideoPreflightEvaluator.evaluate(
            width: 1080, height: 1920, durationUs: 100_000,
            frameTimesUs: [0], profile: .jump
        )
        XCTAssertEqual(oneFrame.blockers.map(\.code), [.tooFewFrames])
        XCTAssertEqual(oneFrame.findings.first { $0.code == .tooFewFrames }?.count, 1)
        XCTAssertEqual(oneFrame.findings.first { $0.code == .tooFewFrames }?.metric, .frameCount)
        XCTAssertFalse(oneFrame.canAnalyze)

        let empty = VideoPreflightEvaluator.evaluate(
            width: 1080, height: 1920, durationUs: 0, frameTimesUs: [], profile: .jump
        )
        XCTAssertEqual(empty.blockers.map(\.code), [.tooFewFrames])
        XCTAssertEqual(empty.frameCount, 0)
        XCTAssertEqual(empty.medianFps, 0)
    }

    func testIsolatedDroppedFramesAreLargeGapWarnings() {
        // 60 fps, 2 s clip with two dropped frames: one 50 ms gap (3x median).
        let interval60 = Int64((1_000_000.0 / 60.0).rounded())
        let times = (0..<60).map { Int64($0) * interval60 }
            + (62..<120).map { Int64($0) * interval60 }
        let gap = VideoPreflightEvaluator.evaluate(
            width: 1080, height: 1920, durationUs: 2_000_000,
            frameTimesUs: times, profile: .jump
        )
        XCTAssertTrue(gap.warnings.contains { $0.code == .largeGap })
        let gapFinding = gap.findings.first { $0.code == .largeGap }
        XCTAssertEqual(gapFinding?.severity, .warning)
        XCTAssertEqual(gapFinding?.metric, .gapUs)
        XCTAssertEqual(gapFinding?.measured ?? 0, 50_001, accuracy: 1)
        XCTAssertEqual(gapFinding?.threshold, 33_334)
        XCTAssertEqual(gap.status, .checks)
        XCTAssertTrue(gap.canAnalyze)
        XCTAssertEqual(gap.gapThresholdUs, 33_334)

        // 30 fps encoder clip with two dropped frames (~100 ms gap) also warns.
        let interval30 = Int64((1_000_000.0 / 30.0).rounded())
        let encoderTimes = (0..<30).map { Int64($0) * interval30 }
            + (32..<60).map { Int64($0) * interval30 }
        let encoderGap = VideoPreflightEvaluator.evaluate(
            width: 1280, height: 720, durationUs: 2_000_000,
            frameTimesUs: encoderTimes, profile: .encoder
        )
        XCTAssertTrue(encoderGap.warnings.contains { $0.code == .largeGap })
        XCTAssertEqual(encoderGap.status, .checks)
    }

    func testIrregularIntervalsAndLargeGapWarnings() {
        let irregularTimes: [Int64] = [
            0, 16_667, 33_334, 133_334, 233_334, 250_001, 266_668,
        ]
        let irregular = VideoPreflightEvaluator.evaluate(
            width: 1080, height: 1920, durationUs: 2_000_000,
            frameTimesUs: irregularTimes, profile: .jump
        )
        XCTAssertTrue(irregular.warnings.contains { $0.code == .irregularTimestamps })
        XCTAssertTrue(irregular.warnings.contains { $0.code == .largeGap })
        let irregularFinding = irregular.findings.first { $0.code == .irregularTimestamps }
        XCTAssertEqual(irregularFinding?.count ?? 0, 2)
        XCTAssertEqual(irregularFinding?.metric, .intervalCount)
        XCTAssertEqual(irregular.maxGapUs, 100_000)
        XCTAssertEqual(irregular.irregularIntervalCount, 2)
        XCTAssertEqual(irregular.status, .checks)
        XCTAssertTrue(irregular.canAnalyze)
    }

    func testHugeTimestampsAndDurationDoNotTrapOrOverflow() {
        // 4e18 us delta: median*2 fits, median*3 would overflow (old trap).
        let huge = VideoPreflightEvaluator.evaluate(
            width: 1080, height: 1920, durationUs: 0,
            frameTimesUs: [0, 4_000_000_000_000_000_000], profile: .jump
        )
        XCTAssertEqual(huge.blockers.map(\.code), [.lowFrameRate])
        XCTAssertTrue(huge.warnings.contains { $0.code == .longDuration })
        XCTAssertEqual(huge.status, .blocked)
        XCTAssertEqual(huge.durationUs, 8_000_000_000_000_000_000)

        // One tiny gap and one enormous gap: gap/irregular computed via Double
        // and median*2; no trap, largeGap reports the failing measured value.
        let mixed = VideoPreflightEvaluator.evaluate(
            width: 1080, height: 1920, durationUs: 0,
            frameTimesUs: [0, 1, 4_000_000_000_000_000_000], profile: .jump
        )
        let gap = mixed.findings.first { $0.code == .largeGap }
        XCTAssertEqual(gap?.measured ?? 0, 3_999_999_999_999_999_999, accuracy: 1e6)
        XCTAssertEqual(gap?.threshold, 2)
        XCTAssertTrue(mixed.findings.contains { $0.code == .irregularTimestamps })
        XCTAssertEqual(mixed.durationUs, 4_000_000_000_000_000_002)

        // Subtraction overflow between min and max PTS is reported, not trapped.
        let subtractOverflow = VideoPreflightEvaluator.evaluate(
            width: 1080, height: 1920, durationUs: 2_000_000,
            frameTimesUs: [Int64.min, Int64.max], profile: .encoder
        )
        XCTAssertTrue(subtractOverflow.blockers.contains { $0.code == .nonMonotonicTimestamps })
    }

    func testDurationWarningsUseInclusiveFrameSpan() {
        // 60 frames at 60 fps = 1,000,020 us inclusive: just over the 1 s floor.
        let oneSecond = VideoPreflightEvaluator.evaluate(
            width: 1080, height: 1920, durationUs: 0,
            frameTimesUs: cfrTimes(count: 60, fps: 60), profile: .jump
        )
        XCTAssertFalse(oneSecond.warnings.contains { $0.code == .shortDuration })
        XCTAssertEqual(oneSecond.durationUs, 1_000_020)

        let short = VideoPreflightEvaluator.evaluate(
            width: 1080, height: 1920, durationUs: 200_000,
            frameTimesUs: cfrTimes(count: 6, fps: 60), profile: .encoder
        )
        XCTAssertTrue(short.warnings.contains { $0.code == .shortDuration })
        XCTAssertEqual(short.findings.first { $0.code == .shortDuration }?.metric, .durationUs)
        XCTAssertEqual(short.findings.first { $0.code == .shortDuration }?.measured, 200_000)

        // Span wins when the container duration is zero.
        let span = VideoPreflightEvaluator.evaluate(
            width: 1080, height: 1920, durationUs: 0,
            frameTimesUs: [1_000_000, 1_016_667, 1_033_334, 1_050_001, 1_066_668, 1_083_335],
            profile: .encoder
        )
        XCTAssertEqual(span.durationUs, 100_002)

        let long = VideoPreflightEvaluator.evaluate(
            width: 1080, height: 1920, durationUs: 200_000_000,
            frameTimesUs: cfrTimes(count: 2, fps: 60), profile: .encoder
        )
        XCTAssertTrue(long.warnings.contains { $0.code == .longDuration })
        XCTAssertEqual(long.findings.first { $0.code == .longDuration }?.threshold, 180_000_000)

        XCTAssertEqual(
            VideoPreflightEvaluator.inclusiveFrameSpanUs(frameTimesUs: cfrTimes(count: 2, fps: 60)),
            33_334
        )
        XCTAssertEqual(
            VideoPreflightEvaluator.inclusiveFrameSpanUs(frameTimesUs: [0, 1_000, 2_000, 3_000, 50_000]),
            52_000
        )
        XCTAssertNil(VideoPreflightEvaluator.inclusiveFrameSpanUs(frameTimesUs: [0]))
        XCTAssertEqual(
            VideoPreflightEvaluator.inclusiveFrameSpanUs(frameTimesUs: [0, Int64.max]),
            Int64.max
        )
    }
}
