import Foundation

/// Lightweight encoder projection used by athlete comparison. It mirrors the
/// Android `AthleteEncoderRecord` candidate shape, avoiding the cost of
/// decoding every persisted trace for a comparison.
public struct EncoderComparisonRecord: Equatable, Sendable {
    public let sessionID: UUID
    public let exercise: EncoderExercise
    public let loadKg: Double
    public let bestMcvMps: Double
    public let date: Date

    public init(sessionID: UUID, exercise: EncoderExercise, loadKg: Double,
                bestMcvMps: Double, date: Date) {
        self.sessionID = sessionID
        self.exercise = exercise
        self.loadKg = loadKg
        self.bestMcvMps = bestMcvMps
        self.date = date
    }
}

/// Time window for athlete comparison filtering.
public enum ComparisonPeriod: String, CaseIterable, Identifiable, Sendable {
    case last7Days
    case last30Days
    case last90Days
    case allTime

    public var id: String { rawValue }

    public func dateBounds(now: Date = Date()) -> (from: Date?, before: Date?) {
        switch self {
        case .last7Days: return (now.addingTimeInterval(-7 * 86_400), now.addingTimeInterval(1))
        case .last30Days: return (now.addingTimeInterval(-30 * 86_400), now.addingTimeInterval(1))
        case .last90Days: return (now.addingTimeInterval(-90 * 86_400), now.addingTimeInterval(1))
        case .allTime: return (nil, nil)
        }
    }
}

/// Ranking criterion for athlete comparison rows.
public enum ComparisonSortCriterion: String, CaseIterable, Identifiable, Sendable {
    case best
    case recent
    case average
    case consistency

    public var id: String { rawValue }
}

/// Modality filter applied to comparison series chips.
public enum ComparisonModalityFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case jumps
    case encoder
    case fvp
    case mobility

    public var id: String { rawValue }
}

/// Comparable FVP metrics supported by multi-athlete comparison.
public enum FvpComparisonMetric: String, CaseIterable, Identifiable, Sendable {
    case pmaxW = "PMAX_W"
    case f0N = "F0_N"
    case v0Mps = "V0_MPS"
    case pmaxRelWPerKg = "PMAX_REL"

    public var id: String { rawValue }
}

/// One homogeneous comparison series. Jump series use the same exact
/// condition (protocol, side, drop height, primary unit) as personal records
/// and progress. Encoder series keep exercise and load identity separate.
/// FVP and Mobility series are additive coach comparison series.
public enum ComparisonSeries: Equatable, Hashable, Sendable {
    case jump(protocolKey: SavedProtocol, side: String?, dropHeightCm: Double?, unit: String)
    case encoder(exercise: EncoderExercise, loadKg: Double)
    case fvp(protocolKey: FvpProtocol, metric: FvpComparisonMetric)
    case mobility(test: MobilityTest)

    /// Stable identity, byte-compatible with the Android
    /// `comparisonSeriesKey` (including the exact load bit pattern).
    public var key: String {
        switch self {
        case .jump(let protocolKey, let side, let dropHeightCm, let unit):
            let drop = dropHeightCm.map { String($0.bitPattern, radix: 16) } ?? ""
            return "JUMP:\(protocolKey.rawValue):\(side ?? ""):\(unit):\(drop)"
        case .encoder(let exercise, let loadKg):
            return "ENCODER:\(exercise.rawValue):\(String(loadKg.bitPattern, radix: 16))"
        case .fvp(let protocolKey, let metric):
            return "FVP:\(protocolKey.rawValue):\(metric.rawValue)"
        case .mobility(let test):
            return "MOBILITY:\(test.rawValue)"
        }
    }

    public var modality: ComparisonModalityFilter {
        switch self {
        case .jump: return .jumps
        case .encoder: return .encoder
        case .fvp: return .fvp
        case .mobility: return .mobility
        }
    }

    /// Primary metric key for a jump series, or nil for encoder series/unknown
    /// protocols. Public so presentation can format display values with the
    /// same unit conversion as the rest of the app.
    public var jumpPrimaryMetricKey: String? {
        guard case .jump(let protocolKey, _, _, _) = self else { return nil }
        return PersonalRecords.expectedPrimaryMetric(for: protocolKey)?.key
    }
}

/// Per-athlete inputs for comparison. Only the selected athletes' data needs
/// to be loaded.
public struct AthleteComparisonData: Equatable, Sendable {
    public let measurements: [SavedMeasurement]
    public let encoderRecords: [EncoderComparisonRecord]
    public let fvpAssessments: [SavedFvpAssessment]
    public let mobilityEvaluations: [SavedMobilityEvaluation]
    public let bodyWeightKg: Double?

    public init(
        measurements: [SavedMeasurement],
        encoderRecords: [EncoderComparisonRecord],
        fvpAssessments: [SavedFvpAssessment] = [],
        mobilityEvaluations: [SavedMobilityEvaluation] = [],
        bodyWeightKg: Double? = nil
    ) {
        self.measurements = measurements
        self.encoderRecords = encoderRecords
        self.fvpAssessments = fvpAssessments
        self.mobilityEvaluations = mobilityEvaluations
        self.bodyWeightKg = bodyWeightKg
    }
}

/// Complete statistics of one homogeneous series, matching Android
/// `AthleteSeriesStats`. `count` and `average` describe the full eligible
/// history while `recent`/`best` are the same subset's extremes.
public struct AthleteComparisonStats: Equatable, Sendable {
    public let count: Int
    public let recent: Double?
    public let best: Double?
    public let average: Double?
    public let recentDate: Date?
    public let recentID: UUID?
    public let coefficientOfVariationPercent: Double?

    public init(
        count: Int,
        recent: Double? = nil,
        best: Double? = nil,
        average: Double? = nil,
        recentDate: Date? = nil,
        recentID: UUID? = nil,
        coefficientOfVariationPercent: Double? = nil
    ) {
        self.count = count
        self.recent = recent
        self.best = best
        self.average = average
        self.recentDate = recentDate
        self.recentID = recentID
        self.coefficientOfVariationPercent = coefficientOfVariationPercent
    }

    public static let empty = AthleteComparisonStats(count: 0)
}

public struct AthleteComparisonRow: Equatable, Sendable {
    public let athlete: Athlete
    public let stats: AthleteComparisonStats?

    public init(athlete: Athlete, stats: AthleteComparisonStats?) {
        self.athlete = athlete
        self.stats = stats
    }
}

public enum ComparisonCoverage: Equatable, Sendable {
    case none, partial, complete
}

/// Pure athlete-comparison model, ported from the Android
/// `ComparisonViewModel` helpers. The UI only orchestrates loading and
/// presentation; selection, series identity, statistics, coverage and ranking
/// live here and are covered by Linux tests.
public enum AthleteComparison {
    public static let maxAthletes = 4
    public static let maxCoachAthletes = 12
    public static let encoderLoadToleranceKg = 0.000001
    public static let encoderSimilarLoadToleranceKg = 0.25

    public static func sameEncoderLoad(_ left: Double, _ right: Double, toleranceKg: Double = encoderLoadToleranceKg) -> Bool {
        abs(left - right) < toleranceKg
    }

    public static func canStart(selectedIDs: Set<UUID>) -> Bool {
        (2...maxAthletes).contains(selectedIDs.count)
    }

    public static func canStart(selectedIDs: Set<UUID>, max: Int) -> Bool {
        (2...max).contains(selectedIDs.count)
    }

    public static func filtered(_ data: AthleteComparisonData, period: ComparisonPeriod, now: Date = Date()) -> AthleteComparisonData {
        let bounds = period.dateBounds(now: now)
        guard let from = bounds.from else { return data }
        let before = bounds.before ?? .distantFuture
        return AthleteComparisonData(
            measurements: data.measurements.filter { $0.recordedAt >= from && $0.recordedAt < before },
            encoderRecords: data.encoderRecords.filter { $0.date >= from && $0.date < before },
            fvpAssessments: data.fvpAssessments.filter { $0.recordedAt >= from && $0.recordedAt < before },
            mobilityEvaluations: data.mobilityEvaluations.filter { $0.createdAt >= from && $0.createdAt < before },
            bodyWeightKg: data.bodyWeightKg
        )
    }

    public static func selectedAthletes(
        _ athletes: [Athlete], selectedIDs: Set<UUID>
    ) -> [Athlete] {
        athletes.filter { selectedIDs.contains($0.id) }
    }

    /// Selection toggle with a hard cap; a fifth id leaves the selection unchanged.
    public static func selectionAfterToggle(
        _ selectedIDs: Set<UUID>, id: UUID, max: Int = maxAthletes
    ) -> Set<UUID> {
        if selectedIDs.contains(id) { return selectedIDs.subtracting([id]) }
        if selectedIDs.count < max { return selectedIDs.union([id]) }
        return selectedIDs
    }

    // MARK: - Series options

    /// Greedy non-overlapping encoder clusters anchored at the smallest load,
    /// sorted by exercise, load, date and id. Mirrors Android
    /// `encoderRecordClusters` including the strict 1e-6 kg tolerance.
    public static func encoderRecordClusters(
        _ records: [EncoderComparisonRecord],
        toleranceKg: Double = encoderLoadToleranceKg
    ) -> [[EncoderComparisonRecord]] {
        let valid = records.filter {
            $0.loadKg.isFinite && $0.loadKg >= 0.0 && $0.bestMcvMps.isFinite
        }
        let sorted = valid.sorted {
            if $0.exercise.rawValue != $1.exercise.rawValue {
                return $0.exercise.rawValue < $1.exercise.rawValue
            }
            if $0.loadKg != $1.loadKg { return $0.loadKg < $1.loadKg }
            if $0.date != $1.date { return $0.date < $1.date }
            return $0.sessionID.uuidString < $1.sessionID.uuidString
        }
        var clusters: [[EncoderComparisonRecord]] = []
        for record in sorted {
            if var last = clusters.last, let anchor = last.first,
               anchor.exercise == record.exercise,
               sameEncoderLoad(anchor.loadKg, record.loadKg, toleranceKg: toleranceKg) {
                last.append(record)
                clusters[clusters.count - 1] = last
            } else {
                clusters.append([record])
            }
        }
        return clusters
    }

    /// Union of jump conditions and encoder load clusters across the selected
    /// athletes, deduplicated by identity and sorted like Android
    /// `comparisonSeriesOptions`. When FVP or mobility evaluations are supplied,
    /// their options are appended after encoder series.
    public static func seriesOptions(
        _ inputs: [AthleteComparisonData],
        encoderToleranceKg: Double = encoderLoadToleranceKg
    ) -> [ComparisonSeries] {
        var jumpOptions: [ComparisonSeries] = []
        var encoderRecords: [EncoderComparisonRecord] = []
        var fvpOptions: [ComparisonSeries] = []
        var mobilityOptions: [ComparisonSeries] = []
        for input in inputs {
            for measurement in input.measurements {
                guard let (seriesKey, metric) = PersonalRecords.eligiblePrimary(for: measurement) else {
                    continue
                }
                jumpOptions.append(
                    .jump(
                        protocolKey: seriesKey.protocolKey,
                        side: seriesKey.side,
                        dropHeightCm: seriesKey.dropHeightCm,
                        unit: metric.unit
                    )
                )
            }
            encoderRecords.append(contentsOf: input.encoderRecords)
            for assessment in input.fvpAssessments {
                for metric in FvpComparisonMetric.allCases {
                    if fvpValue(assessment, metric: metric) != nil {
                        fvpOptions.append(.fvp(protocolKey: assessment.fvpProtocol, metric: metric))
                    }
                }
            }
            for evaluation in input.mobilityEvaluations {
                for reading in evaluation.readings where mobilityValue(reading) != nil {
                    mobilityOptions.append(.mobility(test: reading.test))
                }
            }
        }

        let encoderOptions = encoderRecordClusters(encoderRecords, toleranceKg: encoderToleranceKg).compactMap { cluster -> ComparisonSeries? in
            guard let anchor = cluster.first else { return nil }
            return .encoder(exercise: anchor.exercise, loadKg: anchor.loadKg)
        }

        var seen = Set<String>()
        var unique: [ComparisonSeries] = []
        for option in jumpOptions + encoderOptions + fvpOptions + mobilityOptions where seen.insert(option.key).inserted {
            unique.append(option)
        }
        func order(_ s: ComparisonSeries) -> Int {
            switch s {
            case .jump: return 0
            case .encoder: return 1
            case .fvp: return 2
            case .mobility: return 3
            }
        }
        return unique.sorted { left, right in
            let lo = order(left), ro = order(right)
            if lo != ro { return lo < ro }
            switch (left, right) {
            case (.encoder(let leftExercise, let leftLoad), .encoder(let rightExercise, let rightLoad)):
                if leftExercise.rawValue != rightExercise.rawValue {
                    return leftExercise.rawValue < rightExercise.rawValue
                }
                return leftLoad < rightLoad
            default:
                return left.key < right.key
            }
        }
    }

    private static func fvpValue(_ assessment: SavedFvpAssessment, metric: FvpComparisonMetric) -> Double? {
        let value: Double?
        switch metric {
        case .pmaxW: value = assessment.pmaxW
        case .f0N: value = assessment.f0N
        case .v0Mps: value = assessment.v0Mps
        case .pmaxRelWPerKg: value = assessment.pmaxRelWPerKg
        }
        guard let value, value.isFinite else { return nil }
        return value
    }

    private static func mobilityValue(_ reading: MobilityReading) -> Double? {
        switch (reading.left, reading.right) {
        case (let l?, let r?) where l.isFinite && r.isFinite: return (l + r) / 2.0
        case (let l?, nil) where l.isFinite: return l
        case (nil, let r?) where r.isFinite: return r
        default: return nil
        }
    }

    // MARK: - Statistics

    /// Full-history statistics for exactly the requested jump condition.
    public static func jumpStats(
        measurements: [SavedMeasurement], series: ComparisonSeries
    ) -> AthleteComparisonStats {
        guard case .jump(let protocolKey, let side, let dropHeightCm, let unit) = series else {
            return .empty
        }
        let matching: [(measurement: SavedMeasurement, value: Double)] =
            measurements.compactMap { measurement in
                guard let (seriesKey, metric) = PersonalRecords.eligiblePrimary(for: measurement),
                      seriesKey.protocolKey == protocolKey,
                      seriesKey.side == side,
                      seriesKey.dropHeightCm == dropHeightCm,
                      metric.unit == unit else { return nil }
                return (measurement, metric.value)
            }
        guard !matching.isEmpty else { return .empty }

        let latest = matching.max { left, right in
            if left.measurement.recordedAt != right.measurement.recordedAt {
                return left.measurement.recordedAt < right.measurement.recordedAt
            }
            return left.measurement.id.uuidString < right.measurement.id.uuidString
        }
        let values = matching.map(\.value)
        return AthleteComparisonStats(
            count: matching.count,
            recent: latest?.value,
            best: values.max(),
            average: values.reduce(0.0, +) / Double(values.count),
            recentDate: latest?.measurement.recordedAt,
            recentID: latest?.measurement.id,
            coefficientOfVariationPercent: SeriesVariabilityCalculator.compute(values: values)?
                .coefficientOfVariationPercent
        )
    }

    /// Anchor load of the greedy cluster containing `loadKg`, or `loadKg`
    /// itself when no stored cluster matches.
    public static func encoderClusterAnchorLoad(
        records: [EncoderComparisonRecord], exercise: EncoderExercise, loadKg: Double,
        toleranceKg: Double = encoderLoadToleranceKg
    ) -> Double {
        guard loadKg.isFinite, loadKg >= 0.0 else { return loadKg }
        let candidates = records.filter { $0.exercise == exercise }
        guard !candidates.isEmpty else { return loadKg }
        return encoderRecordClusters(candidates, toleranceKg: toleranceKg)
            .first { cluster in cluster.contains { sameEncoderLoad($0.loadKg, loadKg, toleranceKg: toleranceKg) } }?
            .first?.loadKg ?? loadKg
    }

    /// Full-history stats for the resolved cluster anchor, using the exact
    /// same eligible subset for count, recent/best/average and CV. Mirrors
    /// Android `encoderSeriesStats`.
    public static func encoderStats(
        records: [EncoderComparisonRecord], exercise: EncoderExercise, loadKg: Double,
        toleranceKg: Double = encoderLoadToleranceKg
    ) -> AthleteComparisonStats {
        guard loadKg.isFinite, loadKg >= 0.0 else { return .empty }
        let anchor = encoderClusterAnchorLoad(records: records, exercise: exercise, loadKg: loadKg, toleranceKg: toleranceKg)
        let eligible = records.filter {
            $0.exercise == exercise
                && $0.loadKg.isFinite
                && $0.loadKg >= anchor
                && sameEncoderLoad($0.loadKg, anchor, toleranceKg: toleranceKg)
                && $0.bestMcvMps.isFinite
        }
        guard !eligible.isEmpty else { return .empty }
        let latest = eligible.max { left, right in
            if left.date != right.date { return left.date < right.date }
            return left.sessionID.uuidString < right.sessionID.uuidString
        }
        let values = eligible.map(\.bestMcvMps)
        return AthleteComparisonStats(
            count: eligible.count,
            recent: latest?.bestMcvMps,
            best: values.max(),
            average: values.reduce(0.0, +) / Double(values.count),
            recentDate: latest?.date,
            recentID: latest?.sessionID,
            coefficientOfVariationPercent: SeriesVariabilityCalculator.compute(values: values)?
                .coefficientOfVariationPercent
        )
    }

    public static func fvpStats(
        assessments: [SavedFvpAssessment], protocolKey: FvpProtocol, metric: FvpComparisonMetric
    ) -> AthleteComparisonStats {
        let matching: [(id: UUID, date: Date, value: Double)] = assessments.compactMap { a in
            guard a.fvpProtocol == protocolKey, let value = fvpValue(a, metric: metric) else { return nil }
            return (a.id, a.recordedAt, value)
        }
        return aggregateStats(matching)
    }

    public static func mobilityStats(
        evaluations: [SavedMobilityEvaluation], test: MobilityTest
    ) -> AthleteComparisonStats {
        let matching: [(id: UUID, date: Date, value: Double)] = evaluations.compactMap { eval in
            guard let reading = eval.readings.first(where: { $0.test == test }),
                  let value = mobilityValue(reading) else { return nil }
            return (eval.id, eval.createdAt, value)
        }
        return aggregateStats(matching)
    }

    private static func aggregateStats(_ items: [(id: UUID, date: Date, value: Double)]) -> AthleteComparisonStats {
        guard !items.isEmpty else { return .empty }
        let latest = items.max { l, r in
            if l.date != r.date { return l.date < r.date }
            return l.id.uuidString < r.id.uuidString
        }
        let values = items.map(\.value)
        return AthleteComparisonStats(
            count: items.count,
            recent: latest?.value,
            best: values.max(),
            average: values.reduce(0.0, +) / Double(values.count),
            recentDate: latest?.date,
            recentID: latest?.id,
            coefficientOfVariationPercent: SeriesVariabilityCalculator.compute(values: values)?
                .coefficientOfVariationPercent
        )
    }

    public static func stats(
        data: AthleteComparisonData?, series: ComparisonSeries,
        encoderToleranceKg: Double = encoderLoadToleranceKg
    ) -> AthleteComparisonStats? {
        guard let data else { return nil }
        switch series {
        case .jump:
            return jumpStats(measurements: data.measurements, series: series)
        case .encoder(let exercise, let loadKg):
            return encoderStats(records: data.encoderRecords, exercise: exercise, loadKg: loadKg, toleranceKg: encoderToleranceKg)
        case .fvp(let protocolKey, let metric):
            return fvpStats(assessments: data.fvpAssessments, protocolKey: protocolKey, metric: metric)
        case .mobility(let test):
            return mobilityStats(evaluations: data.mobilityEvaluations, test: test)
        }
    }

    /// Chronological time-series points for multi-athlete trend plotting.
    public static func trendPoints(
        data: AthleteComparisonData?, series: ComparisonSeries,
        encoderToleranceKg: Double = encoderLoadToleranceKg
    ) -> [(date: Date, value: Double)] {
        guard let data else { return [] }
        let points: [(date: Date, value: Double)]
        switch series {
        case .jump(let protocolKey, let side, let dropHeightCm, let unit):
            points = data.measurements.compactMap { m in
                guard let (seriesKey, metric) = PersonalRecords.eligiblePrimary(for: m),
                      seriesKey.protocolKey == protocolKey,
                      seriesKey.side == side,
                      seriesKey.dropHeightCm == dropHeightCm,
                      metric.unit == unit else { return nil }
                return (m.recordedAt, metric.value)
            }
        case .encoder(let exercise, let loadKg):
            let anchor = encoderClusterAnchorLoad(records: data.encoderRecords, exercise: exercise, loadKg: loadKg, toleranceKg: encoderToleranceKg)
            points = data.encoderRecords.compactMap { r in
                guard r.exercise == exercise,
                      r.loadKg.isFinite, r.loadKg >= anchor,
                      sameEncoderLoad(r.loadKg, anchor, toleranceKg: encoderToleranceKg),
                      r.bestMcvMps.isFinite else { return nil }
                return (r.date, r.bestMcvMps)
            }
        case .fvp(let protocolKey, let metric):
            points = data.fvpAssessments.compactMap { a in
                guard a.fvpProtocol == protocolKey, let v = fvpValue(a, metric: metric) else { return nil }
                return (a.recordedAt, v)
            }
        case .mobility(let test):
            points = data.mobilityEvaluations.compactMap { eval in
                guard let reading = eval.readings.first(where: { $0.test == test }),
                      let v = mobilityValue(reading) else { return nil }
                return (eval.createdAt, v)
            }
        }
        return points.sorted { $0.date < $1.date }
    }

    public static func deltaPercentFromLeader(value: Double?, leaderValue: Double?) -> Double? {
        guard let value, let leaderValue, value.isFinite, leaderValue.isFinite, leaderValue > 0 else {
            return nil
        }
        return (value - leaderValue) / leaderValue * 100.0
    }

    // MARK: - Coverage and ranking

    public static func coverage(rows: [AthleteComparisonRow]) -> ComparisonCoverage {
        let withData = rows.filter { ($0.stats?.count ?? 0) > 0 }.count
        if withData == 0 { return .none }
        return withData == rows.count ? .complete : .partial
    }

    public static func dataRows(rows: [AthleteComparisonRow]) -> [AthleteComparisonRow] {
        rows.filter { ($0.stats?.count ?? 0) > 0 }
    }

    /// Higher-is-better descending by best, then athlete name and id for
    /// determinism; rows without data always come last.
    public static func rankRows(rows: [AthleteComparisonRow]) -> [AthleteComparisonRow] {
        rankRows(rows: rows, by: .best)
    }

    /// Sort comparison rows by the chosen criterion. For `.consistency`,
    /// lower coefficient of variation is better; rows lacking CV/data sort last.
    public static func rankRows(rows: [AthleteComparisonRow], by sort: ComparisonSortCriterion) -> [AthleteComparisonRow] {
        rows.sorted { left, right in
            let leftHasData = (left.stats?.count ?? 0) > 0
            let rightHasData = (right.stats?.count ?? 0) > 0
            if leftHasData != rightHasData { return leftHasData }
            if leftHasData {
                switch sort {
                case .best:
                    if left.stats?.best != right.stats?.best {
                        return (left.stats?.best ?? -Double.infinity) > (right.stats?.best ?? -Double.infinity)
                    }
                case .recent:
                    if left.stats?.recent != right.stats?.recent {
                        return (left.stats?.recent ?? -Double.infinity) > (right.stats?.recent ?? -Double.infinity)
                    }
                case .average:
                    if left.stats?.average != right.stats?.average {
                        return (left.stats?.average ?? -Double.infinity) > (right.stats?.average ?? -Double.infinity)
                    }
                case .consistency:
                    let lcv = left.stats?.coefficientOfVariationPercent
                    let rcv = right.stats?.coefficientOfVariationPercent
                    if (lcv != nil) != (rcv != nil) { return lcv != nil }
                    if let lcv, let rcv, lcv != rcv { return lcv < rcv }
                }
            }
            if left.athlete.name != right.athlete.name {
                return left.athlete.name < right.athlete.name
            }
            return left.athlete.id.uuidString < right.athlete.id.uuidString
        }
    }
}
