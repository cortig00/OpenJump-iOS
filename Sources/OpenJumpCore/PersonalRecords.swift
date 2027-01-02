import Foundation

/// Identity of one record series: a protocol under one exact condition
/// (side for unilateral jumps, exact drop height for drop jumps).
/// Pure Swift port of the Android `PersonalRecordSeries`.
public struct PersonalRecordSeriesKey: Equatable, Hashable, Sendable {
    public let protocolKey: SavedProtocol
    public let side: String?
    public let dropHeightCm: Double?

    public init(protocolKey: SavedProtocol, side: String? = nil, dropHeightCm: Double? = nil) {
        self.protocolKey = protocolKey
        self.side = side
        self.dropHeightCm = dropHeightCm
    }
}

/// One personal record: the best eligible primary metric of a series plus
/// the best value strictly before it in chronological order.
public struct PersonalRecord: Equatable, Sendable {
    public let seriesKey: PersonalRecordSeriesKey
    public let value: Double
    public let metricKey: String
    public let unit: String
    public let measurementID: UUID
    public let date: Date
    public let previousBest: Double?

    public init(
        seriesKey: PersonalRecordSeriesKey,
        value: Double,
        metricKey: String,
        unit: String,
        measurementID: UUID,
        date: Date,
        previousBest: Double?
    ) {
        self.seriesKey = seriesKey
        self.value = value
        self.metricKey = metricKey
        self.unit = unit
        self.measurementID = measurementID
        self.date = date
        self.previousBest = previousBest
    }
}

/// Personal-record calculation over saved measurements. Swift adaptation
/// of the Android candidate-based `calculatePersonalRecords`: eligibility
/// is the same (known protocol, expected primary metric key/unit, finite
/// positive value, side/drop-height conditions), but the input is
/// `[SavedMeasurement]` and the compared metric is
/// `ProtocolPresentation.primaryMetric`. Ordering is chronological
/// (date, then measurement id for determinism) and only a strictly
/// greater value replaces the incumbent, so the earliest occurrence owns
/// an equal best — exactly like Kotlin.
public enum PersonalRecords {
    /// Expected primary (key, unit) per protocol; nil = never a record series.
    static func expectedPrimaryMetric(for protocolKey: SavedProtocol) -> (key: String, unit: String)? {
        switch protocolKey {
        case .cmj, .sj, .abalakov, .unilateral:
            return ("HEIGHT_CM", "CENTIMETER")
        case .dropJump:
            return ("RSI", "METER_PER_SECOND")
        case .horizontal:
            return ("DISTANCE_M", "METER")
        case .asymmetry:
            return nil
        }
    }

    /// The series a measurement can compete in, if any, with its primary
    /// metric. Shared with progress series and bilateral grouping.
    static func eligiblePrimary(
        for measurement: SavedMeasurement
    ) -> (seriesKey: PersonalRecordSeriesKey, metric: SavedMetric)? {
        guard let expected = expectedPrimaryMetric(for: measurement.protocolKey),
              let metric = ProtocolPresentation.primaryMetric(
                  in: measurement.metrics,
                  protocolKey: measurement.protocolKey
              ),
              metric.key.uppercased() == expected.key,
              metric.unit == expected.unit,
              metric.value.isFinite, metric.value > 0.0 else {
            return nil
        }

        let side: String?
        let dropHeightCm: Double?
        switch measurement.protocolKey {
        case .unilateral:
            guard let measuredSide = measurement.side,
                  measuredSide == "LEFT" || measuredSide == "RIGHT" else { return nil }
            side = measuredSide
            dropHeightCm = nil
        case .dropJump:
            guard measurement.side == nil,
                  let drop = measurement.dropHeightCm,
                  drop.isFinite, drop > 0.0 else { return nil }
            side = nil
            dropHeightCm = drop
        default:
            guard measurement.side == nil else { return nil }
            side = nil
            dropHeightCm = nil
        }
        return (
            PersonalRecordSeriesKey(
                protocolKey: measurement.protocolKey,
                side: side,
                dropHeightCm: dropHeightCm
            ),
            metric
        )
    }

    /// Personal records per series. When `athleteID` is given, only that
    /// athlete's measurements compete (unowned rows excluded); with nil,
    /// all measurements compete series-wide.
    public static func calculate(
        measurements: [SavedMeasurement],
        athleteID: UUID? = nil
    ) -> [PersonalRecord] {
        let ordered = measurements
            .filter { athleteID == nil || $0.ownerID == athleteID }
            .sorted {
                if $0.recordedAt != $1.recordedAt { return $0.recordedAt < $1.recordedAt }
                return $0.id.uuidString < $1.id.uuidString
            }

        var winners: [PersonalRecordSeriesKey: PersonalRecord] = [:]
        for measurement in ordered {
            guard let (seriesKey, metric) = eligiblePrimary(for: measurement) else { continue }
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

        return winners.values.sorted {
            let orderA = seriesOrder($0.seriesKey), orderB = seriesOrder($1.seriesKey)
            if orderA.protocolIndex != orderB.protocolIndex {
                return orderA.protocolIndex < orderB.protocolIndex
            }
            if orderA.sideIndex != orderB.sideIndex { return orderA.sideIndex < orderB.sideIndex }
            return orderA.dropHeight < orderB.dropHeight
        }
    }

    private static func seriesOrder(
        _ key: PersonalRecordSeriesKey
    ) -> (protocolIndex: Int, sideIndex: Int, dropHeight: Double) {
        let protocolIndex = SavedProtocol.allCases.firstIndex(of: key.protocolKey) ?? Int.max
        let sideIndex: Int
        switch key.side {
        case "LEFT": sideIndex = 0
        case "RIGHT": sideIndex = 1
        default: sideIndex = -1
        }
        return (protocolIndex, sideIndex, key.dropHeightCm ?? 0.0)
    }
}
