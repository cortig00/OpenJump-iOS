import XCTest
@testable import OpenJumpCore

final class AppleMediaBackupTests: XCTestCase {
    private func temporaryURL(_ suffix: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("openjump-media-\(UUID().uuidString).\(suffix)")
    }

    private func pngData(width: UInt32 = 64, height: UInt32 = 48) -> Data {
        PNGTestSupport.png(width: width, height: height)
    }

    private func makeAngleAnalysis(
        ownerID: UUID,
        imageKey: String,
        imageData: Data
    ) throws -> SavedAngleAnalysis {
        let frame = try SavedAngleFrame(
            id: UUID(), ordinal: 0,
            assignedFrameIndex: 42, reportedFrameIndex: 42,
            assignedPtsUs: 1_000_000, reportedPtsUs: 1_000_000,
            encodedWidth: 64, encodedHeight: 48,
            presentationWidth: 64, presentationHeight: 48,
            rotationDegrees: 0, geometryVersion: 1,
            imageKey: imageKey,
            imageWidth: 64, imageHeight: 48,
            imageByteCount: Int64(imageData.count),
            imageSha256: PrivateAngleImageStore.sha256Hex(of: imageData),
            marks: [try SavedAngleMark(
                ordinal: 0, name: "Knee", colorArgb: 7, visible: true,
                pointAX: 10, pointAY: 10, pointBX: 30, pointBY: 10,
                pointCX: 30, pointCY: 30
            )]
        )
        return try SavedAngleAnalysis(
            sessionKey: "media-angle",
            ownerID: ownerID,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            revision: 1,
            frames: [frame],
            readingPreset: .kneeFlexion,
            readingFormula: .supplementary180,
            placementTemplateKey: "knee_flexion"
        )
    }

    private func populatedStore() async throws -> (
        store: SQLiteStore, athlete: Athlete, analysis: SavedAngleAnalysis,
        images: PrivateAngleImageStore, imageData: Data, dbURL: URL, imageURL: URL
    ) {
        let dbURL = temporaryURL("sqlite")
        let imageURL = temporaryURL("images")
        let store = try SQLiteStore(databaseURL: dbURL)
        let images = try PrivateAngleImageStore(directory: imageURL)
        let athlete = try await store.createAthlete(name: "Ana")
        let imageData = pngData()
        let saved = try images.savePNG(imageData)
        let analysis = try makeAngleAnalysis(ownerID: athlete.id, imageKey: saved.key, imageData: imageData)
        _ = try await store.saveAngleAnalysis(analysis)
        return (store, athlete, analysis, images, imageData, dbURL, imageURL)
    }

    func testExportMediaBackupContainsManifestAndAngleImage() async throws {
        let fixture = try await populatedStore()
        defer {
            try? FileManager.default.removeItem(at: fixture.dbURL)
            try? FileManager.default.removeItem(at: fixture.imageURL)
        }
        let result = try await fixture.store.exportMediaBackup(
            imageStore: fixture.images,
            createdAt: Date(timeIntervalSince1970: 1_700_001_000)
        )
        XCTAssertEqual(result.format, .mediaBackup)
        XCTAssertTrue(result.mediaIncluded)
        XCTAssertEqual(result.angleAnalysisCount, 1)
        XCTAssertEqual(result.angleImageCount, 1)
        XCTAssertGreaterThan(result.angleImageByteCount, 0)
        XCTAssertEqual(BackupDetector.detect(data: result.data), .appleMediaV1)

        let entries = try StoredZipArchive.read(result.data)
        XCTAssertEqual(entries.map(\.name).sorted(), [
            "images/\(fixture.analysis.frames[0].imageKey)", "manifest.json",
        ].sorted())
        let manifest = try XCTUnwrap(entries.first(where: { $0.name == "manifest.json" })?.data)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: manifest) as? [String: Any])
        XCTAssertEqual(object["mediaIncluded"] as? Bool, true)
        XCTAssertEqual(object["sourceSchemaVersion"] as? Int, 10)
        let angles = try XCTUnwrap(object["angleAnalyses"] as? [[String: Any]])
        XCTAssertEqual(angles.first?["readingPreset"] as? String, "kneeFlexion")
    }

    func testRestoreIntoFreshImageStorePublishesNewKeyAndPreservesConfiguration() async throws {
        let source = try await populatedStore()
        defer {
            try? FileManager.default.removeItem(at: source.dbURL)
            try? FileManager.default.removeItem(at: source.imageURL)
        }
        let archive = try await source.store.exportMediaBackup(imageStore: source.images)
        let destinationDB = temporaryURL("sqlite")
        let destinationImagesURL = temporaryURL("images")
        defer {
            try? FileManager.default.removeItem(at: destinationDB)
            try? FileManager.default.removeItem(at: destinationImagesURL)
        }
        let destinationStore = try SQLiteStore(databaseURL: destinationDB)
        let destinationImages = try PrivateAngleImageStore(directory: destinationImagesURL)
        let report = try await destinationStore.restoreAppleMediaBackup(
            from: archive.data,
            imageStore: destinationImages
        )
        XCTAssertEqual(report.sourceKind, .appleMediaV1)
        XCTAssertEqual(report.angleAnalysesImported, 1)
        XCTAssertEqual(report.angleImagesRestored, 1)
        XCTAssertEqual(report.angleImagesReused, 0)

        let restoredList = try await destinationStore.angleAnalyses()
        let restored = try XCTUnwrap(restoredList.first)
        XCTAssertEqual(restored.readingPreset, .kneeFlexion)
        XCTAssertEqual(restored.readingFormula, .supplementary180)
        XCTAssertEqual(restored.placementTemplateKey, "knee_flexion")
        let restoredFrame = try XCTUnwrap(restored.frames.first)
        XCTAssertNotEqual(restoredFrame.imageKey, source.analysis.frames[0].imageKey)
        let restoredData = try destinationImages.readVerified(
            key: restoredFrame.imageKey,
            expectedSha256: restoredFrame.imageSha256,
            expectedByteCount: restoredFrame.imageByteCount
        )
        XCTAssertEqual(restoredData, source.imageData)
    }

    func testSameDeviceRestoreReusesVerifiedImageKey() async throws {
        let fixture = try await populatedStore()
        defer {
            try? FileManager.default.removeItem(at: fixture.dbURL)
            try? FileManager.default.removeItem(at: fixture.imageURL)
        }
        let archive = try await fixture.store.exportMediaBackup(imageStore: fixture.images)
        let report = try await fixture.store.restoreAppleMediaBackup(
            from: archive.data,
            imageStore: fixture.images
        )
        XCTAssertEqual(report.angleImagesReused, 1)
        XCTAssertEqual(report.angleImagesRestored, 0)
        let restoredList = try await fixture.store.angleAnalyses()
        let restored = try XCTUnwrap(restoredList.first)
        XCTAssertEqual(restored, fixture.analysis)
    }

    func testTamperedImageAndMissingMediaAreRejectedWithoutTouchingExistingData() async throws {
        let fixture = try await populatedStore()
        defer {
            try? FileManager.default.removeItem(at: fixture.dbURL)
            try? FileManager.default.removeItem(at: fixture.imageURL)
        }
        let archive = try await fixture.store.exportMediaBackup(imageStore: fixture.images)
        let entries = try StoredZipArchive.read(archive.data)
        let imageEntry = try XCTUnwrap(entries.first(where: { $0.name != "manifest.json" }))
        var tamperedImage = imageEntry.data
        tamperedImage[tamperedImage.count - 1] ^= 0xFF
        let tamperedEntries = entries.map { entry -> StoredZipEntry in
            entry.name == imageEntry.name
                ? StoredZipEntry(name: entry.name, data: tamperedImage)
                : entry
        }
        let tampered = try StoredZipArchive.write(entries: tamperedEntries)
        XCTAssertEqual(BackupDetector.detect(data: tampered), .appleMediaV1)
        let destinationDB = temporaryURL("sqlite")
        let destinationImagesURL = temporaryURL("images")
        defer {
            try? FileManager.default.removeItem(at: destinationDB)
            try? FileManager.default.removeItem(at: destinationImagesURL)
        }
        let destinationStore = try SQLiteStore(databaseURL: destinationDB)
        let keeper = try await destinationStore.createAthlete(name: "Keeper")
        let destinationImages = try PrivateAngleImageStore(directory: destinationImagesURL)
        do {
            _ = try await destinationStore.restoreAppleMediaBackup(
                from: tampered,
                imageStore: destinationImages
            )
            XCTFail("tampered image must be rejected")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }
        let roster = try await destinationStore.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [keeper.id])

        let missingImage = try StoredZipArchive.write(entries: entries.filter { $0.name == "manifest.json" })
        do {
            _ = try await destinationStore.restoreAppleMediaBackup(
                from: missingImage,
                imageStore: destinationImages
            )
            XCTFail("missing image must be rejected")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        } 
    }

    func testMetadataOnlyRestoreRejectsMediaIncludedManifest() async throws {
        let fixture = try await populatedStore()
        defer {
            try? FileManager.default.removeItem(at: fixture.dbURL)
            try? FileManager.default.removeItem(at: fixture.imageURL)
        }
        let archive = try await fixture.store.exportMediaBackup(imageStore: fixture.images)
        let manifest = try XCTUnwrap(
            StoredZipArchive.read(archive.data).first(where: { $0.name == "manifest.json" })?.data
        )
        XCTAssertNil(BackupDetector.detect(data: manifest))
        let destinationURL = temporaryURL("sqlite")
        defer { try? FileManager.default.removeItem(at: destinationURL) }
        let destinationStore = try SQLiteStore(databaseURL: destinationURL)
        do {
            _ = try await destinationStore.restoreAppleBackup(from: manifest)
            XCTFail("metadata-only restore must not silently drop media")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }
    }

    func testRestoreCanReplaceBackupWhenOldImagesFillTheQuota() async throws {
        let source = try await populatedStore()
        defer {
            try? FileManager.default.removeItem(at: source.dbURL)
            try? FileManager.default.removeItem(at: source.imageURL)
        }
        let archive = try await source.store.exportMediaBackup(imageStore: source.images)
        let destinationDB = temporaryURL("sqlite")
        let destinationImagesURL = temporaryURL("images")
        defer {
            try? FileManager.default.removeItem(at: destinationDB)
            try? FileManager.default.removeItem(at: destinationImagesURL)
        }
        let destinationStore = try SQLiteStore(databaseURL: destinationDB)
        let destinationImages = try PrivateAngleImageStore(directory: destinationImagesURL)
        let oldKey = UUID().uuidString.lowercased() + ".png"
        let oldURL = destinationImagesURL.appendingPathComponent(oldKey)
        XCTAssertTrue(FileManager.default.createFile(atPath: oldURL.path, contents: nil))
        let handle = try FileHandle(forWritingTo: oldURL)
        try handle.truncate(atOffset: UInt64(PrivateAngleImageStore.maxTotalBytes - 1))
        try handle.close()

        let report = try await destinationStore.restoreAppleMediaBackup(
            from: archive.data,
            imageStore: destinationImages
        )
        XCTAssertEqual(report.angleImagesRestored, 1)
        XCTAssertEqual(try destinationImages.storedPNGKeys().count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldURL.path))
    }
}
