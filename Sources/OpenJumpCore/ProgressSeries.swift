import Foundation

/// One plotted point of a progress series: the eligible primary metric of
/// one saved measurement at its recorded date. Swift adaptation of the
/// Android `ProgressPoint` (single-attempt measurements carry no attempt
/// ordinal or bilateral-origin flag).
public struct ProgressPoint: Equatable, Sendable {
    public let measurementID: UUID
    public let date: Date
    public let value: Double

    public init(measurementID: UUID, date: Date, value: Double) {
        self.measurementID = measurementID
        self.date = date
        self.value = value
    }
}

/// One series condition with its latest plotted points, full-series count
/// and all-time personal best. Swift adaptation of `ProgressSeries`.
public struct AthleteProgressSeries: Equatable, Sendable {
    public let seriesKey: PersonalRecordSeriesKey
    /// Latest `pointLimit` eligible points, chronological.
    public let points: [ProgressPoint]
    public let totalCount: Int
    public let personalBest: PersonalRecord

    public init(
        seriesKey: PersonalRecordSeriesKey,
        points: [ProgressPoint],
        totalCount: Int,
        personalBest: PersonalRecord
    ) {
        self.seriesKey = seriesKey
        self.points = points
        self.totalCount = totalCount
        self.personalBest = personalBest
    }
}

/// One calendar day of a progress series (session aggregation).
public struct ProgressDailyPoint: Equatable, Sendable {
    public let dayStart: Date
    public let averageValue: Double
    public let bestValue: Double
    public let count: Int

    public init(dayStart: Date, averageValue: Double, bestValue: Double, count: Int) {
        self.dayStart = dayStart
        self.averageValue = averageValue
        self.bestValue = bestValue
        self.count = count
    }
}

/// Progress-series construction and helpers. Swift adaptation of the
/// Android `buildProgressSeries` / `progressXPositions` /
/// `progressVariability` functions over `[SavedMeasurement]`: same
/// eligibility and chronological tie-breaks as personal records, the
/// plotted window is the latest points, and the all-time personal best
/// is never truncated.
public enum ProgressSeriesBuilder {
    /// Default number of latest points kept for plotting (Kotlin parity).
    public static let defaultPointLimit = 50

    public static func build(
        measurements: [SavedMeasurement],
        athleteID: UUID? = nil,
        pointLimit: Int = defaultPointLimit
    ) -> [AthleteProgressSeries] {
        guard pointLimit > 0, !measurements.isEmpty else { return [] }

        let ordered = measurements
            .filter { athleteID == nil || $0.ownerID == athleteID }
            .sorted {
                if $0.recordedAt != $1.recordedAt { return $0.recordedAt < $1.recordedAt }
                return $0.id.uuidString < $1.id.uuidString
            }

        var grouped: [PersonalRecordSeriesKey: [ProgressPoint]] = [:]
        var winners: [PersonalRecordSeriesKey: PersonalRecord] = [:]
        for measurement in ordered {
            guard let (seriesKey, metric) = PersonalRecords.eligiblePrimary(for: measurement) else {
                continue
            }
            grouped[seriesKey, default: []].append(
                ProgressPoint(measurementID: measurement.id, date: measurement.recordedAt, value: metric.value)
            )
            let previous = winners[seriesKey]
            if previous == nil || metric.value > previous!.value {
                winners[seriesKey] = PersonalRecord(
                    seriesKey: seriesKey,
                    value: metric.value,
                    metricKey: metric.key.uppercased(),
                    unit: metric.unit,
                    measurementID: measurement.id,
                    date: measurement.recordedAt,
                    previousBest: previous?.value
                )
            }
        }

        let sortedWinners = winners.values.sorted {
            let orderA = ($0.seriesKey), orderB = ($1.seriesKey)
            let protocolA = SavedProtocol.allCases.firstIndex(of: orderA.protocolKey) ?? Int.max
            let protocolB = SavedProtocol.allCases.firstIndex(of: orderB.protocolKey) ?? Int.max
            if protocolA != protocolB { return protocolA < protocolB }
            let sideA = sideIndex(orderA.side), sideB = sideIndex(orderB.side)
            if sideA != sideB { return sideA < sideB }
            return (orderA.dropHeightCm ?? 0.0) < (orderB.dropHeightCm ?? 0.0)
        }

        return sortedWinners.compactMap { best in
            guard let chronological = grouped[best.seriesKey] else { return nil }
            let start = max(0, chronological.count - pointLimit)
            return AthleteProgressSeries(
                seriesKey: best.seriesKey,
                points: Array(chronological[start...]),
                totalCount: chronological.count,
                personalBest: best
            )
        }
    }

    /// Variability of exactly the plotted points — deliberately not the
    /// all-time history and never the personal best.
    public static func variability(of series: AthleteProgressSeries) -> SeriesVariability? {
        SeriesVariabilityCalculator.compute(values: series.points.map(\.value))
    }

    /// Per-calendar-day aggregation of the plotted points (mean/best/count
    /// per day, chronological). The calendar is injectable for
    /// deterministic tests across DST boundaries.
    public static func dailyPoints(
        in series: AthleteProgressSeries,
        calendar: Calendar = .current
    ) -> [ProgressDailyPoint] {
        var grouped: [Date: [ProgressPoint]] = [:]
        for point in series.points {
            grouped[calendar.startOfDay(for: point.date), default: []].append(point)
        }
        return grouped.keys.sorted().map { day in
            let points = grouped[day] ?? []
            let total = points.reduce(0.0) { $0 + $1.value }
            return ProgressDailyPoint(
                dayStart: day,
                averageValue: points.isEmpty ? 0.0 : total / Double(points.count),
                bestValue: points.map(\.value).max() ?? 0.0,
                count: points.count
            )
        }
    }

    /// Normalized x positions in [0, 1] without overflowing date spans;
    /// a zero-span (or single-point) series is centered at 0.5.
    public static func xPositions(for dates: [Date]) -> [Double] {
        guard !dates.isEmpty else { return [] }
        let first = dates[0].timeIntervalSinceReferenceDate
        let span = dates[dates.count - 1].timeIntervalSinceReferenceDate - first
        guard span != 0 else { return dates.map { _ in 0.5 } }
        return dates.map { date in
            min(1.0, max(0.0, (date.timeIntervalSinceReferenceDate - first) / span))
        }
    }

    private static func sideIndex(_ side: String?) -> Int {
        switch side {
        case "LEFT": return 0
        case "RIGHT": return 1
        default: return -1
        }
    }
}
