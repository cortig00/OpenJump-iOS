import XCTest
@testable import OpenJumpCore

final class EncoderSummaryInsightsTests: XCTestCase {
    private func makeAnalysis(
        mcvs: [(Double, RepetitionQuality)],
        rom: Double = 0.50,
        conc: Double = 0.60,
        ecc: Double = 1.20,
        pause: Double = 0.10,
        velocityLossLast: Double? = 20.0
    ) -> EncoderAnalysis {
        let setup = try! EncoderSetup(exercise: .squat, loadKg: 80)
        let timing = try! VideoTimingDecision(mode: .realTime)
        let cal = try! MetricCalibration(
            frameIndex: 0,
            pointA: ImagePoint(x: 0, y: 0),
            pointB: ImagePoint(x: 100, y: 0),
            referenceLengthM: 1.0,
            metersPerPixel: 0.01
        )
        let samples = (0..<60).map { i in
            let x = Double(i % 10) * 0.005
            let y = Double(i < 30 ? 30 - i : i - 30) * 0.01
            return EncoderSample(
                ordinal: i, frameIndex: i, sourcePtsUs: Int64(i) * 16_667,
                physicalTimeUs: Int64(i) * 16_667,
                rawPixelPoint: TrackingPoint(x: 100 + x * 100, y: 200 - y * 100),
                rawMetricPoint: MetricPoint(x: x, y: y),
                smoothedMetricPoint: MetricPoint(x: x, y: y),
                velocityXMps: 0, velocityYMps: i < 30 ? -0.5 : 0.7,
                confidence: 0.95, trackingStatus: .tracked,
                observationKind: .measured, fitResidualM: 0.001,
                gapBeforeUs: i == 0 ? nil : 16_667
            )
        }
        let lastValidIdx = mcvs.lastIndex(where: { $0.1 == .valid })
        let reps = mcvs.enumerated().map { idx, pair in
            var metrics: [EncoderMetric] = [
                EncoderMetric(key: .mcv, value: pair.0, unit: .meterPerSecond, validity: .valid),
                EncoderMetric(key: .mpv, value: pair.0 * 1.08, unit: .meterPerSecond, validity: .valid),
                EncoderMetric(key: .peakVelocity, value: pair.0 * 1.4, unit: .meterPerSecond, validity: .valid),
                EncoderMetric(key: .rom, value: rom, unit: .meter, validity: .valid),
                EncoderMetric(key: .concentricTime, value: conc, unit: .second, validity: .valid),
                EncoderMetric(key: .eccentricTime, value: ecc, unit: .second, validity: .valid),
                EncoderMetric(key: .pauseTime, value: pause, unit: .second, validity: .valid),
            ]
            if idx == lastValidIdx, let vl = velocityLossLast {
                metrics.append(EncoderMetric(key: .velocityLoss, value: vl, unit: .percent, validity: .valid))
            }
            return EncoderRepetition(
                ordinal: idx, startSample: 0, endSample: 59,
                eccentricPhase: MovementPhase(direction: .down, startSample: 0, endSample: 29),
                concentricPhase: MovementPhase(direction: .up, startSample: 30, endSample: 59),
                quality: pair.1, reasons: [], metrics: metrics
            )
        }
        return EncoderAnalysis(
            setup: setup, timingDecision: timing, calibration: cal,
            samples: samples, repetitions: reps, effectiveFps: 60,
            smoothingWindowSamples: 5, velocityEnterMps: 0.08, velocityExitMps: 0.04,
            warnings: []
        )
    }

    func testVelocityLossSeverityThresholds() {
        XCTAssertEqual(VelocityLossSeverity.classify(0.0), .low)
        XCTAssertEqual(VelocityLossSeverity.classify(14.9), .low)
        XCTAssertEqual(VelocityLossSeverity.classify(15.0), .moderate)
        XCTAssertEqual(VelocityLossSeverity.classify(24.9), .moderate)
        XCTAssertEqual(VelocityLossSeverity.classify(25.0), .high)
        XCTAssertEqual(VelocityLossSeverity.classify(40.0), .high)
    }

    func testSummarizeComputesBestMeanCountsAndRir() {
        let analysis = makeAnalysis(mcvs: [(0.75, .valid), (0.80, .valid), (0.64, .valid), (0.50, .uncertain)])
        let insights = EncoderSummaryInsights.summarize(analysis)
        XCTAssertEqual(insights.bestMcvMps ?? -1, 0.80, accuracy: 1e-9)
        XCTAssertEqual(insights.bestRepOrdinal, 1)
        XCTAssertEqual(insights.firstValidMcvMps ?? -1, 0.75, accuracy: 1e-9)
        XCTAssertEqual(insights.lastValidMcvMps ?? -1, 0.64, accuracy: 1e-9)
        XCTAssertEqual(insights.meanMcvMps ?? -1, (0.75 + 0.80 + 0.64) / 3.0, accuracy: 1e-9)
        XCTAssertEqual(insights.bestMpvMps ?? -1, 0.80 * 1.08, accuracy: 1e-9)
        XCTAssertEqual(insights.meanMpvMps ?? -1, ((0.75 + 0.80 + 0.64) / 3.0) * 1.08, accuracy: 1e-9)
        XCTAssertEqual(insights.setVelocityLossPercent ?? -1, 20.0, accuracy: 1e-9)
        XCTAssertEqual(insights.velocityLossSeverity, .moderate)
        XCTAssertEqual(insights.validCount, 3)
        XCTAssertEqual(insights.uncertainCount, 1)
        XCTAssertEqual(insights.invalidCount, 0)
        XCTAssertEqual(insights.totalCount, 4)
        XCTAssertNotNil(insights.rirEstimate)
    }

    func testTempoAndTrajectoryMetrics() {
        let analysis = makeAnalysis(mcvs: [(0.70, .valid)])
        let rep = analysis.repetitions[0]
        let tempo = EncoderSummaryInsights.tempo(for: rep)
        XCTAssertTrue(tempo.hasAnyPhase)
        XCTAssertEqual(tempo.totalSec, 1.90, accuracy: 1e-9)
        XCTAssertEqual(tempo.eccentricFraction + tempo.pauseFraction + tempo.concentricFraction, 1.0, accuracy: 1e-9)

        let traj = EncoderSummaryInsights.trajectoryMetrics(analysis: analysis, repetition: rep)
        XCTAssertEqual(traj.segments.count, 2)
        XCTAssertEqual(traj.segments[0].phase, .eccentric)
        XCTAssertEqual(traj.segments[1].phase, .concentric)
        XCTAssertEqual(traj.horizontalDriftM, 0.045, accuracy: 1e-9)
        XCTAssertEqual(traj.verticalRangeM, 0.30, accuracy: 1e-9)
    }
}
