import XCTest
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif
@testable import OpenJumpCore

/// Slice 6C migration gate: v1/v4/v5 databases migrate additively to v6
/// preserving rows; future versions reject; testing-table CHECK
/// constraints and FK behaviors (SET NULL group, CASCADE participants)
/// hold.
final class SQLiteMigrationV6Tests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-v6-\(UUID().uuidString).sqlite")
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

    /// Minimal v4-shaped database (athletes/assessments/metrics only).
    private func legacyV4Database() throws -> (url: URL, athleteID: UUID) {
        let url = temporaryURL()
        let athleteID = UUID()
        let sql = """
            CREATE TABLE athletes (id TEXT PRIMARY KEY NOT NULL,name TEXT NOT NULL,weight_kg REAL,height_cm REAL,notes TEXT,created_at REAL NOT NULL,updated_at REAL NOT NULL,archived_at REAL,avatar_key TEXT);
            INSERT INTO athletes VALUES('\(athleteID.uuidString)','Legacy',70,180,'note',10,11,NULL,'avatar_key');
            CREATE TABLE assessments (id TEXT PRIMARY KEY NOT NULL,session_key TEXT NOT NULL UNIQUE,owner_id TEXT REFERENCES athletes(id) ON DELETE RESTRICT,protocol_key TEXT NOT NULL,side TEXT,drop_height_cm REAL,recorded_at REAL NOT NULL,notes TEXT);
            CREATE TABLE attempt_metrics (assessment_id TEXT NOT NULL REFERENCES assessments(id) ON DELETE CASCADE,metric_key TEXT NOT NULL,unit TEXT NOT NULL,value REAL NOT NULL,ordinal INTEGER NOT NULL,PRIMARY KEY(assessment_id, ordinal));
            INSERT INTO assessments VALUES('\(UUID().uuidString)','legacy-session','\(athleteID.uuidString)','CMJ',NULL,NULL,20,'owned');
            PRAGMA user_version=4;
            """
        XCTAssertEqual(execCode(url, sql), SQLITE_OK)
        return (url, athleteID)
    }

    func testV4DatabaseMigratesToV6PreservingRows() async throws {
        let (url, athleteID) = try legacyV4Database()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        XCTAssertEqual(try scalar(url, "PRAGMA user_version"), 10)
        let roster = try await store.athletes(includeArchived: true)
        XCTAssertEqual(roster.first?.id, athleteID)
        XCTAssertEqual(roster.first?.name, "Legacy")
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM assessments"), 1)
        for table in ["testing_sessions", "testing_participants", "testing_session_measurements"] {
            XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM \(table)"), 0, "\(table) must exist empty")
        }
    }

    func testV5DatabaseMigratesToV6() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        // Create a current (v6) store, then rewind it to a true v5 shape:
        // drop testing tables and stamp version 5.
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        XCTAssertEqual(execCode(url, """
            DROP TABLE testing_session_measurements;
            DROP TABLE testing_participants;
            DROP TABLE testing_sessions;
            DROP TABLE fvp_attempts;
            DROP TABLE fvp_conditions;
            DROP TABLE fvp_assessments;
            DROP TABLE encoder_session_traces;
            DROP TABLE encoder_rep_metrics;
            DROP TABLE encoder_repetitions;
            DROP TABLE encoder_sessions;
            PRAGMA user_version=5;
            """), SQLITE_OK)

        let reopened = try SQLiteStore(databaseURL: url)
        XCTAssertEqual(try scalar(url, "PRAGMA user_version"), 10)
        let roster = try await reopened.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [athlete.id])
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM testing_sessions"), 0)
    }

    func testFutureVersionRejected() throws {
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

    func testTestingTableChecksAndForeignKeyBehaviors() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        let group = try await store.createGroup(name: "Team", memberIDs: [athlete.id])
        let session = try await store.createTestingSession(
            groupID: group.id, protocolKey: .cmj, targetAttempts: 2
        )

        let sessionID = session.id.uuidString
        XCTAssertNotEqual(execCode(url, """
            INSERT INTO testing_sessions VALUES('\(UUID().uuidString)',NULL,'X','WRONG','CMJ',NULL,NULL,1,'ACTIVE',0,1,1,NULL);
            """), SQLITE_OK)
        XCTAssertNotEqual(execCode(url, """
            INSERT INTO testing_sessions VALUES('\(UUID().uuidString)',NULL,'X','JUMP','ASYMMETRY',NULL,NULL,1,'ACTIVE',0,1,1,NULL);
            """), SQLITE_OK)
        // target_attempts 0 violates CHECK.
        XCTAssertEqual(execCode(url, """
            INSERT INTO testing_sessions VALUES('\(UUID().uuidString)',NULL,'X','JUMP','CMJ',NULL,NULL,0,'ACTIVE',0,1,1,NULL);
            """), SQLITE_CONSTRAINT)

        // Deleting the group SET NULLs the session's group_id (snapshot name kept).
        XCTAssertEqual(execCode(url, "PRAGMA foreign_keys=ON; DELETE FROM athlete_groups WHERE id='\(group.id.uuidString)';"), SQLITE_OK)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM testing_sessions WHERE group_id IS NULL"), 1)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM testing_sessions WHERE group_name_snapshot='Team'"), 1)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM testing_participants WHERE session_id='\(sessionID)'"), 1)

        // Deleting the session cascades participants.
        XCTAssertEqual(execCode(url, "PRAGMA foreign_keys=ON; DELETE FROM testing_sessions WHERE id='\(sessionID)';"), SQLITE_OK)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM testing_participants WHERE session_id='\(sessionID)'"), 0)
    }
}
