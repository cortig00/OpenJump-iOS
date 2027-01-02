import XCTest
@testable import OpenJumpCore

/// Slice 9E: encoder store CRUD, idempotency, owner conflicts, trace
/// round-trip, Apple backup section and Android encoder import.
final class EncoderStoreTests: XCTestCase {
    private func temporaryURL(_ label: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-\(label)-\(UUID().uuidString).sqlite")
    }

    private func makeSession(ownerID: UUID, sessionKey: String = "encoder-test-1") -> SavedEncoderSession {
        SavedEncoderSession(
            sessionKey: sessionKey, ownerID: ownerID, exercise: .squat, loadKg: 60,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            sourceKind: "FILES", timingMode: .realTime, slowMotionFactor: 1.0,
            calibrationFrameIndex: 0,
            calibrationPointA: TrackingPoint(x: 0, y: 200),
            calibrationPointB: TrackingPoint(x: 100, y: 200),
            referenceLengthM: 0.1, metersPerPixel: 0.001,
            analysisVersion: 1,
            repetitions: [
                SavedEncoderRepetition(
                    ordinal: 0, startSample: 0, endSample: 59,
                    eccentricPhase: MovementPhase(direction: .down, startSample: 0, endSample: 29),
                    concentricPhase: MovementPhase(direction: .up, startSample: 30, endSample: 59),
                    quality: .valid, reasons: [],
                    metrics: [
                        SavedEncoderMetric(key: .mcv, value: 0.08, unit: .meterPerSecond, validity: .valid),
                        SavedEncoderMetric(key: .rom, value: 0.04, unit: .meter, validity: .valid),
                    ]
                ),
                SavedEncoderRepetition(
                    ordinal: 1, startSample: 60, endSample: 119,
                    eccentricPhase: MovementPhase(direction: .down, startSample: 60, endSample: 89),
                    concentricPhase: MovementPhase(direction: .up, startSample: 90, endSample: 119),
                    quality: .valid, reasons: [],
                    metrics: [
                        SavedEncoderMetric(key: .mcv, value: 0.072, unit: .meterPerSecond, validity: .valid),
                    ]
                ),
            ],
            bestMcv: 0.08, setVelocityLoss: 10.0, notes: "test",
            trace: (0..<120).map { i in
                SavedEncoderSample(
                    ordinal: i, frameIndex: i, sourcePtsUs: Int64(i) * 16667,
                    physicalTimeUs: Int64(i) * 16667,
                    rawPixelX: 100, rawPixelY: 200,
                    rawMetricX: 0, rawMetricY: 0,
                    smoothedMetricX: 0, smoothedMetricY: Double(i) * 0.0001,
                    velocityXMps: 0, velocityYMps: (i % 60) < 30 ? -0.08 : 0.08,
                    confidence: 0.95, trackingStatus: "TRACKING",
                    observationKind: "MEASURED", fitResidualM: 0.001,
                    gapBeforeUs: i == 0 ? nil : 16667
                )
            }
        )
    }

    func testSaveLoadRoundTripIncludingTrace() async throws {
        let url = temporaryURL("encstore"); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        let session = makeSession(ownerID: athlete.id)
        let saved = try await store.saveEncoderSession(session)
        XCTAssertEqual(saved.id, session.id)
        let loaded = try await store.encoderSession(id: session.id)
        XCTAssertEqual(loaded.sessionKey, "encoder-test-1")
        XCTAssertEqual(loaded.ownerID, athlete.id)
        XCTAssertEqual(loaded.exercise, .squat)
        XCTAssertEqual(loaded.loadKg, 60, accuracy: 1e-12)
        XCTAssertEqual(loaded.repetitions.count, 2)
        XCTAssertEqual(loaded.repetitions[0].metrics.first?.key, .mcv)
        XCTAssertEqual(loaded.repetitions[0].metrics.first?.value ?? -1, 0.08, accuracy: 1e-12)
        XCTAssertEqual(loaded.bestMcv ?? -1, 0.08, accuracy: 1e-12)
        XCTAssertEqual(loaded.setVelocityLoss ?? -1, 10.0, accuracy: 1e-12)
        XCTAssertEqual(loaded.trace.count, 120)
        XCTAssertEqual(loaded.trace[60].ordinal, 60)
        XCTAssertEqual(loaded.trace[60].velocityYMps ?? 99, -0.08, accuracy: 1e-12)
        let list = try await store.encoderSessions(ownerID: athlete.id, exercise: .squat)
        XCTAssertEqual(list.count, 1)
        let none = try await store.encoderSessions(ownerID: athlete.id, exercise: .benchPress)
        XCTAssertTrue(none.isEmpty)
    }

    func testSavedSessionRebuildsReadOnlyAnalysisForHistoryAndShare() {
        let session = makeSession(ownerID: UUID())
        let analysis = session.makeAnalysis()
        XCTAssertEqual(analysis?.setup.exercise, .squat)
        XCTAssertEqual(analysis?.setup.loadKg, 60)
        XCTAssertEqual(analysis?.repetitions.count, 2)
        XCTAssertEqual(analysis?.samples.count, 120)
        XCTAssertEqual(analysis?.samples.first?.frameIndex, 0)
        XCTAssertNil(analysis?.effectiveFps)
        XCTAssertEqual(analysis?.calibration.metersPerPixel ?? 0, 0.001, accuracy: 1e-12)
    }

    func testIdempotentBySessionKeyAndOwnerConflict() async throws {
        let url = temporaryURL("encstore"); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let bob = try await store.createAthlete(name: "Bob")
        let first = makeSession(ownerID: ana.id)
        _ = try await store.saveEncoderSession(first)
        let again = try await store.saveEncoderSession(first)
        XCTAssertEqual(again.id, first.id)
        let anaList = try await store.encoderSessions(ownerID: ana.id)
        XCTAssertEqual(anaList.count, 1)
        let conflict = makeSession(ownerID: bob.id)
        do {
            _ = try await store.saveEncoderSession(conflict)
            XCTFail("expected ownerConflict")
        } catch let error as StoreError {
            XCTAssertEqual(error, .ownerConflict)
        }
    }

    func testDeleteCascades() async throws {
        let url = temporaryURL("encstore"); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        let session = makeSession(ownerID: athlete.id)
        _ = try await store.saveEncoderSession(session)
        try await store.deleteEncoderSession(id: session.id)
        do {
            _ = try await store.encoderSession(id: session.id)
            XCTFail("expected notFound")
        } catch {
            XCTAssertEqual(error as? StoreError, .notFound)
        }
        do {
            try await store.deleteEncoderSession(id: session.id)
            XCTFail("expected notFound on second delete")
        } catch {
            XCTAssertEqual(error as? StoreError, .notFound)
        }
    }

    func testAppleBackupRoundTripIncludesEncoder() async throws {
        let urlA = temporaryURL("enca"); defer { try? FileManager.default.removeItem(at: urlA) }
        let storeA = try SQLiteStore(databaseURL: urlA)
        let athlete = try await storeA.createAthlete(name: "Ana")
        let session = makeSession(ownerID: athlete.id)
        _ = try await storeA.saveEncoderSession(session)
        let exported = try await storeA.exportData(format: .jsonBackup)
        let json = String(decoding: exported.data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"encoderSessions\""))
        XCTAssertTrue(json.contains("\"encoder-test-1\""))

        let urlB = temporaryURL("encB"); defer { try? FileManager.default.removeItem(at: urlB) }
        let storeB = try SQLiteStore(databaseURL: urlB)
        let report = try await storeB.restoreAppleBackup(from: exported.data)
        XCTAssertEqual(report.encoderSessionsImported, 1)
        let restored = try await storeB.encoderSession(id: session.id)
        XCTAssertEqual(restored.sessionKey, "encoder-test-1")
        XCTAssertEqual(restored.repetitions.count, 2)
        XCTAssertEqual(restored.trace.count, 120)
        XCTAssertEqual(restored.bestMcv ?? -1, 0.08, accuracy: 1e-12)
    }

    func testAndroidImportEncoderValidAndSkipped() async throws {
        let url = temporaryURL("encandroid"); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let doc = """
        {"contract":"openjump-manual-backup","formatVersion":1,"sourceRoomSchemaVersion":17,"createdAtEpochMillis":1700000000000,
        "tables":{
          "athletes":[{"id":7,"displayName":"Ana","notes":null,"createdAt":1700000000000,"updatedAt":1700000000000,"archivedAt":null,"avatarKey":null,"weightKg":70.0,"heightCm":180.0}],
          "athleteGroups":[],"athleteGroupCrossRef":[],"testingSessions":[],
          "assessments":[],"attempts":[],"attemptEvents":[],"attemptMetrics":[],"attemptCalibrations":[],"attemptSpatialMarks":[],
          "encoderSessions":[
            {"id":9,"sessionKey":"android-enc-ok","athleteId":7,"testingSessionId":null,"exercise":"SQUAT","loadKg":60.0,"dateTime":1700000100000,"source":"FILES","observedFps":240.0,"nominalFps":240.0,"captureFps":null,"timingMode":"REAL_TIME","slowMotionFactor":1.0,"calibrationFrameIndex":0,"calibrationAX":0.0,"calibrationAY":200.0,"calibrationBX":100.0,"calibrationBY":200.0,"referenceLengthM":0.1,"metersPerPixel":0.001,"analysisVersion":1,"minimumVelocityMps":0.04,"noiseMultiplier":4.0,"exitRatio":0.5,"minimumDirectionHoldUs":50000,"stationaryDurationUs":300000,"pauseDurationUs":150000,"minimumPhaseDurationUs":150000,"minimumPhaseDisplacementM":0.02,"romOutlierFraction":0.2,"minimumMedianConfidence":0.5,"maximumUncertainFraction":0.15,"smoothingWindowSamples":11,"velocityEnterMps":0.08,"velocityExitMps":0.04,"totalRepetitions":1,"validRepetitions":1,"bestMcv":0.08,"setVelocityLoss":null,"notes":null},
            {"id":10,"sessionKey":"android-enc-bad","athleteId":999,"testingSessionId":null,"exercise":"SQUAT","loadKg":60.0,"dateTime":1700000100000,"source":"FILES","observedFps":null,"nominalFps":null,"captureFps":null,"timingMode":"REAL_TIME","slowMotionFactor":1.0,"calibrationFrameIndex":0,"calibrationAX":0.0,"calibrationAY":200.0,"calibrationBX":100.0,"calibrationBY":200.0,"referenceLengthM":0.1,"metersPerPixel":0.001,"analysisVersion":1,"minimumVelocityMps":0.04,"noiseMultiplier":4.0,"exitRatio":0.5,"minimumDirectionHoldUs":50000,"stationaryDurationUs":300000,"pauseDurationUs":150000,"minimumPhaseDurationUs":150000,"minimumPhaseDisplacementM":0.02,"romOutlierFraction":0.2,"minimumMedianConfidence":0.5,"maximumUncertainFraction":0.15,"smoothingWindowSamples":11,"velocityEnterMps":null,"velocityExitMps":null,"totalRepetitions":0,"validRepetitions":0,"bestMcv":null,"setVelocityLoss":null,"notes":null}
          ],
          "encoderSamples":[
            {"sessionId":9,"ordinal":0,"frameIndex":0,"sourcePtsUs":0,"physicalTimeUs":0,"rawPixelX":100.0,"rawPixelY":200.0,"rawMetricX":0.0,"rawMetricY":0.0,"smoothedMetricX":0.0,"smoothedMetricY":0.0,"velocityXMps":0.0,"velocityYMps":0.0,"confidence":0.9,"trackingStatus":"TRACKING","observationKind":"MEASURED","fitResidualM":0.001,"gapBeforeUs":null}
          ],
          "encoderRepetitions":[
            {"id":91,"sessionId":9,"ordinal":0,"startSample":0,"endSample":59,"eccentricStartSample":0,"eccentricEndSample":29,"concentricStartSample":30,"concentricEndSample":59,"quality":"VALID","reasons":""}
          ],
          "encoderRepMetrics":[
            {"repetitionId":91,"key":"MCV","value":0.08,"unit":"METER_PER_SECOND","validity":"VALID","reason":null}
          ],
          "fvpAssessments":[],"fvpConditions":[],"fvpAttempts":[],
          "angleAnalyses":[],"mobilityEvaluations":[]
        }}
        """
        let report = try await store.importAndroidBackup(from: Data(doc.utf8))
        XCTAssertEqual(report.encoderSessionsImported, 1)
        XCTAssertEqual(report.skippedEncoderSessions, 1)
        let all = try await store.encoderSessions()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.sessionKey, "android-enc-ok")
        XCTAssertEqual(all.first?.repetitions.count, 1)
        XCTAssertEqual(all.first?.trace.count, 1)
        XCTAssertEqual(all.first?.ownerID, AndroidBackupImporter.deterministicUUID(entity: "athlete", id: 7))
        let again = try await store.importAndroidBackup(from: Data(doc.utf8))
        XCTAssertEqual(again.encoderSessionsImported, 0)
        let recount = try await store.encoderSessions()
        XCTAssertEqual(recount.count, 1)
    }

    func testUpdateLoadNotesAndReplaceRepetitions() async throws {
        let url = temporaryURL("encstore-edit"); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        let session = makeSession(ownerID: athlete.id, sessionKey: "encoder-edit-1")
        _ = try await store.saveEncoderSession(session)

        try await store.updateEncoderSessionLoadAndNotes(id: session.id, loadKg: 72.5, notes: "Strong set")
        let updated = try await store.encoderSession(id: session.id)
        XCTAssertEqual(updated.loadKg, 72.5, accuracy: 1e-9)
        XCTAssertEqual(updated.notes, "Strong set")

        let kept = [
            SavedEncoderRepetition(
                ordinal: 0, startSample: 0, endSample: 59,
                eccentricPhase: MovementPhase(direction: .down, startSample: 0, endSample: 29),
                concentricPhase: MovementPhase(direction: .up, startSample: 30, endSample: 59),
                quality: .valid, reasons: [],
                metrics: [
                    SavedEncoderMetric(key: .mcv, value: 0.09, unit: .meterPerSecond, validity: .valid),
                ]
            ),
        ]
        try await store.replaceEncoderSessionRepetitions(
            id: session.id, repetitions: kept, bestMcv: 0.09, setVelocityLoss: nil
        )
        let afterReplace = try await store.encoderSession(id: session.id)
        XCTAssertEqual(afterReplace.totalRepetitions, 1)
        XCTAssertEqual(afterReplace.validRepetitions, 1)
        XCTAssertEqual(afterReplace.bestMcv ?? -1, 0.09, accuracy: 1e-9)
        XCTAssertNil(afterReplace.setVelocityLoss)
        XCTAssertEqual(afterReplace.repetitions.count, 1)
        XCTAssertEqual(afterReplace.repetitions[0].metrics.first?.value ?? -1, 0.09, accuracy: 1e-9)
    }

    func testGroupFilterFetchesGroupRowsBeforeLimit() async throws {
        let url = temporaryURL("encgroup"); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let bob = try await store.createAthlete(name: "Bob")
        let group = try await store.createGroup(name: "Sprinters", memberIDs: [ana.id])
        _ = try await store.saveEncoderSession(makeSession(ownerID: ana.id, sessionKey: "ana-1"))
        _ = try await store.saveEncoderSession(makeSession(ownerID: bob.id, sessionKey: "bob-1"))
        _ = try await store.saveEncoderSession(makeSession(ownerID: bob.id, sessionKey: "bob-2"))

        let grouped = try await store.encoderSessions(limit: 1, groupID: group.id)
        XCTAssertEqual(grouped.map(\.sessionKey), ["ana-1"], "group predicate applies before LIMIT")
        let otherOwner = try await store.encoderSessions(ownerID: bob.id, groupID: group.id)
        XCTAssertTrue(otherOwner.isEmpty)
        let ungrouped = try await store.encoderSessions(limit: 10)
        XCTAssertEqual(Set(ungrouped.map(\.sessionKey)), ["ana-1", "bob-1", "bob-2"])
    }

    func testEncoderSessionsDateBoundsApplyBeforeLimit() async throws {
        let url = temporaryURL("encdate"); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        for (key, seconds) in [("e100", 100.0), ("e200", 200.0), ("e300", 300.0), ("e400", 400.0)] {
            let session = SavedEncoderSession(
                sessionKey: key, ownerID: athlete.id, exercise: .squat, loadKg: 60,
                recordedAt: Date(timeIntervalSince1970: seconds), timingMode: .realTime,
                repetitions: []
            )
            _ = try await store.saveEncoderSession(session)
        }
        let all = try await store.encoderSessions(ownerID: athlete.id, limit: 10)
        XCTAssertEqual(all.map(\.sessionKey), ["e400", "e300", "e200", "e100"])
        // from inclusive, before exclusive
        let window = try await store.encoderSessions(
            ownerID: athlete.id, limit: 10,
            from: Date(timeIntervalSince1970: 200), before: Date(timeIntervalSince1970: 400)
        )
        XCTAssertEqual(window.map(\.sessionKey), ["e300", "e200"])
        // Date bounds apply in SQL before LIMIT: the newer e400 is excluded so
        // it cannot crowd out the window's newest row.
        let limited = try await store.encoderSessions(
            ownerID: athlete.id, limit: 1,
            from: Date(timeIntervalSince1970: 100), before: Date(timeIntervalSince1970: 400)
        )
        XCTAssertEqual(limited.map(\.sessionKey), ["e300"])
        let emptyWindow = try await store.encoderSessions(
            ownerID: athlete.id, limit: 10,
            from: Date(timeIntervalSince1970: 500), before: Date(timeIntervalSince1970: 600)
        )
        XCTAssertTrue(emptyWindow.isEmpty)
        // Bounds combine with exercise/group filters.
        let grupo = try await store.createGroup(name: "G", memberIDs: [athlete.id])
        let grouped = try await store.encoderSessions(
            ownerID: athlete.id, exercise: .squat, limit: 10, groupID: grupo.id,
            from: Date(timeIntervalSince1970: 300), before: Date(timeIntervalSince1970: 500)
        )
        XCTAssertEqual(grouped.map(\.sessionKey), ["e400", "e300"])
        let otherExercise = try await store.encoderSessions(
            ownerID: athlete.id, exercise: .benchPress, limit: 10,
            from: Date(timeIntervalSince1970: 300), before: Date(timeIntervalSince1970: 500)
        )
        XCTAssertTrue(otherExercise.isEmpty)
    }

    func testIncludeTracesFlagSkipsTraceBlobWhilePreservingRepsAndMetrics() async throws {
        let url = temporaryURL("enc-trace-opt"); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        let s1 = try await store.saveEncoderSession(makeSession(ownerID: athlete.id, sessionKey: "trace-opt-1"))
        let light = try await store.encoderSessions(ownerID: athlete.id, limit: 10, includeTraces: false)
        XCTAssertEqual(light.count, 1)
        XCTAssertTrue(light[0].trace.isEmpty)
        XCTAssertEqual(light[0].repetitions.count, 2)
        XCTAssertEqual(light[0].repetitions[0].metrics.first?.key, .mcv)
        XCTAssertEqual(light[0].repetitions[0].metrics.first?.value ?? -1, 0.08, accuracy: 1e-12)

        let fullList = try await store.encoderSessions(ownerID: athlete.id, limit: 10, includeTraces: true)
        XCTAssertEqual(fullList[0].trace.count, 120)
        let single = try await store.encoderSession(id: s1.id)
        XCTAssertEqual(single, fullList[0])
    }
}
