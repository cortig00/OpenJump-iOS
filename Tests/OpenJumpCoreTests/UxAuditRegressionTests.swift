import Foundation
import XCTest
@testable import OpenJumpCore

final class UxAuditRegressionTests: XCTestCase {
    private func makeStore() throws -> (SQLiteStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-audit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try SQLiteStore(databaseURL: dir.appendingPathComponent("db.sqlite"))
        return (store, dir)
    }

    func testHistoryCursorPaginationRecovers201UniqueJumpsWithTies() async throws {
        let (store, dir) = try makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ana = try await store.createAthlete(name: "Ana")
        let sameDate = Date(timeIntervalSince1970: 1_750_000_000)
        var inserted = Set<UUID>()

        for i in 0..<201 {
            let timestamp = i < 50 ? sameDate : sameDate.addingTimeInterval(Double(i))
            let m = try SavedMeasurement(
                sessionKey: "cursor-\(i)",
                ownerID: ana.id,
                protocolKey: .cmj,
                recordedAt: timestamp,
                metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 30.0 + Double(i) * 0.05, ordinal: 0)]
            )
            _ = try await store.save(m)
            inserted.insert(m.id)
        }

        // Requesting limit > 200 throws invalidPageToken (why the old view broke).
        do {
            _ = try await store.history(ownerID: ana.id, limit: 300)
            XCTFail("limit: 300 must throw invalidPageToken")
        } catch {
            XCTAssertEqual(error as? StoreError, .invalidPageToken)
        }

        // Cursor pagination retrieves all 201 unique IDs across 100 / 100 / 1 pages.
        var collected = Set<UUID>()
        var cursor: (date: Date, id: UUID)? = nil
        var pageSizes: [Int] = []
        while true {
            let page = try await store.history(ownerID: ana.id, limit: 100, before: cursor)
            pageSizes.append(page.items.count)
            for item in page.items {
                XCTAssertTrue(collected.insert(item.id).inserted, "duplicate jump returned across cursor pages")
            }
            guard let next = page.nextBefore else { break }
            cursor = next
        }
        XCTAssertEqual(pageSizes, [100, 100, 1])
        XCTAssertEqual(collected, inserted)
    }

    func testMobilityDateFilterAndCursorPaginationFind101stRecord() async throws {
        let (store, dir) = try makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ana = try await store.createAthlete(name: "Ana")
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        var targetID = UUID()
        for day in 0..<101 {
            let date = start.addingTimeInterval(Double(day) * 86_400)
            let ev = SavedMobilityEvaluation(
                ownerID: ana.id,
                createdAt: date,
                readings: [MobilityReading(test: .ankleLunge, left: 10.0)],
                notes: day == 0 ? "day-one-target" : "other"
            )
            _ = try await store.saveMobilityEvaluation(ev)
            if day == 0 { targetID = ev.id }
        }

        let dayOneMatches = try await store.mobilityEvaluations(
            ownerID: ana.id,
            limit: 100,
            from: start,
            before: start.addingTimeInterval(86_400)
        )
        XCTAssertEqual(dayOneMatches.map(\.id), [targetID])

        // Cursor pagination reaches position 101 with zero duplicates.
        let p1 = try await store.mobilityEvaluations(ownerID: ana.id, limit: 100)
        XCTAssertEqual(p1.count, 100)
        let last = try XCTUnwrap(p1.last)
        let p2 = try await store.mobilityEvaluations(
            ownerID: ana.id,
            limit: 100,
            beforeCursor: (last.createdAt, last.id)
        )
        XCTAssertEqual(p2.map(\.id), [targetID])
    }

    func testDropJumpCanonicalHeightAcceptedVsRoundingDriftRejected() async throws {
        let (store, dir) = try makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ana = try await store.createAthlete(name: "Ana")
        let group = try await store.createGroup(name: "Team A", memberIDs: [ana.id])
        let session = try await store.createTestingSession(
            groupID: group.id,
            protocolKey: .dropJump,
            dropHeightCm: 30.0,
            targetAttempts: 2
        )

        // Exact canonical 30.0 cm succeeds.
        let exact = try SavedMeasurement(
            sessionKey: "dj-exact",
            ownerID: ana.id,
            protocolKey: .dropJump,
            dropHeightCm: 30.0,
            metrics: [try SavedMetric(key: "RSI", unit: "RATIO", value: 2.1, ordinal: 0)]
        )
        _ = try await store.save(exact)
        try await store.recordTestingMeasurement(sessionID: session.id, measurementID: exact.id)

        // Rounded inch round-trip drift (29.99994 cm) is rejected by strict tolerance.
        let drifted = try SavedMeasurement(
            sessionKey: "dj-drift",
            ownerID: ana.id,
            protocolKey: .dropJump,
            dropHeightCm: 29.99994,
            metrics: [try SavedMetric(key: "RSI", unit: "RATIO", value: 2.2, ordinal: 0)]
        )
        _ = try await store.save(drifted)
        do {
            try await store.recordTestingMeasurement(sessionID: session.id, measurementID: drifted.id)
            XCTFail("drifted drop height must be rejected")
        } catch {
            XCTAssertEqual(error as? StoreError, .invalidMeasurement)
        }
    }

    func testUpdateGroupRenamesWithoutCreatingDuplicate() async throws {
        let (store, dir) = try makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ana = try await store.createAthlete(name: "Ana")
        let created = try await store.createGroup(name: "First Name", memberIDs: [ana.id])
        let renamed = try AthleteGroup(
            id: created.id,
            name: "Renamed Group",
            notes: created.notes,
            createdAt: created.createdAt,
            updatedAt: Date(),
            archivedAt: nil
        )
        _ = try await store.updateGroup(renamed, memberIDs: [ana.id])
        let all = try await store.groups()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.id, created.id)
        XCTAssertEqual(all.first?.name, "Renamed Group")
    }

    func testEncoderAnglesAndFvpCursorPaginationReach101And121WithoutDuplicates() async throws {
        let (store, dir) = try makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ana = try await store.createAthlete(name: "Ana")
        let baseDate = Date(timeIntervalSince1970: 1_710_000_000)

        // Encoder: 121 sessions with oldest carrying the target note.
        var encoderIDs = Set<UUID>()
        var oldestEncoderID = UUID()
        for i in 0..<121 {
            let session = SavedEncoderSession(
                sessionKey: "enc-cur-\(i)",
                ownerID: ana.id,
                exercise: .squat,
                loadKg: 60,
                recordedAt: baseDate.addingTimeInterval(Double(i)),
                sourceKind: "FILES",
                timingMode: .realTime,
                slowMotionFactor: 1.0,
                calibrationFrameIndex: 0,
                calibrationPointA: TrackingPoint(x: 0, y: 200),
                calibrationPointB: TrackingPoint(x: 100, y: 200),
                referenceLengthM: 0.1,
                metersPerPixel: 0.001,
                analysisVersion: 1,
                repetitions: [],
                bestMcv: 0.8,
                setVelocityLoss: 5.0,
                notes: i == 0 ? "needle-121" : "other",
                trace: []
            )
            let saved = try await store.saveEncoderSession(session)
            encoderIDs.insert(saved.id)
            if i == 0 { oldestEncoderID = saved.id }
        }
        var seenEnc = Set<UUID>()
        var encCursor: (date: Date, id: UUID)? = nil
        while true {
            let page = try await store.encoderSessions(
                ownerID: ana.id, limit: 100, includeTraces: false, beforeCursor: encCursor
            )
            if page.isEmpty { break }
            for row in page { XCTAssertTrue(seenEnc.insert(row.id).inserted) }
            guard page.count == 100, let last = page.last else { break }
            encCursor = (last.recordedAt, last.id)
        }
        XCTAssertEqual(seenEnc, encoderIDs)
        XCTAssertTrue(seenEnc.contains(oldestEncoderID))

        // Angles: 105 analyses across two pages.
        let sha = String(repeating: "a", count: 64)
        var angleIDs = Set<UUID>()
        for i in 0..<105 {
            let mark = try SavedAngleMark(
                id: UUID(), ordinal: 0, name: "M", colorArgb: 42, visible: true,
                pointAX: 100, pointAY: 100, pointBX: 200, pointBY: 100, pointCX: 200, pointCY: 200
            )
            let frameID = UUID()
            let frame = try SavedAngleFrame(
                id: frameID, ordinal: 0,
                assignedFrameIndex: 1, reportedFrameIndex: 1,
                assignedPtsUs: 1000, reportedPtsUs: 1000,
                encodedWidth: 1000, encodedHeight: 1000,
                presentationWidth: 1000, presentationHeight: 1000,
                rotationDegrees: 0, geometryVersion: 1,
                imageKey: "\(frameID.uuidString.lowercased()).png",
                imageWidth: 1000, imageHeight: 1000, imageByteCount: 100,
                imageSha256: sha, marks: [mark]
            )
            let analysis = try SavedAngleAnalysis(
                id: UUID(), analysisFormat: angleAnalysisV2Format, sessionKey: "ang-cur-\(i)",
                ownerID: ana.id,
                createdAt: baseDate.addingTimeInterval(Double(i)),
                updatedAt: baseDate.addingTimeInterval(Double(i)),
                revision: 1,
                frames: [frame],
                readingPreset: nil,
                readingFormula: .direct,
                placementTemplateKey: nil,
                side: nil,
                originSessionKey: nil
            )
            let saved = try await store.saveAngleAnalysis(analysis)
            angleIDs.insert(saved.id)
        }
        var seenAng = Set<UUID>()
        var angCursor: (date: Date, id: UUID)? = nil
        while true {
            let page = try await store.angleAnalyses(ownerID: ana.id, limit: 100, beforeCursor: angCursor)
            if page.isEmpty { break }
            for row in page { XCTAssertTrue(seenAng.insert(row.id).inserted) }
            guard page.count == 100, let last = page.last else { break }
            angCursor = (last.createdAt, last.id)
        }
        XCTAssertEqual(seenAng, angleIDs)

        // FVP: 105 assessments across two pages.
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
        var fvpIDs = Set<UUID>()
        for i in 0..<105 {
            let assessment = try SavedFvpAssessment.make(
                sessionKey: "fvp-cur-\(i)", ownerID: ana.id,
                series: series, result: result,
                bodyMassSource: .profile, pushOffSource: .measured,
                recordedAt: baseDate.addingTimeInterval(Double(i))
            )
            let saved = try await store.saveFvpAssessment(assessment)
            fvpIDs.insert(saved.id)
        }
        var seenFvp = Set<UUID>()
        var fvpCursor: (date: Date, id: UUID)? = nil
        while true {
            let page = try await store.fvpAssessments(ownerID: ana.id, limit: 100, beforeCursor: fvpCursor)
            if page.isEmpty { break }
            for row in page { XCTAssertTrue(seenFvp.insert(row.id).inserted) }
            guard page.count == 100, let last = page.last else { break }
            fvpCursor = (last.recordedAt, last.id)
        }
        XCTAssertEqual(seenFvp, fvpIDs)
    }
}
