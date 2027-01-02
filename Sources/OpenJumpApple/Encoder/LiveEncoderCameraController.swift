#if os(iOS)
@preconcurrency import AVFoundation
import Combine
import CoreMotion
import CoreVideo
import Foundation
import OpenJumpCore
import QuartzCore
import UIKit

enum LiveCalibrationMode: Equatable, Hashable {
    case plate
    case freePoint
}

enum LiveFreeNudgeTarget: Equatable, Hashable {
    case pointA
    case pointB
    case target
}

enum LiveCameraZoomPreset: Double, CaseIterable, Equatable, Hashable {
    case ultraWide = 0.5
    case wide = 1.0
    case tele2x = 2.0

    var label: String {
        switch self {
        case .ultraWide: return "0.5×"
        case .wide: return "1×"
        case .tele2x: return "2×"
        }
    }
}

enum LiveEncoderStage: Equatable {
    case binding
    case permissionDenied
    case calibrating
    case ready
    case tracking
    case finalizing
    case summary
    case error(String)
}

struct LivePlateCalibrationState: Equatable {
    let center: TrackingPoint
    let majorAxisPx: Double
    let minorAxisPx: Double
    let angleRadians: Double
    let perspectiveRatio: Double
    let autoCalibrationAccepted: Bool
    let calibration: MetricCalibration
    let plateDiameterCm: Double
    let source: PlateDetectionSource
    /// Free-point mode has no plate ellipse; `center` is the target reticle
    /// position and `majorAxisPx`/`minorAxisPx` are the reticle diameter.
    let isFreePoint: Bool
    let freeReferenceLengthCm: Double?

    init(
        center: TrackingPoint,
        majorAxisPx: Double,
        minorAxisPx: Double,
        angleRadians: Double,
        perspectiveRatio: Double,
        autoCalibrationAccepted: Bool,
        calibration: MetricCalibration,
        plateDiameterCm: Double,
        source: PlateDetectionSource,
        isFreePoint: Bool = false,
        freeReferenceLengthCm: Double? = nil
    ) {
        self.center = center
        self.majorAxisPx = majorAxisPx
        self.minorAxisPx = minorAxisPx
        self.angleRadians = angleRadians
        self.perspectiveRatio = perspectiveRatio
        self.autoCalibrationAccepted = autoCalibrationAccepted
        self.calibration = calibration
        self.plateDiameterCm = plateDiameterCm
        self.source = source
        self.isFreePoint = isFreePoint
        self.freeReferenceLengthCm = freeReferenceLengthCm
    }

    var perspective: PlanePerspectiveModel? { calibration.perspective }

    var ellipseTarget: PlateEllipseTarget {
        PlateEllipseTarget(
            semiMajorPx: max(majorAxisPx, minorAxisPx) * 0.5,
            semiMinorPx: min(majorAxisPx, minorAxisPx) * 0.5,
            angleRadians: angleRadians
        )
    }

    var estimatedTiltDegrees: Double {
        acos(min(max(perspectiveRatio, 0.0), 1.0)) * 180.0 / .pi
    }

    static func fromDetection(_ detection: PlateDetection, plateDiameterCm: Double) -> LivePlateCalibrationState? {
        let refM = max(plateDiameterCm, 10.0) / 100.0
        guard let cal = try? detection.makeCalibration(frameIndex: 0, referenceLengthM: refM) else {
            return nil
        }
        return LivePlateCalibrationState(
            center: detection.center,
            majorAxisPx: detection.ellipseMajorAxisPx,
            minorAxisPx: detection.ellipseMinorAxisPx,
            angleRadians: detection.ellipseAngleRadians,
            perspectiveRatio: detection.perspectiveRatio,
            autoCalibrationAccepted: detection.autoCalibrationAccepted,
            calibration: cal,
            plateDiameterCm: plateDiameterCm,
            source: detection.source
        )
    }

    static func manual(center: TrackingPoint, diameterPx: Double, plateDiameterCm: Double) -> LivePlateCalibrationState? {
        let safeD = max(diameterPx, 24.0)
        let refM = max(plateDiameterCm, 10.0) / 100.0
        guard let perspective = try? PlanePerspectiveModel.circular(diameterPx: safeD),
              let cal = try? MetricScale.createFromEllipse(
                  frameIndex: 0,
                  center: ImagePoint(x: center.x, y: center.y),
                  perspective: perspective,
                  referenceLengthM: refM
              ) else { return nil }
        return LivePlateCalibrationState(
            center: center,
            majorAxisPx: safeD,
            minorAxisPx: safeD,
            angleRadians: 0.0,
            perspectiveRatio: 1.0,
            autoCalibrationAccepted: true,
            calibration: cal,
            plateDiameterCm: plateDiameterCm,
            source: .contourEllipse
        )
    }

    static func freePoint(
        center: TrackingPoint,
        calibration: MetricCalibration,
        referenceLengthCm: Double,
        reticleDiameterPx: Double
    ) -> LivePlateCalibrationState {
        let diameter = max(reticleDiameterPx, LiveFreePointCalibration.minimumReticleDiameterPx)
        return LivePlateCalibrationState(
            center: center,
            majorAxisPx: diameter,
            minorAxisPx: diameter,
            angleRadians: 0.0,
            perspectiveRatio: 1.0,
            autoCalibrationAccepted: true,
            calibration: calibration,
            plateDiameterCm: referenceLengthCm,
            source: .contourEllipse,
            isFreePoint: true,
            freeReferenceLengthCm: referenceLengthCm
        )
    }

    func updated(
        center: TrackingPoint? = nil,
        majorAxisPx: Double? = nil,
        minorAxisPx: Double? = nil,
        angleRadians: Double? = nil,
        plateDiameterCm: Double? = nil
    ) -> LivePlateCalibrationState? {
        let nextCenter = center ?? self.center
        let nextAngle = angleRadians ?? self.angleRadians
        if isFreePoint {
            let nextReference = plateDiameterCm ?? freeReferenceLengthCm ?? self.plateDiameterCm
            guard let recal = LiveFreePointCalibration.makeCalibration(
                pointA: ImagePoint(x: calibration.pointA.x, y: calibration.pointA.y),
                pointB: ImagePoint(x: calibration.pointB.x, y: calibration.pointB.y),
                referenceLengthCm: nextReference
            ) else { return nil }
            return LivePlateCalibrationState(
                center: nextCenter,
                majorAxisPx: majorAxisPx ?? self.majorAxisPx,
                minorAxisPx: minorAxisPx ?? self.minorAxisPx,
                angleRadians: nextAngle,
                perspectiveRatio: 1.0,
                autoCalibrationAccepted: true,
                calibration: recal,
                plateDiameterCm: nextReference,
                source: source,
                isFreePoint: true,
                freeReferenceLengthCm: nextReference
            )
        }
        let nextMajor = max(majorAxisPx ?? self.majorAxisPx, 24.0)
        let nextMinor = min(max(minorAxisPx ?? self.minorAxisPx, 16.0), nextMajor)
        let nextDiameterCm = max(plateDiameterCm ?? self.plateDiameterCm, 10.0)
        let nextRatio = min(max(nextMinor / nextMajor, 0.0), 1.0)
        let refM = nextDiameterCm / 100.0
        let isCircular = abs(nextMajor - nextMinor) <= 1e-3
        let nextSource: PlateDetectionSource = (source == .gradientCircle && !isCircular) ? .contourEllipse : source
        let cal: MetricCalibration?
        if nextSource == .gradientCircle && isCircular {
            let half = nextMajor * 0.5
            let dx = cos(nextAngle) * half
            let dy = sin(nextAngle) * half
            cal = try? MetricScale.create(
                frameIndex: 0,
                pointA: ImagePoint(x: nextCenter.x - dx, y: nextCenter.y - dy),
                pointB: ImagePoint(x: nextCenter.x + dx, y: nextCenter.y + dy),
                referenceLengthM: refM
            )
        } else if let persp = try? PlanePerspectiveModel(majorAxisPx: nextMajor, minorAxisPx: nextMinor, angleRadians: nextAngle) {
            cal = try? MetricScale.createFromEllipse(
                frameIndex: 0,
                center: ImagePoint(x: nextCenter.x, y: nextCenter.y),
                perspective: persp,
                referenceLengthM: refM,
                endpointAngleRadians: nextAngle
            )
        } else {
            cal = nil
        }
        guard let cal else { return nil }
        return LivePlateCalibrationState(
            center: nextCenter,
            majorAxisPx: nextMajor,
            minorAxisPx: nextMinor,
            angleRadians: nextAngle,
            perspectiveRatio: nextRatio,
            autoCalibrationAccepted: nextRatio >= PlateDetectorConfig().minimumPerspectiveRatioForCalibration,
            calibration: cal,
            plateDiameterCm: nextDiameterCm,
            source: nextSource
        )
    }
}

private struct LiveFrameEvent: Sendable {
    let frameWidth: Int
    let frameHeight: Int
    let update: LiveEncoderFrameUpdate
    let currentCenter: TrackingPoint?
    let recentTrail: [TrackingPoint]
}

private struct LiveSetSnapshot: @unchecked Sendable {
    let engine: LiveEncoderEngine
    let setup: EncoderSetup
    let trackingWidth: Int
    let trackingHeight: Int
    let recordingURL: URL?
    let recordingStartSensorTsUs: Int64?
    let writer: AVAssetWriter?
    let writerInput: AVAssetWriterInput?
    let recordingRequested: Bool
}

struct LiveTrackingTelemetry {
    var observedFps: Double = 0
    var trackingStatus: TrackingStatus?
    var currentCenter: TrackingPoint?
    var recentTrail: [TrackingPoint] = []
    var phase: LiveMovementPhase = .idle
    var currentVelocityMps: Double?
    /// Rolling live velocity magnitudes for the real-time chart; reset on
    /// start/recalibrate/next-set so each set starts a fresh trace.
    var velocityHistory = LiveVelocityHistory()
    var repetitions: [LiveEncoderRep] = []
    var bestMcvMps: Double?
    var latestVelocityLossPercent: Double?
    var autoStopCountdownSec: Int?
    var bottomPauseElapsedSec: Double?
    var liveBarPath: LiveBarPathSnapshot?
}

/// Thread-confined sample buffer processor running exclusively on `videoQueue`.
private final class LiveFrameProcessor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private static let maxWorkingLongEdge = 640
    private static let maxReacquireAgeUs: Int64 = 160_000
    private static let maxReacquireAgeNoSigUs: Int64 = 80_000
    private static let maxRecordingDurationUs: Int64 = 10 * 60 * 1_000_000
    private static let minRecordingSpaceBytes: Int64 = 64 * 1024 * 1024

    private var mode: Mode = .calibrating
    private var lastAutoDetectTime: CFTimeInterval = 0
    private var lastIdleLumaTime: CFTimeInterval = 0
    private var forceNextLumaCache = false
    private var pendingAutoPlate: LivePlateCalibrationState?
    private var pendingAssistedHint: (point: TrackingPoint, completion: @Sendable (LivePlateCalibrationState?) -> Void)?
    private var lastHudEmitTime: CFTimeInterval = 0
    private var lastCachedFrame: GrayscaleFrame?
    private var plateDiameterCm: Double = 45.0
    private var isFreePointMode = false
    private var downsamplePlan: EncoderVideoTracker.DownsamplePlan?
    private let lumaScratch = EncoderVideoTracker.LumaScratch()
    private let reacquireQueue = DispatchQueue(label: "org.openjump.live.reacquire", qos: .utility)
    private let reacquireLock = NSLock()
    private var reacquireInFlight = false
    private var reacquireGeneration = 0
    private var pendingAutoReacquire: (center: TrackingPoint, confidence: Double, captureTsUs: Int64)?
    private var workingW = 0
    private var workingH = 0
    private var lastPlaneWidth = 0
    private var lastPlaneHeight = 0

    // Tracking state
    private var activeSetup: EncoderSetup?
    private var activePlate: LivePlateCalibrationState?
    private var tracker: PyramidalKltMotionTracker?
    private var engine: LiveEncoderEngine?
    private var trackerSeeded = false
    private var lastKnownCenter: TrackingPoint?
    private var lastFreeReacquireSnapshot: FreePointReacquireSnapshot?
    private var lastPlateRimSignature: EllipticalRimSignature?
    private var lastReacquireUs: Int64 = .min
    private var pendingRelockSeed: TrackingPoint?
    private var trail: [TrackingPoint] = []
    private var frameIndexWidth = 0
    private var frameIndexHeight = 0

    // Optional concurrent MP4 recording
    private var writer: AVAssetWriter?
    private var writerInput: AVAssetWriterInput?
    private var recordingURL: URL?
    private var recordingRequested = false
    private var writerStarted = false
    private var writerWidth = 0
    private var writerHeight = 0
    private var recordingStartSensorTsUs: Int64?

    enum Mode {
        case idle
        case calibrating
        case ready
        case tracking
        case finalizing
    }

    var onFrameSize: ((Int, Int) -> Void)?
    var onAutoPlateDetected: ((LivePlateCalibrationState) -> Void)?
    var onTrackingEvent: ((LiveFrameEvent) -> Void)?

    func setPlateDiameterCm(_ cm: Double) {
        plateDiameterCm = cm
    }

    /// In free-point mode auto plate acquisition is disabled entirely (no
    /// wasted detector runs and no stale plate proposal).
    func setFreePointMode(_ enabled: Bool) {
        isFreePointMode = enabled
        if enabled {
            lastAutoDetectTime = 0
            pendingAutoPlate = nil
        }
    }

    func setMode(_ newMode: Mode) {
        mode = newMode
        pendingAutoPlate = nil
        forceNextLumaCache = true
        if newMode == .calibrating {
            lastAutoDetectTime = 0
        }
    }

    func relock(at point: TrackingPoint) {
        pendingRelockSeed = point
        lastFreeReacquireSnapshot = nil
        lastPlateRimSignature = nil
        reacquireLock.lock()
        reacquireGeneration &+= 1
        pendingAutoReacquire = nil
        reacquireLock.unlock()
    }

    func evaluateFreeSeedQuality(at point: TrackingPoint) -> FreePointSeedQuality? {
        guard let frame = lastCachedFrame else { return nil }
        return PyramidalKltMotionTracker.evaluateSeedQuality(frame: frame, seed: point)
    }

    func invalidateCachedFrame() {
        lastCachedFrame = nil
        pendingAutoPlate = nil
        forceNextLumaCache = true
        if let pending = pendingAssistedHint {
            pendingAssistedHint = nil
            pending.completion(nil)
        }
    }

    func requestAssistedDetect(
        hint: TrackingPoint,
        completion: @escaping @Sendable (LivePlateCalibrationState?) -> Void
    ) {
        if let prior = pendingAssistedHint {
            prior.completion(nil)
        }
        pendingAssistedHint = (point: hint, completion: completion)
        forceNextLumaCache = true
    }

    func detectAssistedOnLatest(hint: TrackingPoint) -> LivePlateCalibrationState? {
        guard let frame = lastCachedFrame else { return nil }
        guard let det = GeometricPlateDetector.detectAssisted(frame: frame, hintCenter: hint) else {
            return nil
        }
        return LivePlateCalibrationState.fromDetection(det, plateDiameterCm: plateDiameterCm)
    }

    func beginTracking(
        setup: EncoderSetup,
        plate: LivePlateCalibrationState,
        alertConfig: LiveEncoderAlertConfig,
        recordVideo: Bool
    ) {
        activeSetup = setup
        activePlate = plate
        var trackingConfig = TrackingConfig()
        // Android live camera tracking re-anchors the rim every other frame
        // (offline uses every frame).
        trackingConfig.reanchorIntervalFrames = 2
        tracker = PyramidalKltMotionTracker(config: trackingConfig)
        engine = LiveEncoderEngine(
            exercise: setup.exercise,
            calibration: plate.calibration,
            origin: plate.center,
            alertConfig: alertConfig
        )
        trackerSeeded = false
        lastKnownCenter = plate.center
        lastFreeReacquireSnapshot = nil
        lastPlateRimSignature = nil
        lastReacquireUs = .min
        pendingRelockSeed = nil
        reacquireLock.lock()
        reacquireGeneration &+= 1
        pendingAutoReacquire = nil
        reacquireInFlight = false
        reacquireLock.unlock()
        lastHudEmitTime = 0
        trail.removeAll(keepingCapacity: true)
        frameIndexWidth = workingW
        frameIndexHeight = workingH

        writer = nil
        writerInput = nil
        recordingURL = nil
        recordingRequested = recordVideo
        writerStarted = false
        writerWidth = 0
        writerHeight = 0
        recordingStartSensorTsUs = nil

        if recordVideo {
            let tempDir = FileManager.default.temporaryDirectory
            let availableBytes = (try? tempDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
            let spaceDecision = StorageSpacePreflight.decision(
                requiredBytes: Self.minRecordingSpaceBytes,
                availableBytes: availableBytes
            )
            if !spaceDecision.isInsufficient {
                let url = tempDir.appendingPathComponent("openjump-live-\(UUID().uuidString).mp4")
                recordingURL = url
                if lastPlaneWidth > 0 && lastPlaneHeight > 0 {
                    _ = prepareWriter(url: url, width: lastPlaneWidth, height: lastPlaneHeight)
                }
            }
        }
        mode = .tracking
    }

    func updateAlertConfig(_ config: LiveEncoderAlertConfig) {
        engine?.updateAlertConfig(config)
    }

    func finishTracking() -> LiveSetSnapshot? {
        mode = .finalizing
        guard let engine, let setup = activeSetup else {
            cleanupWriterOnAbort()
            return nil
        }
        let snapshot = LiveSetSnapshot(
            engine: engine,
            setup: setup,
            trackingWidth: max(frameIndexWidth, workingW),
            trackingHeight: max(frameIndexHeight, workingH),
            recordingURL: recordingURL,
            recordingStartSensorTsUs: recordingStartSensorTsUs,
            writer: writerStarted ? writer : nil,
            writerInput: writerStarted ? writerInput : nil,
            recordingRequested: recordingRequested
        )
        if !writerStarted {
            cleanupWriterOnAbort()
        }
        self.engine = nil
        self.tracker = nil
        self.lastFreeReacquireSnapshot = nil
        self.lastPlateRimSignature = nil
        self.writer = nil
        self.writerInput = nil
        self.recordingURL = nil
        self.recordingRequested = false
        self.writerStarted = false
        self.writerWidth = 0
        self.writerHeight = 0
        reacquireLock.lock()
        reacquireGeneration &+= 1
        pendingAutoReacquire = nil
        reacquireInFlight = false
        reacquireLock.unlock()
        return snapshot
    }

    func abortSession() {
        mode = .idle
        engine = nil
        tracker = nil
        lastFreeReacquireSnapshot = nil
        lastPlateRimSignature = nil
        reacquireLock.lock()
        reacquireGeneration &+= 1
        pendingAutoReacquire = nil
        reacquireInFlight = false
        reacquireLock.unlock()
        cleanupWriterOnAbort()
    }

    private func cleanupWriterOnAbort() {
        if let writer, writer.status == .writing || writer.status == .unknown {
            writer.cancelWriting()
        }
        if let url = recordingURL {
            try? FileManager.default.removeItem(at: url)
        }
        writer = nil
        writerInput = nil
        recordingURL = nil
        writerStarted = false
        writerWidth = 0
        writerHeight = 0
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard mode == .calibrating || mode == .ready || mode == .tracking else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let planeW = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let planeH = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        guard planeW > 0, planeH > 0 else { return }
        lastPlaneWidth = planeW
        lastPlaneHeight = planeH

        let longEdge = max(planeW, planeH)
        let workScale = longEdge > Self.maxWorkingLongEdge
            ? Double(Self.maxWorkingLongEdge) / Double(longEdge)
            : 1.0
        let dstW = max(32, Int((Double(planeW) * workScale).rounded()))
        let dstH = max(32, Int((Double(planeH) * workScale).rounded()))

        if dstW != workingW || dstH != workingH {
            workingW = dstW
            workingH = dstH
            downsamplePlan = workScale < 1.0
                ? EncoderVideoTracker.DownsamplePlan(presW: planeW, presH: planeH, dstW: dstW, dstH: dstH)
                : nil
            onFrameSize?(dstW, dstH)
        }

        let now = CACurrentMediaTime()

        // Avoid 60 fps full-frame luma downsampling while idling between sets
        // or between auto-detect ticks so the device stays cool and avoids
        // thermal throttling down to 30 fps mid-session.
        if mode == .calibrating {
            if pendingAssistedHint != nil {
                // Bypass idle throttling so tap-to-detect runs on the very next fresh frame.
            } else if isFreePointMode {
                guard forceNextLumaCache || lastCachedFrame == nil || (now - lastIdleLumaTime >= 0.33) else {
                    return
                }
            } else {
                guard forceNextLumaCache || lastCachedFrame == nil || (now - lastAutoDetectTime >= 0.45) else {
                    return
                }
            }
        } else if mode == .ready {
            guard forceNextLumaCache || lastCachedFrame == nil || (now - lastIdleLumaTime >= 0.50) else {
                return
            }
        }

        guard let frame = EncoderVideoTracker.lumaFrame(
            from: pixelBuffer,
            rotation: 0,
            targetWidth: dstW,
            targetHeight: dstH,
            plan: downsamplePlan,
            scratch: lumaScratch
        ) else { return }

        lastCachedFrame = frame
        lastIdleLumaTime = now
        forceNextLumaCache = false

        if mode == .calibrating {
            if let req = pendingAssistedHint {
                pendingAssistedHint = nil
                let state = GeometricPlateDetector.detectAssisted(frame: frame, hintCenter: req.point)
                    .flatMap { LivePlateCalibrationState.fromDetection($0, plateDiameterCm: plateDiameterCm) }
                req.completion(state)
                return
            }
            if !isFreePointMode, now - lastAutoDetectTime >= 0.45 {
                lastAutoDetectTime = now
                let minAuto = PlateDetectorConfig().minimumAutomaticConfidence
                if let det = GeometricPlateDetector.detectAuto(frame: frame),
                   det.confidence >= minAuto,
                   let state = LivePlateCalibrationState.fromDetection(det, plateDiameterCm: plateDiameterCm) {
                    if det.confidence >= 0.78 {
                        pendingAutoPlate = nil
                        onAutoPlateDetected?(state)
                    } else if let prev = pendingAutoPlate,
                              hypot(prev.center.x - state.center.x, prev.center.y - state.center.y) <= max(12.0, det.diameterPx * 0.14),
                              abs(prev.majorAxisPx - state.majorAxisPx) <= max(prev.majorAxisPx, state.majorAxisPx) * 0.15 {
                        pendingAutoPlate = nil
                        onAutoPlateDetected?(state)
                    } else {
                        pendingAutoPlate = state
                    }
                } else {
                    pendingAutoPlate = nil
                }
            }
            return
        }

        guard mode == .tracking,
              let engine,
              let tracker,
              let plate = activePlate else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid, !pts.isIndefinite, pts.isNumeric else { return }
        let tsUs = max(CMTimeConvertScale(pts, timescale: 1_000_000, method: .default).value, 0)

        if let url = recordingURL {
            appendVideoSample(sampleBuffer, pts: pts, tsUs: tsUs, width: planeW, height: planeH, url: url)
        }

        var obs: TrackingObservation
        let plateTarget: PlateEllipseTarget? = plate.isFreePoint ? nil : plate.ellipseTarget
        let autoReacquired: (center: TrackingPoint, confidence: Double, captureTsUs: Int64)? = {
            reacquireLock.lock()
            defer { reacquireLock.unlock() }
            let pending = pendingAutoReacquire
            pendingAutoReacquire = nil
            return pending
        }()
        let freshReacquired = autoReacquired.flatMap { candidate -> (center: TrackingPoint, confidence: Double, captureTsUs: Int64)? in
            let ageUs = tsUs - candidate.captureTsUs
            guard ageUs >= 0, ageUs <= Self.maxReacquireAgeUs else { return nil }
            return candidate
        }
        if let relock = pendingRelockSeed {
            pendingRelockSeed = nil
            let clampedTap: TrackingPoint
            if let target = LiveFreePointCalibration.clampTarget(
                ImagePoint(x: relock.x, y: relock.y), width: frame.width, height: frame.height
            ) {
                clampedTap = TrackingPoint(x: target.x, y: target.y)
            } else {
                clampedTap = TrackingPoint(
                    x: min(max(relock.x, 2), Double(max(frame.width - 3, 2))),
                    y: min(max(relock.y, 2), Double(max(frame.height - 3, 2)))
                )
            }
            trackerSeeded = true
            frameIndexWidth = frame.width
            frameIndexHeight = frame.height
            // Pass the tracker's real initialization observation through; never
            // fabricate a confident re-anchor when initialization failed (e.g.
            // an empty/low-texture tap).
            obs = tracker.initialize(
                frame: frame, timestampUs: tsUs, seed: clampedTap, plateTarget: plateTarget
            )
            if !plate.isFreePoint {
                lastPlateRimSignature = tracker.plateRimSignature
            }
        } else if let reacquired = freshReacquired {
            if plate.isFreePoint {
                if let confirmed = lastFreeReacquireSnapshot?.search(
                    in: frame,
                    around: reacquired.center,
                    searchRadiusPx: 18,
                    minScore: 0.82
                ) {
                    let reanchored = tracker.reanchorFreePoint(
                        frame: frame,
                        timestampUs: tsUs,
                        center: confirmed.center,
                        preserveSeedTemplate: true
                    )
                    if reanchored.status != .lost {
                        obs = TrackingObservation(
                            timestampUs: tsUs,
                            point: reanchored.point ?? confirmed.center,
                            confidence: confirmed.confidence,
                            status: .reanchored,
                            kind: .templateReanchor
                        )
                    } else {
                        obs = reanchored
                    }
                } else {
                    obs = TrackingObservation(timestampUs: tsUs, point: nil, confidence: 0, status: .lost)
                }
            } else {
                let confirmedCenter: TrackingPoint?
                if let sig = lastPlateRimSignature {
                    let rim = EllipticalPlateReanchor.refineCenter(
                        frame: frame,
                        predictedCenter: reacquired.center,
                        signature: sig,
                        maxCorrectionPx: max(18.0, sig.semiMajorPx * 0.55),
                        searchBandOverride: max(10.0, min(28.0, sig.semiMajorPx * 0.45)),
                        minSupportOverride: 0.45,
                        minSectorsOverride: 6,
                        requireWellConditioned: true
                    )
                    confirmedCenter = rim?.center
                } else if tsUs - reacquired.captureTsUs <= Self.maxReacquireAgeNoSigUs {
                    confirmedCenter = reacquired.center
                } else {
                    confirmedCenter = nil
                }
                if let confirmedCenter {
                    let initObs = tracker.initialize(
                        frame: frame,
                        timestampUs: tsUs,
                        seed: confirmedCenter,
                        plateTarget: plate.ellipseTarget
                    )
                    if initObs.status != .lost {
                        lastPlateRimSignature = tracker.plateRimSignature ?? lastPlateRimSignature
                        obs = TrackingObservation(
                            timestampUs: tsUs,
                            point: confirmedCenter,
                            confidence: reacquired.confidence,
                            status: .reanchored,
                            kind: .templateReanchor
                        )
                    } else {
                        obs = initObs
                    }
                } else {
                    obs = TrackingObservation(timestampUs: tsUs, point: nil, confidence: 0, status: .lost)
                }
            }
        } else if !trackerSeeded {
            let clamped = TrackingPoint(
                x: min(max(plate.center.x, 0), Double(max(frame.width - 1, 0))),
                y: min(max(plate.center.y, 0), Double(max(frame.height - 1, 0)))
            )
            // In plate mode, run a fast assisted center-snap on Frame 0 so
            // Set 2+ locks onto the plate even if the bar was racked a few cm
            // aside during rest (while preserving the calibrated scale).
            var initialSeed = clamped
            if !plate.isFreePoint {
                let minR = max(8.0, plate.majorAxisPx * 0.38)
                let maxR = max(minR + 4.0, plate.majorAxisPx * 0.62)
                if let det = GeometricPlateDetector.detectAssisted(
                    frame: frame,
                    hintCenter: clamped,
                    expectedRadiusRangePx: minR...maxR
                ),
                   det.confidence >= 0.72,
                   det.diameterPx >= plate.majorAxisPx * 0.82,
                   det.diameterPx <= plate.majorAxisPx * 1.18,
                   hypot(det.center.x - clamped.x, det.center.y - clamped.y) <= max(60.0, plate.majorAxisPx * 1.4) {
                    initialSeed = TrackingPoint(
                        x: min(max(det.center.x, 0), Double(max(frame.width - 1, 0))),
                        y: min(max(det.center.y, 0), Double(max(frame.height - 1, 0)))
                    )
                }
            }
            obs = tracker.initialize(
                frame: frame,
                timestampUs: tsUs,
                seed: initialSeed,
                plateTarget: plateTarget
            )
            if !plate.isFreePoint {
                lastPlateRimSignature = tracker.plateRimSignature
            }
            lastKnownCenter = initialSeed
            trackerSeeded = true
            frameIndexWidth = frame.width
            frameIndexHeight = frame.height
        } else {
            obs = tracker.track(frame: frame, timestampUs: tsUs)
            // Offload expensive plate / free-point template re-acquisition to
            // `reacquireQueue` so `videoQueue` never stalls `AVAssetWriter`.
            if obs.status == .lost,
               (lastReacquireUs == .min || tsUs - lastReacquireUs >= 180_000),
               let anchor = lastKnownCenter {
                if plate.isFreePoint, let snapshot = lastFreeReacquireSnapshot {
                    reacquireLock.lock()
                    let canLaunch = !reacquireInFlight
                    let gen = reacquireGeneration
                    if canLaunch { reacquireInFlight = true }
                    reacquireLock.unlock()
                    if canLaunch {
                        lastReacquireUs = tsUs
                        let captureTsUs = tsUs
                        let capturedFrame = frame
                        let clampedAnchor = TrackingPoint(
                            x: min(max(anchor.x, 1), Double(max(capturedFrame.width - 2, 1))),
                            y: min(max(anchor.y, 1), Double(max(capturedFrame.height - 2, 1)))
                        )
                        reacquireQueue.async { [weak self] in
                            var found = snapshot.search(
                                in: capturedFrame,
                                around: clampedAnchor,
                                searchRadiusPx: 48,
                                minScore: 0.85
                            )
                            if found == nil {
                                found = snapshot.search(
                                    in: capturedFrame,
                                    around: clampedAnchor,
                                    searchRadiusPx: 96,
                                    minScore: 0.87
                                )
                            }
                            guard let self else { return }
                            self.reacquireLock.lock()
                            self.reacquireInFlight = false
                            if self.reacquireGeneration == gen, let found {
                                self.pendingAutoReacquire = (center: found.center, confidence: found.confidence, captureTsUs: captureTsUs)
                            }
                            self.reacquireLock.unlock()
                        }
                    }
                } else if !plate.isFreePoint {
                    reacquireLock.lock()
                    let canLaunch = !reacquireInFlight
                    let gen = reacquireGeneration
                    if canLaunch { reacquireInFlight = true }
                    reacquireLock.unlock()
                    if canLaunch {
                        lastReacquireUs = tsUs
                        let captureTsUs = tsUs
                        let capturedFrame = frame
                        let clampedAnchor = TrackingPoint(
                            x: min(max(anchor.x, 1), Double(max(capturedFrame.width - 2, 1))),
                            y: min(max(anchor.y, 1), Double(max(capturedFrame.height - 2, 1)))
                        )
                        let majorAxisPx = plate.majorAxisPx
                        let minR = max(8.0, majorAxisPx * 0.35)
                        let maxR = max(minR + 4.0, majorAxisPx * 0.65)
                        reacquireQueue.async { [weak self] in
                            func isConsistent(_ detection: PlateDetection) -> Bool {
                                detection.diameterPx >= majorAxisPx * 0.72
                                    && detection.diameterPx <= majorAxisPx * 1.30
                            }
                            var reacquired = GeometricPlateDetector.detectAssisted(
                                frame: capturedFrame,
                                hintCenter: clampedAnchor,
                                expectedRadiusRangePx: minR...maxR
                            ).flatMap { $0.confidence >= 0.68 && isConsistent($0) ? $0 : nil }
                            let minAuto = PlateDetectorConfig().minimumAutomaticConfidence
                            if reacquired == nil,
                               let automatic = GeometricPlateDetector.detectAuto(frame: capturedFrame),
                               automatic.confidence >= minAuto,
                               isConsistent(automatic) {
                                reacquired = automatic
                            }
                            guard let self else { return }
                            self.reacquireLock.lock()
                            self.reacquireInFlight = false
                            if self.reacquireGeneration == gen, let reacquired {
                                self.pendingAutoReacquire = (center: reacquired.center, confidence: reacquired.confidence, captureTsUs: captureTsUs)
                            }
                            self.reacquireLock.unlock()
                        }
                    }
                }
            }
        }

        if plate.isFreePoint && obs.status == .tracked {
            lastFreeReacquireSnapshot = tracker.freePointReacquireSnapshot()
        } else if !plate.isFreePoint && (obs.status == .tracked || lastPlateRimSignature == nil) {
            lastPlateRimSignature = tracker.plateRimSignature ?? lastPlateRimSignature
        }

        if let pt = obs.point {
            lastKnownCenter = pt
            trail.append(pt)
            if trail.count > 45 {
                trail.removeFirst(trail.count - 45)
            }
        }

        let update = engine.processFrame(observation: obs)
        let urgent = update.newlyCompletedRep != nil
            || update.eccentricPauseCueTriggered
            || update.autoStopTriggered
        if urgent || (now - lastHudEmitTime >= 0.033) {
            lastHudEmitTime = now
            let event = LiveFrameEvent(
                frameWidth: frame.width,
                frameHeight: frame.height,
                update: update,
                currentCenter: obs.point ?? lastKnownCenter,
                recentTrail: trail
            )
            onTrackingEvent?(event)
        }
    }

    private func prepareWriter(url: URL, width: Int, height: Int) -> Bool {
        try? FileManager.default.removeItem(at: url)
        guard let newWriter = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
            recordingURL = nil
            return false
        }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 8_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: 30,
            ],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        guard newWriter.canAdd(input) else {
            recordingURL = nil
            return false
        }
        newWriter.add(input)
        guard newWriter.startWriting() else {
            recordingURL = nil
            return false
        }
        writer = newWriter
        writerInput = input
        writerWidth = width
        writerHeight = height
        writerStarted = false
        return true
    }

    private func appendVideoSample(
        _ sampleBuffer: CMSampleBuffer,
        pts: CMTime,
        tsUs: Int64,
        width: Int,
        height: Int,
        url: URL
    ) {
        if let startUs = recordingStartSensorTsUs, tsUs - startUs > Self.maxRecordingDurationUs {
            return
        }
        if writer == nil || (!writerStarted && (writerWidth != width || writerHeight != height)) {
            if let old = writer, old.status == .writing || old.status == .unknown {
                old.cancelWriting()
            }
            writer = nil
            writerInput = nil
            guard prepareWriter(url: url, width: width, height: height) else { return }
        }
        if !writerStarted, let writer, writer.status == .writing {
            writer.startSession(atSourceTime: pts)
            writerStarted = true
            recordingStartSensorTsUs = tsUs
        }
        if let writer, writer.status == .writing, let input = writerInput, input.isReadyForMoreMediaData {
            input.append(sampleBuffer)
        }
    }
}

/// Thread-safe holder ensuring observers and CoreMotion stop even if
/// `LiveEncoderCameraController` is deallocated without an explicit `stop()`.
private final class LiveLifecycleBox: @unchecked Sendable {
    private let lock = NSLock()
    let motionManager = CMMotionManager()
    private var interruptionObserver: NSObjectProtocol?
    private var interruptionEndedObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?
    private var foregroundObserver: NSObjectProtocol?

    func setObservers(
        interruption: NSObjectProtocol,
        interruptionEnded: NSObjectProtocol,
        background: NSObjectProtocol,
        foreground: NSObjectProtocol
    ) {
        lock.lock()
        let old = [interruptionObserver, interruptionEndedObserver, backgroundObserver, foregroundObserver].compactMap { $0 }
        interruptionObserver = interruption
        interruptionEndedObserver = interruptionEnded
        backgroundObserver = background
        foregroundObserver = foreground
        lock.unlock()
        for observer in old { NotificationCenter.default.removeObserver(observer) }
    }

    func removeObservers() {
        lock.lock()
        let old = [interruptionObserver, interruptionEndedObserver, backgroundObserver, foregroundObserver].compactMap { $0 }
        interruptionObserver = nil
        interruptionEndedObserver = nil
        backgroundObserver = nil
        foregroundObserver = nil
        lock.unlock()
        for observer in old { NotificationCenter.default.removeObserver(observer) }
    }

    func stopMotion() {
        if motionManager.isDeviceMotionActive {
            motionManager.stopDeviceMotionUpdates()
        }
    }

    deinit {
        removeObservers()
        stopMotion()
    }
}

/// One-shot UIKit background execution lease used while finalizing an active
/// Live Encoder MP4 after entering the background or receiving an interruption.
private final class BackgroundTaskLease: @unchecked Sendable {
    private let lock = NSLock()
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    @MainActor
    static func begin(name: String) -> BackgroundTaskLease {
        let lease = BackgroundTaskLease()
        let id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak lease] in
            lease?.end()
        }
        lease.lock.lock()
        lease.identifier = id
        lease.lock.unlock()
        return lease
    }

    func end() {
        lock.lock()
        let id = identifier
        identifier = .invalid
        lock.unlock()
        guard id != .invalid else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                UIApplication.shared.endBackgroundTask(id)
            }
        } else {
            DispatchQueue.main.async {
                UIApplication.shared.endBackgroundTask(id)
            }
        }
    }

    deinit {
        end()
    }
}

/// Real-time 60/30 fps Live Encoder camera controller wrapping `AVCaptureSession`,
/// `GeometricPlateDetector`, `PyramidalKltMotionTracker`, `LiveEncoderEngine`, and
/// optional concurrent MP4 recording.
@MainActor
final class LiveEncoderCameraController: ObservableObject {
    let session = AVCaptureSession()

    @Published var stage: LiveEncoderStage = .binding
    @Published var frameWidth: Int = 0
    @Published var frameHeight: Int = 0
    @Published var targetFps: Int = 60
    @Published var lensPosition: AVCaptureDevice.Position = .back
    @Published var hasTorch: Bool = false
    @Published var torchEnabled: Bool = false
    @Published var focusLocked: Bool = false
    @Published var availableZoomPresets: [LiveCameraZoomPreset] = [.wide]
    @Published var activeZoomPreset: LiveCameraZoomPreset = .wide
    @Published var isSwitchingCamera: Bool = false
    @Published var horizonTiltDegrees: Double?

    @Published var plate: LivePlateCalibrationState?
    @Published var calibrationMode: LiveCalibrationMode = .plate
    @Published var freePointA: ImagePoint?
    @Published var freePointB: ImagePoint?
    @Published var freeReferenceLengthCm: Double = LiveFreePointCalibration.defaultReferenceLengthCm
    @Published var freePointTooClose: Bool = false
    /// True while the free reference text field holds an invalid value; target
    /// lock is blocked and the previous valid calibration is not reused.
    @Published var freeReferenceInvalid: Bool = false
    @Published var freeSeedQuality: FreePointSeedQuality?
    @Published var obliqueConfirmed: Bool = false
    @Published var detectingPlate: Bool = false
    @Published var statusMessage: String?

    @Published private(set) var telemetry = LiveTrackingTelemetry()
    var observedFps: Double { telemetry.observedFps }
    var trackingStatus: TrackingStatus? { telemetry.trackingStatus }
    var currentCenter: TrackingPoint? { telemetry.currentCenter }
    var recentTrail: [TrackingPoint] { telemetry.recentTrail }
    var phase: LiveMovementPhase { telemetry.phase }
    var currentVelocityMps: Double? { telemetry.currentVelocityMps }
    var velocityHistory: LiveVelocityHistory { telemetry.velocityHistory }
    var repetitions: [LiveEncoderRep] { telemetry.repetitions }
    var bestMcvMps: Double? { telemetry.bestMcvMps }
    var latestVelocityLossPercent: Double? { telemetry.latestVelocityLossPercent }
    var autoStopCountdownSec: Int? { telemetry.autoStopCountdownSec }
    var bottomPauseElapsedSec: Double? { telemetry.bottomPauseElapsedSec }
    var liveBarPath: LiveBarPathSnapshot? { telemetry.liveBarPath }

    @Published var finalAnalysis: EncoderAnalysis?
    @Published var recordedVideoURL: URL?
    @Published var videoRecordingUnavailable: Bool = false

    var onRepCompleted: ((LiveEncoderRep) -> Void)?
    var onEccentricPauseReached: (() -> Void)?
    var onTrackingLost: (() -> Void)?
    var onAutoStop: (() -> Void)?

    private let sessionQueue = DispatchQueue(label: "org.openjump.live.session")
    private let videoQueue = DispatchQueue(label: "org.openjump.live.video", qos: .userInteractive)
    private let processor = LiveFrameProcessor()
    private let lifecycleBox = LiveLifecycleBox()
    private var activeDevice: AVCaptureDevice?
    private var videoOutput: AVCaptureVideoDataOutput?
    private var autoLockedFocusForSet = false
    private var plateDiameterCm: Double = 45.0
    private var configured = false
    private var stopped = false
    private var horizonEnabled = false
    private var detectToken: UInt64 = 0
    private var sessionGeneration: UInt64 = 0
    private var prevTrackingStatus: TrackingStatus?
    private var currentOrientation: AVCaptureVideoOrientation = .portrait

    init() {
        processor.onFrameSize = { [weak self] w, h in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.frameWidth = w
                self.frameHeight = h
            }
        }
        processor.onAutoPlateDetected = { [weak self] detected in
            Task { @MainActor [weak self] in
                guard let self, self.stage == .calibrating, self.calibrationMode == .plate else { return }
                self.plate = detected
                self.obliqueConfirmed = detected.autoCalibrationAccepted
                self.statusMessage = nil
                self.stage = .ready
                let p = self.processor
                self.videoQueue.async { p.setMode(.ready) }
            }
        }
        processor.onTrackingEvent = { [weak self] event in
            Task { @MainActor [weak self] in
                self?.applyTrackingEvent(event)
            }
        }
    }

    func start(
        plateDiameterCm: Double,
        showHorizonLevel: Bool,
        initialMode: LiveCalibrationMode = .plate
    ) {
        self.plateDiameterCm = plateDiameterCm
        self.stopped = false
        self.sessionGeneration &+= 1
        if plate == nil {
            calibrationMode = initialMode
        }
        installLifecycleObservers()
        let p = processor
        let freeMode = calibrationMode == .freePoint
        videoQueue.async {
            p.setPlateDiameterCm(plateDiameterCm)
            p.setFreePointMode(freeMode)
            p.setMode(.calibrating)
        }
        self.horizonEnabled = showHorizonLevel
        if showHorizonLevel { startHorizonUpdates() } else { stopHorizonUpdates() }

        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            configureAndStartSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor [weak self] in
                    guard let self, !self.stopped else { return }
                    if granted {
                        self.configureAndStartSession()
                    } else {
                        self.stage = .permissionDenied
                    }
                }
            }
        default:
            stage = .permissionDenied
        }
    }

    /// Transfers ownership of the temporary recorded MP4 URL to the caller
    /// without deleting it (so `stop()`/`startNextSet()` won't unlink a file
    /// still being inspected or archived).
    func detachRecordedVideoURL() -> URL? {
        let url = recordedVideoURL
        recordedVideoURL = nil
        return url
    }

    private func installLifecycleObservers() {
        let interruption = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.wasInterruptedNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.stage == .tracking else { return }
                self.stopSet(isBackgrounded: true)
            }
        }
        let interruptionEnded = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.interruptionEndedNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.stopped, self.configured else { return }
                let sess = self.session
                self.sessionQueue.async {
                    if !sess.isRunning { sess.startRunning() }
                }
                if self.horizonEnabled { self.startHorizonUpdates() }
            }
        }
        let background = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.stopHorizonUpdates()
                if self.stage == .tracking {
                    self.stopSet(isBackgrounded: true)
                }
            }
        }
        let foreground = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.stopped, self.configured else { return }
                let sess = self.session
                self.sessionQueue.async {
                    if !sess.isRunning { sess.startRunning() }
                }
                if self.horizonEnabled { self.startHorizonUpdates() }
            }
        }
        lifecycleBox.setObservers(
            interruption: interruption,
            interruptionEnded: interruptionEnded,
            background: background,
            foreground: foreground
        )
    }

    private func removeLifecycleObservers() {
        lifecycleBox.removeObservers()
    }

    private nonisolated static func discardTempRecording(_ url: URL?) {
        guard let url,
              url.standardizedFileURL.path.hasPrefix(FileManager.default.temporaryDirectory.standardizedFileURL.path) else {
            return
        }
        try? FileManager.default.removeItem(at: url)
    }

    private nonisolated static func abortSnapshot(_ snapshot: LiveSetSnapshot?) {
        guard let snapshot else { return }
        if let writer = snapshot.writer, writer.status == .writing || writer.status == .unknown {
            writer.cancelWriting()
        }
        Self.discardTempRecording(snapshot.recordingURL)
    }

    func stop() {
        stopped = true
        sessionGeneration &+= 1
        removeLifecycleObservers()
        stopHorizonUpdates()
        Self.discardTempRecording(recordedVideoURL)
        recordedVideoURL = nil
        let p = processor
        videoQueue.async { p.abortSession() }
        let sess = session
        sessionQueue.async {
            if sess.isRunning {
                sess.stopRunning()
            }
        }
    }

    func setHorizonEnabled(_ enabled: Bool) {
        horizonEnabled = enabled
        if enabled { startHorizonUpdates() } else { stopHorizonUpdates() }
    }

    func updateOrientation(_ orientation: AVCaptureVideoOrientation) {
        guard orientation != currentOrientation else { return }
        guard stage != .tracking && stage != .finalizing else { return }
        currentOrientation = orientation
        if plate != nil || freePointA != nil || freePointB != nil {
            recalibrate()
        }
        let sess = session
        let mirrored = lensPosition == .front
        sessionQueue.async {
            guard let output = sess.outputs.compactMap({ $0 as? AVCaptureVideoDataOutput }).first else { return }
            Self.applyOrientation(orientation, to: output, mirrored: mirrored)
        }
    }

    private func startHorizonUpdates() {
        let motionManager = lifecycleBox.motionManager
        guard motionManager.isDeviceMotionAvailable, !motionManager.isDeviceMotionActive else { return }
        motionManager.deviceMotionUpdateInterval = 0.1
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let g = motion?.gravity else { return }
            let radians: Double
            switch self.currentOrientation {
            case .portrait:
                radians = atan2(g.x, -g.y)
            case .portraitUpsideDown:
                radians = atan2(-g.x, g.y)
            case .landscapeRight:
                radians = atan2(-g.y, -g.x)
            case .landscapeLeft:
                radians = atan2(g.y, g.x)
            @unknown default:
                radians = atan2(g.x, -g.y)
            }
            let deg = radians * 180.0 / .pi
            let clamped = max(min(deg, 90.0), -90.0)
            self.horizonTiltDegrees = clamped
        }
    }

    private func stopHorizonUpdates() {
        lifecycleBox.stopMotion()
        horizonTiltDegrees = nil
    }

    private func configureAndStartSession() {
        let position = lensPosition
        let orientation = currentOrientation
        let sess = session
        let p = processor
        let vQueue = videoQueue
        let alreadyConfigured = configured
        stage = .binding
        sessionQueue.async { [weak self] in
            if !alreadyConfigured {
                sess.beginConfiguration()

                guard let device = Self.selectCamera(position: position),
                      let input = try? AVCaptureDeviceInput(device: device),
                      sess.canAddInput(input) else {
                    sess.commitConfiguration()
                    Task { @MainActor [weak self] in
                        self?.stage = .error(JumpVideoCaptureStrings.configurationFailed)
                    }
                    return
                }
                sess.addInput(input)

                let output = AVCaptureVideoDataOutput()
                output.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                ]
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(p, queue: vQueue)
                guard sess.canAddOutput(output) else {
                    sess.removeInput(input)
                    sess.commitConfiguration()
                    Task { @MainActor [weak self] in
                        self?.stage = .error(JumpVideoCaptureStrings.configurationFailed)
                    }
                    return
                }
                sess.addOutput(output)
                Self.applyOrientation(orientation, to: output, mirrored: position == .front)
                let selectedFormat = Self.selectBestFormat(on: device)
                _ = Self.applyFormat(selectedFormat, to: device, in: sess)
                sess.commitConfiguration()
                let chosenFps = Self.reconfirmFrameDuration(selectedFormat, on: device)

                let hasTorch = device.hasTorch
                let zoomPresets = Self.availablePresets(position: position, wideDevice: device)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.activeDevice = device
                    self.videoOutput = output
                    self.configured = true
                    self.targetFps = chosenFps
                    self.hasTorch = hasTorch
                    self.availableZoomPresets = zoomPresets
                    self.activeZoomPreset = .wide
                    self.torchEnabled = false
                    self.focusLocked = false
                }
            }
            if !sess.isRunning {
                sess.startRunning()
            }
            Task { @MainActor [weak self] in
                guard let self, !self.stopped else { return }
                let nextStage: LiveEncoderStage = self.plate == nil ? .calibrating : .ready
                let nextMode: LiveFrameProcessor.Mode = self.plate == nil ? .calibrating : .ready
                self.stage = nextStage
                vQueue.async { p.setMode(nextMode) }
            }
        }
    }

    func flipCamera() {
        guard !isSwitchingCamera else { return }
        let nextPos: AVCaptureDevice.Position = (lensPosition == .back) ? .front : .back
        let orientation = currentOrientation
        isSwitchingCamera = true
        let sess = session
        let p = processor
        videoQueue.async { p.invalidateCachedFrame() }
        sessionQueue.async { [weak self] in
            guard let device = Self.selectCamera(position: nextPos),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                Task { @MainActor [weak self] in self?.isSwitchingCamera = false }
                return
            }
            sess.beginConfiguration()
            let previousInputs = sess.inputs
            for old in previousInputs { sess.removeInput(old) }
            guard sess.canAddInput(input) else {
                for old in previousInputs where sess.canAddInput(old) { sess.addInput(old) }
                sess.commitConfiguration()
                Task { @MainActor [weak self] in self?.isSwitchingCamera = false }
                return
            }
            sess.addInput(input)
            if let output = sess.outputs.compactMap({ $0 as? AVCaptureVideoDataOutput }).first {
                Self.applyOrientation(orientation, to: output, mirrored: nextPos == .front)
            }
            let selectedFormat = Self.selectBestFormat(on: device)
            _ = Self.applyFormat(selectedFormat, to: device, in: sess)
            sess.commitConfiguration()
            let fps = Self.reconfirmFrameDuration(selectedFormat, on: device)
            let hasTorch = device.hasTorch
            let zoomPresets = Self.availablePresets(position: nextPos, wideDevice: device)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lensPosition = nextPos
                self.torchEnabled = false
                self.focusLocked = false
                self.autoLockedFocusForSet = false
                self.activeDevice = device
                self.targetFps = fps
                self.hasTorch = hasTorch
                self.availableZoomPresets = zoomPresets
                self.activeZoomPreset = .wide
                self.isSwitchingCamera = false
                self.recalibrate()
            }
        }
    }

    func setZoomPreset(_ preset: LiveCameraZoomPreset) {
        guard !isSwitchingCamera else { return }
        guard stage == .calibrating || stage == .ready else { return }
        guard lensPosition == .back, preset != activeZoomPreset, availableZoomPresets.contains(preset) else { return }
        let orientation = currentOrientation
        let sess = session
        let p = processor
        isSwitchingCamera = true
        videoQueue.async { p.invalidateCachedFrame() }
        sessionQueue.async { [weak self] in
            let desiredDevice: AVCaptureDevice?
            if preset == .ultraWide {
                desiredDevice = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back)
            } else {
                desiredDevice = Self.selectCamera(position: .back)
            }
            guard let device = desiredDevice,
                  let input = try? AVCaptureDeviceInput(device: device) else {
                Task { @MainActor [weak self] in self?.isSwitchingCamera = false }
                return
            }
            sess.beginConfiguration()
            let previousInputs = sess.inputs
            for old in previousInputs { sess.removeInput(old) }
            guard sess.canAddInput(input) else {
                for old in previousInputs where sess.canAddInput(old) { sess.addInput(old) }
                sess.commitConfiguration()
                Task { @MainActor [weak self] in self?.isSwitchingCamera = false }
                return
            }
            sess.addInput(input)
            if let output = sess.outputs.compactMap({ $0 as? AVCaptureVideoDataOutput }).first {
                Self.applyOrientation(orientation, to: output, mirrored: false)
            }
            let selectedFormat = Self.selectBestFormat(on: device)
            _ = Self.applyFormat(selectedFormat, to: device, in: sess)
            let targetZoom: CGFloat = preset == .tele2x ? min(2.0, device.activeFormat.videoMaxZoomFactor) : 1.0
            try? device.lockForConfiguration()
            device.videoZoomFactor = max(1.0, targetZoom)
            device.unlockForConfiguration()
            sess.commitConfiguration()
            let fps = Self.reconfirmFrameDuration(selectedFormat, on: device)
            let reconfirmedZoom: CGFloat = preset == .tele2x ? min(2.0, device.activeFormat.videoMaxZoomFactor) : 1.0
            if abs(device.videoZoomFactor - max(1.0, reconfirmedZoom)) > 0.01 {
                try? device.lockForConfiguration()
                device.videoZoomFactor = max(1.0, reconfirmedZoom)
                device.unlockForConfiguration()
            }
            let hasTorch = device.hasTorch
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.torchEnabled = false
                self.focusLocked = false
                self.autoLockedFocusForSet = false
                self.activeZoomPreset = preset
                self.activeDevice = device
                self.targetFps = fps
                self.hasTorch = hasTorch
                self.isSwitchingCamera = false
                self.recalibrate()
            }
        }
    }

    func toggleTorch() {
        guard let device = activeDevice, device.hasTorch else { return }
        let next = !torchEnabled
        sessionQueue.async { [weak self] in
            var applied = false
            do {
                try device.lockForConfiguration()
                if device.hasTorch {
                    device.torchMode = next ? .on : .off
                    applied = true
                }
                device.unlockForConfiguration()
            } catch {
                applied = false
            }
            if applied {
                Task { @MainActor [weak self] in
                    guard let self, self.activeDevice === device else { return }
                    self.torchEnabled = next
                }
            }
        }
    }

    func toggleFocusLock() {
        autoLockedFocusForSet = false
        applyFocusExposureLock(!focusLocked, isAuto: false)
    }

    private func applyFocusExposureLock(_ locked: Bool, isAuto: Bool) {
        guard let device = activeDevice else { return }
        sessionQueue.async { [weak self] in
            var applied = false
            do {
                try device.lockForConfiguration()
                if locked {
                    if device.isFocusModeSupported(.locked) { device.focusMode = .locked }
                    if device.isExposureModeSupported(.locked) { device.exposureMode = .locked }
                } else {
                    if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
                    if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
                }
                device.unlockForConfiguration()
                applied = true
            } catch {
                applied = false
            }
            if applied {
                Task { @MainActor [weak self] in
                    guard let self, self.activeDevice === device else { return }
                    self.focusLocked = locked
                    if isAuto {
                        self.autoLockedFocusForSet = locked
                    }
                }
            }
        }
    }

    // MARK: - Calibration

    func detectPlate(atFramePoint pt: TrackingPoint, notFoundMessage: String) {
        guard stage == .calibrating, calibrationMode == .plate else { return }
        detectingPlate = true
        statusMessage = nil
        detectToken &+= 1
        let token = detectToken
        let p = processor
        let gen = sessionGeneration
        let vQueue = videoQueue
        let completion: @Sendable (LivePlateCalibrationState?) -> Void = { [weak self] result in
            Task { @MainActor in
                guard let self, self.sessionGeneration == gen, self.detectToken == token,
                      self.stage == .calibrating, self.calibrationMode == .plate else { return }
                self.detectingPlate = false
                if let result {
                    self.plate = result
                    self.obliqueConfirmed = result.autoCalibrationAccepted
                    self.stage = .ready
                    self.videoQueue.async { p.setMode(.ready) }
                } else {
                    self.statusMessage = notFoundMessage
                }
            }
        }
        vQueue.async {
            p.requestAssistedDetect(hint: pt, completion: completion)
        }
        // Safety release in case the session stalls before delivering a fresh frame.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let self, self.sessionGeneration == gen, self.detectToken == token, self.detectingPlate else { return }
            self.detectingPlate = false
            self.statusMessage = notFoundMessage
        }
    }

    /// Switches between plate detection and free-point A/B/target calibration.
    /// Tracking/recovery is blocked; any prior calibration is cleared so a
    /// stale plate never seeds free tracking (and vice versa).
    func setCalibrationMode(_ mode: LiveCalibrationMode) {
        guard stage == .calibrating else { return }
        guard calibrationMode != mode else { return }
        calibrationMode = mode
        plate = nil
        obliqueConfirmed = false
        freePointA = nil
        freePointB = nil
        freePointTooClose = false
        freeReferenceInvalid = false
        freeSeedQuality = nil
        statusMessage = nil
        telemetry.currentCenter = nil
        telemetry.trackingStatus = nil
        stage = .calibrating
        let p = processor
        let freeMode = mode == .freePoint
        videoQueue.async {
            p.setFreePointMode(freeMode)
            p.setMode(.calibrating)
        }
    }

    /// Free-point reference length in cm; valid 10...300. Rebuilds the A→B
    /// calibration immediately when a free target is already locked.
    @discardableResult
    func setFreeReferenceLengthCm(_ cm: Double) -> Bool {
        guard LiveFreePointCalibration.isValidReferenceLengthCm(cm) else {
            freeReferenceInvalid = true
            return false
        }
        freeReferenceLengthCm = cm
        freeReferenceInvalid = false
        freePointTooClose = false
        if let current = plate, current.isFreePoint,
           let updated = current.updated(plateDiameterCm: cm) {
            plate = updated
        }
        return true
    }

    /// Validates raw reference input; invalid input blocks target lock.
    @discardableResult
    func updateFreeReferenceInput(_ value: Double?) -> Bool {
        guard let value else {
            freeReferenceInvalid = true
            return false
        }
        return setFreeReferenceLengthCm(value)
    }

    /// One tap in free-point mode during calibrating: first A, then B
    /// (>= 16 px apart), then a third tap locks the target reticle and enters
    /// READY. In READY taps are ignored so users never accidentally teleport
    /// the calibrated target (drag the reticle or use fine-adjust instead).
    /// Tapping during a LOST track re-locks at the tapped point.
    func handleFreeTap(at framePoint: TrackingPoint) {
        guard calibrationMode == .freePoint || plate?.isFreePoint == true else { return }
        if stage == .tracking {
            if LiveFreePointCalibration.canRelockFreePoint(
                isTracking: true, isLost: trackingStatus == .lost
            ) {
                relockFreePoint(at: framePoint)
            }
            return
        }
        guard stage == .calibrating, calibrationMode == .freePoint else { return }
        // Invalid reference input blocks target lock (A/B can still be set).
        if freePointA != nil, freePointB != nil, freeReferenceInvalid { return }
        let outcome = freePointTap(
            ImagePoint(x: framePoint.x, y: framePoint.y),
            pointA: freePointA,
            pointB: freePointB,
            frameWidth: frameWidth,
            frameHeight: frameHeight,
            referenceLengthCm: freeReferenceLengthCm
        )
        switch outcome {
        case .pointA(let a):
            freePointA = a
            freePointB = nil
            freePointTooClose = false
            statusMessage = nil
        case .pointB(let b):
            freePointB = b
            freePointTooClose = false
            statusMessage = nil
        case .tooClose:
            freePointTooClose = true
        case .target(let center, let calibration, let reticle):
            guard !freeReferenceInvalid else { return }
            let target = TrackingPoint(x: center.x, y: center.y)
            let state = LivePlateCalibrationState.freePoint(
                center: target,
                calibration: calibration,
                referenceLengthCm: freeReferenceLengthCm,
                reticleDiameterPx: reticle
            )
            plate = state
            telemetry.currentCenter = target
            obliqueConfirmed = true
            freePointTooClose = false
            statusMessage = nil
            stage = .ready
            let p = processor
            videoQueue.async { p.setMode(.ready) }
            refreshFreeSeedQuality(for: target)
        case .invalid:
            break
        }
    }

    private func refreshFreeSeedQuality(for center: TrackingPoint) {
        let p = processor
        videoQueue.async { [weak self] in
            let quality = p.evaluateFreeSeedQuality(at: center)
            Task { @MainActor [weak self] in
                guard let self, self.stage == .ready, self.plate?.isFreePoint == true else { return }
                self.freeSeedQuality = quality
            }
        }
    }

    func finishFreeTargetDrag() {
        guard stage == .ready, let current = plate, current.isFreePoint else { return }
        refreshFreeSeedQuality(for: current.center)
    }

    func moveFreePointA(to framePoint: TrackingPoint) {
        guard stage == .calibrating || stage == .ready else { return }
        guard calibrationMode == .freePoint || plate?.isFreePoint == true else { return }
        guard let clamped = LiveFreePointCalibration.clampTarget(
            ImagePoint(x: framePoint.x, y: framePoint.y), width: frameWidth, height: frameHeight
        ) else { return }
        if let b = freePointB,
           hypot(b.x - clamped.x, b.y - clamped.y) < LiveFreePointCalibration.minimumSeparationPx {
            freePointTooClose = true
            return
        }
        freePointA = clamped
        freePointTooClose = false
        rebuildFreePlateIfReady()
    }

    func moveFreePointB(to framePoint: TrackingPoint) {
        guard stage == .calibrating || stage == .ready else { return }
        guard calibrationMode == .freePoint || plate?.isFreePoint == true else { return }
        guard let clamped = LiveFreePointCalibration.clampTarget(
            ImagePoint(x: framePoint.x, y: framePoint.y), width: frameWidth, height: frameHeight
        ) else { return }
        if let a = freePointA,
           hypot(clamped.x - a.x, clamped.y - a.y) < LiveFreePointCalibration.minimumSeparationPx {
            freePointTooClose = true
            return
        }
        freePointB = clamped
        freePointTooClose = false
        rebuildFreePlateIfReady()
    }

    private func rebuildFreePlateIfReady() {
        guard let current = plate, current.isFreePoint,
              let a = freePointA, let b = freePointB,
              let cal = LiveFreePointCalibration.makeCalibration(
                  pointA: a, pointB: b, referenceLengthCm: freeReferenceLengthCm
              ) else { return }
        plate = LivePlateCalibrationState.freePoint(
            center: current.center,
            calibration: cal,
            referenceLengthCm: freeReferenceLengthCm,
            reticleDiameterPx: current.majorAxisPx
        )
    }

    func nudgeFreePoint(_ target: LiveFreeNudgeTarget, dx: Double, dy: Double) {
        switch target {
        case .pointA:
            guard let a = freePointA else { return }
            moveFreePointA(to: TrackingPoint(x: a.x + dx, y: a.y + dy))
        case .pointB:
            guard let b = freePointB else { return }
            moveFreePointB(to: TrackingPoint(x: b.x + dx, y: b.y + dy))
        case .target:
            guard let current = plate, current.isFreePoint else { return }
            let next = TrackingPoint(x: current.center.x + dx, y: current.center.y + dy)
            movePlateCenter(to: next)
            refreshFreeSeedQuality(for: plate?.center ?? next)
        }
    }

    /// Re-locks free-point tracking at the tapped point; subsequent frames seed
    /// a fresh template at that position without auto re-acquire.
    func relockFreePoint(at framePoint: TrackingPoint) {
        guard calibrationMode == .freePoint || plate?.isFreePoint == true else { return }
        guard stage == .tracking, trackingStatus == .lost else { return }
        guard let clamped = LiveFreePointCalibration.clampTarget(
            ImagePoint(x: framePoint.x, y: framePoint.y), width: frameWidth, height: frameHeight
        ) else { return }
        let point = TrackingPoint(x: clamped.x, y: clamped.y)
        let p = processor
        videoQueue.async { p.relock(at: point) }
    }

    func clearFreeCalibrationPoints() {
        guard stage != .tracking && stage != .finalizing && stage != .summary else { return }
        plate = nil
        freePointA = nil
        freePointB = nil
        freePointTooClose = false
        freeReferenceInvalid = false
        freeSeedQuality = nil
        obliqueConfirmed = false
        statusMessage = nil
        telemetry.currentCenter = nil
        telemetry.trackingStatus = nil
        stage = .calibrating
        let p = processor
        videoQueue.async { p.setMode(.calibrating) }
    }

    func setManualPlate(center: TrackingPoint, diameterPx: Double) {
        guard let manual = LivePlateCalibrationState.manual(
            center: center,
            diameterPx: diameterPx,
            plateDiameterCm: plateDiameterCm
        ) else { return }
        plate = manual
        obliqueConfirmed = true
        statusMessage = nil
        stage = .ready
        let p = processor
        videoQueue.async { p.setMode(.ready) }
    }

    func movePlateCenter(to center: TrackingPoint) {
        guard let current = plate else { return }
        if current.isFreePoint {
            guard let target = LiveFreePointCalibration.clampTarget(
                ImagePoint(x: center.x, y: center.y), width: frameWidth, height: frameHeight
            ), let updated = current.updated(center: TrackingPoint(x: target.x, y: target.y)) else { return }
            plate = updated
            telemetry.currentCenter = updated.center
            return
        }
        let clamped = TrackingPoint(
            x: min(max(center.x, 0), Double(max(frameWidth, 1))),
            y: min(max(center.y, 0), Double(max(frameHeight, 1)))
        )
        if let updated = current.updated(center: clamped) {
            plate = updated
        }
    }

    func adjustPlateDiameter(deltaPx: Double) {
        guard let current = plate else { return }
        let ratio = max(current.minorAxisPx / max(current.majorAxisPx, 1), 0.3)
        let nextMajor = max(current.majorAxisPx + deltaPx, 24.0)
        let nextMinor = min(max(nextMajor * ratio, 16.0), nextMajor)
        if let updated = current.updated(majorAxisPx: nextMajor, minorAxisPx: nextMinor) {
            plate = updated
            if !updated.autoCalibrationAccepted {
                obliqueConfirmed = false
            }
        }
    }

    /// Updates full plate ellipse axes and orientation from the interactive
    /// major/minor rim handles, normalizing and clamping within frame bounds.
    func updatePlateEllipse(
        center: TrackingPoint,
        majorAxisPx: Double,
        minorAxisPx: Double,
        angleRadians: Double
    ) {
        guard let current = plate, !current.isFreePoint, frameWidth > 0, frameHeight > 0 else { return }
        let normalized = PlateProposalGeometry.normalizeEllipseAxes(
            axis1DiameterPx: max(majorAxisPx, minorAxisPx),
            axis2DiameterPx: min(majorAxisPx, minorAxisPx),
            axis1AngleRadians: angleRadians
        )
        guard let clamped = PlateProposalGeometry.boundedEllipseGeometry(
            center: ImagePoint(x: center.x, y: center.y),
            requestedMajorAxisPx: normalized.majorAxisPx,
            requestedMinorAxisPx: normalized.minorAxisPx,
            angleRadians: normalized.angleRadians,
            width: frameWidth,
            height: frameHeight
        ) else { return }
        if let updated = current.updated(
            center: TrackingPoint(x: clamped.center.x, y: clamped.center.y),
            majorAxisPx: clamped.majorAxisPx,
            minorAxisPx: clamped.minorAxisPx,
            angleRadians: normalized.angleRadians
        ) {
            plate = updated
            if !updated.autoCalibrationAccepted {
                obliqueConfirmed = false
            }
        }
    }

    func updatePlateDiameterCm(_ cm: Double) {
        if plate?.isFreePoint == true {
            setFreeReferenceLengthCm(cm)
            return
        }
        plateDiameterCm = cm
        let p = processor
        videoQueue.async { p.setPlateDiameterCm(cm) }
        if let current = plate, let updated = current.updated(plateDiameterCm: cm) {
            plate = updated
        }
    }

    func recalibrate() {
        detectToken &+= 1
        detectingPlate = false
        if autoLockedFocusForSet {
            applyFocusExposureLock(false, isAuto: true)
        }
        plate = nil
        obliqueConfirmed = false
        statusMessage = nil
        freePointA = nil
        freePointB = nil
        freePointTooClose = false
        freeReferenceInvalid = false
        freeSeedQuality = nil
        telemetry = LiveTrackingTelemetry()
        finalAnalysis = nil
        videoRecordingUnavailable = false
        Self.discardTempRecording(recordedVideoURL)
        recordedVideoURL = nil
        stage = .calibrating
        let p = processor
        videoQueue.async {
            p.invalidateCachedFrame()
            p.setMode(.calibrating)
        }
    }

    // MARK: - Live tracking

    func startSet(exercise: EncoderExercise, loadKg: Double, alertConfig: LiveEncoderAlertConfig) {
        guard let plate, let setup = try? EncoderSetup(exercise: exercise, loadKg: loadKg) else { return }
        if !plate.autoCalibrationAccepted && !obliqueConfirmed { return }
        if alertConfig.autoLockFocusDuringSet && !focusLocked {
            applyFocusExposureLock(true, isAuto: true)
        }
        var fresh = LiveTrackingTelemetry()
        fresh.trackingStatus = .tracked
        fresh.currentCenter = plate.center
        telemetry = fresh
        prevTrackingStatus = .tracked
        finalAnalysis = nil
        videoRecordingUnavailable = false
        Self.discardTempRecording(recordedVideoURL)
        recordedVideoURL = nil
        freeSeedQuality = nil
        statusMessage = nil
        stage = .tracking

        let p = processor
        videoQueue.async {
            p.beginTracking(
                setup: setup,
                plate: plate,
                alertConfig: alertConfig,
                recordVideo: alertConfig.recordVideo
            )
        }
    }

    func updateAlertConfig(_ config: LiveEncoderAlertConfig) {
        let p = processor
        videoQueue.async { p.updateAlertConfig(config) }
    }

    func stopSet(isBackgrounded: Bool = false) {
        guard stage == .tracking else { return }
        if autoLockedFocusForSet {
            applyFocusExposureLock(false, isAuto: true)
        }
        stage = .finalizing
        var next = telemetry
        next.autoStopCountdownSec = nil
        next.bottomPauseElapsedSec = nil
        telemetry = next
        let gen = sessionGeneration
        let p = processor
        let bgLease = BackgroundTaskLease.begin(name: "OpenJumpLiveEncoderFinalize")
        videoQueue.async { [weak self] in
            let snapshot = p.finishTracking()
            guard self != nil else {
                Self.abortSnapshot(snapshot)
                bgLease.end()
                return
            }
            Task { [weak self] in
                defer { bgLease.end() }
                guard let self else {
                    Self.abortSnapshot(snapshot)
                    return
                }
                let (analysis, videoURL, unavailable) = await Self.finalizeSnapshot(snapshot, isBackgrounded: isBackgrounded)
                await MainActor.run {
                    if self.stopped || self.sessionGeneration != gen {
                        Self.discardTempRecording(videoURL)
                        return
                    }
                    self.finalAnalysis = analysis
                    self.recordedVideoURL = videoURL
                    self.videoRecordingUnavailable = unavailable
                    self.stage = .summary
                }
            }
        }
    }

    func startNextSet() {
        if autoLockedFocusForSet {
            applyFocusExposureLock(false, isAuto: true)
        }
        sessionGeneration &+= 1
        telemetry = LiveTrackingTelemetry()
        finalAnalysis = nil
        videoRecordingUnavailable = false
        Self.discardTempRecording(recordedVideoURL)
        recordedVideoURL = nil
        let nextMode: LiveFrameProcessor.Mode = plate == nil ? .calibrating : .ready
        stage = plate == nil ? .calibrating : .ready
        let p = processor
        videoQueue.async { p.setMode(nextMode) }
    }

    private func applyTrackingEvent(_ event: LiveFrameEvent) {
        guard stage == .tracking else { return }
        let u = event.update
        var next = telemetry
        next.observedFps = u.observedFps
        next.trackingStatus = u.trackingStatus
        next.currentCenter = event.currentCenter
        next.recentTrail = event.recentTrail
        next.phase = u.phase
        next.currentVelocityMps = u.currentVelocityMps
        // Lost frames echo the last smoothed velocity; do not append them or
        // the chart would fabricate a sustained plateau while tracking is lost.
        next.velocityHistory.append(u.currentVelocityMps, trackingStatus: u.trackingStatus)
        next.repetitions = u.repetitions
        next.bestMcvMps = u.bestMcvMps
        next.latestVelocityLossPercent = u.latestVelocityLossPercent
        next.autoStopCountdownSec = u.autoStopCountdownSec
        next.bottomPauseElapsedSec = u.bottomPauseElapsedSec
        next.liveBarPath = u.liveBarPath
        telemetry = next

        if u.trackingStatus == .lost && prevTrackingStatus != .lost {
            onTrackingLost?()
        }
        prevTrackingStatus = u.trackingStatus

        if u.eccentricPauseCueTriggered {
            onEccentricPauseReached?()
        }
        if let rep = u.newlyCompletedRep {
            onRepCompleted?(rep)
        }
        if u.autoStopTriggered {
            onAutoStop?()
            stopSet()
        }
    }

    private static func finalizeSnapshot(_ snapshot: LiveSetSnapshot?, isBackgrounded: Bool) async -> (EncoderAnalysis?, URL?, Bool) {
        guard let snapshot else { return (nil, nil, false) }
        var finishedURL: URL?
        if let writer = snapshot.writer, let input = snapshot.writerInput {
            if writer.status == .writing {
                input.markAsFinished()
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    writer.finishWriting { cont.resume() }
                }
                if writer.status == .completed, let url = snapshot.recordingURL {
                    finishedURL = url
                } else {
                    Self.discardTempRecording(snapshot.recordingURL)
                }
            } else {
                if writer.status == .unknown {
                    writer.cancelWriting()
                }
                Self.discardTempRecording(snapshot.recordingURL)
            }
        }

        if let url = finishedURL,
           let inspection = await EncoderVideoTracker.inspectVideo(url: url),
           let videoIndex = try? VideoFrameIndex(
               frameTimesUs: inspection.frameTimesUs,
               durationUs: inspection.durationUs,
               width: inspection.width,
               height: inspection.height,
               rotationDegrees: 0
           ),
           let aligned = LiveRecordedVideoAligner.align(
               calibration: snapshot.engine.calibration,
               observations: snapshot.engine.snapshotObservations(),
               trackingWidth: snapshot.trackingWidth,
               trackingHeight: snapshot.trackingHeight,
               videoIndex: videoIndex,
               recordingStartSensorTsUs: snapshot.recordingStartSensorTsUs
           ),
           let alignedAnalysis = snapshot.engine.buildFinalAnalysisFromAligned(
               setup: snapshot.setup,
               alignedCalibration: aligned.calibration,
               alignedObservations: aligned.observations,
               sourceOrdinals: aligned.sourceOrdinals
           ) {
            // Trim idle dead-air from the recorded MP4 when it exceeds active reps by > 2 s.
            // Skip hardware re-encoding when finalizing from background/interruption.
            if !isBackgrounded,
               !alignedAnalysis.repetitions.isEmpty,
               let firstPts = alignedAnalysis.samples.first?.sourcePtsUs,
               let lastPts = alignedAnalysis.samples.last?.sourcePtsUs,
               inspection.durationUs - (lastPts - firstPts) > 2_000_000 {
                let trimStartUs = max(firstPts - 500_000, 0)
                let trimEndUs = min(lastPts + 500_000, inspection.durationUs)
                if let trimmedURL = await Self.trimRecordedVideo(url: url, startUs: trimStartUs, endUs: trimEndUs),
                   let trimmedInspection = await EncoderVideoTracker.inspectVideo(url: trimmedURL),
                   abs(trimmedInspection.durationUs - (trimEndUs - trimStartUs)) <= 120_000,
                   let trimmedIndex = try? VideoFrameIndex(
                       frameTimesUs: trimmedInspection.frameTimesUs,
                       durationUs: trimmedInspection.durationUs,
                       width: trimmedInspection.width,
                       height: trimmedInspection.height,
                       rotationDegrees: 0
                   ) {
                    let shiftedStartUs = snapshot.recordingStartSensorTsUs.map { $0 + trimStartUs }
                    if let trimmedAligned = LiveRecordedVideoAligner.align(
                        calibration: snapshot.engine.calibration,
                        observations: snapshot.engine.snapshotObservations(),
                        trackingWidth: snapshot.trackingWidth,
                        trackingHeight: snapshot.trackingHeight,
                        videoIndex: trimmedIndex,
                        recordingStartSensorTsUs: shiftedStartUs
                    ),
                       let trimmedAnalysis = snapshot.engine.buildFinalAnalysisFromAligned(
                           setup: snapshot.setup,
                           alignedCalibration: trimmedAligned.calibration,
                           alignedObservations: trimmedAligned.observations,
                           sourceOrdinals: trimmedAligned.sourceOrdinals
                       ),
                       trimmedAnalysis.repetitions.count >= alignedAnalysis.repetitions.count {
                        Self.discardTempRecording(url)
                        return (trimmedAnalysis, trimmedURL, false)
                    }
                    Self.discardTempRecording(trimmedURL)
                }
            }
            return (alignedAnalysis, url, false)
        }

        // Never pair a 640px-coordinate fallback analysis with a 1280px MP4
        // (would draw a half-size shifted trajectory overlay).
        Self.discardTempRecording(finishedURL)
        let fallback = snapshot.engine.buildFinalAnalysis(setup: snapshot.setup)
        return (fallback, nil, snapshot.recordingRequested)
    }

    private nonisolated static func trimRecordedVideo(url: URL, startUs: Int64, endUs: Int64) async -> URL? {
        guard endUs > startUs + 250_000 else { return nil }
        let asset = AVURLAsset(url: url)
        // Use frame-accurate hardware transcoding (preserving native portrait/landscape
        // resolution) instead of passthrough, which snaps backward to keyframes and
        // desynchronizes the aligned trajectory overlay.
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            return nil
        }
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-live-trim-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: outURL)
        session.outputURL = outURL
        session.outputFileType = .mp4
        session.timeRange = CMTimeRange(
            start: CMTime(value: startUs, timescale: 1_000_000),
            duration: CMTime(value: endUs - startUs, timescale: 1_000_000)
        )
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { cont.resume() }
        }
        if session.status == .completed {
            return outURL
        }
        try? FileManager.default.removeItem(at: outURL)
        return nil
    }

    // MARK: - Device selection helpers

    private nonisolated static func availablePresets(
        position: AVCaptureDevice.Position,
        wideDevice: AVCaptureDevice
    ) -> [LiveCameraZoomPreset] {
        guard position == .back else { return [.wide] }
        var presets: [LiveCameraZoomPreset] = []
        if AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) != nil {
            presets.append(.ultraWide)
        }
        presets.append(.wide)
        if wideDevice.activeFormat.videoMaxZoomFactor >= 2.0 {
            presets.append(.tele2x)
        }
        return presets
    }

    private nonisolated static func selectCamera(position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) {
            return device
        }
        return AVCaptureDevice.default(for: .video)
    }

    private struct SelectedCameraFormat {
        let format: AVCaptureDevice.Format
        let duration: CMTime
        let fps: Int
    }

    private nonisolated static func selectBestFormat(on device: AVCaptureDevice) -> SelectedCameraFormat? {
        var bestFormat: AVCaptureDevice.Format?
        var bestRange: AVFrameRateRange?
        var bestScore = -1
        var chosenFps = 30

        for format in device.formats {
            let desc = format.formatDescription
            let dims = CMVideoFormatDescriptionGetDimensions(desc)
            let w = Int(dims.width)
            let h = Int(dims.height)
            guard h >= 720 && h <= 1080 && w >= 720 && w <= 1920 else { continue }
            let subType = CMFormatDescriptionGetMediaSubType(desc)
            let pixelBonus: Int
            if subType == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange {
                pixelBonus = 205
            } else if subType == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange {
                pixelBonus = 200
            } else {
                pixelBonus = 0
            }
            let resBonus = (h == 720 || w == 1280) ? 10 : 5
            for range in format.videoSupportedFrameRateRanges {
                let supports60 = range.minFrameRate <= 60.0 && range.maxFrameRate >= 60.0
                let supports30 = range.minFrameRate <= 30.0 && range.maxFrameRate >= 30.0
                let fps = supports60 ? 60 : (supports30 ? 30 : 0)
                if fps == 0 { continue }
                let score = fps * 100 + pixelBonus + resBonus
                if score > bestScore {
                    bestScore = score
                    bestFormat = format
                    bestRange = range
                    chosenFps = fps
                }
            }
        }

        guard let bestFormat, let bestRange else { return nil }
        var duration = CMTime(value: 1, timescale: CMTimeScale(chosenFps))
        if CMTimeCompare(duration, bestRange.minFrameDuration) < 0 {
            duration = bestRange.minFrameDuration
        } else if CMTimeCompare(duration, bestRange.maxFrameDuration) > 0 {
            duration = bestRange.maxFrameDuration
        }
        return SelectedCameraFormat(format: bestFormat, duration: duration, fps: chosenFps)
    }

    private nonisolated static func applyFormat(
        _ selected: SelectedCameraFormat?,
        to device: AVCaptureDevice,
        in session: AVCaptureSession
    ) -> Int {
        if let selected {
            if session.canSetSessionPreset(.inputPriority) {
                session.sessionPreset = .inputPriority
            }
            do {
                try device.lockForConfiguration()
                device.activeFormat = selected.format
                device.activeVideoMinFrameDuration = selected.duration
                device.activeVideoMaxFrameDuration = selected.duration
                if device.activeFormat.isVideoHDRSupported {
                    device.automaticallyAdjustsVideoHDREnabled = false
                    device.isVideoHDREnabled = false
                }
                device.unlockForConfiguration()
                return selected.fps
            } catch {
                // Fall through to preset fallback below.
            }
        }
        if device.supportsSessionPreset(.hd1280x720) && session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }
        do {
            try device.lockForConfiguration()
            if device.activeFormat.isVideoHDRSupported {
                device.automaticallyAdjustsVideoHDREnabled = false
                device.isVideoHDREnabled = false
            }
            device.unlockForConfiguration()
        } catch {
            // Best-effort HDR disable on fallback preset.
        }
        return 30
    }

    private nonisolated static func reconfirmFrameDuration(
        _ selected: SelectedCameraFormat?,
        on device: AVCaptureDevice
    ) -> Int {
        guard let selected, device.activeFormat == selected.format else { return 30 }
        do {
            try device.lockForConfiguration()
            device.activeVideoMinFrameDuration = selected.duration
            device.activeVideoMaxFrameDuration = selected.duration
            if device.activeFormat.isVideoHDRSupported {
                device.automaticallyAdjustsVideoHDREnabled = false
                device.isVideoHDREnabled = false
            }
            device.unlockForConfiguration()
            return selected.fps
        } catch {
            return 30
        }
    }

    private nonisolated static func applyOrientation(
        _ orientation: AVCaptureVideoOrientation,
        to output: AVCaptureVideoDataOutput,
        mirrored: Bool
    ) {
        guard let connection = output.connection(with: .video) else { return }
        if connection.isVideoOrientationSupported {
            connection.videoOrientation = orientation
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = mirrored
        }
    }
}
#endif
