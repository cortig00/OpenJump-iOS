import XCTest
@testable import OpenJumpCore

/// Slice 9E: synthetic squat pipeline (3 reps) through the timeline,
/// metric transform, local cubic kinematics, segmenter and analyzer;
/// LVP regression/1RM; CSV contract; timeline scaling.
final class EncoderPipelineTests: XCTestCase {
    private let fps = 60.0

    /// Squat pattern in pixels (y down): rest, down 40px/0.5s, up 40px/0.5s,
    /// rest 0.2s, ×3 reps. Metric: 0.001 m/px.
    private func syntheticObservations() -> [TrackingObservation] {
        let period = 1.2
        let totalTime = 0.3 + 3 * period
        let frames = Int((totalTime * fps).rounded())
        var out: [TrackingObservation] = []
        for frame in 0..<frames {
            let t = Double(frame) / fps
            var y = 200.0
            let local = t - 0.3
            if local > 0 {
                let repIndex = Int(local / period)
                let phase = local - Double(repIndex) * period
                if repIndex < 3 {
                    if phase < 0.5 {
                        y += 40.0 * (phase / 0.5)
                    } else if phase < 1.0 {
                        y += 40.0 * (1.0 - (phase - 0.5) / 0.5)
                    }
                }
            }
            out.append(TrackingObservation(
                timestampUs: Int64((t * 1_000_000).rounded()),
                point: TrackingPoint(x: 100, y: y),
                confidence: 0.95, status: .tracked
            ))
        }
        return out
    }

    private func calibration() throws -> MetricCalibration {
        try MetricCalibration(
            frameIndex: 0,
            pointA: ImagePoint(x: 0, y: 200), pointB: ImagePoint(x: 100, y: 200),
            referenceLengthM: 0.1, metersPerPixel: 0.001
        )
    }

    private func analyzeSynthetic() throws -> EncoderAnalysis {
        try EncoderAnalyzer.analyze(
            setup: try EncoderSetup(exercise: .squat, loadKg: 60),
            timingDecision: try VideoTimingDecision(mode: .realTime),
            calibration: calibration(),
            observations: syntheticObservations()
        )
    }

    func testPipelineDetectsThreeRepetitionsWithSaneMetrics() throws {
        let analysis = try analyzeSynthetic()
        XCTAssertEqual(analysis.repetitions.count, 3, "samples smoothed velocities: \(analysis.samples.prefix(3))")
        for rep in analysis.repetitions {
            let rom = rep.metric(.rom)?.value ?? -1
            XCTAssertTrue((0.025...0.05).contains(rom), "ROM \(rom) out of expected band")
            let mcv = rep.metric(.mcv)?.value ?? -1
            XCTAssertGreaterThan(mcv, 0.03)
            XCTAssertLessThan(mcv, 0.16)
            let concentricTime = rep.metric(.concentricTime)?.value ?? -1
            XCTAssertTrue((0.35...0.7).contains(concentricTime), "concentric time \(concentricTime)")
        }
        XCTAssertGreaterThan(analysis.bestMcv ?? 0, 0)
        XCTAssertNotNil(analysis.setVelocityLoss)
        // setVelocityLoss is a percentage of the best MCV so far.
        let loss = analysis.setVelocityLoss ?? -1
        XCTAssertTrue((0...60).contains(loss), "velocity loss \(loss)")
        XCTAssertNotNil(analysis.effectiveFps)
        XCTAssertEqual(analysis.effectiveFps ?? 0, 60, accuracy: 1.5)
        XCTAssertGreaterThan(analysis.smoothingWindowSamples, 0)
        // All three synthetic reps should be valid (clean synthetic data).
        XCTAssertEqual(analysis.validRepetitions.count, 3)
    }

    func testPipelineUnknownTimingYieldsNoRepetitions() throws {
        let analysis = try EncoderAnalyzer.analyze(
            setup: try EncoderSetup(exercise: .squat, loadKg: 60),
            timingDecision: try VideoTimingDecision(mode: .unknown),
            calibration: calibration(),
            observations: syntheticObservations()
        )
        XCTAssertTrue(analysis.repetitions.isEmpty)
        XCTAssertNil(analysis.effectiveFps)
        XCTAssertTrue(analysis.samples.allSatisfy { $0.physicalTimeUs == nil && $0.velocityYMps == nil })
        XCTAssertTrue(analysis.warnings.contains(EncoderAnalysisWarnings.unreliableTimeline))
    }

    func testPipelinePreservesAlignedVideoFrameIndices() throws {
        let observations = syntheticObservations().enumerated().map { index, observation in
            TrackingObservation(
                timestampUs: observation.timestampUs,
                point: observation.point,
                confidence: observation.confidence,
                status: observation.status,
                kind: observation.kind,
                frameIndex: index * 2 + 1
            )
        }
        let analysis = try EncoderAnalyzer.analyze(
            setup: try EncoderSetup(exercise: .squat, loadKg: 60),
            timingDecision: try VideoTimingDecision(mode: .realTime),
            calibration: calibration(),
            observations: observations
        )
        XCTAssertEqual(analysis.samples.map(\.ordinal), Array(0..<observations.count))
        XCTAssertEqual(analysis.samples.map(\.frameIndex), observations.map { ($0.frameIndex ?? -1) })
    }

    func testRemoveRepetitionReindexesAndRestoresValidity() throws {
        let analysis = try analyzeSynthetic()
        let reduced = try EncoderAnalyzer.removeRepetition(analysis: analysis, ordinal: 1)
        XCTAssertEqual(reduced.repetitions.map(\.ordinal), [0, 1])
        XCTAssertEqual(reduced.repetitions.count, 2)
        XCTAssertThrowsError(try EncoderAnalyzer.removeRepetition(analysis: analysis, ordinal: 99))
    }

    func testPhysicalTimelineSlowMotionAndUnknown() throws {
        let pts: [Int64] = [0, 41667, 83333, 125000]
        let slow = try PhysicalTimeline.resolve(sourcePtsUs: pts, decision: VideoTimingDecision(mode: .slowMotion, slowMotionFactor: 4.0))
        XCTAssertEqual(slow.timesUs[0], 0)
        XCTAssertEqual(slow.timesUs[1] ?? -1, 10417, accuracy: 2)
        XCTAssertTrue(slow.gapsBeforeUs[0] == nil)
        XCTAssertNotNil(slow.effectiveFps)
        let unknown = try PhysicalTimeline.resolve(sourcePtsUs: pts, decision: VideoTimingDecision(mode: .unknown))
        XCTAssertTrue(unknown.timesUs.allSatisfy { $0 == nil })
        XCTAssertNil(unknown.effectiveFps)
        XCTAssertThrowsError(try PhysicalTimeline.resolve(sourcePtsUs: [0, 0, 1], decision: VideoTimingDecision(mode: .realTime)))
        XCTAssertEqual(PhysicalTimeline.suggestedSlowMotionFactor(observedFps: 60, declaredFps: 240), 4.0)
        XCTAssertNil(PhysicalTimeline.suggestedSlowMotionFactor(observedFps: 60, declaredFps: 90))
    }

    func testLocalPolynomialKinematicsRecoversQuadraticVelocity() {
        // y = t^2 (m), sampled at 100 Hz for 1 s; cubic fit velocity at t=0.5 ≈ 1.0 m/s.
        let observations = (0..<100).map { i -> LocalPolynomialKinematics.Observation in
            let t = Double(i) / 100.0
            return LocalPolynomialKinematics.Observation(
                timeUs: Int64((t * 1_000_000).rounded()),
                point: MetricPoint(x: 0, y: t * t), confidence: 1.0, block: 0)
        }
        let estimates = LocalPolynomialKinematics.estimateAll(observations: observations, windowSize: 11)
        let mid = estimates[50]
        XCTAssertNotNil(mid)
        XCTAssertEqual(mid?.velocityY ?? -99, 1.0, accuracy: 0.05)
        XCTAssertEqual(mid?.point.y ?? -99, 0.25, accuracy: 0.01)
        XCTAssertEqual(LocalPolynomialKinematics.windowForFps(effectiveFps: 240), 19)
        XCTAssertEqual(LocalPolynomialKinematics.windowForFps(effectiveFps: 60), 7)
        XCTAssertEqual(LocalPolynomialKinematics.windowForFps(effectiveFps: nil), 0)
        XCTAssertTrue(LocalPolynomialKinematics.estimateAll(observations: observations, windowSize: 4).allSatisfy { $0 == nil })
    }

    func testLoadVelocityProfilePerfectLine() {
        let records = [
            (60.0, 0.70), (80.0, 0.60), (100.0, 0.50), (120.0, 0.40),
        ].map { load, velocity in
            LvpRecord(sessionID: UUID(), exercise: .squat, loadKg: load, bestMcvMps: velocity,
                      date: Date(timeIntervalSince1970: 1_700_000_000))
        }
        let points = LoadVelocityProfileEngine.aggregateByLoad(records: records, exercise: .squat, athleteBodyWeightKg: nil)
        XCTAssertEqual(points.count, 4)
        let result = LoadVelocityProfileEngine.compute(exercise: .squat, points: points)
        guard case .valid(let valid) = result else {
            return XCTFail("expected valid LVP, got \(result)")
        }
        XCTAssertEqual(valid.slopeMpsPerKg, -0.005, accuracy: 1e-9)
        XCTAssertEqual(valid.estimatedExternal1RmKg, 140.0, accuracy: 1e-6)
        XCTAssertEqual(valid.rSquared ?? -1, 1.0, accuracy: 1e-9)
        XCTAssertTrue(valid.warnings.isEmpty)
        XCTAssertEqual(valid.zones.count, 9)
        XCTAssertEqual(valid.zones[0].percent1Rm, 100)
        XCTAssertEqual(valid.zones[0].targetVelocityMps, 0.30, accuracy: 1e-9)
        XCTAssertEqual(valid.predictedVelocityAtExternalLoad(100), 0.50, accuracy: 1e-9)
    }

    func testLoadVelocityProfileInsufficientAndPullUpBodyWeight() {
        let one = [LvpLoadPoint(sessionID: UUID(), externalLoadKg: 60, effectiveLoadKg: 60, bestMcvMps: 0.7, date: Date(), sessionCountAtLoad: 1)]
        guard case .unavailable(_, _, let reason) = LoadVelocityProfileEngine.compute(exercise: .squat, points: one) else {
            return XCTFail("expected unavailable")
        }
        XCTAssertEqual(reason, .insufficientLoads)
        // Pull-up without body weight warns (external = added load).
        let pts = [
            LvpLoadPoint(sessionID: UUID(), externalLoadKg: 0, effectiveLoadKg: 0, bestMcvMps: 1.0, date: Date(), sessionCountAtLoad: 1),
            LvpLoadPoint(sessionID: UUID(), externalLoadKg: 20, effectiveLoadKg: 20, bestMcvMps: 0.8, date: Date(), sessionCountAtLoad: 1),
        ]
        guard case .valid(let valid) = LoadVelocityProfileEngine.compute(exercise: .pullUp, points: pts) else {
            return XCTFail("expected valid pull-up LVP")
        }
        XCTAssertTrue(valid.warnings.contains(.pullUpMissingBodyWeight))
        XCTAssertTrue(valid.warnings.contains(.twoPointsOnly))
        XCTAssertNil(valid.rSquared)
    }

    func testCsvExportContract() throws {
        let analysis = try analyzeSynthetic()
        let csv = try EncoderCsvExport.write(samples: analysis.samples)
        let lines = csv.components(separatedBy: "\r\n")
        XCTAssertEqual(lines[0], EncoderCsvExport.header.joined(separator: ","))
        XCTAssertEqual(lines.count, analysis.samples.count + 2) // header + rows + trailing empty
        XCTAssertTrue(csv.contains("TRACKING"))
        XCTAssertTrue(csv.contains(",MEASURED,"))
        // Empty export fails closed.
        XCTAssertThrowsError(try EncoderCsvExport.write(samples: []))
        // Non-finite fails closed.
        let bad = EncoderSample(
            ordinal: 0, frameIndex: 0, sourcePtsUs: 0, physicalTimeUs: 0,
            rawPixelPoint: TrackingPoint(x: 0, y: 0), rawMetricPoint: nil,
            smoothedMetricPoint: nil, velocityXMps: .nan, velocityYMps: nil,
            confidence: 0.9, trackingStatus: .tracked, observationKind: .measured,
            fitResidualM: nil, gapBeforeUs: nil)
        XCTAssertThrowsError(try EncoderCsvExport.write(samples: [bad]))
    }

    func testTimeSeriesBuilderSegmentsAndBands() throws {
        let analysis = try analyzeSynthetic()
        guard case .available(let series) = EncoderTimeSeriesBuilder.build(
            analysis: analysis, repetition: analysis.repetitions[0], kind: .velocity) else {
            return XCTFail("expected available series")
        }
        XCTAssertFalse(series.segments.isEmpty)
        XCTAssertTrue(series.points.allSatisfy { $0.elapsedPhysical >= 0 })
        XCTAssertEqual(Set(series.phaseBands.map(\.phase)), [.eccentric, .concentric])
        // Trajectory segments exist for the same repetition.
        let trajectory = encoderTrajectorySegments(analysis: analysis, repetition: analysis.repetitions[0])
        XCTAssertFalse(trajectory.isEmpty)
    }

    func testLiveVbtMetricsPowerAndRir() throws {
        let power = LiveVbtMetrics.estimatePower(
            exercise: .squat, loadKg: 100, bodyWeightKg: nil, mcvMps: 0.5, peakVelocityMps: 0.8)
        XCTAssertEqual(power?.meanPowerWatts ?? -1, 100 * 9.80665 * 0.5, accuracy: 1e-9)
        XCTAssertEqual(power?.peakPowerWatts ?? -1, 100 * 9.80665 * 0.8, accuracy: 1e-9)
        XCTAssertNil(LiveVbtMetrics.estimatePower(
            exercise: .pullUp, loadKg: 10, bodyWeightKg: nil, mcvMps: 0.5, peakVelocityMps: nil))
        let rir = LiveVbtMetrics.estimateRir(exercise: .squat, lastRepMcvMps: 0.65)
        // (0.65-0.30)/0.07 = 5.0 -> capped 5+
        XCTAssertEqual(rir?.rirCount, 5)
        XCTAssertEqual(rir?.cappedPlus, true)
        XCTAssertNil(LiveVbtMetrics.estimateRir(exercise: .clean, lastRepMcvMps: 1.2))
    }

    func testObliquePerspectiveEliminatesPitchAndJCurveShearEndToEnd() throws {
        let scalePxPerM = 250.0
        let plateDiameterM = 0.45
        let radiusM = plateDiameterM * 0.5
        let yawRad = 30.0 * Double.pi / 180.0
        let pitchRad = 20.0 * Double.pi / 180.0
        let originX = 320.0
        let originY = 420.0

        // Exact affine projection matrix for yaw + pitch:
        // x' = s * cos(yaw) * dX
        // y' = -s * sin(pitch) * sin(yaw) * dX - s * cos(pitch) * dY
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

        // 3-rep bench press with 0.40 m vertical ROM and 0.15 m horizontal J-curve.
        let period = 1.6
        let totalTime = 0.4 + 3.0 * period + 0.3
        let frames = Int((totalTime * fps).rounded())
        var groundTruthObs: [TrackingObservation] = []
        var obliqueObs: [TrackingObservation] = []
        groundTruthObs.reserveCapacity(frames)
        obliqueObs.reserveCapacity(frames)

        for frame in 0..<frames {
            let t = Double(frame) / fps
            var dX = 0.0
            var dY = 0.0 // meters upward
            let local = t - 0.4
            if local > 0 {
                let repIndex = Int(local / period)
                let phase = local - Double(repIndex) * period
                if repIndex < 3 {
                    if phase < 0.7 {
                        let u = phase / 0.7
                        let s = 0.5 * (1.0 - cos(.pi * u))
                        dY = -0.40 * s
                        dX = 0.15 * s
                    } else if phase < 1.3 {
                        let u = (phase - 0.7) / 0.6
                        let s = 0.5 * (1.0 - cos(.pi * u))
                        dY = -0.40 * (1.0 - s)
                        dX = 0.15 * (1.0 - s)
                    }
                }
            }
            let ts = Int64((t * 1_000_000).rounded())
            groundTruthObs.append(TrackingObservation(
                timestampUs: ts,
                point: TrackingPoint(x: originX + scalePxPerM * dX, y: originY - scalePxPerM * dY),
                confidence: 0.96, status: .tracked
            ))
            obliqueObs.append(TrackingObservation(
                timestampUs: ts,
                point: TrackingPoint(
                    x: originX + scalePxPerM * cos(yawRad) * dX,
                    y: originY - scalePxPerM * sin(pitchRad) * sin(yawRad) * dX
                        - scalePxPerM * cos(pitchRad) * dY
                ),
                confidence: 0.96, status: .tracked
            ))
        }

        let setup = try EncoderSetup(exercise: .benchPress, loadKg: 80)
        let timing = try VideoTimingDecision(mode: .realTime)

        let gtCalibration = try MetricCalibration(
            frameIndex: 0,
            pointA: ImagePoint(x: originX - 50, y: originY),
            pointB: ImagePoint(x: originX + 50, y: originY),
            referenceLengthM: 100.0 / scalePxPerM,
            metersPerPixel: 1.0 / scalePxPerM
        )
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
        let rectifiedCalibration = try detection.makeCalibration(frameIndex: 0, referenceLengthM: plateDiameterM)
        let naiveCalibration = try MetricCalibration(
            frameIndex: 0,
            pointA: ImagePoint(x: originX - majorPx * 0.5, y: originY),
            pointB: ImagePoint(x: originX + majorPx * 0.5, y: originY),
            referenceLengthM: plateDiameterM,
            metersPerPixel: plateDiameterM / majorPx
        )

        let gt = try EncoderAnalyzer.analyze(setup: setup, timingDecision: timing, calibration: gtCalibration, observations: groundTruthObs)
        let rectified = try EncoderAnalyzer.analyze(setup: setup, timingDecision: timing, calibration: rectifiedCalibration, observations: obliqueObs)
        let naive = try EncoderAnalyzer.analyze(setup: setup, timingDecision: timing, calibration: naiveCalibration, observations: obliqueObs)

        XCTAssertEqual(gt.validRepetitions.count, 3)
        XCTAssertEqual(rectified.validRepetitions.count, 3)
        XCTAssertEqual(naive.validRepetitions.count, 3)

        var maxNaiveRomRelErr = 0.0
        var maxNaiveMcvRelErr = 0.0
        for i in 0..<3 {
            let gtRom = try XCTUnwrap(gt.validRepetitions[i].metric(.rom)?.value)
            let rectRom = try XCTUnwrap(rectified.validRepetitions[i].metric(.rom)?.value)
            let naiveRom = try XCTUnwrap(naive.validRepetitions[i].metric(.rom)?.value)
            XCTAssertEqual(rectRom, gtRom, accuracy: 0.005, "rep \(i) rectified ROM")

            let gtMcv = try XCTUnwrap(gt.validRepetitions[i].metric(.mcv)?.value)
            let rectMcv = try XCTUnwrap(rectified.validRepetitions[i].metric(.mcv)?.value)
            let naiveMcv = try XCTUnwrap(naive.validRepetitions[i].metric(.mcv)?.value)
            XCTAssertEqual(rectMcv, gtMcv, accuracy: 0.01, "rep \(i) rectified MCV")

            maxNaiveRomRelErr = max(maxNaiveRomRelErr, abs(naiveRom - gtRom) / gtRom)
            maxNaiveMcvRelErr = max(maxNaiveMcvRelErr, abs(naiveMcv - gtMcv) / gtMcv)
        }
        XCTAssertGreaterThan(maxNaiveRomRelErr, 0.05, "Expected naive isotropic calibration to distort oblique ROM by >5%")
        XCTAssertGreaterThan(maxNaiveMcvRelErr, 0.05, "Expected naive isotropic calibration to distort oblique MCV by >5%")
    }

    func testLockoutPauseWithRackHitchClosesConcentricPhaseAndPreservesMcv() throws {
        var samples: [EncoderSample] = []
        var position = 0.55
        func append(_ count: Int, velocity: Double) {
            for _ in 0..<count {
                position += velocity / 60.0
                let ordinal = samples.count
                samples.append(EncoderSample(
                    ordinal: ordinal, frameIndex: ordinal,
                    sourcePtsUs: Int64(ordinal) * 16_667,
                    physicalTimeUs: Int64(ordinal) * 16_667,
                    rawPixelPoint: TrackingPoint(x: 0, y: 0),
                    rawMetricPoint: MetricPoint(x: 0, y: position),
                    smoothedMetricPoint: MetricPoint(x: 0, y: position),
                    velocityXMps: 0, velocityYMps: velocity,
                    confidence: 1.0, trackingStatus: .tracked,
                    observationKind: .measured, fitResidualM: 0,
                    gapBeforeUs: ordinal == 0 ? nil : 16_667
                ))
            }
        }
        append(20, velocity: 0)
        append(42, velocity: -0.55 / 0.70)
        append(6, velocity: 0)
        append(48, velocity: 0.55 / 0.80)
        let concEndApprox = samples.count - 1
        append(90, velocity: 0) // 1.5 s lockout pause
        append(45, velocity: 0.04) // small post-lockout rack hitch
        append(20, velocity: 0)

        let seg = RepetitionSegmenter.segment(exercise: .squat, samples: samples, config: EncoderAnalysisConfig())
        XCTAssertEqual(seg.repetitions.count, 1)
        let concentric = seg.repetitions[0].1
        XCTAssertLessThanOrEqual(concentric.endSample, concEndApprox + 5)
        let dur = Double(samples[concentric.endSample].physicalTimeUs! - samples[concentric.startSample].physicalTimeUs!) / 1_000_000.0
        let disp = samples[concentric.endSample].verticalPositionM! - samples[concentric.startSample].verticalPositionM!
        XCTAssertGreaterThan(disp / dur, 0.55)
    }

    func testUnrackMicroWiggleBeforeRealSquatIsRejected() throws {
        var samples: [EncoderSample] = []
        var position = 0.55
        func append(_ count: Int, velocity: Double) {
            for _ in 0..<count {
                position += velocity / 60.0
                let ordinal = samples.count
                samples.append(EncoderSample(
                    ordinal: ordinal, frameIndex: ordinal,
                    sourcePtsUs: Int64(ordinal) * 16_667,
                    physicalTimeUs: Int64(ordinal) * 16_667,
                    rawPixelPoint: TrackingPoint(x: 0, y: 0),
                    rawMetricPoint: MetricPoint(x: 0, y: position),
                    smoothedMetricPoint: MetricPoint(x: 0, y: position),
                    velocityXMps: 0, velocityYMps: velocity,
                    confidence: 1.0, trackingStatus: .tracked,
                    observationKind: .measured, fitResidualM: 0,
                    gapBeforeUs: ordinal == 0 ? nil : 16_667
                ))
            }
        }
        append(20, velocity: 0)
        // Small 5 cm unrack/walkout dip
        append(15, velocity: -0.20)
        append(15, velocity: 0.20)
        append(30, velocity: 0)
        // Real 55 cm squat
        append(48, velocity: -0.55 / 0.80)
        append(6, velocity: 0)
        append(48, velocity: 0.55 / 0.80)
        append(24, velocity: 0)

        let seg = RepetitionSegmenter.segment(exercise: .squat, samples: samples, config: EncoderAnalysisConfig())
        XCTAssertEqual(seg.repetitions.count, 1)
        let concentric = seg.repetitions[0].1
        let disp = samples[concentric.endSample].verticalPositionM! - samples[concentric.startSample].verticalPositionM!
        XCTAssertGreaterThan(disp, 0.40)
    }

    func testMpvExceedsMcvOnExplosiveLiftAndMatchesOnHeavySlowLift() throws {
        let cal = try MetricCalibration(
            frameIndex: 0,
            pointA: ImagePoint(x: 0, y: 0), pointB: ImagePoint(x: 100, y: 0),
            referenceLengthM: 0.5, metersPerPixel: 0.005
        )
        func runSingleRep(concentricSec: Double) throws -> EncoderAnalysis {
            var yMeters: [Double] = []
            func rest(_ sec: Double, _ y: Double) {
                for _ in 0..<Int((sec * 120.0).rounded()) { yMeters.append(y) }
            }
            func move(_ sec: Double, from: Double, to: Double) {
                let n = Int((sec * 120.0).rounded())
                for i in 0..<n {
                    let p = Double(i + 1) / Double(n)
                    let eased = (1.0 - cos(.pi * p)) / 2.0
                    yMeters.append(from + (to - from) * eased)
                }
            }
            rest(0.35, 0.50)
            move(0.60, from: 0.50, to: 0.0)
            rest(0.20, 0.0)
            move(concentricSec, from: 0.0, to: 0.50)
            rest(0.35, 0.50)
            let dt: Int64 = 8_333
            let obs = yMeters.enumerated().map { idx, ym in
                TrackingObservation(
                    timestampUs: Int64(idx) * dt,
                    point: TrackingPoint(x: 500, y: 500 - ym / cal.metersPerPixel),
                    confidence: 1.0, status: .tracked
                )
            }
            return try EncoderAnalyzer.analyze(
                setup: try EncoderSetup(exercise: .benchPress, loadKg: 60),
                timingDecision: try VideoTimingDecision(mode: .realTime),
                calibration: cal,
                observations: obs
            )
        }

        let explosive = try runSingleRep(concentricSec: 0.32)
        let explosiveRep = try XCTUnwrap(explosive.validRepetitions.first)
        let eMcv = try XCTUnwrap(explosiveRep.metric(.mcv)?.value)
        let eMpv = try XCTUnwrap(explosiveRep.metric(.mpv)?.value)
        XCTAssertGreaterThan(eMpv, eMcv, "Explosive lift (0.50 m in 0.32 s) must have MPV > MCV (got mpv=\(eMpv), mcv=\(eMcv))")

        let heavy = try runSingleRep(concentricSec: 0.90)
        let heavyRep = try XCTUnwrap(heavy.validRepetitions.first)
        let hMcv = try XCTUnwrap(heavyRep.metric(.mcv)?.value)
        let hMpv = try XCTUnwrap(heavyRep.metric(.mpv)?.value)
        XCTAssertEqual(hMpv, hMcv, accuracy: 1e-6, "Heavy slow lift (0.50 m in 0.90 s) has no braking below -g so MPV == MCV")
    }
}
