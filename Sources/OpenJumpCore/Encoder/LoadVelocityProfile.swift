import Foundation

/// Load–Velocity Profile & 1RM estimation (Slice 9B), ported from Kotlin
/// `LoadVelocityProfileEngine`: OLS velocity-vs-load regression, MVT-based
/// 1RM, training zones and honest quality warnings. Records are the
/// persisted-session projection (`LvpRecord`); load clustering uses the
/// canonical 1e-6 kg tolerance.
public enum LvpDomain {
    public static let minCustomMvtMps = 0.08
    public static let maxCustomMvtMps = 1.50
    static let minSlopeMagnitude = 1e-4
    static let minReliableRSquared = 0.85
    static let minRecommendedVelocitySpreadMps = 0.15
    static let maxReasonableExtrapolationRatio = 2.2
    static let hardMax1RmKg = 600.0
    static let zonePercentages = [100, 95, 90, 85, 80, 75, 70, 60, 50]
    public static let loadToleranceKg = 0.000001
}

public enum LvpTimeWindow: CaseIterable, Sendable {
    case today, days7, days30, all
}

public enum LvpWarning: String, CaseIterable, Codable, Sendable {
    case twoPointsOnly = "TWO_POINTS_ONLY"
    case lowRSquared = "LOW_R_SQUARED"
    case narrowVelocityRange = "NARROW_VELOCITY_RANGE"
    case wideExtrapolation = "WIDE_EXTRAPOLATION"
    case pullUpMissingBodyWeight = "PULL_UP_MISSING_BODY_WEIGHT"
}

public enum LvpFailureReason: String, CaseIterable, Codable, Sendable {
    case insufficientLoads = "INSUFFICIENT_LOADS"
    case nonNegativeSlope = "NON_NEGATIVE_SLOPE"
    case unrealisticEstimate = "UNREALISTIC_ESTIMATE"
}

/// Projection of a saved encoder session for LVP aggregation.
public struct LvpRecord: Equatable, Sendable {
    public let sessionID: UUID
    public let exercise: EncoderExercise
    public let loadKg: Double
    public let bestMcvMps: Double
    public let date: Date

    public init(sessionID: UUID, exercise: EncoderExercise, loadKg: Double, bestMcvMps: Double, date: Date) {
        self.sessionID = sessionID; self.exercise = exercise
        self.loadKg = loadKg; self.bestMcvMps = bestMcvMps; self.date = date
    }
}

public struct LvpLoadPoint: Equatable, Sendable {
    public let sessionID: UUID
    public let externalLoadKg: Double
    public let effectiveLoadKg: Double
    public let bestMcvMps: Double
    public let date: Date
    public let sessionCountAtLoad: Int
}

public struct LvpZoneRow: Equatable, Sendable {
    public let percent1Rm: Int
    public let externalLoadKg: Double?
    public let effectiveLoadKg: Double
    public let targetVelocityMps: Double
}

public enum LvpComputationResult: Equatable, Sendable {
    case valid(Valid)
    case unavailable(exercise: EncoderExercise, points: [LvpLoadPoint], reason: LvpFailureReason)

    public struct Valid: Equatable, Sendable {
        public let exercise: EncoderExercise
        public let points: [LvpLoadPoint]
        public let slopeMpsPerKg: Double
        public let interceptV0Mps: Double
        public let externalInterceptV0Mps: Double
        public let rSquared: Double?
        public let standardErrorMps: Double?
        public let mvtMps: Double
        public let estimatedExternal1RmKg: Double
        public let estimatedTotal1RmKg: Double
        public let bodyWeightUsedKg: Double?
        public let zones: [LvpZoneRow]
        public let warnings: Set<LvpWarning>

        public func predictedVelocityAtExternalLoad(_ externalLoadKg: Double) -> Double {
            externalInterceptV0Mps + slopeMpsPerKg * externalLoadKg
        }
    }
}

public enum LoadVelocityProfileEngine {
    public static func clampMvtMps(_ value: Double) -> Double {
        if !value.isFinite { return 0.20 }
        let clamped = min(max(value, LvpDomain.minCustomMvtMps), LvpDomain.maxCustomMvtMps)
        return (clamped * 100.0).rounded() / 100.0
    }

    public static func filterByWindow(
        records: [LvpRecord], exercise: EncoderExercise, window: LvpTimeWindow,
        now: Date, calendar: Calendar = .current
    ) -> [LvpRecord] {
        let eligible = records.filter {
            $0.exercise == exercise && $0.loadKg.isFinite && $0.loadKg >= 0
                && $0.bestMcvMps.isFinite && $0.bestMcvMps > 0
        }
        let cutoff: Date
        switch window {
        case .today:
            cutoff = calendar.startOfDay(for: now)
        case .days7:
            cutoff = now.addingTimeInterval(-7 * 24 * 60 * 60)
        case .days30:
            cutoff = now.addingTimeInterval(-30 * 24 * 60 * 60)
        case .all:
            return eligible
        }
        return eligible.filter { $0.date >= cutoff }
    }

    public static func bestDefaultWindow(
        records: [LvpRecord], exercise: EncoderExercise, now: Date, calendar: Calendar = .current
    ) -> LvpTimeWindow {
        for window in LvpTimeWindow.allCases {
            let points = aggregateByLoad(
                records: filterByWindow(records: records, exercise: exercise, window: window, now: now, calendar: calendar),
                exercise: exercise, athleteBodyWeightKg: nil
            )
            if points.count >= 2 { return window }
        }
        return .all
    }

    public static func aggregateByLoad(
        records: [LvpRecord], exercise: EncoderExercise, athleteBodyWeightKg: Double?
    ) -> [LvpLoadPoint] {
        let validBodyWeight = athleteBodyWeightKg.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let sorted = records
            .filter { $0.loadKg.isFinite && $0.loadKg >= 0 && $0.bestMcvMps.isFinite && $0.bestMcvMps > 0 }
            .sorted {
                if $0.loadKg != $1.loadKg { return $0.loadKg < $1.loadKg }
                if $0.date != $1.date { return $0.date < $1.date }
                return $0.sessionID.uuidString < $1.sessionID.uuidString
            }
        var clusters: [[LvpRecord]] = []
        for record in sorted {
            if var last = clusters.last, let anchor = last.first,
               abs(anchor.loadKg - record.loadKg) < LvpDomain.loadToleranceKg {
                last.append(record)
                clusters[clusters.count - 1] = last
            } else {
                clusters.append([record])
            }
        }
        return clusters.map { cluster in
            var best = cluster[0]
            for candidate in cluster.dropFirst() {
                let better: Bool
                if candidate.bestMcvMps != best.bestMcvMps {
                    better = candidate.bestMcvMps > best.bestMcvMps
                } else if candidate.date != best.date {
                    better = candidate.date < best.date
                } else {
                    better = candidate.sessionID.uuidString < best.sessionID.uuidString
                }
                if better { best = candidate }
            }
            let externalLoad = cluster[0].loadKg
            let effectiveLoad = (exercise == .pullUp && validBodyWeight != nil)
                ? validBodyWeight! + externalLoad : externalLoad
            return LvpLoadPoint(
                sessionID: best.sessionID, externalLoadKg: externalLoad,
                effectiveLoadKg: effectiveLoad, bestMcvMps: best.bestMcvMps,
                date: best.date, sessionCountAtLoad: cluster.count
            )
        }
    }

    public static func compute(
        exercise: EncoderExercise,
        points: [LvpLoadPoint],
        mvtMps: Double? = nil,
        athleteBodyWeightKg: Double? = nil
    ) -> LvpComputationResult {
        let ordered = points.sorted { $0.externalLoadKg < $1.externalLoadKg }
        guard ordered.count >= 2 else {
            return .unavailable(exercise: exercise, points: ordered, reason: .insufficientLoads)
        }
        let validBodyWeight: Double? = exercise == .pullUp
            ? athleteBodyWeightKg.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            : nil
        let effectiveMvt = clampMvtMps(mvtMps ?? exercise.defaultMvtMps)

        let n = ordered.count
        let xs = ordered.map(\.effectiveLoadKg)
        let vs = ordered.map(\.bestMcvMps)
        let meanX = xs.reduce(0, +) / Double(n)
        let meanV = vs.reduce(0, +) / Double(n)
        var sxx = 0.0, svv = 0.0, sxv = 0.0
        for i in 0..<n {
            let dx = xs[i] - meanX
            let dv = vs[i] - meanV
            sxx += dx * dx; svv += dv * dv; sxv += dx * dv
        }
        guard sxx > 1e-9 else {
            return .unavailable(exercise: exercise, points: ordered, reason: .insufficientLoads)
        }
        let slope = sxv / sxx
        guard slope.isFinite, slope < -LvpDomain.minSlopeMagnitude else {
            return .unavailable(exercise: exercise, points: ordered, reason: .nonNegativeSlope)
        }
        let interceptEffective = meanV - slope * meanX
        let externalMeanX = ordered.map(\.externalLoadKg).reduce(0, +) / Double(n)
        let interceptExternal = meanV - slope * externalMeanX
        let estimatedTotal1Rm = (effectiveMvt - interceptEffective) / slope
        let estimatedExternal1Rm = (effectiveMvt - interceptExternal) / slope
        let maxTestedEffective = xs.max() ?? 0

        guard estimatedTotal1Rm.isFinite, estimatedExternal1Rm.isFinite,
              estimatedTotal1Rm > 0, estimatedTotal1Rm <= LvpDomain.hardMax1RmKg,
              estimatedTotal1Rm >= maxTestedEffective - 1e-6,
              estimatedExternal1Rm >= 0,
              exercise == .pullUp || estimatedExternal1Rm > 0 else {
            return .unavailable(exercise: exercise, points: ordered, reason: .unrealisticEstimate)
        }

        let rSquared: Double?
        let standardError: Double?
        if n >= 3 {
            var ssRes = 0.0
            for i in 0..<n {
                let residual = vs[i] - (interceptEffective + slope * xs[i])
                ssRes += residual * residual
            }
            rSquared = svv > 1e-12 ? min(max(1.0 - ssRes / svv, 0.0), 1.0) : 0.0
            standardError = (ssRes / Double(n - 2)).squareRoot()
        } else {
            rSquared = nil
            standardError = nil
        }

        var warnings = Set<LvpWarning>()
        if n == 2 { warnings.insert(.twoPointsOnly) }
        if let rSquared, rSquared < LvpDomain.minReliableRSquared { warnings.insert(.lowRSquared) }
        let velocitySpread = (vs.max() ?? 0) - (vs.min() ?? 0)
        if velocitySpread < LvpDomain.minRecommendedVelocitySpreadMps {
            warnings.insert(.narrowVelocityRange)
        }
        if maxTestedEffective > 0 && estimatedTotal1Rm > maxTestedEffective * LvpDomain.maxReasonableExtrapolationRatio {
            warnings.insert(.wideExtrapolation)
        }
        if exercise == .pullUp && validBodyWeight == nil {
            warnings.insert(.pullUpMissingBodyWeight)
        }

        let zones = LvpDomain.zonePercentages.map { pct -> LvpZoneRow in
            let targetEffective = estimatedTotal1Rm * (Double(pct) / 100.0)
            let targetExternal: Double?
            if exercise == .pullUp, let validBodyWeight {
                let added = targetEffective - validBodyWeight
                targetExternal = added >= -0.05 ? max(added, 0.0) : nil
            } else {
                targetExternal = max(targetEffective, 0.0)
            }
            let targetVel = max(interceptEffective + slope * targetEffective, effectiveMvt)
            return LvpZoneRow(
                percent1Rm: pct, externalLoadKg: targetExternal,
                effectiveLoadKg: targetEffective, targetVelocityMps: targetVel
            )
        }

        return .valid(LvpComputationResult.Valid(
            exercise: exercise, points: ordered, slopeMpsPerKg: slope,
            interceptV0Mps: interceptEffective, externalInterceptV0Mps: interceptExternal,
            rSquared: rSquared, standardErrorMps: standardError, mvtMps: effectiveMvt,
            estimatedExternal1RmKg: estimatedExternal1Rm, estimatedTotal1RmKg: estimatedTotal1Rm,
            bodyWeightUsedKg: validBodyWeight, zones: zones, warnings: warnings
        ))
    }

    public static func hasMeaningfulVelocitySpread(points: [LvpLoadPoint]) -> Bool {
        guard points.count >= 2 else { return false }
        return abs((points.map(\.bestMcvMps).max() ?? 0) - (points.map(\.bestMcvMps).min() ?? 0))
            >= LvpDomain.minRecommendedVelocitySpreadMps
    }
}
