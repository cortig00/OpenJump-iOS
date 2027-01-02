import XCTest
@testable import OpenJumpCore

/// Slice 8D: ports of Kotlin `FvpCalculatorTest`, `FvpSelectionTest` and
/// the key `FvpSensitivityEnvelopeTest` cases (synthetic hand-checked
/// values), plus eligibility/reuse and the spec-added Sfv_opt fields.
final class FvpCalculatorTests: XCTestCase {
    private let g = FvpDomain.gravity

    private func perfectLineConditions() throws -> [FvpConditionInput] {
        let hpo = 0.40
        return [1.0, 1.2, 1.5, 1.8].enumerated().map { i, v in
            let h = 2.0 * v * v / g
            let f = 3000.0 - 1000.0 * v
            let m = f / (g * (h / hpo + 1.0))
            return FvpConditionInput(conditionID: "c\(i)", totalMassKg: m, heightM: h, pushOffM: hpo)
        }
    }

    // MARK: jumpPoint

    func testJumpPointHandComputation() throws {
        let r = try fvpJumpPoint(massKg: 80.0, heightM: 0.35, pushOffM: 0.40)
        XCTAssertEqual(r.forceN, 1470.9975, accuracy: 0.01)
        XCTAssertEqual(r.velocityMps, (g * 0.35 / 2.0).squareRoot(), accuracy: 1e-9)
        XCTAssertEqual(r.powerW, 1470.9975 * r.velocityMps, accuracy: 0.05)
    }

    func testJumpPointTinyHeightReturnsBodyWeight() throws {
        let r = try fvpJumpPoint(massKg: 80.0, heightM: 0.001, pushOffM: 0.40)
        XCTAssertEqual(r.forceN, 80.0 * g, accuracy: 80.0 * g * 0.005)
    }

    func testJumpPointInvalidInputsThrow() {
        let cases: [(Double, Double, Double)] = [
            (0, 0.30, 0.40), (-80, 0.30, 0.40), (80, 0, 0.40),
            (80, 1.21, 0.40), (80, 0.30, 0.0), (80, 0.30, 0.05),
            (80, 0.30, 0.81), (.nan, 0.30, 0.40), (80, .infinity, 0.40),
        ]
        for (m, h, p) in cases {
            XCTAssertThrowsError(try fvpJumpPoint(massKg: m, heightM: h, pushOffM: p),
                                 "case m=\(m) h=\(h) p=\(p)") { error in
                XCTAssertTrue(error is FvpInputError)
            }
        }
    }

    // MARK: perfect-line fit

    func testPerfectLineRecoversParameters() throws {
        let points = try perfectLineConditions().map { try $0.toPoint() }
        let p = try fvpFit(points: points, bodyMassKg: 80.0)
        XCTAssertEqual(p.f0N, 3000.0, accuracy: 1e-6)
        XCTAssertEqual(p.sfvNsPerM, 1000.0, accuracy: 1e-6)
        XCTAssertEqual(p.slopeFv, -1000.0, accuracy: 1e-6)
        XCTAssertEqual(p.v0Mps ?? -1, 3.0, accuracy: 1e-9)
        XCTAssertEqual(p.pmaxW ?? -1, 2250.0, accuracy: 1e-6)
        XCTAssertEqual(p.r2 ?? -1, 1.0, accuracy: 1e-9)
        XCTAssertEqual(p.n, 4)
        XCTAssertEqual(p.warnings, [.highExtrapolation])
        // Exact Samozino (2012) optimal slope for Pmax = 2250 W, m = 80 kg, h_po = 0.40 m.
        let expectedOpt = try XCTUnwrap(fvpOptimalSlopeNsPerM(pmaxW: 2250.0, bodyMassKg: 80.0, pushOffM: 0.40))
        XCTAssertEqual(p.sfvOptNsPerM ?? -1, expectedOpt, accuracy: 1e-9)
        XCTAssertEqual(p.fvImbalancePercent ?? 0, (1000.0 - expectedOpt) / expectedOpt * 100.0, accuracy: 1e-6)
        // Verify optimality equation: sqrt(pmax_rel)*u^3 - g*u^2 - 2*pmax_rel/h_po == 0 where u = sqrt(Sfv_opt / m)
        let pmaxRel = 2250.0 / 80.0
        let u = (expectedOpt / 80.0).squareRoot()
        let residual = pmaxRel.squareRoot() * u * u * u - g * u * u - 2.0 * pmaxRel / 0.40
        XCTAssertEqual(residual, 0.0, accuracy: 1e-9)
    }

    func testSamozinoOptimalSlopeIsInvariantAcrossLoadedSubsets() throws {
        let allConditions = try perfectLineConditions()
        let fullProfile = try fvpFit(points: allConditions.map { try $0.toPoint() }, bodyMassKg: 80.0)
        // Heavy/loaded subset omits the lightest condition (c0, v=1.0), yet recovers the same Pmax & Sfv_opt.
        let heavySubset = try Array(allConditions.dropFirst(1)).map { try $0.toPoint() }
        let heavyProfile = try fvpFit(points: heavySubset, bodyMassKg: 80.0)
        XCTAssertEqual(heavyProfile.sfvOptNsPerM ?? -1, fullProfile.sfvOptNsPerM ?? -2, accuracy: 1e-6)
        XCTAssertEqual(heavyProfile.fvImbalancePercent ?? 999, fullProfile.fvImbalancePercent ?? -999, accuracy: 1e-5)
        // Invalid inputs return nil cleanly.
        XCTAssertNil(fvpOptimalSlopeNsPerM(pmaxW: 0, bodyMassKg: 80, pushOffM: 0.40))
        XCTAssertNil(fvpOptimalSlopeNsPerM(pmaxW: 2000, bodyMassKg: -1, pushOffM: 0.40))
        XCTAssertNil(fvpOptimalSlopeNsPerM(pmaxW: .nan, bodyMassKg: 80, pushOffM: 0.40))
        XCTAssertNil(fvpOptimalSlopeNsPerM(pmaxW: 2000, bodyMassKg: 80, pushOffM: 0))
    }

    func testRelativeFormsNormalizeByBodyMass() throws {
        let points = try perfectLineConditions().map { try $0.toPoint() }
        let p = try fvpFit(points: points, bodyMassKg: 80.0)
        XCTAssertEqual(p.f0RelNPerKg ?? -1, 3000.0 / 80.0, accuracy: 1e-9)
        XCTAssertEqual(p.pmaxRelWPerKg ?? -1, 2250.0 / 80.0, accuracy: 1e-9)
    }

    func testFitBlockingErrors() throws {
        let one = [try FvpConditionInput(conditionID: "c0", totalMassKg: 80, heightM: 0.30, pushOffM: 0.40).toPoint()]
        XCTAssertThrowsError(try fvpFit(points: one, bodyMassKg: 80))
        let dup = try [FvpConditionInput(conditionID: "c0", totalMassKg: 80, heightM: 0.30, pushOffM: 0.40),
                       FvpConditionInput(conditionID: "c0", totalMassKg: 100, heightM: 0.25, pushOffM: 0.40)].map { try $0.toPoint() }
        XCTAssertThrowsError(try fvpFit(points: dup, bodyMassKg: 80))
        var nanPoint = try FvpConditionInput(conditionID: "c1", totalMassKg: 100, heightM: 0.25, pushOffM: 0.40).toPoint()
        nanPoint = FvpConditionPoint(conditionID: nanPoint.conditionID, totalMassKg: nanPoint.totalMassKg,
                                     heightM: nanPoint.heightM, pushOffM: nanPoint.pushOffM,
                                     forceN: .nan, velocityMps: nanPoint.velocityMps, powerW: nanPoint.powerW)
        XCTAssertThrowsError(try fvpFit(points: [one[0], nanPoint], bodyMassKg: 80))
        let perfect = try perfectLineConditions().map { try $0.toPoint() }
        XCTAssertThrowsError(try fvpFit(points: perfect, bodyMassKg: 0))
        let identical = [one[0],
                         FvpConditionPoint(conditionID: "c1", totalMassKg: one[0].totalMassKg, heightM: one[0].heightM,
                                           pushOffM: one[0].pushOffM, forceN: one[0].forceN,
                                           velocityMps: one[0].velocityMps, powerW: one[0].powerW)]
        XCTAssertThrowsError(try fvpFit(points: identical, bodyMassKg: 80))
    }

    func testPositiveSlopeNonPhysicalWarningsAndNilFields() throws {
        let pts = [
            FvpConditionPoint(conditionID: "c0", totalMassKg: 80, heightM: 0.30, pushOffM: 0.40, forceN: 1000, velocityMps: 1.0, powerW: 1000),
            FvpConditionPoint(conditionID: "c1", totalMassKg: 80, heightM: 0.30, pushOffM: 0.40, forceN: 1500, velocityMps: 1.5, powerW: 2250),
        ]
        let p = try fvpFit(points: pts, bodyMassKg: 80)
        XCTAssertTrue(p.warnings.contains(.nonPhysical))
        XCTAssertNil(p.v0Mps)
        XCTAssertNil(p.pmaxW)
        XCTAssertNil(p.sfvOptNsPerM)
        XCTAssertNil(p.fvImbalancePercent)
    }

    func testTwoPointsFewPointsWarningAndLowFpsWarning() throws {
        let two = try perfectLineConditions().prefix(2).map { try $0.toPoint() }
        let p = try fvpFit(points: two, bodyMassKg: 80)
        XCTAssertTrue(p.warnings.contains(.fewPoints))
        XCTAssertEqual(p.f0N, 3000.0, accuracy: 1e-6)
        let all = try perfectLineConditions().map { try $0.toPoint() }
        let lowFps = try fvpFit(points: all, bodyMassKg: 80, sourceFps: 30)
        XCTAssertTrue(lowFps.warnings.contains(.fps30Blocked))
    }

    func testEvaluateDeterministic() throws {
        let conds = try perfectLineConditions()
        let r1 = try fvpEvaluate(conditions: conds, bodyMassKg: 80)
        let r2 = try fvpEvaluate(conditions: conds, bodyMassKg: 80)
        XCTAssertEqual(r1.profile, r2.profile)
        XCTAssertEqual(r1.points, r2.points)
        XCTAssertEqual(r1.evaluationID, "poc-direct")
        XCTAssertEqual(r1.fvpProtocol, .sj)
    }

    // MARK: selection (FvpSelectionTest)

    private func attempt(_ cond: String, _ id: String, _ h: Double,
                         body: Double = 80.0, load: Double = 0.0, hpo: Double = 0.40) -> FvpAttemptInput {
        FvpAttemptInput(conditionID: cond, attemptID: id, bodyMassKg: body,
                        addedLoadKg: load, jumpHeightM: h, pushOffM: hpo)
    }

    func testSelectBestPerCondition() throws {
        let out = try fvpSelectBestPerCondition([
            attempt("load-0", "a1", 0.32), attempt("load-0", "a2", 0.35), attempt("load-0", "a3", 0.30),
            attempt("load-20", "b1", 0.28, load: 20), attempt("load-20", "b2", 0.31, load: 20),
        ])
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0].heightM, 0.35, accuracy: 0)
        XCTAssertEqual(out[0].totalMassKg, 80.0, accuracy: 0)
        XCTAssertEqual(out[1].heightM, 0.31, accuracy: 0)
        XCTAssertEqual(out[1].totalMassKg, 100.0, accuracy: 0)
        let tie = try fvpSelectBestPerCondition([attempt("c", "first", 0.30), attempt("c", "second", 0.30)])
        XCTAssertEqual(tie.count, 1)
        XCTAssertTrue(try fvpSelectBestPerCondition([]).isEmpty)
        let sorted = try fvpSelectBestPerCondition([
            attempt("z-load", "a", 0.20, load: 40), attempt("a-load", "b", 0.35),
        ])
        XCTAssertEqual(sorted.map(\.conditionID), ["a-load", "z-load"])
    }

    func testSelectBestInvalidThrows() {
        XCTAssertThrowsError(try fvpSelectBestPerCondition([attempt("c", "a", 0.30, load: -5)]))
        XCTAssertThrowsError(try fvpSelectBestPerCondition([attempt("c", "a", 0.30, body: 0)]))
        XCTAssertThrowsError(try fvpSelectBestPerCondition([attempt("c", "a", 0.0)]))
        XCTAssertThrowsError(try fvpSelectBestPerCondition([attempt("c", "a", 1.5)]))
        XCTAssertThrowsError(try fvpSelectBestPerCondition([attempt("c", "a", 0.30, hpo: 0.05)]))
        XCTAssertThrowsError(try fvpSelectBestPerCondition([attempt("c", "a", .nan)]))
        XCTAssertThrowsError(try fvpSelectBestPerCondition([attempt("  ", "a", 0.30)]))
    }

    // MARK: sensitivity envelope (hand-checked Kotlin literals)

    private func series2() -> [FvpConditionInput] {
        [FvpConditionInput(conditionID: "c-0", totalMassKg: 80, heightM: 0.30, pushOffM: 0.40),
         FvpConditionInput(conditionID: "c-20", totalMassKg: 100, heightM: 0.20, pushOffM: 0.40)]
    }

    private func flights(_ conditions: [FvpConditionInput]) -> [Double] {
        conditions.map { (8.0 * $0.heightM / g).squareRoot() }
    }

    func testSensitivityInsufficientInputsReturnNil() throws {
        let conds = series2()
        let fl = flights(conds)
        let fps = [240.0, 240.0]
        XCTAssertNil(try fvpSensitivityEnvelope(conditions: [], flightTimesS: [], fpsPerCondition: [], bodyMassKg: 80))
        XCTAssertNil(try fvpSensitivityEnvelope(conditions: Array(conds.prefix(1)), flightTimesS: Array(fl.prefix(1)), fpsPerCondition: Array(fps.prefix(1)), bodyMassKg: 80))
        XCTAssertNil(try fvpSensitivityEnvelope(conditions: conds, flightTimesS: Array(fl.prefix(1)), fpsPerCondition: fps, bodyMassKg: 80))
        XCTAssertNil(try fvpSensitivityEnvelope(conditions: conds, flightTimesS: fl + [0.5], fpsPerCondition: fps, bodyMassKg: 80))
        XCTAssertNil(try fvpSensitivityEnvelope(conditions: conds, flightTimesS: [.nan, fl[1]], fpsPerCondition: fps, bodyMassKg: 80))
        XCTAssertNil(try fvpSensitivityEnvelope(conditions: conds, flightTimesS: [0, fl[1]], fpsPerCondition: fps, bodyMassKg: 80))
        XCTAssertNil(try fvpSensitivityEnvelope(conditions: conds, flightTimesS: fl, fpsPerCondition: [.nan, 240], bodyMassKg: 80))
        XCTAssertNil(try fvpSensitivityEnvelope(conditions: conds, flightTimesS: fl, fpsPerCondition: [0, 240], bodyMassKg: 80))
        XCTAssertNil(try fvpSensitivityEnvelope(conditions: conds, flightTimesS: fl, fpsPerCondition: fps, bodyMassKg: 0))
        XCTAssertNil(try fvpSensitivityEnvelope(conditions: conds, flightTimesS: fl, fpsPerCondition: fps, bodyMassKg: .nan))
    }

    func testSensitivityHandCheckedEnvelope() throws {
        let conds = series2()
        let fl = flights(conds)
        let fps = [240.0, 240.0]
        let band = try XCTUnwrap(fvpSensitivityEnvelope(
            conditions: conds, flightTimesS: fl, fpsPerCondition: fps, bodyMassKg: 80))
        XCTAssertEqual(band.f0NominalN, 1907.343385861, accuracy: 1e-6)
        XCTAssertEqual(band.sfvNominalNsPerM, 440.626434005, accuracy: 1e-6)
        XCTAssertEqual(band.v0NominalMps ?? -1, 4.328708490, accuracy: 1e-6)
        XCTAssertEqual(band.pmaxNominalW ?? -1, 2064.083376999, accuracy: 1e-6)
        XCTAssertEqual(band.f0MinN, 1762.467995822, accuracy: 1e-6)
        XCTAssertEqual(band.f0MaxN, 2084.010081292, accuracy: 1e-6)
        XCTAssertEqual(band.sfvMinNsPerM, 321.175747276, accuracy: 1e-6)
        XCTAssertEqual(band.sfvMaxNsPerM, 586.289255592, accuracy: 1e-6)
        XCTAssertEqual(band.v0MinMps ?? -1, 3.515999969, accuracy: 1e-6)
        XCTAssertEqual(band.v0MaxMps ?? -1, 5.568382512, accuracy: 1e-6)
        XCTAssertEqual(band.pmaxMinW ?? -1, 1799.970485829, accuracy: 1e-6)
        XCTAssertEqual(band.pmaxMaxW ?? -1, 2490.720847869, accuracy: 1e-6)
        XCTAssertEqual(band.r2Nominal ?? -1, 1.0, accuracy: 1e-9)
        XCTAssertEqual(band.r2Min ?? -1, 1.0, accuracy: 1e-9)
        XCTAssertEqual(band.variantsEvaluated, 8)
        XCTAssertEqual(band.variantsSkipped, 0)
        XCTAssertTrue(band.skippedByReason.isEmpty)
        XCTAssertTrue(band.method.hasPrefix("fvp-sensibilidad-temporal-1.0"))
        XCTAssertTrue(band.method.contains("nVariantsEvaluated=8"))
    }

    func testSensitivityNoEvaluableVariantReturnsNil() throws {
        // Extremely low fps: every shifted flight time goes non-positive or
        // out of domain... use tiny flights with fps 1: t-2 < 0 for both.
        let conds = [FvpConditionInput(conditionID: "c0", totalMassKg: 80, heightM: 0.001, pushOffM: 0.40),
                     FvpConditionInput(conditionID: "c1", totalMassKg: 100, heightM: 0.002, pushOffM: 0.40)]
        let fl = flights(conds)
        let band = try fvpSensitivityEnvelope(
            conditions: conds, flightTimesS: fl, fpsPerCondition: [1.0, 1.0], bodyMassKg: 80)
        XCTAssertNil(band)
    }

    // MARK: eligibility & reuse

    private func validSeries() -> FvpSeriesInput {
        let attempt = { (h: Double) in
            FvpAttemptDraft(heightM: h, method: .flightTimeVideo, sourceFps: 240)
        }
        return FvpSeriesInput(
            fvpProtocol: .sj, bodyMassKg: 80, pushOffMode: .common, commonPushOffM: 0.40,
            conditions: [
                FvpConditionDraft(conditionKey: "load-0", addedLoadKg: 0, attempts: [attempt(0.40)]),
                FvpConditionDraft(conditionKey: "load-20", addedLoadKg: 20, attempts: [attempt(0.32)]),
                FvpConditionDraft(conditionKey: "load-40", addedLoadKg: 40, attempts: [attempt(0.26)]),
                FvpConditionDraft(conditionKey: "load-60", addedLoadKg: 60, attempts: [attempt(0.20)]),
            ]
        )
    }

    func testEligibilityValidSeriesIsProfileEligible() {
        let e = fvpCheckSeries(validSeries())
        XCTAssertTrue(e.canCompute)
        XCTAssertTrue(e.profileEligible)
        XCTAssertEqual(e.timingQuality, .allow)
        XCTAssertTrue(e.blocking.isEmpty)
    }

    func testEligibilityBlockingCases() {
        var s = validSeries()
        // Duplicate load.
        s = FvpSeriesInput(fvpProtocol: .sj, bodyMassKg: 80, pushOffMode: .common, commonPushOffM: 0.40,
                           conditions: s.conditions + [FvpConditionDraft(
                            conditionKey: "load-20b", addedLoadKg: 20,
                            attempts: [FvpAttemptDraft(heightM: 0.30, method: .manual, sourceFps: nil)])])
        XCTAssertTrue(fvpCheckSeries(s).blocking.contains(.duplicateLoad))
        // Missing push-off in COMMON.
        let missing = FvpSeriesInput(fvpProtocol: .sj, bodyMassKg: 80, pushOffMode: .common,
                                     commonPushOffM: nil, conditions: validSeries().conditions)
        XCTAssertTrue(fvpCheckSeries(missing).blocking.contains(.missingPushOff))
        // Invalid attempt without exclusion reason.
        let noReason = FvpSeriesInput(
            fvpProtocol: .sj, bodyMassKg: 80, pushOffMode: .common, commonPushOffM: 0.40,
            conditions: validSeries().conditions.map { c in
                FvpConditionDraft(conditionKey: c.conditionKey, addedLoadKg: c.addedLoadKg,
                                  attempts: c.attempts + [FvpAttemptDraft(heightM: 0.30, method: .manual, sourceFps: nil, valid: false)])
            })
        XCTAssertTrue(fvpCheckSeries(noReason).blocking.contains(.exclusionReasonMissing))
        // Two conditions -> diagnostic flag, still computable.
        let two = FvpSeriesInput(fvpProtocol: .cmj, bodyMassKg: 70, pushOffMode: .common, commonPushOffM: 0.35,
                                 conditions: Array(validSeries().conditions.prefix(2)))
        let e2 = fvpCheckSeries(two)
        XCTAssertTrue(e2.canCompute)
        XCTAssertTrue(e2.flags.contains(.diagnosticOnlyTwoConditions))
        XCTAssertFalse(e2.profileEligible)
    }

    func testTimingQualityThresholds() {
        XCTAssertEqual(fvpTimingQuality(sourceFps: nil), .unknown)
        XCTAssertEqual(fvpTimingQuality(sourceFps: 240), .allow)
        XCTAssertEqual(fvpTimingQuality(sourceFps: 120), .allow)
        XCTAssertEqual(fvpTimingQuality(sourceFps: 119), .conditional)
        XCTAssertEqual(fvpTimingQuality(sourceFps: 60), .conditional)
        XCTAssertEqual(fvpTimingQuality(sourceFps: 30), .blocked)
        XCTAssertEqual(fvpTimingQuality(sourceFps: 0), .blocked)
        XCTAssertEqual(fvpTimingQuality(sourceFps: .nan), .blocked)
    }

    func testNeedsThirdAttempt() {
        XCTAssertTrue(fvpNeedsThirdAttempt(firstHeightM: 0.30, secondHeightM: 0.32))
        XCTAssertFalse(fvpNeedsThirdAttempt(firstHeightM: 0.30, secondHeightM: 0.314))
        XCTAssertFalse(fvpNeedsThirdAttempt(firstHeightM: 0.30, secondHeightM: 0.314, thresholdPercent: 5.0))
        XCTAssertFalse(fvpNeedsThirdAttempt(firstHeightM: .nan, secondHeightM: 0.32))
        XCTAssertFalse(fvpNeedsThirdAttempt(firstHeightM: 0, secondHeightM: 0.32))
    }

    func testReuseEligibilityFiltersOwnerProtocolAndHeight() throws {
        let owner = UUID()
        let other = UUID()
        func measurement(_ ownerID: UUID?, _ proto: SavedProtocol, _ cm: Double?) throws -> SavedMeasurement {
            var metrics: [SavedMetric] = []
            metrics.append(try SavedMetric(key: "FLIGHT_TIME_MS", unit: "MILLISECOND", value: 600, ordinal: 0))
            if let cm { metrics.append(try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: cm, ordinal: 1)) }
            return try SavedMeasurement(sessionKey: UUID().uuidString, ownerID: ownerID,
                                         protocolKey: proto, recordedAt: Date(timeIntervalSince1970: 100),
                                         metrics: metrics)
        }
        let good = try measurement(owner, .sj, 35)
        let wrongOwner = try measurement(other, .sj, 35)
        let wrongProto = try measurement(owner, .cmj, 35)
        let noHeight = try measurement(owner, .sj, nil)
        let tooHigh = try measurement(owner, .sj, 130)
        let eligible = FvpReuseEligibility.eligible(
            [good, wrongOwner, wrongProto, noHeight, tooHigh], ownerID: owner, fvpProtocol: .sj)
        XCTAssertEqual(eligible.count, 1)
        XCTAssertEqual(eligible[0].heightM, 0.35, accuracy: 1e-12)
        XCTAssertEqual(eligible[0].flightTimeS ?? -1, 0.6, accuracy: 1e-12)
        XCTAssertEqual(eligible[0].measurement.id, good.id)
    }

    func testQualityStatePrecedence() {
        let base = FvpQualityInput(canCompute: true, conditionCount: 4, profileEligible: true,
                                   timingAllows: true, r2Finite: true, mixedSelectedMethods: false,
                                   warningNames: [])
        XCTAssertEqual(fvpQualityState(base), .profile)
        var highEx = base
        highEx = FvpQualityInput(canCompute: true, conditionCount: 4, profileEligible: true,
                                 timingAllows: true, r2Finite: true, mixedSelectedMethods: false,
                                 warningNames: ["HIGH_EXTRAPOLATION"])
        XCTAssertEqual(fvpQualityState(highEx), .conditional)
        var unknownWarning = base
        unknownWarning = FvpQualityInput(canCompute: true, conditionCount: 4, profileEligible: true,
                                         timingAllows: true, r2Finite: true, mixedSelectedMethods: false,
                                         warningNames: ["SOME_FUTURE_WARNING"])
        XCTAssertEqual(fvpQualityState(unknownWarning), .diagnostic)
    }
}
