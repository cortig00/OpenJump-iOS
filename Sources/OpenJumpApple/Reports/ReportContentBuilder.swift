#if os(iOS)
import Foundation
import OpenJumpCore

enum ReportPeriodOption: String, CaseIterable, Identifiable, Sendable {
    case last7
    case last30
    case last90
    case last365
    case all

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .last7: return "report.period.7"
        case .last30: return "report.period.30"
        case .last90: return "report.period.90"
        case .last365: return "report.period.365"
        case .all: return "report.period.all"
        }
    }

    var shortLabelKey: String { titleKey }

    func bounds(now: Date = Date()) -> (from: Date?, before: Date?) {
        switch self {
        case .last7: return (now.addingTimeInterval(-7 * 86_400), now.addingTimeInterval(1))
        case .last30: return (now.addingTimeInterval(-30 * 86_400), now.addingTimeInterval(1))
        case .last90: return (now.addingTimeInterval(-90 * 86_400), now.addingTimeInterval(1))
        case .last365: return (now.addingTimeInterval(-365 * 86_400), now.addingTimeInterval(1))
        case .all: return (nil, nil)
        }
    }
}

enum ReportLayoutMode: String, CaseIterable, Identifiable, Sendable {
    case complete
    case executiveOnePage

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .complete: return "report.layout.complete"
        case .executiveOnePage: return "report.layout.onePage"
        }
    }
}

enum ReportAthleteSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    case jumps
    case encoder
    case mobility
    case angles
    case fvp

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .jumps: return "home.jumps.title"
        case .encoder: return "encoder.title"
        case .mobility: return "mobility.title"
        case .angles: return "angles.title"
        case .fvp: return "fvp.title"
        }
    }
}

struct ReportExportOptions: Equatable, Sendable {
    var visualStyle: ReportVisualStyle
    var branding: ReportBranding
    var layoutMode: ReportLayoutMode
    var period: ReportPeriodOption
    var includeNotes: Bool
    var coachComment: String
    var includeSignature: Bool
    var athleteSections: Set<ReportAthleteSection>
    var includeAngleImages: Bool
    var includeJumpPhotos: Bool
    var includeTechnicalDetails: Bool

    @MainActor
    static func makeDefault(from preferences: AppPreferences, includeNotes: Bool = true) -> ReportExportOptions {
        ReportExportOptions(
            visualStyle: preferences.reportVisualStyle,
            branding: preferences.reportBranding,
            layoutMode: .complete,
            period: .all,
            includeNotes: includeNotes,
            coachComment: "",
            includeSignature: true,
            athleteSections: Set(ReportAthleteSection.allCases),
            includeAngleImages: true,
            includeJumpPhotos: true,
            includeTechnicalDetails: true
        )
    }

    static let defaultPlain = ReportExportOptions(
        visualStyle: .modern,
        branding: .empty,
        layoutMode: .complete,
        period: .all,
        includeNotes: true,
        coachComment: "",
        includeSignature: false,
        athleteSections: Set(ReportAthleteSection.allCases),
        includeAngleImages: true,
        includeJumpPhotos: true,
        includeTechnicalDetails: true
    )
}

// MARK: - Historical Contexts (P2)

struct MeasurementReportContext: Sendable {
    let isPersonalRecord: Bool
    let isTiedRecord: Bool
    let isFirstRecord: Bool
    let deltaPercentVsPrevious: Double?
    let recent30DayMean: Double?
    let deltaPercentVsMean: Double?
    let deltaFromBestText: String?
    let uncertaintyText: String?
    let detectedFps: Int?
    let trendPoints: [(date: Date, value: Double)]
    let trendMean: Double?
    let oppositeSide: (leftValue: Double, rightValue: Double, leftText: String, rightText: String, asymmetryPercent: Double, dominantSideLabel: String?)?
    let keyFrameItems: [ReportImageItem]

    init(
        isPersonalRecord: Bool = false,
        isTiedRecord: Bool = false,
        isFirstRecord: Bool = false,
        deltaPercentVsPrevious: Double? = nil,
        recent30DayMean: Double? = nil,
        deltaPercentVsMean: Double? = nil,
        deltaFromBestText: String? = nil,
        uncertaintyText: String? = nil,
        detectedFps: Int? = nil,
        trendPoints: [(date: Date, value: Double)] = [],
        trendMean: Double? = nil,
        oppositeSide: (leftValue: Double, rightValue: Double, leftText: String, rightText: String, asymmetryPercent: Double, dominantSideLabel: String?)? = nil,
        keyFrameItems: [ReportImageItem] = []
    ) {
        self.isPersonalRecord = isPersonalRecord
        self.isTiedRecord = isTiedRecord
        self.isFirstRecord = isFirstRecord
        self.deltaPercentVsPrevious = deltaPercentVsPrevious
        self.recent30DayMean = recent30DayMean
        self.deltaPercentVsMean = deltaPercentVsMean
        self.deltaFromBestText = deltaFromBestText
        self.uncertaintyText = uncertaintyText
        self.detectedFps = detectedFps
        self.trendPoints = trendPoints
        self.trendMean = trendMean
        self.oppositeSide = oppositeSide
        self.keyFrameItems = keyFrameItems
    }
}

struct EncoderReportContext: Sendable {
    let previousBestMcvAtSimilarLoad: Double?
    let deltaPercentVsPrevious: Double?
}

struct MobilityReportContext: Sendable {
    let previousEvaluation: SavedMobilityEvaluation?
}

struct FvpReportContext: Sendable {
    let previousAssessment: SavedFvpAssessment?
}

struct GroupReportMemberSummary: Sendable {
    let athlete: Athlete
    let dominantJumpValue: Double?
    let dominantJumpText: String?
    let fallbackJumpText: String?
    let encoderText: String?
    let asymmetryPercent: Double?
    let lastActivityDate: Date?
}

// MARK: - Pure Comparison Value Formatter

enum ComparisonValueFormatter {
    static func speedUnit(_ units: UnitProfile) -> String {
        units.speed == .metersPerSecond ? "m/s" : "ft/s"
    }

    static func format(_ value: Double, series: ComparisonSeries, units: UnitProfile, locale: Locale) -> String {
        switch series {
        case .jump(_, _, _, let unit):
            guard let key = series.jumpPrimaryMetricKey,
                  let metric = try? SavedMetric(key: key, unit: unit, value: value, ordinal: 0) else {
                return value.formatted(.number.precision(.fractionLength(0...3)).locale(locale))
            }
            return formattedMetric(metric, units: units, locale: locale)
        case .encoder:
            let converted = MeasurementPresentation.speed(value, as: units.speed)
            return formattedMetricParts(value: converted, unit: speedUnit(units), locale: locale).combined
        case .fvp(_, let metric):
            switch metric {
            case .pmaxW: return formattedMetricParts(value: value, unit: "W", locale: locale).combined
            case .f0N: return formattedMetricParts(value: value, unit: "N", locale: locale).combined
            case .v0Mps:
                let converted = MeasurementPresentation.speed(value, as: units.speed)
                return formattedMetricParts(value: converted, unit: speedUnit(units), locale: locale).combined
            case .pmaxRelWPerKg: return formattedMetricParts(value: value, unit: "W/kg", locale: locale).combined
            }
        case .mobility(let test):
            let display = mobilityDisplayValue(value, test: test, units: units)
            let decimals = mobilityDisplayDecimals(for: test, units: units)
            let unit = mobilityDisplayUnit(for: test, units: units)
            return MobilityFormState.formatValue(display, locale: locale, decimals: decimals)
                + MobilityFormState.unitSuffix(test: test, unit: unit)
        }
    }

    static func numericDisplayValue(_ value: Double, series: ComparisonSeries, units: UnitProfile) -> Double {
        switch series {
        case .jump(_, _, _, let unit):
            switch unit.uppercased() {
            case "CENTIMETER": return MeasurementPresentation.shortLength(value, as: units.shortLength)
            case "METER": return MeasurementPresentation.horizontalDistance(value, as: units.horizontalDistance)
            case "MILLISECOND": return MeasurementPresentation.timing(value, as: units.timing)
            case "METER_PER_SECOND": return MeasurementPresentation.speed(value, as: units.speed)
            default: return value
            }
        case .encoder:
            return MeasurementPresentation.speed(value, as: units.speed)
        case .fvp(_, let metric):
            if metric == .v0Mps { return MeasurementPresentation.speed(value, as: units.speed) }
            return value
        case .mobility(let test):
            return mobilityDisplayValue(value, test: test, units: units)
        }
    }

    static func unitLabel(for series: ComparisonSeries, units: UnitProfile, locale: Locale) -> String {
        switch series {
        case .jump(_, _, _, let unit):
            guard let key = series.jumpPrimaryMetricKey,
                  let metric = try? SavedMetric(key: key, unit: unit, value: 0, ordinal: 0) else {
                return unit
            }
            return formattedMetricParts(metric, units: units, locale: locale).unitString
        case .encoder: return speedUnit(units)
        case .fvp(_, let metric):
            switch metric {
            case .pmaxW: return "W"
            case .f0N: return "N"
            case .v0Mps: return speedUnit(units)
            case .pmaxRelWPerKg: return "W/kg"
            }
        case .mobility(let test): return mobilityDisplayUnit(for: test, units: units)
        }
    }
}

/// Assembles localized, print-grade `ReportDocument` snapshots using reusable
/// OpenJump PDF components (hero banners, KPI grids, horizontal/vertical bar
/// charts, trend & multi-series line charts, bilateral bars, podiums, rich
/// aligned tables with badges, two-column executive layouts, signatures).
enum ReportContentBuilder {
    // MARK: - Shared formatting

    private static func shortDate(_ date: Date, locale: Locale) -> String {
        date.formatted(.dateTime.year().month(.abbreviated).day().locale(locale))
    }

    private static func compactDate(_ date: Date, locale: Locale) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().locale(locale))
    }

    private static func longDate(_ date: Date, locale: Locale) -> String {
        date.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(locale))
    }

    private static func metricText(_ metric: SavedMetric, units: UnitProfile, locale: Locale) -> String {
        formattedMetricParts(metric, units: units, locale: locale).combined
    }

    private static func notesText(_ notes: String?, includeNotes: Bool, limit: Int = 160) -> String {
        guard includeNotes, let notes else { return "—" }
        let clean = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "—" }
        if clean.count <= limit { return clean }
        return String(clean.prefix(limit)) + "…"
    }

    private static func protocolText(
        _ measurement: SavedMeasurement,
        language: AppLanguage,
        units: UnitProfile,
        locale: Locale
    ) -> String {
        var text = AppText.string("protocol.\(measurement.protocolKey.rawValue)", language: language)
        if let side = measurement.side {
            switch side {
            case "LEFT": text += " · " + AppText.string("jumps.setup.left", language: language)
            case "RIGHT": text += " · " + AppText.string("jumps.setup.right", language: language)
            default: text += " · " + side
            }
        }
        if let dropHeight = measurement.dropHeightCm {
            text += " · " + formattedShortLength(dropHeight, unit: units.shortLength, locale: locale).combined
        }
        return text
    }

    private static func speedUnit(_ units: UnitProfile) -> String {
        units.speed == .feetPerSecond ? "ft/s" : "m/s"
    }

    private static func formatSpeed(_ mps: Double, units: UnitProfile, locale: Locale) -> String {
        formattedMetricParts(
            value: MeasurementPresentation.speed(mps, as: units.speed),
            unit: speedUnit(units),
            locale: locale
        ).combined
    }

    private static func formatSignedDelta(_ pct: Double, locale: Locale) -> String {
        let sign = pct > 0 ? "+" : ""
        return sign + pct.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + "%"
    }

    private static func deltaTone(_ pct: Double) -> ReportTone {
        if pct >= 1.0 { return .positive }
        if pct <= -2.0 { return .warning }
        return .neutral
    }

    private static func formatPercent(_ value: Double, locale: Locale) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + "%"
    }

    private static func displayNumericValue(_ rawValue: Double, unit: String?, units: UnitProfile) -> Double {
        switch unit?.uppercased() {
        case "CENTIMETER": return MeasurementPresentation.shortLength(rawValue, as: units.shortLength)
        case "METER": return MeasurementPresentation.horizontalDistance(rawValue, as: units.horizontalDistance)
        case "MILLISECOND": return MeasurementPresentation.timing(rawValue, as: units.timing)
        case "METER_PER_SECOND": return MeasurementPresentation.speed(rawValue, as: units.speed)
        default: return rawValue
        }
    }

    private static func formatBilateralJumpValue(_ value: Double, group: BilateralDayGroup, units: UnitProfile, locale: Locale) -> String {
        if let metric = try? SavedMetric(key: group.metricKey, unit: group.unit, value: value, ordinal: 0) {
            return metricText(metric, units: units, locale: locale)
        }
        return value.formatted(.number.precision(.fractionLength(1)).locale(locale))
    }

    private static func fvpWarningText(_ warning: FvpWarning, language: AppLanguage) -> String {
        let key: String
        switch warning {
        case .fewPoints: key = "fvp.warning.fewPoints"
        case .narrowVelocityRange: key = "fvp.warning.narrowVelocityRange"
        case .lowR2: key = "fvp.warning.lowR2"
        case .nonPhysical: key = "fvp.warning.nonPhysical"
        case .highExtrapolation: key = "fvp.warning.highExtrapolation"
        case .fps30Blocked: key = "fvp.warning.fps30Blocked"
        }
        return AppText.string(key, language: language)
    }

    private static func mobilityValue(_ value: Double?, test: MobilityTest, units: UnitProfile, locale: Locale) -> String {
        guard let value else { return "—" }
        let formatted = MobilityFormState.formatValue(
            mobilityDisplayValue(value, test: test, units: units),
            locale: locale,
            decimals: mobilityDisplayDecimals(for: test, units: units)
        )
        return formatted + MobilityFormState.unitSuffix(test: test, unit: mobilityDisplayUnit(for: test, units: units))
    }

    private static func asymmetryPercent(left: Double?, right: Double?) -> Double? {
        guard let left, let right else { return nil }
        let ref = max(abs(left), abs(right))
        guard ref > 1e-6 else { return 0 }
        return abs(left - right) / ref * 100.0
    }

    private static func asymmetryTone(_ percent: Double?) -> ReportTone {
        guard let percent else { return .neutral }
        if percent >= 15 { return .critical }
        if percent >= 10 { return .warning }
        return .positive
    }

    private static func eventLabel(_ kind: JumpEventKind, language: AppLanguage) -> String {
        switch kind {
        case .movementStart: return AppText.string("jumps.event.movementStart", language: language)
        case .initialContact: return AppText.string("jumps.event.initialContact", language: language)
        case .takeoff: return AppText.string("jumps.event.takeoff", language: language)
        case .landing: return AppText.string("jumps.event.landing", language: language)
        }
    }

    private static func qualifierText(_ qualifier: AngleClinicalQualifier, language: AppLanguage) -> String? {
        switch qualifier {
        case .hyperextension: return AppText.string("angles.qualifier.hyperextension", language: language)
        case .aboveHorizontal: return AppText.string("angles.qualifier.aboveHorizontal", language: language)
        case .belowHorizontal: return AppText.string("angles.qualifier.belowHorizontal", language: language)
        case .none: return nil
        }
    }

    private static func savedAngleReading(
        mark: SavedAngleMark,
        formula: AngleReadingFormula,
        locale: Locale,
        language: AppLanguage
    ) -> (degrees: Double, text: String, qualifier: String?)? {
        guard let id = try? AngleId(Int64(mark.ordinal + 1)),
              let angle = try? OpenJumpCore.Angle(
                id: id,
                name: mark.name,
                colorArgb: mark.colorArgb,
                visible: mark.visible,
                markers: AngleMarkers(
                    a: AnglePoint(x: mark.pointAX, y: mark.pointAY),
                    b: AnglePoint(x: mark.pointBX, y: mark.pointBY),
                    c: AnglePoint(x: mark.pointCX, y: mark.pointCY)
                )
              ),
              let reading = AngleClinicalMath.evaluate(angle: angle, formula: formula) else {
            return nil
        }
        let rounded = AngleComparisonMath.roundedDisplayDegrees(reading.displayDegrees) ?? reading.displayDegrees
        let degrees = rounded.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + "°"
        return (rounded, degrees, qualifierText(reading.qualifier, language: language))
    }

    private static func bilateralItems(
        from readings: [MobilityReading],
        language: AppLanguage,
        units: UnitProfile,
        locale: Locale
    ) -> [ReportBilateralItem] {
        readings.map { reading in
            let asym = asymmetryPercent(left: reading.left, right: reading.right)
            return ReportBilateralItem(
                label: AppText.string("mobility.test.\(reading.test.rawValue)", language: language),
                leftValue: reading.left ?? 0,
                rightValue: reading.right ?? 0,
                leftText: mobilityValue(reading.left, test: reading.test, units: units, locale: locale),
                rightText: mobilityValue(reading.right, test: reading.test, units: units, locale: locale),
                asymmetryText: asym.map { "Δ " + formatPercent($0, locale: locale) },
                tone: asymmetryTone(asym)
            )
        }
    }

    private static func latestOnlyNote(shown: Int, total: Int, language: AppLanguage) -> ReportBlock? {
        guard total > shown else { return nil }
        let text = String(format: AppText.string("report.latestOnly", language: language), shown, total)
        return .note(text)
    }

    private static func appendClosingBlocks(
        to blocks: inout [ReportBlock],
        options: ReportExportOptions,
        generatedAt: Date,
        language: AppLanguage,
        locale: Locale
    ) {
        let comment = options.coachComment.trimmingCharacters(in: .whitespacesAndNewlines)
        let coach = options.branding.coachName.trimmingCharacters(in: .whitespacesAndNewlines)
        let org = options.branding.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let showSig = !comment.isEmpty || (options.includeSignature && (!coach.isEmpty || !org.isEmpty))
        if showSig {
            blocks.append(.signature(ReportSignatureBlock(
                notesTitle: comment.isEmpty ? nil : AppText.string("report.section.coachNotes", language: language),
                notes: comment.isEmpty ? nil : comment,
                signedBy: options.includeSignature && !coach.isEmpty ? coach : nil,
                organization: options.includeSignature && !org.isEmpty ? org : nil,
                dateText: options.includeSignature ? shortDate(generatedAt, locale: locale) : nil
            )))
        }
        blocks.append(.callout(ReportCallout(
            text: AppText.string("report.disclaimer", language: language),
            tone: .neutral,
            compact: true
        )))
    }

    private static func pickDominantTrendSeries(from measurements: [SavedMeasurement]) -> (protocolKey: SavedProtocol, side: String?, items: [SavedMeasurement]) {
        struct SeriesKey: Hashable {
            let protocolKey: SavedProtocol
            let side: String
        }
        let verticalWithHeight = measurements.filter {
            $0.protocolKey != .horizontal && $0.metrics.contains(where: { $0.key.uppercased() == "HEIGHT_CM" })
        }
        let grouped = Dictionary(grouping: verticalWithHeight) {
            SeriesKey(protocolKey: $0.protocolKey, side: $0.side ?? "")
        }
        let eligible = grouped.filter { $0.value.count >= 2 }
        if !eligible.isEmpty {
            if let cmj = eligible.filter({ $0.key.protocolKey == .cmj })
                .max(by: { $0.value.count != $1.value.count ? $0.value.count < $1.value.count : $0.key.side > $1.key.side }) {
                return (.cmj, cmj.key.side.isEmpty ? nil : cmj.key.side, cmj.value)
            }
            if let sj = eligible.filter({ $0.key.protocolKey == .sj })
                .max(by: { $0.value.count != $1.value.count ? $0.value.count < $1.value.count : $0.key.side > $1.key.side }) {
                return (.sj, sj.key.side.isEmpty ? nil : sj.key.side, sj.value)
            }
            if let best = eligible.max(by: { lhs, rhs in
                if lhs.value.count != rhs.value.count { return lhs.value.count < rhs.value.count }
                if lhs.key.protocolKey.rawValue != rhs.key.protocolKey.rawValue {
                    return lhs.key.protocolKey.rawValue > rhs.key.protocolKey.rawValue
                }
                return lhs.key.side > rhs.key.side
            }) {
                return (best.key.protocolKey, best.key.side.isEmpty ? nil : best.key.side, best.value)
            }
        }
        return (.cmj, nil, [])
    }

    private static func buildPersonalRecords(from measurements: [SavedMeasurement]) -> [(protocolKey: SavedProtocol, side: String?, metric: SavedMetric, date: Date)] {
        struct PRKey: Hashable { let protocolKey: SavedProtocol; let side: String }
        let grouped = Dictionary(grouping: measurements.filter { $0.protocolKey != .asymmetry }) {
            PRKey(protocolKey: $0.protocolKey, side: $0.side ?? "")
        }
        var prs: [(SavedProtocol, String?, SavedMetric, Date)] = []
        for (key, list) in grouped {
            if let best = list.compactMap({ m -> (SavedMeasurement, SavedMetric)? in
                guard let metric = ProtocolPresentation.primaryMetric(in: m.metrics, protocolKey: m.protocolKey),
                      metric.value.isFinite, metric.value > 0 else { return nil }
                return (m, metric)
            }).max(by: { $0.1.value < $1.1.value }) {
                prs.append((key.protocolKey, key.side.isEmpty ? nil : key.side, best.1, best.0.recordedAt))
            }
        }
        let order: [SavedProtocol] = [.cmj, .sj, .abalakov, .dropJump, .horizontal, .unilateral]
        return prs.sorted { lhs, rhs in
            let li = order.firstIndex(of: lhs.0) ?? order.count
            let ri = order.firstIndex(of: rhs.0) ?? order.count
            if li != ri { return li < ri }
            return (lhs.1 ?? "") < (rhs.1 ?? "")
        }
    }

    // MARK: - Athlete report

    static func athleteReport(
        snapshot: AthleteReportSnapshot,
        language: AppLanguage,
        units: UnitProfile,
        locale: Locale,
        periodTitle: String,
        includeNotes: Bool,
        angleTemplates: [AngleCustomTemplate] = [],
        angleImageItems: [ReportImageItem] = [],
        options: ReportExportOptions = .defaultPlain
    ) -> ReportDocument {
        let athlete = snapshot.athlete
        let title = AppText.string("report.title.athlete", language: language)
        let sections = options.athleteSections
        let effectiveNotes = includeNotes && options.includeNotes

        var meta: [String] = [periodTitle, "\(AppText.string("report.generated", language: language)) \(shortDate(snapshot.generatedAt, locale: locale))"]
        if let mass = athlete.weightKg {
            meta.append(formattedMetricParts(value: MeasurementPresentation.mass(mass, as: units.mass), unit: units.mass.rawValue, locale: locale).combined)
        }
        if let height = athlete.heightCm {
            meta.append(formattedShortLength(height, unit: units.shortLength, locale: locale).combined)
        }
        let statusText = AppText.string(athlete.archivedAt == nil ? "profiles.active" : "profiles.archived", language: language)
        var blocks: [ReportBlock] = [
            .heroBanner(ReportHeroBanner(
                badge: title,
                title: athlete.name,
                subtitle: nil,
                metadata: meta,
                statusLabel: statusText,
                statusTone: athlete.archivedAt == nil ? .positive : .neutral
            )),
        ]

        let showJumps = sections.contains(.jumps)
        let showEncoder = sections.contains(.encoder)
        let showMobility = sections.contains(.mobility)
        let showAngles = sections.contains(.angles)
        let showFvp = sections.contains(.fvp)

        let totalCount = (showJumps ? snapshot.totalMeasurementCount : 0)
            + (showMobility ? snapshot.totalMobilityCount : 0)
            + (showAngles ? snapshot.totalAngleCount : 0)
            + (showFvp ? snapshot.totalFVPCount : 0)
            + (showEncoder ? snapshot.totalEncoderCount : 0)

        let prs = showJumps ? buildPersonalRecords(from: snapshot.measurements) : []

        var kpis: [ReportMetricCard] = [
            ReportMetricCard(
                label: AppText.string("report.section.summary", language: language),
                value: "\(totalCount)",
                detail: periodTitle,
                tone: .accent
            ),
        ]
        if showJumps, let topJump = prs.first {
            let pName = AppText.string("protocol.\(topJump.protocolKey.rawValue)", language: language)
            kpis.append(ReportMetricCard(
                label: pName,
                value: metricText(topJump.metric, units: units, locale: locale),
                detail: shortDate(topJump.date, locale: locale),
                tone: .positive,
                deltaBadge: AppText.string("report.pr.badge", language: language),
                deltaTone: .positive
            ))
        }
        if showEncoder, let bestEncoder = snapshot.encoderRecords.max(by: { $0.bestMcvMps < $1.bestMcvMps }) {
            kpis.append(ReportMetricCard(
                label: AppText.string("encoder.bestMcv", language: language),
                value: formatSpeed(bestEncoder.bestMcvMps, units: units, locale: locale),
                detail: AppText.string("encoder.exercise.\(bestEncoder.exercise.rawValue.lowercased())", language: language),
                tone: .neutral
            ))
        }
        if showFvp, let latestFvp = snapshot.fvp.first {
            kpis.append(ReportMetricCard(
                label: AppText.string("fvp.f0", language: language),
                value: formattedMetricParts(value: latestFvp.f0N, unit: "N", locale: locale).combined,
                detail: latestFvp.pmaxW.map { formattedMetricParts(value: $0, unit: "W", locale: locale).combined },
                tone: .neutral
            ))
        }
        if kpis.count < 4, showMobility {
            kpis.append(ReportMetricCard(
                label: AppText.string("report.section.mobility", language: language),
                value: "\(snapshot.totalMobilityCount)",
                tone: .neutral
            ))
        }
        if kpis.count < 4, showAngles {
            kpis.append(ReportMetricCard(
                label: AppText.string("report.section.angles", language: language),
                value: "\(snapshot.totalAngleCount)",
                tone: .neutral
            ))
        }
        blocks.append(.kpiGrid(Array(kpis.prefix(4)), columns: min(4, max(2, kpis.count))))

        // Trend chart helper (real formatted date labels + mean reference line).
        let trendInfo = showJumps ? pickDominantTrendSeries(from: snapshot.measurements) : (.cmj, nil, [])
        let jumpTrendBlock: ReportBlock? = {
            guard trendInfo.items.count >= 2 else { return nil }
            let chronological = trendInfo.items.sorted { $0.recordedAt < $1.recordedAt }.suffix(16)
            var points: [ReportChartPoint] = []
            var dateLabels: [String] = []
            var values: [Double] = []
            for (idx, m) in chronological.enumerated() {
                guard let metric = m.metrics.first(where: { $0.key.uppercased() == "HEIGHT_CM" }) else { continue }
                let displayValue = MeasurementPresentation.shortLength(metric.value, as: units.shortLength)
                points.append(ReportChartPoint(x: Double(idx + 1), y: displayValue, label: nil))
                dateLabels.append(compactDate(m.recordedAt, locale: locale))
                values.append(displayValue)
            }
            guard points.count >= 2 else { return nil }
            let mean = values.reduce(0, +) / Double(values.count)
            let pLabel = AppText.string("protocol.\(trendInfo.protocolKey.rawValue)", language: language)
            let seg = ReportChartSegment(
                x1: 1, y1: mean, x2: Double(points.count), y2: mean,
                label: "\(AppText.string("comparison.average", language: language)): \(mean.formatted(.number.precision(.fractionLength(1)).locale(locale)))",
                dashed: true, tone: .neutral
            )
            return .lineChart(ReportLineChart(
                title: "\(AppText.string("report.chart.jumpTrend", language: language)) · \(pLabel)",
                subtitle: units.shortLength.rawValue,
                xAxisLabel: AppText.string("history.date", language: language),
                yAxisLabel: units.shortLength.rawValue,
                points: points,
                connectPoints: true,
                segments: [seg],
                xTickLabels: dateLabels
            ))
        }()

        // PRs table block.
        let prTableBlock: ReportBlock? = {
            guard !prs.isEmpty else { return nil }
            let rows: [[ReportTableCell]] = prs.prefix(8).map { item in
                var pName = AppText.string("protocol.\(item.protocolKey.rawValue)", language: language)
                if let side = item.side {
                    pName += " · " + AppText.string(side == "LEFT" ? "jumps.setup.left" : "jumps.setup.right", language: language)
                }
                return [
                    ReportTableCell(text: pName, isBold: true),
                    ReportTableCell(text: metricText(item.metric, units: units, locale: locale), tone: .positive, isBold: true),
                    ReportTableCell(text: shortDate(item.date, locale: locale), tone: .neutral),
                ]
            }
            return .richTable(ReportRichTable(
                headers: [
                    AppText.string("history.protocol", language: language),
                    AppText.string("report.pr.badge", language: language),
                    AppText.string("history.date", language: language),
                ],
                rows: rows,
                columnWeights: [1.5, 1.0, 0.9],
                alignments: [.leading, .trailing, .trailing]
            ))
        }()

        // Executive 1-Page layout (P2).
        if options.layoutMode == .executiveOnePage {
            if totalCount == 0 {
                blocks.append(.callout(ReportCallout(text: AppText.string("report.noData", language: language), tone: .neutral)))
                appendClosingBlocks(to: &blocks, options: options, generatedAt: snapshot.generatedAt, language: language, locale: locale)
                return ReportDocument(title: title, subtitle: athlete.name, blocks: blocks)
            }
            let compactPrBlock: ReportBlock? = {
                guard !prs.isEmpty else { return nil }
                let rows: [[ReportTableCell]] = prs.prefix(4).map { item in
                    var pName = AppText.string("protocol.\(item.protocolKey.rawValue)", language: language)
                    if let side = item.side {
                        pName += " · " + AppText.string(side == "LEFT" ? "jumps.setup.left" : "jumps.setup.right", language: language)
                    }
                    return [
                        ReportTableCell(text: pName, isBold: true),
                        ReportTableCell(text: metricText(item.metric, units: units, locale: locale), tone: .positive, isBold: true),
                        ReportTableCell(text: shortDate(item.date, locale: locale), tone: .neutral),
                    ]
                }
                return .richTable(ReportRichTable(
                    headers: [
                        AppText.string("history.protocol", language: language),
                        AppText.string("report.pr.badge", language: language),
                        AppText.string("history.date", language: language),
                    ],
                    rows: rows,
                    columnWeights: [1.5, 1.0, 0.9],
                    alignments: [.leading, .trailing, .trailing]
                ))
            }()
            let rightCol: [ReportBlock] = {
                var r: [ReportBlock] = []
                if let prBlock = compactPrBlock {
                    r.append(.heading(AppText.string("report.section.personalRecords", language: language)))
                    r.append(prBlock)
                }
                if showMobility, let latestMob = snapshot.mobility.first, !latestMob.readings.isEmpty {
                    r.append(.heading(AppText.string("report.section.mobility", language: language)))
                    r.append(.bilateralBars(Array(bilateralItems(from: latestMob.readings, language: language, units: units, locale: locale).prefix(2))))
                }
                return r
            }()
            if let trend = jumpTrendBlock, !rightCol.isEmpty {
                blocks.append(.columns(left: [trend], right: rightCol, split: 0.54, gap: 12))
            } else if let trend = jumpTrendBlock {
                blocks.append(trend)
            } else if !rightCol.isEmpty {
                blocks.append(contentsOf: rightCol)
            }
            if showJumps, let asymGroup = BilateralComparisonGrouper.latestCompleteGroup(measurements: snapshot.measurements, athleteID: athlete.id),
               let bestPair = asymGroup.best {
                blocks.append(.bilateralBars([
                    ReportBilateralItem(
                        label: AppText.string("bilateral.asymmetry", language: language),
                        leftValue: bestPair.leftValue,
                        rightValue: bestPair.rightValue,
                        leftText: formatBilateralJumpValue(bestPair.leftValue, group: asymGroup, units: units, locale: locale),
                        rightText: formatBilateralJumpValue(bestPair.rightValue, group: asymGroup, units: units, locale: locale),
                        asymmetryText: "Δ " + formatPercent(bestPair.asymmetryPercent, locale: locale),
                        tone: asymmetryTone(bestPair.asymmetryPercent)
                    ),
                ]))
            }
            if effectiveNotes, let notes = athlete.notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                blocks.append(.callout(ReportCallout(
                    title: AppText.string("profiles.notes", language: language),
                    text: String(notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(320)),
                    tone: .neutral,
                    compact: true
                )))
            }
            appendClosingBlocks(to: &blocks, options: options, generatedAt: snapshot.generatedAt, language: language, locale: locale)
            return ReportDocument(title: title, subtitle: athlete.name, blocks: blocks)
        }

        // Complete multi-page layout.
        if effectiveNotes, let notes = athlete.notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            blocks.append(.callout(ReportCallout(
                title: AppText.string("profiles.notes", language: language),
                text: notes.trimmingCharacters(in: .whitespacesAndNewlines),
                tone: .neutral
            )))
        }

        if let prBlock = prTableBlock {
            blocks.append(.keepTogether([
                .heading(AppText.string("report.section.personalRecords", language: language)),
                prBlock,
            ]))
        }

        if showJumps, let asymGroup = BilateralComparisonGrouper.latestCompleteGroup(measurements: snapshot.measurements, athleteID: athlete.id),
           let bestPair = asymGroup.best {
            blocks.append(.bilateralBars([
                ReportBilateralItem(
                    label: AppText.string(SavedProtocol.unilateral.titleKey, language: language) + " · " + AppText.string("bilateral.asymmetry", language: language),
                    leftValue: bestPair.leftValue,
                    rightValue: bestPair.rightValue,
                    leftText: formatBilateralJumpValue(bestPair.leftValue, group: asymGroup, units: units, locale: locale),
                    rightText: formatBilateralJumpValue(bestPair.rightValue, group: asymGroup, units: units, locale: locale),
                    asymmetryText: "Δ " + formatPercent(bestPair.asymmetryPercent, locale: locale),
                    tone: asymmetryTone(bestPair.asymmetryPercent)
                ),
            ]))
        }

        if let trend = jumpTrendBlock {
            blocks.append(trend)
        }

        var anyData = false

        if showJumps && !snapshot.measurements.isEmpty {
            anyData = true
            blocks.append(.heading(AppText.string("report.section.results", language: language)))
            var headers = [
                AppText.string("history.date", language: language),
                AppText.string("history.protocol", language: language),
                AppText.string("report.column.primary", language: language),
                AppText.string("report.column.secondary", language: language),
            ]
            var weights = [0.85, 1.35, 1.0, 1.45]
            var aligns: [ReportTextAlignment] = [.leading, .leading, .trailing, .trailing]
            if effectiveNotes {
                headers.append(AppText.string("history.notes", language: language))
                weights.append(1.2)
                aligns.append(.leading)
            }
            let rows: [[ReportTableCell]] = snapshot.measurements.map { measurement in
                let sorted = measurement.metrics.sorted { $0.ordinal < $1.ordinal }
                let primary = ProtocolPresentation.primaryMetric(in: sorted, protocolKey: measurement.protocolKey) ?? sorted.first
                let secondaryText = sorted
                    .filter { $0.key != primary?.key }
                    .prefix(2)
                    .map { metricText($0, units: units, locale: locale) }
                    .joined(separator: " · ")
                var row: [ReportTableCell] = [
                    ReportTableCell(text: shortDate(measurement.recordedAt, locale: locale)),
                    ReportTableCell(text: protocolText(measurement, language: language, units: units, locale: locale)),
                    ReportTableCell(text: primary.map { metricText($0, units: units, locale: locale) } ?? "—", isBold: true),
                    ReportTableCell(text: secondaryText.isEmpty ? "—" : secondaryText, tone: .neutral),
                ]
                if effectiveNotes {
                    row.append(ReportTableCell(text: notesText(measurement.notes, includeNotes: true, limit: 70), tone: .neutral))
                }
                return row
            }
            blocks.append(.richTable(ReportRichTable(headers: headers, rows: rows, columnWeights: weights, alignments: aligns)))
            if let note = latestOnlyNote(shown: snapshot.measurements.count, total: snapshot.totalMeasurementCount, language: language) {
                blocks.append(note)
            }
        }

        if showMobility && !snapshot.mobility.isEmpty {
            anyData = true
            blocks.append(.heading(AppText.string("report.section.mobility", language: language)))
            if let latest = snapshot.mobility.first, !latest.readings.isEmpty {
                blocks.append(.bilateralBars(bilateralItems(from: latest.readings, language: language, units: units, locale: locale)))
            }
            if snapshot.mobility.count > 1 {
                var rows: [[ReportTableCell]] = []
                for evaluation in snapshot.mobility {
                    for reading in evaluation.readings {
                        let asym = asymmetryPercent(left: reading.left, right: reading.right)
                        rows.append([
                            ReportTableCell(text: shortDate(evaluation.createdAt, locale: locale)),
                            ReportTableCell(text: AppText.string("mobility.test.\(reading.test.rawValue)", language: language)),
                            ReportTableCell(text: mobilityValue(reading.left, test: reading.test, units: units, locale: locale)),
                            ReportTableCell(text: mobilityValue(reading.right, test: reading.test, units: units, locale: locale)),
                            ReportTableCell(
                                text: asym.map { formatPercent($0, locale: locale) } ?? "—",
                                tone: asymmetryTone(asym),
                                isBadge: asym != nil
                            ),
                        ])
                    }
                }
                blocks.append(.richTable(ReportRichTable(
                    headers: [
                        AppText.string("history.date", language: language),
                        AppText.string("report.column.test", language: language),
                        AppText.string("history.left", language: language),
                        AppText.string("history.right", language: language),
                        AppText.string("report.asymmetry", language: language),
                    ],
                    rows: rows,
                    columnWeights: [0.85, 1.9, 0.75, 0.75, 0.85],
                    alignments: [.leading, .leading, .trailing, .trailing, .center]
                )))
            }
            if let note = latestOnlyNote(shown: snapshot.mobility.count, total: snapshot.totalMobilityCount, language: language) {
                blocks.append(note)
            }
        }

        if showAngles && !snapshot.angles.isEmpty {
            anyData = true
            blocks.append(.heading(AppText.string("report.section.angles", language: language)))
            if !angleImageItems.isEmpty {
                blocks.append(.imageGrid(angleImageItems, columns: angleImageItems.count == 1 ? 1 : 2, maxHeight: 165))
            }
            let rows: [[ReportTableCell]] = snapshot.angles.map { analysis in
                let titleText = resolvedAngleTitle(for: analysis, templates: angleTemplates, language: language)
                let formulaText = AppText.string("angles.formula.\(analysis.effectiveFormula.rawValue)", language: language)
                let readingSummaries: [String] = analysis.frames.sorted(by: { $0.ordinal < $1.ordinal }).flatMap { frame in
                    frame.marks.sorted(by: { $0.ordinal < $1.ordinal }).compactMap { mark -> String? in
                        guard let reading = savedAngleReading(mark: mark, formula: analysis.effectiveFormula, locale: locale, language: language) else { return nil }
                        return "#\(frame.assignedFrameIndex + 1) \(mark.name): \(reading.text)"
                    }
                }
                return [
                    ReportTableCell(text: shortDate(analysis.createdAt, locale: locale)),
                    ReportTableCell(text: titleText, isBold: true),
                    ReportTableCell(text: formulaText, tone: .neutral),
                    ReportTableCell(text: readingSummaries.isEmpty ? "—" : readingSummaries.joined(separator: " · ")),
                ]
            }
            blocks.append(.richTable(ReportRichTable(
                headers: [
                    AppText.string("history.date", language: language),
                    AppText.string("report.field.analysis", language: language),
                    AppText.string("report.field.formula", language: language),
                    AppText.string("report.column.result", language: language),
                ],
                rows: rows,
                columnWeights: [0.85, 1.35, 1.1, 2.2],
                alignments: [.leading, .leading, .leading, .leading]
            )))
            if let note = latestOnlyNote(shown: snapshot.angles.count, total: snapshot.totalAngleCount, language: language) {
                blocks.append(note)
            }
        }

        if showFvp && !snapshot.fvp.isEmpty {
            anyData = true
            blocks.append(.heading(AppText.string("report.section.fvp", language: language)))
            let rows: [[ReportTableCell]] = snapshot.fvp.map { assessment in
                let qualityState = savedFvpQualityState(assessment)
                let qTone: ReportTone = {
                    switch qualityState {
                    case .profile: return .positive
                    case .conditional: return .warning
                    case .diagnostic: return .accent
                    case .incomplete: return .critical
                    }
                }()
                return [
                    ReportTableCell(text: shortDate(assessment.recordedAt, locale: locale)),
                    ReportTableCell(text: AppText.string("protocol.\(assessment.fvpProtocol.rawValue)", language: language)),
                    ReportTableCell(text: formattedMetricParts(value: assessment.f0N, unit: "N", locale: locale).combined, isBold: true),
                    ReportTableCell(text: assessment.v0Mps.map { formatSpeed($0, units: units, locale: locale) } ?? "—"),
                    ReportTableCell(text: assessment.pmaxW.map { formattedMetricParts(value: $0, unit: "W", locale: locale).combined } ?? "—"),
                    ReportTableCell(text: AppText.string("fvp.quality.\(qualityState.rawValue.lowercased())", language: language), tone: qTone, isBadge: true),
                ]
            }
            blocks.append(.richTable(ReportRichTable(
                headers: [
                    AppText.string("history.date", language: language),
                    AppText.string("history.protocol", language: language),
                    AppText.string("fvp.f0", language: language),
                    AppText.string("fvp.v0", language: language),
                    AppText.string("fvp.pmax", language: language),
                    AppText.string("report.column.quality", language: language),
                ],
                rows: rows,
                columnWeights: [0.85, 0.85, 1.0, 0.95, 1.0, 1.05],
                alignments: [.leading, .leading, .trailing, .trailing, .trailing, .center]
            )))
            if let note = latestOnlyNote(shown: snapshot.fvp.count, total: snapshot.totalFVPCount, language: language) {
                blocks.append(note)
            }
        }

        if showEncoder && !snapshot.encoderRecords.isEmpty {
            anyData = true
            blocks.append(.heading(AppText.string("report.section.encoder", language: language)))
            // Evolution chart for the most frequent exercise.
            let byExercise = Dictionary(grouping: snapshot.encoderRecords) { $0.exercise }
            if let topEx = byExercise.max(by: { $0.value.count < $1.value.count }), topEx.value.count >= 2 {
                let chron = topEx.value.sorted { $0.date < $1.date }.suffix(14)
                let pts = chron.enumerated().map { idx, r in
                    ReportChartPoint(x: Double(idx + 1), y: MeasurementPresentation.speed(r.bestMcvMps, as: units.speed))
                }
                let xLabels = chron.map { compactDate($0.date, locale: locale) }
                let exName = AppText.string("encoder.exercise.\(topEx.key.rawValue.lowercased())", language: language)
                blocks.append(.lineChart(ReportLineChart(
                    title: "\(AppText.string("report.chart.encoderTrend", language: language)) · \(exName)",
                    subtitle: speedUnit(units),
                    xAxisLabel: AppText.string("history.date", language: language),
                    yAxisLabel: speedUnit(units),
                    points: pts,
                    connectPoints: true,
                    xTickLabels: xLabels
                )))
            }
            let rows: [[ReportTableCell]] = snapshot.encoderRecords.map { record in
                [
                    ReportTableCell(text: shortDate(record.date, locale: locale)),
                    ReportTableCell(text: AppText.string("encoder.exercise.\(record.exercise.rawValue.lowercased())", language: language)),
                    ReportTableCell(text: formattedMetricParts(
                        value: MeasurementPresentation.mass(record.loadKg, as: units.mass),
                        unit: units.mass.rawValue, locale: locale
                    ).combined),
                    ReportTableCell(text: formatSpeed(record.bestMcvMps, units: units, locale: locale), isBold: true),
                ]
            }
            blocks.append(.richTable(ReportRichTable(
                headers: [
                    AppText.string("history.date", language: language),
                    AppText.string("encoder.exercise", language: language),
                    AppText.string("encoder.loadLabel", language: language),
                    AppText.string("encoder.bestMcv", language: language),
                ],
                rows: rows,
                columnWeights: [0.9, 1.6, 1.0, 1.3],
                alignments: [.leading, .leading, .trailing, .trailing]
            )))
            if snapshot.totalEncoderCount > snapshot.bestMcvEncoderCount {
                blocks.append(.note(AppText.string("report.encoderBestOnly", language: language)))
            }
            if let note = latestOnlyNote(shown: snapshot.encoderRecords.count, total: snapshot.bestMcvEncoderCount, language: language) {
                blocks.append(note)
            }
        }

        if !anyData {
            blocks.append(.callout(ReportCallout(text: AppText.string("report.noData", language: language), tone: .neutral)))
        }
        appendClosingBlocks(to: &blocks, options: options, generatedAt: snapshot.generatedAt, language: language, locale: locale)
        return ReportDocument(title: title, subtitle: athlete.name, blocks: blocks)
    }

    // MARK: - Measurement session report

    static func measurementReport(
        measurement: SavedMeasurement,
        athlete: Athlete?,
        temporal: SavedTemporalAnalysis?,
        horizontal: SavedHorizontalSpatialData?,
        language: AppLanguage,
        units: UnitProfile,
        locale: Locale,
        includeNotes: Bool,
        notesOverride: String? = nil,
        context: MeasurementReportContext? = nil,
        options: ReportExportOptions = .defaultPlain
    ) -> ReportDocument {
        let title = AppText.string("report.title.measurement", language: language)
        let proto = protocolText(measurement, language: language, units: units, locale: locale)
        let statusLabel: String? = {
            if context?.isPersonalRecord == true {
                return AppText.string("report.pr.badge", language: language)
            }
            if context?.isTiedRecord == true {
                return AppText.string("jumps.result.tiedPR", language: language)
            }
            if context?.isFirstRecord == true {
                return AppText.string("jumps.result.firstRecord", language: language)
            }
            if measurement.protocolKey == .horizontal {
                return horizontal == nil
                    ? AppText.string("horizontal.method.direct", language: language)
                    : AppText.string("horizontal.calibration", language: language)
            }
            return nil
        }()
        var meta: [String] = [longDate(measurement.recordedAt, locale: locale)]
        if let mass = athlete?.weightKg, mass.isFinite, mass > 0 {
            meta.append(formattedMetricParts(value: MeasurementPresentation.mass(mass, as: units.mass), unit: units.mass.rawValue, locale: locale).combined)
        }
        if let fps = context?.detectedFps, fps > 0 {
            meta.append("\(fps) fps")
        }
        var blocks: [ReportBlock] = [
            .heroBanner(ReportHeroBanner(
                badge: title,
                title: proto,
                subtitle: athlete?.name,
                metadata: meta,
                statusLabel: statusLabel,
                statusTone: context?.isPersonalRecord == true ? .positive : .accent
            )),
        ]

        let sortedMetrics = measurement.metrics.sorted { $0.ordinal < $1.ordinal }
        let primaryMetric = ProtocolPresentation.primaryMetric(in: sortedMetrics, protocolKey: measurement.protocolKey) ?? sortedMetrics.first
        let heightCalc = temporal.flatMap { JumpHeightCalculation(events: $0.events, metrics: measurement.metrics, locale: locale) }

        if let primary = primaryMetric {
            var badges: [ReportMetricBadge] = []
            if context?.isPersonalRecord == true {
                badges.append(ReportMetricBadge(text: AppText.string("report.pr.badge", language: language), tone: .positive))
            } else if context?.isTiedRecord == true {
                badges.append(ReportMetricBadge(text: AppText.string("jumps.result.tiedPR", language: language), tone: .neutral))
            } else if context?.isFirstRecord == true {
                badges.append(ReportMetricBadge(text: AppText.string("jumps.result.firstRecord", language: language), tone: .neutral))
            } else if let gap = context?.deltaFromBestText {
                badges.append(ReportMetricBadge(text: String(format: AppText.string("report.jump.vsPR", language: language), gap), tone: .neutral))
            }
            if let dPrev = context?.deltaPercentVsPrevious {
                badges.append(ReportMetricBadge(
                    text: "\(formatSignedDelta(dPrev, locale: locale)) \(AppText.string("report.delta.vsPrev", language: language))",
                    tone: deltaTone(dPrev)
                ))
            }
            if let dMean = context?.deltaPercentVsMean {
                badges.append(ReportMetricBadge(
                    text: "\(formatSignedDelta(dMean, locale: locale)) \(AppText.string("report.delta.vs30d", language: language))",
                    tone: deltaTone(dMean)
                ))
            }

            let heroSub: String? = {
                var parts: [String] = []
                if let m = heightCalc?.meters { parts.append(m) }
                if let fps = context?.detectedFps, fps > 0 { parts.append("\(fps) fps") }
                return parts.isEmpty ? nil : parts.joined(separator: " · ")
            }()

            let trendPts = context?.trendPoints ?? []
            if trendPts.count >= 2 {
                let heroCard = ReportHeroMetric(
                    label: metricName(primary.key, language: language),
                    value: metricText(primary, units: units, locale: locale),
                    uncertainty: context?.uncertaintyText,
                    subtitle: heroSub,
                    badges: badges,
                    tone: .accent,
                    compact: false
                )
                let unitStr = formattedMetricParts(primary, units: units, locale: locale).unitString
                let chron = trendPts.sorted { $0.date < $1.date }
                let points = chron.enumerated().map { idx, pt in
                    let isLast = idx == chron.count - 1
                    let dispVal = displayNumericValue(pt.value, unit: primary.unit, units: units)
                    let lbl = isLast ? dispVal.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) : nil
                    return ReportChartPoint(x: Double(idx + 1), y: dispVal, label: lbl)
                }
                let xLabels = chron.map { compactDate($0.date, locale: locale) }
                var segments: [ReportChartSegment] = []
                if let meanRaw = context?.trendMean {
                    let meanDisp = displayNumericValue(meanRaw, unit: primary.unit, units: units)
                    segments.append(ReportChartSegment(
                        x1: 1, y1: meanDisp, x2: Double(points.count), y2: meanDisp,
                        label: "\(AppText.string("comparison.average", language: language)): \(meanDisp.formatted(.number.precision(.fractionLength(1)).locale(locale)))",
                        dashed: true, tone: .neutral
                    ))
                }
                let trendChart = ReportLineChart(
                    title: "\(AppText.string("report.chart.jumpTrend", language: language)) · \(AppText.string(measurement.protocolKey.titleKey, language: language))",
                    subtitle: unitStr,
                    xAxisLabel: AppText.string("history.date", language: language),
                    yAxisLabel: unitStr,
                    points: points,
                    connectPoints: true,
                    segments: segments,
                    xTickLabels: xLabels
                )
                blocks.append(.columns(left: [.heroMetric(heroCard)], right: [.lineChart(trendChart)], split: 0.43, gap: 12))
            } else {
                blocks.append(.heroMetric(ReportHeroMetric(
                    label: metricName(primary.key, language: language),
                    value: metricText(primary, units: units, locale: locale),
                    uncertainty: context?.uncertaintyText,
                    subtitle: heroSub,
                    badges: badges,
                    tone: .accent,
                    compact: true
                )))
            }
        }

        // Secondary measured metrics (excluding primary).
        let secondaryMetrics = sortedMetrics.filter { $0.key != primaryMetric?.key }
        if !secondaryMetrics.isEmpty {
            let cards = secondaryMetrics.map { metric in
                ReportMetricCard(
                    label: metricName(metric.key, language: language),
                    value: metricText(metric, units: units, locale: locale),
                    tone: .neutral
                )
            }
            blocks.append(.kpiGrid(cards, columns: min(4, max(2, cards.count))))
        }

        // Estimated power/force metrics with explicit body mass transparency.
        if measurement.protocolKey != .horizontal {
            if let athlete, let mass = athlete.weightKg, mass.isFinite, mass > 0 {
                let estimates = JumpEstimates.calculate(
                    protocolKey: measurement.protocolKey,
                    metrics: measurement.metrics,
                    athlete: AthleteAnthropometrics(athlete: athlete)
                )
                let existingKeys = Set(measurement.metrics.map { $0.key.uppercased() })
                let newEstimates = estimates.filter { !existingKeys.contains($0.key.uppercased()) }
                if !newEstimates.isEmpty {
                    let massText = formattedMetricParts(value: MeasurementPresentation.mass(mass, as: units.mass), unit: units.mass.rawValue, locale: locale).combined
                    blocks.append(.note(String(format: AppText.string("report.jump.estimatesMass", language: language), massText)))
                    let estimateCards = newEstimates.map { metric in
                        ReportMetricCard(
                            label: metricName(metric.key, language: language),
                            value: metricText(metric, units: units, locale: locale),
                            tone: .neutral
                        )
                    }
                    blocks.append(.kpiGrid(estimateCards, columns: min(4, max(2, estimateCards.count))))
                }
            } else {
                blocks.append(.note(AppText.string("report.jump.missingMassForEstimates", language: language)))
            }
        }

        // Video key frames strip (when available and enabled).
        let keyFrames = context?.keyFrameItems ?? []
        if options.includeJumpPhotos && !keyFrames.isEmpty {
            let cols = min(3, max(1, keyFrames.count))
            blocks.append(.keepTogether([
                .heading(AppText.string("report.section.keyFrames", language: language)),
                .imageGrid(keyFrames, columns: cols, maxHeight: 128),
            ]))
        }

        // Visual phase timeline for temporal jumps.
        if let temporal, temporal.events.count >= 2 {
            let sortedEvents = temporal.events.sorted { $0.ptsUs < $1.ptsUs }
            let originPts = sortedEvents.first!.ptsUs
            let endPts = sortedEvents.last!.ptsUs
            let totalUs = max(1, endPts - originPts)
            let totalMs = Double(totalUs) / 1000.0
            let totalStr = "\(totalMs.formatted(.number.precision(.fractionLength(0)).locale(locale))) ms"

            var phases: [ReportPhaseSegment] = []
            for i in 0..<(sortedEvents.count - 1) {
                let a = sortedEvents[i]
                let b = sortedEvents[i + 1]
                let spanUs = max(0, b.ptsUs - a.ptsUs)
                guard spanUs > 0 else { continue }
                let ms = Double(spanUs) / 1000.0
                let durText = "\(ms.formatted(.number.precision(.fractionLength(0)).locale(locale))) ms"
                let (labelKey, tone): (String, ReportTone) = {
                    if a.kind == .takeoff && b.kind == .landing { return ("report.phase.flight", .accent) }
                    if a.kind == .initialContact && b.kind == .takeoff { return ("report.phase.contact", .warning) }
                    return ("report.phase.impulse", .positive)
                }()
                phases.append(ReportPhaseSegment(
                    label: AppText.string(labelKey, language: language),
                    durationText: durText,
                    fraction: Double(spanUs) / Double(totalUs),
                    tone: tone
                ))
            }

            let markers: [ReportPhaseMarker] = sortedEvents.map { ev in
                let deltaMs = Double(ev.ptsUs - originPts) / 1000.0
                let msStr = deltaMs == 0 ? "0 ms" : "+\(deltaMs.formatted(.number.precision(.fractionLength(0)).locale(locale))) ms"
                return ReportPhaseMarker(
                    label: eventLabel(ev.kind, language: language),
                    detailText: "#\(ev.frameIndex + 1) · \(msStr)",
                    position: Double(ev.ptsUs - originPts) / Double(totalUs)
                )
            }

            if !phases.isEmpty {
                let sub = String(format: AppText.string("report.phase.totalDuration", language: language), totalStr)
                blocks.append(.phaseTimeline(ReportPhaseTimeline(
                    title: AppText.string("report.section.phases", language: language),
                    subtitle: sub,
                    phases: phases,
                    markers: markers
                )))
            }
        }

        // Horizontal calibration summary (without raw pixel noise).
        if measurement.protocolKey == .horizontal {
            if let horizontal {
                let pxPerM = horizontal.calibration.metersPerPixel > 1e-9 ? (1.0 / horizontal.calibration.metersPerPixel) : 0
                let scaleText = pxPerM > 0
                    ? "\(pxPerM.formatted(.number.precision(.fractionLength(0...1)).locale(locale))) px/m"
                    : "—"
                blocks.append(.heading(AppText.string("horizontal.calibration", language: language)))
                blocks.append(.keyValues([
                    ReportKeyValue(
                        key: AppText.string("horizontal.referenceLength", language: language),
                        value: formattedMetricParts(
                            value: MeasurementPresentation.horizontalDistance(horizontal.calibration.referenceLengthM, as: units.horizontalDistance),
                            unit: units.horizontalDistance.rawValue,
                            locale: locale
                        ).combined
                    ),
                    ReportKeyValue(
                        key: AppText.string("report.jump.scalePxPerM", language: language),
                        value: scaleText
                    ),
                    ReportKeyValue(
                        key: AppText.string("report.column.method", language: language),
                        value: AppText.string("horizontal.calibration", language: language)
                    ),
                ]))
            } else {
                blocks.append(.callout(ReportCallout(text: AppText.string("horizontal.manual.detailNote", language: language), tone: .neutral, compact: true)))
            }
        }

        // Unilateral bilateral asymmetry bar with dominant leg.
        if let opp = context?.oppositeSide {
            let label = opp.dominantSideLabel.map {
                "\(AppText.string("bilateral.asymmetry", language: language)) · \(String(format: AppText.string("report.jump.dominantSide", language: language), $0))"
            } ?? AppText.string("bilateral.asymmetry", language: language)
            blocks.append(.bilateralBars([
                ReportBilateralItem(
                    label: label,
                    leftValue: opp.leftValue,
                    rightValue: opp.rightValue,
                    leftText: opp.leftText,
                    rightText: opp.rightText,
                    asymmetryText: "Δ " + formatPercent(opp.asymmetryPercent, locale: locale),
                    tone: asymmetryTone(opp.asymmetryPercent)
                ),
            ]))
        }

        // Physical formula + ±1-frame sensitivity card.
        if options.includeTechnicalDetails {
            var techLines: [String] = []
            if let calc = heightCalc {
                techLines.append("h = g · t² / 8 = \(calc.numerator) / 8 = \(calc.meters)  (\(calc.timeEquation))")
            }
            if let unc = context?.uncertaintyText {
                let fpsPart = context?.detectedFps.map { "\($0) fps" } ?? "—"
                techLines.append(String(format: AppText.string("report.jump.sensitivityLine", language: language), unc, fpsPart))
            }
            if !techLines.isEmpty {
                let lowFps = (context?.detectedFps).map { $0 <= 60 } ?? false
                blocks.append(.callout(ReportCallout(
                    title: AppText.string("report.section.calculationPrecision", language: language),
                    text: techLines.joined(separator: "\n"),
                    tone: lowFps ? .warning : .neutral,
                    compact: true
                )))
            }
        }

        let effectiveNotes = notesOverride ?? measurement.notes
        if includeNotes && options.includeNotes, let notes = effectiveNotes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            blocks.append(.callout(ReportCallout(
                title: AppText.string("history.notes", language: language),
                text: String(notes.prefix(2_000)),
                tone: .neutral,
                compact: true
            )))
        }
        appendClosingBlocks(to: &blocks, options: options, generatedAt: Date(), language: language, locale: locale)
        return ReportDocument(title: title, subtitle: athlete?.name, blocks: blocks)
    }

    // MARK: - Angle session report

    static func angleReport(
        analysis: SavedAngleAnalysis,
        athlete: Athlete?,
        language: AppLanguage,
        locale: Locale,
        angleTemplates: [AngleCustomTemplate] = [],
        frameImageItems: [ReportImageItem] = [],
        options: ReportExportOptions = .defaultPlain
    ) -> ReportDocument {
        let title = AppText.string("report.title.angle", language: language)
        let displayTitle = resolvedAngleTitle(for: analysis, templates: angleTemplates, language: language)
        let formulaText = AppText.string("angles.formula.\(analysis.effectiveFormula.rawValue)", language: language)
        let sideLabel = analysis.side.map { AppText.string($0.titleKey, language: language) }
        var blocks: [ReportBlock] = [
            .heroBanner(ReportHeroBanner(
                badge: title,
                title: displayTitle,
                subtitle: athlete?.name,
                metadata: [longDate(analysis.createdAt, locale: locale), formulaText],
                statusLabel: sideLabel,
                statusTone: .accent
            )),
        ]

        let frames = analysis.frames.sorted { $0.ordinal < $1.ordinal }
        let allReadings = frames.flatMap { frame in
            frame.marks.sorted(by: { $0.ordinal < $1.ordinal }).compactMap { mark in
                savedAngleReading(mark: mark, formula: analysis.effectiveFormula, locale: locale, language: language)?.degrees
            }
        }
        var kpis: [ReportMetricCard] = [
            ReportMetricCard(
                label: AppText.string("report.section.frames", language: language),
                value: "\(frames.count)",
                tone: .neutral
            ),
            ReportMetricCard(
                label: AppText.string("report.field.formula", language: language),
                value: formulaText,
                tone: .neutral
            ),
        ]
        if let firstDeg = allReadings.first {
            let formatted = firstDeg.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + "°"
            kpis.insert(ReportMetricCard(label: AppText.string("report.column.result", language: language), value: formatted, tone: .accent), at: 0)
        }
        if frames.count >= 2, let firstPts = frames.first?.assignedPtsUs, let lastPts = frames.last?.assignedPtsUs, lastPts > firstPts {
            kpis.append(ReportMetricCard(
                label: "Δt",
                value: AngleStopwatch.formatDelta(fromPtsUs: firstPts, toPtsUs: lastPts, locale: locale),
                tone: .positive
            ))
        }
        blocks.append(.kpiGrid(Array(kpis.prefix(4)), columns: min(4, max(2, kpis.count))))

        if !frameImageItems.isEmpty {
            let cols = frameImageItems.count == 1 ? 1 : 2
            let maxH: Double = frameImageItems.count == 1 ? 260 : 185
            blocks.append(.keepTogether([
                .heading(AppText.string("report.section.frames", language: language)),
                .imageGrid(frameImageItems, columns: cols, maxHeight: maxH),
            ]))
        }

        blocks.append(.heading(AppText.string("report.section.angles", language: language)))
        if frames.isEmpty {
            blocks.append(.callout(ReportCallout(text: AppText.string("report.noData", language: language), tone: .neutral)))
        } else {
            let originPts = frames.first?.assignedPtsUs ?? 0
            var rows: [[ReportTableCell]] = []
            for frame in frames {
                let relTime = AngleStopwatch.formatDelta(fromPtsUs: originPts, toPtsUs: frame.assignedPtsUs, locale: locale)
                let marks = frame.marks.sorted { $0.ordinal < $1.ordinal }
                if marks.isEmpty {
                    rows.append([
                        ReportTableCell(text: "#\(frame.assignedFrameIndex + 1)"),
                        ReportTableCell(text: relTime),
                        ReportTableCell(text: "—"),
                        ReportTableCell(text: "—"),
                        ReportTableCell(text: AppText.string("report.noMarks", language: language), tone: .neutral),
                    ])
                } else {
                    for mark in marks {
                        let name = mark.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let reading = savedAngleReading(mark: mark, formula: analysis.effectiveFormula, locale: locale, language: language)
                        rows.append([
                            ReportTableCell(text: "#\(frame.assignedFrameIndex + 1)"),
                            ReportTableCell(text: relTime),
                            ReportTableCell(text: name.isEmpty ? "—" : name, isBold: true),
                            ReportTableCell(text: reading?.text ?? "—", tone: .accent, isBold: true),
                            ReportTableCell(text: reading?.qualifier ?? "—", tone: reading?.qualifier != nil ? .accent : .neutral, isBadge: reading?.qualifier != nil),
                        ])
                    }
                }
            }
            blocks.append(.richTable(ReportRichTable(
                headers: [
                    AppText.string("jumps.video.frame", language: language),
                    "Δt",
                    AppText.string("report.field.analysis", language: language),
                    AppText.string("report.column.result", language: language),
                    AppText.string("report.column.quality", language: language),
                ],
                rows: rows,
                columnWeights: [0.65, 0.85, 1.5, 0.8, 1.2],
                alignments: [.trailing, .trailing, .leading, .trailing, .center]
            )))
        }
        appendClosingBlocks(to: &blocks, options: options, generatedAt: Date(), language: language, locale: locale)
        return ReportDocument(title: title, subtitle: athlete?.name, blocks: blocks)
    }

    // MARK: - Encoder session report

    static func encoderReport(
        session: SavedEncoderSession,
        athlete: Athlete?,
        language: AppLanguage,
        units: UnitProfile,
        locale: Locale,
        includeNotes: Bool,
        context: EncoderReportContext? = nil,
        options: ReportExportOptions = .defaultPlain
    ) -> ReportDocument {
        let title = AppText.string("report.title.encoder", language: language)
        let exercise = AppText.string("encoder.exercise.\(session.exercise.rawValue.lowercased())", language: language)
        let loadText = formattedMetricParts(
            value: MeasurementPresentation.mass(session.loadKg, as: units.mass),
            unit: units.mass.rawValue, locale: locale
        ).combined
        var blocks: [ReportBlock] = [
            .heroBanner(ReportHeroBanner(
                badge: title,
                title: exercise,
                subtitle: athlete?.name,
                metadata: [loadText, longDate(session.recordedAt, locale: locale)],
                statusLabel: "\(session.validRepetitions)/\(session.repetitions.count)",
                statusTone: session.validRepetitions > 0 ? .positive : .warning
            )),
        ]

        let sortedReps = session.repetitions.sorted { $0.ordinal < $1.ordinal }
        let validMcvs = sortedReps.filter { $0.quality == .valid }.compactMap { rep in
            rep.metrics.first(where: { $0.key == .mcv })?.value
        }
        let meanMcv = validMcvs.isEmpty ? nil : (validMcvs.reduce(0, +) / Double(validMcvs.count))
        let bestMcv = session.bestMcv ?? validMcvs.max()

        let kpis: [ReportMetricCard] = [
            ReportMetricCard(
                label: AppText.string("encoder.bestMcv", language: language),
                value: bestMcv.map { formatSpeed($0, units: units, locale: locale) } ?? "—",
                detail: context?.deltaPercentVsPrevious != nil ? AppText.string("report.delta.vsPrev", language: language) : nil,
                tone: .accent,
                deltaBadge: context?.deltaPercentVsPrevious.map { formatSignedDelta($0, locale: locale) },
                deltaTone: context?.deltaPercentVsPrevious.map { deltaTone($0) }
            ),
            ReportMetricCard(
                label: AppText.string("encoder.mcv", language: language),
                value: meanMcv.map { formatSpeed($0, units: units, locale: locale) } ?? "—",
                tone: .neutral
            ),
            ReportMetricCard(
                label: AppText.string("encoder.velocityLoss", language: language),
                value: session.setVelocityLoss.map { formattedMetricParts(value: $0, unit: "%", locale: locale).combined } ?? "—",
                tone: (session.setVelocityLoss ?? 0) >= 20 ? .warning : .positive
            ),
            ReportMetricCard(
                label: AppText.string("encoder.loadLabel", language: language),
                value: loadText,
                detail: "\(session.validRepetitions) \(AppText.string("encoder.repValid", language: language))",
                tone: .neutral
            ),
        ]
        blocks.append(.kpiGrid(kpis, columns: 4))

        // Vertical bar chart of MCV per repetition with mean & -20% fatigue threshold.
        let bars: [ReportBarItem] = sortedReps.compactMap { rep in
            guard let value = rep.metrics.first(where: { $0.key == .mcv })?.value, value > 0 else { return nil }
            let displayValue = MeasurementPresentation.speed(value, as: units.speed)
            let isBest = bestMcv.map { abs(value - $0) < 1e-6 } ?? false
            let tone: ReportTone = {
                switch rep.quality {
                case .valid: return isBest ? .accent : .positive
                case .uncertain: return .warning
                case .invalid: return .neutral
                }
            }()
            return ReportBarItem(
                label: "R\(rep.ordinal + 1)",
                value: displayValue,
                valueText: displayValue.formatted(.number.precision(.fractionLength(2)).locale(locale)),
                tone: tone
            )
        }
        if !bars.isEmpty {
            let meanDisplay = meanMcv.map { MeasurementPresentation.speed($0, as: units.speed) }
            let loss20Display = bestMcv.map { MeasurementPresentation.speed($0 * 0.80, as: units.speed) }
            blocks.append(.barChart(ReportBarChart(
                title: AppText.string("report.chart.encoderVelocity", language: language),
                subtitle: speedUnit(units),
                items: bars,
                referenceValue: meanDisplay,
                referenceLabel: meanMcv.map { formatSpeed($0, units: units, locale: locale) },
                orientation: .vertical,
                secondaryReferenceValue: loss20Display,
                secondaryReferenceLabel: "-20%",
                secondaryReferenceTone: .warning
            )))
        }

        if !sortedReps.isEmpty {
            let rows: [[ReportTableCell]] = sortedReps.map { rep in
                let (qualityKey, qTone): (String, ReportTone) = {
                    switch rep.quality {
                    case .valid: return ("encoder.repValid", .positive)
                    case .uncertain: return ("encoder.repUncertain", .warning)
                    case .invalid: return ("encoder.repInvalid", .neutral)
                    }
                }()
                let mcvVal = rep.metrics.first(where: { $0.key == .mcv })?.value
                let mcvText = mcvVal.map { formatSpeed($0, units: units, locale: locale) } ?? "—"
                let lossPct: Double? = {
                    guard let bestMcv, bestMcv > 1e-6, let mcvVal else { return nil }
                    return max(0, (bestMcv - mcvVal) / bestMcv * 100.0)
                }()
                let lossText = lossPct.map { $0 < 0.05 ? "0%" : "-\(formatPercent($0, locale: locale))" } ?? "—"
                let lossTone: ReportTone? = {
                    guard let lossPct else { return nil }
                    if lossPct >= 20 { return .critical }
                    if lossPct >= 10 { return .warning }
                    return .positive
                }()
                let peakText = rep.metrics.first(where: { $0.key == .peakVelocity })?.value.map {
                    formatSpeed($0, units: units, locale: locale)
                } ?? "—"
                let romText = rep.metrics.first(where: { $0.key == .rom })?.value.map {
                    formattedShortLength($0 * 100, unit: units.shortLength, locale: locale).combined
                } ?? "—"
                let sortedReasons = EncoderQualityReasonCatalog.sortedReasons(for: rep)
                let reasons = sortedReasons.isEmpty
                    ? "—"
                    : sortedReasons.map { AppText.string($0.localizationKey, language: language) }.joined(separator: ", ")
                return [
                    ReportTableCell(text: "\(rep.ordinal + 1)"),
                    ReportTableCell(text: AppText.string(qualityKey, language: language), tone: qTone, isBadge: true),
                    ReportTableCell(text: mcvText, isBold: true),
                    ReportTableCell(text: lossText, tone: lossTone),
                    ReportTableCell(text: peakText),
                    ReportTableCell(text: romText),
                    ReportTableCell(text: reasons, tone: .neutral),
                ]
            }
            blocks.append(.heading(AppText.string("encoder.repetitions", language: language)))
            blocks.append(.richTable(ReportRichTable(
                headers: [
                    AppText.string("encoder.repPrefix", language: language),
                    AppText.string("report.column.quality", language: language),
                    AppText.string("encoder.mcv", language: language),
                    AppText.string("report.column.velocityLoss", language: language),
                    "Vmax",
                    "ROM",
                    AppText.string("report.column.reasons", language: language),
                ],
                rows: rows,
                columnWeights: [0.4, 0.9, 0.85, 0.7, 0.8, 0.7, 1.35],
                alignments: [.trailing, .center, .trailing, .trailing, .trailing, .trailing, .leading]
            )))
        }
        if includeNotes && options.includeNotes, let notes = session.notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            blocks.append(.callout(ReportCallout(
                title: AppText.string("history.notes", language: language),
                text: String(notes.prefix(2_000)),
                tone: .neutral
            )))
        }
        appendClosingBlocks(to: &blocks, options: options, generatedAt: Date(), language: language, locale: locale)
        return ReportDocument(title: title, subtitle: athlete?.name, blocks: blocks)
    }

    // MARK: - Mobility report

    static func mobilityReport(
        evaluation: SavedMobilityEvaluation,
        athlete: Athlete?,
        language: AppLanguage,
        units: UnitProfile = .metric,
        locale: Locale,
        includeNotes: Bool,
        linkedImageItems: [ReportImageItem] = [],
        context: MobilityReportContext? = nil,
        options: ReportExportOptions = .defaultPlain
    ) -> ReportDocument {
        let title = AppText.string("report.title.mobility", language: language)
        let asymValues = evaluation.readings.compactMap { asymmetryPercent(left: $0.left, right: $0.right) }
        let balancedCount = asymValues.filter { $0 < 10 }.count
        let maxAsym = asymValues.max()

        var blocks: [ReportBlock] = [
            .heroBanner(ReportHeroBanner(
                badge: title,
                title: athlete?.name ?? title,
                subtitle: nil,
                metadata: [longDate(evaluation.createdAt, locale: locale)],
                statusLabel: maxAsym.map { formatPercent($0, locale: locale) },
                statusTone: asymmetryTone(maxAsym)
            )),
        ]

        let kpis: [ReportMetricCard] = [
            ReportMetricCard(
                label: AppText.string("report.column.test", language: language),
                value: "\(evaluation.readings.count)",
                tone: .accent
            ),
            ReportMetricCard(
                label: AppText.string("report.section.bilateral", language: language),
                value: "\(balancedCount)/\(asymValues.count)",
                tone: balancedCount == asymValues.count ? .positive : .warning
            ),
            ReportMetricCard(
                label: AppText.string("report.asymmetry", language: language),
                value: maxAsym.map { formatPercent($0, locale: locale) } ?? "—",
                tone: asymmetryTone(maxAsym)
            ),
        ]
        blocks.append(.kpiGrid(kpis, columns: 3))

        if !evaluation.readings.isEmpty {
            blocks.append(.heading(AppText.string("report.section.bilateral", language: language)))
            blocks.append(.bilateralBars(bilateralItems(from: evaluation.readings, language: language, units: units, locale: locale)))

            // Replace redundant duplicate table with real Progress vs Previous when available!
            if let prev = context?.previousEvaluation {
                let prevMap = Dictionary(uniqueKeysWithValues: prev.readings.map { ($0.test, $0) })
                let rows: [[ReportTableCell]] = evaluation.readings.map { reading in
                    let p = prevMap[reading.test]
                    let currAsym = asymmetryPercent(left: reading.left, right: reading.right)
                    let prevAsym = p.flatMap { asymmetryPercent(left: $0.left, right: $0.right) }
                    func fmtWithDelta(_ curr: Double?, _ old: Double?, test: MobilityTest) -> ReportTableCell {
                        let base = mobilityValue(curr, test: test, units: units, locale: locale)
                        guard let curr, let old else { return ReportTableCell(text: base) }
                        let diff = mobilityDisplayValue(curr - old, test: test, units: units)
                        let sign = diff > 0 ? "+" : ""
                        let dStr = sign + MobilityFormState.formatValue(diff, locale: locale, decimals: mobilityDisplayDecimals(for: test, units: units))
                        let dTone: ReportTone = diff > 0.05 ? .positive : (diff < -0.05 ? .warning : .neutral)
                        return ReportTableCell(text: "\(base) (\(dStr))", tone: dTone)
                    }
                    let asymDeltaText: String = {
                        guard let currAsym else { return "—" }
                        guard let prevAsym else { return formatPercent(currAsym, locale: locale) }
                        let d = currAsym - prevAsym
                        if abs(d) < 0.05 { return formatPercent(currAsym, locale: locale) }
                        let sign = d > 0 ? "+" : ""
                        return "\(formatPercent(currAsym, locale: locale)) (\(sign)\(formatPercent(d, locale: locale)))"
                    }()
                    return [
                        ReportTableCell(text: AppText.string("mobility.test.\(reading.test.rawValue)", language: language), isBold: true),
                        fmtWithDelta(reading.left, p?.left, test: reading.test),
                        fmtWithDelta(reading.right, p?.right, test: reading.test),
                        ReportTableCell(text: asymDeltaText, tone: asymmetryTone(currAsym), isBadge: currAsym != nil),
                    ]
                }
                blocks.append(.keepTogether([
                    .heading("\(AppText.string("report.section.progress", language: language)) · \(shortDate(prev.createdAt, locale: locale))"),
                    .richTable(ReportRichTable(
                        headers: [
                            AppText.string("report.column.test", language: language),
                            AppText.string("history.left", language: language),
                            AppText.string("history.right", language: language),
                            AppText.string("report.asymmetry", language: language),
                        ],
                        rows: rows,
                        columnWeights: [1.8, 1.15, 1.15, 1.2],
                        alignments: [.leading, .trailing, .trailing, .center]
                    )),
                ]))
            }
        }

        if !linkedImageItems.isEmpty {
            blocks.append(.keepTogether([
                .heading(AppText.string("report.section.angles", language: language)),
                .imageGrid(linkedImageItems, columns: linkedImageItems.count == 1 ? 1 : 2, maxHeight: 175),
            ]))
        }

        if includeNotes && options.includeNotes, !evaluation.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            blocks.append(.callout(ReportCallout(
                title: AppText.string("mobility.notes", language: language),
                text: String(evaluation.notes.prefix(2_000)),
                tone: .neutral
            )))
        }
        appendClosingBlocks(to: &blocks, options: options, generatedAt: Date(), language: language, locale: locale)
        return ReportDocument(title: title, subtitle: athlete?.name, blocks: blocks)
    }

    // MARK: - Force–Velocity Profile report

    static func fvpReport(
        assessment: SavedFvpAssessment,
        athlete: Athlete?,
        language: AppLanguage,
        units: UnitProfile,
        locale: Locale,
        includeNotes: Bool,
        context: FvpReportContext? = nil,
        options: ReportExportOptions = .defaultPlain
    ) -> ReportDocument {
        let title = AppText.string("report.title.fvp", language: language)
        let proto = AppText.string("protocol.\(assessment.fvpProtocol.rawValue)", language: language)
        let qualityState = savedFvpQualityState(assessment)
        let qualityTone: ReportTone = {
            switch qualityState {
            case .profile: return .positive
            case .conditional: return .warning
            case .diagnostic: return .accent
            case .incomplete: return .critical
            }
        }()
        var sfvOpt: Double?
        var imbalance: Double?
        if let pmax = assessment.pmaxW, assessment.sfvNsPerM > 0, !assessment.conditions.isEmpty {
            let meanPushOff = assessment.conditions.reduce(0.0) { $0 + $1.pushOffM } / Double(assessment.conditions.count)
            if let opt = fvpOptimalSlopeNsPerM(pmaxW: pmax, bodyMassKg: assessment.bodyMassKg, pushOffM: meanPushOff) {
                sfvOpt = opt
                imbalance = (assessment.sfvNsPerM - opt) / opt * 100.0
            }
        }

        func relDelta(_ curr: Double?, _ prev: Double?) -> String? {
            guard let curr, let prev, prev > 1e-6 else { return nil }
            return formatSignedDelta((curr - prev) / prev * 100.0, locale: locale)
        }
        func relTone(_ curr: Double?, _ prev: Double?) -> ReportTone? {
            guard let curr, let prev, prev > 1e-6 else { return nil }
            return deltaTone((curr - prev) / prev * 100.0)
        }

        var blocks: [ReportBlock] = [
            .heroBanner(ReportHeroBanner(
                badge: title,
                title: proto,
                subtitle: athlete?.name,
                metadata: [
                    formattedMetricParts(value: MeasurementPresentation.mass(assessment.bodyMassKg, as: units.mass), unit: units.mass.rawValue, locale: locale).combined,
                    longDate(assessment.recordedAt, locale: locale),
                ],
                statusLabel: AppText.string("fvp.quality.\(qualityState.rawValue.lowercased())", language: language),
                statusTone: qualityTone
            )),
        ]

        let prev = context?.previousAssessment
        let kpis: [ReportMetricCard] = [
            ReportMetricCard(
                label: AppText.string("fvp.f0", language: language),
                value: formattedMetricParts(value: assessment.f0N, unit: "N", locale: locale).combined,
                detail: assessment.f0RelNPerKg.map { $0.formatted(.number.precision(.fractionLength(1)).locale(locale)) + " N/kg" },
                tone: .accent,
                deltaBadge: relDelta(assessment.f0N, prev?.f0N),
                deltaTone: relTone(assessment.f0N, prev?.f0N)
            ),
            ReportMetricCard(
                label: AppText.string("fvp.v0", language: language),
                value: assessment.v0Mps.map { formatSpeed($0, units: units, locale: locale) } ?? "—",
                tone: .neutral,
                deltaBadge: relDelta(assessment.v0Mps, prev?.v0Mps),
                deltaTone: relTone(assessment.v0Mps, prev?.v0Mps)
            ),
            ReportMetricCard(
                label: AppText.string("fvp.pmax", language: language),
                value: assessment.pmaxW.map { formattedMetricParts(value: $0, unit: "W", locale: locale).combined } ?? "—",
                detail: assessment.pmaxRelWPerKg.map { $0.formatted(.number.precision(.fractionLength(1)).locale(locale)) + " W/kg" },
                tone: .positive,
                deltaBadge: relDelta(assessment.pmaxW, prev?.pmaxW),
                deltaTone: relTone(assessment.pmaxW, prev?.pmaxW)
            ),
            ReportMetricCard(
                label: "R²",
                value: assessment.r2.map { $0.formatted(.number.precision(.fractionLength(2)).locale(locale)) } ?? "—",
                detail: imbalance.map { ($0 > 0 ? "+" : "") + formatPercent($0, locale: locale) },
                tone: imbalance.map { abs($0) > 10 ? .warning : .positive } ?? .neutral
            ),
        ]
        blocks.append(.kpiGrid(kpis, columns: 4))

        let sUnit = speedUnit(units)
        let points: [ReportChartPoint] = assessment.conditions.compactMap { condition in
            guard let res = try? fvpJumpPoint(massKg: condition.totalMassKg, heightM: condition.selectedHeightM, pushOffM: condition.pushOffM) else { return nil }
            let addedDisplay = MeasurementPresentation.mass(condition.addedLoadKg, as: units.mass)
            let loadLabel = "+\(addedDisplay.formatted(.number.precision(.fractionLength(0)).locale(locale))) \(units.mass.rawValue)"
            return ReportChartPoint(x: MeasurementPresentation.speed(res.velocityMps, as: units.speed), y: res.forceN, label: loadLabel)
        }
        var segments: [ReportChartSegment] = []
        if let v0 = assessment.v0Mps, v0 > 0, assessment.f0N > 0 {
            segments.append(ReportChartSegment(
                x1: 0, y1: assessment.f0N, x2: MeasurementPresentation.speed(v0, as: units.speed), y2: 0,
                label: AppText.string("report.chart.actualSlope", language: language),
                dashed: false, tone: .accent
            ))
        }
        if let optSlope = sfvOpt, let pmax = assessment.pmaxW, optSlope > 0, pmax > 0 {
            let optF0 = sqrt(4 * pmax * optSlope)
            let optV0 = optF0 / optSlope
            if optF0.isFinite, optV0.isFinite, optV0 > 0 {
                segments.append(ReportChartSegment(
                    x1: 0, y1: optF0, x2: MeasurementPresentation.speed(optV0, as: units.speed), y2: 0,
                    label: AppText.string("report.chart.optimalSlope", language: language),
                    dashed: true, tone: .positive
                ))
            }
        }

        // Automatic F-V interpretation callout.
        let interpretationBlock: ReportBlock? = {
            guard let imbalance else { return nil }
            let key: String
            let tone: ReportTone
            if imbalance < -10 {
                key = "report.fvp.forceDeficit"
                tone = .warning
            } else if imbalance > 10 {
                key = "report.fvp.velocityDeficit"
                tone = .warning
            } else {
                key = "report.fvp.balanced"
                tone = .positive
            }
            return .callout(ReportCallout(
                title: AppText.string("report.section.interpretation", language: language),
                text: AppText.string(key, language: language),
                tone: tone
            ))
        }()

        if !points.isEmpty || !segments.isEmpty {
            let chartBlock = ReportBlock.lineChart(ReportLineChart(
                title: AppText.string("report.chart.fvpProfile", language: language),
                subtitle: "N · \(sUnit)",
                xAxisLabel: "v (\(sUnit))",
                yAxisLabel: "F (N)",
                points: points,
                connectPoints: false,
                segments: segments
            ))
            if let interp = interpretationBlock {
                blocks.append(.columns(left: [chartBlock], right: [interp], split: 0.62, gap: 12))
            } else {
                blocks.append(chartBlock)
            }
        } else if let interp = interpretationBlock {
            blocks.append(interp)
        }

        if !assessment.conditions.isEmpty {
            let rows: [[ReportTableCell]] = assessment.conditions.sorted { $0.ordinal < $1.ordinal }.compactMap { condition in
                guard let res = try? fvpJumpPoint(massKg: condition.totalMassKg, heightM: condition.selectedHeightM, pushOffM: condition.pushOffM) else { return nil }
                let addedDisp = MeasurementPresentation.mass(condition.addedLoadKg, as: units.mass)
                let totalDisp = MeasurementPresentation.mass(condition.totalMassKg, as: units.mass)
                return [
                    ReportTableCell(text: "+\(addedDisp.formatted(.number.precision(.fractionLength(0...1)).locale(locale))) \(units.mass.rawValue)", isBold: true),
                    ReportTableCell(text: "\(totalDisp.formatted(.number.precision(.fractionLength(1)).locale(locale))) \(units.mass.rawValue)"),
                    ReportTableCell(text: formattedShortLength(condition.selectedHeightM * 100, unit: units.shortLength, locale: locale).combined),
                    ReportTableCell(text: "\(res.forceN.formatted(.number.precision(.fractionLength(0)).locale(locale))) N"),
                    ReportTableCell(text: formatSpeed(res.velocityMps, units: units, locale: locale)),
                    ReportTableCell(text: "\(res.powerW.formatted(.number.precision(.fractionLength(0)).locale(locale))) W", tone: .accent, isBold: true),
                ]
            }
            if !rows.isEmpty {
                blocks.append(.keepTogether([
                    .heading(AppText.string("report.section.conditions", language: language)),
                    .richTable(ReportRichTable(
                        headers: ["+", AppText.string("profiles.weight", language: language), "H", "F", "V", "P"],
                        rows: rows,
                        columnWeights: [0.9, 1.0, 0.9, 1.0, 1.0, 1.0],
                        alignments: [.leading, .trailing, .trailing, .trailing, .trailing, .trailing]
                    )),
                ]))
            }
        }

        if !assessment.warnings.isEmpty {
            let warnText = assessment.warnings.map { fvpWarningText($0, language: language) }.joined(separator: " · ")
            blocks.append(.callout(ReportCallout(
                title: AppText.string("report.column.quality", language: language),
                text: warnText,
                tone: .warning
            )))
        }
        if includeNotes && options.includeNotes, let notes = assessment.notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            blocks.append(.callout(ReportCallout(
                title: AppText.string("history.notes", language: language),
                text: String(notes.prefix(2_000)),
                tone: .neutral
            )))
        }
        appendClosingBlocks(to: &blocks, options: options, generatedAt: Date(), language: language, locale: locale)
        return ReportDocument(title: title, subtitle: athlete?.name, blocks: blocks)
    }

    // MARK: - Coach Reports (Testing Session, Comparison, Group)

    static func testingSessionReport(
        session: TestingSession,
        analytics: TestingSessionAnalytics,
        language: AppLanguage,
        units: UnitProfile,
        locale: Locale,
        options: ReportExportOptions = .defaultPlain
    ) -> ReportDocument {
        let protocolName = AppText.string(session.protocolKey.titleKey, language: language)
        var conditionParts = [protocolName]
        if let side = session.side {
            conditionParts.append(AppText.string(side == "LEFT" ? "jumps.setup.left" : "jumps.setup.right", language: language))
        }
        if let drop = session.dropHeightCm {
            conditionParts.append(formattedShortLength(drop, unit: units.shortLength, locale: locale).combined)
        }
        let statusKey: String
        let statusTone: ReportTone
        switch session.status {
        case .active: statusKey = "testing.active"; statusTone = .accent
        case .completed: statusKey = "testing.completed"; statusTone = .positive
        case .cancelled: statusKey = "testing.cancelled"; statusTone = .warning
        }

        func formatPrimary(_ value: Double?) -> String {
            guard let value else { return "—" }
            if let key = analytics.metricKey, let unit = analytics.metricUnit,
               let metric = try? SavedMetric(key: key, unit: unit, value: value, ordinal: 0) {
                return metricText(metric, units: units, locale: locale)
            }
            return value.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
        }

        let perAthleteDetail = String(format: AppText.string("report.testing.perAthlete", language: language), session.targetAttempts)

        var blocks: [ReportBlock] = [
            .heroBanner(ReportHeroBanner(
                badge: AppText.string("testing.title", language: language),
                title: session.groupNameSnapshot,
                subtitle: conditionParts.joined(separator: " · "),
                metadata: [
                    longDate(session.createdAt, locale: locale),
                    "\(analytics.completedCount)/\(analytics.athleteSummaries.count) \(AppText.string("testing.participants", language: language).lowercased())",
                ],
                statusLabel: AppText.string(statusKey, language: language),
                statusTone: statusTone
            )),
            .kpiGrid([
                ReportMetricCard(
                    label: AppText.string("comparison.best", language: language),
                    value: formatPrimary(analytics.groupBest),
                    tone: .accent
                ),
                ReportMetricCard(
                    label: AppText.string("comparison.average", language: language),
                    value: formatPrimary(analytics.groupMean),
                    tone: .neutral
                ),
                ReportMetricCard(
                    label: AppText.string("profiles.consistency", language: language),
                    value: analytics.groupCVPercent.map { $0.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + "%" } ?? "—",
                    tone: .neutral
                ),
                ReportMetricCard(
                    label: AppText.string("testing.targetAttempts", language: language),
                    value: "\(analytics.totalAttemptsRecorded)",
                    detail: perAthleteDetail,
                    tone: .neutral
                ),
            ], columns: 4),
        ]

        // Podium for top 3 athletes with results.
        let rankedWithBest = analytics.rankedSummaries.filter { $0.bestValue != nil }
        if rankedWithBest.count >= 2 {
            let podiumItems: [ReportPodiumItem] = rankedWithBest.prefix(3).enumerated().map { idx, entry in
                let deltaStr: String? = {
                    guard idx > 0, let leader = analytics.groupBest, leader > 1e-6, let best = entry.bestValue else { return nil }
                    return formatSignedDelta((best - leader) / leader * 100.0, locale: locale)
                }()
                return ReportPodiumItem(
                    rank: idx + 1,
                    name: entry.progress.athleteName,
                    valueText: formatPrimary(entry.bestValue),
                    detail: deltaStr ?? AppText.string("report.pr.badge", language: language),
                    tone: idx == 0 ? .positive : .accent
                )
            }
            blocks.append(.podium(podiumItems))
        }

        // Horizontal ranking chart with group mean line and Δ vs best.
        let barItems = rankedWithBest.map { entry -> ReportBarItem in
            let best = entry.bestValue ?? 0
            let deltaStr: String? = {
                guard let leader = analytics.groupBest, leader > 1e-6 else { return nil }
                let diff = (best - leader) / leader * 100.0
                return abs(diff) < 0.05 ? "—" : formatSignedDelta(diff, locale: locale)
            }()
            return ReportBarItem(
                label: entry.progress.athleteName,
                value: displayNumericValue(best, unit: analytics.metricUnit, units: units),
                valueText: formatPrimary(best),
                tone: best == analytics.groupBest ? .positive : .accent,
                secondaryText: deltaStr
            )
        }
        if !barItems.isEmpty {
            blocks.append(.barChart(ReportBarChart(
                title: AppText.string("testing.ranking", language: language),
                subtitle: protocolName,
                items: barItems,
                referenceValue: analytics.groupMean.map { displayNumericValue($0, unit: analytics.metricUnit, units: units) },
                referenceLabel: AppText.string("comparison.average", language: language),
                orientation: .horizontal
            )))
        }

        // Executive One-Page layout finishes after podium + horizontal ranking.
        if options.layoutMode == .executiveOnePage {
            appendClosingBlocks(to: &blocks, options: options, generatedAt: Date(), language: language, locale: locale)
            return ReportDocument(
                title: AppText.string("report.title.testing", language: language),
                subtitle: session.groupNameSnapshot,
                blocks: blocks
            )
        }

        // Attempt-by-attempt fatigue/warm-up profile (P2).
        if session.targetAttempts >= 2 {
            var attemptBars: [ReportBarItem] = []
            for attemptIdx in 0..<session.targetAttempts {
                let vals = analytics.athleteSummaries.compactMap { entry -> Double? in
                    attemptIdx < entry.primaryValues.count ? entry.primaryValues[attemptIdx] : nil
                }
                guard !vals.isEmpty else { continue }
                let avg = vals.reduce(0, +) / Double(vals.count)
                let label = String(format: AppText.string("report.testing.attemptLabel", language: language), attemptIdx + 1)
                attemptBars.append(ReportBarItem(
                    label: label,
                    value: displayNumericValue(avg, unit: analytics.metricUnit, units: units),
                    valueText: formatPrimary(avg),
                    tone: .accent
                ))
            }
            if attemptBars.count >= 2 {
                let allBests = rankedWithBest.compactMap(\.bestValue).sorted()
                let medianVal: Double? = {
                    guard !allBests.isEmpty else { return nil }
                    let mid = allBests.count / 2
                    return allBests.count.isMultiple(of: 2)
                        ? (allBests[mid - 1] + allBests[mid]) / 2.0
                        : allBests[mid]
                }()
                let sub = medianVal.map { "\(AppText.string("report.testing.median", language: language)): \(formatPrimary($0))" }
                blocks.append(.barChart(ReportBarChart(
                    title: AppText.string("report.section.attemptProfile", language: language),
                    subtitle: sub,
                    items: attemptBars,
                    referenceValue: analytics.groupMean.map { displayNumericValue($0, unit: analytics.metricUnit, units: units) },
                    referenceLabel: AppText.string("comparison.average", language: language),
                    orientation: .vertical
                )))
            }
        }

        let rows: [[ReportTableCell]] = analytics.rankedSummaries.enumerated().map { idx, entry in
            let (statusText, sTone): (String, ReportTone)
            if entry.progress.isOmitted { statusText = AppText.string("testing.omitted", language: language); sTone = .warning }
            else if entry.progress.isComplete { statusText = AppText.string("testing.completed", language: language); sTone = .positive }
            else { statusText = AppText.string("testing.pending", language: language); sTone = .neutral }
            let attemptsText = entry.primaryValues.isEmpty
                ? "—"
                : entry.primaryValues.map { formatPrimary($0) }.joined(separator: " · ")
            let deltaStr: String = {
                guard let leader = analytics.groupBest, leader > 1e-6, let best = entry.bestValue else { return "—" }
                let diff = (best - leader) / leader * 100.0
                return abs(diff) < 0.05 ? "0%" : formatSignedDelta(diff, locale: locale)
            }()
            return [
                ReportTableCell(text: entry.bestValue != nil ? "\(idx + 1)" : "—"),
                ReportTableCell(text: entry.progress.athleteName, isBold: true),
                ReportTableCell(text: "\(entry.progress.completedAttempts)/\(entry.progress.targetAttempts)"),
                ReportTableCell(text: attemptsText, tone: .neutral),
                ReportTableCell(text: formatPrimary(entry.bestValue), tone: entry.bestValue == analytics.groupBest ? .positive : nil, isBold: true),
                ReportTableCell(text: deltaStr, tone: .neutral),
                ReportTableCell(text: statusText, tone: sTone, isBadge: true),
            ]
        }
        if !rows.isEmpty {
            blocks.append(.heading(AppText.string("testing.participants", language: language)))
            blocks.append(.richTable(ReportRichTable(
                headers: [
                    "#",
                    AppText.string("profiles.name", language: language),
                    "n",
                    AppText.string("report.section.results", language: language),
                    AppText.string("comparison.best", language: language),
                    AppText.string("report.column.deltaLeader", language: language),
                    AppText.string("report.column.quality", language: language),
                ],
                rows: rows,
                columnWeights: [0.4, 1.35, 0.55, 1.55, 0.9, 0.75, 0.9],
                alignments: [.trailing, .leading, .trailing, .leading, .trailing, .trailing, .center]
            )))
        }
        appendClosingBlocks(to: &blocks, options: options, generatedAt: Date(), language: language, locale: locale)
        return ReportDocument(
            title: AppText.string("report.title.testing", language: language),
            subtitle: session.groupNameSnapshot,
            blocks: blocks
        )
    }

    static func comparisonReport(
        seriesTitle: String,
        periodLabel: String,
        sortLabel: String,
        rows: [AthleteComparisonRow],
        trendSeries: [(athleteName: String, points: [(date: Date, value: Double)])] = [],
        unitLabel: String = "",
        numericValue: (Double) -> Double = { $0 },
        formatValue: (Double) -> String,
        language: AppLanguage,
        locale: Locale,
        options: ReportExportOptions = .defaultPlain
    ) -> ReportDocument {
        let withData = rows.filter { ($0.stats?.count ?? 0) > 0 }
        let bestValues = withData.compactMap { $0.stats?.best }
        let leaderBest = bestValues.max()
        let groupMean: Double? = bestValues.isEmpty ? nil : (bestValues.reduce(0, +) / Double(bestValues.count))
        let groupCV: Double? = {
            guard bestValues.count >= 2, let mean = groupMean, abs(mean) > 1e-6 else { return nil }
            let variance = bestValues.reduce(0) { $0 + pow($1 - mean, 2) } / Double(bestValues.count)
            return sqrt(variance) / abs(mean) * 100.0
        }()

        var blocks: [ReportBlock] = [
            .heroBanner(ReportHeroBanner(
                badge: AppText.string("comparison.title", language: language),
                title: seriesTitle,
                subtitle: "\(periodLabel) · \(sortLabel)",
                metadata: ["\(withData.count)/\(rows.count) \(AppText.string("team.tool.athletes", language: language).lowercased())"],
                statusLabel: periodLabel,
                statusTone: .accent
            )),
            .kpiGrid([
                ReportMetricCard(
                    label: AppText.string("comparison.best", language: language),
                    value: leaderBest.map(formatValue) ?? "—",
                    tone: .positive
                ),
                ReportMetricCard(
                    label: AppText.string("comparison.average", language: language),
                    value: groupMean.map(formatValue) ?? "—",
                    tone: .neutral
                ),
                ReportMetricCard(
                    label: AppText.string("profiles.consistency", language: language),
                    value: groupCV.map { formatPercent($0, locale: locale) } ?? "—",
                    tone: .neutral
                ),
                ReportMetricCard(
                    label: AppText.string("team.tool.athletes", language: language),
                    value: "\(withData.count)/\(rows.count)",
                    tone: .accent
                ),
            ], columns: 4),
        ]

        // Horizontal bar ranking with group mean line and Δ vs leader.
        let barItems = withData.compactMap { row -> ReportBarItem? in
            guard let best = row.stats?.best else { return nil }
            let deltaStr: String? = {
                guard let leaderBest, leaderBest > 1e-6 else { return nil }
                let diff = (best - leaderBest) / leaderBest * 100.0
                return abs(diff) < 0.05 ? "—" : formatSignedDelta(diff, locale: locale)
            }()
            return ReportBarItem(
                label: row.athlete.name,
                value: numericValue(best),
                valueText: formatValue(best),
                tone: best == leaderBest ? .positive : .accent,
                secondaryText: deltaStr
            )
        }
        if !barItems.isEmpty {
            blocks.append(.barChart(ReportBarChart(
                title: seriesTitle,
                subtitle: periodLabel,
                items: barItems,
                referenceValue: groupMean.map(numericValue),
                referenceLabel: AppText.string("comparison.average", language: language),
                orientation: .horizontal
            )))
        }

        // Multi-series trend chart (P1).
        let validTrends = trendSeries.filter { $0.points.count >= 2 }
        if !validTrends.isEmpty {
            let allDates = validTrends.flatMap { $0.points.map(\.date) }.sorted()
            let minT = allDates.first!.timeIntervalSince1970
            let maxT = allDates.last!.timeIntervalSince1970
            let span = max(maxT - minT, 1.0)
            let xTickLabels: [String] = {
                let count = min(6, max(2, allDates.count))
                return (0..<count).map { i in
                    let t = minT + (Double(i) / Double(count - 1)) * span
                    return compactDate(Date(timeIntervalSince1970: t), locale: locale)
                }
            }()
            let lineSeries: [ReportLineSeries] = validTrends.prefix(6).enumerated().map { idx, entry in
                let pts = entry.points.sorted { $0.date < $1.date }.map {
                    ReportChartPoint(x: ($0.date.timeIntervalSince1970 - minT) / span, y: numericValue($0.value))
                }
                return ReportLineSeries(name: entry.athleteName, points: pts, colorIndex: idx, dashed: false)
            }
            blocks.append(.multiLineChart(ReportMultiLineChart(
                title: AppText.string("report.chart.comparisonTrend", language: language),
                subtitle: unitLabel,
                xAxisLabel: AppText.string("history.date", language: language),
                yAxisLabel: unitLabel,
                xTickLabels: xTickLabels,
                series: lineSeries,
                referenceValue: groupMean.map(numericValue),
                referenceLabel: AppText.string("comparison.average", language: language)
            )))
        }

        let tableRows: [[ReportTableCell]] = rows.enumerated().map { idx, row in
            guard let stats = row.stats, stats.count > 0 else {
                return [
                    ReportTableCell(text: "—"),
                    ReportTableCell(text: row.athlete.name),
                    ReportTableCell(text: "—"),
                    ReportTableCell(text: "—"),
                    ReportTableCell(text: "—"),
                    ReportTableCell(text: "—"),
                    ReportTableCell(text: "—"),
                    ReportTableCell(text: "0"),
                ]
            }
            let cv = stats.coefficientOfVariationPercent.map { formatPercent($0, locale: locale) } ?? "—"
            let deltaStr: String = {
                guard let leaderBest, leaderBest > 1e-6, let best = stats.best else { return "—" }
                let diff = (best - leaderBest) / leaderBest * 100.0
                return abs(diff) < 0.05 ? "0%" : formatSignedDelta(diff, locale: locale)
            }()
            return [
                ReportTableCell(text: "\(idx + 1)"),
                ReportTableCell(text: row.athlete.name, isBold: true),
                ReportTableCell(text: stats.best.map(formatValue) ?? "—", tone: stats.best == leaderBest ? .positive : nil, isBold: true),
                ReportTableCell(text: deltaStr, tone: .neutral),
                ReportTableCell(text: stats.recent.map(formatValue) ?? "—"),
                ReportTableCell(text: stats.average.map(formatValue) ?? "—"),
                ReportTableCell(text: cv),
                ReportTableCell(text: "\(stats.count)"),
            ]
        }
        blocks.append(.richTable(ReportRichTable(
            headers: [
                "#",
                AppText.string("profiles.name", language: language),
                AppText.string("comparison.best", language: language),
                AppText.string("report.column.deltaLeader", language: language),
                AppText.string("comparison.recent", language: language),
                AppText.string("comparison.average", language: language),
                "CV",
                "n",
            ],
            rows: tableRows,
            columnWeights: [0.4, 1.55, 0.95, 0.75, 0.9, 0.9, 0.65, 0.45],
            alignments: [.trailing, .leading, .trailing, .trailing, .trailing, .trailing, .trailing, .trailing]
        )))
        appendClosingBlocks(to: &blocks, options: options, generatedAt: Date(), language: language, locale: locale)
        return ReportDocument(
            title: AppText.string("report.title.comparison", language: language),
            subtitle: seriesTitle,
            blocks: blocks
        )
    }

    static func groupReport(
        group: AthleteGroup,
        memberRows: [GroupReportMemberSummary],
        dominantProtocolLabel: String? = nil,
        recentTestingSessions: [TestingSessionSummary] = [],
        language: AppLanguage,
        locale: Locale,
        now: Date = Date(),
        options: ReportExportOptions = .defaultPlain
    ) -> ReportDocument {
        let flagged = memberRows.filter { ($0.asymmetryPercent ?? 0) >= 10.0 }
        let inactive = memberRows.filter { item in
            guard let last = item.lastActivityDate else { return true }
            return now.timeIntervalSince(last) > 30 * 86_400
        }
        var blocks: [ReportBlock] = [
            .heroBanner(ReportHeroBanner(
                badge: AppText.string("groups.title", language: language),
                title: group.name,
                subtitle: group.notes,
                metadata: [
                    "\(memberRows.count) \(AppText.string("groups.activeMembers", language: language).lowercased())",
                    "\(recentTestingSessions.count) \(AppText.string("testing.title", language: language).lowercased())",
                ],
                statusLabel: "\(memberRows.count)",
                statusTone: .accent
            )),
            .kpiGrid([
                ReportMetricCard(
                    label: AppText.string("groups.activeMembers", language: language),
                    value: "\(memberRows.count)",
                    tone: .accent
                ),
                ReportMetricCard(
                    label: AppText.string("testing.title", language: language),
                    value: "\(recentTestingSessions.count)",
                    tone: .neutral
                ),
                ReportMetricCard(
                    label: AppText.string("bilateral.asymmetry", language: language) + " ≥10%",
                    value: "\(flagged.count)",
                    tone: flagged.isEmpty ? .positive : .warning
                ),
                ReportMetricCard(
                    label: AppText.string("report.group.inactive30d", language: language),
                    value: "\(inactive.count)",
                    tone: inactive.isEmpty ? .positive : .warning
                ),
            ], columns: 4),
        ]

        // Horizontal ranking bar chart for the group's dominant comparable jump protocol (no mixed units!).
        let chartEntries = memberRows
            .compactMap { item -> (name: String, val: Double, text: String)? in
                guard let v = item.dominantJumpValue, let t = item.dominantJumpText else { return nil }
                return (item.athlete.name, v, t)
            }
            .sorted { $0.val > $1.val }
        if !chartEntries.isEmpty, let protoLabel = dominantProtocolLabel {
            let bestVal = chartEntries.first!.val
            let meanVal = chartEntries.reduce(0.0) { $0 + $1.val } / Double(chartEntries.count)
            let barItems = chartEntries.map { entry in
                ReportBarItem(
                    label: entry.name,
                    value: entry.val,
                    valueText: entry.text,
                    tone: abs(entry.val - bestVal) < 1e-6 ? .positive : .accent
                )
            }
            blocks.append(.barChart(ReportBarChart(
                title: "\(AppText.string("report.chart.groupRanking", language: language)) · \(protoLabel)",
                subtitle: "\(chartEntries.count)/\(memberRows.count)",
                items: barItems,
                referenceValue: meanVal,
                referenceLabel: AppText.string("comparison.average", language: language),
                orientation: .horizontal
            )))
        }

        let jumpColTitle = dominantProtocolLabel ?? AppText.string("home.jumps.title", language: language)
        let tableRows: [[ReportTableCell]] = memberRows.map { item in
            let jumpCellText = item.dominantJumpText ?? item.fallbackJumpText ?? "—"
            let encText = item.encoderText ?? "—"
            let asymText = item.asymmetryPercent.map { formatPercent($0, locale: locale) } ?? "—"
            let lastAct = item.lastActivityDate.map { shortDate($0, locale: locale) } ?? "—"
            return [
                ReportTableCell(text: item.athlete.name, isBold: true),
                ReportTableCell(text: jumpCellText, tone: item.dominantJumpText != nil ? nil : .neutral),
                ReportTableCell(text: encText, tone: .neutral),
                ReportTableCell(text: asymText, tone: asymmetryTone(item.asymmetryPercent), isBadge: item.asymmetryPercent != nil),
                ReportTableCell(text: lastAct, tone: .neutral),
            ]
        }
        if !tableRows.isEmpty {
            blocks.append(.heading(AppText.string("groups.members", language: language)))
            blocks.append(.richTable(ReportRichTable(
                headers: [
                    AppText.string("profiles.name", language: language),
                    jumpColTitle,
                    AppText.string("encoder.title", language: language),
                    AppText.string("bilateral.asymmetry", language: language),
                    AppText.string("history.date", language: language),
                ],
                rows: tableRows,
                columnWeights: [1.45, 1.15, 1.65, 0.85, 0.85],
                alignments: [.leading, .trailing, .leading, .center, .trailing]
            )))
        }

        // Recent testing sessions table.
        if !recentTestingSessions.isEmpty {
            let testRows: [[ReportTableCell]] = recentTestingSessions.prefix(6).map { s in
                let pName = AppText.string(s.session.protocolKey.titleKey, language: language)
                let (stKey, stTone): (String, ReportTone) = {
                    switch s.session.status {
                    case .active: return ("testing.active", .accent)
                    case .completed: return ("testing.completed", .positive)
                    case .cancelled: return ("testing.cancelled", .warning)
                    }
                }()
                return [
                    ReportTableCell(text: shortDate(s.session.createdAt, locale: locale)),
                    ReportTableCell(text: pName, isBold: true),
                    ReportTableCell(text: "\(s.completedParticipantCount)/\(s.participantCount)"),
                    ReportTableCell(text: "\(s.recordedMeasurementCount)"),
                    ReportTableCell(text: AppText.string(stKey, language: language), tone: stTone, isBadge: true),
                ]
            }
            blocks.append(.keepTogether([
                .heading(AppText.string("report.section.recentTesting", language: language)),
                .richTable(ReportRichTable(
                    headers: [
                        AppText.string("history.date", language: language),
                        AppText.string("history.protocol", language: language),
                        AppText.string("testing.participants", language: language),
                        "n",
                        AppText.string("report.column.quality", language: language),
                    ],
                    rows: testRows,
                    columnWeights: [0.95, 1.35, 0.9, 0.55, 0.95],
                    alignments: [.leading, .leading, .trailing, .trailing, .center]
                )),
            ]))
        }

        // Actionable alerts callout.
        var alertLines: [String] = []
        if !flagged.isEmpty {
            let names = flagged.map { item in
                "\(item.athlete.name) (\(formatPercent(item.asymmetryPercent ?? 0, locale: locale)))"
            }.joined(separator: " · ")
            alertLines.append("\(AppText.string("bilateral.asymmetry", language: language)) ≥10%: \(names)")
        }
        if !inactive.isEmpty {
            let names = inactive.map(\.athlete.name).joined(separator: " · ")
            alertLines.append("\(AppText.string("report.group.inactive30d", language: language)): \(names)")
        }
        if !alertLines.isEmpty {
            blocks.append(.callout(ReportCallout(
                title: AppText.string("report.section.alerts", language: language),
                text: alertLines.joined(separator: "\n"),
                tone: .warning
            )))
        } else {
            blocks.append(.callout(ReportCallout(
                title: AppText.string("report.section.alerts", language: language),
                text: AppText.string("report.group.allBalanced", language: language),
                tone: .positive,
                compact: true
            )))
        }

        appendClosingBlocks(to: &blocks, options: options, generatedAt: now, language: language, locale: locale)
        return ReportDocument(
            title: AppText.string("report.title.group", language: language),
            subtitle: group.name,
            blocks: blocks
        )
    }
}
#endif
