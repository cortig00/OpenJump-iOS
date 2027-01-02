import Foundation

/// Pure Samozino FVP calculator (Slice 8A), ported 1:1 from Kotlin
/// `FvpCalculator.kt`: F = m·g·(h/h_po + 1), V = √(g·h/2), OLS F(V) fit.
/// Kotlin `NaN` results become `nil`. Blocking errors throw
/// `FvpInputError`; degraded conditions return warnings, never throw.

/// Samozino point from (mass, height, push-off). F → m·g as h → 0.
public func fvpJumpPoint(massKg: Double, heightM: Double, pushOffM: Double) throws -> FvpPointResult {
    _ = try fvpRequireFinite(massKg, "massKg")
    _ = try fvpRequireFinite(heightM, "heightM")
    _ = try fvpRequireFinite(pushOffM, "pushOffM")
    if massKg <= 0 { throw FvpInputError("massKg must be > 0, was \(massKg)") }
    if heightM <= 0 || heightM > FvpDomain.maxJumpHeightM {
        throw FvpInputError("heightM must be in (0, \(FvpDomain.maxJumpHeightM)], was \(heightM)")
    }
    if pushOffM <= FvpDomain.minPushOffM || pushOffM > FvpDomain.maxPushOffM {
        throw FvpInputError("pushOffM must be in (\(FvpDomain.minPushOffM), \(FvpDomain.maxPushOffM)], was \(pushOffM)")
    }
    let force = massKg * FvpDomain.gravity * (heightM / pushOffM + 1.0)
    let velocity = (FvpDomain.gravity * heightM / 2.0).squareRoot()
    return FvpPointResult(forceN: force, velocityMps: velocity, powerW: force * velocity)
}

/// Exact Samozino et al. (2012) optimal F-V slope magnitude Sfv_opt (N·s/m)
/// maximizing ballistic jump height for given Pmax (W), body mass (kg), and h_po (m).
/// Solves sqrt(pmax_rel) * u^3 - g * u^2 - 2 * pmax_rel / h_po = 0 for u > 0; Sfv_opt = m * u^2.
public func fvpOptimalSlopeNsPerM(pmaxW: Double, bodyMassKg: Double, pushOffM: Double) -> Double? {
    guard pmaxW.isFinite, pmaxW > 0,
          bodyMassKg.isFinite, bodyMassKg > 0,
          pushOffM.isFinite, pushOffM > 0 else { return nil }
    let pmaxRel = pmaxW / bodyMassKg
    let sp = pmaxRel.squareRoot()
    let g = FvpDomain.gravity
    let c = 2.0 * pmaxRel / pushOffM
    var u = max(g / sp, pow(2.0 * sp / pushOffM, 1.0 / 3.0)) + 1.0
    for _ in 0..<40 {
        let f = sp * u * u * u - g * u * u - c
        let df = 3.0 * sp * u * u - 2.0 * g * u
        guard df.isFinite, abs(df) > 1e-15 else { return nil }
        let step = f / df
        u -= step
        if abs(step) <= 1e-13 * max(1.0, abs(u)) { break }
    }
    guard u.isFinite, u > 0 else { return nil }
    let sfvOpt = bodyMassKg * u * u
    return sfvOpt.isFinite && sfvOpt > 0 ? sfvOpt : nil
}

/// OLS fit F(V) = F0 − Sfv·V over already-computed points.
public func fvpFit(points: [FvpConditionPoint], bodyMassKg: Double, sourceFps: Double? = nil) throws -> FvpProfileResult {
    _ = try fvpRequireFinite(bodyMassKg, "bodyMassKg")
    if bodyMassKg <= 0 { throw FvpInputError("bodyMassKg must be > 0, was \(bodyMassKg)") }
    if points.count < FvpDomain.minConditions {
        throw FvpInputError("need at least \(FvpDomain.minConditions) conditions, was \(points.count)")
    }
    let ids = points.map(\.conditionID)
    if ids.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
        throw FvpInputError("conditionId must not be blank")
    }
    if Set(ids).count != ids.count {
        throw FvpInputError("duplicate conditionIds: \(ids)")
    }
    for p in points {
        _ = try fvpRequireFinite(p.totalMassKg, "totalMassKg(\(p.conditionID))")
        _ = try fvpRequireFinite(p.heightM, "heightM(\(p.conditionID))")
        _ = try fvpRequireFinite(p.pushOffM, "pushOffM(\(p.conditionID))")
        _ = try fvpRequireFinite(p.forceN, "forceN(\(p.conditionID))")
        _ = try fvpRequireFinite(p.velocityMps, "velocityMps(\(p.conditionID))")
        _ = try fvpRequireFinite(p.powerW, "powerW(\(p.conditionID))")
        if p.totalMassKg <= 0 { throw FvpInputError("totalMassKg must be > 0 (\(p.conditionID))") }
        if p.heightM <= 0 || p.heightM > FvpDomain.maxJumpHeightM {
            throw FvpInputError("heightM must be in (0, \(FvpDomain.maxJumpHeightM)] (\(p.conditionID))")
        }
        if p.pushOffM <= FvpDomain.minPushOffM || p.pushOffM > FvpDomain.maxPushOffM {
            throw FvpInputError("pushOffM must be in (\(FvpDomain.minPushOffM), \(FvpDomain.maxPushOffM)] (\(p.conditionID))")
        }
        if p.forceN <= 0 || p.velocityMps <= 0 || p.powerW <= 0 {
            throw FvpInputError("force, velocity and power must be > 0 (\(p.conditionID))")
        }
    }
    if let sourceFps {
        _ = try fvpRequireFinite(sourceFps, "sourceFps")
        if sourceFps <= 0 { throw FvpInputError("sourceFps must be > 0, was \(sourceFps)") }
    }

    let n = points.count
    let meanV = points.reduce(0.0) { $0 + $1.velocityMps } / Double(n)
    let meanF = points.reduce(0.0) { $0 + $1.forceN } / Double(n)
    var sxx = 0.0
    var sxy = 0.0
    for p in points {
        let dv = p.velocityMps - meanV
        sxx += dv * dv
        sxy += dv * (p.forceN - meanF)
    }
    if !sxx.isFinite || sxx == 0 || !sxy.isFinite || !meanV.isFinite || !meanF.isFinite {
        throw FvpInputError("all measured velocities are identical or regression overflowed: slope undefined")
    }
    let slope = sxy / sxx
    let sfv = -slope
    let f0 = meanF + sfv * meanV
    let f0Rel = f0 / bodyMassKg
    if !slope.isFinite || !sfv.isFinite || !f0.isFinite || !f0Rel.isFinite {
        throw FvpInputError("regression parameters overflowed to non-finite values")
    }

    let rawV0: Double? = (sfv > 0 && f0 > 0) ? f0 / sfv : nil
    let rawPmax: Double? = rawV0.flatMap { $0.isFinite && $0 > 0 ? f0 * $0 / 4.0 : nil }
    let rawPmaxRel: Double? = rawPmax.flatMap { $0.isFinite && $0 > 0 ? $0 / bodyMassKg : nil }
    let physical = sfv > 0 && f0 > 0
        && (rawV0.map { $0.isFinite && $0 > 0 } ?? false)
        && (rawPmax.map { $0.isFinite && $0 > 0 } ?? false)
        && (rawPmaxRel.map { $0.isFinite && $0 > 0 } ?? false)
    let v0 = physical ? rawV0 : nil
    let pmax = physical ? rawPmax : nil
    let pmaxRel = physical ? rawPmaxRel : nil

    var sse = 0.0
    var sst = 0.0
    for p in points {
        let predicted = f0 - sfv * p.velocityMps
        let resid = p.forceN - predicted
        sse += resid * resid
        let dev = p.forceN - meanF
        sst += dev * dev
    }
    let r2: Double? = (!sst.isFinite || sst == 0 || !sse.isFinite)
        ? nil
        : min(1.0, max(0.0, 1.0 - sse / sst))

    let vMin = points.map(\.velocityMps).min() ?? 0
    let vMax = points.map(\.velocityMps).max() ?? 0
    let fMin = points.map(\.forceN).min() ?? 0
    let fMax = points.map(\.forceN).max() ?? 0

    var warnings: [FvpWarning] = []
    if n < FvpDomain.recommendedMinConditions { warnings.append(.fewPoints) }
    if vMax - vMin < FvpDomain.minVelocityRangeMps { warnings.append(.narrowVelocityRange) }
    if let r2, r2 < FvpDomain.minR2 { warnings.append(.lowR2) }
    if !physical { warnings.append(.nonPhysical) }
    if physical, vMax > 0, fMax > 0,
       let v0, (v0 / vMax > FvpDomain.maxExtrapolationFactor || f0 / fMax > FvpDomain.maxExtrapolationFactor) {
        warnings.append(.highExtrapolation)
    }
    if let sourceFps, sourceFps < FvpDomain.fpsBlockThreshold { warnings.append(.fps30Blocked) }

    // Exact Samozino et al. (2012) optimal slope for the fitted Pmax, body
    // mass, and mean push-off distance h_po; imbalance relative to it.
    var sfvOpt: Double?
    var imbalance: Double?
    if physical, sfv > 0, let pmax {
        let meanPushOff = points.reduce(0.0) { $0 + $1.pushOffM } / Double(points.count)
        if let candidate = fvpOptimalSlopeNsPerM(pmaxW: pmax, bodyMassKg: bodyMassKg, pushOffM: meanPushOff) {
            sfvOpt = candidate
            imbalance = (sfv - candidate) / candidate * 100.0
        }
    }

    return FvpProfileResult(
        f0N: f0, slopeFv: slope, sfvNsPerM: sfv,
        v0Mps: v0, pmaxW: pmax, r2: r2, n: n,
        vMinMps: vMin, vMaxMps: vMax, fMinN: fMin, fMaxN: fMax,
        f0RelNPerKg: f0Rel.isFinite ? f0Rel : nil,
        pmaxRelWPerKg: pmaxRel,
        warnings: warnings,
        sfvOptNsPerM: sfvOpt, fvImbalancePercent: imbalance
    )
}

/// Evaluates condition inputs (points + fit). Mirrors Kotlin `evaluate`
/// defaults: id "poc-direct", protocol SJ.
public func fvpEvaluate(
    conditions: [FvpConditionInput], bodyMassKg: Double, sourceFps: Double? = nil
) throws -> FvpEvaluationResult {
    let points = try conditions.map { try $0.toPoint() }
    let profile = try fvpFit(points: points, bodyMassKg: bodyMassKg, sourceFps: sourceFps)
    return FvpEvaluationResult(
        evaluationID: "poc-direct", fvpProtocol: .sj,
        algorithmVersion: FvpDomain.algorithmVersion, points: points, profile: profile
    )
}

/// Evaluates pre-computed points with explicit traceability.
public func fvpEvaluate(
    evaluationID: String, fvpProtocol: FvpProtocol, bodyMassKg: Double,
    points: [FvpConditionPoint], sourceFps: Double? = nil
) throws -> FvpEvaluationResult {
    if evaluationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        throw FvpInputError("evaluation id must not be blank")
    }
    let profile = try fvpFit(points: points, bodyMassKg: bodyMassKg, sourceFps: sourceFps)
    return FvpEvaluationResult(
        evaluationID: evaluationID, fvpProtocol: fvpProtocol,
        algorithmVersion: FvpDomain.algorithmVersion, points: points, profile: profile
    )
}
