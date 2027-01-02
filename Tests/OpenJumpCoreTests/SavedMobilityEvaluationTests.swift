import XCTest
@testable import OpenJumpCore

/// Slice 4B native mobility evaluations: strict validation (0.0 vs nil,
/// ranges, duplicates, notes), idempotent save, owner isolation and
/// previousComparable selection.
final class SavedMobilityEvaluationTests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-mobility-\(UUID().uuidString).sqlite")
    }

    private func fixedUUID(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", n))!
    }

    private func evaluation(
        id: Int = 1,
        ownerID: UUID,
        seconds: Double = 1_700_000_000,
        readings: [MobilityReading]? = nil,
        notes: String = "",
        protocolVersion: Int = mobilityProtocolVersion
    ) -> SavedMobilityEvaluation {
        SavedMobilityEvaluation(
            id: fixedUUID(id), ownerID: ownerID,
            createdAt: Date(timeIntervalSince1970: seconds),
            readings: readings ?? [MobilityReading(test: .ankleLunge, left: 12.5, right: 11.0)],
            notes: notes, protocolVersion: protocolVersion
        )
    }

    func testValidationRules() throws {
        let owner = UUID()
        XCTAssertNoThrow(try evaluation(ownerID: owner).validate())
        // Explicit zero is a measurement; empty readings are not.
        XCTAssertNoThrow(try evaluation(ownerID: owner, readings: [
            MobilityReading(test: .hipFlexion, left: 0.0, right: nil),
        ]).validate())
        XCTAssertThrowsError(try evaluation(ownerID: owner, readings: []).validate()) {
            XCTAssertEqual($0 as? MobilityValidationError, .noMeasuredSide)
        }
        XCTAssertThrowsError(try evaluation(ownerID: owner, readings: [
            MobilityReading(test: .ankleLunge, left: 10.0),
            MobilityReading(test: .ankleLunge, right: 9.0),
        ]).validate()) { XCTAssertEqual($0 as? MobilityValidationError, .duplicatedTest(.ankleLunge)) }
        XCTAssertThrowsError(try evaluation(ownerID: owner, readings: [
            MobilityReading(test: .ankleLunge, left: 50.5),
        ]).validate()) { XCTAssertEqual($0 as? MobilityValidationError, .leftValueOutOfRange(test: .ankleLunge, value: 50.5)) }
        do {
            _ = try evaluation(ownerID: owner, readings: [
                MobilityReading(test: .hipFlexion, right: .nan),
            ]).validate()
            XCTFail("NaN reading must throw")
        } catch MobilityValidationError.rightValueOutOfRange(let test, _) {
            XCTAssertEqual(test, .hipFlexion)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
        XCTAssertThrowsError(try evaluation(ownerID: owner, notes: String(repeating: "x", count: maxMobilityNotes + 1)).validate()) {
            XCTAssertEqual($0 as? MobilityValidationError, .notesTooLong(count: maxMobilityNotes + 1))
        }
        XCTAssertThrowsError(try evaluation(ownerID: owner, notes: "bad\0note").validate()) {
            XCTAssertEqual($0 as? StoreError, .invalidMeasurement)
        }
        XCTAssertThrowsError(try evaluation(ownerID: owner, protocolVersion: 2).validate()) {
            XCTAssertEqual($0 as? MobilityValidationError, .unsupportedProtocolVersion(2))
        }
        XCTAssertThrowsError(try evaluation(ownerID: owner, seconds: .nan).validate()) {
            XCTAssertEqual($0 as? StoreError, .invalidMeasurement)
        }
    }

    func testSaveIdempotentConflictAndOwnerIsolation() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let ben = try await store.createAthlete(name: "Ben")

        let original = evaluation(id: 1, ownerID: ana.id)
        let saved = try await store.saveMobilityEvaluation(original)
        XCTAssertEqual(saved, original)
        // Idempotent retry returns the stored row.
        let retry = try await store.saveMobilityEvaluation(original)
        XCTAssertEqual(retry, saved)
        // Same id, different content fails closed.
        let changed = evaluation(id: 1, ownerID: ana.id, readings: [MobilityReading(test: .ankleLunge, left: 1.0)])
        do {
            _ = try await store.saveMobilityEvaluation(changed)
            XCTFail("conflicting re-save must fail closed")
        } catch {
            XCTAssertEqual(error as? StoreError, .invalidMeasurement)
        }

        let other = evaluation(id: 2, ownerID: ben.id, seconds: 1_700_000_100)
        _ = try await store.saveMobilityEvaluation(other)
        let anaEvaluations = try await store.mobilityEvaluations(ownerID: ana.id)
        XCTAssertEqual(anaEvaluations.map(\.id), [original.id])
        let allEvaluations = try await store.mobilityEvaluations()
        XCTAssertEqual(allEvaluations.count, 2)
        let fetched = try await store.mobilityEvaluation(id: original.id)
        XCTAssertEqual(fetched, original)
        do {
            _ = try await store.mobilityEvaluation(id: UUID())
            XCTFail("unknown id must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .notFound)
        }

        try await store.deleteMobilityEvaluation(id: original.id)
        do {
            _ = try await store.mobilityEvaluation(id: original.id)
            XCTFail("deleted id must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .notFound)
        }
        do {
            try await store.deleteMobilityEvaluation(id: original.id)
            XCTFail("double delete must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .notFound)
        }
    }

    func testSaveRequiresActiveOwner() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        _ = try await store.createAthlete(name: "Ben") // keep a last-active athlete
        try await store.setArchived(ana.id, archived: true)
        do {
            _ = try await store.saveMobilityEvaluation(evaluation(id: 9, ownerID: ana.id))
            XCTFail("archived owner must be rejected")
        } catch {
            XCTAssertEqual(error as? StoreError, .inactiveOwner)
        }
        do {
            _ = try await store.saveMobilityEvaluation(evaluation(id: 10, ownerID: UUID()))
            XCTFail("unknown owner must be rejected")
        } catch {
            XCTAssertEqual(error as? StoreError, .inactiveOwner)
        }
    }

    func testPreviousComparableSelectionAndTieBreak() {
        let owner = UUID()
        let otherOwner = UUID()
        let current = evaluation(id: 10, ownerID: owner, seconds: 2_000)
        let older = evaluation(id: 11, ownerID: owner, seconds: 1_000)
        let newest = evaluation(id: 12, ownerID: owner, seconds: 1_500)
        let sameInstant = evaluation(id: 13, ownerID: owner, seconds: 2_000)
        let otherAthlete = evaluation(id: 14, ownerID: otherOwner, seconds: 1_900)
        let otherRoutine = evaluation(id: 15, ownerID: owner, seconds: 1_800, readings: [
            MobilityReading(test: .hipFlexion, left: 90.0),
        ])
        let otherProtocol = evaluation(id: 16, ownerID: owner, seconds: 1_900, protocolVersion: 2)

        XCTAssertEqual(
            current.previousComparable(in: [older, sameInstant, newest, otherAthlete, otherRoutine, otherProtocol])?.id,
            newest.id
        )
        // Tie on createdAt: greater id wins, order-independent.
        let tieA = evaluation(id: 20, ownerID: owner, seconds: 1_000)
        let tieB = evaluation(id: 21, ownerID: owner, seconds: 1_000)
        XCTAssertEqual(current.previousComparable(in: [tieA, tieB])?.id, tieB.id)
        XCTAssertEqual(current.previousComparable(in: [tieB, tieA])?.id, tieB.id)
        XCTAssertNil(current.previousComparable(in: []))
        XCTAssertNil(current.previousComparable(in: [current]))
    }
}
