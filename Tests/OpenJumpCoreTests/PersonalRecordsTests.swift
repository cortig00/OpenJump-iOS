import XCTest
@testable import OpenJumpCore

/// Port of `PersonalRecordsTest.kt` onto `[SavedMeasurement]` (the Swift
/// adaptation replaces candidate rows; bilateral origin/attempt ordinals
/// do not exist for single saved measurements and are dropped).
final class PersonalRecordsTests: XCTestCase {
    private func uuid(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }

    private func measurement(
        id: Int,
        value: Double,
        protocolKey: SavedProtocol = .cmj,
        side: String? = nil,
        dropHeightCm: Double? = nil,
        date: Double? = nil,
        ownerID: UUID? = nil,
        metricKey: String? = nil,
        metricUnit: String? = nil
    ) throws -> SavedMeasurement {
        let key = metricKey ?? (protocolKey == .dropJump ? "RSI" : protocolKey == .horizontal ? "DISTANCE_M" : "HEIGHT_CM")
        let unit = metricUnit ?? (protocolKey == .dropJump ? "METER_PER_SECOND" : protocolKey == .horizontal ? "METER" : "CENTIMETER")
        return try SavedMeasurement(
            id: uuid(id),
            sessionKey: "pr-\(id)",
            ownerID: ownerID,
            protocolKey: protocolKey,
            side: side,
            dropHeightCm: dropHeightCm,
            recordedAt: Date(timeIntervalSince1970: date ?? Double(id)),
            metrics: [try SavedMetric(key: key, unit: unit, value: value, ordinal: 0)]
        )
    }

    func testSeparatesProtocolsSidesAndDropHeightsWithoutRounding() throws {
        let records = PersonalRecords.calculate(measurements: [
            try measurement(id: 1, value: 32.0),
            try measurement(id: 2, value: 34.0),
            try measurement(id: 3, value: 40.0, protocolKey: .sj),
            try measurement(id: 4, value: 21.0, protocolKey: .unilateral, side: "LEFT"),
            try measurement(id: 5, value: 26.0, protocolKey: .unilateral, side: "RIGHT"),
            try measurement(id: 6, value: 1.8, protocolKey: .dropJump, dropHeightCm: 30.0),
            try measurement(id: 7, value: 2.0, protocolKey: .dropJump, dropHeightCm: 40.0),
            try measurement(id: 8, value: 2.2, protocolKey: .dropJump, dropHeightCm: 30.0),
            try measurement(id: 9, value: 2.3, protocolKey: .horizontal),
        ])

        XCTAssertEqual(records.count, 7)
        let cmj = try XCTUnwrap(records.first { $0.seriesKey.protocolKey == .cmj })
        XCTAssertEqual(cmj.measurementID, uuid(2))
        XCTAssertEqual(cmj.value, 34.0, accuracy: 0.0)
        XCTAssertEqual(cmj.previousBest, 32.0)
        XCTAssertEqual(
            records.first { $0.seriesKey.dropHeightCm == 30.0 }?.measurementID,
            uuid(8)
        )
        XCTAssertEqual(
            records.first { $0.seriesKey.dropHeightCm == 40.0 }?.measurementID,
            uuid(7)
        )
        XCTAssertEqual(
            Set(records.filter { $0.seriesKey.protocolKey == .unilateral }.compactMap(\.seriesKey.side)),
            ["LEFT", "RIGHT"]
        )
        // Output order: protocol order, then side, then drop height.
        XCTAssertEqual(records.map(\.seriesKey.protocolKey), [.cmj, .sj, .unilateral, .unilateral, .dropJump, .dropJump, .horizontal])
    }

    func testLaterHigherUnilateralWinsWithPreviousBest() throws {
        let records = PersonalRecords.calculate(measurements: [
            try measurement(id: 1, value: 21.0, protocolKey: .unilateral, side: "LEFT"),
            try measurement(id: 2, value: 24.0, protocolKey: .unilateral, side: "LEFT"),
            try measurement(id: 3, value: 20.0, protocolKey: .unilateral, side: "RIGHT"),
            try measurement(id: 4, value: 23.0, protocolKey: .unilateral, side: "LEFT"),
        ])

        let left = try XCTUnwrap(records.first { $0.seriesKey.side == "LEFT" })
        XCTAssertEqual(left.measurementID, uuid(2))
        XCTAssertEqual(left.previousBest, 21.0)
        XCTAssertNil(records.first { $0.seriesKey.side == "RIGHT" }?.previousBest)
    }

    func testEarliestEqualValueWinsAndIneligibleRowsAreExcluded() throws {
        let records = PersonalRecords.calculate(measurements: [
            try measurement(id: 10, value: 42.0, date: 100),
            try measurement(id: 9, value: 42.0, date: 100),
            // Unilateral without side, drop jump without drop height.
            try measurement(id: 20, value: 55.0, protocolKey: .unilateral),
            try measurement(id: 21, value: 3.0, protocolKey: .dropJump),
            try measurement(id: 22, value: 5.0, protocolKey: .asymmetry, metricKey: "ASYMMETRY_PERCENT", metricUnit: "PERCENT"),
            try measurement(id: 24, value: 0.0),
            // Wrong primary metric key for CMJ.
            try measurement(id: 25, value: 9.0, metricKey: "RSI", metricUnit: "METER_PER_SECOND"),
        ])

        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.measurementID, uuid(9))
        XCTAssertNil(records.first?.previousBest)
    }

    func testTwoHundredOldResultsAreConsideredAndDeletionRecomputes() throws {
        let rows = try (1...200).map { try measurement(id: $0, value: Double($0)) }
        XCTAssertEqual(PersonalRecords.calculate(measurements: rows).first?.measurementID, uuid(200))
        XCTAssertEqual(
            PersonalRecords.calculate(measurements: Array(rows.dropLast())).first?.measurementID,
            uuid(199)
        )
    }

    func testAthleteFilterRestrictsCompetingMeasurements() throws {
        let ownerA = uuid(1000)
        let ownerB = uuid(1001)
        let rows = [
            try measurement(id: 1, value: 30.0, ownerID: ownerA),
            try measurement(id: 2, value: 50.0, ownerID: ownerB),
            try measurement(id: 3, value: 60.0), // unowned
        ]
        XCTAssertEqual(
            PersonalRecords.calculate(measurements: rows, athleteID: ownerA).first?.value,
            30.0
        )
        XCTAssertEqual(
            PersonalRecords.calculate(measurements: rows, athleteID: ownerB).first?.value,
            50.0
        )
        XCTAssertEqual(PersonalRecords.calculate(measurements: rows).first?.value, 60.0)
        XCTAssertTrue(PersonalRecords.calculate(measurements: []).isEmpty)
    }
}
