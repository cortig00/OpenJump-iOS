import XCTest
@testable import OpenJumpCore

/// Slice 4B persisted angle analyses: shape validation (bounds,
/// measurable triples, SHA-256 format, consecutive ordinals) and
/// store round-trip / session idempotency / deletion keys.
final class SavedAngleAnalysisTests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-angles-\(UUID().uuidString).sqlite")
    }

    private func fixedUUID(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", n))!
    }

    private var validSHA: String { String(repeating: "a", count: 64) }

    private func mark(
        id: Int = 1,
        ordinal: Int = 0,
        name: String = "Ángulo 1",
        a: (Double, Double) = (100, 100),
        b: (Double, Double) = (200, 100),
        c: (Double, Double) = (200, 200)
    ) throws -> SavedAngleMark {
        try SavedAngleMark(
            id: fixedUUID(id), ordinal: ordinal, name: name, colorArgb: 42, visible: true,
            pointAX: a.0, pointAY: a.1, pointBX: b.0, pointBY: b.1, pointCX: c.0, pointCY: c.1
        )
    }

    private func frame(
        id: Int = 1,
        ordinal: Int = 0,
        imageKey: String? = nil,
        marks: [SavedAngleMark]? = nil,
        presentationWidth: Int = 1000,
        presentationHeight: Int = 1000,
        rotationDegrees: Int = 0,
        sha: String? = nil
    ) throws -> SavedAngleFrame {
        try SavedAngleFrame(
            id: fixedUUID(id), ordinal: ordinal,
            assignedFrameIndex: 42, reportedFrameIndex: 42,
            assignedPtsUs: 1_000_000, reportedPtsUs: 1_000_000,
            encodedWidth: 1920, encodedHeight: 1080,
            presentationWidth: presentationWidth, presentationHeight: presentationHeight,
            rotationDegrees: rotationDegrees, geometryVersion: 1,
            imageKey: imageKey ?? "\(fixedUUID(100 + id).uuidString.lowercased()).png",
            imageWidth: 1920, imageHeight: 1080, imageByteCount: 12345,
            imageSha256: sha ?? validSHA,
            marks: marks ?? [try mark()]
        )
    }

    private func analysis(
        id: Int = 1,
        sessionKey: String = "angles-session",
        ownerID: UUID? = nil,
        frames: [SavedAngleFrame]? = nil,
        readingPreset: AngleClinicalPreset? = nil,
        readingFormula: AngleReadingFormula? = nil,
        placementTemplateKey: String? = nil
    ) throws -> SavedAngleAnalysis {
        try SavedAngleAnalysis(
            id: fixedUUID(id), sessionKey: sessionKey, ownerID: ownerID,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            revision: 3, frames: frames ?? [try frame()],
            readingPreset: readingPreset,
            readingFormula: readingFormula,
            placementTemplateKey: placementTemplateKey
        )
    }

    func testModelValidationRejectsInvalidShapes() throws {
        // Mark: blank name, NUL in name, overlong name, non-finite point.
        XCTAssertThrowsError(try mark(name: "   "))
        XCTAssertThrowsError(try mark(name: "bad\0name"))
        XCTAssertThrowsError(try mark(name: String(repeating: "x", count: AngleMarkNameContract.maxCodeUnits + 1)))
        XCTAssertThrowsError(try mark(a: (.nan, 0)))
        // Frame: rotation outside {0,90,180,270}, bad SHA (short/uppercase/non-ASCII), bad mime, bad key.
        XCTAssertThrowsError(try frame(rotationDegrees: 45))
        XCTAssertThrowsError(try frame(sha: "abc"))
        XCTAssertThrowsError(try frame(sha: String(repeating: "A", count: 64)))
        XCTAssertThrowsError(try frame(sha: String(repeating: "á", count: 64)))
        XCTAssertThrowsError(try frame(imageKey: "not-a-uuid.png"))
        XCTAssertThrowsError(try frame(imageKey: "../evil.png"))
        // Frame: mark ordinal gap, out-of-bounds point, degenerate triple.
        XCTAssertThrowsError(try frame(marks: [try mark(ordinal: 1)]))
        XCTAssertThrowsError(try frame(marks: [try mark(a: (1000, 100))])) // x must be <= 999
        XCTAssertThrowsError(try frame(marks: [try mark(b: (100, 100))])) // B == A degenerate
        // A == C is a legitimate zero.
        XCTAssertNoThrow(try frame(marks: [try mark(a: (300, 100), b: (200, 100), c: (300, 100))]))
        // Analysis: empty frames, duplicate image keys, duplicate frame/mark IDs, blank session, bad format.
        XCTAssertThrowsError(try analysis(frames: []))
        let first = try frame(id: 1)
        let duplicateKey = try frame(id: 2, ordinal: 1, imageKey: first.imageKey)
        XCTAssertThrowsError(try analysis(frames: [first, duplicateKey]))
        let duplicateFrameID = try frame(id: 1, ordinal: 1, imageKey: "\(fixedUUID(202).uuidString.lowercased()).png", marks: [try mark(id: 99)])
        XCTAssertThrowsError(try analysis(frames: [first, duplicateFrameID]))
        let duplicateMarkID = try frame(id: 3, ordinal: 1, marks: [try mark(id: 1)])
        XCTAssertThrowsError(try analysis(frames: [first, duplicateMarkID]))
        XCTAssertThrowsError(try analysis(sessionKey: "   "))
        XCTAssertThrowsError(try SavedAngleAnalysis(
            id: fixedUUID(9), analysisFormat: "OTHER", sessionKey: "s", frames: [first]
        ))
    }

    func testFrameSortsMarksByOrdinal() throws {
        let second = try mark(id: 2, ordinal: 1, name: "B", a: (300, 300), b: (400, 300), c: (400, 400))
        let first = try mark(id: 1, ordinal: 0)
        let frame = try frame(marks: [second, first])
        XCTAssertEqual(frame.marks.map(\.ordinal), [0, 1])
    }

    func testSaveReadBackIdempotentAndDeleteReturnsKeys() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let owner = try await store.createAthlete(name: "Ana")

        let frame1 = try frame(id: 1, ordinal: 0)
        let frame2 = try frame(id: 2, ordinal: 1, marks: [try mark(id: 9)])
        let original = try analysis(ownerID: owner.id, frames: [frame1, frame2])

        let saved = try await store.saveAngleAnalysis(original)
        XCTAssertEqual(saved, original)
        let retry = try await store.saveAngleAnalysis(original)
        XCTAssertEqual(retry, original)

        let fetched = try await store.angleAnalysis(id: original.id)
        XCTAssertEqual(fetched, original)
        let listed = try await store.angleAnalyses(ownerID: owner.id)
        XCTAssertEqual(listed.map(\.id), [original.id])
        let referencedKeys = try await store.allAngleImageKeys()
        XCTAssertEqual(Set(referencedKeys), Set([frame1.imageKey, frame2.imageKey]))
        let noneForRandomOwner = try await store.angleAnalyses(ownerID: UUID())
        XCTAssertTrue(noneForRandomOwner.isEmpty)

        do {
            _ = try await store.angleAnalysis(id: UUID())
            XCTFail("unknown id must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .notFound)
        }

        let keys = try await store.deleteAngleAnalysis(id: original.id)
        XCTAssertEqual(keys, [frame1.imageKey, frame2.imageKey])
        let remainingAnalyses = try await store.angleAnalyses()
        XCTAssertTrue(remainingAnalyses.isEmpty)
        do {
            _ = try await store.deleteAngleAnalysis(id: original.id)
            XCTFail("double delete must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .notFound)
        }
    }

    /// Regression for the P2-1 revision scenario: a new analysis row for the
    /// same mobility evaluation must use copied/fresh image keys (frames.
    /// image_key is globally UNIQUE); both rows coexist and stay linked.
    func testRevisionAnalysesWithDistinctImageKeysCoexistAndLink() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let owner = try await store.createAthlete(name: "Ana")
        let evaluationID = fixedUUID(900)
        let firstKey = MobilityAngleLink.sessionKey(evaluationID: evaluationID, nonce: fixedUUID(901))
        let secondKey = MobilityAngleLink.sessionKey(evaluationID: evaluationID, nonce: fixedUUID(902))
        let firstImageKey = "\(fixedUUID(910).uuidString.lowercased()).png"
        let secondImageKey = "\(fixedUUID(911).uuidString.lowercased()).png"
        let first = try analysis(
            id: 1, sessionKey: firstKey, ownerID: owner.id,
            frames: [try frame(id: 1, imageKey: firstImageKey)],
            readingPreset: .kneeFlexion,
            placementTemplateKey: "knee_flexion"
        )
        let second = try analysis(
            id: 2, sessionKey: secondKey, ownerID: owner.id,
            frames: [try frame(
                id: 2, imageKey: secondImageKey,
                marks: [try mark(id: 2, a: (100, 100), b: (200, 100), c: (200, 160))]
            )],
            readingPreset: .kneeFlexion,
            placementTemplateKey: "knee_flexion"
        )
        _ = try await store.saveAngleAnalysis(first)
        _ = try await store.saveAngleAnalysis(second)
        let analysesAfterBoth = try await store.angleAnalyses(ownerID: owner.id)
        XCTAssertEqual(analysesAfterBoth.count, 2)
        let keysAfterBoth = try await store.allAngleImageKeys()
        XCTAssertEqual(Set(keysAfterBoth), Set([firstImageKey, secondImageKey]))
        let evaluation = try SavedMobilityEvaluation(
            id: evaluationID, ownerID: owner.id,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            readings: [MobilityReading(test: .kneeFlexion, left: 45, right: 50)],
            notes: ""
        )
        let stored = try await store.angleAnalyses(ownerID: owner.id)
        let counts = MobilityAngleLink.linkedFrameCounts(
            evaluations: [evaluation], analyses: stored
        )
        XCTAssertEqual(counts[evaluationID], 2)
        let linked = MobilityAngleLink.linkedFrames(for: evaluation, analyses: stored)
        XCTAssertEqual(Set(linked.map(\.imageKey)), Set([firstImageKey, secondImageKey]))

        // Reusing the first row's image key for another analysis is rejected by
        // the schema UNIQUE constraint — the reason revisions must copy images.
        let duplicateKeyRow = try analysis(
            id: 3,
            sessionKey: MobilityAngleLink.sessionKey(evaluationID: evaluationID, nonce: fixedUUID(903)),
            ownerID: owner.id,
            frames: [try frame(id: 3, imageKey: firstImageKey, marks: [try mark(id: 3)])],
            readingPreset: .kneeFlexion,
            placementTemplateKey: "knee_flexion"
        )
        do {
            _ = try await store.saveAngleAnalysis(duplicateKeyRow)
            XCTFail("duplicate image_key must be rejected by the store")
        } catch let error as StoreError {
            guard case .sqlite = error else {
                return XCTFail("expected sqlite unique failure, got \(error)")
            }
        }

        // Deleting one analysis returns only its own key; the other row and
        // key remain intact.
        let deletedKeys = try await store.deleteAngleAnalysis(id: first.id)
        XCTAssertEqual(deletedKeys, [firstImageKey])
        let keysAfterDelete = try await store.allAngleImageKeys()
        XCTAssertEqual(keysAfterDelete, [secondImageKey])
    }

    func testSameSessionDifferentOwnerConflictsAndDifferentContentFails() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let ben = try await store.createAthlete(name: "Ben")
        let original = try analysis(ownerID: ana.id)
        _ = try await store.saveAngleAnalysis(original)

        let otherOwner = try analysis(id: 2, sessionKey: "angles-session", ownerID: ben.id)
        do {
            _ = try await store.saveAngleAnalysis(otherOwner)
            XCTFail("owner conflict must throw")
        } catch {
            XCTAssertEqual(error as? StoreError, .ownerConflict)
        }

        let changed = try analysis(id: 3, sessionKey: "angles-session", ownerID: ana.id, frames: [
            try frame(id: 5, marks: [try mark(id: 5, name: "Changed")]),
        ])
        do {
            _ = try await store.saveAngleAnalysis(changed)
            XCTFail("different content under same session must fail closed")
        } catch {
            XCTAssertEqual(error as? StoreError, .invalidMeasurement)
        }

        // Archived owner cannot save new analyses.
        try await store.setArchived(ana.id, archived: true)
        let fresh = try analysis(id: 4, sessionKey: " fresh-session ", ownerID: ana.id)
        do {
            _ = try await store.saveAngleAnalysis(fresh)
            XCTFail("archived owner must be rejected")
        } catch {
            XCTAssertEqual(error as? StoreError, .inactiveOwner)
        }
    }

    func testClinicalConfigurationRoundTripsAndLegacyDecodesWithoutIt() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let owner = try await store.createAthlete(name: "Ana")
        let saved = try analysis(
            ownerID: owner.id,
            readingPreset: .kneeFlexion,
            readingFormula: .supplementary180,
            placementTemplateKey: "knee_flexion"
        )
        _ = try await store.saveAngleAnalysis(saved)
        let read = try await store.angleAnalysis(id: saved.id)
        XCTAssertEqual(read.readingPreset, .kneeFlexion)
        XCTAssertEqual(read.readingFormula, .supplementary180)
        XCTAssertEqual(read.placementTemplateKey, "knee_flexion")
        XCTAssertEqual(read.effectivePreset, .kneeFlexion)
        XCTAssertEqual(read.effectiveFormula, .supplementary180)

        // Old JSON without the additive keys must still decode and behave as direct.
        let legacy = try analysis(frames: [try frame()])
        let encoded = try JSONEncoder().encode(legacy)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "readingPreset")
        object.removeValue(forKey: "readingFormula")
        object.removeValue(forKey: "placementTemplateKey")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(SavedAngleAnalysis.self, from: legacyData)
        XCTAssertNil(decoded.readingPreset)
        XCTAssertNil(decoded.readingFormula)
        XCTAssertNil(decoded.placementTemplateKey)
        XCTAssertEqual(decoded.effectivePreset, .direct)
        XCTAssertEqual(decoded.effectiveFormula, .direct)
        XCTAssertEqual(decoded.displayTitleKey, "angles.preset.direct")

        // Frozen formula wins over the preset's current mapping.
        let frozen = try analysis(readingPreset: .kneeFlexion, readingFormula: .direct)
        XCTAssertEqual(frozen.effectivePreset, .kneeFlexion)
        XCTAssertEqual(frozen.effectiveFormula, .direct)
        XCTAssertEqual(frozen.displayTitleKey, "angles.formula.DIRECT")

        // Formula can exist without a preset (future custom templates).
        let formulaOnly = try analysis(readingFormula: .deficitBelow90)
        XCTAssertEqual(formulaOnly.effectivePreset, .direct)
        XCTAssertEqual(formulaOnly.effectiveFormula, .deficitBelow90)
        XCTAssertEqual(formulaOnly.displayTitleKey, "angles.formula.DEFICIT_BELOW_90")
        XCTAssertEqual(formulaOnly.csvPresetValue, "")
        XCTAssertEqual(formulaOnly.csvFormulaValue, "DEFICIT_BELOW_90")

        let legacyRecord = try analysis()
        XCTAssertEqual(legacyRecord.csvPresetValue, "direct")
        XCTAssertEqual(legacyRecord.csvFormulaValue, "DIRECT")

        let templated = try analysis(placementTemplateKey: "knee_flexion")
        XCTAssertEqual(templated.displayTitleKey, "angle_template_knee_flexion_title")
        let legacyTemplateKey = try analysis(placementTemplateKey: "kneeFlexion")
        XCTAssertEqual(legacyTemplateKey.displayTitleKey, "angle_template_knee_flexion_title")
    }

    func testInvalidPlacementTemplateKeyAndPresetConflictRejected() async throws {
        XCTAssertThrowsError(try analysis(placementTemplateKey: ""))
        XCTAssertThrowsError(try analysis(placementTemplateKey: "bad\u{0}key"))
        XCTAssertThrowsError(try analysis(placementTemplateKey: String(repeating: "a", count: 257)))
        XCTAssertNoThrow(try analysis(placementTemplateKey: "knee:v2"))
        XCTAssertNoThrow(try analysis(placementTemplateKey: "custom key"))

        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let owner = try await store.createAthlete(name: "Ana")
        let first = try analysis(ownerID: owner.id, readingPreset: .kneeFlexion, readingFormula: .supplementary180)
        _ = try await store.saveAngleAnalysis(first)
        var frames = first.frames
        frames[0] = try frame(id: 1)
        let changed = try analysis(
            id: 2, sessionKey: first.sessionKey, ownerID: owner.id, frames: frames,
            readingPreset: .direct, readingFormula: .direct
        )
        do {
            _ = try await store.saveAngleAnalysis(changed)
            XCTFail("same session with a different preset must fail closed")
        } catch {
            XCTAssertEqual(error as? StoreError, .invalidMeasurement)
        }
    }

    func testAngleAnalysesGroupFilterExcludesOtherAthletesBeforeLimit() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let ana = try await store.createAthlete(name: "Ana")
        let bob = try await store.createAthlete(name: "Bob")
        let group = try await store.createGroup(name: "Sprinters", memberIDs: [ana.id])
        let anaAnalysis = try analysis(id: 1, sessionKey: "ana-angle", ownerID: ana.id)
        let bobAnalysis = try analysis(
            id: 2, sessionKey: "bob-angle", ownerID: bob.id,
            frames: [try frame(id: 2, imageKey: "\(fixedUUID(202).uuidString.lowercased()).png", marks: [try mark(id: 2)])]
        )
        _ = try await store.saveAngleAnalysis(anaAnalysis)
        _ = try await store.saveAngleAnalysis(bobAnalysis)

        let grouped = try await store.angleAnalyses(limit: 1, groupID: group.id)
        XCTAssertEqual(grouped.map(\.sessionKey), ["ana-angle"], "latest 1 in group must be Ana, not Bob")
        let otherOwner = try await store.angleAnalyses(ownerID: bob.id, groupID: group.id)
        XCTAssertTrue(otherOwner.isEmpty)
        let all = try await store.angleAnalyses(limit: 10)
        XCTAssertEqual(Set(all.map(\.sessionKey)), ["ana-angle", "bob-angle"])
    }
}
