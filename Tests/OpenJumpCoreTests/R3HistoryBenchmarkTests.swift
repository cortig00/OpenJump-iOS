import XCTest
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif
@testable import OpenJumpCore

/// R3 reproducible Linux benchmark / functional bounds for startup-style open
/// + roster + bounded history/encoder queries on a populated store. Not a
/// device measurement; the generous wall-clock bound only guards routine CI.
final class R3HistoryBenchmarkTests: XCTestCase {
    func testPopulatedStoreOpenRosterAndBoundedHistoryQueries() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-r3-bench-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let dbURL = directory.appendingPathComponent("db.sqlite")

        let base = Date(timeIntervalSince1970: 1_700_000_000)
        do {
            let seedStore = try SQLiteStore(databaseURL: dbURL)
            let athlete = try await seedStore.createAthlete(name: "Bench")
            for index in 0..<250 {
                let measurement = try SavedMeasurement(
                    sessionKey: "bench-jump-\(index)", ownerID: athlete.id, protocolKey: .cmj,
                    recordedAt: base.addingTimeInterval(Double(index) * 60),
                    metrics: [
                        try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 30 + Double(index % 12), ordinal: 0),
                        try SavedMetric(key: "FLIGHT_TIME_MS", unit: "MILLISECOND", value: 500 + Double(index % 40), ordinal: 1),
                    ]
                )
                _ = try await seedStore.save(measurement)
            }
            for index in 0..<100 {
                let session = SavedEncoderSession(
                    sessionKey: "bench-enc-\(index)", ownerID: athlete.id, exercise: .squat,
                    loadKg: 60 + Double(index % 30),
                    recordedAt: base.addingTimeInterval(Double(index) * 120), timingMode: .realTime,
                    repetitions: []
                )
                _ = try await seedStore.saveEncoderSession(session)
            }
            let count = try await seedStore.measurementCount(ownerID: athlete.id)
            XCTAssertEqual(count, 250)
        }

        // Timed region: reopening the populated DB (migrations no-op), roster,
        // bounded history page and a date/limit-bounded encoder query.
        let started = DispatchTime.now().uptimeNanoseconds
        let store = try SQLiteStore(databaseURL: dbURL)
        let roster = try await store.athletes(includeArchived: true)
        let history = try await store.history(limit: 100)
        let recent = try await store.history(
            recordedFrom: base.addingTimeInterval(3_000),
            recordedBefore: base.addingTimeInterval(6_000)
        )
        let encoders = try await store.encoderSessions(
            limit: 100,
            from: base.addingTimeInterval(2_400),
            before: base.addingTimeInterval(9_600)
        )
        let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000.0

        XCTAssertEqual(roster.count, 1)
        XCTAssertEqual(history.items.count, 100)
        XCTAssertEqual(recent.items.count, 50, "10 minutes of 1/min jumps in [3000, 6000)")
        XCTAssertEqual(encoders.count, 60, "2-minute encoder cadence in [2400, 9600)")
        XCTAssertLessThan(elapsedMs, 5_000.0, "populated open+history benchmark unexpectedly slow: \(elapsedMs) ms")
        print(String(format: "R3 benchmark: populated open + roster + history(100) + windowed history + bounded encoderSessions(60) in %.2f ms", elapsedMs))
    }

    func testWALPerformanceIndexesAndQueryPlans() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-wal-plan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let dbURL = directory.appendingPathComponent("db.sqlite")
        let store = try SQLiteStore(databaseURL: dbURL)
        _ = store // keep store open while inspecting

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }

        func queryStrings(_ sql: String) -> [String] {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            var rows: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                var parts: [String] = []
                for col in 0..<sqlite3_column_count(stmt) {
                    if let c = sqlite3_column_text(stmt, col) {
                        parts.append(String(cString: c))
                    }
                }
                rows.append(parts.joined(separator: " "))
            }
            return rows
        }

        XCTAssertEqual(queryStrings("PRAGMA journal_mode"), ["wal"])
        let indexes = Set(queryStrings("SELECT name FROM sqlite_master WHERE type='index'"))
        for name in [
            "assessments_owner_protocol_history",
            "encoder_sessions_history",
            "encoder_sessions_owner_exercise_history",
            "encoder_sessions_best_mcv",
            "mobility_evaluations_history",
            "fvp_assessments_history",
            "fvp_attempts_source_measurement",
        ] {
            XCTAssertTrue(indexes.contains(name), "Missing index: \(name)")
        }

        for (label, sql) in [
            ("encoder owner+exercise", "EXPLAIN QUERY PLAN SELECT id FROM encoder_sessions WHERE owner_id='x' AND exercise='SQUAT' ORDER BY recorded_at DESC, id DESC LIMIT 20"),
            ("encoder history", "EXPLAIN QUERY PLAN SELECT id FROM encoder_sessions ORDER BY recorded_at DESC, id DESC LIMIT 5"),
            ("mobility history", "EXPLAIN QUERY PLAN SELECT id FROM mobility_evaluations ORDER BY created_at DESC, id ASC LIMIT 5"),
            ("fvp history", "EXPLAIN QUERY PLAN SELECT id FROM fvp_assessments ORDER BY recorded_at DESC, id DESC LIMIT 5"),
        ] {
            let plan = queryStrings(sql).joined(separator: " | ")
            XCTAssertTrue(plan.contains("USING INDEX") || plan.contains("USING COVERING INDEX"),
                          "Expected index scan for \(label), got: \(plan)")
            XCTAssertFalse(plan.contains("USE TEMP B-TREE FOR ORDER BY"),
                           "Unexpected temp sort for \(label), got: \(plan)")
        }
    }
}
