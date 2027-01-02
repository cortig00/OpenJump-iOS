import Foundation

/// Side of a unilateral measurement. Pure Swift port of the Android
/// `MeasurementSide` values used by bilateral comparisons.
public enum MeasurementSide: String, Codable, CaseIterable, Sendable {
    case left = "LEFT"
    case right = "RIGHT"
}

/// The two derived ways a completed bilateral comparison can be presented.
public enum BilateralAggregation: String, Codable, CaseIterable, Sendable {
    case best = "BEST"
    case mean = "MEAN"
}

/// Aggregated outcome for one bilateral comparison. Pure Swift port of the
/// Android `BilateralSummary` (minus its centimetre unit, which the Swift
/// core does not carry on metric values).
public struct BilateralSummary: Equatable, Sendable {
    public let aggregation: BilateralAggregation
    public let leftValue: Double
    public let rightValue: Double
    public let asymmetryPercent: Double
    public let higherSide: MeasurementSide?

    public init(
        aggregation: BilateralAggregation,
        leftValue: Double,
        rightValue: Double,
        asymmetryPercent: Double,
        higherSide: MeasurementSide?
    ) {
        self.aggregation = aggregation
        self.leftValue = leftValue
        self.rightValue = rightValue
        self.asymmetryPercent = asymmetryPercent
        self.higherSide = higherSide
    }
}

/// Fail-closed bilateral comparison error (Kotlin `InvalidComparison`).
public struct InvalidBilateralComparison: Error, Equatable, CustomStringConvertible, Sendable {
    public let message: String
    public var description: String { message }

    public init(_ message: String) {
        self.message = message
    }
}

/// Pure aggregation for a completed bilateral set. No persistence or UI
/// concerns belong here. Pure Swift port of
/// `com.openjump.app.math.BilateralComparisonCalculator`: every invalid
/// input (empty side, non-finite or non-positive value, non-finite or
/// non-positive aggregate) throws instead of producing a summary.
public enum BilateralComparisonCalculator {

    public static func asymmetryPercentage(left: Double, right: Double) throws -> Double {
        guard left.isFinite, right.isFinite, left > 0.0, right > 0.0 else {
            throw InvalidBilateralComparison("Los valores deben ser finitos y mayores que cero.")
        }
        return abs(left - right) / max(left, right) * 100.0
    }

    public static func summarize(
        leftValues: [Double],
        rightValues: [Double],
        aggregation: BilateralAggregation
    ) throws -> BilateralSummary {
        let left = try aggregate(leftValues, aggregation: aggregation)
        let right = try aggregate(rightValues, aggregation: aggregation)
        let denominator = max(left, right)
        guard denominator.isFinite, denominator > 0.0 else {
            throw InvalidBilateralComparison("El denominador de asimetría debe ser mayor que cero.")
        }
        return BilateralSummary(
            aggregation: aggregation,
            leftValue: left,
            rightValue: right,
            asymmetryPercent: try asymmetryPercentage(left: left, right: right),
            higherSide: left > right ? .left : (right > left ? .right : nil)
        )
    }

    public static func best(leftValues: [Double], rightValues: [Double]) throws -> BilateralSummary {
        try summarize(leftValues: leftValues, rightValues: rightValues, aggregation: .best)
    }

    public static func mean(leftValues: [Double], rightValues: [Double]) throws -> BilateralSummary {
        try summarize(leftValues: leftValues, rightValues: rightValues, aggregation: .mean)
    }

    private static func aggregate(_ values: [Double], aggregation: BilateralAggregation) throws -> Double {
        guard !values.isEmpty else {
            throw InvalidBilateralComparison("Faltan intentos de una pierna.")
        }
        guard values.allSatisfy({ $0.isFinite && $0 > 0.0 }) else {
            throw InvalidBilateralComparison("Los valores deben ser finitos y mayores que cero.")
        }
        let result: Double
        switch aggregation {
        case .best:
            result = values.max() ?? 0.0
        case .mean:
            result = values.reduce(0.0, +) / Double(values.count)
        }
        guard result.isFinite, result > 0.0 else {
            throw InvalidBilateralComparison("La métrica agregada no es válida.")
        }
        return result
    }
}
