import Foundation

/// Persisted FVP assessment graph (Slice 8B), mirroring the v7 tables.
/// Calculated snapshot fields keep Kotlin semantics: `v0Mps`/`pmaxW`/`r2`/
/// relative values are nil where the engine yields NaN (never persisted NaN).

public struct SavedFvpAttempt: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let ordinal: Int
    public let heightM: Double
    public let method: FvpMeasureMethod
    public let flightTimeS: Double?
    public let sourceFps: Double?
    public let sourceMeasurementID: UUID?
    public let valid: Bool
    public let exclusionReason: String?
    public let notes: String?

    public init(id: UUID = UUID(), ordinal: Int, heightM: Double, method: FvpMeasureMethod,
                flightTimeS: Double? = nil, sourceFps: Double? = nil,
                sourceMeasurementID: UUID? = nil, valid: Bool = true,
                exclusionReason: String? = nil, notes: String? = nil) {
        self.id = id; self.ordinal = ordinal; self.heightM = heightM; self.method = method
        self.flightTimeS = flightTimeS; self.sourceFps = sourceFps
        self.sourceMeasurementID = sourceMeasurementID; self.valid = valid
        self.exclusionReason = exclusionReason; self.notes = notes
    }
}

public struct SavedFvpCondition: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let ordinal: Int
    public let conditionKey: String
    public let addedLoadKg: Double
    public let totalMassKg: Double
    public let pushOffM: Double
    public let selectedHeightM: Double
    public let selectedAttemptOrdinal: Int?
    public let addedLoadSource: String
    public let addedLoadMeasuredAt: Date?
    public let attempts: [SavedFvpAttempt]

    public init(id: UUID = UUID(), ordinal: Int, conditionKey: String, addedLoadKg: Double,
                totalMassKg: Double, pushOffM: Double, selectedHeightM: Double,
                selectedAttemptOrdinal: Int? = nil, addedLoadSource: String = "UNKNOWN",
                addedLoadMeasuredAt: Date? = nil, attempts: [SavedFvpAttempt] = []) {
        self.id = id; self.ordinal = ordinal; self.conditionKey = conditionKey
        self.addedLoadKg = addedLoadKg; self.totalMassKg = totalMassKg; self.pushOffM = pushOffM
        self.selectedHeightM = selectedHeightM; self.selectedAttemptOrdinal = selectedAttemptOrdinal
        self.addedLoadSource = addedLoadSource; self.addedLoadMeasuredAt = addedLoadMeasuredAt
        self.attempts = attempts
    }
}

public struct SavedFvpAssessment: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let sessionKey: String
    public let ownerID: UUID?
    public let fvpProtocol: FvpProtocol
    public let recordedAt: Date
    public let bodyMassKg: Double
    public let bodyMassSource: FvpBodyMassSource
    public let pushOffMode: FvpPushOffMode
    public let pushOffM: Double
    public let pushOffSource: FvpPushOffSource
    public let pushOffLandmark: String?
    public let pushOffLandmarkHeightCm: Double?
    public let pushOffProtocol: String?
    public let pushOffMeasuredAt: Date?
    public let pushOffCrouchCm: Double?
    public let pushOffExtendedCm: Double?
    public let sourceFps: Double?
    public let algorithmVersion: String
    public let methodVersion: String
    public let notes: String?
    // Calculated snapshot (audit). Nil where the engine value is NaN.
    public let f0N: Double
    public let slopeFv: Double
    public let sfvNsPerM: Double
    public let v0Mps: Double?
    public let pmaxW: Double?
    public let r2: Double?
    public let conditionCount: Int
    public let vMinMps: Double
    public let vMaxMps: Double
    public let fMinN: Double
    public let fMaxN: Double
    public let f0RelNPerKg: Double?
    public let pmaxRelWPerKg: Double?
    public let warnings: [FvpWarning]
    public let acquiredAt: Date?
    public let acquisitionContextKind: String
    public let acquisitionContextKey: String?
    public let bodyMassMeasurement: String
    public let bodyMassMeasuredAt: Date?
    public let conditions: [SavedFvpCondition]

    public init(
        id: UUID = UUID(), sessionKey: String, ownerID: UUID?, fvpProtocol: FvpProtocol,
        recordedAt: Date = Date(), bodyMassKg: Double, bodyMassSource: FvpBodyMassSource,
        pushOffMode: FvpPushOffMode, pushOffM: Double, pushOffSource: FvpPushOffSource,
        pushOffLandmark: String? = nil, pushOffLandmarkHeightCm: Double? = nil,
        pushOffProtocol: String? = nil, pushOffMeasuredAt: Date? = nil,
        pushOffCrouchCm: Double? = nil, pushOffExtendedCm: Double? = nil,
        sourceFps: Double? = nil, algorithmVersion: String = FvpDomain.algorithmVersion,
        methodVersion: String = FvpDomain.methodVersion, notes: String? = nil,
        f0N: Double, slopeFv: Double, sfvNsPerM: Double, v0Mps: Double?, pmaxW: Double?,
        r2: Double?, conditionCount: Int, vMinMps: Double, vMaxMps: Double,
        fMinN: Double, fMaxN: Double, f0RelNPerKg: Double?, pmaxRelWPerKg: Double?,
        warnings: [FvpWarning], acquiredAt: Date? = nil,
        acquisitionContextKind: String = "UNKNOWN", acquisitionContextKey: String? = nil,
        bodyMassMeasurement: String = "UNKNOWN", bodyMassMeasuredAt: Date? = nil,
        conditions: [SavedFvpCondition]
    ) {
        self.id = id; self.sessionKey = sessionKey; self.ownerID = ownerID
        self.fvpProtocol = fvpProtocol; self.recordedAt = recordedAt
        self.bodyMassKg = bodyMassKg; self.bodyMassSource = bodyMassSource
        self.pushOffMode = pushOffMode; self.pushOffM = pushOffM; self.pushOffSource = pushOffSource
        self.pushOffLandmark = pushOffLandmark; self.pushOffLandmarkHeightCm = pushOffLandmarkHeightCm
        self.pushOffProtocol = pushOffProtocol; self.pushOffMeasuredAt = pushOffMeasuredAt
        self.pushOffCrouchCm = pushOffCrouchCm; self.pushOffExtendedCm = pushOffExtendedCm
        self.sourceFps = sourceFps; self.algorithmVersion = algorithmVersion
        self.methodVersion = methodVersion; self.notes = notes
        self.f0N = f0N; self.slopeFv = slopeFv; self.sfvNsPerM = sfvNsPerM
        self.v0Mps = v0Mps; self.pmaxW = pmaxW; self.r2 = r2; self.conditionCount = conditionCount
        self.vMinMps = vMinMps; self.vMaxMps = vMaxMps; self.fMinN = fMinN; self.fMaxN = fMaxN
        self.f0RelNPerKg = f0RelNPerKg; self.pmaxRelWPerKg = pmaxRelWPerKg; self.warnings = warnings
        self.acquiredAt = acquiredAt; self.acquisitionContextKind = acquisitionContextKind
        self.acquisitionContextKey = acquisitionContextKey
        self.bodyMassMeasurement = bodyMassMeasurement; self.bodyMassMeasuredAt = bodyMassMeasuredAt
        self.conditions = conditions
    }

    /// Builds the persisted snapshot from a draft series + engine result.
    public static func make(
        id: UUID = UUID(), sessionKey: String, ownerID: UUID?,
        series: FvpSeriesInput, result: FvpEvaluationResult,
        bodyMassSource: FvpBodyMassSource, pushOffSource: FvpPushOffSource,
        pushOffLandmark: String? = nil, pushOffLandmarkHeightCm: Double? = nil,
        pushOffProtocol: String? = nil, pushOffMeasuredAt: Date? = nil,
        pushOffCrouchCm: Double? = nil, pushOffExtendedCm: Double? = nil,
        sourceFps: Double? = nil,
        notes: String? = nil, recordedAt: Date = Date()
    ) throws -> SavedFvpAssessment {
        guard let inputs = series.selectedConditionInputs() else {
            throw FvpInputError("series is not computable under FVP eligibility")
        }
        let profile = result.profile
        // Attempts per condition come from the draft (valid + invalid kept);
        // the selected attempt is the canonical valid-best index.
        var conditions: [SavedFvpCondition] = []
        for (ordinal, input) in inputs.enumerated() {
            guard let draft = series.conditions.first(where: { $0.conditionKey == input.conditionID }) else {
                throw FvpInputError("missing condition draft \(input.conditionID)")
            }
            let selectedIndex = series.selectedValidAttemptIndex(draft)
            let attempts = draft.attempts.enumerated().map { index, attempt in
                SavedFvpAttempt(
                    ordinal: index, heightM: attempt.heightM, method: attempt.method,
                    flightTimeS: attempt.flightTimeS, sourceFps: attempt.sourceFps,
                    sourceMeasurementID: attempt.sourceMeasurementID,
                    valid: attempt.valid, exclusionReason: attempt.exclusionReason
                )
            }
            conditions.append(SavedFvpCondition(
                ordinal: ordinal, conditionKey: input.conditionID,
                addedLoadKg: draft.addedLoadKg, totalMassKg: input.totalMassKg,
                pushOffM: input.pushOffM, selectedHeightM: input.heightM,
                selectedAttemptOrdinal: selectedIndex, attempts: attempts
            ))
        }
        let commonPushOff = series.pushOffMode == .common
            ? (series.commonPushOffM ?? inputs.first?.pushOffM ?? 0)
            : (inputs.first?.pushOffM ?? 0)
        return SavedFvpAssessment(
            id: id, sessionKey: sessionKey, ownerID: ownerID, fvpProtocol: series.fvpProtocol,
            recordedAt: recordedAt, bodyMassKg: series.bodyMassKg,
            bodyMassSource: bodyMassSource, pushOffMode: series.pushOffMode,
            pushOffM: commonPushOff, pushOffSource: pushOffSource,
            pushOffLandmark: pushOffLandmark, pushOffLandmarkHeightCm: pushOffLandmarkHeightCm,
            pushOffProtocol: pushOffProtocol, pushOffMeasuredAt: pushOffMeasuredAt,
            pushOffCrouchCm: pushOffCrouchCm, pushOffExtendedCm: pushOffExtendedCm,
            sourceFps: sourceFps,
            notes: notes,
            f0N: profile.f0N, slopeFv: profile.slopeFv, sfvNsPerM: profile.sfvNsPerM,
            v0Mps: profile.v0Mps, pmaxW: profile.pmaxW, r2: profile.r2,
            conditionCount: profile.n, vMinMps: profile.vMinMps, vMaxMps: profile.vMaxMps,
            fMinN: profile.fMinN, fMaxN: profile.fMaxN,
            f0RelNPerKg: profile.f0RelNPerKg, pmaxRelWPerKg: profile.pmaxRelWPerKg,
            warnings: profile.warnings, conditions: conditions
        )
    }
}

/// DAO-parity validation (`FvpDao.save`): finite fields, exact
/// `sfvNsPerM == -slopeFv`, contiguous ordinals, unique condition keys,
/// domain ranges. Throws `FvpInputError`.
public func fvpValidateForSave(_ a: SavedFvpAssessment) throws {
    func req(_ condition: Bool, _ message: String) throws {
        if !condition { throw FvpInputError(message) }
    }
    func fin(_ v: Double, _ name: String) throws { try req(v.isFinite, "\(name) must be finite") }
    func finOpt(_ v: Double?, _ name: String) throws { if let v { try fin(v, name) } }

    try req(!a.sessionKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "sessionKey must not be blank")
    try fin(a.bodyMassKg, "bodyMassKg"); try req(a.bodyMassKg > 0, "bodyMassKg must be > 0")
    try fin(a.pushOffM, "pushOffM"); try req(a.pushOffM > 0, "pushOffM must be > 0")
    try finOpt(a.pushOffLandmarkHeightCm, "pushOffLandmarkHeightCm")
    try finOpt(a.pushOffCrouchCm, "pushOffCrouchCm")
    try finOpt(a.pushOffExtendedCm, "pushOffExtendedCm")
    try finOpt(a.sourceFps, "sourceFps")
    if let fps = a.sourceFps { try req(fps > 0, "sourceFps must be > 0") }
    try fin(a.f0N, "f0N"); try fin(a.slopeFv, "slopeFv"); try fin(a.sfvNsPerM, "sfvNsPerM")
    try req(a.sfvNsPerM == -a.slopeFv, "sfvNsPerM must be exactly -slopeFv")
    try finOpt(a.v0Mps, "v0Mps"); try finOpt(a.pmaxW, "pmaxW"); try finOpt(a.r2, "r2")
    try fin(a.vMinMps, "vMinMps"); try fin(a.vMaxMps, "vMaxMps")
    try fin(a.fMinN, "fMinN"); try fin(a.fMaxN, "fMaxN")
    try finOpt(a.f0RelNPerKg, "f0RelNPerKg"); try finOpt(a.pmaxRelWPerKg, "pmaxRelWPerKg")
    try req(a.conditionCount >= 2 && Int32(exactly: a.conditionCount) != nil, "conditionCount must be >= 2")
    try req(a.conditions.count == a.conditionCount, "conditions.count must equal conditionCount")
    try req(a.conditions.map(\.ordinal).sorted() == Array(a.conditions.indices),
            "condition ordinals must be contiguous from 0")
    try req(a.conditions.allSatisfy { !$0.conditionKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
            "conditionKey must not be blank")
    try req(Set(a.conditions.map(\.conditionKey)).count == a.conditions.count, "conditionKey must be unique")
    for c in a.conditions {
        try req(Int32(exactly: c.ordinal) != nil, "condition ordinal out of Int32 range")
        if let selectedOrdinal = c.selectedAttemptOrdinal {
            try req(selectedOrdinal >= 0 && Int32(exactly: selectedOrdinal) != nil,
                    "selectedAttemptOrdinal must be in 0...Int32.max")
        }
        try fin(c.addedLoadKg, "addedLoadKg"); try req(c.addedLoadKg >= 0, "addedLoadKg must be >= 0")
        try fin(c.totalMassKg, "totalMassKg"); try req(c.totalMassKg > 0, "totalMassKg must be > 0")
        try fin(c.pushOffM, "pushOffM")
        try req(c.pushOffM > FvpDomain.minPushOffM && c.pushOffM <= FvpDomain.maxPushOffM,
                "effective pushOffM must be in (0.05, 0.8]")
        try fin(c.selectedHeightM, "selectedHeightM")
        try req(c.selectedHeightM > 0 && c.selectedHeightM <= FvpDomain.maxJumpHeightM,
                "selectedHeightM must be in (0, 1.2]")
        try req(c.attempts.map(\.ordinal).sorted() == Array(c.attempts.indices),
                "attempt ordinals must be contiguous from 0 per condition")
        for at in c.attempts {
            try req(Int32(exactly: at.ordinal) != nil, "attempt ordinal out of Int32 range")
            try fin(at.heightM, "heightM")
            try req(at.heightM > 0 && at.heightM <= FvpDomain.maxJumpHeightM, "heightM must be in (0, 1.2]")
            try finOpt(at.flightTimeS, "flightTimeS")
            if let ft = at.flightTimeS { try req(ft > 0, "flightTimeS must be > 0") }
            try finOpt(at.sourceFps, "sourceFps")
            if let fps = at.sourceFps { try req(fps > 0, "sourceFps must be > 0") }
        }
    }
}
