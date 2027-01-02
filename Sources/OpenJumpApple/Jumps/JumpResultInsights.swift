import Foundation
import OpenJumpCore

/// Authoritative prior personal-best lookup result from SQLite (untruncated by
/// the short trend-chart history window).
enum JumpPriorBest: Equatable {
    case noPriorRecord
    case value(Double)
}

/// Pure presentation insights derived from a jump's primary metric, the
/// athlete's comparable history, optional ±1-frame sensitivity, and same-day
/// unilateral attempts. Never persisted and never alters measured values.
struct JumpResultInsights: Equatable {
    struct TrendPoint: Equatable, Identifiable {
        let id: String
        let value: Double
        let date: Date
        let isCurrent: Bool
    }

    enum RecordStatus: Equatable {
        case firstRecord
        case newPersonalRecord(delta: Double)
        case tiedRecord(best: Double)
        case nearOrBelowBest(best: Double, deltaFromBest: Double)
    }

    let primaryMetricKey: String
    let primaryUnit: String
    let primaryValue: Double
    let recordStatus: RecordStatus?
    let deltaFromPrevious: Double?
    let recentAverage: Double?
    let recentAverageCount: Int
    let trendPoints: [TrendPoint]
    let bilateralDay: BilateralDayGroup?
    let primaryUncertaintyHalfSpan: Double?

    /// True when a new PR improvement is smaller than or equal to the effect
    /// of moving one marked event by a single frame.
    var isImprovementWithinFrameSensitivity: Bool {
        guard case .newPersonalRecord(let delta) = recordStatus,
              let span = primaryUncertaintyHalfSpan,
              span.isFinite, span > 0 else {
            return false
        }
        return delta <= span + 1e-6
    }

    static func make(
        protocolKey: SavedProtocol,
        side: String? = nil,
        dropHeightCm: Double? = nil,
        metrics: [SavedMetric],
        recordedAt: Date,
        currentMeasurementID: UUID? = nil,
        isDemo: Bool = false,
        athleteHistory: [SavedMeasurement]? = nil,
        authoritativePriorBest: JumpPriorBest? = nil,
        sensitivity: TemporalSensitivityResult? = nil,
        calendar: Calendar = .current
    ) -> JumpResultInsights? {
        guard let primary = ProtocolPresentation.primaryMetric(in: metrics, protocolKey: protocolKey),
              primary.value.isFinite, primary.value > 0 else {
            return nil
        }

        let uncertainty: Double? = sensitivity?.ranges.first {
            $0.key.uppercased() == primary.key.uppercased() && $0.unit == primary.unit
        }.flatMap { range in
            let span = max(range.maximum - range.base, range.base - range.minimum)
            return (span.isFinite && span > 0) ? span : nil
        }

        guard !isDemo, (athleteHistory != nil || authoritativePriorBest != nil) else {
            return JumpResultInsights(
                primaryMetricKey: primary.key,
                primaryUnit: primary.unit,
                primaryValue: primary.value,
                recordStatus: nil,
                deltaFromPrevious: nil,
                recentAverage: nil,
                recentAverageCount: 0,
                trendPoints: [],
                bilateralDay: nil,
                primaryUncertaintyHalfSpan: uncertainty
            )
        }

        let historyRows = athleteHistory ?? []
        let comparable = historyRows.compactMap { row -> (row: SavedMeasurement, value: Double)? in
            guard row.protocolKey == protocolKey else { return nil }
            if protocolKey == .unilateral {
                guard let side, row.side == side else { return nil }
            }
            if protocolKey == .dropJump {
                guard let dropHeightCm, let rowDrop = row.dropHeightCm,
                      dropHeightCm.isFinite, rowDrop.isFinite,
                      abs(rowDrop - dropHeightCm) <= 1e-6 else { return nil }
            }
            guard let rowPrimary = ProtocolPresentation.primaryMetric(in: row.metrics, protocolKey: protocolKey),
                  rowPrimary.key.uppercased() == primary.key.uppercased(),
                  rowPrimary.unit == primary.unit,
                  rowPrimary.value.isFinite, rowPrimary.value > 0 else { return nil }
            return (row, rowPrimary.value)
        }.sorted { lhs, rhs in
            if lhs.row.recordedAt != rhs.row.recordedAt {
                return lhs.row.recordedAt < rhs.row.recordedAt
            }
            return lhs.row.id.uuidString < rhs.row.id.uuidString
        }

        let prior: [(row: SavedMeasurement, value: Double)]
        if let currentMeasurementID {
            prior = comparable.filter { item in
                guard item.row.id != currentMeasurementID else { return false }
                if item.row.recordedAt != recordedAt {
                    return item.row.recordedAt < recordedAt
                }
                return item.row.id.uuidString < currentMeasurementID.uuidString
            }
        } else {
            prior = comparable.filter { $0.row.recordedAt <= recordedAt }
        }

        let resolvedPriorBest: Double?
        if let authoritativePriorBest {
            switch authoritativePriorBest {
            case .noPriorRecord: resolvedPriorBest = nil
            case .value(let value) where value.isFinite && value > 0: resolvedPriorBest = value
            case .value: resolvedPriorBest = nil
            }
        } else {
            resolvedPriorBest = prior.map(\.value).max()
        }

        let recordStatus: RecordStatus
        if let bestPrior = resolvedPriorBest {
            let diff = primary.value - bestPrior
            if diff > 1e-6 {
                recordStatus = .newPersonalRecord(delta: diff)
            } else if abs(diff) <= 1e-6 {
                recordStatus = .tiedRecord(best: bestPrior)
            } else {
                recordStatus = .nearOrBelowBest(best: bestPrior, deltaFromBest: diff)
            }
        } else {
            recordStatus = .firstRecord
        }

        let deltaFromPrevious: Double? = prior.last.map { primary.value - $0.value }
        let recentAverage: Double?
        let recentAverageCount: Int
        if prior.count >= 2 {
            let tail = prior.suffix(5).map(\.value)
            recentAverage = tail.reduce(0.0, +) / Double(tail.count)
            recentAverageCount = tail.count
        } else {
            recentAverage = nil
            recentAverageCount = 0
        }

        let historyForTrend = prior.suffix(7).map { item in
            TrendPoint(id: item.row.id.uuidString, value: item.value, date: item.row.recordedAt, isCurrent: false)
        }
        let currentPoint = TrendPoint(
            id: currentMeasurementID?.uuidString ?? "current",
            value: primary.value,
            date: recordedAt,
            isCurrent: true
        )
        let trendPoints = historyForTrend.isEmpty ? [] : (historyForTrend + [currentPoint])

        let bilateralDay: BilateralDayGroup? = {
            guard protocolKey == .unilateral, !historyRows.isEmpty else { return nil }
            var rows = historyRows
            if currentMeasurementID == nil,
               let side, (side == "LEFT" || side == "RIGHT"),
               let synthetic = try? SavedMeasurement(
                   sessionKey: "preview-\(UUID().uuidString)",
                   ownerID: historyRows.first?.ownerID,
                   protocolKey: .unilateral,
                   side: side,
                   dropHeightCm: nil,
                   recordedAt: recordedAt,
                   notes: nil,
                   metrics: metrics
               ) {
                rows.append(synthetic)
            }
            let dayStart = calendar.startOfDay(for: recordedAt)
            let group = BilateralComparisonGrouper.groups(
                measurements: rows,
                calendar: calendar
            ).first { $0.dayStart == dayStart }
            return group?.isComplete == true ? group : nil
        }()

        return JumpResultInsights(
            primaryMetricKey: primary.key,
            primaryUnit: primary.unit,
            primaryValue: primary.value,
            recordStatus: recordStatus,
            deltaFromPrevious: deltaFromPrevious,
            recentAverage: recentAverage,
            recentAverageCount: recentAverageCount,
            trendPoints: trendPoints,
            bilateralDay: bilateralDay,
            primaryUncertaintyHalfSpan: uncertainty
        )
    }
}
