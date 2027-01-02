import Foundation

/// One measurable `(frame, mark)` reading inside a trend session. Values use
/// the analysis's frozen formula; raw/interior and display degrees are kept
/// separately and never averaged across frames/marks.
public struct AngleTrendReading: Equatable, Sendable, Identifiable {
    public let id: String
    public let frameOrdinal: Int
    public let assignedFrameIndex: Int
    public let markOrdinal: Int
    public let markName: String
    public let rawInteriorDegrees: Double
    public let displayDegrees: Double
    public let mobilityValue: Double
    public let qualifier: AngleClinicalQualifier

    public init(
        id: String,
        frameOrdinal: Int,
        assignedFrameIndex: Int,
        markOrdinal: Int,
        markName: String,
        rawInteriorDegrees: Double,
        displayDegrees: Double,
        mobilityValue: Double,
        qualifier: AngleClinicalQualifier
    ) {
        self.id = id
        self.frameOrdinal = frameOrdinal
        self.assignedFrameIndex = assignedFrameIndex
        self.markOrdinal = markOrdinal
        self.markName = markName
        self.rawInteriorDegrees = rawInteriorDegrees
        self.displayDegrees = displayDegrees
        self.mobilityValue = mobilityValue
        self.qualifier = qualifier
    }
}

/// One trend session: all revisions collapsed to their latest revision, dated
/// by the earliest revision's creation time. Multiple frames/marks with the
/// same normalized mark name all appear in `readings` (sorted by frame/mark
/// ordinal); the primary reading is the first. No averaging or peak-picking.
public struct AngleTrendSession: Equatable, Sendable, Identifiable {
    public let analysisID: UUID
    public let originKey: String
    public let sessionDate: Date
    public let readings: [AngleTrendReading]

    public var id: String { "\(analysisID.uuidString)|\(originKey)" }
    public var primaryReading: AngleTrendReading? { readings.first }
    public var minDisplayDegrees: Double? { readings.map(\.displayDegrees).min() }
    public var maxDisplayDegrees: Double? { readings.map(\.displayDegrees).max() }
    public var hasMultipleReadings: Bool { readings.count > 1 }
    /// Range width for the min–max bar; zero when all readings agree.
    public var displayRangeDegrees: Double? {
        guard let min = minDisplayDegrees, let max = maxDisplayDegrees else { return nil }
        return max - min
    }

    public init(analysisID: UUID, originKey: String, sessionDate: Date, readings: [AngleTrendReading]) {
        self.analysisID = analysisID
        self.originKey = originKey
        self.sessionDate = sessionDate
        self.readings = readings
    }
}

/// A session with its previous comparable session and signed delta
/// (`current primary − previous primary`, rounded to 0.1°). No "higher is
/// better" or personal-best semantics: signed/qualifier formulas are clinical.
public struct AngleTrendPoint: Equatable, Sendable {
    public let session: AngleTrendSession
    public let previous: AngleTrendSession?
    public let deltaDisplayDegrees: Double?

    public init(session: AngleTrendSession, previous: AngleTrendSession?, deltaDisplayDegrees: Double?) {
        self.session = session
        self.previous = previous
        self.deltaDisplayDegrees = deltaDisplayDegrees
    }
}

/// Series identity: owner + template (nil key normalized to `free`) + side
/// (nil distinct) + frozen formula + normalized mark name. Formula is the
/// comparability axis, so preset changes cannot silently mix readings; the
/// same formula with a different preset remains one series.
public struct AngleTrendSeriesKey: Hashable, Sendable {
    public let ownerID: UUID
    public let templateKey: String
    public let side: AngleBodySide?
    public let formula: AngleReadingFormula
    public let markKey: String

    public init(
        ownerID: UUID,
        templateKey: String,
        side: AngleBodySide?,
        formula: AngleReadingFormula,
        markKey: String
    ) {
        self.ownerID = ownerID
        self.templateKey = templateKey
        self.side = side
        self.formula = formula
        self.markKey = markKey
    }
}

public struct AngleTrendSeries: Equatable, Sendable, Identifiable {
    public let key: AngleTrendSeriesKey
    /// Latest spelling of the mark (case/whitespace-only changes update it).
    public let markName: String
    public let sessions: [AngleTrendSession]
    public let points: [AngleTrendPoint]

    public var id: String {
        "\(key.ownerID.uuidString)|\(key.templateKey)|\(key.side?.rawValue ?? "-")|\(key.formula.rawValue)|\(key.markKey)"
    }

    public var latest: AngleTrendPoint? { points.last }
    public var first: AngleTrendPoint? { points.first }

    public init(key: AngleTrendSeriesKey, markName: String, sessions: [AngleTrendSession], points: [AngleTrendPoint]) {
        self.key = key
        self.markName = markName
        self.sessions = sessions
        self.points = points
    }
}

public struct AngleTrendReport: Equatable, Sendable {
    public let series: [AngleTrendSeries]
    /// Revisions folded into earlier/later rows of the same session.
    public let collapsedRevisionCount: Int
    /// Unowned analyses are excluded from per-athlete trends.
    public let excludedUnownedAnalysisCount: Int
    /// Individual `(frame, mark)` readings skipped because geometry/formula
    /// was unmeasurable or non-finite.
    public let skippedUnmeasurableReadingCount: Int

    public init(
        series: [AngleTrendSeries],
        collapsedRevisionCount: Int,
        excludedUnownedAnalysisCount: Int,
        skippedUnmeasurableReadingCount: Int
    ) {
        self.series = series
        self.collapsedRevisionCount = collapsedRevisionCount
        self.excludedUnownedAnalysisCount = excludedUnownedAnalysisCount
        self.skippedUnmeasurableReadingCount = skippedUnmeasurableReadingCount
    }
}

/// Comparison of one saved analysis' readings against the previous comparable
/// session for each mark of its own series.
public struct AngleSessionDelta: Equatable, Sendable {
    public let markKey: String
    public let markName: String
    public let current: AngleTrendReading
    public let previous: AngleTrendReading?
    public let previousSessionDate: Date?
    public let deltaDisplayDegrees: Double?

    public init(
        markKey: String,
        markName: String,
        current: AngleTrendReading,
        previous: AngleTrendReading?,
        previousSessionDate: Date?,
        deltaDisplayDegrees: Double?
    ) {
        self.markKey = markKey
        self.markName = markName
        self.current = current
        self.previous = previous
        self.previousSessionDate = previousSessionDate
        self.deltaDisplayDegrees = deltaDisplayDegrees
    }
}

public struct AngleSessionComparison: Equatable, Sendable {
    public let currentSessionDate: Date
    public let deltas: [AngleSessionDelta]

    public var isFirstSession: Bool {
        !deltas.isEmpty && deltas.allSatisfy { $0.previous == nil }
    }

    public init(currentSessionDate: Date, deltas: [AngleSessionDelta]) {
        self.currentSessionDate = currentSessionDate
        self.deltas = deltas
    }
}

/// Pure/Sendable trend builder. Revision rows with the same
/// `(ownerID, originSessionKey ?? sessionKey)` collapse to their latest
/// revision (highest revision; ties updatedAt, createdAt, id) and are dated by
/// the earliest revision's createdAt. Legacy rows without origin keys stay
/// separate sessions.
public enum AngleTrendSeriesBuilder {
    private struct CollapseKey: Hashable {
        let ownerID: UUID
        let origin: String
    }

    private struct RevisionKey: Comparable {
        let revision: Int
        let updatedAt: Date
        let createdAt: Date
        let id: String

        static func < (lhs: RevisionKey, rhs: RevisionKey) -> Bool {
            if lhs.revision != rhs.revision { return lhs.revision < rhs.revision }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt < rhs.updatedAt }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id < rhs.id
        }
    }

    public static func originKey(for analysis: SavedAngleAnalysis) -> String {
        analysis.originSessionKey ?? analysis.sessionKey
    }

    private static func revisionKey(_ analysis: SavedAngleAnalysis) -> RevisionKey {
        RevisionKey(
            revision: analysis.revision, updatedAt: analysis.updatedAt,
            createdAt: analysis.createdAt, id: analysis.id.uuidString
        )
    }

    public static func normalizedMarkKey(_ markName: String) -> String {
        markName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Canonical trend template key: nil → `free`, legacy camelCase/direct
    /// aliases → canonical built-in key; custom/unknown keys remain opaque.
    public static func templateKey(for analysis: SavedAngleAnalysis) -> String {
        guard let raw = analysis.placementTemplateKey else { return AnglePlacementTemplate.free.key }
        if let builtIn = AnglePlacementTemplate.fromKeyOrNil(raw) { return builtIn.key }
        return raw
    }

    /// Latest revision per `(owner, origin)` sorted by owner then origin.
    public static func latestRevisionsByOrigin(_ analyses: [SavedAngleAnalysis]) -> [SavedAngleAnalysis] {
        var groups: [CollapseKey: [SavedAngleAnalysis]] = [:]
        for analysis in analyses {
            guard let ownerID = analysis.ownerID else { continue }
            groups[CollapseKey(ownerID: ownerID, origin: originKey(for: analysis)), default: []].append(analysis)
        }
        return groups.keys.sorted {
            ($0.ownerID.uuidString, $0.origin) < ($1.ownerID.uuidString, $1.origin)
        }.compactMap { key in
            groups[key]?.max { revisionKey($0) < revisionKey($1) }
        }
    }

    /// Extracts measurable `(frame, mark)` readings ordered by
    /// `(frame.ordinal, mark.ordinal, mark.id)`; unmeasurable/non-finite
    /// geometry is skipped and counted.
    private static func readings(
        for analysis: SavedAngleAnalysis
    ) -> (readings: [AngleTrendReading], skipped: Int) {
        var result: [AngleTrendReading] = []
        var skipped = 0
        let formula = analysis.effectiveFormula
        for frame in analysis.frames.sorted(by: { $0.ordinal < $1.ordinal }) {
            for mark in frame.marks.sorted(by: {
                $0.ordinal != $1.ordinal ? $0.ordinal < $1.ordinal : $0.id.uuidString < $1.id.uuidString
            }) {
                let markers = AngleMarkers(
                    a: AnglePoint(x: mark.pointAX, y: mark.pointAY),
                    b: AnglePoint(x: mark.pointBX, y: mark.pointBY),
                    c: AnglePoint(x: mark.pointCX, y: mark.pointCY)
                )
                guard case .measured(let raw) = AngleGeometry.measure(markers: markers),
                      raw.isFinite else {
                    skipped += 1
                    continue
                }
                let clinical = AngleClinicalMath.evaluate(
                    markers: markers, rawInteriorDegrees: raw, formula: formula
                )
                guard clinical.displayDegrees.isFinite, clinical.mobilityValue.isFinite else {
                    skipped += 1
                    continue
                }
                result.append(AngleTrendReading(
                    id: "\(analysis.id.uuidString)|\(frame.id.uuidString)|\(mark.id.uuidString)",
                    frameOrdinal: frame.ordinal,
                    assignedFrameIndex: frame.assignedFrameIndex,
                    markOrdinal: mark.ordinal,
                    markName: mark.name,
                    rawInteriorDegrees: raw,
                    displayDegrees: clinical.displayDegrees,
                    mobilityValue: clinical.mobilityValue,
                    qualifier: clinical.qualifier
                ))
            }
        }
        return (result, skipped)
    }

    public static func build(from analyses: [SavedAngleAnalysis]) -> AngleTrendReport {
        var groups: [CollapseKey: [SavedAngleAnalysis]] = [:]
        var excludedUnowned = 0
        for analysis in analyses {
            guard let ownerID = analysis.ownerID else {
                excludedUnowned += 1
                continue
            }
            groups[CollapseKey(ownerID: ownerID, origin: originKey(for: analysis)), default: []].append(analysis)
        }

        var collapsedRevisionCount = 0
        var skippedReadings = 0
        // Sessions keyed by series key, appended in deterministic order.
        var seriesSessions: [AngleTrendSeriesKey: [AngleTrendSession]] = [:]

        for key in groups.keys.sorted(by: {
            ($0.ownerID.uuidString, $0.origin) < ($1.ownerID.uuidString, $1.origin)
        }) {
            guard let revisions = groups[key], let latest = revisions.max(by: { revisionKey($0) < revisionKey($1) }) else {
                continue
            }
            collapsedRevisionCount += revisions.count - 1
            let sessionDate = revisions.map(\.createdAt).min() ?? latest.createdAt
            let extracted = readings(for: latest)
            skippedReadings += extracted.skipped
            guard !extracted.readings.isEmpty else { continue }

            let markGroups = Dictionary(grouping: extracted.readings, by: { normalizedMarkKey($0.markName) })
            let templateKey = templateKey(for: latest)
            let formula = latest.effectiveFormula
            for markKey in markGroups.keys.sorted() {
                guard let markReadings = markGroups[markKey], !markReadings.isEmpty else { continue }
                let seriesKey = AngleTrendSeriesKey(
                    ownerID: key.ownerID, templateKey: templateKey,
                    side: latest.side, formula: formula, markKey: markKey
                )
                let session = AngleTrendSession(
                    analysisID: latest.id, originKey: key.origin,
                    sessionDate: sessionDate, readings: markReadings
                )
                seriesSessions[seriesKey, default: []].append(session)
            }
        }

        var built: [AngleTrendSeries] = []
        for seriesKey in seriesSessions.keys.sorted(by: seriesKeyLess) {
            guard var sessions = seriesSessions[seriesKey] else { continue }
            sessions.sort {
                $0.sessionDate != $1.sessionDate
                    ? $0.sessionDate < $1.sessionDate
                    : $0.originKey < $1.originKey
            }
            let points = sessions.map { session -> AngleTrendPoint in
                let previous = previousComparable(to: session, in: sessions)
                return AngleTrendPoint(
                    session: session, previous: previous,
                    deltaDisplayDegrees: delta(current: session, previous: previous)
                )
            }
            let markName = sessions.last?.primaryReading?.markName ?? seriesKey.markKey
            built.append(AngleTrendSeries(
                key: seriesKey, markName: markName, sessions: sessions, points: points
            ))
        }
        return AngleTrendReport(
            series: built,
            collapsedRevisionCount: collapsedRevisionCount,
            excludedUnownedAnalysisCount: excludedUnowned,
            skippedUnmeasurableReadingCount: skippedReadings
        )
    }

    private static func seriesKeyLess(_ lhs: AngleTrendSeriesKey, _ rhs: AngleTrendSeriesKey) -> Bool {
        let l = (lhs.ownerID.uuidString, lhs.templateKey, lhs.markKey, lhs.side?.rawValue ?? "", lhs.formula.rawValue)
        let r = (rhs.ownerID.uuidString, rhs.templateKey, rhs.markKey, rhs.side?.rawValue ?? "", rhs.formula.rawValue)
        return l < r
    }

    /// Latest strictly earlier session in the same series. Same origin key
    /// (own revision) and same-date sessions are never "previous".
    public static func previousComparable(
        to current: AngleTrendSession,
        in sessions: [AngleTrendSession]
    ) -> AngleTrendSession? {
        sessions
            .filter { $0.originKey != current.originKey && $0.sessionDate < current.sessionDate }
            .max {
                $0.sessionDate != $1.sessionDate
                    ? $0.sessionDate < $1.sessionDate
                    : $0.originKey < $1.originKey
            }
    }

    /// Signed `current − previous` primary-reading delta rounded to 0.1° via
    /// `AngleComparisonMath.delta`; nil without a previous/primary reading.
    public static func delta(
        current: AngleTrendSession,
        previous: AngleTrendSession?
    ) -> Double? {
        guard let currentPrimary = current.primaryReading,
              let previousPrimary = previous?.primaryReading else { return nil }
        return AngleComparisonMath.delta(
            baselineDegrees: currentPrimary.displayDegrees,
            otherDegrees: previousPrimary.displayDegrees
        )
    }

    /// Finds the latest strictly earlier collapsed session in the same logical
    /// series (owner/template/side/formula/normalized mark) excluding the
    /// current origin. Works from the raw analyses, so an older revision whose
    /// later revision changed side/formula/mark/template still compares with its
    /// earlier sessions in the old series.
    private static func previousComparableSession(
        ownerID: UUID,
        templateKey: String,
        side: AngleBodySide?,
        formula: AngleReadingFormula,
        markKey: String,
        excludingOrigin: String,
        before currentDate: Date,
        analyses: [SavedAngleAnalysis]
    ) -> AngleTrendSession? {
        var groups: [CollapseKey: [SavedAngleAnalysis]] = [:]
        for analysis in analyses where analysis.ownerID == ownerID {
            groups[CollapseKey(ownerID: ownerID, origin: originKey(for: analysis)), default: []].append(analysis)
        }
        var candidates: [AngleTrendSession] = []
        for (key, revisions) in groups {
            guard key.origin != excludingOrigin,
                  let latest = revisions.max(by: { revisionKey($0) < revisionKey($1) }) else { continue }
            let sessionDate = revisions.map(\.createdAt).min() ?? latest.createdAt
            guard sessionDate < currentDate,
                  Self.templateKey(for: latest) == templateKey,
                  latest.side == side,
                  latest.effectiveFormula == formula else { continue }
            let extracted = readings(for: latest)
            let matching = extracted.readings.filter { normalizedMarkKey($0.markName) == markKey }
            guard !matching.isEmpty else { continue }
            candidates.append(AngleTrendSession(
                analysisID: latest.id, originKey: key.origin,
                sessionDate: sessionDate, readings: matching
            ))
        }
        return candidates.max {
            $0.sessionDate != $1.sessionDate
                ? $0.sessionDate < $1.sessionDate
                : $0.originKey < $1.originKey
        }
    }

    /// Per-mark comparison of a displayed analysis against the previous
    /// comparable session for each mark's series. Unowned analyses have no
    /// per-athlete previous session. Current readings come from the displayed
    /// row (so an old revision compares honestly to what is shown); previous
    /// candidates are collapsed latest revisions from the supplied analyses,
    /// independent of whether the current origin's latest revision stays in
    /// the same series.
    public static func sessionComparison(
        for analysis: SavedAngleAnalysis,
        analyses: [SavedAngleAnalysis]
    ) -> AngleSessionComparison {
        let origin = originKey(for: analysis)
        let ownerID = analysis.ownerID
        let currentDate: Date
        if let ownerID {
            currentDate = analyses
                .filter { $0.ownerID == ownerID && originKey(for: $0) == origin }
                .map(\.createdAt).min() ?? analysis.createdAt
        } else {
            currentDate = analysis.createdAt
        }
        let extracted = readings(for: analysis).readings
        guard !extracted.isEmpty else {
            return AngleSessionComparison(currentSessionDate: currentDate, deltas: [])
        }
        let templateKey = templateKey(for: analysis)
        let formula = analysis.effectiveFormula
        let markGroups = Dictionary(grouping: extracted, by: { normalizedMarkKey($0.markName) })

        var deltas: [AngleSessionDelta] = []
        for markKey in markGroups.keys.sorted() {
            guard let readings = markGroups[markKey], let current = readings.first else { continue }
            let previous: AngleTrendSession? = ownerID.flatMap { ownerID in
                previousComparableSession(
                    ownerID: ownerID, templateKey: templateKey,
                    side: analysis.side, formula: formula, markKey: markKey,
                    excludingOrigin: origin, before: currentDate, analyses: analyses
                )
            }
            let previousReading = previous?.primaryReading
            let delta: Double? = {
                guard let previousReading else { return nil }
                return AngleComparisonMath.delta(
                    baselineDegrees: current.displayDegrees,
                    otherDegrees: previousReading.displayDegrees
                )
            }()
            deltas.append(AngleSessionDelta(
                markKey: markKey, markName: current.markName, current: current,
                previous: previousReading,
                previousSessionDate: previous?.sessionDate,
                deltaDisplayDegrees: delta
            ))
        }
        return AngleSessionComparison(currentSessionDate: currentDate, deltas: deltas)
    }
}
