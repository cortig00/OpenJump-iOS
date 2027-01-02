import Foundation

/// Ephemeral "new personal record" feedback derived when a jump measurement
/// is saved. Never persisted: it mirrors the saved record and is shown once in
/// UI until dismissed/overwritten. Only athlete-owned, eligible primary
/// series (`PersonalRecords.eligiblePrimary`) participate.
public struct PersonalRecordFeedback: Equatable, Sendable {
    public let measurementID: UUID
    public let ownerID: UUID
    public let protocolKey: SavedProtocol
    public let side: String?
    public let dropHeightCm: Double?
    public let metricKey: String
    public let unit: String
    public let value: Double
    /// Previous best strictly earlier in the series; nil = first record.
    public let previousBest: Double?
    public let recordedAt: Date

    init(
        measurementID: UUID,
        ownerID: UUID,
        protocolKey: SavedProtocol,
        side: String?,
        dropHeightCm: Double?,
        metricKey: String,
        unit: String,
        value: Double,
        previousBest: Double?,
        recordedAt: Date
    ) {
        self.measurementID = measurementID
        self.ownerID = ownerID
        self.protocolKey = protocolKey
        self.side = side
        self.dropHeightCm = dropHeightCm
        self.metricKey = metricKey
        self.unit = unit
        self.value = value
        self.previousBest = previousBest
        self.recordedAt = recordedAt
    }

    public var isFirstRecord: Bool { previousBest == nil }

    /// Strict improvement over the previous best; nil for a first record or
    /// non-finite inputs (valid saved measurements are finite).
    public var improvement: Double? {
        guard let previousBest, value.isFinite, previousBest.isFinite else { return nil }
        return value - previousBest
    }
}

/// Pure personal-record detection for post-save feedback.
public enum PersonalRecordEvaluator {
    /// Returns feedback iff `measurement` is an athlete-owned eligible primary
    /// performance that strictly exceeds every same-series measurement ordered
    /// before it (date, then UUID string — the same total order used by
    /// `PersonalRecords.calculate`). A first eligible performance is a record;
    /// ties are not. Series follow `PersonalRecords.eligiblePrimary`: protocol,
    /// unilateral side and drop height must match; asymmetry/unknown protocols
    /// never produce records.
    ///
    /// Callers pass the athlete's history (including the just-saved row, which
    /// is skipped by ID). Records are scoped to `measurement.ownerID`; unowned
    /// or other athletes' rows never compete. This derives feedback only; it
    /// does not mutate metrics or recompute scientific values.
    public static func feedback(
        for measurement: SavedMeasurement,
        among measurements: [SavedMeasurement]
    ) -> PersonalRecordFeedback? {
        guard let ownerID = measurement.ownerID,
              let (seriesKey, _) = PersonalRecords.eligiblePrimary(for: measurement) else {
            return nil
        }
        let candidateKey = orderingKey(date: measurement.recordedAt, id: measurement.id)
        var previousBest: Double?
        for other in measurements {
            guard other.id != measurement.id,
                  other.ownerID == ownerID,
                  orderingKey(date: other.recordedAt, id: other.id) < candidateKey,
                  let (otherSeries, otherMetric) = PersonalRecords.eligiblePrimary(for: other),
                  otherSeries == seriesKey,
                  otherMetric.value.isFinite, otherMetric.value > 0 else { continue }
            if previousBest == nil || otherMetric.value > previousBest! {
                previousBest = otherMetric.value
            }
        }
        return feedback(for: measurement, previousBest: previousBest)
    }

    /// Builds feedback from an already-computed previous best for the same
    /// owner/series (e.g. a single SQL aggregate). Requires an athlete-owned,
    /// eligible positive primary metric and a strictly greater value than
    /// `previousBest` when one exists. Series description fields come from the
    /// normalized `PersonalRecords.eligiblePrimary` key, so stray side/drop
    /// fields on a row never leak into banner copy.
    public static func feedback(
        for measurement: SavedMeasurement,
        previousBest: Double?
    ) -> PersonalRecordFeedback? {
        guard let ownerID = measurement.ownerID,
              let (seriesKey, metric) = PersonalRecords.eligiblePrimary(for: measurement),
              metric.value.isFinite, metric.value > 0 else { return nil }
        if let previousBest {
            guard previousBest.isFinite, metric.value > previousBest else { return nil }
        }
        return PersonalRecordFeedback(
            measurementID: measurement.id,
            ownerID: ownerID,
            protocolKey: measurement.protocolKey,
            side: seriesKey.side,
            dropHeightCm: seriesKey.dropHeightCm,
            metricKey: metric.key.uppercased(),
            unit: metric.unit,
            value: metric.value,
            previousBest: previousBest,
            recordedAt: measurement.recordedAt
        )
    }

    private static func orderingKey(date: Date, id: UUID) -> (Date, String) {
        (date, id.uuidString)
    }
}
