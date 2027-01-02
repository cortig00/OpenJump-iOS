import XCTest
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif
@testable import OpenJumpCore

/// Slice 4A migration gate: v1/v2/v3/v4 databases migrate additively to
/// v5 preserving rows and FKs; future/negative versions reject; new
/// CHECK constraints and ON DELETE behaviors hold.
final class SQLiteMigrationV5Tests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-v5-\(UUID().uuidString).sqlite")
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

    private func scalarText(_ url: URL, _ sql: String) throws -> String {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
        defer { if let stmt { sqlite3_finalize(stmt) } }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        return String(cString: sqlite3_column_text(stmt, 0))
    }

    /// Builds a database at the given historical schema version with one
    /// athlete and one legacy measurement.
    private func legacyDatabase(version: Int) throws -> (url: URL, athleteID: UUID, measurementID: UUID) {
        let url = temporaryURL()
        let athleteID = UUID()
        let measurementID = UUID()
        let avatarColumn = version >= 2 ? ", avatar_key TEXT" : ""
        var sql = """
            CREATE TABLE athletes (id TEXT PRIMARY KEY NOT NULL,name TEXT NOT NULL CHECK(length(trim(name)) BETWEEN 1 AND 120), \
            weight_kg REAL CHECK(weight_kg IS NULL OR weight_kg > 0),height_cm REAL CHECK(height_cm IS NULL OR height_cm > 0), \
            notes TEXT, created_at REAL NOT NULL, updated_at REAL NOT NULL, archived_at REAL\(avatarColumn));
            INSERT INTO athletes VALUES('\(athleteID.uuidString)','Legacy',70,180,'note',10,11,NULL\(version >= 2 ? ",'avatar_key'" : ""));
            CREATE TABLE assessments (id TEXT PRIMARY KEY NOT NULL,session_key TEXT NOT NULL UNIQUE, \
            owner_id TEXT REFERENCES athletes(id) ON DELETE RESTRICT,protocol_key TEXT NOT NULL,side TEXT, \
            drop_height_cm REAL,recorded_at REAL NOT NULL,notes TEXT);
            CREATE TABLE attempt_metrics (assessment_id TEXT NOT NULL REFERENCES assessments(id) ON DELETE CASCADE, \
            metric_key TEXT NOT NULL, unit TEXT NOT NULL, value REAL NOT NULL, ordinal INTEGER NOT NULL, \
            PRIMARY KEY(assessment_id, ordinal));
            INSERT INTO assessments VALUES('\(measurementID.uuidString)','legacy-session','\(athleteID.uuidString)','CMJ',NULL,NULL,20,'owned');
            INSERT INTO attempt_metrics VALUES('\(measurementID.uuidString)','HEIGHT_CM','CENTIMETER',31,0);
            """
        if version >= 3 {
            let sourceCheck = version >= 4 ? "'PHOTOS','FILES','CAMERA'" : "'PHOTOS','FILES'"
            sql += """
                CREATE TABLE assessment_events (assessment_id TEXT NOT NULL REFERENCES assessments(id) ON DELETE CASCADE, \
                event_key TEXT NOT NULL, ordinal INTEGER NOT NULL, frame_index INTEGER NOT NULL, pts_us INTEGER NOT NULL, \
                previous_pts_us INTEGER, next_pts_us INTEGER, PRIMARY KEY(assessment_id, ordinal));
                CREATE TABLE assessment_analysis (assessment_id TEXT PRIMARY KEY NOT NULL REFERENCES assessments(id) ON DELETE CASCADE, \
                source_kind TEXT NOT NULL CHECK(source_kind IN (\(sourceCheck))), \
                source_frame_count INTEGER NOT NULL, source_origin_us INTEGER NOT NULL, temporal_state TEXT NOT NULL, analysis_version INTEGER NOT NULL);
                INSERT INTO assessment_analysis VALUES('\(measurementID.uuidString)','FILES',12,1000000,'REALTIME_DECLARED',1);
                """
        }
        sql += "PRAGMA user_version=\(version);"
        XCTAssertEqual(execCode(url, sql), SQLITE_OK)
        return (url, athleteID, measurementID)
    }

    func testMigrationsFromV1ThroughV4ReachV6PreservingRows() async throws {
        for version in [1, 2, 3, 4] {
            let (url, athleteID, measurementID) = try legacyDatabase(version: version)
            defer { try? FileManager.default.removeItem(at: url) }
            let store = try SQLiteStore(databaseURL: url)
            _ = store
            XCTAssertEqual(try scalar(url, "PRAGMA user_version"), 10, "v\(version) must migrate to 10")
            XCTAssertEqual(try scalarText(url, "SELECT name FROM athletes WHERE id='\(athleteID.uuidString)'"), "Legacy")
            XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM assessments WHERE id='\(measurementID.uuidString)'"), 1)
            XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM attempt_metrics WHERE assessment_id='\(measurementID.uuidString)'"), 1)
            if version >= 3 {
                XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM assessment_analysis WHERE assessment_id='\(measurementID.uuidString)'"), 1)
            }
            // New v5 tables exist and are empty.
            for table in ["athlete_groups", "athlete_group_members", "mobility_evaluations",
                          "angle_analyses", "angle_analysis_frames", "angle_analysis_marks",
                          "assessment_calibrations", "assessment_spatial_marks"] {
                XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM \(table)"), 0, "\(table) must exist empty")
            }
            // The store is fully usable at v5.
            let roster = try await store.athletes(includeArchived: true)
            XCTAssertEqual(roster.first?.id, athleteID)
        }
    }

    func testFutureAndNegativeVersionsRejected() throws {
        for version in [11, 99, -1] {
            let (url, _, _) = try legacyDatabase(version: 4)
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertEqual(execCode(url, "PRAGMA user_version=\(version);"), SQLITE_OK)
            XCTAssertThrowsError(try SQLiteStore(databaseURL: url)) { error in
                XCTAssertEqual(error as? StoreError, .unsupportedSchema(version))
            }
        }
    }

    func testV5CheckConstraintsEnforced() throws {
        let (url, athleteID, measurementID) = try legacyDatabase(version: 4)
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try SQLiteStore(databaseURL: url)

        let groupID = UUID().uuidString
        XCTAssertEqual(execCode(url, """
            INSERT INTO athlete_groups VALUES('\(groupID)','  ',NULL,1,1,NULL);
            """), SQLITE_CONSTRAINT)
        XCTAssertEqual(execCode(url, """
            INSERT INTO athlete_groups VALUES('\(groupID)','Team',NULL,1,1,NULL);
            INSERT INTO mobility_evaluations VALUES('\(UUID().uuidString)','\(athleteID.uuidString)',1,2,'','[]');
            """), SQLITE_CONSTRAINT)
        XCTAssertEqual(execCode(url, """
            INSERT INTO angle_analyses(id,analysis_format,session_key,owner_id,created_at,updated_at,revision) VALUES('\(UUID().uuidString)','ANGLE_MULTI_FRAME_V1','s1','\(athleteID.uuidString)',1,1,0);
            INSERT INTO angle_analysis_frames VALUES('\(UUID().uuidString)','\(UUID().uuidString)',0,0,NULL,0,NULL,1920,1080,1920,1080,45,1,'\(UUID().uuidString.lowercased()).png',1920,1080,100,'\(String(repeating: "a", count: 64))','image/png');
            """), SQLITE_CONSTRAINT)
        XCTAssertEqual(execCode(url, """
            INSERT INTO assessment_spatial_marks VALUES('\(measurementID.uuidString)','WRONG',0,0,1,2);
            """), SQLITE_CONSTRAINT)
        XCTAssertEqual(execCode(url, """
            INSERT INTO assessment_calibrations VALUES('\(measurementID.uuidString)',0,0,0,100,0,0,-1);
            """), SQLITE_CONSTRAINT)
    }

    func testV5DeleteBehaviorsCascadeAndRestrict() throws {
        let (url, athleteID, measurementID) = try legacyDatabase(version: 4)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        _ = store

        let groupID = UUID().uuidString
        XCTAssertEqual(execCode(url, """
            PRAGMA foreign_keys=ON;
            INSERT INTO athlete_groups VALUES('\(groupID)','Team',NULL,1,1,NULL);
            INSERT INTO athlete_group_members VALUES('\(groupID)','\(athleteID.uuidString)');
            INSERT INTO mobility_evaluations VALUES('\(UUID().uuidString)','\(athleteID.uuidString)',1,1,'','[]');
            INSERT INTO assessment_calibrations VALUES('\(measurementID.uuidString)',0,0,0,100,0,2,0.02);
            """), SQLITE_OK)
        // RESTRICT: deleting the athlete while mobility references it fails.
        XCTAssertEqual(execCode(url, "PRAGMA foreign_keys=ON; DELETE FROM athletes WHERE id='\(athleteID.uuidString)';"), SQLITE_CONSTRAINT)
        // Remove mobility, then athlete delete cascades memberships.
        XCTAssertEqual(execCode(url, "DELETE FROM mobility_evaluations;"), SQLITE_OK)
        XCTAssertEqual(execCode(url, """
            PRAGMA foreign_keys=ON;
            DELETE FROM assessments WHERE id='\(measurementID.uuidString)';
            """), SQLITE_OK)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM assessment_calibrations"), 0)
        XCTAssertEqual(execCode(url, "PRAGMA foreign_keys=ON; DELETE FROM athletes WHERE id='\(athleteID.uuidString)';"), SQLITE_OK)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM athlete_group_members"), 0)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM athlete_groups"), 1)
        XCTAssertEqual(execCode(url, "PRAGMA foreign_keys=ON; DELETE FROM athlete_groups WHERE id='\(groupID)';"), SQLITE_OK)
    }
}
