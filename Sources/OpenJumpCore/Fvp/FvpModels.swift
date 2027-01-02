import Foundation

/// Pure Samozino FVP models (Slice 8A), ported 1:1 from the Kotlin `:fvp`
/// module (`FvpModels.kt` / `FvpCalculator.kt`). Internal units are SI
/// (kg, m, s). Values that are `NaN` in Kotlin (non-physical profile) are
/// modeled as `nil` here — never `NaN`.

public enum FvpDomain {
    public static let gravity = 9.80665
    public static let algorithmVersion = "fvp-poc-1.0"
    public static let methodVersion = "fvp-app-1.0"
    public static let maxJumpHeightM = 1.2
    public static let minPushOffM = 0.05
    public static let maxPushOffM = 0.8
    public static let minConditions = 2
    public static let recommendedMinConditions = 4
    public static let minVelocityRangeMps = 0.15
    public static let minR2 = 0.90
    public static let maxExtrapolationFactor = 1.5
    public static let fpsBlockThreshold = 45.0
    public static let recommendedMinPushOffM = 0.20
    public static let recommendedMaxPushOffM = 0.60
}

/// Blocking input error of the FVP module (Kotlin `FvpInputError`).
public struct FvpInputError: Error, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

func fvpRequireFinite(_ value: Double, _ name: String) throws -> Double {
    guard value.isFinite else { throw FvpInputError("\(name) must be finite, was \(value)") }
    return value
}

/// Jump protocol of the F-V series. SJ and CMJ are NEVER mixed in one fit.
public enum FvpProtocol: String, CaseIterable, Codable, Sendable {
    case sj = "SJ"
    case cmj = "CMJ"

    /// Exact storage-key mapping; unknown keys return nil (never a default).
    public static func parse(storageKey: String?) -> FvpProtocol? {
        guard let storageKey else { return nil }
        return FvpProtocol(rawValue: storageKey)
    }
}

public enum FvpPushOffMode: String, CaseIterable, Codable, Sendable {
    case common = "COMMON"
    case perCondition = "PER_CONDITION"
}

public enum FvpBodyMassSource: String, CaseIterable, Codable, Sendable {
    case profile = "PROFILE"
    case manual = "MANUAL"
}

public enum FvpPushOffSource: String, CaseIterable, Codable, Sendable {
    case measured = "MEASURED"
    case manual = "MANUAL"
}

/// How the jump height of an attempt was obtained.
public enum FvpMeasureMethod: String, CaseIterable, Codable, Sendable {
    case flightTimeVideo = "FLIGHT_TIME_VIDEO"
    case manual = "MANUAL"
    case imported = "IMPORTED"

    public static func parse(storageKey: String?) -> FvpMeasureMethod? {
        guard let storageKey else { return nil }
        return FvpMeasureMethod(rawValue: storageKey)
    }
}

/// Non-blocking profile warnings (Kotlin `FvpWarning`); raw values are the
/// persisted `warnings_csv` names.
public enum FvpWarning: String, CaseIterable, Codable, Sendable {
    case fewPoints = "FEW_POINTS"
    case narrowVelocityRange = "NARROW_VELOCITY_RANGE"
    case lowR2 = "LOW_R2"
    case nonPhysical = "NON_PHYSICAL"
    case highExtrapolation = "HIGH_EXTRAPOLATION"
    case fps30Blocked = "FPS_30_BLOCKED"
}

/// One individual jump attempt inside a load condition (Kotlin `FvpAttempt`).
public struct FvpAttemptInput: Equatable, Sendable {
    public let conditionID: String
    public let attemptID: String
    public let bodyMassKg: Double
    public let addedLoadKg: Double
    public let jumpHeightM: Double
    public let pushOffM: Double
    public let flightTimeS: Double?
    public let sourceFps: Double?
    public let method: FvpMeasureMethod

    public init(
        conditionID: String, attemptID: String, bodyMassKg: Double, addedLoadKg: Double,
        jumpHeightM: Double, pushOffM: Double, flightTimeS: Double? = nil,
        sourceFps: Double? = nil, method: FvpMeasureMethod = .flightTimeVideo
    ) {
        self.conditionID = conditionID
        self.attemptID = attemptID
        self.bodyMassKg = bodyMassKg
        self.addedLoadKg = addedLoadKg
        self.jumpHeightM = jumpHeightM
        self.pushOffM = pushOffM
        self.flightTimeS = flightTimeS
        self.sourceFps = sourceFps
        self.method = method
    }
}

/// Aggregated per-condition input after attempt selection (Kotlin
/// `FvpConditionInput`).
public struct FvpConditionInput: Equatable, Sendable {
    public let conditionID: String
    public let totalMassKg: Double
    public let heightM: Double
    public let pushOffM: Double

    public init(conditionID: String, totalMassKg: Double, heightM: Double, pushOffM: Double) {
        self.conditionID = conditionID
        self.totalMassKg = totalMassKg
        self.heightM = heightM
        self.pushOffM = pushOffM
    }

    public func toPoint() throws -> FvpConditionPoint {
        let r = try fvpJumpPoint(massKg: totalMassKg, heightM: heightM, pushOffM: pushOffM)
        return FvpConditionPoint(
            conditionID: conditionID, totalMassKg: totalMassKg, heightM: heightM,
            pushOffM: pushOffM, forceN: r.forceN, velocityMps: r.velocityMps, powerW: r.powerW
        )
    }
}

/// Measured/estimated (V, F) point per condition with derived values.
/// F, V, P are estimated from (m, h, h_po); they are NOT direct measures.
public struct FvpConditionPoint: Equatable, Sendable {
    public let conditionID: String
    public let totalMassKg: Double
    public let heightM: Double
    public let pushOffM: Double
    public let forceN: Double
    public let velocityMps: Double
    public let powerW: Double

    public init(conditionID: String, totalMassKg: Double, heightM: Double, pushOffM: Double,
                forceN: Double, velocityMps: Double, powerW: Double) {
        self.conditionID = conditionID
        self.totalMassKg = totalMassKg
        self.heightM = heightM
        self.pushOffM = pushOffM
        self.forceN = forceN
        self.velocityMps = velocityMps
        self.powerW = powerW
    }
}

/// Samozino point (F, V, P) of one condition.
public struct FvpPointResult: Equatable, Sendable {
    public let forceN: Double
    public let velocityMps: Double
    public let powerW: Double
    public init(forceN: Double, velocityMps: Double, powerW: Double) {
        self.forceN = forceN; self.velocityMps = velocityMps; self.powerW = powerW
    }
}

/// Fitted F-V profile. `v0Mps`/`pmaxW`/`r2`/`f0RelNPerKg`/`pmaxRelWPerKg`
/// are `nil` exactly where Kotlin yields `NaN` (non-physical / degenerate).
///
/// `sfvOptNsPerM`/`fvImbalancePercent` use the exact Samozino et al. (2012)
/// optimal F-V slope maximizing ballistic jump height for the fitted
/// Pmax, athlete body mass, and mean push-off distance h_po; imbalance is
/// (Sfv − Sfv_opt)/Sfv_opt·100. Both are nil unless the profile is physical
/// and all inputs are finite and positive.
public struct FvpProfileResult: Equatable, Sendable {
    public let f0N: Double
    public let slopeFv: Double
    public let sfvNsPerM: Double
    public let v0Mps: Double?
    public let pmaxW: Double?
    public let r2: Double?
    public let n: Int
    public let vMinMps: Double
    public let vMaxMps: Double
    public let fMinN: Double
    public let fMaxN: Double
    public let f0RelNPerKg: Double?
    public let pmaxRelWPerKg: Double?
    public let warnings: [FvpWarning]
    public let sfvOptNsPerM: Double?
    public let fvImbalancePercent: Double?

    public init(f0N: Double, slopeFv: Double, sfvNsPerM: Double, v0Mps: Double?, pmaxW: Double?,
                r2: Double?, n: Int, vMinMps: Double, vMaxMps: Double, fMinN: Double, fMaxN: Double,
                f0RelNPerKg: Double?, pmaxRelWPerKg: Double?, warnings: [FvpWarning],
                sfvOptNsPerM: Double? = nil, fvImbalancePercent: Double? = nil) {
        self.f0N = f0N; self.slopeFv = slopeFv; self.sfvNsPerM = sfvNsPerM
        self.v0Mps = v0Mps; self.pmaxW = pmaxW; self.r2 = r2; self.n = n
        self.vMinMps = vMinMps; self.vMaxMps = vMaxMps; self.fMinN = fMinN; self.fMaxN = fMaxN
        self.f0RelNPerKg = f0RelNPerKg; self.pmaxRelWPerKg = pmaxRelWPerKg
        self.warnings = warnings; self.sfvOptNsPerM = sfvOptNsPerM
        self.fvImbalancePercent = fvImbalancePercent
    }
}

/// Complete evaluation result: points + fitted profile + traceability.
public struct FvpEvaluationResult: Equatable, Sendable {
    public let evaluationID: String
    public let fvpProtocol: FvpProtocol
    public let algorithmVersion: String
    public let points: [FvpConditionPoint]
    public let profile: FvpProfileResult

    public init(evaluationID: String, fvpProtocol: FvpProtocol, algorithmVersion: String,
                points: [FvpConditionPoint], profile: FvpProfileResult) {
        self.evaluationID = evaluationID
        self.fvpProtocol = fvpProtocol
        self.algorithmVersion = algorithmVersion
        self.points = points
        self.profile = profile
    }
}

// MARK: - Attempt validation & best-per-condition selection (Kotlin parity)

public func fvpValidateAttemptFields(_ a: FvpAttemptInput) throws {
    if a.conditionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        throw FvpInputError("conditionId must not be blank")
    }
    if a.attemptID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        throw FvpInputError("attemptId must not be blank")
    }
    _ = try fvpRequireFinite(a.bodyMassKg, "bodyMassKg")
    _ = try fvpRequireFinite(a.addedLoadKg, "addedLoadKg")
    _ = try fvpRequireFinite(a.jumpHeightM, "jumpHeightM")
    _ = try fvpRequireFinite(a.pushOffM, "pushOffM")
    if a.bodyMassKg <= 0 { throw FvpInputError("bodyMassKg must be > 0, was \(a.bodyMassKg)") }
    if a.addedLoadKg < 0 { throw FvpInputError("addedLoadKg must be >= 0, was \(a.addedLoadKg)") }
    if a.jumpHeightM <= 0 || a.jumpHeightM > FvpDomain.maxJumpHeightM {
        throw FvpInputError("jumpHeightM must be in (0, \(FvpDomain.maxJumpHeightM)], was \(a.jumpHeightM)")
    }
    if a.pushOffM <= FvpDomain.minPushOffM || a.pushOffM > FvpDomain.maxPushOffM {
        throw FvpInputError("pushOffM must be in (\(FvpDomain.minPushOffM), \(FvpDomain.maxPushOffM)], was \(a.pushOffM)")
    }
    if let v = a.flightTimeS {
        _ = try fvpRequireFinite(v, "flightTimeS")
        if v <= 0 { throw FvpInputError("flightTimeS must be > 0, was \(v)") }
    }
    if let v = a.sourceFps {
        _ = try fvpRequireFinite(v, "sourceFps")
        if v <= 0 { throw FvpInputError("sourceFps must be > 0, was \(v)") }
    }
}

/// Chooses, per condition, the attempt with the greatest jump height.
/// Deterministic: output sorted by conditionID; ties keep the FIRST input
/// attempt. Empty input returns empty (not an error).
public func fvpSelectBestPerCondition(_ attempts: [FvpAttemptInput]) throws -> [FvpConditionInput] {
    for attempt in attempts { try fvpValidateAttemptFields(attempt) }
    var groups: [String: [FvpAttemptInput]] = [:]
    for attempt in attempts { groups[attempt.conditionID, default: []].append(attempt) }
    return groups.keys.sorted().map { conditionID in
        let group = groups[conditionID] ?? []
        // First maximum wins (stable tie-break), exactly like Kotlin maxBy.
        var best = group[0]
        for candidate in group.dropFirst() where candidate.jumpHeightM > best.jumpHeightM {
            best = candidate
        }
        return FvpConditionInput(
            conditionID: conditionID,
            totalMassKg: best.bodyMassKg + best.addedLoadKg,
            heightM: best.jumpHeightM,
            pushOffM: best.pushOffM
        )
    }
}
