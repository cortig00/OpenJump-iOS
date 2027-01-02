import XCTest
@testable import OpenJumpCore

/// Slice 4B private image store: key validation, PNG/IHDR parsing,
/// SHA-256 known vectors (pure Swift path on Linux), quota limits,
/// verify/read/delete and orphan reclaim.
final class PrivateAngleImageStoreTests: XCTestCase {
    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("oj-img-\(UUID().uuidString)")
    }

    /// Minimal structurally valid PNG: signature + IHDR + IDAT + IEND with
    /// real CRC-32 per chunk (strict inspectPNG validation).
    private func pngData(width: UInt32 = 1920, height: UInt32 = 1080, extraBytes: Int = 0) -> Data {
        PNGTestSupport.png(width: width, height: height, extraBytes: extraBytes)
    }

    func testSHA256KnownVectors() {
        XCTAssertEqual(
            PrivateAngleImageStore.sha256Hex(of: Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
        XCTAssertEqual(
            PrivateAngleImageStore.sha256Hex(of: Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
        XCTAssertEqual(
            PrivateAngleImageStore.sha256Hex(of: Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)),
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        )
    }

    func testSaveReadVerifyDeleteRoundTrip() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try PrivateAngleImageStore(directory: directory)

        let payload = pngData(extraBytes: 100)
        let metadata = try store.savePNG(payload)
        XCTAssertTrue(PrivateAngleImageStore.isValidKey(metadata.key))
        XCTAssertEqual(metadata.byteCount, Int64(payload.count))
        XCTAssertEqual(metadata.width, 1920)
        XCTAssertEqual(metadata.height, 1080)
        XCTAssertEqual(metadata.mimeType, "image/png")
        XCTAssertEqual(metadata.sha256, PrivateAngleImageStore.sha256Hex(of: payload))

        XCTAssertEqual(try store.read(key: metadata.key), payload)
        XCTAssertTrue(try store.verify(key: metadata.key, expectedSha256: metadata.sha256, expectedByteCount: metadata.byteCount))
        XCTAssertFalse(try store.verify(key: metadata.key, expectedSha256: String(repeating: "0", count: 64), expectedByteCount: metadata.byteCount))
        XCTAssertFalse(try store.verify(key: metadata.key, expectedSha256: metadata.sha256, expectedByteCount: metadata.byteCount + 1))

        try store.delete(key: metadata.key)
        XCTAssertThrowsError(try store.read(key: metadata.key)) {
            XCTAssertEqual($0 as? PrivateAngleImageStoreError, .fileNotFound(key: metadata.key))
        }
        // Delete is idempotent for valid keys.
        XCTAssertNoThrow(try store.delete(key: metadata.key))
    }

    func testInvalidKeysRejected() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try PrivateAngleImageStore(directory: directory)
        let payload = pngData()
        for badKey in ["../evil.png", "a/b.png", "foo.png", ".png", "UPPER.PNG",
                       "00000000-0000-4000-8000-00000000000A.png", "noext", "..\\win.png"] {
            XCTAssertThrowsError(try store.savePNG(payload, key: badKey), badKey) {
                XCTAssertEqual($0 as? PrivateAngleImageStoreError, .invalidKey(badKey))
            }
            XCTAssertThrowsError(try store.read(key: badKey), badKey) { _ in }
            XCTAssertThrowsError(try store.delete(key: badKey), badKey) { _ in }
        }
        // A canonical lowercase key works.
        let goodKey = UUID().uuidString.lowercased() + ".png"
        XCTAssertNoThrow(try store.savePNG(payload, key: goodKey))
    }

    func testInvalidPNGAndDimensionsRejected() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try PrivateAngleImageStore(directory: directory)
        XCTAssertThrowsError(try store.savePNG(Data("not a png at all".utf8))) {
            XCTAssertEqual($0 as? PrivateAngleImageStoreError, .invalidPNG)
        }
        // Magic only (truncated IHDR).
        XCTAssertThrowsError(try store.savePNG(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))) {
            XCTAssertEqual($0 as? PrivateAngleImageStoreError, .invalidPNG)
        }
        XCTAssertThrowsError(try store.savePNG(pngData(width: 0))) {
            XCTAssertEqual($0 as? PrivateAngleImageStoreError, .invalidDimensions)
        }
        XCTAssertThrowsError(try store.savePNG(pngData(width: 20_000))) {
            XCTAssertEqual($0 as? PrivateAngleImageStoreError, .invalidDimensions)
        }
        XCTAssertThrowsError(try store.savePNG(pngData(height: 20_000))) {
            XCTAssertEqual($0 as? PrivateAngleImageStoreError, .invalidDimensions)
        }
    }

    func testPerImageSizeLimitEnforced() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try PrivateAngleImageStore(directory: directory)
        let oversized = pngData(extraBytes: PrivateAngleImageStore.maxImageBytes)
        XCTAssertThrowsError(try store.savePNG(oversized)) {
            guard case .imageTooLarge = $0 as? PrivateAngleImageStoreError else {
                return XCTFail("expected imageTooLarge, got \($0)")
            }
        }
    }

    func testReclaimOrphansRemovesOnlyUnreferencedValidPNGs() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try PrivateAngleImageStore(directory: directory)
        let kept = try store.savePNG(pngData())
        let orphanA = try store.savePNG(pngData(width: 10, height: 10))
        let orphanB = try store.savePNG(pngData(width: 20, height: 20))
        // Stray files that must survive: non-PNG and invalidly named PNG.
        try Data("keep".utf8).write(to: directory.appendingPathComponent("notes.txt"))
        try Data("keep".utf8).write(to: directory.appendingPathComponent("bad.png"))
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("subdir.png"), withIntermediateDirectories: true
        )

        let removed = try store.reclaimOrphans(referencedKeys: [kept.key])
        XCTAssertEqual(removed, [orphanA.key, orphanB.key].sorted())
        XCTAssertEqual(try store.read(key: kept.key).count, pngData().count)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("notes.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("bad.png").path))
    }

    func testProjectedRemovalKeysAllowReplacingAtQuota() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try PrivateAngleImageStore(directory: directory)
        let oldKey = UUID().uuidString.lowercased() + ".png"
        let oldURL = directory.appendingPathComponent(oldKey)
        XCTAssertTrue(FileManager.default.createFile(atPath: oldURL.path, contents: nil))
        let handle = try FileHandle(forWritingTo: oldURL)
        try handle.truncate(atOffset: UInt64(PrivateAngleImageStore.maxTotalBytes - 1))
        try handle.close()

        let data = pngData(width: 10, height: 10)
        let newKey = UUID().uuidString.lowercased() + ".png"
        XCTAssertThrowsError(try store.savePNG(data, key: newKey)) {
            XCTAssertEqual($0 as? PrivateAngleImageStoreError, .totalQuotaExceeded)
        }
        let metadata = try store.savePNG(
            data,
            key: newKey,
            projectedRemovalKeys: [oldKey]
        )
        XCTAssertEqual(metadata.key, newKey)
        XCTAssertEqual(metadata.byteCount, Int64(data.count))
        XCTAssertEqual(try store.storedPNGKeys(), [oldKey, newKey])
    }

    func testInspectPNGRejectsCorruptChunksTruncationAndMissingParts() throws {
        let valid = PNGTestSupport.png(width: 64, height: 48)
        let info = try PrivateAngleImageStore.inspectPNG(valid)
        XCTAssertEqual(info.width, 64)
        XCTAssertEqual(info.height, 48)
        XCTAssertEqual(info.byteCount, valid.count)
        XCTAssertEqual(info.sha256, PrivateAngleImageStore.sha256Hex(of: valid))

        // Known-answer CRC vectors (independently checked against zlib):
        // IHDR 64×48 and IEND chunk CRCs.
        XCTAssertEqual(PNGTestSupport.crc32(Array("IEND".utf8)), 0xAE42_6082)
        var ihdrForCRC: [UInt8] = Array("IHDR".utf8)
        for value in [UInt32(64), UInt32(48)] {
            ihdrForCRC += [
                UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF),
                UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF),
            ]
        }
        ihdrForCRC += [8, 6, 0, 0, 0]
        XCTAssertEqual(PNGTestSupport.crc32(ihdrForCRC), 0xA14B_7C1F)
        // Flip a payload byte inside IDAT → CRC mismatch. Layout: signature
        // (8) + IHDR chunk (4 length + 4 type + 13 data + 4 CRC = 25) + IDAT
        // length/type (8) = 41.
        var badIDAT = valid
        let idatDataStart = 8 + 25 + 8
        XCTAssertEqual(idatDataStart, 41)
        badIDAT[idatDataStart + 2] ^= 0xFF
        XCTAssertThrowsError(try PrivateAngleImageStore.inspectPNG(badIDAT)) {
            XCTAssertEqual($0 as? PrivateAngleImageStoreError, .invalidPNG)
        }
        // Flip a CRC byte in IHDR.
        var badIHDRCRC = valid
        badIHDRCRC[30] ^= 0x01
        XCTAssertThrowsError(try PrivateAngleImageStore.inspectPNG(badIHDRCRC)) {
            XCTAssertEqual($0 as? PrivateAngleImageStoreError, .invalidPNG)
        }
        // Truncated tail (IEND or CRC cut off).
        XCTAssertThrowsError(try PrivateAngleImageStore.inspectPNG(valid.dropLast(4))) {
            XCTAssertEqual($0 as? PrivateAngleImageStoreError, .invalidPNG)
        }
        XCTAssertThrowsError(try PrivateAngleImageStore.inspectPNG(valid.dropLast(12))) {
            XCTAssertEqual($0 as? PrivateAngleImageStoreError, .invalidPNG)
        }
        // Trailing garbage after IEND.
        var trailing = valid
        trailing.append(0x00)
        XCTAssertThrowsError(try PrivateAngleImageStore.inspectPNG(trailing)) {
            XCTAssertEqual($0 as? PrivateAngleImageStoreError, .invalidPNG)
        }
        // Missing IDAT or IEND.
        XCTAssertThrowsError(try PrivateAngleImageStore.inspectPNG(
            PNGTestSupport.png(includeIDAT: false)
        )) {
            XCTAssertEqual($0 as? PrivateAngleImageStoreError, .invalidPNG)
        }
        XCTAssertThrowsError(try PrivateAngleImageStore.inspectPNG(
            PNGTestSupport.png(includeIEND: false)
        )) {
            XCTAssertEqual($0 as? PrivateAngleImageStoreError, .invalidPNG)
        }
        // Corrupt header still reports the specific dimension error.
        XCTAssertThrowsError(try PrivateAngleImageStore.inspectPNG(PNGTestSupport.png(width: 0))) {
            XCTAssertEqual($0 as? PrivateAngleImageStoreError, .invalidDimensions)
        }
    }

    func testCopyPNGCreatesIndependentFreshKeyAndLeavesSource() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try PrivateAngleImageStore(directory: directory)
        let payload = pngData(width: 320, height: 240, extraBytes: 12)
        let original = try store.savePNG(payload)
        let copy = try store.copyPNG(from: original.key)
        XCTAssertNotEqual(copy.key, original.key)
        XCTAssertNotEqual(copy.key, original.key, "copy must get a fresh canonical key")
        XCTAssertEqual(copy.byteCount, original.byteCount)
        XCTAssertEqual(copy.width, 320)
        XCTAssertEqual(copy.height, 240)
        XCTAssertEqual(copy.sha256, original.sha256)
        XCTAssertEqual(try store.read(key: copy.key), payload)
        XCTAssertEqual(try store.read(key: original.key), payload)
        // Both files coexist until explicitly deleted (old analysis still owns
        // the source key; the new revision owns the copy).
        let keys = try store.reclaimOrphans(referencedKeys: [original.key, copy.key])
        XCTAssertTrue(keys.isEmpty)
        try store.delete(key: copy.key)
        XCTAssertEqual(try store.read(key: original.key), payload)
        // Bad source key and invalid destination key are rejected without
        // creating files.
        XCTAssertThrowsError(try store.copyPNG(from: "../evil.png"))
        XCTAssertThrowsError(try store.copyPNG(from: original.key, newKey: "not-valid.png"))
    }
}
