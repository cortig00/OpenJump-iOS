import Foundation

/// Temporal sensitivity envelope of the FVP profile (Slice 8A), ported from
/// Kotlin `FvpSensitivity.kt`. Hypothesis ranges only: NOT a confidence
/// interval, NOT measurement uncertainty, NOT a guaranteed worst case.
/// One condition is perturbed at a time (±1/±2 frames of its OWN declared
/// fps); mass and h_po errors are ignored. Kotlin `NaN` ranges become nil.

public let fvpSensitivityMethodVersion = "fvp-sensibilidad-temporal-1.0"

public enum FvpSensitivitySkip: String, CaseIterable, Sendable {
    case nonPositiveShiftedFlightTime = "NON_POSITIVE_SHIFTED_FLIGHT_TIME"
    case heightOutOfEngineDomain = "HEIGHT_OUT_OF_ENGINE_DOMAIN"
    case variantNotEvaluable = "VARIANT_NOT_EVALUABLE"
}

public struct FvpSensitivityBand: Equatable, Sendable {
    public let f0MinN: Double
    public let f0MaxN: Double
    public let sfvMinNsPerM: Double
    public let sfvMaxNsPerM: Double
    public let v0MinMps: Double?
    public let v0MaxMps: Double?
    public let pmaxMinW: Double?
    public let pmaxMaxW: Double?
    public let r2Min: Double?
    public let f0NominalN: Double
    public let sfvNominalNsPerM: Double
    public let v0NominalMps: Double?
    public let pmaxNominalW: Double?
    public let r2Nominal: Double?
    public let variantsEvaluated: Int
    public let variantsSkipped: Int
    /// (reason, count) pairs in enum declaration order; only counts > 0.
    public let skippedByReason: [(FvpSensitivitySkip, Int)]
    public let method: String

    public init(f0MinN: Double, f0MaxN: Double, sfvMinNsPerM: Double, sfvMaxNsPerM: Double,
                v0MinMps: Double?, v0MaxMps: Double?, pmaxMinW: Double?, pmaxMaxW: Double?,
                r2Min: Double?, f0NominalN: Double, sfvNominalNsPerM: Double,
                v0NominalMps: Double?, pmaxNominalW: Double?, r2Nominal: Double?,
                variantsEvaluated: Int, variantsSkipped: Int,
                skippedByReason: [(FvpSensitivitySkip, Int)], method: String) {
        self.f0MinN = f0MinN; self.f0MaxN = f0MaxN
        self.sfvMinNsPerM = sfvMinNsPerM; self.sfvMaxNsPerM = sfvMaxNsPerM
        self.v0MinMps = v0MinMps; self.v0MaxMps = v0MaxMps
        self.pmaxMinW = pmaxMinW; self.pmaxMaxW = pmaxMaxW
        self.r2Min = r2Min
        self.f0NominalN = f0NominalN; self.sfvNominalNsPerM = sfvNominalNsPerM
        self.v0NominalMps = v0NominalMps; self.pmaxNominalW = pmaxNominalW; self.r2Nominal = r2Nominal
        self.variantsEvaluated = variantsEvaluated; self.variantsSkipped = variantsSkipped
        self.skippedByReason = skippedByReason; self.method = method
    }

    public static func == (lhs: FvpSensitivityBand, rhs: FvpSensitivityBand) -> Bool {
        lhs.f0MinN == rhs.f0MinN && lhs.f0MaxN == rhs.f0MaxN
            && lhs.sfvMinNsPerM == rhs.sfvMinNsPerM && lhs.sfvMaxNsPerM == rhs.sfvMaxNsPerM
            && lhs.v0MinMps == rhs.v0MinMps && lhs.v0MaxMps == rhs.v0MaxMps
            && lhs.pmaxMinW == rhs.pmaxMinW && lhs.pmaxMaxW == rhs.pmaxMaxW
            && lhs.r2Min == rhs.r2Min
            && lhs.f0NominalN == rhs.f0NominalN && lhs.sfvNominalNsPerM == rhs.sfvNominalNsPerM
            && lhs.v0NominalMps == rhs.v0NominalMps && lhs.pmaxNominalW == rhs.pmaxNominalW
            && lhs.r2Nominal == rhs.r2Nominal
            && lhs.variantsEvaluated == rhs.variantsEvaluated && lhs.variantsSkipped == rhs.variantsSkipped
            && lhs.skippedByReason.count == rhs.skippedByReason.count
            && zip(lhs.skippedByReason, rhs.skippedByReason).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
            && lhs.method == rhs.method
    }
}

/// Height from total flight time: h = g·t²/8.
func fvpHeightFromFlightTimeM(_ flightTimeS: Double) -> Double {
    FvpDomain.gravity * flightTimeS * flightTimeS / 8.0
}

/// Sensitivity envelope; returns nil when unavailable (insufficient inputs
/// or zero evaluable variants) — nil never means "zero sensitivity".
/// Throws `FvpInputError` only when flight/fps/mass inputs are sufficient
/// but conditions violate the engine contract (Kotlin parity).
public func fvpSensitivityEnvelope(
    conditions: [FvpConditionInput],
    flightTimesS: [Double],
    fpsPerCondition: [Double],
    bodyMassKg: Double
) throws -> FvpSensitivityBand? {
    if conditions.count < FvpDomain.minConditions { return nil }
    if flightTimesS.count != conditions.count || fpsPerCondition.count != conditions.count { return nil }
    if !bodyMassKg.isFinite || bodyMassKg <= 0 { return nil }
    if flightTimesS.contains(where: { !$0.isFinite || $0 <= 0 }) { return nil }
    if fpsPerCondition.contains(where: { !$0.isFinite || $0 <= 0 }) { return nil }

    let nominalPoints = try conditions.map { try $0.toPoint() }
    let nominal = try fvpFit(points: nominalPoints, bodyMassKg: bodyMassKg)

    var f0Values: [Double] = [nominal.f0N]
    var sfvValues: [Double] = [nominal.sfvNsPerM]
    var v0Values: [Double] = []
    var pmaxValues: [Double] = []
    var r2Values: [Double] = []
    if let v = nominal.v0Mps, v.isFinite { v0Values.append(v) }
    if let v = nominal.pmaxW, v.isFinite { pmaxValues.append(v) }
    if let v = nominal.r2, v.isFinite { r2Values.append(v) }

    var skipped: [FvpSensitivitySkip: Int] = [:]
    func skip(_ reason: FvpSensitivitySkip) { skipped[reason, default: 0] += 1 }

    var evaluated = 0
    let frameVariants = [1, -1, 2, -2]
    for index in conditions.indices {
        let base = conditions[index]
        let flightTimeS = flightTimesS[index]
        let fps = fpsPerCondition[index]
        for frames in frameVariants {
            let shiftedS = flightTimeS + Double(frames) / fps
            if !shiftedS.isFinite || shiftedS <= 0 {
                skip(.nonPositiveShiftedFlightTime); continue
            }
            let shiftedHeightM = fvpHeightFromFlightTimeM(shiftedS)
            if shiftedHeightM <= 0 || shiftedHeightM > FvpDomain.maxJumpHeightM {
                skip(.heightOutOfEngineDomain); continue
            }
            var perturbed = nominalPoints
            let perturbedInput = FvpConditionInput(
                conditionID: base.conditionID, totalMassKg: base.totalMassKg,
                heightM: shiftedHeightM, pushOffM: base.pushOffM
            )
            do {
                perturbed[index] = try perturbedInput.toPoint()
            } catch {
                skip(.variantNotEvaluable); continue
            }
            let variant: FvpProfileResult
            do {
                variant = try fvpFit(points: perturbed, bodyMassKg: bodyMassKg)
            } catch is FvpInputError {
                skip(.variantNotEvaluable); continue
            }
            evaluated += 1
            if variant.f0N.isFinite { f0Values.append(variant.f0N) }
            if variant.sfvNsPerM.isFinite { sfvValues.append(variant.sfvNsPerM) }
            if let v = variant.v0Mps, v.isFinite { v0Values.append(v) }
            if let v = variant.pmaxW, v.isFinite { pmaxValues.append(v) }
            if let v = variant.r2, v.isFinite { r2Values.append(v) }
        }
    }

    if evaluated == 0 { return nil }

    func rangeOf(_ values: [Double]) -> (Double?, Double?) {
        guard let lo = values.min(), let hi = values.max() else { return (nil, nil) }
        return (lo, hi)
    }
    let (f0Min, f0Max) = rangeOf(f0Values)
    let (sfvMin, sfvMax) = rangeOf(sfvValues)
    let (v0Min, v0Max) = rangeOf(v0Values)
    let (pmaxMin, pmaxMax) = rangeOf(pmaxValues)
    let r2Min = r2Values.min()
    let variantsSkipped = skipped.values.reduce(0, +)
    let skippedOrdered: [(FvpSensitivitySkip, Int)] = FvpSensitivitySkip.allCases.compactMap { reason in
        skipped[reason].map { (reason, $0) }
    }
    let skippedText = skippedOrdered.map { "\($0.0.rawValue)=\($0.1)" }.joined(separator: ", ")
    let method = "\(fvpSensitivityMethodVersion): HIPOTESIS (NO intervalo de confianza, NO "
        + "incertidumbre de medida, NO cota de peor caso garantizada): por cada condicion se "
        + "desplaza su vuelo total en k en {+1, -1, +2, -2} periodos de SU fps declarada "
        + "(sin fps por defecto), se recalcula h' = GRAVITY * t'^2 / 8 y el punto con jumpPoint "
        + "(misma masa total, mismo h_po), y se reajusta la recta con las demas condiciones "
        + "nominales (una condicion perturbada a la vez). El nominal se incluye siempre en los "
        + "rangos SIEMPRE QUE SEA FINITO (los rangos de V0 y Pmax quedan NaN si el nominal no es "
        + "fisico o si ninguna variante lo fue); las variantes con t' <= 0 o h' fuera de "
        + "(0, \(FvpDomain.maxJumpHeightM)] se descartan y "
        + "se cuentan, nunca se recortan. nCond=\(conditions.count), "
        + "nVariantsAttempted=\(conditions.count * frameVariants.count), "
        + "nVariantsEvaluated=\(evaluated), nVariantsSkipped=\(variantsSkipped), "
        + "descartes=[\(skippedText)]. Limite: perturbar una condicion cada vez ignora el error de "
        + "masa, el error de h_po y la correlacion entre condiciones."

    return FvpSensitivityBand(
        f0MinN: f0Min ?? nominal.f0N, f0MaxN: f0Max ?? nominal.f0N,
        sfvMinNsPerM: sfvMin ?? nominal.sfvNsPerM, sfvMaxNsPerM: sfvMax ?? nominal.sfvNsPerM,
        v0MinMps: v0Min, v0MaxMps: v0Max,
        pmaxMinW: pmaxMin, pmaxMaxW: pmaxMax,
        r2Min: r2Min,
        f0NominalN: nominal.f0N, sfvNominalNsPerM: nominal.sfvNsPerM,
        v0NominalMps: nominal.v0Mps, pmaxNominalW: nominal.pmaxW, r2Nominal: nominal.r2,
        variantsEvaluated: evaluated, variantsSkipped: variantsSkipped,
        skippedByReason: skippedOrdered, method: method
    )
}
