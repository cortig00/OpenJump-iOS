import XCTest
@testable import OpenJumpCore

/// P2-9 streaming media backup with optional archived videos, partial video
/// restore, integrity checks and rollback safety.
final class AppleMediaVideoBackupTests: XCTestCase {
    private func tempDir(_ label: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-mvb-\(label)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func payload(_ count: Int, seed: Int = 1) -> Data {
        var data = Data(count: count)
        for index in 0..<count { data[index] = UInt8((index &* 29 &+ seed &* 13) & 0xFF) }
        return data
    }

    private struct Fixture {
        let root: URL
        let store: SQLiteStore
        let images: PrivateAngleImageStore
        let dirs: ArchivedVideoDirectories
        let athlete: Athlete
        let measurementID: UUID
        let analysisID: UUID
        let encoderID: UUID
        let videoBytes: Data
        let videoSHA: String
        let encoderBytes: Data
        let imageBytes: Data
        let imageKey: String

        func cleanup() { try? FileManager.default.removeItem(at: root) }
    }

    private func makeFixture(withVideo: Bool = true) async throws -> Fixture {
        let root = tempDir("fixture")
        let store = try SQLiteStore(databaseURL: root.appendingPathComponent("db.sqlite"))
        let images = try PrivateAngleImageStore(directory: root.appendingPathComponent("images", isDirectory: true))
        let dirs = ArchivedVideoDirectories(
            jump: root.appendingPathComponent("SavedJumpVideos", isDirectory: true),
            encoder: root.appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        )
        let athlete = try await store.createAthlete(name: "Ana")
        let saved = try await store.save(SavedMeasurement(
            sessionKey: "jump-video", ownerID: athlete.id, protocolKey: .sj,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 32, ordinal: 0)]
        ))
        let png = PNGTestSupport.png(width: 32, height: 24)
        let storedImage = try images.savePNG(png)
        let frame = try SavedAngleFrame(
            id: UUID(), ordinal: 0, assignedFrameIndex: 3, reportedFrameIndex: 3,
            assignedPtsUs: 100_000, reportedPtsUs: 100_000,
            encodedWidth: 32, encodedHeight: 24, presentationWidth: 32, presentationHeight: 24,
            rotationDegrees: 0, geometryVersion: 1, imageKey: storedImage.key,
            imageWidth: 32, imageHeight: 24, imageByteCount: Int64(png.count),
            imageSha256: storedImage.sha256,
            marks: [try SavedAngleMark(
                ordinal: 0, name: "Knee", colorArgb: 7, visible: true,
                pointAX: 2, pointAY: 2, pointBX: 16, pointBY: 2, pointCX: 16, pointCY: 16
            )]
        )
        let analysis = try SavedAngleAnalysis(
            sessionKey: "mvb-angle", ownerID: athlete.id,
            createdAt: Date(timeIntervalSince1970: 1_700_000_100), revision: 1,
            frames: [frame], readingPreset: .kneeFlexion,
            readingFormula: .supplementary180, placementTemplateKey: "knee_flexion",
            side: .left
        )
        _ = try await store.saveAngleAnalysis(analysis)

        let encoder = SavedEncoderSession(
            sessionKey: "enc-video", ownerID: athlete.id, exercise: .squat, loadKg: 60,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_200), timingMode: .realTime,
            repetitions: []
        )
        let savedEncoder = try await store.saveEncoderSession(encoder)
        let videoBytes = payload(1_600_000, seed: 5)
        let encoderBytes = payload(300_000, seed: 9)
        if withVideo {
            let source = root.appendingPathComponent("source.mov")
            try videoBytes.write(to: source)
            _ = try ArchivedVideoStore.archive(
                sourceURL: source, kind: .jump, entityID: saved.id, baseDirectory: dirs.jump
            )
            let encSource = root.appendingPathComponent("encoder.mov")
            try encoderBytes.write(to: encSource)
            _ = try ArchivedVideoStore.archive(
                sourceURL: encSource, kind: .encoder, entityID: savedEncoder.id, baseDirectory: dirs.encoder
            )
        }
        return Fixture(
            root: root, store: store, images: images, dirs: dirs, athlete: athlete,
            measurementID: saved.id, analysisID: analysis.id, encoderID: savedEncoder.id,
            videoBytes: videoBytes, videoSHA: PrivateAngleImageStore.sha256Hex(of: videoBytes),
            encoderBytes: encoderBytes,
            imageBytes: png, imageKey: storedImage.key
        )
    }

    func testStreamingExportIncludesVideosAndRestoresIntoFreshStore() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        let outDir = tempDir("out")
        defer { try? FileManager.default.removeItem(at: outDir) }
        let zipURL = outDir.appendingPathComponent("backup.zip")
        var progressValues: [Double] = []
        let summary = try await fixture.store.exportMediaBackup(
            to: zipURL, imageStore: fixture.images,
            includeArchivedVideos: true, archivedVideos: fixture.dirs,
            createdAt: Date(timeIntervalSince1970: 1_700_002_000),
            progress: { progressValues.append($0) }
        )
        XCTAssertEqual(summary.angleImageCount, 1)
        XCTAssertEqual(summary.archivedVideoCount, 2)
        XCTAssertEqual(
            summary.archivedVideoByteCount,
            Int64(fixture.videoBytes.count + fixture.encoderBytes.count)
        )
        XCTAssertEqual(progressValues.last, 1)
        XCTAssertEqual(SQLiteStore.detectBackup(at: zipURL), .appleMediaV1)

        let reader = try StoredZipStreamReader.open(
            url: zipURL, maxEntries: 10, maxEntryBytes: 10_000_000, maxTotalEntryBytes: 10_000_000
        )
        XCTAssertEqual(reader.entries.map(\.name).sorted(), [
            "images/\(fixture.imageKey)",
            "manifest.json",
            "videos/encoder/\(fixture.encoderID.uuidString.lowercased())/video.mov",
            "videos/jump/\(fixture.measurementID.uuidString.lowercased())/video.mov",
        ].sorted())
        XCTAssertEqual(reader.entries.last?.name, "manifest.json", "manifest is written last after video hashes")
        let manifest = try JSONSerialization.jsonObject(
            with: reader.readData(for: try XCTUnwrap(reader.entry(named: "manifest.json")), maxBytes: 1_000_000)
        ) as? [String: Any]
        XCTAssertEqual(manifest?["videosIncluded"] as? Bool, true)
        let videos = try XCTUnwrap(manifest?["archivedVideos"] as? [[String: Any]])
        XCTAssertEqual(videos.count, 2)
        let jumpVideo = try XCTUnwrap(videos.first { ($0["kind"] as? String) == "jump" })
        XCTAssertEqual(jumpVideo["id"] as? String, fixture.measurementID.uuidString)
        XCTAssertEqual(jumpVideo["fileName"] as? String, "video.mov")
        XCTAssertEqual(jumpVideo["byteCount"] as? Int64, Int64(fixture.videoBytes.count))
        XCTAssertEqual(jumpVideo["sha256"] as? String, fixture.videoSHA)
        let encoderVideo = try XCTUnwrap(videos.first { ($0["kind"] as? String) == "encoder" })
        XCTAssertEqual(encoderVideo["id"] as? String, fixture.encoderID.uuidString)
        XCTAssertEqual(encoderVideo["byteCount"] as? Int64, Int64(fixture.encoderBytes.count))
        XCTAssertEqual(encoderVideo["sha256"] as? String, PrivateAngleImageStore.sha256Hex(of: fixture.encoderBytes))

        // Restore into fresh store/images/video dirs, seeding an orphan old video that must be replaced.
        let destRoot = tempDir("dest")
        defer { try? FileManager.default.removeItem(at: destRoot) }
        let destStore = try SQLiteStore(databaseURL: destRoot.appendingPathComponent("db.sqlite"))
        let destImages = try PrivateAngleImageStore(directory: destRoot.appendingPathComponent("images", isDirectory: true))
        let destDirs = ArchivedVideoDirectories(
            jump: destRoot.appendingPathComponent("SavedJumpVideos", isDirectory: true),
            encoder: destRoot.appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        )
        let staleDir = destDirs.jump.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staleDir, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: staleDir.appendingPathComponent("video.mp4"))
        let report = try await destStore.restoreAppleMediaBackup(
            from: zipURL, imageStore: destImages, archivedVideos: destDirs
        )
        XCTAssertEqual(report.sourceKind, .appleMediaV1)
        XCTAssertEqual(report.angleAnalysesImported, 1)
        XCTAssertEqual(report.angleImagesRestored, 1)
        XCTAssertEqual(report.archivedVideosRestored, 2)
        XCTAssertEqual(report.archivedVideosSkipped, 0)
        let restoredVideo = try XCTUnwrap(ArchivedVideoStore.videoFile(
            kind: .jump, entityID: fixture.measurementID, baseDirectory: destDirs.jump
        ))
        XCTAssertEqual(try Data(contentsOf: restoredVideo.url), fixture.videoBytes)
        let restoredEncoderVideo = try XCTUnwrap(ArchivedVideoStore.videoFile(
            kind: .encoder, entityID: fixture.encoderID, baseDirectory: destDirs.encoder
        ))
        XCTAssertEqual(try Data(contentsOf: restoredEncoderVideo.url), fixture.encoderBytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleDir.path), "stale video folders replaced")
        let restored = try await destStore.angleAnalysis(id: fixture.analysisID)
        XCTAssertEqual(restored.side, .left)
        let frame = try XCTUnwrap(restored.frames.first)
        XCTAssertNotEqual(frame.imageKey, fixture.imageKey)
        let restoredImage = try destImages.readVerified(
            key: frame.imageKey, expectedSha256: frame.imageSha256, expectedByteCount: frame.imageByteCount
        )
        XCTAssertEqual(restoredImage, fixture.imageBytes)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: destRoot.path)
        XCTAssertFalse(leftovers.contains { $0.contains(".restore-") || $0.contains(".old-") })
    }

    func testPartialRestoreSkipsVideosAndPreservesExistingArchive() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        let outDir = tempDir("out")
        defer { try? FileManager.default.removeItem(at: outDir) }
        let zipURL = outDir.appendingPathComponent("backup.zip")
        _ = try await fixture.store.exportMediaBackup(
            to: zipURL, imageStore: fixture.images,
            includeArchivedVideos: true, archivedVideos: fixture.dirs
        )

        // Destination has an existing video for another entity; partial restore must leave it untouched.
        let destRoot = tempDir("dest")
        defer { try? FileManager.default.removeItem(at: destRoot) }
        let destStore = try SQLiteStore(databaseURL: destRoot.appendingPathComponent("db.sqlite"))
        let destImages = try PrivateAngleImageStore(directory: destRoot.appendingPathComponent("images", isDirectory: true))
        let destDirs = ArchivedVideoDirectories(
            jump: destRoot.appendingPathComponent("SavedJumpVideos", isDirectory: true),
            encoder: destRoot.appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        )
        let existingID = UUID()
        let existingSource = tempDir("existing")
        defer { try? FileManager.default.removeItem(at: existingSource) }
        let existingBytes = Data("keep-me".utf8)
        let sourceURL = existingSource.appendingPathComponent("clip.mov")
        try existingBytes.write(to: sourceURL)
        _ = try ArchivedVideoStore.archive(
            sourceURL: sourceURL, kind: .jump, entityID: existingID, baseDirectory: destDirs.jump
        )
        let report = try await destStore.restoreAppleMediaBackup(
            from: zipURL, imageStore: destImages, archivedVideos: destDirs,
            options: AppleMediaRestoreOptions(restoreArchivedVideos: false)
        )
        XCTAssertEqual(report.archivedVideosSkipped, 2)
        XCTAssertEqual(report.archivedVideosRestored, 0)
        XCTAssertEqual(report.angleAnalysesImported, 1)
        let kept = try XCTUnwrap(ArchivedVideoStore.videoFile(
            kind: .jump, entityID: existingID, baseDirectory: destDirs.jump
        ))
        XCTAssertEqual(try Data(contentsOf: kept.url), existingBytes)
        XCTAssertNil(ArchivedVideoStore.videoFile(
            kind: .jump, entityID: fixture.measurementID, baseDirectory: destDirs.jump
        ))
        // Partial restore without a video target works too.
        let destRoot2 = tempDir("dest2")
        defer { try? FileManager.default.removeItem(at: destRoot2) }
        let destStore2 = try SQLiteStore(databaseURL: destRoot2.appendingPathComponent("db.sqlite"))
        let destImages2 = try PrivateAngleImageStore(directory: destRoot2.appendingPathComponent("images", isDirectory: true))
        let report2 = try await destStore2.restoreAppleMediaBackup(
            from: zipURL, imageStore: destImages2, archivedVideos: nil,
            options: AppleMediaRestoreOptions(restoreArchivedVideos: false)
        )
        XCTAssertEqual(report2.archivedVideosSkipped, 2)
        XCTAssertEqual(report2.angleAnalysesImported, 1)
    }

    func testAngleOnlyAndOldBackupLeaveExistingVideosUntouched() async throws {
        let fixture = try await makeFixture(withVideo: false)
        defer { fixture.cleanup() }
        let outDir = tempDir("out")
        defer { try? FileManager.default.removeItem(at: outDir) }
        let zipURL = outDir.appendingPathComponent("angles.zip")
        let summary = try await fixture.store.exportMediaBackup(
            to: zipURL, imageStore: fixture.images, includeArchivedVideos: false
        )
        XCTAssertEqual(summary.archivedVideoCount, 0)
        XCTAssertEqual(SQLiteStore.detectBackup(at: zipURL), .appleMediaV1)
        let reader = try StoredZipStreamReader.open(
            url: zipURL, maxEntries: 5, maxEntryBytes: 10_000_000, maxTotalEntryBytes: 10_000_000
        )
        let manifest = try JSONSerialization.jsonObject(
            with: reader.readData(for: try XCTUnwrap(reader.entry(named: "manifest.json")), maxBytes: 1_000_000)
        ) as? [String: Any]
        XCTAssertNil(manifest?["archivedVideos"])
        XCTAssertNil(manifest?["videosIncluded"])

        let destRoot = tempDir("dest")
        defer { try? FileManager.default.removeItem(at: destRoot) }
        let destStore = try SQLiteStore(databaseURL: destRoot.appendingPathComponent("db.sqlite"))
        let destImages = try PrivateAngleImageStore(directory: destRoot.appendingPathComponent("images", isDirectory: true))
        let destDirs = ArchivedVideoDirectories(
            jump: destRoot.appendingPathComponent("SavedJumpVideos", isDirectory: true),
            encoder: destRoot.appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        )
        let existingID = UUID()
        let sourceDir = tempDir("existing")
        defer { try? FileManager.default.removeItem(at: sourceDir) }
        let src = sourceDir.appendingPathComponent("clip.mov")
        try Data("old-video".utf8).write(to: src)
        _ = try ArchivedVideoStore.archive(
            sourceURL: src, kind: .encoder, entityID: existingID, baseDirectory: destDirs.encoder
        )
        let report = try await destStore.restoreAppleMediaBackup(
            from: zipURL, imageStore: destImages, archivedVideos: destDirs
        )
        XCTAssertEqual(report.archivedVideosRestored, 0)
        XCTAssertEqual(report.archivedVideosSkipped, 0)
        let kept = try XCTUnwrap(ArchivedVideoStore.videoFile(
            kind: .encoder, entityID: existingID, baseDirectory: destDirs.encoder
        ))
        XCTAssertEqual(try Data(contentsOf: kept.url), Data("old-video".utf8))
    }

    func testTamperedVideoFailsAtomicallyAndPreservesExistingData() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        let outDir = tempDir("out")
        defer { try? FileManager.default.removeItem(at: outDir) }
        let zipURL = outDir.appendingPathComponent("backup.zip")
        _ = try await fixture.store.exportMediaBackup(
            to: zipURL, imageStore: fixture.images,
            includeArchivedVideos: true, archivedVideos: fixture.dirs
        )
        // Flip one payload byte inside the stored video entry.
        var bytes = try Data(contentsOf: zipURL)
        let range = try XCTUnwrap(bytes.range(of: fixture.videoBytes))
        bytes[range.lowerBound] ^= 0xFF
        let tamperedURL = outDir.appendingPathComponent("tampered.zip")
        try bytes.write(to: tamperedURL)

        let destRoot = tempDir("dest")
        defer { try? FileManager.default.removeItem(at: destRoot) }
        let destStore = try SQLiteStore(databaseURL: destRoot.appendingPathComponent("db.sqlite"))
        let keeper = try await destStore.createAthlete(name: "Keeper")
        let destImages = try PrivateAngleImageStore(directory: destRoot.appendingPathComponent("images", isDirectory: true))
        let destDirs = ArchivedVideoDirectories(
            jump: destRoot.appendingPathComponent("SavedJumpVideos", isDirectory: true),
            encoder: destRoot.appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        )
        let oldID = UUID()
        let sourceDir = tempDir("old")
        defer { try? FileManager.default.removeItem(at: sourceDir) }
        let src = sourceDir.appendingPathComponent("old.mov")
        try Data("keeper-video".utf8).write(to: src)
        _ = try ArchivedVideoStore.archive(
            sourceURL: src, kind: .jump, entityID: oldID, baseDirectory: destDirs.jump
        )
        do {
            _ = try await destStore.restoreAppleMediaBackup(
                from: tamperedURL, imageStore: destImages, archivedVideos: destDirs
            )
            XCTFail("tampered video must be rejected")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }
        let roster = try await destStore.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [keeper.id])
        let restoredAnalyses = try await destStore.angleAnalyses()
        XCTAssertEqual(restoredAnalyses.count, 0)
        let preserved = try XCTUnwrap(ArchivedVideoStore.videoFile(
            kind: .jump, entityID: oldID, baseDirectory: destDirs.jump
        ))
        XCTAssertEqual(try Data(contentsOf: preserved.url), Data("keeper-video".utf8))
        let rootEntries = try FileManager.default.contentsOfDirectory(atPath: destRoot.path)
        XCTAssertFalse(rootEntries.contains { $0.contains(".restore-") || $0.contains(".old-") })
        XCTAssertEqual(try destImages.storedPNGKeys().count, 0)
    }

    func testLimitsAndMissingTargetRejected() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        let outDir = tempDir("out")
        defer { try? FileManager.default.removeItem(at: outDir) }
        let zipURL = outDir.appendingPathComponent("backup.zip")
        var noVideos = AppleExportLimits.standard
        noVideos.archivedVideos = 0
        do {
            _ = try await fixture.store.exportMediaBackup(
                to: zipURL, imageStore: fixture.images,
                includeArchivedVideos: true, archivedVideos: fixture.dirs, limits: noVideos
            )
            XCTFail("video count over limit must fail")
        } catch { XCTAssertEqual(error as? AppleDataExportError, .tooLarge) }
        var tooSmall = AppleExportLimits.standard
        tooSmall.maxArchivedVideoBytes = Int64(fixture.videoBytes.count + fixture.encoderBytes.count - 1)
        do {
            _ = try await fixture.store.exportMediaBackup(
                to: zipURL, imageStore: fixture.images,
                includeArchivedVideos: true, archivedVideos: fixture.dirs, limits: tooSmall
            )
            XCTFail("video bytes over limit must fail")
        } catch { XCTAssertEqual(error as? AppleDataExportError, .tooLarge) }
        do {
            _ = try await fixture.store.exportMediaBackup(
                to: zipURL, imageStore: fixture.images,
                includeArchivedVideos: true, archivedVideos: nil
            )
            XCTFail("missing video directories must fail when videos requested")
        } catch { XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: zipURL.path))

        _ = try await fixture.store.exportMediaBackup(
            to: zipURL, imageStore: fixture.images,
            includeArchivedVideos: true, archivedVideos: fixture.dirs
        )
        let destRoot = tempDir("dest")
        defer { try? FileManager.default.removeItem(at: destRoot) }
        let destStore = try SQLiteStore(databaseURL: destRoot.appendingPathComponent("db.sqlite"))
        let destImages = try PrivateAngleImageStore(directory: destRoot.appendingPathComponent("images", isDirectory: true))
        do {
            _ = try await destStore.restoreAppleMediaBackup(
                from: zipURL, imageStore: destImages, archivedVideos: nil
            )
            XCTFail("restoring videos without target directories must fail")
        } catch { XCTAssertEqual(error as? AppleDataExportError, .mediaUnavailable) }
        let destRoster = try await destStore.athletes(includeArchived: true)
        XCTAssertEqual(destRoster.count, 0)
        var restoreLimits = AppleExportLimits.standard
        restoreLimits.maxArchivedVideoBytes = Int64(fixture.videoBytes.count + fixture.encoderBytes.count - 1)
        do {
            _ = try await destStore.restoreAppleMediaBackup(
                from: zipURL, imageStore: destImages,
                archivedVideos: ArchivedVideoDirectories(
                    jump: destRoot.appendingPathComponent("j", isDirectory: true),
                    encoder: destRoot.appendingPathComponent("e", isDirectory: true)
                ),
                limits: restoreLimits
            )
            XCTFail("restoring video above limit must fail")
        } catch {
            XCTAssertTrue(error as? AppleDataExportError == .tooLarge || error as? AppleDataExportError == .invalidSnapshot)
        }
        let destRosterAfterLimit = try await destStore.athletes(includeArchived: true)
        XCTAssertEqual(destRosterAfterLimit.count, 0)
    }

    func testManifestBudgetMatchesExportRestoreAndDetect() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        let outDir = tempDir("budget")
        defer { try? FileManager.default.removeItem(at: outDir) }
        let angleURL = outDir.appendingPathComponent("angles.zip")
        let videoURL = outDir.appendingPathComponent("videos.zip")
        let fixedDate = Date(timeIntervalSince1970: 1_700_003_000)
        _ = try await fixture.store.exportMediaBackup(
            to: angleURL, imageStore: fixture.images, includeArchivedVideos: false, createdAt: fixedDate
        )
        _ = try await fixture.store.exportMediaBackup(
            to: videoURL, imageStore: fixture.images,
            includeArchivedVideos: true, archivedVideos: fixture.dirs, createdAt: fixedDate
        )
        func manifest(_ url: URL) throws -> Data {
            let reader = try StoredZipStreamReader.open(
                url: url, maxEntries: 10, maxEntryBytes: 10_000_000, maxTotalEntryBytes: 100_000_000
            )
            return try reader.readData(
                for: try XCTUnwrap(reader.entry(named: "manifest.json")), maxBytes: 10_000_000
            )
        }
        let angleManifest = try manifest(angleURL)
        let videoManifest = try manifest(videoURL)
        XCTAssertGreaterThan(videoManifest.count, angleManifest.count)

        // maxBytes big enough for plain metadata but not for the injected
        // archived-video section: export must fail, never emit an archive that
        // restore/detect would reject.
        var tight = AppleExportLimits.standard
        tight.maxBytes = angleManifest.count
        let rejectedURL = outDir.appendingPathComponent("rejected.zip")
        do {
            _ = try await fixture.store.exportMediaBackup(
                to: rejectedURL, imageStore: fixture.images,
                includeArchivedVideos: true, archivedVideos: fixture.dirs,
                createdAt: fixedDate, limits: tight
            )
            XCTFail("manifest growth beyond maxBytes must be rejected at export")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .tooLarge)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: rejectedURL.path))

        // Exactly enough maxBytes for the video manifest: export, detect and
        // restore all agree.
        var exact = AppleExportLimits.standard
        exact.maxBytes = videoManifest.count
        let exactURL = outDir.appendingPathComponent("exact.zip")
        let summary = try await fixture.store.exportMediaBackup(
            to: exactURL, imageStore: fixture.images,
            includeArchivedVideos: true, archivedVideos: fixture.dirs,
            createdAt: fixedDate, limits: exact
        )
        XCTAssertEqual(summary.archivedVideoCount, 2)
        XCTAssertEqual(SQLiteStore.detectBackup(at: exactURL), .appleMediaV1)
        XCTAssertTrue(SQLiteStore.mediaBackupHasVideoSection(at: exactURL))
        let destRoot = tempDir("budget-dest")
        defer { try? FileManager.default.removeItem(at: destRoot) }
        let destStore = try SQLiteStore(databaseURL: destRoot.appendingPathComponent("db.sqlite"))
        let destImages = try PrivateAngleImageStore(directory: destRoot.appendingPathComponent("images", isDirectory: true))
        let destDirs = ArchivedVideoDirectories(
            jump: destRoot.appendingPathComponent("SavedJumpVideos", isDirectory: true),
            encoder: destRoot.appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        )
        let report = try await destStore.restoreAppleMediaBackup(
            from: exactURL, imageStore: destImages, archivedVideos: destDirs, limits: exact
        )
        XCTAssertEqual(report.archivedVideosRestored, 2)
        XCTAssertEqual(report.angleImagesRestored, 1)
    }

    func testVideoEnabledBackupWithEmptyVideoListClearsExistingFolders() async throws {
        let fixture = try await makeFixture(withVideo: false)
        defer { fixture.cleanup() }
        let outDir = tempDir("empty-out")
        defer { try? FileManager.default.removeItem(at: outDir) }
        let zipURL = outDir.appendingPathComponent("empty-videos.zip")
        let summary = try await fixture.store.exportMediaBackup(
            to: zipURL, imageStore: fixture.images,
            includeArchivedVideos: true, archivedVideos: fixture.dirs
        )
        XCTAssertEqual(summary.archivedVideoCount, 0)
        // Empty list still belongs to a video-enabled section: it can replace
        // folder contents, so the import UI must offer the opt-out.
        XCTAssertTrue(SQLiteStore.mediaBackupHasVideoSection(at: zipURL))
        let destRoot = tempDir("empty-dest")
        defer { try? FileManager.default.removeItem(at: destRoot) }
        let destStore = try SQLiteStore(databaseURL: destRoot.appendingPathComponent("db.sqlite"))
        let destImages = try PrivateAngleImageStore(directory: destRoot.appendingPathComponent("images", isDirectory: true))
        let destDirs = ArchivedVideoDirectories(
            jump: destRoot.appendingPathComponent("SavedJumpVideos", isDirectory: true),
            encoder: destRoot.appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        )
        let oldID = UUID()
        let sourceDir = tempDir("empty-source")
        defer { try? FileManager.default.removeItem(at: sourceDir) }
        let source = sourceDir.appendingPathComponent("old.mov")
        try Data("old".utf8).write(to: source)
        _ = try ArchivedVideoStore.archive(
            sourceURL: source, kind: .encoder, entityID: oldID, baseDirectory: destDirs.encoder
        )
        let report = try await destStore.restoreAppleMediaBackup(
            from: zipURL, imageStore: destImages, archivedVideos: destDirs
        )
        XCTAssertEqual(report.archivedVideosRestored, 0)
        XCTAssertEqual(report.archivedVideosSkipped, 0)
        // The video-enabled backup mirrors an empty archive set: the old
        // folder is replaced by an empty base directory.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destDirs.encoder.path), [])
        XCTAssertNil(ArchivedVideoStore.videoFile(
            kind: .encoder, entityID: oldID, baseDirectory: destDirs.encoder
        ))

        // Opting out on the same empty-list backup preserves existing videos
        // and reports zero skipped (there are none in the manifest).
        let destRoot2 = tempDir("empty-dest-partial")
        defer { try? FileManager.default.removeItem(at: destRoot2) }
        let destStore2 = try SQLiteStore(databaseURL: destRoot2.appendingPathComponent("db.sqlite"))
        let destImages2 = try PrivateAngleImageStore(directory: destRoot2.appendingPathComponent("images", isDirectory: true))
        let destDirs2 = ArchivedVideoDirectories(
            jump: destRoot2.appendingPathComponent("SavedJumpVideos", isDirectory: true),
            encoder: destRoot2.appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        )
        _ = try ArchivedVideoStore.archive(
            sourceURL: source, kind: .encoder, entityID: oldID, baseDirectory: destDirs2.encoder
        )
        let partial = try await destStore2.restoreAppleMediaBackup(
            from: zipURL, imageStore: destImages2, archivedVideos: destDirs2,
            options: AppleMediaRestoreOptions(restoreArchivedVideos: false)
        )
        XCTAssertEqual(partial.archivedVideosSkipped, 0)
        XCTAssertEqual(partial.archivedVideosRestored, 0)
        let kept = try XCTUnwrap(ArchivedVideoStore.videoFile(
            kind: .encoder, entityID: oldID, baseDirectory: destDirs2.encoder
        ))
        XCTAssertEqual(try Data(contentsOf: kept.url), Data("old".utf8))
    }

    func testDuplicateVideoEntityManifestRejected() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        let outDir = tempDir("dup-video")
        defer { try? FileManager.default.removeItem(at: outDir) }
        let goodURL = outDir.appendingPathComponent("good.zip")
        _ = try await fixture.store.exportMediaBackup(
            to: goodURL, imageStore: fixture.images,
            includeArchivedVideos: true, archivedVideos: fixture.dirs
        )
        let reader = try StoredZipStreamReader.open(
            url: goodURL, maxEntries: 10, maxEntryBytes: 10_000_000, maxTotalEntryBytes: 100_000_000
        )
        var manifestDict = try XCTUnwrap(JSONSerialization.jsonObject(
            with: reader.readData(for: try XCTUnwrap(reader.entry(named: "manifest.json")), maxBytes: 1_000_000)
        ) as? [String: Any])
        var videos = try XCTUnwrap(manifestDict["archivedVideos"] as? [[String: Any]])
        // Same (kind,id) with a different file name -> different ZIP name but
        // two files for one lookup key; must be rejected.
        var duplicate = try XCTUnwrap(videos.first)
        duplicate["fileName"] = "video.mp4"
        videos.append(duplicate)
        manifestDict["archivedVideos"] = videos
        let manifestData = try JSONSerialization.data(withJSONObject: manifestDict, options: [.sortedKeys])
        let badURL = outDir.appendingPathComponent("dup.zip")
        let writer = try StoredZipStreamWriter(
            destination: badURL, maxTotalBytes: 100_000_000,
            maxEntryBytes: 10_000_000, maxEntries: 10
        )
        for entry in reader.entries where entry.name != "manifest.json" {
            let data = try reader.readData(for: entry, maxBytes: 10_000_000)
            try writer.add(StoredZipWriteEntry(name: entry.name, data: data))
        }
        try writer.add(StoredZipWriteEntry(name: "manifest.json", data: manifestData))
        _ = try writer.finish()
        let destRoot = tempDir("dup-dest")
        defer { try? FileManager.default.removeItem(at: destRoot) }
        let destStore = try SQLiteStore(databaseURL: destRoot.appendingPathComponent("db.sqlite"))
        let destImages = try PrivateAngleImageStore(directory: destRoot.appendingPathComponent("images", isDirectory: true))
        let destDirs = ArchivedVideoDirectories(
            jump: destRoot.appendingPathComponent("SavedJumpVideos", isDirectory: true),
            encoder: destRoot.appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        )
        do {
            _ = try await destStore.restoreAppleMediaBackup(
                from: badURL, imageStore: destImages, archivedVideos: destDirs
            )
            XCTFail("duplicate (kind,id) videos must be rejected")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }
        let roster = try await destStore.athletes(includeArchived: true)
        XCTAssertEqual(roster.count, 0)
        XCTAssertEqual(try destImages.storedPNGKeys().count, 0)
    }

    func testDBValidationFailureAfterSwapRollsBackVideosImagesAndStaging() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        let outDir = tempDir("rollback-out")
        defer { try? FileManager.default.removeItem(at: outDir) }
        let goodURL = outDir.appendingPathComponent("good.zip")
        _ = try await fixture.store.exportMediaBackup(
            to: goodURL, imageStore: fixture.images,
            includeArchivedVideos: true, archivedVideos: fixture.dirs
        )
        let reader = try StoredZipStreamReader.open(
            url: goodURL, maxEntries: 10, maxEntryBytes: 10_000_000, maxTotalEntryBytes: 100_000_000
        )
        var manifestDict = try XCTUnwrap(JSONSerialization.jsonObject(
            with: reader.readData(for: try XCTUnwrap(reader.entry(named: "manifest.json")), maxBytes: 1_000_000)
        ) as? [String: Any])
        var athletes = try XCTUnwrap(manifestDict["athletes"] as? [[String: Any]])
        athletes.append(try XCTUnwrap(athletes.first))
        manifestDict["athletes"] = athletes
        let badManifest = try JSONSerialization.data(withJSONObject: manifestDict, options: [.sortedKeys])
        let badURL = outDir.appendingPathComponent("bad-db.zip")
        let writer = try StoredZipStreamWriter(
            destination: badURL, maxTotalBytes: 100_000_000,
            maxEntryBytes: 10_000_000, maxEntries: 10
        )
        // Images/videos payloads stay valid; the manifest has duplicate
        // athlete IDs, so only DB preflight inside restoreAppleBackupImpl fails
        // after videos have been swapped in.
        for entry in reader.entries where entry.name != "manifest.json" {
            let data = try reader.readData(for: entry, maxBytes: 10_000_000)
            try writer.add(StoredZipWriteEntry(name: entry.name, data: data))
        }
        try writer.add(StoredZipWriteEntry(name: "manifest.json", data: badManifest))
        _ = try writer.finish()

        let destRoot = tempDir("rollback-dest")
        defer { try? FileManager.default.removeItem(at: destRoot) }
        let destStore = try SQLiteStore(databaseURL: destRoot.appendingPathComponent("db.sqlite"))
        let keeper = try await destStore.createAthlete(name: "Keeper")
        let destImages = try PrivateAngleImageStore(directory: destRoot.appendingPathComponent("images", isDirectory: true))
        let destDirs = ArchivedVideoDirectories(
            jump: destRoot.appendingPathComponent("SavedJumpVideos", isDirectory: true),
            encoder: destRoot.appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        )
        let oldID = UUID()
        let sourceDir = tempDir("rollback-source")
        defer { try? FileManager.default.removeItem(at: sourceDir) }
        let src = sourceDir.appendingPathComponent("keepers.mov")
        let keeperBytes = Data("keeper-video".utf8)
        try keeperBytes.write(to: src)
        _ = try ArchivedVideoStore.archive(
            sourceURL: src, kind: .jump, entityID: oldID, baseDirectory: destDirs.jump
        )
        do {
            _ = try await destStore.restoreAppleMediaBackup(
                from: badURL, imageStore: destImages, archivedVideos: destDirs
            )
            XCTFail("duplicate athlete manifest must fail restore")
        } catch {
            XCTAssertEqual(error as? AppleDataExportError, .invalidSnapshot)
        }
        let roster = try await destStore.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [keeper.id])
        let analyses = try await destStore.angleAnalyses()
        XCTAssertEqual(analyses.count, 0)
        let kept = try XCTUnwrap(ArchivedVideoStore.videoFile(
            kind: .jump, entityID: oldID, baseDirectory: destDirs.jump
        ))
        XCTAssertEqual(try Data(contentsOf: kept.url), keeperBytes)
        XCTAssertNil(ArchivedVideoStore.videoFile(
            kind: .encoder, entityID: fixture.encoderID, baseDirectory: destDirs.encoder
        ))
        XCTAssertEqual(try destImages.storedPNGKeys().count, 0)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: destRoot.path)
        XCTAssertFalse(leftovers.contains { $0.contains(".restore-") || $0.contains(".old-") })
    }

    func testFreeSpacePreflightAndManifestInspection() async throws {
        let fixture = try await makeFixture()
        defer { fixture.cleanup() }
        let outDir = tempDir("preflight")
        defer { try? FileManager.default.removeItem(at: outDir) }
        let zipURL = outDir.appendingPathComponent("backup.zip")
        do {
            _ = try await fixture.store.exportMediaBackup(
                to: zipURL, imageStore: fixture.images,
                includeArchivedVideos: true, archivedVideos: fixture.dirs,
                availableCapacityBytes: 0
            )
            XCTFail("export with no free space must fail preflight")
        } catch {
            XCTAssertTrue(StorageFailureClassifier.isOutOfSpace(error))
            if case StorageSpaceError.insufficientSpace(let required, let available) = error {
                XCTAssertGreaterThan(required, Int64(fixture.videoBytes.count + fixture.encoderBytes.count))
                XCTAssertEqual(available, 0)
            } else {
                XCTFail("expected StorageSpaceError, got \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: zipURL.path))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: outDir.path).isEmpty)

        _ = try await fixture.store.exportMediaBackup(
            to: zipURL, imageStore: fixture.images,
            includeArchivedVideos: true, archivedVideos: fixture.dirs,
            availableCapacityBytes: 10_000_000_000
        )
        let videoBytes = Int64(fixture.videoBytes.count + fixture.encoderBytes.count)
        let inspection = try XCTUnwrap(SQLiteStore.inspectMediaBackup(at: zipURL))
        XCTAssertTrue(inspection.hasVideoSection)
        XCTAssertEqual(inspection.archivedVideoCount, 2)
        XCTAssertEqual(inspection.archivedVideoBytes, videoBytes)
        XCTAssertEqual(inspection.angleImageBytes, Int64(fixture.imageBytes.count))
        XCTAssertEqual(
            inspection.archiveFileBytes,
            Int64(try FileManager.default.attributesOfItem(atPath: zipURL.path)[.size] as? Int ?? -1)
        )

        let angleOnlyURL = outDir.appendingPathComponent("angles-only.zip")
        _ = try await fixture.store.exportMediaBackup(
            to: angleOnlyURL, imageStore: fixture.images,
            includeArchivedVideos: false, availableCapacityBytes: 10_000_000_000
        )
        let angleInspection = try XCTUnwrap(SQLiteStore.inspectMediaBackup(at: angleOnlyURL))
        XCTAssertFalse(angleInspection.hasVideoSection)
        XCTAssertEqual(angleInspection.archivedVideoCount, 0)
        XCTAssertEqual(angleInspection.archivedVideoBytes, 0)
        XCTAssertEqual(angleInspection.angleImageBytes, Int64(fixture.imageBytes.count))
        XCTAssertFalse(SQLiteStore.mediaBackupHasVideoSection(at: angleOnlyURL))

        // Restore preflight happens before reading payloads or touching state.
        let destRoot = tempDir("preflight-dest")
        defer { try? FileManager.default.removeItem(at: destRoot) }
        let destStore = try SQLiteStore(databaseURL: destRoot.appendingPathComponent("db.sqlite"))
        let keeper = try await destStore.createAthlete(name: "Keeper")
        let destImages = try PrivateAngleImageStore(directory: destRoot.appendingPathComponent("images", isDirectory: true))
        let destDirs = ArchivedVideoDirectories(
            jump: destRoot.appendingPathComponent("SavedJumpVideos", isDirectory: true),
            encoder: destRoot.appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        )
        let oldID = UUID()
        let sourceDir = tempDir("preflight-source")
        defer { try? FileManager.default.removeItem(at: sourceDir) }
        let source = sourceDir.appendingPathComponent("old.mov")
        try Data("keeper".utf8).write(to: source)
        _ = try ArchivedVideoStore.archive(
            sourceURL: source, kind: .jump, entityID: oldID, baseDirectory: destDirs.jump
        )
        do {
            _ = try await destStore.restoreAppleMediaBackup(
                from: zipURL, imageStore: destImages, archivedVideos: destDirs,
                availableCapacityBytes: 0
            )
            XCTFail("restore with no free space must fail preflight")
        } catch {
            XCTAssertTrue(StorageFailureClassifier.isOutOfSpace(error))
            if case StorageSpaceError.insufficientSpace(let required, let available) = error {
                XCTAssertGreaterThanOrEqual(required, videoBytes)
                XCTAssertEqual(available, 0)
            } else {
                XCTFail("expected StorageSpaceError, got \(error)")
            }
        }
        let roster = try await destStore.athletes(includeArchived: true)
        XCTAssertEqual(roster.map(\.id), [keeper.id])
        XCTAssertEqual(try destImages.storedPNGKeys().count, 0)
        let kept = try XCTUnwrap(ArchivedVideoStore.videoFile(
            kind: .jump, entityID: oldID, baseDirectory: destDirs.jump
        ))
        XCTAssertEqual(try Data(contentsOf: kept.url), Data("keeper".utf8))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: destRoot.path)
        XCTAssertFalse(leftovers.contains { $0.contains(".restore-") || $0.contains(".old-") })

        let report = try await destStore.restoreAppleMediaBackup(
            from: zipURL, imageStore: destImages, archivedVideos: destDirs,
            availableCapacityBytes: 10_000_000_000
        )
        XCTAssertEqual(report.archivedVideosRestored, 2)
        XCTAssertEqual(report.angleImagesRestored, 1)
    }

    func testInspectionKeepsVideoSectionForMalformedByteFields() throws {
        let root = tempDir("malformed-inspect")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("malformed.zip")
        let manifest = Data(#"{"videosIncluded":true,"archivedVideos":[{}],"angleAnalyses":[{"frames":[{"imageByteCount":-5}]}]}"#.utf8)
        let writer = try StoredZipStreamWriter(
            destination: url, maxTotalBytes: 100_000, maxEntryBytes: 10_000, maxEntries: 3
        )
        try writer.add(StoredZipWriteEntry(name: "manifest.json", data: manifest))
        _ = try writer.finish()
        let inspection = try XCTUnwrap(SQLiteStore.inspectMediaBackup(at: url))
        XCTAssertTrue(inspection.hasVideoSection, "structural section presence survives missing byteCount")
        XCTAssertEqual(inspection.archivedVideoCount, 1)
        XCTAssertEqual(inspection.archivedVideoBytes, 0)
        XCTAssertEqual(inspection.angleImageBytes, 0)
        XCTAssertTrue(SQLiteStore.mediaBackupHasVideoSection(at: url))
    }
}
