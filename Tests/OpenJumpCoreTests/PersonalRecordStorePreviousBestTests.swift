import XCTest
@testable import OpenJumpCore

final class PersonalRecordStorePreviousBestTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func tempStore() throws -> (SQLiteStore, URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-pr-\(UUID().uuidString).sqlite")
        return (try SQLiteStore(databaseURL: url), url)
    }

    private func uuid(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", n))!
    }

    @discardableResult
    private func save(
        _ store: SQLiteStore,
        id: Int,
        owner: UUID,
        protocolKey: SavedProtocol = .cmj,
        side: String? = nil,
        drop: Double? = nil,
        at offset: TimeInterval,
        metricKey: String = "HEIGHT_CM",
        unit: String = "CENTIMETER",
        value: Double
    ) async throws -> SavedMeasurement {
        let measurement = try SavedMeasurement(
            id: uuid(id), sessionKey: "s-\(id)", ownerID: owner, protocolKey: protocolKey,
            side: side, dropHeightCm: drop, recordedAt: base.addingTimeInterval(offset),
            metrics: [try SavedMetric(key: metricKey, unit: unit, value: value, ordinal: 0)]
        )
        return try await store.save(measurement)
    }

    func testPreviousBestScopesOwnerProtocolSeriesAndOrder() async throws {
        let (store, url) = try tempStore(); defer { try? FileManager.default.removeItem(at: url) }
        let ana = try await store.createAthlete(name: "Ana")
        let ben = try await store.createAthlete(name: "Ben")
        // Earlier eligible CMJ rows for Ana; competing ineligible/other rows.
        try await save(store, id: 1, owner: ana.id, at: 10, value: 40)
        try await save(store, id: 2, owner: ana.id, at: 20, value: 42)
        try await save(store, id: 3, owner: ben.id, at: 15, value: 99) // other owner
        try await save(store, id: 4, owner: ana.id, protocolKey: .sj, at: 16, value: 80) // other protocol
        try await save(store, id: 5, owner: ana.id, at: 17, metricKey: "HEIGHT_CM", unit: "METER", value: 500) // wrong unit
        try await save(store, id: 6, owner: ana.id, at: 18, value: 0) // zero
        try await save(store, id: 7, owner: ana.id, at: 19, value: -5) // negative
        let candidate = try SavedMeasurement(
            id: uuid(100), sessionKey: "candidate", ownerID: ana.id, protocolKey: .cmj,
            recordedAt: base.addingTimeInterval(30),
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 45, ordinal: 0)]
        )
        let best = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .cmj, side: nil, dropHeightCm: nil,
            beforeDate: candidate.recordedAt, beforeID: candidate.id
        )
        XCTAssertEqual(best, 42)

        // A later row after the candidate must not become its "previous" best.
        try await save(store, id: 8, owner: ana.id, at: 40, value: 50)
        let still42 = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .cmj, side: nil, dropHeightCm: nil,
            beforeDate: candidate.recordedAt, beforeID: candidate.id
        )
        XCTAssertEqual(still42, 42)
        // For a row saved at t=50, prior best is 50 (from t=40).
        let laterCandidate = try SavedMeasurement(
            id: uuid(101), sessionKey: "later", ownerID: ana.id, protocolKey: .cmj,
            recordedAt: base.addingTimeInterval(50),
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 55, ordinal: 0)]
        )
        let bestForLater = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .cmj, side: nil, dropHeightCm: nil,
            beforeDate: laterCandidate.recordedAt, beforeID: laterCandidate.id
        )
        XCTAssertEqual(bestForLater, 50)
    }

    func testSameTimestampUsesUUIDOrderingAndExcludesSelf() async throws {
        let (store, url) = try tempStore(); defer { try? FileManager.default.removeItem(at: url) }
        let ana = try await store.createAthlete(name: "Ana")
        let low = try SavedMeasurement(
            id: UUID(uuidString: "00000000-0000-4000-8000-0000000000A1")!,
            sessionKey: "low", ownerID: ana.id, protocolKey: .cmj, recordedAt: base,
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 30, ordinal: 0)]
        )
        let mid = try SavedMeasurement(
            id: UUID(uuidString: "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA")!,
            sessionKey: "mid", ownerID: ana.id, protocolKey: .cmj, recordedAt: base,
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 35, ordinal: 0)]
        )
        let high = try SavedMeasurement(
            id: UUID(uuidString: "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB")!,
            sessionKey: "high", ownerID: ana.id, protocolKey: .cmj, recordedAt: base,
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 31, ordinal: 0)]
        )
        try await store.save(low)
        try await store.save(mid)
        try await store.save(high)
        // Candidate with an even later UUID sees max(30,35,31)=35.
        let candidate = try SavedMeasurement(
            id: UUID(uuidString: "CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC")!,
            sessionKey: "candidate", ownerID: ana.id, protocolKey: .cmj, recordedAt: base,
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 40, ordinal: 0)]
        )
        let best = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .cmj, side: nil, dropHeightCm: nil,
            beforeDate: candidate.recordedAt, beforeID: candidate.id
        )
        XCTAssertEqual(best, 35)
        // `mid` itself only sees the lower-UUID row (30), not the later 31/35.
        let bestForMid = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .cmj, side: nil, dropHeightCm: nil,
            beforeDate: mid.recordedAt, beforeID: mid.id
        )
        XCTAssertEqual(bestForMid, 30)
        // `low` sees no earlier row (self excluded).
        let bestForLow = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .cmj, side: nil, dropHeightCm: nil,
            beforeDate: low.recordedAt, beforeID: low.id
        )
        XCTAssertNil(bestForLow)
    }

    func testPrimaryMetricPreferenceCaseAndHorizontalHeightStray() async throws {
        let (store, url) = try tempStore(); defer { try? FileManager.default.removeItem(at: url) }
        let ana = try await store.createAthlete(name: "Ana")

        // Lowercase `height_cm` still participates (eligiblePrimary uppercases
        // keys and ProtocolPresentation prefers HEIGHT_CM regardless of case).
        let lower = try SavedMeasurement(
            id: uuid(1), sessionKey: "lower", ownerID: ana.id, protocolKey: .cmj,
            recordedAt: base.addingTimeInterval(1),
            metrics: [try SavedMetric(key: "height_cm", unit: "CENTIMETER", value: 46, ordinal: 0)]
        )
        try await store.save(lower)
        let candidate = try SavedMeasurement(
            id: uuid(90), sessionKey: "candidate", ownerID: ana.id, protocolKey: .cmj,
            recordedAt: base.addingTimeInterval(10),
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 45, ordinal: 0)]
        )
        let lowerBest = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .cmj, side: nil, dropHeightCm: nil,
            beforeDate: candidate.recordedAt, beforeID: candidate.id
        )
        XCTAssertEqual(lowerBest, 46, "lowercase height_cm is eligible and blocks a false PR")

        // Horizontal row carrying a preferred HEIGHT_CM is ineligible even if
        // it also has DISTANCE_M: primaryMetric prefers height keys.
        let strayHeight = try SavedMeasurement(
            id: uuid(2), sessionKey: "horiz-stray", ownerID: ana.id, protocolKey: .horizontal,
            recordedAt: base.addingTimeInterval(2),
            metrics: [
                try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 60, ordinal: 0),
                try SavedMetric(key: "DISTANCE_M", unit: "METER", value: 99, ordinal: 1)
            ]
        )
        try await store.save(strayHeight)
        // Genuine horizontal distance row.
        try await save(store, id: 3, owner: ana.id, protocolKey: .horizontal, at: 3,
                       metricKey: "DISTANCE_M", unit: "METER", value: 5.1)
        let horizontalBest = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .horizontal, side: nil, dropHeightCm: nil,
            beforeDate: base.addingTimeInterval(10), beforeID: uuid(90)
        )
        XCTAssertEqual(horizontalBest, 5.1, "stray HEIGHT_CM horizontal row must be ignored")

        // Drop jump: RSI preferred over RSI_MOD even at a higher ordinal; a
        // row with only RSI_MOD is ineligible.
        let rsiAndMod = try SavedMeasurement(
            id: uuid(4), sessionKey: "rsi-mod", ownerID: ana.id, protocolKey: .dropJump,
            dropHeightCm: 30, recordedAt: base.addingTimeInterval(4),
            metrics: [
                try SavedMetric(key: "RSI_MOD", unit: "METER_PER_SECOND", value: 9.0, ordinal: 0),
                try SavedMetric(key: "RSI", unit: "METER_PER_SECOND", value: 2.5, ordinal: 1)
            ]
        )
        try await store.save(rsiAndMod)
        let onlyMod = try SavedMeasurement(
            id: uuid(5), sessionKey: "mod-only", ownerID: ana.id, protocolKey: .dropJump,
            dropHeightCm: 30, recordedAt: base.addingTimeInterval(5),
            metrics: [try SavedMetric(key: "RSI_MOD", unit: "METER_PER_SECOND", value: 8.0, ordinal: 0)]
        )
        try await store.save(onlyMod)
        let rsiBest = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .dropJump, side: nil, dropHeightCm: 30,
            beforeDate: base.addingTimeInterval(10), beforeID: uuid(90)
        )
        XCTAssertEqual(rsiBest, 2.5, "RSI preferred; RSI_MOD-only rows ineligible")

        // Wrong unit on the preferred lowest-ordinal metric is ineligible.
        let wrongUnit = try SavedMeasurement(
            id: uuid(6), sessionKey: "wrong-unit", ownerID: ana.id, protocolKey: .cmj,
            recordedAt: base.addingTimeInterval(6),
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "METER", value: 100, ordinal: 0)]
        )
        try await store.save(wrongUnit)
        let cmjBest = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .cmj, side: nil, dropHeightCm: nil,
            beforeDate: base.addingTimeInterval(10), beforeID: uuid(90)
        )
        XCTAssertEqual(cmjBest, 46, "wrong-unit row ignored; lowercase valid row remains")
    }

    func testUnilateralDropJumpHorizontalAndAsymmetrySeries() async throws {
        let (store, url) = try tempStore(); defer { try? FileManager.default.removeItem(at: url) }
        let ana = try await store.createAthlete(name: "Ana")
        // Unilateral sides are separate series; stray drop is ignored.
        try await save(store, id: 1, owner: ana.id, protocolKey: .unilateral, side: "LEFT", at: 1, value: 180)
        try await save(store, id: 2, owner: ana.id, protocolKey: .unilateral, side: "RIGHT", at: 2, value: 220)
        let leftBest = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .unilateral, side: "LEFT", dropHeightCm: nil,
            beforeDate: base.addingTimeInterval(10), beforeID: uuid(90)
        )
        XCTAssertEqual(leftBest, 180)
        let rightBest = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .unilateral, side: "RIGHT", dropHeightCm: nil,
            beforeDate: base.addingTimeInterval(10), beforeID: uuid(90)
        )
        XCTAssertEqual(rightBest, 220)
        // Invalid side returns nil rather than matching.
        let badSide = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .unilateral, side: "MIDDLE", dropHeightCm: nil,
            beforeDate: base.addingTimeInterval(10), beforeID: uuid(90)
        )
        XCTAssertNil(badSide)

        // Drop jump RSI is separated by exact drop height; wrong unit ignored.
        try await save(store, id: 3, owner: ana.id, protocolKey: .dropJump, drop: 30, at: 3,
                       metricKey: "RSI", unit: "METER_PER_SECOND", value: 2.2)
        try await save(store, id: 4, owner: ana.id, protocolKey: .dropJump, drop: 40, at: 4,
                       metricKey: "RSI", unit: "METER_PER_SECOND", value: 2.9)
        try await save(store, id: 5, owner: ana.id, protocolKey: .dropJump, drop: 30, at: 5,
                       metricKey: "RSI", unit: "METER_PER_SECOND", value: 2.4)
        let best30 = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .dropJump, side: nil, dropHeightCm: 30,
            beforeDate: base.addingTimeInterval(10), beforeID: uuid(90)
        )
        XCTAssertEqual(best30, 2.4)
        let best40 = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .dropJump, side: nil, dropHeightCm: 40,
            beforeDate: base.addingTimeInterval(10), beforeID: uuid(90)
        )
        XCTAssertEqual(best40, 2.9)
        let dropNil = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .dropJump, side: nil, dropHeightCm: nil,
            beforeDate: base.addingTimeInterval(10), beforeID: uuid(90)
        )
        XCTAssertNil(dropNil)

        // Horizontal distance uses DISTANCE_M/METER.
        try await save(store, id: 6, owner: ana.id, protocolKey: .horizontal, at: 6,
                       metricKey: "DISTANCE_M", unit: "METER", value: 5.1)
        let horizontalBest = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .horizontal, side: nil, dropHeightCm: nil,
            beforeDate: base.addingTimeInterval(10), beforeID: uuid(90)
        )
        XCTAssertEqual(horizontalBest, 5.1)

        // Asymmetry has no eligible record series.
        try await save(store, id: 7, owner: ana.id, protocolKey: .asymmetry, at: 7,
                       metricKey: "ASYMMETRY_PERCENT", unit: "PERCENT", value: 12)
        let asymmetryBest = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .asymmetry, side: nil, dropHeightCm: nil,
            beforeDate: base.addingTimeInterval(10), beforeID: uuid(90)
        )
        XCTAssertNil(asymmetryBest)
        // Candidate raw stray side does not participate in default series; SQL
        // only considers rows with side NULL.
        try await save(store, id: 8, owner: ana.id, protocolKey: .cmj, side: nil, drop: 30, at: 8, value: 2.0)
        try await save(store, id: 9, owner: ana.id, protocolKey: .cmj, at: 9, value: 3.0)
        let strayBest = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .cmj, side: nil, dropHeightCm: nil,
            beforeDate: base.addingTimeInterval(10), beforeID: uuid(90)
        )
        XCTAssertEqual(strayBest, 3.0)
    }

    func testPriorBestFindsOldRecordBeyond200NewerJumpsAndSupportsPreview() async throws {
        let (store, url) = try tempStore()
        defer { try? FileManager.default.removeItem(at: url) }
        let ana = try await store.createAthlete(name: "Ana")
        // Initial 50 cm PR at t = 0
        try await save(store, id: 1, owner: ana.id, protocolKey: .cmj, at: 0, value: 50.0)
        // 200 later 35 cm jumps (t = 1...200)
        for i in 1...200 {
            try await save(store, id: i + 1, owner: ana.id, protocolKey: .cmj, at: TimeInterval(i), value: 35.0)
        }
        // Unsaved preview (beforeID: nil) for a 40 cm jump at t = 201 sees the 50 cm PR
        let previewBest = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .cmj, side: nil, dropHeightCm: nil,
            beforeDate: base.addingTimeInterval(201), beforeID: nil
        )
        XCTAssertEqual(previewBest, 50.0)

        // Saved measurement at t = 201 also sees the 50 cm PR
        let savedBest = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .cmj, side: nil, dropHeightCm: nil,
            beforeDate: base.addingTimeInterval(201), beforeID: uuid(999)
        )
        XCTAssertEqual(savedBest, 50.0)

        // Looking back at an earlier jump (t = 0) ignores all later jumps
        let historicalBest = try await store.previousEligiblePrimaryBest(
            ownerID: ana.id, protocolKey: .cmj, side: nil, dropHeightCm: nil,
            beforeDate: base, beforeID: uuid(1)
        )
        XCTAssertNil(historicalBest)
    }
}
