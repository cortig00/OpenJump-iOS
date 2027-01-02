import XCTest
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif
@testable import OpenJumpCore

final class AuditRegressionTests: XCTestCase {

    // MARK: - Video export profile

    func testVideoExportProfileCapsLongEdgeOnTallPhoneAspect() {
        let profile = VideoExportProfile.make(presentationWidth: 1179, presentationHeight: 2556, fps: 60)
        XCTAssertLessThanOrEqual(max(profile.targetWidth, profile.targetHeight), VideoExportValidator.maxLongEdgePx)
        XCTAssertEqual(profile.targetWidth % 2, 0)
        XCTAssertEqual(profile.targetHeight % 2, 0)
        XCTAssertTrue(profile.requiresDownscale)
    }

    // MARK: - Mp4FastFrameIndexer

    func testMp4IndexerIgnoresLargeNonVideoTrackSampleCount() throws {
        let mp4 = buildMp4(
            ftyp(),
            box("moov",
                mvhdBox(timescale: 48_000),
                videoTrak(
                    mediaTimescale: 1000,
                    mediaDuration: 300,
                    codec: "avc1",
                    width: 1280,
                    height: 720,
                    elst: nil,
                    stts: sttsBox((3, 100))
                ),
                audioTrakWithStts(sampleCount: 300_000, delta: 1024)
            )
        )
        let index = try XCTUnwrap(Mp4FastFrameIndexer.index(data: Data(mp4)))
        XCTAssertEqual(index.frameCount, 3)
        XCTAssertTrue(index.hasAudio)
    }

    func testMp4IndexerSkipsEmptyEditPreRollAndBailsOnEndTrim() throws {
        // Two-entry elst: empty 100 ticks, then play mediaTime=150 for 250 ticks.
        let twoEntryElst = elstBox(entries: [
            (segmentDuration: 100, mediaTime: -1),
            (segmentDuration: 250, mediaTime: 150),
        ])
        let mp4 = buildMp4(
            ftyp(),
            box("moov",
                mvhdBox(timescale: 1000),
                videoTrak(
                    mediaTimescale: 1000,
                    mediaDuration: 400,
                    codec: "avc1",
                    width: 1280,
                    height: 720,
                    elst: twoEntryElst,
                    stts: sttsBox((4, 100))
                )
            )
        )
        let index = try XCTUnwrap(Mp4FastFrameIndexer.index(data: Data(mp4)))
        XCTAssertEqual(index.frameTimesUs, [150_000, 250_000])

        // End-trimmed clip (mediaTime=0, segmentDuration=150 < 400 media duration) returns nil so AVAssetReader handles it.
        let endTrimmed = buildMp4(
            ftyp(),
            box("moov",
                mvhdBox(timescale: 1000),
                videoTrak(
                    mediaTimescale: 1000,
                    mediaDuration: 400,
                    codec: "avc1",
                    width: 1280,
                    height: 720,
                    elst: elstBox(entries: [(segmentDuration: 150, mediaTime: 0)]),
                    stts: sttsBox((4, 100))
                )
            )
        )
        XCTAssertNil(try Mp4FastFrameIndexer.index(data: Data(endTrimmed)))
    }

    // MARK: - StoredZipStreamArchive

    func testStoredZipStreamZeroByteEntryAndRetryAfterTooLarge() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("oj-zip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let zipURL = dir.appendingPathComponent("test.zip")

        let imageName = "images/\(UUID().uuidString.lowercased()).png"
        let writer = try StoredZipStreamWriter(
            destination: zipURL, maxTotalBytes: 1024, maxEntryBytes: 16, maxEntries: 4
        )
        XCTAssertThrowsError(try writer.add(StoredZipWriteEntry(name: imageName, data: Data(repeating: 1, count: 32)))) { error in
            XCTAssertEqual(error as? StoredZipError, .tooLarge)
        }
        // Same name must remain usable after pre-write validation failure.
        try writer.add(StoredZipWriteEntry(name: imageName, data: Data("ok".utf8)))
        try writer.add(StoredZipWriteEntry(name: "manifest.json", data: Data()))
        try writer.finish()

        let reader = try StoredZipStreamReader.open(
            url: zipURL, maxEntries: 4, maxEntryBytes: 16, maxTotalEntryBytes: 1024
        )
        let emptyEntry = try XCTUnwrap(reader.entries.first(where: { $0.name == "manifest.json" }))
        let hugeEntry = try XCTUnwrap(reader.entries.first(where: { $0.name == imageName }))
        XCTAssertEqual(try reader.readData(for: emptyEntry, maxBytes: 16), Data())
        XCTAssertEqual(try reader.readData(for: hugeEntry, maxBytes: 16), Data("ok".utf8))
    }

    // MARK: - Testing session strict validation

    func testRecordTestingMeasurementRejectsProtocolSideAndDropHeightMismatch() async throws {
        let url = tempSQLiteURL("testing-mismatch")
        defer { removeSQLiteFiles(url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        let group = try await store.createGroup(name: "Team", memberIDs: [athlete.id])
        let dropSession = try await store.createTestingSession(
            groupID: group.id, protocolKey: .dropJump, dropHeightCm: 40, targetAttempts: 1
        )
        let cmjMeasurement = try await store.save(try SavedMeasurement(
            sessionKey: "cmj-1", ownerID: athlete.id, protocolKey: .cmj,
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 35, ordinal: 0)]
        ))
        do {
            try await store.recordTestingMeasurement(sessionID: dropSession.id, measurementID: cmjMeasurement.id)
            XCTFail("Expected protocol mismatch error")
        } catch {}

        let wrongDrop = try await store.save(try SavedMeasurement(
            sessionKey: "dj-30", ownerID: athlete.id, protocolKey: .dropJump, dropHeightCm: 30,
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 35, ordinal: 0)]
        ))
        do {
            try await store.recordTestingMeasurement(sessionID: dropSession.id, measurementID: wrongDrop.id)
            XCTFail("Expected drop height mismatch error")
        } catch {}

        let uniSession = try await store.createTestingSession(
            groupID: group.id, protocolKey: .unilateral, side: "LEFT", targetAttempts: 1
        )
        let rightJump = try await store.save(try SavedMeasurement(
            sessionKey: "uni-r", ownerID: athlete.id, protocolKey: .unilateral, side: "RIGHT",
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 22, ordinal: 0)]
        ))
        do {
            try await store.recordTestingMeasurement(sessionID: uniSession.id, measurementID: rightJump.id)
            XCTFail("Expected side mismatch error")
        } catch {}

        let leftJump = try await store.save(try SavedMeasurement(
            sessionKey: "uni-l", ownerID: athlete.id, protocolKey: .unilateral, side: "LEFT",
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 23, ordinal: 0)]
        ))
        try await store.recordTestingMeasurement(sessionID: uniSession.id, measurementID: leftJump.id)
    }

    // MARK: - Int32 bounds + SQLiteStore.allReferencedVideoEntityIDs

    func testSavedModelsRejectInt32OverflowAndReferencedVideoIDsReturnStoredRows() async throws {
        let huge = Int(Int32.max) + 1
        XCTAssertThrowsError(try SavedAngleMark(
            ordinal: huge, name: "A", colorArgb: 0x7FFF_0000, visible: true,
            pointAX: 0.1, pointAY: 0.1, pointBX: 0.5, pointBY: 0.5, pointCX: 0.9, pointCY: 0.1
        ))
        XCTAssertThrowsError(try SavedAngleAnalysis(
            sessionKey: "s-1", ownerID: UUID(), revision: huge, frames: []
        ))

        let url = tempSQLiteURL("video-refs")
        defer { removeSQLiteFiles(url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Leo")
        let savedJump = try await store.save(try SavedMeasurement(
            sessionKey: "j-1", ownerID: athlete.id, protocolKey: .cmj,
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 40, ordinal: 0)]
        ))
        let refs = try await store.allReferencedVideoEntityIDs()
        XCTAssertEqual(refs.measurements, [savedJump.id])
        XCTAssertTrue(refs.encoderSessions.isEmpty)
    }

    // MARK: - Android backup restore edge cases

    func testAndroidBackupSkipsInvalidHorizontalAndMissingAthleteWithoutPoisoningExport() async throws {
        let url = tempSQLiteURL("android-edge")
        defer { removeSQLiteFiles(url) }
        let store = try SQLiteStore(databaseURL: url)
        let flight = try JumpMath.computeFlight(takeoffUs: 700_000, landingUs: 1_300_000)

        let tables: [String: Any] = [
            "athletes": [
                // Valid athlete.
                ["id": 7, "displayName": "Ana", "birthDate": NSNull(), "sex": NSNull(),
                 "notes": NSNull(), "createdAt": 1_700_000_000_000,
                 "updatedAt": 1_700_000_000_000, "archivedAt": NSNull(),
                 "avatarKey": "avatar_frog_jump", "weightKg": 70.0, "heightCm": 175.0],
                // Invalid athlete (blank display name -> skipped).
                ["id": 8, "displayName": "   ", "birthDate": NSNull(), "sex": NSNull(),
                 "notes": NSNull(), "createdAt": 1_700_000_000_000,
                 "updatedAt": 1_700_000_000_000, "archivedAt": NSNull(),
                 "avatarKey": "avatar_frog_jump", "weightKg": NSNull(), "heightCm": NSNull()],
            ],
            "athleteGroups": [[
                "id": 3, "name": "Sprint", "notes": NSNull(),
                "createdAt": 1_700_000_000_000, "updatedAt": 1_700_000_000_000, "archivedAt": NSNull(),
            ]],
            "athleteGroupCrossRef": [
                ["groupId": 3, "athleteId": 7],
                ["groupId": 3, "athleteId": 8], // References skipped athlete -> must not trigger FK error.
            ],
            "testingSessions": [Any](),
            "testingParticipants": [Any](),
            "assessments": [
                ["id": 100, "sessionKey": "android-cmj", "athleteId": 7, "testingSessionId": NSNull(),
                 "protocolId": "CMJ", "dateTime": 1_700_000_001_000,
                 "primaryMetricKey": "HEIGHT_CM", "primaryMetricValue": flight.heightCm,
                 "primaryMetricUnit": "CENTIMETER", "notes": NSNull()],
                // Horizontal with corrupted calibration (pointA == pointB).
                ["id": 101, "sessionKey": "android-hz-bad", "athleteId": 7, "testingSessionId": NSNull(),
                 "protocolId": "HORIZONTAL", "dateTime": 1_700_000_002_000,
                 "primaryMetricKey": "DISTANCE_M", "primaryMetricValue": 2.43,
                 "primaryMetricUnit": "METER", "notes": NSNull()],
            ],
            "attempts": [
                ["id": 1000, "assessmentId": 100, "ordinal": 0, "side": NSNull(),
                 "source": "FILES", "detectedFps": 60, "dropHeightCm": NSNull(), "distanceCm": NSNull()],
                ["id": 1001, "assessmentId": 101, "ordinal": 0, "side": NSNull(),
                 "source": "FILES", "detectedFps": 60, "dropHeightCm": NSNull(), "distanceCm": 243.0],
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
                "pointAX": 0.0, "pointAY": 0.0, "pointBX": 0.0, "pointBY": 0.0,
                "referenceLengthM": 0.5, "metersPerPixel": 0.005,
            ]],
            "attemptSpatialMarks": [
                ["attemptId": 1001, "type": "START_POINT", "frameIndex": 1, "ptsUs": 100_000, "pointX": 10.0, "pointY": 20.0],
                ["attemptId": 1001, "type": "LANDING_HEEL", "frameIndex": 30, "ptsUs": 700_000, "pointX": 496.0, "pointY": 20.0],
            ],
            "encoderSessions": [Any](),
            "encoderSamples": [Any](),
            "encoderRepetitions": [Any](),
            "encoderRepMetrics": [Any](),
            "fvpAssessments": [Any](),
            "fvpConditions": [Any](),
            "fvpAttempts": [Any](),
            "angleAnalyses": [Any](),
            "angleMarks": [Any](),
            "mobilityEvaluations": [Any](),
        ]
        let payload: [String: Any] = [
            "contract": "openjump-manual-backup",
            "formatVersion": 1,
            "sourceRoomSchemaVersion": 17,
            "createdAtEpochMillis": 1_700_000_200_000,
            "mediaIncluded": false,
            "preferencesIncluded": false,
            "tables": tables,
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        _ = try await store.importAndroidBackup(from: data, mode: .replaceAll)
        // Export must succeed without invalid horizontal spatial poisoning.
        let exported = try await store.exportData(format: .jsonBackup)
        XCTAssertFalse(exported.data.isEmpty)
    }

    func testAppleBackupWithInvalidEncoderMetricFailsClosedWithoutTrap() async throws {
        let url = tempSQLiteURL("apple-invalid-encoder-metric")
        defer { removeSQLiteFiles(url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        let rep = SavedEncoderRepetition(
            ordinal: 0, startSample: 0, endSample: 10,
            eccentricPhase: MovementPhase(direction: .down, startSample: 0, endSample: 4),
            concentricPhase: MovementPhase(direction: .up, startSample: 5, endSample: 10),
            quality: .valid, reasons: [],
            metrics: [SavedEncoderMetric(key: .mcv, value: 0.72, unit: .meterPerSecond, validity: .valid)]
        )
        let session = SavedEncoderSession(
            sessionKey: "enc-apple-1", ownerID: athlete.id, exercise: .squat,
            loadKg: 80, recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            sourceKind: "FILES", observedFps: 60, nominalFps: 60, captureFps: 60,
            timingMode: .realTime, slowMotionFactor: 1.0,
            calibrationFrameIndex: 0,
            calibrationPointA: TrackingPoint(x: 0, y: 0), calibrationPointB: TrackingPoint(x: 100, y: 0),
            referenceLengthM: 0.45, metersPerPixel: 0.0045,
            analysisVersion: 1, repetitions: [rep], bestMcv: 0.72, setVelocityLoss: 0,
            notes: nil, config: EncoderAnalysisConfig(), trace: []
        )
        _ = try await store.saveEncoderSession(session)
        let exported = try await store.exportData(format: .jsonBackup)
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: exported.data) as? [String: Any])
        var sessions = try XCTUnwrap(obj["encoderSessions"] as? [[String: Any]])
        var reps = try XCTUnwrap(sessions[0]["repetitions"] as? [[String: Any]])
        var metrics = try XCTUnwrap(reps[0]["metrics"] as? [[String: Any]])
        metrics[0]["validity"] = "VALID"
        metrics[0]["value"] = NSNull()
        reps[0]["metrics"] = metrics
        sessions[0]["repetitions"] = reps
        obj["encoderSessions"] = sessions
        let corrupted = try JSONSerialization.data(withJSONObject: obj)
        do {
            _ = try await store.restoreAppleBackup(from: corrupted)
            XCTFail("Expected invalidSnapshot error")
        } catch let error as AppleDataExportError {
            XCTAssertEqual(error, .invalidSnapshot)
        }
    }

    func testAndroidBackupWithInvalidEncoderMetricSkippedWithoutTrap() async throws {
        let url = tempSQLiteURL("android-invalid-encoder-metric")
        defer { removeSQLiteFiles(url) }
        let store = try SQLiteStore(databaseURL: url)
        let tables: [String: Any] = [
            "athletes": [[
                "id": 7, "displayName": "Ana", "birthDate": NSNull(), "sex": NSNull(),
                "notes": NSNull(), "createdAt": 1_700_000_000_000,
                "updatedAt": 1_700_000_000_000, "archivedAt": NSNull(),
                "avatarKey": "avatar_frog_jump", "weightKg": 70.0, "heightCm": 175.0,
            ]],
            "athleteGroups": [Any](),
            "athleteGroupCrossRef": [Any](),
            "testingSessions": [Any](),
            "testingParticipants": [Any](),
            "assessments": [Any](),
            "attempts": [Any](),
            "attemptEvents": [Any](),
            "attemptMetrics": [Any](),
            "attemptCalibrations": [Any](),
            "attemptSpatialMarks": [Any](),
            "encoderSessions": [[
                "id": 1, "sessionKey": "android-enc-bad", "athleteId": 7, "testingSessionId": NSNull(),
                "exercise": "SQUAT", "loadKg": 80.0, "dateTime": 1_700_000_000_000,
                "source": "FILES", "observedFps": 60.0, "nominalFps": 60.0, "captureFps": 60.0,
                "timingMode": "REAL_TIME", "slowMotionFactor": 1.0,
                "calibrationFrameIndex": 0,
                "calibrationAX": 0.0, "calibrationAY": 0.0, "calibrationBX": 100.0, "calibrationBY": 0.0,
                "referenceLengthM": 0.45, "metersPerPixel": 0.0045,
                "analysisVersion": 1, "bestMcv": 0.72, "setVelocityLoss": 0.0, "notes": NSNull(),
                "minimumVelocityMps": 0.05, "noiseMultiplier": 3.0, "exitRatio": 0.5,
                "minimumDirectionHoldUs": 80_000, "stationaryDurationUs": 150_000, "pauseDurationUs": 250_000,
                "minimumPhaseDurationUs": 150_000, "minimumPhaseDisplacementM": 0.1,
                "romOutlierFraction": 0.35, "minimumMedianConfidence": 0.5, "maximumUncertainFraction": 0.3,
                "smoothingWindowSamples": 11, "velocityEnterMps": 0.08, "velocityExitMps": 0.04,
                "totalRepetitions": 1, "validRepetitions": 1,
            ]],
            "encoderSamples": [Any](),
            "encoderRepetitions": [[
                "id": 10, "sessionId": 1, "ordinal": 0, "startSample": 0, "endSample": 10,
                "eccentricStartSample": 0, "eccentricEndSample": 4,
                "concentricStartSample": 5, "concentricEndSample": 10,
                "quality": "VALID", "reasons": "",
            ]],
            "encoderRepMetrics": [[
                "repetitionId": 10, "key": "MCV",
                "value": NSNull(), "unit": "METER_PER_SECOND", "validity": "VALID", "reason": NSNull(),
            ]],
            "fvpAssessments": [Any](),
            "fvpConditions": [Any](),
            "fvpAttempts": [Any](),
            "angleAnalyses": [Any](),
            "angleMarks": [Any](),
            "mobilityEvaluations": [Any](),
        ]
        let payload: [String: Any] = [
            "contract": "openjump-manual-backup",
            "formatVersion": 1,
            "sourceRoomSchemaVersion": 17,
            "createdAtEpochMillis": 1_700_000_200_000,
            "mediaIncluded": false,
            "preferencesIncluded": false,
            "tables": tables,
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let report = try await store.importAndroidBackup(from: data, mode: .replaceAll)
        XCTAssertEqual(report.encoderSessionsImported, 0)
        XCTAssertEqual(report.skippedEncoderSessions, 1)
    }

    // MARK: - ArchivedVideoStore orphan reclamation & swappingNew recovery

    func testArchivedVideoStoreReclaimOrphansAndSwappingNewRecovery() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oj-arch-\(UUID().uuidString)")
        let jumpBase = root.appendingPathComponent("SavedJumpVideos", isDirectory: true)
        let encoderBase = root.appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        try FileManager.default.createDirectory(at: jumpBase, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let keptID = UUID()
        let orphanID = UUID()
        try FileManager.default.createDirectory(
            at: jumpBase.appendingPathComponent(keptID.uuidString, isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: jumpBase.appendingPathComponent(orphanID.uuidString, isDirectory: true),
            withIntermediateDirectories: true
        )

        let removed = ArchivedVideoStore.reclaimOrphans(
            referencedEntityIDs: [keptID], kind: .jump, baseDirectory: jumpBase
        )
        XCTAssertEqual(removed, [orphanID.uuidString])
        XCTAssertTrue(FileManager.default.fileExists(atPath: jumpBase.appendingPathComponent(keptID.uuidString).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: jumpBase.appendingPathComponent(orphanID.uuidString).path))

        // Simulate crash mid-restore when no previous base existed (`swapping-new`).
        let token = UUID().uuidString
        let markerURL = root.appendingPathComponent(".SavedJumpVideos.restore-state-\(token)")
        try "swapping-new".write(to: markerURL, atomically: true, encoding: .utf8)
        let cleaned = ArchivedVideoStore.cleanupStaleArtifacts(
            directories: ArchivedVideoDirectories(jump: jumpBase, encoder: encoderBase)
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: jumpBase.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: markerURL.path))
        XCTAssertTrue(cleaned.contains(where: { $0.contains("uncommitted-\(token)") }))
    }

    func testArchivedVideoStoreStorageSummaryAndDeleteAll() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("oj-arch-sum-\(UUID().uuidString)")
        let jumpBase = root.appendingPathComponent("SavedJumpVideos", isDirectory: true)
        let encoderBase = root.appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        let linkTarget = root.appendingPathComponent("outside", isDirectory: true)
        try fm.createDirectory(at: jumpBase, withIntermediateDirectories: true)
        try fm.createDirectory(at: encoderBase, withIntermediateDirectories: true)
        try fm.createDirectory(at: linkTarget, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let jumpID = UUID()
        let encID = UUID()
        let jumpDir = ArchivedVideoStore.entityDirectory(jumpID, baseDirectory: jumpBase)
        let encDir = ArchivedVideoStore.entityDirectory(encID, baseDirectory: encoderBase)
        try fm.createDirectory(at: jumpDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: encDir, withIntermediateDirectories: true)
        try Data(repeating: 0x01, count: 1200).write(to: jumpDir.appendingPathComponent("video.mp4"))
        try Data(repeating: 0x02, count: 800).write(to: encDir.appendingPathComponent("video.mov"))

        let nonUUIDDir = jumpBase.appendingPathComponent("not-a-uuid", isDirectory: true)
        try fm.createDirectory(at: nonUUIDDir, withIntermediateDirectories: true)
        try Data(repeating: 0x03, count: 500).write(to: nonUUIDDir.appendingPathComponent("video.mp4"))
        let symlink = encoderBase.appendingPathComponent(UUID().uuidString)
        try fm.createSymbolicLink(at: symlink, withDestinationURL: linkTarget)

        let dirs = ArchivedVideoDirectories(jump: jumpBase, encoder: encoderBase)
        let summary = ArchivedVideoStore.storageSummary(directories: dirs)
        XCTAssertEqual(summary.videoCount, 2)
        XCTAssertEqual(summary.totalBytes, 2000)

        let removedCount = ArchivedVideoStore.deleteAll(directories: dirs)
        XCTAssertEqual(removedCount, 2)
        XCTAssertFalse(fm.fileExists(atPath: jumpDir.path))
        XCTAssertFalse(fm.fileExists(atPath: encDir.path))
        XCTAssertTrue(fm.fileExists(atPath: nonUUIDDir.path))
        XCTAssertTrue(fm.fileExists(atPath: symlink.path))
        XCTAssertEqual(ArchivedVideoStore.storageSummary(directories: dirs), ArchivedVideoStorageSummary(videoCount: 0, totalBytes: 0))
    }

    // MARK: - LiveEncoderEngine, Aligner & LiveLvpContext

    func testLiveEncoderDropsDuplicateTimestampsAndAlignerAvoidsDrift() throws {
        let cal = try MetricScale.create(
            frameIndex: 0,
            pointA: ImagePoint(x: 100, y: 200),
            pointB: ImagePoint(x: 280, y: 200),
            referenceLengthM: 0.45
        )
        let engine = LiveEncoderEngine(
            exercise: .benchPress,
            calibration: cal,
            origin: TrackingPoint(x: 320, y: 480)
        )
        let first = TrackingObservation(timestampUs: 100_000, point: TrackingPoint(x: 320, y: 480), confidence: 0.9, status: .tracked)
        let duplicate = TrackingObservation(timestampUs: 100_000, point: TrackingPoint(x: 320, y: 450), confidence: 0.9, status: .tracked)
        let backward = TrackingObservation(timestampUs: 90_000, point: TrackingPoint(x: 320, y: 440), confidence: 0.9, status: .tracked)
        _ = engine.processFrame(observation: first)
        for _ in 0..<5 {
            _ = engine.processFrame(observation: duplicate)
            _ = engine.processFrame(observation: backward)
        }
        // Only 1 strictly monotonic observation was recorded, so final analysis (<5 samples) must return nil.
        let setup = try EncoderSetup(exercise: .benchPress, loadKg: 60)
        XCTAssertNil(engine.buildFinalAnalysis(setup: setup))

        // Two observations collapsing to the same MP4 frame index should deduplicate by smallest error instead of drifting.
        let videoTimes: [Int64] = [0, 33_333, 66_667, 100_000, 133_333, 166_667]
        let videoIndex = try VideoFrameIndex(
            frameTimesUs: videoTimes,
            durationUs: 200_000,
            width: 640,
            height: 480,
            rotationDegrees: 0,
            mimeType: "video/avc",
            nominalFrameRate: 30,
            metadataCaptureFrameRate: 30,
            averageBitrate: nil,
            hasAudio: false,
            maxBackwardPtsSpanUs: 0
        )
        let obs: [TrackingObservation] = [
            TrackingObservation(timestampUs: 0, point: TrackingPoint(x: 100, y: 100), confidence: 0.9, status: .tracked),
            TrackingObservation(timestampUs: 20_000, point: TrackingPoint(x: 100, y: 102), confidence: 0.9, status: .tracked),
            TrackingObservation(timestampUs: 32_000, point: TrackingPoint(x: 100, y: 104), confidence: 0.9, status: .tracked),
            TrackingObservation(timestampUs: 66_667, point: TrackingPoint(x: 100, y: 106), confidence: 0.9, status: .tracked),
            TrackingObservation(timestampUs: 100_000, point: TrackingPoint(x: 100, y: 108), confidence: 0.9, status: .tracked),
            TrackingObservation(timestampUs: 133_333, point: TrackingPoint(x: 100, y: 110), confidence: 0.9, status: .tracked),
            TrackingObservation(timestampUs: 166_667, point: TrackingPoint(x: 100, y: 112), confidence: 0.9, status: .tracked),
        ]
        let aligned = try XCTUnwrap(LiveRecordedVideoAligner.align(
            calibration: cal, observations: obs, trackingWidth: 640, trackingHeight: 480, videoIndex: videoIndex
        ))
        // The closer observation at 32_000 us (y=104) must win over 20_000 us (y=102) for frame 1 (33_333 us).
        XCTAssertEqual(aligned.observations[1].timestampUs, 33_333)
        XCTAssertEqual(aligned.observations[1].point?.y ?? .nan, 104, accuracy: 0.01)
        XCTAssertEqual(aligned.sourceOrdinals[1], 2)
        XCTAssertEqual(Set(aligned.observations.map { $0.timestampUs }).count, aligned.observations.count)
    }

    func testLiveLvpContextRejectsInvalidInputsAndAllowsBodyweightPullUpBaseline() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let records = [
            EncoderComparisonRecord(sessionID: UUID(), exercise: .pullUp, loadKg: 0, bestMcvMps: 0.85, date: now.addingTimeInterval(-86_400 * 2)),
            EncoderComparisonRecord(sessionID: UUID(), exercise: .pullUp, loadKg: 20, bestMcvMps: 0.55, date: now.addingTimeInterval(-86_400)),
        ]
        XCTAssertNil(LiveLvpContext.evaluateReadiness(
            exercise: .pullUp, currentLoadKg: -5, firstRepMcvMps: 0.7,
            savedRecords: records, bodyWeightKg: 75, now: now
        ))
        XCTAssertNil(LiveLvpContext.evaluateReadiness(
            exercise: .pullUp, currentLoadKg: .nan, firstRepMcvMps: 0.7,
            savedRecords: records, bodyWeightKg: 75, now: now
        ))
        let bwReadiness = LiveLvpContext.evaluateReadiness(
            exercise: .pullUp, currentLoadKg: 0, firstRepMcvMps: 0.85,
            savedRecords: records, bodyWeightKg: 75, now: now
        )
        XCTAssertNotNil(bwReadiness)
        // Non-finite / non-positive firstRepMcvMps should yield nil delta instead of bogus status.
        let badMcv = LiveLvpContext.evaluateReadiness(
            exercise: .pullUp, currentLoadKg: 10, firstRepMcvMps: -0.5,
            savedRecords: records, bodyWeightKg: 75, now: now
        )
        XCTAssertNil(badMcv?.deltaMps)
    }

    // MARK: - Helpers

    private func tempSQLiteURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-\(name)-\(UUID().uuidString).sqlite")
    }

    private func removeSQLiteFiles(_ url: URL) {
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        try? fm.removeItem(at: URL(fileURLWithPath: url.path + "-wal"))
        try? fm.removeItem(at: URL(fileURLWithPath: url.path + "-shm"))
    }

    private func buildMp4(_ segments: [UInt8]...) -> [UInt8] {
        segments.flatMap { $0 }
    }

    private func box(_ type: String, _ segments: [UInt8]...) -> [UInt8] {
        let payload = segments.flatMap { $0 }
        return bigEndian32(Int32(8 + payload.count)) + Array(type.utf8) + payload
    }

    private func ftyp() -> [UInt8] {
        box("ftyp", Array("isom\u{0}\u{0}\u{2}\u{0}isommp41".utf8))
    }

    private func mvhdBox(timescale: Int) -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: 100)
        put32(&buffer, offset: 12, value: Int32(timescale))
        put32(&buffer, offset: 16, value: Int32(timescale))
        return box("mvhd", buffer)
    }

    private func videoTrak(
        mediaTimescale: Int,
        mediaDuration: Int,
        codec: String,
        width: Int,
        height: Int,
        elst: [UInt8]?,
        stts: [UInt8]
    ) -> [UInt8] {
        var sampleEntry = [UInt8](repeating: 0, count: 78)
        put16(&sampleEntry, offset: 24, value: Int32(width))
        put16(&sampleEntry, offset: 26, value: Int32(height))
        let stsd = box("stsd", be32(0) + be32(1), box(codec, sampleEntry))
        var mdhd = [UInt8](repeating: 0, count: 24)
        put32(&mdhd, offset: 12, value: Int32(mediaTimescale))
        put32(&mdhd, offset: 16, value: Int32(mediaDuration))
        var hdlr = [UInt8](repeating: 0, count: 24)
        putASCII(&hdlr, offset: 8, "vide")
        var tkhd = [UInt8](repeating: 0, count: 84)
        let fixed: Int32 = 0x0001_0000
        for (i, v) in [fixed, 0, 0, 0, fixed].enumerated() {
            put32(&tkhd, offset: 40 + i * 4, value: v)
        }
        var children: [[UInt8]] = [box("tkhd", tkhd)]
        if let elst { children.append(box("edts", elst)) }
        children.append(box("mdia", box("mdhd", mdhd), box("hdlr", hdlr), box("minf", box("stbl", stsd, stts))))
        return box("trak", children.flatMap { $0 })
    }

    private func audioTrakWithStts(sampleCount: Int, delta: Int) -> [UInt8] {
        var hdlr = [UInt8](repeating: 0, count: 24)
        putASCII(&hdlr, offset: 8, "soun")
        return box("trak", box("mdia", box("hdlr", hdlr), box("minf", box("stbl", sttsBox((sampleCount, delta))))))
    }

    private func elstBox(entries: [(segmentDuration: Int, mediaTime: Int)]) -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: 8 + entries.count * 12)
        put32(&payload, offset: 4, value: Int32(entries.count))
        for (i, entry) in entries.enumerated() {
            let base = 8 + i * 12
            put32(&payload, offset: base, value: Int32(entry.segmentDuration))
            put32(&payload, offset: base + 4, value: Int32(entry.mediaTime))
            put16(&payload, offset: base + 8, value: 1)
            put16(&payload, offset: base + 10, value: 0)
        }
        return box("elst", payload)
    }

    private func sttsBox(_ pairs: (Int, Int)...) -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: 8 + pairs.count * 8)
        put32(&payload, offset: 4, value: Int32(pairs.count))
        for (i, pair) in pairs.enumerated() {
            put32(&payload, offset: 8 + i * 8, value: Int32(pair.0))
            put32(&payload, offset: 12 + i * 8, value: Int32(pair.1))
        }
        return box("stts", payload)
    }

    private func bigEndian32(_ value: Int32) -> [UInt8] {
        let u = UInt32(bitPattern: value)
        return [UInt8((u >> 24) & 0xFF), UInt8((u >> 16) & 0xFF), UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)]
    }

    private func be32(_ value: Int32) -> [UInt8] { bigEndian32(value) }

    private func put32(_ buffer: inout [UInt8], offset: Int, value: Int32) {
        let bytes = bigEndian32(value)
        for i in 0..<4 { buffer[offset + i] = bytes[i] }
    }

    private func put16(_ buffer: inout [UInt8], offset: Int, value: Int32) {
        let u = UInt16(truncatingIfNeeded: value)
        buffer[offset] = UInt8((u >> 8) & 0xFF)
        buffer[offset + 1] = UInt8(u & 0xFF)
    }

    private func putASCII(_ buffer: inout [UInt8], offset: Int, _ text: String) {
        for (i, b) in text.utf8.enumerated() { buffer[offset + i] = b }
    }
}
