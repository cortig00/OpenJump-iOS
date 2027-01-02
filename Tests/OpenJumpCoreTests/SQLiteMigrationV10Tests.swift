import XCTest
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif
@testable import OpenJumpCore

/// v9 → v10 (P2-8): additive optional angle side/origin columns and the
/// user-defined angle template table. Legacy rows stay nil, migration is
/// idempotent, and corrupt stored side values fail closed.
final class SQLiteMigrationV10Tests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-v10-\(UUID().uuidString).sqlite")
    }

    private func exec(_ url: URL, _ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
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

    private func makeAnalysis(sessionKey: String, side: AngleBodySide?, origin: String?) throws -> SavedAngleAnalysis {
        let frame = try SavedAngleFrame(
            id: UUID(), ordinal: 0,
            assignedFrameIndex: 1, reportedFrameIndex: 1,
            assignedPtsUs: 1_000, reportedPtsUs: 1_000,
            encodedWidth: 100, encodedHeight: 100,
            presentationWidth: 100, presentationHeight: 100,
            rotationDegrees: 0, geometryVersion: 1,
            imageKey: UUID().uuidString.lowercased() + ".png",
            imageWidth: 100, imageHeight: 100, imageByteCount: 10,
            imageSha256: String(repeating: "a", count: 64),
            marks: [try SavedAngleMark(
                ordinal: 0, name: "Knee", colorArgb: 1, visible: true,
                pointAX: 0, pointAY: 0, pointBX: 10, pointBY: 0,
                pointCX: 10, pointCY: 10
            )]
        )
        return try SavedAngleAnalysis(
            sessionKey: sessionKey, createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            frames: [frame], side: side, originSessionKey: origin
        )
    }

    func testV9DatabaseMigratesToV10PreservingLegacyRowsAndAddingTemplatesTable() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        let analysis = try makeAnalysis(sessionKey: "legacy-v9", side: .left, origin: "orig-v9")
        _ = try await store.saveAngleAnalysis(SavedAngleAnalysis(
            id: analysis.id, sessionKey: analysis.sessionKey, ownerID: athlete.id,
            createdAt: analysis.createdAt, frames: analysis.frames
        ))
        // Rebuild the database as a v9 snapshot: drop v10 additions and stamp 9.
        try exec(url, """
            DROP TABLE angle_templates;
            ALTER TABLE angle_analyses DROP COLUMN side;
            ALTER TABLE angle_analyses DROP COLUMN origin_session_key;
            PRAGMA user_version=9;
            """)
        XCTAssertEqual(try scalar(url, "PRAGMA user_version"), 9)

        let migrated = try SQLiteStore(databaseURL: url)
        XCTAssertEqual(try scalar(url, "PRAGMA user_version"), 10)
        let loaded = try await migrated.angleAnalysis(id: analysis.id)
        XCTAssertNil(loaded.side)
        XCTAssertNil(loaded.originSessionKey)
        XCTAssertEqual(loaded.sessionKey, "legacy-v9")
        let migratedTemplates = try await migrated.angleTemplates(includeArchived: true)
        XCTAssertEqual(migratedTemplates.count, 0)

        // Idempotent re-run on an already-v10 database.
        var raw: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &raw), SQLITE_OK)
        defer { if let raw { sqlite3_close(raw) } }
        try SQLiteStore.migrateV10(raw!)
        try SQLiteStore.migrateV10(raw!)
        let again = try SQLiteStore(databaseURL: url)
        XCTAssertEqual(try scalar(url, "PRAGMA user_version"), 10)
        let reloaded = try await again.angleAnalysis(id: analysis.id)
        XCTAssertEqual(reloaded.sessionKey, "legacy-v9")
    }

    func testStoredUnknownSideFailsClosed() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let analysis = try makeAnalysis(sessionKey: "bad-side", side: .right, origin: nil)
        _ = try await store.saveAngleAnalysis(analysis)
        try exec(url, "UPDATE angle_analyses SET side='UP' WHERE id='\(analysis.id.uuidString)';")
        do {
            _ = try await store.angleAnalysis(id: analysis.id)
            XCTFail("unknown stored side must fail closed")
        } catch {
            guard case .sqlite = error as? StoreError else {
                XCTFail("unexpected error: \(error)"); return
            }
        }
    }

    func testTemplatesTableRoundTripsThroughReopen() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let template = try AngleCustomTemplate(
            name: "My Knee", baseTemplate: .kneeFlexion,
            landmarkA: "Hip", landmarkB: "Knee", landmarkC: "Ankle",
            setupNote: "Lateral view", defaultPreset: .kneeFlexion,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
        _ = try await store.createAngleTemplate(template)
        let reopened = try SQLiteStore(databaseURL: url)
        let loaded = try await reopened.angleTemplate(id: template.id)
        XCTAssertEqual(loaded, template)
        XCTAssertEqual(loaded.templateKey, "custom:\(template.id.uuidString.lowercased())")
    }
}
