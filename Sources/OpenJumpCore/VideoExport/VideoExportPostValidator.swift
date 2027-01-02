import Foundation

/// Errors that mean an encoded export does not satisfy the compatible video
/// contract. The iOS variant validates H.264 or HEVC exports produced by the
/// native AVAssetWriter pipeline (callers may restrict accepted MIME types) and
/// mirrors Android's frame/PTS, duration and geometry checks.
public enum VideoExportPostValidationError: Error, Equatable, Sendable {
    case invalidTolerance
    case unsupportedCodec(String?)
    case invalidGeometry
    case frameCountChanged(expected: Int, actual: Int)
    case aspectChanged(expectedWidth: Int, expectedHeight: Int, outputWidth: Int, outputHeight: Int)
    case upscaled(expectedWidth: Int, expectedHeight: Int, outputWidth: Int, outputHeight: Int)
    case overDownscaled(expectedWidth: Int, expectedHeight: Int, outputWidth: Int, outputHeight: Int)
    case ptsDrift(frame: Int, driftUs: Int64)
    case durationChanged(expectedUs: Int64, actualUs: Int64, driftUs: Int64)
    case invalidClipFrameCount(Int)
    case clipLostFrames(expected: Int, actual: Int)
    case clipNotAtOrigin(Int64)
}

/// Summary returned only after the exported MP4 satisfies the contract.
public struct VideoExportPostValidation: Equatable, Sendable {
    public let frameCount: Int
    public let maxPtsDriftUs: Int64
    public let durationDriftUs: Int64
    public let presentationGeometry: VideoPresentationGeometry
    public let detectedFps: Int
    public let averageBitrate: Int?

    public init(
        frameCount: Int,
        maxPtsDriftUs: Int64,
        durationDriftUs: Int64,
        presentationGeometry: VideoPresentationGeometry,
        detectedFps: Int,
        averageBitrate: Int?
    ) {
        self.frameCount = frameCount
        self.maxPtsDriftUs = maxPtsDriftUs
        self.durationDriftUs = durationDriftUs
        self.presentationGeometry = presentationGeometry
        self.detectedFps = detectedFps
        self.averageBitrate = averageBitrate
    }
}

/// Pure Swift port of Android `VideoExportValidator.validate`/`validateClip`
/// adapted to the iOS export profile (long edge ≤1920, even dimensions).
/// The engine runs it on the actual encoded file, not on requested options.
public enum VideoExportPostValidator {
    public static let defaultPtsToleranceUs: Int64 = 250
    /// Container MIME types accepted by post-validation. The iOS exporter emits
    /// H.264 (`video/avc`) or HEVC (`video/hevc`) depending on codec fallback;
    /// callers that require H.264 only may pass `["video/avc"]`.
    public static let defaultSupportedMimeTypes: Set<String> = ["video/avc", "video/hevc"]
    private static let maxAspectError = 0.02
    private static let minTargetScale = 0.75
    private static let minFallbackTargetScale = 0.48
    private static let encoderAlignmentTolerancePx = 16
    private static let minFramesForPreRollTrim = 30
    private static let maxPreRollTrimFrames = 120

    /// Frame-proportional PTS tolerance for user-facing studio exports:
    /// absorbs 1 ms hardware timestamp quantization on 30/60 fps clips while
    /// staying much tighter than a dropped frame.
    public static func studioPtsToleranceUs(source: VideoFrameIndex) -> Int64 {
        let medianDeltaUs = source.temporalContinuity.medianDeltaUs
        guard medianDeltaUs > 0 else { return defaultPtsToleranceUs }
        return max(defaultPtsToleranceUs, min(2_000, medianDeltaUs / 8))
    }

    /// Validates a clipped export. A clip has no pre-roll to forgive: it must
    /// contain exactly the selected frames and start at t≈0.
    public static func validateClip(
        source: VideoFrameIndex,
        output: VideoFrameIndex,
        expectedFrameCount: Int,
        ptsToleranceUs: Int64 = defaultPtsToleranceUs,
        allowEncoderResolutionFallback: Bool = false,
        expectedFirstPtsUs: Int64 = 0,
        supportedMimeTypes: Set<String> = defaultSupportedMimeTypes
    ) throws -> VideoExportPostValidation {
        guard expectedFrameCount > 0 else {
            throw VideoExportPostValidationError.invalidClipFrameCount(expectedFrameCount)
        }
        guard ptsToleranceUs >= 0 else { throw VideoExportPostValidationError.invalidTolerance }
        guard output.frameCount == expectedFrameCount else {
            throw VideoExportPostValidationError.clipLostFrames(
                expected: expectedFrameCount, actual: output.frameCount
            )
        }
        let firstOutput = output.frameTimesUs[0]
        guard abs(firstOutput - expectedFirstPtsUs) <= ptsToleranceUs else {
            throw VideoExportPostValidationError.clipNotAtOrigin(firstOutput)
        }
        return try validate(
            source: source, output: output,
            ptsToleranceUs: ptsToleranceUs,
            allowEncoderResolutionFallback: allowEncoderResolutionFallback,
            supportedMimeTypes: supportedMimeTypes
        )
    }

    public static func validate(
        source: VideoFrameIndex,
        output: VideoFrameIndex,
        ptsToleranceUs: Int64 = defaultPtsToleranceUs,
        allowEncoderResolutionFallback: Bool = false,
        supportedMimeTypes: Set<String> = defaultSupportedMimeTypes
    ) throws -> VideoExportPostValidation {
        guard ptsToleranceUs >= 0 else { throw VideoExportPostValidationError.invalidTolerance }
        if let mimeType = output.mimeType, !supportedMimeTypes.contains(mimeType) {
            throw VideoExportPostValidationError.unsupportedCodec(mimeType)
        }

        let overlap = min(source.frameCount, output.frameCount)
        let frameDiff = abs(output.frameCount - source.frameCount)
        // QuickTime .MOV files often expose a GOP of edit-list pre-roll
        // frames. Permit leading/trailing pre-roll trim on real clips
        // (>=30 frames) only when 100% of overlapping frames align.
        let allowedPreRollTrim = overlap >= minFramesForPreRollTrim
            ? min(maxPreRollTrimFrames, overlap / 5) : 0
        guard frameDiff <= allowedPreRollTrim else {
            throw VideoExportPostValidationError.frameCountChanged(
                expected: source.frameCount, actual: output.frameCount
            )
        }

        let outputGeometry: VideoPresentationGeometry
        let targetGeometry: VideoPresentationGeometry
        do {
            let sourceGeometry = try VideoPresentationGeometry.fromEncoded(
                width: source.width, height: source.height,
                rotationDegrees: source.rotationDegrees
            )
            let target = VideoExportValidator.evenDimensions(
                width: sourceGeometry.width, height: sourceGeometry.height
            )
            targetGeometry = try VideoPresentationGeometry(width: target.width, height: target.height)
            outputGeometry = try VideoPresentationGeometry.fromEncoded(
                width: output.width, height: output.height,
                rotationDegrees: output.rotationDegrees
            )
        } catch {
            throw VideoExportPostValidationError.invalidGeometry
        }
        try validateGeometry(
            expected: targetGeometry, output: outputGeometry,
            minTargetScale: allowEncoderResolutionFallback ? minFallbackTargetScale : minTargetScale
        )

        let scaledSourceStepUs = source.temporalContinuity.medianDeltaUs
        let medianStepUs = max(scaledSourceStepUs, output.temporalContinuity.medianDeltaUs)
        var bestMaxDriftUs = Int64.max
        var bestWorstFrame = 0
        var bestSrcOffset = 0
        var bestUsedZeroAnchoredFirstFrame = false
        for shift in 0...frameDiff {
            let srcOffset = source.frameCount >= output.frameCount ? shift : 0
            let outOffset = output.frameCount > source.frameCount ? shift : 0
            let srcOriginUs = source.frameTimesUs[srcOffset]
            let outOriginUs = output.frameTimesUs[outOffset]
            var shiftMaxDriftUs: Int64 = 0
            var shiftWorstFrame = 0
            for i in 0..<overlap {
                let expectedPtsUs = source.frameTimesUs[srcOffset + i] - srcOriginUs
                let outPtsUs = output.frameTimesUs[outOffset + i] - outOriginUs
                let driftUs = abs(expectedPtsUs - outPtsUs)
                if driftUs > shiftMaxDriftUs {
                    shiftMaxDriftUs = driftUs
                    shiftWorstFrame = i
                }
            }
            var shiftUsedZeroAnchor = false
            // Containers whose first video sample has positive PTS can be
            // zero-shifted by a muxer: sample 0 anchors to 0 while samples
            // 1..N-1 keep exact original timestamps.
            if overlap >= 2 && outOriginUs == 0 && srcOriginUs > 0 {
                var anchoredMaxDriftUs: Int64 = 0
                var anchoredWorstFrame = 0
                for i in 1..<overlap {
                    let expectedAnchoredUs = source.frameTimesUs[srcOffset + i]
                    let driftUs = abs(expectedAnchoredUs - output.frameTimesUs[outOffset + i])
                    if driftUs > anchoredMaxDriftUs {
                        anchoredMaxDriftUs = driftUs
                        anchoredWorstFrame = i
                    }
                }
                if anchoredMaxDriftUs < shiftMaxDriftUs {
                    shiftMaxDriftUs = anchoredMaxDriftUs
                    shiftWorstFrame = anchoredWorstFrame
                    shiftUsedZeroAnchor = true
                }
            }
            if shiftMaxDriftUs < bestMaxDriftUs {
                bestMaxDriftUs = shiftMaxDriftUs
                bestWorstFrame = shiftWorstFrame
                bestSrcOffset = srcOffset
                bestUsedZeroAnchoredFirstFrame = shiftUsedZeroAnchor
            }
        }
        guard bestMaxDriftUs <= ptsToleranceUs else {
            throw VideoExportPostValidationError.ptsDrift(
                frame: bestWorstFrame + 1, driftUs: bestMaxDriftUs
            )
        }

        let expectedPlaybackDurationUs = source.playbackDurationUs
        let directDurationDriftUs = abs(expectedPlaybackDurationUs - output.playbackDurationUs)
        let alignedSourceSpanUs: Int64
        if bestUsedZeroAnchoredFirstFrame {
            alignedSourceSpanUs = source.frameTimesUs[bestSrcOffset + overlap - 1] + medianStepUs
        } else {
            alignedSourceSpanUs = (source.frameTimesUs[bestSrcOffset + overlap - 1]
                - source.frameTimesUs[bestSrcOffset]) + medianStepUs
        }
        let alignedDurationDriftUs = abs(alignedSourceSpanUs - output.playbackDurationUs)
        let sourceHasInflatedContainerDuration =
            source.temporalContinuity.medianDeltaUs > 0 &&
            source.durationUs > source.frameTimesUs[source.frameTimesUs.count - 1]
                + source.temporalContinuity.medianDeltaUs * 2
        let useAlignedDurationFallback =
            frameDiff > 0 || sourceHasInflatedContainerDuration || bestUsedZeroAnchoredFirstFrame
        let effectiveDurationDriftUs = useAlignedDurationFallback
            ? min(directDurationDriftUs, alignedDurationDriftUs) : directDurationDriftUs
        let durationToleranceUs = useAlignedDurationFallback
            ? max(1_000, medianStepUs * 2) : max(1_000, medianStepUs)
        guard effectiveDurationDriftUs <= durationToleranceUs else {
            throw VideoExportPostValidationError.durationChanged(
                expectedUs: expectedPlaybackDurationUs,
                actualUs: output.playbackDurationUs,
                driftUs: effectiveDurationDriftUs
            )
        }

        return VideoExportPostValidation(
            frameCount: output.frameCount,
            maxPtsDriftUs: bestMaxDriftUs,
            durationDriftUs: effectiveDurationDriftUs,
            presentationGeometry: outputGeometry,
            detectedFps: output.detectedFps,
            averageBitrate: output.averageBitrate
        )
    }

    private static func validateGeometry(
        expected: VideoPresentationGeometry,
        output: VideoPresentationGeometry,
        minTargetScale: Double
    ) throws {
        let expectedAspect = Double(expected.width) / Double(expected.height)
        let outputAspect = Double(output.width) / Double(output.height)
        let aspectError = abs(outputAspect / expectedAspect - 1.0)
        guard aspectError <= maxAspectError else {
            throw VideoExportPostValidationError.aspectChanged(
                expectedWidth: expected.width, expectedHeight: expected.height,
                outputWidth: output.width, outputHeight: output.height
            )
        }
        let expectedShort = min(expected.width, expected.height)
        let outputShort = min(output.width, output.height)
        guard outputShort <= expectedShort + encoderAlignmentTolerancePx else {
            throw VideoExportPostValidationError.upscaled(
                expectedWidth: expected.width, expectedHeight: expected.height,
                outputWidth: output.width, outputHeight: output.height
            )
        }
        guard outputShort >= Int((Double(expectedShort) * minTargetScale).rounded()) else {
            throw VideoExportPostValidationError.overDownscaled(
                expectedWidth: expected.width, expectedHeight: expected.height,
                outputWidth: output.width, outputHeight: output.height
            )
        }
    }
}
