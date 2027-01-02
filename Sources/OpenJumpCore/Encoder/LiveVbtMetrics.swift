import Foundation

/// Live VBT power/RIR estimators (Slice 9B), ported from Kotlin
/// `LiveVbtMetrics`. Power uses canonical gravitational work rate
/// m·g·v; RIR is anchored to the literature MVTs of the LVP engine.
public enum LiveVbtMetrics {
    public static let gravityMps2 = 9.80665

    public struct PowerEstimate: Equatable, Sendable {
        public let meanPowerWatts: Double
        public let peakPowerWatts: Double?
        public init(meanPowerWatts: Double, peakPowerWatts: Double?) {
            self.meanPowerWatts = meanPowerWatts; self.peakPowerWatts = peakPowerWatts
        }
    }

    public struct RirEstimate: Equatable, Sendable {
        public let rirCount: Int
        public let cappedPlus: Bool
        public init(rirCount: Int, cappedPlus: Bool) {
            self.rirCount = rirCount; self.cappedPlus = cappedPlus
        }
    }

    public static func effectiveMassKg(exercise: EncoderExercise, loadKg: Double, bodyWeightKg: Double?) -> Double? {
        guard loadKg.isFinite, loadKg >= 0 else { return nil }
        let validBw = bodyWeightKg.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let mass: Double
        if exercise == .pullUp {
            guard let validBw else { return nil }
            mass = validBw + loadKg
        } else {
            mass = loadKg
        }
        return mass.isFinite && mass > 0 ? mass : nil
    }

    public static func estimatePower(
        exercise: EncoderExercise, loadKg: Double, bodyWeightKg: Double?,
        mcvMps: Double?, peakVelocityMps: Double?
    ) -> PowerEstimate? {
        guard let mcv = mcvMps, mcv.isFinite, mcv > 0,
              let mass = effectiveMassKg(exercise: exercise, loadKg: loadKg, bodyWeightKg: bodyWeightKg) else {
            return nil
        }
        let meanW = mass * gravityMps2 * mcv
        let peakW = peakVelocityMps.flatMap { $0.isFinite && $0 >= mcv ? mass * gravityMps2 * $0 : nil }
        return PowerEstimate(meanPowerWatts: meanW, peakPowerWatts: peakW)
    }

    public static func estimateSetBestPower(
        analysis: EncoderAnalysis?,
        fallbackMcvMps: Double?,
        fallbackPeakVelocityMps: Double?,
        exercise: EncoderExercise, loadKg: Double, bodyWeightKg: Double?
    ) -> PowerEstimate? {
        let bestMcv = analysis?.bestMcv ?? fallbackMcvMps
        let bestPeak = analysis?.validRepetitions
            .compactMap { $0.metric(.peakVelocity)?.value }
            .max() ?? fallbackPeakVelocityMps
        return estimatePower(
            exercise: exercise, loadKg: loadKg, bodyWeightKg: bodyWeightKg,
            mcvMps: bestMcv, peakVelocityMps: bestPeak
        )
    }

    public static func velocityStepPerRep(exercise: EncoderExercise) -> Double {
        switch exercise {
        case .benchPress: return 0.060
        case .squat: return 0.070
        case .deadlift: return 0.055
        case .pullUp: return 0.065
        case .clean: return 0.080
        case .snatch: return 0.085
        }
    }

    public static func estimateRir(
        exercise: EncoderExercise, lastRepMcvMps: Double?, customMvtMps: Double? = nil
    ) -> RirEstimate? {
        if exercise.movementPattern == .olympicPull { return nil }
        guard let mcv = lastRepMcvMps, mcv.isFinite, mcv > 0 else { return nil }
        let mvt = customMvtMps.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? exercise.defaultMvtMps
        let dv = velocityStepPerRep(exercise: exercise)
        let raw = max((mcv - mvt) / dv, 0.0)
        if raw < 0.45 { return RirEstimate(rirCount: 0, cappedPlus: false) }
        if raw >= 5.0 { return RirEstimate(rirCount: 5, cappedPlus: true) }
        return RirEstimate(rirCount: min(max(Int(raw.rounded()), 1), 4), cappedPlus: false)
    }
}
