import XCTest
@testable import OpenJumpCore

/// P2-8 backup compatibility: side/origin/custom templates round-trip in
/// additive v2 manifests, media ZIPs inherit them, old backups decode, and
/// tampered values reject atomically.
final class AngleBackupV10Tests: XCTestCase {
    private func temporaryURL(_ suffix: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-v10-backup-\(UUID().uuidString).\(suffix)")
    }

    private func makeAnalysis(ownerID: UUID, key: String = "custom:00000000-0000-4000-8000-000000000001") throws -> SavedAngleAnalysis {
        let frame = try SavedAngleFrame(
            id: UUID(), ordinal: 0, assignedFrameIndex: 5, reportedFrameIndex: 5,
            assignedPtsUs: 1_000, reportedPtsUs: 1_000,
            encodedWidth: 64, encodedHeight: 48, presentationWidth: 64, presentationHeight: 48,
            rotationDegrees: 0, geometryVersion: 1,
            imageKey: UUID().uuidString.lowercased() + ".png",
            imageWidth: 64, imageHeight: 48, imageByteCount: 100,
            imageSha256: String(repeating: "a", count: 64),
            marks: [try SavedAngleMark(
                ordinal: 0, name: "Knee", colorArgb: 1, visible: true,
                pointAX: 10, pointAY: 10, pointBX: 30, pointBY: 10,
                pointCX: 30, pointCY: 30
            )]
        )
        return try SavedAngleAnalysis(
            sessionKey: "v10-backup", ownerID: ownerID,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            revision: 2, frames: [frame],
            readingPreset: .kneeFlexion, readingFormula: .supplementary180,
            placementTemplateKey: key, side: .left, originSessionKey: "origin-session-1"
        )
    }

    func testV10SideOriginAndTemplatesRoundTripAndOldBackupsDecode() async throws {
        let source = temporaryURL("sqlite"), destination = temporaryURL("sqlite")
        defer { for url in [source, destination] { try? FileManager.default.removeItem(at: url) } }
        let store = try SQLiteStore(databaseURL: source)
        let athlete = try await store.createAthlete(name: "Ana")
        let template = try AngleCustomTemplate(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
            name: "Team Knee", baseTemplate: .kneeFlexion,
            landmarkA: "Hip", landmarkB: "Knee", landmarkC: "Ankle",
            setupNote: "Sagittal, light clothing", defaultPreset: .kneeFlexion,
            createdAt: Date(timeIntervalSince1970: 100), updatedAt: Date(timeIntervalSince1970: 200)
        )
        let archived = try AngleCustomTemplate(
            name: "Old Knee", baseTemplate: .free, defaultPreset: .direct,
            createdAt: Date(timeIntervalSince1970: 50), updatedAt: Date(timeIntervalSince1970: 60),
            archivedAt: Date(timeIntervalSince1970: 70)
        )
        _ = try await store.createAngleTemplate(template)
        _ = try await store.createAngleTemplate(archived)
        let analysis = try makeAnalysis(ownerID: athlete.id)
        _ = try await store.saveAngleAnalysis(analysis)
        let snapshot = try await store.exportData(format: .jsonBackup, createdAt: Date(timeIntervalSince1970: 1_700_001_000))
        XCTAssertEqual(snapshot.angleAnalysisCount, 1)
        XCTAssertEqual(snapshot.profileCount, 1)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: snapshot.data) as? [String: Any])
        XCTAssertEqual(object["sourceSchemaVersion"] as? Int, 10)
        let angles = try XCTUnwrap(object["angleAnalyses"] as? [[String: Any]])
        XCTAssertEqual(angles.first?["side"] as? String, "LEFT")
        XCTAssertEqual(angles.first?["originSessionKey"] as? String, "origin-session-1")
        let templates = try XCTUnwrap(object["angleTemplates"] as? [[String: Any]])
        XCTAssertEqual(templates.count, 2)
        let byKey = Dictionary(uniqueKeysWithValues: templates.map { ($0["templateKey"] as? String ?? "", $0) })
        XCTAssertEqual(byKey[template.templateKey]?["name"] as? String, "Team Knee")
        XCTAssertEqual(byKey[template.templateKey]?["baseTemplateKey"] as? String, "knee_flexion")
        XCTAssertEqual(byKey[template.templateKey]?["landmarkA"] as? String, "Hip")
        XCTAssertNotNil(byKey[archived.templateKey]?["archivedAt"])

        let restored = try SQLiteStore(databaseURL: destination)
        let report = try await restored.restoreAppleBackup(from: snapshot.data)
        XCTAssertEqual(report.angleAnalysesImported, 1)
        XCTAssertEqual(report.angleTemplatesImported, 2)
        let restoredAnalysis = try await restored.angleAnalysis(id: analysis.id)
        XCTAssertEqual(restoredAnalysis.side, .left)
        XCTAssertEqual(restoredAnalysis.originSessionKey, "origin-session-1")
        XCTAssertEqual(restoredAnalysis.placementTemplateKey, template.templateKey)
        let restoredTemplates = try await restored.angleTemplates(includeArchived: true)
        XCTAssertEqual(restoredTemplates.count, 2)
        let restoredTemplate = try await restored.angleTemplate(id: template.id)
        XCTAssertEqual(restoredTemplate.landmarkC, "Ankle")
        let restoredArchived = try await restored.angleTemplate(id: archived.id)
        XCTAssertEqual(restoredArchived.archivedAt?.timeIntervalSince1970, 70)

        // Old v2 backup without v10 fields: side/origin nil, no templates.
        let legacyDestination = temporaryURL("sqlite")
        defer { try? FileManager.default.removeItem(at: legacyDestination) }
        object.removeValue(forKey: "angleTemplates")
        var legacyAngles = try XCTUnwrap(object["angleAnalyses"] as? [[String: Any]])
        legacyAngles[0].removeValue(forKey: "side")
        legacyAngles[0].removeValue(forKey: "originSessionKey")
        legacyAngles[0]["placementTemplateKey"] = "knee_flexion"
        object["angleAnalyses"] = legacyAngles
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let legacyStore = try SQLiteStore(databaseURL: legacyDestination)
        let legacyReport = try await legacyStore.restoreAppleBackup(from: legacyData)
        XCTAssertEqual(legacyReport.angleAnalysesImported, 1)
        XCTAssertEqual(legacyReport.angleTemplatesImported, 0)
        let legacyAnalysis = try await legacyStore.angleAnalysis(id: analysis.id)
        XCTAssertNil(legacyAnalysis.side)
        XCTAssertNil(legacyAnalysis.originSessionKey)
        let legacyTemplates = try await legacyStore.angleTemplates(includeArchived: true)
        XCTAssertEqual(legacyTemplates.count, 0)
    }

    func testTamperedSideOrTemplateRejectedAtomically() async throws {
        let source = temporaryURL("sqlite"), destination = temporaryURL("sqlite")
        defer { for url in [source, destination] { try? FileManager.default.removeItem(at: url) } }
        let store = try SQLiteStore(databaseURL: source)
        let athlete = try await store.createAthlete(name: "Ana")
        let template = try AngleCustomTemplate(name: "Team Knee", baseTemplate: .kneeFlexion, defaultPreset: .kneeFlexion)
        _ = try await store.createAngleTemplate(template)
        let analysis = try makeAnalysis(ownerID: athlete.id, key: template.templateKey)
        _ = try await store.saveAngleAnalysis(analysis)
        let data = try await store.exportData(format: .jsonBackup).data
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        let restored = try SQLiteStore(databaseURL: destination)
        let keeper = try await restored.createAthlete(name: "Keeper")

        var badSide = original
        var angles = try XCTUnwrap(badSide["angleAnalyses"] as? [[String: Any]])
        angles[0]["side"] = "UP"
        badSide["angleAnalyses"] = angles
        do {
            _ = try await restored.restoreAppleBackup(from: JSONSerialization.data(withJSONObject: badSide))
            XCTFail("unknown side must reject")
        } catch { XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot) }

        var badPreset = original
        var templates = try XCTUnwrap(badPreset["angleTemplates"] as? [[String: Any]])
        templates[0]["defaultPreset"] = "NOT_A_PRESET"
        badPreset["angleTemplates"] = templates
        do {
            _ = try await restored.restoreAppleBackup(from: JSONSerialization.data(withJSONObject: badPreset))
            XCTFail("unknown template preset must reject")
        } catch { XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot) }

        var badKey = original
        templates = try XCTUnwrap(badKey["angleTemplates"] as? [[String: Any]])
        templates[0]["templateKey"] = "custom:00000000-0000-4000-8000-00000000ffff"
        badKey["angleTemplates"] = templates
        do {
            _ = try await restored.restoreAppleBackup(from: JSONSerialization.data(withJSONObject: badKey))
            XCTFail("mismatched template key must reject")
        } catch { XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot) }

        var badBase = original
        templates = try XCTUnwrap(badBase["angleTemplates"] as? [[String: Any]])
        templates[0]["baseTemplateKey"] = "not_a_base"
        badBase["angleTemplates"] = templates
        do {
            _ = try await restored.restoreAppleBackup(from: JSONSerialization.data(withJSONObject: badBase))
            XCTFail("unknown template base must reject")
        } catch { XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot) }

        let roster = try await restored.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [keeper.id], "failed restores must leave existing data intact")
        let restoredTemplatesAfterTamper = try await restored.angleTemplates(includeArchived: true)
        XCTAssertEqual(restoredTemplatesAfterTamper.count, 0)

        var limits = AppleExportLimits.standard
        limits.angleTemplates = 0
        do {
            _ = try await restored.restoreAppleBackup(from: data, limits: limits)
            XCTFail("template count above limit must reject")
        } catch { XCTAssertEqual(error as? AppleDataExportError, .tooLarge) }
        let stillKeeper = try await restored.athletes(includeArchived: true)
        XCTAssertEqual(stillKeeper.map(\.id), [keeper.id])
    }

    func testMediaBackupManifestCarriesSideOriginAndTemplates() async throws {
        let sourceDB = temporaryURL("sqlite"), imageDir = temporaryURL("images")
        let destinationDB = temporaryURL("sqlite"), destinationImages = temporaryURL("images")
        defer {
            for url in [sourceDB, imageDir, destinationDB, destinationImages] {
                try? FileManager.default.removeItem(at: url)
            }
        }
        let store = try SQLiteStore(databaseURL: sourceDB)
        let images = try PrivateAngleImageStore(directory: imageDir)
        let athlete = try await store.createAthlete(name: "Ana")
        let png = PNGTestSupport.png(width: 16, height: 16)
        let savedImage = try images.savePNG(png)
        let frame = try SavedAngleFrame(
            id: UUID(), ordinal: 0, assignedFrameIndex: 1, reportedFrameIndex: 1,
            assignedPtsUs: 1_000, reportedPtsUs: 1_000,
            encodedWidth: 16, encodedHeight: 16, presentationWidth: 16, presentationHeight: 16,
            rotationDegrees: 0, geometryVersion: 1, imageKey: savedImage.key,
            imageWidth: 16, imageHeight: 16, imageByteCount: Int64(png.count),
            imageSha256: PrivateAngleImageStore.sha256Hex(of: png),
            marks: [try SavedAngleMark(
                ordinal: 0, name: "Knee", colorArgb: 1, visible: true,
                pointAX: 1, pointAY: 1, pointBX: 8, pointBY: 1, pointCX: 8, pointCY: 8
            )]
        )
        let template = try AngleCustomTemplate(name: "Media Knee", baseTemplate: .kneeFlexion, defaultPreset: .kneeFlexion)
        _ = try await store.createAngleTemplate(template)
        let analysis = try SavedAngleAnalysis(
            sessionKey: "media-v10", ownerID: athlete.id, frames: [frame],
            placementTemplateKey: template.templateKey, side: .right, originSessionKey: "media-origin"
        )
        _ = try await store.saveAngleAnalysis(analysis)
        let archive = try await store.exportMediaBackup(imageStore: images, createdAt: Date(timeIntervalSince1970: 1_700_001_000))
        let entries = try StoredZipArchive.read(archive.data, maxEntries: 8)
        let manifest = try XCTUnwrap(entries.first(where: { $0.name == "manifest.json" })?.data)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: manifest) as? [String: Any])
        XCTAssertEqual(object["sourceSchemaVersion"] as? Int, 10)
        let angles = try XCTUnwrap(object["angleAnalyses"] as? [[String: Any]])
        XCTAssertEqual(angles.first?["side"] as? String, "RIGHT")
        XCTAssertEqual(angles.first?["originSessionKey"] as? String, "media-origin")
        let templates = try XCTUnwrap(object["angleTemplates"] as? [[String: Any]])
        XCTAssertEqual(templates.first?["name"] as? String, "Media Knee")

        // Full media restore into a fresh store/image directory carries the v10
        // sections alongside the rekeyed image.
        let restoredStore = try SQLiteStore(databaseURL: destinationDB)
        let restoredImages = try PrivateAngleImageStore(directory: destinationImages)
        let report = try await restoredStore.restoreAppleMediaBackup(
            from: archive.data, imageStore: restoredImages
        )
        XCTAssertEqual(report.sourceKind, .appleMediaV1)
        XCTAssertEqual(report.angleAnalysesImported, 1)
        XCTAssertEqual(report.angleTemplatesImported, 1)
        XCTAssertEqual(report.angleImagesRestored, 1)
        let restoredAnalysis = try await restoredStore.angleAnalysis(id: analysis.id)
        XCTAssertEqual(restoredAnalysis.side, .right)
        XCTAssertEqual(restoredAnalysis.originSessionKey, "media-origin")
        XCTAssertEqual(restoredAnalysis.placementTemplateKey, template.templateKey)
        let restoredTemplate = try await restoredStore.angleTemplate(id: template.id)
        XCTAssertEqual(restoredTemplate.name, "Media Knee")
        let restoredFrame = try XCTUnwrap(restoredAnalysis.frames.first)
        XCTAssertNotEqual(restoredFrame.imageKey, savedImage.key)
        let bytes = try restoredImages.readVerified(
            key: restoredFrame.imageKey,
            expectedSha256: restoredFrame.imageSha256,
            expectedByteCount: restoredFrame.imageByteCount
        )
        XCTAssertEqual(bytes, png)
    }
}
