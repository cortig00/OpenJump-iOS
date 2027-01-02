import XCTest
@testable import OpenJumpCore

final class TemporaryStoragePolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)
    private let oldDate = Date(timeIntervalSince1970: 2_000_000_000 - 48 * 3600)
    private let recentDate = Date(timeIntervalSince1970: 2_000_000_000 - 3600)

    private func makeTempRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("oj-r3-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeFile(_ name: String, in root: URL, bytes: Int = 10, date: Date) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(repeating: 0xAB, count: bytes).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        return url
    }

    private func makeDirectory(_ name: String, in root: URL, date: Date, files: [(String, Int)] = [("x.bin", 5)]) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for (file, bytes) in files {
            let child = url.appendingPathComponent(file)
            try Data(repeating: 0xCD, count: bytes).write(to: child)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: child.path)
        }
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        return url
    }

    func testKindClassificationAcceptsOnlyExactGeneratedNames() {
        let uuid = UUID().uuidString
        let lower = uuid.lowercased()
        XCTAssertEqual(TemporaryStoragePolicy.kind(forName: "openjump-export-\(uuid)", isDirectory: true), .exportDirectory)
        XCTAssertEqual(TemporaryStoragePolicy.kind(forName: "openjump-export-\(lower)", isDirectory: true), .exportDirectory)
        XCTAssertEqual(TemporaryStoragePolicy.kind(forName: "openjump-export-angle-\(uuid)", isDirectory: true), .exportDirectory)
        XCTAssertEqual(TemporaryStoragePolicy.kind(forName: "openjump-export-angle-\(lower)", isDirectory: true), .exportDirectory)
        XCTAssertEqual(TemporaryStoragePolicy.kind(forName: "OpenJumpReports", isDirectory: true), .reportsDirectory)
        XCTAssertEqual(TemporaryStoragePolicy.kind(forName: "OpenJumpCapture", isDirectory: true), .captureStagingRoot)
        XCTAssertEqual(TemporaryStoragePolicy.kind(forName: "openjump-share-\(uuid).png", isDirectory: false), .temporaryFile)
        XCTAssertEqual(TemporaryStoragePolicy.kind(forName: "openjump-encoder-share-\(uuid).png", isDirectory: false), .temporaryFile)
        XCTAssertEqual(TemporaryStoragePolicy.kind(forName: "openjump-mobility-\(uuid).png", isDirectory: false), .temporaryFile)
        XCTAssertEqual(TemporaryStoragePolicy.kind(forName: "openjump-fvp-share-\(uuid).png", isDirectory: false), .temporaryFile)
        XCTAssertEqual(TemporaryStoragePolicy.kind(forName: "openjump-live-\(uuid).mp4", isDirectory: false), .temporaryFile)
        XCTAssertEqual(TemporaryStoragePolicy.kind(forName: "openjump-live-trim-\(uuid).mp4", isDirectory: false), .temporaryFile)
        XCTAssertEqual(TemporaryStoragePolicy.kind(forName: "openjump_encoder_samples_\(uuid).csv", isDirectory: false), .temporaryFile)
        XCTAssertEqual(TemporaryStoragePolicy.kind(forName: "openjump-jump-\(uuid).csv", isDirectory: false), .temporaryFile)
        XCTAssertEqual(TemporaryStoragePolicy.kind(forName: "openjump-angles-\(uuid).csv", isDirectory: false), .temporaryFile)
        // Wrong kind/directory mismatch, wrong extension, non-UUID, unrelated,
        // traversal or dot names are all rejected.
        for (name, isDir) in [
            ("openjump-export-\(uuid)", false),
            ("openjump-share-\(uuid).png", true),
            ("OpenJumpReports", false),
            ("openjump-share-\(uuid)", false),
            ("openjump-share-\(uuid).jpg", false),
            ("openjump-export-not-a-uuid", true),
            ("openjump-export-\(uuid)-extra", true),
            ("openjump-demo.mp4", false),
            ("openjump-ui-test-\(uuid)", true),
            ("openjump-share-\(uuid)../x.png", false),
            ("../openjump-share-\(uuid).png", false),
            ("..", true),
            (".", true),
            ("", false),
        ] {
            XCTAssertNil(TemporaryStoragePolicy.kind(forName: name, isDirectory: isDir), "\(name) dir=\(isDir)")
        }
    }

    func testRetentionRulesAndReportImmediateRemoval() {
        XCTAssertTrue(TemporaryStoragePolicy.shouldRemove(kind: .reportsDirectory, modifiedAt: recentDate, now: now))
        XCTAssertTrue(TemporaryStoragePolicy.shouldRemove(kind: .reportsDirectory, modifiedAt: nil, now: now))
        XCTAssertFalse(TemporaryStoragePolicy.shouldRemove(kind: .temporaryFile, modifiedAt: recentDate, now: now))
        XCTAssertTrue(TemporaryStoragePolicy.shouldRemove(kind: .temporaryFile, modifiedAt: oldDate, now: now))
        XCTAssertFalse(TemporaryStoragePolicy.shouldRemove(kind: .exportDirectory, modifiedAt: recentDate, now: now))
        XCTAssertTrue(TemporaryStoragePolicy.shouldRemove(kind: .exportDirectory, modifiedAt: oldDate, now: now))
        XCTAssertTrue(TemporaryStoragePolicy.shouldRemove(kind: .temporaryFile, modifiedAt: nil, now: now))
        // Exactly at retention boundary is stale (>=).
        let boundary = now.addingTimeInterval(-TemporaryStoragePolicy.defaultRetention)
        XCTAssertTrue(TemporaryStoragePolicy.shouldRemove(kind: .temporaryFile, modifiedAt: boundary, now: now))
        XCTAssertFalse(TemporaryStoragePolicy.shouldRemove(kind: .temporaryFile, modifiedAt: boundary.addingTimeInterval(1), now: now))
    }

    func testCleanupRemovesOnlyStaleKnownArtifactsAndCountsBytes() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let uuid = UUID().uuidString
        // Old orphan artifacts.
        _ = try writeFile("openjump-share-\(uuid).png", in: root, bytes: 100, date: oldDate)
        _ = try writeFile("openjump-jump-\(uuid).csv", in: root, bytes: 40, date: oldDate)
        let oldExport = try makeDirectory("openjump-export-\(uuid)", in: root, date: oldDate, files: [("a.mp4", 200), ("b.tmp", 30)])
        // Recent artifacts must survive.
        let recentShare = try writeFile("openjump-mobility-\(UUID().uuidString).png", in: root, bytes: 70, date: recentDate)
        let recentExport = try makeDirectory("openjump-export-\(UUID().uuidString)", in: root, date: recentDate)
        // Unrelated files are untouched.
        let unrelated = try writeFile("keep-me.txt", in: root, bytes: 9, date: oldDate)
        let lookalike = try writeFile("openjump-share-notes.png", in: root, bytes: 9, date: oldDate)
        // Symlink with an otherwise-matching artifact name is skipped.
        let symlink = root.appendingPathComponent("openjump-share-\(UUID().uuidString).png")
        try fm.createSymbolicLink(at: symlink, withDestinationURL: unrelated)

        let report = TemporaryStoragePolicy.cleanup(directory: root, now: now)
        XCTAssertFalse(fm.fileExists(atPath: oldExport.path))
        XCTAssertTrue(fm.fileExists(atPath: recentExport.path))
        XCTAssertTrue(fm.fileExists(atPath: recentShare.path))
        XCTAssertTrue(fm.fileExists(atPath: unrelated.path))
        XCTAssertTrue(fm.fileExists(atPath: lookalike.path))
        XCTAssertTrue(fm.fileExists(atPath: symlink.path))
        XCTAssertTrue(fm.fileExists(atPath: unrelated.path), "symlink target must remain")
        XCTAssertEqual(report.failedNames, [])
        XCTAssertEqual(
            Set(report.removedNames),
            ["openjump-share-\(uuid).png", "openjump-jump-\(uuid).csv", "openjump-export-\(uuid)"]
        )
        XCTAssertEqual(report.removedBytes, 100 + 40 + 230)
    }

    func testReportsDirectoryRemovedEvenWhenRecentWithoutTouchingOthers() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let reports = try makeDirectory("OpenJumpReports", in: root, date: recentDate, files: [("OpenJump-athlete-1-abc.pdf", 512)])
        let keep = try makeDirectory("OtherDir", in: root, date: oldDate)
        let report = TemporaryStoragePolicy.cleanup(directory: root, now: now)
        XCTAssertFalse(fm.fileExists(atPath: reports.path))
        XCTAssertTrue(fm.fileExists(atPath: keep.path))
        XCTAssertEqual(report.removedNames, ["OpenJumpReports"])
        XCTAssertEqual(report.removedBytes, 512)
    }

    func testCaptureStagingRemovesOnlyOldUUIDFoldersAndStaleEmptyRoot() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let captureRoot = try makeDirectory("OpenJumpCapture", in: root, date: oldDate, files: [])
        let oldID = UUID().uuidString
        let newID = UUID().uuidString
        let oldCapture = try makeDirectory(oldID, in: captureRoot, date: oldDate, files: [("capture.mov", 300)])
        let newCapture = try makeDirectory(newID, in: captureRoot, date: recentDate, files: [("capture.mov", 400)])
        let unknown = try makeDirectory("not-a-uuid", in: captureRoot, date: oldDate)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: captureRoot.path)

        let report = TemporaryStoragePolicy.cleanup(directory: root, now: now)
        XCTAssertFalse(fm.fileExists(atPath: oldCapture.path))
        XCTAssertTrue(fm.fileExists(atPath: newCapture.path))
        XCTAssertTrue(fm.fileExists(atPath: unknown.path))
        XCTAssertTrue(fm.fileExists(atPath: captureRoot.path), "root still holds a new capture/unknown dir")
        XCTAssertEqual(report.removedNames, ["OpenJumpCapture/\(oldID)"])
        XCTAssertEqual(report.removedBytes, 300)

        // Once all non-stale/unknown children are gone and root is stale, it
        // is removed as well.
        try fm.removeItem(at: newCapture)
        try fm.removeItem(at: unknown)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: captureRoot.path)
        let second = TemporaryStoragePolicy.cleanup(directory: root, now: now)
        XCTAssertFalse(fm.fileExists(atPath: captureRoot.path))
        XCTAssertEqual(second.removedNames, ["OpenJumpCapture"])
    }

    func testMissingOrNonDirectoryRootIsNoOp() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("oj-r3-missing-\(UUID().uuidString)", isDirectory: true)
        let report = TemporaryStoragePolicy.cleanup(directory: missing, now: now)
        XCTAssertEqual(report, TemporaryStorageCleanupReport())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("oj-r3-file-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: file.path, contents: Data([1]))
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(TemporaryStoragePolicy.cleanup(directory: file, now: now), TemporaryStorageCleanupReport())
    }

    func testCleanupImportedVideosRemovesOnlyCanonicalUUIDDirectories() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let oldID = UUID().uuidString.lowercased()
        let recentID = UUID().uuidString.lowercased()
        let oldDir = try makeDirectory(oldID, in: root, date: oldDate, files: [("video.mov", 512)])
        let recentDir = try makeDirectory(recentID, in: root, date: recentDate, files: [("video.mov", 256)])
        let nonUUID = try makeDirectory("not-a-uuid", in: root, date: oldDate, files: [("video.mov", 64)])
        let strayFile = try writeFile("\(UUID().uuidString.lowercased())", in: root, bytes: 32, date: oldDate)
        let linkTarget = try makeTempRoot()
        defer { try? fm.removeItem(at: linkTarget) }
        let symlink = root.appendingPathComponent(UUID().uuidString.lowercased())
        try fm.createSymbolicLink(at: symlink, withDestinationURL: linkTarget)

        let retentionReport = TemporaryStoragePolicy.cleanupImportedVideos(
            directory: root, now: now, retention: 24 * 3600
        )
        XCTAssertEqual(retentionReport.removedNames, [oldID])
        XCTAssertEqual(retentionReport.removedBytes, 512)
        XCTAssertFalse(fm.fileExists(atPath: oldDir.path))
        XCTAssertTrue(fm.fileExists(atPath: recentDir.path))
        XCTAssertTrue(fm.fileExists(atPath: nonUUID.path))
        XCTAssertTrue(fm.fileExists(atPath: strayFile.path))
        XCTAssertTrue(fm.fileExists(atPath: symlink.path))

        let launchReport = TemporaryStoragePolicy.cleanupImportedVideos(directory: root, now: now)
        XCTAssertEqual(launchReport.removedNames, [recentID])
        XCTAssertEqual(launchReport.removedBytes, 256)
        XCTAssertFalse(fm.fileExists(atPath: recentDir.path))
        XCTAssertTrue(fm.fileExists(atPath: nonUUID.path))
        XCTAssertTrue(fm.fileExists(atPath: strayFile.path))
        XCTAssertTrue(fm.fileExists(atPath: symlink.path))
    }
}
