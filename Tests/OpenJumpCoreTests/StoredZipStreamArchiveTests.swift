import XCTest
@testable import OpenJumpCore

final class StoredZipStreamArchiveTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-zipstream-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func payload(_ count: Int, seed: Int = 1) -> Data {
        var data = Data(count: count)
        for index in 0..<count { data[index] = UInt8((index &* 37 &+ seed &* 11) & 0xFF) }
        return data
    }

    private func sampleFile(_ name: String, data: Data) throws -> URL {
        let url = root.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func testStreamingRoundTripCrossCompatibleWithDataArchive() throws {
        let videoData = payload(2_400_000, seed: 3)
        let videoURL = try sampleFile("clip.mov", data: videoData)
        let imageKey = UUID().uuidString.lowercased() + ".png"
        let imageData = payload(3_000, seed: 7)
        let videoID = UUID(), manifest = Data("{\"contract\":\"openjump-apple-backup\"}".utf8)
        let videoEntry = ArchivedVideoStore.archiveEntryName(kind: .jump, entityID: videoID, fileName: "video.mov")
        let archiveURL = root.appendingPathComponent("stream.zip")
        let writer = try StoredZipStreamWriter(
            destination: archiveURL, maxTotalBytes: 10_000_000,
            maxEntryBytes: 4_000_000, maxEntries: 10
        )
        var teeHash = StreamingSHA256()
        try writer.add(StoredZipWriteEntry(name: "manifest.json", data: manifest))
        try writer.add(StoredZipWriteEntry(name: "images/\(imageKey)", data: imageData))
        try writer.add(StoredZipWriteEntry(name: videoEntry, fileURL: videoURL)) { teeHash.update($0) }
        let total = try writer.finish()
        XCTAssertEqual(total, Int64((try Data(contentsOf: archiveURL)).count))
        // tee hashed exactly the streamed video bytes.
        XCTAssertEqual(teeHash.finalizeHex(), PrivateAngleImageStore.sha256Hex(of: videoData))

        // Stream reader (chunked extraction).
        let reader = try StoredZipStreamReader.open(
            url: archiveURL, maxEntries: 10, maxEntryBytes: 4_000_000, maxTotalEntryBytes: 10_000_000
        )
        XCTAssertEqual(reader.entries.count, 3)
        XCTAssertEqual(reader.entry(named: "manifest.json")?.byteCount, Int64(manifest.count))
        XCTAssertEqual(try reader.readData(for: try XCTUnwrap(reader.entry(named: "manifest.json")), maxBytes: 100), manifest)
        let extracted = root.appendingPathComponent("extracted.mov")
        try reader.extract(entry: try XCTUnwrap(reader.entry(named: videoEntry)), to: extracted)
        XCTAssertEqual(try Data(contentsOf: extracted), videoData)

        // Existing Data reader can read the streamed archive too.
        let entries = try StoredZipArchive.read(try Data(contentsOf: archiveURL), maxTotalEntryBytes: 10_000_000)
        XCTAssertEqual(entries.map(\.name), ["manifest.json", "images/\(imageKey)", videoEntry])
        XCTAssertEqual(entries.first { $0.name == videoEntry }?.data, videoData)

        // And the streaming reader can read an archive produced by the old Data writer.
        let dataArchive = try StoredZipArchive.write(entries: [
            StoredZipEntry(name: "manifest.json", data: manifest),
            StoredZipEntry(name: "images/\(imageKey)", data: imageData),
        ])
        let dataURL = try sampleFile("data.zip", data: dataArchive)
        let dataReader = try StoredZipStreamReader.open(
            url: dataURL, maxEntries: 10, maxEntryBytes: 1_000_000, maxTotalEntryBytes: 1_000_000
        )
        XCTAssertEqual(dataReader.entries.map(\.name), ["manifest.json", "images/\(imageKey)"])
        XCTAssertEqual(try dataReader.readData(for: try XCTUnwrap(dataReader.entry(named: "images/\(imageKey)")), maxBytes: 1_000_000), imageData)
    }

    func testStreamingWriterOffsetsForManyEntriesAndFileExactSize() throws {
        let archiveURL = root.appendingPathComponent("many.zip")
        let writer = try StoredZipStreamWriter(
            destination: archiveURL, maxTotalBytes: 5_000_000,
            maxEntryBytes: 1_000_000, maxEntries: 60
        )
        for index in 0..<40 {
            let key = UUID().uuidString.lowercased() + ".png"
            try writer.add(StoredZipWriteEntry(name: "images/\(key)", data: payload(2000, seed: index)))
        }
        _ = try writer.finish()
        let reader = try StoredZipStreamReader.open(
            url: archiveURL, maxEntries: 60, maxEntryBytes: 1_000_000, maxTotalEntryBytes: 5_000_000
        )
        XCTAssertEqual(reader.entries.count, 40)
        let last = reader.entries[39]
        XCTAssertGreaterThan(last.dataOffset, 40 * 2000)
        let data = try reader.readData(for: last, maxBytes: 1_000_000)
        XCTAssertEqual(data, payload(2000, seed: 39))
    }

    func testTamperingTruncationAndLimitsRejected() throws {
        let videoData = payload(50_000, seed: 9)
        let videoURL = try sampleFile("clip.mov", data: videoData)
        let id = UUID()
        let videoEntry = ArchivedVideoStore.archiveEntryName(kind: .encoder, entityID: id, fileName: "video.mov")
        let archiveURL = root.appendingPathComponent("tamper.zip")
        let writer = try StoredZipStreamWriter(
            destination: archiveURL, maxTotalBytes: 1_000_000,
            maxEntryBytes: 500_000, maxEntries: 5
        )
        try writer.add(StoredZipWriteEntry(name: "manifest.json", data: Data("{}".utf8)))
        try writer.add(StoredZipWriteEntry(name: videoEntry, fileURL: videoURL))
        _ = try writer.finish()
        let original = try Data(contentsOf: archiveURL)

        // Payload bit flip -> CRC mismatch on extract/read.
        var flipped = original
        let range = try XCTUnwrap(flipped.range(of: videoData))
        flipped[range.lowerBound] ^= 0xFF
        let flippedURL = try sampleFile("flipped.zip", data: flipped)
        let reader = try StoredZipStreamReader.open(
            url: flippedURL, maxEntries: 5, maxEntryBytes: 500_000, maxTotalEntryBytes: 1_000_000
        )
        XCTAssertThrowsError(try reader.extract(
            entry: try XCTUnwrap(reader.entry(named: videoEntry)),
            to: root.appendingPathComponent("out.mov")
        )) { XCTAssertEqual($0 as? StoredZipError, .crcMismatch(videoEntry)) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("out.mov").path))

        // Truncated archive and wrong limits.
        let truncated = try sampleFile("truncated.zip", data: original.dropLast(5))
        XCTAssertThrowsError(try StoredZipStreamReader.open(
            url: truncated, maxEntries: 5, maxEntryBytes: 500_000, maxTotalEntryBytes: 1_000_000
        ))
        XCTAssertThrowsError(try StoredZipStreamReader.open(
            url: archiveURL, maxEntries: 1, maxEntryBytes: 500_000, maxTotalEntryBytes: 1_000_000
        ))
        XCTAssertThrowsError(try StoredZipStreamReader.open(
            url: archiveURL, maxEntries: 5, maxEntryBytes: 40_000, maxTotalEntryBytes: 1_000_000
        ))
        XCTAssertThrowsError(try StoredZipStreamReader.open(
            url: archiveURL, maxEntries: 5, maxEntryBytes: 500_000, maxTotalEntryBytes: 40_000
        ))
        // Corrupt local header CRC -> structural invalid archive.
        var badLocal = original
        badLocal[14] ^= 0xFF // first local header CRC (manifest)
        let badLocalURL = try sampleFile("badlocal.zip", data: badLocal)
        XCTAssertThrowsError(try StoredZipStreamReader.open(
            url: badLocalURL, maxEntries: 5, maxEntryBytes: 500_000, maxTotalEntryBytes: 1_000_000
        ))
    }

    func testWriterRejectsUnsafeNamesDuplicatesAndSizeMismatch() throws {
        let archiveURL = root.appendingPathComponent("bad.zip")
        let writer = try StoredZipStreamWriter(
            destination: archiveURL, maxTotalBytes: 10_000_000,
            maxEntryBytes: 1_000_000, maxEntries: 3
        )
        XCTAssertThrowsError(try writer.add(StoredZipWriteEntry(name: "../evil", data: Data([1]))))
        XCTAssertThrowsError(try writer.add(StoredZipWriteEntry(name: "images/../x.png", data: Data([1]))))
        XCTAssertThrowsError(try writer.add(StoredZipWriteEntry(
            name: "videos/jump/\(UUID().uuidString.lowercased())/video.MOV", data: Data([1])
        )))
        try writer.add(StoredZipWriteEntry(name: "manifest.json", data: Data("{}".utf8)))
        XCTAssertThrowsError(try writer.add(StoredZipWriteEntry(name: "manifest.json", data: Data("{}".utf8))))
        // File longer than its stat-declared size (changed after init) fails.
        let fileURL = try sampleFile("grow.bin", data: Data(repeating: 1, count: 10))
        let entry = try StoredZipWriteEntry(name: "images/\(UUID().uuidString.lowercased()).png", fileURL: fileURL)
        try Data(repeating: 2, count: 20).write(to: fileURL)
        XCTAssertThrowsError(try writer.add(entry))
    }

    func testArchiveVideoAndImageEntryNamesOnly() throws {
        let id = UUID()
        let validVideo = ArchivedVideoStore.archiveEntryName(kind: .jump, entityID: id, fileName: "video.mov")
        XCTAssertNotNil(ArchivedVideoStore.parseArchiveEntryName(validVideo))
        let writer = try StoredZipStreamWriter(
            destination: root.appendingPathComponent("valid.zip"), maxTotalBytes: 1_000_000,
            maxEntryBytes: 100_000, maxEntries: 5
        )
        try writer.add(StoredZipWriteEntry(name: validVideo, data: Data([1, 2, 3])))
        try writer.add(StoredZipWriteEntry(name: "manifest.json", data: Data("{}".utf8)))
        _ = try writer.finish()
        let archive = try Data(contentsOf: root.appendingPathComponent("valid.zip"))
        let entries = try StoredZipArchive.read(archive)
        XCTAssertEqual(entries.map(\.name), [validVideo, "manifest.json"])
    }

    func testWriterZeroEntriesAndPoisonedState() throws {
        let zeroURL = root.appendingPathComponent("zero.zip")
        let zero = try StoredZipStreamWriter(
            destination: zeroURL, maxTotalBytes: 10_000, maxEntryBytes: 1_000, maxEntries: 3
        )
        XCTAssertThrowsError(try zero.finish())
        XCTAssertThrowsError(try StoredZipStreamWriter(
            destination: root.appendingPathComponent("too-many.zip"),
            maxTotalBytes: 10_000_000, maxEntryBytes: 1_000, maxEntries: 65_535
        ))

        // Validation-only failures leave the writer usable (caller may repair).
        let validURL = root.appendingPathComponent("validation.zip")
        let valid = try StoredZipStreamWriter(
            destination: validURL, maxTotalBytes: 10_000, maxEntryBytes: 1_000, maxEntries: 3
        )
        XCTAssertThrowsError(try valid.add(StoredZipWriteEntry(name: "../bad", data: Data([1]))))
        try valid.add(StoredZipWriteEntry(name: "manifest.json", data: Data("{}".utf8)))
        XCTAssertThrowsError(try valid.add(StoredZipWriteEntry(name: "manifest.json", data: Data("{}".utf8))))
        try valid.add(StoredZipWriteEntry(name: "images/\(UUID().uuidString.lowercased()).png", data: Data([2])))
        let total = try valid.finish()
        XCTAssertGreaterThan(total, 0)
        XCTAssertNoThrow(try StoredZipStreamReader.open(
            url: validURL, maxEntries: 3, maxEntryBytes: 1_000, maxTotalEntryBytes: 10_000
        ))

        // Validation rejection must not reserve the name for a later valid add.
        let retryURL = root.appendingPathComponent("retry.zip")
        let retry = try StoredZipStreamWriter(
            destination: retryURL, maxTotalBytes: 10_000, maxEntryBytes: 4, maxEntries: 3
        )
        let retryName = "images/\(UUID().uuidString.lowercased()).png"
        XCTAssertThrowsError(try retry.add(StoredZipWriteEntry(name: retryName, data: Data(repeating: 1, count: 8))))
        try retry.add(StoredZipWriteEntry(name: retryName, data: Data([1, 2])))
        try retry.add(StoredZipWriteEntry(name: "manifest.json", data: Data("{}".utf8)))
        _ = try retry.finish()
        let retryReader = try StoredZipStreamReader.open(
            url: retryURL, maxEntries: 3, maxEntryBytes: 4, maxTotalEntryBytes: 10_000
        )
        XCTAssertNotNil(retryReader.entry(named: retryName))

        // Failure after the local header/payload started poisons add/finish.
        let failingURL = root.appendingPathComponent("poison.zip")
        let failing = try StoredZipStreamWriter(
            destination: failingURL, maxTotalBytes: 100_000, maxEntryBytes: 10_000, maxEntries: 3
        )
        let shrinking = try sampleFile("shrinking.bin", data: Data(repeating: 1, count: 10))
        let entry = try StoredZipWriteEntry(
            name: "videos/jump/\(UUID().uuidString.lowercased())/video.mov", fileURL: shrinking
        )
        try Data([1, 2]).write(to: shrinking)
        XCTAssertThrowsError(try failing.add(entry))
        XCTAssertThrowsError(try failing.add(StoredZipWriteEntry(name: "manifest.json", data: Data("{}".utf8))))
        XCTAssertThrowsError(try failing.finish())
    }
}
