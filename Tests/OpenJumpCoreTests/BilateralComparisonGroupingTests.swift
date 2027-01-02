import XCTest
@testable import OpenJumpCore

/// Bilateral day grouping over saved unilateral measurements (Slice 3B),
/// including BEST/MEAN summaries, athlete filtering, ineligible rows and
/// DST day boundaries with an injected calendar.
final class BilateralComparisonGroupingTests: XCTestCase {
    private func uuid(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }

    private func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(
        _ calendar: Calendar,
        year: Int = 2026, month: Int = 1, day: Int, hour: Int = 12, minute: Int = 0
    ) -> Date {
        var components = DateComponents()
        components.year = year; components.month = month; components.day = day
        components.hour = hour; components.minute = minute
        return calendar.date(from: components)!
    }

    private func unilateral(
        id: Int,
        value: Double,
        side: String?,
        at recordedAt: Date,
        ownerID: UUID? = nil,
        protocolKey: SavedProtocol = .unilateral,
        metricKey: String = "HEIGHT_CM",
        metricUnit: String = "CENTIMETER"
    ) throws -> SavedMeasurement {
        try SavedMeasurement(
            id: uuid(id),
            sessionKey: "bilateral-\(id)",
            ownerID: ownerID,
            protocolKey: protocolKey,
            side: side,
            recordedAt: recordedAt,
            metrics: [try SavedMetric(key: metricKey, unit: metricUnit, value: value, ordinal: 0)]
        )
    }

    func testGroupsByNaturalDayWithBestAndMeanSummaries() throws {
        let calendar = utcCalendar()
        let groups = BilateralComparisonGrouper.groups(
            measurements: [
                try unilateral(id: 1, value: 20.0, side: "LEFT", at: date(calendar, day: 1, hour: 9)),
                try unilateral(id: 2, value: 22.0, side: "LEFT", at: date(calendar, day: 1, hour: 18)),
                try unilateral(id: 3, value: 18.0, side: "RIGHT", at: date(calendar, day: 1, hour: 10)),
                try unilateral(id: 4, value: 30.0, side: "LEFT", at: date(calendar, day: 2)), // one-sided day
            ],
            calendar: calendar
        )

        XCTAssertEqual(groups.count, 2)
        let day1 = try XCTUnwrap(groups.first)
        XCTAssertEqual(day1.dayStart, calendar.startOfDay(for: date(calendar, day: 1)))
        XCTAssertEqual(day1.leftValues, [20.0, 22.0])
        XCTAssertEqual(day1.rightValues, [18.0])
        XCTAssertEqual(day1.metricKey, "HEIGHT_CM")
        XCTAssertEqual(day1.unit, "CENTIMETER")

        let best = try XCTUnwrap(day1.best)
        XCTAssertEqual(best.aggregation, .best)
        XCTAssertEqual(best.leftValue, 22.0, accuracy: 0.0)
        XCTAssertEqual(best.rightValue, 18.0, accuracy: 0.0)
        XCTAssertEqual(best.asymmetryPercent, 100.0 * 4.0 / 22.0, accuracy: 1e-12)
        XCTAssertEqual(best.higherSide, .left)

        let mean = try XCTUnwrap(day1.mean)
        XCTAssertEqual(mean.aggregation, .mean)
        XCTAssertEqual(mean.leftValue, 21.0, accuracy: 0.0)
        XCTAssertEqual(mean.rightValue, 18.0, accuracy: 0.0)
        XCTAssertEqual(mean.asymmetryPercent, 100.0 * 3.0 / 21.0, accuracy: 1e-12)

        let day2 = try XCTUnwrap(groups.last)
        XCTAssertNil(day2.best)
        XCTAssertNil(day2.mean)
        XCTAssertFalse(day2.isComplete)
        XCTAssertEqual(day2.leftValues, [30.0])

        XCTAssertEqual(
            BilateralComparisonGrouper.latestCompleteGroup(
                measurements: [
                    try unilateral(id: 1, value: 20.0, side: "LEFT", at: date(calendar, day: 1, hour: 9)),
                    try unilateral(id: 3, value: 18.0, side: "RIGHT", at: date(calendar, day: 1, hour: 10)),
                    try unilateral(id: 4, value: 30.0, side: "LEFT", at: date(calendar, day: 2)),
                ],
                calendar: calendar
            )?.dayStart,
            calendar.startOfDay(for: date(calendar, day: 1))
        )
    }

    func testAthleteFilterAndIneligibleRowsExcluded() throws {
        let calendar = utcCalendar()
        let athleteA = uuid(1000)
        let athleteB = uuid(1001)
        let measurements = [
            try unilateral(id: 1, value: 20.0, side: "LEFT", at: date(calendar, day: 1), ownerID: athleteA),
            try unilateral(id: 2, value: 18.0, side: "RIGHT", at: date(calendar, day: 1), ownerID: athleteB),
            try unilateral(id: 3, value: 25.0, side: "RIGHT", at: date(calendar, day: 1), ownerID: athleteA),
            // Wrong protocol, missing side, wrong metric and zero value.
            try unilateral(id: 4, value: 40.0, side: nil, at: date(calendar, day: 1), ownerID: athleteA, protocolKey: .cmj),
            try unilateral(id: 5, value: 40.0, side: nil, at: date(calendar, day: 1), ownerID: athleteA),
            try unilateral(id: 6, value: 2.0, side: "LEFT", at: date(calendar, day: 1), ownerID: athleteA, metricKey: "RSI", metricUnit: "METER_PER_SECOND"),
            try unilateral(id: 7, value: 0.0, side: "LEFT", at: date(calendar, day: 1), ownerID: athleteA),
        ]

        let forA = BilateralComparisonGrouper.groups(measurements: measurements, athleteID: athleteA, calendar: calendar)
        XCTAssertEqual(forA.count, 1)
        XCTAssertEqual(forA.first?.leftValues, [20.0])
        XCTAssertEqual(forA.first?.rightValues, [25.0])
        XCTAssertEqual(forA.first?.best?.higherSide, .right)

        let forAll = BilateralComparisonGrouper.groups(measurements: measurements, calendar: calendar)
        XCTAssertEqual(forAll.first?.rightValues, [18.0, 25.0])
    }

    func testEqualSidesYieldTieSummary() throws {
        let calendar = utcCalendar()
        let groups = BilateralComparisonGrouper.groups(
            measurements: [
                try unilateral(id: 1, value: 24.0, side: "LEFT", at: date(calendar, day: 3)),
                try unilateral(id: 2, value: 24.0, side: "RIGHT", at: date(calendar, day: 3)),
            ],
            calendar: calendar
        )
        XCTAssertEqual(groups.first?.best?.asymmetryPercent ?? .nan, 0.0, accuracy: 0.0)
        XCTAssertNil(groups.first?.best?.higherSide)
    }

    func testDSTSpringForwardKeepsLocalDayTogether() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        // 2026-03-08: clocks jump 02:00 EST -> 03:00 EDT.
        let beforeJump = date(calendar, month: 3, day: 8, hour: 1, minute: 30)
        let afterJump = date(calendar, month: 3, day: 8, hour: 3, minute: 30)
        let previousDay = date(calendar, month: 3, day: 7, hour: 23, minute: 30)

        let groups = BilateralComparisonGrouper.groups(
            measurements: [
                try unilateral(id: 1, value: 20.0, side: "LEFT", at: beforeJump),
                try unilateral(id: 2, value: 18.0, side: "RIGHT", at: afterJump),
                try unilateral(id: 3, value: 10.0, side: "LEFT", at: previousDay),
            ],
            calendar: calendar
        )

        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups.first?.leftValues, [10.0])
        XCTAssertEqual(groups.last?.leftValues, [20.0])
        XCTAssertEqual(groups.last?.rightValues, [18.0])
        XCTAssertTrue(groups.last?.isComplete ?? false)
        XCTAssertTrue(BilateralComparisonGrouper.latestCompleteGroup(
            measurements: [
                try unilateral(id: 1, value: 20.0, side: "LEFT", at: beforeJump),
                try unilateral(id: 2, value: 18.0, side: "RIGHT", at: afterJump),
            ],
            calendar: calendar
        )?.isComplete ?? false)
    }

    func testNoUnilateralMeasurementsYieldsNoGroups() throws {
        let calendar = utcCalendar()
        XCTAssertTrue(BilateralComparisonGrouper.groups(measurements: [], calendar: calendar).isEmpty)
        XCTAssertNil(BilateralComparisonGrouper.latestCompleteGroup(
            measurements: [
                try unilateral(id: 1, value: 40.0, side: nil, at: date(calendar, day: 1), protocolKey: .cmj),
            ],
            calendar: calendar
        ))
    }
}
