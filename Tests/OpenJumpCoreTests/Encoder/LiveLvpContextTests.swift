import XCTest
@testable import OpenJumpCore

/// Port of Android `LiveLvpContextTest` onto the Swift LVP records.
final class LiveLvpContextTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_760_000_000)
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        return calendar
    }

    private func record(
        id: Int, load: Double, mcv: Double, date: Date,
        exercise: EncoderExercise = .benchPress
    ) -> EncoderComparisonRecord {
        EncoderComparisonRecord(
            sessionID: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", id))!,
            exercise: exercise, loadKg: load, bestMcvMps: mcv, date: date
        )
    }

    private var history: [EncoderComparisonRecord] {
        [
            record(id: 1, load: 60, mcv: 0.80, date: now.addingTimeInterval(-86_400 * 5)),
            record(id: 2, load: 80, mcv: 0.60, date: now.addingTimeInterval(-86_400 * 3)),
            record(id: 3, load: 100, mcv: 0.40, date: now.addingTimeInterval(-86_400 * 2)),
        ]
    }

    func testReadinessComputesExpectedSpeedPercent1RmAndDayState() {
        let preSet = LiveLvpContext.evaluateReadiness(
            exercise: .benchPress, currentLoadKg: 80, firstRepMcvMps: nil,
            savedRecords: history, now: now, calendar: utcCalendar
        )
        XCTAssertNotNil(preSet)
        XCTAssertEqual(preSet?.expectedVelocityMps ?? .nan, 0.60, accuracy: 0.01)
        XCTAssertEqual(preSet?.estimatedPercent1Rm, 65)
        XCTAssertNil(preSet?.status)

        let fastDay = LiveLvpContext.evaluateReadiness(
            exercise: .benchPress, currentLoadKg: 80, firstRepMcvMps: 0.67,
            savedRecords: history, now: now, calendar: utcCalendar
        )
        XCTAssertEqual(fastDay?.status, .fast)
        XCTAssertEqual(fastDay?.deltaMps ?? .nan, 0.07, accuracy: 0.01)

        let fatiguedDay = LiveLvpContext.evaluateReadiness(
            exercise: .benchPress, currentLoadKg: 80, firstRepMcvMps: 0.52,
            savedRecords: history, now: now, calendar: utcCalendar
        )
        XCTAssertEqual(fatiguedDay?.status, .fatigued)
    }

    func testTodayLive1RmUpdatesImmediatelyWhenSecondDistinctLoadCompletes() {
        let todayOneLoad = [
            record(id: 10, load: 60, mcv: 0.80, date: now.addingTimeInterval(-180))
        ]
        XCTAssertNil(LiveLvpContext.evaluateTodayLive1Rm(
            exercise: .benchPress, savedRecords: todayOneLoad,
            pendingLoadKg: nil, pendingBestMcvMps: nil, now: now, calendar: utcCalendar
        ))
        let live = LiveLvpContext.evaluateTodayLive1Rm(
            exercise: .benchPress, savedRecords: todayOneLoad,
            pendingLoadKg: 100, pendingBestMcvMps: 0.40, now: now, calendar: utcCalendar
        )
        XCTAssertNotNil(live)
        XCTAssertEqual(live?.loadCount, 2)
        XCTAssertEqual(live?.estimated1RmKg ?? .nan, 123.0, accuracy: 0.5)
    }

    func testTargetZoneCoachingCueClassifiesFastInZoneAndSlow() {
        XCTAssertEqual(LiveLvpContext.evaluateZoneCue(bestMcvMps: 0.85, minVelocityMps: 0.55, maxVelocityMps: 0.75), .tooFastAddLoad)
        XCTAssertEqual(LiveLvpContext.evaluateZoneCue(bestMcvMps: 0.66, minVelocityMps: 0.55, maxVelocityMps: 0.75), .inZone)
        XCTAssertEqual(LiveLvpContext.evaluateZoneCue(bestMcvMps: 0.46, minVelocityMps: 0.55, maxVelocityMps: 0.75), .tooSlowReduceLoad)
        XCTAssertEqual(LiveLvpContext.evaluateZoneCue(bestMcvMps: 0.66, minVelocityMps: 0.55, maxVelocityMps: nil), .none)
    }

    func testSummarizeTodaySetsOrdersChronologicallyAndComputesInterSetFatigue() {
        let mixed = [
            record(id: 1, load: 80, mcv: 0.70, date: now.addingTimeInterval(-86_400)),
            record(id: 2, load: 100, mcv: 0.65, date: now.addingTimeInterval(-600), exercise: .squat),
            record(id: 4, load: 80, mcv: 0.60, date: now.addingTimeInterval(-300)),
            record(id: 3, load: 60, mcv: 0.80, date: now.addingTimeInterval(-500)),
            record(id: 5, load: 80, mcv: 0.54, date: now.addingTimeInterval(-100)),
        ]
        let summary = LiveLvpContext.summarizeTodaySets(
            exercise: .benchPress, savedRecords: mixed,
            currentLoadKg: 80, now: now, calendar: utcCalendar
        )
        XCTAssertEqual(summary.sets.count, 3)
        XCTAssertEqual(summary.sets[0].setNumber, 1)
        XCTAssertEqual(summary.sets[0].loadKg, 60, accuracy: 1e-6)
        XCTAssertNil(summary.sets[0].deltaVsFirstSameLoadPercent)
        XCTAssertEqual(summary.sets[1].setNumber, 2)
        XCTAssertEqual(summary.sets[1].loadKg, 80, accuracy: 1e-6)
        XCTAssertNil(summary.sets[1].deltaVsFirstSameLoadPercent)
        XCTAssertEqual(summary.sets[2].setNumber, 3)
        XCTAssertEqual(summary.sets[2].deltaVsFirstSameLoadPercent ?? .nan, -10.0, accuracy: 0.05)
        XCTAssertEqual(summary.interSetDeltaPercentAtCurrentLoad ?? .nan, -10.0, accuracy: 0.05)
    }

    func testDistinctLoadTodayExcludesOtherExerciseAndYesterday() {
        let records = [
            record(id: 1, load: 60, mcv: 0.80, date: now.addingTimeInterval(-60)),
            record(id: 2, load: 80, mcv: 0.60, date: now.addingTimeInterval(-120)),
            record(id: 3, load: 100, mcv: 0.50, date: now.addingTimeInterval(-86_400)),
        ]
        XCTAssertTrue(LiveLvpContext.hasDistinctLoadToday(
            exercise: .benchPress, currentLoadKg: 60, savedRecords: records,
            now: now, calendar: utcCalendar
        ))
        XCTAssertFalse(LiveLvpContext.hasDistinctLoadToday(
            exercise: .benchPress, currentLoadKg: 60, savedRecords: [records[0]],
            now: now, calendar: utcCalendar
        ))
        XCTAssertFalse(LiveLvpContext.hasDistinctLoadToday(
            exercise: .benchPress, currentLoadKg: 60, savedRecords: [records[2]],
            now: now, calendar: utcCalendar
        ))
    }
}
