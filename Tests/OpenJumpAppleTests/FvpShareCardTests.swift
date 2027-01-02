#if os(iOS)
import XCTest
import OpenJumpCore
@testable import OpenJumpApple

final class FvpShareCardTests: XCTestCase {
    func testAllFormatsAndThemesRenderExpectedSizesForPhysicalAndNonPhysicalProfiles() throws {
        let physicalPoints = [
            try FvpConditionInput(conditionID: "c1", totalMassKg: 75, heightM: 0.36, pushOffM: 0.40).toPoint(),
            try FvpConditionInput(conditionID: "c2", totalMassKg: 90, heightM: 0.29, pushOffM: 0.40).toPoint(),
            try FvpConditionInput(conditionID: "c3", totalMassKg: 105, heightM: 0.22, pushOffM: 0.40).toPoint(),
            try FvpConditionInput(conditionID: "c4", totalMassKg: 120, heightM: 0.16, pushOffM: 0.40).toPoint(),
        ]
        let physicalProfile = try fvpFit(points: physicalPoints, bodyMassKg: 75, sourceFps: 120)

        for format in ShareCardFormat.allCases {
            for dark in [false, true] {
                for cb in [false, true] {
                    let img = FvpShareCardRenderer.render(
                        profile: physicalProfile,
                        points: physicalPoints,
                        bodyMassKg: 75,
                        athleteName: "Test Athlete",
                        format: format,
                        dark: dark,
                        colorblindMode: cb,
                        language: .es,
                        locale: Locale(identifier: "es_ES"),
                        fvpProtocol: .sj,
                        pushOffM: 0.40,
                        date: Date()
                    )
                    XCTAssertNotNil(img)
                    XCTAssertEqual(img?.size, format.size)
                }
            }
        }

        // Non-physical profile (heavier load jumped higher -> negative Sfv)
        let badPoints = [
            try FvpConditionInput(conditionID: "b1", totalMassKg: 75, heightM: 0.25, pushOffM: 0.40).toPoint(),
            try FvpConditionInput(conditionID: "b2", totalMassKg: 105, heightM: 0.30, pushOffM: 0.40).toPoint(),
        ]
        let nonPhysical = try fvpFit(points: badPoints, bodyMassKg: 75, sourceFps: 120)
        let badImg = FvpShareCardRenderer.render(
            profile: nonPhysical,
            points: badPoints,
            bodyMassKg: 75,
            athleteName: nil,
            format: .post4x5,
            dark: true,
            colorblindMode: false,
            language: .en,
            locale: Locale(identifier: "en_US")
        )
        XCTAssertNotNil(badImg)
        XCTAssertEqual(badImg?.size, ShareCardFormat.post4x5.size)
    }

    func testTrendSeriesOrdersChronologicallyAndComputesBestAndDelta() throws {
        func makeAssessment(sessionKey: String, fvpProtocol: FvpProtocol, h1: Double, h2: Double, date: Date) throws -> SavedFvpAssessment {
            let series = FvpSeriesInput(
                fvpProtocol: fvpProtocol,
                bodyMassKg: 75,
                pushOffMode: .common,
                commonPushOffM: 0.40,
                conditions: [
                    FvpConditionDraft(conditionKey: "c1", addedLoadKg: 0, pushOffM: 0.40, attempts: [FvpAttemptDraft(heightM: h1, method: .manual, sourceFps: nil)]),
                    FvpConditionDraft(conditionKey: "c2", addedLoadKg: 25, pushOffM: 0.40, attempts: [FvpAttemptDraft(heightM: h2, method: .manual, sourceFps: nil)]),
                ]
            )
            let inputs = try XCTUnwrap(series.selectedConditionInputs())
            let pts = try inputs.map { try $0.toPoint() }
            let result = try fvpEvaluate(evaluationID: sessionKey, fvpProtocol: fvpProtocol, bodyMassKg: 75, points: pts, sourceFps: 120)
            return try SavedFvpAssessment.make(
                sessionKey: sessionKey, ownerID: UUID(), series: series, result: result,
                bodyMassSource: .profile, pushOffSource: .manual, sourceFps: 120, recordedAt: date
            )
        }

        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_500_000)
        let a1 = try makeAssessment(sessionKey: "s1", fvpProtocol: .sj, h1: 0.34, h2: 0.22, date: t1)
        let a2 = try makeAssessment(sessionKey: "s2", fvpProtocol: .sj, h1: 0.38, h2: 0.25, date: t2)
        let cmj = try makeAssessment(sessionKey: "c1", fvpProtocol: .cmj, h1: 0.42, h2: 0.30, date: t2)

        let summary = FvpTrendSeries.build(assessments: [a2, cmj, a1], fvpProtocol: .sj, metric: .pmax)
        XCTAssertEqual(summary.points.map(\.id), [a1.id, a2.id])
        XCTAssertEqual(summary.latest?.id, a2.id)
        XCTAssertEqual(summary.best?.id, a2.id)
        let delta = try XCTUnwrap(summary.deltaFromFirst)
        XCTAssertGreaterThan(delta, 0)
    }
}
#endif
