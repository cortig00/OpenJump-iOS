import Foundation

extension SQLiteStore {
    /// Builds a self-contained media backup: the metadata-only Apple JSON
    /// manifest (with `mediaIncluded=true`) plus every referenced angle-frame
    /// PNG, stored in a deterministic uncompressed ZIP.
    public func exportMediaBackup(
        imageStore: PrivateAngleImageStore,
        createdAt: Date = Date(),
        limits: AppleExportLimits = .standard
    ) throws -> AppleExportResult {
        try limits.validate()
        let metadata = try exportData(
            format: .jsonBackup,
            createdAt: createdAt,
            limits: limits,
            includeMedia: true
        )
        let document: AppleBackupDocumentDTO
        do {
            document = try JSONDecoder().decode(AppleBackupDocumentDTO.self, from: metadata.data)
        } catch {
            throw AppleDataExportError.invalidSnapshot
        }
        guard document.contract == "openjump-apple-backup",
              document.formatVersion == 2,
              document.mediaIncluded == true else {
            throw AppleDataExportError.invalidSnapshot
        }

        var entries = [StoredZipEntry(name: "manifest.json", data: metadata.data)]
        var seenKeys = Set<String>()
        var imageCount = 0
        var imageBytes: Int64 = 0
        for analysis in document.angleAnalyses ?? [] {
            for frame in analysis.frames {
                guard PrivateAngleImageStore.isValidKey(frame.imageKey),
                      frame.imageMimeType == "image/png",
                      seenKeys.insert(frame.imageKey).inserted,
                      frame.imageByteCount > 0,
                      frame.imageByteCount <= Int64(PrivateAngleImageStore.maxImageBytes) else {
                    throw AppleDataExportError.invalidSnapshot
                }
                guard let data = try? imageStore.readVerified(
                    key: frame.imageKey,
                    expectedSha256: frame.imageSha256,
                    expectedByteCount: frame.imageByteCount
                ) else {
                    throw AppleDataExportError.mediaUnavailable
                }
                guard let info = try? PrivateAngleImageStore.inspectPNG(data),
                      info.width == frame.imageWidth,
                      info.height == frame.imageHeight,
                      info.byteCount == Int(frame.imageByteCount),
                      info.sha256 == frame.imageSha256 else {
                    throw AppleDataExportError.mediaUnavailable
                }
                guard imageBytes <= Int64(limits.maxMediaBytes) - frame.imageByteCount else {
                    throw AppleDataExportError.tooLarge
                }
                imageBytes += frame.imageByteCount
                imageCount += 1
                entries.append(StoredZipEntry(name: "images/\(frame.imageKey)", data: data))
            }
        }
        guard entries.count <= limits.angleFrames + 1 else { throw AppleDataExportError.tooLarge }

        let archive: Data
        do {
            archive = try StoredZipArchive.write(entries: entries, maxBytes: limits.maxMediaBytes)
        } catch StoredZipError.tooLarge {
            throw AppleDataExportError.tooLarge
        } catch {
            throw AppleDataExportError.invalidSnapshot
        }
        return AppleExportResult(
            format: .mediaBackup,
            data: archive,
            profileCount: metadata.profileCount,
            measurementCount: metadata.measurementCount,
            metricCount: metadata.metricCount,
            groupCount: metadata.groupCount,
            mobilityCount: metadata.mobilityCount,
            angleAnalysisCount: metadata.angleAnalysisCount,
            fvpAssessmentCount: metadata.fvpAssessmentCount,
            encoderSessionCount: metadata.encoderSessionCount,
            mediaIncluded: true,
            angleImageCount: imageCount,
            angleImageByteCount: imageBytes,
            createdAt: metadata.createdAt
        )
    }

    /// Validates and restores a media archive. Images are validated before any
    /// write; new files use fresh keys and are removed on failure, existing
    /// verified files are reused, and the database replace remains one atomic
    /// transaction. Old orphaned images are reclaimed only after DB commit.
    public func restoreAppleMediaBackup(
        from data: Data,
        imageStore: PrivateAngleImageStore,
        limits: AppleExportLimits = .standard
    ) throws -> BackupImportReport {
        try limits.validate()
        guard data.count <= limits.maxMediaBytes else { throw AppleDataExportError.tooLarge }
        let entries: [StoredZipEntry]
        do {
            entries = try StoredZipArchive.read(
                data,
                maxEntries: limits.angleFrames + 1,
                maxEntryBytes: PrivateAngleImageStore.maxImageBytes,
                maxTotalEntryBytes: limits.maxMediaBytes
            )
        } catch StoredZipError.tooLarge {
            throw AppleDataExportError.tooLarge
        } catch {
            throw AppleDataExportError.invalidSnapshot
        }
        guard let manifestData = entries.first(where: { $0.name == "manifest.json" })?.data,
              manifestData.count <= limits.maxBytes else {
            throw AppleDataExportError.invalidSnapshot
        }
        let document: AppleBackupDocumentDTO
        do {
            document = try JSONDecoder().decode(AppleBackupDocumentDTO.self, from: manifestData)
        } catch {
            throw AppleDataExportError.invalidSnapshot
        }
        guard document.contract == "openjump-apple-backup",
              document.formatVersion == 2,
              document.mediaIncluded == true else {
            throw AppleDataExportError.invalidSnapshot
        }

        var frameByKey: [String: AppleExportAngleFrame] = [:]
        for analysis in document.angleAnalyses ?? [] {
            for frame in analysis.frames {
                guard PrivateAngleImageStore.isValidKey(frame.imageKey),
                      frame.imageMimeType == "image/png",
                      frame.imageByteCount > 0,
                      frame.imageByteCount <= Int64(PrivateAngleImageStore.maxImageBytes),
                      frameByKey[frame.imageKey] == nil else {
                    throw AppleDataExportError.invalidSnapshot
                }
                frameByKey[frame.imageKey] = frame
            }
        }
        guard frameByKey.count <= limits.angleFrames else { throw AppleDataExportError.tooLarge }
        var imageDataByKey: [String: Data] = [:]
        for entry in entries where entry.name != "manifest.json" {
            let prefix = "images/"
            guard entry.name.hasPrefix(prefix) else { throw AppleDataExportError.invalidSnapshot }
            let key = String(entry.name.dropFirst(prefix.count))
            guard frameByKey[key] != nil, imageDataByKey[key] == nil else {
                throw AppleDataExportError.invalidSnapshot
            }
            imageDataByKey[key] = entry.data
        }
        guard imageDataByKey.count == frameByKey.count else {
            throw AppleDataExportError.invalidSnapshot
        }

        // Validate every image before writing anything.
        for (key, frame) in frameByKey {
            guard let image = imageDataByKey[key],
                  Int64(image.count) == frame.imageByteCount,
                  image.count <= PrivateAngleImageStore.maxImageBytes,
                  let info = try? PrivateAngleImageStore.inspectPNG(image),
                  info.width == frame.imageWidth,
                  info.height == frame.imageHeight,
                  info.sha256 == frame.imageSha256 else {
                throw AppleDataExportError.invalidSnapshot
            }
        }

        var keyMap: [String: String] = [:]
        var newlyCreatedKeys: [String] = []
        var reused = 0
        let existingKeys: Set<String>
        do {
            existingKeys = try imageStore.storedPNGKeys()
        } catch {
            throw AppleDataExportError.mediaUnavailable
        }
        // Replace-all restore will reclaim every existing PNG that is not
        // reused. Count that projected removal in the quota check so a store
        // full of old analyses can still restore a fitting backup.
        var reuseKeys = Set<String>()
        for key in frameByKey.keys {
            guard let frame = frameByKey[key] else { continue }
            if (try? imageStore.verify(
                key: key,
                expectedSha256: frame.imageSha256,
                expectedByteCount: frame.imageByteCount
            )) == true {
                reuseKeys.insert(key)
            }
        }
        let projectedRemovalKeys = existingKeys.subtracting(reuseKeys)
        var usedKeys = existingKeys
        do {
            for key in frameByKey.keys.sorted() {
                guard let frame = frameByKey[key], let image = imageDataByKey[key] else {
                    throw AppleDataExportError.invalidSnapshot
                }
                if reuseKeys.contains(key) {
                    keyMap[key] = key
                    reused += 1
                    continue
                }
                var newKey: String
                repeat {
                    newKey = UUID().uuidString.lowercased() + ".png"
                } while usedKeys.contains(newKey)
                usedKeys.insert(newKey)
                do {
                    let metadata = try imageStore.savePNG(
                        image,
                        key: newKey,
                        projectedRemovalKeys: projectedRemovalKeys
                    )
                    newlyCreatedKeys.append(newKey)
                    guard metadata.sha256 == frame.imageSha256,
                          metadata.byteCount == frame.imageByteCount,
                          metadata.width == frame.imageWidth,
                          metadata.height == frame.imageHeight else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    keyMap[key] = newKey
                } catch let error as PrivateAngleImageStoreError {
                    if case .totalQuotaExceeded = error {
                        throw AppleDataExportError.tooLarge
                    }
                    throw AppleDataExportError.mediaUnavailable
                }
            }
        } catch {
            for key in newlyCreatedKeys { try? imageStore.delete(key: key) }
            throw error
        }

        do {
            let report = try restoreAppleBackupImpl(
                from: manifestData,
                limits: limits,
                angleImageKeyMap: keyMap,
                allowMediaIncluded: true,
                angleImagesRestored: newlyCreatedKeys.count,
                angleImagesReused: reused
            )
            // DB is now the single source of truth; remove stale files.
            _ = try? imageStore.reclaimOrphans(referencedKeys: Set(keyMap.values))
            return report
        } catch {
            for key in newlyCreatedKeys { try? imageStore.delete(key: key) }
            throw error
        }
    }
}

/// Restore options for URL/streaming media backups (P2-9). Disabling
/// `restoreArchivedVideos` restores metadata + angle images only and leaves any
/// existing archived-video folders untouched (partial restore).
public struct AppleMediaRestoreOptions: Equatable, Sendable {
    public var restoreArchivedVideos: Bool

    public init(restoreArchivedVideos: Bool = true) {
        self.restoreArchivedVideos = restoreArchivedVideos
    }
}

/// Manifest-derived summary of a media backup used for import UI gating and
/// conservative free-space preflight. Values are untrusted manifest figures;
/// restore re-validates everything before changing files.
public struct AppleMediaBackupInspection: Equatable, Sendable {
    public let hasVideoSection: Bool
    public let archivedVideoCount: Int
    public let archivedVideoBytes: Int64
    public let angleImageBytes: Int64
    public let archiveFileBytes: Int64
}

extension SQLiteStore {
    /// Streaming media backup export to a file URL (P2-9). The manifest and
    /// angle PNGs are validated as before; optional archived jump/encoder
    /// videos are streamed in 1 MiB chunks (hashed on the fly) and never loaded
    /// into memory. The ZIP (stored entries, ZIP32) is written to a sibling
    /// partial file and atomically moved to `destination` on success.
    ///
    /// Archive size is bounded by: angle images ≤ maxMediaBytes, archived
    /// videos ≤ maxArchivedVideoBytes (≤ 2 GiB), manifest ≤ maxBytes. If
    /// `includeArchivedVideos` is true, `archivedVideos` directories are
    /// required; only files for entities present in the exported DB are
    /// included (orphan/malformed archive files are ignored).
    public func exportMediaBackup(
        to destination: URL,
        imageStore: PrivateAngleImageStore,
        includeArchivedVideos: Bool = false,
        archivedVideos: ArchivedVideoDirectories? = nil,
        createdAt: Date = Date(),
        limits: AppleExportLimits = .standard,
        availableCapacityBytes: Int64? = nil,
        progress: ((Double) -> Void)? = nil
    ) throws -> AppleMediaBackupExportResult {
        try limits.validate()
        guard !includeArchivedVideos || archivedVideos != nil else {
            throw AppleDataExportError.invalidSnapshot
        }
        try Task.checkCancellation()
        let metadata = try exportData(
            format: .jsonBackup, createdAt: createdAt, limits: limits, includeMedia: true
        )
        let document: AppleBackupDocumentDTO
        do {
            document = try JSONDecoder().decode(AppleBackupDocumentDTO.self, from: metadata.data)
        } catch {
            throw AppleDataExportError.invalidSnapshot
        }
        guard document.contract == "openjump-apple-backup",
              document.formatVersion == 2, document.mediaIncluded == true else {
            throw AppleDataExportError.invalidSnapshot
        }

        var imageEntries: [StoredZipWriteEntry] = []
        var seenKeys = Set<String>()
        var imageCount = 0
        var imageBytes: Int64 = 0
        for analysis in document.angleAnalyses ?? [] {
            for frame in analysis.frames {
                guard PrivateAngleImageStore.isValidKey(frame.imageKey),
                      frame.imageMimeType == "image/png",
                      seenKeys.insert(frame.imageKey).inserted,
                      frame.imageByteCount > 0,
                      frame.imageByteCount <= Int64(PrivateAngleImageStore.maxImageBytes) else {
                    throw AppleDataExportError.invalidSnapshot
                }
                guard imageBytes <= Int64(limits.maxMediaBytes) - frame.imageByteCount else {
                    throw AppleDataExportError.tooLarge
                }
                let verifiedURL: URL = try {
                    guard let data = try? imageStore.readVerified(
                        key: frame.imageKey,
                        expectedSha256: frame.imageSha256,
                        expectedByteCount: frame.imageByteCount
                    ) else {
                        throw AppleDataExportError.mediaUnavailable
                    }
                    guard let info = try? PrivateAngleImageStore.inspectPNG(data),
                          info.width == frame.imageWidth,
                          info.height == frame.imageHeight,
                          info.byteCount == Int(frame.imageByteCount),
                          info.sha256 == frame.imageSha256 else {
                        throw AppleDataExportError.mediaUnavailable
                    }
                    guard let url = try? imageStore.fileURL(forKey: frame.imageKey) else {
                        throw AppleDataExportError.mediaUnavailable
                    }
                    return url
                }()
                let writeEntry: StoredZipWriteEntry
                do {
                    writeEntry = try StoredZipWriteEntry(name: "images/\(frame.imageKey)", fileURL: verifiedURL)
                } catch {
                    throw AppleDataExportError.mediaUnavailable
                }
                guard writeEntry.byteCount == frame.imageByteCount else {
                    throw AppleDataExportError.mediaUnavailable
                }
                imageBytes += frame.imageByteCount
                imageCount += 1
                imageEntries.append(writeEntry)
            }
        }
        guard imageEntries.count <= limits.angleFrames else { throw AppleDataExportError.tooLarge }

        var videoEntries: [(entry: StoredZipWriteEntry, id: UUID, kind: ArchivedVideoKind, fileName: String)] = []
        var additionalVideoBytes: Int64 = 0
        if includeArchivedVideos, let archivedVideos {
            let measurementIDs = document.measurements.compactMap { UUID(uuidString: $0.id) }
                .sorted { $0.uuidString < $1.uuidString }
            let encoderIDs = (document.encoderSessions ?? []).compactMap { UUID(uuidString: $0.id) }
                .sorted { $0.uuidString < $1.uuidString }
            let jumpFiles = ArchivedVideoStore.files(
                forEntityIDs: measurementIDs, kind: .jump,
                baseDirectory: archivedVideos.jump
            )
            let encoderFiles = ArchivedVideoStore.files(
                forEntityIDs: encoderIDs, kind: .encoder,
                baseDirectory: archivedVideos.encoder
            )
            let files = jumpFiles + encoderFiles
            guard files.count <= limits.archivedVideos else { throw AppleDataExportError.tooLarge }
            for file in files {
                guard ArchiveVideoManifestRules.isValidFileName(file.fileName),
                      file.byteCount > 0,
                      additionalVideoBytes <= limits.maxArchivedVideoBytes - file.byteCount else {
                    throw AppleDataExportError.tooLarge
                }
                additionalVideoBytes += file.byteCount
                let name = ArchivedVideoStore.archiveEntryName(
                    kind: file.kind, entityID: file.entityID, fileName: file.fileName
                )
                do {
                    let writeEntry = try StoredZipWriteEntry(name: name, fileURL: file.url)
                    guard writeEntry.byteCount == file.byteCount else {
                        throw AppleDataExportError.mediaUnavailable
                    }
                    videoEntries.append((writeEntry, file.entityID, file.kind, file.fileName))
                } catch let error as AppleDataExportError {
                    throw error
                } catch {
                    throw AppleDataExportError.mediaUnavailable
                }
            }
        }

        // Advisory free-space preflight before creating any temp archive.
        // Unknown capacity proceeds (ENOSPC remains authoritative); estimates
        // ZIP payload + a small manifest upper bound + per-entry headers.
        let manifestEstimate = Int64(metadata.data.count) + Int64(videoEntries.count) * 512 + 1_024
        let preflightRequired = StorageSpacePreflight.mediaArchiveEstimateBytes(
            payloadBytes: StorageSpacePreflight.saturatingAdd(imageBytes, additionalVideoBytes),
            manifestBytes: manifestEstimate,
            entryCount: imageEntries.count + videoEntries.count + 1
        )
        try StorageSpacePreflight.requireSpace(
            requiredBytes: preflightRequired, availableBytes: availableCapacityBytes
        )

        let fm = FileManager.default
        let parent = destination.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let partial = parent.appendingPathComponent(".\(destination.lastPathComponent).partial-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: partial) }

        let totalEntries = imageEntries.count + videoEntries.count + 1
        let perEntrySlack: Int64 = 1_024
        let archiveLimit = Int64(limits.maxMediaBytes) + limits.maxArchivedVideoBytes
            + Int64(limits.maxBytes) + Int64(totalEntries) * perEntrySlack + 65_536
        let writer: StoredZipStreamWriter
        do {
            writer = try StoredZipStreamWriter(
                destination: partial,
                maxTotalBytes: min(archiveLimit, Int64(UInt32.max) - 1),
                maxEntryBytes: max(Int64(PrivateAngleImageStore.maxImageBytes), limits.maxArchivedVideoBytes),
                maxEntries: max(totalEntries, 1)
            )
        } catch StoredZipError.tooLarge {
            throw AppleDataExportError.tooLarge
        } catch {
            if StorageFailureClassifier.isOutOfSpace(error) { throw error }
            throw AppleDataExportError.mediaUnavailable
        }

        do {
            progress?(0)
            var done = 0
            for entry in imageEntries {
                try Task.checkCancellation()
                try writer.add(entry)
                done += 1
                progress?(Double(done) / Double(totalEntries))
            }
            var manifestVideos: [AppleExportArchivedVideo] = []
            for video in videoEntries {
                try Task.checkCancellation()
                var hasher = StreamingSHA256()
                do {
                    try writer.add(video.entry) { hasher.update($0) }
                } catch let error as ArchivedVideoStoreError {
                    throw error == .tooLarge ? AppleDataExportError.tooLarge : AppleDataExportError.mediaUnavailable
                } catch let error as StoredZipError {
                    throw error == .tooLarge ? AppleDataExportError.tooLarge : AppleDataExportError.mediaUnavailable
                }
                manifestVideos.append(AppleExportArchivedVideo(
                    id: video.id.uuidString,
                    kind: video.kind.rawValue,
                    fileName: video.fileName,
                    byteCount: video.entry.byteCount,
                    sha256: hasher.finalizeHex()
                ))
                done += 1
                progress?(Double(done) / Double(totalEntries))
            }
            let manifestData: Data
            if includeArchivedVideos {
                manifestData = try Self.manifestAppendingArchivedVideos(
                    metadata.data, videos: manifestVideos, videosIncluded: true
                )
            } else {
                manifestData = metadata.data
            }
            // Video sections grow the manifest; keep the exported manifest
            // within the same maxBytes budget restore/detect/reader enforce so
            // an export can never produce an archive its own restore rejects.
            guard manifestData.count <= limits.maxBytes else {
                throw AppleDataExportError.tooLarge
            }
            let manifestEntry = StoredZipWriteEntry(name: "manifest.json", data: manifestData)
            do {
                try writer.add(manifestEntry)
            } catch let error as StoredZipError {
                throw error == .tooLarge ? AppleDataExportError.tooLarge : AppleDataExportError.invalidSnapshot
            }
            do {
                _ = try writer.finish()
            } catch let error as StoredZipError {
                throw error == .tooLarge ? AppleDataExportError.tooLarge : AppleDataExportError.mediaUnavailable
            }
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: partial, to: destination)
            progress?(1)
        } catch let error as AppleDataExportError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Preserve OS/storage errors (e.g. ENOSPC) for the storage-full
            // classifier; map archive-format failures to invalidSnapshot.
            if error is StoredZipError || error is ArchivedVideoStoreError {
                throw AppleDataExportError.invalidSnapshot
            }
            throw error
        }

        return AppleMediaBackupExportResult(
            profileCount: metadata.profileCount,
            measurementCount: metadata.measurementCount,
            metricCount: metadata.metricCount,
            groupCount: metadata.groupCount,
            mobilityCount: metadata.mobilityCount,
            angleAnalysisCount: metadata.angleAnalysisCount,
            fvpAssessmentCount: metadata.fvpAssessmentCount,
            encoderSessionCount: metadata.encoderSessionCount,
            mediaIncluded: true,
            angleImageCount: imageCount,
            angleImageByteCount: imageBytes,
            archivedVideoCount: videoEntries.count,
            archivedVideoByteCount: additionalVideoBytes,
            createdAt: metadata.createdAt
        )
    }

    /// Appends P2-9 media-only manifest sections without re-encoding the whole
    /// database metadata JSON.
    private static func manifestAppendingArchivedVideos(
        _ metadata: Data, videos: [AppleExportArchivedVideo], videosIncluded: Bool
    ) throws -> Data {
        guard metadata.last == 125 else { throw AppleDataExportError.invalidSnapshot }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let videoArray: Data
        do {
            videoArray = try encoder.encode(videos)
        } catch {
            throw AppleDataExportError.invalidSnapshot
        }
        var output = metadata
        output.removeLast()
        output.append(contentsOf: ",\"videosIncluded\":\(videosIncluded ? "true" : "false"),\"archivedVideos\":".utf8)
        output.append(videoArray)
        output.append(125)
        return output
    }

    /// Streaming restore from a media backup URL (P2-9). Validates the whole
    /// ZIP manifest, every image and (when restoring videos) streams every
    /// archived video to a staging tree verifying CRC, size and SHA-256 before
    /// touching the database. Images are published with fresh/reused keys;
    /// archive-video folders are swapped with rollback so a failed DB restore
    /// leaves the existing videos intact. With `restoreArchivedVideos == false`
    /// metadata + angle images restore and existing video folders are untouched.
    public func restoreAppleMediaBackup(
        from url: URL,
        imageStore: PrivateAngleImageStore,
        archivedVideos: ArchivedVideoDirectories? = nil,
        options: AppleMediaRestoreOptions = AppleMediaRestoreOptions(),
        limits: AppleExportLimits = .standard,
        availableCapacityBytes: Int64? = nil,
        progress: ((Double) -> Void)? = nil
    ) throws -> BackupImportReport {
        try limits.validate()
        let fm = FileManager.default
        let fileValues = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard fileValues.isRegularFile == true, fileValues.isSymbolicLink != true,
              let fileSizeValue = fileValues.fileSize else {
            throw AppleDataExportError.invalidSnapshot
        }
        let maxArchiveFileBytes = Int64(limits.maxMediaBytes) + limits.maxArchivedVideoBytes
            + Int64(limits.maxBytes) + 8 * 1024 * 1024
        guard Int64(fileSizeValue) <= maxArchiveFileBytes else { throw AppleDataExportError.tooLarge }

        let reader: StoredZipStreamReader
        do {
            reader = try StoredZipStreamReader.open(
                url: url,
                maxEntries: limits.angleFrames + limits.archivedVideos + 1,
                maxEntryBytes: max(Int64(PrivateAngleImageStore.maxImageBytes), limits.maxArchivedVideoBytes),
                maxTotalEntryBytes: Int64(limits.maxMediaBytes) + limits.maxArchivedVideoBytes + Int64(limits.maxBytes)
            )
        } catch StoredZipError.tooLarge {
            throw AppleDataExportError.tooLarge
        } catch {
            throw AppleDataExportError.invalidSnapshot
        }
        guard let manifestEntry = reader.entry(named: "manifest.json"),
              manifestEntry.byteCount >= 0, manifestEntry.byteCount <= Int64(limits.maxBytes) else {
            throw AppleDataExportError.invalidSnapshot
        }
        let manifestData: Data
        do {
            manifestData = try reader.readData(for: manifestEntry, maxBytes: limits.maxBytes)
        } catch StoredZipError.tooLarge {
            throw AppleDataExportError.tooLarge
        } catch {
            throw AppleDataExportError.invalidSnapshot
        }
        let document: AppleBackupDocumentDTO
        do {
            document = try JSONDecoder().decode(AppleBackupDocumentDTO.self, from: manifestData)
        } catch {
            throw AppleDataExportError.invalidSnapshot
        }
        guard document.contract == "openjump-apple-backup",
              document.formatVersion == 2, document.mediaIncluded == true else {
            throw AppleDataExportError.invalidSnapshot
        }

        // ---- Images: validate manifest + payload before any writes.
        var frameByKey: [String: AppleExportAngleFrame] = [:]
        var imageByteTotal: Int64 = 0
        for analysis in document.angleAnalyses ?? [] {
            for frame in analysis.frames {
                guard PrivateAngleImageStore.isValidKey(frame.imageKey),
                      frame.imageMimeType == "image/png",
                      frame.imageByteCount > 0,
                      frame.imageByteCount <= Int64(PrivateAngleImageStore.maxImageBytes),
                      frameByKey[frame.imageKey] == nil else {
                    throw AppleDataExportError.invalidSnapshot
                }
                guard imageByteTotal <= Int64(limits.maxMediaBytes) - frame.imageByteCount else {
                    throw AppleDataExportError.tooLarge
                }
                imageByteTotal += frame.imageByteCount
                frameByKey[frame.imageKey] = frame
            }
        }
        guard frameByKey.count <= limits.angleFrames else { throw AppleDataExportError.tooLarge }

        // ---- Archived-video manifest validation.
        let manifestVideos = document.archivedVideos ?? []
        let videosIncluded = document.videosIncluded == true
        let hasVideoSection = videosIncluded || !manifestVideos.isEmpty
        if !manifestVideos.isEmpty && document.videosIncluded == false {
            throw AppleDataExportError.invalidSnapshot
        }
        if videosIncluded && document.archivedVideos == nil {
            throw AppleDataExportError.invalidSnapshot
        }
        let restoreVideos = hasVideoSection && options.restoreArchivedVideos
        if restoreVideos && archivedVideos == nil {
            throw AppleDataExportError.mediaUnavailable
        }
        let measurementIDs = Set(document.measurements.compactMap { UUID(uuidString: $0.id) })
        let encoderIDs = Set((document.encoderSessions ?? []).compactMap { UUID(uuidString: $0.id) })
        var expectedVideos: [String: (video: AppleExportArchivedVideo, kind: ArchivedVideoKind, id: UUID)] = [:]
        var seenVideoEntities = Set<String>()
        var expectedVideoBytes: Int64 = 0
        if !manifestVideos.isEmpty {
            guard manifestVideos.count <= limits.archivedVideos else { throw AppleDataExportError.tooLarge }
            for video in manifestVideos {
                guard let id = UUID(uuidString: video.id),
                      let kind = ArchivedVideoKind(rawValue: video.kind),
                      ArchiveVideoManifestRules.isValidFileName(video.fileName),
                      video.byteCount > 0,
                      video.byteCount <= limits.maxArchivedVideoBytes,
                      video.sha256.count == 64,
                      video.sha256 == video.sha256.lowercased(),
                      video.sha256.allSatisfy({ $0.isHexDigit }) else {
                    throw AppleDataExportError.invalidSnapshot
                }
                switch kind {
                case .jump: guard measurementIDs.contains(id) else { throw AppleDataExportError.invalidSnapshot }
                case .encoder: guard encoderIDs.contains(id) else { throw AppleDataExportError.invalidSnapshot }
                }
                guard expectedVideoBytes <= limits.maxArchivedVideoBytes - video.byteCount else {
                    throw AppleDataExportError.tooLarge
                }
                guard seenVideoEntities.insert("\(kind.rawValue)|\(id.uuidString)").inserted else {
                    // One archived video per entity/kind; a crafted manifest
                    // must not install two files for the same lookup key.
                    throw AppleDataExportError.invalidSnapshot
                }
                expectedVideoBytes += video.byteCount
                let name = ArchivedVideoStore.archiveEntryName(
                    kind: kind, entityID: id, fileName: video.fileName
                )
                guard expectedVideos[name] == nil else { throw AppleDataExportError.invalidSnapshot }
                expectedVideos[name] = (video, kind, id)
            }
        }

        // Advisory free-space preflight before staging/writing anything: the
        // archive copy already exists on disk, so the additional transient
        // requirement is new staged videos (if restoring them) + angle PNGs
        // plus the shared safety margin. Unknown capacity proceeds.
        try StorageSpacePreflight.requireSpace(
            requiredBytes: StorageSpacePreflight.saturatingAdd(
                imageByteTotal, restoreVideos ? expectedVideoBytes : 0
            ),
            availableBytes: availableCapacityBytes
        )

        // ---- Read/validate images one-by-one (constant RAM) and classify ZIP entries.
        var imageEntryByKey: [String: StoredZipStreamEntry] = [:]
        var extractedVideoEntries = Set<String>()
        for entry in reader.entries where entry.name != "manifest.json" {
            if entry.name.hasPrefix("images/") {
                let key = String(entry.name.dropFirst("images/".count))
                guard frameByKey[key] != nil, imageEntryByKey[key] == nil else {
                    throw AppleDataExportError.invalidSnapshot
                }
                imageEntryByKey[key] = entry
            } else if ArchivedVideoStore.parseArchiveEntryName(entry.name) != nil {
                guard expectedVideos[entry.name] != nil else {
                    throw AppleDataExportError.invalidSnapshot
                }
                extractedVideoEntries.insert(entry.name)
            } else {
                throw AppleDataExportError.invalidSnapshot
            }
        }
        guard imageEntryByKey.count == frameByKey.count else {
            throw AppleDataExportError.invalidSnapshot
        }
        for key in frameByKey.keys.sorted() {
            guard let frame = frameByKey[key], let entry = imageEntryByKey[key] else {
                throw AppleDataExportError.invalidSnapshot
            }
            let image: Data
            do {
                image = try reader.readData(
                    for: entry, maxBytes: PrivateAngleImageStore.maxImageBytes
                )
            } catch StoredZipError.tooLarge {
                throw AppleDataExportError.tooLarge
            } catch {
                throw AppleDataExportError.invalidSnapshot
            }
            guard Int64(image.count) == frame.imageByteCount,
                  image.count <= PrivateAngleImageStore.maxImageBytes,
                  let info = try? PrivateAngleImageStore.inspectPNG(image),
                  info.width == frame.imageWidth,
                  info.height == frame.imageHeight,
                  info.sha256 == frame.imageSha256 else {
                throw AppleDataExportError.invalidSnapshot
            }
        }
        if restoreVideos {
            guard extractedVideoEntries.count == expectedVideos.count else {
                throw AppleDataExportError.invalidSnapshot
            }
        }

        // ---- Stage archived videos (stream + CRC + SHA-256) when restoring.
        var staging: (token: String, jump: URL, encoder: URL)?
        if restoreVideos, let archivedVideos {
            let token = UUID().uuidString
            let jumpStage = archivedVideos.jump.deletingLastPathComponent()
                .appendingPathComponent(".\(archivedVideos.jump.lastPathComponent).restore-\(token)", isDirectory: true)
            let encoderStage = archivedVideos.encoder.deletingLastPathComponent()
                .appendingPathComponent(".\(archivedVideos.encoder.lastPathComponent).restore-\(token)", isDirectory: true)
            do {
                try fm.createDirectory(at: jumpStage, withIntermediateDirectories: true)
                try fm.createDirectory(at: encoderStage, withIntermediateDirectories: true)
            } catch {
                try? fm.removeItem(at: jumpStage)
                try? fm.removeItem(at: encoderStage)
                if StorageFailureClassifier.isOutOfSpace(error) { throw error }
                throw AppleDataExportError.mediaUnavailable
            }
            staging = (token, jumpStage, encoderStage)
            do {
                let totalVideos = max(extractedVideoEntries.count, 1)
                var videoDone = 0
                for entry in reader.entries where expectedVideos[entry.name] != nil {
                    guard let expected = expectedVideos[entry.name] else { continue }
                    videoDone += 1
                    let base = expected.kind == .jump ? jumpStage : encoderStage
                    let destination = ArchivedVideoStore.entityDirectory(
                        expected.id, baseDirectory: base
                    ).appendingPathComponent(expected.video.fileName)
                    guard (try? fm.createDirectory(
                        at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
                    )) != nil else {
                        throw AppleDataExportError.mediaUnavailable
                    }
                    var hasher = StreamingSHA256()
                    do {
                        try reader.extract(entry: entry, to: destination) { hasher.update($0) }
                    } catch let error as StoredZipError {
                        throw error == .tooLarge ? AppleDataExportError.tooLarge : AppleDataExportError.invalidSnapshot
                    }
                    let fileValues = try? destination.resourceValues(forKeys: [.fileSizeKey])
                    guard let size = fileValues?.fileSize, Int64(size) == expected.video.byteCount,
                          hasher.finalizeHex() == expected.video.sha256 else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    progress?(0.15 + 0.35 * Double(videoDone) / Double(totalVideos))
                }
            } catch {
                cleanupStaging(staging, fileManager: fm)
                throw error
            }
        }

        // ---- Publish angle images with fresh/reused keys (existing pattern).
        var keyMap: [String: String] = [:]
        var newlyCreatedKeys: [String] = []
        var reused = 0
        let existingKeys: Set<String>
        do {
            existingKeys = try imageStore.storedPNGKeys()
        } catch {
            cleanupStaging(staging, fileManager: fm)
            throw AppleDataExportError.mediaUnavailable
        }
        var reuseKeys = Set<String>()
        for key in frameByKey.keys {
            guard let frame = frameByKey[key] else { continue }
            if (try? imageStore.verify(
                key: key, expectedSha256: frame.imageSha256, expectedByteCount: frame.imageByteCount
            )) == true {
                reuseKeys.insert(key)
            }
        }
        let projectedRemovalKeys = existingKeys.subtracting(reuseKeys)
        var usedKeys = existingKeys
        do {
            for key in frameByKey.keys.sorted() {
                guard let frame = frameByKey[key], let entry = imageEntryByKey[key] else {
                    throw AppleDataExportError.invalidSnapshot
                }
                if reuseKeys.contains(key) {
                    keyMap[key] = key
                    reused += 1
                    continue
                }
                let image: Data
                do {
                    image = try reader.readData(
                        for: entry, maxBytes: PrivateAngleImageStore.maxImageBytes
                    )
                } catch StoredZipError.tooLarge {
                    throw AppleDataExportError.tooLarge
                } catch {
                    throw AppleDataExportError.invalidSnapshot
                }
                var newKey: String
                repeat { newKey = UUID().uuidString.lowercased() + ".png" } while usedKeys.contains(newKey)
                usedKeys.insert(newKey)
                do {
                    let metadata = try imageStore.savePNG(
                        image, key: newKey, projectedRemovalKeys: projectedRemovalKeys
                    )
                    newlyCreatedKeys.append(newKey)
                    guard metadata.sha256 == frame.imageSha256,
                          metadata.byteCount == frame.imageByteCount,
                          metadata.width == frame.imageWidth,
                          metadata.height == frame.imageHeight else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    keyMap[key] = newKey
                } catch let error as PrivateAngleImageStoreError {
                    throw error == .totalQuotaExceeded
                        ? AppleDataExportError.tooLarge : AppleDataExportError.mediaUnavailable
                }
            }
        } catch {
            for key in newlyCreatedKeys { try? imageStore.delete(key: key) }
            cleanupStaging(staging, fileManager: fm)
            throw error
        }

        // ---- Swap archive-video folders before DB commit (rollback on error).
        // A per-base marker records `swapping` on disk before the first rename
        // and is upgraded to `committed` only after the DB transaction; launch
        // recovery never deletes an old folder unless that committed marker is
        // present.
        var swaps: [(base: URL, backup: URL?, installed: Bool)] = []
        let swapBases: [URL] = (restoreVideos ? [archivedVideos?.jump, archivedVideos?.encoder].compactMap { $0 } : [])
        let restoreToken = staging?.token
        var clearedBases = Set<URL>()
        func undoSwaps() {
            for swap in swaps.reversed() {
                var ok = true
                if swap.installed {
                    do {
                        try fm.removeItem(at: swap.base)
                    } catch {
                        ok = false
                    }
                }
                if ok, let backup = swap.backup, fm.fileExists(atPath: backup.path) {
                    do {
                        try fm.moveItem(at: backup, to: swap.base)
                    } catch {
                        ok = false
                    }
                }
                if ok, let restoreToken {
                    ArchivedVideoStore.removeRestoreMarker(baseDirectory: swap.base, token: restoreToken)
                    clearedBases.insert(swap.base)
                }
            }
            swaps.removeAll()
        }
        func clearRemainingMarkersIfNeverSwapped() {
            guard let restoreToken else { return }
            for base in swapBases where !clearedBases.contains(base) && !swaps.contains(where: { $0.base == base }) {
                ArchivedVideoStore.removeRestoreMarker(baseDirectory: base, token: restoreToken)
            }
        }
        do {
            if restoreVideos, let archivedVideos, let staging {
                let pairs: [(base: URL, stage: URL)] = [
                    (archivedVideos.jump, staging.jump),
                    (archivedVideos.encoder, staging.encoder),
                ]
                for pair in pairs {
                    let phase: ArchivedVideoStore.RestorePhase = fm.fileExists(atPath: pair.base.path)
                        ? .swapping : .swappingNew
                    do {
                        try ArchivedVideoStore.writeRestoreMarker(
                            baseDirectory: pair.base, token: staging.token, phase: phase
                        )
                    } catch {
                        if StorageFailureClassifier.isOutOfSpace(error) { throw error }
                        throw AppleDataExportError.mediaUnavailable
                    }
                }
                for pair in pairs {
                    let parent = pair.base.deletingLastPathComponent()
                    do {
                        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                    } catch {
                        if StorageFailureClassifier.isOutOfSpace(error) { throw error }
                        throw AppleDataExportError.mediaUnavailable
                    }
                    var backup: URL?
                    if fm.fileExists(atPath: pair.base.path) {
                        let backupURL = parent.appendingPathComponent(
                            ".\(pair.base.lastPathComponent).old-\(staging.token)", isDirectory: true
                        )
                        try fm.moveItem(at: pair.base, to: backupURL)
                        backup = backupURL
                    }
                    swaps.append((pair.base, backup, false))
                    do {
                        try fm.moveItem(at: pair.stage, to: pair.base)
                        swaps[swaps.count - 1].installed = true
                    } catch {
                        try? fm.moveItem(at: pair.base, to: pair.stage)
                        if StorageFailureClassifier.isOutOfSpace(error) { throw error }
                        throw AppleDataExportError.mediaUnavailable
                    }
                }
            }
        } catch {
            undoSwaps()
            clearRemainingMarkersIfNeverSwapped()
            for key in newlyCreatedKeys { try? imageStore.delete(key: key) }
            cleanupStaging(staging, fileManager: fm)
            throw error
        }

        // ---- Atomic DB replace; restore videos back on failure.
        let archivedRestored = restoreVideos ? manifestVideos.count : 0
        let archivedSkipped = !options.restoreArchivedVideos ? manifestVideos.count : 0
        let report: BackupImportReport
        do {
            report = try restoreAppleBackupImpl(
                from: manifestData,
                limits: limits,
                angleImageKeyMap: keyMap,
                allowMediaIncluded: true,
                allowArchivedVideos: true,
                angleImagesRestored: newlyCreatedKeys.count,
                angleImagesReused: reused,
                archivedVideosRestored: archivedRestored,
                archivedVideosSkipped: archivedSkipped
            )
        } catch {
            undoSwaps()
            clearRemainingMarkersIfNeverSwapped()
            for key in newlyCreatedKeys { try? imageStore.delete(key: key) }
            cleanupStaging(staging, fileManager: fm)
            throw error
        }
        // Commit succeeded: per base, record `committed` before deleting the
        // old folder. The marker is only removed once the old folder is gone
        // (so launch cleanup can retry a failed delete); if the committed
        // marker cannot be written after the DB committed, the swapping marker
        // is dropped instead so launch recovery never rolls the new base back
        // — the old folder (if any) stays unmarked and is preserved.
        for swap in swaps {
            guard let restoreToken else { continue }
            let marked = (try? ArchivedVideoStore.writeRestoreMarker(
                baseDirectory: swap.base, token: restoreToken, phase: .committed
            )) != nil
            if marked {
                var oldGone = true
                if let backup = swap.backup, fm.fileExists(atPath: backup.path) {
                    do { try fm.removeItem(at: backup) } catch { oldGone = false }
                }
                if oldGone {
                    ArchivedVideoStore.removeRestoreMarker(baseDirectory: swap.base, token: restoreToken)
                }
            } else {
                ArchivedVideoStore.removeRestoreMarker(baseDirectory: swap.base, token: restoreToken)
            }
        }
        _ = try? imageStore.reclaimOrphans(referencedKeys: Set(keyMap.values))
        progress?(1)
        return report
    }

    private func cleanupStaging(_ staging: (token: String, jump: URL, encoder: URL)?, fileManager: FileManager) {
        guard let staging else { return }
        try? fileManager.removeItem(at: staging.jump)
        try? fileManager.removeItem(at: staging.encoder)
    }

    /// Detects a backup kind from a file URL without loading media archives
    /// into memory (used by the Files import for large media backups).
    public static func detectBackup(at url: URL) -> BackupSourceKind? {
        let limits = AppleExportLimits.standard
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        let probe = (try? handle.read(upToCount: 4)) ?? Data()
        try? handle.close()
        if probe == Data([0x50, 0x4B, 0x03, 0x04]) {
            guard let reader = try? StoredZipStreamReader.open(
                url: url,
                maxEntries: limits.angleFrames + limits.archivedVideos + 1,
                maxEntryBytes: max(Int64(PrivateAngleImageStore.maxImageBytes), limits.maxArchivedVideoBytes),
                maxTotalEntryBytes: Int64(limits.maxMediaBytes) + limits.maxArchivedVideoBytes + Int64(limits.maxBytes)
            ), let manifestEntry = reader.entry(named: "manifest.json"),
               manifestEntry.byteCount <= Int64(limits.maxBytes),
               let manifest = try? reader.readData(for: manifestEntry, maxBytes: limits.maxBytes),
               let object = try? JSONSerialization.jsonObject(with: manifest),
               let dictionary = object as? [String: Any],
               dictionary["contract"] as? String == "openjump-apple-backup",
               dictionary["formatVersion"] as? Int == 2,
               dictionary["mediaIncluded"] as? Bool == true else {
                return nil
            }
            return .appleMediaV1
        }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= limits.maxBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        return BackupDetector.detect(data: data)
    }
    /// Whether a media backup manifest carries an archived-video section
    /// (`videosIncluded == true` or a non-empty `archivedVideos` list). Used by
    /// the import UI to offer the partial-restore/video decision whenever the
    /// backup can replace video folders — including a video-enabled backup
    /// with an empty list. Reads only the central directory + manifest.
    public static func mediaBackupHasVideoSection(at url: URL) -> Bool {
        inspectMediaBackup(at: url)?.hasVideoSection ?? false
    }

    /// Best-effort pre-restore summary for Apple v1/v2 JSON, Apple Media ZIP
    /// (streaming only `manifest.json`), and Android v1 JSON backups.
    /// Authoritative validation still happens during restore.
    public static func inspectBackup(at url: URL) -> BackupPreviewSummary? {
        let limits = AppleExportLimits.standard
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let fileSize = values.fileSize, fileSize >= 0 else {
            return nil
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        let probe = (try? handle.read(upToCount: 4)) ?? Data()
        try? handle.close()

        func arrayCount(_ dict: [String: Any], _ key: String) -> Int {
            (dict[key] as? [Any])?.count ?? 0
        }

        if probe == Data([0x50, 0x4B, 0x03, 0x04]) {
            guard let reader = try? StoredZipStreamReader.open(
                url: url,
                maxEntries: limits.angleFrames + limits.archivedVideos + 1,
                maxEntryBytes: max(Int64(PrivateAngleImageStore.maxImageBytes), limits.maxArchivedVideoBytes),
                maxTotalEntryBytes: Int64(limits.maxMediaBytes) + limits.maxArchivedVideoBytes + Int64(limits.maxBytes)
            ), let manifestEntry = reader.entry(named: "manifest.json"),
               manifestEntry.byteCount <= Int64(limits.maxBytes),
               let manifest = try? reader.readData(for: manifestEntry, maxBytes: limits.maxBytes),
               let object = try? JSONSerialization.jsonObject(with: manifest),
               let dictionary = object as? [String: Any],
               dictionary["contract"] as? String == "openjump-apple-backup",
               dictionary["formatVersion"] as? Int == 2,
               dictionary["mediaIncluded"] as? Bool == true else {
                return nil
            }
            let rawVideos = dictionary["archivedVideos"] as? [Any] ?? []
            let videosIncluded = dictionary["videosIncluded"] as? Bool == true
            return BackupPreviewSummary(
                sourceKind: .appleMediaV1,
                athleteCount: arrayCount(dictionary, "athletes"),
                measurementCount: arrayCount(dictionary, "measurements"),
                encoderSessionCount: arrayCount(dictionary, "encoderSessions"),
                mobilityCount: arrayCount(dictionary, "mobilityEvaluations"),
                angleAnalysisCount: arrayCount(dictionary, "angleAnalyses"),
                fvpAssessmentCount: arrayCount(dictionary, "fvpAssessments"),
                hasVideoSection: videosIncluded || !rawVideos.isEmpty,
                archivedVideoCount: rawVideos.count
            )
        }

        guard fileSize <= limits.maxBytes,
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any],
              let contract = dictionary["contract"] as? String,
              let formatVersion = dictionary["formatVersion"] as? Int else {
            return nil
        }
        if dictionary["mediaIncluded"] as? Bool == true {
            return nil
        }
        switch contract {
        case "openjump-apple-backup":
            let kind: BackupSourceKind
            switch formatVersion {
            case 1: kind = .appleV1
            case 2: kind = .appleV2
            default: return nil
            }
            return BackupPreviewSummary(
                sourceKind: kind,
                athleteCount: arrayCount(dictionary, "athletes"),
                measurementCount: arrayCount(dictionary, "measurements"),
                encoderSessionCount: arrayCount(dictionary, "encoderSessions"),
                mobilityCount: arrayCount(dictionary, "mobilityEvaluations"),
                angleAnalysisCount: arrayCount(dictionary, "angleAnalyses"),
                fvpAssessmentCount: arrayCount(dictionary, "fvpAssessments")
            )
        case AndroidBackupImporter.contract:
            guard formatVersion == AndroidBackupImporter.supportedFormatVersion,
                  let tables = dictionary["tables"] as? [String: Any] else {
                return nil
            }
            return BackupPreviewSummary(
                sourceKind: .androidV1,
                athleteCount: arrayCount(tables, "athletes"),
                measurementCount: arrayCount(tables, "assessments"),
                encoderSessionCount: arrayCount(tables, "encoderSessions"),
                mobilityCount: arrayCount(tables, "mobilityEvaluations"),
                angleAnalysisCount: arrayCount(tables, "angleAnalyses"),
                fvpAssessmentCount: arrayCount(tables, "fvpAssessments")
            )
        default:
            return nil
        }
    }

    /// Parses the manifest of a media backup for UI gating (video-section
    /// presence, incl. malformed/missing byte fields) plus a best-effort
    /// payload/archive size summary (invalid byte fields are skipped rather
    /// than hiding the section; callers needing authoritative sizes use
    /// restore's validation). Authoritative validation still happens on restore.
    public static func inspectMediaBackup(at url: URL) -> AppleMediaBackupInspection? {
        let limits = AppleExportLimits.standard
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let fileSize = values.fileSize, fileSize >= 0 else {
            return nil
        }
        guard let reader = try? StoredZipStreamReader.open(
            url: url,
            maxEntries: limits.angleFrames + limits.archivedVideos + 1,
            maxEntryBytes: max(Int64(PrivateAngleImageStore.maxImageBytes), limits.maxArchivedVideoBytes),
            maxTotalEntryBytes: Int64(limits.maxMediaBytes) + limits.maxArchivedVideoBytes + Int64(limits.maxBytes)
        ), let manifestEntry = reader.entry(named: "manifest.json"),
           manifestEntry.byteCount <= Int64(limits.maxBytes),
           let manifest = try? reader.readData(for: manifestEntry, maxBytes: limits.maxBytes),
           let object = try? JSONSerialization.jsonObject(with: manifest),
           let dictionary = object as? [String: Any] else {
            return nil
        }
        let videosIncluded = dictionary["videosIncluded"] as? Bool == true
        // Section presence is structural (matching restore's `videosIncluded ==
        // true || non-empty archivedVideos`), independent of malformed byte
        // fields, so a corrupt manifest cannot silently hide the opt-out.
        let rawVideos = dictionary["archivedVideos"] as? [Any] ?? []
        let videoDicts = rawVideos.compactMap { $0 as? [String: Any] }
        var videoBytes: Int64 = 0
        for video in videoDicts {
            if let raw = video["byteCount"] as? NSNumber, raw.int64Value >= 0 {
                videoBytes = StorageSpacePreflight.saturatingAdd(videoBytes, raw.int64Value)
            }
        }
        var angleBytes: Int64 = 0
        let analyses = (dictionary["angleAnalyses"] as? [[String: Any]]) ?? []
        for analysis in analyses {
            for frame in (analysis["frames"] as? [[String: Any]]) ?? [] {
                if let raw = frame["imageByteCount"] as? NSNumber, raw.int64Value >= 0 {
                    angleBytes = StorageSpacePreflight.saturatingAdd(angleBytes, raw.int64Value)
                }
            }
        }
        return AppleMediaBackupInspection(
            hasVideoSection: videosIncluded || !rawVideos.isEmpty,
            archivedVideoCount: rawVideos.count,
            archivedVideoBytes: videoBytes,
            angleImageBytes: angleBytes,
            archiveFileBytes: Int64(fileSize)
        )
    }
}

private enum ArchiveVideoManifestRules {
    static func isValidFileName(_ name: String) -> Bool {
        ArchivedVideoStore.isValidFileName(name)
    }
}
