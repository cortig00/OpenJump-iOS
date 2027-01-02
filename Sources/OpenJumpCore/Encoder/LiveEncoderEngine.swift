import Foundation

/// Selects what speech synthesis announces during a live VBT set.
public enum LiveVoiceMode: String, CaseIterable, Codable, Sendable {
    /// Speak MCV on every rep ("0.64").
    case velocityOnly = "velocity_only"
    /// Speak MCV + velocity loss % from rep 2 onward.
    case velocityAndLoss = "velocity_and_loss"
    /// Stay quiet on normal reps; speak and beep only on cutoff alerts.
    case limitOnly = "limit_only"

    public static func decode(_ raw: String?) -> LiveVoiceMode {
        guard let raw, let match = LiveVoiceMode(rawValue: raw) else { return .velocityOnly }
        return match
    }
}

/// Sports-science VBT target velocity zone presets.
public enum LiveVelocityZonePreset: String, CaseIterable, Codable, Sendable {
    case speedStrength = "SPEED_STRENGTH"
    case strengthSpeed = "STRENGTH_SPEED"
    case maxStrength = "MAX_STRENGTH"

    public var minMps: Double {
        switch self {
        case .speedStrength: return 0.75
        case .strengthSpeed: return 0.55
        case .maxStrength: return 0.35
        }
    }

    public var maxMps: Double {
        switch self {
        case .speedStrength: return 1.00
        case .strengthSpeed: return 0.75
        case .maxStrength: return 0.55
        }
    }
}

/// Controls where the X–Y barbell trajectory plot is displayed.
public enum LiveBarPathMode: String, CaseIterable, Codable, Sendable {
    case off = "off"
    case summaryOnly = "summary_only"
    case liveAndSummary = "live_and_summary"

    public static func decode(_ raw: String?) -> LiveBarPathMode {
        guard let raw, let match = LiveBarPathMode(rawValue: raw) else { return .summaryOnly }
        return match
    }
}

/// Controls where estimated Power (W) and RIR are displayed.
public enum LiveAdvancedMetricsMode: String, CaseIterable, Codable, Sendable {
    case off = "off"
    case summaryOnly = "summary_only"
    case hudAndSummary = "hud_and_summary"

    public static func decode(_ raw: String?) -> LiveAdvancedMetricsMode {
        guard let raw, let match = LiveAdvancedMetricsMode(rawValue: raw) else { return .summaryOnly }
        return match
    }
}

/// Audio/visual alert configuration for a live VBT set (Android v1.6 parity).
public struct LiveEncoderAlertConfig: Equatable, Codable, Sendable {
    public var minVelocityMps: Double?
    public var targetMaxVelocityMps: Double?
    public var maxVelocityLossPercent: Double?
    public var voiceEnabled: Bool
    public var voiceMode: LiveVoiceMode
    public var beepsEnabled: Bool
    public var autoStopIdleSeconds: Int?
    public var showHorizonLevel: Bool
    public var showTodaySessionStrip: Bool
    public var barPathMode: LiveBarPathMode
    public var romDropThresholdPercent: Int?
    public var speakRomAlerts: Bool
    public var eccentricPauseCueSeconds: Int?
    public var advancedMetricsMode: LiveAdvancedMetricsMode
    public var recordVideo: Bool
    public var startCountdownSeconds: Int
    public var autoLockFocusDuringSet: Bool

    public static let validStartCountdownOptions: [Int] = [0, 3, 5, 10]

    public init(
        minVelocityMps: Double? = nil,
        targetMaxVelocityMps: Double? = nil,
        maxVelocityLossPercent: Double? = 20.0,
        voiceEnabled: Bool = true,
        voiceMode: LiveVoiceMode = .velocityOnly,
        beepsEnabled: Bool = true,
        autoStopIdleSeconds: Int? = nil,
        showHorizonLevel: Bool = true,
        showTodaySessionStrip: Bool = true,
        barPathMode: LiveBarPathMode = .summaryOnly,
        romDropThresholdPercent: Int? = nil,
        speakRomAlerts: Bool = false,
        eccentricPauseCueSeconds: Int? = nil,
        advancedMetricsMode: LiveAdvancedMetricsMode = .summaryOnly,
        recordVideo: Bool = false,
        startCountdownSeconds: Int = 3,
        autoLockFocusDuringSet: Bool = true
    ) {
        self.minVelocityMps = minVelocityMps
        self.targetMaxVelocityMps = targetMaxVelocityMps
        self.maxVelocityLossPercent = maxVelocityLossPercent
        self.voiceEnabled = voiceEnabled
        self.voiceMode = voiceMode
        self.beepsEnabled = beepsEnabled
        self.autoStopIdleSeconds = autoStopIdleSeconds
        self.showHorizonLevel = showHorizonLevel
        self.showTodaySessionStrip = showTodaySessionStrip
        self.barPathMode = barPathMode
        self.romDropThresholdPercent = romDropThresholdPercent
        self.speakRomAlerts = speakRomAlerts
        self.eccentricPauseCueSeconds = eccentricPauseCueSeconds
        self.advancedMetricsMode = advancedMetricsMode
        self.recordVideo = recordVideo
        self.startCountdownSeconds = startCountdownSeconds
        self.autoLockFocusDuringSet = autoLockFocusDuringSet
    }

    private enum CodingKeys: String, CodingKey {
        case minVelocityMps
        case targetMaxVelocityMps
        case maxVelocityLossPercent
        case voiceEnabled
        case voiceMode
        case beepsEnabled
        case autoStopIdleSeconds
        case showHorizonLevel
        case showTodaySessionStrip
        case barPathMode
        case romDropThresholdPercent
        case speakRomAlerts
        case eccentricPauseCueSeconds
        case advancedMetricsMode
        case recordVideo
        case startCountdownSeconds
        case autoLockFocusDuringSet
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.minVelocityMps = try c.decodeIfPresent(Double.self, forKey: .minVelocityMps)
        self.targetMaxVelocityMps = try c.decodeIfPresent(Double.self, forKey: .targetMaxVelocityMps)
        self.maxVelocityLossPercent = try c.decodeIfPresent(Double.self, forKey: .maxVelocityLossPercent)
        self.voiceEnabled = try c.decodeIfPresent(Bool.self, forKey: .voiceEnabled) ?? true
        self.voiceMode = try c.decodeIfPresent(LiveVoiceMode.self, forKey: .voiceMode) ?? .velocityOnly
        self.beepsEnabled = try c.decodeIfPresent(Bool.self, forKey: .beepsEnabled) ?? true
        self.autoStopIdleSeconds = try c.decodeIfPresent(Int.self, forKey: .autoStopIdleSeconds)
        self.showHorizonLevel = try c.decodeIfPresent(Bool.self, forKey: .showHorizonLevel) ?? true
        self.showTodaySessionStrip = try c.decodeIfPresent(Bool.self, forKey: .showTodaySessionStrip) ?? true
        self.barPathMode = try c.decodeIfPresent(LiveBarPathMode.self, forKey: .barPathMode) ?? .summaryOnly
        self.romDropThresholdPercent = try c.decodeIfPresent(Int.self, forKey: .romDropThresholdPercent)
        self.speakRomAlerts = try c.decodeIfPresent(Bool.self, forKey: .speakRomAlerts) ?? false
        self.eccentricPauseCueSeconds = try c.decodeIfPresent(Int.self, forKey: .eccentricPauseCueSeconds)
        self.advancedMetricsMode = try c.decodeIfPresent(LiveAdvancedMetricsMode.self, forKey: .advancedMetricsMode) ?? .summaryOnly
        self.recordVideo = try c.decodeIfPresent(Bool.self, forKey: .recordVideo) ?? false
        let decodedCountdown = try c.decodeIfPresent(Int.self, forKey: .startCountdownSeconds) ?? 3
        self.startCountdownSeconds = Self.validStartCountdownOptions.contains(decodedCountdown) ? decodedCountdown : 3
        self.autoLockFocusDuringSet = try c.decodeIfPresent(Bool.self, forKey: .autoLockFocusDuringSet) ?? true
    }

    public func validate() throws {
        if let minV = minVelocityMps, !(minV.isFinite && minV > 0.0) {
            throw EncoderInputError("minVelocityMps must be positive when set.")
        }
        if let maxV = targetMaxVelocityMps, !(maxV.isFinite && maxV > (minVelocityMps ?? 0.0)) {
            throw EncoderInputError("targetMaxVelocityMps must exceed minVelocityMps when set.")
        }
        if let loss = maxVelocityLossPercent, !(loss.isFinite && (1.0...95.0).contains(loss)) {
            throw EncoderInputError("maxVelocityLossPercent must be in 1...95 when set.")
        }
        if let autoStop = autoStopIdleSeconds, !(3...30).contains(autoStop) {
            throw EncoderInputError("autoStopIdleSeconds must be in 3...30 when set.")
        }
        if let romDrop = romDropThresholdPercent, !(5...40).contains(romDrop) {
            throw EncoderInputError("romDropThresholdPercent must be in 5...40 when set.")
        }
        if let pause = eccentricPauseCueSeconds, !(1...5).contains(pause) {
            throw EncoderInputError("eccentricPauseCueSeconds must be in 1...5 when set.")
        }
        guard Self.validStartCountdownOptions.contains(startCountdownSeconds) else {
            throw EncoderInputError("startCountdownSeconds must be one of 0, 3, 5, 10.")
        }
    }
}

public enum LiveRepAlertKind: String, CaseIterable, Codable, Sendable {
    case none = "NONE"
    case velocityBelowMin = "VELOCITY_BELOW_MIN"
    case velocityLossExceeded = "VELOCITY_LOSS_EXCEEDED"
    case both = "BOTH"

    public var isTriggered: Bool { self != .none }
}

public struct LiveEncoderRep: Equatable, Sendable {
    public let repNumber: Int
    public let mcvMps: Double
    public let peakVelocityMps: Double?
    public let romMeters: Double
    public let concentricTimeSec: Double
    public let eccentricTimeSec: Double?
    public let velocityLossPercent: Double
    public let alertKind: LiveRepAlertKind
    public let completedTimestampUs: Int64
    public let startSampleOrdinal: Int
    public let endSampleOrdinal: Int
    public let concentricStartOrdinal: Int
    public let concentricEndOrdinal: Int
    public let romDropPercent: Double?
    public let shortRomAlert: Bool

    public init(
        repNumber: Int,
        mcvMps: Double,
        peakVelocityMps: Double?,
        romMeters: Double,
        concentricTimeSec: Double,
        eccentricTimeSec: Double?,
        velocityLossPercent: Double,
        alertKind: LiveRepAlertKind,
        completedTimestampUs: Int64,
        startSampleOrdinal: Int,
        endSampleOrdinal: Int,
        concentricStartOrdinal: Int,
        concentricEndOrdinal: Int,
        romDropPercent: Double? = nil,
        shortRomAlert: Bool = false
    ) {
        self.repNumber = repNumber
        self.mcvMps = mcvMps
        self.peakVelocityMps = peakVelocityMps
        self.romMeters = romMeters
        self.concentricTimeSec = concentricTimeSec
        self.eccentricTimeSec = eccentricTimeSec
        self.velocityLossPercent = velocityLossPercent
        self.alertKind = alertKind
        self.completedTimestampUs = completedTimestampUs
        self.startSampleOrdinal = startSampleOrdinal
        self.endSampleOrdinal = endSampleOrdinal
        self.concentricStartOrdinal = concentricStartOrdinal
        self.concentricEndOrdinal = concentricEndOrdinal
        self.romDropPercent = romDropPercent
        self.shortRomAlert = shortRomAlert
    }
}

public struct LiveEncoderConfig: Equatable, Sendable {
    public var enterVelocityMps: Double
    public var exitRatio: Double
    public var directionHoldUs: Int64
    public var concentricSettleUs: Int64
    public var stickingPointSettleUs: Int64
    public var stickingPointRomFraction: Double
    public var minimumPhaseDurationUs: Int64
    public var minimumPhaseDisplacementM: Double?
    public var maxEccentricPauseUs: Int64
    public var maximumGapUs: Int64
    public var minFpsForPeakVelocity: Double
    public var minValidMcvMps: Double
    public var maxValidMcvMps: Double
    public var maximumBridgedMissingFrames: Int

    public init(
        enterVelocityMps: Double = 0.08,
        exitRatio: Double = 0.5,
        directionHoldUs: Int64 = 60_000,
        concentricSettleUs: Int64 = 160_000,
        stickingPointSettleUs: Int64 = 650_000,
        stickingPointRomFraction: Double = 0.72,
        minimumPhaseDurationUs: Int64 = 150_000,
        minimumPhaseDisplacementM: Double? = nil,
        maxEccentricPauseUs: Int64 = 5_000_000,
        maximumGapUs: Int64 = 250_000,
        minFpsForPeakVelocity: Double = 55.0,
        minValidMcvMps: Double = 0.05,
        maxValidMcvMps: Double = 3.5,
        maximumBridgedMissingFrames: Int = 2
    ) {
        self.enterVelocityMps = enterVelocityMps
        self.exitRatio = exitRatio
        self.directionHoldUs = directionHoldUs
        self.concentricSettleUs = concentricSettleUs
        self.stickingPointSettleUs = stickingPointSettleUs
        self.stickingPointRomFraction = stickingPointRomFraction
        self.minimumPhaseDurationUs = minimumPhaseDurationUs
        self.minimumPhaseDisplacementM = minimumPhaseDisplacementM
        self.maxEccentricPauseUs = maxEccentricPauseUs
        self.maximumGapUs = maximumGapUs
        self.minFpsForPeakVelocity = minFpsForPeakVelocity
        self.minValidMcvMps = minValidMcvMps
        self.maxValidMcvMps = maxValidMcvMps
        self.maximumBridgedMissingFrames = maximumBridgedMissingFrames
    }

    public var exitVelocityMps: Double { enterVelocityMps * exitRatio }

    public func effectiveMinDisplacementM(for exercise: EncoderExercise) -> Double {
        minimumPhaseDisplacementM ?? Self.minimumDisplacementFor(exercise)
    }

    public func validate() throws {
        guard enterVelocityMps.isFinite, enterVelocityMps > 0.0,
              (0.1...0.9).contains(exitRatio),
              directionHoldUs > 0, concentricSettleUs > 0,
              stickingPointSettleUs >= concentricSettleUs,
              (0.0...1.0).contains(stickingPointRomFraction),
              minimumPhaseDurationUs > 0,
              (minimumPhaseDisplacementM == nil || (minimumPhaseDisplacementM!.isFinite && minimumPhaseDisplacementM! > 0.0)),
              (0...8).contains(maximumBridgedMissingFrames) else {
            throw EncoderInputError("Invalid LiveEncoderConfig.")
        }
    }

    public static func minimumDisplacementFor(_ exercise: EncoderExercise) -> Double {
        switch exercise {
        case .benchPress: return 0.12
        case .squat: return 0.18
        case .deadlift: return 0.18
        case .pullUp: return 0.18
        case .clean: return 0.30
        case .snatch: return 0.40
        }
    }
}

/// Snapshot emitted after each analyzed camera frame during a live set.
public struct LiveEncoderFrameUpdate: Equatable, Sendable {
    public let frameIndex: Int
    public let observedFps: Double
    public let trackingStatus: TrackingStatus
    public let phase: LiveMovementPhase
    public let currentVelocityMps: Double?
    public let currentDisplacementM: Double?
    public let repetitions: [LiveEncoderRep]
    public let bestMcvMps: Double?
    public let latestVelocityLossPercent: Double?
    public let newlyCompletedRep: LiveEncoderRep?
    public let autoStopCountdownSec: Int?
    public let autoStopTriggered: Bool
    public let bottomPauseElapsedSec: Double?
    public let eccentricPauseCueTriggered: Bool
    public let liveBarPath: LiveBarPathSnapshot?
}

/// Pure-Swift causal velocity and repetition detector for live VBT camera tracking
/// (port of Android v1.6 `LiveEncoderEngine.kt`).
///
/// Uses a sliding weighted quadratic polynomial fit evaluated at the window midpoint
/// (5 frames at 30 fps, 7 frames at >= 48 fps) for low-noise velocity estimation,
/// followed by an online FSM matching `RepetitionSegmenter` semantics.
public final class LiveEncoderEngine {
    /// Idle padding retained before Rep 1 and after the final rep (1.0 s) when trimming live sets.
    public static let idleTrimMarginUs: Int64 = 1_000_000
    /// Minimum recommended detected plate diameter (working-frame px) for reliable scale.
    public static let minimumRecommendedPlateDiameterPx: Double = 45.0
    /// Minimum recommended live camera frame rate before warning the user.
    public static let minimumRecommendedLiveFps: Double = 45.0

    public let exercise: EncoderExercise
    public let calibration: MetricCalibration
    private let origin: TrackingPoint
    private let config: LiveEncoderConfig
    private let minDisplacementM: Double

    private let alertLock = NSLock()
    private var currentAlertConfig: LiveEncoderAlertConfig

    private struct RawObservation {
        let ordinal: Int
        let timeUs: Int64
        let point: MetricPoint
        let confidence: Double
    }

    private struct SmoothedSample {
        let ordinal: Int
        let timeUs: Int64
        let point: MetricPoint
        let velocityXMps: Double
        let velocityYMps: Double
        let confidence: Double
    }

    private var recordedObservations: [TrackingObservation] = []
    private var smootherBuffer: [RawObservation] = []
    private var recentSmoothed: [SmoothedSample] = []
    private var completedReps: [LiveEncoderRep] = []

    private var frameCounter = 0
    private var lastRawTimestampUs: Int64?
    private var lastEmittedSmoothedOrdinal = -1
    private var emaDtUs: Double = 33_333.0
    private var dtSampleCount = 0
    private var bridgedMissingFrames = 0

    // Online FSM state
    private var phase: LiveMovementPhase = .idle
    private var pendingDirection: MovementDirection?
    private var pendingStartOrdinal = -1
    private var pendingStartTimeUs: Int64 = 0
    private var pendingStartY = 0.0

    // Eccentric tracking
    private var eccStartOrdinal = -1
    private var eccStartTimeUs: Int64 = 0
    private var eccStartY = 0.0
    private var eccLastActiveTimeUs: Int64 = 0
    private var eccLastActiveY = 0.0
    private var eccMinY = 0.0

    // Concentric tracking
    private var concStartOrdinal = -1
    private var concStartTimeUs: Int64 = 0
    private var concStartY = 0.0
    private var concLastActiveOrdinal = -1
    private var concLastActiveTimeUs: Int64 = 0
    private var concLastActiveY = 0.0
    private var concMaxY = 0.0
    private var concPeakVy = 0.0
    private var concPeakVyTimeUs: Int64 = 0
    private var concSettleStartUs: Int64?

    // Olympic pull recovery guard
    private var olympicWaitingForReturn = false
    private var olympicLastStartY = 0.0
    private var olympicLastApexY = 0.0
    private var olympicLastRom = 0.0
    private var olympicLastEndTimeUs: Int64 = 0
    private var olympicRecentFreeFallTimeUs: Int64 = .min

    private var bestMcvMps: Double?
    private var latestSmoothedVy: Double?
    private var latestSmoothedY: Double?

    // Hands-free auto-stop
    private var idleSinceLastRepUs: Int64?
    private var autoStopFired = false

    // ROM baseline, eccentric pause cue, and bar path
    private var baselineRomMeters: Double?
    private var bottomPauseStartUs: Int64?
    private var bottomPauseCueFiredForRep = false
    private var bottomPauseElapsedSec: Double?
    private var bottomPauseCueTriggeredThisFrame = false
    private var activeRepPath: [LiveBarPathPoint] = []
    private var lastCompletedBarPath: LiveBarPathSnapshot?
    private var cachedActiveBarPath: LiveBarPathSnapshot?
    private var cachedActiveBarPathSize = 0

    public init(
        exercise: EncoderExercise,
        calibration: MetricCalibration,
        origin: TrackingPoint,
        alertConfig: LiveEncoderAlertConfig = LiveEncoderAlertConfig(),
        config: LiveEncoderConfig = LiveEncoderConfig()
    ) {
        self.exercise = exercise
        self.calibration = calibration
        self.origin = origin
        self.currentAlertConfig = alertConfig
        self.config = config
        self.minDisplacementM = config.effectiveMinDisplacementM(for: exercise)
        self.recordedObservations.reserveCapacity(512)
        self.smootherBuffer.reserveCapacity(9)
        self.recentSmoothed.reserveCapacity(24)
        self.completedReps.reserveCapacity(32)
        self.activeRepPath.reserveCapacity(256)
    }

    public func updateAlertConfig(_ updated: LiveEncoderAlertConfig) {
        alertLock.lock()
        currentAlertConfig = updated
        alertLock.unlock()
    }

    public func snapshotAlertConfig() -> LiveEncoderAlertConfig {
        alertLock.lock()
        let copy = currentAlertConfig
        alertLock.unlock()
        return copy
    }

    public var observedFps: Double {
        guard emaDtUs > 0.0 else { return 30.0 }
        return min(max(1_000_000.0 / emaDtUs, 1.0), 240.0)
    }

    public var repetitions: [LiveEncoderRep] {
        completedReps
    }

    public var recordedFrameCount: Int {
        recordedObservations.count
    }

    public func snapshotObservations() -> [TrackingObservation] {
        recordedObservations
    }

    /// Ingests one live tracking frame and returns the updated set telemetry.
    /// Timestamps must be monotonically increasing microseconds.
    public func processFrame(observation: TrackingObservation) -> LiveEncoderFrameUpdate {
        if let prevTs = lastRawTimestampUs, observation.timestampUs <= prevTs {
            return buildUpdate(
                frameIndex: max(frameCounter - 1, 0),
                status: observation.status,
                newRep: nil,
                alerts: snapshotAlertConfig()
            )
        }
        let ordinal = frameCounter
        frameCounter += 1
        recordedObservations.append(observation)

        let timestampUs = observation.timestampUs
        var missingStreak = bridgedMissingFrames
        if let prevTs = lastRawTimestampUs, timestampUs > prevTs {
            let gapUs = timestampUs - prevTs
            let dt = Double(gapUs)
            let priorIntervalUs = emaDtUs
            if dt >= 2_000.0 && dt <= 200_000.0 {
                if dtSampleCount < 5 {
                    emaDtUs = (emaDtUs * Double(dtSampleCount) + dt) / Double(dtSampleCount + 1)
                } else {
                    emaDtUs = emaDtUs * 0.85 + dt * 0.15
                }
                dtSampleCount += 1
            }
            if gapUs > config.maximumGapUs {
                smootherBuffer.removeAll(keepingCapacity: true)
                recentSmoothed.removeAll(keepingCapacity: true)
                lastEmittedSmoothedOrdinal = -1
                resetPendingDirection()
            }
            missingStreak += Self.impliedMissingFrames(gapUs: gapUs, frameIntervalUs: priorIntervalUs)
        }
        lastRawTimestampUs = timestampUs

        let alerts = snapshotAlertConfig()

        guard let rawPoint = observation.point, observation.status != .lost else {
            missingStreak += 1
            if missingStreak > config.maximumBridgedMissingFrames {
                discardInFlightRepetition()
                missingStreak = 0
            } else {
                resetPendingDirection()
            }
            bridgedMissingFrames = missingStreak
            return buildUpdate(frameIndex: ordinal, status: observation.status, newRep: nil, alerts: alerts)
        }

        if missingStreak > config.maximumBridgedMissingFrames {
            discardInFlightRepetition()
        }
        bridgedMissingFrames = 0

        let metricPoint = encoderMetricTransform(point: rawPoint, origin: origin, calibration: calibration)
        let targetWindow = observedFps >= 48.0 ? 7 : 5
        smootherBuffer.append(RawObservation(
            ordinal: ordinal,
            timeUs: timestampUs,
            point: metricPoint,
            confidence: observation.confidence
        ))
        while smootherBuffer.count > targetWindow {
            smootherBuffer.removeFirst()
        }

        var completedRep: LiveEncoderRep?
        bottomPauseCueTriggeredThisFrame = false
        if smootherBuffer.count >= 5, (smootherBuffer.count == targetWindow || smootherBuffer.count % 2 == 1) {
            if let smoothed = fitQuadraticMidpoint(buffer: smootherBuffer),
               smoothed.ordinal > lastEmittedSmoothedOrdinal {
                lastEmittedSmoothedOrdinal = smoothed.ordinal
                recentSmoothed.append(smoothed)
                if recentSmoothed.count > 24 { recentSmoothed.removeFirst() }
                latestSmoothedVy = smoothed.velocityYMps
                latestSmoothedY = smoothed.point.y
                completedRep = stepStateMachine(sample: smoothed, alerts: alerts)
                if (phase == .eccentric || phase == .concentric) && activeRepPath.count < 300 {
                    activeRepPath.append(LiveBarPathPoint(
                        xMeters: smoothed.point.x,
                        yMeters: smoothed.point.y,
                        velocityYMps: smoothed.velocityYMps,
                        phase: phase
                    ))
                }
            }
        }

        let (countdownSec, triggeredNow) = evaluateAutoStop(timestampUs: timestampUs, alerts: alerts)
        return buildUpdate(
            frameIndex: ordinal,
            status: observation.status,
            newRep: completedRep,
            alerts: alerts,
            autoStopCountdownSec: countdownSec,
            autoStopTriggered: triggeredNow,
            bottomPauseElapsedSec: bottomPauseElapsedSec,
            eccentricPauseCueTriggered: bottomPauseCueTriggeredThisFrame
        )
    }

    private static func impliedMissingFrames(gapUs: Int64, frameIntervalUs: Double) -> Int {
        guard frameIntervalUs > 0.0 else { return 0 }
        let intervals = Int((Double(gapUs) / frameIntervalUs).rounded())
        return max(intervals - 1, 0)
    }

    private func discardInFlightRepetition() {
        smootherBuffer.removeAll(keepingCapacity: true)
        recentSmoothed.removeAll(keepingCapacity: true)
        lastEmittedSmoothedOrdinal = -1
        resetPendingDirection()
        idleSinceLastRepUs = nil
        if phase != .idle {
            phase = .idle
            concSettleStartUs = nil
            resetBottomPauseState()
            activeRepPath.removeAll(keepingCapacity: true)
        }
    }

    private func evaluateAutoStop(timestampUs: Int64, alerts: LiveEncoderAlertConfig) -> (Int?, Bool) {
        guard let idleLimitSec = alerts.autoStopIdleSeconds else {
            idleSinceLastRepUs = nil
            return (nil, false)
        }
        if autoStopFired || completedReps.isEmpty {
            idleSinceLastRepUs = nil
            return (nil, false)
        }
        let vy = latestSmoothedVy ?? 0.0
        let resting = phase == .idle && abs(vy) < config.exitVelocityMps
        if !resting {
            idleSinceLastRepUs = nil
            return (nil, false)
        }
        let anchor = idleSinceLastRepUs ?? {
            idleSinceLastRepUs = timestampUs
            return timestampUs
        }()
        let elapsedSec = Double(timestampUs - anchor) / 1_000_000.0
        let remainingSec = Double(idleLimitSec) - elapsedSec
        if remainingSec <= 0.0 {
            autoStopFired = true
            return (nil, true)
        } else if remainingSec <= 3.0 {
            return (min(max(Int(ceil(remainingSec)), 1), 3), false)
        }
        return (nil, false)
    }

    /// Produces the final canonical `EncoderAnalysis` for persistence and full post-set review.
    public func buildFinalAnalysis(setup: EncoderSetup) -> EncoderAnalysis? {
        buildFinalAnalysisFor(setup: setup, targetCalibration: calibration, targetObservations: recordedObservations)
    }

    /// Variant operating on coordinates and PTS aligned to a concurrently recorded MP4 video.
    public func buildFinalAnalysisFromAligned(
        setup: EncoderSetup,
        alignedCalibration: MetricCalibration,
        alignedObservations: [TrackingObservation],
        sourceOrdinals: [Int]? = nil
    ) -> EncoderAnalysis? {
        buildFinalAnalysisFor(
            setup: setup,
            targetCalibration: alignedCalibration,
            targetObservations: alignedObservations,
            alignedSourceOrdinals: sourceOrdinals
        )
    }

    private func buildFinalAnalysisFor(
        setup: EncoderSetup,
        targetCalibration: MetricCalibration,
        targetObservations: [TrackingObservation],
        alignedSourceOrdinals: [Int]? = nil
    ) -> EncoderAnalysis? {
        guard targetObservations.count >= 5 else { return nil }
        guard let timing = try? VideoTimingDecision(mode: .realTime, slowMotionFactor: 1.0) else { return nil }
        var offlineConfig = EncoderAnalysisConfig()
        offlineConfig.minimumPhaseDisplacementM = minDisplacementM
        guard let offline = try? EncoderAnalyzer.analyze(
            setup: setup,
            timingDecision: timing,
            calibration: targetCalibration,
            observations: targetObservations,
            config: offlineConfig,
            maximumBridgedMissingFrames: config.maximumBridgedMissingFrames
        ) else { return nil }

        if completedReps.isEmpty {
            return Self.trimAnalysisToActiveWindow(offline)
        }

        let fps = offline.effectiveFps ?? observedFps
        let peakValidityBase: MetricValidity
        if fps >= 119.5 {
            peakValidityBase = .valid
        } else if fps >= 59.5 {
            peakValidityBase = .lowConfidence
        } else {
            peakValidityBase = .invalid
        }

        let lastIdx = offline.samples.count - 1
        guard lastIdx >= 1 else { return Self.trimAnalysisToActiveWindow(offline) }

        func mappedIndex(forLiveOrdinal liveOrdinal: Int) -> Int? {
            guard let sourceOrdinals = alignedSourceOrdinals, !sourceOrdinals.isEmpty else {
                return min(max(liveOrdinal, 0), lastIdx)
            }
            var bestIdx = 0
            var bestDist = Int.max
            for (alignedIdx, origOrdinal) in sourceOrdinals.enumerated() {
                let dist = abs(origOrdinal - liveOrdinal)
                if dist < bestDist {
                    bestDist = dist
                    bestIdx = alignedIdx
                }
            }
            return min(max(bestIdx, 0), lastIdx)
        }

        // Case 1: Offline found no reps at all (e.g. concentric-only deadlift
        // stopped at lockout). Synthesize all completed live reps.
        if offline.repetitions.isEmpty {
            var synthesized: [EncoderRepetition] = []
            for rep in completedReps {
                if let built = synthesizeRepetition(
                    from: rep,
                    ordinal: synthesized.count,
                    setup: setup,
                    samples: offline.samples,
                    analysisConfig: offlineConfig,
                    lastIdx: lastIdx,
                    peakValidityBase: peakValidityBase,
                    mappedIndex: mappedIndex
                ) {
                    synthesized.append(built)
                }
            }
            let warnings = EncoderAnalysisWarnings.derive(
                timingDecision: timing,
                samples: offline.samples,
                repetitions: synthesized
            )
            return Self.trimAnalysisToActiveWindow(offline.withRepetitions(synthesized, warnings: warnings))
        }

        // Case 2: Live emitted more reps than offline (e.g. final rep ended
        // right at lockout without a descent). Merge only non-overlapping
        // live reps so the summary never silently drops a counted rep.
        if completedReps.count > offline.repetitions.count {
            let maxOfflineRom = offline.repetitions.compactMap { $0.metric(.rom)?.value }.max() ?? 0
            var merged = offline.repetitions
            var appended = false
            for rep in completedReps {
                if setup.exercise.eccentricFirst, maxOfflineRom >= 0.25, rep.romMeters < maxOfflineRom * 0.45 {
                    continue
                }
                guard let rawCStart = mappedIndex(forLiveOrdinal: rep.concentricStartOrdinal),
                      let rawCEnd = mappedIndex(forLiveOrdinal: rep.concentricEndOrdinal) else {
                    continue
                }
                let lo = max(0, min(rawCStart, rawCEnd) - 8)
                let hi = min(lastIdx, max(rawCStart, rawCEnd) + 8)
                let overlapsExisting = merged.contains { existing in
                    existing.concentricPhase.endSample >= lo && existing.concentricPhase.startSample <= hi
                }
                guard !overlapsExisting else { continue }
                if let built = synthesizeRepetition(
                    from: rep,
                    ordinal: merged.count,
                    setup: setup,
                    samples: offline.samples,
                    analysisConfig: offlineConfig,
                    lastIdx: lastIdx,
                    peakValidityBase: peakValidityBase,
                    mappedIndex: mappedIndex
                ) {
                    merged.append(built)
                    appended = true
                }
            }
            if appended {
                merged.sort { $0.startSample < $1.startSample }
                let bestMcv = merged.compactMap { $0.metric(.mcv)?.value }.filter { $0.isFinite && $0 > 0 }.max() ?? 0.0
                let normalized = merged.enumerated().map { idx, rep -> EncoderRepetition in
                    let mcv = rep.metric(.mcv)?.value ?? 0.0
                    let lossPct = bestMcv > 0.0 ? max(100.0 * (bestMcv - mcv) / bestMcv, 0.0) : 0.0
                    var updatedMetrics = rep.metrics.filter { $0.key != .velocityLoss }
                    updatedMetrics.append(
                        EncoderMetric(key: .velocityLoss, value: lossPct, unit: .percent, validity: .valid)
                    )
                    return EncoderRepetition(
                        ordinal: idx,
                        startSample: rep.startSample,
                        endSample: rep.endSample,
                        eccentricPhase: rep.eccentricPhase,
                        concentricPhase: rep.concentricPhase,
                        quality: rep.quality,
                        reasons: rep.reasons,
                        metrics: updatedMetrics
                    )
                }
                let warnings = EncoderAnalysisWarnings.derive(
                    timingDecision: timing,
                    samples: offline.samples,
                    repetitions: normalized
                )
                return Self.trimAnalysisToActiveWindow(offline.withRepetitions(normalized, warnings: warnings))
            }
        }

        return Self.trimAnalysisToActiveWindow(offline)
    }

    private func synthesizeRepetition(
        from rep: LiveEncoderRep,
        ordinal: Int,
        setup: EncoderSetup,
        samples: [EncoderSample],
        analysisConfig: EncoderAnalysisConfig,
        lastIdx: Int,
        peakValidityBase: MetricValidity,
        mappedIndex: (Int) -> Int?
    ) -> EncoderRepetition? {
        guard let rawStart = mappedIndex(rep.startSampleOrdinal),
              let rawEnd = mappedIndex(rep.endSampleOrdinal),
              let rawCStart = mappedIndex(rep.concentricStartOrdinal),
              let rawCEnd = mappedIndex(rep.concentricEndOrdinal) else {
            return nil
        }
        let start = min(max(rawStart, 0), lastIdx)
        var end = min(max(rawEnd, start), lastIdx)
        var cStart = min(max(rawCStart, start), end)
        var cEnd = min(max(rawCEnd, cStart), end)

        let eccPhase: MovementPhase
        let concPhase: MovementPhase
        if setup.exercise.eccentricFirst {
            if cStart <= start {
                if cEnd > start {
                    cStart = start + 1
                } else if end < lastIdx {
                    end = start + 1
                    cStart = end
                    cEnd = end
                } else {
                    return nil
                }
            }
            eccPhase = MovementPhase(direction: .down, startSample: start, endSample: cStart - 1)
            concPhase = MovementPhase(direction: .up, startSample: cStart, endSample: cEnd)
        } else {
            if cEnd >= end {
                if end < lastIdx {
                    end += 1
                } else if cEnd > cStart {
                    cEnd -= 1
                } else {
                    return nil
                }
            }
            eccPhase = MovementPhase(direction: .down, startSample: cEnd + 1, endSample: end)
            concPhase = MovementPhase(direction: .up, startSample: cStart, endSample: cEnd)
        }

        let repSlice = samples[start...end]
        let concSlice = samples[cStart...cEnd]
        var reasons = Set<QualityReason>()
        let hasLostInConcentric = concSlice.contains { $0.trackingStatus == .lost || $0.rawMetricPoint == nil }
        if hasLostInConcentric {
            reasons.insert(.trackingLost)
        }
        if !repSlice.isEmpty {
            let uncertainFraction = Double(repSlice.filter { $0.trackingStatus == .uncertain }.count)
                / Double(repSlice.count)
            if uncertainFraction > analysisConfig.maximumUncertainFraction {
                reasons.insert(.uncertainTracking)
            }
            let medianConf = RepetitionSegmenter.median(repSlice.map(\.confidence))
            if medianConf < analysisConfig.minimumMedianConfidence {
                reasons.insert(.lowConfidence)
            }
        }
        let quality: RepetitionQuality
        if reasons.contains(.trackingLost) {
            quality = .invalid
        } else if !reasons.isEmpty {
            quality = .uncertain
        } else {
            quality = .valid
        }
        let metricValidity: MetricValidity = quality == .invalid ? .invalid : .valid

        let peak = (peakValidityBase == .invalid || quality == .invalid) ? nil : rep.peakVelocityMps
        var metrics: [EncoderMetric] = [
            EncoderMetric(key: .mcv, value: rep.mcvMps, unit: .meterPerSecond, validity: metricValidity, reason: reasons.first),
            EncoderMetric(
                key: .peakVelocity,
                value: peak,
                unit: .meterPerSecond,
                validity: peak == nil ? .invalid : peakValidityBase,
                reason: peak == nil ? (reasons.first ?? .insufficientSamplingRate) : nil
            ),
            EncoderMetric(key: .rom, value: rep.romMeters, unit: .meter, validity: metricValidity, reason: reasons.first),
            EncoderMetric(key: .concentricTime, value: rep.concentricTimeSec, unit: .second, validity: metricValidity, reason: reasons.first),
        ]
        if let ecc = rep.eccentricTimeSec, ecc > 0.0 {
            metrics.append(EncoderMetric(key: .eccentricTime, value: ecc, unit: .second, validity: metricValidity, reason: reasons.first))
        }
        metrics.append(EncoderMetric(key: .velocityLoss, value: rep.velocityLossPercent, unit: .percent, validity: metricValidity, reason: reasons.first))

        return EncoderRepetition(
            ordinal: ordinal,
            startSample: start,
            endSample: end,
            eccentricPhase: eccPhase,
            concentricPhase: concPhase,
            quality: quality,
            reasons: reasons,
            metrics: metrics
        )
    }

    private func buildUpdate(
        frameIndex: Int,
        status: TrackingStatus,
        newRep: LiveEncoderRep?,
        alerts: LiveEncoderAlertConfig,
        autoStopCountdownSec: Int? = nil,
        autoStopTriggered: Bool = false,
        bottomPauseElapsedSec: Double? = nil,
        eccentricPauseCueTriggered: Bool = false
    ) -> LiveEncoderFrameUpdate {
        let lastRep = completedReps.last
        let livePath: LiveBarPathSnapshot?
        if alerts.barPathMode == .liveAndSummary {
            let size = activeRepPath.count
            if size >= 3 {
                if cachedActiveBarPath == nil || size < cachedActiveBarPathSize || size - cachedActiveBarPathSize >= 3 || newRep != nil {
                    cachedActiveBarPath = LiveBarPathAnalyzer.fromPoints(activeRepPath)
                    cachedActiveBarPathSize = size
                }
                livePath = cachedActiveBarPath
            } else {
                cachedActiveBarPath = nil
                cachedActiveBarPathSize = 0
                livePath = lastCompletedBarPath
            }
        } else {
            livePath = nil
        }
        return LiveEncoderFrameUpdate(
            frameIndex: frameIndex,
            observedFps: observedFps,
            trackingStatus: status,
            phase: phase,
            currentVelocityMps: latestSmoothedVy,
            currentDisplacementM: latestSmoothedY,
            repetitions: completedReps,
            bestMcvMps: bestMcvMps,
            latestVelocityLossPercent: lastRep?.velocityLossPercent,
            newlyCompletedRep: newRep,
            autoStopCountdownSec: autoStopCountdownSec,
            autoStopTriggered: autoStopTriggered,
            bottomPauseElapsedSec: bottomPauseElapsedSec,
            eccentricPauseCueTriggered: eccentricPauseCueTriggered,
            liveBarPath: livePath
        )
    }

    private func resetBottomPauseState() {
        bottomPauseStartUs = nil
        bottomPauseCueFiredForRep = false
        bottomPauseElapsedSec = nil
    }

    private func stepStateMachine(sample: SmoothedSample, alerts: LiveEncoderAlertConfig) -> LiveEncoderRep? {
        let enter = config.enterVelocityMps
        let exit = config.exitVelocityMps
        let vy = sample.velocityYMps
        let strongDir: MovementDirection?
        if vy >= enter {
            strongDir = .up
        } else if vy <= -enter {
            strongDir = .down
        } else {
            strongDir = nil
        }

        let confirmedDir: MovementDirection?
        if let dir = strongDir {
            if pendingDirection != dir {
                pendingDirection = dir
                pendingStartOrdinal = sample.ordinal
                pendingStartTimeUs = sample.timeUs
                pendingStartY = sample.point.y
            }
            confirmedDir = (sample.timeUs - pendingStartTimeUs >= config.directionHoldUs) ? dir : nil
        } else {
            resetPendingDirection()
            confirmedDir = nil
        }

        switch exercise.movementPattern {
        case .eccentricFirst:
            return stepEccentricFirst(sample: sample, vy: vy, exit: exit, confirmedDir: confirmedDir, alerts: alerts)
        case .concentricFirst:
            return stepConcentricFirst(sample: sample, vy: vy, exit: exit, confirmedDir: confirmedDir, alerts: alerts)
        case .olympicPull:
            return stepOlympicPull(sample: sample, vy: vy, exit: exit, confirmedDir: confirmedDir, alerts: alerts)
        }
    }

    private func stepEccentricFirst(
        sample: SmoothedSample,
        vy: Double,
        exit: Double,
        confirmedDir: MovementDirection?,
        alerts: LiveEncoderAlertConfig
    ) -> LiveEncoderRep? {
        switch phase {
        case .idle:
            if confirmedDir == .down {
                beginEccentricFromPending(current: sample)
            }
            return nil

        case .eccentric:
            if sample.point.y < eccMinY { eccMinY = sample.point.y }
            if vy <= -exit {
                eccLastActiveTimeUs = sample.timeUs
                eccLastActiveY = sample.point.y
                resetBottomPauseState()
            } else if let pauseTargetSec = alerts.eccentricPauseCueSeconds {
                let eccDispSoFar = eccStartY - eccMinY
                if eccDispSoFar >= minDisplacementM && abs(vy) < exit {
                    let anchor = bottomPauseStartUs ?? {
                        bottomPauseStartUs = sample.timeUs
                        return sample.timeUs
                    }()
                    let elapsed = Double(sample.timeUs - anchor) / 1_000_000.0
                    bottomPauseElapsedSec = elapsed
                    if !bottomPauseCueFiredForRep && elapsed >= Double(pauseTargetSec) {
                        bottomPauseCueFiredForRep = true
                        bottomPauseCueTriggeredThisFrame = true
                    }
                }
            }
            if confirmedDir == .up {
                resetBottomPauseState()
                let eccDur = eccLastActiveTimeUs - eccStartTimeUs
                let eccDisp = eccStartY - eccMinY
                if eccDur >= config.minimumPhaseDurationUs && eccDisp >= minDisplacementM {
                    beginConcentricFromPending(current: sample)
                } else {
                    phase = .idle
                    activeRepPath.removeAll(keepingCapacity: true)
                }
                return nil
            }
            let maxPauseUs = max(
                config.maxEccentricPauseUs,
                Int64((alerts.eccentricPauseCueSeconds ?? 0) + 3) * 1_000_000
            )
            if sample.timeUs - eccLastActiveTimeUs > maxPauseUs {
                phase = .idle
                resetBottomPauseState()
                activeRepPath.removeAll(keepingCapacity: true)
            }
            return nil

        case .concentric:
            if sample.point.y > concMaxY { concMaxY = sample.point.y }
            if vy > concPeakVy { concPeakVy = vy }
            if vy >= exit {
                concLastActiveOrdinal = sample.ordinal
                concLastActiveTimeUs = sample.timeUs
                concLastActiveY = sample.point.y
                concSettleStartUs = nil
            } else if concSettleStartUs == nil {
                concSettleStartUs = sample.timeUs
            }

            let eccDepth = max(eccStartY - eccMinY, minDisplacementM)
            let recoveredFraction = (concMaxY - eccMinY) / eccDepth
            let effectiveSettleUs = recoveredFraction < config.stickingPointRomFraction
                ? config.stickingPointSettleUs
                : config.concentricSettleUs

            let reversedDown = confirmedDir == .down
            let settledAtTop = concSettleStartUs.map { sample.timeUs - $0 >= effectiveSettleUs } ?? false
            guard reversedDown || settledAtTop else { return nil }

            let eccDurSec = Double(eccLastActiveTimeUs - eccStartTimeUs) / 1_000_000.0
            let rep = tryCompleteRepetition(
                sampleTimeUs: sample.timeUs,
                eccentricDurationSec: eccDurSec > 0.0 ? eccDurSec : nil,
                repStartOrdinal: eccStartOrdinal,
                romReferenceMinY: min(eccMinY, concStartY),
                alerts: alerts
            )
            concSettleStartUs = nil
            if reversedDown {
                beginEccentricFromPending(current: sample)
            } else {
                phase = .idle
            }
            return rep
        }
    }

    private func stepConcentricFirst(
        sample: SmoothedSample,
        vy: Double,
        exit: Double,
        confirmedDir: MovementDirection?,
        alerts: LiveEncoderAlertConfig
    ) -> LiveEncoderRep? {
        switch phase {
        case .idle, .eccentric:
            if confirmedDir == .up {
                beginConcentricFromPending(current: sample)
            }
            return nil

        case .concentric:
            if sample.point.y > concMaxY { concMaxY = sample.point.y }
            if vy > concPeakVy { concPeakVy = vy }
            if vy >= exit {
                concLastActiveOrdinal = sample.ordinal
                concLastActiveTimeUs = sample.timeUs
                concLastActiveY = sample.point.y
                concSettleStartUs = nil
            } else if concSettleStartUs == nil {
                concSettleStartUs = sample.timeUs
            }

            let liftedSoFarM = concMaxY - concStartY
            let effectiveSettleUs = liftedSoFarM < 0.25 ? max(config.concentricSettleUs, 320_000) : config.concentricSettleUs
            let reversedDown = confirmedDir == .down
            let settledAtTop = concSettleStartUs.map { sample.timeUs - $0 >= effectiveSettleUs } ?? false
            guard reversedDown || settledAtTop else { return nil }

            let rep = tryCompleteRepetition(
                sampleTimeUs: sample.timeUs,
                eccentricDurationSec: nil,
                repStartOrdinal: concStartOrdinal,
                romReferenceMinY: concStartY,
                alerts: alerts
            )
            concSettleStartUs = nil
            phase = .idle
            return rep
        }
    }

    private func stepOlympicPull(
        sample: SmoothedSample,
        vy: Double,
        exit: Double,
        confirmedDir: MovementDirection?,
        alerts: LiveEncoderAlertConfig
    ) -> LiveEncoderRep? {
        if vy <= -2.6 {
            olympicRecentFreeFallTimeUs = sample.timeUs
        }
        switch phase {
        case .idle, .eccentric:
            if olympicWaitingForReturn {
                let returnedNearStart = sample.point.y <= olympicLastStartY + olympicLastRom * 0.35
                let descentFromApex = olympicLastApexY - sample.point.y
                let elapsedSincePullUs = sample.timeUs - olympicLastEndTimeUs
                let veryLargeDescent = descentFromApex >= olympicLastRom * 0.72
                let settledResetDescent = elapsedSincePullUs >= 1_000_000 && descentFromApex >= olympicLastRom * 0.55
                if returnedNearStart || veryLargeDescent || settledResetDescent {
                    olympicWaitingForReturn = false
                } else {
                    return nil
                }
            }
            if confirmedDir == .up {
                beginConcentricFromPending(current: sample)
            }
            return nil

        case .concentric:
            if sample.point.y > concMaxY { concMaxY = sample.point.y }
            if vy > concPeakVy {
                concPeakVy = vy
                concPeakVyTimeUs = sample.timeUs
            }
            if vy >= exit {
                concLastActiveOrdinal = sample.ordinal
                concLastActiveTimeUs = sample.timeUs
                concLastActiveY = sample.point.y
                concSettleStartUs = nil
            } else if concSettleStartUs == nil {
                concSettleStartUs = sample.timeUs
            }

            let reversedDown = confirmedDir == .down
            let settledAtTop = concSettleStartUs.map { sample.timeUs - $0 >= config.concentricSettleUs } ?? false
            guard reversedDown || settledAtTop else { return nil }

            let concDurationUs = max(concLastActiveTimeUs - concStartTimeUs, 1)
            let timeSinceFreeFallUs: Int64 = (olympicRecentFreeFallTimeUs != .min)
                ? (concStartTimeUs - olympicRecentFreeFallTimeUs)
                : .max
            let peakFraction = Double(concPeakVyTimeUs - concStartTimeUs) / Double(concDurationUs)
            let isFloorDropBounce = timeSinceFreeFallUs >= 0 && timeSinceFreeFallUs <= 250_000
                && (concPeakVy > 3.2 || peakFraction <= 0.30)

            let rep: LiveEncoderRep?
            if !isFloorDropBounce && concPeakVy >= 0.55 {
                rep = tryCompleteRepetition(
                    sampleTimeUs: sample.timeUs,
                    eccentricDurationSec: nil,
                    repStartOrdinal: concStartOrdinal,
                    romReferenceMinY: concStartY,
                    alerts: alerts
                )
            } else {
                rep = nil
            }
            if rep != nil {
                olympicWaitingForReturn = true
                olympicLastStartY = concStartY
                olympicLastApexY = concMaxY
                olympicLastRom = max(concMaxY - concStartY, minDisplacementM)
                olympicLastEndTimeUs = concLastActiveTimeUs
            } else {
                activeRepPath.removeAll(keepingCapacity: true)
            }
            concSettleStartUs = nil
            phase = .idle
            return rep
        }
    }

    private func beginEccentricFromPending(current: SmoothedSample) {
        phase = .eccentric
        eccStartOrdinal = pendingStartOrdinal
        eccStartTimeUs = pendingStartTimeUs
        eccStartY = pendingStartY
        eccLastActiveTimeUs = current.timeUs
        eccLastActiveY = current.point.y
        var minY = min(pendingStartY, current.point.y)
        for s in recentSmoothed where s.ordinal >= pendingStartOrdinal && s.ordinal <= current.ordinal {
            if s.point.y < minY { minY = s.point.y }
        }
        eccMinY = minY
        resetBottomPauseState()
        activeRepPath.removeAll(keepingCapacity: true)
    }

    private func beginConcentricFromPending(current: SmoothedSample) {
        var onsetOrdinal = pendingStartOrdinal
        var onsetTimeUs = pendingStartTimeUs
        var onsetY = pendingStartY
        let exit = config.exitVelocityMps
        let maxBacktrackUs: Int64 = 250_000
        for s in recentSmoothed.reversed() {
            if s.ordinal > pendingStartOrdinal { continue }
            if pendingStartTimeUs - s.timeUs > maxBacktrackUs { break }
            if s.velocityYMps >= exit {
                onsetOrdinal = s.ordinal
                onsetTimeUs = s.timeUs
                onsetY = s.point.y
            } else {
                break
            }
        }
        let wasIdle = phase == .idle
        phase = .concentric
        concStartOrdinal = onsetOrdinal
        concStartTimeUs = onsetTimeUs
        concStartY = onsetY
        concLastActiveOrdinal = current.ordinal
        concLastActiveTimeUs = current.timeUs
        concLastActiveY = current.point.y
        var maxY = max(onsetY, current.point.y)
        var peakVy = max(0.0, current.velocityYMps)
        var peakVyTimeUs = current.timeUs
        for s in recentSmoothed where s.ordinal >= onsetOrdinal && s.ordinal <= current.ordinal {
            if s.point.y > maxY { maxY = s.point.y }
            if s.velocityYMps > peakVy {
                peakVy = s.velocityYMps
                peakVyTimeUs = s.timeUs
            }
        }
        concMaxY = maxY
        concPeakVy = peakVy
        concPeakVyTimeUs = peakVyTimeUs
        concSettleStartUs = nil
        resetBottomPauseState()
        if wasIdle {
            activeRepPath.removeAll(keepingCapacity: true)
        }
    }

    private func tryCompleteRepetition(
        sampleTimeUs: Int64,
        eccentricDurationSec: Double?,
        repStartOrdinal: Int,
        romReferenceMinY: Double,
        alerts: LiveEncoderAlertConfig
    ) -> LiveEncoderRep? {
        defer { activeRepPath.removeAll(keepingCapacity: true) }
        let concDurationUs = concLastActiveTimeUs - concStartTimeUs
        guard concDurationUs >= config.minimumPhaseDurationUs else { return nil }
        let concDisplacementM = concLastActiveY - concStartY
        guard concDisplacementM >= minDisplacementM else { return nil }

        let concTimeSec = Double(concDurationUs) / 1_000_000.0
        let mcv = concDisplacementM / concTimeSec
        guard mcv.isFinite, mcv >= config.minValidMcvMps, mcv <= config.maxValidMcvMps else { return nil }

        let romM = max(concDisplacementM, concMaxY - romReferenceMinY)
        let best = max(bestMcvMps ?? mcv, mcv)
        bestMcvMps = best
        let velocityLossPct = best > 0.0 ? max(100.0 * (best - mcv) / best, 0.0) : 0.0

        let belowMin = alerts.minVelocityMps.map { mcv < $0 } ?? false
        let lossExceeded = !completedReps.isEmpty && (alerts.maxVelocityLossPercent.map { velocityLossPct >= $0 } ?? false)
        let alertKind: LiveRepAlertKind
        if belowMin && lossExceeded {
            alertKind = .both
        } else if belowMin {
            alertKind = .velocityBelowMin
        } else if lossExceeded {
            alertKind = .velocityLossExceeded
        } else {
            alertKind = .none
        }

        let peakVelocity: Double?
        if observedFps >= config.minFpsForPeakVelocity && concPeakVy.isFinite && concPeakVy >= mcv {
            peakVelocity = concPeakVy
        } else {
            peakVelocity = nil
        }

        let romDropPct: Double?
        if let baseline = baselineRomMeters {
            romDropPct = baseline > 1e-6 ? max((baseline - romM) / baseline * 100.0, 0.0) : 0.0
        } else {
            baselineRomMeters = romM
            romDropPct = nil
        }
        let shortRom = romDropPct.flatMap { drop in
            alerts.romDropThresholdPercent.map { drop >= Double($0) }
        } ?? false

        if activeRepPath.count >= 3 {
            lastCompletedBarPath = LiveBarPathAnalyzer.fromPoints(activeRepPath)
        }

        let rep = LiveEncoderRep(
            repNumber: completedReps.count + 1,
            mcvMps: mcv,
            peakVelocityMps: peakVelocity,
            romMeters: romM,
            concentricTimeSec: concTimeSec,
            eccentricTimeSec: eccentricDurationSec,
            velocityLossPercent: velocityLossPct,
            alertKind: alertKind,
            completedTimestampUs: sampleTimeUs,
            startSampleOrdinal: repStartOrdinal,
            endSampleOrdinal: concLastActiveOrdinal,
            concentricStartOrdinal: concStartOrdinal,
            concentricEndOrdinal: concLastActiveOrdinal,
            romDropPercent: romDropPct,
            shortRomAlert: shortRom
        )
        completedReps.append(rep)
        return rep
    }

    private func resetPendingDirection() {
        pendingDirection = nil
        pendingStartOrdinal = -1
        pendingStartTimeUs = 0
        pendingStartY = 0.0
    }

    private func fitQuadraticMidpoint(buffer: [RawObservation]) -> SmoothedSample? {
        let count = buffer.count
        guard count >= 4 else { return nil }
        let midIdx = count / 2
        let mid = buffer[midIdx]
        let centerTime = mid.timeUs
        var taus = [Double](repeating: 0.0, count: count)
        var scale = 0.0
        for i in 0..<count {
            let tau = Double(buffer[i].timeUs - centerTime) / 1_000_000.0
            taus[i] = tau
            let a = abs(tau)
            if a > scale { scale = a }
        }
        guard scale.isFinite, scale > 1e-6 else { return nil }

        var n00 = 0.0, n01 = 0.0, n02 = 0.0
        var n11 = 0.0, n12 = 0.0, n22 = 0.0
        var rx0 = 0.0, rx1 = 0.0, rx2 = 0.0
        var ry0 = 0.0, ry1 = 0.0, ry2 = 0.0

        for i in 0..<count {
            let obs = buffer[i]
            let z = taus[i] / scale
            let z2 = z * z
            let conf = min(max(obs.confidence, 0.05), 1.0)
            let w = conf * conf
            let wx = w * obs.point.x
            let wy = w * obs.point.y
            rx0 += wx; rx1 += wx * z; rx2 += wx * z2
            ry0 += wy; ry1 += wy * z; ry2 += wy * z2
            let wz = w * z
            let wz2 = w * z2
            n00 += w; n01 += wz; n02 += wz2
            n11 += wz2; n12 += wz2 * z; n22 += wz2 * z2
        }

        let matrix = [
            [n00, n01, n02],
            [n01, n11, n12],
            [n02, n12, n22],
        ]
        guard let coeffX = solve3x3(matrix, rhs: [rx0, rx1, rx2]),
              let coeffY = solve3x3(matrix, rhs: [ry0, ry1, ry2]) else { return nil }

        let px = coeffX[0]
        let py = coeffY[0]
        let vx = coeffX[1] / scale
        let vy = coeffY[1] / scale
        guard px.isFinite, py.isFinite, vx.isFinite, vy.isFinite else { return nil }
        return SmoothedSample(
            ordinal: mid.ordinal,
            timeUs: mid.timeUs,
            point: MetricPoint(x: px, y: py),
            velocityXMps: vx,
            velocityYMps: vy,
            confidence: mid.confidence
        )
    }

    private func solve3x3(_ matrix: [[Double]], rhs: [Double]) -> [Double]? {
        var aug = (0..<3).map { r in [matrix[r][0], matrix[r][1], matrix[r][2], rhs[r]] }
        for pivot in 0..<3 {
            var best = pivot
            for row in (pivot + 1)..<3 {
                if abs(aug[row][pivot]) > abs(aug[best][pivot]) { best = row }
            }
            if abs(aug[best][pivot]) < 1e-10 { return nil }
            if best != pivot { aug.swapAt(pivot, best) }
            let div = aug[pivot][pivot]
            for col in pivot..<4 { aug[pivot][col] /= div }
            for row in 0..<3 where row != pivot {
                let factor = aug[row][pivot]
                for col in pivot..<4 { aug[row][col] -= factor * aug[pivot][col] }
            }
        }
        return [aug[0][3], aug[1][3], aug[2][3]]
    }

    public static func isCalibrationUsable(_ calibration: MetricCalibration) -> Bool {
        calibration.metersPerPixel.isFinite && calibration.metersPerPixel > 0.0
            && calibration.referenceLengthM.isFinite && calibration.referenceLengthM > 0.0
            && hypot(calibration.pointB.x - calibration.pointA.x, calibration.pointB.y - calibration.pointA.y)
                >= MetricScale.minimumReferencePixels
    }

    /// Trims dead idle frames before Rep 1 and after the final repetition, keeping `marginUs`
    /// on each side. Runs AFTER canonical smoothing/segmentation so metrics stay identical.
    static func trimAnalysisToActiveWindow(
        _ analysis: EncoderAnalysis,
        marginUs: Int64 = idleTrimMarginUs
    ) -> EncoderAnalysis {
        let samples = analysis.samples
        let reps = analysis.repetitions
        guard !samples.isEmpty, !reps.isEmpty else { return analysis }

        let lastIdx = samples.count - 1
        let firstRepStart = reps.map { rep in
            min(rep.startSample, min(rep.eccentricPhase.startSample, rep.concentricPhase.startSample))
        }.min().map { min(max($0, 0), lastIdx) } ?? 0
        let lastRepEnd = reps.map { rep in
            max(rep.endSample, max(rep.eccentricPhase.endSample, rep.concentricPhase.endSample))
        }.max().map { min(max($0, firstRepStart), lastIdx) } ?? lastIdx

        func sampleTimeUs(_ sample: EncoderSample) -> Int64 {
            sample.physicalTimeUs ?? sample.sourcePtsUs
        }
        let startAnchorUs = sampleTimeUs(samples[firstRepStart])
        let endAnchorUs = sampleTimeUs(samples[lastRepEnd])

        var keepStart = firstRepStart
        while keepStart > 0 && startAnchorUs - sampleTimeUs(samples[keepStart - 1]) <= marginUs {
            keepStart -= 1
        }
        var keepEnd = lastRepEnd
        while keepEnd < lastIdx && sampleTimeUs(samples[keepEnd + 1]) - endAnchorUs <= marginUs {
            keepEnd += 1
        }
        if keepStart == 0 && keepEnd == lastIdx { return analysis }

        let trimmedSamples: [EncoderSample] = (keepStart...keepEnd).enumerated().map { newOrdinal, oldIdx in
            let s = samples[oldIdx]
            return EncoderSample(
                ordinal: newOrdinal,
                frameIndex: s.frameIndex,
                sourcePtsUs: s.sourcePtsUs,
                physicalTimeUs: s.physicalTimeUs,
                rawPixelPoint: s.rawPixelPoint,
                rawMetricPoint: s.rawMetricPoint,
                smoothedMetricPoint: s.smoothedMetricPoint,
                velocityXMps: s.velocityXMps,
                velocityYMps: s.velocityYMps,
                confidence: s.confidence,
                trackingStatus: s.trackingStatus,
                observationKind: s.observationKind,
                fitResidualM: s.fitResidualM,
                gapBeforeUs: newOrdinal == 0 ? nil : s.gapBeforeUs
            )
        }
        let maxIdx = trimmedSamples.count - 1
        let shiftedReps: [EncoderRepetition] = reps.map { rep in
            let s = min(max(rep.startSample - keepStart, 0), maxIdx)
            let e = min(max(rep.endSample - keepStart, s), maxIdx)
            let es = min(max(rep.eccentricPhase.startSample - keepStart, 0), maxIdx)
            let ee = min(max(rep.eccentricPhase.endSample - keepStart, es), maxIdx)
            let cs = min(max(rep.concentricPhase.startSample - keepStart, 0), maxIdx)
            let ce = min(max(rep.concentricPhase.endSample - keepStart, cs), maxIdx)
            return EncoderRepetition(
                ordinal: rep.ordinal,
                startSample: s,
                endSample: e,
                eccentricPhase: MovementPhase(direction: rep.eccentricPhase.direction, startSample: es, endSample: ee),
                concentricPhase: MovementPhase(direction: rep.concentricPhase.direction, startSample: cs, endSample: ce),
                quality: rep.quality,
                reasons: rep.reasons,
                metrics: rep.metrics
            )
        }
        let warnings = EncoderAnalysisWarnings.derive(
            timingDecision: analysis.timingDecision,
            samples: trimmedSamples,
            repetitions: shiftedReps
        )
        return EncoderAnalysis(
            setup: analysis.setup,
            timingDecision: analysis.timingDecision,
            calibration: analysis.calibration,
            samples: trimmedSamples,
            repetitions: shiftedReps,
            effectiveFps: analysis.effectiveFps,
            smoothingWindowSamples: analysis.smoothingWindowSamples,
            velocityEnterMps: analysis.velocityEnterMps,
            velocityExitMps: analysis.velocityExitMps,
            warnings: warnings,
            config: analysis.config
        )
    }
}
