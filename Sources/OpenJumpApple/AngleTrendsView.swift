#if os(iOS)
import SwiftUI
import OpenJumpCore

private enum TrendSideFilter: Hashable {
    case all, left, right, unspecified

    var labelKey: String {
        switch self {
        case .all: return "angles.trends.side.all"
        case .left: return "history.left"
        case .right: return "history.right"
        case .unspecified: return "angles.side.unspecified"
        }
    }
}

private func trendSideRank(_ side: AngleBodySide?) -> Int {
    switch side {
    case .left: return 0
    case .right: return 1
    case nil: return 2
    }
}

private struct TrendChartDomain {
    let minDate: Date
    let maxDate: Date
    let minY: Double
    let maxY: Double

    func x(_ date: Date, in rect: CGRect) -> CGFloat {
        guard maxDate > minDate else { return rect.midX }
        let fraction = date.timeIntervalSince(minDate) / maxDate.timeIntervalSince(minDate)
        return rect.minX + CGFloat(min(1, max(0, fraction))) * rect.width
    }

    func y(_ value: Double, in rect: CGRect) -> CGFloat {
        guard maxY > minY else { return rect.midY }
        let fraction = (value - minY) / (maxY - minY)
        return rect.maxY - CGFloat(min(1, max(0, fraction))) * rect.height
    }
}

private struct TrendTableRow: Identifiable {
    let id: String
    let sessionID: String
    let sessionDate: Date
    let side: AngleBodySide?
    let templateKey: String
    let formula: AngleReadingFormula
    let reading: AngleTrendReading
    let readingIndex: Int
    let isPrimary: Bool
    let hasMultipleReadings: Bool
    let previousDate: Date?
    let deltaDisplayDegrees: Double?
}

struct AngleTrendsView: View {
    @ObservedObject var state: AppState
    let initialOwnerID: UUID?
    let initialAnalysis: SavedAngleAnalysis?
    var isPushed: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor

    @State private var athletes: [Athlete] = []
    @State private var templates: [AngleCustomTemplate] = []
    @State private var report = AngleTrendReport(
        series: [], collapsedRevisionCount: 0,
        excludedUnownedAnalysisCount: 0, skippedUnmeasurableReadingCount: 0
    )
    @State private var selectedOwnerID: UUID?
    @State private var selectedTemplateKey: String?
    @State private var selectedMarkKey: String?
    @State private var selectedFormula: AngleReadingFormula?
    @State private var selectedSide: TrendSideFilter = .all
    @State private var loading = true
    @State private var errorText: String?
    @State private var loadGeneration = 0
    @State private var analysesFetched = 0
    @State private var didApplyInitial = false

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }

    init(state: AppState, initialOwnerID: UUID? = nil, initialAnalysis: SavedAngleAnalysis? = nil, isPushed: Bool = false) {
        self.state = state
        self.initialOwnerID = initialOwnerID
        self.initialAnalysis = initialAnalysis
        self.isPushed = isPushed
        _selectedOwnerID = State(initialValue: initialAnalysis?.ownerID ?? initialOwnerID)
        if let analysis = initialAnalysis {
            _selectedTemplateKey = State(initialValue: AngleTrendSeriesBuilder.templateKey(for: analysis))
            _selectedFormula = State(initialValue: analysis.effectiveFormula)
            _selectedSide = State(initialValue: analysis.side.map {
                $0 == .left ? .left : .right
            } ?? .unspecified)
            let sortedFrames = analysis.frames.sorted { $0.ordinal < $1.ordinal }
            let firstMark = sortedFrames.first?.marks.sorted { $0.ordinal < $1.ordinal }.first
            _selectedMarkKey = State(initialValue: firstMark.map {
                AngleTrendSeriesBuilder.normalizedMarkKey($0.name)
            })
        }
    }

    private var templateKeys: [String] {
        Array(Set(report.series.map(\.key.templateKey))).sorted { lhs, rhs in
            let l = templateTitle(lhs), r = templateTitle(rhs)
            let order = l.localizedCaseInsensitiveCompare(r)
            return order != .orderedSame ? order == .orderedAscending : lhs < rhs
        }
    }

    private var markKeys: [String] {
        Array(Set(report.series.filter { $0.key.templateKey == selectedTemplateKey }.map(\.key.markKey)))
            .sorted { lhs, rhs in
                let l = report.series.first { $0.key.markKey == lhs }?.markName ?? lhs
                let r = report.series.first { $0.key.markKey == rhs }?.markName ?? rhs
                let order = l.localizedCaseInsensitiveCompare(r)
                return order != .orderedSame ? order == .orderedAscending : lhs < rhs
            }
    }

    private var formulaOptions: [AngleReadingFormula] {
        Array(Set(report.series.filter {
            $0.key.templateKey == selectedTemplateKey && $0.key.markKey == selectedMarkKey
        }.map(\.key.formula))).sorted { $0.rawValue < $1.rawValue }
    }

    private var visibleSeries: [AngleTrendSeries] {
        report.series.filter { series in
            guard series.key.templateKey == selectedTemplateKey,
                  series.key.markKey == selectedMarkKey,
                  series.key.formula == selectedFormula else { return false }
            switch selectedSide {
            case .all: return true
            case .left: return series.key.side == .left
            case .right: return series.key.side == .right
            case .unspecified: return series.key.side == nil
            }
        }.sorted { lhs, rhs in
            let l = trendSideRank(lhs.key.side), r = trendSideRank(rhs.key.side)
            return l != r ? l < r : lhs.id < rhs.id
        }
    }

    private var allReadingsCount: Int {
        visibleSeries.reduce(0) { $0 + $1.sessions.reduce(0) { $0 + $1.readings.count } }
    }

    /// Newest sessions first across overlaid sides; within a session every
    /// reading in `(frame.ordinal, mark.ordinal)` order (primary first), then
    /// cap at 200 readings without splitting ordering. Counting all readings
    /// stays cheap; row materialisation stops at the cap.
    private var displayedTableRows: [TrendTableRow] {
        var sessions: [(series: AngleTrendSeries, point: AngleTrendPoint)] = []
        sessions.reserveCapacity(visibleSeries.reduce(0) { $0 + $1.sessions.count })
        for series in visibleSeries {
            for point in series.points.reversed() {
                sessions.append((series, point))
            }
        }
        sessions.sort { lhs, rhs in
            let l = lhs.point.session, r = rhs.point.session
            if l.sessionDate != r.sessionDate { return l.sessionDate > r.sessionDate }
            let ls = trendSideRank(lhs.series.key.side), rs = trendSideRank(rhs.series.key.side)
            if ls != rs { return ls < rs }
            if l.id != r.id { return l.id < r.id }
            return lhs.series.id < rhs.series.id
        }
        var rows: [TrendTableRow] = []
        rows.reserveCapacity(min(allReadingsCount, 200))
        outer: for entry in sessions {
            let session = entry.point.session
            for (index, reading) in session.readings.enumerated() {
                if rows.count >= 200 { break outer }
                rows.append(TrendTableRow(
                    id: "\(entry.series.id)|\(session.id)|\(reading.id)",
                    sessionID: session.id,
                    sessionDate: session.sessionDate,
                    side: entry.series.key.side,
                    templateKey: entry.series.key.templateKey,
                    formula: entry.series.key.formula,
                    reading: reading,
                    readingIndex: index,
                    isPrimary: index == 0,
                    hasMultipleReadings: session.hasMultipleReadings,
                    previousDate: entry.point.previous?.sessionDate,
                    deltaDisplayDegrees: index == 0 ? entry.point.deltaDisplayDegrees : nil
                ))
            }
        }
        return rows
    }

    var body: some View {
        Group {
            if isPushed {
                trendsContent
            } else {
                NavigationStack {
                    trendsContent
                }
            }
        }
        .accessibilityIdentifier("angles.trends")
    }

    private var trendsContent: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    if loading {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 160)
                            .accessibilityIdentifier("angles.trends.loading")
                    } else if let errorText {
                        Text(verbatim: errorText)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("angles.trends.error")
                    } else if let initialAnalysis, initialAnalysis.ownerID == nil {
                        Text(AppText.string("angles.trends.ownerRequired", language: language))
                            .foregroundStyle(theme.onSurfaceVariant)
                            .accessibilityIdentifier("angles.trends.ownerRequired")
                    } else if templateKeys.isEmpty {
                        if !athletes.isEmpty && (initialAnalysis == nil || initialAnalysis?.ownerID != nil) {
                            ownerFilterCard
                        }
                        Text(AppText.string("angles.trends.empty", language: language))
                            .foregroundStyle(theme.onSurfaceVariant)
                            .accessibilityIdentifier("angles.trends.empty")
                    } else {
                        filterCard
                        if visibleSeries.isEmpty {
                            Text(AppText.string("angles.trends.filterEmpty", language: language))
                                .foregroundStyle(theme.onSurfaceVariant)
                                .accessibilityIdentifier("angles.trends.filterEmpty")
                        } else {
                            summaryCard
                            chartCard
                            tableCard
                        }
                        if report.collapsedRevisionCount > 0 || report.skippedUnmeasurableReadingCount > 0 {
                            Text(String(
                                format: AppText.string("angles.trends.meta", language: language),
                                locale: locale,
                                report.collapsedRevisionCount,
                                report.skippedUnmeasurableReadingCount
                            ))
                            .font(.caption2)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("angles.trends.meta")
                        }
                        if analysesFetched >= 500 {
                            Text(AppText.string("angles.trends.cap", language: language))
                                .font(.caption2)
                                .foregroundStyle(theme.onSurfaceVariant)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("angles.trends.cap")
                        }
                    }
                }
                .padding()
            }
            .background(theme.background.ignoresSafeArea())
            .openJumpNavigationBar(title: AppText.string("angles.trends.title", language: language))
            .toolbar {
                if !isPushed {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(AppText.string("common.close", language: language)) { dismiss() }
                            .accessibilityIdentifier("angles.trends.close")
                    }
                }
            }
            .task { await initialLoad() }
    }

    // MARK: - Filters

    private var ownerFilterCard: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            filterPickerRow(titleKey: "history.athlete", identifier: "angles.trends.filter.owner") {
                Picker(AppText.string("history.athlete", language: language), selection: ownerBinding) {
                    ForEach(athletes) { athlete in
                        Text(verbatim: athlete.name + (athlete.archivedAt == nil ? "" : " · " + AppText.string("profiles.archived", language: language)))
                            .tag(Optional(athlete.id))
                    }
                }
                .labelsHidden()
            }
        }
    }

    private var filterCard: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                filterPickerRow(titleKey: "history.athlete", identifier: "angles.trends.filter.owner") {
                    Picker(AppText.string("history.athlete", language: language), selection: ownerBinding) {
                        ForEach(athletes) { athlete in
                            Text(verbatim: athlete.name + (athlete.archivedAt == nil ? "" : " · " + AppText.string("profiles.archived", language: language)))
                                .tag(Optional(athlete.id))
                        }
                    }
                    .labelsHidden()
                }
                filterPickerRow(titleKey: "report.field.template", identifier: "angles.trends.filter.template") {
                    Picker(AppText.string("report.field.template", language: language), selection: templateBinding) {
                        ForEach(templateKeys, id: \.self) { key in
                            Text(verbatim: templateTitle(key)).tag(Optional(key))
                        }
                    }
                    .labelsHidden()
                }
                filterPickerRow(titleKey: "angles.trends.mark", identifier: "angles.trends.filter.mark") {
                    Picker(AppText.string("angles.trends.mark", language: language), selection: markBinding) {
                        ForEach(markKeys, id: \.self) { key in
                            Text(verbatim: markDisplay(key)).tag(Optional(key))
                        }
                    }
                    .labelsHidden()
                }
                filterPickerRow(titleKey: "report.field.formula", identifier: "angles.trends.filter.formula") {
                    Picker(AppText.string("report.field.formula", language: language), selection: formulaBinding) {
                        ForEach(formulaOptions, id: \.self) { formula in
                            Text(AppText.string("angles.formula.\(formula.rawValue)", language: language))
                                .tag(Optional(formula))
                        }
                    }
                    .labelsHidden()
                }
                filterPickerRow(titleKey: "angles.side", identifier: "angles.trends.filter.side") {
                    Picker(AppText.string("angles.side", language: language), selection: $selectedSide) {
                        ForEach([TrendSideFilter.all, .left, .right, .unspecified], id: \.self) { filter in
                            Text(AppText.string(filter.labelKey, language: language)).tag(filter)
                        }
                    }
                    .labelsHidden()
                }
            }
        }
    }

    private func filterPickerRow<Content: View>(
        titleKey: String, identifier: String, @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: OpenJumpSpacing.sm) {
            Text(AppText.string(titleKey, language: language))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.onSurfaceVariant)
                .frame(minWidth: 82, alignment: .leading)
            content()
                .tint(accentColor)
                .accessibilityIdentifier(identifier)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
    }

    private var ownerBinding: Binding<UUID?> {
        Binding(
            get: { selectedOwnerID },
            set: { newValue in
                guard newValue != selectedOwnerID else { return }
                selectedOwnerID = newValue
                Task { await loadTrends(applyInitial: false) }
            }
        )
    }

    private var templateBinding: Binding<String?> {
        Binding(
            get: { selectedTemplateKey },
            set: { newValue in
                guard newValue != selectedTemplateKey else { return }
                selectedTemplateKey = newValue
                reconcileMarkAndFormula()
            }
        )
    }

    private var markBinding: Binding<String?> {
        Binding(
            get: { selectedMarkKey },
            set: { newValue in
                guard newValue != selectedMarkKey else { return }
                selectedMarkKey = newValue
                reconcileFormula()
            }
        )
    }

    private var formulaBinding: Binding<AngleReadingFormula?> {
        Binding(
            get: { selectedFormula },
            set: { newValue in selectedFormula = newValue }
        )
    }

    // MARK: - Summary / chart / table cards

    private var summaryCard: some View {
        let sessions = visibleSeries.flatMap(\.sessions)
        let dates = sessions.map(\.sessionDate)
        let readings = sessions.flatMap(\.readings).map(\.displayDegrees)
        let count = sessions.count
        let latestPair = visibleSeries.compactMap { series -> (AngleBodySide?, AngleTrendPoint)? in
            guard let latest = series.latest else { return nil }
            return (series.key.side, latest)
        }.max { lhs, rhs in
            if lhs.1.session.sessionDate != rhs.1.session.sessionDate {
                return lhs.1.session.sessionDate < rhs.1.session.sessionDate
            }
            return trendSideRank(lhs.0) > trendSideRank(rhs.0)
        }
        let latestSession = latestPair?.1
        let latestSide = latestPair?.0
        let earliest = dates.min()
        let latestDate = dates.max()
        let minValue = readings.min()
        let maxValue = readings.max()
        return OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "chart.xyaxis.line").foregroundStyle(accentColor)
                    Text(verbatim: summaryTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                }
                Text(verbatim: formulaLabel(selectedFormula))
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                Text(verbatim: String(
                    format: AppText.string("angles.trends.summary.sessions", language: language),
                    locale: locale, count
                ))
                .font(.footnote)
                .foregroundStyle(theme.onSurfaceVariant)
                if let earliest, let latestDate {
                    Text(verbatim: String(
                        format: AppText.string("angles.trends.summary.span", language: language),
                        locale: locale,
                        earliest.formatted(.dateTime.year().month().day().locale(locale)),
                        latestDate.formatted(.dateTime.year().month().day().locale(locale))
                    ))
                    .font(.footnote)
                    .foregroundStyle(theme.onSurfaceVariant)
                }
                if let latestSession, let primary = latestSession.session.primaryReading {
                    Text(verbatim: latestSummary(latestSession: latestSession, primary: primary, side: latestSide))
                        .font(.footnote)
                        .foregroundStyle(theme.onSurfaceVariant)
                }
                if let minValue, let maxValue {
                    Text(verbatim: String(
                        format: AppText.string("angles.trends.summary.range", language: language),
                        locale: locale, formatDegrees(minValue), formatDegrees(maxValue)
                    ))
                    .font(.footnote)
                    .foregroundStyle(theme.onSurfaceVariant)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("angles.trends.summary")
    }

    private var summaryTitle: String {
        let title = templateTitle(selectedTemplateKey ?? "")
        let mark = markDisplay(selectedMarkKey ?? "")
        return "\(title) · \(mark)"
    }

    private func latestSummary(
        latestSession: AngleTrendPoint,
        primary: AngleTrendReading,
        side: AngleBodySide?
    ) -> String {
        var parts = [sideLabel(side), String(
            format: AppText.string("angles.trends.summary.latest", language: language),
            locale: locale, formatDegrees(primary.displayDegrees)
        )]
        if let qualifier = angleQualifierText(primary.qualifier, language: language) {
            parts.append(qualifier)
        }
        if let delta = latestSession.deltaDisplayDegrees {
            parts.append(formatDelta(delta))
        } else {
            parts.append(AppText.string("angles.trends.firstSession", language: language))
        }
        return parts.joined(separator: " · ")
    }

    private var chartCard: some View {
        let readings = visibleSeries.flatMap { series in
            series.sessions.flatMap(\.readings).map(\.displayDegrees)
        }
        let dates = visibleSeries.flatMap { $0.sessions.map(\.sessionDate) }
        return OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                trendLegend
                if let minDate = dates.min(), let maxDate = dates.max(),
                   let minReading = readings.min(), let maxReading = readings.max() {
                    let domain = makeDomain(minDate: minDate, maxDate: maxDate, minY: minReading, maxY: maxReading)
                    HStack(alignment: .center, spacing: 4) {
                        VStack(alignment: .trailing) {
                            Text(verbatim: formatDegrees(domain.maxY))
                            Spacer()
                            Text(verbatim: formatDegrees((domain.maxY + domain.minY) / 2))
                            Spacer()
                            Text(verbatim: formatDegrees(domain.minY))
                        }
                        .font(.caption2)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .frame(width: 44, height: 240)
                        .accessibilityHidden(true)
                        TrendChartCanvas(series: visibleSeries, domain: domain, theme: theme)
                            .frame(height: 240)
                            .accessibilityHidden(true)
                            .accessibilityIdentifier("angles.trends.chart")
                    }
                    HStack {
                        Spacer().frame(width: 48)
                        Text(verbatim: minDate.formatted(.dateTime.month().day().locale(locale)))
                        Spacer()
                        Text(verbatim: maxDate.formatted(.dateTime.month().day().locale(locale)))
                    }
                    .font(.caption2)
                    .foregroundStyle(theme.onSurfaceVariant)
                    Text(AppText.string("angles.trends.chart.caption", language: language))
                        .font(.caption2)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: chartAccessibilitySummary))
        .accessibilityIdentifier("angles.trends.chartCard")
    }

    private var trendLegend: some View {
        HStack(spacing: OpenJumpSpacing.md) {
            ForEach(visibleSeries) { series in
                let style = trendStyle(for: series.key.side)
                HStack(spacing: 4) {
                    TrendLegendGlyph(style: style)
                    Text(verbatim: sideLabel(series.key.side))
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("angles.trends.legend")
    }

    private var chartAccessibilitySummary: String {
        var parts = [summaryTitle, formulaLabel(selectedFormula)]
        for series in visibleSeries {
            let sessions = series.sessions
            let readings = sessions.flatMap(\.readings).map(\.displayDegrees)
            var sideParts = [sideLabel(series.key.side), String(
                format: AppText.string("angles.trends.summary.sessions", language: language),
                locale: locale, sessions.count
            )]
            if let min = readings.min(), let max = readings.max() {
                sideParts.append(String(
                    format: AppText.string("angles.trends.summary.range", language: language),
                    locale: locale, formatDegrees(min), formatDegrees(max)
                ))
            }
            if let latest = series.latest, let primary = latest.session.primaryReading {
                sideParts.append(latestSummary(
                    latestSession: latest, primary: primary, side: series.key.side
                ))
            }
            parts.append(sideParts.joined(separator: ", "))
        }
        let sessions = visibleSeries.flatMap(\.sessions)
        if visibleSeries.count > 1 {
            parts.append(String(
                format: AppText.string("angles.trends.summary.sessions", language: language),
                locale: locale, sessions.count
            ))
        }
        parts.append(AppText.string("angles.trends.chart.caption", language: language))
        return parts.joined(separator: ". ")
    }

    private var tableCard: some View {
        let rows = displayedTableRows
        let total = allReadingsCount
        return OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                Text(AppText.string("angles.trends.table.title", language: language))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                if total > rows.count {
                    Text(String(
                        format: AppText.string("angles.trends.table.showing", language: language),
                        locale: locale, rows.count, total
                    ))
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .accessibilityIdentifier("angles.trends.table.cap")
                }
                Text(AppText.string("angles.trends.table.caption", language: language))
                    .font(.caption2)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                LazyVStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    ForEach(rows) { row in
                        readingRow(row)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func readingRow(_ row: TrendTableRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(verbatim: row.sessionDate.formatted(
                    .dateTime.year().month().day().hour().minute().locale(locale)
                ))
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.onSurface)
                Spacer(minLength: 0)
                if row.isPrimary && row.hasMultipleReadings {
                    Text(AppText.string("angles.trends.table.primary", language: language))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(theme.surfaceContainerHigh, in: Capsule())
                        .foregroundStyle(theme.onSurfaceVariant)
                } else if !row.isPrimary {
                    Text(AppText.string("angles.trends.table.extra", language: language))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(theme.surfaceContainerHigh, in: Capsule())
                        .foregroundStyle(theme.onSurfaceVariant)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: String(
                    format: AppText.string("angles.trends.table.frame", language: language),
                    locale: locale, row.reading.assignedFrameIndex + 1
                ))
                .font(.caption)
                .foregroundStyle(theme.onSurfaceVariant)
                Text(verbatim: row.reading.markName)
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                Spacer(minLength: 0)
                Text(verbatim: formatDegrees(row.reading.displayDegrees))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                if let qualifier = angleQualifierText(row.reading.qualifier, language: language) {
                    Text(verbatim: qualifier)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(theme.surfaceContainerHigh, in: Capsule())
                        .foregroundStyle(theme.onSurfaceVariant)
                }
            }
            HStack(spacing: 6) {
                Text(verbatim: sideLabel(row.side))
                    .font(.caption2)
                    .foregroundStyle(theme.onSurfaceVariant)
                if row.isPrimary {
                    if let delta = row.deltaDisplayDegrees {
                        Text(verbatim: "Δ \(formatDelta(delta))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.onSurface)
                        if let previousDate = row.previousDate {
                            Text(verbatim: "· " + previousDate.formatted(.dateTime.month().day().locale(locale)))
                                .font(.caption2)
                                .foregroundStyle(theme.onSurfaceVariant)
                        }
                    } else {
                        Text(AppText.string("angles.trends.firstSession", language: language))
                            .font(.caption2)
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("angles.trends.row.\(row.id)")
    }

    // MARK: - Formatting helpers

    private func formatDegrees(_ value: Double) -> String {
        String(format: "%.1f°", locale: locale, value)
    }

    private func formatDelta(_ delta: Double) -> String {
        if abs(delta) < 0.05 { return String(format: "0.0°", locale: locale) }
        return String(format: "%+.1f°", locale: locale, delta)
    }

    private func sideLabel(_ side: AngleBodySide?) -> String {
        if let side { return AppText.string(side.titleKey, language: language) }
        return AppText.string("angles.side.unspecified", language: language)
    }

    private func templateTitle(_ key: String) -> String {
        resolvedAngleTitle(
            forKey: key, fallbackKey: key.isEmpty ? "—" : key,
            templates: templates, language: language
        )
    }

    private func markDisplay(_ key: String) -> String {
        report.series.first { $0.key.markKey == key }?.markName ?? key
    }

    private func formulaLabel(_ formula: AngleReadingFormula?) -> String {
        guard let formula else { return "" }
        return AppText.string("angles.formula.\(formula.rawValue)", language: language)
    }

    // MARK: - Domain / styles

    private func makeDomain(minDate: Date, maxDate: Date, minY: Double, maxY: Double) -> TrendChartDomain {
        var low = minY, high = maxY
        if high - low < 0.1 {
            low -= 5
            high += 5
        } else {
            let padding = (high - low) * 0.08
            low -= padding
            high += padding
        }
        return TrendChartDomain(minDate: minDate, maxDate: maxDate, minY: low, maxY: high)
    }

    private func trendStyle(for side: AngleBodySide?) -> TrendSeriesStyle {
        switch side {
        case .left:
            return TrendSeriesStyle(
                color: AngleColorCoding.color(fromArgb: AngleColorCoding.okabePaletteARGB[0]),
                dash: [], marker: .circle
            )
        case .right:
            return TrendSeriesStyle(
                color: AngleColorCoding.color(fromArgb: AngleColorCoding.okabePaletteARGB[1]),
                dash: [7, 4], marker: .square
            )
        case nil:
            return TrendSeriesStyle(
                color: AngleColorCoding.color(fromArgb: AngleColorCoding.okabePaletteARGB[3]),
                dash: [2, 4], marker: .diamond
            )
        }
    }

    // MARK: - Loading / reconciliation

    private func initialLoad() async {
        guard let store = state.store else {
            loading = false
            errorText = AppText.string("angles.trends.error", language: language)
            return
        }
        athletes = (try? await store.athletes(includeArchived: true)) ?? []
        templates = (try? await store.angleTemplates(includeArchived: true)) ?? []
        if selectedOwnerID == nil {
            selectedOwnerID = initialOwnerID
                ?? state.preferences.resolveActiveAthlete(in: state.athletes)
                ?? athletes.first(where: { $0.archivedAt == nil })?.id
                ?? athletes.first?.id
        }
        await loadTrends(applyInitial: !didApplyInitial)
    }

    private func loadTrends(applyInitial: Bool) async {
        loadGeneration += 1
        let generation = loadGeneration
        guard let store = state.store, let ownerID = selectedOwnerID else {
            loading = false
            report = AngleTrendReport(series: [], collapsedRevisionCount: 0, excludedUnownedAnalysisCount: 0, skippedUnmeasurableReadingCount: 0)
            return
        }
        loading = true
        errorText = nil
        let analyses: [SavedAngleAnalysis]
        do {
            analyses = try await store.angleAnalyses(ownerID: ownerID, limit: 500)
        } catch {
            guard generation == loadGeneration else { return }
            loading = false
            report = AngleTrendReport(
                series: [], collapsedRevisionCount: 0,
                excludedUnownedAnalysisCount: 0, skippedUnmeasurableReadingCount: 0
            )
            errorText = AppText.string("angles.trends.error", language: language)
            return
        }
        let loadedTemplates = (try? await store.angleTemplates(includeArchived: true)) ?? []
        guard !Task.isCancelled else { return }
        let built = await Task.detached(priority: .userInitiated) {
            AngleTrendSeriesBuilder.build(from: analyses)
        }.value
        guard generation == loadGeneration, !Task.isCancelled else { return }
        templates = loadedTemplates
        analysesFetched = analyses.count
        report = built
        loading = false
        reconcileSelections(applyInitial: applyInitial)
        didApplyInitial = true
    }

    private func reconcileSelections(applyInitial: Bool) {
        if applyInitial {
            if let initial = initialAnalysis {
                if templateKeys.contains(AngleTrendSeriesBuilder.templateKey(for: initial)) {
                    selectedTemplateKey = AngleTrendSeriesBuilder.templateKey(for: initial)
                }
                let sortedFrames = initial.frames.sorted { $0.ordinal < $1.ordinal }
                if let mark = sortedFrames.first?.marks.sorted(by: { $0.ordinal < $1.ordinal }).first {
                    let key = AngleTrendSeriesBuilder.normalizedMarkKey(mark.name)
                    if report.series.contains(where: {
                        $0.key.templateKey == selectedTemplateKey && $0.key.markKey == key
                    }) { selectedMarkKey = key }
                }
                if formulaOptions.contains(initial.effectiveFormula) {
                    selectedFormula = initial.effectiveFormula
                }
            }
        }
        if selectedTemplateKey == nil || !templateKeys.contains(selectedTemplateKey ?? "") {
            selectedTemplateKey = templateKeys.first
        }
        reconcileMarkAndFormula()
    }

    private func reconcileMarkAndFormula() {
        let marks = markKeys
        if selectedMarkKey == nil || !marks.contains(selectedMarkKey ?? "") {
            selectedMarkKey = marks.first
        }
        reconcileFormula()
    }

    private func reconcileFormula() {
        let formulas = formulaOptions
        if selectedFormula == nil || !formulas.contains(selectedFormula ?? .direct) {
            selectedFormula = formulas.first
        }
    }
}

// MARK: - Chart

private enum TrendMarkerShape { case circle, square, diamond }

private struct TrendSeriesStyle {
    let color: Color
    let dash: [CGFloat]
    let marker: TrendMarkerShape
}

private struct TrendLegendGlyph: View {
    let style: TrendSeriesStyle

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 5)
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            context.stroke(path, with: .color(style.color), style: StrokeStyle(lineWidth: 2, dash: style.dash))
            drawTrendMarker(context: &context, at: CGPoint(x: rect.midX, y: rect.midY), style: style, radius: 3.5)
        }
        .frame(width: 28, height: 16)
        .accessibilityHidden(true)
    }
}

private func drawTrendMarker(
    context: inout GraphicsContext, at point: CGPoint, style: TrendSeriesStyle, radius: CGFloat
) {
    switch style.marker {
    case .circle:
        let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        context.fill(Path(ellipseIn: rect), with: .color(style.color))
    case .square:
        let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        context.fill(Path(rect), with: .color(style.color))
    case .diamond:
        var path = Path()
        path.move(to: CGPoint(x: point.x, y: point.y - radius))
        path.addLine(to: CGPoint(x: point.x + radius, y: point.y))
        path.addLine(to: CGPoint(x: point.x, y: point.y + radius))
        path.addLine(to: CGPoint(x: point.x - radius, y: point.y))
        path.closeSubpath()
        context.fill(path, with: .color(style.color))
    }
}

private struct TrendChartCanvas: View {
    let series: [AngleTrendSeries]
    let domain: TrendChartDomain
    let theme: OpenJumpThemeColors

    private let maxVisualSamples = ChartDownsampler.defaultMaxPoints

    var body: some View {
        Canvas { context, size in
            let plot = CGRect(x: 8, y: 10, width: max(size.width - 16, 1), height: max(size.height - 20, 1))
            // Horizontal grid at min, mid, max.
            for fraction in [0.0, 0.5, 1.0] {
                var grid = Path()
                let y = plot.minY + CGFloat(fraction) * plot.height
                grid.move(to: CGPoint(x: plot.minX, y: y))
                grid.addLine(to: CGPoint(x: plot.maxX, y: y))
                context.stroke(grid, with: .color(theme.outlineVariant.opacity(0.45)), lineWidth: 0.5)
            }
            let totalBudget = maxVisualSamples
            let perSeriesBudget = max(4, totalBudget / max(series.count, 1))
            for item in series {
                let style = trendStyle(for: item.key.side)
                let sessions = item.sessions
                guard !sessions.isEmpty else { continue }
                let xs = sessions.map { $0.sessionDate.timeIntervalSince1970 }
                let ys = sessions.compactMap { $0.primaryReading?.displayDegrees }
                guard ys.count == sessions.count else { continue }
                let indices: [Int]
                if sessions.count > perSeriesBudget {
                    indices = ChartDownsampler.selectedIndices(xs: xs, ys: ys, maxPoints: perSeriesBudget)
                } else {
                    indices = Array(sessions.indices)
                }
                guard !indices.isEmpty else { continue }
                // Range bars for multi-reading sessions (selected samples only).
                for index in indices {
                    let session = sessions[index]
                    guard let low = session.minDisplayDegrees, let high = session.maxDisplayDegrees,
                          high > low else { continue }
                    let x = domain.x(session.sessionDate, in: plot)
                    let yLow = domain.y(low, in: plot)
                    let yHigh = domain.y(high, in: plot)
                    var bar = Path()
                    bar.move(to: CGPoint(x: x, y: yLow))
                    bar.addLine(to: CGPoint(x: x, y: yHigh))
                    bar.move(to: CGPoint(x: x - 4, y: yLow))
                    bar.addLine(to: CGPoint(x: x + 4, y: yLow))
                    bar.move(to: CGPoint(x: x - 4, y: yHigh))
                    bar.addLine(to: CGPoint(x: x + 4, y: yHigh))
                    context.stroke(bar, with: .color(style.color.opacity(0.65)), lineWidth: 1.5)
                }
                var line = Path()
                for (offset, index) in indices.enumerated() {
                    let session = sessions[index]
                    guard let primary = session.primaryReading else { continue }
                    let point = CGPoint(
                        x: domain.x(session.sessionDate, in: plot),
                        y: domain.y(primary.displayDegrees, in: plot)
                    )
                    if offset == 0 { line.move(to: point) } else { line.addLine(to: point) }
                }
                context.stroke(
                    line, with: .color(style.color),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: style.dash)
                )
                for index in indices {
                    let session = sessions[index]
                    guard let primary = session.primaryReading else { continue }
                    let point = CGPoint(
                        x: domain.x(session.sessionDate, in: plot),
                        y: domain.y(primary.displayDegrees, in: plot)
                    )
                    drawTrendMarker(context: &context, at: point, style: style, radius: 3.5)
                }
            }
        }
    }

    private func trendStyle(for side: AngleBodySide?) -> TrendSeriesStyle {
        switch side {
        case .left:
            return TrendSeriesStyle(
                color: AngleColorCoding.color(fromArgb: AngleColorCoding.okabePaletteARGB[0]),
                dash: [], marker: .circle
            )
        case .right:
            return TrendSeriesStyle(
                color: AngleColorCoding.color(fromArgb: AngleColorCoding.okabePaletteARGB[1]),
                dash: [7, 4], marker: .square
            )
        case nil:
            return TrendSeriesStyle(
                color: AngleColorCoding.color(fromArgb: AngleColorCoding.okabePaletteARGB[3]),
                dash: [2, 4], marker: .diamond
            )
        }
    }
}

// MARK: - Previous-session comparison sheet

struct AnglePreviousSessionCompareSheet: View {
    @ObservedObject var state: AppState
    let analysis: SavedAngleAnalysis

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openJumpTheme) private var theme
    @State private var comparison: AngleSessionComparison?
    @State private var loading = true

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView()
                        .accessibilityIdentifier("angles.compare.loading")
                } else if let comparison, !comparison.deltas.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                            Text(verbatim: "\(AppText.string("angles.trends.compare.current", language: language)) · \(comparison.currentSessionDate.formatted(.dateTime.year().month().day().locale(locale)))")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(theme.onSurfaceVariant)
                                .accessibilityIdentifier("angles.compare.currentDate")
                            if analysis.ownerID == nil {
                                Text(AppText.string("angles.trends.compare.unowned", language: language))
                                    .font(.footnote)
                                    .foregroundStyle(theme.onSurfaceVariant)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            ForEach(Array(comparison.deltas.enumerated()), id: \.offset) { _, delta in
                                deltaCard(delta)
                            }
                        }
                        .padding()
                    }
                } else {
                    Text(AppText.string("angles.trends.compare.noData", language: language))
                        .foregroundStyle(theme.onSurfaceVariant)
                        .padding()
                        .accessibilityIdentifier("angles.compare.noData")
                }
            }
            .background(theme.background.ignoresSafeArea())
            .openJumpNavigationBar(title: AppText.string("angles.trends.compare.title", language: language))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                }
            }
            .task { await load() }
        }
        .accessibilityIdentifier("angles.compare")
    }

    private func load() async {
        guard let store = state.store else {
            loading = false
            comparison = AngleSessionComparison(currentSessionDate: analysis.createdAt, deltas: [])
            return
        }
        var analyses = (try? await store.angleAnalyses(ownerID: analysis.ownerID, limit: 500)) ?? []
        if !analyses.contains(where: { $0.id == analysis.id }) {
            analyses.append(analysis)
        }
        let built = await Task.detached(priority: .userInitiated) {
            AngleTrendSeriesBuilder.sessionComparison(for: analysis, analyses: analyses)
        }.value
        comparison = built
        loading = false
    }

    private func deltaCard(_ delta: AngleSessionDelta) -> some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: delta.markName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(AppText.string("angles.trends.compare.current", language: language))
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                    Text(verbatim: formatReading(delta.current))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                    Spacer(minLength: 0)
                }
                if let previous = delta.previous, let previousDate = delta.previousSessionDate {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: String(
                            format: AppText.string("angles.trends.compare.previous", language: language),
                            locale: locale,
                            previousDate.formatted(.dateTime.year().month().day().locale(locale))
                        ))
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                        Text(verbatim: formatReading(previous))
                            .font(.body.weight(.semibold))
                            .foregroundStyle(theme.onSurface)
                        Spacer(minLength: 0)
                    }
                    Text(verbatim: "\(AppText.string("angles.trends.table.delta", language: language)): \(formatDelta(delta.deltaDisplayDegrees ?? 0))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                        .accessibilityIdentifier("angles.compare.delta")
                } else if analysis.ownerID != nil {
                    Text(AppText.string("angles.trends.compare.noPrevious", language: language))
                        .font(.footnote)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .accessibilityIdentifier("angles.compare.noPrevious")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func formatReading(_ reading: AngleTrendReading) -> String {
        var parts = [formatDegrees(reading.displayDegrees)]
        if let qualifier = angleQualifierText(reading.qualifier, language: language) {
            parts.append(qualifier)
        }
        return parts.joined(separator: " · ")
    }

    private func formatDegrees(_ value: Double) -> String {
        String(format: "%.1f°", locale: locale, value)
    }

    private func formatDelta(_ delta: Double) -> String {
        if abs(delta) < 0.05 { return String(format: "0.0°", locale: locale) }
        return String(format: "%+.1f°", locale: locale, delta)
    }
}
#endif
