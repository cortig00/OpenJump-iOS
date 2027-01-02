import XCTest
@testable import OpenJumpCore

/// Port of the Android `LiveGuided1RmTestTest` plus load-rounding checks.
final class LiveGuided1RmTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_760_000_000)
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        return calendar
    }

    private func record(
        id: Int,
        loadKg: Double,
        mcv: Double,
        secondsAgo: TimeInterval,
        exercise: EncoderExercise = .squat
    ) -> EncoderComparisonRecord {
        EncoderComparisonRecord(
            sessionID: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", id))!,
            exercise: exercise,
            loadKg: loadKg,
            bestMcvMps: mcv,
            date: now.addingTimeInterval(-secondsAgo)
        )
    }

    func testGuidedRampAdvancesFromEmptyToReadyProfileAcrossThreeLoads() {
        let s0 = LiveGuided1RmEngine.evaluate(
            exercise: .squat, savedRecords: [], currentLoadKg: 60,
            massUnit: .kilograms, now: now, calendar: utcCalendar
        )
        XCTAssertEqual(s0.stage, .needFirstLoad)
        XCTAssertEqual(s0.suggestedNextLoadKg ?? .nan, 60, accuracy: 0.01)
        XCTAssertFalse(s0.meetsQualityCriteria)

        let oneLoad = [record(id: 1, loadKg: 60, mcv: 0.95, secondsAgo: 120)]
        let s1 = LiveGuided1RmEngine.evaluate(
            exercise: .squat, savedRecords: oneLoad, currentLoadKg: 60,
            massUnit: .kilograms, now: now, calendar: utcCalendar
        )
        XCTAssertEqual(s1.stage, .needMoreLoads)
        XCTAssertGreaterThanOrEqual(s1.suggestedNextLoadKg ?? 0, 75.0)
        XCTAssertFalse(s1.meetsQualityCriteria)

        let twoLoads = oneLoad + [record(id: 2, loadKg: 90, mcv: 0.72, secondsAgo: 60)]
        let s2 = LiveGuided1RmEngine.evaluate(
            exercise: .squat, savedRecords: twoLoads, currentLoadKg: 90,
            massUnit: .kilograms, now: now, calendar: utcCalendar
        )
        XCTAssertEqual(s2.stage, .needMoreLoads)
        XCTAssertNotNil(s2.profile)
        XCTAssertNotNil(s2.suggestedNextLoadKg)
        XCTAssertFalse(s2.meetsQualityCriteria)

        let threeLoads = twoLoads + [record(id: 3, loadKg: 120, mcv: 0.50, secondsAgo: 10)]
        let s3 = LiveGuided1RmEngine.evaluate(
            exercise: .squat, savedRecords: threeLoads, currentLoadKg: 120,
            massUnit: .kilograms, now: now, calendar: utcCalendar
        )
        XCTAssertEqual(s3.stage, .readyProfile)
        XCTAssertTrue(s3.meetsQualityCriteria)
        XCTAssertNil(s3.suggestedNextLoadKg)
        XCTAssertNotNil(s3.profile)
        let r2 = s3.profile?.rSquared ?? 0
        XCTAssertGreaterThanOrEqual(r2, 0.98)
    }

    func testYesterdayLoadsAreNotCountedAsToday() {
        let yesterday = now.addingTimeInterval(-86_400)
        let records = [
            EncoderComparisonRecord(
                sessionID: UUID(), exercise: .squat, loadKg: 60, bestMcvMps: 0.95, date: yesterday
            ),
            EncoderComparisonRecord(
                sessionID: UUID(), exercise: .squat, loadKg: 90, bestMcvMps: 0.70, date: yesterday.addingTimeInterval(60)
            ),
        ]
        let status = LiveGuided1RmEngine.evaluate(
            exercise: .squat, savedRecords: records, currentLoadKg: 60,
            massUnit: .kilograms, now: now, calendar: utcCalendar
        )
        XCTAssertEqual(status.stage, .needFirstLoad)
        XCTAssertTrue(status.points.isEmpty)
        XCTAssertNotNil(status.suggestedNextLoadKg)
    }

    func testPracticalLoadRoundingUsesKilogramsOrPounds() {
        XCTAssertEqual(
            LiveGuided1RmEngine.roundToPracticalLoad(63.7, massUnit: .kilograms, exercise: .squat),
            62.5, accuracy: 1e-9
        )
        XCTAssertEqual(
            LiveGuided1RmEngine.roundToPracticalLoad(10, massUnit: .kilograms, exercise: .squat),
            20, accuracy: 1e-9
        )
        XCTAssertEqual(
            LiveGuided1RmEngine.roundToPracticalLoad(3, massUnit: .kilograms, exercise: .pullUp),
            2.5, accuracy: 1e-9
        )
        XCTAssertEqual(
            LiveGuided1RmEngine.roundToPracticalLoad(
                140 * 0.45359237, massUnit: .pounds, exercise: .squat
            ),
            140 * 0.45359237, accuracy: 1e-9
        )
        XCTAssertEqual(
            LiveGuided1RmEngine.roundToPracticalLoad(.nan, massUnit: .kilograms, exercise: .squat),
            20, accuracy: 1e-9
        )
    }
}
