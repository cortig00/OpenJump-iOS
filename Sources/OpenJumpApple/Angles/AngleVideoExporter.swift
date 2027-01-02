#if os(iOS)
import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import OpenJumpCore
import UIKit

/// Keyframe payload carrying measured angles to burn in during pause/hold frames.
struct AngleVideoExportKeyframePayload: Sendable {
    let frameIndex: Int
    let sourcePtsUs: Int64
    let angles: [OpenJumpCore.Angle]
    let sourceWidth: Int
    let sourceHeight: Int
}

struct AngleVideoExportConfig: Sendable {
    let playbackRate: Double
    let holdDurationUs: Int64
    let clipStartUs: Int64?
    let clipEndUs: Int64?
    let formula: AngleReadingFormula
    let referenceOverlay: AngleReferenceOverlay?
    let tracks: [AnglePointTrack]
    let trailMode: AngleTrailMode
    let showLogo: Bool
    let locale: Locale
    let outputFileName: String

    init(
        playbackRate: Double,
        holdDurationUs: Int64,
        clipStartUs: Int64?,
        clipEndUs: Int64?,
        formula: AngleReadingFormula,
        referenceOverlay: AngleReferenceOverlay?,
        tracks: [AnglePointTrack] = [],
        trailMode: AngleTrailMode = .tail,
        showLogo: Bool,
        locale: Locale,
        outputFileName: String
    ) {
        self.playbackRate = playbackRate
        self.holdDurationUs = holdDurationUs
        self.clipStartUs = clipStartUs
        self.clipEndUs = clipEndUs
        self.formula = formula
        self.referenceOverlay = referenceOverlay
        self.tracks = tracks
        self.trailMode = trailMode
        self.showLogo = showLogo
        self.locale = locale
        self.outputFileName = outputFileName
    }
}

/// Offline AVAssetReader → CoreGraphics overlay compositing → AVAssetWriter
/// exporter that inserts automatic pause/hold frames at annotated keyframes.
actor AngleVideoExporter {
    enum ExportError: Error, Equatable {
        case unreadableVideo
        case noVideoTrack
        case noFramesScheduled
        case writerFailed(String)
        case invalidOptions(String)
    }

    func export(
        url: URL,
        sourceFrameTimesUs: [Int64],
        keyframes: [AngleVideoExportKeyframePayload],
        config: AngleVideoExportConfig,
        availableCapacityBytes: Int64? = nil,
        progress: @Sendable (Double) -> Void = { _ in }
    ) async throws -> URL {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: url)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.noVideoTrack
        }
        var lastError: Error?
        for codec in VideoExportCodecPolicy.candidates(hevcSupported: nil) {
            try Task.checkCancellation()
            do {
                return try await exportInternal(
                    asset: asset,
                    videoTrack: videoTrack,
                    sourceFrameTimesUs: sourceFrameTimesUs,
                    keyframes: keyframes,
                    config: config,
                    codec: codec,
                    availableCapacityBytes: availableCapacityBytes,
                    progress: progress
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as StorageSpaceError {
                throw error
            } catch let error where StorageFailureClassifier.isOutOfSpace(error) {
                throw error
            } catch {
                lastError = error
            }
        }
        throw lastError ?? ExportError.writerFailed("no supported video codec")
    }

    private func exportInternal(
        asset: AVURLAsset,
        videoTrack: AVAssetTrack,
        sourceFrameTimesUs: [Int64],
        keyframes: [AngleVideoExportKeyframePayload],
        config: AngleVideoExportConfig,
        codec: VideoExportCodec,
        availableCapacityBytes: Int64?,
        progress: @Sendable (Double) -> Void
    ) async throws -> URL {
        let naturalSize = try await videoTrack.load(.naturalSize)
        let transform = try await videoTrack.load(.preferredTransform)
        let nominalFps = try await videoTrack.load(.nominalFrameRate)
        let rotation = EncoderVideoTracker.rotationDegrees(transform: transform)
        let swapped = rotation == 90 || rotation == 270
        let presW = Int((swapped ? naturalSize.height : naturalSize.width).rounded())
        let presH = Int((swapped ? naturalSize.width : naturalSize.height).rounded())
        guard presW > 0, presH > 0 else { throw ExportError.unreadableVideo }

        let scheduleKeyframes = keyframes.map {
            AngleExportKeyframe(
                frameIndex: $0.frameIndex,
                sourcePtsUs: $0.sourcePtsUs,
                holdDurationUs: config.holdDurationUs
            )
        }
        let fpsEstimate = (nominalFps.isFinite && nominalFps > 0) ? Double(nominalFps) : 30.0
        let holdFps = min(30.0, max(15.0, fpsEstimate))
        let schedule = AngleVideoExportSchedule.build(
            sourceFrameTimesUs: sourceFrameTimesUs,
            keyframes: scheduleKeyframes,
            playbackRate: config.playbackRate,
            clipStartUs: config.clipStartUs,
            clipEndUs: config.clipEndUs,
            holdFps: holdFps
        )
        guard !schedule.frames.isEmpty else { throw ExportError.noFramesScheduled }

        let profile = VideoExportProfile.make(
            presentationWidth: presW,
            presentationHeight: presH,
            fps: fpsEstimate
        )
        let targetWidth = profile.targetWidth
        let targetHeight = profile.targetHeight
        let playbackRate = PlaybackSpeed.normalized(config.playbackRate)
        let outputFps = max(1.0, Double(profile.effectiveFrameRate) * playbackRate)

        do {
            try VideoExportValidator.validate(
                width: targetWidth,
                height: targetHeight,
                fps: outputFps,
                durationUs: schedule.totalOutputDurationUs
            )
        } catch {
            throw ExportError.invalidOptions("\(error)")
        }

        let targetBitrate = VideoExportCodecPolicy.targetBitrate(
            baseBitrateBps: profile.targetVideoBitrate,
            codec: codec
        )
        let projectedBytes = Int64(
            (Double(targetBitrate) / 8.0 * Double(schedule.totalOutputDurationUs) / 1_000_000.0).rounded(.up)
        )
        try StorageSpacePreflight.requireSpace(
            requiredBytes: projectedBytes,
            availableBytes: availableCapacityBytes
        )

        let outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        var keepOutput = false
        defer { if !keepOutput { try? FileManager.default.removeItem(at: outputDirectory) } }

        let safeName = sanitizedFileName(config.outputFileName)
        let outputURL = outputDirectory.appendingPathComponent(safeName)

        let avCodec: AVVideoCodecType = codec == .hevc ? .hevc : .h264
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: targetBitrate,
            AVVideoExpectedSourceFrameRateKey: outputFps,
        ]
        if codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: avCodec,
            AVVideoWidthKey: targetWidth,
            AVVideoHeightKey: targetHeight,
            AVVideoCompressionPropertiesKey: compression,
        ]

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false
        input.mediaTimeScale = 1_000_000
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: targetWidth,
                kCVPixelBufferHeightKey as String: targetHeight,
            ]
        )
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video),
              writer.canAdd(input) else {
            throw ExportError.writerFailed("\(codec.rawValue): writer rejected settings")
        }
        writer.add(input)

        let reader = try AVAssetReader(asset: asset)
        if config.clipStartUs != nil || config.clipEndUs != nil {
            let rangeStartUs = max((config.clipStartUs ?? 0) - 50_000, 0)
            let duration: CMTime = config.clipEndUs.map {
                CMTime(value: max($0 - rangeStartUs + 50_000, 100_000), timescale: 1_000_000)
            } ?? .positiveInfinity
            reader.timeRange = CMTimeRange(
                start: CMTime(value: rangeStartUs, timescale: 1_000_000),
                duration: duration
            )
        }
        let output = AVAssetReaderTrackOutput(
            track: videoTrack,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            ]
        )
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw ExportError.invalidOptions("reader rejects BGRA output")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw ExportError.writerFailed("reader failed to start")
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw ExportError.writerFailed("writer failed to start")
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

        // Group scheduled output timestamps by source frame PTS (exact order).
        var outputsBySourceIndex: [Int: [AngleExportOutputFrame]] = [:]
        for item in schedule.frames {
            outputsBySourceIndex[item.sourceFrameIndex, default: []].append(item)
        }
        let orderedSourceIndices = Array(outputsBySourceIndex.keys).sorted()
        let totalOutputFrames = Double(max(1, schedule.frames.count))
        var writtenCount = 0
        var sourceIndexCursor = 0
        let minPtsUs = config.clipStartUs ?? (sourceFrameTimesUs.first ?? 0)
        let maxPtsUs = config.clipEndUs ?? (sourceFrameTimesUs.last ?? Int64.max)

        func waitUntilReady() async throws {
            var yielded = false
            while !input.isReadyForMoreMediaData {
                try Task.checkCancellation()
                guard writer.status == .writing else {
                    throw Self.writerFailure(writer.error?.localizedDescription ?? "writer status \(writer.status.rawValue)", writer: writer)
                }
                if !yielded {
                    yielded = true
                    await Task.yield()
                } else {
                    try await Task.sleep(nanoseconds: 1_000_000)
                }
            }
        }

        func nextScheduledRender() -> (buffer: CVPixelBuffer, slots: [AngleExportOutputFrame])? {
            autoreleasepool {
                while let sampleBuffer = output.copyNextSampleBuffer() {
                    guard let sourceBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
                          let ptsUs = Self.cmTimeMicros(CMSampleBufferGetPresentationTimeStamp(sampleBuffer)) else {
                        continue
                    }
                    if ptsUs < minPtsUs - 1_500 { continue }
                    if ptsUs > maxPtsUs + 1_500 { return nil }

                    while sourceIndexCursor < orderedSourceIndices.count,
                          sourceFrameTimesUs.indices.contains(orderedSourceIndices[sourceIndexCursor]),
                          sourceFrameTimesUs[orderedSourceIndices[sourceIndexCursor]] < ptsUs - 1_500 {
                        sourceIndexCursor += 1
                    }
                    guard sourceIndexCursor < orderedSourceIndices.count else { return nil }
                    let idx = orderedSourceIndices[sourceIndexCursor]
                    if sourceFrameTimesUs.indices.contains(idx), sourceFrameTimesUs[idx] > ptsUs + 1_500 {
                        continue
                    }
                    guard let scheduledSlots = outputsBySourceIndex[idx] else { continue }
                    sourceIndexCursor += 1

                    let matchedKeyframe: AngleVideoExportKeyframePayload? = scheduledSlots.first?.keyframeIndex.flatMap {
                        keyframes.indices.contains($0) ? keyframes[$0] : nil
                    }

                    guard let rendered = renderBuffer(from: sourceBuffer, keyframe: matchedKeyframe, sourcePtsUs: ptsUs) else {
                        continue
                    }
                    return (rendered, scheduledSlots)
                }
                return nil
            }
        }

        func renderBuffer(
            from sourceBuffer: CVPixelBuffer,
            keyframe: AngleVideoExportKeyframePayload?,
            sourcePtsUs: Int64
        ) -> CVPixelBuffer? {
            guard let pool = adaptor.pixelBufferPool else { return nil }
            var targetBuffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &targetBuffer) == kCVReturnSuccess,
                  let targetBuffer else { return nil }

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

            CVPixelBufferLockBaseAddress(targetBuffer, [])
            if let cg = CGContext(
                data: CVPixelBufferGetBaseAddress(targetBuffer),
                width: targetWidth,
                height: targetHeight,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(targetBuffer),
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue
            ) {
                cg.saveGState()
                cg.translateBy(x: 0, y: CGFloat(targetHeight))
                cg.scaleBy(x: 1, y: -1)

                if let overlay = config.referenceOverlay, overlay.isActive {
                    AngleReferenceOverlayDrawing.draw(cgContext: cg, rect: targetBounds, overlay: overlay)
                }

                if !config.tracks.isEmpty {
                    AngleTrackDrawing.draw(
                        cgContext: cg,
                        rect: targetBounds,
                        tracks: config.tracks,
                        currentPtsUs: sourcePtsUs,
                        mode: config.trailMode
                    )
                }

                // Precompute timestamp and brand badge rects so angle pills avoid them.
                let originUs = sourceFrameTimesUs.first ?? 0
                let relSec = Double(max(0, sourcePtsUs - originUs)) / 1_000_000.0
                let tsText = relSec.formatted(.number.precision(.fractionLength(3)).locale(config.locale)) + " s"
                let scale = max(1.0, min(targetBounds.width, targetBounds.height) / 540.0)
                let tsFont = UIFont.monospacedDigitSystemFont(ofSize: 13 * scale, weight: .semibold)
                let tsAttr = NSAttributedString(string: tsText, attributes: [
                    .font: tsFont,
                    .foregroundColor: UIColor.white,
                ])
                UIGraphicsPushContext(cg)
                let tsBounds = tsAttr.boundingRect(
                    with: CGSize(width: targetBounds.width * 0.4, height: 60 * scale),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
                let tsPadX = 8 * scale
                let tsPadY = 4 * scale
                let tsPill = CGRect(
                    x: targetBounds.maxX - tsBounds.width - tsPadX * 2 - 12 * scale,
                    y: 12 * scale,
                    width: tsBounds.width + tsPadX * 2,
                    height: tsBounds.height + tsPadY * 2
                )

                var avoidRects: [CGRect] = [tsPill]
                let brandText = "OpenJump"
                let brandFont = UIFont.systemFont(ofSize: 12.5 * scale, weight: .bold)
                let brandAttr = NSAttributedString(string: brandText, attributes: [
                    .font: brandFont,
                    .foregroundColor: UIColor.white,
                ])
                let brandSize = brandAttr.size()
                let logoSide = max(20 * scale, min(targetBounds.width, targetBounds.height) * 0.042)
                let logoPadX = 9 * scale
                let logoPadY = 5 * scale
                let logoGap = 6 * scale
                let logoPillW = logoPadX * 2 + logoSide + logoGap + brandSize.width
                let logoPillH = max(logoSide, brandSize.height) + logoPadY * 2
                let logoPill = CGRect(
                    x: 12 * scale,
                    y: targetBounds.maxY - logoPillH - 12 * scale,
                    width: logoPillW,
                    height: logoPillH
                )
                if config.showLogo {
                    avoidRects.append(logoPill)
                }
                UIGraphicsPopContext()

                if let keyframe {
                    AngleReferenceOverlayDrawing.drawAngles(
                        cgContext: cg,
                        angles: keyframe.angles,
                        sourceSize: CGSize(width: keyframe.sourceWidth, height: keyframe.sourceHeight),
                        targetRect: targetBounds,
                        formula: config.formula,
                        darkPill: true,
                        locale: config.locale,
                        avoidRects: avoidRects
                    )
                }

                UIGraphicsPushContext(cg)
                cg.setFillColor(UIColor.black.withAlphaComponent(0.65).cgColor)
                cg.addPath(UIBezierPath(roundedRect: tsPill, cornerRadius: 7 * scale).cgPath)
                cg.fillPath()
                tsAttr.draw(in: CGRect(x: tsPill.minX + tsPadX, y: tsPill.minY + tsPadY, width: tsBounds.width, height: tsBounds.height))

                if config.showLogo {
                    let pillPath = UIBezierPath(roundedRect: logoPill, cornerRadius: logoPill.height / 2)
                    cg.setFillColor(UIColor.black.withAlphaComponent(0.62).cgColor)
                    cg.addPath(pillPath.cgPath)
                    cg.fillPath()
                    cg.setStrokeColor(UIColor.white.withAlphaComponent(0.18).cgColor)
                    cg.setLineWidth(max(scale, 1))
                    cg.addPath(pillPath.cgPath)
                    cg.strokePath()
                    drawOpenJumpBrandLogo(
                        in: cg,
                        x: logoPill.minX + logoPadX,
                        y: logoPill.midY - logoSide / 2,
                        side: logoSide
                    )
                    brandAttr.draw(at: CGPoint(
                        x: logoPill.minX + logoPadX + logoSide + logoGap,
                        y: logoPill.midY - brandSize.height / 2
                    ))
                }
                UIGraphicsPopContext()

                cg.restoreGState()
            }
            CVPixelBufferUnlockBaseAddress(targetBuffer, [])
            return targetBuffer
        }

        do {
            while let item = nextScheduledRender() {
                try Task.checkCancellation()
                for slot in item.slots {
                    try await waitUntilReady()
                    let cmTime = CMTime(value: slot.outputPtsUs, timescale: 1_000_000)
                    guard adaptor.append(item.buffer, withPresentationTime: cmTime) else {
                        throw Self.writerFailure(writer.error?.localizedDescription ?? "append failed", writer: writer)
                    }
                    writtenCount += 1
                    progress(min(Double(writtenCount) / totalOutputFrames, 1.0))
                }
            }
            guard writer.status == .writing else {
                throw Self.writerFailure(writer.error?.localizedDescription ?? "writer status \(writer.status.rawValue)", writer: writer)
            }
            input.markAsFinished()
        } catch {
            if writer.status == .writing || writer.status == .unknown { writer.cancelWriting() }
            reader.cancelReading()
            throw error
        }

        guard writer.status == .writing else {
            if writer.status == .unknown { writer.cancelWriting() }
            reader.cancelReading()
            throw Self.writerFailure(writer.error?.localizedDescription ?? "writer status \(writer.status.rawValue)", writer: writer)
        }
        await writer.finishWriting()
        if Task.isCancelled { throw CancellationError() }
        guard writer.status == .completed, writtenCount > 0 else {
            throw Self.writerFailure(writer.error?.localizedDescription ?? "writer incomplete", writer: writer)
        }
        progress(1.0)
        keepOutput = true
        return outputURL
    }

    private func sanitizedFileName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "openjump_angles.mp4" : trimmed
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let safe = String(base.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return safe.lowercased().hasSuffix(".mp4") ? safe : "\(safe).mp4"
    }

    private static func writerFailure(_ message: String, writer: AVAssetWriter) -> Error {
        if let underlying = writer.error, StorageFailureClassifier.isOutOfSpace(underlying) {
            return underlying
        }
        return ExportError.writerFailed(message)
    }

    private static func cmTimeMicros(_ time: CMTime) -> Int64? {
        guard time.isValid, !time.isIndefinite, time.isNumeric else { return nil }
        return CMTimeConvertScale(time, timescale: 1_000_000, method: .default).value
    }
}
#endif
