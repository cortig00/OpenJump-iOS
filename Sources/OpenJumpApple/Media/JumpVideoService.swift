#if os(iOS)
import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import OpenJumpCore

struct JumpVideoFrame {
    let index: Int
    let time: CMTime
    let ptsUs: Int64
}

struct JumpVideoManifest {
    let video: ImportedJumpVideo
    let frames: [JumpVideoFrame]
    let width: Int
    let height: Int
    /// Presentation rotation degrees from `track.preferredTransform` (0/90/180/270).
    let rotationDegrees: Int
    /// PTS continuity facts (nil only for manifests built outside the
    /// service, e.g. test fixtures; service-built manifests always set it).
    let temporalContinuity: TemporalContinuity?
    /// FPS detected from the median PTS delta (informational only).
    let detectedFps: Int?

    var presentationWidth: Int {
        (rotationDegrees == 90 || rotationDegrees == 270) ? height : width
    }

    var presentationHeight: Int {
        (rotationDegrees == 90 || rotationDegrees == 270) ? width : height
    }

    // Explicit init: Swift's memberwise initializer omits `let` properties
    // that declare a default, so defaults live here instead (existing
    // 4-argument constructions keep compiling unchanged).
    init(
        video: ImportedJumpVideo,
        frames: [JumpVideoFrame],
        width: Int,
        height: Int,
        rotationDegrees: Int = 0,
        temporalContinuity: TemporalContinuity? = nil,
        detectedFps: Int? = nil
    ) {
        self.video = video
        self.frames = frames
        self.width = width
        self.height = height
        self.rotationDegrees = rotationDegrees
        self.temporalContinuity = temporalContinuity
        self.detectedFps = detectedFps
    }

    var sourceID: UUID { video.id }
    var originUs: Int64 { frames[0].ptsUs }
}

struct PresentedJumpFrame {
    let sourceID: UUID
    let index: Int
    let ptsUs: Int64
    let image: CGImage
    let isPreview: Bool

    init(sourceID: UUID, index: Int, ptsUs: Int64, image: CGImage, isPreview: Bool = false) {
        self.sourceID = sourceID
        self.index = index
        self.ptsUs = ptsUs
        self.image = image
        self.isPreview = isPreview
    }
}

private struct JumpVideoInspectionDiagnostic: Error, CustomStringConvertible {
    let stage: String
    let errorDomain: String?
    let errorCode: Int?
    let readerStatus: Int?
    let timingOSStatus: OSStatus?
    let sampleCount: Int?
    let sampleValid: Bool?
    let sampleReady: Bool?

    var description: String {
        var fields = ["stage=\(stage)"]
        if let errorDomain, let errorCode { fields.append("error=\(errorDomain):\(errorCode)") }
        if let readerStatus { fields.append("readerStatus=\(readerStatus)") }
        if let timingOSStatus { fields.append("timingOSStatus=\(timingOSStatus)") }
        if let sampleCount { fields.append("sampleCount=\(sampleCount)") }
        if let sampleValid { fields.append("sampleValid=\(sampleValid)") }
        if let sampleReady { fields.append("sampleReady=\(sampleReady)") }
        return "Jump video inspection failed (\(fields.joined(separator: ", ")))"
    }
}

enum JumpVideoSampleDecision: Equatable {
    case media(sampleCount: CMItemCount)
    case skipEmptyNonFrame
    case invalid
}

enum JumpVideoServiceError: Error, Equatable {
    case unsupportedVideo
    case unsupportedRotation
    case unsupportedHDR
    case unsupportedRetiming
    case invalidTimestamp
    case duplicateTimestamp
    case timestampCollision
    case insufficientFrames
    case tooManyFrames
    case inspectionFailed
    case frameUnavailable
    case frameTimedOut
    case inspectionTimedOut
    case sourceMismatch
    case frameIndexOutOfRange
}

private final class JumpVideoOperationControl {
    private let lock = NSLock()
    private let asset: AVURLAsset
    private var reader: AVAssetReader?
    private var cancelled = false

    init(asset: AVURLAsset) { self.asset = asset }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func install(reader: AVAssetReader) {
        lock.lock()
        self.reader = reader
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel { reader.cancelReading() }
    }

    func cancel() {
        lock.lock()
        let shouldCancel = !cancelled
        cancelled = true
        let reader = self.reader
        lock.unlock()
        guard shouldCancel else { return }
        asset.cancelLoading()
        reader?.cancelReading()
    }
}

private final class GenerationCancelGate: @unchecked Sendable {
    private let lock = NSLock()
    private var activeToken: UInt64 = 0

    func nextToken() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        activeToken &+= 1
        return activeToken
    }

    func cancelIfActive(token: UInt64, cancel: () -> Void) {
        lock.lock()
        let shouldCancel = activeToken == token
        lock.unlock()
        if shouldCancel { cancel() }
    }
}

actor JumpVideoService {
    private static let maximumFrames = 250_000
    private static let maximumDimension = 4_096
    private static let maximumStillDimension: CGFloat = 1_920
    /// Frame cache byte budget (R2): 24 full-resolution 1080p CGImages would
    /// retain ~200 MB; 48 MiB keeps ~5 full frames or 24 small ones while
    /// preserving recent scrub history. A single oversized frame is returned
    /// uncached rather than rejected.
    static let defaultCachedFrameBytes = 48 * 1024 * 1024

    private var cachedSourceID: UUID?
    private var cachedGenerator: AVAssetImageGenerator?
    private var prefetchGenerator: AVAssetImageGenerator?
    private var previewGenerator: AVAssetImageGenerator?
    private var prefetchTask: Task<Void, Never>?
    private var frameCache: VideoFrameCache<PresentedJumpFrame>
    private let cancelGate = GenerationCancelGate()
    private let prefetchCancelGate = GenerationCancelGate()
    private let previewCancelGate = GenerationCancelGate()

    init(
        maxCachedFrames: Int = 24,
        maxCachedFrameBytes: Int = JumpVideoService.defaultCachedFrameBytes
    ) {
        frameCache = VideoFrameCache(maxFrames: maxCachedFrames, maxBytes: maxCachedFrameBytes)
    }

    func inspect(_ video: ImportedJumpVideo) async throws -> JumpVideoManifest {
        let timer = VideoImportTimer()
        defer { if video.source == .photos { timer.record("photos.index") } }
        // A different source starts a fresh inspection: release the previous
        // generator and cached full-resolution frames immediately instead of
        // keeping them until the first frame request for the new video.
        if cachedSourceID != video.id { releaseFrameCache() }
        let asset = AVURLAsset(url: video.url)
        let control = JumpVideoOperationControl(asset: asset)
        do {
            return try await CallbackDeadline.run(timeout: .seconds(60), cancel: { control.cancel() }) { complete in
                Task.detached(priority: .userInitiated) {
                    do {
                        let manifest = try await Self.buildManifest(video: video, asset: asset, control: control)
                        complete(.success(manifest))
                    } catch {
                        complete(.failure(error))
                    }
                }
            }
        } catch let error as JumpVideoServiceError {
            throw error
        } catch let diagnostic as JumpVideoInspectionDiagnostic {
            throw diagnostic
        } catch is CancellationError {
            throw CancellationError()
        } catch CallbackDeadline.DeadlineError.timedOut {
            throw JumpVideoServiceError.inspectionTimedOut
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw JumpVideoServiceError.inspectionFailed
        }
    }

    func frame(manifest: JumpVideoManifest, index: Int) async throws -> PresentedJumpFrame {
        guard manifest.video.id == manifest.sourceID else { throw JumpVideoServiceError.sourceMismatch }
        guard manifest.frames.indices.contains(index) else { throw JumpVideoServiceError.frameIndexOutOfRange }
        let frame = manifest.frames[index]
        guard frame.index == index,
              (try? MediaProbe.microseconds(for: frame.time)) == frame.ptsUs else {
            throw JumpVideoServiceError.sourceMismatch
        }
        if cachedSourceID == manifest.sourceID,
           let hit = frameCache.value(for: index),
           hit.index == index, hit.ptsUs == frame.ptsUs, hit.sourceID == manifest.sourceID {
            return hit
        }
        let timer = VideoImportTimer()
        defer {
            if index == 0, manifest.video.source == .photos { timer.record("photos.frame0") }
        }
        prefetchTask?.cancel()
        prefetchTask = nil
        let generator: AVAssetImageGenerator
        if cachedSourceID == manifest.sourceID, let existing = cachedGenerator {
            generator = existing
        } else {
            let created = AVAssetImageGenerator(asset: AVURLAsset(url: manifest.video.url))
            created.appliesPreferredTrackTransform = true
            created.requestedTimeToleranceBefore = .zero
            created.requestedTimeToleranceAfter = .zero
            created.maximumSize = CGSize(width: Self.maximumStillDimension, height: Self.maximumStillDimension)
            cachedSourceID = manifest.sourceID
            cachedGenerator = created
            prefetchGenerator = nil
            previewGenerator = nil
            frameCache.removeAll()
            generator = created
        }
        let token = cancelGate.nextToken()
        let gate = cancelGate

        do {
            let (image, actualTime): (CGImage, CMTime) = try await CallbackDeadline.run(
                timeout: .seconds(10), cancel: { gate.cancelIfActive(token: token) { generator.cancelAllCGImageGeneration() } }
            ) { complete in
                generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: frame.time)]) { _, image, actualTime, result, error in
                    switch result {
                    case .succeeded:
                        guard let image else { complete(.failure(error ?? JumpVideoServiceError.frameUnavailable)); return }
                        complete(.success((image, actualTime)))
                    case .failed, .cancelled:
                        complete(.failure(error ?? JumpVideoServiceError.frameUnavailable))
                    @unknown default:
                        complete(.failure(JumpVideoServiceError.frameUnavailable))
                    }
                }
            }
            guard MediaProbe.matchesExactTime(actualTime, requested: frame.time) else {
                throw JumpVideoServiceError.frameUnavailable
            }
            let presented = PresentedJumpFrame(sourceID: manifest.sourceID, index: index, ptsUs: frame.ptsUs, image: image)
            if cachedSourceID == manifest.sourceID {
                frameCache.insert(
                    index: index, value: presented,
                    byteCount: Self.approximateImageBytes(image)
                )
            }
            return presented
        } catch let error as JumpVideoServiceError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch CallbackDeadline.DeadlineError.timedOut {
            throw JumpVideoServiceError.frameTimedOut
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw JumpVideoServiceError.frameUnavailable
        }
    }

    /// Low-resolution relaxed-tolerance preview for active scrubbing. Returns
    /// the cached exact frame immediately when available and never pollutes the
    /// exact-frame LRU cache.
    func previewFrame(
        manifest: JumpVideoManifest,
        index: Int,
        maxDimension: CGFloat = 640
    ) async throws -> PresentedJumpFrame {
        guard manifest.video.id == manifest.sourceID else { throw JumpVideoServiceError.sourceMismatch }
        guard manifest.frames.indices.contains(index) else { throw JumpVideoServiceError.frameIndexOutOfRange }
        let frame = manifest.frames[index]
        if cachedSourceID == manifest.sourceID,
           let hit = frameCache.value(for: index),
           hit.index == index, hit.ptsUs == frame.ptsUs, hit.sourceID == manifest.sourceID {
            return hit
        }
        let generator: AVAssetImageGenerator
        if cachedSourceID == manifest.sourceID, let existing = previewGenerator {
            generator = existing
        } else {
            let created = AVAssetImageGenerator(asset: AVURLAsset(url: manifest.video.url))
            created.appliesPreferredTrackTransform = true
            created.requestedTimeToleranceBefore = CMTime(seconds: 0.08, preferredTimescale: 600)
            created.requestedTimeToleranceAfter = CMTime(seconds: 0.08, preferredTimescale: 600)
            created.maximumSize = CGSize(width: maxDimension, height: maxDimension)
            if cachedSourceID == manifest.sourceID {
                previewGenerator = created
            }
            generator = created
        }
        let token = previewCancelGate.nextToken()
        let gate = previewCancelGate
        do {
            let (image, _): (CGImage, CMTime) = try await CallbackDeadline.run(
                timeout: .seconds(5),
                cancel: { gate.cancelIfActive(token: token) { generator.cancelAllCGImageGeneration() } }
            ) { complete in
                generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: frame.time)]) { _, image, actualTime, result, error in
                    switch result {
                    case .succeeded:
                        guard let image else { complete(.failure(error ?? JumpVideoServiceError.frameUnavailable)); return }
                        complete(.success((image, actualTime)))
                    case .failed, .cancelled:
                        complete(.failure(error ?? JumpVideoServiceError.frameUnavailable))
                    @unknown default:
                        complete(.failure(JumpVideoServiceError.frameUnavailable))
                    }
                }
            }
            return PresentedJumpFrame(sourceID: manifest.sourceID, index: index, ptsUs: frame.ptsUs, image: image, isPreview: true)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw JumpVideoServiceError.frameUnavailable
        }
    }

    func releaseFrameCache() {
        cancelPrefetch()
        cachedSourceID = nil
        cachedGenerator = nil
        prefetchGenerator = nil
        previewGenerator = nil
        frameCache.removeAll()
    }

    func cancelPrefetch() {
        prefetchTask?.cancel()
        prefetchTask = nil
    }

    /// Opportunistically decodes `index + 1` and `index - 1` at utility
    /// priority so discrete frame-stepping (`-1 / +1`) hits the LRU cache.
    func prefetchNeighbors(manifest: JumpVideoManifest, around index: Int) {
        prefetch(manifest: manifest, indices: [index + 1, index - 1])
    }

    func prefetch(manifest: JumpVideoManifest, indices: [Int]) {
        guard cachedSourceID == manifest.sourceID, manifest.video.id == manifest.sourceID else { return }
        prefetchTask?.cancel()
        let candidates = indices.filter { neighbor in
            manifest.frames.indices.contains(neighbor) && frameCache.value(for: neighbor) == nil
        }
        guard !candidates.isEmpty else {
            prefetchTask = nil
            return
        }
        let generator: AVAssetImageGenerator
        if let existing = prefetchGenerator {
            generator = existing
        } else {
            let created = AVAssetImageGenerator(asset: AVURLAsset(url: manifest.video.url))
            created.appliesPreferredTrackTransform = true
            created.requestedTimeToleranceBefore = .zero
            created.requestedTimeToleranceAfter = .zero
            created.maximumSize = CGSize(width: Self.maximumStillDimension, height: Self.maximumStillDimension)
            prefetchGenerator = created
            generator = created
        }
        let sourceID = manifest.sourceID
        let gate = prefetchCancelGate
        prefetchTask = Task(priority: .utility) { [weak self] in
            for neighbor in candidates {
                guard !Task.isCancelled, let self else { break }
                let frame = manifest.frames[neighbor]
                let token = gate.nextToken()
                let decoded: (CGImage, CMTime)? = try? await CallbackDeadline.run(
                    timeout: .seconds(10),
                    cancel: { gate.cancelIfActive(token: token) { generator.cancelAllCGImageGeneration() } }
                ) { complete in
                    generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: frame.time)]) { _, image, actualTime, result, error in
                        switch result {
                        case .succeeded:
                            guard let image else { complete(.failure(error ?? JumpVideoServiceError.frameUnavailable)); return }
                            complete(.success((image, actualTime)))
                        case .failed, .cancelled:
                            complete(.failure(error ?? JumpVideoServiceError.frameUnavailable))
                        @unknown default:
                            complete(.failure(JumpVideoServiceError.frameUnavailable))
                        }
                    }
                }
                guard !Task.isCancelled, let (image, actualTime) = decoded,
                      MediaProbe.matchesExactTime(actualTime, requested: frame.time) else {
                    continue
                }
                let presented = PresentedJumpFrame(
                    sourceID: sourceID, index: neighbor, ptsUs: frame.ptsUs, image: image
                )
                await self.insertPrefetchedFrame(presented, expectedSourceID: sourceID)
            }
        }
    }

    private func insertPrefetchedFrame(_ frame: PresentedJumpFrame, expectedSourceID: UUID) {
        guard cachedSourceID == expectedSourceID else { return }
        if frameCache.value(for: frame.index) == nil {
            frameCache.insert(
                index: frame.index,
                value: frame,
                byteCount: Self.approximateImageBytes(frame.image)
            )
        }
    }

    /// Estimated retained pixels for a decoded frame (CGImage size × 4 bytes,
    /// saturated on overflow). Actual CGImage backing may differ slightly;
    /// used only for the cache's soft byte budget.
    static func approximateImageBytes(_ image: CGImage) -> Int {
        let (pixels, overflow) = image.width.multipliedReportingOverflow(by: image.height)
        guard !overflow, pixels >= 0 else { return Int.max }
        let (bytes, overflow2) = pixels.multipliedReportingOverflow(by: 4)
        return overflow2 ? Int.max : bytes
    }

    /// Test/inspection hook for the frame cache's LRU order and byte budget.
    func cachedFrameState() -> (indices: [Int], bytes: Int, count: Int) {
        (frameCache.indices, frameCache.totalBytes, frameCache.count)
    }

    static func indexedFrames(from times: [CMTime]) throws -> [JumpVideoFrame] {
        guard times.count <= maximumFrames else { throw JumpVideoServiceError.tooManyFrames }
        let validated: [(time: CMTime, ptsUs: Int64)] = try times.map { time in
            do { return (time, try MediaProbe.microseconds(for: time)) }
            catch { throw JumpVideoServiceError.invalidTimestamp }
        }
        guard times.count >= 2 else { throw JumpVideoServiceError.insufficientFrames }
        let sorted = validated.sorted { CMTimeCompare($0.time, $1.time) < 0 }

        var result: [JumpVideoFrame] = []
        result.reserveCapacity(sorted.count)
        for entry in sorted {
            if let previous = result.last {
                guard CMTimeCompare(previous.time, entry.time) != 0 else { throw JumpVideoServiceError.duplicateTimestamp }
                guard previous.ptsUs != entry.ptsUs else { throw JumpVideoServiceError.timestampCollision }
            }
            result.append(JumpVideoFrame(index: result.count, time: entry.time, ptsUs: entry.ptsUs))
        }
        return result
    }

    // Primary CoreMedia semantics: CMSampleBufferCreate permits sampleCount 0 with a
    // nil format description and nil data buffer (dataReady must then be true), while
    // CMSampleBufferGetNumSamples returns 0 on error. A valid, data-ready zero-sample
    // buffer therefore carries no frame timing and is skipped as a non-frame; an
    // invalid buffer, or a zero-sample buffer that is not data-ready, is
    // indistinguishable from an error and fails inspection. No attachment check.
    static func classifySampleBuffer(_ sample: CMSampleBuffer) -> JumpVideoSampleDecision {
        let sampleCount = CMSampleBufferGetNumSamples(sample)
        guard CMSampleBufferIsValid(sample), sampleCount >= 0 else { return .invalid }
        if sampleCount == 0 {
            guard CMSampleBufferDataIsReady(sample) else { return .invalid }
            return .skipEmptyNonFrame
        }
        return .media(sampleCount: sampleCount)
    }

    private static func buildManifest(video: ImportedJumpVideo, asset: AVURLAsset,
                                      control: JumpVideoOperationControl) async throws -> JumpVideoManifest {
        var stage = "loadTracks"
        var reader: AVAssetReader?
        var timingOSStatus: OSStatus?
        var lastSampleCount: Int?
        var lastSampleValid: Bool?
        var lastSampleReady: Bool?
        do {
            let tracks = try await asset.load(.tracks)
            guard !control.isCancelled else { throw CancellationError() }
            let videoTracks = tracks.filter { $0.mediaType == .video }
            guard videoTracks.count == 1 else { throw JumpVideoServiceError.unsupportedVideo }
            let track = videoTracks[0]
            stage = "loadNaturalSize"
            let naturalSize = try await track.load(.naturalSize)
            stage = "loadPreferredTransform"
            let transform = try await track.load(.preferredTransform)
            stage = "loadSegments"
            let segments = try await track.load(.segments)
            guard !control.isCancelled else { throw CancellationError() }

            guard naturalSize.width.isFinite, naturalSize.height.isFinite,
                  abs(naturalSize.width - naturalSize.width.rounded()) < 0.0001,
                  abs(naturalSize.height - naturalSize.height.rounded()) < 0.0001,
                  naturalSize.width >= 1, naturalSize.height >= 1,
                  naturalSize.width <= CGFloat(maximumDimension), naturalSize.height <= CGFloat(maximumDimension) else {
                throw JumpVideoServiceError.unsupportedVideo
            }
            guard supportsRotation(transform) else { throw JumpVideoServiceError.unsupportedRotation }
            guard !hasRetiming(segments) else { throw JumpVideoServiceError.unsupportedRetiming }

            // Fast-path (Slice 2C): the pure-Swift MP4 indexer runs only
            // AFTER every rejection above (single track, dimensions,
            // rotation, HDR, retiming) so its acceptance can never weaken
            // them. It is used only when its µs timestamps reconstruct
            // EXACT track CMTimes (see fastPathManifest); any doubt falls
            // back transparently to the AVAssetReader scan below.
            let rotation = EncoderVideoTracker.rotationDegrees(transform: transform)
            stage = "fastPathIndex"
            if let fastManifest = try fastPathManifest(
                video: video,
                naturalWidth: Int(naturalSize.width),
                naturalHeight: Int(naturalSize.height),
                rotationDegrees: rotation,
                control: control
            ) {
                return fastManifest
            }

            stage = "createReader"
            let createdReader = try AVAssetReader(asset: asset)
            reader = createdReader
            control.install(reader: createdReader)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            guard createdReader.canAdd(output) else { throw JumpVideoServiceError.unsupportedVideo }
            createdReader.add(output)
            stage = "startReading"
            guard createdReader.startReading() else { throw JumpVideoServiceError.inspectionFailed }

            var times: [CMTime] = []
            while true {
                stage = "readSamples"
                guard let sample = output.copyNextSampleBuffer() else { break }
                guard !control.isCancelled else { throw CancellationError() }
                lastSampleCount = CMSampleBufferGetNumSamples(sample)
                lastSampleValid = CMSampleBufferIsValid(sample)
                lastSampleReady = CMSampleBufferDataIsReady(sample)
                switch Self.classifySampleBuffer(sample) {
                case .skipEmptyNonFrame:
                    continue
                case .invalid:
                    throw JumpVideoServiceError.inspectionFailed
                case .media(let sampleCount):
                    guard sampleCount <= maximumFrames - times.count else {
                        createdReader.cancelReading()
                        throw JumpVideoServiceError.tooManyFrames
                    }
                    for sampleIndex in 0..<sampleCount {
                        var timing = CMSampleTimingInfo()
                        stage = "sampleTiming"
                        let status = CMSampleBufferGetSampleTimingInfo(sample, at: sampleIndex, timingInfoOut: &timing)
                        guard status == noErr else {
                            timingOSStatus = status
                            throw JumpVideoServiceError.inspectionFailed
                        }
                        times.append(timing.presentationTimeStamp)
                    }
                }
            }
            guard !control.isCancelled else { throw CancellationError() }
            stage = "readerCompletion"
            guard createdReader.status == .completed else { throw JumpVideoServiceError.inspectionFailed }
            let frames = try indexedFrames(from: times)
            let continuity = VideoFrameIndex.computeContinuity(frameTimesUs: frames.map(\.ptsUs))
            let detectedFps = continuity.medianDeltaUs > 0
                ? Int((1_000_000.0 / Double(continuity.medianDeltaUs)).rounded())
                : 0
            return JumpVideoManifest(video: video, frames: frames,
                                     width: Int(naturalSize.width), height: Int(naturalSize.height),
                                     rotationDegrees: rotation,
                                     temporalContinuity: continuity, detectedFps: detectedFps)
        } catch {
            if error is CancellationError || control.isCancelled { throw CancellationError() }
            if let diagnostic = error as? JumpVideoInspectionDiagnostic { throw diagnostic }
            if let serviceError = error as? JumpVideoServiceError, serviceError != .inspectionFailed {
                throw serviceError
            }
            let diagnosticError: Error
            if let serviceError = error as? JumpVideoServiceError, serviceError == .inspectionFailed,
               let readerError = reader?.error {
                diagnosticError = readerError
            } else {
                diagnosticError = error
            }
            let platformError = diagnosticError as NSError
            let safeDomains = ["AVFoundationErrorDomain", "NSOSStatusErrorDomain", "NSCocoaErrorDomain", "CoreMediaErrorDomain"]
            let safeDomain = safeDomains.contains(platformError.domain) ? platformError.domain : nil
            let status = reader?.status.rawValue
            reader?.cancelReading()
            throw JumpVideoInspectionDiagnostic(stage: stage, errorDomain: safeDomain,
                                                errorCode: safeDomain == nil ? nil : platformError.code,
                                                readerStatus: status, timingOSStatus: timingOSStatus,
                                                sampleCount: lastSampleCount, sampleValid: lastSampleValid,
                                                sampleReady: lastSampleReady)
        }
    }


    /// MP4 fast-path manifest builder.
    ///
    /// CMTime-vs-ptsUs decision (Slice 2C): `AVAssetImageGenerator` is
    /// driven with each frame's `CMTime` and `frame(manifest:index:)`
    /// requires the generator's actual time to match the requested time
    /// EXACTLY (`CMTimeCompare == 0`). The indexer scales track ticks to
    /// µs with truncation, so a requested `CMTime(ptsUs, 1_000_000)` would
    /// NOT match the track's real CMTime whenever the media timescale does
    /// not divide 1_000_000 evenly (e.g. 600, 15360, 24000). Therefore the
    /// fast-path is used only when reconstruction is proven exact for
    /// EVERY frame: the indexer's `mediaTimescale` divides 1_000_000, the
    /// ptsUs is an exact multiple of the µs-per-tick step, and converting
    /// the reconstructed CMTime back through `MediaProbe.microseconds`
    /// returns the same ptsUs. In every other case this returns nil and
    /// the caller keeps the AVAssetReader path with its native exact
    /// sample CMTimes. `VideoFrameIndexError.tooManyFrames` and
    /// cancellation propagate; any other fast-path failure falls back.
    private static func fastPathManifest(
        video: ImportedJumpVideo,
        naturalWidth: Int,
        naturalHeight: Int,
        rotationDegrees: Int,
        control: JumpVideoOperationControl
    ) throws -> JumpVideoManifest? {
        do {
            guard let index = try Mp4FastFrameIndexer.index(fileURL: video.url, cancellationCheck: {
                if control.isCancelled { throw CancellationError() }
            }) else { return nil }
            guard index.frameCount >= 2, index.frameCount <= maximumFrames,
                  index.width == naturalWidth, index.height == naturalHeight,
                  let mediaTimescale = index.mediaTimescale, mediaTimescale > 0,
                  mediaTimescale <= Int64(Int32.max) else { return nil }

            let timescale = CMTimeScale(mediaTimescale)
            let times: [CMTime]
            if let rawTicks = index.frameTimesTicks, rawTicks.count == index.frameCount {
                guard rawTicks.allSatisfy({ $0 >= 0 }) else { return nil }
                times = rawTicks.map { CMTime(value: $0, timescale: timescale) }
            } else if 1_000_000 % mediaTimescale == 0 {
                let stepUs = 1_000_000 / mediaTimescale
                var reconstructed: [CMTime] = []
                reconstructed.reserveCapacity(index.frameCount)
                for ptsUs in index.frameTimesUs {
                    guard ptsUs >= 0, ptsUs % stepUs == 0 else { return nil }
                    reconstructed.append(CMTime(value: ptsUs / stepUs, timescale: timescale))
                }
                times = reconstructed
            } else {
                return nil
            }
            guard !control.isCancelled else { throw CancellationError() }
            let frames = try indexedFrames(from: times)
            let continuity = VideoFrameIndex.computeContinuity(frameTimesUs: frames.map(\.ptsUs))
            let detectedFps = continuity.medianDeltaUs > 0
                ? Int((1_000_000.0 / Double(continuity.medianDeltaUs)).rounded())
                : 0
            return JumpVideoManifest(
                video: video,
                frames: frames,
                width: naturalWidth,
                height: naturalHeight,
                rotationDegrees: rotationDegrees,
                temporalContinuity: continuity,
                detectedFps: detectedFps
            )
        } catch let error as VideoFrameIndexError where error == .tooManyFrames {
            throw JumpVideoServiceError.tooManyFrames
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return nil
        }
    }

    private static func supportsRotation(_ transform: CGAffineTransform) -> Bool {
        let components = [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty]
        guard components.allSatisfy(\.isFinite) else { return false }
        let linear = [transform.a, transform.b, transform.c, transform.d]
        guard linear.allSatisfy({ abs($0 - $0.rounded()) < 0.0001 && abs($0.rounded()) <= 1 }) else { return false }
        let determinant = transform.a * transform.d - transform.b * transform.c
        let firstNorm = transform.a * transform.a + transform.b * transform.b
        let secondNorm = transform.c * transform.c + transform.d * transform.d
        let dot = transform.a * transform.c + transform.b * transform.d
        return abs(determinant - 1) < 0.0001 && abs(firstNorm - 1) < 0.0001 &&
            abs(secondNorm - 1) < 0.0001 && abs(dot) < 0.0001
    }

    private static func hasRetiming(_ segments: [AVAssetTrackSegment]) -> Bool {
        for segment in segments where !segment.isEmpty {
            let mapping = segment.timeMapping
            let source = mapping.source.duration
            let target = mapping.target.duration
            guard source.isValid, source.isNumeric, source.timescale > 0,
                  target.isValid, target.isNumeric, target.timescale > 0,
                  source.epoch == 0, target.epoch == 0,
                  CMTimeCompare(source, .zero) > 0,
                  CMTimeCompare(target, .zero) > 0 else { return true }
            if CMTimeCompare(source, target) == 0 {
                continue
            }
            if VideoTrackTimingPolicy.isRetimedSegment(
                sourceSeconds: CMTimeGetSeconds(source),
                targetSeconds: CMTimeGetSeconds(target),
                minTimescale: min(source.timescale, target.timescale)
            ) {
                return true
            }
        }
        return false
    }
}
#endif
