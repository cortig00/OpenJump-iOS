import Foundation

/// Kind of archived source video stored outside the database. Jump videos are
/// keyed by measurement ID, encoder videos by encoder-session ID.
public enum ArchivedVideoKind: String, Codable, CaseIterable, Sendable {
    case jump
    case encoder
}

/// App-private base directories for archived jump and encoder source videos.
public struct ArchivedVideoDirectories: Equatable, Sendable {
    public let jump: URL
    public let encoder: URL

    public init(jump: URL, encoder: URL) {
        self.jump = jump
        self.encoder = encoder
    }

    public func baseDirectory(for kind: ArchivedVideoKind) -> URL {
        switch kind {
        case .jump: return jump
        case .encoder: return encoder
        }
    }
}

/// One archived video file on disk. `fileName` is the validated
/// `video.<safe ext>` basename; `url` is inside `baseDirectory/<uuid>/`.
public struct ArchivedVideoFile: Equatable, Sendable {
    public let kind: ArchivedVideoKind
    public let entityID: UUID
    public let fileName: String
    public let url: URL
    public let byteCount: Int64

    public init(kind: ArchivedVideoKind, entityID: UUID, fileName: String, url: URL, byteCount: Int64) {
        self.kind = kind
        self.entityID = entityID
        self.fileName = fileName
        self.url = url
        self.byteCount = byteCount
    }
}

public enum ArchivedVideoStoreError: Error, Equatable, Sendable {
    case invalid
    case missing
    case tooLarge
    case checksumMismatch
}

public struct ArchivedVideoStorageSummary: Equatable, Sendable {
    public let videoCount: Int
    public let totalBytes: Int64

    public init(videoCount: Int, totalBytes: Int64) {
        self.videoCount = videoCount
        self.totalBytes = totalBytes
    }
}

/// App-private archive of original source videos shared by jump and encoder
/// saved results (P2-9) and media backup/restore. Layout:
/// `<baseDirectory>/<UPPERCASE-UUID>/video.<safe extension>`. Symlinks and
/// unexpected names are ignored/refused; APFS cloning is used on Darwin.
public enum ArchivedVideoStore {
    public static let maxFileBytes: Int64 = 2 * 1024 * 1024 * 1024
    public static let maxFileNameCodeUnits = 40

    // MARK: Read / lookup

    public static func videoURL(kind: ArchivedVideoKind, entityID: UUID, baseDirectory: URL) -> URL? {
        videoFile(kind: kind, entityID: entityID, baseDirectory: baseDirectory)?.url
    }

    public static func videoFile(kind: ArchivedVideoKind, entityID: UUID, baseDirectory: URL) -> ArchivedVideoFile? {
        let directory = entityDirectory(entityID, baseDirectory: baseDirectory)
        guard let values = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true,
              let entries = try? FileManager.default.contentsOfDirectory(
                  at: directory,
                  includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
                  options: [.skipsHiddenFiles]
              ) else { return nil }
        for url in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = url.lastPathComponent
            guard isValidFileName(name),
                  let child = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  child.isRegularFile == true, child.isSymbolicLink != true,
                  let size = child.fileSize, size > 0, Int64(size) <= maxFileBytes else { continue }
            return ArchivedVideoFile(kind: kind, entityID: entityID, fileName: name, url: url, byteCount: Int64(size))
        }
        return nil
    }

    public static func files(
        forEntityIDs entityIDs: [UUID], kind: ArchivedVideoKind, baseDirectory: URL
    ) -> [ArchivedVideoFile] {
        var seen = Set<UUID>()
        var result: [ArchivedVideoFile] = []
        for id in entityIDs where seen.insert(id).inserted {
            if let file = videoFile(kind: kind, entityID: id, baseDirectory: baseDirectory) {
                result.append(file)
            }
        }
        return result.sorted { $0.entityID.uuidString < $1.entityID.uuidString }
    }

    // MARK: Archive / delete

    @discardableResult
    public static func archive(
        sourceURL: URL, kind: ArchivedVideoKind, entityID: UUID, baseDirectory: URL
    ) throws -> URL {
        let fileManager = FileManager.default
        let sourceValues = try? sourceURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard sourceValues?.isRegularFile == true, sourceValues?.isSymbolicLink != true,
              let sourceSize = sourceValues?.fileSize, sourceSize > 0,
              Int64(sourceSize) <= maxFileBytes else { throw ArchivedVideoStoreError.invalid }
        try fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        let directory = entityDirectory(entityID, baseDirectory: baseDirectory)
        let staging = baseDirectory.appendingPathComponent(".archive-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        let destinationName = "video.\(safeExtension(sourceURL))"
        let stagedFile = staging.appendingPathComponent(destinationName)
        do {
            #if canImport(Darwin)
            let cloned = sourceURL.path.withCString { source in stagedFile.path.withCString { target in clonefile(source, target, 0) } }
            if cloned != 0 { try copyStreaming(from: sourceURL, to: stagedFile, maxBytes: maxFileBytes) }
            #else
            try copyStreaming(from: sourceURL, to: stagedFile, maxBytes: maxFileBytes)
            #endif
            let stagedValues = try stagedFile.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard stagedValues.isRegularFile == true, let stagedSize = stagedValues.fileSize, stagedSize > 0 else {
                throw ArchivedVideoStoreError.invalid
            }
            if fileManager.fileExists(atPath: directory.path) {
                // Entity-scoped old name lets launch cleanup restore the old
                // video if the process dies before the new staging is moved in.
                let old = baseDirectory.appendingPathComponent(
                    ".old-\(entityID.uuidString)-\(UUID().uuidString)", isDirectory: true
                )
                try fileManager.moveItem(at: directory, to: old)
                do {
                    try fileManager.moveItem(at: staging, to: directory)
                    try? fileManager.removeItem(at: old)
                } catch {
                    try? fileManager.moveItem(at: old, to: directory)
                    throw error
                }
            } else {
                try fileManager.moveItem(at: staging, to: directory)
            }
            excludeFromBackup(baseDirectory)
            excludeFromBackup(directory)
            return directory.appendingPathComponent(destinationName)
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
    }

    public static func delete(kind: ArchivedVideoKind, entityID: UUID, baseDirectory: URL) {
        try? FileManager.default.removeItem(at: entityDirectory(entityID, baseDirectory: baseDirectory))
    }

    /// Counts valid archived video files and total bytes across both jump and
    /// encoder archive directories. Skips symlinks, hidden and non-UUID entries.
    public static func storageSummary(
        directories: ArchivedVideoDirectories,
        fileManager: FileManager = .default
    ) -> ArchivedVideoStorageSummary {
        var count = 0
        var totalBytes: Int64 = 0
        for kind in ArchivedVideoKind.allCases {
            let base = directories.baseDirectory(for: kind)
            guard let entries = try? fileManager.contentsOfDirectory(
                at: base,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for url in entries {
                let name = url.lastPathComponent
                guard name.count == 36,
                      let entityID = UUID(uuidString: name),
                      entityID.uuidString == name,
                      let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      values.isDirectory == true,
                      values.isSymbolicLink != true,
                      let file = videoFile(kind: kind, entityID: entityID, baseDirectory: base) else { continue }
                count += 1
                totalBytes += file.byteCount
            }
        }
        return ArchivedVideoStorageSummary(videoCount: count, totalBytes: totalBytes)
    }

    /// Removes all canonical UUID entity directories inside both jump and
    /// encoder archive directories. Symlinks, hidden and non-UUID entries are
    /// left untouched. Returns the number of removed entity directories.
    @discardableResult
    public static func deleteAll(
        directories: ArchivedVideoDirectories,
        fileManager: FileManager = .default
    ) -> Int {
        var removedCount = 0
        for kind in ArchivedVideoKind.allCases {
            let base = directories.baseDirectory(for: kind)
            let removed = reclaimOrphans(
                referencedEntityIDs: [],
                kind: kind,
                baseDirectory: base,
                fileManager: fileManager
            )
            removedCount += removed.count
        }
        return removedCount
    }

    /// Removes canonical UUID entity directories inside `baseDirectory` whose
    /// IDs are not present in `referencedEntityIDs`. Symlinks and hidden or
    /// non-UUID entries are left untouched.
    @discardableResult
    public static func reclaimOrphans(
        referencedEntityIDs: Set<UUID>,
        kind: ArchivedVideoKind,
        baseDirectory: URL,
        fileManager: FileManager = .default
    ) -> [String] {
        _ = kind
        guard let entries = try? fileManager.contentsOfDirectory(
            at: baseDirectory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var removed: [String] = []
        for url in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = url.lastPathComponent
            guard name.count == 36,
                  let entityID = UUID(uuidString: name),
                  entityID.uuidString == name,
                  !referencedEntityIDs.contains(entityID),
                  let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true,
                  values.isSymbolicLink != true else { continue }
            if (try? fileManager.removeItem(at: url)) != nil {
                removed.append(name)
            }
        }
        return removed
    }

    // MARK: Validation / path helpers

    public static func isValidFileName(_ name: String) -> Bool {
        guard name.hasPrefix("video."), !name.contains("/"), !name.contains("\\"), !name.contains("\0"),
              name.utf16.count <= maxFileNameCodeUnits else { return false }
        let ext = String(name.dropFirst("video.".count))
        guard !ext.isEmpty, ext.count <= 12 else { return false }
        return ext.unicodeScalars.allSatisfy { scalar in
            ("a"..."z").contains(Character(scalar)) || ("0"..."9").contains(Character(scalar))
        }
    }

    /// Lowercase ASCII alphanumeric extension (1...12 chars), or `mov`.
    /// Non-ASCII extensions fall back to `mov`; ASCII punctuation is stripped.
    /// Must stay consistent with `isValidFileName`, which rejects anything
    /// else (so archive/lookup/backup never disagree on a stored name).
    public static func safeExtension(_ url: URL) -> String {
        let raw = url.pathExtension.lowercased()
        if raw.unicodeScalars.contains(where: { !$0.isASCII }) { return "mov" }
        let filtered = String(raw.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(12))
        return filtered.isEmpty ? "mov" : filtered
    }

    public static func archiveEntryName(kind: ArchivedVideoKind, entityID: UUID, fileName: String) -> String {
        "videos/\(kind.rawValue)/\(entityID.uuidString.lowercased())/\(fileName)"
    }

    public static func parseArchiveEntryName(
        _ name: String
    ) -> (kind: ArchivedVideoKind, entityID: UUID, fileName: String)? {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, parts[0] == "videos",
              let kind = ArchivedVideoKind(rawValue: parts[1]),
              parts[2].count == 36, parts[2] == parts[2].lowercased(),
              let id = UUID(uuidString: parts[2]),
              id.uuidString.lowercased() == parts[2],
              isValidFileName(parts[3]) else { return nil }
        return (kind, id, parts[3])
    }

    public static func entityDirectory(_ entityID: UUID, baseDirectory: URL) -> URL {
        baseDirectory.appendingPathComponent(entityID.uuidString, isDirectory: true)
    }

    /// Streaming SHA-256 of a regular file bounded by `maxBytes`.
    public static func sha256Hex(
        ofFileAt url: URL, maxBytes: Int64 = maxFileBytes
    ) throws -> (sha256: String, byteCount: Int64) {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, Int64(size) <= maxBytes else {
            throw ArchivedVideoStoreError.invalid
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = StreamingSHA256()
        var read: Int64 = 0
        while true {
            try Task.checkCancellation()
            let chunk = try handle.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty { break }
            read += Int64(chunk.count)
            guard read <= maxBytes else { throw ArchivedVideoStoreError.tooLarge }
            hasher.update(chunk)
        }
        guard read == Int64(size) else { throw ArchivedVideoStoreError.invalid }
        return (hasher.finalizeHex(), read)
    }

    /// Streams a file to a new destination enforcing exact byte count and
    /// SHA-256; removes the partial destination on mismatch/failure.
    public static func copyVerified(
        from source: URL, to destination: URL,
        expectedByteCount: Int64, expectedSHA256: String
    ) throws {
        guard expectedByteCount > 0, expectedByteCount <= maxFileBytes,
              expectedSHA256.count == 64, expectedSHA256 == expectedSHA256.lowercased() else {
            throw ArchivedVideoStoreError.invalid
        }
        let values = try? source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values?.isRegularFile == true, values?.isSymbolicLink != true,
              let sourceSize = values?.fileSize, Int64(sourceSize) == expectedByteCount else {
            throw ArchivedVideoStoreError.checksumMismatch
        }
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: destination.path) { throw ArchivedVideoStoreError.invalid }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard fm.createFile(atPath: destination.path, contents: nil) else { throw ArchivedVideoStoreError.invalid }
        let output: FileHandle
        do {
            output = try FileHandle(forWritingTo: destination)
        } catch {
            try? fm.removeItem(at: destination)
            throw error
        }
        defer { try? output.close() }
        var hasher = StreamingSHA256()
        var copied: Int64 = 0
        do {
            while copied < expectedByteCount {
                try Task.checkCancellation()
                let remaining = expectedByteCount - copied
                let chunk = try input.read(upToCount: Int(min(Int64(1 << 20), remaining))) ?? Data()
                if chunk.isEmpty { break }
                copied += Int64(chunk.count)
                hasher.update(chunk)
                try output.write(contentsOf: chunk)
            }
            let trailing = try input.read(upToCount: 1) ?? Data()
            try output.synchronize()
            guard copied == expectedByteCount, trailing.isEmpty,
                  hasher.finalizeHex() == expectedSHA256 else {
                throw ArchivedVideoStoreError.checksumMismatch
            }
        } catch {
            try? output.close()
            try? fm.removeItem(at: destination)
            throw error
        }
    }

    private static func copyStreaming(from source: URL, to destination: URL, maxBytes: Int64) throws {
        let values = try? source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values?.isRegularFile == true, values?.isSymbolicLink != true,
              let size = values?.fileSize, size > 0, Int64(size) <= maxBytes else {
            throw ArchivedVideoStoreError.invalid
        }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw ArchivedVideoStoreError.invalid
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var copied: Int64 = 0
        while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
            copied += Int64(chunk.count)
            guard copied <= maxBytes else { throw ArchivedVideoStoreError.tooLarge }
            try output.write(contentsOf: chunk)
        }
        try output.synchronize()
        guard copied == Int64(size) else { throw ArchivedVideoStoreError.invalid }
    }

    // MARK: - Restore marker + crash/launch cleanup

    /// Phase of a two-folder restore swap, recorded in a sibling marker file
    /// (`.<base>.restore-state-<token>`) written and synchronized before the
    /// first rename and updated to `committed` only after the DB transaction
    /// succeeds. Launch cleanup uses it to distinguish "old videos still
    /// needed" from "new DB committed, old videos can go".
    public enum RestorePhase: String, Sendable {
        case swapping
        case swappingNew = "swapping-new"
        case committed
    }

    public static func restoreMarkerURL(baseDirectory: URL, token: String) -> URL {
        baseDirectory.deletingLastPathComponent()
            .appendingPathComponent(".\(baseDirectory.lastPathComponent).restore-state-\(token)")
    }

    public static func writeRestoreMarker(
        baseDirectory: URL, token: String, phase: RestorePhase, fileManager: FileManager = .default
    ) throws {
        let marker = restoreMarkerURL(baseDirectory: baseDirectory, token: token)
        try fileManager.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data("\(phase.rawValue)\n".utf8)
        try data.write(to: marker, options: [.atomic])
        if let handle = try? FileHandle(forWritingTo: marker) {
            try? handle.synchronize()
            try? handle.close()
        }
    }

    public static func removeRestoreMarker(baseDirectory: URL, token: String) {
        try? FileManager.default.removeItem(at: restoreMarkerURL(baseDirectory: baseDirectory, token: token))
    }

    /// Best-effort launch recovery for archive/restore artifacts left by a
    /// crash or kill (called before any restore/archive runs):
    /// - `.restore-state-<token>` markers decide the fate of `.old-<token>`:
    ///   `committed` → remove old (DB is new); `swapping`/unknown → roll back
    ///   by restoring old to the live base and preserving any newly installed
    ///   base as `.uncommitted-<token>` (both videos kept; DB may be old/new).
    ///   Without a marker, an `.old-*` sibling is never deleted: it is only
    ///   restored when the live base is missing;
    /// - `.restore-*` sibling staging is removed (incomplete restore);
    /// - inside a base: `.archive-*` staging removed; `.old-<entityUUID>-<token>`
    ///   restores the entity folder when missing or is removed when the new
    ///   folder was installed; legacy/unknown hidden folders are left intact.
    /// Only exact app-generated names are touched; symlinks are skipped;
    /// failures are ignored and never throw. `uncommitted-*` folders and
    /// marker-less `.old-*` siblings may remain for manual recovery.
    @discardableResult
    public static func cleanupStaleArtifacts(
        directories: ArchivedVideoDirectories,
        fileManager: FileManager = .default
    ) -> [String] {
        var removed: [String] = []
        func isUUIDName(_ name: String, prefix: String) -> Bool {
            guard name.hasPrefix(prefix) else { return false }
            let rest = String(name.dropFirst(prefix.count))
            return rest.count == 36 && UUID(uuidString: rest) != nil
        }
        func isRealDirectory(_ url: URL) -> Bool {
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
                return false
            }
            return values.isDirectory == true && values.isSymbolicLink != true
        }
        func isRealFile(_ url: URL) -> Bool {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else {
                return false
            }
            return values.isRegularFile == true && values.isSymbolicLink != true
        }
        func list(_ directory: URL) -> [URL] {
            ((try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
                options: []
            )) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        func remove(_ url: URL, label: String? = nil) {
            if (try? fileManager.removeItem(at: url)) != nil {
                removed.append(label ?? url.lastPathComponent)
            }
        }

        for kind in ArchivedVideoKind.allCases {
            let base = directories.baseDirectory(for: kind)
            let parent = base.deletingLastPathComponent()
            let baseName = base.lastPathComponent
            let siblings = list(parent)

            // 1) Marked restore transactions.
            struct Marker { let url: URL; let name: String; let token: String; let phase: RestorePhase }
            var markers: [Marker] = []
            let markerPrefix = ".\(baseName).restore-state-"
            for item in siblings where item.lastPathComponent.hasPrefix(markerPrefix) && isRealFile(item) {
                let token = String(item.lastPathComponent.dropFirst(markerPrefix.count))
                guard UUID(uuidString: token) != nil else { continue }
                let raw = ((try? String(contentsOf: item, encoding: .utf8)) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let phase = RestorePhase(rawValue: raw) ?? .swapping
                markers.append(Marker(url: item, name: item.lastPathComponent, token: token, phase: phase))
            }
            for marker in markers {
                let old = parent.appendingPathComponent(".\(baseName).old-\(marker.token)", isDirectory: true)
                let staging = parent.appendingPathComponent(".\(baseName).restore-\(marker.token)", isDirectory: true)
                var oldExists = isRealDirectory(old)
                if marker.phase == .committed {
                    if oldExists {
                        if isRealDirectory(base) {
                            remove(old)
                        } else if (try? fileManager.moveItem(at: old, to: base)) != nil {
                            removed.append(old.lastPathComponent)
                        }
                    }
                    if isRealDirectory(staging) { remove(staging) }
                    if !isRealDirectory(old) { remove(marker.url, label: marker.name) }
                } else {
                    if oldExists {
                        if isRealDirectory(base) {
                            let aside = parent.appendingPathComponent(
                                ".\(baseName).uncommitted-\(marker.token)", isDirectory: true
                            )
                            if !fileManager.fileExists(atPath: aside.path),
                               (try? fileManager.moveItem(at: base, to: aside)) != nil {
                                if (try? fileManager.moveItem(at: old, to: base)) != nil {
                                    removed.append(old.lastPathComponent)
                                    oldExists = false
                                } else {
                                    // Could not install old: put the new base back.
                                    try? fileManager.moveItem(at: aside, to: base)
                                }
                            }
                        } else if (try? fileManager.moveItem(at: old, to: base)) != nil {
                            removed.append(old.lastPathComponent)
                            oldExists = false
                        }
                    } else if marker.phase == .swappingNew, isRealDirectory(base) {
                        let aside = parent.appendingPathComponent(
                            ".\(baseName).uncommitted-\(marker.token)", isDirectory: true
                        )
                        if !fileManager.fileExists(atPath: aside.path),
                           (try? fileManager.moveItem(at: base, to: aside)) != nil {
                            removed.append(aside.lastPathComponent)
                        }
                    }
                    if isRealDirectory(staging) { remove(staging) }
                    if !oldExists && !(marker.phase == .swappingNew && isRealDirectory(base)) {
                        remove(marker.url, label: marker.name)
                    }
                }
            }

            // 2) Unmarked siblings: staging is incomplete; old folders are
            //    never deleted without a committed marker (only restored when
            //    the live base is missing).
            for item in siblings where isRealDirectory(item) {
                let name = item.lastPathComponent
                if isUUIDName(name, prefix: ".\(baseName).restore-") {
                    remove(item)
                } else if isUUIDName(name, prefix: ".\(baseName).old-") {
                    let token = String(name.dropFirst(".\(baseName).old-".count))
                    if !fileManager.fileExists(atPath: restoreMarkerURL(baseDirectory: base, token: token).path),
                       !fileManager.fileExists(atPath: base.path),
                       (try? fileManager.moveItem(at: item, to: base)) != nil {
                        removed.append(name)
                    }
                }
            }

            // 3) Inside a base directory: archive staging and entity-scoped old.
            if isRealDirectory(base) {
                for child in list(base) where isRealDirectory(child) {
                    let name = child.lastPathComponent
                    if isUUIDName(name, prefix: ".archive-") {
                        remove(child, label: "\(baseName)/\(name)")
                    } else if name.hasPrefix(".old-") {
                        let rest = String(name.dropFirst(".old-".count))
                        // Entity-scoped format: <entityUUID>-<tokenUUID>.
                        guard rest.count == 73, rest[rest.index(rest.startIndex, offsetBy: 36)] == "-",
                              let entityID = UUID(uuidString: String(rest.prefix(36))),
                              UUID(uuidString: String(rest.suffix(36))) != nil else {
                            continue // Legacy/unknown hidden folder: preserve.
                        }
                        let target = entityDirectory(entityID, baseDirectory: base)
                        if isRealDirectory(target) {
                            remove(child, label: "\(baseName)/\(name)")
                        } else if (try? fileManager.moveItem(at: child, to: target)) != nil {
                            removed.append("\(baseName)/\(name)")
                        }
                    }
                }
            }
        }
        return removed.sorted()
    }

    private static func excludeFromBackup(_ url: URL) {
        #if os(iOS)
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
        #endif
    }
}
