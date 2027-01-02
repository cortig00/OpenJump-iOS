import XCTest
@testable import OpenJumpCore

final class AthleteReportSnapshotTests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-report-\(UUID().uuidString).sqlite")
    }

    private func makeAngle(ownerID: UUID, at date: Date) throws -> SavedAngleAnalysis {
        let frame = try SavedAngleFrame(
            id: UUID(), ordinal: 0, assignedFrameIndex: 10, reportedFrameIndex: 10,
            assignedPtsUs: 100_000, reportedPtsUs: 100_000,
            encodedWidth: 100, encodedHeight: 100,
            presentationWidth: 100, presentationHeight: 100,
            rotationDegrees: 0, geometryVersion: 1,
            imageKey: UUID().uuidString.lowercased() + ".png",
            imageWidth: 100, imageHeight: 100, imageByteCount: 10,
            imageSha256: String(repeating: "a", count: 64),
            marks: [try SavedAngleMark(
                ordinal: 0, name: "Knee", colorArgb: 0, visible: true,
                pointAX: 10, pointAY: 10, pointBX: 20, pointBY: 10, pointCX: 20, pointCY: 20
            )]
        )
        return try SavedAngleAnalysis(
            id: UUID(), sessionKey: "angle-\(UUID().uuidString)", ownerID: ownerID,
            createdAt: date, updatedAt: date, revision: 1, frames: [frame],
            readingPreset: .kneeFlexion, readingFormula: .supplementary180,
            placementTemplateKey: "knee_flexion"
        )
    }

    private func makeFvp(ownerID: UUID, at date: Date) throws -> SavedFvpAssessment {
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
        let result = try fvpEvaluate(
            evaluationID: "t", fvpProtocol: .sj, bodyMassKg: 80,
            points: try inputs.map { try $0.toPoint() }
        )
        return try SavedFvpAssessment.make(
            sessionKey: "fvp-\(UUID().uuidString)", ownerID: ownerID, series: series,
            result: result, bodyMassSource: .profile, pushOffSource: .measured,
            recordedAt: date
        )
    }

    private func makeEncoder(ownerID: UUID, at date: Date, bestMcv: Double? = 0.62) throws -> SavedEncoderSession {
        SavedEncoderSession(
            sessionKey: "enc-\(UUID().uuidString)", ownerID: ownerID, exercise: .squat,
            loadKg: 80, recordedAt: date, sourceKind: "FILES",
            timingMode: .realTime, slowMotionFactor: 1.0,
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
                        SavedEncoderMetric(key: .mcv, value: 0.62, unit: .meterPerSecond, validity: .valid),
                    ]
                ),
            ],
            bestMcv: bestMcv, setVelocityLoss: 0
        )
    }

    func testSnapshotFiltersByOwnerAndPeriodAndHonorsCaps() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana", notes: "profile note")
        let ben = try await store.createAthlete(name: "Ben")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = now.addingTimeInterval(-40 * 86_400)
        let recent1 = now.addingTimeInterval(-2 * 86_400)
        let recent2 = now.addingTimeInterval(-1 * 86_400)

        _ = try await store.saveManualHorizontalJump(
            sessionKey: "ana-old", ownerID: ana.id, distanceMeters: 2.0, recordedAt: old
        )
        _ = try await store.saveManualHorizontalJump(
            sessionKey: "ana-recent-1", ownerID: ana.id, distanceMeters: 2.2, recordedAt: recent1
        )
        _ = try await store.saveManualHorizontalJump(
            sessionKey: "ana-recent-2", ownerID: ana.id, distanceMeters: 2.4, recordedAt: recent2
        )
        _ = try await store.saveManualHorizontalJump(
            sessionKey: "ben-recent", ownerID: ben.id, distanceMeters: 2.8, recordedAt: recent2
        )
        _ = try await store.saveMobilityEvaluation(SavedMobilityEvaluation(
            ownerID: ana.id, createdAt: recent2,
            readings: [MobilityReading(test: .ankleLunge, left: 12, right: 11)]
        ))
        _ = try await store.saveMobilityEvaluation(SavedMobilityEvaluation(
            ownerID: ana.id, createdAt: old,
            readings: [MobilityReading(test: .ankleLunge, left: 10, right: 10)]
        ))
        let angleRecent = try makeAngle(ownerID: ana.id, at: recent2)
        _ = try await store.saveAngleAnalysis(angleRecent)
        _ = try await store.saveAngleAnalysis(try makeAngle(ownerID: ana.id, at: old))
        _ = try await store.saveFvpAssessment(try makeFvp(ownerID: ana.id, at: recent2))
        _ = try await store.saveFvpAssessment(try makeFvp(ownerID: ana.id, at: old))
        _ = try await store.saveEncoderSession(try makeEncoder(ownerID: ana.id, at: recent2))
        _ = try await store.saveEncoderSession(try makeEncoder(ownerID: ana.id, at: old))

        let from = now.addingTimeInterval(-7 * 86_400)
        let snapshot = try await store.athleteReportSnapshot(
            ownerID: ana.id, from: from, before: now, generatedAt: now,
            limits: ReportLimits(maxMeasurements: 1, maxMobility: 5, maxAngles: 5, maxFVP: 5, maxEncoder: 5)
        )
        XCTAssertEqual(snapshot.athlete.id, ana.id)
        XCTAssertEqual(snapshot.athlete.notes, "profile note")
        XCTAssertEqual(snapshot.totalMeasurementCount, 2)
        XCTAssertEqual(snapshot.totalMobilityCount, 1)
        XCTAssertEqual(snapshot.totalAngleCount, 1)
        XCTAssertEqual(snapshot.totalFVPCount, 1)
        XCTAssertEqual(snapshot.measurements.map(\.sessionKey), ["ana-recent-2"])
        XCTAssertEqual(snapshot.mobility.count, 1)
        XCTAssertEqual(snapshot.angles.map(\.id), [angleRecent.id])
        XCTAssertEqual(snapshot.fvp.count, 1)
        XCTAssertEqual(snapshot.totalEncoderCount, 1)
        XCTAssertEqual(snapshot.bestMcvEncoderCount, 1)
        XCTAssertEqual(snapshot.encoderRecords.count, 1)
        XCTAssertEqual(snapshot.encoderRecords.first?.bestMcvMps ?? 0, 0.62, accuracy: 1e-9)

        // No bounds: all of Ana's rows, Ben still excluded.
        let all = try await store.athleteReportSnapshot(
            ownerID: ana.id, generatedAt: now,
            limits: ReportLimits(maxMeasurements: 50, maxMobility: 50, maxAngles: 50, maxFVP: 50, maxEncoder: 50)
        )
        XCTAssertEqual(all.measurements.count, 3)
        XCTAssertEqual(all.totalMeasurementCount, 3)
        XCTAssertEqual(all.mobility.count, 2)
        XCTAssertEqual(all.angles.count, 2)
        XCTAssertEqual(all.fvp.count, 2)
        XCTAssertEqual(all.encoderRecords.count, 2)
        XCTAssertEqual(all.totalEncoderCount, 2)
        XCTAssertEqual(all.bestMcvEncoderCount, 2)
        XCTAssertTrue(all.measurements.allSatisfy { $0.ownerID == ana.id })
    }

    func testSnapshotMissingAthleteAndInvalidBoundsThrow() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        do {
            _ = try await store.athleteReportSnapshot(ownerID: UUID())
            XCTFail("missing athlete must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .notFound)
        }
        let ana = try await store.createAthlete(name: "Ana")
        do {
            _ = try await store.athleteReportSnapshot(
                ownerID: ana.id, from: Date(timeIntervalSince1970: 20), before: Date(timeIntervalSince1970: 10)
            )
            XCTFail("inverted bounds must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .invalidPageToken)
        }
    }

    func testSnapshotBoundsExcludeCrowdingRowsAndCountNilBestEncoderSessions() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let from = now.addingTimeInterval(-7 * 86_400)
        let before = now.addingTimeInterval(86_400)
        let recent = now.addingTimeInterval(-86_400)

        // One in-period row per modality plus nine post-`before` rows that
        // would fill an unbounded latest-8 fetch.
        let mobileIn = SavedMobilityEvaluation(
            ownerID: ana.id, createdAt: recent,
            readings: [MobilityReading(test: .ankleLunge, left: 12, right: 11)]
        )
        _ = try await store.saveMobilityEvaluation(mobileIn)
        let angleIn = try makeAngle(ownerID: ana.id, at: recent)
        _ = try await store.saveAngleAnalysis(angleIn)
        let fvpIn = try makeFvp(ownerID: ana.id, at: recent)
        _ = try await store.saveFvpAssessment(fvpIn)
        for offset in 0..<9 {
            let after = before.addingTimeInterval(Double(offset + 1) * 3600)
            _ = try await store.saveMobilityEvaluation(SavedMobilityEvaluation(
                ownerID: ana.id, createdAt: after,
                readings: [MobilityReading(test: .hipFlexion, left: 100, right: 100)]
            ))
            _ = try await store.saveAngleAnalysis(try makeAngle(ownerID: ana.id, at: after))
            _ = try await store.saveFvpAssessment(try makeFvp(ownerID: ana.id, at: after))
        }

        // Two encoder sessions in-period: one with a best MCV, one without.
        _ = try await store.saveEncoderSession(try makeEncoder(ownerID: ana.id, at: recent, bestMcv: 0.7))
        _ = try await store.saveEncoderSession(try makeEncoder(ownerID: ana.id, at: recent.addingTimeInterval(-60), bestMcv: nil))

        let snapshot = try await store.athleteReportSnapshot(
            ownerID: ana.id, from: from, before: before, generatedAt: before,
            limits: ReportLimits(maxMeasurements: 5, maxMobility: 1, maxAngles: 1, maxFVP: 1, maxEncoder: 1)
        )
        XCTAssertEqual(snapshot.totalMobilityCount, 1)
        XCTAssertEqual(snapshot.totalAngleCount, 1)
        XCTAssertEqual(snapshot.totalFVPCount, 1)
        XCTAssertEqual(snapshot.mobility.map(\.id), [mobileIn.id])
        XCTAssertEqual(snapshot.angles.map(\.id), [angleIn.id])
        XCTAssertEqual(snapshot.fvp.map(\.id), [fvpIn.id])
        XCTAssertEqual(snapshot.totalEncoderCount, 2)
        XCTAssertEqual(snapshot.bestMcvEncoderCount, 1)
        XCTAssertEqual(snapshot.encoderRecords.count, 1)
        XCTAssertEqual(snapshot.encoderRecords.first?.bestMcvMps ?? 0, 0.7, accuracy: 1e-9)
    }

    func testSnapshotIncludesArchivedAthleteAndEmptyAthlete() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let empty = try await store.createAthlete(name: "Empty")
        let emptySnapshot = try await store.athleteReportSnapshot(ownerID: empty.id)
        XCTAssertEqual(emptySnapshot.totalMeasurementCount, 0)
        XCTAssertTrue(emptySnapshot.measurements.isEmpty)
        XCTAssertTrue(emptySnapshot.mobility.isEmpty)
        XCTAssertTrue(emptySnapshot.angles.isEmpty)
        XCTAssertTrue(emptySnapshot.fvp.isEmpty)
        XCTAssertTrue(emptySnapshot.encoderRecords.isEmpty)

        let archived = try await store.createAthlete(name: "Archived")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        _ = try await store.saveManualHorizontalJump(
            sessionKey: "archived-manual", ownerID: archived.id, distanceMeters: 1.9, recordedAt: now
        )
        try await store.setArchived(archived.id, archived: true, now: now)
        let snapshot = try await store.athleteReportSnapshot(ownerID: archived.id, generatedAt: now)
        XCTAssertNotNil(snapshot.athlete.archivedAt)
        XCTAssertEqual(snapshot.totalMeasurementCount, 1)
        XCTAssertEqual(snapshot.measurements.count, 1)
    }
}
