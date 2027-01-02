import XCTest
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif
@testable import OpenJumpCore

/// Slice 9E: v7 (and v1) databases migrate additively to v8 preserving
/// rows; future/negative versions reject; encoder CHECK/FK behaviors hold.
final class SQLiteMigrationV8Tests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-v8-\(UUID().uuidString).sqlite")
    }

    private func execCode(_ url: URL, _ sql: String) -> Int32 {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else { return -1 }
        defer { sqlite3_close(db) }
        return sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func scalar(_ url: URL, _ sql: String) throws -> Int {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
        defer { if let stmt { sqlite3_finalize(stmt) } }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        return Int(sqlite3_column_int(stmt, 0))
    }

    private func dropEncoderTables(_ url: URL, stamp: Int) -> Int32 {
        execCode(url, """
            DROP TABLE encoder_session_traces;
            DROP TABLE encoder_rep_metrics;
            DROP TABLE encoder_repetitions;
            DROP TABLE encoder_sessions;
            PRAGMA user_version=\(stamp);
            """)
    }

    func testV7DatabaseMigratesToV8PreservingRows() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        XCTAssertEqual(dropEncoderTables(url, stamp: 7), SQLITE_OK)

        let reopened = try SQLiteStore(databaseURL: url)
        XCTAssertEqual(try scalar(url, "PRAGMA user_version"), 10)
        let roster = try await reopened.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [athlete.id])
        for table in ["encoder_sessions", "encoder_repetitions", "encoder_rep_metrics", "encoder_session_traces"] {
            XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM \(table)"), 0, "\(table) must exist empty")
        }
    }

    func testV1DatabaseMigratesToV8PreservingRows() throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let athleteID = UUID()
        let sql = """
            CREATE TABLE athletes (id TEXT PRIMARY KEY NOT NULL,name TEXT NOT NULL CHECK(length(trim(name)) BETWEEN 1 AND 120), \
            weight_kg REAL CHECK(weight_kg IS NULL OR weight_kg > 0),height_cm REAL CHECK(height_cm IS NULL OR height_cm > 0), \
            notes TEXT, created_at REAL NOT NULL, updated_at REAL NOT NULL, archived_at REAL);
            INSERT INTO athletes VALUES('\(athleteID.uuidString)','Legacy',70,180,'note',10,11,NULL);
            CREATE TABLE assessments (id TEXT PRIMARY KEY NOT NULL,session_key TEXT NOT NULL UNIQUE, \
            owner_id TEXT REFERENCES athletes(id) ON DELETE RESTRICT,protocol_key TEXT NOT NULL,side TEXT, \
            drop_height_cm REAL,recorded_at REAL NOT NULL,notes TEXT);
            CREATE TABLE attempt_metrics (assessment_id TEXT NOT NULL REFERENCES assessments(id) ON DELETE CASCADE, \
            metric_key TEXT NOT NULL, unit TEXT NOT NULL, value REAL NOT NULL, ordinal INTEGER NOT NULL, \
            PRIMARY KEY(assessment_id, ordinal));
            PRAGMA user_version=1;
            """
        XCTAssertEqual(execCode(url, sql), SQLITE_OK)
        _ = try SQLiteStore(databaseURL: url)
        XCTAssertEqual(try scalar(url, "PRAGMA user_version"), 10)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM athletes WHERE id='\(athleteID.uuidString)'"), 1)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM encoder_sessions"), 0)
    }

    func testFutureAndNegativeVersionsRejected() throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        _ = try SQLiteStore(databaseURL: url)
        XCTAssertEqual(execCode(url, "PRAGMA user_version=11;"), SQLITE_OK)
        XCTAssertThrowsError(try SQLiteStore(databaseURL: url)) {
            XCTAssertEqual($0 as? StoreError, .unsupportedSchema(11))
        }
        XCTAssertEqual(execCode(url, "PRAGMA user_version=-1;"), SQLITE_OK)
        XCTAssertThrowsError(try SQLiteStore(databaseURL: url)) {
            XCTAssertEqual($0 as? StoreError, .unsupportedSchema(-1))
        }
    }

    func testEncoderChecksAndCascadeBehaviors() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        let session = SavedEncoderSession(
            sessionKey: "enc-checks", ownerID: athlete.id, exercise: .squat, loadKg: 60,
            timingMode: .realTime, slowMotionFactor: 1.0,
            repetitions: [SavedEncoderRepetition(
                ordinal: 0, startSample: 0, endSample: 10,
                eccentricPhase: MovementPhase(direction: .down, startSample: 0, endSample: 5),
                concentricPhase: MovementPhase(direction: .up, startSample: 6, endSample: 10),
                quality: .valid, reasons: [],
                metrics: [SavedEncoderMetric(key: .mcv, value: 0.5, unit: .meterPerSecond, validity: .valid)]
            )],
            config: EncoderAnalysisConfig(), trace: []
        )
        _ = try await store.saveEncoderSession(session)

        // CHECK load_kg >= 0.
        XCTAssertEqual(execCode(url, """
            INSERT INTO encoder_sessions VALUES('\(UUID().uuidString)','bad-load','\(athlete.id.uuidString)','SQUAT',-1,1,NULL,NULL,NULL,NULL,'REAL_TIME',1.0,NULL,NULL,NULL,NULL,NULL,NULL,NULL,1,0,0,NULL,NULL,NULL,'{}');
            """), SQLITE_CONSTRAINT)
        // UNIQUE(session_id, ordinal) on repetitions.
        let repID = session.repetitions[0].id.uuidString
        XCTAssertEqual(execCode(url, """
            INSERT INTO encoder_repetitions VALUES('\(UUID().uuidString)','\(session.id.uuidString)',0,0,1,0,0,1,1,'VALID','');
            """), SQLITE_CONSTRAINT)
        // PRIMARY KEY(repetition_id, metric_key).
        XCTAssertEqual(execCode(url, """
            INSERT INTO encoder_rep_metrics VALUES('\(repID)','MCV',0.4,'METER_PER_SECOND','VALID',NULL);
            """), SQLITE_CONSTRAINT)
        // Owner RESTRICT with FK on.
        XCTAssertNotEqual(execCode(url, """
            PRAGMA foreign_keys=ON;
            DELETE FROM athletes WHERE id='\(athlete.id.uuidString)';
            """), SQLITE_OK)
        // Cascade: deleting the session removes reps, metrics and trace.
        XCTAssertEqual(execCode(url, "PRAGMA foreign_keys=ON; DELETE FROM encoder_sessions WHERE id='\(session.id.uuidString)';"), SQLITE_OK)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM encoder_repetitions"), 0)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM encoder_rep_metrics"), 0)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM encoder_session_traces"), 0)
    }
}
