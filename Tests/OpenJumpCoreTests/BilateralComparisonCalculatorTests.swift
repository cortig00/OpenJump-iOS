import XCTest
@testable import OpenJumpCore

/// Port of `BilateralComparisonCalculatorTest.kt` adapted to the closed-spec
/// Swift API, which aggregates plain value arrays per side (the Kotlin
/// snapshot/comparison object graph is not part of this slice).
final class BilateralComparisonCalculatorTests: XCTestCase {

    func testBestAndMeanUseEachSideAndAsymmetry() throws {
        let left = [20.0, 30.0, 25.0]
        let right = [10.0, 20.0, 15.0]

        let best = try BilateralComparisonCalculator.summarize(
            leftValues: left, rightValues: right, aggregation: .best
        )
        XCTAssertEqual(best.aggregation, .best)
        XCTAssertEqual(best.leftValue, 30.0, accuracy: 0.0)
        XCTAssertEqual(best.rightValue, 20.0, accuracy: 0.0)
        XCTAssertEqual(best.asymmetryPercent, 33.3333, accuracy: 0.001)
        XCTAssertEqual(best.higherSide, .left)

        let mean = try BilateralComparisonCalculator.mean(leftValues: left, rightValues: right)
        XCTAssertEqual(mean.aggregation, .mean)
        XCTAssertEqual(mean.leftValue, 25.0, accuracy: 0.0)
        XCTAssertEqual(mean.rightValue, 15.0, accuracy: 0.0)
        XCTAssertEqual(mean.asymmetryPercent, 40.0, accuracy: 1e-9)
        XCTAssertEqual(mean.higherSide, .left)

        let rightWins = try BilateralComparisonCalculator.best(leftValues: [10.0], rightValues: [20.0])
        XCTAssertEqual(rightWins.higherSide, .right)
        XCTAssertEqual(rightWins.asymmetryPercent, 50.0, accuracy: 1e-9)
    }

    func testEqualSidesHaveNoWinnerAndZeroAsymmetry() throws {
        let result = try BilateralComparisonCalculator.best(leftValues: [24.0], rightValues: [24.0])
        XCTAssertEqual(result.asymmetryPercent, 0.0, accuracy: 0.0)
        XCTAssertNil(result.higherSide)
    }

    func testFormulaRejectsNonPositiveAndNonFiniteValues() throws {
        for (left, right) in [(0.0, 10.0), (10.0, 0.0), (-5.0, 10.0), (Double.nan, 10.0), (10.0, Double.infinity)] {
            XCTAssertThrowsError(
                try BilateralComparisonCalculator.asymmetryPercentage(left: left, right: right)
            ) { error in
                XCTAssertTrue(error is InvalidBilateralComparison)
            }
        }
        XCTAssertEqual(
            try BilateralComparisonCalculator.asymmetryPercentage(left: 30.0, right: 20.0),
            33.33333333333333, accuracy: 1e-9
        )
    }

    func testSummarizeRejectsEmptyAndInvalidValuesFailClosed() {
        XCTAssertThrowsError(try BilateralComparisonCalculator.best(leftValues: [], rightValues: [10.0]))
        XCTAssertThrowsError(try BilateralComparisonCalculator.best(leftValues: [10.0], rightValues: []))
        XCTAssertThrowsError(try BilateralComparisonCalculator.mean(leftValues: [20.0, 0.0], rightValues: [10.0]))
        XCTAssertThrowsError(try BilateralComparisonCalculator.best(leftValues: [20.0], rightValues: [-1.0]))
        XCTAssertThrowsError(try BilateralComparisonCalculator.best(leftValues: [Double.nan], rightValues: [10.0]))
        // The mean itself overflows to a non-finite aggregate.
        XCTAssertThrowsError(
            try BilateralComparisonCalculator.mean(leftValues: [1e308, 1e308], rightValues: [10.0])
        )
    }

    func testSpecEnumRawValues() {
        XCTAssertEqual(MeasurementSide.left.rawValue, "LEFT")
        XCTAssertEqual(MeasurementSide.right.rawValue, "RIGHT")
        XCTAssertEqual(MeasurementSide.allCases, [.left, .right])
        XCTAssertEqual(BilateralAggregation.best.rawValue, "BEST")
        XCTAssertEqual(BilateralAggregation.mean.rawValue, "MEAN")
        XCTAssertEqual(BilateralAggregation.allCases, [.best, .mean])
    }
}
