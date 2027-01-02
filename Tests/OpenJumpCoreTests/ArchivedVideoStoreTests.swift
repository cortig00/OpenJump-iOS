import XCTest
@testable import OpenJumpCore

final class ArchivedVideoStoreTests: XCTestCase {
    private func temporaryDirectory(_ label: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-video-\(label)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func payload(_ count: Int) -> Data {
        var data = Data(count: count)
        for index in 0..<count { data[index] = UInt8((index &* 31 &+ 7) & 0xFF) }
        return data
    }

    func testStreamingSHA256MatchesKnownVectorsAndWholeDataHash() throws {
        let vectors: [(String, String)] = [
            ("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
            ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
        ]
        for (text, expected) in vectors {
            var hasher = StreamingSHA256()
            hasher.update(Data(text.utf8))
            XCTAssertEqual(hasher.finalizeHex(), expected)
        }
        let data = payload(100_000)
        let expected = PrivateAngleImageStore.sha256Hex(of: data)
        var chunked = StreamingSHA256()
        var offset = 0
        for size in [1, 7, 63, 64, 65, 4096, 17_000, 40_000] {
            let end = min(offset + size, data.count)
            chunked.update(data.subdata(in: offset..<end))
            offset = end
        }
        chunked.update(data.subdata(in: offset..<data.count))
        XCTAssertEqual(chunked.finalizeHex(), expected)

        // Streaming CRC32 matches the stored-ZIP Data writer's CRC by reading
        // back a Data archive written with payload.
        let key = UUID().uuidString.lowercased() + ".png"
        let archive = try StoredZipArchive.write(entries: [
            StoredZipEntry(name: "manifest.json", data: Data("{}".utf8)),
            StoredZipEntry(name: "images/\(key)", data: data),
        ])
        var crc = StreamingCRC32()
        crc.update(data)
        let reader = try StoredZipStreamReader.open(
            url: temporaryFile(archive), maxEntries: 3,
            maxEntryBytes: 1_000_000, maxTotalEntryBytes: 2_000_000
        )
        let entry = try XCTUnwrap(reader.entry(named: "images/\(key)"))
        XCTAssertEqual(entry.crc32, crc.value)
    }

    private func temporaryFile(_ data: Data, suffix: String = "zip") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-stream-\(UUID().uuidString).\(suffix)")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testArchiveLookupReplaceDeleteAndSafety() throws {
        let root = temporaryDirectory("root")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let base = root.appendingPathComponent("SavedJumpVideos", isDirectory: true)
        let sourceDir = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        let source = sourceDir.appendingPathComponent("clip.MOV")
        let data = payload(1_500_000)
        try data.write(to: source)
        let id = UUID(), other = UUID()

        let archivedURL = try ArchivedVideoStore.archive(
            sourceURL: source, kind: .jump, entityID: id, baseDirectory: base
        )
        XCTAssertEqual(archivedURL.lastPathComponent, "video.mov")
        let file = try XCTUnwrap(ArchivedVideoStore.videoFile(kind: .jump, entityID: id, baseDirectory: base))
        XCTAssertEqual(file.entityID, id)
        XCTAssertEqual(file.fileName, "video.mov")
        XCTAssertEqual(file.byteCount, Int64(data.count))
        XCTAssertEqual(try Data(contentsOf: file.url), data)
        XCTAssertEqual(ArchivedVideoStore.videoURL(kind: .jump, entityID: id, baseDirectory: base), archivedURL)
        XCTAssertNil(ArchivedVideoStore.videoURL(kind: .jump, entityID: other, baseDirectory: base))
        XCTAssertNil(ArchivedVideoStore.videoURL(kind: .encoder, entityID: id, baseDirectory: root.appendingPathComponent("SavedEncoderVideos")))

        // Replace keeps a single valid file and updates contents.
        let replacement = sourceDir.appendingPathComponent("clip.webm")
        let newData = payload(2_000_000)
        try newData.write(to: replacement)
        let replaced = try ArchivedVideoStore.archive(
            sourceURL: replacement, kind: .jump, entityID: id, baseDirectory: base
        )
        XCTAssertEqual(replaced.lastPathComponent, "video.webm")
        let entries = try FileManager.default.contentsOfDirectory(atPath: base.appendingPathComponent(id.uuidString).path)
        XCTAssertEqual(entries, ["video.webm"])
        XCTAssertEqual(try Data(contentsOf: replaced), newData)

        // Unknown IDs are ignored even if a valid-looking folder/file exists.
        let orphan = base.appendingPathComponent(other.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: orphan.appendingPathComponent("video.mp4"))
        XCTAssertEqual(
            ArchivedVideoStore.files(forEntityIDs: [id], kind: .jump, baseDirectory: base).map(\.entityID),
            [id]
        )
        // Unsafe names and symlinks are ignored.
        let unsafe = root.appendingPathComponent("unsafe", isDirectory: true)
        try FileManager.default.createDirectory(at: unsafe.appendingPathComponent(other.uuidString), withIntermediateDirectories: true)
        try Data([1]).write(to: unsafe.appendingPathComponent(other.uuidString).appendingPathComponent("video.MOV"))
        XCTAssertNil(ArchivedVideoStore.videoFile(kind: .jump, entityID: other, baseDirectory: unsafe))
        let symlinkDir = unsafe.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: symlinkDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: symlinkDir.appendingPathComponent("video.mp4"), withDestinationURL: source
        )
        XCTAssertNil(ArchivedVideoStore.videoFile(kind: .jump, entityID: id, baseDirectory: unsafe))

        ArchivedVideoStore.delete(kind: .jump, entityID: id, baseDirectory: base)
        XCTAssertNil(ArchivedVideoStore.videoFile(kind: .jump, entityID: id, baseDirectory: base))
    }

    func testEntryNameValidationAndSafeExtension() throws {
        let id = UUID()
        let valid = ArchivedVideoStore.archiveEntryName(kind: .encoder, entityID: id, fileName: "video.mp4")
        XCTAssertEqual(valid, "videos/encoder/\(id.uuidString.lowercased())/video.mp4")
        let parsed = try XCTUnwrap(ArchivedVideoStore.parseArchiveEntryName(valid))
        XCTAssertEqual(parsed.kind, .encoder)
        XCTAssertEqual(parsed.entityID, id)
        XCTAssertEqual(parsed.fileName, "video.mp4")
        for bad in [
            "videos/jump/\(id.uuidString.lowercased())/video.mp4", // valid actually -> skip below
        ] {
            XCTAssertNotNil(ArchivedVideoStore.parseArchiveEntryName(bad))
        }
        let upper = "videos/jump/\(id.uuidString)/video.mp4"
        XCTAssertNil(ArchivedVideoStore.parseArchiveEntryName(upper))
        for bad in [
            "videos/jump/../video.mp4", "videos/jump/\(id.uuidString.lowercased())/../video.mp4",
            "videos/jump/\(id.uuidString.lowercased())/video.mp4/extra",
            "videos/jump/\(id.uuidString.lowercased())/video.MP4",
            "videos/jump/\(id.uuidString.lowercased())/other.mp4",
            "videos/other/\(id.uuidString.lowercased())/video.mp4",
            "videos/jump/not-a-uuid/video.mp4",
            "images/\(id.uuidString.lowercased())/video.mp4",
        ] {
            XCTAssertNil(ArchivedVideoStore.parseArchiveEntryName(bad), bad)
        }
        XCTAssertEqual(ArchivedVideoStore.safeExtension(URL(fileURLWithPath: "/x/clip.MOV")), "mov")
        XCTAssertEqual(ArchivedVideoStore.safeExtension(URL(fileURLWithPath: "/x/clip")), "mov")
        XCTAssertEqual(ArchivedVideoStore.safeExtension(URL(fileURLWithPath: "/x/clip.m4v?")), "m4v")
    }

    func testVerifiedCopySuccessAndMismatchCleanup() throws {
        let root = temporaryDirectory("copy")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.bin")
        let data = payload(300_000)
        try data.write(to: source)
        let hash = PrivateAngleImageStore.sha256Hex(of: data)
        let destination = root.appendingPathComponent("out/video.mov")
        try ArchivedVideoStore.copyVerified(
            from: source, to: destination,
            expectedByteCount: Int64(data.count), expectedSHA256: hash
        )
        XCTAssertEqual(try Data(contentsOf: destination), data)

        let badDestination = root.appendingPathComponent("bad/video.mov")
        XCTAssertThrowsError(try ArchivedVideoStore.copyVerified(
            from: source, to: badDestination,
            expectedByteCount: Int64(data.count), expectedSHA256: String(repeating: "0", count: 64)
        )) { XCTAssertEqual($0 as? ArchivedVideoStoreError, .checksumMismatch) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: badDestination.path))
        XCTAssertThrowsError(try ArchivedVideoStore.copyVerified(
            from: source, to: badDestination,
            expectedByteCount: Int64(data.count - 1), expectedSHA256: hash
        ))
        XCTAssertFalse(FileManager.default.fileExists(atPath: badDestination.path))
        let streamed = try ArchivedVideoStore.sha256Hex(ofFileAt: source)
        XCTAssertEqual(streamed.sha256, hash)
        XCTAssertEqual(streamed.byteCount, Int64(data.count))
    }

    private func writeFile(_ root: URL, _ name: String, _ data: Data) throws -> URL {
        let url = root.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func testStaleArtifactCleanupAndUnicodeExtension() throws {
        let root = temporaryDirectory("cleanup")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let jump = root.appendingPathComponent("SavedJumpVideos", isDirectory: true)
        let encoder = root.appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        let dirs = ArchivedVideoDirectories(jump: jump, encoder: encoder)
        let newID = UUID()
        let orphanID = UUID()
        let valid = try ArchivedVideoStore.archive(
            sourceURL: try writeFile(root, "keep.mov", Data("new".utf8)),
            kind: .jump, entityID: newID, baseDirectory: jump
        )
        // Simulate a crash after the jump base was swapped in but before DB
        // commit: marker still `swapping`, old base beside it.
        let swapToken = UUID().uuidString
        let oldBase = root.appendingPathComponent(".SavedJumpVideos.old-\(swapToken)", isDirectory: true)
        let existingID = UUID()
        try FileManager.default.createDirectory(
            at: oldBase.appendingPathComponent(existingID.uuidString, isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("old".utf8).write(to: oldBase.appendingPathComponent(existingID.uuidString).appendingPathComponent("old.mov"))
        try Data("old".utf8).write(to: oldBase.appendingPathComponent("old.mov"))
        try ArchivedVideoStore.writeRestoreMarker(
            baseDirectory: jump, token: swapToken, phase: .swapping
        )
        // Encoder: crash with old folder renamed away and live base missing;
        // the swapping marker must restore it.
        let encToken = UUID().uuidString
        let encOld = root.appendingPathComponent(".SavedEncoderVideos.old-\(encToken)", isDirectory: true)
        try FileManager.default.createDirectory(at: encOld, withIntermediateDirectories: true)
        try Data("old-encoder".utf8).write(to: encOld.appendingPathComponent("old.mov"))
        try ArchivedVideoStore.writeRestoreMarker(
            baseDirectory: encoder, token: encToken, phase: .swapping
        )
        // Inner archive residue: staging removed, orphan old restored, old
        // whose target exists removed, legacy formatted old preserved.
        let innerArchive = oldBase.appendingPathComponent(".archive-\(UUID().uuidString)", isDirectory: true)
        let innerOldOrphan = oldBase.appendingPathComponent(".old-\(orphanID.uuidString)-\(UUID().uuidString)", isDirectory: true)
        let innerOldReplaced = oldBase.appendingPathComponent(".old-\(existingID.uuidString)-\(UUID().uuidString)", isDirectory: true)
        let legacyInnerOld = oldBase.appendingPathComponent(".old-\(UUID().uuidString)", isDirectory: true)
        for dir in [innerArchive, innerOldOrphan, innerOldReplaced, legacyInnerOld] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data([7]).write(to: dir.appendingPathComponent("old.mov"))
        }
        // Sibling staging without marker is removed; old sibling without
        // marker is preserved (never deleted without a committed marker).
        let siblingRestore = root.appendingPathComponent(".SavedJumpVideos.restore-\(UUID().uuidString)", isDirectory: true)
        let unmarkedOld = root.appendingPathComponent(".SavedJumpVideos.old-\(UUID().uuidString)", isDirectory: true)
        for dir in [siblingRestore, unmarkedOld] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data([8]).write(to: dir.appendingPathComponent("stale.bin"))
        }
        let removed = ArchivedVideoStore.cleanupStaleArtifacts(directories: dirs)
        // Rolled back: old jump folder is live, new one is preserved aside.
        XCTAssertFalse(FileManager.default.fileExists(atPath: valid.path))
        XCTAssertEqual(
            try Data(contentsOf: jump.appendingPathComponent("old.mov")), Data("old".utf8)
        )
        let aside = root.appendingPathComponent(".SavedJumpVideos.uncommitted-\(swapToken)", isDirectory: true)
        XCTAssertEqual(
            try Data(contentsOf: aside.appendingPathComponent(newID.uuidString).appendingPathComponent("video.mov")),
            Data("new".utf8)
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldBase.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ArchivedVideoStore.restoreMarkerURL(
            baseDirectory: jump, token: swapToken
        ).path))
        // Missing encoder base restored from old.
        XCTAssertEqual(
            try Data(contentsOf: encoder.appendingPathComponent("old.mov")), Data("old-encoder".utf8)
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: encOld.path))
        // Inner cleanup.
        XCTAssertFalse(FileManager.default.fileExists(atPath: innerArchive.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: innerOldOrphan.path))
        XCTAssertEqual(
            try Data(contentsOf: jump.appendingPathComponent(orphanID.uuidString).appendingPathComponent("old.mov")), Data([7])
        )
        XCTAssertEqual(
            try Data(contentsOf: jump.appendingPathComponent(existingID.uuidString).appendingPathComponent("old.mov")),
            Data("old".utf8)
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: innerOldReplaced.path))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: jump.appendingPathComponent(legacyInnerOld.lastPathComponent).path
        ))
        // Unmarked siblings: staging removed, old preserved.
        XCTAssertFalse(FileManager.default.fileExists(atPath: siblingRestore.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unmarkedOld.path))
        XCTAssertTrue(removed.contains("SavedJumpVideos/\(innerArchive.lastPathComponent)"))
        XCTAssertTrue(removed.contains("SavedJumpVideos/\(innerOldReplaced.lastPathComponent)"))

        // Committed marker with an existing live base: old may be deleted.
        let committedToken = UUID().uuidString
        let committedOld = root.appendingPathComponent(".SavedEncoderVideos.old-\(committedToken)", isDirectory: true)
        try FileManager.default.createDirectory(at: committedOld, withIntermediateDirectories: true)
        try ArchivedVideoStore.writeRestoreMarker(
            baseDirectory: encoder, token: committedToken, phase: .committed
        )
        _ = ArchivedVideoStore.cleanupStaleArtifacts(directories: dirs)
        XCTAssertFalse(FileManager.default.fileExists(atPath: committedOld.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ArchivedVideoStore.restoreMarkerURL(
            baseDirectory: encoder, token: committedToken
        ).path))

        // Unicode/uppercase extensions normalize to ASCII lowercase; archive
        // and lookup agree on video.<safe ext>.
        let unicodeSource = try writeFile(root, "clip.möv", Data([4, 5]))
        XCTAssertEqual(ArchivedVideoStore.safeExtension(unicodeSource), "mov")
        let unicodeDest = try ArchivedVideoStore.archive(
            sourceURL: unicodeSource, kind: .encoder, entityID: newID, baseDirectory: encoder
        )
        XCTAssertEqual(unicodeDest.lastPathComponent, "video.mov")
        XCTAssertEqual(ArchivedVideoStore.videoFile(
            kind: .encoder, entityID: newID, baseDirectory: encoder
        )?.url, unicodeDest)
        let upperSource = try writeFile(root, "clip.M4V", Data([6]))
        let upperDest = try ArchivedVideoStore.archive(
            sourceURL: upperSource, kind: .jump, entityID: UUID(), baseDirectory: jump
        )
        XCTAssertEqual(upperDest.lastPathComponent, "video.m4v")
    }
}
