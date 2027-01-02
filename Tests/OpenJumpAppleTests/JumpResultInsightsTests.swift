import Foundation
import XCTest
import OpenJumpCore
@testable import OpenJumpApple

final class JumpResultInsightsTests: XCTestCase {
    private let ownerID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let baseDate = Date(timeIntervalSince1970: 1_760_000_000)

    private func makeJump(
        id: UUID = UUID(),
        protocolKey: SavedProtocol = .cmj,
        side: String? = nil,
        dropHeightCm: Double? = nil,
        offsetDays: Double,
        heightCm: Double
    ) throws -> SavedMeasurement {
        let metric = try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: heightCm, ordinal: 0)
        return try SavedMeasurement(
            id: id,
            sessionKey: id.uuidString,
            ownerID: ownerID,
            protocolKey: protocolKey,
            side: side,
            dropHeightCm: dropHeightCm,
            recordedAt: baseDate.addingTimeInterval(offsetDays * 86_400),
            notes: nil,
            metrics: [metric]
        )
    }

    func testFirstRecordAndNewPRAndBelowBest() throws {
        let currentMetric = try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 38.0, ordinal: 0)

        let first = try XCTUnwrap(JumpResultInsights.make(
            protocolKey: .cmj,
            metrics: [currentMetric],
            recordedAt: baseDate,
            athleteHistory: []
        ))
        XCTAssertEqual(first.recordStatus, .firstRecord)
        XCTAssertNil(first.deltaFromPrevious)
        XCTAssertNil(first.recentAverage)
        XCTAssertTrue(first.trendPoints.isEmpty)

        let history = [
            try makeJump(offsetDays: -3, heightCm: 34.0),
            try makeJump(offsetDays: -2, heightCm: 36.0),
            try makeJump(offsetDays: -1, heightCm: 35.0),
        ]

        let newPR = try XCTUnwrap(JumpResultInsights.make(
            protocolKey: .cmj,
            metrics: [currentMetric],
            recordedAt: baseDate,
            athleteHistory: history
        ))
        if case .newPersonalRecord(let delta) = newPR.recordStatus {
            XCTAssertEqual(delta, 2.0, accuracy: 1e-6)
        } else {
            XCTFail("Expected newPersonalRecord")
        }
        XCTAssertEqual(newPR.deltaFromPrevious ?? 0, 3.0, accuracy: 1e-6)
        XCTAssertEqual(newPR.recentAverage ?? 0, 35.0, accuracy: 1e-6)
        XCTAssertEqual(newPR.trendPoints.count, 4)
        XCTAssertTrue(newPR.trendPoints.last?.isCurrent == true)

        let lowerMetric = try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 34.5, ordinal: 0)
        let below = try XCTUnwrap(JumpResultInsights.make(
            protocolKey: .cmj,
            metrics: [lowerMetric],
            recordedAt: baseDate,
            athleteHistory: history
        ))
        if case .nearOrBelowBest(let best, let deltaFromBest) = below.recordStatus {
            XCTAssertEqual(best, 36.0, accuracy: 1e-6)
            XCTAssertEqual(deltaFromBest, -1.5, accuracy: 1e-6)
        } else {
            XCTFail("Expected nearOrBelowBest")
        }
        XCTAssertEqual(below.deltaFromPrevious ?? 0, -0.5, accuracy: 1e-6)
    }

    func testDemoAndUnloadedHistorySuppressComparisons() throws {
        let metric = try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 40.0, ordinal: 0)
        let history = [try makeJump(offsetDays: -1, heightCm: 35.0)]

        let demo = try XCTUnwrap(JumpResultInsights.make(
            protocolKey: .cmj,
            metrics: [metric],
            recordedAt: baseDate,
            isDemo: true,
            athleteHistory: history
        ))
        XCTAssertNil(demo.recordStatus)
        XCTAssertTrue(demo.trendPoints.isEmpty)

        let unloaded = try XCTUnwrap(JumpResultInsights.make(
            protocolKey: .cmj,
            metrics: [metric],
            recordedAt: baseDate,
            athleteHistory: nil
        ))
        XCTAssertNil(unloaded.recordStatus)
        XCTAssertTrue(unloaded.trendPoints.isEmpty)
    }

    func testSeriesIsolationAndTrendCap() throws {
        let metric = try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 25.0, ordinal: 0)
        let history = [
            try makeJump(protocolKey: .cmj, offsetDays: -10, heightCm: 45.0),
            try makeJump(protocolKey: .unilateral, side: "RIGHT", offsetDays: -5, heightCm: 30.0),
            try makeJump(protocolKey: .unilateral, side: "LEFT", offsetDays: -4, heightCm: 20.0),
            try makeJump(protocolKey: .unilateral, side: "LEFT", offsetDays: -3, heightCm: 22.0),
            try makeJump(protocolKey: .unilateral, side: "LEFT", offsetDays: -2, heightCm: 23.0),
            try makeJump(protocolKey: .unilateral, side: "LEFT", offsetDays: -1, heightCm: 24.0),
        ]

        let insights = try XCTUnwrap(JumpResultInsights.make(
            protocolKey: .unilateral,
            side: "LEFT",
            metrics: [metric],
            recordedAt: baseDate,
            athleteHistory: history
        ))
        // Ignores CMJ (45) and RIGHT (30).
        if case .newPersonalRecord(let delta) = insights.recordStatus {
            XCTAssertEqual(delta, 1.0, accuracy: 1e-6)
        } else {
            XCTFail("Expected newPersonalRecord for LEFT series")
        }
        XCTAssertEqual(insights.trendPoints.count, 5)

        // Cap at 8 points (7 prior + current).
        let many = try (1...12).map { i in
            try makeJump(offsetDays: Double(-i), heightCm: 30.0 + Double(i) * 0.2)
        }
        let capped = try XCTUnwrap(JumpResultInsights.make(
            protocolKey: .cmj,
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 33.0, ordinal: 0)],
            recordedAt: baseDate,
            athleteHistory: many
        ))
        XCTAssertEqual(capped.trendPoints.count, 8)
        XCTAssertTrue(capped.trendPoints.last?.isCurrent == true)
    }

    func testBilateralSameDaySummaryAndUncertainty() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let rightMetric = try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 22.0, ordinal: 0)
        let sameDayLeft = try makeJump(protocolKey: .unilateral, side: "LEFT", offsetDays: 0, heightCm: 20.0)

        let sensitivity = TemporalSensitivityResult(
            protocolKey: .unilateral,
            validVariants: [],
            ranges: [
                TemporalMetricRange(
                    key: "HEIGHT_CM",
                    unit: "CENTIMETER",
                    base: 22.0,
                    minimum: 21.5,
                    maximum: 22.7,
                    contributingVariants: []
                )
            ]
        )

        let insights = try XCTUnwrap(JumpResultInsights.make(
            protocolKey: .unilateral,
            side: "RIGHT",
            metrics: [rightMetric],
            recordedAt: baseDate.addingTimeInterval(3600),
            athleteHistory: [sameDayLeft],
            sensitivity: sensitivity,
            calendar: calendar
        ))

        let bilateral = try XCTUnwrap(insights.bilateralDay)
        XCTAssertTrue(bilateral.isComplete)
        XCTAssertEqual(bilateral.best?.higherSide, .right)
        XCTAssertEqual(bilateral.best?.asymmetryPercent ?? 0, (2.0 / 22.0) * 100.0, accuracy: 1e-6)
        XCTAssertEqual(insights.primaryUncertaintyHalfSpan ?? 0, 0.7, accuracy: 1e-6)
    }

    func testAuthoritativePriorBestTiedRecordAverageCountAndSensitivityWarning() throws {
        // 40-item history of 35 cm jumps would miss a 50 cm PR unless authoritativePriorBest overrides it.
        let recent = try (0..<40).map { i in
            try makeJump(offsetDays: Double(-40 + i), heightCm: 35.0)
        }
        let fortyCm = try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 40.0, ordinal: 0)
        let overridden = try XCTUnwrap(JumpResultInsights.make(
            protocolKey: .cmj,
            metrics: [fortyCm],
            recordedAt: baseDate,
            athleteHistory: recent,
            authoritativePriorBest: .value(50.0)
        ))
        XCTAssertEqual(overridden.recordStatus, .nearOrBelowBest(best: 50.0, deltaFromBest: -10.0))
        XCTAssertEqual(overridden.recentAverageCount, 5)

        // Tie with authoritative prior best is reported as .tiedRecord
        let fiftyCm = try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 50.0, ordinal: 0)
        let tied = try XCTUnwrap(JumpResultInsights.make(
            protocolKey: .cmj,
            metrics: [fiftyCm],
            recordedAt: baseDate,
            athleteHistory: recent,
            authoritativePriorBest: .value(50.0)
        ))
        XCTAssertEqual(tied.recordStatus, .tiedRecord(best: 50.0))

        // First record when authoritativePriorBest is .noPriorRecord
        let first = try XCTUnwrap(JumpResultInsights.make(
            protocolKey: .cmj,
            metrics: [fortyCm],
            recordedAt: baseDate,
            athleteHistory: recent,
            authoritativePriorBest: .noPriorRecord
        ))
        XCTAssertEqual(first.recordStatus, .firstRecord)

        // Average count matches actual number of prior bars used (2 here, not 5).
        let twoPrior = [
            try makeJump(offsetDays: -2, heightCm: 20.82),
            try makeJump(offsetDays: -1, heightCm: 47.33),
        ]
        let sens = TemporalSensitivityResult(
            protocolKey: .cmj,
            validVariants: [],
            ranges: [
                TemporalMetricRange(
                    key: "HEIGHT_CM",
                    unit: "CENTIMETER",
                    base: 47.97,
                    minimum: 47.33,
                    maximum: 48.61,
                    contributingVariants: []
                )
            ]
        )
        let slimPR = try XCTUnwrap(JumpResultInsights.make(
            protocolKey: .cmj,
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 47.97, ordinal: 0)],
            recordedAt: baseDate,
            athleteHistory: twoPrior,
            authoritativePriorBest: .value(47.33),
            sensitivity: sens
        ))
        XCTAssertEqual(slimPR.recentAverageCount, 2)
        XCTAssertEqual(slimPR.recentAverage ?? 0, (20.82 + 47.33) / 2.0, accuracy: 1e-6)
        XCTAssertTrue(slimPR.isImprovementWithinFrameSensitivity)

        // Improvement well beyond 1-frame sensitivity does not trigger review-marks warning.
        let bigPR = try XCTUnwrap(JumpResultInsights.make(
            protocolKey: .cmj,
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 50.0, ordinal: 0)],
            recordedAt: baseDate,
            athleteHistory: twoPrior,
            authoritativePriorBest: .value(47.33),
            sensitivity: sens
        ))
        XCTAssertFalse(bigPR.isImprovementWithinFrameSensitivity)
    }
}
