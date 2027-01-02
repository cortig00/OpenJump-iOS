import Foundation

/// One calendar day of unilateral attempts with both sides' eligible
/// primary-metric values (chronological) and their BEST/MEAN bilateral
/// summaries when both sides have at least one valid attempt.
public struct BilateralDayGroup: Equatable, Sendable {
    public let dayStart: Date
    public let metricKey: String
    public let unit: String
    public let leftValues: [Double]
    public let rightValues: [Double]
    public let best: BilateralSummary?
    public let mean: BilateralSummary?

    public init(
        dayStart: Date,
        metricKey: String,
        unit: String,
        leftValues: [Double],
        rightValues: [Double],
        best: BilateralSummary?,
        mean: BilateralSummary?
    ) {
        self.dayStart = dayStart
        self.metricKey = metricKey
        self.unit = unit
        self.leftValues = leftValues
        self.rightValues = rightValues
        self.best = best
        self.mean = mean
    }

    /// True when both sides have attempts and both summaries exist.
    public var isComplete: Bool { best != nil && mean != nil }
}

/// Groups saved unilateral measurements into natural-day bilateral
/// comparisons. Eligibility is exactly the personal-record primary-metric
/// rule (`PersonalRecords.eligiblePrimary`): unilateral protocol, LEFT or
/// RIGHT side, finite positive HEIGHT_CM in centimetres. The calendar is
/// injected so day boundaries (including DST transitions) are testable
/// deterministically; summaries come from `BilateralComparisonCalculator`.
public enum BilateralComparisonGrouper {
    public static func groups(
        measurements: [SavedMeasurement],
        athleteID: UUID? = nil,
        calendar: Calendar = .current
    ) -> [BilateralDayGroup] {
        var byDay: [Date: (left: [Double], right: [Double], metricKey: String, unit: String)] = [:]

        let ordered = measurements
            .filter { athleteID == nil || $0.ownerID == athleteID }
            .filter { $0.protocolKey == .unilateral }
            .sorted {
                if $0.recordedAt != $1.recordedAt { return $0.recordedAt < $1.recordedAt }
                return $0.id.uuidString < $1.id.uuidString
            }

        for measurement in ordered {
            guard let (seriesKey, metric) = PersonalRecords.eligiblePrimary(for: measurement),
                  let side = seriesKey.side else { continue }
            let day = calendar.startOfDay(for: measurement.recordedAt)
            var entry = byDay[day] ?? ([], [], metric.key.uppercased(), metric.unit)
            if side == "LEFT" {
                entry.left.append(metric.value)
            } else {
                entry.right.append(metric.value)
            }
            byDay[day] = entry
        }

        return byDay.keys.sorted().map { day in
            let entry = byDay[day]!
            let best = (try? BilateralComparisonCalculator.best(
                leftValues: entry.left, rightValues: entry.right
            )) ?? nil
            let mean = (try? BilateralComparisonCalculator.mean(
                leftValues: entry.left, rightValues: entry.right
            )) ?? nil
            // `try?` turns a throw into Optional<Optional<...>> flattening:
            // normalize to a plain optional summary (nil when a side is
            // empty or any value fails the calculator's fail-closed rules).
            let bestSummary: BilateralSummary? = entry.left.isEmpty || entry.right.isEmpty ? nil : best
            let meanSummary: BilateralSummary? = entry.left.isEmpty || entry.right.isEmpty ? nil : mean
            return BilateralDayGroup(
                dayStart: day,
                metricKey: entry.metricKey,
                unit: entry.unit,
                leftValues: entry.left,
                rightValues: entry.right,
                best: bestSummary,
                mean: meanSummary
            )
        }
    }

    /// The most recent day with attempts on both sides, if any.
    public static func latestCompleteGroup(
        measurements: [SavedMeasurement],
        athleteID: UUID? = nil,
        calendar: Calendar = .current
    ) -> BilateralDayGroup? {
        groups(measurements: measurements, athleteID: athleteID, calendar: calendar)
            .last { $0.isComplete }
    }
}
