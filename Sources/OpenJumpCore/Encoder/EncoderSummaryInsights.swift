import Foundation

/// Pure visual fatigue tier for velocity loss percentages (ported from
/// Android 1.6 `EncoderSummaryInsights.kt`).
/// - `< 15%`: low fatigue (power / speed-strength)
/// - `15%..<25%`: moderate fatigue (strength / hypertrophy)
/// - `>= 25%`: high fatigue (metabolic / near-failure)
public enum VelocityLossSeverity: String, Equatable, Codable, Sendable {
    case low
    case moderate
    case high

    public static func classify(_ lossPercent: Double) -> VelocityLossSeverity {
        if lossPercent >= 25.0 { return .high }
        if lossPercent >= 15.0 { return .moderate }
        return .low
    }
}

/// Aggregated summary metrics derived strictly from measured `EncoderAnalysis` data.
public struct EncoderSetInsights: Equatable, Sendable {
    public let bestMcvMps: Double?
    public let bestRepOrdinal: Int?
    public let meanMcvMps: Double?
    public let bestMpvMps: Double?
    public let meanMpvMps: Double?
    public let firstValidMcvMps: Double?
    public let lastValidMcvMps: Double?
    public let bestPeakVelocityMps: Double?
    public let meanRomM: Double?
    public let meanConcentricTimeSec: Double?
    public let setVelocityLossPercent: Double?
    public let velocityLossSeverity: VelocityLossSeverity?
    public let rirEstimate: LiveVbtMetrics.RirEstimate?
    public let validCount: Int
    public let uncertainCount: Int
    public let invalidCount: Int

    public init(
        bestMcvMps: Double?, bestRepOrdinal: Int?, meanMcvMps: Double?,
        bestMpvMps: Double? = nil, meanMpvMps: Double? = nil,
        firstValidMcvMps: Double?, lastValidMcvMps: Double?,
        bestPeakVelocityMps: Double?, meanRomM: Double?,
        meanConcentricTimeSec: Double?, setVelocityLossPercent: Double?,
        velocityLossSeverity: VelocityLossSeverity?,
        rirEstimate: LiveVbtMetrics.RirEstimate?,
        validCount: Int, uncertainCount: Int, invalidCount: Int
    ) {
        self.bestMcvMps = bestMcvMps
        self.bestRepOrdinal = bestRepOrdinal
        self.meanMcvMps = meanMcvMps
        self.bestMpvMps = bestMpvMps
        self.meanMpvMps = meanMpvMps
        self.firstValidMcvMps = firstValidMcvMps
        self.lastValidMcvMps = lastValidMcvMps
        self.bestPeakVelocityMps = bestPeakVelocityMps
        self.meanRomM = meanRomM
        self.meanConcentricTimeSec = meanConcentricTimeSec
        self.setVelocityLossPercent = setVelocityLossPercent
        self.velocityLossSeverity = velocityLossSeverity
        self.rirEstimate = rirEstimate
        self.validCount = validCount
        self.uncertainCount = uncertainCount
        self.invalidCount = invalidCount
    }

    public var totalCount: Int { validCount + uncertainCount + invalidCount }
    public var hasValidRepetitions: Bool { validCount > 0 }
}

/// Proportional timing breakdown for one repetition's eccentric / pause / concentric phases.
public struct RepetitionTempoSnapshot: Equatable, Sendable {
    public let eccentricSec: Double?
    public let pauseSec: Double?
    public let concentricSec: Double?

    public init(eccentricSec: Double?, pauseSec: Double?, concentricSec: Double?) {
        self.eccentricSec = eccentricSec
        self.pauseSec = pauseSec
        self.concentricSec = concentricSec
    }

    private var safeEcc: Double {
        guard let eccentricSec, eccentricSec.isFinite, eccentricSec > 0 else { return 0 }
        return eccentricSec
    }
    private var safePause: Double {
        guard let pauseSec, pauseSec.isFinite, pauseSec > 0 else { return 0 }
        return pauseSec
    }
    private var safeConc: Double {
        guard let concentricSec, concentricSec.isFinite, concentricSec > 0 else { return 0 }
        return concentricSec
    }

    public var totalSec: Double { safeEcc + safePause + safeConc }
    public var hasAnyPhase: Bool { totalSec > 0 }
    public var eccentricFraction: Double { totalSec > 0 ? safeEcc / totalSec : 0 }
    public var pauseFraction: Double { totalSec > 0 ? safePause / totalSec : 0 }
    public var concentricFraction: Double { totalSec > 0 ? safeConc / totalSec : 0 }
}

public enum TrajectoryPhaseColor: String, Equatable, Codable, Sendable {
    case eccentric
    case concentric
    case other
}

public struct PhasedTrajectorySegment: Equatable, Sendable {
    public let phase: TrajectoryPhaseColor
    public let points: [MetricPoint]

    public init(phase: TrajectoryPhaseColor, points: [MetricPoint]) {
        self.phase = phase
        self.points = points
    }
}

public struct TrajectoryMetrics: Equatable, Sendable {
    public let segments: [PhasedTrajectorySegment]
    public let horizontalDriftM: Double
    public let verticalRangeM: Double
    public let referencePlumbX: Double
    public let startPoint: MetricPoint?
    public let endPoint: MetricPoint?

    public init(
        segments: [PhasedTrajectorySegment],
        horizontalDriftM: Double,
        verticalRangeM: Double,
        referencePlumbX: Double,
        startPoint: MetricPoint?,
        endPoint: MetricPoint?
    ) {
        self.segments = segments
        self.horizontalDriftM = horizontalDriftM
        self.verticalRangeM = verticalRangeM
        self.referencePlumbX = referencePlumbX
        self.startPoint = startPoint
        self.endPoint = endPoint
    }

    public var allPointsCount: Int { segments.reduce(0) { $0 + $1.points.count } }
}

public enum EncoderSummaryInsights {
    public static func isCanonicalBestMcv(repetition: EncoderRepetition, canonicalBest: Double?) -> Bool {
        guard let canonicalBest, canonicalBest.isFinite,
              repetition.quality == .valid,
              let metric = repetition.metric(.mcv),
              metric.validity != .invalid,
              let value = metric.value, value.isFinite else { return false }
        return abs(value - canonicalBest) <= 1e-9
    }

    public static func summarize(_ analysis: EncoderAnalysis) -> EncoderSetInsights {
        let reps = analysis.repetitions
        let validReps = reps.filter { $0.quality == .valid }
        let uncertainCount = reps.filter { $0.quality == .uncertain }.count
        let invalidCount = reps.filter { $0.quality == .invalid }.count

        let canonicalBest = analysis.bestMcv.flatMap { value in
            reps.contains(where: { isCanonicalBestMcv(repetition: $0, canonicalBest: value) }) ? value : nil
        }
        let bestRepOrdinal = canonicalBest.flatMap { best in
            reps.first(where: { isCanonicalBestMcv(repetition: $0, canonicalBest: best) })?.ordinal
        }

        func validPositiveValues(_ key: EncoderMetricKey) -> [Double] {
            validReps.compactMap { rep in
                guard let metric = rep.metric(key),
                      metric.validity != .invalid,
                      let value = metric.value, value.isFinite, value > 0 else { return nil }
                return value
            }
        }

        let validMcvs = validPositiveValues(.mcv)
        let meanMcv = validMcvs.isEmpty ? nil : validMcvs.reduce(0, +) / Double(validMcvs.count)
        let validMpvs = validPositiveValues(.mpv)
        let bestMpv = validMpvs.max()
        let meanMpv = validMpvs.isEmpty ? nil : validMpvs.reduce(0, +) / Double(validMpvs.count)
        let firstValidMcv = validMcvs.first
        let lastValidMcv = validMcvs.last

        let bestPeak = validPositiveValues(.peakVelocity).max()
        let validRoms = validPositiveValues(.rom)
        let meanRom = validRoms.isEmpty ? nil : validRoms.reduce(0, +) / Double(validRoms.count)
        let validConc = validPositiveValues(.concentricTime)
        let meanConc = validConc.isEmpty ? nil : validConc.reduce(0, +) / Double(validConc.count)

        let loss = analysis.setVelocityLoss.flatMap { $0.isFinite ? $0 : nil }
        let severity = loss.map { VelocityLossSeverity.classify($0) }
        let rir = LiveVbtMetrics.estimateRir(
            exercise: analysis.setup.exercise,
            lastRepMcvMps: lastValidMcv
        )

        return EncoderSetInsights(
            bestMcvMps: canonicalBest,
            bestRepOrdinal: bestRepOrdinal,
            meanMcvMps: meanMcv,
            bestMpvMps: bestMpv,
            meanMpvMps: meanMpv,
            firstValidMcvMps: firstValidMcv,
            lastValidMcvMps: lastValidMcv,
            bestPeakVelocityMps: bestPeak,
            meanRomM: meanRom,
            meanConcentricTimeSec: meanConc,
            setVelocityLossPercent: loss,
            velocityLossSeverity: severity,
            rirEstimate: rir,
            validCount: validReps.count,
            uncertainCount: uncertainCount,
            invalidCount: invalidCount
        )
    }

    public static func tempo(for repetition: EncoderRepetition) -> RepetitionTempoSnapshot {
        func positiveMetric(_ key: EncoderMetricKey) -> Double? {
            guard let metric = repetition.metric(key),
                  metric.validity != .invalid,
                  let value = metric.value, value.isFinite, value > 0 else { return nil }
            return value
        }
        return RepetitionTempoSnapshot(
            eccentricSec: positiveMetric(.eccentricTime),
            pauseSec: positiveMetric(.pauseTime),
            concentricSec: positiveMetric(.concentricTime)
        )
    }

    public static func trajectoryMetrics(
        analysis: EncoderAnalysis,
        repetition: EncoderRepetition?
    ) -> TrajectoryMetrics {
        let samples = analysis.samples
        guard !samples.isEmpty else {
            return TrajectoryMetrics(
                segments: [], horizontalDriftM: 0, verticalRangeM: 0,
                referencePlumbX: 0, startPoint: nil, endPoint: nil
            )
        }

        let range: ClosedRange<Int>
        if let repetition {
            let lo = min(max(repetition.startSample, 0), samples.count - 1)
            let hi = min(max(repetition.endSample, lo), samples.count - 1)
            range = lo...hi
        } else {
            range = 0...(samples.count - 1)
        }

        func phaseFor(ordinal: Int) -> TrajectoryPhaseColor {
            guard let repetition else { return .other }
            if ordinal >= repetition.concentricPhase.startSample && ordinal <= repetition.concentricPhase.endSample {
                return .concentric
            }
            if ordinal >= repetition.eccentricPhase.startSample && ordinal <= repetition.eccentricPhase.endSample {
                return .eccentric
            }
            return .other
        }

        var segments: [PhasedTrajectorySegment] = []
        var currentPhase: TrajectoryPhaseColor?
        var currentPoints: [MetricPoint] = []
        var allPoints: [MetricPoint] = []

        func flush() {
            guard let phase = currentPhase, !currentPoints.isEmpty else { return }
            segments.append(PhasedTrajectorySegment(phase: phase, points: currentPoints))
            currentPoints = []
            currentPhase = nil
        }

        for idx in range {
            let sample = samples[idx]
            guard sample.observationKind == .measured,
                  sample.trackingStatus != .lost,
                  let point = sample.smoothedMetricPoint ?? sample.rawMetricPoint else {
                flush()
                continue
            }
            let phase = phaseFor(ordinal: sample.ordinal)
            if let existing = currentPhase, existing != phase {
                // Bridge the boundary point so phase-colored strokes stay visually connected.
                let last = currentPoints.last
                flush()
                currentPhase = phase
                if let last { currentPoints.append(last) }
            } else if currentPhase == nil {
                currentPhase = phase
            }
            currentPoints.append(point)
            allPoints.append(point)
        }
        flush()

        guard let start = allPoints.first, let end = allPoints.last else {
            return TrajectoryMetrics(
                segments: [], horizontalDriftM: 0, verticalRangeM: 0,
                referencePlumbX: 0, startPoint: nil, endPoint: nil
            )
        }
        let plumbX = start.x
        let maxDrift = allPoints.reduce(0.0) { max($0, abs($1.x - plumbX)) }
        let minY = allPoints.map(\.y).min() ?? start.y
        let maxY = allPoints.map(\.y).max() ?? start.y
        return TrajectoryMetrics(
            segments: segments,
            horizontalDriftM: maxDrift,
            verticalRangeM: max(maxY - minY, 0),
            referencePlumbX: plumbX,
            startPoint: start,
            endPoint: end
        )
    }
}
