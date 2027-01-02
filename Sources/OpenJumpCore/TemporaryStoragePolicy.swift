import Foundation

/// Kind of app-owned temporary artifact eligible for launch cleanup.
public enum TemporaryArtifactKind: String, Equatable, Sendable {
    case exportDirectory
    case reportsDirectory
    case captureStagingRoot
    case temporaryFile
}

/// Result of one cleanup sweep over the app's temporary directory.
public struct TemporaryStorageCleanupReport: Equatable, Sendable {
    public let removedNames: [String]
    public let removedBytes: Int64
    public let failedNames: [String]

    public init(removedNames: [String] = [], removedBytes: Int64 = 0, failedNames: [String] = []) {
        self.removedNames = removedNames
        self.removedBytes = removedBytes
        self.failedNames = failedNames
    }
}

/// R3 launch-time cleanup for app-owned temporary artifacts that inline
/// cleanup can miss after a crash/kill (export folders, share PNGs/CSVs,
/// capture staging, report PDFs). Deliberately conservative: only exact
/// generated names directly under the supplied temporary directory are
/// considered; symlinks are never followed/removed; unrelated files are
/// untouched; regular artifacts must be older than the retention interval.
public enum TemporaryStoragePolicy {
    /// Default age before orphaned exports/share files/capture folders may be
    /// removed. Active UI operations finish well within this window, and the
    /// sweep is only invoked at launch; 24 h also survives long foreground
    /// sessions without touching recently created files.
    public static let defaultRetention: TimeInterval = 24 * 60 * 60

    static let reportsDirectoryName = "OpenJumpReports"
    static let captureStagingRootName = "OpenJumpCapture"
    static let exportDirectoryPrefix = "openjump-export-"
    static let exportDirectoryPrefixes = [exportDirectoryPrefix, "openjump-export-angle-"]

    /// (prefix, extension) pairs for UUID-suffixed temporary files created by
    /// ResultCSVWriter/PNG/MP4 share paths.
    static let temporaryFilePatterns: [(prefix: String, ext: String)] = [
        ("openjump-share-", "png"),
        ("openjump-encoder-share-", "png"),
        ("openjump-mobility-", "png"),
        ("openjump-fvp-share-", "png"),
        ("openjump-live-", "mp4"),
        ("openjump-live-trim-", "mp4"),
        ("openjump_encoder_samples_", "csv"),
        ("openjump-jump-", "csv"),
        ("openjump-angles-", "csv"),
    ]

    /// Classifies one direct child of the temporary directory. Returns nil for
    /// anything that is not an exact app-generated artifact name.
    public static func kind(forName name: String, isDirectory: Bool) -> TemporaryArtifactKind? {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), name != ".", name != ".." else {
            return nil
        }
        if isDirectory {
            if name == reportsDirectoryName { return .reportsDirectory }
            if name == captureStagingRootName { return .captureStagingRoot }
            if exportDirectoryPrefixes.contains(where: { isUUIDBacked(name, prefix: $0, ext: nil) }) {
                return .exportDirectory
            }
            return nil
        }
        for pattern in temporaryFilePatterns
        where isUUIDBacked(name, prefix: pattern.prefix, ext: pattern.ext) {
            return .temporaryFile
        }
        return nil
    }

    /// Retained for callers/tests: whether a child should be removed given its
    /// artifact kind, modification date and retention policy. Report PDFs are
    /// always removed because they may contain PII and the sweep runs at cold
    /// launch before any report can be active. Export directories/capture
    /// folders/files require a known modification date older than `retention`
    /// (a missing date is treated as stale for our own generated names).
    public static func shouldRemove(
        kind: TemporaryArtifactKind,
        modifiedAt: Date?,
        now: Date,
        retention: TimeInterval = defaultRetention
    ) -> Bool {
        switch kind {
        case .reportsDirectory:
            return true
        case .exportDirectory, .temporaryFile, .captureStagingRoot:
            guard let modifiedAt else { return true }
            return now.timeIntervalSince(modifiedAt) >= max(retention, 0)
        }
    }

    /// Sweeps direct children of `directory` and returns what was removed or
    /// failed. `OpenJumpCapture` is inspected one level deep for UUID staging
    /// folders; every other artifact is removed only when it is itself a
    /// regular file/directory directly under `directory`. Symlinks and
    /// non-matching names are skipped. Failures are collected, never thrown.
    @discardableResult
    public static func cleanup(
        directory: URL,
        now: Date = Date(),
        retention: TimeInterval = defaultRetention,
        fileManager: FileManager = .default
    ) -> TemporaryStorageCleanupReport {
        var removed: [String] = []
        var removedBytes: Int64 = 0
        var failed: [String] = []
        let children: [URL]
        do {
            children = try fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [
                    .isDirectoryKey, .isSymbolicLinkKey,
                    .contentModificationDateKey, .fileSizeKey,
                ],
                options: [.skipsHiddenFiles]
            ).sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            return TemporaryStorageCleanupReport()
        }
        for url in children {
            let name = url.lastPathComponent
            guard let values = try? url.resourceValues(forKeys: [
                .isDirectoryKey, .isSymbolicLinkKey,
                .contentModificationDateKey, .fileSizeKey,
            ]) else { continue }
            if values.isSymbolicLink == true { continue }
            let isDirectory = values.isDirectory == true
            guard let kind = kind(forName: name, isDirectory: isDirectory) else { continue }
            if kind == .captureStagingRoot {
                let captureResult = cleanupCaptureStaging(
                    root: url, now: now, retention: retention,
                    fileManager: fileManager
                )
                removed.append(contentsOf: captureResult.removed)
                removedBytes += captureResult.bytes
                failed.append(contentsOf: captureResult.failed)
                continue
            }
            guard shouldRemove(
                kind: kind,
                modifiedAt: values.contentModificationDate,
                now: now,
                retention: retention
            ) else { continue }
            let bytes = isDirectory
                ? directoryBytes(url, fileManager: fileManager)
                : Int64(max(values.fileSize ?? 0, 0))
            do {
                try fileManager.removeItem(at: url)
                removed.append(name)
                removedBytes += bytes
            } catch {
                failed.append(name)
            }
        }
        return TemporaryStorageCleanupReport(
            removedNames: removed, removedBytes: removedBytes, failedNames: failed
        )
    }

    /// Cold-launch cleanup for orphaned per-import video staging directories
    /// under `Caches/OpenJumpImportedVideos/<uuid>/`. Only canonical 36-char
    /// UUID directories older than `retention` are removed; symlinks and
    /// unrelated files/folders are untouched.
    @discardableResult
    public static func cleanupImportedVideos(
        directory: URL,
        now: Date = Date(),
        retention: TimeInterval = 0,
        fileManager: FileManager = .default
    ) -> TemporaryStorageCleanupReport {
        var removed: [String] = []
        var removedBytes: Int64 = 0
        var failed: [String] = []
        let children: [URL]
        do {
            children = try fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [
                    .isDirectoryKey, .isSymbolicLinkKey,
                    .contentModificationDateKey, .fileSizeKey,
                ],
                options: [.skipsHiddenFiles]
            ).sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            return TemporaryStorageCleanupReport()
        }
        for url in children {
            let name = url.lastPathComponent
            guard name.count == 36,
                  let parsed = UUID(uuidString: name),
                  parsed.uuidString.lowercased() == name.lowercased(),
                  let values = try? url.resourceValues(forKeys: [
                      .isDirectoryKey, .isSymbolicLinkKey,
                      .contentModificationDateKey, .fileSizeKey,
                  ]),
                  values.isSymbolicLink != true,
                  values.isDirectory == true else { continue }
            if retention > 0, let modifiedAt = values.contentModificationDate,
               now.timeIntervalSince(modifiedAt) < retention {
                continue
            }
            let bytes = directoryBytes(url, fileManager: fileManager)
            do {
                try fileManager.removeItem(at: url)
                removed.append(name)
                removedBytes += bytes
            } catch {
                failed.append(name)
            }
        }
        return TemporaryStorageCleanupReport(
            removedNames: removed, removedBytes: removedBytes, failedNames: failed
        )
    }

    // MARK: - Capture staging

    private struct CaptureCleanup {
        var removed: [String] = []
        var bytes: Int64 = 0
        var failed: [String] = []
    }

    /// Capture staging is temporaryDirectory/OpenJumpCapture/<uuid>/. Only
    /// UUID-named child folders older than retention are removed; newer/active
    /// captures and unknown files are preserved. The root is removed only when
    /// it becomes empty and is itself stale; a symlink root is never followed.
    private static func cleanupCaptureStaging(
        root: URL,
        now: Date,
        retention: TimeInterval,
        fileManager: FileManager
    ) -> CaptureCleanup {
        var result = CaptureCleanup()
        let children: [URL]
        do {
            children = try fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [
                    .isDirectoryKey, .isSymbolicLinkKey,
                    .contentModificationDateKey, .fileSizeKey,
                ],
                options: [.skipsHiddenFiles]
            ).sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            return result
        }
        for url in children {
            let name = url.lastPathComponent
            guard name.count == 36, UUID(uuidString: name) != nil,
                  let values = try? url.resourceValues(forKeys: [
                      .isDirectoryKey, .isSymbolicLinkKey,
                      .contentModificationDateKey, .fileSizeKey,
                  ]),
                  values.isSymbolicLink != true,
                  values.isDirectory == true,
                  shouldRemove(
                      kind: .captureStagingRoot,
                      modifiedAt: values.contentModificationDate,
                      now: now,
                      retention: retention
                  ) else { continue }
            let bytes = directoryBytes(url, fileManager: fileManager)
            do {
                try fileManager.removeItem(at: url)
                result.removed.append("\(captureStagingRootName)/\(name)")
                result.bytes += bytes
            } catch {
                result.failed.append("\(captureStagingRootName)/\(name)")
            }
        }
        // Remove the empty root only when its own modification date is stale
        // (a freshly emptied/created root is harmless to keep until next
        // launch; stale empty roots are cleaned).
        if let remaining = try? fileManager.contentsOfDirectory(atPath: root.path),
           remaining.isEmpty,
           let values = try? root.resourceValues(forKeys: [
               .isSymbolicLinkKey, .contentModificationDateKey,
           ]),
           values.isSymbolicLink != true,
           shouldRemove(
               kind: .captureStagingRoot,
               modifiedAt: values.contentModificationDate,
               now: now,
               retention: retention
           ) {
            do {
                try fileManager.removeItem(at: root)
                result.removed.append(captureStagingRootName)
            } catch {
                result.failed.append(captureStagingRootName)
            }
        }
        return result
    }

    // MARK: - Naming/byte helpers

    private static func isUUIDBacked(_ name: String, prefix: String, ext: String?) -> Bool {
        guard name.hasPrefix(prefix) else { return false }
        var remainder = String(name.dropFirst(prefix.count))
        if let ext {
            guard remainder.hasSuffix("." + ext) else { return false }
            remainder = String(remainder.dropLast(ext.count + 1))
        }
        guard remainder.count == 36, let parsed = UUID(uuidString: remainder) else { return false }
        // Accept canonical UUID spelling only (case-insensitive UUID string
        // representation from UUID().uuidString or lowercased fixtures).
        return parsed.uuidString.lowercased() == remainder.lowercased()
    }

    /// Sums regular-file sizes below one of our own directories without
    /// following symlinks. Best-effort (0 on enumeration failure).
    private static func directoryBytes(_ url: URL, fileManager: FileManager) -> Int64 {
        var total: Int64 = 0
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        for case let child as URL in enumerator {
            guard let values = try? child.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
            ]), values.isSymbolicLink != true, values.isRegularFile == true else { continue }
            total += Int64(max(values.fileSize ?? 0, 0))
        }
        return total
    }
}
