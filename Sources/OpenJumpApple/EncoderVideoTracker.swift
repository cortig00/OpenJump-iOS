#if os(iOS)
#if canImport(Accelerate)
import Accelerate
#endif
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import OpenJumpCore
import UIKit
import Vision

/// Native luma extractor + KLT driver for Encoder/VBT (Slice 9D).
/// Decodes frames with `AVAssetReader` (420YpCbCr full range, Y-plane copy
/// honoring `bytesPerRow`), rotates luma into presentation orientation,
/// runs the pure `PyramidalKltMotionTracker` frame by frame and finishes
/// through `EncoderAnalyzer`. The video is never fully loaded into RAM.
public actor EncoderVideoTracker {
    public enum TrackerError: Error, Equatable {
        case unreadableVideo
        case noVideoTrack
        case unsupportedPixelFormat
    }

    /// Detection runs at 720 px long edge like Android (`VideoTrackingFrameSource`
    /// is created with `maximumTrackingDimension = 720` for plate detection).
    private static let maxDetectionLongEdge = 720
    /// Tracking runs at 640 px long edge (Android `TrackingDeviceProfile`
    /// standard tier). Detection is intentionally a little sharper.
    private static let maxWorkingLongEdge = 640
    /// Reduced working resolution for the fallback KLT free-point tracker.
    private static let maxFreePointKltLongEdge = 360
    /// Decimate free-point tracking to ~60 Hz cap for high-fps clips.
    private static let freePointMinStepUs: Int64 = 15_000
    /// Vision confidence considered reliable (resets uncertain counter).
    private static let freePointVisionHighConfidence: Float = 0.30
    /// Minimum Vision confidence allowed before falling back to ZNCC re-acquisition.
    private static let freePointVisionMinConfidence: Float = 0.12
    /// Maximum consecutive low-confidence Vision frames tolerated.
    private static let freePointMaxUncertainFrames = 5
    private let config: TrackingConfig

    public init(config: TrackingConfig = TrackingConfig()) {
        self.config = config
    }

    /// Presentation size (after preferred transform), for seeding/calibration UI.
    public static func presentationSize(url: URL) async -> (width: Int, height: Int)? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform) else { return nil }
        let rotated = rotationDegrees(transform: transform)
        let swapped = rotated == 90 || rotated == 270
        let w = swapped ? size.height : size.width
        let h = swapped ? size.width : size.height
        guard w > 0, h > 0, w.isFinite, h.isFinite else { return nil }
        return (Int(w.rounded()), Int(h.rounded()))
    }

    public struct VideoInspection: Equatable, Sendable {
        public let width: Int
        public let height: Int
        public let durationUs: Int64
        public let frameTimesUs: [Int64]
        public let frameTimes: [CMTime]?
        public let suggestedSlowMotionFactor: Double?

        public init(
            width: Int,
            height: Int,
            durationUs: Int64,
            frameTimesUs: [Int64],
            frameTimes: [CMTime]? = nil,
            suggestedSlowMotionFactor: Double? = nil
        ) {
            self.width = width
            self.height = height
            self.durationUs = durationUs
            self.frameTimesUs = frameTimesUs
            self.frameTimes = frameTimes
            self.suggestedSlowMotionFactor = suggestedSlowMotionFactor
        }

        public func seekTime(forPtsUs targetPtsUs: Int64) -> CMTime {
            if let frameTimes,
               frameTimes.count == frameTimesUs.count,
               let index = FrameNavigation.nearestIndex(ptsUs: targetPtsUs, frameTimesUs: frameTimesUs) {
                let (diff, overflow) = frameTimesUs[index].subtractingReportingOverflow(targetPtsUs)
                if !overflow && diff >= -1 && diff <= 1 {
                    return frameTimes[index]
                }
            }
            return CMTime(value: JumpReviewTimeline.fallbackSeekPtsUs(for: targetPtsUs), timescale: 1_000_000)
        }
    }

    /// Inspects presentation dimensions, duration, canonical frame PTS values,
    /// and any QuickTime/track-segment/nominal-fps slow-motion hint.
    public static func inspectVideo(url: URL) async -> VideoInspection? {
        guard !Task.isCancelled else { return nil }
        guard let pres = await presentationSize(url: url) else { return nil }
        guard !Task.isCancelled else { return nil }
        let asset = AVURLAsset(url: url)
        let assetDuration = (try? await asset.load(.duration)) ?? .zero
        let durationUs = cmTimeMicros(assetDuration) ?? 0
        let videoTrack = try? await asset.loadTracks(withMediaType: .video).first
        do {
            if let index = try Mp4FastFrameIndexer.index(fileURL: url, cancellationCheck: {
                if Task.isCancelled { throw CancellationError() }
            }), !index.frameTimesUs.isEmpty {
                let maxPts = index.frameTimesUs.last ?? durationUs
                let suggested = videoTrack != nil
                    ? await detectSlowMotionFactor(asset: asset, track: videoTrack!, frameTimesUs: index.frameTimesUs)
                    : nil
                let exactTimes: [CMTime]? = {
                    guard let ticks = index.frameTimesTicks,
                          ticks.count == index.frameTimesUs.count,
                          let ts = index.mediaTimescale,
                          ts > 0, ts <= Int64(Int32.max) else { return nil }
                    let scale = CMTimeScale(ts)
                    return ticks.map { CMTime(value: $0, timescale: scale) }
                }()
                return VideoInspection(
                    width: pres.width, height: pres.height,
                    durationUs: max(durationUs, maxPts),
                    frameTimesUs: index.frameTimesUs,
                    frameTimes: exactTimes,
                    suggestedSlowMotionFactor: suggested
                )
            }
        } catch is CancellationError {
            return nil
        } catch {
            // Unsupported/fragmented containers fall through to the reader.
        }
        guard !Task.isCancelled else { return nil }
        // `.mov`, fragmented or VFR containers may not be handled by the fast
        // MP4 indexer. Enumerate real sample PTS instead of inventing CFR
        // timestamps (which would make trim/seed frames drift with respect to
        // the AVAssetReader timestamps used by `analyze`).
        if let sampled = await readSampleTimes(url: url), !sampled.us.isEmpty {
            let suggested = videoTrack != nil
                ? await detectSlowMotionFactor(asset: asset, track: videoTrack!, frameTimesUs: sampled.us)
                : nil
            return VideoInspection(
                width: pres.width, height: pres.height,
                durationUs: max(durationUs, sampled.us.last ?? durationUs),
                frameTimesUs: sampled.us,
                frameTimes: sampled.cmTimes,
                suggestedSlowMotionFactor: suggested
            )
        }
        // A cancelled scan also returns nil; never fabricate CFR times then.
        guard !Task.isCancelled else { return nil }
        guard let track = videoTrack else {
            return nil
        }
        let nominalFps = (try? await track.load(.nominalFrameRate)) ?? 30
        let safeFps = (nominalFps.isFinite && nominalFps > 0) ? Double(nominalFps) : 30.0
        guard durationUs > 0 else {
            return VideoInspection(
                width: pres.width, height: pres.height, durationUs: 0, frameTimesUs: [0],
                suggestedSlowMotionFactor: nil
            )
        }
        let stepUs = max(Int64((1_000_000.0 / safeFps).rounded()), 1)
        let count = min(max(Int(durationUs / stepUs), 2), 20_000)
        let times = (0..<count).map { Int64($0) * stepUs }
        let suggested = await detectSlowMotionFactor(asset: asset, track: track, frameTimesUs: times)
        return VideoInspection(
            width: pres.width, height: pres.height, durationUs: durationUs, frameTimesUs: times,
            suggestedSlowMotionFactor: suggested
        )
    }

    private static func detectSlowMotionFactor(
        asset: AVURLAsset,
        track: AVAssetTrack,
        frameTimesUs: [Int64]
    ) async -> Double? {
        guard frameTimesUs.count >= 2 else { return nil }
        var deltas: [Int64] = []
        deltas.reserveCapacity(min(frameTimesUs.count - 1, 512))
        let step = max(1, (frameTimesUs.count - 1) / 512)
        var i = 1
        while i < frameTimesUs.count {
            let d = frameTimesUs[i] - frameTimesUs[i - 1]
            if d > 0 { deltas.append(d) }
            i += step
        }
        guard let medianUs = PhysicalTimeline.medianLong(deltas), medianUs > 0 else { return nil }
        let observedFps = 1_000_000.0 / Double(medianUs)
        guard observedFps.isFinite, observedFps > 0 else { return nil }

        // Candidate 1: QuickTime / iOS Slo-Mo capture-fps metadata.
        var metadataItems: [AVMetadataItem] = []
        if let assetMeta = try? await asset.load(.metadata) { metadataItems.append(contentsOf: assetMeta) }
        if let trackMeta = try? await track.load(.metadata) { metadataItems.append(contentsOf: trackMeta) }
        for item in metadataItems {
            let keyString = (item.key as? String) ?? item.identifier?.rawValue ?? ""
            if keyString.localizedCaseInsensitiveContains("capture-fps")
                || keyString.localizedCaseInsensitiveContains("capturefps") {
                if let num = try? await item.load(.numberValue)?.doubleValue,
                   num.isFinite, num > 0,
                   let factor = PhysicalTimeline.suggestedSlowMotionFactor(observedFps: observedFps, declaredFps: num) {
                    return factor
                }
                if let str = try? await item.load(.stringValue),
                   let num = Double(str.trimmingCharacters(in: .whitespacesAndNewlines)),
                   num.isFinite, num > 0,
                   let factor = PhysicalTimeline.suggestedSlowMotionFactor(observedFps: observedFps, declaredFps: num) {
                    return factor
                }
            }
        }

        // Candidate 2: AVAssetTrack.segments time-stretch ratio (target / source).
        if let segments = try? await track.load(.segments), !segments.isEmpty {
            var dominantRatio: Double?
            var maxTargetSec = 0.0
            for seg in segments where !seg.isEmpty {
                let srcSec = CMTimeGetSeconds(seg.timeMapping.source.duration)
                let dstSec = CMTimeGetSeconds(seg.timeMapping.target.duration)
                if srcSec.isFinite, dstSec.isFinite, srcSec > 0.05, dstSec > 0.05, dstSec > maxTargetSec {
                    maxTargetSec = dstSec
                    let ratio = dstSec / srcSec
                    if ratio >= 1.5 {
                        dominantRatio = ratio
                    } else {
                        dominantRatio = nil
                    }
                }
            }
            if let ratio = dominantRatio {
                let declaredFps = observedFps * ratio
                if let factor = PhysicalTimeline.suggestedSlowMotionFactor(observedFps: observedFps, declaredFps: declaredFps) {
                    return factor
                }
            }
        }

        // Candidate 3: nominalFrameRate vs observed playback frame rate.
        if let nominalFps = try? await track.load(.nominalFrameRate),
           nominalFps.isFinite, nominalFps > 0,
           let factor = PhysicalTimeline.suggestedSlowMotionFactor(observedFps: observedFps, declaredFps: Double(nominalFps)) {
            return factor
        }
        return nil
    }

    /// Reads real sample PTS without decoding pixels. Runs in the caller's
    /// nonisolated async context (not a detached task) so caller cancellation
    /// stops a long `.mov`/fragmented scan and releases the reader promptly.
    private static func readSampleTimes(url: URL) async -> (us: [Int64], cmTimes: [CMTime])? {
        let asset = AVURLAsset(url: url)
        guard !Task.isCancelled,
              let track = try? await asset.loadTracks(withMediaType: .video).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var entries: [(time: CMTime, us: Int64)] = []
        entries.reserveCapacity(512)
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled { return nil }
            // A sample buffer may carry more than one video sample; enumerate
            // every timing entry (JumpVideoService uses the same rule).
            let count = CMSampleBufferGetNumSamples(sample)
            if count > 0 {
                for index in 0..<count {
                    var timing = CMSampleTimingInfo()
                    if CMSampleBufferGetSampleTimingInfo(sample, at: index, timingInfoOut: &timing) == noErr,
                       let us = Self.cmTimeMicros(timing.presentationTimeStamp) {
                        entries.append((time: timing.presentationTimeStamp, us: us))
                        if entries.count >= 200_000 { break }
                    }
                }
            }
            if entries.count >= 200_000 { break }
        }
        guard !Task.isCancelled, reader.status != .failed, !entries.isEmpty else { return nil }
        entries.sort { CMTimeCompare($0.time, $1.time) < 0 }
        var usList: [Int64] = []
        var cmList: [CMTime] = []
        usList.reserveCapacity(entries.count)
        cmList.reserveCapacity(entries.count)
        for entry in entries {
            if let last = usList.last, last == entry.us { continue }
            usList.append(entry.us)
            cmList.append(entry.time)
        }
        return (usList, cmList)
    }

    /// Extracts a single presentation-oriented image at `ptsUs`, reusing a
    /// cached `AVAssetImageGenerator` and bounded LRU frame cache per URL.
    public static func frameImage(url: URL, atPtsUs ptsUs: Int64) async -> UIImage? {
        await EncoderFrameCache.shared.image(url: url, atPtsUs: ptsUs)
    }

    /// Best-effort background warmup of nearby calibration frames into `EncoderFrameCache`.
    public static func prefetchFrames(url: URL, ptsUsList: [Int64]) async {
        await EncoderFrameCache.shared.prefetch(url: url, ptsUsList: ptsUsList)
    }

    public static func makeThumbnail(url: URL) async -> UIImage? {
        await frameImage(url: url, atPtsUs: 0)
    }

    /// Runs zero-dependency plate detection on a single frame at `ptsUs` and maps
    /// coordinates/axes back into full presentation pixels.
    public static func detectPlate(
        url: URL,
        atPtsUs ptsUs: Int64,
        hintPresentationPoint: TrackingPoint? = nil
    ) async -> PlateDetection? {
        guard !Task.isCancelled else { return nil }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let transform = try? await track.load(.preferredTransform),
              let naturalSize = try? await track.load(.naturalSize) else { return nil }
        let rotation = rotationDegrees(transform: transform)
        let swapped = rotation == 90 || rotation == 270
        let rawPresW = swapped ? naturalSize.height : naturalSize.width
        let rawPresH = swapped ? naturalSize.width : naturalSize.height
        guard rawPresW > 0, rawPresH > 0, rawPresW.isFinite, rawPresH.isFinite else { return nil }
        let presW = Int(rawPresW.rounded())
        let presH = Int(rawPresH.rounded())
        let longEdge = max(presW, presH)
        let workScale = longEdge > maxDetectionLongEdge ? Double(maxDetectionLongEdge) / Double(longEdge) : 1.0
        let targetW = max(32, Int((Double(presW) * workScale).rounded()))
        let targetH = max(32, Int((Double(presH) * workScale).rounded()))
        let plan = workScale < 1.0 ? DownsamplePlan(presW: presW, presH: presH, dstW: targetW, dstH: targetH) : nil

        guard let frame = decodeLumaFrame(
            asset: asset, track: track, rotation: rotation,
            atPtsUs: ptsUs, targetW: targetW, targetH: targetH, plan: plan
        ) else { return nil }

        // Android `DecodedTrackingFrame.toTracking` / `toPresentation` map the
        // last pixel to the last pixel: (N - 1) ratios, not N / n.
        let scaleX = targetW > 1 ? Double(presW - 1) / Double(targetW - 1) : 1.0
        let scaleY = targetH > 1 ? Double(presH - 1) / Double(targetH - 1) : 1.0
        let detected: PlateDetection?
        if let hint = hintPresentationPoint {
            let scaledHint = TrackingPoint(x: hint.x / scaleX, y: hint.y / scaleY)
            detected = GeometricPlateDetector.detectAssisted(frame: frame, hintCenter: scaledHint)
        } else {
            let durationUs = (try? await asset.load(.duration)).flatMap(cmTimeMicros) ?? 0
            let motionActivity = computeMotionActivity(
                asset: asset, track: track, rotation: rotation,
                baseFrame: frame, basePtsUs: max(ptsUs, 0), durationUs: durationUs,
                targetW: targetW, targetH: targetH, plan: plan
            )
            detected = GeometricPlateDetector.detectAuto(frame: frame, motionActivity: motionActivity)
        }
        guard let detected else { return nil }
        return detected.scaled(scaleX: scaleX, scaleY: scaleY)
    }

    private static func decodeLumaFrame(
        asset: AVURLAsset,
        track: AVAssetTrack,
        rotation: Int,
        atPtsUs ptsUs: Int64,
        targetW: Int,
        targetH: Int,
        plan: DownsamplePlan?
    ) -> GrayscaleFrame? {
        guard !Task.isCancelled, let reader = try? AVAssetReader(asset: asset) else { return nil }
        // Decode a very short window starting just before the target and pick the
        // sample whose PTS is closest to it.
        let start = CMTime(value: max(ptsUs - 2_000, 0), timescale: 1_000_000)
        reader.timeRange = CMTimeRange(
            start: start,
            duration: CMTime(value: 200_000, timescale: 1_000_000)
        )
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            ]
        )
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        defer { if reader.status == .reading { reader.cancelReading() } }

        var bestBuffer: CMSampleBuffer?
        var bestDistanceUs = Int64.max
        while let candidate = output.copyNextSampleBuffer() {
            if Task.isCancelled { return nil }
            let candidatePts = CMSampleBufferGetPresentationTimeStamp(candidate)
            guard let candidateUs = Self.cmTimeMicros(candidatePts) else { continue }
            let distance = abs(candidateUs - max(ptsUs, 0))
            if distance < bestDistanceUs {
                bestDistanceUs = distance
                bestBuffer = candidate
            }
            if candidateUs > max(ptsUs, 0) + 20_000 { break }
        }
        guard let sampleBuffer = bestBuffer,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return nil }
        return lumaFrame(
            from: pixelBuffer, rotation: rotation,
            targetWidth: targetW, targetHeight: targetH, plan: plan
        )
    }

    private static func computeMotionActivity(
        asset: AVURLAsset,
        track: AVAssetTrack,
        rotation: Int,
        baseFrame: GrayscaleFrame,
        basePtsUs: Int64,
        durationUs: Int64,
        targetW: Int,
        targetH: Int,
        plan: DownsamplePlan?
    ) -> [UInt8]? {
        guard durationUs > 500_000 else { return nil }
        let pixelCount = baseFrame.width * baseFrame.height
        let forwardOffsets: [Int64] = [700_000, 1_600_000, 2_800_000]
        let backwardOffsets: [Int64] = [-700_000, -1_600_000, -2_800_000]
        var probeTimes: [Int64] = []
        for off in forwardOffsets {
            let t = min(max(basePtsUs + off, 0), durationUs)
            if abs(t - basePtsUs) >= 300_000 && !probeTimes.contains(where: { abs($0 - t) < 150_000 }) {
                probeTimes.append(t)
            }
        }
        if probeTimes.count < 2 {
            for off in backwardOffsets {
                let t = min(max(basePtsUs + off, 0), durationUs)
                if abs(t - basePtsUs) >= 300_000 && !probeTimes.contains(where: { abs($0 - t) < 150_000 }) {
                    probeTimes.append(t)
                }
            }
        }
        guard !probeTimes.isEmpty else { return nil }

        var maxDiff = [UInt8](repeating: 0, count: pixelCount)
        var stableProbes = 0
        let base = baseFrame.luma
        let w = baseFrame.width
        let h = baseFrame.height

        for probePts in probeTimes.prefix(3) {
            if Task.isCancelled { return nil }
            guard let otherFrame = decodeLumaFrame(
                asset: asset, track: track, rotation: rotation,
                atPtsUs: probePts, targetW: targetW, targetH: targetH, plan: plan
            ), otherFrame.width == w, otherFrame.height == h else { continue }
            let other = otherFrame.luma

            // Tripod stability check via stride-8 median absolute difference.
            var samples: [UInt8] = []
            samples.reserveCapacity((w / 8 + 1) * (h / 8 + 1))
            for y in stride(from: 0, to: h, by: 8) {
                let row = y * w
                for x in stride(from: 0, to: w, by: 8) {
                    let a = Int(base[row + x])
                    let b = Int(other[row + x])
                    samples.append(UInt8(abs(a - b)))
                }
            }
            guard !samples.isEmpty else { continue }
            samples.sort()
            if samples[samples.count / 2] > 16 { continue }

            stableProbes += 1
            for i in 0..<pixelCount {
                let d = UInt8(abs(Int(other[i]) - Int(base[i])))
                if d > maxDiff[i] { maxDiff[i] = d }
            }
        }
        guard stableProbes >= 1 else { return nil }

        var hist = [Int](repeating: 0, count: 256)
        for v in maxDiff { hist[Int(v)] += 1 }
        let target98 = Int(Double(pixelCount) * 0.98)
        var acc = 0
        var p98 = 0
        for v in 0..<256 {
            acc += hist[v]
            if acc >= target98 { p98 = v; break }
        }
        return p98 >= 18 ? maxDiff : nil
    }

    static func rotationDegrees(transform: CGAffineTransform) -> Int {
        let degrees = atan2(transform.b, transform.a) * 180.0 / .pi
        let normalized = ((Int(degrees.rounded()) % 360) + 360) % 360
        switch normalized {
        case 90: return 90
        case 180: return 180
        case 270, -90: return 270
        default: return 0
        }
    }

    /// Runs the full tracking + analysis pipeline offline.
    /// - Parameters:
    ///   - seed: seed point in *presentation* pixels.
    ///   - startPtsUs: optional trim start PTS (skips earlier frames).
    ///   - endPtsUs: optional trim end PTS (stops after this PTS).
    ///   - plateTarget: optional calibrated plate ellipse geometry for rim re-anchoring.
    ///   - priorObservations: optional valid prefix observations strictly before `startPtsUs` (used for recovery).
    public func analyze(
        url: URL,
        seed: TrackingPoint,
        setup: EncoderSetup,
        timingDecision: VideoTimingDecision,
        calibration: MetricCalibration,
        startPtsUs: Int64? = nil,
        endPtsUs: Int64? = nil,
        seedPtsUs: Int64? = nil,
        frameTimesUs: [Int64]? = nil,
        plateTarget: PlateEllipseTarget? = nil,
        priorObservations: [TrackingObservation] = [],
        progress: @Sendable (Double) -> Void = { _ in }
    ) async throws -> EncoderAnalysis {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw TrackerError.noVideoTrack
        }
        try Task.checkCancellation()
        let reader = try AVAssetReader(asset: asset)
        if (startPtsUs ?? 0) > 0 || endPtsUs != nil {
            let rangeStartUs = max((startPtsUs ?? 0) - 50_000, 0)
            let duration: CMTime = endPtsUs.map {
                CMTime(value: max($0 - rangeStartUs + 50_000, 100_000), timescale: 1_000_000)
            } ?? .positiveInfinity
            reader.timeRange = CMTimeRange(
                start: CMTime(value: rangeStartUs, timescale: 1_000_000),
                duration: duration
            )
        }
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            ]
        )
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw TrackerError.unsupportedPixelFormat }
        reader.add(output)
        guard reader.startReading() else { throw TrackerError.unreadableVideo }
        defer { if reader.status == .reading { reader.cancelReading() } }

        let transform = try await track.load(.preferredTransform)
        let nominalFrameRate = try await track.load(.nominalFrameRate)
        let rotation = Self.rotationDegrees(transform: transform)

        let assetDuration = (try? await asset.load(.duration)) ?? .zero
        let totalDurationUs = Self.cmTimeMicros(assetDuration) ?? 0
        // Tracking always starts at the frame where the seed/plate geometry was
        // established (Android `resolveEncoderTrackingRange(seedFrameIndex:)`),
        // not at an unrelated trim start.
        let effectiveStartUs = max(seedPtsUs ?? startPtsUs ?? 0, 0)
        let effectiveEndUs: Int64 = endPtsUs.map { max($0, effectiveStartUs) } ?? max(totalDurationUs, effectiveStartUs)
        let windowSeconds = Double(max(effectiveEndUs - effectiveStartUs, 1)) / 1_000_000.0
        let safeFps = (nominalFrameRate.isFinite && nominalFrameRate > 0) ? Double(nominalFrameRate) : 30.0
        let estimatedFrames = max(1.0, windowSeconds * safeFps)
        let tracker = PyramidalKltMotionTracker(config: config)
        let prefix = priorObservations.filter { obs in
            obs.timestampUs < effectiveStartUs && obs.status != .lost
        }
        var observations: [TrackingObservation] = prefix
        observations.reserveCapacity(prefix.count + Int(estimatedFrames) + 16)
        var frameOrdinal = 0
        var decodedFrameIndex = 0
        var seeded = false
        var reachedEnd = false
        var stoppedOnLoss = false
        var lastValidWorkCenter: TrackingPoint?
        var freeReacquireSnapshot: FreePointReacquireSnapshot?
        var pendingLostObservations: [TrackingObservation] = []
        var lostStartUs: Int64?
        let maxFreeOcclusionFrames = 12
        let maxFreeOcclusionDurationUs: Int64 = 450_000
        var workScale = 1.0
        var scaleX = 1.0
        var scaleY = 1.0
        var targetW = 0
        var targetH = 0
        var presW = 0
        var presH = 0
        var downsamplePlan: DownsamplePlan?
        let lumaScratch = LumaScratch()
        var lastProgressValue = -1.0
        var lastProgressTime = CFAbsoluteTimeGetCurrent()

        func mapPoint(_ pt: TrackingPoint?) -> TrackingPoint? {
            guard let pt else { return nil }
            if scaleX == 1.0 && scaleY == 1.0 { return pt }
            return TrackingPoint(
                x: min(max(pt.x * scaleX, 0), Double(max(presW - 1, 0))),
                y: min(max(pt.y * scaleY, 0), Double(max(presH - 1, 0)))
            )
        }

        func processNextFrame() -> Bool {
            autoreleasepool {
                guard let sampleBuffer = output.copyNextSampleBuffer() else { return false }
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return true }
                guard let rawTimestampUs = Self.cmTimeMicros(CMSampleBufferGetPresentationTimeStamp(sampleBuffer)) else {
                    return true
                }
                let currentDecodedFrameIndex = decodedFrameIndex
                decodedFrameIndex += 1
                let timestampUs = max(rawTimestampUs, 0)
                if timestampUs < effectiveStartUs - 1_500 {
                    return true
                }
                if let lastPrior = prefix.last?.timestampUs, timestampUs <= lastPrior {
                    return true
                }
                if let endPtsUs, timestampUs > endPtsUs + 1_500 {
                    reachedEnd = true
                    return false
                }
                if !seeded {
                    let planeW = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
                    let planeH = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
                    guard planeW > 0, planeH > 0 else { return true }
                    let swapped = rotation == 90 || rotation == 270
                    presW = swapped ? planeH : planeW
                    presH = swapped ? planeW : planeH
                    let longEdge = max(presW, presH)
                    if longEdge > Self.maxWorkingLongEdge {
                        workScale = Double(Self.maxWorkingLongEdge) / Double(longEdge)
                        targetW = max(16, Int((Double(presW) * workScale).rounded()))
                        targetH = max(16, Int((Double(presH) * workScale).rounded()))
                        scaleX = targetW > 1 ? Double(presW - 1) / Double(targetW - 1) : 1.0
                        scaleY = targetH > 1 ? Double(presH - 1) / Double(targetH - 1) : 1.0
                        downsamplePlan = DownsamplePlan(presW: presW, presH: presH, dstW: targetW, dstH: targetH)
                    } else {
                        workScale = 1.0
                        scaleX = 1.0
                        scaleY = 1.0
                        targetW = presW
                        targetH = presH
                        downsamplePlan = nil
                    }
                }
                guard let frame = Self.lumaFrame(
                    from: pixelBuffer, rotation: rotation,
                    targetWidth: targetW, targetHeight: targetH,
                    plan: downsamplePlan,
                    scratch: lumaScratch
                ) else {
                    return true
                }
                var scaledObs: TrackingObservation
                if !seeded {
                    let clampedSeed = TrackingPoint(
                        x: min(max(seed.x / scaleX, 0), Double(max(frame.width - 1, 0))),
                        y: min(max(seed.y / scaleY, 0), Double(max(frame.height - 1, 0)))
                    )
                    let scaledTarget = plateTarget.map { target in
                        target.scaled(scaleX: 1.0 / scaleX, scaleY: 1.0 / scaleY)
                    }
                    scaledObs = tracker.initialize(
                        frame: frame, timestampUs: timestampUs,
                        seed: clampedSeed, plateTarget: scaledTarget
                    )
                    seeded = true
                } else if !pendingLostObservations.isEmpty,
                          plateTarget == nil,
                          let snapshot = freeReacquireSnapshot,
                          let anchor = lastValidWorkCenter {
                    // During a bounded free-point occlusion grace window, scan
                    // directly with the wide-radius template snapshot.
                    let radius = min(64, max(36, Int(Double(min(frame.width, frame.height)) * 0.14)))
                    if let found = snapshot.search(
                        in: frame, around: anchor, searchRadiusPx: radius, minScore: 0.85
                    ) {
                        let reanchored = tracker.reanchorFreePoint(
                            frame: frame, timestampUs: timestampUs, center: found.center,
                            preserveSeedTemplate: true
                        )
                        if reanchored.status != .lost {
                            scaledObs = TrackingObservation(
                                timestampUs: timestampUs,
                                point: reanchored.point ?? found.center,
                                confidence: min(max(found.confidence, 0.55), 0.92),
                                status: .reanchored,
                                kind: .templateReanchor
                            )
                        } else {
                            scaledObs = TrackingObservation(
                                timestampUs: timestampUs, point: nil, confidence: 0, status: .lost
                            )
                        }
                    } else {
                        scaledObs = TrackingObservation(
                            timestampUs: timestampUs, point: nil, confidence: 0, status: .lost
                        )
                    }
                } else {
                    scaledObs = tracker.track(frame: frame, timestampUs: timestampUs)
                    if plateTarget == nil, scaledObs.status == .lost,
                       let snapshot = freeReacquireSnapshot,
                       let anchor = lastValidWorkCenter {
                        let radius = min(64, max(36, Int(Double(min(frame.width, frame.height)) * 0.14)))
                        if let found = snapshot.search(
                            in: frame, around: anchor, searchRadiusPx: radius, minScore: 0.85
                        ) {
                            let reanchored = tracker.reanchorFreePoint(
                                frame: frame, timestampUs: timestampUs, center: found.center,
                                preserveSeedTemplate: true
                            )
                            if reanchored.status != .lost {
                                scaledObs = TrackingObservation(
                                    timestampUs: timestampUs,
                                    point: reanchored.point ?? found.center,
                                    confidence: min(max(found.confidence, 0.55), 0.92),
                                    status: .reanchored,
                                    kind: .templateReanchor
                                )
                            }
                        }
                    }
                }

                let frameIndex = Self.frameIndex(
                    forTimestampUs: timestampUs, in: frameTimesUs
                ) ?? currentDecodedFrameIndex
                let mappedObs = TrackingObservation(
                    timestampUs: scaledObs.timestampUs,
                    point: mapPoint(scaledObs.point),
                    confidence: scaledObs.confidence,
                    status: scaledObs.status,
                    kind: scaledObs.kind,
                    frameIndex: frameIndex
                )

                if plateTarget == nil && scaledObs.status == .lost {
                    if let _ = freeReacquireSnapshot, let _ = lastValidWorkCenter {
                        if lostStartUs == nil { lostStartUs = timestampUs }
                        pendingLostObservations.append(mappedObs)
                        let elapsed = timestampUs - (lostStartUs ?? timestampUs)
                        if pendingLostObservations.count < maxFreeOcclusionFrames
                            && elapsed <= maxFreeOcclusionDurationUs {
                            frameOrdinal += 1
                            let prog = min(Double(frameOrdinal) / estimatedFrames, 1.0)
                            let now = CFAbsoluteTimeGetCurrent()
                            if prog - lastProgressValue >= 0.02 || now - lastProgressTime >= 0.05 {
                                lastProgressValue = prog
                                lastProgressTime = now
                                progress(prog)
                            }
                            return true
                        }
                        if let firstLost = pendingLostObservations.first {
                            observations.append(firstLost)
                        }
                        pendingLostObservations.removeAll()
                        lostStartUs = nil
                        stoppedOnLoss = true
                        return false
                    }
                    observations.append(mappedObs)
                    stoppedOnLoss = true
                    return false
                }

                if plateTarget == nil && !pendingLostObservations.isEmpty {
                    // Preserve honest lost gap frames before appending the
                    // recovered observation so EncoderAnalyzer flags gaps.
                    observations.append(contentsOf: pendingLostObservations)
                    pendingLostObservations.removeAll()
                    lostStartUs = nil
                }

                if plateTarget == nil && scaledObs.status != .lost {
                    lastValidWorkCenter = scaledObs.point
                    if scaledObs.status == .tracked {
                        freeReacquireSnapshot = tracker.freePointReacquireSnapshot()
                    }
                }

                observations.append(mappedObs)
                frameOrdinal += 1
                let prog = min(Double(frameOrdinal) / estimatedFrames, 1.0)
                let now = CFAbsoluteTimeGetCurrent()
                if prog - lastProgressValue >= 0.02 || now - lastProgressTime >= 0.05 {
                    lastProgressValue = prog
                    lastProgressTime = now
                    progress(prog)
                }
                // Plate offline tracking stops immediately at the first LOST
                // sample (free-point mode handles bounded occlusion above).
                if scaledObs.status == .lost {
                    stoppedOnLoss = true
                    return false
                }
                return true
            }
        }

        while processNextFrame() {
            try Task.checkCancellation()
        }

        if let firstLost = pendingLostObservations.first {
            observations.append(firstLost)
            pendingLostObservations.removeAll()
        }

        if reader.status == .failed { throw TrackerError.unreadableVideo }
        if !reachedEnd && !stoppedOnLoss && reader.status == .cancelled { throw CancellationError() }
        guard seeded, observations.count >= 2 else { throw TrackerError.unreadableVideo }
        progress(1.0)
        return try EncoderAnalyzer.analyze(
            setup: setup, timingDecision: timingDecision, calibration: calibration,
            observations: observations
        )
    }

    /// Evaluates free-point seed trackability on a small local grayscale crop
    /// scaled consistently to `maxWorkingLongEdge` (640 px) so the calibration
    /// UI can warn about flat or border-clipped seeds before full analysis.
    public static func evaluateFreeSeedQuality(
        image: UIImage,
        normalizedSeed: CGPoint
    ) -> FreePointSeedQuality? {
        guard let cgImage = image.cgImage else { return nil }
        let imgW = cgImage.width
        let imgH = cgImage.height
        guard imgW > 0, imgH > 0 else { return nil }
        let longEdge = max(imgW, imgH)
        let workScale = longEdge > maxWorkingLongEdge
            ? Double(maxWorkingLongEdge) / Double(longEdge)
            : 1.0
        let workW = max(16, Int((Double(imgW) * workScale).rounded()))
        let workH = max(16, Int((Double(imgH) * workScale).rounded()))
        let fx = min(max(Double(normalizedSeed.x), 0.0), 1.0)
        let fy = min(max(Double(normalizedSeed.y), 0.0), 1.0)
        let seedWorkX = fx * Double(workW - 1)
        let seedWorkY = fy * Double(workH - 1)

        let borderMargin = 18.0
        if seedWorkX < borderMargin || seedWorkY < borderMargin
            || seedWorkX > Double(workW - 1) - borderMargin
            || seedWorkY > Double(workH - 1) - borderMargin {
            return FreePointSeedQuality(
                level: .weak, cornerCount: 0, templateScore: nil, issue: .tooCloseToBorder
            )
        }

        let halfCrop = 80
        let x0 = min(max(Int(floor(seedWorkX - Double(halfCrop))), 0), workW - 1)
        let y0 = min(max(Int(floor(seedWorkY - Double(halfCrop))), 0), workH - 1)
        let x1 = min(max(Int(ceil(seedWorkX + Double(halfCrop))), x0 + 1), workW)
        let y1 = min(max(Int(ceil(seedWorkY + Double(halfCrop))), y0 + 1), workH)
        let cropW = x1 - x0
        let cropH = y1 - y0
        guard cropW >= 24, cropH >= 24 else { return nil }

        let srcX0 = Double(x0) / workScale
        let srcY0 = Double(y0) / workScale
        let srcW = Double(cropW) / workScale
        let srcH = Double(cropH) / workScale
        let srcRect = CGRect(x: srcX0, y: srcY0, width: srcW, height: srcH)
            .integral
            .intersection(CGRect(x: 0, y: 0, width: imgW, height: imgH))
        guard !srcRect.isNull, !srcRect.isEmpty,
              let croppedCG = cgImage.cropping(to: srcRect) else { return nil }

        var pixels = [UInt8](repeating: 0, count: cropW * cropH)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let rendered = pixels.withUnsafeMutableBytes { rawBuf -> Bool in
            guard let ptr = rawBuf.baseAddress,
                  let ctx = CGContext(
                      data: ptr,
                      width: cropW,
                      height: cropH,
                      bitsPerComponent: 8,
                      bytesPerRow: cropW,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(croppedCG, in: CGRect(x: 0, y: 0, width: cropW, height: cropH))
            return true
        }
        guard rendered,
              let cropFrame = try? GrayscaleFrame(width: cropW, height: cropH, luma: pixels) else {
            return nil
        }
        let localSeed = TrackingPoint(
            x: seedWorkX - Double(x0),
            y: seedWorkY - Double(y0)
        )
        return PyramidalKltMotionTracker.evaluateSeedQuality(frame: cropFrame, seed: localSeed)
    }

    private struct LocalLumaCrop {
        let frame: GrayscaleFrame
        let planeWidth: Int
        let planeHeight: Int
        let originRawX: Int
        let originRawY: Int
        let step: Int
        let centerInCrop: TrackingPoint

        func visionRawPoint(forCropPoint pt: TrackingPoint) -> AnglePoint {
            let maxX = Double(max(planeWidth - 1, 1))
            let maxY = Double(max(planeHeight - 1, 1))
            let rawX = Double(originRawX) + pt.x * Double(step)
            let rawY = Double(originRawY) + pt.y * Double(step)
            return AnglePoint(
                x: min(1.0, max(0.0, rawX / maxX)),
                y: min(1.0, max(0.0, 1.0 - rawY / maxY))
            )
        }
    }

    private static func extractLocalLumaCrop(
        from pixelBuffer: CVPixelBuffer,
        visionRawX: Double,
        visionRawY: Double,
        cropHalfWorkPx: Int,
        strideStep: Int? = nil
    ) -> LocalLumaCrop? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return nil }
        let planeW = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let planeH = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        guard planeW >= 32, planeH >= 32, bytesPerRow >= planeW else { return nil }

        let step = max(1, strideStep ?? Int((Double(min(planeW, planeH)) / 480.0).rounded()))
        let rawCenterX = visionRawX * Double(planeW - 1)
        let rawCenterY = (1.0 - visionRawY) * Double(planeH - 1)
        let halfRaw = cropHalfWorkPx * step

        let x0 = min(max(Int(rawCenterX.rounded()) - halfRaw, 0), planeW - 1)
        let y0 = min(max(Int(rawCenterY.rounded()) - halfRaw, 0), planeH - 1)
        let x1 = min(max(Int(rawCenterX.rounded()) + halfRaw + 1, x0 + 1), planeW)
        let y1 = min(max(Int(rawCenterY.rounded()) + halfRaw + 1, y0 + 1), planeH)

        let dstW = (x1 - x0 + step - 1) / step
        let dstH = (y1 - y0 + step - 1) / step
        guard dstW >= 16, dstH >= 16 else { return nil }

        let src = base.assumingMemoryBound(to: UInt8.self)
        let luma = Array<UInt8>(unsafeUninitializedCapacity: dstW * dstH) { dstBuf, initializedCount in
            guard let dst = dstBuf.baseAddress else {
                initializedCount = 0
                return
            }
            for dy in 0..<dstH {
                let sy = min(y0 + dy * step, planeH - 1)
                let srcRow = src + sy * bytesPerRow
                let dstRow = dst + dy * dstW
                for dx in 0..<dstW {
                    let sx = min(x0 + dx * step, planeW - 1)
                    dstRow[dx] = srcRow[sx]
                }
            }
            initializedCount = dstW * dstH
        }
        guard let frame = try? GrayscaleFrame(width: dstW, height: dstH, luma: luma) else { return nil }
        return LocalLumaCrop(
            frame: frame,
            planeWidth: planeW,
            planeHeight: planeH,
            originRawX: x0,
            originRawY: y0,
            step: step,
            centerInCrop: TrackingPoint(
                x: (rawCenterX - Double(x0)) / Double(step),
                y: (rawCenterY - Double(y0)) / Double(step)
            )
        )
    }

    /// Tracks a single free point forward starting at `seedPtsUs`.
    /// Uses `AVAssetReader.timeRange` to seek directly to the seed, ~60 Hz cap,
    /// full affine `preferredTransform` mapping (including mirrored cameras),
    /// and a hybrid Apple Vision `.accurate` + local raw-Y-plane ZNCC tracker
    /// with drift re-anchoring, scale/teleport guards, and zero-phase smoothing.
    /// Falls back transparently to `PyramidalKltMotionTracker` at 360 px if
    /// Vision fails on the seed frame. Stops cleanly on loss or cancellation.
    public func trackFreePoint(
        url: URL,
        seedNormalized: AnglePoint,
        seedPtsUs: Int64,
        frameTimesUs: [Int64],
        progress: @Sendable (Double) -> Void = { _ in }
    ) async throws -> [AngleTrackedSample] {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw TrackerError.noVideoTrack
        }
        try Task.checkCancellation()
        let reader = try AVAssetReader(asset: asset)
        let seekStartUs = max(seedPtsUs - 50_000, 0)
        reader.timeRange = CMTimeRange(
            start: CMTime(value: seekStartUs, timescale: 1_000_000),
            duration: .positiveInfinity
        )
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            ]
        )
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw TrackerError.unsupportedPixelFormat }
        reader.add(output)
        guard reader.startReading() else { throw TrackerError.unreadableVideo }
        defer { if reader.status == .reading { reader.cancelReading() } }

        let naturalSize = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let rotation = Self.rotationDegrees(transform: transform)
        var affineMapping = AngleVideoAffineMapping(
            naturalWidth: Double(naturalSize.width),
            naturalHeight: Double(naturalSize.height),
            a: Double(transform.a),
            b: Double(transform.b),
            c: Double(transform.c),
            d: Double(transform.d),
            tx: Double(transform.tx),
            ty: Double(transform.ty)
        )
        let hasValidNaturalSize = naturalSize.width.isFinite && naturalSize.height.isFinite
            && naturalSize.width > 0 && naturalSize.height > 0

        let startIndex = Self.frameIndex(forTimestampUs: seedPtsUs, in: frameTimesUs) ?? 0
        let remainingFrames = max(1, frameTimesUs.count - startIndex)
        let lastVideoPtsUs = frameTimesUs.last
        let endPtsUs = max(lastVideoPtsUs ?? seedPtsUs, seedPtsUs + 1)
        let progressSpanUs = Double(max(Int64(1), endPtsUs - seedPtsUs))

        let clampedSeedNorm = AnglePoint(
            x: min(1.0, max(0.0, seedNormalized.x.isFinite ? seedNormalized.x : 0.5)),
            y: min(1.0, max(0.0, seedNormalized.y.isFinite ? seedNormalized.y : 0.5))
        )

        var samples: [AngleTrackedSample] = []
        samples.reserveCapacity(remainingFrames)
        var seeded = false
        var useVision = false
        var stoppedOnLoss = false
        var decodedFrameIndex = 0
        var lastSampledPtsUs: Int64?
        var lastFrameIndex = -1

        // Progress throttling state
        var lastProgressValue = -1.0
        var lastProgressTime = CFAbsoluteTimeGetCurrent()
        func reportProgress(atPtsUs timestampUs: Int64) {
            let value = min(max(Double(timestampUs - seedPtsUs) / progressSpanUs, 0.0), 1.0)
            let now = CFAbsoluteTimeGetCurrent()
            if value - lastProgressValue >= 0.04 || now - lastProgressTime >= 0.06 {
                lastProgressValue = value
                lastProgressTime = now
                progress(value)
            }
        }

        // Vision + ZNCC hybrid state
        var sequenceHandler = VNSequenceRequestHandler()
        var visionRequest: VNTrackObjectRequest?
        var lastObservation: VNDetectedObjectObservation?
        var visionOffsetX = 0.0
        var visionOffsetY = 0.0
        var initialBoxW = 0.0
        var initialBoxH = 0.0
        var consecutiveUncertain = 0
        var lastReanchorSampleCount = 0
        var seedTemplate: FreePointTemplate?
        var znccStep = 1
        var lastRawX = 0.5
        var lastRawY = 0.5
        var lastTrackedPtsUs: Int64 = seedPtsUs
        var velRawX = 0.0
        var velRawY = 0.0
        var hasVelocity = false

        func updateKinematics(newRawX: Double, newRawY: Double, timestampUs: Int64, dtSec: Double) {
            let instVx = (newRawX - lastRawX) / dtSec
            let instVy = (newRawY - lastRawY) / dtSec
            if hasVelocity {
                velRawX = 0.65 * velRawX + 0.35 * instVx
                velRawY = 0.65 * velRawY + 0.35 * instVy
            } else {
                velRawX = instVx
                velRawY = instVy
                hasVelocity = true
            }
            lastRawX = newRawX
            lastRawY = newRawY
            lastTrackedPtsUs = timestampUs
        }

        func primeVision(on pixelBuffer: CVPixelBuffer, rawCenter: AnglePoint, rawW: Int, rawH: Int) -> Bool {
            let box = AngleTrackVisionMapping.initialVisionBox(
                center: rawCenter, rawWidth: rawW, rawHeight: rawH
            )
            let cgBox = CGRect(x: box.x, y: box.y, width: box.width, height: box.height)
            let initialObs = VNDetectedObjectObservation(boundingBox: cgBox)
            let req = VNTrackObjectRequest(detectedObjectObservation: initialObs)
            req.trackingLevel = .accurate
            let handler = VNSequenceRequestHandler()
            do {
                try handler.perform([req], on: pixelBuffer, orientation: .up)
                guard let primedObs = req.results?.first as? VNDetectedObjectObservation else {
                    return false
                }
                let primedBox = primedObs.boundingBox
                guard primedBox.width >= 0.005, primedBox.height >= 0.005,
                      primedBox.midX.isFinite, primedBox.midY.isFinite else {
                    return false
                }
                sequenceHandler = handler
                visionRequest = req
                lastObservation = primedObs
                initialBoxW = Double(primedBox.width)
                initialBoxH = Double(primedBox.height)
                visionOffsetX = rawCenter.x - Double(primedBox.midX)
                visionOffsetY = rawCenter.y - Double(primedBox.midY)
                lastReanchorSampleCount = samples.count
                return true
            } catch {
                return false
            }
        }

        // KLT fallback state (used only if Vision fails on the seed frame)
        var kltTracker: PyramidalKltMotionTracker?
        var targetW = 0
        var targetH = 0
        var downsamplePlan: DownsamplePlan?

        func initKltFallback(pixelBuffer: CVPixelBuffer, timestampUs: Int64, frameIdx: Int) -> Bool {
            let planeW = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
            let planeH = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
            guard planeW > 0, planeH > 0 else { return false }
            let swapped = rotation == 90 || rotation == 270
            let presW = swapped ? planeH : planeW
            let presH = swapped ? planeW : planeH
            let longEdge = max(presW, presH)
            if longEdge > Self.maxFreePointKltLongEdge {
                let workScale = Double(Self.maxFreePointKltLongEdge) / Double(longEdge)
                targetW = max(16, Int((Double(presW) * workScale).rounded()))
                targetH = max(16, Int((Double(presH) * workScale).rounded()))
                downsamplePlan = DownsamplePlan(presW: presW, presH: presH, dstW: targetW, dstH: targetH)
            } else {
                targetW = presW
                targetH = presH
                downsamplePlan = nil
            }
            guard let frame = Self.lumaFrame(
                from: pixelBuffer,
                rotation: rotation,
                targetWidth: targetW,
                targetHeight: targetH,
                plan: downsamplePlan
            ) else {
                return false
            }
            let maxX = Double(max(frame.width - 1, 1))
            let maxY = Double(max(frame.height - 1, 1))
            let tracker = PyramidalKltMotionTracker(config: config)
            _ = tracker.initialize(
                frame: frame,
                timestampUs: timestampUs,
                seed: TrackingPoint(x: clampedSeedNorm.x * maxX, y: clampedSeedNorm.y * maxY),
                plateTarget: nil
            )
            kltTracker = tracker
            useVision = false
            seeded = true
            lastSampledPtsUs = timestampUs
            lastFrameIndex = frameIdx
            samples.append(AngleTrackedSample(
                frameIndex: frameIdx,
                ptsUs: timestampUs,
                normalizedX: clampedSeedNorm.x,
                normalizedY: clampedSeedNorm.y,
                confidence: 1.0,
                isManual: true
            ))
            reportProgress(atPtsUs: timestampUs)
            return true
        }

        func processNextFrame() -> Bool {
            autoreleasepool {
                guard let sampleBuffer = output.copyNextSampleBuffer() else { return false }
                guard let rawTimestampUs = Self.cmTimeMicros(CMSampleBufferGetPresentationTimeStamp(sampleBuffer)) else {
                    return true
                }
                let currentDecoded = decodedFrameIndex
                decodedFrameIndex += 1
                let timestampUs = max(rawTimestampUs, 0)
                if timestampUs < seedPtsUs - 1_500 {
                    return true
                }
                if seeded && !AngleTrackVisionMapping.shouldSampleFrame(
                    timestampUs: timestampUs,
                    lastSampledPtsUs: lastSampledPtsUs,
                    lastVideoPtsUs: lastVideoPtsUs,
                    minStepUs: Self.freePointMinStepUs
                ) {
                    return true
                }
                let frameIdx = Self.frameIndex(forTimestampUs: timestampUs, in: frameTimesUs) ?? currentDecoded
                if seeded && frameIdx <= lastFrameIndex {
                    return true
                }
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return true }

                if !seeded {
                    let rawW = CVPixelBufferGetWidth(pixelBuffer)
                    let rawH = CVPixelBufferGetHeight(pixelBuffer)
                    guard rawW > 0, rawH > 0 else { return true }
                    if !hasValidNaturalSize {
                        affineMapping = AngleVideoAffineMapping(
                            naturalWidth: Double(rawW),
                            naturalHeight: Double(rawH),
                            a: Double(transform.a),
                            b: Double(transform.b),
                            c: Double(transform.c),
                            d: Double(transform.d),
                            tx: Double(transform.tx),
                            ty: Double(transform.ty)
                        )
                    }
                    let rawSeed = affineMapping.presentationToVisionRaw(clampedSeedNorm)
                    guard primeVision(on: pixelBuffer, rawCenter: rawSeed, rawW: rawW, rawH: rawH) else {
                        _ = initKltFallback(pixelBuffer: pixelBuffer, timestampUs: timestampUs, frameIdx: frameIdx)
                        return true
                    }

                    znccStep = max(1, Int((Double(min(rawW, rawH)) / 480.0).rounded()))
                    if let seedCrop = Self.extractLocalLumaCrop(
                        from: pixelBuffer,
                        visionRawX: rawSeed.x,
                        visionRawY: rawSeed.y,
                        cropHalfWorkPx: 24,
                        strideStep: znccStep
                    ) {
                        seedTemplate = FreePointTemplate.capture(
                            frame: seedCrop.frame,
                            seed: seedCrop.centerInCrop,
                            halfSize: 14,
                            step: 2
                        )
                    }

                    useVision = true
                    seeded = true
                    consecutiveUncertain = 0
                    lastRawX = rawSeed.x
                    lastRawY = rawSeed.y
                    lastTrackedPtsUs = timestampUs
                    lastSampledPtsUs = timestampUs
                    lastFrameIndex = frameIdx
                    samples.append(AngleTrackedSample(
                        frameIndex: frameIdx,
                        ptsUs: timestampUs,
                        normalizedX: clampedSeedNorm.x,
                        normalizedY: clampedSeedNorm.y,
                        confidence: 1.0,
                        isManual: true
                    ))
                    reportProgress(atPtsUs: timestampUs)
                    return true
                }

                if useVision {
                    guard let req = visionRequest, let inputObs = lastObservation else {
                        stoppedOnLoss = true
                        return false
                    }
                    let rawW = CVPixelBufferGetWidth(pixelBuffer)
                    let rawH = CVPixelBufferGetHeight(pixelBuffer)
                    guard rawW > 0, rawH > 0 else { return true }

                    let dtSec = min(max(Double(timestampUs - lastTrackedPtsUs) / 1_000_000.0, 1e-3), 0.25)
                    let predRawX = min(1.0, max(0.0, lastRawX + (hasVelocity ? velRawX * dtSec : 0.0)))
                    let predRawY = min(1.0, max(0.0, lastRawY + (hasVelocity ? velRawY * dtSec : 0.0)))
                    let maxJump = min(0.25, 0.045 + 1.8 * dtSec)

                    // Attempt Case A: Vision `.accurate` step
                    var visionCandidate: (rawX: Double, rawY: Double, confidence: Float, obs: VNDetectedObjectObservation)?
                    req.inputObservation = inputObs
                    if (try? sequenceHandler.perform([req], on: pixelBuffer, orientation: .up)) != nil,
                       let obs = req.results?.first as? VNDetectedObjectObservation,
                       obs.confidence >= Self.freePointVisionMinConfidence {
                        let box = obs.boundingBox
                        let validSize = box.width >= initialBoxW * 0.45
                            && box.width <= initialBoxW * 1.9
                            && box.height >= initialBoxH * 0.45
                            && box.height <= initialBoxH * 1.9
                            && box.midX.isFinite && box.midY.isFinite
                        if validSize {
                            let rx = Double(box.midX) + visionOffsetX
                            let ry = Double(box.midY) + visionOffsetY
                            let jump = hypot(rx - lastRawX, ry - lastRawY)
                            if rx >= 0.0, rx <= 1.0, ry >= 0.0, ry <= 1.0, jump <= maxJump {
                                visionCandidate = (rx, ry, obs.confidence, obs)
                            }
                        }
                    }

                    if let candidate = visionCandidate {
                        if candidate.confidence >= Self.freePointVisionHighConfidence {
                            consecutiveUncertain = 0
                        } else {
                            consecutiveUncertain += 1
                        }

                        var finalRawX = candidate.rawX
                        var finalRawY = candidate.rawY
                        var finalConfidence = Double(candidate.confidence)
                        var reanchored = false

                        if let template = seedTemplate,
                           let crop = Self.extractLocalLumaCrop(
                               from: pixelBuffer,
                               visionRawX: candidate.rawX,
                               visionRawY: candidate.rawY,
                               cropHalfWorkPx: 28,
                               strideStep: znccStep
                           ),
                           let match = template.refineCenter(
                               frame: crop.frame,
                               predictedCenter: crop.centerInCrop,
                               searchRadiusPx: 8,
                               minScore: 0.80
                           ) {
                            let fusedCropPt = match.fuseWithPrediction(
                                predictedCenter: crop.centerInCrop,
                                baseBlend: 0.45,
                                maxStepPx: 5.0,
                                frameWidth: crop.frame.width,
                                frameHeight: crop.frame.height
                            )
                            let refinedRaw = crop.visionRawPoint(forCropPoint: fusedCropPt)
                            let drift = hypot(refinedRaw.x - candidate.rawX, refinedRaw.y - candidate.rawY)
                            finalRawX = refinedRaw.x
                            finalRawY = refinedRaw.y
                            finalConfidence = max(finalConfidence, match.score)
                            if match.score >= 0.86, drift >= 0.015,
                               samples.count - lastReanchorSampleCount >= 15 {
                                reanchored = primeVision(
                                    on: pixelBuffer,
                                    rawCenter: AnglePoint(x: finalRawX, y: finalRawY),
                                    rawW: rawW,
                                    rawH: rawH
                                )
                            }
                        }

                        if consecutiveUncertain <= Self.freePointMaxUncertainFrames {
                            if !reanchored {
                                lastObservation = candidate.obs
                            }
                            updateKinematics(newRawX: finalRawX, newRawY: finalRawY, timestampUs: timestampUs, dtSec: dtSec)
                            let presPt = affineMapping.visionRawToPresentation(AnglePoint(x: finalRawX, y: finalRawY))
                            lastSampledPtsUs = timestampUs
                            lastFrameIndex = frameIdx
                            samples.append(AngleTrackedSample(
                                frameIndex: frameIdx,
                                ptsUs: timestampUs,
                                normalizedX: presPt.x,
                                normalizedY: presPt.y,
                                confidence: finalConfidence,
                                isManual: false
                            ))
                            reportProgress(atPtsUs: timestampUs)
                            return true
                        }
                    }

                    // Case B: Vision lost, scaled/jumped, or uncertain > 5 frames → local ZNCC re-acquisition
                    if let template = seedTemplate,
                       let crop = Self.extractLocalLumaCrop(
                           from: pixelBuffer,
                           visionRawX: predRawX,
                           visionRawY: predRawY,
                           cropHalfWorkPx: 42,
                           strideStep: znccStep
                       ),
                       let match = template.refineCenter(
                           frame: crop.frame,
                           predictedCenter: crop.centerInCrop,
                           searchRadiusPx: 18,
                           minScore: 0.84
                       ) {
                        let recoveredRaw = crop.visionRawPoint(forCropPoint: match.refinedCenter)
                        if primeVision(on: pixelBuffer, rawCenter: recoveredRaw, rawW: rawW, rawH: rawH) {
                            consecutiveUncertain = 0
                            updateKinematics(newRawX: recoveredRaw.x, newRawY: recoveredRaw.y, timestampUs: timestampUs, dtSec: dtSec)
                            let presPt = affineMapping.visionRawToPresentation(recoveredRaw)
                            lastSampledPtsUs = timestampUs
                            lastFrameIndex = frameIdx
                            samples.append(AngleTrackedSample(
                                frameIndex: frameIdx,
                                ptsUs: timestampUs,
                                normalizedX: presPt.x,
                                normalizedY: presPt.y,
                                confidence: match.score,
                                isManual: false
                            ))
                            reportProgress(atPtsUs: timestampUs)
                            return true
                        }
                    }

                    stoppedOnLoss = true
                    return false
                }

                // Fallback KLT path (only active if Vision failed on seed frame)
                guard let tracker = kltTracker,
                      let frame = Self.lumaFrame(
                          from: pixelBuffer,
                          rotation: rotation,
                          targetWidth: targetW,
                          targetHeight: targetH,
                          plan: downsamplePlan
                      ) else {
                    return true
                }
                let maxX = Double(max(frame.width - 1, 1))
                let maxY = Double(max(frame.height - 1, 1))
                let obs = tracker.track(frame: frame, timestampUs: timestampUs)
                guard obs.status != .lost, let pt = obs.point else {
                    stoppedOnLoss = true
                    return false
                }
                lastSampledPtsUs = timestampUs
                lastFrameIndex = frameIdx
                samples.append(AngleTrackedSample(
                    frameIndex: frameIdx,
                    ptsUs: timestampUs,
                    normalizedX: pt.x / maxX,
                    normalizedY: pt.y / maxY,
                    confidence: obs.confidence,
                    isManual: false
                ))
                reportProgress(atPtsUs: timestampUs)
                return true
            }
        }

        while processNextFrame() {
            try Task.checkCancellation()
        }

        if reader.status == .failed { throw TrackerError.unreadableVideo }
        if !stoppedOnLoss && reader.status == .cancelled { throw CancellationError() }
        progress(1.0)
        return AngleTrackVisionMapping.smoothTrajectory(samples)
    }

    private static func cmTimeMicros(_ time: CMTime) -> Int64? {
        guard time.isValid, !time.isIndefinite, time.isNumeric else { return nil }
        return CMTimeConvertScale(time, timescale: 1_000_000, method: .default).value
    }

    /// Nearest canonical frame index for a decoded presentation timestamp.
    static func frameIndex(forTimestampUs timestampUs: Int64, in times: [Int64]?) -> Int? {
        guard let times, !times.isEmpty else { return nil }
        if timestampUs <= times[0] { return 0 }
        guard timestampUs < times[times.count - 1] else { return times.count - 1 }
        var low = 0
        var high = times.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if times[mid] <= timestampUs {
                low = mid
            } else {
                high = mid - 1
            }
        }
        let next = min(low + 1, times.count - 1)
        return (timestampUs - times[low]) <= (times[next] - timestampUs) ? low : next
    }

    struct DownsamplePlan {
        let presW: Int
        let presH: Int
        let dstW: Int
        let dstH: Int
        let xSrc: [Int]
        let ySrc: [Int]

        init(presW: Int, presH: Int, dstW: Int, dstH: Int) {
            self.presW = presW
            self.presH = presH
            self.dstW = dstW
            self.dstH = dstH
            let scaleX = Double(presW) / Double(dstW)
            let scaleY = Double(presH) / Double(dstH)
            self.xSrc = (0..<dstW).map { min(Int(Double($0) * scaleX), presW - 1) }
            self.ySrc = (0..<dstH).map { min(Int(Double($0) * scaleY), presH - 1) }
        }
    }

    final class LumaScratch {
        var midBuffer: [UInt8] = []
        var vImageTempBuffer: [UInt8] = []
        private var lastTempKey: (srcW: Int, srcH: Int, dstW: Int, dstH: Int)?

        #if canImport(Accelerate)
        func withTempBuffer<T>(
            src: inout vImage_Buffer,
            dst: inout vImage_Buffer,
            srcW: Int, srcH: Int, dstW: Int, dstH: Int,
            _ body: (inout vImage_Buffer, inout vImage_Buffer, UnsafeMutableRawPointer?) -> T
        ) -> T {
            let key = (srcW, srcH, dstW, dstH)
            if lastTempKey == nil || lastTempKey! != key {
                let needed = vImageScale_Planar8(&src, &dst, nil, vImage_Flags(kvImageGetTempBufferSize))
                if needed > 0 {
                    if vImageTempBuffer.count < needed {
                        vImageTempBuffer = [UInt8](repeating: 0, count: needed)
                    }
                }
                lastTempKey = key
            }
            guard !vImageTempBuffer.isEmpty else { return body(&src, &dst, nil) }
            return vImageTempBuffer.withUnsafeMutableBytes { bytes in
                body(&src, &dst, bytes.baseAddress)
            }
        }
        #endif
    }

    /// Single-pass Y-plane extraction, rotation (0/90/180/270°), and optional
    /// nearest-neighbor downsampling straight into `targetWidth × targetHeight`.
    /// Honors actual plane dimensions and `bytesPerRow` with zero intermediate copy.
    static func lumaFrame(
        from pixelBuffer: CVPixelBuffer, rotation: Int,
        targetWidth: Int? = nil, targetHeight: Int? = nil,
        plan: DownsamplePlan? = nil,
        scratch: LumaScratch? = nil
    ) -> GrayscaleFrame? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return nil }
        let planeW = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let planeH = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        guard planeW > 0, planeH > 0, bytesPerRow >= planeW else { return nil }
        let swapped = rotation == 90 || rotation == 270
        let presW = swapped ? planeH : planeW
        let presH = swapped ? planeW : planeH
        let dstW = max(1, targetWidth ?? presW)
        let dstH = max(1, targetHeight ?? presH)
        let dstCount = dstW * dstH
        let src = base.assumingMemoryBound(to: UInt8.self)

        let luma = Array<UInt8>(unsafeUninitializedCapacity: dstCount) { dstBuf, initializedCount in
            guard let dst = dstBuf.baseAddress else {
                initializedCount = 0
                return
            }
            if dstW == presW && dstH == presH {
                if rotation == 0 {
                    if bytesPerRow == planeW {
                        memcpy(dst, src, dstCount)
                    } else {
                        for y in 0..<planeH {
                            memcpy(dst + y * planeW, src + y * bytesPerRow, planeW)
                        }
                    }
                } else {
                    var rotated = false
                    #if canImport(Accelerate)
                    let rotateConst: UInt8?
                    switch rotation {
                    case 90: rotateConst = UInt8(kRotate90DegreesClockwise)
                    case 180: rotateConst = UInt8(kRotate180DegreesClockwise)
                    case 270: rotateConst = UInt8(kRotate90DegreesCounterClockwise)
                    default: rotateConst = nil
                    }
                    if let rotateConst {
                        var srcV = vImage_Buffer(
                            data: UnsafeMutableRawPointer(mutating: src),
                            height: vImagePixelCount(planeH),
                            width: vImagePixelCount(planeW),
                            rowBytes: bytesPerRow
                        )
                        var dstV = vImage_Buffer(
                            data: dst,
                            height: vImagePixelCount(presH),
                            width: vImagePixelCount(presW),
                            rowBytes: presW
                        )
                        rotated = vImageRotate90_Planar8(&srcV, &dstV, rotateConst, 0, vImage_Flags(kvImageNoFlags)) == kvImageNoError
                    }
                    #endif
                    if !rotated {
                        switch rotation {
                        case 90:
                            for y in 0..<planeH {
                                let rowPtr = src + y * bytesPerRow
                                let px = planeH - 1 - y
                                for x in 0..<planeW {
                                    dst[x * presW + px] = rowPtr[x]
                                }
                            }
                        case 270:
                            for y in 0..<planeH {
                                let rowPtr = src + y * bytesPerRow
                                let px = y
                                for x in 0..<planeW {
                                    dst[(planeW - 1 - x) * presW + px] = rowPtr[x]
                                }
                            }
                        case 180:
                            for y in 0..<planeH {
                                let rowPtr = src + y * bytesPerRow
                                let dstRow = dst + (planeH - 1 - y) * presW
                                for x in 0..<planeW {
                                    dstRow[planeW - 1 - x] = rowPtr[x]
                                }
                            }
                        default:
                            for y in 0..<planeH {
                                memcpy(dst + y * presW, src + y * bytesPerRow, planeW)
                            }
                        }
                    }
                }
            } else {
                var scaledWithVImage = false
                #if canImport(Accelerate)
                var srcV = vImage_Buffer(
                    data: UnsafeMutableRawPointer(mutating: src),
                    height: vImagePixelCount(planeH),
                    width: vImagePixelCount(planeW),
                    rowBytes: bytesPerRow
                )
                if rotation == 0 {
                    var dstV = vImage_Buffer(
                        data: dst,
                        height: vImagePixelCount(dstH),
                        width: vImagePixelCount(dstW),
                        rowBytes: dstW
                    )
                    if let scratch {
                        scaledWithVImage = scratch.withTempBuffer(
                            src: &srcV, dst: &dstV,
                            srcW: planeW, srcH: planeH, dstW: dstW, dstH: dstH
                        ) { s, d, tempPtr in
                            vImageScale_Planar8(&s, &d, tempPtr, vImage_Flags(kvImageNoFlags)) == kvImageNoError
                        }
                    } else {
                        scaledWithVImage = vImageScale_Planar8(&srcV, &dstV, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError
                    }
                } else {
                    let rotateConst: UInt8?
                    switch rotation {
                    case 90: rotateConst = UInt8(kRotate90DegreesClockwise)
                    case 180: rotateConst = UInt8(kRotate180DegreesClockwise)
                    case 270: rotateConst = UInt8(kRotate90DegreesCounterClockwise)
                    default: rotateConst = nil
                    }
                    if let rotateConst {
                        let midW = swapped ? dstH : dstW
                        let midH = swapped ? dstW : dstH
                        let midCount = midW * midH
                        if let scratch {
                            if scratch.midBuffer.count < midCount {
                                scratch.midBuffer = [UInt8](repeating: 0, count: midCount)
                            }
                            scaledWithVImage = scratch.midBuffer.withUnsafeMutableBufferPointer { midBuf in
                                guard let midPtr = midBuf.baseAddress else { return false }
                                var midV = vImage_Buffer(
                                    data: midPtr,
                                    height: vImagePixelCount(midH),
                                    width: vImagePixelCount(midW),
                                    rowBytes: midW
                                )
                                let scaleErr = scratch.withTempBuffer(
                                    src: &srcV, dst: &midV,
                                    srcW: planeW, srcH: planeH, dstW: midW, dstH: midH
                                ) { s, d, tempPtr in
                                    vImageScale_Planar8(&s, &d, tempPtr, vImage_Flags(kvImageNoFlags))
                                }
                                guard scaleErr == kvImageNoError else {
                                    return false
                                }
                                var dstV = vImage_Buffer(
                                    data: dst,
                                    height: vImagePixelCount(dstH),
                                    width: vImagePixelCount(dstW),
                                    rowBytes: dstW
                                )
                                return vImageRotate90_Planar8(&midV, &dstV, rotateConst, 0, vImage_Flags(kvImageNoFlags)) == kvImageNoError
                            }
                        } else {
                            var mid = [UInt8](repeating: 0, count: midCount)
                            scaledWithVImage = mid.withUnsafeMutableBufferPointer { midBuf in
                                guard let midPtr = midBuf.baseAddress else { return false }
                                var midV = vImage_Buffer(
                                    data: midPtr,
                                    height: vImagePixelCount(midH),
                                    width: vImagePixelCount(midW),
                                    rowBytes: midW
                                )
                                guard vImageScale_Planar8(&srcV, &midV, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError else {
                                    return false
                                }
                                var dstV = vImage_Buffer(
                                    data: dst,
                                    height: vImagePixelCount(dstH),
                                    width: vImagePixelCount(dstW),
                                    rowBytes: dstW
                                )
                                return vImageRotate90_Planar8(&midV, &dstV, rotateConst, 0, vImage_Flags(kvImageNoFlags)) == kvImageNoError
                            }
                        }
                    }
                }
                #endif
                if !scaledWithVImage {
                    let resolvedPlan: DownsamplePlan
                    if let plan, plan.presW == presW, plan.presH == presH, plan.dstW == dstW, plan.dstH == dstH {
                        resolvedPlan = plan
                    } else {
                        resolvedPlan = DownsamplePlan(presW: presW, presH: presH, dstW: dstW, dstH: dstH)
                    }
                    resolvedPlan.xSrc.withUnsafeBufferPointer { xBuf in
                        resolvedPlan.ySrc.withUnsafeBufferPointer { yBuf in
                            guard let xPtr = xBuf.baseAddress, let yPtr = yBuf.baseAddress else { return }
                            switch rotation {
                            case 90:
                                let maxX = planeH - 1
                                for dy in 0..<dstH {
                                    let sx = yPtr[dy]
                                    let dstRow = dst + dy * dstW
                                    for dx in 0..<dstW {
                                        let sy = maxX - xPtr[dx]
                                        dstRow[dx] = src[sy * bytesPerRow + sx]
                                    }
                                }
                            case 270:
                                let maxW = planeW - 1
                                for dy in 0..<dstH {
                                    let sx = maxW - yPtr[dy]
                                    let dstRow = dst + dy * dstW
                                    for dx in 0..<dstW {
                                        let sy = xPtr[dx]
                                        dstRow[dx] = src[sy * bytesPerRow + sx]
                                    }
                                }
                            case 180:
                                let maxW = planeW - 1
                                let maxH = planeH - 1
                                for dy in 0..<dstH {
                                    let sy = maxH - yPtr[dy]
                                    let srcRow = src + sy * bytesPerRow
                                    let dstRow = dst + dy * dstW
                                    for dx in 0..<dstW {
                                        dstRow[dx] = srcRow[maxW - xPtr[dx]]
                                    }
                                }
                            default:
                                for dy in 0..<dstH {
                                    let sy = yPtr[dy]
                                    let srcRow = src + sy * bytesPerRow
                                    let dstRow = dst + dy * dstW
                                    for dx in 0..<dstW {
                                        dstRow[dx] = srcRow[xPtr[dx]]
                                    }
                                }
                            }
                        }
                    }
                }
            }
            initializedCount = dstCount
        }
        return try? GrayscaleFrame(width: dstW, height: dstH, luma: luma)
    }
}

private final class EncoderCancelGate: @unchecked Sendable {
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

private actor EncoderFrameCache {
    static let shared = EncoderFrameCache()

    private static let maxFrames = 16
    private static let maxBytes = 32 * 1024 * 1024
    private static let maxDimension: CGFloat = 1920

    private var cachedURL: URL?
    private var cachedGenerator: AVAssetImageGenerator?
    private var prefetchGenerator: AVAssetImageGenerator?
    private var cache = VideoFrameCache<UIImage>(maxFrames: maxFrames, maxBytes: maxBytes)
    private let cancelGate = EncoderCancelGate()
    private let prefetchCancelGate = EncoderCancelGate()

    func prefetch(url: URL, ptsUsList: [Int64]) async {
        for ptsUs in ptsUsList {
            guard !Task.isCancelled else { return }
            let key = Int(clamping: max(ptsUs, 0))
            if cachedURL == url, cache.value(for: key) != nil { continue }
            let _ = await image(url: url, atPtsUs: ptsUs, isPrefetch: true)
        }
    }

    func image(url: URL, atPtsUs ptsUs: Int64, isPrefetch: Bool = false) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let safePts = max(ptsUs, 0)
        let key = Int(clamping: safePts)

        if cachedURL == url, let hit = cache.value(for: key) {
            return hit
        }

        if cachedURL != url {
            cachedURL = url
            cachedGenerator = nil
            prefetchGenerator = nil
            cache.removeAll()
        }
        let generator: AVAssetImageGenerator
        if isPrefetch {
            if let existing = prefetchGenerator {
                generator = existing
            } else {
                let created = Self.makeGenerator(url: url)
                prefetchGenerator = created
                generator = created
            }
        } else {
            if let existing = cachedGenerator {
                generator = existing
            } else {
                let created = Self.makeGenerator(url: url)
                cachedGenerator = created
                generator = created
            }
        }

        let gate = isPrefetch ? prefetchCancelGate : cancelGate
        let token = gate.nextToken()
        let target = CMTime(value: safePts, timescale: 1_000_000)
        do {
            let (cgImage, _): (CGImage, CMTime) = try await CallbackDeadline.run(
                timeout: .seconds(10),
                cancel: { gate.cancelIfActive(token: token) { generator.cancelAllCGImageGeneration() } }
            ) { complete in
                generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: target)]) { _, image, actualTime, result, error in
                    switch result {
                    case .succeeded:
                        guard let image else {
                            complete(.failure(error ?? EncoderVideoTracker.TrackerError.unreadableVideo))
                            return
                        }
                        complete(.success((image, actualTime)))
                    case .failed, .cancelled:
                        complete(.failure(error ?? EncoderVideoTracker.TrackerError.unreadableVideo))
                    @unknown default:
                        complete(.failure(EncoderVideoTracker.TrackerError.unreadableVideo))
                    }
                }
            }
            guard !Task.isCancelled else { return nil }
            let uiImage = UIImage(cgImage: cgImage)
            if cachedURL == url {
                cache.insert(
                    index: key,
                    value: uiImage,
                    byteCount: JumpVideoService.approximateImageBytes(cgImage)
                )
            }
            return uiImage
        } catch {
            return nil
        }
    }

    private static func makeGenerator(url: URL) -> AVAssetImageGenerator {
        let created = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        created.appliesPreferredTrackTransform = true
        created.requestedTimeToleranceBefore = .zero
        created.requestedTimeToleranceAfter = CMTime(value: 1_000, timescale: 1_000_000)
        created.maximumSize = CGSize(width: Self.maxDimension, height: Self.maxDimension)
        return created
    }
}
#endif
