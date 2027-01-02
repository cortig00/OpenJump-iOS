import XCTest
@testable import OpenJumpCore

/// Port of `SeriesVariabilityTest.kt` with the Slice 3 spec adaptation:
/// mean/min/max and population SD are exposed, and a non-positive mean
/// fails closed with `nil` (Kotlin keeps the SD with a nil CV there —
/// divergence documented in `SeriesVariability.swift`).
final class SeriesVariabilityTests: XCTestCase {
    private func assertPositiveZero(_ value: Double?) {
        guard let value else { return XCTFail("expected +0.0, got nil") }
        XCTAssertEqual(value.bitPattern, 0, "expected +0.0 bits")
    }

    func testTwoValuesUseSampleDeviationAndCoefficient() throws {
        let optionalVariability = SeriesVariabilityCalculator.compute(values: [1.0, 3.0])
        let variability = try XCTUnwrap(optionalVariability)
        XCTAssertEqual(variability.mean, 2.0, accuracy: 1e-15)
        XCTAssertEqual(variability.sampleStandardDeviation ?? .nan, 1.4142135623730951, accuracy: 1e-15)
        XCTAssertEqual(variability.populationStandardDeviation ?? .nan, 1.0, accuracy: 1e-15)
        XCTAssertEqual(variability.coefficientOfVariationPercent ?? .nan, 70.71067811865476, accuracy: 1e-13)
        XCTAssertEqual(variability.minimum, 1.0)
        XCTAssertEqual(variability.maximum, 3.0)
        XCTAssertEqual(variability.count, 2)
    }

    func testHandDerivedEightValueSeries() throws {
        let variability = try XCTUnwrap(
            SeriesVariabilityCalculator.compute(values: [2.0, 4.0, 4.0, 4.0, 5.0, 5.0, 7.0, 9.0])
        )
        XCTAssertEqual(variability.mean, 5.0, accuracy: 1e-15)
        XCTAssertEqual(variability.sampleStandardDeviation ?? .nan, 2.1380899352993947, accuracy: 1e-14)
        XCTAssertEqual(variability.populationStandardDeviation ?? .nan, 2.0, accuracy: 1e-15)
        XCTAssertEqual(variability.coefficientOfVariationPercent ?? .nan, 42.7617987059879, accuracy: 1e-12)
    }

    func testAdjacentDoublesKeepTrueVariance() throws {
        let high = 1.0.nextUp
        let expected = abs(high - 1.0) / sqrt(2.0)
        let variability = try XCTUnwrap(SeriesVariabilityCalculator.compute(values: [1.0, high]))
        XCTAssertEqual(variability.sampleStandardDeviation ?? .nan, expected, accuracy: expected * 1e-12)
    }

    func testNearlyEqualInputsKeepExactSpread() throws {
        let step = exp2(-52.0)
        let variability = try XCTUnwrap(
            SeriesVariabilityCalculator.compute(values: [1.0, 1.0 + step, 1.0 + 2 * step])
        )
        XCTAssertEqual(variability.sampleStandardDeviation ?? .nan, step, accuracy: step * 1e-12)
        XCTAssertEqual(
            variability.coefficientOfVariationPercent ?? .nan,
            100.0 * step / (1.0 + step),
            accuracy: 1e-18
        )
    }

    func testConstantSeriesAreExactlyPositiveZero() throws {
        let positive = try XCTUnwrap(SeriesVariabilityCalculator.compute(values: [2.5, 2.5, 2.5]))
        assertPositiveZero(positive.sampleStandardDeviation)
        assertPositiveZero(positive.populationStandardDeviation)
        assertPositiveZero(positive.coefficientOfVariationPercent)
        XCTAssertEqual(positive.mean, 2.5, accuracy: 0.0)
    }

    func testNonPositiveMeanFailsClosedPerSlice3Contract() {
        // Kotlin keeps the SD with a nil CV here; the closed Slice 3 spec
        // requires fail-closed nil for mean <= 0.
        XCTAssertNil(SeriesVariabilityCalculator.compute(values: [-2.5, -2.5]))
        XCTAssertNil(SeriesVariabilityCalculator.compute(values: [0.0, 0.0, -0.0]))
        XCTAssertNil(SeriesVariabilityCalculator.compute(values: [-1.0, 1.0]))
        XCTAssertNil(SeriesVariabilityCalculator.compute(values: [-2.0, -4.0]))
    }

    func testFewerThanTwoValuesOrNonFiniteInputFailsClosed() {
        XCTAssertNil(SeriesVariabilityCalculator.compute(values: []))
        XCTAssertNil(SeriesVariabilityCalculator.compute(values: [3.0]))
        XCTAssertNil(SeriesVariabilityCalculator.compute(values: [1.0, .nan]))
        XCTAssertNil(SeriesVariabilityCalculator.compute(values: [.infinity, 2.0]))
        XCTAssertNil(SeriesVariabilityCalculator.compute(values: [1.0, -Double.infinity]))
    }

    func testCancellationResidualSurvivesInsideValidCoefficient() throws {
        let variability = try XCTUnwrap(
            SeriesVariabilityCalculator.compute(values: [1.0, -1.0, 1e-20])
        )
        XCTAssertEqual(variability.sampleStandardDeviation ?? .nan, 1.0, accuracy: 1e-12)
        let expected = 100.0 * 1.0 / (1e-20 / 3.0)
        XCTAssertEqual(
            variability.coefficientOfVariationPercent ?? .nan,
            expected,
            accuracy: expected * 1e-12
        )
    }

    func testHugeValuesKeepRepresentableCoefficientWhenRawSDOverflows() throws {
        let variability = try XCTUnwrap(
            SeriesVariabilityCalculator.compute(values: [-Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude])
        )
        XCTAssertNil(variability.sampleStandardDeviation)
        XCTAssertNotNil(variability.populationStandardDeviation)
        XCTAssertEqual(variability.coefficientOfVariationPercent ?? .nan, 346.4101615137754, accuracy: 1e-9)
    }

    func testCoefficientFormedInScaledDomain() throws {
        let variability = try XCTUnwrap(SeriesVariabilityCalculator.compute(values: [1e307, 2e307]))
        let deviation = try XCTUnwrap(variability.sampleStandardDeviation)
        XCTAssertEqual(deviation, 7.071067811865475e306, accuracy: 1e293)
        XCTAssertTrue((100.0 * deviation).isInfinite)
        XCTAssertEqual(variability.coefficientOfVariationPercent ?? .nan, 47.14045207910317, accuracy: 1e-9)
    }

    func testTinyValuesDoNotUnderflowSquaredDeviations() throws {
        let variability = try XCTUnwrap(SeriesVariabilityCalculator.compute(values: [1e-300, 3e-300]))
        XCTAssertEqual(
            variability.sampleStandardDeviation ?? .nan,
            1.4142135623730951e-300,
            accuracy: 1e-300 * 1e-12
        )
    }

    func testSubnormalValuesStayFiniteWithScalbn() throws {
        let base = scalbn(1.0, -1040)
        XCTAssertTrue(base.isSubnormal)
        let variability = try XCTUnwrap(
            SeriesVariabilityCalculator.compute(values: [base, 2.0 * base, 3.0 * base])
        )
        XCTAssertTrue(variability.mean.isFinite && variability.mean > 0.0)
        XCTAssertEqual(variability.mean, 2.0 * base, accuracy: 0.0)
        let sd = try XCTUnwrap(variability.sampleStandardDeviation)
        XCTAssertTrue(sd.isFinite)
        XCTAssertEqual(sd, base, accuracy: 0.0)
        let cv = try XCTUnwrap(variability.coefficientOfVariationPercent)
        XCTAssertEqual(cv, 50.0, accuracy: 1e-12)
    }

    func testUnrepresentableSeriesFailsClosed() {
        XCTAssertNil(SeriesVariabilityCalculator.compute(
            values: [-Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude]
        ))
    }

    func testScaleInvarianceAndConstantsProperty() throws {
        // Deterministic LCG (no platform RNG dependence).
        var state: UInt64 = 0x1234_5678_9ABC_DEF0
        func nextRandom() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        for _ in 0..<50 {
            let size = 2 + Int(nextRandom() * 24)
            let values = (0..<size).map { _ in 1.0 + nextRandom() * 100.0 }
            let reference = try XCTUnwrap(SeriesVariabilityCalculator.compute(values: values))
            let coefficient = try XCTUnwrap(reference.coefficientOfVariationPercent)
            let referenceDeviation = try XCTUnwrap(reference.sampleStandardDeviation)
            for exponent in [-40, -1, 0, 1, 40] {
                let scaledValues = values.map { $0 * exp2(Double(exponent)) }
                let scaled = try XCTUnwrap(SeriesVariabilityCalculator.compute(values: scaledValues))
                let expectedDeviation = referenceDeviation * exp2(Double(exponent))
                XCTAssertEqual(
                    scaled.sampleStandardDeviation ?? .nan,
                    expectedDeviation,
                    accuracy: abs(expectedDeviation) * 1e-12
                )
                XCTAssertEqual(scaled.coefficientOfVariationPercent ?? .nan, coefficient, accuracy: 0.0)
            }
        }
        for _ in 0..<20 {
            let constant = 0.5 + nextRandom() * 1e6
            let variability = try XCTUnwrap(
                SeriesVariabilityCalculator.compute(values: (0..<5).map { _ in constant })
            )
            assertPositiveZero(variability.sampleStandardDeviation)
            assertPositiveZero(variability.coefficientOfVariationPercent)
        }
    }
}
