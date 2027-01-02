import Foundation

public enum LiveReadinessStatus: Equatable, Sendable {
    case fast
    case normal
    case fatigued
}

public struct LiveReadinessEstimate: Equatable, Sendable {
    public let expectedVelocityMps: Double
    public let estimatedPercent1Rm: Int
    public let baseline1RmKg: Double
    public let deltaMps: Double?
    public let status: LiveReadinessStatus?
}

public struct LiveTodayProfileEstimate: Equatable, Sendable {
    public let estimated1RmKg: Double
    public let rSquared: Double?
    public let loadCount: Int
}

public enum LiveZoneCueKind: Equatable, Sendable {
    case none
    case inZone
    case tooFastAddLoad
    case tooSlowReduceLoad
}

public struct LiveTodaySetEntry: Equatable, Sendable {
    public let setNumber: Int
    public let loadKg: Double
    public let bestMcvMps: Double
    public let deltaVsFirstSameLoadPercent: Double?
}

public struct LiveTodaySessionSummary: Equatable, Sendable {
    public let sets: [LiveTodaySetEntry]
    public let interSetDeltaPercentAtCurrentLoad: Double?
}

/// Pure bridge between live VBT sets and the athlete's Load–Velocity Profile
/// (Android `LiveLvpContext` parity): readiness, today's immediate 1RM,
/// target-zone cue and today's set summary.
public enum LiveLvpContext {
    private static let readinessThresholdMps = 0.04
    private static let zoneOverMarginMps = 0.05
    private static let zoneUnderMarginMps = 0.04

    public static func evaluateReadiness(
        exercise: EncoderExercise,
        currentLoadKg: Double,
        firstRepMcvMps: Double?,
        savedRecords: [EncoderComparisonRecord],
        bodyWeightKg: Double? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> LiveReadinessEstimate? {
        guard currentLoadKg.isFinite, currentLoadKg >= 0 else { return nil }
        let records = lvpRecords(savedRecords)
        guard let baseline = bestBaselineProfile(
            exercise: exercise, records: records,
            bodyWeightKg: bodyWeightKg, now: now, calendar: calendar
        ) else { return nil }
        let expectedVelocity = baseline.predictedVelocityAtExternalLoad(currentLoadKg)
        guard expectedVelocity.isFinite, expectedVelocity > 0.05 else { return nil }
        let effectiveLoad: Double
        if exercise == .pullUp, let bodyWeightKg, bodyWeightKg.isFinite, bodyWeightKg > 0 {
            effectiveLoad = bodyWeightKg + currentLoadKg
        } else {
            effectiveLoad = currentLoadKg
        }
        guard baseline.estimatedTotal1RmKg > 0 else { return nil }
        let rawPercent = (effectiveLoad / baseline.estimatedTotal1RmKg) * 100.0
        guard rawPercent.isFinite else { return nil }
        let clampedPercent = Int(min(max(rawPercent.rounded(), 20.0), 120.0))
        let delta = firstRepMcvMps.flatMap { $0.isFinite && $0 > 0 ? $0 - expectedVelocity : nil }
        let status: LiveReadinessStatus? = delta.map { value in
            if value >= readinessThresholdMps { return .fast }
            if value <= -readinessThresholdMps { return .fatigued }
            return .normal
        }
        return LiveReadinessEstimate(
            expectedVelocityMps: expectedVelocity,
            estimatedPercent1Rm: clampedPercent,
            baseline1RmKg: baseline.estimatedExternal1RmKg,
            deltaMps: delta,
            status: status
        )
    }

    /// Today's live 1RM estimate combining saved sets with an optional
    /// unsaved in-progress load/MCV so the summary updates before Save.
    public static func evaluateTodayLive1Rm(
        exercise: EncoderExercise,
        savedRecords: [EncoderComparisonRecord],
        pendingLoadKg: Double?,
        pendingBestMcvMps: Double?,
        bodyWeightKg: Double? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> LiveTodayProfileEstimate? {
        var records = lvpRecords(savedRecords)
        if let pendingLoadKg, let pendingBestMcvMps,
           pendingLoadKg.isFinite, pendingBestMcvMps.isFinite, pendingBestMcvMps > 0 {
            records.append(
                LvpRecord(
                    sessionID: UUID(), exercise: exercise, loadKg: pendingLoadKg,
                    bestMcvMps: pendingBestMcvMps, date: now
                )
            )
        }
        let points = selectPoints(
            records: records, exercise: exercise, window: .today,
            bodyWeightKg: bodyWeightKg, now: now, calendar: calendar
        )
        guard points.count >= 2 else { return nil }
        guard case .valid(let valid) = LoadVelocityProfileEngine.compute(
            exercise: exercise, points: points, athleteBodyWeightKg: bodyWeightKg
        ) else { return nil }
        return LiveTodayProfileEstimate(
            estimated1RmKg: valid.estimatedExternal1RmKg,
            rSquared: valid.rSquared,
            loadCount: valid.points.count
        )
    }

    /// Classifies the set's best MCV against the configured target zone.
    public static func evaluateZoneCue(
        bestMcvMps: Double?,
        minVelocityMps: Double?,
        maxVelocityMps: Double?
    ) -> LiveZoneCueKind {
        guard let bestMcvMps, let minVelocityMps, let maxVelocityMps,
              maxVelocityMps > minVelocityMps else { return .none }
        if bestMcvMps > maxVelocityMps + zoneOverMarginMps { return .tooFastAddLoad }
        if bestMcvMps < minVelocityMps - zoneUnderMarginMps { return .tooSlowReduceLoad }
        return .inZone
    }

    public static func hasDistinctLoadToday(
        exercise: EncoderExercise,
        currentLoadKg: Double,
        savedRecords: [EncoderComparisonRecord],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        let points = selectPoints(
            records: lvpRecords(savedRecords), exercise: exercise, window: .today,
            bodyWeightKg: nil, now: now, calendar: calendar
        )
        return points.contains {
            !sameEncoderLoad($0.externalLoadKg, currentLoadKg)
        }
    }

    /// Chronological strip of sets saved today plus signed inter-set velocity
    /// fatigue whenever the same load is repeated.
    public static func summarizeTodaySets(
        exercise: EncoderExercise,
        savedRecords: [EncoderComparisonRecord],
        currentLoadKg: Double,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> LiveTodaySessionSummary {
        let todayRecords = LoadVelocityProfileEngine.filterByWindow(
            records: lvpRecords(savedRecords), exercise: exercise,
            window: .today, now: now, calendar: calendar
        ).sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            return $0.sessionID.uuidString < $1.sessionID.uuidString
        }
        if todayRecords.isEmpty {
            return LiveTodaySessionSummary(sets: [], interSetDeltaPercentAtCurrentLoad: nil)
        }
        var firstMcvPerLoad: [(load: Double, mcv: Double)] = []
        let entries = todayRecords.enumerated().map { index, record -> LiveTodaySetEntry in
            let baseline = firstMcvPerLoad.first {
                sameEncoderLoad($0.load, record.loadKg)
            }?.mcv
            let delta: Double?
            if let baseline, baseline > 1e-6 {
                delta = ((record.bestMcvMps - baseline) / baseline) * 100.0
            } else {
                firstMcvPerLoad.append((record.loadKg, record.bestMcvMps))
                delta = nil
            }
            return LiveTodaySetEntry(
                setNumber: index + 1,
                loadKg: record.loadKg,
                bestMcvMps: record.bestMcvMps,
                deltaVsFirstSameLoadPercent: delta
            )
        }
        let sameAsCurrent = todayRecords.filter {
            sameEncoderLoad($0.loadKg, currentLoadKg)
        }
        let interSetDelta: Double?
        if sameAsCurrent.count >= 2, let first = sameAsCurrent.first, first.bestMcvMps > 1e-6,
           let last = sameAsCurrent.last {
            interSetDelta = ((last.bestMcvMps - first.bestMcvMps) / first.bestMcvMps) * 100.0
        } else {
            interSetDelta = nil
        }
        return LiveTodaySessionSummary(
            sets: entries,
            interSetDeltaPercentAtCurrentLoad: interSetDelta
        )
    }

    // MARK: - Helpers

    private static func lvpRecords(_ records: [EncoderComparisonRecord]) -> [LvpRecord] {
        records.map {
            LvpRecord(
                sessionID: $0.sessionID, exercise: $0.exercise,
                loadKg: $0.loadKg, bestMcvMps: $0.bestMcvMps, date: $0.date
            )
        }
    }

    private static func selectPoints(
        records: [LvpRecord],
        exercise: EncoderExercise,
        window: LvpTimeWindow,
        bodyWeightKg: Double?,
        now: Date,
        calendar: Calendar
    ) -> [LvpLoadPoint] {
        LoadVelocityProfileEngine.aggregateByLoad(
            records: LoadVelocityProfileEngine.filterByWindow(
                records: records, exercise: exercise, window: window,
                now: now, calendar: calendar
            ),
            exercise: exercise,
            athleteBodyWeightKg: bodyWeightKg
        )
    }

    private static func bestBaselineProfile(
        exercise: EncoderExercise,
        records: [LvpRecord],
        bodyWeightKg: Double?,
        now: Date,
        calendar: Calendar
    ) -> LvpComputationResult.Valid? {
        for window in [LvpTimeWindow.days30, LvpTimeWindow.all] {
            let points = selectPoints(
                records: records, exercise: exercise, window: window,
                bodyWeightKg: bodyWeightKg, now: now, calendar: calendar
            )
            if points.count < 2 { continue }
            if case .valid(let computed) = LoadVelocityProfileEngine.compute(
                exercise: exercise, points: points,
                athleteBodyWeightKg: bodyWeightKg
            ), abs(computed.slopeMpsPerKg) > 1e-4,
               computed.estimatedTotal1RmKg > 0,
               exercise == .pullUp || computed.estimatedExternal1RmKg > 0 {
                return computed
            }
        }
        return nil
    }

    private static func sameEncoderLoad(_ left: Double, _ right: Double) -> Bool {
        abs(left - right) < LvpDomain.loadToleranceKg
    }
}
