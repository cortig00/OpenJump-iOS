import XCTest
@testable import OpenJumpCore

final class LiveEncoderEngineTests: XCTestCase {
    private let pxPerMeter = 400.0
    private let originX = 320.0
    private let originY = 480.0

    private func makeCalibration(frameIndex: Int = 0) throws -> MetricCalibration {
        try MetricScale.create(
            frameIndex: frameIndex,
            pointA: ImagePoint(x: 100, y: 200),
            pointB: ImagePoint(x: 280, y: 200),
            referenceLengthM: 180.0 / pxPerMeter
        )
    }

    private func obs(
        tsUs: Int64,
        heightM: Double,
        xMeters: Double = 0.0,
        status: TrackingStatus = .tracked,
        confidence: Double = 0.96
    ) -> TrackingObservation {
        let point: TrackingPoint? = (status == .lost) ? nil : TrackingPoint(
            x: originX + xMeters * pxPerMeter,
            y: originY - heightM * pxPerMeter
        )
        return TrackingObservation(
            timestampUs: tsUs,
            point: point,
            confidence: status == .lost ? 0.0 : confidence,
            status: status
        )
    }

    private func appendLinear(
        into list: inout [TrackingObservation],
        startUs: inout Int64,
        durationSec: Double,
        fps: Double,
        fromY: Double,
        toY: Double,
        fromX: Double = 0.0,
        toX: Double = 0.0,
        status: TrackingStatus = .tracked
    ) {
        let dtUs = Int64((1_000_000.0 / fps).rounded())
        let steps = max(1, Int((durationSec * fps).rounded()))
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            let y = fromY + (toY - fromY) * t
            let x = fromX + (toX - fromX) * t
            startUs += dtUs
            list.append(obs(tsUs: startUs, heightM: y, xMeters: x, status: status))
        }
    }

    func testBenchPressAt30FpsDetectsMultipleRepsVelocityLossAndCutoffAlerts() throws {
        let engine = LiveEncoderEngine(
            exercise: .benchPress,
            calibration: try makeCalibration(),
            origin: TrackingPoint(x: originX, y: originY),
            alertConfig: LiveEncoderAlertConfig(
                minVelocityMps: 0.45,
                maxVelocityLossPercent: 20.0
            )
        )
        var frames: [TrackingObservation] = []
        var ts: Int64 = 0
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.5, fps: 30, fromY: 0, toY: 0)
        // Rep 1: fast (0.40 m / 0.55 s ≈ 0.73 m/s)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.8, fps: 30, fromY: 0, toY: -0.40)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.1, fps: 30, fromY: -0.40, toY: -0.40)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.55, fps: 30, fromY: -0.40, toY: 0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.5, fps: 30, fromY: 0, toY: 0)
        // Rep 2: moderate (~0.57 m/s, ~22% loss)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.8, fps: 30, fromY: 0, toY: -0.40)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.1, fps: 30, fromY: -0.40, toY: -0.40)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.70, fps: 30, fromY: -0.40, toY: 0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.5, fps: 30, fromY: 0, toY: 0)
        // Rep 3: slow (~0.36 m/s, below min velocity 0.45 AND loss >= 20%)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.8, fps: 30, fromY: 0, toY: -0.40)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.1, fps: 30, fromY: -0.40, toY: -0.40)
        appendLinear(into: &frames, startUs: &ts, durationSec: 1.10, fps: 30, fromY: -0.40, toY: 0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.6, fps: 30, fromY: 0, toY: 0)

        var emitted: [LiveEncoderRep] = []
        for f in frames {
            let upd = engine.processFrame(observation: f)
            if let rep = upd.newlyCompletedRep {
                emitted.append(rep)
            }
        }
        XCTAssertEqual(emitted.count, 3)
        XCTAssertEqual(emitted[0].alertKind, .none)
        XCTAssertEqual(emitted[0].velocityLossPercent, 0.0, accuracy: 1e-9)
        XCTAssertNil(emitted[0].peakVelocityMps, "Peak velocity must stay nil at 30 fps")
        XCTAssertGreaterThan(emitted[1].velocityLossPercent, 15.0)
        XCTAssertEqual(emitted[2].alertKind, .both)
        XCTAssertGreaterThan(emitted[2].romMeters, 0.32)
    }

    func testDeadliftAt60FpsEmitsRepImmediatelyAtLockoutAndComputesPeakVelocity() throws {
        let engine = LiveEncoderEngine(
            exercise: .deadlift,
            calibration: try makeCalibration(),
            origin: TrackingPoint(x: originX, y: originY)
        )
        var frames: [TrackingObservation] = []
        var ts: Int64 = 0
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.4, fps: 60, fromY: 0, toY: 0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.7, fps: 60, fromY: 0, toY: 0.55)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.6, fps: 60, fromY: 0.55, toY: 0.55)

        var emitted: [LiveEncoderRep] = []
        for f in frames {
            if let rep = engine.processFrame(observation: f).newlyCompletedRep {
                emitted.append(rep)
            }
        }
        XCTAssertEqual(emitted.count, 1)
        XCTAssertGreaterThan(emitted[0].mcvMps, 0.55)
        XCTAssertNotNil(emitted[0].peakVelocityMps)
        XCTAssertNil(emitted[0].eccentricTimeSec)
        XCTAssertGreaterThan(emitted[0].romMeters, 0.45)

        // Final analysis fallback preserves the deadlift even without lowering.
        let final = try XCTUnwrap(engine.buildFinalAnalysis(setup: try EncoderSetup(exercise: .deadlift, loadKg: 120)))
        XCTAssertEqual(final.repetitions.count, 1)
    }

    func testTouchAndGoSquatsDoNotMissConsecutiveReps() throws {
        let engine = LiveEncoderEngine(
            exercise: .squat,
            calibration: try makeCalibration(),
            origin: TrackingPoint(x: originX, y: originY)
        )
        var frames: [TrackingObservation] = []
        var ts: Int64 = 0
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.4, fps: 60, fromY: 0, toY: 0)
        for _ in 0..<3 {
            appendLinear(into: &frames, startUs: &ts, durationSec: 0.75, fps: 60, fromY: 0, toY: -0.55)
            appendLinear(into: &frames, startUs: &ts, durationSec: 0.60, fps: 60, fromY: -0.55, toY: 0)
        }
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.5, fps: 60, fromY: 0, toY: 0)

        let emitted = frames.compactMap { engine.processFrame(observation: $0).newlyCompletedRep }
        XCTAssertEqual(emitted.count, 3)
        XCTAssertEqual(emitted.map(\.repNumber), [1, 2, 3])
    }

    func testTinyWalkoutJitterDoesNotTriggerFalseRepetitions() throws {
        let engine = LiveEncoderEngine(
            exercise: .squat,
            calibration: try makeCalibration(),
            origin: TrackingPoint(x: originX, y: originY)
        )
        var frames: [TrackingObservation] = []
        var ts: Int64 = 0
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.4, fps: 60, fromY: 0, toY: 0)
        for _ in 0..<4 {
            appendLinear(into: &frames, startUs: &ts, durationSec: 0.35, fps: 60, fromY: 0, toY: -0.09)
            appendLinear(into: &frames, startUs: &ts, durationSec: 0.35, fps: 60, fromY: -0.09, toY: 0)
        }
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.4, fps: 60, fromY: 0, toY: 0)

        let emitted = frames.compactMap { engine.processFrame(observation: $0).newlyCompletedRep }
        XCTAssertTrue(emitted.isEmpty)
    }

    func testSustainedTrackingLossResetsActivePhaseWithoutEmittingPhantomRep() throws {
        let engine = LiveEncoderEngine(
            exercise: .squat,
            calibration: try makeCalibration(),
            origin: TrackingPoint(x: originX, y: originY)
        )
        var frames: [TrackingObservation] = []
        var ts: Int64 = 0
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.4, fps: 60, fromY: 0, toY: 0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.7, fps: 60, fromY: 0, toY: -0.50)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.3, fps: 60, fromY: -0.50, toY: -0.30)
        // Sustained 6-frame tracking loss (> maximumBridgedMissingFrames = 2)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.10, fps: 60, fromY: -0.30, toY: -0.30, status: .lost)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.3, fps: 60, fromY: -0.30, toY: 0.0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.5, fps: 60, fromY: 0.0, toY: 0.0)

        let emitted = frames.compactMap { engine.processFrame(observation: $0).newlyCompletedRep }
        XCTAssertTrue(emitted.isEmpty)
    }

    func testBoundedOneTwoFrameLossMidPhaseAndTurnaroundRetainsRepsAt60Fps() throws {
        let engine = LiveEncoderEngine(
            exercise: .squat,
            calibration: try makeCalibration(),
            origin: TrackingPoint(x: originX, y: originY)
        )
        var frames: [TrackingObservation] = []
        var ts: Int64 = 0
        let dt: Int64 = 16_667
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.4, fps: 60, fromY: 0, toY: 0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.4, fps: 60, fromY: 0, toY: -0.28)
        // 2 explicit lost frames mid-eccentric
        ts += dt; frames.append(obs(tsUs: ts, heightM: -0.29, status: .lost))
        ts += dt; frames.append(obs(tsUs: ts, heightM: -0.30, status: .lost))
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.35, fps: 60, fromY: -0.32, toY: -0.52)
        // 1 lost frame at turnaround
        ts += dt; frames.append(obs(tsUs: ts, heightM: -0.52, status: .lost))
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.35, fps: 60, fromY: -0.50, toY: -0.22)
        // 2 lost frames mid-concentric
        ts += dt; frames.append(obs(tsUs: ts, heightM: -0.20, status: .lost))
        ts += dt; frames.append(obs(tsUs: ts, heightM: -0.18, status: .lost))
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.28, fps: 60, fromY: -0.16, toY: 0.0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.5, fps: 60, fromY: 0.0, toY: 0.0)

        let emitted = frames.compactMap { engine.processFrame(observation: $0).newlyCompletedRep }
        XCTAssertEqual(emitted.count, 1)
    }

    func testMixedExplicitAndAbsentFramesShareOneBoundedBudgetAt60Fps() throws {
        let engine = LiveEncoderEngine(
            exercise: .squat,
            calibration: try makeCalibration(),
            origin: TrackingPoint(x: originX, y: originY)
        )
        var frames: [TrackingObservation] = []
        var ts: Int64 = 0
        let dt: Int64 = 16_667
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.4, fps: 60, fromY: 0, toY: 0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.7, fps: 60, fromY: 0, toY: -0.50)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.3, fps: 60, fromY: -0.50, toY: -0.28)
        // 2 explicit LOST frames + 2 skipped camera frames (= 4 total missing > 2 budget)
        ts += dt; frames.append(obs(tsUs: ts, heightM: -0.26, status: .lost))
        ts += dt; frames.append(obs(tsUs: ts, heightM: -0.24, status: .lost))
        ts += 3 * dt // skips 2 frames before the next delivered measurement
        frames.append(obs(tsUs: ts, heightM: -0.18))
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.25, fps: 60, fromY: -0.18, toY: 0.0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.5, fps: 60, fromY: 0.0, toY: 0.0)

        let emitted = frames.compactMap { engine.processFrame(observation: $0).newlyCompletedRep }
        XCTAssertTrue(emitted.isEmpty, "Combined explicit LOST + dropped frames must exceed shared budget")
    }

    func testAutoStopIgnoresIdleBeforeFirstRepCountsDownResetsOnNewRepAndTriggersOnce() throws {
        let engine = LiveEncoderEngine(
            exercise: .benchPress,
            calibration: try makeCalibration(),
            origin: TrackingPoint(x: originX, y: originY),
            alertConfig: LiveEncoderAlertConfig(autoStopIdleSeconds: 5)
        )
        var frames: [TrackingObservation] = []
        var ts: Int64 = 0
        // 7 s idle before rep 1 must NOT trigger auto-stop.
        appendLinear(into: &frames, startUs: &ts, durationSec: 7.0, fps: 30, fromY: 0, toY: 0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.7, fps: 30, fromY: 0, toY: -0.40)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.55, fps: 30, fromY: -0.40, toY: 0)
        // 3.5 s idle after rep 1 -> should enter countdown but NOT trigger yet.
        appendLinear(into: &frames, startUs: &ts, durationSec: 3.5, fps: 30, fromY: 0, toY: 0)
        // Rep 2 resets countdown.
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.7, fps: 30, fromY: 0, toY: -0.40)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.55, fps: 30, fromY: -0.40, toY: 0)
        // 6.5 s idle triggers auto-stop exactly once.
        appendLinear(into: &frames, startUs: &ts, durationSec: 6.5, fps: 30, fromY: 0, toY: 0)

        var sawCountdown = false
        var triggerCount = 0
        for f in frames {
            let upd = engine.processFrame(observation: f)
            if upd.autoStopCountdownSec != nil { sawCountdown = true }
            if upd.autoStopTriggered { triggerCount += 1 }
        }
        XCTAssertEqual(engine.repetitions.count, 2)
        XCTAssertTrue(sawCountdown)
        XCTAssertEqual(triggerCount, 1)
    }

    func testBuildFinalAnalysisTrimsDeadIdleMarginsPreservingExactMetrics() throws {
        let engine = LiveEncoderEngine(
            exercise: .squat,
            calibration: try makeCalibration(),
            origin: TrackingPoint(x: originX, y: originY)
        )
        var frames: [TrackingObservation] = []
        var ts: Int64 = 0
        appendLinear(into: &frames, startUs: &ts, durationSec: 5.0, fps: 60, fromY: 0, toY: 0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.8, fps: 60, fromY: 0, toY: -0.55)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.6, fps: 60, fromY: -0.55, toY: 0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 5.0, fps: 60, fromY: 0, toY: 0)

        for f in frames { _ = engine.processFrame(observation: f) }
        let setup = try EncoderSetup(exercise: .squat, loadKg: 80)
        let trimmed = try XCTUnwrap(engine.buildFinalAnalysis(setup: setup))
        var offlineCfg = EncoderAnalysisConfig()
        offlineCfg.minimumPhaseDisplacementM = LiveEncoderConfig.minimumDisplacementFor(.squat)
        let untrimmed = try EncoderAnalyzer.analyze(
            setup: setup,
            timingDecision: VideoTimingDecision(mode: .realTime),
            calibration: makeCalibration(),
            observations: frames,
            config: offlineCfg,
            maximumBridgedMissingFrames: 2
        )

        XCTAssertLessThan(trimmed.samples.count, untrimmed.samples.count - 300)
        XCTAssertEqual(trimmed.repetitions.count, untrimmed.repetitions.count)
        XCTAssertEqual(
            trimmed.repetitions[0].metric(.mcv)?.value ?? -1,
            untrimmed.repetitions[0].metric(.mcv)?.value ?? -2,
            accuracy: 1e-12
        )
        XCTAssertEqual(
            trimmed.repetitions[0].metric(.rom)?.value ?? -1,
            untrimmed.repetitions[0].metric(.rom)?.value ?? -2,
            accuracy: 1e-12
        )
    }

    func testRomConsistencyAlertAndEccentricPauseCueFireOnceAtTarget() throws {
        let engine = LiveEncoderEngine(
            exercise: .squat,
            calibration: try makeCalibration(),
            origin: TrackingPoint(x: originX, y: originY),
            alertConfig: LiveEncoderAlertConfig(
                romDropThresholdPercent: 15,
                eccentricPauseCueSeconds: 2
            )
        )
        var frames: [TrackingObservation] = []
        var ts: Int64 = 0
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.4, fps: 30, fromY: 0, toY: 0)
        // Rep 1: full 0.55 m depth with 2.4 s bottom pause
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.8, fps: 30, fromY: 0, toY: -0.55)
        appendLinear(into: &frames, startUs: &ts, durationSec: 2.4, fps: 30, fromY: -0.55, toY: -0.55)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.65, fps: 30, fromY: -0.55, toY: 0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.5, fps: 30, fromY: 0, toY: 0)
        // Rep 2: shallow 0.40 m (~27% drop -> shortRomAlert)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.7, fps: 30, fromY: 0, toY: -0.40)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.55, fps: 30, fromY: -0.40, toY: 0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.5, fps: 30, fromY: 0, toY: 0)

        var pauseCueCount = 0
        var emitted: [LiveEncoderRep] = []
        for f in frames {
            let upd = engine.processFrame(observation: f)
            if upd.eccentricPauseCueTriggered { pauseCueCount += 1 }
            if let rep = upd.newlyCompletedRep { emitted.append(rep) }
        }
        XCTAssertEqual(pauseCueCount, 1)
        XCTAssertEqual(emitted.count, 2)
        XCTAssertFalse(emitted[0].shortRomAlert)
        XCTAssertNil(emitted[0].romDropPercent)
        XCTAssertTrue(emitted[1].shortRomAlert)
        XCTAssertGreaterThan(emitted[1].romDropPercent ?? 0, 15.0)
    }

    func testLiveOlympicSnatchAndCleanAbsorbCatchRecoveryAndRejectFloorBounce() throws {
        // Snatch: 2 pulls with catch dip + stand-up recovery
        let snatch = LiveEncoderEngine(
            exercise: .snatch,
            calibration: try makeCalibration(),
            origin: TrackingPoint(x: originX, y: originY)
        )
        var sFrames: [TrackingObservation] = []
        var ts: Int64 = 0
        appendLinear(into: &sFrames, startUs: &ts, durationSec: 0.4, fps: 60, fromY: 0, toY: 0)
        for _ in 0..<2 {
            appendLinear(into: &sFrames, startUs: &ts, durationSec: 0.65, fps: 60, fromY: 0, toY: 1.15)
            // Catch dip + stand-up recovery (must NOT count as rep 2!)
            appendLinear(into: &sFrames, startUs: &ts, durationSec: 0.25, fps: 60, fromY: 1.15, toY: 0.78)
            appendLinear(into: &sFrames, startUs: &ts, durationSec: 0.50, fps: 60, fromY: 0.78, toY: 1.25)
            // Return to floor
            appendLinear(into: &sFrames, startUs: &ts, durationSec: 0.60, fps: 60, fromY: 1.25, toY: 0.0)
            appendLinear(into: &sFrames, startUs: &ts, durationSec: 0.50, fps: 60, fromY: 0.0, toY: 0.0)
        }
        let snatchReps = sFrames.compactMap { snatch.processFrame(observation: $0).newlyCompletedRep }
        XCTAssertEqual(snatchReps.count, 2)

        // Clean: overhead free-fall drop + fast bounce must NOT emit a second rep
        let clean = LiveEncoderEngine(
            exercise: .clean,
            calibration: try makeCalibration(),
            origin: TrackingPoint(x: originX, y: originY)
        )
        var cFrames: [TrackingObservation] = []
        ts = 0
        appendLinear(into: &cFrames, startUs: &ts, durationSec: 0.4, fps: 60, fromY: 0, toY: 0)
        appendLinear(into: &cFrames, startUs: &ts, durationSec: 0.55, fps: 60, fromY: 0, toY: 0.85)
        appendLinear(into: &cFrames, startUs: &ts, durationSec: 0.35, fps: 60, fromY: 0.85, toY: 0.85)
        // Free-fall drop (> 2.6 m/s downward) + rapid rebound bounce (> 3.2 m/s upward)
        appendLinear(into: &cFrames, startUs: &ts, durationSec: 0.28, fps: 60, fromY: 0.85, toY: 0.0)
        appendLinear(into: &cFrames, startUs: &ts, durationSec: 0.09, fps: 60, fromY: 0.0, toY: 0.36)
        appendLinear(into: &cFrames, startUs: &ts, durationSec: 0.14, fps: 60, fromY: 0.36, toY: 0.0)
        appendLinear(into: &cFrames, startUs: &ts, durationSec: 0.60, fps: 60, fromY: 0.0, toY: 0.0)
        let cleanReps = cFrames.compactMap { clean.processFrame(observation: $0).newlyCompletedRep }
        XCTAssertEqual(cleanReps.count, 1)
    }

    func testLiveBarPathNormalizesOriginAndComputesHorizontalDrift() {
        let raw = [
            LiveBarPathPoint(xMeters: 0.10, yMeters: 0.50, velocityYMps: -0.3, phase: .eccentric),
            LiveBarPathPoint(xMeters: 0.16, yMeters: 0.25, velocityYMps: -0.1, phase: .eccentric),
            LiveBarPathPoint(xMeters: 0.07, yMeters: 0.48, velocityYMps: 0.6, phase: .concentric),
        ]
        let snap = LiveBarPathAnalyzer.fromPoints(raw)
        XCTAssertNotNil(snap)
        XCTAssertEqual(snap!.points[0].xMeters, 0.0, accuracy: 1e-12)
        XCTAssertEqual(snap!.points[0].yMeters, 0.0, accuracy: 1e-12)
        XCTAssertEqual(snap!.maxPositiveXMeters, 0.06, accuracy: 1e-9)
        XCTAssertEqual(snap!.maxNegativeXMeters, 0.03, accuracy: 1e-9)
        XCTAssertEqual(snap!.horizontalDriftMeters, 0.09, accuracy: 1e-9)
        XCTAssertNil(LiveBarPathAnalyzer.fromPoints(Array(raw.prefix(2))))
    }

    func testLiveObliquePerspectiveRectifiesBenchPressJCurveInRealTime() throws {
        let scalePxPerM = 250.0
        let plateDiameterM = 0.45
        let radiusM = plateDiameterM * 0.5
        let yawRad = 30.0 * Double.pi / 180.0
        let pitchRad = 20.0 * Double.pi / 180.0
        let l11 = scalePxPerM * radiusM * cos(yawRad)
        let l21 = -scalePxPerM * radiusM * sin(pitchRad) * sin(yawRad)
        let l22 = scalePxPerM * radiusM * cos(pitchRad)
        let sXX = l11 * l11
        let sXY = l11 * l21
        let sYY = l21 * l21 + l22 * l22
        let traceHalf = 0.5 * (sXX + sYY)
        let disc = hypot(0.5 * (sXX - sYY), sXY)
        let majorPx = 2.0 * sqrt(traceHalf + disc)
        let minorPx = 2.0 * sqrt(traceHalf - disc)
        let phi = 0.5 * atan2(2.0 * sXY, sXX - sYY)

        let detection = PlateDetection(
            center: TrackingPoint(x: originX, y: originY),
            diameterPx: majorPx,
            confidence: 0.95,
            perspectiveRatio: minorPx / majorPx,
            mode: .auto,
            ellipseMajorAxisPx: majorPx,
            ellipseMinorAxisPx: minorPx,
            ellipseAngleRadians: phi,
            autoCalibrationAccepted: true,
            source: .contourEllipse
        )
        let calibration = try detection.makeCalibration(frameIndex: 0, referenceLengthM: plateDiameterM)
        let engine = LiveEncoderEngine(
            exercise: .benchPress,
            calibration: calibration,
            origin: TrackingPoint(x: originX, y: originY),
            alertConfig: LiveEncoderAlertConfig(barPathMode: .liveAndSummary)
        )

        var frames: [TrackingObservation] = []
        var ts: Int64 = 0
        let fps = 60.0
        let dtUs = Int64((1_000_000.0 / fps).rounded())

        func push(dX: Double, dY: Double) {
            ts += dtUs
            frames.append(TrackingObservation(
                timestampUs: ts,
                point: TrackingPoint(
                    x: originX + scalePxPerM * cos(yawRad) * dX,
                    y: originY - scalePxPerM * sin(pitchRad) * sin(yawRad) * dX
                        - scalePxPerM * cos(pitchRad) * dY
                ),
                confidence: 0.96,
                status: .tracked
            ))
        }

        for _ in 0..<24 { push(dX: 0, dY: 0) }
        for i in 1...42 {
            let s = 0.5 * (1.0 - cos(.pi * Double(i) / 42.0))
            push(dX: 0.15 * s, dY: -0.40 * s)
        }
        for i in 1...36 {
            let s = 0.5 * (1.0 - cos(.pi * Double(i) / 36.0))
            push(dX: 0.15 * (1.0 - s), dY: -0.40 * (1.0 - s))
        }
        for _ in 0..<30 { push(dX: 0, dY: 0) }

        var lastPath: LiveBarPathSnapshot?
        var emitted: [LiveEncoderRep] = []
        for f in frames {
            let upd = engine.processFrame(observation: f)
            if let p = upd.liveBarPath { lastPath = p }
            if let r = upd.newlyCompletedRep { emitted.append(r) }
        }
        XCTAssertEqual(emitted.count, 1)
        XCTAssertEqual(emitted[0].romMeters, 0.40, accuracy: 0.025)
        XCTAssertEqual(lastPath?.horizontalDriftMeters ?? -1, 0.15, accuracy: 0.015)
    }

    func testAlertConfigDecodesLegacyJsonWithoutNewFields() throws {
        let legacyJSON = """
        {
          "voiceEnabled": false,
          "voiceMode": "limit_only",
          "beepsEnabled": true,
          "maxVelocityLossPercent": 15.0
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(LiveEncoderAlertConfig.self, from: legacyJSON)
        XCTAssertFalse(decoded.voiceEnabled)
        XCTAssertEqual(decoded.voiceMode, .limitOnly)
        XCTAssertEqual(decoded.maxVelocityLossPercent, 15.0)
        XCTAssertEqual(decoded.startCountdownSeconds, 3)
        XCTAssertTrue(decoded.autoLockFocusDuringSet)
        XCTAssertTrue(decoded.showHorizonLevel)
        XCTAssertTrue(decoded.showTodaySessionStrip)
    }

    func testAlertConfigValidatesStartCountdownOptions() throws {
        for valid in [0, 3, 5, 10] {
            XCTAssertNoThrow(try LiveEncoderAlertConfig(startCountdownSeconds: valid).validate())
        }
        XCTAssertThrowsError(try LiveEncoderAlertConfig(startCountdownSeconds: 7).validate())
        XCTAssertThrowsError(try LiveEncoderAlertConfig(startCountdownSeconds: -1).validate())
    }

    func testBuildFinalAnalysisPreservesTrailingLockoutRepWhenOfflineDropsIt() throws {
        let engine = LiveEncoderEngine(
            exercise: .deadlift,
            calibration: try makeCalibration(),
            origin: TrackingPoint(x: originX, y: originY)
        )
        var frames: [TrackingObservation] = []
        var ts: Int64 = 0
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.4, fps: 60, fromY: 0, toY: 0)
        // Rep 1: full lift + lower
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.65, fps: 60, fromY: 0, toY: 0.55)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.25, fps: 60, fromY: 0.55, toY: 0.55)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.70, fps: 60, fromY: 0.55, toY: 0)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.4, fps: 60, fromY: 0, toY: 0)
        // Rep 2: lift stopped right at lockout without lowering
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.70, fps: 60, fromY: 0, toY: 0.55)
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.45, fps: 60, fromY: 0.55, toY: 0.55)

        let liveReps = frames.compactMap { engine.processFrame(observation: $0).newlyCompletedRep }
        XCTAssertEqual(liveReps.count, 2)
        let setup = try EncoderSetup(exercise: .deadlift, loadKg: 100)
        let final = try XCTUnwrap(engine.buildFinalAnalysis(setup: setup))
        XCTAssertEqual(final.repetitions.count, 2)
        XCTAssertEqual(final.repetitions.map(\.ordinal), [0, 1])
        XCTAssertEqual(final.repetitions[1].quality, .valid)
    }

    func testSynthesizedRepetitionWithNoisySamplesIsMarkedUncertain() throws {
        let engine = LiveEncoderEngine(
            exercise: .deadlift,
            calibration: try makeCalibration(),
            origin: TrackingPoint(x: originX, y: originY)
        )
        var frames: [TrackingObservation] = []
        var ts: Int64 = 0
        let dtUs: Int64 = 16_667
        // Quiet baseline
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.4, fps: 60, fromY: 0, toY: 0)
        // Concentric-only lift with uncertain/low-confidence tracking so it is synthesized
        let steps = 42
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            ts += dtUs
            frames.append(obs(tsUs: ts, heightM: 0.55 * t, status: .uncertain, confidence: 0.42))
        }
        // Hold at lockout without lowering
        appendLinear(into: &frames, startUs: &ts, durationSec: 0.45, fps: 60, fromY: 0.55, toY: 0.55)

        let liveReps = frames.compactMap { engine.processFrame(observation: $0).newlyCompletedRep }
        XCTAssertEqual(liveReps.count, 1)
        let setup = try EncoderSetup(exercise: .deadlift, loadKg: 100)
        let final = try XCTUnwrap(engine.buildFinalAnalysis(setup: setup))
        XCTAssertEqual(final.repetitions.count, 1)
        XCTAssertEqual(final.repetitions[0].quality, .uncertain)
        XCTAssertTrue(final.repetitions[0].reasons.contains(.uncertainTracking))
        XCTAssertTrue(final.repetitions[0].reasons.contains(.lowConfidence))
    }
}
