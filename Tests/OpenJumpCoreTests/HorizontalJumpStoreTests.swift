import XCTest
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif
@testable import OpenJumpCore

/// Slice 5A horizontal persistence: calibrated save with spatial marks,
/// optional flight/velocity metrics, session idempotency/owner
/// conflicts, fail-closed reads of corrupt spatial rows.
final class HorizontalJumpStoreTests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-horizontal-\(UUID().uuidString).sqlite")
    }

    private func exec(_ url: URL, _ sql: String) -> Int32 {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else { return -1 }
        defer { sqlite3_close(db) }
        return sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func scalar(_ url: URL, _ sql: String) -> Int64 {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else { return -1 }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return -1 }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return -1 }
        return sqlite3_column_int64(stmt, 0)
    }

    private func calibratedDraft(
        landing: ImagePoint = ImagePoint(x: 496, y: 80),
        landingPtsUs: Int64 = 700_000
    ) throws -> HorizontalJumpDraft {
        try HorizontalJumpDraft()
            .markCalibrationPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 0)
            .markCalibrationPoint(point: ImagePoint(x: 100, y: 0), frameIndex: 0)
            .confirmCalibration(referenceLengthM: 0.5)
            .markNextPoint(point: ImagePoint(x: 10, y: 30), frameIndex: 2, ptsUs: 100_000)
            .markNextPoint(point: landing, frameIndex: 20, ptsUs: landingPtsUs)
    }

    func testSaveAndReadBackCalibrationAndMarks() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let owner = try await store.createAthlete(name: "Ana")

        let saved = try await store.saveHorizontalJump(
            sessionKey: "horizontal-1", ownerID: owner.id, draft: try calibratedDraft(),
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        XCTAssertEqual(saved.protocolKey, .horizontal)
        XCTAssertEqual(saved.metrics.map(\.key), ["DISTANCE_M", "FLIGHT_TIME_MS", "MEAN_HORIZONTAL_VELOCITY_MPS"])
        XCTAssertEqual(saved.metrics.map(\.ordinal), [0, 1, 2])
        XCTAssertEqual(saved.metrics[0].value, 2.43, accuracy: 1e-9)
        XCTAssertEqual(saved.metrics[1].value, 600, accuracy: 1e-9)
        XCTAssertEqual(saved.metrics[2].value, 4.05, accuracy: 1e-9)

        let optionalSpatial = try await store.horizontalSpatialData(measurementID: saved.id)
        let spatial = try XCTUnwrap(optionalSpatial)
        XCTAssertEqual(spatial.measurementID, saved.id)
        XCTAssertEqual(spatial.calibration.frameIndex, 0)
        XCTAssertEqual(spatial.calibration.pointA, ImagePoint(x: 0, y: 0))
        XCTAssertEqual(spatial.calibration.pointB, ImagePoint(x: 100, y: 0))
        XCTAssertEqual(spatial.calibration.referenceLengthM, 0.5, accuracy: 0.0)
        XCTAssertEqual(spatial.calibration.metersPerPixel, 0.005, accuracy: 1e-12)
        XCTAssertEqual(spatial.marks.map(\.type), [.startPoint, .landingHeel])
        XCTAssertEqual(spatial.marks.first?.point, ImagePoint(x: 10, y: 30))
        XCTAssertEqual(spatial.marks.first?.ptsUs, 100_000)
        XCTAssertEqual(spatial.marks.last?.point, ImagePoint(x: 496, y: 80))

        // Idempotent retry returns the stored measurement.
        let retry = try await store.saveHorizontalJump(
            sessionKey: "horizontal-1", ownerID: owner.id, draft: try calibratedDraft(),
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        XCTAssertEqual(retry.id, saved.id)
    }

    func testSessionConflictAndDifferentContentRejected() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let ben = try await store.createAthlete(name: "Ben")
        _ = try await store.saveHorizontalJump(
            sessionKey: "shared-session", ownerID: ana.id, draft: try calibratedDraft()
        )

        do {
            _ = try await store.saveHorizontalJump(
                sessionKey: "shared-session", ownerID: ben.id, draft: try calibratedDraft()
            )
            XCTFail("owner conflict must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .ownerConflict)
        }

        do {
            _ = try await store.saveHorizontalJump(
                sessionKey: "shared-session", ownerID: ana.id,
                draft: try calibratedDraft(landing: ImagePoint(x: 600, y: 80))
            )
            XCTFail("different content under same session must fail closed")
        } catch {
            XCTAssertEqual(error as? StoreError, .invalidMeasurement)
        }
    }

    func testIncompleteDraftAndArchivedOwnerRejected() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        _ = try await store.createAthlete(name: "Ben")

        // No calibration at all.
        do {
            _ = try await store.saveHorizontalJump(
                sessionKey: "incomplete", ownerID: ana.id, draft: HorizontalJumpDraft()
            )
            XCTFail("incomplete draft must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .invalidMeasurement)
        }
        // Calibrated but landing point missing.
        var partial = try HorizontalJumpDraft()
            .markCalibrationPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 0)
            .markCalibrationPoint(point: ImagePoint(x: 100, y: 0), frameIndex: 0)
            .confirmCalibration(referenceLengthM: 0.5)
        partial = try partial.markNextPoint(point: ImagePoint(x: 10, y: 0), frameIndex: 1, ptsUs: 100_000)
        do {
            _ = try await store.saveHorizontalJump(sessionKey: "incomplete-2", ownerID: ana.id, draft: partial)
            XCTFail("missing landing point must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .invalidMeasurement)
        }
        let remainingHistory = try await store.history(ownerID: ana.id)
        XCTAssertTrue(remainingHistory.items.isEmpty)

        try await store.setArchived(ana.id, archived: true)
        do {
            _ = try await store.saveHorizontalJump(
                sessionKey: "archived-owner", ownerID: ana.id, draft: try calibratedDraft()
            )
            XCTFail("archived owner must be rejected")
        } catch {
            XCTAssertEqual(error as? StoreError, .inactiveOwner)
        }
    }

    func testOptionalMetricsFollowPlausibilityBounds() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let owner = try await store.createAthlete(name: "Ana")

        // Flight 3s > plausible window: distance only.
        let longFlight = try await store.saveHorizontalJump(
            sessionKey: "long-flight", ownerID: owner.id,
            draft: try calibratedDraft(landingPtsUs: 3_100_000)
        )
        XCTAssertEqual(longFlight.metrics.map(\.key), ["DISTANCE_M"])

        // Flight 600ms but huge distance: velocity > 12 m/s implausible,
        // flight metric still present.
        let fastFlight = try await store.saveHorizontalJump(
            sessionKey: "fast-flight", ownerID: owner.id,
            draft: try calibratedDraft(landing: ImagePoint(x: 2010, y: 80))
        )
        XCTAssertEqual(fastFlight.metrics.map(\.key), ["DISTANCE_M", "FLIGHT_TIME_MS"])
    }

    func testSpatialDataNilForLegacyAndCorruptRowsFailClosed() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let owner = try await store.createAthlete(name: "Ana")

        let legacy = try await store.save(SavedMeasurement(
            sessionKey: "legacy-sj", ownerID: owner.id, protocolKey: .sj,
            recordedAt: Date(timeIntervalSince1970: 100),
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 30, ordinal: 0)]
        ))
        let legacyData = try await store.horizontalSpatialData(measurementID: legacy.id)
        XCTAssertNil(legacyData)
        let missingData = try await store.horizontalSpatialData(measurementID: UUID())
        XCTAssertNil(missingData)

        let saved = try await store.saveHorizontalJump(
            sessionKey: "corruptible", ownerID: owner.id, draft: try calibratedDraft()
        )
        XCTAssertEqual(exec(url, "DELETE FROM assessment_spatial_marks WHERE assessment_id='\(saved.id.uuidString)' AND mark_type='LANDING_POINT';"), SQLITE_OK)
        do {
            _ = try await store.horizontalSpatialData(measurementID: saved.id)
            XCTFail("incomplete spatial rows must fail closed")
        } catch {
            XCTAssertTrue(error is StoreError)
        }
    }

    func testManualHorizontalStoresMetricOnlyAndIsIdempotent() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let owner = try await store.createAthlete(name: "Ana")
        let recordedAt = Date(timeIntervalSince1970: 1_700_000_000)

        let saved = try await store.saveManualHorizontalJump(
            sessionKey: "manual-1", ownerID: owner.id, distanceMeters: 2.35,
            recordedAt: recordedAt, notes: "  tape measure  "
        )
        XCTAssertEqual(saved.protocolKey, .horizontal)
        XCTAssertEqual(saved.metrics.map(\.key), ["DISTANCE_M"])
        XCTAssertEqual(saved.metrics.map(\.unit), ["METER"])
        XCTAssertEqual(saved.metrics.first?.value, 2.35)
        XCTAssertEqual(saved.metrics.first?.ordinal, 0)
        XCTAssertEqual(saved.notes, "tape measure")
        XCTAssertEqual(saved.recordedAt, recordedAt)
        let manualSpatial = try await store.horizontalSpatialData(measurementID: saved.id)
        XCTAssertNil(manualSpatial)
        let manualTemporal = try await store.temporalAnalysis(measurementID: saved.id)
        XCTAssertNil(manualTemporal)
        XCTAssertEqual(scalar(url, "SELECT COUNT(*) FROM assessment_calibrations"), 0)
        XCTAssertEqual(scalar(url, "SELECT COUNT(*) FROM assessment_spatial_marks"), 0)

        let history = try await store.history(ownerID: owner.id, limit: 10)
        XCTAssertEqual(history.items.map(\.id), [saved.id])

        let retry = try await store.saveManualHorizontalJump(
            sessionKey: "manual-1", ownerID: owner.id, distanceMeters: 2.35,
            recordedAt: recordedAt, notes: "tape measure"
        )
        XCTAssertEqual(retry.id, saved.id)
        XCTAssertEqual(scalar(url, "SELECT COUNT(*) FROM assessments"), 1)
    }

    func testManualHorizontalBoundariesConflictsAndGuards() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let ben = try await store.createAthlete(name: "Ben")

        let shortest = try await store.saveManualHorizontalJump(
            sessionKey: "manual-min", ownerID: ana.id, distanceMeters: 0.10
        )
        let longest = try await store.saveManualHorizontalJump(
            sessionKey: "manual-max", ownerID: ana.id, distanceMeters: 6.00
        )
        XCTAssertEqual(shortest.metrics.first?.value, 0.10)
        XCTAssertEqual(longest.metrics.first?.value, 6.00)

        for invalid in [0.099, 6.001, 0, -1, .nan, .infinity] {
            do {
                _ = try await store.saveManualHorizontalJump(
                    sessionKey: "manual-invalid-\(invalid)", ownerID: ana.id, distanceMeters: invalid
                )
                XCTFail("manual distance \(invalid) must be rejected")
            } catch {
                XCTAssertEqual(error as? StoreError, .invalidMeasurement)
            }
        }

        // Owner conflict.
        do {
            _ = try await store.saveManualHorizontalJump(
                sessionKey: "manual-min", ownerID: ben.id, distanceMeters: 0.10
            )
            XCTFail("owner conflict must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .ownerConflict)
        }
        // Same key, different distance.
        do {
            _ = try await store.saveManualHorizontalJump(
                sessionKey: "manual-min", ownerID: ana.id, distanceMeters: 2.0
            )
            XCTFail("different manual distance under same key must fail closed")
        } catch {
            XCTAssertEqual(error as? StoreError, .invalidMeasurement)
        }

        // A calibrated session key cannot be reused as a manual entry, even
        // when the calibrated distance matches.
        let calibrated = try await store.saveHorizontalJump(
            sessionKey: "calibrated-243", ownerID: ana.id, draft: try calibratedDraft()
        )
        do {
            _ = try await store.saveManualHorizontalJump(
                sessionKey: "calibrated-243", ownerID: ana.id, distanceMeters: 2.43
            )
            XCTFail("calibrated row cannot be overwritten as manual")
        } catch {
            XCTAssertEqual(error as? StoreError, .invalidMeasurement)
        }
        let calibratedSpatial = try await store.horizontalSpatialData(measurementID: calibrated.id)
        XCTAssertNotNil(calibratedSpatial)

        // Reverse guard: an existing manual row cannot be returned as a
        // calibrated save under the same key.
        _ = try await store.saveManualHorizontalJump(
            sessionKey: "manual-collision", ownerID: ana.id, distanceMeters: 2.0
        )
        let twoMeterDraft = try HorizontalJumpDraft()
            .markCalibrationPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 0)
            .markCalibrationPoint(point: ImagePoint(x: 100, y: 0), frameIndex: 0)
            .confirmCalibration(referenceLengthM: 0.5)
            .markNextPoint(point: ImagePoint(x: 10, y: 30), frameIndex: 2, ptsUs: 100_000)
            .markNextPoint(point: ImagePoint(x: 410, y: 30), frameIndex: 3, ptsUs: 3_100_000)
        do {
            _ = try await store.saveHorizontalJump(
                sessionKey: "manual-collision", ownerID: ana.id, draft: twoMeterDraft
            )
            XCTFail("existing manual row cannot satisfy a calibrated save")
        } catch {
            XCTAssertEqual(error as? StoreError, .invalidMeasurement)
        }

        try await store.setArchived(ana.id, archived: true)
        do {
            _ = try await store.saveManualHorizontalJump(
                sessionKey: "manual-archived", ownerID: ana.id, distanceMeters: 2.0
            )
            XCTFail("archived owner must be rejected")
        } catch {
            XCTAssertEqual(error as? StoreError, .inactiveOwner)
        }
    }

    func testReopenRepairsOrphanCalibrationAndOrphanMarks() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let owner = try await store.createAthlete(name: "Ana")

        // Simulate the state left by the earlier Android importer: calibration
        // present but marks missing.
        let orphanCalibration = try await store.saveHorizontalJump(
            sessionKey: "orphan-cal", ownerID: owner.id, draft: try calibratedDraft()
        )
        XCTAssertEqual(
            exec(url, "DELETE FROM assessment_spatial_marks WHERE assessment_id='\(orphanCalibration.id.uuidString)';"),
            SQLITE_OK
        )
        // Orphan marks without calibration.
        let manual = try await store.saveManualHorizontalJump(
            sessionKey: "orphan-marks", ownerID: owner.id, distanceMeters: 1.5
        )
        XCTAssertEqual(
            exec(url, "INSERT INTO assessment_spatial_marks(assessment_id,mark_type,frame_index,pts_us,point_x,point_y) VALUES('\(manual.id.uuidString)','TAKEOFF_POINT',0,0,1,1);"),
            SQLITE_OK
        )
        // A healthy calibrated row must survive untouched.
        let healthy = try await store.saveHorizontalJump(
            sessionKey: "healthy", ownerID: owner.id, draft: try calibratedDraft()
        )

        // Reopen: idempotent repair runs before any read/export.
        let reopened = try SQLiteStore(databaseURL: url)
        let repaired = try await reopened.measurementByID(orphanCalibration.id)
        XCTAssertEqual(repaired.metrics.map(\.key), ["DISTANCE_M", "FLIGHT_TIME_MS", "MEAN_HORIZONTAL_VELOCITY_MPS"])
        let repairedSpatial = try await reopened.horizontalSpatialData(measurementID: orphanCalibration.id)
        XCTAssertNil(repairedSpatial)
        let manualSpatial = try await reopened.horizontalSpatialData(measurementID: manual.id)
        XCTAssertNil(manualSpatial)
        let healthySpatial = try await reopened.horizontalSpatialData(measurementID: healthy.id)
        XCTAssertEqual(healthySpatial?.marks.map(\.type), [.startPoint, .landingHeel])
        XCTAssertEqual(scalar(url, "SELECT COUNT(*) FROM assessment_calibrations"), 1)
        XCTAssertEqual(scalar(url, "SELECT COUNT(*) FROM assessment_spatial_marks"), 2)
        // Export no longer aborts because of an orphan calibration.
        _ = try await reopened.exportData(format: .jsonBackup)
        // Second open is idempotent.
        _ = try SQLiteStore(databaseURL: url)
        XCTAssertEqual(scalar(url, "SELECT COUNT(*) FROM assessment_calibrations"), 1)
    }

    func testExportRejectsCorruptedRecomputableMetric() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let owner = try await store.createAthlete(name: "Ana")
        let saved = try await store.saveHorizontalJump(
            sessionKey: "corrupt-flight", ownerID: owner.id, draft: try calibratedDraft()
        )
        XCTAssertEqual(
            exec(url, "UPDATE attempt_metrics SET value=999 WHERE assessment_id='\(saved.id.uuidString)' AND metric_key='FLIGHT_TIME_MS';"),
            SQLITE_OK
        )
        do {
            _ = try await store.exportData(format: .jsonBackup)
            XCTFail("corrupted flight metric must fail closed")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }
    }
}
