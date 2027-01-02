import XCTest
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif
@testable import OpenJumpCore

/// v8 → v9 adds optional clinical reading configuration to angle analyses
/// without changing frame/mark identity or the analysis format string.
final class SQLiteMigrationV9Tests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-v9-\(UUID().uuidString).sqlite")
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

    private func temporaryAgent(url: URL) async throws -> (athleteID: UUID, analysis: SavedAngleAnalysis) {
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        let frame = try SavedAngleFrame(
            id: UUID(), ordinal: 0,
            assignedFrameIndex: 42, reportedFrameIndex: 42,
            assignedPtsUs: 1_000_000, reportedPtsUs: 1_000_000,
            encodedWidth: 1920, encodedHeight: 1080,
            presentationWidth: 1920, presentationHeight: 1080,
            rotationDegrees: 0, geometryVersion: 1,
            imageKey: UUID().uuidString.lowercased() + ".png",
            imageWidth: 1920, imageHeight: 1080,
            imageByteCount: 12_345,
            imageSha256: String(repeating: "c", count: 64),
            marks: [try SavedAngleMark(
                ordinal: 0, name: "Knee", colorArgb: 7, visible: true,
                pointAX: 100, pointAY: 100, pointBX: 200, pointBY: 100,
                pointCX: 200, pointCY: 200
            )]
        )
        let analysis = try SavedAngleAnalysis(
            sessionKey: "v9-angle",
            ownerID: athlete.id,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            revision: 2,
            frames: [frame],
            readingPreset: .kneeFlexion,
            readingFormula: .supplementary180,
            placementTemplateKey: "knee_flexion"
        )
        _ = try await store.saveAngleAnalysis(analysis)
        return (athlete.id, analysis)
    }

    private func downgradeToV8(_ url: URL) {
        XCTAssertEqual(execCode(url, """
            PRAGMA foreign_keys=OFF;
            ALTER TABLE angle_analyses DROP COLUMN placement_template_key;
            ALTER TABLE angle_analyses DROP COLUMN reading_formula;
            ALTER TABLE angle_analyses DROP COLUMN reading_preset;
            PRAGMA user_version=8;
            """), SQLITE_OK)
    }

    func testV8DatabaseMigratesToV9PreservingRowsAndLegacyConfiguration() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let (athleteID, original) = try await temporaryAgent(url: url)
        downgradeToV8(url)

        let reopened = try SQLiteStore(databaseURL: url)
        XCTAssertEqual(try scalar(url, "PRAGMA user_version"), 10)
        for column in ["reading_preset", "reading_formula", "placement_template_key"] {
            XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM pragma_table_info('angle_analyses') WHERE name='\(column)'"), 1)
        }
        let read = try await reopened.angleAnalysis(id: original.id)
        XCTAssertEqual(read.sessionKey, original.sessionKey)
        XCTAssertEqual(read.frames.map(\.id), original.frames.map(\.id))
        XCTAssertNil(read.readingPreset)
        XCTAssertNil(read.readingFormula)
        XCTAssertNil(read.placementTemplateKey)
        XCTAssertEqual(read.effectivePreset, .direct)
        XCTAssertEqual(read.effectiveFormula, .direct)
        let roster = try await reopened.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [athleteID])
    }

    func testReopeningV8WithColumnsAlreadyPresentIsIdempotent() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let (_, original) = try await temporaryAgent(url: url)
        XCTAssertEqual(execCode(url, "PRAGMA user_version=8;"), SQLITE_OK)
        let reopened = try SQLiteStore(databaseURL: url)
        XCTAssertEqual(try scalar(url, "PRAGMA user_version"), 10)
        let read = try await reopened.angleAnalysis(id: original.id)
        XCTAssertEqual(read.readingPreset, .kneeFlexion)
        XCTAssertEqual(read.readingFormula, .supplementary180)
        XCTAssertEqual(read.placementTemplateKey, "knee_flexion")
    }

    func testStoredUnknownPresetOrFormulaFailsClosed() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let (_, original) = try await temporaryAgent(url: url)
        XCTAssertEqual(execCode(url, "UPDATE angle_analyses SET reading_preset='NOT_A_PRESET';"), SQLITE_OK)
        let store = try SQLiteStore(databaseURL: url)
        do {
            _ = try await store.angleAnalysis(id: original.id)
            XCTFail("unknown stored preset must fail closed")
        } catch {
            guard case .sqlite = error as? StoreError else {
                XCTFail("unexpected error: \(error)")
                return
            }
        }
        XCTAssertEqual(execCode(url, "UPDATE angle_analyses SET reading_preset='direct', reading_formula='NOT_A_FORMULA';"), SQLITE_OK)
        do {
            _ = try await store.angleAnalysis(id: original.id)
            XCTFail("unknown stored formula must fail closed")
        } catch {
            guard case .sqlite = error as? StoreError else {
                XCTFail("unexpected error: \(error)")
                return
            }
        }
    }

    func testFutureVersionsRejected() throws {
        for version in [11, 99, -1] {
            let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
            _ = try SQLiteStore(databaseURL: url)
            XCTAssertEqual(execCode(url, "PRAGMA user_version=\(version);"), SQLITE_OK)
            XCTAssertThrowsError(try SQLiteStore(databaseURL: url)) {
                XCTAssertEqual($0 as? StoreError, .unsupportedSchema(version))
            }
        }
    }
}
