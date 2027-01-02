import XCTest
@testable import OpenJumpCore

/// Slice 8D: FVP store CRUD, idempotency, owner conflicts, Apple backup
/// round-trip and Android FVP import accounting.
final class FvpStoreTests: XCTestCase {
    private func temporaryURL(_ label: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-\(label)-\(UUID().uuidString).sqlite")
    }

    private func makeAssessment(ownerID: UUID, sessionKey: String = "fvp-test-1") throws -> SavedFvpAssessment {
        let attempt = { (h: Double) in
            FvpAttemptDraft(heightM: h, method: .flightTimeVideo, sourceFps: 240, flightTimeS: 0.6)
        }
        let series = FvpSeriesInput(
            fvpProtocol: .sj, bodyMassKg: 80, pushOffMode: .common, commonPushOffM: 0.40,
            conditions: [
                FvpConditionDraft(conditionKey: "load-0", addedLoadKg: 0, attempts: [attempt(0.40)]),
                FvpConditionDraft(conditionKey: "load-20", addedLoadKg: 20, attempts: [attempt(0.32)]),
                FvpConditionDraft(conditionKey: "load-40", addedLoadKg: 40, attempts: [attempt(0.26)]),
                FvpConditionDraft(conditionKey: "load-60", addedLoadKg: 60, attempts: [attempt(0.20)]),
            ]
        )
        let inputs = try XCTUnwrap(series.selectedConditionInputs())
        let result = try fvpEvaluate(evaluationID: "t", fvpProtocol: .sj, bodyMassKg: 80,
                                     points: try inputs.map { try $0.toPoint() })
        return try SavedFvpAssessment.make(
            sessionKey: sessionKey, ownerID: ownerID, series: series, result: result,
            bodyMassSource: .profile, pushOffSource: .measured
        )
    }

    func testSaveLoadRoundTripAndListing() async throws {
        let url = temporaryURL("fvpstore"); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        let assessment = try makeAssessment(ownerID: athlete.id)
        let saved = try await store.saveFvpAssessment(assessment)
        XCTAssertEqual(saved.id, assessment.id)
        let loaded = try await store.fvpAssessment(id: assessment.id)
        XCTAssertEqual(loaded.sessionKey, "fvp-test-1")
        XCTAssertEqual(loaded.ownerID, athlete.id)
        XCTAssertEqual(loaded.fvpProtocol, .sj)
        XCTAssertEqual(loaded.conditions.count, 4)
        XCTAssertEqual(loaded.conditions[1].attempts.first?.heightM ?? -1, 0.32, accuracy: 1e-12)
        XCTAssertEqual(loaded.f0N, assessment.f0N, accuracy: 1e-9)
        XCTAssertEqual(loaded.warnings, assessment.warnings)
        let list = try await store.fvpAssessments(ownerID: athlete.id)
        XCTAssertEqual(list.count, 1)
        let none = try await store.fvpAssessments(ownerID: UUID())
        XCTAssertTrue(none.isEmpty)
    }

    func testSaveIdempotentBySessionKeyAndOwnerConflict() async throws {
        let url = temporaryURL("fvpstore"); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let bob = try await store.createAthlete(name: "Bob")
        let first = try makeAssessment(ownerID: ana.id)
        _ = try await store.saveFvpAssessment(first)
        let again = try await store.saveFvpAssessment(first)
        XCTAssertEqual(again.id, first.id)
        let anaList = try await store.fvpAssessments(ownerID: ana.id)
        XCTAssertEqual(anaList.count, 1)
        let conflict = try makeAssessment(ownerID: bob.id)
        // Same sessionKey, different owner -> ownerConflict.
        let conflicting = SavedFvpAssessment(
            id: UUID(), sessionKey: "fvp-test-1", ownerID: bob.id, fvpProtocol: conflict.fvpProtocol,
            recordedAt: conflict.recordedAt, bodyMassKg: conflict.bodyMassKg,
            bodyMassSource: conflict.bodyMassSource, pushOffMode: conflict.pushOffMode,
            pushOffM: conflict.pushOffM, pushOffSource: conflict.pushOffSource,
            notes: conflict.notes, f0N: conflict.f0N, slopeFv: conflict.slopeFv,
            sfvNsPerM: conflict.sfvNsPerM, v0Mps: conflict.v0Mps, pmaxW: conflict.pmaxW,
            r2: conflict.r2, conditionCount: conflict.conditionCount, vMinMps: conflict.vMinMps,
            vMaxMps: conflict.vMaxMps, fMinN: conflict.fMinN, fMaxN: conflict.fMaxN,
            f0RelNPerKg: conflict.f0RelNPerKg, pmaxRelWPerKg: conflict.pmaxRelWPerKg,
            warnings: conflict.warnings, conditions: conflict.conditions
        )
        do {
            _ = try await store.saveFvpAssessment(conflicting)
            XCTFail("expected ownerConflict")
        } catch let error as StoreError {
            XCTAssertEqual(error, .ownerConflict)
        }
        let bobList = try await store.fvpAssessments(ownerID: bob.id)
        XCTAssertEqual(bobList.count, 0)
    }

    func testSaveRejectsSlopeMismatchAndMissingOwner() async throws {
        let url = temporaryURL("fvpstore"); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        let valid = try makeAssessment(ownerID: athlete.id)
        let broken = SavedFvpAssessment(
            id: UUID(), sessionKey: "fvp-broken", ownerID: athlete.id, fvpProtocol: valid.fvpProtocol,
            recordedAt: valid.recordedAt, bodyMassKg: valid.bodyMassKg,
            bodyMassSource: valid.bodyMassSource, pushOffMode: valid.pushOffMode,
            pushOffM: valid.pushOffM, pushOffSource: valid.pushOffSource, notes: valid.notes,
            f0N: valid.f0N, slopeFv: valid.slopeFv, sfvNsPerM: valid.sfvNsPerM + 1,
            v0Mps: valid.v0Mps, pmaxW: valid.pmaxW, r2: valid.r2, conditionCount: valid.conditionCount,
            vMinMps: valid.vMinMps, vMaxMps: valid.vMaxMps, fMinN: valid.fMinN, fMaxN: valid.fMaxN,
            f0RelNPerKg: valid.f0RelNPerKg, pmaxRelWPerKg: valid.pmaxRelWPerKg,
            warnings: valid.warnings, conditions: valid.conditions
        )
        do {
            _ = try await store.saveFvpAssessment(broken)
            XCTFail("expected FvpInputError for slope mismatch")
        } catch {
            XCTAssertTrue(error is FvpInputError, "\(error)")
        }
        // Unknown owner -> inactiveOwner.
        let ghost = try makeAssessment(ownerID: UUID())
        do {
            _ = try await store.saveFvpAssessment(ghost)
            XCTFail("expected inactiveOwner")
        } catch let error as StoreError {
            XCTAssertEqual(error, .inactiveOwner)
        }
    }

    func testDeleteCascadesAndNotFound() async throws {
        let url = temporaryURL("fvpstore"); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        let assessment = try makeAssessment(ownerID: athlete.id)
        _ = try await store.saveFvpAssessment(assessment)
        try await store.deleteFvpAssessment(id: assessment.id)
        do {
            _ = try await store.fvpAssessment(id: assessment.id)
            XCTFail("expected notFound after delete")
        } catch {
            XCTAssertEqual(error as? StoreError, .notFound)
        }
        do {
            try await store.deleteFvpAssessment(id: assessment.id)
            XCTFail("expected notFound on second delete")
        } catch {
            XCTAssertEqual(error as? StoreError, .notFound)
        }
    }

    func testAppleBackupRoundTripIncludesFvp() async throws {
        let urlA = temporaryURL("fvpa"); defer { try? FileManager.default.removeItem(at: urlA) }
        let storeA = try SQLiteStore(databaseURL: urlA)
        let athlete = try await storeA.createAthlete(name: "Ana")
        let assessment = try makeAssessment(ownerID: athlete.id)
        _ = try await storeA.saveFvpAssessment(assessment)
        let exported = try await storeA.exportData(format: .jsonBackup)
        let json = String(decoding: exported.data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"fvpAssessments\""))
        XCTAssertTrue(json.contains("\"fvp-test-1\""))

        let urlB = temporaryURL("fvpB"); defer { try? FileManager.default.removeItem(at: urlB) }
        let storeB = try SQLiteStore(databaseURL: urlB)
        let report = try await storeB.restoreAppleBackup(from: exported.data)
        XCTAssertEqual(report.fvpAssessmentsImported, 1)
        let restored = try await storeB.fvpAssessment(id: assessment.id)
        XCTAssertEqual(restored.sessionKey, "fvp-test-1")
        XCTAssertEqual(restored.conditions.count, 4)
        XCTAssertEqual(restored.f0N, assessment.f0N, accuracy: 1e-9)
        XCTAssertEqual(restored.warnings, assessment.warnings)
    }

    func testAndroidImportFvpCountsValidAndSkipsInvalid() async throws {
        let url = temporaryURL("fvpandroid"); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let doc = """
        {"contract":"openjump-manual-backup","formatVersion":1,"sourceRoomSchemaVersion":17,"createdAtEpochMillis":1700000000000,
        "tables":{
          "athletes":[{"id":7,"displayName":"Ana","notes":null,"createdAt":1700000000000,"updatedAt":1700000000000,"archivedAt":null,"avatarKey":null,"weightKg":70.0,"heightCm":180.0}],
          "athleteGroups":[],"athleteGroupCrossRef":[],"testingSessions":[],
          "assessments":[],"attempts":[],"attemptEvents":[],"attemptMetrics":[],"attemptCalibrations":[],"attemptSpatialMarks":[],
          "encoderSessions":[],
          "fvpAssessments":[
            {"id":5,"sessionKey":"android-fvp-ok","athleteId":7,"testingSessionId":null,"protocolId":"SJ","dateTime":1700000000000,"bodyMassKg":70.0,"bodyMassSource":"PROFILE","pushOffMode":"COMMON","pushOffM":0.4,"pushOffSource":"MEASURED","pushOffLandmark":null,"pushOffLandmarkHeightCm":null,"pushOffProtocol":null,"pushOffMeasuredAt":null,"pushOffCrouchCm":null,"pushOffExtendedCm":null,"sourceFps":240.0,"algorithmVersion":"fvp-poc-1.0","methodVersion":"fvp-app-1.0","notes":null,"f0N":2500.0,"slopeFv":-800.0,"sfvNsPerM":800.0,"v0Mps":3.125,"pmaxW":1953.125,"r2":0.99,"conditionCount":2,"vMinMps":1.0,"vMaxMps":2.0,"fMinN":900.0,"fMaxN":1700.0,"f0RelNPerKg":35.7,"pmaxRelWPerKg":27.9,"warningsCsv":"","acquiredAt":null,"acquisitionContextKind":"UNKNOWN","acquisitionContextKey":null,"bodyMassMeasurement":"UNKNOWN","bodyMassMeasuredAt":null},
            {"id":6,"sessionKey":"android-fvp-bad-owner","athleteId":999,"testingSessionId":null,"protocolId":"SJ","dateTime":1700000000000,"bodyMassKg":70.0,"bodyMassSource":"PROFILE","pushOffMode":"COMMON","pushOffM":0.4,"pushOffSource":"MEASURED","pushOffLandmark":null,"pushOffLandmarkHeightCm":null,"pushOffProtocol":null,"pushOffMeasuredAt":null,"pushOffCrouchCm":null,"pushOffExtendedCm":null,"sourceFps":null,"algorithmVersion":"fvp-poc-1.0","methodVersion":"fvp-app-1.0","notes":null,"f0N":2500.0,"slopeFv":-800.0,"sfvNsPerM":800.0,"v0Mps":3.125,"pmaxW":1953.125,"r2":0.99,"conditionCount":2,"vMinMps":1.0,"vMaxMps":2.0,"fMinN":900.0,"fMaxN":1700.0,"f0RelNPerKg":35.7,"pmaxRelWPerKg":27.9,"warningsCsv":"","acquiredAt":null,"acquisitionContextKind":"UNKNOWN","acquisitionContextKey":null,"bodyMassMeasurement":"UNKNOWN","bodyMassMeasuredAt":null}
          ],
          "fvpConditions":[
            {"id":51,"assessmentId":5,"ordinal":0,"conditionKey":"load-0","addedLoadKg":0.0,"totalMassKg":70.0,"pushOffM":0.4,"selectedHeightM":0.45,"selectedAttemptOrdinal":0,"addedLoadSource":"NOMINAL","addedLoadMeasuredAt":null},
            {"id":52,"assessmentId":5,"ordinal":1,"conditionKey":"load-20","addedLoadKg":20.0,"totalMassKg":90.0,"pushOffM":0.4,"selectedHeightM":0.35,"selectedAttemptOrdinal":0,"addedLoadSource":"WEIGHED","addedLoadMeasuredAt":null},
            {"id":61,"assessmentId":6,"ordinal":0,"conditionKey":"load-0","addedLoadKg":0.0,"totalMassKg":70.0,"pushOffM":0.4,"selectedHeightM":0.45,"selectedAttemptOrdinal":0},
            {"id":62,"assessmentId":6,"ordinal":1,"conditionKey":"load-20","addedLoadKg":20.0,"totalMassKg":90.0,"pushOffM":0.4,"selectedHeightM":0.35,"selectedAttemptOrdinal":0}
          ],
          "fvpAttempts":[
            {"id":511,"conditionId":51,"ordinal":0,"heightM":0.45,"method":"FLIGHT_TIME_VIDEO","flightTimeS":0.61,"sourceFps":240.0,"sourceAssessmentId":null,"sourceAttemptOrdinal":null,"sourceProtocolId":null,"valid":true,"exclusionReason":null,"notes":null},
            {"id":521,"conditionId":52,"ordinal":0,"heightM":0.35,"method":"MANUAL","flightTimeS":null,"sourceFps":null,"sourceAssessmentId":null,"sourceAttemptOrdinal":null,"sourceProtocolId":null,"valid":true,"exclusionReason":null,"notes":null}
          ],
          "angleAnalyses":[],"mobilityEvaluations":[]
        }}
        """
        let report = try await store.importAndroidBackup(from: Data(doc.utf8))
        XCTAssertEqual(report.fvpAssessmentsImported, 1)
        XCTAssertEqual(report.skippedFvpAssessments, 1)
        let all = try await store.fvpAssessments()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.sessionKey, "android-fvp-ok")
        let expectedOwner = AndroidBackupImporter.deterministicUUID(entity: "athlete", id: 7)
        XCTAssertEqual(all.first?.ownerID, expectedOwner)
        XCTAssertEqual(all.first?.conditions.count, 2)
        // Merge idempotency: importing again imports nothing new.
        let again = try await store.importAndroidBackup(from: Data(doc.utf8))
        XCTAssertEqual(again.fvpAssessmentsImported, 0)
        let recount = try await store.fvpAssessments()
        XCTAssertEqual(recount.count, 1)
    }

    func testGroupFilterFetchesGroupRowsBeforeLimit() async throws {
        let url = temporaryURL("fvpgroup"); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let bob = try await store.createAthlete(name: "Bob")
        let group = try await store.createGroup(name: "Sprinters", memberIDs: [ana.id])
        _ = try await store.saveFvpAssessment(try makeAssessment(ownerID: ana.id, sessionKey: "ana-fvp"))
        _ = try await store.saveFvpAssessment(try makeAssessment(ownerID: bob.id, sessionKey: "bob-fvp-1"))
        _ = try await store.saveFvpAssessment(try makeAssessment(ownerID: bob.id, sessionKey: "bob-fvp-2"))

        let grouped = try await store.fvpAssessments(limit: 1, groupID: group.id)
        XCTAssertEqual(grouped.map(\.sessionKey), ["ana-fvp"], "group predicate applies before LIMIT")
        let otherOwner = try await store.fvpAssessments(ownerID: bob.id, groupID: group.id)
        XCTAssertTrue(otherOwner.isEmpty)
        let all = try await store.fvpAssessments(limit: 10)
        XCTAssertEqual(Set(all.map(\.sessionKey)), ["ana-fvp", "bob-fvp-1", "bob-fvp-2"])
    }
}
