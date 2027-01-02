import Foundation

/// Persisted encoder session graph (Slice 9C, schema v8): session root,
/// repetitions with phase ranges, per-repetition metrics, and the sample
/// trace as JSON bytes. Trace DTOs mirror the stored sample fields
/// (Kotlin `BackupEncoderSample` shape) so traces round-trip exactly.

public struct SavedEncoderMetric: Equatable, Codable, Sendable {
    public let key: EncoderMetricKey
    public let value: Double?
    public let unit: EncoderMetricUnit
    public let validity: MetricValidity
    public let reason: QualityReason?

    public init(key: EncoderMetricKey, value: Double?, unit: EncoderMetricUnit,
                validity: MetricValidity, reason: QualityReason? = nil) {
        self.key = key; self.value = value; self.unit = unit
        self.validity = validity; self.reason = reason
    }

    init(_ metric: EncoderMetric) {
        self.init(key: metric.key, value: metric.value, unit: metric.unit,
                  validity: metric.validity, reason: metric.reason)
    }

    public var asMetric: EncoderMetric {
        EncoderMetric(key: key, value: value, unit: unit, validity: validity, reason: reason)
    }
}

public struct SavedEncoderRepetition: Equatable, Codable, Sendable, Identifiable {
    public let id: UUID
    public let ordinal: Int
    public let startSample: Int
    public let endSample: Int
    public let eccentricPhase: MovementPhase
    public let concentricPhase: MovementPhase
    public let quality: RepetitionQuality
    public let reasons: Set<QualityReason>
    public let metrics: [SavedEncoderMetric]

    public init(id: UUID = UUID(), ordinal: Int, startSample: Int, endSample: Int,
                eccentricPhase: MovementPhase, concentricPhase: MovementPhase,
                quality: RepetitionQuality, reasons: Set<QualityReason>, metrics: [SavedEncoderMetric]) {
        self.id = id; self.ordinal = ordinal; self.startSample = startSample; self.endSample = endSample
        self.eccentricPhase = eccentricPhase; self.concentricPhase = concentricPhase
        self.quality = quality; self.reasons = reasons; self.metrics = metrics
    }

    public init(_ repetition: EncoderRepetition, id: UUID = UUID()) {
        self.init(
            id: id, ordinal: repetition.ordinal, startSample: repetition.startSample,
            endSample: repetition.endSample, eccentricPhase: repetition.eccentricPhase,
            concentricPhase: repetition.concentricPhase, quality: repetition.quality,
            reasons: repetition.reasons, metrics: repetition.metrics.map(SavedEncoderMetric.init)
        )
    }

    public var asRepetition: EncoderRepetition {
        EncoderRepetition(
            ordinal: ordinal, startSample: startSample, endSample: endSample,
            eccentricPhase: eccentricPhase, concentricPhase: concentricPhase,
            quality: quality, reasons: reasons, metrics: metrics.map(\.asMetric)
        )
    }
}

/// One stored trace sample (exact persisted fields, no reconstruction).
public struct SavedEncoderSample: Equatable, Codable, Sendable {
    public let ordinal: Int
    public let frameIndex: Int
    public let sourcePtsUs: Int64
    public let physicalTimeUs: Int64?
    public let rawPixelX: Double?
    public let rawPixelY: Double?
    public let rawMetricX: Double?
    public let rawMetricY: Double?
    public let smoothedMetricX: Double?
    public let smoothedMetricY: Double?
    public let velocityXMps: Double?
    public let velocityYMps: Double?
    public let confidence: Double
    public let trackingStatus: String
    public let observationKind: String
    public let fitResidualM: Double?
    public let gapBeforeUs: Int64?

    public init(ordinal: Int, frameIndex: Int, sourcePtsUs: Int64, physicalTimeUs: Int64?,
                rawPixelX: Double?, rawPixelY: Double?, rawMetricX: Double?, rawMetricY: Double?,
                smoothedMetricX: Double?, smoothedMetricY: Double?,
                velocityXMps: Double?, velocityYMps: Double?, confidence: Double,
                trackingStatus: String, observationKind: String,
                fitResidualM: Double?, gapBeforeUs: Int64?) {
        self.ordinal = ordinal; self.frameIndex = frameIndex; self.sourcePtsUs = sourcePtsUs
        self.physicalTimeUs = physicalTimeUs; self.rawPixelX = rawPixelX; self.rawPixelY = rawPixelY
        self.rawMetricX = rawMetricX; self.rawMetricY = rawMetricY
        self.smoothedMetricX = smoothedMetricX; self.smoothedMetricY = smoothedMetricY
        self.velocityXMps = velocityXMps; self.velocityYMps = velocityYMps
        self.confidence = confidence; self.trackingStatus = trackingStatus
        self.observationKind = observationKind; self.fitResidualM = fitResidualM
        self.gapBeforeUs = gapBeforeUs
    }

    public init(_ sample: EncoderSample) {
        ordinal = sample.ordinal
        frameIndex = sample.frameIndex
        sourcePtsUs = sample.sourcePtsUs
        physicalTimeUs = sample.physicalTimeUs
        rawPixelX = sample.rawPixelPoint?.x
        rawPixelY = sample.rawPixelPoint?.y
        rawMetricX = sample.rawMetricPoint?.x
        rawMetricY = sample.rawMetricPoint?.y
        smoothedMetricX = sample.smoothedMetricPoint?.x
        smoothedMetricY = sample.smoothedMetricPoint?.y
        velocityXMps = sample.velocityXMps
        velocityYMps = sample.velocityYMps
        confidence = sample.confidence
        trackingStatus = EncoderCsvExport.csvStatusName(sample.trackingStatus)
        observationKind = sample.observationKind.rawValue
        fitResidualM = sample.fitResidualM
        gapBeforeUs = sample.gapBeforeUs
    }

    public var asSample: EncoderSample {
        EncoderSample(
            ordinal: ordinal, frameIndex: frameIndex, sourcePtsUs: sourcePtsUs,
            physicalTimeUs: physicalTimeUs,
            rawPixelPoint: (rawPixelX != nil && rawPixelY != nil)
                ? TrackingPoint(x: rawPixelX!, y: rawPixelY!) : nil,
            rawMetricPoint: (rawMetricX != nil && rawMetricY != nil)
                ? MetricPoint(x: rawMetricX!, y: rawMetricY!) : nil,
            smoothedMetricPoint: (smoothedMetricX != nil && smoothedMetricY != nil)
                ? MetricPoint(x: smoothedMetricX!, y: smoothedMetricY!) : nil,
            velocityXMps: velocityXMps, velocityYMps: velocityYMps,
            confidence: confidence,
            trackingStatus: EncoderCsvExport.parseCsvStatusName(trackingStatus) ?? .lost,
            observationKind: EncoderObservationKind(rawValue: observationKind) ?? .missing,
            fitResidualM: fitResidualM, gapBeforeUs: gapBeforeUs
        )
    }
}

public struct SavedEncoderSession: Equatable, Codable, Sendable, Identifiable {
    public let id: UUID
    public let sessionKey: String
    public let ownerID: UUID?
    public let exercise: EncoderExercise
    public let loadKg: Double
    public let recordedAt: Date
    public let sourceKind: String?
    public let observedFps: Double?
    public let nominalFps: Double?
    public let captureFps: Double?
    public let timingMode: VideoTimingMode
    public let slowMotionFactor: Double
    public let calibrationFrameIndex: Int?
    public let calibrationPointA: TrackingPoint?
    public let calibrationPointB: TrackingPoint?
    public let referenceLengthM: Double?
    public let metersPerPixel: Double?
    public let analysisVersion: Int
    public let repetitions: [SavedEncoderRepetition]
    public let bestMcv: Double?
    public let setVelocityLoss: Double?
    public let notes: String?
    public let config: EncoderAnalysisConfig
    public let trace: [SavedEncoderSample]

    public init(
        id: UUID = UUID(), sessionKey: String, ownerID: UUID?, exercise: EncoderExercise,
        loadKg: Double, recordedAt: Date = Date(), sourceKind: String? = nil,
        observedFps: Double? = nil, nominalFps: Double? = nil, captureFps: Double? = nil,
        timingMode: VideoTimingMode, slowMotionFactor: Double = 1.0,
        calibrationFrameIndex: Int? = nil, calibrationPointA: TrackingPoint? = nil,
        calibrationPointB: TrackingPoint? = nil, referenceLengthM: Double? = nil,
        metersPerPixel: Double? = nil, analysisVersion: Int = 1,
        repetitions: [SavedEncoderRepetition], bestMcv: Double? = nil,
        setVelocityLoss: Double? = nil, notes: String? = nil,
        config: EncoderAnalysisConfig = EncoderAnalysisConfig(),
        trace: [SavedEncoderSample] = []
    ) {
        self.id = id; self.sessionKey = sessionKey; self.ownerID = ownerID
        self.exercise = exercise; self.loadKg = loadKg; self.recordedAt = recordedAt
        self.sourceKind = sourceKind; self.observedFps = observedFps
        self.nominalFps = nominalFps; self.captureFps = captureFps
        self.timingMode = timingMode; self.slowMotionFactor = slowMotionFactor
        self.calibrationFrameIndex = calibrationFrameIndex
        self.calibrationPointA = calibrationPointA; self.calibrationPointB = calibrationPointB
        self.referenceLengthM = referenceLengthM; self.metersPerPixel = metersPerPixel
        self.analysisVersion = analysisVersion; self.repetitions = repetitions
        self.bestMcv = bestMcv; self.setVelocityLoss = setVelocityLoss; self.notes = notes
        self.config = config; self.trace = trace
    }

    /// Builds the persisted graph from a computed analysis.
    public static func make(
        id: UUID = UUID(), sessionKey: String, ownerID: UUID?,
        analysis: EncoderAnalysis, recordedAt: Date = Date(), sourceKind: String? = nil,
        observedFps: Double? = nil, nominalFps: Double? = nil, captureFps: Double? = nil,
        calibration: MetricCalibration? = nil, notes: String? = nil
    ) -> SavedEncoderSession {
        let effectiveCalibration = calibration ?? analysis.calibration
        return SavedEncoderSession(
            id: id, sessionKey: sessionKey, ownerID: ownerID,
            exercise: analysis.setup.exercise, loadKg: analysis.setup.loadKg,
            recordedAt: recordedAt, sourceKind: sourceKind,
            observedFps: observedFps, nominalFps: nominalFps, captureFps: captureFps,
            timingMode: analysis.timingDecision.mode,
            slowMotionFactor: analysis.timingDecision.slowMotionFactor,
            calibrationFrameIndex: effectiveCalibration.frameIndex,
            calibrationPointA: TrackingPoint(x: effectiveCalibration.pointA.x, y: effectiveCalibration.pointA.y),
            calibrationPointB: TrackingPoint(x: effectiveCalibration.pointB.x, y: effectiveCalibration.pointB.y),
            referenceLengthM: effectiveCalibration.referenceLengthM,
            metersPerPixel: effectiveCalibration.metersPerPixel,
            analysisVersion: analysis.config.version,
            repetitions: analysis.repetitions.map { SavedEncoderRepetition($0) },
            bestMcv: analysis.bestMcv, setVelocityLoss: analysis.setVelocityLoss,
            notes: notes, config: analysis.config,
            trace: analysis.samples.map(SavedEncoderSample.init)
        )
    }

    public var totalRepetitions: Int { repetitions.count }
    public var validRepetitions: Int { repetitions.filter { $0.quality == .valid }.count }

    /// Deterministic JSON bytes stored in `encoder_session_traces.trace_json`.
    public func traceJSONData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(trace)
    }

    public static func decodeTrace(_ data: Data) throws -> [SavedEncoderSample] {
        try JSONDecoder().decode([SavedEncoderSample].self, from: data)
    }
}

/// Save-time validation mirroring the v8 CHECKs and DAO rules.
public func encoderValidateForSave(_ s: SavedEncoderSession) throws {
    func req(_ condition: Bool, _ message: String) throws {
        if !condition { throw EncoderInputError(message) }
    }
    try req(!s.sessionKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "sessionKey must not be blank")
    try req(s.loadKg.isFinite && s.loadKg >= 0, "loadKg must be finite and >= 0")
    try req(s.slowMotionFactor.isFinite && s.slowMotionFactor > 0, "slowMotionFactor must be > 0")
    for (name, fps) in [("observedFps", s.observedFps), ("nominalFps", s.nominalFps), ("captureFps", s.captureFps)] {
        if let fps { try req(fps.isFinite && fps > 0, "\(name) must be > 0 when present") }
    }
    try s.config.validate()
    try req(Int32(exactly: s.analysisVersion) != nil, "analysisVersion out of Int32 range")
    try req(Int32(exactly: s.totalRepetitions) != nil, "totalRepetitions out of Int32 range")
    try req(Int32(exactly: s.validRepetitions) != nil, "validRepetitions out of Int32 range")
    if let idx = s.calibrationFrameIndex {
        try req(idx >= 0 && Int32(exactly: idx) != nil, "calibrationFrameIndex must be in 0...Int32.max")
    }
    try req(s.repetitions.map(\.ordinal).sorted() == Array(s.repetitions.indices),
            "repetition ordinals must be contiguous from 0")
    for rep in s.repetitions {
        try req(Int32(exactly: rep.ordinal) != nil, "repetition ordinal out of Int32 range")
        try req(rep.startSample >= 0 && rep.endSample >= rep.startSample, "invalid repetition range")
        try req(Int32(exactly: rep.startSample) != nil && Int32(exactly: rep.endSample) != nil,
                "repetition sample bounds out of Int32 range")
        try req(rep.eccentricPhase.startSample >= 0 && rep.eccentricPhase.endSample >= rep.eccentricPhase.startSample,
                "invalid eccentric phase bounds")
        try req(Int32(exactly: rep.eccentricPhase.startSample) != nil && Int32(exactly: rep.eccentricPhase.endSample) != nil,
                "eccentric phase bounds out of Int32 range")
        try req(rep.concentricPhase.startSample >= 0 && rep.concentricPhase.endSample >= rep.concentricPhase.startSample,
                "invalid concentric phase bounds")
        try req(Int32(exactly: rep.concentricPhase.startSample) != nil && Int32(exactly: rep.concentricPhase.endSample) != nil,
                "concentric phase bounds out of Int32 range")
        var seenKeys = Set<EncoderMetricKey>()
        for metric in rep.metrics {
            try req(seenKeys.insert(metric.key).inserted, "duplicate metric key \(metric.key.rawValue)")
            if let v = metric.value { try req(v.isFinite, "metric value must be finite") }
        }
    }
}
