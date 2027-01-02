import Foundation

/// Variability statistics of a homogeneous, already-eligible series.
///
/// Swift adaptation of the Android `SeriesVariability` data class with the
/// extra fields the Slice 3 spec requires (mean, population SD, min/max).
/// Numerics mirror Kotlin exactly (see `SeriesVariabilityCalculator`):
/// exact power-of-two scaling, Neumaier-compensated sums, corrected
/// two-pass form, CV formed in the scaled domain — so a raw SD that
/// overflows reports `nil` while a representable CV still survives.
/// Divergence from Kotlin, per the closed Slice 3 spec: a non-positive
/// mean fails closed with `nil` overall instead of keeping the SD with a
/// `nil` CV (our callers only feed positive metric series, where both
/// readings agree).
public struct SeriesVariability: Equatable, Sendable {
    public let mean: Double
    /// Unbiased (n−1) sample standard deviation; nil only when not
    /// representable in Double. Never negative or non-finite; a constant
    /// series yields exactly +0.0.
    public let sampleStandardDeviation: Double?
    /// Population (n) standard deviation; nil only when not representable.
    public let populationStandardDeviation: Double?
    /// `100 * sampleSD / mean`, formed in the scaled domain.
    public let coefficientOfVariationPercent: Double?
    public let minimum: Double
    public let maximum: Double
    public let count: Int

    public init(
        mean: Double,
        sampleStandardDeviation: Double?,
        populationStandardDeviation: Double?,
        coefficientOfVariationPercent: Double?,
        minimum: Double,
        maximum: Double,
        count: Int
    ) {
        self.mean = mean
        self.sampleStandardDeviation = sampleStandardDeviation
        self.populationStandardDeviation = populationStandardDeviation
        self.coefficientOfVariationPercent = coefficientOfVariationPercent
        self.minimum = minimum
        self.maximum = maximum
        self.count = count
    }
}

/// Computes mean / sample+population SD / CV over finite values.
public enum SeriesVariabilityCalculator {
    /// Fails closed (`nil`) with fewer than two values, any non-finite
    /// input, a non-representable/non-positive mean, or when neither SD
    /// nor CV is representable.
    public static func compute(values: [Double]) -> SeriesVariability? {
        guard values.count >= 2 else { return nil }
        var maxAbs = 0.0
        var minimum = Double.infinity
        var maximum = -Double.infinity
        for value in values {
            guard value.isFinite else { return nil }
            maxAbs = max(maxAbs, abs(value))
            minimum = min(minimum, value)
            maximum = max(maximum, value)
        }
        // All-zero series: mean 0 fails closed under the Slice 3 contract.
        guard maxAbs > 0 else { return nil }

        // Exact power-of-two scaling: scaling by 2^-exponent only touches
        // the exponent, so relative structure survives (overflow-safe
        // squares); unscaling multiplies back by the exact power of two.
        let scaleExponent = Int32(maxAbs.exponent)
        let scaled = values.map { scalbn($0, -scaleExponent) }

        // Constant series are exact by construction (+0.0 statistics).
        if scaled.allSatisfy({ $0 == scaled[0] }) {
            let mean = scalbn(scaled[0], scaleExponent)
            guard mean.isFinite, mean > 0.0 else { return nil }
            return SeriesVariability(
                mean: mean,
                sampleStandardDeviation: 0.0,
                populationStandardDeviation: 0.0,
                coefficientOfVariationPercent: 0.0,
                minimum: minimum,
                maximum: maximum,
                count: values.count
            )
        }

        let meanScaled = compensatedSum(scaled) / Double(values.count)
        guard meanScaled.isFinite else { return nil }
        let mean = scalbn(meanScaled, scaleExponent)
        guard mean.isFinite, mean > 0.0 else { return nil }

        var deviationSum = 0.0
        var deviationCompensation = 0.0
        var squaredSum = 0.0
        var squaredCompensation = 0.0
        for value in scaled {
            let deviation = value - meanScaled
            let nextDeviation = deviationSum + deviation
            deviationCompensation += abs(deviationSum) >= abs(deviation)
                ? (deviationSum - nextDeviation) + deviation
                : (deviation - nextDeviation) + deviationSum
            deviationSum = nextDeviation
            let square = deviation * deviation
            let nextSquare = squaredSum + square
            squaredCompensation += abs(squaredSum) >= abs(square)
                ? (squaredSum - nextSquare) + square
                : (square - nextSquare) + squaredSum
            squaredSum = nextSquare
        }
        let totalDeviations = deviationSum + deviationCompensation
        // Corrected two-pass form: removes the error the approximate mean
        // would otherwise add (keeps adjacent-double variance exact).
        let corrected = (squaredSum + squaredCompensation)
            - (totalDeviations * totalDeviations) / Double(values.count)
        let sampleVariance = corrected > 0.0 ? corrected / Double(values.count - 1) : 0.0
        let populationVariance = corrected > 0.0 ? corrected / Double(values.count) : 0.0
        let scaledSampleSD = sqrt(sampleVariance)
        let scaledPopulationSD = sqrt(populationVariance)
        guard scaledSampleSD.isFinite, scaledPopulationSD.isFinite else { return nil }

        // Raw SDs that overflow are reported unavailable; the CV is still
        // formed in scaled space (100 * rawSD could overflow while the
        // ratio itself is representable).
        let sampleSD = scalbn(scaledSampleSD, scaleExponent)
        let populationSD = scalbn(scaledPopulationSD, scaleExponent)
        let coefficient = meanScaled > 0.0
            ? (100.0 * (scaledSampleSD / meanScaled)).nonZeroFiniteOrNil
            : nil
        let sampleValue = sampleSD.isFinite ? sampleSD : nil
        let populationValue = populationSD.isFinite ? populationSD : nil
        guard sampleValue != nil || populationValue != nil || coefficient != nil else { return nil }

        return SeriesVariability(
            mean: mean,
            sampleStandardDeviation: sampleValue,
            populationStandardDeviation: populationValue,
            coefficientOfVariationPercent: coefficient,
            minimum: minimum,
            maximum: maximum,
            count: values.count
        )
    }

    /// Neumaier-compensated sum: keeps the residual of cancellations such
    /// as `1.0 + (-1.0) + 1e-20`.
    private static func compensatedSum(_ values: [Double]) -> Double {
        var sum = 0.0
        var compensation = 0.0
        for value in values {
            let next = sum + value
            compensation += abs(sum) >= abs(value)
                ? (sum - next) + value
                : (value - next) + sum
            sum = next
        }
        return sum + compensation
    }
}

private extension Double {
    var nonZeroFiniteOrNil: Double? {
        isFinite && self >= 0.0 ? self : nil
    }
}
