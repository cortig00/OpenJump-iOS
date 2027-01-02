import XCTest
@testable import OpenJumpCore

/// Port of `ProgressSeriesTest.kt` onto `[SavedMeasurement]`.
final class ProgressSeriesTests: XCTestCase {
    private func uuid(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }

    private func measurement(
        id: Int,
        value: Double,
        protocolKey: SavedProtocol = .unilateral,
        side: String? = "LEFT",
        dropHeightCm: Double? = nil,
        date: Double? = nil
    ) throws -> SavedMeasurement {
        let key = protocolKey == .dropJump ? "RSI" : "HEIGHT_CM"
        let unit = protocolKey == .dropJump ? "METER_PER_SECOND" : "CENTIMETER"
        return try SavedMeasurement(
            id: uuid(id),
            sessionKey: "progress-\(id)",
            ownerID: nil,
            protocolKey: protocolKey,
            side: side,
            dropHeightCm: dropHeightCm,
            recordedAt: Date(timeIntervalSince1970: date ?? Double(id)),
            metrics: [try SavedMetric(key: key, unit: unit, value: value, ordinal: 0)]
        )
    }

    func testConditionsMatchPRAndPointsAreChronologicalPerSeries() throws {
        let groups = ProgressSeriesBuilder.build(measurements: [
            try measurement(id: 1, value: 16.0),
            try measurement(id: 2, value: 22.0),
            try measurement(id: 3, value: 23.0),
            try measurement(id: 4, value: 20.0),
            try measurement(id: 5, value: 19.0, side: "RIGHT"),
            try measurement(id: 6, value: 28.0, side: "RIGHT"),
            try measurement(id: 7, value: 1.4, protocolKey: .dropJump, side: nil, dropHeightCm: 20.0),
            try measurement(id: 8, value: 1.9, protocolKey: .dropJump, side: nil, dropHeightCm: 40.0),
            try measurement(id: 9, value: 1.5, protocolKey: .dropJump, side: nil, dropHeightCm: 20.0),
        ])

        let left = try XCTUnwrap(groups.first { $0.seriesKey.side == "LEFT" })
        XCTAssertEqual(left.points.map(\.measurementID), [uuid(1), uuid(2), uuid(3), uuid(4)])
        XCTAssertEqual(left.personalBest.measurementID, uuid(3))
        XCTAssertEqual(left.personalBest.value, 23.0)
        XCTAssertEqual(groups.filter { $0.seriesKey.protocolKey == .dropJump }.count, 2)
        XCTAssertEqual(
            groups.first { $0.seriesKey.dropHeightCm == 20.0 }?.points.map(\.measurementID),
            [uuid(7), uuid(9)]
        )
        XCTAssertEqual(
            groups.first { $0.seriesKey.dropHeightCm == 40.0 }?.points.map(\.measurementID),
            [uuid(8)]
        )
    }

    func testWindowCapsPlotWithoutLosingHistoricalPROrChronology() throws {
        let input = try (1...70).map {
            try measurement(id: $0, value: $0 == 1 ? 99.0 : Double($0), date: 1000.0 - Double($0))
        }
        let series = try XCTUnwrap(ProgressSeriesBuilder.build(measurements: input, pointLimit: 5).first)
        XCTAssertEqual(series.totalCount, 70)
        XCTAssertEqual(series.points.count, 5)
        XCTAssertEqual(series.points.map(\.measurementID), [uuid(5), uuid(4), uuid(3), uuid(2), uuid(1)])
        XCTAssertEqual(series.personalBest.measurementID, uuid(1))
    }

    func testTimestampsDetermineSpacingAndSinglePointIsCentered() {
        let positions = ProgressSeriesBuilder.xPositions(for: [
            Date(timeIntervalSince1970: 0),
            Date(timeIntervalSince1970: 10),
            Date(timeIntervalSince1970: 100),
        ])
        XCTAssertEqual(positions.count, 3)
        XCTAssertEqual(positions[0], 0, accuracy: 1e-12)
        XCTAssertEqual(positions[1], 0.1, accuracy: 1e-12)
        XCTAssertEqual(positions[2], 1, accuracy: 1e-12)
        XCTAssertEqual(ProgressSeriesBuilder.xPositions(for: [Date(timeIntervalSince1970: 42)]), [0.5])
        XCTAssertEqual(
            ProgressSeriesBuilder.xPositions(for: [
                Date(timeIntervalSince1970: 42), Date(timeIntervalSince1970: 42),
            ]),
            [0.5, 0.5]
        )
        XCTAssertTrue(ProgressSeriesBuilder.xPositions(for: []).isEmpty)
    }

    func testOneEligibleMeasurementHasOnePointAndFirstMarkAsBest() throws {
        let series = try XCTUnwrap(ProgressSeriesBuilder.build(
            measurements: [try measurement(id: 5, value: 21.0)]
        ).first)
        XCTAssertEqual(series.totalCount, 1)
        XCTAssertEqual(series.points.first?.measurementID, uuid(5))
        XCTAssertEqual(series.personalBest.measurementID, uuid(5))
    }

    func testInvalidRowsCannotAppearInProgress() throws {
        let groups = ProgressSeriesBuilder.build(measurements: [
            try measurement(id: 1, value: 0.0),
            try measurement(id: 2, value: 4.0, side: nil),
            try measurement(id: 3, value: 3.0, protocolKey: .dropJump, side: nil, dropHeightCm: nil),
        ])
        XCTAssertTrue(groups.isEmpty)
    }

    func testPlottedVariabilityCoversExactlyTheLatestWindow() throws {
        let input = try (1...12).map { try measurement(id: $0, value: Double($0), date: Double($0)) }
        let series = try XCTUnwrap(ProgressSeriesBuilder.build(measurements: input, pointLimit: 4).first)
        XCTAssertEqual(series.totalCount, 12)
        XCTAssertEqual(series.points.map(\.value), [9.0, 10.0, 11.0, 12.0])
        let variability = try XCTUnwrap(ProgressSeriesBuilder.variability(of: series))
        // mean 10.5, deviations ±1.5 and ±0.5 -> sample variance 5/3.
        XCTAssertEqual(variability.mean, 10.5, accuracy: 1e-12)
        XCTAssertEqual(variability.sampleStandardDeviation ?? .nan, sqrt(5.0 / 3.0), accuracy: 1e-15)
        XCTAssertEqual(variability.populationStandardDeviation ?? .nan, sqrt(5.0 / 4.0), accuracy: 1e-15)
        XCTAssertEqual(
            variability.coefficientOfVariationPercent ?? .nan,
            sqrt(5.0 / 3.0) / 10.5 * 100.0,
            accuracy: 1e-13
        )
    }

    func testDefaultWindowUsesOnlyTheFiftyPlottedPointsNotTheFullHistory() throws {
        let full = try (1...70).map { try measurement(id: $0, value: Double($0), date: Double($0)) }
        let series = try XCTUnwrap(ProgressSeriesBuilder.build(measurements: full).first)
        XCTAssertEqual(series.totalCount, 70)
        XCTAssertEqual(series.points.count, 50)
        XCTAssertEqual(series.points.first?.measurementID, uuid(21))
        XCTAssertEqual(series.points.last?.measurementID, uuid(70))

        let windowed = try XCTUnwrap(ProgressSeriesBuilder.variability(of: series))
        let standaloneWindow = try XCTUnwrap(ProgressSeriesBuilder.variability(
            of: ProgressSeriesBuilder.build(measurements: Array(full.suffix(50))).first!
        ))
        XCTAssertEqual(windowed.coefficientOfVariationPercent, standaloneWindow.coefficientOfVariationPercent)
        let allHistory = SeriesVariabilityCalculator.compute(values: full.map { Double(Int($0.id.uuidString.suffix(12)) ?? 0) })
        XCTAssertNotEqual(
            allHistory?.coefficientOfVariationPercent,
            windowed.coefficientOfVariationPercent
        )
    }

    func testSinglePlottedPointHasNoVariabilityButKeepsItsPoint() throws {
        let series = try XCTUnwrap(ProgressSeriesBuilder.build(
            measurements: [try measurement(id: 5, value: 21.0)]
        ).first)
        XCTAssertEqual(series.points.count, 1)
        XCTAssertNil(ProgressSeriesBuilder.variability(of: series))
    }

    func testConstantPlottedWindowIsExactlyZeroVariability() throws {
        let input = try (1...3).map { try measurement(id: $0, value: 21.0, date: Double($0)) }
        let variability = try XCTUnwrap(ProgressSeriesBuilder.variability(
            of: ProgressSeriesBuilder.build(measurements: input).first!
        ))
        XCTAssertEqual((variability.sampleStandardDeviation ?? .nan).bitPattern, 0)
        XCTAssertEqual((variability.coefficientOfVariationPercent ?? .nan).bitPattern, 0)
    }

    func testDailyAggregationGroupsByCalendarDay() throws {
        // 2026-01-01/02 at noon UTC in a fixed Gregorian UTC calendar.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func noon(day: Int) -> Double {
            var components = DateComponents()
            components.year = 2026; components.month = 1; components.day = day
            components.hour = 12
            return calendar.date(from: components)!.timeIntervalSince1970
        }
        let series = try XCTUnwrap(ProgressSeriesBuilder.build(measurements: [
            try measurement(id: 1, value: 10.0, date: noon(day: 1)),
            try measurement(id: 2, value: 20.0, date: noon(day: 1) + 3600),
            try measurement(id: 3, value: 30.0, date: noon(day: 2)),
        ]).first)

        let daily = ProgressSeriesBuilder.dailyPoints(in: series, calendar: calendar)
        XCTAssertEqual(daily.count, 2)
        XCTAssertEqual(daily[0].dayStart, calendar.startOfDay(for: Date(timeIntervalSince1970: noon(day: 1))))
        XCTAssertEqual(daily[0].averageValue, 15.0, accuracy: 1e-12)
        XCTAssertEqual(daily[0].bestValue, 20.0, accuracy: 0.0)
        XCTAssertEqual(daily[0].count, 2)
        XCTAssertEqual(daily[1].averageValue, 30.0, accuracy: 1e-12)
        XCTAssertEqual(daily[1].count, 1)
    }
}
