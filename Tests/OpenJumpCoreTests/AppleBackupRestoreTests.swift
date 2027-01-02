import XCTest
@testable import OpenJumpCore

/// Slice 4C restore gate: v2 round-trip into a fresh store, v1 backward
/// compatibility, and fail-closed tamper rejection with the previous
/// database left fully intact (atomic rollback).
final class AppleBackupRestoreTests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-restore-\(UUID().uuidString).sqlite")
    }

    private func temporalDraft(ownerID: UUID, sessionKey: String = "restore-cmj") -> TemporalJumpDraft {
        TemporalJumpDraft(
            sessionKey: sessionKey, ownerID: ownerID, protocolKey: .cmj, side: nil,
            dropHeightCm: nil, recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            notes: "temporal", source: .files, sourceFrameCount: 12, sourceOriginUs: 1_000_000,
            temporalState: .realtimeDeclared, events: [
                JumpEventMark(kind: .movementStart, frameIndex: 1, ptsUs: 1_010_000, previousPtsUs: 1_000_000, nextPtsUs: 1_020_000),
                JumpEventMark(kind: .takeoff, frameIndex: 4, ptsUs: 1_070_000, previousPtsUs: 1_060_000, nextPtsUs: 1_080_000),
                JumpEventMark(kind: .landing, frameIndex: 8, ptsUs: 1_150_000, previousPtsUs: 1_140_000, nextPtsUs: 1_160_000),
            ])
    }

    private func angleAnalysis(ownerID: UUID) throws -> SavedAngleAnalysis {
        let imageKey = UUID().uuidString.lowercased() + ".png"
        let frame = try SavedAngleFrame(
            id: UUID(), ordinal: 0, assignedFrameIndex: 42, reportedFrameIndex: 42,
            assignedPtsUs: 1_000_000, reportedPtsUs: 1_000_000,
            encodedWidth: 1920, encodedHeight: 1080,
            presentationWidth: 1920, presentationHeight: 1080,
            rotationDegrees: 90, geometryVersion: 1,
            imageKey: imageKey, imageWidth: 1920, imageHeight: 1080,
            imageByteCount: 4242,
            imageSha256: String(repeating: "b", count: 64),
            marks: [try SavedAngleMark(
                ordinal: 0, name: "Knee", colorArgb: 7, visible: true,
                pointAX: 100, pointAY: 100, pointBX: 200, pointBY: 100, pointCX: 200, pointCY: 200
            )]
        )
        return try SavedAngleAnalysis(
            sessionKey: "restore-angles", ownerID: ownerID,
            createdAt: Date(timeIntervalSince1970: 1_700_000_050),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_060),
            revision: 2, frames: [frame],
            readingPreset: .kneeFlexion,
            readingFormula: .supplementary180,
            placementTemplateKey: "knee_flexion"
        )
    }

    /// Builds a populated source store and returns its v2 JSON export.
    private func populatedExport() async throws -> (data: Data, athlete: Athlete, analysis: SavedAngleAnalysis) {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana", weightKg: 70, heightCm: 175, notes: "note")
        _ = try await store.createGroup(name: "Sprint", memberIDs: [athlete.id])
        _ = try await store.saveTemporalJump(temporalDraft(ownerID: athlete.id))
        _ = try await store.save(SavedMeasurement(
            sessionKey: "legacy-sj", ownerID: athlete.id, protocolKey: .sj,
            recordedAt: Date(timeIntervalSince1970: 1_650_000_000), notes: "legacy",
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 27, ordinal: 0)]
        ))
        _ = try await store.saveMobilityEvaluation(SavedMobilityEvaluation(
            ownerID: athlete.id, createdAt: Date(timeIntervalSince1970: 1_700_000_100),
            readings: [MobilityReading(test: .ankleLunge, left: 12.5, right: 11.0)],
            notes: "mobility"
        ))
        let analysis = try angleAnalysis(ownerID: athlete.id)
        _ = try await store.saveAngleAnalysis(analysis)
        let snapshot = try await store.exportData(format: .jsonBackup, createdAt: Date(timeIntervalSince1970: 1_700_001_000))
        XCTAssertEqual(snapshot.profileCount, 1)
        XCTAssertEqual(snapshot.measurementCount, 2)
        XCTAssertEqual(snapshot.groupCount, 1)
        XCTAssertEqual(snapshot.mobilityCount, 1)
        XCTAssertEqual(snapshot.angleAnalysisCount, 1)
        XCTAssertEqual(snapshot.fvpAssessmentCount, 0)
        XCTAssertEqual(snapshot.encoderSessionCount, 0)
        return (snapshot.data, athlete, analysis)
    }

    func testV2RoundTripRestoresEverythingIntoFreshStore() async throws {
        let (data, athlete, analysis) = try await populatedExport()

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["formatVersion"] as? Int, 2)
        XCTAssertEqual(object["sourceSchemaVersion"] as? Int, 10)
        XCTAssertEqual(object["restorationSupported"] as? Bool, true)
        XCTAssertNotNil(object["athleteGroups"])
        XCTAssertNotNil(object["mobilityEvaluations"])
        let angleDTOs = try XCTUnwrap(object["angleAnalyses"] as? [[String: Any]])
        XCTAssertEqual(angleDTOs.first?["readingPreset"] as? String, "kneeFlexion")
        XCTAssertEqual(angleDTOs.first?["readingFormula"] as? String, "SUPPLEMENTARY_180")
        XCTAssertEqual(angleDTOs.first?["placementTemplateKey"] as? String, "knee_flexion")

        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let report = try await store.restoreAppleBackup(from: data)
        XCTAssertEqual(report.sourceKind, .appleV2)
        XCTAssertEqual(report.athletesImported, 1)
        XCTAssertEqual(report.groupsImported, 1)
        XCTAssertEqual(report.membershipsImported, 1)
        XCTAssertEqual(report.measurementsImported, 2)
        XCTAssertEqual(report.mobilityEvaluationsImported, 1)
        XCTAssertEqual(report.angleAnalysesImported, 1)

        let roster = try await store.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [athlete.id])
        XCTAssertEqual(roster.first?.name, "Ana")
        let groups = try await store.groupsWithActiveMemberCount()
        XCTAssertEqual(groups.first?.group.name, "Sprint")
        XCTAssertEqual(groups.first?.activeMemberCount, 1)
        let groupID = try XCTUnwrap(groups.first?.id)
        let members = try await store.groupMembers(groupID: groupID)
        XCTAssertEqual(members.map(\.id), [athlete.id])

        let history = try await store.history(ownerID: athlete.id, limit: 10)
        XCTAssertEqual(history.items.count, 2)
        let temporal = try XCTUnwrap(history.items.first { $0.sessionKey == "restore-cmj" })
        let graph = try await store.temporalAnalysis(measurementID: temporal.id)
        XCTAssertEqual(graph?.events.map(\.kind), [.movementStart, .takeoff, .landing])

        let mobility = try await store.mobilityEvaluations(ownerID: athlete.id)
        XCTAssertEqual(mobility.count, 1)
        XCTAssertEqual(mobility.first?.readings.first?.left, 12.5)

        let angles = try await store.angleAnalyses(ownerID: athlete.id)
        XCTAssertEqual(angles, [analysis])
        XCTAssertEqual(angles.first?.effectivePreset, .kneeFlexion)
        XCTAssertEqual(angles.first?.effectiveFormula, .supplementary180)
    }

    func testJSONPreviewAndFileRestorePreserveHorizontalMarks() async throws {
        let source = temporaryURL(), destination = temporaryURL()
        let file = source.appendingPathExtension("json")
        defer {
            for url in [source, destination, file] { try? FileManager.default.removeItem(at: url) }
        }
        let store = try SQLiteStore(databaseURL: source)
        let athlete = try await store.createAthlete(name: "Ana")
        let draft = try HorizontalJumpDraft()
            .markCalibrationPoint(point: ImagePoint(x: 0, y: 0), frameIndex: 0)
            .markCalibrationPoint(point: ImagePoint(x: 100, y: 0), frameIndex: 0)
            .confirmCalibration(referenceLengthM: 0.5)
            .markNextPoint(point: ImagePoint(x: 10, y: 30), frameIndex: 2, ptsUs: 100_000)
            .markNextPoint(point: ImagePoint(x: 496, y: 80), frameIndex: 20, ptsUs: 700_000)
        let jump = try await store.saveHorizontalJump(sessionKey: "horizontal", ownerID: athlete.id, draft: draft)
        let spatial = try await store.horizontalSpatialData(measurementID: jump.id)
        let snapshot = try await store.exportData(format: .jsonBackup)
        XCTAssertEqual(snapshot.profileCount, 1)
        XCTAssertEqual(snapshot.measurementCount, 1)
        XCTAssertEqual(snapshot.metricCount, jump.metrics.count)
        try snapshot.data.write(to: file, options: .atomic)
        let data = try Data(contentsOf: file)
        XCTAssertEqual(BackupDetector.detect(data: data), .appleV2)
        let restored = try SQLiteStore(databaseURL: destination)
        let report = try await restored.restoreAppleBackup(from: data)
        XCTAssertEqual(report.athletesImported, snapshot.profileCount)
        XCTAssertEqual(report.measurementsImported, snapshot.measurementCount)
        let restoredSpatial = try await restored.horizontalSpatialData(measurementID: jump.id)
        XCTAssertEqual(restoredSpatial, spatial)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var rows = try XCTUnwrap(object["measurements"] as? [[String: Any]])
        var horizontal = try XCTUnwrap(rows[0]["horizontal"] as? [String: Any])
        horizontal["referenceLengthM"] = 1.0
        rows[0]["horizontal"] = horizontal
        object["measurements"] = rows
        do {
            _ = try await restored.restoreAppleBackup(from: JSONSerialization.data(withJSONObject: object))
            XCTFail("Altered calibration must not replace the database")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }
        let preserved = try await restored.horizontalSpatialData(measurementID: jump.id)
        XCTAssertEqual(preserved, spatial)

        // Earlier v2 exports included horizontal metrics without the spatial data.
        rows[0].removeValue(forKey: "horizontal")
        object["measurements"] = rows
        let legacy = try await restored.restoreAppleBackup(from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(legacy.measurementsImported, 1)
        let legacySpatial = try await restored.horizontalSpatialData(measurementID: jump.id)
        XCTAssertNil(legacySpatial)
    }

    func testManualHorizontalRoundTripsAsMetricOnlyWithoutSpatialDTO() async throws {
        let source = temporaryURL(), destination = temporaryURL()
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: destination)
        }
        let store = try SQLiteStore(databaseURL: source)
        let athlete = try await store.createAthlete(name: "Ana")
        let saved = try await store.saveManualHorizontalJump(
            sessionKey: "manual-backup", ownerID: athlete.id, distanceMeters: 3.42,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000), notes: "tape"
        )
        let snapshot = try await store.exportData(format: .jsonBackup)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: snapshot.data) as? [String: Any])
        let rows = try XCTUnwrap(object["measurements"] as? [[String: Any]])
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row["sessionKey"] as? String, "manual-backup")
        XCTAssertNil(row["horizontal"])
        let metrics = try XCTUnwrap(row["metrics"] as? [[String: Any]])
        XCTAssertEqual(metrics.map { $0["key"] as? String }, ["DISTANCE_M"])
        XCTAssertEqual(metrics.first?["value"] as? Double, 3.42)

        let restored = try SQLiteStore(databaseURL: destination)
        let report = try await restored.restoreAppleBackup(from: snapshot.data)
        XCTAssertEqual(report.measurementsImported, 1)
        let history = try await restored.history(ownerID: athlete.id, limit: 10)
        let restoredMeasurement = try XCTUnwrap(history.items.first)
        XCTAssertEqual(restoredMeasurement.id, saved.id)
        XCTAssertEqual(restoredMeasurement.protocolKey, .horizontal)
        XCTAssertEqual(restoredMeasurement.metrics, saved.metrics)
        XCTAssertEqual(restoredMeasurement.notes, "tape")
        let restoredSpatial = try await restored.horizontalSpatialData(measurementID: saved.id)
        XCTAssertNil(restoredSpatial)
        // Re-exporting the restored store remains valid.
        _ = try await restored.exportData(format: .jsonBackup)
    }

    func testV1FixtureRestoresWithEmptyV2Sections() async throws {
        let athleteID = UUID()
        let measurementID = UUID()
        let json = """
        {"contract":"openjump-apple-backup","formatVersion":1,"sourceSchemaVersion":4,"createdAtEpochSeconds":1700000000,"athletes":[{"id":"\(athleteID.uuidString)","name":"Legacy","weightKg":70,"heightCm":180,"createdAt":10,"updatedAt":11}],"measurements":[{"id":"\(measurementID.uuidString)","sessionKey":"legacy-1","ownerID":"\(athleteID.uuidString)","protocolKey":"SJ","recordedAt":20,"metrics":[{"key":"HEIGHT_CM","unit":"CENTIMETER","value":27,"ordinal":0}],"analysis":null}]}
        """
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let stale = try await store.createAthlete(name: "Stale")
        let report = try await store.restoreAppleBackup(from: Data(json.utf8))
        XCTAssertEqual(report.sourceKind, .appleV1)
        XCTAssertEqual(report.athletesImported, 1)
        XCTAssertEqual(report.measurementsImported, 1)
        XCTAssertEqual(report.groupsImported, 0)
        XCTAssertEqual(report.mobilityEvaluationsImported, 0)
        XCTAssertEqual(report.angleAnalysesImported, 0)

        let roster = try await store.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [athleteID])
        XCTAssertNotEqual(roster.first?.id, stale.id)
        let history = try await store.history(ownerID: athleteID)
        XCTAssertEqual(history.items.first?.id, measurementID)
    }

    func testTamperedTemporalMetricRejectsAndPreservesExistingDatabase() async throws {
        let (data, _, _) = try await populatedExport()
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var measurements = try XCTUnwrap(object["measurements"] as? [[String: Any]])
        let temporalIndex = try XCTUnwrap(measurements.firstIndex { dict in
            (dict["analysis"] as? [String: Any]) != nil
        })
        var metrics = try XCTUnwrap(measurements[temporalIndex]["metrics"] as? [[String: Any]])
        metrics[0]["value"] = (metrics[0]["value"] as? Double ?? 0) + 1.0
        measurements[temporalIndex]["metrics"] = metrics
        object["measurements"] = measurements
        let tampered = try JSONSerialization.data(withJSONObject: object)

        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let keeper = try await store.createAthlete(name: "Keeper")
        do {
            _ = try await store.restoreAppleBackup(from: tampered)
            XCTFail("tampered backup must throw")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }
        let roster = try await store.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [keeper.id])
    }

    func testCorruptAndUnsupportedBackupsRejected() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let keeper = try await store.createAthlete(name: "Keeper")

        for payload in ["{", "[]", "{\"contract\":\"other\",\"formatVersion\":1,\"athletes\":[],\"measurements\":[]}"] {
            do {
                _ = try await store.restoreAppleBackup(from: Data(payload.utf8))
                XCTFail("corrupt backup must throw: \(payload)")
            } catch {
                XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
            }
        }
        let future = """
        {"contract":"openjump-apple-backup","formatVersion":3,"athletes":[],"measurements":[]}
        """
        do {
            _ = try await store.restoreAppleBackup(from: Data(future.utf8))
            XCTFail("future formatVersion must throw")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }
        let roster = try await store.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [keeper.id])
    }

    func testOrphanMembershipRejectedAtomically() async throws {
        let (data, _, _) = try await populatedExport()
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var members = try XCTUnwrap(object["athleteGroupMembers"] as? [[String: Any]])
        members.append(["groupID": members[0]["groupID"] as? String ?? "", "athleteID": UUID().uuidString])
        object["athleteGroupMembers"] = members
        let tampered = try JSONSerialization.data(withJSONObject: object)

        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let keeper = try await store.createAthlete(name: "Keeper")
        do {
            _ = try await store.restoreAppleBackup(from: tampered)
            XCTFail("orphan membership must throw")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }
        let roster = try await store.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [keeper.id])
    }

    func testDuplicateAngleFrameOrMarkIDRejectedAtomically() async throws {
        let (data, _, _) = try await populatedExport()
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var angles = try XCTUnwrap(object["angleAnalyses"] as? [[String: Any]])
        var frames = try XCTUnwrap(angles[0]["frames"] as? [[String: Any]])
        var secondFrame = frames[0]
        secondFrame["ordinal"] = 1
        secondFrame["imageKey"] = UUID().uuidString.lowercased() + ".png"
        frames.append(secondFrame)
        angles[0]["frames"] = frames
        object["angleAnalyses"] = angles
        let tampered = try JSONSerialization.data(withJSONObject: object)

        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let keeper = try await store.createAthlete(name: "Keeper")
        do {
            _ = try await store.restoreAppleBackup(from: tampered)
            XCTFail("duplicate frame/mark ID must throw invalidSnapshot")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }
        let roster = try await store.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [keeper.id])
    }

    func testUnknownAnglePresetInBackupRejectedAtomically() async throws {
        let (data, _, _) = try await populatedExport()
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var angles = try XCTUnwrap(object["angleAnalyses"] as? [[String: Any]])
        angles[0]["readingPreset"] = "NOT_A_PRESET"
        object["angleAnalyses"] = angles
        let tampered = try JSONSerialization.data(withJSONObject: object)

        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let keeper = try await store.createAthlete(name: "Keeper")
        do {
            _ = try await store.restoreAppleBackup(from: tampered)
            XCTFail("unknown preset must fail closed")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }
        let roster = try await store.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [keeper.id])
    }

    func testMalformedEncoderPhaseBoundsInAppleBackupRejectedWithoutTrap() async throws {
        let (data, athlete, _) = try await populatedExport()
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let badSession: [String: Any] = [
            "id": UUID().uuidString,
            "sessionKey": "bad-phase-apple",
            "ownerID": athlete.id.uuidString,
            "exercise": "SQUAT",
            "loadKg": 60.0,
            "recordedAt": 1_700_000_200.0,
            "timingMode": "REAL_TIME",
            "slowMotionFactor": 1.0,
            "analysisVersion": 1,
            "config": [
                "version": 1, "minimumVelocityMps": 0.04, "noiseMultiplier": 4.0, "exitRatio": 0.5,
                "minimumDirectionHoldUs": 50_000, "stationaryDurationUs": 300_000, "pauseDurationUs": 150_000,
                "minimumPhaseDurationUs": 150_000, "minimumPhaseDisplacementM": 0.02, "romOutlierFraction": 0.2,
                "minimumMedianConfidence": 0.5, "maximumUncertainFraction": 0.15,
            ],
            "repetitions": [[
                "id": UUID().uuidString, "ordinal": 0, "startSample": 0, "endSample": 10,
                "eccentricStartSample": 5, "eccentricEndSample": 2,
                "concentricStartSample": 6, "concentricEndSample": 10,
                "quality": "VALID", "reasons": [String](), "metrics": [[String: Any]](),
            ]],
            "trace": [[String: Any]](),
        ]
        object["encoderSessions"] = [badSession]
        let tampered = try JSONSerialization.data(withJSONObject: object)

        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let keeper = try await store.createAthlete(name: "Keeper")
        do {
            _ = try await store.restoreAppleBackup(from: tampered)
            XCTFail("malformed encoder phase bounds must throw invalidSnapshot")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }
        let roster = try await store.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [keeper.id])
    }
}
