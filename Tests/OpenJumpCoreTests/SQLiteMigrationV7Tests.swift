import XCTest
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif
@testable import OpenJumpCore

/// Slice 8D: v6 (and v1) databases migrate additively to v7 preserving
/// rows; future/negative versions reject; FVP CHECK/FK behaviors hold.
final class SQLiteMigrationV7Tests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-v7-\(UUID().uuidString).sqlite")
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

    func testV6DatabaseMigratesToV7PreservingRows() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        XCTAssertEqual(execCode(url, """
            DROP TABLE fvp_attempts;
            DROP TABLE fvp_conditions;
            DROP TABLE fvp_assessments;
            DROP TABLE encoder_session_traces;
            DROP TABLE encoder_rep_metrics;
            DROP TABLE encoder_repetitions;
            DROP TABLE encoder_sessions;
            PRAGMA user_version=6;
            """), SQLITE_OK)

        let reopened = try SQLiteStore(databaseURL: url)
        XCTAssertEqual(try scalar(url, "PRAGMA user_version"), 10)
        let roster = try await reopened.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [athlete.id])
        for table in ["fvp_assessments", "fvp_conditions", "fvp_attempts"] {
            XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM \(table)"), 0, "\(table) must exist empty")
        }
    }

    func testV1DatabaseMigratesToV7PreservingRows() throws {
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
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM fvp_assessments"), 0)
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

    func testFvpChecksAndForeignKeyBehaviors() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        let series = FvpSeriesInput(
            fvpProtocol: .sj, bodyMassKg: 80, pushOffMode: .common, commonPushOffM: 0.40,
            conditions: [
                FvpConditionDraft(conditionKey: "load-0", addedLoadKg: 0,
                                  attempts: [FvpAttemptDraft(heightM: 0.40, method: .flightTimeVideo, sourceFps: 240)]),
                FvpConditionDraft(conditionKey: "load-20", addedLoadKg: 20,
                                  attempts: [FvpAttemptDraft(heightM: 0.32, method: .flightTimeVideo, sourceFps: 240)]),
            ]
        )
        let inputs = try XCTUnwrap(series.selectedConditionInputs())
        let result = try fvpEvaluate(evaluationID: "t", fvpProtocol: .sj, bodyMassKg: 80,
                                     points: try inputs.map { try $0.toPoint() })
        let saved = try SavedFvpAssessment.make(
            sessionKey: "fvp-checks", ownerID: athlete.id, series: series, result: result,
            bodyMassSource: .profile, pushOffSource: .measured
        )
        _ = try await store.saveFvpAssessment(saved)

        // CHECK protocol_key.
        XCTAssertEqual(execCode(url, """
            INSERT INTO fvp_assessments VALUES('\(UUID().uuidString)','bad-proto','\(athlete.id.uuidString)','XX',1,80,'PROFILE','COMMON',0.4,'MEASURED',NULL,NULL,NULL,NULL,NULL,NULL,NULL,'fvp-poc-1.0','fvp-app-1.0',NULL,2500,-800,800,NULL,NULL,NULL,2,1,2,900,1700,NULL,NULL,'',NULL,'UNKNOWN',NULL,'UNKNOWN',NULL);
            """), SQLITE_CONSTRAINT)
        // CHECK condition_count >= 2.
        XCTAssertEqual(execCode(url, """
            INSERT INTO fvp_assessments VALUES('\(UUID().uuidString)','bad-count','\(athlete.id.uuidString)','SJ',1,80,'PROFILE','COMMON',0.4,'MEASURED',NULL,NULL,NULL,NULL,NULL,NULL,NULL,'fvp-poc-1.0','fvp-app-1.0',NULL,2500,-800,800,NULL,NULL,NULL,1,1,2,900,1700,NULL,NULL,'',NULL,'UNKNOWN',NULL,'UNKNOWN',NULL);
            """), SQLITE_CONSTRAINT)
        // CHECK valid IN (0,1) on attempts.
        let conditionID = saved.conditions[0].id.uuidString
        XCTAssertEqual(execCode(url, """
            INSERT INTO fvp_attempts VALUES('\(UUID().uuidString)','\(conditionID)',9,0.3,'MANUAL',NULL,NULL,NULL,2,'reason',NULL);
            """), SQLITE_CONSTRAINT)
        // Owner RESTRICT: deleting the athlete while FVP rows exist fails with FK on.
        XCTAssertNotEqual(execCode(url, """
            PRAGMA foreign_keys=ON;
            DELETE FROM athletes WHERE id='\(athlete.id.uuidString)';
            """), SQLITE_OK)
        // Deleting the assessment cascades conditions and attempts.
        XCTAssertEqual(execCode(url, "PRAGMA foreign_keys=ON; DELETE FROM fvp_assessments WHERE id='\(saved.id.uuidString)';"), SQLITE_OK)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM fvp_conditions"), 0)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM fvp_attempts"), 0)
    }
}
