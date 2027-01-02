#if os(iOS)
import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import OpenJumpCore
import UIKit

/// Native MP4 export engine: `AVAssetReader` (BGRA + optional AAC audio) →
/// per-frame CoreGraphics compositing (oriented+scaled video, cumulative
/// trajectory path, rich HUD, brand logo) → `AVAssetWriter` HEVC MP4 with
/// automatic H.264 fallback when the writer rejects HEVC.
/// Offline pipeline with progress callback and cooperative cancellation;
/// partial files are deleted on failure/cancel. Audio is re-encoded to AAC
/// when a compatible source track exists and automatically falls back to a
/// video-only export when audio cannot be processed.
public actor VideoExportEngine {
    public enum ExportError: Error, Equatable {
        case unreadableVideo
        case noVideoTrack
        case writerFailed(String)
        case invalidOptions(String)
        case durationTooLong
        case postValidationFailed(String)
    }

    public init() {}

    /// Exports the (optionally clipped) video with overlays.
    /// - Parameters:
    ///   - timeline: trajectory in SOURCE presentation pixels (nil = no trail).
    ///   - hudSpec: rich HUD specification (nil = no HUD text; trajectory-only export).
    ///   - outputFileName: friendly file name shown in the share/save sheet.
    ///   - progress: 0...1 progress in completed video frames.
    public func export(
        url: URL,
        options: VideoExportOptions,
        timeline: TrajectoryTimeline?,
        hudSpec: VideoHudSpec?,
        outputFileName: String = "openjump_export.mp4",
        availableCapacityBytes: Int64? = nil,
        progress: @Sendable (Double) -> Void = { _ in }
    ) async throws -> URL {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: url)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.noVideoTrack
        }
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        let hasAudio = !audioTracks.isEmpty
        lastExportCodec = nil
        var lastError: Error?
        // HEVC first, then H.264. For each codec, retry video-only once if
        // audio processing fails (spatial audio / undecodable audio). Any
        // runtime HEVC failure (writer setup, startWriting, append, finish or
        // post-validation) also falls through to H.264 with a fresh output dir.
        // Slow-motion exports are silent by design: audio is not resampled or
        // time-stretched, so only 1× attempts audio (with the video-only audio
        // failure retry kept for 1×).
        let audioAllowed = PlaybackSpeed.supportsAudio(rate: options.playbackRate)
        for codec in VideoExportCodecPolicy.candidates(hevcSupported: nil) {
            try Task.checkCancellation()
            let audioModes: [Bool] = (hasAudio && audioAllowed) ? [true, false] : [false]
            for includeAudio in audioModes {
                try Task.checkCancellation()
                do {
                    return try await exportInternal(
                        asset: asset, videoTrack: videoTrack, audioTrack: audioTracks.first,
                        options: options, timeline: timeline, hudSpec: hudSpec,
                        outputFileName: outputFileName, includeAudio: includeAudio,
                        codec: codec, availableCapacityBytes: availableCapacityBytes,
                        progress: progress
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch let error as StorageSpaceError {
                    // Free-space preflight is codec-independent: do not retry.
                    throw error
                } catch let error where StorageFailureClassifier.isOutOfSpace(error) {
                    // Writer/disk ENOSPC is codec-independent: propagate so the
                    // UI can show storage-full instead of retrying H.264/audio.
                    throw error
                } catch {
                    lastError = error
                }
            }
        }
        lastExportCodec = nil
        throw lastError ?? ExportError.writerFailed("no supported video codec")
    }

    /// Codec that produced the most recent successful export (`nil` before
    /// any export or after a failed export).
    public private(set) var lastExportCodec: VideoExportCodec?

    private struct VideoWriterSetup {
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor
        let codec: VideoExportCodec
    }

    /// Builds a writer for one codec. The caller (`export`) owns fallback:
    /// any setup/runtime failure retries the remaining codecs and audio modes
    /// with a fresh temporary output directory and URL.
    private static func makeVideoWriterSetup(
        outputURL: URL,
        targetWidth: Int,
        targetHeight: Int,
        estimatedFps: Double,
        baseBitrate: Int,
        codec: VideoExportCodec
    ) throws -> VideoWriterSetup {
        let targetBitrate = VideoExportCodecPolicy.targetBitrate(
            baseBitrateBps: baseBitrate, codec: codec
        )
        let settings = videoOutputSettings(
            codec: codec,
            width: targetWidth,
            height: targetHeight,
            bitrate: targetBitrate,
            fps: estimatedFps
        )
        do {
            let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = false
            // Preserve microsecond source timestamps in the output track.
            // The default timescale can quantize 240 fps samples enough to
            // fail the post-export PTS alignment check on valid files.
            input.mediaTimeScale = 1_000_000
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: targetWidth,
                    kCVPixelBufferHeightKey as String: targetHeight,
                ]
            )
            guard writer.canApply(outputSettings: settings, forMediaType: .video),
                  writer.canAdd(input) else {
                try? FileManager.default.removeItem(at: outputURL)
                throw ExportError.writerFailed("\(codec.rawValue): writer rejected settings")
            }
            writer.add(input)
            return VideoWriterSetup(writer: writer, input: input, adaptor: adaptor, codec: codec)
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
    }

    private static func videoOutputSettings(
        codec: VideoExportCodec,
        width: Int,
        height: Int,
        bitrate: Int,
        fps: Double
    ) -> [String: Any] {
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: bitrate,
            AVVideoExpectedSourceFrameRateKey: fps,
        ]
        let avCodec: AVVideoCodecType
        switch codec {
        case .hevc:
            avCodec = .hevc
        case .h264:
            avCodec = .h264
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        return [
            AVVideoCodecKey: avCodec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression,
        ]
    }

    private func exportInternal(
        asset: AVURLAsset,
        videoTrack: AVAssetTrack,
        audioTrack: AVAssetTrack?,
        options: VideoExportOptions,
        timeline: TrajectoryTimeline?,
        hudSpec: VideoHudSpec?,
        outputFileName: String,
        includeAudio: Bool,
        codec: VideoExportCodec,
        availableCapacityBytes: Int64? = nil,
        progress: @Sendable (Double) -> Void
    ) async throws -> URL {
        try Task.checkCancellation()
        let naturalSize = try await videoTrack.load(.naturalSize)
        let transform = try await videoTrack.load(.preferredTransform)
        let nominalFps = try await videoTrack.load(.nominalFrameRate)
        let duration = try await asset.load(.duration)
        let rotation = EncoderVideoTracker.rotationDegrees(transform: transform)
        let swapped = rotation == 90 || rotation == 270
        let presW = Int((swapped ? naturalSize.height : naturalSize.width).rounded())
        let presH = Int((swapped ? naturalSize.width : naturalSize.height).rounded())
        guard presW > 0, presH > 0 else { throw ExportError.unreadableVideo }

        let clip = options.clipRange
        let clipStartUs = clip?.startUs ?? 0
        guard let durationUs = Self.cmTimeMicros(duration) else {
            throw ExportError.unreadableVideo
        }
        let clipEndUs = clip?.endUs ?? durationUs
        let clipDurationUs = max(clipEndUs - clipStartUs, 1)
        let fpsEstimate = (nominalFps.isFinite && nominalFps > 0) ? Double(nominalFps) : 30.0
        let profile = VideoExportProfile.make(
            presentationWidth: presW, presentationHeight: presH, fps: fpsEstimate
        )
        let targetWidth = profile.targetWidth
        let targetHeight = profile.targetHeight
        let estimatedFps = Double(profile.effectiveFrameRate)
        let playbackRate = PlaybackSpeed.normalized(options.playbackRate)
        let outputFps = estimatedFps * playbackRate
        let outputClipDurationUs = PlaybackSpeed.outputDurationUs(
            sourceDurationUs: clipDurationUs, rate: playbackRate
        )
        let estimatedFrames = max(1.0, Double(clipDurationUs) / 1_000_000.0 * estimatedFps)
        do {
            try VideoExportValidator.validate(
                width: targetWidth, height: targetHeight,
                fps: outputFps, durationUs: outputClipDurationUs
            )
        } catch VideoExportValidationError.durationTooLong {
            throw ExportError.durationTooLong
        } catch {
            throw ExportError.invalidOptions("\(error)")
        }
        let bitrate = profile.targetVideoBitrate
        // Advisory preflight before creating any temp file: projected video
        // bitrate × output duration + AAC audio (when included). Unknown
        // capacity proceeds; writer/disk ENOSPC is still handled after failure.
        let projectedSeconds = Double(outputClipDurationUs) / 1_000_000.0
        let projectedVideoBytes = Int64((Double(bitrate) / 8.0 * projectedSeconds).rounded(.up))
        let allowAudioForPreflight = includeAudio && PlaybackSpeed.supportsAudio(rate: playbackRate)
        let projectedAudioBytes = allowAudioForPreflight
            ? Int64((128_000.0 / 8.0 * projectedSeconds).rounded(.up)) : 0
        try StorageSpacePreflight.requireSpace(
            requiredBytes: StorageSpacePreflight.saturatingAdd(projectedVideoBytes, projectedAudioBytes),
            availableBytes: availableCapacityBytes
        )

        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-export-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.removeItem(at: outputDirectory)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        // Every early exit before a validated result must remove the temp
        // export directory (previously setup/reader failures could leak it
        // until the 24 h launch sweep).
        var keepOutput = false
        defer { if !keepOutput { try? FileManager.default.removeItem(at: outputDirectory) } }
        let safeName = Self.sanitizedFileName(outputFileName)
        let outputURL = outputDirectory.appendingPathComponent(safeName)
        // Prefer HEVC when the writer accepts it; fall back to H.264 on any
        // writer/encoder rejection so sharing still succeeds on older devices.
        let videoSetup = try Self.makeVideoWriterSetup(
            outputURL: outputURL,
            targetWidth: targetWidth,
            targetHeight: targetHeight,
            estimatedFps: outputFps,
            baseBitrate: bitrate,
            codec: codec
        )
        let writer = videoSetup.writer
        let input = videoSetup.input
        let adaptor = videoSetup.adaptor

        let audioOutput: AVAssetReaderTrackOutput?
        let audioInput: AVAssetWriterInput?
        let allowAudio = includeAudio && PlaybackSpeed.supportsAudio(rate: playbackRate)
        if allowAudio, let audioTrack {
            let aInput = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 44_100.0,
                    AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 128_000,
                ]
            )
            aInput.expectsMediaDataInRealTime = false
            let aOutput = AVAssetReaderTrackOutput(
                track: audioTrack,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: 44_100.0,
                    AVNumberOfChannelsKey: 2,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false,
                ]
            )
            aOutput.alwaysCopiesSampleData = true
            if writer.canAdd(aInput) {
                writer.add(aInput)
                audioInput = aInput
                audioOutput = aOutput
            } else {
                audioInput = nil
                audioOutput = nil
            }
        } else {
            audioInput = nil
            audioOutput = nil
        }

        let reader = try AVAssetReader(asset: asset)
        if clipStartUs > 0 || options.clipRange != nil {
            let rangeStartUs = max(clipStartUs - 50_000, 0)
            let duration: CMTime = options.clipRange != nil
                ? CMTime(value: max(clipEndUs - rangeStartUs + 50_000, 100_000), timescale: 1_000_000)
                : .positiveInfinity
            reader.timeRange = CMTimeRange(
                start: CMTime(value: rangeStartUs, timescale: 1_000_000),
                duration: duration
            )
        }
        let output = AVAssetReaderTrackOutput(
            track: videoTrack,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
        )
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ExportError.invalidOptions("reader rejects BGRA output") }
        reader.add(output)
        if let audioOutput {
            guard reader.canAdd(audioOutput) else { throw ExportError.invalidOptions("reader rejects audio output") }
            reader.add(audioOutput)
        }
        guard reader.startReading() else {
            if writer.status == .writing || writer.status == .unknown { writer.cancelWriting() }
            throw ExportError.writerFailed("reader failed to start")
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            if writer.status == .writing { writer.cancelWriting() }
            throw Self.writerFailure("writer failed to start", writer: writer)
        }
        defer { if reader.status == .reading { reader.cancelReading() } }
        writer.startSession(atSourceTime: .zero)

        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let targetBounds = CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight)
        let cgOrientation: CGImagePropertyOrientation = {
            switch rotation {
            case 90: return .right
            case 180: return .down
            case 270: return .left
            default: return .up
            }
        }()
        let logo = AppResources.image(named: "ic_openjump_logo")
        let repStartsUs = hudSpec?.encoderReps.map(\.startPtsUs) ?? []
        let needsOverlay = options.showTrajectory || options.showLogo || options.showHud

        func cleanupPartial() {
            if writer.status == .writing || writer.status == .unknown { writer.cancelWriting() }
            reader.cancelReading()
            try? FileManager.default.removeItem(at: outputDirectory)
        }

        enum FrameStep {
            case skipped
            case wroteFrame
            case finished
        }

        var framesWritten = 0
        var sourceFrameTimesUs: [Int64] = []
        sourceFrameTimesUs.reserveCapacity(max(Int(estimatedFrames), 1))

        func encodeNextVideoFrame() throws -> FrameStep {
            try autoreleasepool {
                guard let sampleBuffer = output.copyNextSampleBuffer() else { return .finished }
                guard let sourceBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return .skipped }
                guard let sourcePtsUs = Self.cmTimeMicros(CMSampleBufferGetPresentationTimeStamp(sampleBuffer)) else { return .skipped }
                if sourcePtsUs < clipStartUs { return .skipped }
                if sourcePtsUs >= clipEndUs { return .finished }
                guard let pool = adaptor.pixelBufferPool else { return .skipped }
                var targetBuffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &targetBuffer) == kCVReturnSuccess,
                      let targetBuffer else { return .skipped }

                // Direct GPU orientation + scale into the target CVPixelBuffer.
                var ciImage = CIImage(cvPixelBuffer: sourceBuffer).oriented(cgOrientation)
                let extent = ciImage.extent
                if extent.width > 0 && extent.height > 0 {
                    let sx = targetBounds.width / extent.width
                    let sy = targetBounds.height / extent.height
                    if extent.origin != .zero {
                        ciImage = ciImage.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
                    }
                    if abs(sx - 1.0) > 1e-4 || abs(sy - 1.0) > 1e-4 {
                        ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
                    }
                }
                ciContext.render(ciImage, to: targetBuffer, bounds: targetBounds, colorSpace: colorSpace)

                if needsOverlay {
                    CVPixelBufferLockBaseAddress(targetBuffer, [])
                    if let context = CGContext(
                        data: CVPixelBufferGetBaseAddress(targetBuffer),
                        width: targetWidth, height: targetHeight,
                        bitsPerComponent: 8,
                        bytesPerRow: CVPixelBufferGetBytesPerRow(targetBuffer),
                        space: colorSpace,
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                            | CGBitmapInfo.byteOrder32Little.rawValue
                    ) {
                        // Flip to top-down UIKit coordinates so the shared
                        // renderer (and preview) draw identically.
                        context.saveGState()
                        context.translateBy(x: 0, y: CGFloat(targetHeight))
                        context.scaleBy(x: 1, y: -1)
                        UIGraphicsPushContext(context)
                        let frameState = hudSpec.map {
                            VideoHudResolver.frameState(spec: $0, atSourcePtsUs: sourcePtsUs)
                        }
                        if let hudSpec, let frameState {
                            VideoHudRenderer.drawOverlays(
                                videoWidth: targetWidth,
                                videoHeight: targetHeight,
                                presentationSize: CGSize(width: presW, height: presH),
                                spec: hudSpec,
                                frameState: frameState,
                                options: options,
                                logo: logo,
                                timeline: timeline,
                                sourcePtsUs: sourcePtsUs,
                                clipStartUs: clipStartUs,
                                repStartsUs: repStartsUs,
                                colorblind: options.colorblindMode
                            )
                        } else {
                            // Trajectory-only export (no HUD spec): keep the
                            // shared renderer path with HUD/logo disabled.
                            var overlayOptions = options
                            overlayOptions.showHud = false
                            overlayOptions.showLogo = false
                            let emptySpec = VideoHudSpec(title: "", primaryLabel: "", primaryValue: "")
                            let emptyState = VideoHudFrameState(
                                statusBadge: nil, statusTone: .neutral,
                                primaryLabel: "", primaryValue: "",
                                activeRepNumber: nil, totalReps: 0, liveDetail: nil
                            )
                            VideoHudRenderer.drawOverlays(
                                videoWidth: targetWidth, videoHeight: targetHeight,
                                presentationSize: CGSize(width: presW, height: presH),
                                spec: emptySpec, frameState: emptyState,
                                options: overlayOptions, logo: nil,
                                timeline: timeline, sourcePtsUs: sourcePtsUs,
                                clipStartUs: clipStartUs, repStartsUs: repStartsUs,
                                colorblind: options.colorblindMode
                            )
                        }
                        UIGraphicsPopContext()
                        context.restoreGState()
                    }
                    CVPixelBufferUnlockBaseAddress(targetBuffer, [])
                }

                let relativeUs = sourcePtsUs - clipStartUs
                let outputRelativeUs = PlaybackSpeed.outputUs(
                    sourceRelativeUs: relativeUs, rate: playbackRate
                )
                let time = CMTime(value: outputRelativeUs, timescale: 1_000_000)
                guard adaptor.append(targetBuffer, withPresentationTime: time) else {
                    throw Self.writerFailure("pixel buffer append failed", writer: writer)
                }
                sourceFrameTimesUs.append(sourcePtsUs)
                return .wroteFrame
            }
        }

        func appendNextAudioBuffer() throws -> FrameStep {
            guard let audioOutput, let audioInput else { return .finished }
            var wroteAny = false
            while audioInput.isReadyForMoreMediaData {
                try Task.checkCancellation()
                guard let sample = audioOutput.copyNextSampleBuffer() else { return wroteAny ? .wroteFrame : .finished }
                let ptsUs = Self.cmTimeMicros(CMSampleBufferGetPresentationTimeStamp(sample)) ?? 0
                if ptsUs >= clipEndUs { return wroteAny ? .wroteFrame : .finished }
                let durationUs = Self.cmTimeMicros(CMSampleBufferGetOutputDuration(sample)) ?? 0
                if ptsUs + durationUs <= clipStartUs { continue }
                guard let rebased = Self.rebaseAudioSample(sample, clipStartUs: clipStartUs) else { continue }
                guard audioInput.append(rebased) else {
                    throw Self.writerFailure("audio append failed", writer: writer)
                }
                wroteAny = true
                if !audioInput.isReadyForMoreMediaData { break }
            }
            return wroteAny ? .wroteFrame : .skipped
        }

        do {
            var videoDone = false
            var audioDone = (audioOutput == nil)
            while !videoDone || !audioDone {
                try Task.checkCancellation()
                if writer.status == .failed || writer.status == .cancelled {
                    throw Self.writerFailure(writer.error?.localizedDescription ?? "writer failed", writer: writer)
                }
                if reader.status == .failed {
                    throw ExportError.unreadableVideo
                }
                var didWork = false
                if !videoDone, input.isReadyForMoreMediaData {
                    switch try encodeNextVideoFrame() {
                    case .skipped:
                        didWork = true
                    case .wroteFrame:
                        didWork = true
                        framesWritten += 1
                        progress(min(Double(framesWritten) / estimatedFrames, 1.0))
                    case .finished:
                        videoDone = true
                        input.markAsFinished()
                        didWork = true
                    }
                }
                if !audioDone, let audioInput, audioInput.isReadyForMoreMediaData {
                    switch try appendNextAudioBuffer() {
                    case .skipped:
                        break
                    case .wroteFrame:
                        didWork = true
                    case .finished:
                        audioDone = true
                        audioInput.markAsFinished()
                        didWork = true
                    }
                }
                if !didWork {
                    try await Task.sleep(nanoseconds: 1_000_000)
                }
            }
            guard writer.status == .writing else {
                throw Self.writerFailure(writer.error?.localizedDescription ?? "writer failed", writer: writer)
            }
            if !videoDone { input.markAsFinished() }
            if let audioInput, !audioDone { audioInput.markAsFinished() }
        } catch {
            cleanupPartial()
            throw error
        }

        guard writer.status == .writing else {
            cleanupPartial()
            throw Self.writerFailure(writer.error?.localizedDescription ?? "writer failed", writer: writer)
        }
        await writer.finishWriting()
        if Task.isCancelled {
            cleanupPartial()
            throw CancellationError()
        }
        if writer.status == .failed {
            cleanupPartial()
            throw Self.writerFailure(writer.error?.localizedDescription ?? "unknown", writer: writer)
        }
        guard framesWritten > 0 else {
            cleanupPartial()
            throw ExportError.writerFailed("no frames written")
        }
        do {
            // Slow motion changes only output PTS; compare the file against
            // the expected stretched timestamps so post-validation still
            // catches dropped/duplicated frames and A/V-less duration drift.
            let isSlowMotion = abs(playbackRate - 1.0) > 1e-9
            let validationTimes: [Int64]
            let validationClipStartUs: Int64
            if isSlowMotion {
                validationTimes = sourceFrameTimesUs.map {
                    PlaybackSpeed.outputUs(sourceRelativeUs: $0 - clipStartUs, rate: playbackRate)
                }
                validationClipStartUs = 0
            } else {
                validationTimes = sourceFrameTimesUs
                validationClipStartUs = clipStartUs
            }
            try await Self.validateExportedFile(
                outputURL: outputURL,
                sourceFrameTimesUs: validationTimes,
                clipStartUs: validationClipStartUs,
                targetWidth: targetWidth,
                targetHeight: targetHeight,
                estimatedFps: isSlowMotion ? outputFps : estimatedFps,
                // Only real clips use the strict origin/clip validator. A
                // non-clip slow-motion export keeps the 1× non-clip semantics
                // (validate handles preserved or zero-anchored first PTS).
                isClip: clip != nil
            )
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: outputDirectory)
            throw CancellationError()
        } catch {
            try? FileManager.default.removeItem(at: outputDirectory)
            throw ExportError.postValidationFailed("\(error)")
        }
        if Task.isCancelled {
            try? FileManager.default.removeItem(at: outputDirectory)
            throw CancellationError()
        }
        progress(1.0)
        lastExportCodec = codec
        keepOutput = true
        return outputURL
    }

    /// Prefer the underlying OS error when the writer failed for lack of space
    /// so `StorageFailureClassifier` can map it; otherwise keep the stable
    /// writerFailed message used by existing UI/tests.
    private static func writerFailure(_ message: String, writer: AVAssetWriter) -> Error {
        if let underlying = writer.error, StorageFailureClassifier.isOutOfSpace(underlying) {
            return underlying
        }
        return ExportError.writerFailed(message)
    }

    private static func sanitizedFileName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "openjump_export.mp4" : trimmed
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let safe = base.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let name = String(safe)
        return name.lowercased().hasSuffix(".mp4") ? name : "\(name).mp4"
    }

    /// Copies an audio sample buffer with presentation timestamps rebased to
    /// the clip start. Buffers crossing the clip start are clamped to zero.
    private static func rebaseAudioSample(_ sample: CMSampleBuffer, clipStartUs: Int64) -> CMSampleBuffer? {
        var entryCount = 0
        let countStatus = CMSampleBufferGetSampleTimingInfoArray(
            sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &entryCount
        )
        guard countStatus == noErr, entryCount > 0 else { return nil }
        var timings = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: entryCount)
        let infoStatus = CMSampleBufferGetSampleTimingInfoArray(
            sample, entryCount: entryCount, arrayToFill: &timings, entriesNeededOut: &entryCount
        )
        guard infoStatus == noErr else { return nil }
        let offset = CMTime(value: clipStartUs, timescale: 1_000_000)
        for index in 0..<timings.count {
            if timings[index].presentationTimeStamp.isValid,
               !timings[index].presentationTimeStamp.isIndefinite {
                let shifted = CMTimeSubtract(timings[index].presentationTimeStamp, offset)
                timings[index].presentationTimeStamp = CMTimeCompare(shifted, .zero) < 0 ? .zero : shifted
            }
            if timings[index].decodeTimeStamp.isValid,
               !timings[index].decodeTimeStamp.isIndefinite {
                let shifted = CMTimeSubtract(timings[index].decodeTimeStamp, offset)
                timings[index].decodeTimeStamp = CMTimeCompare(shifted, .zero) < 0 ? .zero : shifted
            }
        }
        var output: CMSampleBuffer?
        let createStatus = timings.withUnsafeBufferPointer { pointer in
            CMSampleBufferCreateCopyWithNewTiming(
                allocator: nil,
                sampleBuffer: sample,
                sampleTimingEntryCount: entryCount,
                sampleTimingArray: pointer.baseAddress!,
                sampleBufferOut: &output
            )
        }
        return createStatus == noErr ? output : nil
    }

    /// Re-opens the actual encoded file and checks frame count, PTS alignment,
    /// duration and presentation geometry. This turns a successful writer
    /// call into a validated artifact and removes a partial/misaligned file.
    private static func validateExportedFile(
        outputURL: URL,
        sourceFrameTimesUs: [Int64],
        clipStartUs: Int64,
        targetWidth: Int,
        targetHeight: Int,
        estimatedFps: Double,
        isClip: Bool
    ) async throws {
        guard !sourceFrameTimesUs.isEmpty else {
            throw ExportError.writerFailed("no source timestamps captured")
        }
        let stepUs: Int64
        if sourceFrameTimesUs.count >= 2 {
            let sortedDeltas = zip(sourceFrameTimesUs.dropFirst(), sourceFrameTimesUs)
                .map { max($0.0 - $0.1, 0) }
                .sorted()
            stepUs = max(sortedDeltas[sortedDeltas.count / 2], 1)
        } else {
            stepUs = max(Int64((1_000_000.0 / max(estimatedFps, 1)).rounded()), 1)
        }
        let sourceDurationUs = sourceFrameTimesUs.last! + stepUs
        // The planned output geometry is the validation reference; the frame
        // timestamps come from the actual source samples read by AVAssetReader.
        let sourceIndex = try VideoFrameIndex(
            frameTimesUs: sourceFrameTimesUs,
            durationUs: sourceDurationUs,
            width: targetWidth, height: targetHeight,
            rotationDegrees: 0,
            nominalFrameRate: estimatedFps,
            averageBitrate: nil
        )
        guard let outputIndex = try await inspectedFrameIndex(url: outputURL) else {
            throw ExportError.postValidationFailed("unable to inspect exported video")
        }
        // AVAssetWriter may still quantize to the encoder track timescale;
        // 2 ms remains less than one 240 fps frame, so dropped frames are
        // caught while valid hardware timestamp rounding is tolerated.
        let tolerance = max(VideoExportPostValidator.studioPtsToleranceUs(source: sourceIndex), 2_000)
        if isClip {
            _ = try VideoExportPostValidator.validateClip(
                source: sourceIndex, output: outputIndex,
                expectedFrameCount: sourceIndex.frameCount,
                ptsToleranceUs: tolerance,
                expectedFirstPtsUs: sourceFrameTimesUs[0] - clipStartUs
            )
        } else {
            _ = try VideoExportPostValidator.validate(
                source: sourceIndex, output: outputIndex,
                ptsToleranceUs: tolerance
            )
        }
    }

    /// Fast ISO-BMFF path for our own MP4, with an `AVAssetReader` fallback
    /// for containers the parser intentionally declines. Cancellation is
    /// checked during header parsing and the sample scan; callers clean up on
    /// `CancellationError`.
    private static func inspectedFrameIndex(url: URL) async throws -> VideoFrameIndex? {
        try Task.checkCancellation()
        do {
            if let fast = try Mp4FastFrameIndexer.index(fileURL: url, cancellationCheck: {
                try Task.checkCancellation()
            }), fast.frameCount > 0 {
                return fast
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Unsupported layout or over-limit fast index: fall through to the
            // reader scan so the post-validator can make the final decision.
        }
        let asset = AVURLAsset(url: url)
        try Task.checkCancellation()
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else {
            try Task.checkCancellation()
            return nil
        }
        try Task.checkCancellation()
        let naturalSize = (try? await track.load(.naturalSize)) ?? .zero
        let transform = (try? await track.load(.preferredTransform)) ?? .identity
        let nominalFps = (try? await track.load(.nominalFrameRate)) ?? 30
        let duration = (try? await asset.load(.duration)) ?? .zero
        try Task.checkCancellation()
        let rotation = EncoderVideoTracker.rotationDegrees(transform: transform)
        let mimeType = await Self.videoMimeType(for: track)
        try Task.checkCancellation()
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            return nil
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var times: [Int64] = []
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            let count = CMSampleBufferGetNumSamples(sample)
            if count > 0 {
                for index in 0..<count {
                    var timing = CMSampleTimingInfo()
                    if CMSampleBufferGetSampleTimingInfo(sample, at: index, timingInfoOut: &timing) == noErr,
                       let pts = cmTimeMicros(timing.presentationTimeStamp) {
                        times.append(pts)
                    }
                }
            }
        }
        guard reader.status == .completed, !times.isEmpty else { return nil }
        let sortedTimes = Array(Set(times)).sorted()
        guard !sortedTimes.isEmpty else { return nil }
        let durationUs = cmTimeMicros(duration) ?? (sortedTimes.last! + 1)
        let fps = (nominalFps.isFinite && nominalFps > 0) ? Double(nominalFps) : nil
        return try? VideoFrameIndex(
            frameTimesUs: sortedTimes,
            durationUs: max(durationUs, sortedTimes.last! + 1),
            width: Int(naturalSize.width.rounded()),
            height: Int(naturalSize.height.rounded()),
            rotationDegrees: rotation,
            mimeType: mimeType,
            nominalFrameRate: fps
        )
    }

    /// Derives the container MIME type from the actual video track format
    /// description instead of assuming H.264 (HEVC exports use hvc1/hev1).
    private static func videoMimeType(for track: AVAssetTrack) async -> String {
        let descriptions = (try? await track.load(.formatDescriptions)) ?? []
        for description in descriptions {
            switch CMFormatDescriptionGetMediaSubType(description) {
            case kCMVideoCodecType_HEVC:
                return "video/hevc"
            case kCMVideoCodecType_H264:
                return "video/avc"
            default:
                continue
            }
        }
        return "video/avc"
    }

    private static func cmTimeMicros(_ time: CMTime) -> Int64? {
        guard time.isValid, !time.isIndefinite, time.isNumeric else { return nil }
        return CMTimeConvertScale(time, timescale: 1_000_000, method: .default).value
    }
}
#endif
