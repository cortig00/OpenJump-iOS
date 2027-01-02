import Foundation

/// FVP series eligibility layer (Slice 8A), ported from Kotlin
/// `FvpEligibility.kt` + `FvpQualityPolicy.kt` + the reuse rules for
/// `SavedMeasurement`. No formulas here: validation, canonical valid-best
/// attempt selection, and quality synthesis only. Pure and deterministic;
/// domain problems are data, never exceptions.

public enum FvpTimingQuality: String, CaseIterable, Sendable {
    case allow = "ALLOW"
    case conditional = "CONDITIONAL"
    case blocked = "BLOCKED"
    case unknown = "UNKNOWN"

    /// Severity: unknown is WORSE than blocked (gate B6).
    var severity: Int {
        switch self {
        case .allow: return 0
        case .conditional: return 1
        case .blocked: return 2
        case .unknown: return 3
        }
    }
}

/// Per-attempt temporal quality from effective source fps.
public func fvpTimingQuality(sourceFps: Double?) -> FvpTimingQuality {
    guard let sourceFps else { return .unknown }
    if !sourceFps.isFinite { return .blocked }
    if sourceFps >= 120.0 { return .allow }
    if sourceFps >= 60.0 { return .conditional }
    return .blocked
}

/// Blocking domain problems, in declaration order (output ordering).
public enum FvpEligibilityProblem: String, CaseIterable, Sendable {
    case invalidBodyMass = "INVALID_BODY_MASS"
    case tooFewConditions = "TOO_FEW_CONDITIONS"
    case invalidConditionKey = "INVALID_CONDITION_KEY"
    case duplicateConditionKey = "DUPLICATE_CONDITION_KEY"
    case duplicateLoad = "DUPLICATE_LOAD"
    case invalidAddedLoad = "INVALID_ADDED_LOAD"
    case missingPushOff = "MISSING_PUSH_OFF"
    case invalidPushOff = "INVALID_PUSH_OFF"
    case conditionWithoutValidAttempt = "CONDITION_WITHOUT_VALID_ATTEMPT"
    case invalidHeight = "INVALID_HEIGHT"
    case identicalSelectedHeights = "IDENTICAL_SELECTED_HEIGHTS"
    case exclusionReasonMissing = "EXCLUSION_REASON_MISSING"

    var order: Int { FvpEligibilityProblem.allCases.firstIndex(of: self) ?? 0 }
}

/// Non-blocking advisories, in declaration order.
public enum FvpEligibilityFlag: String, CaseIterable, Sendable {
    case diagnosticOnlyTwoConditions = "DIAGNOSTIC_ONLY_TWO_CONDITIONS"
    case fewConditions = "FEW_CONDITIONS"
    case pushOffOutsideRecommendedRange = "PUSH_OFF_OUTSIDE_RECOMMENDED_RANGE"
    case timingConditional = "TIMING_CONDITIONAL"
    case timingBlocked = "TIMING_BLOCKED"
    case timingUnknownNotEligible = "TIMING_UNKNOWN_NOT_ELIGIBLE"
    case mixedSelectedMethods = "MIXED_SELECTED_METHODS"

    var order: Int { FvpEligibilityFlag.allCases.firstIndex(of: self) ?? 0 }
}

/// One attempt draft as delivered by capture/import, before selection.
public struct FvpAttemptDraft: Equatable, Sendable {
    public let heightM: Double
    public let method: FvpMeasureMethod
    public let sourceFps: Double?
    public let flightTimeS: Double?
    public let sourceMeasurementID: UUID?
    public let valid: Bool
    public let exclusionReason: String?

    public init(heightM: Double, method: FvpMeasureMethod, sourceFps: Double?,
                flightTimeS: Double? = nil, sourceMeasurementID: UUID? = nil,
                valid: Bool = true, exclusionReason: String? = nil) {
        self.heightM = heightM; self.method = method; self.sourceFps = sourceFps
        self.flightTimeS = flightTimeS; self.sourceMeasurementID = sourceMeasurementID
        self.valid = valid; self.exclusionReason = exclusionReason
    }
}

/// One load condition with ALL its attempts (valid and invalid).
public struct FvpConditionDraft: Equatable, Sendable {
    public let conditionKey: String
    public let addedLoadKg: Double
    public let pushOffM: Double?
    public let attempts: [FvpAttemptDraft]

    public init(conditionKey: String, addedLoadKg: Double, pushOffM: Double? = nil,
                attempts: [FvpAttemptDraft] = []) {
        self.conditionKey = conditionKey; self.addedLoadKg = addedLoadKg
        self.pushOffM = pushOffM; self.attempts = attempts
    }
}

/// Complete series input, not yet computed. One single protocol per series.
public struct FvpSeriesInput: Equatable, Sendable {
    public let fvpProtocol: FvpProtocol
    public let bodyMassKg: Double
    public let pushOffMode: FvpPushOffMode
    public let commonPushOffM: Double?
    public let conditions: [FvpConditionDraft]

    public init(fvpProtocol: FvpProtocol, bodyMassKg: Double, pushOffMode: FvpPushOffMode,
                commonPushOffM: Double? = nil, conditions: [FvpConditionDraft] = []) {
        self.fvpProtocol = fvpProtocol; self.bodyMassKg = bodyMassKg; self.pushOffMode = pushOffMode
        self.commonPushOffM = commonPushOffM; self.conditions = conditions
    }
}

/// Eligibility verdict of a series.
public struct FvpEligibility: Equatable, Sendable {
    public let conditionCount: Int
    public let blocking: [FvpEligibilityProblem]
    public let flags: [FvpEligibilityFlag]
    public let timingQuality: FvpTimingQuality

    public init(conditionCount: Int, blocking: [FvpEligibilityProblem],
                flags: [FvpEligibilityFlag], timingQuality: FvpTimingQuality) {
        self.conditionCount = conditionCount; self.blocking = blocking
        self.flags = flags; self.timingQuality = timingQuality
    }

    /// True only with no blocking problem: authorizes calling the engine.
    public var canCompute: Bool { blocking.isEmpty }

    /// Normal-profile route: computable, ≥4 conditions, ALLOW timing, no timing flags.
    public var profileEligible: Bool {
        let timingFlags: [FvpEligibilityFlag] = [.timingConditional, .timingBlocked, .timingUnknownNotEligible]
        return canCompute
            && conditionCount >= FvpDomain.recommendedMinConditions
            && timingQuality == .allow
            && flags.allSatisfy { !timingFlags.contains($0) }
    }
}

extension FvpSeriesInput {
    /// Effective h_po per declared mode, or nil when unusable
    /// (null/non-finite/outside (0.05, 0.8]).
    public func effectivePushOffM(_ condition: FvpConditionDraft) -> Double? {
        let declared: Double? = pushOffMode == .common ? commonPushOffM : condition.pushOffM
        guard let declared, declared.isFinite else { return nil }
        return (declared > FvpDomain.minPushOffM && declared <= FvpDomain.maxPushOffM) ? declared : nil
    }

    /// Index of the canonical selected attempt: valid, usable height,
    /// greatest height, FIRST wins ties. Nil when no candidate.
    public func selectedValidAttemptIndex(_ condition: FvpConditionDraft) -> Int? {
        var bestIndex: Int?
        var bestHeight = 0.0
        for (index, attempt) in condition.attempts.enumerated() {
            if !attempt.valid || !attempt.heightM.isFinite || attempt.heightM <= 0 { continue }
            if bestIndex == nil || attempt.heightM > bestHeight {
                bestIndex = index; bestHeight = attempt.heightM
            }
        }
        return bestIndex
    }

    public func selectedValidAttempt(_ condition: FvpConditionDraft) -> FvpAttemptDraft? {
        selectedValidAttemptIndex(condition).map { condition.attempts[$0] }
    }

    /// Engine inputs sorted by conditionKey, or nil when not computable.
    public func selectedConditionInputs() -> [FvpConditionInput]? {
        if !fvpCheckSeries(self).canCompute { return nil }
        var result: [FvpConditionInput] = []
        for condition in conditions.sorted(by: { $0.conditionKey < $1.conditionKey }) {
            guard let selected = selectedValidAttempt(condition),
                  let pushOffM = effectivePushOffM(condition) else { return nil }
            result.append(FvpConditionInput(
                conditionID: condition.conditionKey,
                totalMassKg: bodyMassKg + condition.addedLoadKg,
                heightM: selected.heightM, pushOffM: pushOffM
            ))
        }
        return result
    }
}

/// Validates a series and returns its verdict. Pure, deterministic,
/// no exceptions (Kotlin `checkSeries` 1:1).
public func fvpCheckSeries(_ input: FvpSeriesInput) -> FvpEligibility {
    var blocking = Set<FvpEligibilityProblem>()
    var flags = Set<FvpEligibilityFlag>()

    if !input.bodyMassKg.isFinite || input.bodyMassKg <= 0 {
        blocking.insert(.invalidBodyMass)
    }

    let conditions = input.conditions
    if conditions.count < FvpDomain.minConditions {
        blocking.insert(.tooFewConditions)
    } else if conditions.count == FvpDomain.minConditions {
        flags.insert(.diagnosticOnlyTwoConditions)
    } else if conditions.count < FvpDomain.recommendedMinConditions {
        flags.insert(.fewConditions)
    }

    let keys = conditions.map(\.conditionKey)
    if keys.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
        blocking.insert(.invalidConditionKey)
    }
    if Set(keys).count != keys.count { blocking.insert(.duplicateConditionKey) }

    let loads = conditions.map(\.addedLoadKg)
    if loads.contains(where: { !$0.isFinite || $0 < 0 }) { blocking.insert(.invalidAddedLoad) }
    let finiteLoads = loads.filter { $0.isFinite }
    if Set(finiteLoads).count != finiteLoads.count { blocking.insert(.duplicateLoad) }

    for condition in conditions {
        if let effective = input.effectivePushOffM(condition) {
            if effective < FvpDomain.recommendedMinPushOffM || effective > FvpDomain.recommendedMaxPushOffM {
                flags.insert(.pushOffOutsideRecommendedRange)
            }
        } else {
            let declared: Double? = input.pushOffMode == .common ? input.commonPushOffM : condition.pushOffM
            blocking.insert(declared == nil ? .missingPushOff : .invalidPushOff)
        }
    }

    var selectedQualities: [FvpTimingQuality] = []
    var selectedHeights: [Double] = []
    var selectedMethods: [FvpMeasureMethod] = []
    for condition in conditions {
        let unusableHeight = condition.attempts.contains {
            !$0.heightM.isFinite || $0.heightM <= 0 || $0.heightM > FvpDomain.maxJumpHeightM
        }
        if unusableHeight { blocking.insert(.invalidHeight) }
        if !condition.attempts.contains(where: \.valid) {
            blocking.insert(.conditionWithoutValidAttempt)
            continue
        }
        guard let selected = input.selectedValidAttempt(condition) else { continue }
        selectedQualities.append(fvpTimingQuality(sourceFps: selected.sourceFps))
        selectedHeights.append(selected.heightM)
        selectedMethods.append(selected.method)
    }

    let missingExclusionReason = conditions.contains { condition in
        condition.attempts.contains {
            !$0.valid && ($0.exclusionReason?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
    }
    if missingExclusionReason { blocking.insert(.exclusionReasonMissing) }

    if Set(selectedMethods).count > 1 { flags.insert(.mixedSelectedMethods) }

    if selectedHeights.count >= FvpDomain.minConditions,
       let first = selectedHeights.first, selectedHeights.allSatisfy({ $0 == first }) {
        blocking.insert(.identicalSelectedHeights)
    }

    let timingQuality = selectedQualities.max(by: { $0.severity < $1.severity }) ?? .allow
    switch timingQuality {
    case .allow: break
    case .conditional: flags.insert(.timingConditional)
    case .blocked: flags.insert(.timingBlocked)
    case .unknown: flags.insert(.timingUnknownNotEligible)
    }

    return FvpEligibility(
        conditionCount: conditions.count,
        blocking: blocking.sorted(by: { $0.order < $1.order }),
        flags: flags.sorted(by: { $0.order < $1.order }),
        timingQuality: timingQuality
    )
}

/// Third-attempt recommendation: relative gap over the smaller height,
/// strict greater-than; false on unusable inputs (Kotlin parity).
public func fvpNeedsThirdAttempt(firstHeightM: Double, secondHeightM: Double, thresholdPercent: Double = 5.0) -> Bool {
    if !firstHeightM.isFinite || !secondHeightM.isFinite { return false }
    if firstHeightM <= 0 || secondHeightM <= 0 { return false }
    if !thresholdPercent.isFinite || thresholdPercent < 0 { return false }
    let low = min(firstHeightM, secondHeightM)
    let high = max(firstHeightM, secondHeightM)
    return (high - low) / low * 100.0 > thresholdPercent
}

// MARK: - Quality synthesis (Kotlin FvpQualityPolicy)

/// Derived quality state of an FVP series, by precedence:
/// INCOMPLETE > DIAGNOSTIC > CONDITIONAL > PROFILE. Fail-closed on
/// unrecognized warning names.
public enum FvpQualityState: String, CaseIterable, Sendable {
    case incomplete = "INCOMPLETE"
    case diagnostic = "DIAGNOSTIC"
    case conditional = "CONDITIONAL"
    case profile = "PROFILE"
}

public struct FvpQualityInput: Equatable, Sendable {
    public let canCompute: Bool
    public let conditionCount: Int
    public let profileEligible: Bool
    public let timingAllows: Bool
    public let r2Finite: Bool
    public let mixedSelectedMethods: Bool
    public let warningNames: Set<String>

    public init(canCompute: Bool, conditionCount: Int, profileEligible: Bool, timingAllows: Bool,
                r2Finite: Bool, mixedSelectedMethods: Bool, warningNames: Set<String>) {
        self.canCompute = canCompute; self.conditionCount = conditionCount
        self.profileEligible = profileEligible; self.timingAllows = timingAllows
        self.r2Finite = r2Finite; self.mixedSelectedMethods = mixedSelectedMethods
        self.warningNames = warningNames
    }
}

private let fvpUnreviewableWarnings: Set<String> = [
    FvpWarning.nonPhysical.rawValue, FvpWarning.lowR2.rawValue, FvpWarning.narrowVelocityRange.rawValue,
    FvpWarning.fps30Blocked.rawValue, FvpWarning.fewPoints.rawValue,
    FvpEligibilityFlag.fewConditions.rawValue, FvpEligibilityFlag.diagnosticOnlyTwoConditions.rawValue,
    FvpEligibilityFlag.timingConditional.rawValue, FvpEligibilityFlag.timingBlocked.rawValue,
    FvpEligibilityFlag.timingUnknownNotEligible.rawValue, FvpEligibilityFlag.mixedSelectedMethods.rawValue,
]
private let fvpConditionalWarnings: Set<String> = [FvpWarning.highExtrapolation.rawValue]
private let fvpAdvisoryWarnings: Set<String> = [FvpEligibilityFlag.pushOffOutsideRecommendedRange.rawValue]
private let fvpRecognisedWarnings: Set<String> = fvpUnreviewableWarnings.union(fvpConditionalWarnings).union(fvpAdvisoryWarnings)

public func fvpQualityState(_ input: FvpQualityInput) -> FvpQualityState {
    if !input.canCompute { return .incomplete }
    if input.conditionCount < FvpDomain.recommendedMinConditions { return .diagnostic }
    if input.warningNames.contains(where: { !fvpRecognisedWarnings.contains($0) }) { return .diagnostic }
    if !input.warningNames.isDisjoint(with: fvpUnreviewableWarnings) || !input.r2Finite { return .diagnostic }
    if !input.timingAllows || input.mixedSelectedMethods { return .diagnostic }
    if !input.warningNames.isDisjoint(with: fvpConditionalWarnings) { return .conditional }
    if input.profileEligible { return .profile }
    return .conditional
}

extension FvpEligibility {
    public func qualityInput(r2Finite: Bool, warningNames: Set<String>) -> FvpQualityInput {
        FvpQualityInput(
            canCompute: canCompute, conditionCount: conditionCount, profileEligible: profileEligible,
            timingAllows: timingQuality == .allow, r2Finite: r2Finite,
            mixedSelectedMethods: flags.contains(.mixedSelectedMethods), warningNames: warningNames
        )
    }
}

// MARK: - SavedMeasurement reuse eligibility (Slice 8A spec item 4)

/// A saved jump measurement reusable as an FVP attempt source.
public struct FvpReusableJump: Equatable, Sendable {
    public let measurement: SavedMeasurement
    public let heightM: Double
    public let flightTimeS: Double?
    public let sourceFps: Double?

    public init(measurement: SavedMeasurement, heightM: Double, flightTimeS: Double?, sourceFps: Double?) {
        self.measurement = measurement; self.heightM = heightM
        self.flightTimeS = flightTimeS; self.sourceFps = sourceFps
    }
}

public enum FvpReuseEligibility {
    /// Eligible reusable jumps: same owner, protocol mapping SJ↔.sj /
    /// CMJ↔.cmj, finite positive jump height. Deterministic order:
    /// recordedAt ascending, then id uuidString. Height comes from the
    /// HEIGHT_CM metric (cm→m); flight time from FLIGHT_TIME_MS when present.
    public static func eligible(
        _ measurements: [SavedMeasurement], ownerID: UUID, fvpProtocol: FvpProtocol
    ) -> [FvpReusableJump] {
        let wanted: SavedProtocol = fvpProtocol == .sj ? .sj : .cmj
        var result: [FvpReusableJump] = []
        for measurement in measurements {
            guard measurement.ownerID == ownerID, measurement.protocolKey == wanted else { continue }
            guard let heightCm = measurement.metrics.first(where: { $0.key == "HEIGHT_CM" })?.value,
                  heightCm.isFinite, heightCm > 0 else { continue }
            let heightM = heightCm / 100.0
            guard heightM <= FvpDomain.maxJumpHeightM else { continue }
            let flightMs = measurement.metrics.first(where: { $0.key == "FLIGHT_TIME_MS" })?.value
            let flightTimeS = flightMs.flatMap { $0.isFinite && $0 > 0 ? $0 / 1000.0 : nil }
            result.append(FvpReusableJump(
                measurement: measurement, heightM: heightM,
                flightTimeS: flightTimeS, sourceFps: nil
            ))
        }
        return result.sorted {
            if $0.measurement.recordedAt != $1.measurement.recordedAt {
                return $0.measurement.recordedAt < $1.measurement.recordedAt
            }
            return $0.measurement.id.uuidString < $1.measurement.id.uuidString
        }
    }
}

// MARK: - Saved-assessment eligibility reconstruction

/// Rebuilds eligibility from a persisted FVP assessment without re-running the
/// regression. Only the stored selected attempt per condition is supplied so
/// timing quality, mixed-method flags, condition count and push-off flags match
/// the saved selection. Used by saved detail and PDF report quality labels.
public func savedFvpEligibility(_ assessment: SavedFvpAssessment) -> FvpEligibility {
    let conditions: [FvpConditionDraft] = assessment.conditions.compactMap { condition in
        let selected: [FvpAttemptDraft]
        if let ordinal = condition.selectedAttemptOrdinal,
           let attempt = condition.attempts.first(where: { $0.ordinal == ordinal }) {
            selected = [FvpAttemptDraft(
                heightM: attempt.heightM, method: attempt.method, sourceFps: attempt.sourceFps,
                flightTimeS: attempt.flightTimeS, sourceMeasurementID: attempt.sourceMeasurementID,
                valid: true, exclusionReason: nil
            )]
        } else {
            selected = condition.attempts.map { attempt in
                FvpAttemptDraft(
                    heightM: attempt.heightM, method: attempt.method, sourceFps: attempt.sourceFps,
                    flightTimeS: attempt.flightTimeS, sourceMeasurementID: attempt.sourceMeasurementID,
                    valid: attempt.valid, exclusionReason: attempt.exclusionReason
                )
            }
        }
        return FvpConditionDraft(
            conditionKey: condition.conditionKey,
            addedLoadKg: condition.addedLoadKg,
            pushOffM: condition.pushOffM,
            attempts: selected
        )
    }
    let input = FvpSeriesInput(
        fvpProtocol: assessment.fvpProtocol,
        bodyMassKg: assessment.bodyMassKg,
        pushOffMode: assessment.pushOffMode,
        commonPushOffM: assessment.pushOffMode == .common ? assessment.pushOffM : nil,
        conditions: conditions
    )
    return fvpCheckSeries(input)
}

/// Quality state derived from the persisted assessment snapshot (same policy
/// as the capture-time quality state).
public func savedFvpQualityState(_ assessment: SavedFvpAssessment) -> FvpQualityState {
    let eligibility = savedFvpEligibility(assessment)
    let input = eligibility.qualityInput(
        r2Finite: assessment.r2 != nil,
        warningNames: Set(assessment.warnings.map(\.rawValue))
    )
    return fvpQualityState(input)
}
