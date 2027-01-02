import Foundation

/// Encoder/VBT models (Slice 9B), ported from Kotlin `EncoderModels.kt`.
/// Raw values are the persisted/storage keys. `EncoderObservationKind`
/// avoids colliding with the tracking module's `ObservationKind`.

public struct EncoderInputError: Error, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

public enum EncoderMovementPattern: String, CaseIterable, Codable, Sendable {
    case eccentricFirst = "ECCENTRIC_FIRST"
    case concentricFirst = "CONCENTRIC_FIRST"
    case olympicPull = "OLYMPIC_PULL"
}

public enum EncoderExercise: String, CaseIterable, Codable, Sendable {
    case benchPress = "BENCH_PRESS"
    case squat = "SQUAT"
    case deadlift = "DEADLIFT"
    case pullUp = "PULL_UP"
    case clean = "CLEAN"
    case snatch = "SNATCH"

    public var movementPattern: EncoderMovementPattern {
        switch self {
        case .benchPress, .squat: return .eccentricFirst
        case .deadlift, .pullUp: return .concentricFirst
        case .clean, .snatch: return .olympicPull
        }
    }

    public var eccentricFirst: Bool { movementPattern == .eccentricFirst }

    /// Literature-backed default Minimum Velocity Threshold (m/s at 1RM),
    /// from Kotlin `LoadVelocityProfileEngine.defaultMvtMps`.
    public var defaultMvtMps: Double {
        switch self {
        case .benchPress: return 0.17
        case .squat: return 0.30
        case .deadlift: return 0.15
        case .pullUp: return 0.23
        case .clean: return 0.90
        case .snatch: return 1.10
        }
    }
}

public struct EncoderSetup: Equatable, Codable, Sendable {
    public let exercise: EncoderExercise
    public let loadKg: Double

    public init(exercise: EncoderExercise, loadKg: Double) throws {
        guard loadKg.isFinite, loadKg >= 0 else {
            throw EncoderInputError("loadKg must be finite and >= 0, was \(loadKg)")
        }
        self.exercise = exercise
        self.loadKg = loadKg
    }
}

public enum VideoTimingMode: String, CaseIterable, Codable, Sendable {
    case realTime = "REAL_TIME"
    case slowMotion = "SLOW_MOTION"
    case unknown = "UNKNOWN"
}

public struct VideoTimingDecision: Equatable, Codable, Sendable {
    public let mode: VideoTimingMode
    public let slowMotionFactor: Double

    public init(mode: VideoTimingMode, slowMotionFactor: Double = 1.0) throws {
        guard slowMotionFactor.isFinite, slowMotionFactor > 0 else {
            throw EncoderInputError("slowMotionFactor must be finite and > 0")
        }
        switch mode {
        case .realTime:
            guard slowMotionFactor == 1.0 else { throw EncoderInputError("REAL_TIME requires factor 1.0") }
        case .slowMotion:
            guard slowMotionFactor > 1.0 else { throw EncoderInputError("SLOW_MOTION requires factor > 1.0") }
        case .unknown:
            break
        }
        self.mode = mode
        self.slowMotionFactor = slowMotionFactor
    }

    public var isReliable: Bool { mode != .unknown }
    public var timeScale: Double? { isReliable ? 1.0 / slowMotionFactor : nil }
}

/// Metric-space point (meters), y up (Kotlin `MetricPoint`).
public struct MetricPoint: Equatable, Codable, Sendable {
    public let x: Double
    public let y: Double
    public init(x: Double, y: Double) {
        precondition(x.isFinite && y.isFinite, "MetricPoint coordinates must be finite.")
        self.x = x; self.y = y
    }
}

public enum EncoderObservationKind: String, CaseIterable, Codable, Sendable {
    case measured = "MEASURED"
    case missing = "MISSING"
}

public struct EncoderSample: Equatable, Sendable {
    public let ordinal: Int
    public let frameIndex: Int
    public let sourcePtsUs: Int64
    public let physicalTimeUs: Int64?
    public let rawPixelPoint: TrackingPoint?
    public let rawMetricPoint: MetricPoint?
    public let smoothedMetricPoint: MetricPoint?
    public let velocityXMps: Double?
    public let velocityYMps: Double?
    public let confidence: Double
    public let trackingStatus: TrackingStatus
    public let observationKind: EncoderObservationKind
    public let fitResidualM: Double?
    public let gapBeforeUs: Int64?

    public init(ordinal: Int, frameIndex: Int, sourcePtsUs: Int64, physicalTimeUs: Int64?,
                rawPixelPoint: TrackingPoint?, rawMetricPoint: MetricPoint?,
                smoothedMetricPoint: MetricPoint?, velocityXMps: Double?, velocityYMps: Double?,
                confidence: Double, trackingStatus: TrackingStatus,
                observationKind: EncoderObservationKind, fitResidualM: Double?, gapBeforeUs: Int64?) {
        self.ordinal = ordinal; self.frameIndex = frameIndex; self.sourcePtsUs = sourcePtsUs
        self.physicalTimeUs = physicalTimeUs; self.rawPixelPoint = rawPixelPoint
        self.rawMetricPoint = rawMetricPoint; self.smoothedMetricPoint = smoothedMetricPoint
        self.velocityXMps = velocityXMps; self.velocityYMps = velocityYMps
        self.confidence = confidence; self.trackingStatus = trackingStatus
        self.observationKind = observationKind; self.fitResidualM = fitResidualM
        self.gapBeforeUs = gapBeforeUs
    }

    public var verticalPositionM: Double? { smoothedMetricPoint?.y }
    public var verticalVelocityMps: Double? { velocityYMps }
}

public enum MovementDirection: String, CaseIterable, Codable, Sendable {
    case up = "UP"
    case down = "DOWN"
}

public struct MovementPhase: Equatable, Codable, Sendable {
    public let direction: MovementDirection
    public let startSample: Int
    public let endSample: Int
    public init(direction: MovementDirection, startSample: Int, endSample: Int) {
        precondition(startSample >= 0 && endSample >= startSample, "Invalid phase range.")
        self.direction = direction; self.startSample = startSample; self.endSample = endSample
    }
}

public enum RepetitionQuality: String, CaseIterable, Codable, Sendable {
    case valid = "VALID"
    case uncertain = "UNCERTAIN"
    case invalid = "INVALID"
}

public enum QualityReason: String, CaseIterable, Codable, Sendable {
    case unreliableTime = "UNRELIABLE_TIME"
    case incompletePhase = "INCOMPLETE_PHASE"
    case trackingLost = "TRACKING_LOST"
    case uncertainTracking = "UNCERTAIN_TRACKING"
    case lowConfidence = "LOW_CONFIDENCE"
    case ptsGap = "PTS_GAP"
    case turnaroundGap = "TURNAROUND_GAP"
    case insufficientSamplingRate = "INSUFFICIENT_SAMPLING_RATE"
    case discontinuity = "DISCONTINUITY"
    case romOutlier = "ROM_OUTLIER"
}

public enum EncoderMetricKey: String, CaseIterable, Codable, Sendable {
    case mcv = "MCV"
    case mpv = "MPV"
    case peakVelocity = "PEAK_VELOCITY"
    case rom = "ROM"
    case concentricTime = "CONCENTRIC_TIME"
    case eccentricTime = "ECCENTRIC_TIME"
    case meanEccentricVelocity = "MEAN_ECCENTRIC_VELOCITY"
    case pauseTime = "PAUSE_TIME"
    case velocityLoss = "VELOCITY_LOSS"
}

public enum EncoderMetricUnit: String, CaseIterable, Codable, Sendable {
    case meterPerSecond = "METER_PER_SECOND"
    case meter = "METER"
    case second = "SECOND"
    case percent = "PERCENT"
}

public enum MetricValidity: String, CaseIterable, Codable, Sendable {
    case valid = "VALID"
    case lowConfidence = "LOW_CONFIDENCE"
    case invalid = "INVALID"
}

public struct EncoderMetric: Equatable, Codable, Sendable {
    public let key: EncoderMetricKey
    public let value: Double?
    public let unit: EncoderMetricUnit
    public let validity: MetricValidity
    public let reason: QualityReason?

    public init(key: EncoderMetricKey, value: Double?, unit: EncoderMetricUnit,
                validity: MetricValidity, reason: QualityReason? = nil) {
        precondition(value == nil || value!.isFinite, "Metric value must be finite when present.")
        precondition(validity == .invalid || value != nil, "A non-invalid metric requires a value.")
        self.key = key; self.value = value; self.unit = unit
        self.validity = validity; self.reason = reason
    }
}

public struct EncoderRepetition: Equatable, Sendable {
    public let ordinal: Int
    public let startSample: Int
    public let endSample: Int
    public let eccentricPhase: MovementPhase
    public let concentricPhase: MovementPhase
    public let quality: RepetitionQuality
    public let reasons: Set<QualityReason>
    public let metrics: [EncoderMetric]

    public init(ordinal: Int, startSample: Int, endSample: Int,
                eccentricPhase: MovementPhase, concentricPhase: MovementPhase,
                quality: RepetitionQuality, reasons: Set<QualityReason>, metrics: [EncoderMetric]) {
        self.ordinal = ordinal; self.startSample = startSample; self.endSample = endSample
        self.eccentricPhase = eccentricPhase; self.concentricPhase = concentricPhase
        self.quality = quality; self.reasons = reasons; self.metrics = metrics
    }

    public func metric(_ key: EncoderMetricKey) -> EncoderMetric? {
        metrics.first { $0.key == key }
    }

    func withQuality(_ quality: RepetitionQuality, reasons: Set<QualityReason>) -> EncoderRepetition {
        EncoderRepetition(
            ordinal: ordinal, startSample: startSample, endSample: endSample,
            eccentricPhase: eccentricPhase, concentricPhase: concentricPhase,
            quality: quality, reasons: reasons, metrics: metrics
        )
    }

    func withMetrics(_ metrics: [EncoderMetric]) -> EncoderRepetition {
        EncoderRepetition(
            ordinal: ordinal, startSample: startSample, endSample: endSample,
            eccentricPhase: eccentricPhase, concentricPhase: concentricPhase,
            quality: quality, reasons: reasons, metrics: metrics
        )
    }

    func withOrdinal(_ ordinal: Int) -> EncoderRepetition {
        EncoderRepetition(
            ordinal: ordinal, startSample: startSample, endSample: endSample,
            eccentricPhase: eccentricPhase, concentricPhase: concentricPhase,
            quality: quality, reasons: reasons, metrics: metrics
        )
    }
}

public struct EncoderAnalysisConfig: Equatable, Codable, Sendable {
    public var version: Int = 1
    public var minimumVelocityMps: Double = 0.04
    public var noiseMultiplier: Double = 4.0
    public var exitRatio: Double = 0.5
    public var minimumDirectionHoldUs: Int64 = 50_000
    public var stationaryDurationUs: Int64 = 300_000
    public var pauseDurationUs: Int64 = 150_000
    public var minimumPhaseDurationUs: Int64 = 150_000
    public var minimumPhaseDisplacementM: Double = 0.02
    public var romOutlierFraction: Double = 0.20
    public var minimumMedianConfidence: Double = 0.50
    public var maximumUncertainFraction: Double = 0.15

    public init() {}

    public func validate() throws {
        guard version > 0,
              minimumVelocityMps > 0, noiseMultiplier > 0,
              (0.0...1.0).contains(exitRatio),
              minimumDirectionHoldUs > 0, stationaryDurationUs > 0, pauseDurationUs > 0,
              minimumPhaseDurationUs > 0, minimumPhaseDisplacementM > 0,
              (0.0...1.0).contains(romOutlierFraction),
              (0.0...1.0).contains(minimumMedianConfidence),
              (0.0...1.0).contains(maximumUncertainFraction) else {
            throw EncoderInputError("Invalid EncoderAnalysisConfig.")
        }
    }
}

/// Stable session warnings (Kotlin `EncoderAnalysisWarnings`, Spanish keys
/// kept for parity; the UI presents its own localized copy).
public enum EncoderAnalysisWarnings {
    public static let unreliableTimeline = "La cronología física no está confirmada; no se calculan velocidades ni repeticiones."
    public static let trackingLost = "El tracking se perdió antes de terminar el vídeo."
    public static let noRepetitions = "No se detectaron repeticiones completas."
    public static let noValidRepetitions = "No hay repeticiones válidas para el resumen de la serie."

    public static func derive(
        timingDecision: VideoTimingDecision,
        samples: [EncoderSample],
        repetitions: [EncoderRepetition]
    ) -> [String] {
        var out: [String] = []
        if !timingDecision.isReliable { out.append(unreliableTimeline) }
        if samples.contains(where: { $0.trackingStatus == .lost }) { out.append(trackingLost) }
        if timingDecision.isReliable && repetitions.isEmpty { out.append(noRepetitions) }
        if timingDecision.isReliable && !repetitions.isEmpty
            && !repetitions.contains(where: { $0.quality == .valid }) {
            out.append(noValidRepetitions)
        }
        return out
    }
}

public struct EncoderAnalysis: Equatable, Sendable {
    public let setup: EncoderSetup
    public let timingDecision: VideoTimingDecision
    public let calibration: MetricCalibration
    public let samples: [EncoderSample]
    public let repetitions: [EncoderRepetition]
    public let effectiveFps: Double?
    public let smoothingWindowSamples: Int
    public let velocityEnterMps: Double?
    public let velocityExitMps: Double?
    public let warnings: [String]
    public let config: EncoderAnalysisConfig

    public init(setup: EncoderSetup, timingDecision: VideoTimingDecision, calibration: MetricCalibration,
                samples: [EncoderSample], repetitions: [EncoderRepetition], effectiveFps: Double?,
                smoothingWindowSamples: Int, velocityEnterMps: Double?, velocityExitMps: Double?,
                warnings: [String], config: EncoderAnalysisConfig = EncoderAnalysisConfig()) {
        self.setup = setup; self.timingDecision = timingDecision; self.calibration = calibration
        self.samples = samples; self.repetitions = repetitions; self.effectiveFps = effectiveFps
        self.smoothingWindowSamples = smoothingWindowSamples
        self.velocityEnterMps = velocityEnterMps; self.velocityExitMps = velocityExitMps
        self.warnings = warnings; self.config = config
    }

    public var validRepetitions: [EncoderRepetition] {
        repetitions.filter { $0.quality == .valid }
    }

    public var bestMcv: Double? {
        validRepetitions.compactMap { $0.metric(.mcv)?.value }.max()
    }

    public var setVelocityLoss: Double? {
        guard validRepetitions.count >= 2 else { return nil }
        return validRepetitions.last?.metric(.velocityLoss)?.value
    }

    func withRepetitions(_ repetitions: [EncoderRepetition], warnings: [String]) -> EncoderAnalysis {
        EncoderAnalysis(
            setup: setup, timingDecision: timingDecision, calibration: calibration,
            samples: samples, repetitions: repetitions, effectiveFps: effectiveFps,
            smoothingWindowSamples: smoothingWindowSamples, velocityEnterMps: velocityEnterMps,
            velocityExitMps: velocityExitMps, warnings: warnings, config: config
        )
    }
}
