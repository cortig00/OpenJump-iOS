import Foundation

public enum Guided1RmStage: Equatable, Sendable {
    case needFirstLoad
    case needMoreLoads
    case readyProfile
}

public struct LiveGuided1RmStatus: Equatable, Sendable {
    public let stage: Guided1RmStage
    public let points: [LvpLoadPoint]
    public let profile: LvpComputationResult.Valid?
    public let velocitySpreadMps: Double
    public let suggestedNextLoadKg: Double?
    public let recommendedRepsText: String
    public let meetsQualityCriteria: Bool

    public init(
        stage: Guided1RmStage,
        points: [LvpLoadPoint],
        profile: LvpComputationResult.Valid?,
        velocitySpreadMps: Double,
        suggestedNextLoadKg: Double?,
        recommendedRepsText: String,
        meetsQualityCriteria: Bool
    ) {
        self.stage = stage
        self.points = points
        self.profile = profile
        self.velocitySpreadMps = velocitySpreadMps
        self.suggestedNextLoadKg = suggestedNextLoadKg
        self.recommendedRepsText = recommendedRepsText
        self.meetsQualityCriteria = meetsQualityCriteria
    }
}

/// Pure guided progressive Load–Velocity 1RM ramp (Android 1.6
/// `LiveGuided1RmEngine` parity). No persistence or UI dependencies, so the
/// quality gates and load suggestions run under `swift test` on Linux.
public enum LiveGuided1RmEngine {
    public static let minQualityLoads = 3
    public static let minQualitySpreadMps = 0.20
    public static let minQualityR2 = 0.90
    private static let kilogramsPerPound = 0.45359237

    public static func evaluate(
        exercise: EncoderExercise,
        savedRecords: [EncoderComparisonRecord],
        currentLoadKg: Double,
        bodyWeightKg: Double? = nil,
        massUnit: MassUnit = .kilograms,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> LiveGuided1RmStatus {
        let records = savedRecords.map {
            LvpRecord(
                sessionID: $0.sessionID, exercise: $0.exercise,
                loadKg: $0.loadKg, bestMcvMps: $0.bestMcvMps, date: $0.date
            )
        }
        let todayPoints = LoadVelocityProfileEngine.aggregateByLoad(
            records: LoadVelocityProfileEngine.filterByWindow(
                records: records, exercise: exercise, window: .today,
                now: now, calendar: calendar
            ),
            exercise: exercise,
            athleteBodyWeightKg: bodyWeightKg
        ).sorted { $0.externalLoadKg < $1.externalLoadKg }

        let spread: Double
        if todayPoints.count >= 2 {
            let maxV = todayPoints.map(\.bestMcvMps).max() ?? 0
            let minV = todayPoints.map(\.bestMcvMps).min() ?? 0
            spread = max(maxV - minV, 0.0)
        } else {
            spread = 0.0
        }

        var todayProfile: LvpComputationResult.Valid?
        if todayPoints.count >= 2 {
            if case .valid(let valid) = LoadVelocityProfileEngine.compute(
                exercise: exercise,
                points: todayPoints,
                athleteBodyWeightKg: bodyWeightKg
            ) {
                todayProfile = valid
            }
        }

        let meetsQuality = todayProfile != nil
            && todayPoints.count >= minQualityLoads
            && spread >= minQualitySpreadMps
            && (todayProfile?.rSquared == nil || (todayProfile?.rSquared ?? 0) >= minQualityR2)

        if todayPoints.isEmpty {
            let historical = findHistoricalBaseline(
                exercise: exercise, records: records,
                bodyWeightKg: bodyWeightKg, now: now, calendar: calendar
            )
            let suggested: Double
            if let historical, historical.estimatedExternal1RmKg > 0 {
                suggested = roundToPracticalLoad(
                    historical.estimatedExternal1RmKg * 0.45,
                    massUnit: massUnit, exercise: exercise
                )
            } else {
                let safeLoad = currentLoadKg.isFinite ? currentLoadKg : 0.0
                let base = exercise == .pullUp
                    ? max(safeLoad, 0.0)
                    : max(safeLoad, 20.0)
                suggested = roundToPracticalLoad(base, massUnit: massUnit, exercise: exercise)
            }
            return LiveGuided1RmStatus(
                stage: .needFirstLoad,
                points: [],
                profile: nil,
                velocitySpreadMps: 0,
                suggestedNextLoadKg: suggested,
                recommendedRepsText: "2–3",
                meetsQualityCriteria: false
            )
        }

        if meetsQuality, let todayProfile {
            return LiveGuided1RmStatus(
                stage: .readyProfile,
                points: todayPoints,
                profile: todayProfile,
                velocitySpreadMps: spread,
                suggestedNextLoadKg: nil,
                recommendedRepsText: "",
                meetsQualityCriteria: true
            )
        }

        let nextLoad = suggestNextRampLoad(
            exercise: exercise,
            points: todayPoints,
            profile: todayProfile,
            bodyWeightKg: bodyWeightKg,
            massUnit: massUnit
        )
        let repsText = todayPoints.count == 1 ? "2" : "1–2"
        return LiveGuided1RmStatus(
            stage: .needMoreLoads,
            points: todayPoints,
            profile: todayProfile,
            velocitySpreadMps: spread,
            suggestedNextLoadKg: nextLoad,
            recommendedRepsText: repsText,
            meetsQualityCriteria: false
        )
    }

    private static func suggestNextRampLoad(
        exercise: EncoderExercise,
        points: [LvpLoadPoint],
        profile: LvpComputationResult.Valid?,
        bodyWeightKg: Double?,
        massUnit: MassUnit
    ) -> Double {
        let minStepKg = massUnit == .kilograms ? 2.5 : 5.0 * kilogramsPerPound
        if points.count == 1, let first = points.first {
            let floor = exercise == .pullUp ? 5.0 : 10.0
            let rawNext: Double
            if first.bestMcvMps >= 0.85 {
                let delta = max(first.externalLoadKg * 0.25, floor)
                rawNext = first.externalLoadKg + delta
            } else if first.bestMcvMps >= 0.58 {
                let delta = max(first.externalLoadKg * 0.16, exercise == .pullUp ? 5.0 : 7.5)
                rawNext = first.externalLoadKg + delta
            } else {
                rawNext = max(
                    first.externalLoadKg * 0.75,
                    exercise == .pullUp ? 0.0 : 20.0
                )
            }
            let rounded = roundToPracticalLoad(rawNext, massUnit: massUnit, exercise: exercise)
            if sameEncoderLoad(rounded, first.externalLoadKg) {
                return roundToPracticalLoad(
                    first.externalLoadKg + minStepKg * 2.0,
                    massUnit: massUnit, exercise: exercise
                )
            }
            return rounded
        }

        if let profile, profile.estimatedTotal1RmKg > 0 {
            let estimatedTotal = profile.estimatedTotal1RmKg
            let bodyWeightOffset: Double
            if exercise == .pullUp, let bodyWeightKg, bodyWeightKg > 0 {
                bodyWeightOffset = bodyWeightKg
            } else {
                bodyWeightOffset = 0.0
            }
            // Safe submaximal target ladder: 55%, 70%, 80%, 85% 1RM —
            // pick the first untested bracket.
            for percentage in [0.80, 0.70, 0.55, 0.85] {
                let targetExternal = max(
                    estimatedTotal * percentage - bodyWeightOffset,
                    exercise == .pullUp ? 0.0 : 20.0
                )
                let rounded = roundToPracticalLoad(
                    targetExternal, massUnit: massUnit, exercise: exercise
                )
                let distinctEnough = points.allSatisfy {
                    abs($0.externalLoadKg - rounded) >= minStepKg * 1.5
                }
                if distinctEnough { return rounded }
            }
        }

        let maxLoad = points.map(\.externalLoadKg).max() ?? 0
        let step = max(maxLoad * 0.12, exercise == .pullUp ? 5.0 : 7.5)
        return roundToPracticalLoad(maxLoad + step, massUnit: massUnit, exercise: exercise)
    }

    private static func findHistoricalBaseline(
        exercise: EncoderExercise,
        records: [LvpRecord],
        bodyWeightKg: Double?,
        now: Date,
        calendar: Calendar
    ) -> LvpComputationResult.Valid? {
        for window in [LvpTimeWindow.days30, LvpTimeWindow.all] {
            let points = LoadVelocityProfileEngine.aggregateByLoad(
                records: LoadVelocityProfileEngine.filterByWindow(
                    records: records, exercise: exercise, window: window,
                    now: now, calendar: calendar
                ),
                exercise: exercise,
                athleteBodyWeightKg: bodyWeightKg
            )
            if points.count < 2 { continue }
            if case .valid(let valid) = LoadVelocityProfileEngine.compute(
                exercise: exercise, points: points, athleteBodyWeightKg: bodyWeightKg
            ) {
                return valid
            }
        }
        return nil
    }

    public static func roundToPracticalLoad(
        _ loadKg: Double,
        massUnit: MassUnit,
        exercise: EncoderExercise
    ) -> Double {
        let minLoad = exercise == .pullUp ? 0.0 : 20.0
        guard loadKg.isFinite else { return minLoad }
        let clamped = max(loadKg, minLoad)
        switch massUnit {
        case .kilograms:
            return max((clamped / 2.5).rounded() * 2.5, minLoad)
        case .pounds:
            let pounds = clamped / kilogramsPerPound
            let roundedPounds = (pounds / 5.0).rounded() * 5.0
            return max(roundedPounds * kilogramsPerPound, minLoad)
        }
    }

    private static func sameEncoderLoad(_ left: Double, _ right: Double) -> Bool {
        abs(left - right) < LvpDomain.loadToleranceKg
    }
}
