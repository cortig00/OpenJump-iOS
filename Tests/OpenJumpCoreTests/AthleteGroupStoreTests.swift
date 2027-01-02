import XCTest
@testable import OpenJumpCore

/// Slice 4B group CRUD: N:M membership, dedup, archive semantics,
/// active-member counting and the history(groupID:) keyset filter.
final class AthleteGroupStoreTests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-groups-\(UUID().uuidString).sqlite")
    }

    private func measurement(_ id: UUID, ownerID: UUID?, seconds: Double) throws -> SavedMeasurement {
        try SavedMeasurement(
            id: id, sessionKey: "g-\(id.uuidString)", ownerID: ownerID,
            protocolKey: .cmj, side: nil, dropHeightCm: nil,
            recordedAt: Date(timeIntervalSince1970: seconds), notes: nil,
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 30, ordinal: 0)]
        )
    }

    func testCreateGroupDeduplicatesMembersAndCountsActiveOnly() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let ben = try await store.createAthlete(name: "Ben")
        let group = try await store.createGroup(name: "  Sprint  ", notes: "  note ", memberIDs: [ana.id, ana.id, ben.id])

        XCTAssertEqual(group.name, "Sprint")
        XCTAssertEqual(group.notes, "note")
        let members = try await store.groupMembers(groupID: group.id)
        XCTAssertEqual(members.map(\.id), [ana.id, ben.id])
        let summaries1 = try await store.groupsWithActiveMemberCount()
        XCTAssertEqual(summaries1.first?.activeMemberCount, 2)

        try await store.setArchived(ben.id, archived: true)
        let summaries2 = try await store.groupsWithActiveMemberCount()
        XCTAssertEqual(summaries2.first?.activeMemberCount, 1)
        let activeMembers = try await store.groupMembers(groupID: group.id, includeArchived: false)
        XCTAssertEqual(activeMembers.map(\.id), [ana.id])
        let allMembers = try await store.groupMembers(groupID: group.id)
        XCTAssertEqual(allMembers.map(\.id).sorted(), [ana.id, ben.id].sorted())
    }

    func testCreateGroupWithMissingAthleteRollsBack() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        do {
            _ = try await store.createGroup(name: "Ghosts", memberIDs: [UUID()])
            XCTFail("missing athlete must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .notFound)
        }
        let groups = try await store.groups(includeArchived: true)
        XCTAssertTrue(groups.isEmpty)
        do {
            _ = try await store.createGroup(name: "   ")
            XCTFail("blank name must throw")
        } catch { XCTAssertEqual(error as? StoreError, .invalidMeasurement) }
        do {
            _ = try await store.createGroup(name: String(repeating: "x", count: 121))
            XCTFail("overlong name must throw")
        } catch { XCTAssertEqual(error as? StoreError, .invalidMeasurement) }
    }

    func testUpdateReplaceArchiveRestoreAndMemberRemovalSemantics() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let ben = try await store.createAthlete(name: "Ben")
        let cy = try await store.createAthlete(name: "Cy")
        let group = try await store.createGroup(name: "Team", memberIDs: [ana.id, ben.id])

        let renamed = try AthleteGroup(id: group.id, name: "Elite", notes: "n", createdAt: group.createdAt, updatedAt: group.updatedAt)
        let updated = try await store.updateGroup(renamed, memberIDs: [ben.id, cy.id, cy.id])
        XCTAssertEqual(updated.name, "Elite")
        let membersAfterUpdate = try await store.groupMembers(groupID: group.id)
        XCTAssertEqual(membersAfterUpdate.map(\.id).sorted(), [ben.id, cy.id].sorted())

        // Active-group removal works; repeat removal reports false.
        let removed = try await store.removeGroupMember(groupID: group.id, athleteID: cy.id)
        XCTAssertTrue(removed)
        let removedAgain = try await store.removeGroupMember(groupID: group.id, athleteID: cy.id)
        XCTAssertFalse(removedAgain)
        let removedMissing = try await store.removeGroupMember(groupID: UUID(), athleteID: ana.id)
        XCTAssertFalse(removedMissing)

        // Archived groups reject member removal (documented false) and are
        // hidden from the active list until restored.
        try await store.setGroupArchived(group.id, archived: true)
        let activeGroups = try await store.groups()
        XCTAssertTrue(activeGroups.isEmpty)
        let allGroups = try await store.groups(includeArchived: true)
        XCTAssertEqual(allGroups.map(\.id), [group.id])
        let removedArchived = try await store.removeGroupMember(groupID: group.id, athleteID: ben.id)
        XCTAssertFalse(removedArchived)
        let archivedMembers = try await store.groupMembers(groupID: group.id)
        XCTAssertEqual(archivedMembers.map(\.id), [ben.id])
        try await store.setGroupArchived(group.id, archived: false)
        let restored = try await store.groups()
        XCTAssertEqual(restored.map(\.id), [group.id])
        do {
            try await store.setGroupArchived(UUID(), archived: true)
            XCTFail("unknown group must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .notFound)
        }
        do {
            _ = try await store.updateGroup(try AthleteGroup(id: UUID(), name: "Nope"))
            XCTFail("unknown group update must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .notFound)
        }
        do {
            try await store.replaceGroupMembers(groupID: group.id, memberIDs: [UUID()])
            XCTFail("missing athlete must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .notFound)
        }
    }

    func testHistoryGroupFilterWithKeysetPagination() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let ben = try await store.createAthlete(name: "Ben")
        let group = try await store.createGroup(name: "Filtered", memberIDs: [ana.id])

        for index in 0..<3 {
            _ = try await store.save(measurement(UUID(), ownerID: ana.id, seconds: 100 + Double(index)))
        }
        _ = try await store.save(measurement(UUID(), ownerID: ben.id, seconds: 500))
        _ = try await store.save(measurement(UUID(), ownerID: nil, seconds: 600))

        let all = try await store.history(groupID: group.id)
        XCTAssertEqual(all.items.count, 3)
        XCTAssertTrue(all.items.allSatisfy { $0.ownerID == ana.id })

        let page1 = try await store.history(limit: 2, groupID: group.id)
        XCTAssertEqual(page1.items.count, 2)
        XCTAssertNotNil(page1.nextBefore)
        let page2 = try await store.history(limit: 2, before: page1.nextBefore, groupID: group.id)
        XCTAssertEqual(page2.items.count, 1)
        XCTAssertNil(page2.nextBefore)
        XCTAssertEqual(Set(page1.items.map(\.id)).union(page2.items.map(\.id)), Set(all.items.map(\.id)))

        // Unknown group simply matches nothing.
        let empty = try await store.history(groupID: UUID())
        XCTAssertTrue(empty.items.isEmpty)
    }
}
