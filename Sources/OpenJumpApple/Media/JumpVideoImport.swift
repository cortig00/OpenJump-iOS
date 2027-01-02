#if os(iOS)
import CoreTransferable
import CryptoKit
import Foundation
import AVFoundation
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import OpenJumpCore

/// Local timing only. Never log Photos identifiers, file paths or media.
struct VideoImportTimer {
    #if DEBUG
    private let start = ContinuousClock.now
    #endif

    func record(_ phase: String) {
        #if DEBUG
        let elapsed = start.duration(to: .now).components
        let ms = elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000
        NSLog("VideoImport %@ %lld ms", phase, ms)
        #endif
    }
}

final class ImportedJumpVideo: @unchecked Sendable {
    let id: UUID
    let url: URL
    let source: JumpVideoSource
    let captureDate: Date?

    private let ownedDirectory: URL
    private let lock = NSLock()
    private var disposed = false

    fileprivate init(id: UUID, url: URL, source: JumpVideoSource, ownedDirectory: URL, captureDate: Date? = nil) {
        self.id = id
        self.url = url
        self.source = source
        self.ownedDirectory = ownedDirectory
        self.captureDate = captureDate
    }

    static func extractCaptureDate(from url: URL) async -> Date? {
        let asset = AVURLAsset(url: url)
        guard let item = try? await asset.load(.creationDate),
              let date = try? await item.load(.dateValue) else {
            return nil
        }
        let ts = date.timeIntervalSince1970
        // Ignore obviously invalid or future camera clocks (pre-2000 or >1h ahead).
        guard ts.isFinite, ts >= 946_684_800, date <= Date().addingTimeInterval(3600) else {
            return nil
        }
        return date
    }

    fileprivate static func makeCached(id: UUID, url: URL, ownedDirectory: URL) -> ImportedJumpVideo {
        ImportedJumpVideo(id: id, url: url, source: .photos, ownedDirectory: ownedDirectory)
    }

    func dispose() {
        lock.lock()
        guard !disposed else {
            lock.unlock()
            return
        }
        disposed = true
        try? FileManager.default.removeItem(at: ownedDirectory)
        lock.unlock()
    }

    deinit { dispose() }
}

enum JumpVideoImportError: Error, Equatable {
    case unsupportedURL
    case invalidFile
    case fileTooLarge
    case unableToStage
    case unableToCopy
    case photosItemUnavailable
}

private final class CoordinatedCopyControl: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var coordinator: NSFileCoordinator?
    private var nativeCancel: (() -> Void)?
    private var pendingResult: Result<ImportedJumpVideo, Error>?
    private var ownsAdmission = false

    func reserveAdmission() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        Self.admissionLock.lock()
        defer { Self.admissionLock.unlock() }
        guard !Self.hasActiveCopy else { return false }
        Self.hasActiveCopy = true
        ownsAdmission = true
        return true
    }

    private static let admissionLock = NSLock()
    private static var hasActiveCopy = false

    func releaseAdmission() {
        lock.lock()
        let release = ownsAdmission
        ownsAdmission = false
        lock.unlock()
        guard release else { return }
        Self.admissionLock.lock()
        Self.hasActiveCopy = false
        Self.admissionLock.unlock()
    }

    func installCoordinator(_ coordinator: NSFileCoordinator) {
        lock.lock()
        self.coordinator = coordinator
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel { coordinator.cancel() }
    }

    func installNativeCancel(_ cancel: @escaping () -> Void) {
        lock.lock()
        nativeCancel = cancel
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel { cancel() }
    }

    func cancel() {
        lock.lock()
        let shouldCancel = !cancelled
        cancelled = true
        let coordinator = self.coordinator
        let nativeCancel = self.nativeCancel
        let pendingResult = self.pendingResult
        self.pendingResult = nil
        lock.unlock()
        guard shouldCancel else { return }
        coordinator?.cancel()
        nativeCancel?()
        if case .success(let imported) = pendingResult { imported.dispose() }
    }

    func checkCancellation() throws {
        lock.lock()
        let cancelled = self.cancelled
        lock.unlock()
        if cancelled { throw CancellationError() }
    }

    func publish(_ result: Result<ImportedJumpVideo, Error>, completion: () -> Void) {
        lock.lock()
        guard !cancelled else {
            lock.unlock()
            if case .success(let imported) = result { imported.dispose() }
            return
        }
        pendingResult = result
        completion()
        lock.unlock()
    }

    func takePublishedResult() throws -> ImportedJumpVideo {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled, let result = pendingResult else { throw CancellationError() }
        pendingResult = nil
        return try result.get()
    }
}

enum JumpVideoImporter {
    static let maximumFileSize: UInt64 = 2 * 1024 * 1024 * 1024
    private static let stagingFolderName = "OpenJumpImportedVideos"
    private static let copyChunkSize = 1024 * 1024
    static var coordinationDriverForTesting: ((URL, @escaping (URL) -> Void,
                                                @escaping (@escaping () -> Void) -> Void) -> Void)?
    static var workerExitForTesting: (() -> Void)?

    static func errorKey(for error: Error, fallback: String) -> String {
        if (error as? JumpVideoServiceError) == .unsupportedRetiming {
            return "jumps.timing.slowMotion"
        }
        if (error as? JumpVideoImportError) == .fileTooLarge {
            return "video.import.error.tooLarge"
        }
        return fallback
    }

    static func importFile(_ url: URL) async throws -> ImportedJumpVideo {
        try await importFile(url, source: .files)
    }

    /// Camera recordings copied through the shared recorder sheet already
    /// keep the capture borrower pinned by the caller, so the same copy
    /// pipeline can truthfully label the imported video as `.camera`.
    /// (The Jump workflow uses `importCapturedFile` for the exclusive
    /// borrower handoff.)
    static func importCameraRecordingFile(_ url: URL) async throws -> ImportedJumpVideo {
        try await importFile(url, source: .camera)
    }

    static func importPhotos(
        _ item: PhotosPickerItem,
        progress onProgress: @Sendable @escaping (Double) -> Void = { _ in }
    ) async throws -> ImportedJumpVideo {
        try Task.checkCancellation()
        let timer = VideoImportTimer()
        let asset = item.itemIdentifier.flatMap(authorizedVideo)
        // A rendered edit must not reuse a cache entry from an earlier revision.
        let cacheKey = item.itemIdentifier.map { id in
            guard let date = asset?.modificationDate else { return id }
            return "\(id):\(date.timeIntervalSinceReferenceDate)"
        }
        if let identifier = cacheKey,
           let cached = await PhotosImportCache.shared.checkout(identifier: identifier) {
            try Task.checkCancellation()
            timer.record("photos.cache")
            onProgress(1.0)
            return cached
        }
        if let asset, let direct = try await importLocalVideo(asset, progress: onProgress) {
            do {
                try Task.checkCancellation()
                timer.record("photos.direct")
                if let identifier = cacheKey {
                    let sourceURL = direct.url
                    Task.detached(priority: .utility) {
                        await PhotosImportCache.shared.store(sourceURL: sourceURL, identifier: identifier)
                    }
                }
                onProgress(1.0)
                return direct
            } catch {
                direct.dispose()
                throw error
            }
        }
        try Task.checkCancellation()

        // Prefer the asset's first concrete native container before falling
        // back to `.movie` so Photos avoids unnecessary transcoding.
        timer.record("photos.request")
        let transferKind = VideoImportPolicy.preferredTransferKind(
            forContentTypeIdentifiers: item.supportedContentTypes.map(\.identifier)
        )
        let loadedVideo: ImportedJumpVideo?
        switch transferKind {
        case .mpeg4:
            if let mp4 = try await loadTransferableWithProgress(
                item, type: PhotosMpeg4Transfer.self, onProgress: onProgress
            ) {
                loadedVideo = mp4.video
            } else {
                loadedVideo = try await loadTransferableWithProgress(
                    item, type: PhotosMovieTransfer.self, onProgress: onProgress
                )?.video
            }
        case .quickTime:
            if let qt = try await loadTransferableWithProgress(
                item, type: PhotosQuickTimeTransfer.self, onProgress: onProgress
            ) {
                loadedVideo = qt.video
            } else {
                loadedVideo = try await loadTransferableWithProgress(
                    item, type: PhotosMovieTransfer.self, onProgress: onProgress
                )?.video
            }
        case .movie:
            loadedVideo = try await loadTransferableWithProgress(
                item, type: PhotosMovieTransfer.self, onProgress: onProgress
            )?.video
        }
        guard let video = loadedVideo else {
            throw JumpVideoImportError.photosItemUnavailable
        }
        do {
            try Task.checkCancellation()
            timer.record("photos.ready")
            if let identifier = cacheKey {
                let sourceURL = video.url
                Task.detached(priority: .utility) {
                    await PhotosImportCache.shared.store(sourceURL: sourceURL, identifier: identifier)
                }
            }
            onProgress(1.0)
            return video
        } catch {
            video.dispose()
            throw error
        }
    }

    // Permission is optional and requested only by an explicit action in Settings.
    private static func authorizedVideo(_ identifier: String) -> PHAsset? {
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard access == .authorized || access == .limited,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject,
              asset.mediaType == .video else { return nil }
        return asset
    }

    private static func importLocalVideo(
        _ asset: PHAsset,
        progress onProgress: @Sendable @escaping (Double) -> Void
    ) async throws -> ImportedJumpVideo? {
        let timer = VideoImportTimer()
        // Photos can retime high-frame-rate clips even without manual edits.
        // Prefer the original timeline before consulting any rendered copy.
        if let video = try await cloneOriginal(asset) {
            timer.record("photos.clone")
            return video
        }
        let resources = PHAssetResource.assetResources(for: asset)
        guard let original = resources.first(where: { $0.type == .video })
                ?? resources.first(where: { $0.type == .fullSizeVideo }) else {
            timer.record("photos.unavailable")
            return nil
        }
        timer.record("photos.resource.local")
        if let written = try await writeLocalResource(original) {
            return written
        }
        timer.record("photos.resource.cloud")
        return try await streamCloudResource(original, progress: onProgress)
    }

    private static func cloneOriginal(_ asset: PHAsset) async throws -> ImportedJumpVideo? {
        let manager = PHImageManager.default()
        let options = PHVideoRequestOptions()
        options.version = .original
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = false
        let control = CoordinatedCopyControl()
        do {
            // CallbackDeadline serializes registration with cancellation.
            let local: AVURLAsset? = try await CallbackDeadline.run(
                timeout: .seconds(3), cancel: { control.cancel() }
            ) { complete in
                let request = manager.requestAVAsset(forVideo: asset, options: options) { video, mix, _ in
                    complete(.success(mix == nil ? video as? AVURLAsset : nil))
                }
                control.installNativeCancel { manager.cancelImageRequest(request) }
            }
            guard let local, local.url.isFileURL else { return nil }
            defer { withExtendedLifetime(local) {} }
            // PhotoKit owns the original. Clone it into our disposable directory.
            let imported = try await importFile(local.url, source: .photos)
            try Task.checkCancellation()
            return imported
        } catch is CancellationError {
            throw CancellationError()
        } catch JumpVideoImportError.fileTooLarge {
            throw JumpVideoImportError.fileTooLarge
        } catch {
            // Sandbox permission denials, cloud-only videos, and timeouts fall
            // through to PHAssetResourceManager.
            try Task.checkCancellation()
            return nil
        }
    }

    private static func makeOwnedVideoStaging(
        extension rawExtension: String
    ) throws -> (id: UUID, ownedDirectory: URL, destination: URL) {
        let id = UUID()
        let cacheURL: URL
        do {
            cacheURL = try FileManager.default.url(
                for: .cachesDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true
            )
        } catch {
            throw JumpVideoImportError.unableToStage
        }
        let stagingRoot = cacheURL.appendingPathComponent(stagingFolderName, isDirectory: true)
        let ownedDirectory = stagingRoot.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: ownedDirectory, withIntermediateDirectories: true)
            try setExcludedFromBackup(at: stagingRoot)
            try setExcludedFromBackup(at: ownedDirectory)
        } catch {
            try? FileManager.default.removeItem(at: ownedDirectory)
            throw JumpVideoImportError.unableToStage
        }
        let destination = ownedDirectory.appendingPathComponent("video.\(safeExtension(forExtension: rawExtension))")
        return (id: id, ownedDirectory: ownedDirectory, destination: destination)
    }

    /// Writes a local asset resource straight to an owned destination file.
    /// `PHAssetResourceManager.writeData` returns `Void` (uncancellable) and
    /// fails if the file already exists, so `ownedDirectory` is cleaned up only
    /// after `completionHandler` fires.
    private static func writeLocalResource(_ resource: PHAssetResource) async throws -> ImportedJumpVideo? {
        try Task.checkCancellation()
        let ext = UTType(resource.uniformTypeIdentifier)?.preferredFilenameExtension ?? "mov"
        let staged = try makeOwnedVideoStaging(extension: ext)
        let state = WriteResourceState(ownedDirectory: staged.ownedDirectory)
        let manager = PHAssetResourceManager.default()
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        do {
            try await CallbackDeadline.run(
                timeout: .seconds(30),
                cancel: { state.markAbandoned() }
            ) { (complete: @escaping (Result<Void, Error>) -> Void) in
                manager.writeData(for: resource, toFile: staged.destination, options: options) { error in
                    let keep = state.markCompleted(succeeded: error == nil)
                    if let error {
                        complete(.failure(error))
                    } else if keep {
                        complete(.success(()))
                    } else {
                        complete(.failure(CancellationError()))
                    }
                }
            }
            var ownsDirectory = true
            defer {
                if ownsDirectory { try? FileManager.default.removeItem(at: staged.ownedDirectory) }
            }
            let attributes = try FileManager.default.attributesOfItem(atPath: staged.destination.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = (attributes[.size] as? NSNumber)?.uint64Value,
                  size > 0 else {
                return nil
            }
            guard size <= maximumFileSize else {
                throw JumpVideoImportError.fileTooLarge
            }
            try setExcludedFromBackup(at: staged.destination)
            try Task.checkCancellation()
            let imported = ImportedJumpVideo(
                id: staged.id, url: staged.destination, source: .photos, ownedDirectory: staged.ownedDirectory
            )
            ownsDirectory = false
            return imported
        } catch is CancellationError {
            throw CancellationError()
        } catch JumpVideoImportError.fileTooLarge {
            throw JumpVideoImportError.fileTooLarge
        } catch {
            try Task.checkCancellation()
            return nil
        }
    }

    /// Streams an iCloud-backed resource straight into an owned staging file
    /// with throttled progress updates and a hard size bound.
    private static func streamCloudResource(
        _ resource: PHAssetResource,
        progress onProgress: @Sendable @escaping (Double) -> Void
    ) async throws -> ImportedJumpVideo? {
        try Task.checkCancellation()
        let ext = UTType(resource.uniformTypeIdentifier)?.preferredFilenameExtension ?? "mov"
        let staged = try makeOwnedVideoStaging(extension: ext)
        guard FileManager.default.createFile(atPath: staged.destination.path, contents: nil) else {
            try? FileManager.default.removeItem(at: staged.ownedDirectory)
            return nil
        }
        let handle: FileHandle
        do {
            handle = try FileHandle(forWritingTo: staged.destination)
        } catch {
            try? FileManager.default.removeItem(at: staged.ownedDirectory)
            return nil
        }
        let manager = PHAssetResourceManager.default()
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let state = StreamResourceState(ownedDirectory: staged.ownedDirectory, handle: handle)
        options.progressHandler = { progress in
            if let value = state.recordProgress(progress) {
                onProgress(value)
            }
        }
        do {
            try await CallbackDeadline.run(
                timeout: .seconds(180),
                cancel: { state.cancel() }
            ) { (complete: @escaping (Result<Void, Error>) -> Void) in
                let request = manager.requestData(for: resource, options: options) { chunk in
                    do {
                        try state.append(chunk, maxBytes: maximumFileSize)
                    } catch {
                        complete(.failure(error))
                        state.cancel()
                    }
                } completionHandler: { error in
                    let finalError = state.finish(error: error)
                    if let finalError {
                        complete(.failure(finalError))
                    } else {
                        complete(.success(()))
                    }
                }
                state.installNativeCancel { manager.cancelDataRequest(request) }
            }
            var ownsDirectory = true
            defer {
                if ownsDirectory { try? FileManager.default.removeItem(at: staged.ownedDirectory) }
            }
            let attributes = try FileManager.default.attributesOfItem(atPath: staged.destination.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = (attributes[.size] as? NSNumber)?.uint64Value,
                  size > 0 else {
                return nil
            }
            guard size <= maximumFileSize else {
                throw JumpVideoImportError.fileTooLarge
            }
            try setExcludedFromBackup(at: staged.destination)
            try Task.checkCancellation()
            let imported = ImportedJumpVideo(
                id: staged.id, url: staged.destination, source: .photos, ownedDirectory: staged.ownedDirectory
            )
            ownsDirectory = false
            return imported
        } catch is CancellationError {
            throw CancellationError()
        } catch JumpVideoImportError.fileTooLarge {
            throw JumpVideoImportError.fileTooLarge
        } catch {
            try Task.checkCancellation()
            return nil
        }
    }

    private static func loadTransferableWithProgress<T: Transferable>(
        _ item: PhotosPickerItem,
        type: T.Type,
        onProgress: @Sendable @escaping (Double) -> Void
    ) async throws -> T? {
        let state = PhotosTransferState()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let progress = item.loadTransferable(type: type) { result in
                    guard state.claimResume() else { return }
                    switch result {
                    case .success(let value):
                        continuation.resume(returning: value)
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    }
                }
                state.install(progress, onProgress: onProgress)
            }
        } onCancel: {
            state.cancel()
        }
    }

    fileprivate static func importTransferredPhotoFile(_ received: ReceivedTransferredFile) async throws -> ImportedJumpVideo {
        let timer = VideoImportTimer()
        defer { timer.record("photos.stage") }
        return try await importFile(received.file, source: .photos, allowMove: !received.isOriginalFile)
    }

    /// Transactional captured-file Use (C2a): exclusive fresh borrower handoff.
    /// Truthful `.camera` source via the SAME coordinated copy machinery
    /// (Caches OpenJumpImportedVideos/<uuid>/video.<safe-ext>, backup-excluded,
    /// 1MiB chunks, 512MiB limit, 60s deadline, single-flight admission, test
    /// hooks). The incoming borrower ownership transfers to the detached copy
    /// worker: the worker retains it strongly until real worker-exit/ownership
    /// transfer. Cancellation/deadline awaiter resume does NOT release the pin
    /// and never deletes the capture raw under a blocked worker. The caller
    /// must NOT explicitly release the same handle after handoff (preview
    /// owns a DIFFERENT fresh borrower). An externally released handle fails
    /// closed without adopting an unowned URL. No second copy pipeline.
    static func importCapturedFile(_ borrower: JumpVideoCaptureBorrower) async throws -> ImportedJumpVideo {
        guard let sourceURL = borrower.fileURL else { throw JumpVideoImportError.invalidFile }
        guard sourceURL.isFileURL else { throw JumpVideoImportError.unsupportedURL }
        try Task.checkCancellation()
        return try await importFile(sourceURL, source: .camera, retainedBorrower: borrower)
    }

    private static func importFile(_ url: URL, source: JumpVideoSource, allowMove: Bool = false, retainedBorrower: JumpVideoCaptureBorrower? = nil) async throws -> ImportedJumpVideo {
        guard url.isFileURL else { throw JumpVideoImportError.unsupportedURL }
        try Task.checkCancellation()
        // No outer defer releasing retainedBorrower: the SAME instance is
        // shared with the detached worker below. An explicit outer release
        // would clear the pin while the worker still reads. The worker holds
        // it until real exit; no-worker paths (pre-cancel/invalid/admission
        // refused/deadline-before-launch) simply drop this param without leak.
        if let retained = retainedBorrower, retained.fileURL == nil {
            throw JumpVideoImportError.invalidFile
        }

        let control = CoordinatedCopyControl()
        do {
            try await CallbackDeadline.run(timeout: .seconds(60), cancel: { control.cancel() }) { (complete: @escaping (Result<Void, Error>) -> Void) in
                guard control.reserveAdmission() else {
                    complete(.failure(JumpVideoImportError.unableToCopy))
                    return
                }
                Task.detached(priority: .userInitiated) { [retainedBorrower] in
                    defer {
                        control.releaseAdmission()
                        Self.workerExitForTesting?()
                        // retainedBorrower (when non-nil) stays alive until HERE:
                        // real native exit/ownership-transfer, not merely until
                        // cancel-continuation/deadline resume.
                        _ = retainedBorrower
                    }
                    do {
                        // Fail closed if the transferred handle was externally released
                        // before the worker read it; never adopt an unowned URL.
                        if let retained = retainedBorrower {
                            guard let liveURL = retained.fileURL, liveURL == url else {
                                throw JumpVideoImportError.invalidFile
                            }
                        }
                        let imported = try Self.copyToOwnedContainer(from: url, source: source, allowMove: allowMove, control: control)
                        try control.checkCancellation()
                        control.publish(.success(imported)) { complete(.success(())) }
                    } catch {
                        control.publish(.failure(error)) { complete(.success(())) }
                    }
                }
            }
            return try control.takePublishedResult()
        } catch CallbackDeadline.DeadlineError.timedOut {
            throw JumpVideoImportError.unableToCopy
        }
    }

    private static func copyToOwnedContainer(from sourceURL: URL, source: JumpVideoSource, allowMove: Bool,
                                             control: CoordinatedCopyControl) throws -> ImportedJumpVideo {
        try control.checkCancellation()
        let id = UUID()
        let cacheURL: URL
        do {
            cacheURL = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
        } catch {
            throw JumpVideoImportError.unableToStage
        }
        let stagingRoot = cacheURL.appendingPathComponent(stagingFolderName, isDirectory: true)
        let ownedDirectory = stagingRoot.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
        var directoryCreated = false
        defer {
            if directoryCreated { try? FileManager.default.removeItem(at: ownedDirectory) }
        }
        do {
            try FileManager.default.createDirectory(at: ownedDirectory, withIntermediateDirectories: true)
            directoryCreated = true
            try setExcludedFromBackup(at: stagingRoot)
            try setExcludedFromBackup(at: ownedDirectory)
        } catch {
            throw JumpVideoImportError.unableToStage
        }

        let destination = ownedDirectory.appendingPathComponent("video.\(safeExtension(for: sourceURL))")
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessing { sourceURL.stopAccessingSecurityScopedResource() } }

        do {
            try coordinateAndCopy(from: sourceURL, to: destination, source: source, allowMove: allowMove, control: control)
            try setExcludedFromBackup(at: destination)
            try control.checkCancellation()
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as JumpVideoImportError {
            throw error
        } catch {
            throw JumpVideoImportError.unableToCopy
        }

        let imported = ImportedJumpVideo(id: id, url: destination, source: source, ownedDirectory: ownedDirectory)
        directoryCreated = false
        return imported
    }

    private static func coordinateAndCopy(from sourceURL: URL, to destinationURL: URL,
                                          source: JumpVideoSource, allowMove: Bool,
                                          control: CoordinatedCopyControl) throws {
        try control.checkCancellation()
        if let testDriver = coordinationDriverForTesting {
            let result = CoordinationResult()
            testDriver(sourceURL, { coordinatedURL in
                do {
                    try control.checkCancellation()
                    try copyContents(from: coordinatedURL, to: destinationURL, control: control)
                    result.store(.success(destinationURL))
                } catch { result.store(.failure(error)) }
            }, { control.installNativeCancel($0) })
            try control.checkCancellation()
            guard let coordinatedResult = result.value else { throw JumpVideoImportError.unableToCopy }
            _ = try coordinatedResult.get()
            return
        }
        // Only a disposable picker transfer may be moved. Originals are read-only.
        if source == .photos && allowMove {
            try moveOrCopyContents(from: sourceURL, to: destinationURL, control: control)
            return
        }
        if source == .camera || source == .photos {
            try copyContents(from: sourceURL, to: destinationURL, control: control)
            return
        }
        let coordinator = NSFileCoordinator(filePresenter: nil)
        control.installCoordinator(coordinator)
        let result = CoordinationResult()
        var coordinationError: NSError?
        coordinator.coordinate(readingItemAt: sourceURL, options: [], error: &coordinationError) { coordinatedURL in
            do {
                try control.checkCancellation()
                try copyContents(from: coordinatedURL, to: destinationURL, control: control)
                result.store(.success(destinationURL))
            } catch { result.store(.failure(error)) }
        }
        try control.checkCancellation()
        if let coordinationError { throw coordinationError }
        guard let coordinatedResult = result.value else { throw JumpVideoImportError.unableToCopy }
        _ = try coordinatedResult.get()
    }

    private static func moveOrCopyContents(from sourceURL: URL, to destinationURL: URL,
                                           control: CoordinatedCopyControl) throws {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
        } catch {
            throw JumpVideoImportError.invalidFile
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.uint64Value,
              size > 0 else {
            throw JumpVideoImportError.invalidFile
        }
        guard size <= maximumFileSize else { throw JumpVideoImportError.fileTooLarge }
        try control.checkCancellation()
        do {
            try FileManager.default.moveItem(at: sourceURL, to: destinationURL)
            try control.checkCancellation()
            return
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Fall back to APFS clone / streaming copy if cross-volume.
            try copyContents(from: sourceURL, to: destinationURL, control: control)
        }
    }

    private static func copyContents(from sourceURL: URL, to destinationURL: URL,
                                     control: CoordinatedCopyControl) throws {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
        } catch {
            throw JumpVideoImportError.invalidFile
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.uint64Value,
              size > 0 else {
            throw JumpVideoImportError.invalidFile
        }
        guard size <= maximumFileSize else { throw JumpVideoImportError.fileTooLarge }
        try control.checkCancellation()

        // Fast path: attempt an APFS copy-on-write clone before falling back to
        // chunked FileHandle copying. `copyItem` fails closed if the destination
        // already exists, so do not pre-create the file before trying it.
        do {
            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            try control.checkCancellation()
            let copiedAttrs = try? FileManager.default.attributesOfItem(atPath: destinationURL.path)
            if let copiedSize = (copiedAttrs?[.size] as? NSNumber)?.uint64Value, copiedSize == size {
                return
            }
            try? FileManager.default.removeItem(at: destinationURL)
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: destinationURL)
            throw CancellationError()
        } catch {
            try? FileManager.default.removeItem(at: destinationURL)
        }

        try control.checkCancellation()
        guard FileManager.default.createFile(atPath: destinationURL.path, contents: nil) else {
            throw JumpVideoImportError.unableToCopy
        }

        let input: FileHandle
        do {
            input = try FileHandle(forReadingFrom: sourceURL)
        } catch {
            throw JumpVideoImportError.unableToCopy
        }
        defer { try? input.close() }

        let output: FileHandle
        do {
            output = try FileHandle(forWritingTo: destinationURL)
        } catch {
            throw JumpVideoImportError.unableToCopy
        }
        defer { try? output.close() }

        var copied: UInt64 = 0
        while true {
            try control.checkCancellation()
            guard let chunk = try input.read(upToCount: copyChunkSize), !chunk.isEmpty else { break }
            guard UInt64(chunk.count) <= maximumFileSize - copied else {
                throw JumpVideoImportError.fileTooLarge
            }
            try output.write(contentsOf: chunk)
            copied += UInt64(chunk.count)
        }
        try control.checkCancellation()
        guard copied == size else { throw JumpVideoImportError.unableToCopy }
    }

    private static func setExcludedFromBackup(at url: URL) throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableURL = url
        try mutableURL.setResourceValues(values)
    }

    private static func safeExtension(for url: URL) -> String {
        safeExtension(forExtension: url.pathExtension)
    }

    private static func safeExtension(forExtension rawExtension: String) -> String {
        let pathExtension = rawExtension.lowercased()
        let permitted = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")
        guard !pathExtension.isEmpty, pathExtension.count <= 12,
              pathExtension.unicodeScalars.allSatisfy({ permitted.contains($0) }) else { return "mov" }
        return pathExtension
    }

    private final class CoordinationResult: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Result<URL, Error>?

        func store(_ result: Result<URL, Error>) {
            lock.lock()
            stored = result
            lock.unlock()
        }

        var value: Result<URL, Error>? {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
    }
}

private final class PhotosTransferState: @unchecked Sendable {
    private let lock = NSLock()
    private var progress: Progress?
    private var observation: NSKeyValueObservation?
    private var resumed = false
    private var cancelled = false
    private var lastReported = -1.0
    private var lastReportTime = CFAbsoluteTimeGetCurrent()

    func install(_ p: Progress, onProgress: @Sendable @escaping (Double) -> Void) {
        lock.lock()
        if cancelled || resumed {
            lock.unlock()
            p.cancel()
            return
        }
        progress = p
        observation = p.observe(\.fractionCompleted, options: [.new]) { [weak self] prog, _ in
            guard let self else { return }
            let value = min(1.0, max(0.0, prog.fractionCompleted))
            let now = CFAbsoluteTimeGetCurrent()
            self.lock.lock()
            let shouldEmit = !self.resumed && !self.cancelled
                && (value - self.lastReported >= 0.03 || now - self.lastReportTime >= 0.08)
            if shouldEmit {
                self.lastReported = value
                self.lastReportTime = now
            }
            self.lock.unlock()
            if shouldEmit { onProgress(value) }
        }
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let p = progress
        let obs = observation
        observation = nil
        lock.unlock()
        obs?.invalidate()
        p?.cancel()
    }

    func claimResume() -> Bool {
        lock.lock()
        let obs = observation
        observation = nil
        let shouldResume = !resumed
        if shouldResume {
            resumed = true
        }
        lock.unlock()
        obs?.invalidate()
        return shouldResume
    }
}

private final class WriteResourceState: @unchecked Sendable {
    private let lock = NSLock()
    private var abandoned = false
    private var completed = false
    private let ownedDirectory: URL

    init(ownedDirectory: URL) {
        self.ownedDirectory = ownedDirectory
    }

    func markAbandoned() {
        lock.lock()
        abandoned = true
        let shouldDelete = completed
        lock.unlock()
        if shouldDelete {
            try? FileManager.default.removeItem(at: ownedDirectory)
        }
    }

    func markCompleted(succeeded: Bool) -> Bool {
        lock.lock()
        completed = true
        let wasAbandoned = abandoned
        lock.unlock()
        if wasAbandoned || !succeeded {
            try? FileManager.default.removeItem(at: ownedDirectory)
            return false
        }
        return true
    }
}

private final class StreamResourceState: @unchecked Sendable {
    private let lock = NSLock()
    private let ownedDirectory: URL
    private var handle: FileHandle?
    private var nativeCancel: (() -> Void)?
    private var cancelled = false
    private var completed = false
    private var bytes: UInt64 = 0
    private var lastReported = -1.0
    private var lastReportTime = CFAbsoluteTimeGetCurrent()

    init(ownedDirectory: URL, handle: FileHandle) {
        self.ownedDirectory = ownedDirectory
        self.handle = handle
    }

    func installNativeCancel(_ cancel: @escaping () -> Void) {
        lock.lock()
        nativeCancel = cancel
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel { cancel() }
    }

    func recordProgress(_ rawProgress: Double) -> Double? {
        let value = min(1.0, max(0.0, rawProgress))
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        let shouldEmit = !completed && !cancelled
            && (value - lastReported >= 0.03 || now - lastReportTime >= 0.08)
        if shouldEmit {
            lastReported = value
            lastReportTime = now
        }
        lock.unlock()
        return shouldEmit ? value : nil
    }

    func append(_ chunk: Data, maxBytes: UInt64) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled, !completed, let handle else {
            throw CancellationError()
        }
        guard UInt64(chunk.count) <= maxBytes - bytes else {
            throw JumpVideoImportError.fileTooLarge
        }
        try handle.write(contentsOf: chunk)
        bytes += UInt64(chunk.count)
    }

    func cancel() {
        lock.lock()
        let shouldCancel = !cancelled
        cancelled = true
        let cancelAction = nativeCancel
        nativeCancel = nil
        let shouldDelete = completed
        lock.unlock()
        if shouldCancel { cancelAction?() }
        if shouldDelete {
            try? FileManager.default.removeItem(at: ownedDirectory)
        }
    }

    func finish(error: Error?) -> Error? {
        lock.lock()
        completed = true
        nativeCancel = nil
        let handleToClose = handle
        handle = nil
        let wasCancelled = cancelled
        let totalBytes = bytes
        lock.unlock()
        var closeError: Error?
        do {
            try handleToClose?.close()
        } catch {
            closeError = error
        }
        let resultError: Error? = error ?? closeError ?? (wasCancelled ? CancellationError() : (totalBytes == 0 ? JumpVideoImportError.invalidFile : nil))
        if wasCancelled || resultError != nil {
            try? FileManager.default.removeItem(at: ownedDirectory)
        }
        return resultError
    }
}

private struct PhotosMpeg4Transfer: Transferable {
    let video: ImportedJumpVideo

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .mpeg4Movie) { received in
            PhotosMpeg4Transfer(video: try await JumpVideoImporter.importTransferredPhotoFile(received))
        }
    }
}

private struct PhotosQuickTimeTransfer: Transferable {
    let video: ImportedJumpVideo

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .quickTimeMovie) { received in
            PhotosQuickTimeTransfer(video: try await JumpVideoImporter.importTransferredPhotoFile(received))
        }
    }
}

private struct PhotosMovieTransfer: Transferable {
    let video: ImportedJumpVideo

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            PhotosMovieTransfer(video: try await JumpVideoImporter.importTransferredPhotoFile(received))
        }
    }
}

/// Bounded LRU APFS-cloned cache for recent Photos video imports keyed by
/// SHA-256 of `PhotosPickerItem.itemIdentifier`. Avoids repeated iOS Photos
/// re-transcoding when reopening the same clip within a session (4 h TTL).
private actor PhotosImportCache {
    static let shared = PhotosImportCache()

    private static let folderName = "OpenJumpPhotosCache"
    private static let maxEntries = 4
    private static let maxTotalBytes: UInt64 = 400 * 1024 * 1024
    private static let ttlSeconds: TimeInterval = 4 * 60 * 60

    private func cacheRoot() -> URL? {
        guard let caches = try? FileManager.default.url(
            for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ) else { return nil }
        let root = caches.appendingPathComponent(Self.folderName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: root.path) {
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutable = root
            try? mutable.setResourceValues(values)
        }
        return root
    }

    private func keyHash(for identifier: String) -> String {
        // Do not reuse a potentially transcoded entry from an earlier picker policy.
        let digest = SHA256.hash(data: Data("movie-v3:\(identifier)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined().prefix(24).description
    }

    private func existingEntry(for hash: String, in root: URL) -> URL? {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        let now = Date()
        for url in items where url.lastPathComponent.hasPrefix(hash + ".") {
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
                  vals.isRegularFile == true,
                  let size = vals.fileSize, size > 0,
                  let mtime = vals.contentModificationDate else { continue }
            if now.timeIntervalSince(mtime) > Self.ttlSeconds {
                try? fm.removeItem(at: url)
                return nil
            }
            return url
        }
        return nil
    }

    func checkout(identifier: String) -> ImportedJumpVideo? {
        guard let root = cacheRoot() else { return nil }
        let hash = keyHash(for: identifier)
        guard let cachedURL = existingEntry(for: hash, in: root) else { return nil }
        // Touch mtime for LRU order.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: cachedURL.path)
        let ext = cachedURL.pathExtension.isEmpty ? "mov" : cachedURL.pathExtension
        guard let caches = try? FileManager.default.url(
            for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ) else { return nil }
        let id = UUID()
        let stagingRoot = caches.appendingPathComponent("OpenJumpImportedVideos", isDirectory: true)
        let ownedDir = stagingRoot.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: ownedDir, withIntermediateDirectories: true)
            let dst = ownedDir.appendingPathComponent("video.\(ext)")
            try FileManager.default.copyItem(at: cachedURL, to: dst)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mDir = ownedDir
            try? mDir.setResourceValues(values)
            var mDst = dst
            try? mDst.setResourceValues(values)
            return ImportedJumpVideo.makeCached(id: id, url: dst, ownedDirectory: ownedDir)
        } catch {
            try? FileManager.default.removeItem(at: ownedDir)
            return nil
        }
    }

    func store(sourceURL: URL, identifier: String) {
        let fm = FileManager.default
        guard let root = cacheRoot(), fm.fileExists(atPath: sourceURL.path) else { return }
        guard let attrs = try? fm.attributesOfItem(atPath: sourceURL.path),
              let size = (attrs[.size] as? NSNumber)?.uint64Value,
              size > 0, size <= Self.maxTotalBytes else { return }

        let hash = keyHash(for: identifier)
        let ext = sourceURL.pathExtension.isEmpty ? "mov" : sourceURL.pathExtension.lowercased()
        let dst = root.appendingPathComponent("\(hash).\(ext)")
        let tmp = root.appendingPathComponent(".tmp-\(UUID().uuidString).\(ext)")
        do {
            try fm.copyItem(at: sourceURL, to: tmp)
            if fm.fileExists(atPath: dst.path) {
                try? fm.removeItem(at: dst)
            }
            try fm.moveItem(at: tmp, to: dst)
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: dst.path)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mDst = dst
            try? mDst.setResourceValues(values)
        } catch {
            try? fm.removeItem(at: tmp)
        }
        evictIfNeeded(in: root)
    }

    private func evictIfNeeded(in root: URL) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let now = Date()
        var entries: [(url: URL, mtime: Date, size: UInt64)] = []
        for url in items {
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
                  vals.isRegularFile == true,
                  let size = vals.fileSize,
                  let mtime = vals.contentModificationDate else { continue }
            if now.timeIntervalSince(mtime) > Self.ttlSeconds {
                try? fm.removeItem(at: url)
                continue
            }
            entries.append((url, mtime, UInt64(max(0, size))))
        }
        entries.sort { $0.mtime > $1.mtime }
        var total: UInt64 = 0
        for (idx, entry) in entries.enumerated() {
            if idx >= Self.maxEntries || total + entry.size > Self.maxTotalBytes {
                try? fm.removeItem(at: entry.url)
            } else {
                total += entry.size
            }
        }
    }
}
#endif
