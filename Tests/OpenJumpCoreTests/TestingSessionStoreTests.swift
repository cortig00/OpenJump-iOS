import XCTest
@testable import OpenJumpCore

/// Slice 6C testing-session flow: creation validation and roster
/// snapshot, record/next/skip/previous/complete lifecycle, and
/// fail-closed recording against omitted/completed participants.
final class TestingSessionStoreTests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-testing-\(UUID().uuidString).sqlite")
    }

    private func measurement(ownerID: UUID?, seconds: Double) throws -> SavedMeasurement {
        try SavedMeasurement(
            sessionKey: "t-\(UUID().uuidString)", ownerID: ownerID,
            protocolKey: .cmj, side: nil, dropHeightCm: nil,
            recordedAt: Date(timeIntervalSince1970: seconds), notes: nil,
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 35, ordinal: 0)]
        )
    }

    private func expectStoreError(
        _ expected: StoreError,
        _ body: () async throws -> Void
    ) async {
        do {
            try await body()
            XCTFail("expected \(expected)")
        } catch {
            XCTAssertEqual(error as? StoreError, expected)
        }
    }

    func testCreateSnapshotsGroupNameAndActiveRoster() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let ben = try await store.createAthlete(name: "Ben")
        let cy = try await store.createAthlete(name: "Cy")
        let group = try await store.createGroup(name: "Team A", memberIDs: [ben.id, ana.id, cy.id])
        try await store.setArchived(cy.id, archived: true)

        let session = try await store.createTestingSession(
            groupID: group.id, protocolKey: .cmj, targetAttempts: 2
        )
        XCTAssertEqual(session.groupNameSnapshot, "Team A")
        XCTAssertEqual(session.status, .active)
        XCTAssertEqual(session.currentOrdinal, 0)

        // Renaming the group afterwards does not rewrite the snapshot.
        var renamed = group
        renamed.name = "Team B"
        _ = try await store.updateGroup(renamed)
        let fetched = try await store.testingSession(id: session.id)
        XCTAssertEqual(fetched.groupNameSnapshot, "Team A")

        // Roster is the active snapshot (archived Cy excluded), ordered
        // by athlete name (store groupMembers order).
        let progress = try await store.testingSessionProgress(sessionID: session.id)
        XCTAssertEqual(progress.map(\.athleteName), ["Ana", "Ben"])
        XCTAssertEqual(progress.map(\.participant.ordinal), [0, 1])
        XCTAssertTrue(progress.allSatisfy { $0.targetAttempts == 2 && !$0.isComplete && !$0.isOmitted })

        let listed = try await store.testingSessions(activeOnly: true)
        XCTAssertEqual(listed.map(\.id), [session.id])
    }

    func testCreateRejectsInvalidConfigurations() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let group = try await store.createGroup(name: "Team", memberIDs: [ana.id])
        let emptyGroup = try await store.createGroup(name: "Empty")
        let archivedGroup = try await store.createGroup(name: "Old", memberIDs: [ana.id])
        try await store.setGroupArchived(archivedGroup.id, archived: true)

        await expectStoreError(.invalidMeasurement) {
            _ = try await store.createTestingSession(groupID: group.id, protocolKey: .asymmetry, targetAttempts: 1)
        }
        await expectStoreError(.invalidMeasurement) {
            _ = try await store.createTestingSession(groupID: group.id, protocolKey: .cmj, targetAttempts: 0)
        }
        await expectStoreError(.invalidMeasurement) {
            _ = try await store.createTestingSession(groupID: group.id, protocolKey: .unilateral, targetAttempts: 1)
        }
        await expectStoreError(.invalidMeasurement) {
            _ = try await store.createTestingSession(groupID: group.id, protocolKey: .cmj, side: "LEFT", targetAttempts: 1)
        }
        await expectStoreError(.invalidMeasurement) {
            _ = try await store.createTestingSession(groupID: group.id, protocolKey: .dropJump, targetAttempts: 1)
        }
        await expectStoreError(.invalidMeasurement) {
            _ = try await store.createTestingSession(groupID: emptyGroup.id, protocolKey: .cmj, targetAttempts: 1)
        }
        await expectStoreError(.invalidMeasurement) {
            _ = try await store.createTestingSession(groupID: archivedGroup.id, protocolKey: .cmj, targetAttempts: 1)
        }
        await expectStoreError(.notFound) {
            _ = try await store.createTestingSession(groupID: UUID(), protocolKey: .cmj, targetAttempts: 1)
        }
        let allSessionsAfterRejects = try await store.testingSessions()
        XCTAssertTrue(allSessionsAfterRejects.isEmpty)
    }

    func testFullFlowRecordNextSkipPreviousComplete() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let ben = try await store.createAthlete(name: "Ben")
        let cy = try await store.createAthlete(name: "Cy")
        let group = try await store.createGroup(name: "Team", memberIDs: [ana.id, ben.id, cy.id])
        let session = try await store.createTestingSession(
            groupID: group.id, protocolKey: .cmj, targetAttempts: 2
        )

        // Record two attempts for Ana (current participant).
        let anaFirst = try await store.save(measurement(ownerID: ana.id, seconds: 100))
        try await store.recordTestingMeasurement(sessionID: session.id, measurementID: anaFirst.id)
        let anaSecond = try await store.save(measurement(ownerID: ana.id, seconds: 200))
        try await store.recordTestingMeasurement(sessionID: session.id, measurementID: anaSecond.id)

        var progress = try await store.testingSessionProgress(sessionID: session.id)
        XCTAssertEqual(progress.first?.completedAttempts, 2)
        XCTAssertTrue(progress.first?.isComplete ?? false)

        // Duplicate recording of the same measurement fails closed.
        await expectStoreError(.invalidMeasurement) {
            try await store.recordTestingMeasurement(sessionID: session.id, measurementID: anaFirst.id)
        }
        // Another athlete's measurement cannot be recorded for Ana's slot
        // implicitly: Ben is a participant, so recording Ben succeeds as
        // Ben's own attempt (owner-matched), but an outsider fails.
        let outsider = try await store.createAthlete(name: "Outsider")
        let outsiderMeasurement = try await store.save(measurement(ownerID: outsider.id, seconds: 300))
        await expectStoreError(.invalidMeasurement) {
            try await store.recordTestingMeasurement(sessionID: session.id, measurementID: outsiderMeasurement.id)
        }

        // Next skips completed Ana and lands on Ben.
        let next = try await store.nextTestingParticipant(sessionID: session.id)
        XCTAssertEqual(next?.athleteID, ben.id)
        progress = try await store.testingSessionProgress(sessionID: session.id)
        XCTAssertEqual(progress.first(where: { $0.participant.athleteID == ben.id })?.participant.ordinal, 1)

        // Skip Ben: returns Ben marked skipped, current advances to Cy.
        let skipped = try await store.skipTestingParticipant(sessionID: session.id, athleteID: ben.id)
        XCTAssertEqual(skipped?.athleteID, ben.id)
        XCTAssertNotNil(skipped?.skippedAt)
        progress = try await store.testingSessionProgress(sessionID: session.id)
        XCTAssertTrue(progress.first { $0.participant.athleteID == ben.id }?.isOmitted ?? false)
        let current = try await store.testingSession(id: session.id)
        XCTAssertEqual(current.currentOrdinal, 2)

        // Recording for skipped Ben now fails closed.
        let benMeasurement = try await store.save(measurement(ownerID: ben.id, seconds: 400))
        await expectStoreError(.invalidMeasurement) {
            try await store.recordTestingMeasurement(sessionID: session.id, measurementID: benMeasurement.id)
        }

        // Previous goes back to Ana (Ben omitted is skipped over).
        let previous = try await store.previousTestingParticipant(sessionID: session.id)
        XCTAssertEqual(previous?.athleteID, ana.id)
        // Next from Ana skips omitted Ben, lands Cy.
        let nextAgain = try await store.nextTestingParticipant(sessionID: session.id)
        XCTAssertEqual(nextAgain?.athleteID, cy.id)
        // No further next candidate.
        let noNext = try await store.nextTestingParticipant(sessionID: session.id)
        XCTAssertNil(noNext)

        // Complete is idempotent-false afterwards; recording rejects.
        let completed = try await store.completeTestingSession(sessionID: session.id)
        XCTAssertTrue(completed)
        let completedAgain = try await store.completeTestingSession(sessionID: session.id)
        XCTAssertFalse(completedAgain)
        let cyMeasurement = try await store.save(measurement(ownerID: cy.id, seconds: 500))
        await expectStoreError(.invalidMeasurement) {
            try await store.recordTestingMeasurement(sessionID: session.id, measurementID: cyMeasurement.id)
        }
        let cancelledAfterComplete = try await store.cancelTestingSession(sessionID: session.id)
        XCTAssertFalse(cancelledAfterComplete)

        let snapshot = try await store.testingSession(id: session.id)
        XCTAssertEqual(snapshot.status, .completed)
        XCTAssertNotNil(snapshot.completedAt)
        let activeSessionsAfterComplete = try await store.testingSessions(activeOnly: true)
        XCTAssertTrue(activeSessionsAfterComplete.isEmpty)
    }

    func testCancelSessionAndOrdinalNavigation() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let ben = try await store.createAthlete(name: "Ben")
        let group = try await store.createGroup(name: "Team", memberIDs: [ana.id, ben.id])
        let session = try await store.createTestingSession(
            groupID: group.id, protocolKey: .unilateral, side: "RIGHT", targetAttempts: 1
        )
        XCTAssertEqual(session.side, "RIGHT")

        // Direct ordinal setting is bounds-checked.
        let setValid = try await store.setCurrentTestingOrdinal(sessionID: session.id, ordinal: 1)
        XCTAssertTrue(setValid)
        let setTooFar = try await store.setCurrentTestingOrdinal(sessionID: session.id, ordinal: 9)
        XCTAssertFalse(setTooFar)
        let setNegative = try await store.setCurrentTestingOrdinal(sessionID: session.id, ordinal: -1)
        XCTAssertFalse(setNegative)
        let setMissing = try await store.setCurrentTestingOrdinal(sessionID: UUID(), ordinal: 0)
        XCTAssertFalse(setMissing)
        let currentOrdinal = try await store.testingSession(id: session.id).currentOrdinal
        XCTAssertEqual(currentOrdinal, 1)

        let cancelled = try await store.cancelTestingSession(sessionID: session.id)
        XCTAssertTrue(cancelled)
        let cancelledAgain = try await store.cancelTestingSession(sessionID: session.id)
        XCTAssertFalse(cancelledAgain)
        let afterCancel = try await store.testingSession(id: session.id)
        XCTAssertEqual(afterCancel.status, .cancelled)
        // Navigation on a cancelled session yields nothing.
        let nextAfterCancel = try await store.nextTestingParticipant(sessionID: session.id)
        XCTAssertNil(nextAfterCancel)
        let previousAfterCancel = try await store.previousTestingParticipant(sessionID: session.id)
        XCTAssertNil(previousAfterCancel)
        let skipAfterCancel = try await store.skipTestingParticipant(sessionID: session.id, athleteID: ana.id)
        XCTAssertNil(skipAfterCancel)
        let setAfterCancel = try await store.setCurrentTestingOrdinal(sessionID: session.id, ordinal: 0)
        XCTAssertFalse(setAfterCancel)
    }

    func testSkipWrapAroundUnskipAndDeletePreservingMeasurements() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let ben = try await store.createAthlete(name: "Ben")
        let group = try await store.createGroup(name: "Team", memberIDs: [ana.id, ben.id])
        let session = try await store.createTestingSession(
            groupID: group.id, protocolKey: .cmj, targetAttempts: 2
        )

        // Move to Ben (last ordinal = 1) and skip him -> wraps back to Ana (0).
        _ = try await store.setCurrentTestingOrdinal(sessionID: session.id, ordinal: 1)
        let skipped = try await store.skipTestingParticipant(sessionID: session.id, athleteID: ben.id)
        XCTAssertNotNil(skipped?.skippedAt)
        let afterSkip = try await store.testingSession(id: session.id)
        XCTAssertEqual(afterSkip.currentOrdinal, 0)

        // Unskip Ben restores him while session is active.
        let restored = try await store.unskipTestingParticipant(sessionID: session.id, athleteID: ben.id)
        XCTAssertNotNil(restored)
        XCTAssertNil(restored?.skippedAt)

        // Record attempts and verify advanceTestingAfterRecording.
        let ana1 = try await store.save(measurement(ownerID: ana.id, seconds: 10))
        try await store.recordTestingMeasurement(sessionID: session.id, measurementID: ana1.id)
        let out1 = try await store.advanceTestingAfterRecording(sessionID: session.id, athleteID: ana.id)
        XCTAssertFalse(out1.advancedToNextAthlete)
        XCTAssertFalse(out1.allFinished)
        XCTAssertEqual(out1.nextParticipant?.participant.athleteID, ana.id)

        let ana2 = try await store.save(measurement(ownerID: ana.id, seconds: 20))
        try await store.recordTestingMeasurement(sessionID: session.id, measurementID: ana2.id)
        let out2 = try await store.advanceTestingAfterRecording(sessionID: session.id, athleteID: ana.id)
        XCTAssertTrue(out2.advancedToNextAthlete)
        XCTAssertFalse(out2.allFinished)
        XCTAssertEqual(out2.nextParticipant?.participant.athleteID, ben.id)

        let ben1 = try await store.save(measurement(ownerID: ben.id, seconds: 30))
        try await store.recordTestingMeasurement(sessionID: session.id, measurementID: ben1.id)
        let ben2 = try await store.save(measurement(ownerID: ben.id, seconds: 40))
        try await store.recordTestingMeasurement(sessionID: session.id, measurementID: ben2.id)
        let out3 = try await store.advanceTestingAfterRecording(sessionID: session.id, athleteID: ben.id)
        XCTAssertTrue(out3.allFinished)

        // Summaries, measurements, and analytics.
        let summaries = try await store.testingSessionSummaries(groupID: group.id)
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries.first?.participantCount, 2)
        XCTAssertEqual(summaries.first?.completedParticipantCount, 2)
        XCTAssertEqual(summaries.first?.recordedMeasurementCount, 4)

        let sessionMeasurements = try await store.testingSessionMeasurements(sessionID: session.id)
        XCTAssertEqual(sessionMeasurements.count, 4)
        let progress = try await store.testingSessionProgress(sessionID: session.id)
        let analytics = TestingSessionAnalytics.build(session: session, progress: progress, measurements: sessionMeasurements)
        XCTAssertEqual(analytics.totalAttemptsRecorded, 4)
        XCTAssertEqual(analytics.groupBest, 35)
        XCTAssertEqual(analytics.groupMean, 35)
        XCTAssertEqual(analytics.completedCount, 2)

        // Complete -> unskip returns nil.
        let didComplete = try await store.completeTestingSession(sessionID: session.id)
        XCTAssertTrue(didComplete)
        let unskipAfterComplete = try await store.unskipTestingParticipant(sessionID: session.id, athleteID: ben.id)
        XCTAssertNil(unskipAfterComplete)

        // Delete session removes session but keeps assessments intact.
        let didDelete = try await store.deleteTestingSession(sessionID: session.id)
        XCTAssertTrue(didDelete)
        let remainingSessions = try await store.testingSessions()
        XCTAssertTrue(remainingSessions.isEmpty)
        let preservedCount = try await store.measurementCount(ownerID: ana.id)
        XCTAssertEqual(preservedCount, 2)
    }

    func testAthleteGroupHelpersPreserveArchivedGroupMemberships() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let activeA = try await store.createGroup(name: "Alpha", memberIDs: [ana.id])
        let activeB = try await store.createGroup(name: "Beta")
        let archivedG = try await store.createGroup(name: "Old", memberIDs: [ana.id])
        try await store.setGroupArchived(archivedG.id, archived: true)

        let byAthlete = try await store.activeGroupsByAthleteID()
        XCTAssertEqual(byAthlete[ana.id]?.map(\.id), [activeA.id])

        // Replace active group memberships with Beta only; archived Old must remain.
        try await store.setGroupsForAthlete(athleteID: ana.id, groupIDs: [activeB.id])
        let activeOnly = try await store.groupsForAthlete(athleteID: ana.id, includeArchived: false)
        XCTAssertEqual(activeOnly.map(\.id), [activeB.id])
        let withArchived = try await store.groupsForAthlete(athleteID: ana.id, includeArchived: true)
        XCTAssertEqual(Set(withArchived.map(\.id)), Set([activeB.id, archivedG.id]))
    }

}
