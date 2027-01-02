import XCTest
@testable import OpenJumpCore

/// P1-5 review H4: saved FVP quality must be derived from the persisted
/// selected attempts (timing quality, mixed methods), not a synthetic
/// `.allow` eligibility.
final class SavedFvpQualityTests: XCTestCase {
    private func makeSaved(fps: Double, methods: [FvpMeasureMethod]) throws -> (SavedFvpAssessment, FvpEligibility) {
        let heights = [0.40, 0.32, 0.26, 0.20]
        let conditions = heights.enumerated().map { index, height in
            FvpConditionDraft(
                conditionKey: "load-\(index * 20)",
                addedLoadKg: Double(index * 20),
                attempts: [FvpAttemptDraft(
                    heightM: height,
                    method: methods[index % methods.count],
                    sourceFps: fps,
                    flightTimeS: 0.6
                )]
            )
        }
        let series = FvpSeriesInput(
            fvpProtocol: .sj, bodyMassKg: 80, pushOffMode: .common,
            commonPushOffM: 0.40, conditions: conditions
        )
        let capture = fvpCheckSeries(series)
        let inputs = try XCTUnwrap(series.selectedConditionInputs())
        let result = try fvpEvaluate(
            evaluationID: "saved-quality", fvpProtocol: .sj, bodyMassKg: 80,
            points: try inputs.map { try $0.toPoint() }
        )
        let saved = try SavedFvpAssessment.make(
            sessionKey: "fvp-quality-\(UUID().uuidString)", ownerID: UUID(),
            series: series, result: result,
            bodyMassSource: .profile, pushOffSource: .measured
        )
        return (saved, capture)
    }

    func testSavedEligibilityAndQualityMatchCaptureAt60Fps() throws {
        let (saved, capture) = try makeSaved(fps: 60, methods: [.flightTimeVideo])
        XCTAssertEqual(capture.timingQuality, .conditional)
        let rebuilt = savedFvpEligibility(saved)
        XCTAssertEqual(rebuilt.timingQuality, capture.timingQuality)
        XCTAssertEqual(rebuilt.flags, capture.flags)
        let expected = fvpQualityState(capture.qualityInput(
            r2Finite: saved.r2 != nil,
            warningNames: Set(saved.warnings.map(\.rawValue))
        ))
        XCTAssertEqual(expected, .diagnostic)
        XCTAssertEqual(savedFvpQualityState(saved), expected)
    }

    func testSavedEligibilityAndQualityMatchCaptureAt240Fps() throws {
        let (saved, capture) = try makeSaved(fps: 240, methods: [.flightTimeVideo])
        XCTAssertEqual(capture.timingQuality, .allow)
        let rebuilt = savedFvpEligibility(saved)
        XCTAssertEqual(rebuilt.timingQuality, .allow)
        XCTAssertEqual(rebuilt.profileEligible, capture.profileEligible)
        let expected = fvpQualityState(capture.qualityInput(
            r2Finite: saved.r2 != nil,
            warningNames: Set(saved.warnings.map(\.rawValue))
        ))
        XCTAssertEqual(savedFvpQualityState(saved), expected)
    }

    func testSavedEligibilityKeepsMixedMethodFlag() throws {
        let (saved, capture) = try makeSaved(
            fps: 240, methods: [.flightTimeVideo, .manual]
        )
        XCTAssertTrue(capture.flags.contains(.mixedSelectedMethods))
        let rebuilt = savedFvpEligibility(saved)
        XCTAssertTrue(rebuilt.flags.contains(.mixedSelectedMethods))
        XCTAssertEqual(rebuilt.timingQuality, capture.timingQuality)
        let expected = fvpQualityState(capture.qualityInput(
            r2Finite: saved.r2 != nil,
            warningNames: Set(saved.warnings.map(\.rawValue))
        ))
        XCTAssertEqual(savedFvpQualityState(saved), expected)
    }
}
