import XCTest
@testable import OpenJumpCore

final class StoredZipArchiveTests: XCTestCase {
    private let key = UUID().uuidString.lowercased() + ".png"
    private let payload = Data("hello-angle".utf8)

    private func roundTripEntries() -> [StoredZipEntry] {
        [
            StoredZipEntry(name: "manifest.json", data: Data("{}".utf8)),
            StoredZipEntry(name: "images/\(key)", data: payload),
        ]
    }

    func testRoundTripIsDeterministicAndReadable() throws {
        let entries = roundTripEntries()
        let first = try StoredZipArchive.write(entries: entries)
        let second = try StoredZipArchive.write(entries: entries)
        XCTAssertEqual(first, second)
        XCTAssertEqual(Array(first.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
        let read = try StoredZipArchive.read(first)
        XCTAssertEqual(read, entries)
    }

    func testStrictNameValidationRejectsTraversalAndDuplicates() throws {
        for bad in ["../evil", "images/../evil.png", "/manifest.json", "images/bad.png",
                    "images/UPPER.png", "other/file", "images/\(key)/x.png"] {
            XCTAssertThrowsError(try StoredZipArchive.write(entries: [
                StoredZipEntry(name: "manifest.json", data: Data("{}".utf8)),
                StoredZipEntry(name: bad, data: payload),
            ]), "expected invalid name \(bad)")
        }
        XCTAssertThrowsError(try StoredZipArchive.write(entries: [
            StoredZipEntry(name: "manifest.json", data: Data("{}".utf8)),
            StoredZipEntry(name: "manifest.json", data: Data("{}".utf8)),
        ]))
    }

    func testCRCAndTruncationTamperingRejected() throws {
        let archive = try StoredZipArchive.write(entries: roundTripEntries())
        var tampered = archive
        let imageOffset = try XCTUnwrap(archive.range(of: payload))
        tampered[imageOffset.lowerBound] ^= 0xFF
        XCTAssertThrowsError(try StoredZipArchive.read(tampered)) {
            XCTAssertEqual($0 as? StoredZipError, .crcMismatch("images/\(key)"))
        }
        XCTAssertThrowsError(try StoredZipArchive.read(archive.dropLast(3)))
        XCTAssertThrowsError(try StoredZipArchive.read(Data())) {
            XCTAssertEqual($0 as? StoredZipError, .truncated)
        }
    }

    func testLimitsAndUnsupportedFeaturesRejected() throws {
        let archive = try StoredZipArchive.write(entries: roundTripEntries())
        XCTAssertThrowsError(try StoredZipArchive.read(archive, maxEntries: 1))
        XCTAssertThrowsError(try StoredZipArchive.read(archive, maxEntryBytes: 4))
        XCTAssertThrowsError(try StoredZipArchive.read(archive, maxTotalEntryBytes: 4))

        // Flip the method field in the first local header from stored(0) to deflate(8).
        var deflated = archive
        deflated[8] = 8
        XCTAssertThrowsError(try StoredZipArchive.read(deflated))
    }
}
