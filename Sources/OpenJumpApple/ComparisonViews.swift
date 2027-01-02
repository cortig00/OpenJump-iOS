#if os(iOS)
import SwiftUI
import OpenJumpCore

/// Multi-athlete comparison view model supporting 2–12 athletes, group
/// pre-selection, period filtering, modality filtering, configurable encoder
/// load grouping (±0.25 kg vs exact), sorting, trend points, and exports.
@MainActor
final class AthleteComparisonViewModel: ObservableObject {
    @Published private(set) var athletes: [Athlete]
    private let store: SQLiteStore?

    @Published private(set) var selectedIDs: Set<UUID> = []
    @Published private(set) var series: [ComparisonSeries] = []
    @Published private(set) var selectedSeries: ComparisonSeries?
    @Published private(set) var rows: [AthleteComparisonRow] = []
    @Published private(set) var optionsLoading = false
    @Published private(set) var optionsError = false
    @Published private(set) var resultsPrepared = false

    @Published var period: ComparisonPeriod = .allTime
    @Published var sort: ComparisonSortCriterion = .best
    @Published var modalityFilter: ComparisonModalityFilter = .all
    @Published var groupSimilarEncoderLoads: Bool = true

    private var rawCache: [UUID: AthleteComparisonData] = [:]
    private var optionsTask: Task<Void, Never>?
    private var optionsGeneration = 0

    init(athletes: [Athlete], store: SQLiteStore?) {
        self.athletes = athletes
        self.store = store
    }

    func updateAthletes(_ latest: [Athlete]) {
        athletes = latest
    }

    var encoderToleranceKg: Double {
        groupSimilarEncoderLoads
            ? AthleteComparison.encoderSimilarLoadToleranceKg
            : AthleteComparison.encoderLoadToleranceKg
    }

    var canStart: Bool {
        AthleteComparison.canStart(selectedIDs: selectedIDs, max: AthleteComparison.maxCoachAthletes)
    }

    var selectedAthletes: [Athlete] {
        AthleteComparison.selectedAthletes(athletes, selectedIDs: selectedIDs)
    }

    var visibleSeries: [ComparisonSeries] {
        guard modalityFilter != .all else { return series }
        return series.filter { $0.modality == modalityFilter }
    }

    var rankedRows: [AthleteComparisonRow] {
        AthleteComparison.rankRows(rows: rows, by: sort)
    }

    func toggle(_ athlete: Athlete) {
        let next = AthleteComparison.selectionAfterToggle(selectedIDs, id: athlete.id, max: AthleteComparison.maxCoachAthletes)
        guard next != selectedIDs else { return }
        selectedIDs = next
        resetResults()
    }

    func selectAthletes(_ ids: [UUID]) {
        let capped = Array(ids.prefix(AthleteComparison.maxCoachAthletes))
        selectedIDs = Set(capped)
        resetResults()
    }

    func clearSelection() {
        selectedIDs.removeAll()
        resetResults()
    }

    func resetResults() {
        optionsTask?.cancel()
        optionsTask = nil
        optionsGeneration += 1
        rawCache = [:]
        series = []
        selectedSeries = nil
        rows = []
        optionsLoading = false
        optionsError = false
        resultsPrepared = false
    }

    func cancel() {
        optionsTask?.cancel()
        optionsTask = nil
        optionsGeneration += 1
    }

    func prepareResults(force: Bool = false) {
        guard canStart else { return }
        if resultsPrepared && !force { return }
        guard let store else {
            optionsError = true
            resultsPrepared = true
            return
        }
        optionsTask?.cancel()
        optionsGeneration += 1
        let generation = optionsGeneration
        let athletesSnapshot = selectedAthletes
        rawCache = [:]
        series = []
        selectedSeries = nil
        rows = []
        optionsLoading = true
        optionsError = false
        resultsPrepared = true
        optionsTask = Task { [weak self] in
            await self?.loadOptions(store: store, athletes: athletesSnapshot, generation: generation)
        }
    }

    func selectSeries(_ s: ComparisonSeries) {
        guard series.contains(s) else { return }
        selectedSeries = s
        recomputeRows()
    }

    func recomputeForFilterChange() {
        let filteredInputs = selectedAthletes.compactMap { rawCache[$0.id] }.map {
            AthleteComparison.filtered($0, period: period)
        }
        let options = AthleteComparison.seriesOptions(filteredInputs, encoderToleranceKg: encoderToleranceKg)
        series = options
        if let current = selectedSeries, options.contains(current), (modalityFilter == .all || current.modality == modalityFilter) {
            selectedSeries = current
        } else {
            selectedSeries = modalityFilter == .all ? options.first : visibleSeries.first
        }
        recomputeRows()
    }

    private func recomputeRows() {
        guard let current = selectedSeries else { rows = []; return }
        rows = selectedAthletes.map { athlete in
            let filtered = rawCache[athlete.id].map { AthleteComparison.filtered($0, period: period) }
            return AthleteComparisonRow(
                athlete: athlete,
                stats: AthleteComparison.stats(data: filtered, series: current, encoderToleranceKg: encoderToleranceKg)
            )
        }
    }

    func trendData(for series: ComparisonSeries) -> [(athlete: Athlete, points: [(date: Date, value: Double)])] {
        let top = rankedRows.filter { ($0.stats?.count ?? 0) > 0 }.prefix(4)
        return top.compactMap { row in
            let filtered = rawCache[row.athlete.id].map { AthleteComparison.filtered($0, period: period) }
            let pts = AthleteComparison.trendPoints(data: filtered, series: series, encoderToleranceKg: encoderToleranceKg)
            guard !pts.isEmpty else { return nil }
            return (row.athlete, pts)
        }
    }

    private func loadOptions(store: SQLiteStore, athletes: [Athlete], generation: Int) async {
        var loaded: [UUID: AthleteComparisonData] = [:]
        do {
            for athlete in athletes {
                if Task.isCancelled { return }
                async let measurementsTask = Self.allMeasurements(store: store, ownerID: athlete.id)
                async let encoderTask = store.encoderComparisonRecords(ownerID: athlete.id)
                async let fvpTask = store.fvpAssessments(ownerID: athlete.id, limit: 100)
                async let mobilityTask = store.mobilityEvaluations(ownerID: athlete.id, limit: 100)
                let measurements = try await measurementsTask
                let encoderRecords = try await encoderTask
                let fvp = (try? await fvpTask) ?? []
                let mobility = (try? await mobilityTask) ?? []
                loaded[athlete.id] = AthleteComparisonData(
                    measurements: measurements,
                    encoderRecords: encoderRecords,
                    fvpAssessments: fvp,
                    mobilityEvaluations: mobility,
                    bodyWeightKg: athlete.weightKg
                )
            }
        } catch is CancellationError {
            return
        } catch {
            guard generation == optionsGeneration, !Task.isCancelled else { return }
            optionsLoading = false
            optionsError = true
            return
        }
        guard generation == optionsGeneration, !Task.isCancelled else { return }
        rawCache = loaded
        recomputeForFilterChange()
        optionsLoading = false
        optionsError = false
    }

    private static func allMeasurements(
        store: SQLiteStore, ownerID: UUID
    ) async throws -> [SavedMeasurement] {
        var result: [SavedMeasurement] = []
        var cursor: (date: Date, id: UUID)?
        var pageCount = 0
        while true {
            if Task.isCancelled { throw CancellationError() }
            let page = try await store.history(ownerID: ownerID, limit: 200, before: cursor)
            result.append(contentsOf: page.items)
            guard let next = page.nextBefore else { break }
            if let cursor, cursor.date == next.date, cursor.id == next.id { break }
            pageCount += 1
            if pageCount > 100_000 { break }
            cursor = next
        }
        return result
    }
}

@MainActor
struct ComparisonView: View {
    @ObservedObject var state: AppState
    var initialGroupID: UUID? = nil
    var embeddedInNavigationStack: Bool = true

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var model: AthleteComparisonViewModel
    @State private var showingResults = false
    @State private var searchQuery = ""
    @State private var showArchived = false
    @State private var activeGroups: [AthleteGroupSummary] = []
    @State private var groupMembersCache: [UUID: [UUID]] = [:]
    @State private var didApplyInitialGroup = false
    @State private var showReport = false
    @State private var csvShareURL: URL?

    init(state: AppState, initialGroupID: UUID? = nil, embeddedInNavigationStack: Bool = true) {
        self.state = state
        self.initialGroupID = initialGroupID
        self.embeddedInNavigationStack = embeddedInNavigationStack
        _model = StateObject(
            wrappedValue: AthleteComparisonViewModel(
                athletes: state.athletes,
                store: state.store
            )
        )
    }

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var units: UnitProfile { state.preferences.units }
    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    private var filteredAthletes: [Athlete] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.athletes.filter { athlete in
            if !showArchived && athlete.archivedAt != nil { return false }
            if trimmed.isEmpty { return true }
            return athlete.name.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    var body: some View {
        Group {
            if embeddedInNavigationStack {
                NavigationStack { comparisonScaffold }
            } else {
                comparisonScaffold
            }
        }
        .appLocale(language)
        .onChange(of: state.athletes) { latest in
            model.updateAthletes(latest)
        }
        .onChange(of: model.period) { _ in if showingResults { model.recomputeForFilterChange() } }
        .onChange(of: model.modalityFilter) { _ in if showingResults { model.recomputeForFilterChange() } }
        .onChange(of: model.groupSimilarEncoderLoads) { _ in if showingResults { model.recomputeForFilterChange() } }
        .task { await loadGroupsAndApplyInitial() }
        .onDisappear { model.cancel() }
        .sheet(isPresented: $showReport) {
            if let series = model.selectedSeries {
                let trends = model.trendData(for: series).map { (athleteName: $0.athlete.name, points: $0.points) }
                ComparisonReportSheet(
                    state: state,
                    series: series,
                    seriesTitle: seriesLabel(series),
                    periodLabel: periodLabel(model.period),
                    sortLabel: sortLabel(model.sort),
                    rows: model.rankedRows,
                    trendSeries: trends
                )
            }
        }
        .sheet(item: Binding(
            get: { csvShareURL.map { IdentifiableURL(url: $0) } },
            set: { if $0 == nil { if let u = csvShareURL { try? FileManager.default.removeItem(at: u) }; csvShareURL = nil } }
        )) { item in
            ShareActivityView(items: [item.url])
        }
    }

    private struct IdentifiableURL: Identifiable {
        let url: URL
        var id: String { url.absoluteString }
    }

    private var comparisonScaffold: some View {
        Group {
            if showingResults {
                resultsContent
            } else {
                selectionContent
            }
        }
        .background(theme.background.ignoresSafeArea())
        .openJumpNavigationBar(title: text(showingResults ? "comparison.resultsTitle" : "comparison.title"))
        .toolbar {
            if embeddedInNavigationStack {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(text("common.close"))
                    .accessibilityIdentifier("comparison.close")
                }
            }
            if showingResults {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if let series = model.selectedSeries, !model.rankedRows.isEmpty {
                        Menu {
                            Button { showReport = true } label: {
                                Label(text("report.export"), systemImage: "doc.richtext")
                            }
                            Button { exportCSV(series: series) } label: {
                                Label(text("common.exportCSV"), systemImage: "tablecells")
                            }
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .frame(width: 36, height: 44)
                                .contentShape(Rectangle())
                        }
                    }
                    Button(text("comparison.editSelection")) {
                        showingResults = false
                    }
                    .accessibilityIdentifier("comparison.editSelection")
                }
            }
        }
    }

    // MARK: - Athlete selection

    private var selectionContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                if model.athletes.count < 2 {
                    OpenJumpEmptyState(
                        title: text("comparison.title"),
                        systemImage: "person.2",
                        description: Text(text("comparison.needsTwo"))
                    )
                    .frame(minHeight: 320)
                } else {
                    HStack {
                        Text(String(format: text("comparison.chooseAthletesRange"), locale: locale, AthleteComparison.maxCoachAthletes))
                            .font(.title3.bold())
                            .foregroundStyle(theme.onSurface)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        if !model.selectedIDs.isEmpty {
                            Button(text("groups.selectNone")) {
                                model.clearSelection()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primary)
                        }
                    }
                    Text(
                        String(
                            format: text("comparison.selectedCount"),
                            locale: locale,
                            model.selectedIDs.count,
                            AthleteComparison.maxCoachAthletes
                        )
                    )
                    .font(.subheadline)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .monospacedDigit()
                    .accessibilityIdentifier("comparison.selectedCount")

                    if !activeGroups.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: OpenJumpSpacing.xs) {
                                ForEach(activeGroups) { summary in
                                    Button {
                                        if let ids = groupMembersCache[summary.group.id] {
                                            model.selectAthletes(ids)
                                        }
                                    } label: {
                                        Label(summary.group.name, systemImage: "person.3")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(theme.primary)
                                            .padding(.horizontal, 12)
                                            .frame(minHeight: 34)
                                            .background(theme.primaryContainer.opacity(0.45), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(theme.onSurfaceVariant)
                        TextField(
                            "",
                            text: $searchQuery,
                            prompt: Text(text("profiles.search"))
                                .foregroundColor(theme.onSurfaceVariant)
                        )
                            .foregroundStyle(theme.onSurface)
                            .tint(theme.primary)
                            .autocorrectionDisabled()
                        if !searchQuery.isEmpty {
                            Button { searchQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(theme.onSurfaceVariant)
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 40)
                    .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(theme.outlineVariant.opacity(0.65), lineWidth: 1)
                    )

                    if model.athletes.contains(where: { $0.archivedAt != nil }) {
                        Toggle(text("comparison.includeArchived"), isOn: $showArchived)
                            .font(.subheadline)
                    }

                    LazyVStack(spacing: OpenJumpSpacing.sm) {
                        ForEach(filteredAthletes) { athlete in
                            athleteChoiceRow(athlete)
                        }
                    }
                }
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.top, OpenJumpSpacing.sm)
            .padding(.bottom, OpenJumpSpacing.xl)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            if model.athletes.count >= 2 {
                VStack(spacing: 0) {
                    Divider().overlay(theme.outlineVariant.opacity(0.4))
                    OpenJumpPrimaryButton(
                        title: String(format: text("comparison.cta"), locale: locale, model.selectedIDs.count),
                        systemImage: "chart.bar.xaxis",
                        disabled: !model.canStart
                    ) {
                        model.prepareResults()
                        showingResults = true
                    }
                    .accessibilityIdentifier("comparison.cta")
                    .padding(.horizontal, OpenJumpSpacing.lg)
                    .padding(.top, OpenJumpSpacing.sm)
                    .padding(.bottom, OpenJumpSpacing.sm)
                }
                .background(theme.background)
            }
        }
    }

    private func athleteChoiceRow(_ athlete: Athlete) -> some View {
        let selected = model.selectedIDs.contains(athlete.id)
        let maxed = !selected && model.selectedIDs.count >= AthleteComparison.maxCoachAthletes
        return Button { model.toggle(athlete) } label: {
            HStack(spacing: OpenJumpSpacing.md) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? theme.primary : theme.onSurfaceVariant)
                    .accessibilityHidden(true)
                AthleteAvatarView(name: athlete.name, key: athlete.avatarKey, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(athlete.name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                        .lineLimit(2)
                    if athlete.archivedAt != nil {
                        Text(text("profiles.archived"))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(OpenJumpSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
            .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    .stroke(selected ? theme.primary.opacity(0.65) : theme.outlineVariant.opacity(0.35), lineWidth: selected ? 1.5 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(maxed)
        .opacity(maxed ? 0.45 : 1)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("comparison.athlete.\(athlete.id.uuidString)")
    }

    // MARK: - Results

    private var resultsContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                selectedAthleteChips
                periodAndSortControls
                if model.optionsLoading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                } else if model.optionsError {
                    errorBlock(retry: { model.prepareResults(force: true) })
                } else if model.series.isEmpty {
                    OpenJumpEmptyState(
                        title: text("comparison.noSeriesTitle"),
                        systemImage: "chart.bar.xaxis",
                        description: Text(text("comparison.noSeries"))
                    )
                    .frame(minHeight: 220)
                } else {
                    modalityChips
                    seriesSelector
                    if let selected = model.selectedSeries {
                        if case .encoder = selected {
                            Toggle(text("comparison.groupSimilarLoads"), isOn: $model.groupSimilarEncoderLoads)
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 4)
                        }
                        coverageTrendAndRows(for: selected)
                    }
                }
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.top, OpenJumpSpacing.sm)
            .padding(.bottom, OpenJumpSpacing.xl)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private var periodAndSortControls: some View {
        HStack(spacing: OpenJumpSpacing.sm) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ComparisonPeriod.allCases) { p in
                        let selected = model.period == p
                        Button { model.period = p } label: {
                            Text(periodLabel(p))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? theme.onPrimary : theme.onSurfaceVariant)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 34)
                                .background(selected ? theme.primary : theme.surfaceContainerHigh, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Menu {
                ForEach(ComparisonSortCriterion.allCases) { criterion in
                    Button { model.sort = criterion } label: {
                        if model.sort == criterion {
                            Label(sortLabel(criterion), systemImage: "checkmark")
                        } else {
                            Text(sortLabel(criterion))
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.caption.weight(.semibold))
                    Text(sortLabel(model.sort))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(theme.primary)
                .padding(.horizontal, 10)
                .frame(minHeight: 34)
                .background(theme.primaryContainer.opacity(0.45), in: Capsule())
            }
        }
    }

    @ViewBuilder
    private var modalityChips: some View {
        let availableModalities = [ComparisonModalityFilter.all] + ComparisonModalityFilter.allCases.filter { m in
            m != .all && model.series.contains(where: { $0.modality == m })
        }
        if availableModalities.count > 2 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(availableModalities) { modality in
                        let selected = model.modalityFilter == modality
                        Button { model.modalityFilter = modality } label: {
                            Text(modalityLabel(modality))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? theme.onPrimary : theme.onSurfaceVariant)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 32)
                                .background(selected ? theme.primary : theme.surfaceContainerLow, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var selectedAthleteChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: OpenJumpSpacing.sm) {
                ForEach(model.selectedAthletes) { athlete in
                    HStack(spacing: 6) {
                        AthleteAvatarView(name: athlete.name, key: athlete.avatarKey, size: 26)
                        Text(athlete.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.onSurface)
                            .lineLimit(1)
                    }
                    .padding(.leading, 4)
                    .padding(.trailing, 10)
                    .padding(.vertical, 4)
                    .background(theme.surfaceContainerLow, in: Capsule())
                }
            }
        }
    }

    private var seriesSelector: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(text("comparison.chooseSeries"))
                .font(.headline)
                .foregroundStyle(theme.onSurface)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    ForEach(model.visibleSeries, id: \.key) { series in
                        let selected = model.selectedSeries == series
                        Button { model.selectSeries(series) } label: {
                            Text(seriesLabel(series))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(selected ? theme.onPrimary : theme.onSurface)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .frame(minHeight: 44)
                                .background(selected ? theme.primary : theme.surfaceContainerLow, in: Capsule())
                                .overlay(Capsule().stroke(selected ? Color.clear : theme.outlineVariant.opacity(0.5), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("comparison.series.\(series.key)")
                    }
                }
                .padding(.horizontal, 1)
            }
        }
    }

    @ViewBuilder
    private func coverageTrendAndRows(for series: ComparisonSeries) -> some View {
        let ranked = model.rankedRows
        let coverage = AthleteComparison.coverage(rows: model.rows)
        let dataRows = AthleteComparison.dataRows(rows: model.rows)
        let maxBarValue: Double? = ranked.compactMap { row -> Double? in
            switch model.sort {
            case .best, .consistency: return row.stats?.best
            case .recent: return row.stats?.recent
            case .average: return row.stats?.average
            }
        }.max()
        let leaderValue: Double? = {
            guard model.sort != .consistency else { return maxBarValue }
            guard let first = ranked.first?.stats else { return nil }
            switch model.sort {
            case .best: return first.best
            case .recent: return first.recent
            case .average: return first.average
            case .consistency: return maxBarValue
            }
        }()

        if coverage == .none {
            OpenJumpEmptyState(
                title: text("comparison.noPointsTitle"),
                systemImage: "chart.bar.xaxis",
                description: Text(text("comparison.noPoints"))
            )
            .frame(minHeight: 200)
        } else {
            let trends = model.trendData(for: series)
            if trends.contains(where: { $0.points.count >= 2 }) {
                multiAthleteTrendChart(trends: trends, series: series)
            }
            Text(coverageText(coverage, dataCount: dataRows.count))
                .font(.subheadline)
                .foregroundStyle(theme.onSurfaceVariant)
                .accessibilityIdentifier("comparison.coverage")
            ForEach(Array(ranked.enumerated()), id: \.element.athlete.id) { index, row in
                let hasData = (row.stats?.count ?? 0) > 0
                comparisonCard(
                    row: row,
                    series: series,
                    rank: hasData ? index + 1 : nil,
                    leaderValue: leaderValue,
                    maxBarValue: maxBarValue
                )
            }
        }
    }

    private func multiAthleteTrendChart(
        trends: [(athlete: Athlete, points: [(date: Date, value: Double)])],
        series: ComparisonSeries
    ) -> some View {
        let palette: [Color] = [
            Color(uiColor: OpenJumpPalette.okabeBlue),
            Color(uiColor: OpenJumpPalette.okabeVermilion),
            Color(uiColor: OpenJumpPalette.okabeBluishGreen),
            Color(uiColor: OpenJumpPalette.okabeAmber),
        ]
        let allPoints = trends.flatMap(\.points)
        let minDate = allPoints.map(\.date).min() ?? Date()
        let maxDate = allPoints.map(\.date).max() ?? Date()
        let minVal = allPoints.map(\.value).min() ?? 0
        let maxVal = allPoints.map(\.value).max() ?? 1
        let valSpan = max(maxVal - minVal, max(abs(maxVal) * 0.1, 1.0))
        let padMin = minVal - valSpan * 0.1
        let padMax = maxVal + valSpan * 0.1
        let timeSpan = max(maxDate.timeIntervalSince(minDate), 1.0)

        return OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                Text(text("charts.title"))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(theme.onSurface)
                Canvas { context, size in
                    let left: CGFloat = 8
                    let right: CGFloat = 8
                    let top: CGFloat = 10
                    let bottom: CGFloat = 10
                    let plotW = max(1, size.width - left - right)
                    let plotH = max(1, size.height - top - bottom)

                    for (idx, item) in trends.enumerated() {
                        let color = palette[idx % palette.count]
                        var path = Path()
                        for (pIdx, pt) in item.points.enumerated() {
                            let x = left + CGFloat(pt.date.timeIntervalSince(minDate) / timeSpan) * plotW
                            let y = top + (1.0 - CGFloat((pt.value - padMin) / (padMax - padMin))) * plotH
                            if pIdx == 0 { path.move(to: CGPoint(x: x, y: y)) }
                            else { path.addLine(to: CGPoint(x: x, y: y)) }
                            context.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)), with: .color(color))
                        }
                        if item.points.count >= 2 {
                            context.stroke(path, with: .color(color), lineWidth: 2.2)
                        }
                    }
                }
                .frame(height: 150)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: OpenJumpSpacing.md) {
                        ForEach(Array(trends.enumerated()), id: \.element.athlete.id) { idx, item in
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(palette[idx % palette.count])
                                    .frame(width: 8, height: 8)
                                Text(item.athlete.name)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(theme.onSurfaceVariant)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("comparison.trendChart")
    }

    private func comparisonCard(
        row: AthleteComparisonRow,
        series: ComparisonSeries,
        rank: Int?,
        leaderValue: Double?,
        maxBarValue: Double?
    ) -> some View {
        let isLeader = rank == 1
        let activeValue: Double? = {
            switch model.sort {
            case .best, .consistency: return row.stats?.best
            case .recent: return row.stats?.recent
            case .average: return row.stats?.average
            }
        }()
        let deltaPct = (model.sort == .consistency || isLeader)
            ? nil
            : AthleteComparison.deltaPercentFromLeader(value: activeValue, leaderValue: leaderValue)
        let barFraction: Double = {
            guard let activeValue, let maxBarValue, maxBarValue > 0 else { return 0 }
            return max(0.05, min(1.0, activeValue / maxBarValue))
        }()

        return VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            HStack(spacing: OpenJumpSpacing.sm) {
                if let rank {
                    Text(verbatim: "\(rank).")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onSurfaceVariant)
                        .monospacedDigit()
                }
                AthleteAvatarView(name: row.athlete.name, key: row.athlete.avatarKey, size: 40)
                Text(row.athlete.name)
                    .font(.headline)
                    .foregroundStyle(theme.onSurface)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if model.sort == .consistency, let cv = row.stats?.coefficientOfVariationPercent {
                    Text(verbatim: "CV \(cv.formatted(.number.precision(.fractionLength(0...1)).locale(locale)))%")
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(isLeader ? theme.primary : theme.onSurfaceVariant)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(isLeader ? theme.primaryContainer.opacity(0.6) : theme.surfaceContainerHigh, in: Capsule())
                } else if let deltaPct {
                    Text(verbatim: String(format: "%+.1f%%", locale: locale, deltaPct))
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(theme.onSurfaceVariant)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(theme.surfaceContainerHigh, in: Capsule())
                }
            }

            if let stats = row.stats, stats.count > 0 {
                if barFraction > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4).fill(theme.surfaceContainerHigh)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(isLeader ? theme.primary : theme.primary.opacity(0.45))
                                .frame(width: geo.size.width * barFraction)
                        }
                    }
                    .frame(height: 8)
                }
                statsView(stats, series: series)
                Text(variabilityText(stats))
                    .font(.footnote)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("comparison.variability.\(row.athlete.id.uuidString)")
            } else {
                Text(text("comparison.noData"))
                    .font(.body)
                    .foregroundStyle(theme.onSurfaceVariant)
            }
        }
        .padding(OpenJumpSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isLeader ? theme.primaryContainer.opacity(0.45) : theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                .stroke(isLeader ? theme.primary.opacity(0.35) : theme.outlineVariant.opacity(0.35), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("comparison.row.\(row.athlete.id.uuidString)")
    }

    @ViewBuilder
    private func statsView(_ stats: AthleteComparisonStats, series: ComparisonSeries) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                statCell(text("comparison.recent"), stats.recent, series, prominent: model.sort == .recent)
                statCell(text("comparison.best"), stats.best, series, prominent: model.sort == .best || model.sort == .consistency)
                statCell(text("comparison.average"), stats.average, series, prominent: model.sort == .average)
            }
        } else {
            HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
                statCell(text("comparison.recent"), stats.recent, series, prominent: model.sort == .recent)
                statCell(text("comparison.best"), stats.best, series, prominent: model.sort == .best || model.sort == .consistency)
                statCell(text("comparison.average"), stats.average, series, prominent: model.sort == .average)
            }
        }
    }

    private func statCell(_ label: String, _ value: Double?, _ series: ComparisonSeries, prominent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.onSurfaceVariant)
            Text(value.map { formattedValue($0, series: series) } ?? "—")
                .font(prominent ? .title2.bold() : .title3.weight(.semibold))
                .foregroundStyle(value == nil ? theme.onSurfaceVariant : (prominent ? theme.primary : theme.onSurface))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func variabilityText(_ stats: AthleteComparisonStats) -> String {
        if let cv = stats.coefficientOfVariationPercent {
            let percentage = cv.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + "%"
            return String(format: text("comparison.variability"), locale: locale, percentage, stats.count)
        }
        return String(format: text("comparison.variabilityN"), locale: locale, stats.count)
    }

    private func coverageText(_ coverage: ComparisonCoverage, dataCount: Int) -> String {
        switch coverage {
        case .complete: return String(format: text("comparison.complete"), locale: locale, model.rows.count)
        case .partial: return String(format: text("comparison.partial"), locale: locale, dataCount, model.rows.count)
        case .none: return ""
        }
    }

    private func errorBlock(retry: @escaping () -> Void) -> some View {
        VStack(spacing: OpenJumpSpacing.md) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(theme.error)
                .accessibilityHidden(true)
            Text(text("comparison.error")).font(.body).foregroundStyle(theme.onSurface).multilineTextAlignment(.center)
            Button(text("common.retry"), action: retry)
                .buttonStyle(.bordered).tint(theme.primary).frame(minHeight: 44)
                .accessibilityIdentifier("comparison.retry")
        }
        .frame(maxWidth: .infinity, minHeight: 180)
    }

    // MARK: - Helpers

    private func loadGroupsAndApplyInitial() async {
        guard let store = state.store else { return }
        let groups = (try? await store.groupsWithActiveMemberCount(includeArchived: false)) ?? []
        var cache: [UUID: [UUID]] = [:]
        for g in groups {
            let members = (try? await store.groupMembers(groupID: g.group.id, includeArchived: false)) ?? []
            cache[g.group.id] = members.map(\.id)
        }
        activeGroups = groups
        groupMembersCache = cache
        if !didApplyInitialGroup, let gid = initialGroupID, let ids = cache[gid], ids.count >= 2 {
            didApplyInitialGroup = true
            model.selectAthletes(ids)
            model.prepareResults()
            showingResults = true
        }
    }

    private func exportCSV(series: ComparisonSeries) {
        let csv = ComparisonCsvExport.write(
            seriesTitle: seriesLabel(series),
            unit: unitLabel(for: series),
            periodLabel: periodLabel(model.period),
            sortLabel: sortLabel(model.sort),
            rows: model.rankedRows
        )
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenJump-comparison-\(Int(Date().timeIntervalSince1970)).csv")
        if (try? csv.data(using: .utf8)?.write(to: url, options: .atomic)) != nil {
            csvShareURL = url
        }
    }

    private func periodLabel(_ p: ComparisonPeriod) -> String {
        switch p {
        case .last7Days: return text("comparison.period.7")
        case .last30Days: return text("comparison.period.30")
        case .last90Days: return text("comparison.period.90")
        case .allTime: return text("report.period.all")
        }
    }

    private func sortLabel(_ s: ComparisonSortCriterion) -> String {
        switch s {
        case .best: return text("comparison.best")
        case .recent: return text("comparison.recent")
        case .average: return text("comparison.average")
        case .consistency: return text("profiles.consistency")
        }
    }

    private func modalityLabel(_ m: ComparisonModalityFilter) -> String {
        switch m {
        case .all: return text("history.category.all")
        case .jumps: return text("home.jumps.title")
        case .encoder: return text("encoder.title")
        case .fvp: return text("fvp.title")
        case .mobility: return text("mobility.title")
        }
    }

    private func seriesLabel(_ series: ComparisonSeries) -> String {
        switch series {
        case .jump(let protocolKey, let side, let dropHeightCm, _):
            var label = AppText.string(protocolKey.titleKey, language: language)
            if protocolKey == .unilateral, let side {
                label += " · " + text(side == "LEFT" ? "jumps.setup.left" : "jumps.setup.right")
            } else if let dropHeightCm {
                label += " · " + formattedShortLength(dropHeightCm, unit: units.shortLength, locale: locale).combined
            }
            return label + " · " + jumpUnitLabel(series)
        case .encoder(let exercise, let loadKg):
            let base = String(
                format: text("comparison.encoderSeries"),
                locale: locale,
                encoderExerciseName(exercise, language: language),
                EncoderParse.formatLoad(loadKg, units: units, locale: locale)
            )
            return base + " · " + speedUnitLabel
        case .fvp(let protocolKey, let metric):
            let pLabel = AppText.string("protocol." + protocolKey.rawValue, language: language)
            let mLabel: String
            switch metric {
            case .pmaxW: mLabel = text("fvp.pmax")
            case .f0N: mLabel = text("fvp.f0")
            case .v0Mps: mLabel = text("fvp.v0")
            case .pmaxRelWPerKg: mLabel = text("fvp.pmax") + "/kg"
            }
            return "FVP · \(pLabel) · \(mLabel)"
        case .mobility(let test):
            return "\(text("mobility.title")) · \(AppText.string("mobility.test.\(test.rawValue)", language: language))"
        }
    }

    private func unitLabel(for series: ComparisonSeries) -> String {
        switch series {
        case .jump: return jumpUnitLabel(series)
        case .encoder: return speedUnitLabel
        case .fvp(_, let metric):
            switch metric {
            case .pmaxW: return "W"
            case .f0N: return "N"
            case .v0Mps: return speedUnitLabel
            case .pmaxRelWPerKg: return "W/kg"
            }
        case .mobility(let test): return mobilityDisplayUnit(for: test, units: units)
        }
    }

    private func jumpUnitLabel(_ series: ComparisonSeries) -> String {
        guard case .jump(_, _, _, let unit) = series,
              let key = series.jumpPrimaryMetricKey,
              let metric = try? SavedMetric(key: key, unit: unit, value: 0, ordinal: 0) else {
            if case .jump(_, _, _, let unit) = series { return unit }
            return ""
        }
        return formattedMetricParts(metric, units: units, locale: locale).unitString
    }

    private var speedUnitLabel: String {
        units.speed == .metersPerSecond ? "m/s" : "ft/s"
    }

    private func formattedValue(_ value: Double, series: ComparisonSeries) -> String {
        switch series {
        case .jump(_, _, _, let unit):
            guard let key = series.jumpPrimaryMetricKey,
                  let metric = try? SavedMetric(key: key, unit: unit, value: value, ordinal: 0) else {
                return value.formatted(.number.precision(.fractionLength(0...3)).locale(locale))
            }
            return formattedMetric(metric, units: units, locale: locale)
        case .encoder:
            let converted = MeasurementPresentation.speed(value, as: units.speed)
            return formattedMetricParts(value: converted, unit: speedUnitLabel, locale: locale).combined
        case .fvp(_, let metric):
            switch metric {
            case .pmaxW: return formattedMetricParts(value: value, unit: "W", locale: locale).combined
            case .f0N: return formattedMetricParts(value: value, unit: "N", locale: locale).combined
            case .v0Mps:
                let converted = MeasurementPresentation.speed(value, as: units.speed)
                return formattedMetricParts(value: converted, unit: speedUnitLabel, locale: locale).combined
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
}
#endif
