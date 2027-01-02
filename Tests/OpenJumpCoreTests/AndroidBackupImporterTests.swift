import XCTest
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif
@testable import OpenJumpCore

/// Slice 4C Android importer gate: synthetic Room-17 manual backup with
/// athletes/groups/assessments (CMJ temporal + HORIZONTAL spatial),
/// mobility, and encoder/FVP/testing/legacy-angle domains counted as
/// skipped; deterministic re-import and fail-closed version gates.
final class AndroidBackupImporterTests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-android-\(UUID().uuidString).sqlite")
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

    /// Room-17 shaped fixture. CMJ flight metrics are computed with the
    /// shared JumpMath oracle so the temporal import path (exact
    /// recomputation) is exercised with bit-exact doubles.
    private func fixtureData(roomVersion: Int = 17) throws -> Data {
        let flight = try JumpMath.computeFlight(takeoffUs: 700_000, landingUs: 1_300_000)
        let tables: [String: Any] = [
            "athletes": [[
                "id": 7, "displayName": "Ana", "birthDate": NSNull(), "sex": NSNull(),
                "notes": "android note", "createdAt": 1_700_000_000_000,
                "updatedAt": 1_700_000_000_000, "archivedAt": NSNull(),
                "avatarKey": "avatar_frog_jump", "weightKg": 70.0, "heightCm": 175.0,
            ]],
            "athleteGroups": [[
                "id": 3, "name": "Sprint", "notes": NSNull(),
                "createdAt": 1_700_000_000_000, "updatedAt": 1_700_000_000_000, "archivedAt": NSNull(),
            ]],
            "athleteGroupCrossRef": [["groupId": 3, "athleteId": 7]],
            "testingSessions": [["id": 4]],
            "testingParticipants": [Any](),
            "assessments": [
                ["id": 100, "sessionKey": "android-cmj", "athleteId": 7, "testingSessionId": NSNull(),
                 "protocolId": "CMJ", "dateTime": 1_700_000_001_000,
                 "primaryMetricKey": "HEIGHT_CM", "primaryMetricValue": flight.heightCm,
                 "primaryMetricUnit": "CENTIMETER", "notes": NSNull()],
                ["id": 101, "sessionKey": "android-horizontal", "athleteId": 7, "testingSessionId": NSNull(),
                 "protocolId": "HORIZONTAL", "dateTime": 1_700_000_002_000,
                 "primaryMetricKey": "DISTANCE_M", "primaryMetricValue": 2.43,
                 "primaryMetricUnit": "METER", "notes": NSNull()],
                ["id": 102, "sessionKey": "android-repeated", "athleteId": 7, "testingSessionId": NSNull(),
                 "protocolId": "REPEATED_10_5", "dateTime": 1_700_000_003_000,
                 "primaryMetricKey": "HEIGHT_CM", "primaryMetricValue": 30.0,
                 "primaryMetricUnit": "CENTIMETER", "notes": NSNull()],
            ],
            "attempts": [
                ["id": 1000, "assessmentId": 100, "ordinal": 0, "side": NSNull(),
                 "source": "FILES", "detectedFps": 60, "dropHeightCm": NSNull(), "distanceCm": NSNull()],
                ["id": 1001, "assessmentId": 101, "ordinal": 0, "side": NSNull(),
                 "source": "FILES", "detectedFps": 60, "dropHeightCm": NSNull(), "distanceCm": 243.0],
                ["id": 1002, "assessmentId": 102, "ordinal": 0, "side": NSNull(),
                 "source": "FILES", "detectedFps": 60, "dropHeightCm": NSNull(), "distanceCm": NSNull()],
            ],
            "attemptEvents": [
                ["attemptId": 1000, "type": "TAKEOFF", "ordinal": 0, "ptsUs": 700_000,
                 "frameIndex": 10, "previousPtsUs": 650_000, "nextPtsUs": 750_000],
                ["attemptId": 1000, "type": "LANDING", "ordinal": 1, "ptsUs": 1_300_000,
                 "frameIndex": 20, "previousPtsUs": 1_250_000, "nextPtsUs": 1_350_000],
            ],
            "attemptMetrics": [
                ["attemptId": 1000, "key": "HEIGHT_CM", "ordinal": 0, "value": flight.heightCm, "unit": "CENTIMETER"],
                ["attemptId": 1000, "key": "FLIGHT_TIME_MS", "ordinal": 1, "value": flight.flightTimeMs, "unit": "MILLISECOND"],
                ["attemptId": 1000, "key": "TAKEOFF_VELOCITY_MPS", "ordinal": 2, "value": flight.takeoffVelocityMS, "unit": "METER_PER_SECOND"],
                ["attemptId": 1001, "key": "DISTANCE_M", "ordinal": 0, "value": 2.43, "unit": "METER"],
            ],
            "attemptCalibrations": [[
                "attemptId": 1001, "frameIndex": 0,
                "pointAX": 0.0, "pointAY": 0.0, "pointBX": 100.0, "pointBY": 0.0,
                "referenceLengthM": 0.5, "metersPerPixel": 0.005,
            ]],
            "attemptSpatialMarks": [
                // Real Android backups use START_POINT / LANDING_HEEL.
                ["attemptId": 1001, "type": "START_POINT", "frameIndex": 1, "ptsUs": 100_000, "pointX": 10.0, "pointY": 20.0],
                ["attemptId": 1001, "type": "LANDING_HEEL", "frameIndex": 30, "ptsUs": 700_000, "pointX": 496.0, "pointY": 20.0],
            ],
            "encoderSessions": [[
                "id": 9, "sessionKey": "android-encoder-9", "athleteId": 7, "testingSessionId": NSNull(),
                "exercise": "SQUAT", "loadKg": 60.0, "dateTime": 1_700_000_100_000, "source": "FILES",
                "observedFps": 240.0, "nominalFps": 240.0, "captureFps": NSNull(), "timingMode": "REAL_TIME",
                "slowMotionFactor": 1.0, "calibrationFrameIndex": 0, "calibrationAX": 10.0, "calibrationAY": 100.0,
                "calibrationBX": 110.0, "calibrationBY": 100.0, "referenceLengthM": 0.45, "metersPerPixel": 0.0045,
                "analysisVersion": 1, "minimumVelocityMps": 0.04, "noiseMultiplier": 4.0, "exitRatio": 0.5,
                "minimumDirectionHoldUs": 50_000, "stationaryDurationUs": 300_000, "pauseDurationUs": 150_000,
                "minimumPhaseDurationUs": 150_000, "minimumPhaseDisplacementM": 0.02, "romOutlierFraction": 0.2,
                "minimumMedianConfidence": 0.5, "maximumUncertainFraction": 0.15, "smoothingWindowSamples": 11,
                "velocityEnterMps": 0.08, "velocityExitMps": 0.04, "totalRepetitions": 0, "validRepetitions": 0,
                "bestMcv": NSNull(), "setVelocityLoss": NSNull(), "notes": NSNull(),
            ]],
            "encoderSamples": [Any](),
            "encoderRepetitions": [Any](),
            "encoderRepMetrics": [Any](),
            "fvpAssessments": [[
                "id": 5, "sessionKey": "android-fvp-5", "athleteId": 7, "testingSessionId": NSNull(),
                "protocolId": "SJ", "dateTime": 1_700_000_000_000, "bodyMassKg": 70.0,
                "bodyMassSource": "PROFILE", "pushOffMode": "COMMON", "pushOffM": 0.4,
                "pushOffSource": "MEASURED", "pushOffLandmark": NSNull(), "pushOffLandmarkHeightCm": NSNull(),
                "pushOffProtocol": NSNull(), "pushOffMeasuredAt": NSNull(), "pushOffCrouchCm": NSNull(),
                "pushOffExtendedCm": NSNull(), "sourceFps": NSNull(), "algorithmVersion": "fvp-poc-1.0",
                "methodVersion": "fvp-app-1.0", "notes": NSNull(), "f0N": 2500.0, "slopeFv": -800.0,
                "sfvNsPerM": 800.0, "v0Mps": 3.0, "pmaxW": 1800.0, "r2": 0.99, "conditionCount": 2,
                "vMinMps": 1.0, "vMaxMps": 2.0, "fMinN": 900.0, "fMaxN": 1700.0,
                "f0RelNPerKg": 35.0, "pmaxRelWPerKg": 25.0, "warningsCsv": "",
                "acquiredAt": NSNull(), "acquisitionContextKind": "UNKNOWN",
                "acquisitionContextKey": NSNull(), "bodyMassMeasurement": "UNKNOWN", "bodyMassMeasuredAt": NSNull(),
            ]],
            "fvpConditions": [
                ["id": 51, "assessmentId": 5, "ordinal": 0, "conditionKey": "load-0kg", "addedLoadKg": 0.0,
                 "totalMassKg": 70.0, "pushOffM": 0.4, "selectedHeightM": 0.45, "selectedAttemptOrdinal": 0,
                 "addedLoadSource": "NOMINAL", "addedLoadMeasuredAt": NSNull()],
                ["id": 52, "assessmentId": 5, "ordinal": 1, "conditionKey": "load-20kg", "addedLoadKg": 20.0,
                 "totalMassKg": 90.0, "pushOffM": 0.4, "selectedHeightM": 0.35, "selectedAttemptOrdinal": 0,
                 "addedLoadSource": "WEIGHED", "addedLoadMeasuredAt": NSNull()],
            ],
            "fvpAttempts": [
                ["id": 511, "conditionId": 51, "ordinal": 0, "heightM": 0.45, "method": "FLIGHT_TIME_VIDEO",
                 "flightTimeS": 0.61, "sourceFps": 240.0, "sourceAssessmentId": NSNull(), "sourceAttemptOrdinal": NSNull(),
                 "sourceProtocolId": NSNull(), "valid": true, "exclusionReason": NSNull(), "notes": NSNull()],
                ["id": 521, "conditionId": 52, "ordinal": 0, "heightM": 0.35, "method": "MANUAL",
                 "flightTimeS": NSNull(), "sourceFps": NSNull(), "sourceAssessmentId": NSNull(), "sourceAttemptOrdinal": NSNull(),
                 "sourceProtocolId": NSNull(), "valid": true, "exclusionReason": NSNull(), "notes": NSNull()],
            ],
            "angleAnalyses": [["id": 8]],
            "angleMarks": [Any](),
            "mobilityEvaluations": [[
                "id": "00000000-0000-4000-8000-0000000000aa",
                "owner": ["athleteId": 7, "athleteCreatedAt": 1_700_000_000_000],
                "createdAt": 1_700_000_002_000,
                "readings": [["test": "ANKLE_LUNGE", "left": 12.5, "right": 11.0]],
                "notes": "", "protocolVersion": 1,
            ]],
        ]
        let document: [String: Any] = [
            "contract": "openjump-manual-backup",
            "formatVersion": 1,
            "sourceRoomSchemaVersion": roomVersion,
            "createdAtEpochMillis": 1_700_000_010_000,
            "mediaIncluded": false,
            "preferencesIncluded": false,
            "tables": tables,
        ]
        return try JSONSerialization.data(withJSONObject: document)
    }

    func testDetectorClassifiesFixtures() throws {
        XCTAssertEqual(BackupDetector.detect(data: try fixtureData()), .androidV1)
        XCTAssertEqual(
            BackupDetector.detect(data: Data(#"{"contract":"openjump-apple-backup","formatVersion":1}"#.utf8)),
            .appleV1
        )
        XCTAssertEqual(
            BackupDetector.detect(data: Data(#"{"contract":"openjump-apple-backup","formatVersion":2}"#.utf8)),
            .appleV2
        )
        XCTAssertNil(BackupDetector.detect(data: Data("nope".utf8)))
        XCTAssertNil(BackupDetector.detect(data: Data(#"{"contract":"openjump-apple-backup","formatVersion":9}"#.utf8)))
    }

    func testFullImportCountsAndDeterministicIDs() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let data = try fixtureData()

        let report = try await store.importAndroidBackup(from: data)
        XCTAssertEqual(report.sourceKind, .androidV1)
        XCTAssertEqual(report.athletesImported, 1)
        XCTAssertEqual(report.groupsImported, 1)
        XCTAssertEqual(report.membershipsImported, 1)
        XCTAssertEqual(report.measurementsImported, 2)
        XCTAssertEqual(report.mobilityEvaluationsImported, 1)
        XCTAssertEqual(report.angleAnalysesImported, 0)
        XCTAssertEqual(report.encoderSessionsImported, 1)
        XCTAssertEqual(report.skippedEncoderSessions, 0)
        XCTAssertEqual(report.fvpAssessmentsImported, 1)
        XCTAssertEqual(report.skippedFvpAssessments, 0)
        XCTAssertEqual(report.skippedTestingSessions, 1)
        XCTAssertEqual(report.skippedLegacyAngleAnalyses, 1)
        XCTAssertEqual(report.skippedUnsupportedAssessments, 1)
        XCTAssertTrue(report.warnings.isEmpty, "\(report.warnings)")

        let expectedAthleteID = AndroidBackupImporter.deterministicUUID(entity: "athlete", id: 7)
        let roster = try await store.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [expectedAthleteID])
        XCTAssertEqual(roster.first?.name, "Ana")
        XCTAssertEqual(roster.first?.weightKg, 70.0)
        XCTAssertEqual(roster.first?.notes, "android note")

        let groups = try await store.groupsWithActiveMemberCount()
        XCTAssertEqual(groups.first?.group.id, AndroidBackupImporter.deterministicUUID(entity: "group", id: 3))
        XCTAssertEqual(groups.first?.activeMemberCount, 1)

        // CMJ attempt rebuilt its temporal graph (exact metric recomputation).
        let history = try await store.history(ownerID: expectedAthleteID, limit: 10)
        XCTAssertEqual(history.items.count, 2)
        let cmj = try XCTUnwrap(history.items.first { $0.sessionKey == "android-cmj" })
        XCTAssertEqual(cmj.id, AndroidBackupImporter.deterministicUUID(entity: "assessment", id: 1000))
        let graph = try await store.temporalAnalysis(measurementID: cmj.id)
        XCTAssertEqual(graph?.events.map(\.kind), [.takeoff, .landing])
        let horizontal = try XCTUnwrap(history.items.first { $0.sessionKey == "android-horizontal" })
        let horizontalSpatial = try await store.horizontalSpatialData(measurementID: horizontal.id)
        let spatial = try XCTUnwrap(horizontalSpatial)
        XCTAssertEqual(spatial.marks.map(\.type), [.startPoint, .landingHeel])
        XCTAssertEqual(spatial.marks.first?.point, ImagePoint(x: 10, y: 20))
        XCTAssertEqual(spatial.marks.last?.point, ImagePoint(x: 496, y: 20))

        // Horizontal spatial rows landed in the v5 tables.
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM assessment_calibrations"), 1)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM assessment_spatial_marks"), 2)

        let mobility = try await store.mobilityEvaluations(ownerID: expectedAthleteID)
        XCTAssertEqual(mobility.first?.readings.first?.left, 12.5)

        // Merge re-import is fully idempotent (deterministic UUIDs + session keys).
        let second = try await store.importAndroidBackup(from: data)
        XCTAssertEqual(second.athletesImported, 0)
        XCTAssertEqual(second.groupsImported, 0)
        XCTAssertEqual(second.measurementsImported, 0)
        XCTAssertEqual(second.mobilityEvaluationsImported, 0)
        let rosterAfter = try await store.athletes(includeArchived: true)
        XCTAssertEqual(rosterAfter.count, 1)
    }

    func testReplaceAllModeWipesExistingRows() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        _ = try await store.createAthlete(name: "Stale")
        let report = try await store.importAndroidBackup(from: try fixtureData(), mode: .replaceAll)
        XCTAssertEqual(report.athletesImported, 1)
        let roster = try await store.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.name), ["Ana"])
    }

    func testUnsupportedRoomVersionsAndTruncatedJSONFailClosed() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        for room in [8, 99] {
            do {
                _ = try await store.importAndroidBackup(from: try fixtureData(roomVersion: room))
                XCTFail("room \(room) must throw")
            } catch {
                XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
            }
        }
        do {
            _ = try await store.importAndroidBackup(from: Data("{\"contract\":".utf8))
            XCTFail("truncated JSON must throw")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }
        let roster = try await store.athletes(includeArchived: true)
        XCTAssertTrue(roster.isEmpty)
    }

    func testMobilityOwnerMismatchSkippedWithWarning() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: try fixtureData()) as? [String: Any]
        )
        var tables = try XCTUnwrap(object["tables"] as? [String: Any])
        var mobility = try XCTUnwrap(tables["mobilityEvaluations"] as? [[String: Any]])
        var owner = try XCTUnwrap(mobility[0]["owner"] as? [String: Any])
        owner["athleteCreatedAt"] = 123
        mobility[0]["owner"] = owner
        tables["mobilityEvaluations"] = mobility
        object["tables"] = tables
        let data = try JSONSerialization.data(withJSONObject: object)

        let report = try await store.importAndroidBackup(from: data)
        XCTAssertEqual(report.mobilityEvaluationsImported, 0)
        XCTAssertFalse(report.warnings.isEmpty)
        XCTAssertEqual(report.athletesImported, 1)
    }

    func testDuplicateAndroidAthleteOrCalibrationIDFailsClosedWithoutTrap() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)

        // Duplicate athlete ID
        var object1 = try XCTUnwrap(JSONSerialization.jsonObject(with: try fixtureData()) as? [String: Any])
        var tables1 = try XCTUnwrap(object1["tables"] as? [String: Any])
        var athletes = try XCTUnwrap(tables1["athletes"] as? [[String: Any]])
        athletes.append(athletes[0])
        tables1["athletes"] = athletes
        object1["tables"] = tables1
        do {
            _ = try await store.importAndroidBackup(from: try JSONSerialization.data(withJSONObject: object1))
            XCTFail("duplicate athlete.id must throw invalidSnapshot")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }

        // Duplicate attemptCalibration attemptId
        var object2 = try XCTUnwrap(JSONSerialization.jsonObject(with: try fixtureData()) as? [String: Any])
        var tables2 = try XCTUnwrap(object2["tables"] as? [String: Any])
        var calibrations = try XCTUnwrap(tables2["attemptCalibrations"] as? [[String: Any]])
        calibrations.append(calibrations[0])
        tables2["attemptCalibrations"] = calibrations
        object2["tables"] = tables2
        do {
            _ = try await store.importAndroidBackup(from: try JSONSerialization.data(withJSONObject: object2))
            XCTFail("duplicate attemptCalibration.attemptId must throw invalidSnapshot")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }
    }

    func testMalformedEncoderPhaseBoundsInAndroidBackupSkippedWithoutTrap() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: try fixtureData()) as? [String: Any])
        var tables = try XCTUnwrap(object["tables"] as? [String: Any])
        tables["encoderRepetitions"] = [[
            "id": 91, "sessionId": 9, "ordinal": 0, "startSample": 0, "endSample": 10,
            "eccentricStartSample": -1, "eccentricEndSample": 4,
            "concentricStartSample": 5, "concentricEndSample": 10,
            "quality": "VALID", "reasons": "",
        ]]
        object["tables"] = tables

        let report = try await store.importAndroidBackup(from: try JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(report.encoderSessionsImported, 0)
        XCTAssertEqual(report.skippedEncoderSessions, 1)
        XCTAssertEqual(report.athletesImported, 1)
    }

    func testDirectManualHorizontalAttemptImportsAndExportsWithoutSpatialData() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: try fixtureData()) as? [String: Any])
        var tables = try XCTUnwrap(object["tables"] as? [String: Any])
        var metrics = try XCTUnwrap(tables["attemptMetrics"] as? [[String: Any]])
        metrics.append([
            "attemptId": 1002, "key": "DISTANCE_M", "ordinal": 0,
            "value": 1.85, "unit": "METER",
        ])
        tables["attemptMetrics"] = metrics
        var assessments = try XCTUnwrap(tables["assessments"] as? [[String: Any]])
        assessments[2]["sessionKey"] = "android-manual"
        assessments[2]["protocolId"] = "HORIZONTAL"
        assessments[2]["primaryMetricKey"] = "DISTANCE_M"
        assessments[2]["primaryMetricValue"] = 1.85
        assessments[2]["primaryMetricUnit"] = "METER"
        tables["assessments"] = assessments
        var attempts = try XCTUnwrap(tables["attempts"] as? [[String: Any]])
        attempts[2]["distanceCm"] = 185.0
        tables["attempts"] = attempts
        object["tables"] = tables
        let data = try JSONSerialization.data(withJSONObject: object)

        let report = try await store.importAndroidBackup(from: data)
        XCTAssertEqual(report.measurementsImported, 3)
        XCTAssertEqual(report.skippedUnsupportedAssessments, 0)
        let athleteID = AndroidBackupImporter.deterministicUUID(entity: "athlete", id: 7)
        let history = try await store.history(ownerID: athleteID, limit: 10)
        let manual = try XCTUnwrap(history.items.first { $0.sessionKey == "android-manual" })
        XCTAssertEqual(manual.protocolKey, .horizontal)
        XCTAssertEqual(manual.metrics.map(\.key), ["DISTANCE_M"])
        XCTAssertEqual(manual.metrics.first?.value, 1.85)
        let manualSpatial = try await store.horizontalSpatialData(measurementID: manual.id)
        XCTAssertNil(manualSpatial)

        // Manual rows have no horizontal DTO and re-export as metric-only.
        let export = try await store.exportData(format: .jsonBackup)
        let exportObject = try XCTUnwrap(JSONSerialization.jsonObject(with: export.data) as? [String: Any])
        let rows = try XCTUnwrap(exportObject["measurements"] as? [[String: Any]])
        let exportedManual = try XCTUnwrap(rows.first { $0["sessionKey"] as? String == "android-manual" })
        XCTAssertNil(exportedManual["horizontal"])

        let destination = temporaryURL(); defer { try? FileManager.default.removeItem(at: destination) }
        let restored = try SQLiteStore(databaseURL: destination)
        let restoreReport = try await restored.restoreAppleBackup(from: export.data)
        XCTAssertEqual(restoreReport.measurementsImported, 3)
        let restoredHistory = try await restored.history(ownerID: athleteID, limit: 10)
        let restoredManual = try XCTUnwrap(restoredHistory.items.first { $0.sessionKey == "android-manual" })
        XCTAssertEqual(restoredManual.metrics, manual.metrics)
        let restoredSpatial = try await restored.horizontalSpatialData(measurementID: restoredManual.id)
        XCTAssertNil(restoredSpatial)
    }

    func testCalibrationWithoutValidMarksIsSkippedAndLegacyIOSMarkNamesStillAccepted() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: try fixtureData()) as? [String: Any])
        var tables = try XCTUnwrap(object["tables"] as? [String: Any])
        tables["attemptSpatialMarks"] = [Any]()
        object["tables"] = tables
        let report = try await store.importAndroidBackup(from: try JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(report.measurementsImported, 2)
        XCTAssertTrue(report.warnings.contains { $0.contains("Skipped incomplete horizontal spatial data") })
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM assessment_calibrations"), 0)
        XCTAssertEqual(try scalar(url, "SELECT COUNT(*) FROM assessment_spatial_marks"), 0)
        // Export must still succeed: no orphan calibration poisons the snapshot.
        _ = try await store.exportData(format: .jsonBackup)

        // Earlier iOS fixtures stored TAKEOFF_POINT / LANDING_POINT; keep them readable.
        let legacyURL = temporaryURL(); defer { try? FileManager.default.removeItem(at: legacyURL) }
        let legacyStore = try SQLiteStore(databaseURL: legacyURL)
        var legacyObject = try XCTUnwrap(JSONSerialization.jsonObject(with: try fixtureData()) as? [String: Any])
        var legacyTables = try XCTUnwrap(legacyObject["tables"] as? [String: Any])
        var legacyMarks = try XCTUnwrap(legacyTables["attemptSpatialMarks"] as? [[String: Any]])
        legacyMarks[0]["type"] = "TAKEOFF_POINT"
        legacyMarks[1]["type"] = "LANDING_POINT"
        legacyTables["attemptSpatialMarks"] = legacyMarks
        legacyObject["tables"] = legacyTables
        _ = try await legacyStore.importAndroidBackup(from: try JSONSerialization.data(withJSONObject: legacyObject))
        let legacyAthleteID = AndroidBackupImporter.deterministicUUID(entity: "athlete", id: 7)
        let legacyHistory = try await legacyStore.history(ownerID: legacyAthleteID, limit: 10)
        let legacyHorizontal = try XCTUnwrap(legacyHistory.items.first { $0.sessionKey == "android-horizontal" })
        let legacySpatial = try await legacyStore.horizontalSpatialData(measurementID: legacyHorizontal.id)
        XCTAssertEqual(legacySpatial?.marks.map(\.type), [.startPoint, .landingHeel])
    }

    func testAndroidCalibratedAttemptWithEstimateMetricStillExports() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: try fixtureData()) as? [String: Any])
        var tables = try XCTUnwrap(object["tables"] as? [String: Any])
        var metrics = try XCTUnwrap(tables["attemptMetrics"] as? [[String: Any]])
        metrics.append([
            "attemptId": 1001, "key": "RELATIVE_HORIZONTAL_DISTANCE_PERCENT",
            "ordinal": 1, "value": 63.0, "unit": "PERCENT",
        ])
        tables["attemptMetrics"] = metrics
        object["tables"] = tables
        _ = try await store.importAndroidBackup(from: try JSONSerialization.data(withJSONObject: object))
        let athleteID = AndroidBackupImporter.deterministicUUID(entity: "athlete", id: 7)
        let history = try await store.history(ownerID: athleteID, limit: 10)
        let horizontal = try XCTUnwrap(history.items.first { $0.sessionKey == "android-horizontal" })
        XCTAssertEqual(horizontal.metrics.map(\.key), ["DISTANCE_M", "RELATIVE_HORIZONTAL_DISTANCE_PERCENT"])
        let export = try await store.exportData(format: .jsonBackup)
        let exportObject = try XCTUnwrap(JSONSerialization.jsonObject(with: export.data) as? [String: Any])
        let rows = try XCTUnwrap(exportObject["measurements"] as? [[String: Any]])
        let exported = try XCTUnwrap(rows.first { $0["sessionKey"] as? String == "android-horizontal" })
        XCTAssertNotNil(exported["horizontal"])
    }

    private func scalar(_ url: URL, _ sql: String) throws -> Int64 {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else { return -1 }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return -1 }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return -1 }
        return sqlite3_column_int64(stmt, 0)
    }
}
