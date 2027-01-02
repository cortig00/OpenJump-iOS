import XCTest
@testable import OpenJumpCore

/// P2-8 custom angle template validation and store CRUD/archive/delete rules.
final class AngleCustomTemplatesTests: XCTestCase {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-templates-\(UUID().uuidString).sqlite")
    }

    private func makeAnalysis(sessionKey: String, key: String) throws -> SavedAngleAnalysis {
        let frame = try SavedAngleFrame(
            id: UUID(), ordinal: 0,
            assignedFrameIndex: 1, reportedFrameIndex: 1,
            assignedPtsUs: 1_000, reportedPtsUs: 1_000,
            encodedWidth: 100, encodedHeight: 100,
            presentationWidth: 100, presentationHeight: 100,
            rotationDegrees: 0, geometryVersion: 1,
            imageKey: UUID().uuidString.lowercased() + ".png",
            imageWidth: 100, imageHeight: 100, imageByteCount: 10,
            imageSha256: String(repeating: "b", count: 64),
            marks: [try SavedAngleMark(
                ordinal: 0, name: "Knee", colorArgb: 1, visible: true,
                pointAX: 2, pointAY: 2, pointBX: 20, pointBY: 2,
                pointCX: 20, pointCY: 20
            )]
        )
        return try SavedAngleAnalysis(sessionKey: sessionKey, frames: [frame], placementTemplateKey: key)
    }

    func testModelValidationAndKey() throws {
        let id = UUID()
        let template = try AngleCustomTemplate(
            id: id, name: "  My Knee  ", baseTemplate: .kneeFlexion,
            landmarkA: "  Hip ", landmarkB: "   ", landmarkC: nil,
            setupNote: " Lateral view\nkeep light ", defaultPreset: .kneeFlexion,
            createdAt: Date(timeIntervalSince1970: 100), updatedAt: Date(timeIntervalSince1970: 200),
            archivedAt: Date(timeIntervalSince1970: 300)
        )
        XCTAssertEqual(template.name, "My Knee")
        XCTAssertEqual(template.landmarkA, "Hip")
        XCTAssertNil(template.landmarkB)
        XCTAssertNil(template.landmarkC)
        XCTAssertEqual(template.setupNote, "Lateral view\nkeep light")
        XCTAssertEqual(template.templateKey, "custom:\(id.uuidString.lowercased())")
        XCTAssertEqual(template.baseTemplate, .kneeFlexion)
        XCTAssertEqual(template.defaultPreset, .kneeFlexion)

        for badName in ["", "   ", String(repeating: "a", count: 121), "bad\u{0}name", "bad\u{7}name"] {
            XCTAssertThrowsError(try AngleCustomTemplate(name: badName, baseTemplate: .free, defaultPreset: .direct))
        }
        XCTAssertThrowsError(try AngleCustomTemplate(
            name: "Bad label", baseTemplate: .free, landmarkA: String(repeating: "a", count: 201),
            defaultPreset: .direct
        ))
        XCTAssertThrowsError(try AngleCustomTemplate(
            name: "Bad note", baseTemplate: .free, setupNote: String(repeating: "a", count: 301),
            defaultPreset: .direct
        ))
        XCTAssertThrowsError(try AngleCustomTemplate(
            name: "Bad control", baseTemplate: .free, landmarkB: "a\u{1}b", defaultPreset: .direct
        ))
        let edited = try template.edited(
            name: "Renamed", baseTemplate: .hipFlexion, landmarkA: nil, landmarkB: "Knee",
            landmarkC: "Ankle", setupNote: nil, defaultPreset: .hipFlexion,
            updatedAt: Date(timeIntervalSince1970: 400)
        )
        XCTAssertEqual(edited.id, id)
        XCTAssertEqual(edited.createdAt, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(edited.archivedAt, Date(timeIntervalSince1970: 300))
        XCTAssertEqual(edited.name, "Renamed")
    }

    func testCRUDArchiveOrderingAndKeyResolution() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let zulu = try AngleCustomTemplate(name: "zulu", baseTemplate: .free, defaultPreset: .direct)
        let alpha = try AngleCustomTemplate(
            name: "Alpha", baseTemplate: .kneeFlexion,
            landmarkA: "Hip", setupNote: "Side view", defaultPreset: .kneeFlexion,
            createdAt: Date(timeIntervalSince1970: 10)
        )
        let beta = try AngleCustomTemplate(name: "Beta", baseTemplate: .ankleDorsiflexion, defaultPreset: .ankleDorsiflexion)
        _ = try await store.createAngleTemplate(zulu)
        _ = try await store.createAngleTemplate(alpha)
        _ = try await store.createAngleTemplate(beta)
        let active = try await store.angleTemplates()
        XCTAssertEqual(active.map(\.name), ["Alpha", "Beta", "zulu"])

        let updated = try alpha.edited(
            name: "Alpha 2", baseTemplate: .kneeFlexion, landmarkA: "Hip", landmarkB: "Knee",
            landmarkC: "Ankle", setupNote: "Updated", defaultPreset: .kneeFlexion
        )
        _ = try await store.updateAngleTemplate(updated)
        let updatedByName = try await store.angleTemplate(id: alpha.id)
        XCTAssertEqual(updatedByName.name, "Alpha 2")
        let alphaByKey = try await store.angleTemplate(forKey: alpha.templateKey)
        XCTAssertEqual(alphaByKey?.name, "Alpha 2")
        let nonCustom = try await store.angleTemplate(forKey: "not-custom")
        XCTAssertNil(nonCustom)
        let badCustom = try await store.angleTemplate(forKey: "custom:not-a-uuid")
        XCTAssertNil(badCustom)

        let archived = try await store.setAngleTemplateArchived(id: beta.id, archived: true)
        XCTAssertNotNil(archived.archivedAt)
        let activeAfter = try await store.angleTemplates()
        XCTAssertEqual(activeAfter.map(\.name), ["Alpha 2", "zulu"])
        let allAfter = try await store.angleTemplates(includeArchived: true)
        XCTAssertEqual(allAfter.map(\.name), ["Alpha 2", "zulu", "Beta"])
        let betaByKey = try await store.angleTemplate(forKey: beta.templateKey)
        XCTAssertEqual(betaByKey?.name, "Beta")
        let again = try await store.setAngleTemplateArchived(id: beta.id, archived: true)
        XCTAssertEqual(again.archivedAt?.timeIntervalSince1970 ?? 0,
                       archived.archivedAt?.timeIntervalSince1970 ?? 0, accuracy: 0.001)
        let restored = try await store.setAngleTemplateArchived(id: beta.id, archived: false)
        XCTAssertNil(restored.archivedAt)

        do {
            _ = try await store.updateAngleTemplate(
                try AngleCustomTemplate(id: UUID(), name: "Missing", baseTemplate: .free, defaultPreset: .direct)
            )
            XCTFail("updating missing template must throw notFound")
        } catch { XCTAssertEqual(error as? StoreError, .notFound) }
        do {
            _ = try await store.angleTemplate(id: UUID())
            XCTFail("missing template id must throw notFound")
        } catch { XCTAssertEqual(error as? StoreError, .notFound) }
    }

    func testDeleteOnlyWhenUnreferenced() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        let athlete = try await store.createAthlete(name: "Ana")
        let template = try AngleCustomTemplate(name: "My Knee", baseTemplate: .kneeFlexion, defaultPreset: .kneeFlexion)
        _ = try await store.createAngleTemplate(template)
        let frames = try makeAnalysis(sessionKey: "x", key: template.templateKey).frames
        let analysis = try SavedAngleAnalysis(
            sessionKey: "custom-angle", ownerID: athlete.id, frames: frames,
            placementTemplateKey: template.templateKey
        )
        let saved = try await store.saveAngleAnalysis(analysis)
        // Archived state does not remove protection; historical titles resolve.
        _ = try await store.setAngleTemplateArchived(id: template.id, archived: true)
        let blocked = try await store.deleteAngleTemplate(id: template.id)
        XCTAssertFalse(blocked)
        let stillThere = try await store.angleTemplate(id: template.id)
        XCTAssertNotNil(stillThere)

        _ = try await store.deleteAngleAnalysis(id: saved.id)
        let deleted = try await store.deleteAngleTemplate(id: template.id)
        XCTAssertTrue(deleted)
        do {
            _ = try await store.angleTemplate(id: template.id)
            XCTFail("deleted template must not resolve")
        } catch { XCTAssertEqual(error as? StoreError, .notFound) }
    }

    func testTemplateCapIsEnforced() async throws {
        let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
        let store = try SQLiteStore(databaseURL: url)
        for index in 0..<AngleCustomTemplate.maxTemplates {
            _ = try await store.createAngleTemplate(
                try AngleCustomTemplate(name: "T\(index)", baseTemplate: .free, defaultPreset: .direct)
            )
        }
        let all = try await store.angleTemplates(includeArchived: true)
        XCTAssertEqual(all.count, AngleCustomTemplate.maxTemplates)
        do {
            _ = try await store.createAngleTemplate(
                try AngleCustomTemplate(name: "Overflow", baseTemplate: .free, defaultPreset: .direct)
            )
            XCTFail("template cap must reject overflow")
        } catch { XCTAssertEqual(error as? StoreError, .invalidMeasurement) }
    }
}
