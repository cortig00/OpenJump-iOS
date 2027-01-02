import XCTest
@testable import OpenJumpCore

/// Port of `JumpEstimatesTest.kt` plus the closed-spec cases (CMJ Sayers,
/// Sayers ≤ 0, derived takeoff velocity, Horizontal exclusion, non-finite
/// filtering and ordinal continuation in `enrich`).
final class JumpEstimatesTests: XCTestCase {
    private func metric(_ key: String, _ value: Double, unit: String, ordinal: Int = 0) throws -> SavedMetric {
        try SavedMetric(key: key, unit: unit, value: value, ordinal: ordinal)
    }

    func testJumpResultsAndDetailRoundIdenticallyAfterUnitConversion() throws {
        let locale = Locale(identifier: "es_ES")
        let height = try metric("HEIGHT_CM", 28.637, unit: "CENTIMETER")
        let flight = try metric("FLIGHT_TIME_MS", 483.334, unit: "MILLISECOND")
        let speed = try metric("TAKEOFF_VELOCITY_MPS", 2.371, unit: "METER_PER_SECOND")
        func summary(_ value: SavedMetric, units: UnitProfile = .metric) -> String {
            formattedMetricParts(value, units: units, locale: locale).combined
        }
        XCTAssertEqual(summary(height), "28,64 cm")
        XCTAssertEqual(summary(height, units: .unitedStates), "11,3 in")
        XCTAssertEqual(summary(flight), "483 ms")
        var seconds = UnitProfile.metric
        seconds.timing = .seconds
        XCTAssertEqual(summary(flight, units: seconds), "0,483 s")
        XCTAssertEqual(summary(speed), "2,37 m/s")
        for value in [height, flight, speed] {
            XCTAssertEqual(formattedMetric(value, units: .metric, locale: locale), summary(value))
        }
        XCTAssertEqual(height.value, 28.637)
    }

    func testJumpSensitivityAndSharedValuesUseTheSamePrecision() throws {
        for (height, expected) in [(41.712, "41,71 cm"), (44.13, "44,13 cm"), (46.616, "46,62 cm")] {
            let value = try metric("HEIGHT_CM", height, unit: "cm")
            XCTAssertEqual(formattedMetric(value, units: .metric, locale: Locale(identifier: "es")), expected)
        }
        let custom = try metric("CUSTOM", 44.137, unit: "cm")
        XCTAssertEqual(formattedMetric(custom, units: .metric, locale: Locale(identifier: "en_US")), "44.137 cm")
    }

    func testDisplayedCentimetersAlwaysHaveTwoDigitsAndHorizontalSpeedUsesSelectedUnits() throws {
        let locale = Locale(identifier: "es_ES")
        XCTAssertEqual(formattedShortLength(40, unit: .cm, locale: locale).combined, "40,00 cm")
        XCTAssertEqual(formattedShortLength(42.5, unit: .cm, locale: locale).combined, "42,50 cm")
        let speed = try metric("MEAN_HORIZONTAL_VELOCITY_MPS", 2.942, unit: "METER_PER_SECOND")
        XCTAssertEqual(formattedMetric(speed, units: .metric, locale: locale), "2,94 m/s")
        XCTAssertEqual(formattedMetric(speed, units: .unitedStates, locale: locale), "9,65 ft/s")
    }

    func testWholePowerUsesLocalGroupingEvenForFourDigits() throws {
        let power = try metric("ESTIMATED_PEAK_POWER_SAYERS_W", 2640.8, unit: "WATT")
        XCTAssertEqual(formattedMetric(power, units: .metric, locale: Locale(identifier: "es_ES")), "2.641 W")
        XCTAssertEqual(formattedMetric(power, units: .metric, locale: Locale(identifier: "en_US")), "2,641 W")
    }

    func testFvpDisplayGroupsRoundedForcesWithoutDoubleGrouping() {
        func force(_ value: Double, _ locale: String) -> String {
            formattedMetricParts(value: value, unit: "N", locale: Locale(identifier: locale)).combined
        }
        XCTAssertEqual(force(5738, "es"), "5.738 N")
        XCTAssertEqual(force(5738, "en_US"), "5,738 N")
        XCTAssertEqual(force(999.8, "es_ES"), "1.000 N")
        XCTAssertEqual(force(999.1, "es_ES"), "999 N")
        XCTAssertEqual(force(12345.7, "es_ES"), "12.346 N")
        XCTAssertEqual(force(-1200, "es_ES"), "-1.200 N")
    }

    private func estimatesByKey(_ estimates: [SavedMetric]) -> [String: SavedMetric] {
        Dictionary(uniqueKeysWithValues: estimates.map { ($0.key, $0) })
    }

    func testSJSayersMechanicsAndStatureInCanonicalUnits() throws {
        let estimates = JumpEstimates.calculate(
            protocolKey: .sj,
            metrics: [
                try metric("HEIGHT_CM", 44.13, unit: "CENTIMETER"),
                try metric("TAKEOFF_VELOCITY_MPS", 3.0, unit: "METER_PER_SECOND"),
            ],
            athlete: AthleteAnthropometrics(weightKg: 80.0, heightCm: 180.0)
        )
        let byKey = estimatesByKey(estimates)

        // Canonical order: Sayers pair, energies/momentum, stature relative.
        XCTAssertEqual(estimates.map(\.key), [
            "ESTIMATED_PEAK_POWER_SAYERS_W",
            "ESTIMATED_RELATIVE_PEAK_POWER_SAYERS_W_PER_KG",
            "ESTIMATED_POTENTIAL_ENERGY_J",
            "ESTIMATED_TAKEOFF_KINETIC_ENERGY_J",
            "ESTIMATED_TAKEOFF_MOMENTUM_KG_MPS",
            "RELATIVE_JUMP_HEIGHT_PERCENT",
        ])
        XCTAssertEqual(estimates.map(\.ordinal), Array(0..<6))
        XCTAssertEqual(byKey["ESTIMATED_PEAK_POWER_SAYERS_W"]?.value ?? .nan, 4247.691, accuracy: 1e-6)
        XCTAssertEqual(byKey["ESTIMATED_PEAK_POWER_SAYERS_W"]?.unit, "WATT")
        XCTAssertEqual(
            byKey["ESTIMATED_RELATIVE_PEAK_POWER_SAYERS_W_PER_KG"]?.value ?? .nan,
            53.0961375, accuracy: 1e-6
        )
        XCTAssertEqual(byKey["ESTIMATED_RELATIVE_PEAK_POWER_SAYERS_W_PER_KG"]?.unit, "WATT_PER_KILOGRAM")
        XCTAssertEqual(byKey["ESTIMATED_POTENTIAL_ENERGY_J"]?.value ?? .nan, 346.2139716, accuracy: 1e-6)
        XCTAssertEqual(byKey["ESTIMATED_POTENTIAL_ENERGY_J"]?.unit, "JOULE")
        XCTAssertEqual(byKey["ESTIMATED_TAKEOFF_KINETIC_ENERGY_J"]?.value ?? .nan, 360.0, accuracy: 1e-6)
        XCTAssertEqual(byKey["ESTIMATED_TAKEOFF_MOMENTUM_KG_MPS"]?.value ?? .nan, 240.0, accuracy: 1e-6)
        XCTAssertEqual(byKey["ESTIMATED_TAKEOFF_MOMENTUM_KG_MPS"]?.unit, "KILOGRAM_METER_PER_SECOND")
        XCTAssertEqual(byKey["RELATIVE_JUMP_HEIGHT_PERCENT"]?.value ?? .nan, 24.5166667, accuracy: 1e-6)
        XCTAssertEqual(byKey["RELATIVE_JUMP_HEIGHT_PERCENT"]?.unit, "PERCENT")
    }

    func testCMJAlsoUsesSayers() throws {
        let byKey = estimatesByKey(JumpEstimates.calculate(
            protocolKey: .cmj,
            metrics: [try metric("HEIGHT_CM", 44.13, unit: "CENTIMETER")],
            athlete: AthleteAnthropometrics(weightKg: 80.0)
        ))
        XCTAssertEqual(byKey["ESTIMATED_PEAK_POWER_SAYERS_W"]?.value ?? .nan, 4247.691, accuracy: 1e-6)
        XCTAssertNotNil(byKey["ESTIMATED_RELATIVE_PEAK_POWER_SAYERS_W_PER_KG"])
    }

    func testHorizontalOnlyCalculatesDistanceRelativeToStature() throws {
        let athlete = AthleteAnthropometrics(weightKg: 80.0, heightCm: 180.0)

        let fromMeters = JumpEstimates.calculate(
            protocolKey: .horizontal,
            metrics: [try metric("DISTANCE_M", 2.43, unit: "METER")],
            athlete: athlete
        )
        XCTAssertEqual(fromMeters.map(\.key), ["RELATIVE_HORIZONTAL_DISTANCE_PERCENT"])
        XCTAssertEqual(fromMeters.first?.value ?? .nan, 135.0, accuracy: 1e-9)

        // DISTANCE_CM is the fallback source, converted to metres.
        let fromCentimeters = JumpEstimates.calculate(
            protocolKey: .horizontal,
            metrics: [try metric("DISTANCE_CM", 243.0, unit: "CENTIMETER")],
            athlete: athlete
        )
        XCTAssertEqual(fromCentimeters.map(\.key), ["RELATIVE_HORIZONTAL_DISTANCE_PERCENT"])
        XCTAssertEqual(fromCentimeters.first?.value ?? .nan, 135.0, accuracy: 1e-9)
    }

    func testMissingProfileValuesOmitDependentEstimates() throws {
        let height = try metric("HEIGHT_CM", 40.0, unit: "CENTIMETER")

        let withoutProfile = JumpEstimates.calculate(
            protocolKey: .cmj, metrics: [height], athlete: AthleteAnthropometrics()
        )
        XCTAssertTrue(withoutProfile.isEmpty)

        let statureOnly = JumpEstimates.calculate(
            protocolKey: .cmj,
            metrics: [height],
            athlete: AthleteAnthropometrics(heightCm: 200.0)
        )
        XCTAssertEqual(statureOnly.map(\.key), ["RELATIVE_JUMP_HEIGHT_PERCENT"])
        XCTAssertEqual(statureOnly.first?.value ?? .nan, 20.0, accuracy: 1e-9)
    }

    func testSayersPowerIsLimitedToSJAndCMJ() throws {
        let metrics = [try metric("HEIGHT_CM", 45.0, unit: "CENTIMETER")]
        let athlete = AthleteAnthropometrics(weightKg: 75.0, heightCm: 180.0)

        for protocolKey in [SavedProtocol.abalakov, .unilateral, .dropJump, .horizontal] {
            let estimates = JumpEstimates.calculate(
                protocolKey: protocolKey, metrics: metrics, athlete: athlete
            )
            XCTAssertFalse(
                estimates.contains { $0.key == "ESTIMATED_PEAK_POWER_SAYERS_W" },
                "\(protocolKey) must not publish Sayers power"
            )
            XCTAssertFalse(
                estimates.contains { $0.key == "ESTIMATED_RELATIVE_PEAK_POWER_SAYERS_W_PER_KG" },
                "\(protocolKey) must not publish relative Sayers power"
            )
            XCTAssertTrue(
                estimates.contains { $0.key == "ESTIMATED_POTENTIAL_ENERGY_J" },
                "\(protocolKey) still publishes energies"
            )
        }
    }

    func testNonPositiveSayersPowerIsOmittedButEnergiesRemain() throws {
        // 60.7*10 + 45.3*20 - 2055 = -542 W → both Sayers metrics omitted.
        let byKey = estimatesByKey(JumpEstimates.calculate(
            protocolKey: .cmj,
            metrics: [
                try metric("HEIGHT_CM", 10.0, unit: "CENTIMETER"),
                try metric("TAKEOFF_VELOCITY_MPS", 2.0, unit: "METER_PER_SECOND"),
            ],
            athlete: AthleteAnthropometrics(weightKg: 20.0, heightCm: 180.0)
        ))

        XCTAssertNil(byKey["ESTIMATED_PEAK_POWER_SAYERS_W"])
        XCTAssertNil(byKey["ESTIMATED_RELATIVE_PEAK_POWER_SAYERS_W_PER_KG"])
        XCTAssertEqual(byKey["ESTIMATED_POTENTIAL_ENERGY_J"]?.value ?? .nan, 19.6133, accuracy: 1e-9)
        XCTAssertEqual(byKey["ESTIMATED_TAKEOFF_KINETIC_ENERGY_J"]?.value ?? .nan, 40.0, accuracy: 1e-9)
        XCTAssertEqual(byKey["ESTIMATED_TAKEOFF_MOMENTUM_KG_MPS"]?.value ?? .nan, 40.0, accuracy: 1e-9)
    }

    func testTakeoffVelocityFallsBackToDerivedValue() throws {
        let height = try metric("HEIGHT_CM", 44.13, unit: "CENTIMETER")
        let athlete = AthleteAnthropometrics(weightKg: 80.0)
        let derivedVelocity = (2.0 * JumpMath.gravity * 0.4413).squareRoot()

        for metrics in [
            [height],
            [height, try metric("TAKEOFF_VELOCITY_MPS", 0.0, unit: "METER_PER_SECOND")],
            [height, try metric("TAKEOFF_VELOCITY_MPS", -1.0, unit: "METER_PER_SECOND")],
        ] {
            let byKey = estimatesByKey(JumpEstimates.calculate(
                protocolKey: .sj, metrics: metrics, athlete: athlete
            ))
            XCTAssertEqual(
                byKey["ESTIMATED_TAKEOFF_KINETIC_ENERGY_J"]?.value ?? .nan,
                0.5 * 80.0 * derivedVelocity * derivedVelocity,
                accuracy: 1e-9
            )
            XCTAssertEqual(
                byKey["ESTIMATED_TAKEOFF_MOMENTUM_KG_MPS"]?.value ?? .nan,
                80.0 * derivedVelocity,
                accuracy: 1e-9
            )
        }
    }

    func testNonFiniteOrOverflowingResultsAreFiltered() throws {
        let height = try metric("HEIGHT_CM", 45.0, unit: "CENTIMETER")

        // Non-finite mass: every mass-dependent estimate is omitted, the
        // stature-only estimate survives.
        let infiniteMass = JumpEstimates.calculate(
            protocolKey: .cmj,
            metrics: [height],
            athlete: AthleteAnthropometrics(weightKg: .infinity, heightCm: 180.0)
        )
        XCTAssertEqual(infiniteMass.map(\.key), ["RELATIVE_JUMP_HEIGHT_PERCENT"])

        // Finite but overflowing arithmetic: nothing finite remains.
        let overflowing = JumpEstimates.calculate(
            protocolKey: .cmj,
            metrics: [height],
            athlete: AthleteAnthropometrics(weightKg: 1e308)
        )
        XCTAssertTrue(overflowing.isEmpty)

        // Non-positive / non-finite stature: relative metrics omitted.
        for stature in [0.0, -170.0, Double.nan, Double.infinity] {
            let estimates = JumpEstimates.calculate(
                protocolKey: .cmj,
                metrics: [height],
                athlete: AthleteAnthropometrics(weightKg: 70.0, heightCm: stature)
            )
            XCTAssertFalse(estimates.contains { $0.key == "RELATIVE_JUMP_HEIGHT_PERCENT" })
        }
    }

    func testEnrichContinuesOrdinalsAfterExistingMaximum() throws {
        let base = [
            try metric("HEIGHT_CM", 45.0, unit: "CENTIMETER", ordinal: 5),
            try metric("TAKEOFF_VELOCITY_MPS", 3.0, unit: "METER_PER_SECOND", ordinal: 9),
        ]
        let athlete = AthleteAnthropometrics(weightKg: 75.0, heightCm: 180.0)

        let enriched = JumpEstimates.enrich(protocolKey: .cmj, metrics: base, athlete: athlete)
        XCTAssertEqual(Array(enriched.prefix(2)), base)
        XCTAssertEqual(enriched.suffix(from: 2).map(\.ordinal), [10, 11, 12, 13, 14, 15])

        // Re-enriching replaces previous estimates instead of duplicating.
        let reEnriched = JumpEstimates.enrich(protocolKey: .cmj, metrics: enriched, athlete: athlete)
        XCTAssertEqual(reEnriched, enriched)
    }

    func testStandaloneCalculateStartsOrdinalsAtZero() throws {
        let estimates = JumpEstimates.calculate(
            protocolKey: .sj,
            metrics: [try metric("HEIGHT_CM", 45.0, unit: "CENTIMETER", ordinal: 7)],
            athlete: AthleteAnthropometrics(weightKg: 75.0)
        )
        XCTAssertEqual(estimates.map(\.ordinal), Array(0..<estimates.count))
        XCTAssertFalse(estimates.isEmpty)
    }

    func testAnthropometricsFromAthlete() throws {
        let athlete = try Athlete(name: "Ana", weightKg: 70.0, heightCm: 175.0)
        XCTAssertEqual(
            AthleteAnthropometrics(athlete: athlete),
            AthleteAnthropometrics(weightKg: 70.0, heightCm: 175.0)
        )
        let bare = try Athlete(name: "Bare")
        XCTAssertEqual(AthleteAnthropometrics(athlete: bare), AthleteAnthropometrics())
    }

    func testFormattedEstimateUnitsAreHumanReadable() throws {
        let locale = Locale(identifier: "en_US")
        let units = UnitProfile.metric
        let cases: [(String, String, Double, String)] = [
            ("ESTIMATED_PEAK_POWER_SAYERS_W", "WATT", 3450.0, "W"),
            ("ESTIMATED_RELATIVE_PEAK_POWER_SAYERS_W_PER_KG", "WATT_PER_KILOGRAM", 49.286, "W/kg"),
            ("ESTIMATED_POTENTIAL_ENERGY_J", "JOULE", 240.263, "J"),
            ("ESTIMATED_TAKEOFF_KINETIC_ENERGY_J", "JOULE", 240.263, "J"),
            ("ESTIMATED_TAKEOFF_MOMENTUM_KG_MPS", "KILOGRAM_METER_PER_SECOND", 171.616, "kg·m/s"),
            ("RELATIVE_JUMP_HEIGHT_PERCENT", "PERCENT", 25.0, "%"),
        ]
        for (key, unit, value, expectedUnit) in cases {
            let m = try metric(key, value, unit: unit, ordinal: 0)
            let parts = formattedMetricParts(m, units: units, locale: locale)
            XCTAssertEqual(parts.unitString, expectedUnit, "key=\(key)")
            XCTAssertFalse(formattedMetric(m, units: units, locale: locale).contains(unit) && unit.count > 2)
        }
    }
}
