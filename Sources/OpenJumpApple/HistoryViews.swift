#if os(iOS)
import SwiftUI
import UIKit
import OpenJumpCore

struct HistoryView: View {
    @ObservedObject var state: AppState
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let fixedOwnerID: UUID?
    @State private var rows: [SavedMeasurement] = []
    @State private var cursor: (date: Date, id: UUID)?
    @State private var hasMore = false
    @State private var selectedProtocol: SavedProtocol?
    @State private var selectedOwner: UUID?
    @State private var groups: [AthleteGroup] = []
    @State private var selectedGroupID: UUID?
    @State private var selectedPeriod: HistoryPeriodPreset = .allTime
    @State private var customFrom = Date()
    @State private var customThrough = Date()
    @State private var query = ""
    @State private var error: String?
    @State private var selected: SavedMeasurement?
    @State private var generation = 0
    @State private var searchGeneration = 0
    @State private var loadingPage = true
    @State private var loadingRequest: Int?
    private var language: AppLanguage { state.preferences.language }
    private var hasRemovableFilters: Bool {
        HistoryFilters.hasRemovableFilters(protocolKey: selectedProtocol, selectedOwnerID: selectedOwner, fixedOwnerID: fixedOwnerID, period: selectedPeriod, query: query, selectedGroupID: selectedGroupID)
    }
    init(state: AppState, ownerID: UUID? = nil) {
        self.state = state
        self.fixedOwnerID = ownerID
        _selectedOwner = State(initialValue: ownerID)
    }
    private var protocolPicker: some View {
        Picker(AppText.string("history.protocol", language: language), selection: $selectedProtocol) {
            Text(AppText.string("history.all", language: language)).tag(SavedProtocol?.none)
            ForEach(SavedProtocol.allCases, id: \.self) { Text(AppText.string($0.titleKey, language: language)).tag(Optional($0)) }
        }
        .accessibilityIdentifier("history.protocol")
        .frame(minHeight: 44)
    }
    private var ownerPicker: some View {
        Picker(AppText.string("history.athlete", language: language), selection: $selectedOwner) {
            Text(AppText.string("history.all", language: language)).tag(UUID?.none)
            ForEach(state.athletes) { athlete in
                // The global menu lists archived athletes too, so historical
                // roots stay reachable; the name shown is always the current
                // roster name, never a fabricated historical snapshot.
                if athlete.archivedAt == nil {
                    Text(verbatim: athlete.name).tag(Optional(athlete.id))
                } else {
                    Text(verbatim: "\(athlete.name) · \(AppText.string("profiles.archived", language: language))").tag(Optional(athlete.id))
                }
            }
        }
        .accessibilityIdentifier("history.owner")
        .frame(minHeight: 44)
    }
    private var groupPicker: some View {
        Picker(AppText.string("groups.title", language: language), selection: $selectedGroupID) {
            Text(AppText.string("groups.all", language: language)).tag(UUID?.none)
            ForEach(groups) { group in
                Text(verbatim: group.name).tag(Optional(group.id))
            }
        }
        .accessibilityIdentifier("history.group")
        .frame(minHeight: 44)
    }
    private var periodPicker: some View {
        Picker(AppText.string("history.period", language: language), selection: $selectedPeriod) {
            Text(AppText.string("history.allTime", language: language)).tag(HistoryPeriodPreset.allTime)
            Text(AppText.string("history.last7Days", language: language)).tag(HistoryPeriodPreset.last7Days)
            Text(AppText.string("history.last30Days", language: language)).tag(HistoryPeriodPreset.last30Days)
            Text(AppText.string("history.custom", language: language)).tag(HistoryPeriodPreset.custom)
        }
        .accessibilityIdentifier("history.period")
        .frame(minHeight: 44)
    }
    private var fromPicker: some View {
        DatePicker(AppText.string("history.from", language: language), selection: $customFrom, displayedComponents: .date)
            .accessibilityIdentifier("history.from")
            .frame(minHeight: 44)
    }
    private var throughPicker: some View {
        DatePicker(AppText.string("history.through", language: language), selection: $customThrough, displayedComponents: .date)
            .accessibilityIdentifier("history.through")
            .frame(minHeight: 44)
    }
    var body: some View {
        NavigationStack {
            applyHistoryObservers(to: mainStack)
        }
    }

    @ViewBuilder
    private var ownerContextBanner: some View {
        if let fixedOwnerID {
            // Fixed profile context: read-only, never switchable.
            // The fixed owner always wins; reset/query/preset never clear it.
            LabeledContent(AppText.string("history.athlete", language: language)) {
                if let owner = state.athletes.first(where: { $0.id == fixedOwnerID }) {
                    if owner.archivedAt == nil {
                        Text(verbatim: owner.name)
                    } else {
                        Text(verbatim: "\(owner.name) · \(AppText.string("profiles.archived", language: language))")
                    }
                } else {
                    Text(AppText.string("history.unassigned", language: language))
                }
            }
            .accessibilityIdentifier("history.ownerContext")
            .padding(.horizontal, 16)
        }
    }

    private var filterPickersSection: some View {
        VStack(spacing: OpenJumpSpacing.sm) {
            // Adaptable native filter layouts: side-by-side when the
            // locale/Dynamic Type fits, stacked otherwise, so long
            // German/Turkish labels never clip (iOS 16 ViewThatFits).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    protocolPicker
                    if fixedOwnerID == nil { ownerPicker; groupPicker }
                }
                VStack(spacing: 0) {
                    protocolPicker
                    if fixedOwnerID == nil { ownerPicker; groupPicker }
                }
            }
            .pickerStyle(.menu)
            .padding(.horizontal, 16)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    periodPicker
                    Spacer()
                    resetButton
                }
                VStack(spacing: 0) {
                    periodPicker
                    resetButton
                }
            }
            .pickerStyle(.menu)
            .padding(.horizontal, 16)
            if selectedPeriod == .custom {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { fromPicker; throughPicker }
                    VStack(spacing: 0) { fromPicker; throughPicker }
                }
                .padding(.horizontal, 16)
            }
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(theme.onSurfaceVariant).accessibilityHidden(true)
                TextField(
                    "",
                    text: $query,
                    prompt: Text(AppText.string("history.search", language: language))
                        .foregroundColor(theme.onSurfaceVariant)
                )
                .foregroundStyle(theme.onSurface)
                .tint(theme.primary)
                .accessibilityIdentifier("history.search")
                .textContentType(.none)
                .autocorrectionDisabled()
            }
            .padding(8)
            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(theme.outlineVariant.opacity(0.65), lineWidth: 1)
            )
            .padding(.horizontal, 16)
            if let error {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: error).foregroundStyle(.red).font(.footnote)
                    Button(AppText.string("common.retry", language: language)) { Task { await reset() } }.frame(minHeight: 44)
                }.padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private var rowsContent: some View {
        if loadingPage && rows.isEmpty && error == nil {
            ProgressView()
        } else if rows.isEmpty && error == nil {
            if hasRemovableFilters {
                OpenJumpEmptyState(title: AppText.string("history.noResults", language: language), systemImage: "clock", description: Text(AppText.string("history.noResultsBody", language: language)))
                    .accessibilityIdentifier("history.noResults")
            } else {
                OpenJumpEmptyState(title: AppText.string("history.emptyTitle", language: language), systemImage: "clock", description: Text(AppText.string("history.emptyBody", language: language)))
                    .accessibilityIdentifier("history.empty")
            }
        } else {
            List {
                ForEach(rows) { measurement in
                    Button { selected = measurement } label: {
                        HistoryRow(item: measurement,
                                   athlete: measurement.ownerID.flatMap { id in state.athletes.first { $0.id == id } },
                                   language: language,
                                   locale: state.preferences.effectiveLocale,
                                   units: state.preferences.units)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("history.row.\(measurement.id.uuidString)")
                }
                if hasMore {
                    Button(AppText.string("history.more", language: language)) { Task { await loadNext(generation) } }
                        .disabled(loadingPage)
                        .frame(minHeight: 48)
                        .accessibilityIdentifier("history.more")
                }
                if loadingPage && !rows.isEmpty { ProgressView().frame(maxWidth: .infinity) }
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var mainStack: some View {
        VStack(spacing: OpenJumpSpacing.sm) {
            ownerContextBanner
            filterPickersSection
            rowsContent
        }
        .navigationTitle(AppText.string("tab.history", language: language))
        .toolbar {
            if fixedOwnerID != nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                        .frame(minHeight: 48)
                        .accessibilityIdentifier("history.close")
                }
            }
        }
        .task { await loadGroups(); await reset() }
        .sheet(item: $selected, onDismiss: { Task { await reset() } }) { item in
            NavigationStack { MeasurementDetailView(state: state, initial: item) }
        }
    }

    private func applyHistoryObservers<V: View>(to view: V) -> some View {
        let step1 = view
            .onChange(of: selectedGroupID) { _ in Task { await reset() } }
            .onChange(of: query) { _ in
                searchGeneration += 1
                let request = searchGeneration
                Task {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard request == searchGeneration else { return }
                    await reset()
                }
            }
            .onChange(of: selectedProtocol) { _ in Task { await reset() } }
            .onChange(of: selectedOwner) { _ in Task { await reset() } }
        return step1
            .onChange(of: selectedPeriod) { _ in Task { await reset() } }
            .onChange(of: customFrom) { _ in Task { await reset() } }
            .onChange(of: customThrough) { _ in Task { await reset() } }
            .onChange(of: state.historyRevision) { _ in Task { await loadGroups(); await reset() } }
    }
    private var resetButton: some View {
        Button(AppText.string("history.resetFilters", language: language)) {
            selectedProtocol = nil
            if fixedOwnerID == nil { selectedOwner = nil }
            selectedGroupID = nil
            selectedPeriod = .allTime
            customFrom = Date()
            customThrough = Date()
            query = ""
            Task { await reset() }
        }
        .frame(minHeight: 48)
        .accessibilityIdentifier("history.resetFilters")
        .disabled(!hasRemovableFilters)
    }
    private func loadGroups() async {
        guard fixedOwnerID == nil, let store = state.store,
              let loaded = try? await store.groups() else { return }
        groups = loaded
        if let selectedGroupID, !loaded.contains(where: { $0.id == selectedGroupID }) {
            self.selectedGroupID = nil
        }
    }
    private func reset() async { generation += 1; loadingRequest = nil; loadingPage = true; rows = []; cursor = nil; hasMore = false; error = nil; await loadNext(generation) }
    private func loadNext(_ request: Int) async {
        guard loadingRequest == nil, request == generation else { return }
        guard let store = state.store else {
            if request == generation {
                self.error = AppText.string("error.database", language: language)
                loadingPage = false
            }
            return
        }
        // Capture the full filter snapshot before the actor await so a
        // concurrent preset/owner/protocol/search change starts a newer
        // generation instead of mixing bounds into this page. The fixed
        // profile owner always wins; it is never reinterpreted by the menu.
        let pageCursor = cursor
        if let sel = selectedOwner, !state.athletes.contains(where: { $0.id == sel }) {
            selectedOwner = nil
        }
        let owner = fixedOwnerID ?? selectedOwner
        let groupFilter = fixedOwnerID == nil ? selectedGroupID : nil
        let protocolFilter = selectedProtocol
        let search = query.isEmpty ? nil : query
        let period = selectedPeriod
        let fromDay = customFrom
        let throughDay = customThrough
        let bounds: HistoryDateBounds
        do {
            // Calendar.current gives current-timezone day semantics; custom
            // dates are day-precision and ignored unless the custom preset is
            // chosen. An inverted custom range surfaces a localized error and
            // issues NO query, never silent all-history.
            bounds = try HistoryFilters.bounds(for: period, customFrom: fromDay, customThrough: throughDay, calendar: .current)
        } catch {
            if request == generation {
                self.error = AppText.string((error as? HistoryFilterError)?.localizationKey ?? "history.invalidRange", language: language)
                loadingPage = false
            }
            return
        }
        loadingRequest = request
        loadingPage = true
        defer { if loadingRequest == request { loadingRequest = nil; loadingPage = false } }
        do {
            let page = try await store.history(ownerID: owner, protocolKey: protocolFilter, search: search, limit: 50, before: pageCursor, recordedFrom: bounds.from, recordedBefore: bounds.before, groupID: groupFilter)
            guard request == generation, cursor?.id == pageCursor?.id else { return }
            let known = Set(rows.map(\.id))
            rows += page.items.filter { !known.contains($0.id) }
            cursor = page.nextBefore; hasMore = page.nextBefore != nil
        } catch { if request == generation { self.error = displayError(error, language: language) } }
    }
}

private struct HistoryRow: View {
    let item: SavedMeasurement
    let athlete: Athlete?
    let language: AppLanguage
    let locale: Locale
    let units: UnitProfile
    /// Dominant metric via the frozen protocol contract: RSI for drop jump,
    /// height for CMJ/SJ/Abalakov/unilateral. Never an invented zero: nil when
    /// there is nothing stored.
    private var primary: SavedMetric? { ProtocolPresentation.primaryMetric(in: item.metrics, protocolKey: item.protocolKey) }
    private var ownerLine: Text {
        if let athlete {
            if athlete.archivedAt == nil { return Text(verbatim: athlete.name) }
            return Text(verbatim: "\(athlete.name) · \(AppText.string("profiles.archived", language: language))")
        }
        return Text(AppText.string("history.unassigned", language: language))
    }
    private var contextLine: String? {
        var parts: [String] = []
        if let side = item.side {
            parts.append(side == "LEFT" ? AppText.string("history.left", language: language)
                         : (side == "RIGHT" ? AppText.string("history.right", language: language) : side))
        }
        if let drop = item.dropHeightCm {
            parts.append(formattedShortLength(drop, unit: units.shortLength, locale: locale).combined)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AthleteAvatarView(name: athlete?.name ?? AppText.string("history.unassigned", language: language), key: athlete?.avatarKey, size: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(AppText.string(item.protocolKey.titleKey, language: language)).font(.headline)
                    Spacer()
                    Text(item.recordedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))).font(.caption).foregroundStyle(.secondary)
                }
                if let primary {
                    Text(verbatim: "\(metricName(primary.key, language: language)): \(formattedMetric(primary, units: units, locale: locale))")
                        .font(.subheadline.weight(.semibold))
                }
                // Compact row shows only the primary; every secondary stays
                // reachable in the detail with the same formatter.
                ownerLine.font(.caption).foregroundStyle(.secondary)
                if let contextLine {
                    Text(verbatim: contextLine).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

@MainActor
struct MeasurementDetailView: View {
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let initial: SavedMeasurement
    var onClose: (() -> Void)? = nil
    @State private var notes: String
    @State private var savedNotes: String
    @State private var busy = false
    @State private var alert: String?
    @State private var temporalAnalysis: SavedTemporalAnalysis?
    @State private var temporalAnalysisError: String?
    @State private var loadingTemporalAnalysis = true
    @State private var selectedTab = 0
    @State private var videoURL: URL?
    @State private var videoLoading = true
    @State private var videoInspection: EncoderVideoTracker.VideoInspection?
    @State private var shareRequest: VideoExportShareRequest?
    @State private var videoExportContext: VideoExportContext?
    @State private var shareMeasurements: [SavedMeasurement] = []
    @State private var shareMeasurementsLoaded = false
    @State private var authoritativePriorBest: JumpPriorBest?
    @State private var keyPhotos: [JumpKeyFramePhoto] = []
    @State private var pendingVideoSeekPtsUs: Int64?
    @State private var horizontalData: SavedHorizontalSpatialData?
    @State private var horizontalDataLoaded = false
    @State private var showHelp = false
    @State private var confirmDelete = false
    @State private var csvShareFile: ResultCSVFile?
    @State private var csvTempURL: URL?
    @State private var showReport = false

    init(state: AppState, initial: SavedMeasurement, onClose: (() -> Void)? = nil) {
        self.state = state
        self.initial = initial
        self.onClose = onClose
        let initialNotes = initial.notes ?? ""
        _notes = State(initialValue: initialNotes)
        _savedNotes = State(initialValue: initialNotes)
    }

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var protocolName: String { AppText.string(initial.protocolKey.titleKey, language: language) }
    private var ownerAthlete: Athlete? {
        initial.ownerID.flatMap { id in state.athletes.first { $0.id == id } }
    }
    private var ownerName: String? { ownerAthlete?.name }
    private var notesDirty: Bool { notes != savedNotes }

    var body: some View {
        VStack(spacing: 0) {
            OpenJumpUnderlineTabBar(
                tabs: [
                    (tab: 0, title: AppText.string("jumps.result.tabSummary", language: language), accessibilityID: "measurement.tab.summary"),
                    (tab: 1, title: AppText.string("jumps.result.tabVideo", language: language), accessibilityID: "measurement.tab.video"),
                ],
                selection: $selectedTab
            )
            if selectedTab == 0 {
                summaryContent
                    .foregroundStyle(theme.onSurface)
            } else {
                SavedJumpResultVideoTab(
                    videoURL: videoURL,
                    videoLoading: videoLoading,
                    inspection: videoInspection,
                    events: temporalAnalysis?.events ?? [],
                    analysisLoading: loadingTemporalAnalysis,
                    analysisError: temporalAnalysisError,
                    language: language,
                    locale: locale,
                    initialSeekPtsUs: pendingVideoSeekPtsUs
                )
            }
        }
        .background(theme.background.ignoresSafeArea())
        .openJumpNavigationBar(title: protocolName)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .tabBar)
        .task(id: initial.id) {
            let resolvedURL = SavedJumpVideoStore.videoURL(
                for: initial.id,
                baseDirectory: state.savedJumpVideoDirectory
            )
            videoURL = resolvedURL
            videoLoading = false

            async let temporalTask: Void = loadTemporalAnalysis()
            async let horizontalTask: Void = loadHorizontalData()
            async let shareTask: Void = loadShareMeasurements()
            async let inspectionTask: EncoderVideoTracker.VideoInspection? = {
                guard let url = resolvedURL else { return nil }
                let detached = Task.detached(priority: .userInitiated) {
                    await EncoderVideoTracker.inspectVideo(url: url)
                }
                return await withTaskCancellationHandler {
                    await detached.value
                } onCancel: {
                    detached.cancel()
                }
            }()

            let inspected = await inspectionTask
            if let inspected, !Task.isCancelled {
                videoInspection = inspected
            }
            _ = await (temporalTask, horizontalTask, shareTask)
            if let url = resolvedURL, let events = temporalAnalysis?.events, !events.isEmpty, !Task.isCancelled {
                let detached = Task.detached(priority: .userInitiated) {
                    await JumpShareKeyPhotoLoader.loadEventPhotos(videoURL: url, events: events)
                }
                let loadedPhotos = await withTaskCancellationHandler {
                    await detached.value
                } onCancel: {
                    detached.cancel()
                }
                if !Task.isCancelled {
                    keyPhotos = loadedPhotos
                }
            }
            if let url = resolvedURL, let inspected, !Task.isCancelled {
                videoExportContext = makeVideoExportContext(videoURL: url, inspection: inspected)
            }
        }
        .onChange(of: selectedTab) { tab in
            if tab == 0 {
                pendingVideoSeekPtsUs = nil
            } else if tab == 1, notesDirty {
                Task { await persistNotes() }
            }
        }
        .sheet(item: $shareRequest) { request in
            if let shareCardContent {
                JumpShareCardSheet(
                    content: shareCardContent,
                    language: language,
                    units: state.preferences.units,
                    locale: locale,
                    colorblindMode: state.preferences.colorblindMode,
                    videoContext: videoExportContext,
                    initialMode: request.mode,
                    videoURL: videoURL,
                    events: temporalAnalysis?.events ?? []
                )
            }
        }
        .sheet(isPresented: $showHelp) {
            JumpMetricsHelpSheet(language: language)
        }
        .sheet(item: $csvShareFile, onDismiss: {
            if let url = csvTempURL { try? FileManager.default.removeItem(at: url) }
            csvTempURL = nil
        }) { file in
            ShareActivityView(items: [file.url])
        }
        .sheet(isPresented: $showReport) {
            SessionReportSheet(state: state, request: .measurement(initial, notes: notes))
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(protocolName)
                    .font(.headline)
                    .foregroundStyle(theme.onSurface)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
            }
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    close()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(theme.primary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .disabled(busy)
                .accessibilityLabel(AppText.string("common.back", language: language))
                .accessibilityIdentifier("measurement.close")
            }
            ResultToolbarActions(
                language: language,
                shareIdentifier: "measurement.share",
                shareDisabled: shareCardContent == nil || busy,
                onShare: { shareRequest = VideoExportShareRequest(mode: .image) },
                menuIdentifier: "measurement.moreActions",
                exportIdentifier: "measurement.exportCSV",
                helpIdentifier: "measurement.help",
                deleteIdentifier: "measurement.delete",
                menuDisabled: busy,
                onExportCSV: { exportCSV() },
                onExportReport: { showReport = true },
                onUnderstandMetrics: { showHelp = true },
                onDelete: { confirmDelete = true }
            )
        }
        .alert(
            AppText.string("history.deleteConfirm", language: language),
            isPresented: $confirmDelete
        ) {
            Button(AppText.string("common.deleteResult", language: language), role: .destructive) {
                Task { await delete() }
            }
            .disabled(busy)
            Button(AppText.string("common.cancel", language: language), role: .cancel) {}
        }
        .alert(
            alert ?? "",
            isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })
        ) {
            Button(AppText.string("common.done", language: language), role: .cancel) {}
        }
    }

    // MARK: - Summary

    private var summaryContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                if loadingTemporalAnalysis {
                    statusCard {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("measurement.analysis.loading")
                    }
                } else if let temporalAnalysisError {
                    statusCard {
                        Text(verbatim: temporalAnalysisError)
                            .font(.subheadline)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("measurement.analysis.error")
                    }
                } else {
                    let detectedFps: Int? = videoInspection.flatMap { inspection in
                        guard inspection.frameTimesUs.count >= 2 else { return nil }
                        let continuity = VideoFrameIndex.computeContinuity(frameTimesUs: inspection.frameTimesUs)
                        guard continuity.medianDeltaUs > 0 else { return nil }
                        return Int((1_000_000.0 / Double(continuity.medianDeltaUs)).rounded())
                    }
                    let sensitivityDraft: TemporalJumpDraft? = {
                        guard let analysis = temporalAnalysis, let ownerID = initial.ownerID else { return nil }
                        return TemporalJumpDraft(
                            sessionKey: initial.sessionKey,
                            ownerID: ownerID,
                            protocolKey: initial.protocolKey,
                            side: initial.side,
                            dropHeightCm: initial.dropHeightCm,
                            recordedAt: initial.recordedAt,
                            notes: initial.notes,
                            source: analysis.source,
                            sourceFrameCount: analysis.sourceFrameCount,
                            sourceOriginUs: analysis.sourceOriginUs,
                            temporalState: analysis.temporalState,
                            events: analysis.events
                        )
                    }()
                    let sensitivity = sensitivityDraft.flatMap { JumpTemporalSensitivity.compute(draft: $0) }
                    let insights = JumpResultInsights.make(
                        protocolKey: initial.protocolKey,
                        side: initial.side,
                        dropHeightCm: initial.dropHeightCm,
                        metrics: initial.metrics,
                        recordedAt: initial.recordedAt,
                        currentMeasurementID: initial.id,
                        isDemo: false,
                        athleteHistory: (initial.ownerID != nil && shareMeasurementsLoaded) ? shareMeasurements : nil,
                        authoritativePriorBest: authoritativePriorBest,
                        sensitivity: sensitivity
                    )

                    JumpResultOverview(
                        protocolKey: initial.protocolKey,
                        metrics: initial.metrics,
                        athleteName: ownerName,
                        date: initial.recordedAt,
                        sourceText: temporalAnalysis.map {
                            AppText.string("jumps.source.\($0.source.rawValue)", language: language)
                        } ?? (ExternalAppSource.from(sessionKey: initial.sessionKey) == .myJump2
                            ? AppText.string("externalImport.myJump2.sourceLabel", language: language)
                            : nil),
                        fps: detectedFps,
                        language: language,
                        units: state.preferences.units,
                        locale: locale,
                        events: temporalAnalysis?.events ?? [],
                        primaryAccessibilityID: "measurement.primaryMetric",
                        insights: insights,
                        showHeightBreakdownInline: false
                    )
                    if let temporalAnalysis,
                       let timeline = JumpPhaseTimeline.make(
                           protocolKey: initial.protocolKey,
                           events: temporalAnalysis.events
                       ), timeline.isDisplayable {
                        JumpPhaseTimelineView(
                            timeline: timeline,
                            language: language,
                            locale: locale,
                            accessibilityIdentifier: "measurement.timeline"
                        )
                    }
                    if !keyPhotos.isEmpty {
                        JumpKeyFramesCard(
                            photos: keyPhotos,
                            language: language,
                            locale: locale
                        ) { mark in
                            pendingVideoSeekPtsUs = mark.ptsUs
                            withAnimation(.easeInOut(duration: 0.16)) {
                                selectedTab = 1
                            }
                        }
                    }
                    JumpEstimatedPerformanceCard(
                        metrics: initial.metrics,
                        protocolKey: initial.protocolKey,
                        athlete: ownerAthlete,
                        language: language,
                        units: state.preferences.units,
                        locale: locale
                    )
                    if let bilateral = insights?.bilateralDay {
                        JumpBilateralCard(
                            group: bilateral,
                            language: language,
                            units: state.preferences.units,
                            locale: locale
                        )
                    }
                    if let insights, insights.trendPoints.count >= 2 {
                        JumpRecentTrendCard(
                            insights: insights,
                            language: language,
                            units: state.preferences.units,
                            locale: locale
                        )
                    }
                    JumpTechnicalDetailCard(
                        protocolKey: initial.protocolKey,
                        metrics: initial.metrics,
                        events: temporalAnalysis?.events ?? [],
                        sensitivity: sensitivity,
                        language: language,
                        units: state.preferences.units,
                        locale: locale,
                        legacyNotice: (temporalAnalysis == nil && initial.protocolKey != .horizontal)
                            ? AppText.string(
                                ExternalAppSource.from(sessionKey: initial.sessionKey) == .myJump2
                                    ? "externalImport.myJump2.detailNotice"
                                    : "history.legacyNotice",
                                language: language
                            )
                            : nil
                    ) {
                        VStack(alignment: .leading, spacing: 10) {
                            contextRow(AppText.string("history.protocol", language: language), protocolName)
                            contextRow(
                                AppText.string("history.date", language: language),
                                initial.recordedAt.formatted(Date.FormatStyle(date: .long, time: .shortened).locale(locale))
                            )
                            contextRow(
                                AppText.string("history.athlete", language: language),
                                ownerName ?? AppText.string("history.unassigned", language: language)
                            )
                            if let side = initial.side {
                                contextRow(
                                    AppText.string("history.side", language: language),
                                    side == "LEFT" ? AppText.string("history.left", language: language) : (side == "RIGHT" ? AppText.string("history.right", language: language) : side)
                                )
                            }
                            if let drop = initial.dropHeightCm {
                                let height = formattedShortLength(drop, unit: state.preferences.units.shortLength, locale: locale)
                                contextRow(AppText.string("history.drop", language: language), height.combined)
                            }
                            if let analysis = temporalAnalysis {
                                Divider().overlay(theme.outlineVariant.opacity(0.35))
                                contextRow(
                                    AppText.string("jumps.analysis.source", language: language),
                                    AppText.string("jumps.source.\(analysis.source.rawValue)", language: language)
                                )
                                contextRow(
                                    AppText.string("jumps.video.frame", language: language),
                                    analysis.sourceFrameCount.formatted(.number.locale(locale))
                                )
                                if analysis.sourceOriginUs != 0 {
                                    contextRow(AppText.string("jumps.video.time", language: language), formattedVideoTime(analysis.sourceOriginUs))
                                }
                                if analysis.temporalState == .realtimeDeclared {
                                    Text(AppText.string("jumps.timing.declared", language: language))
                                        .font(.footnote)
                                        .foregroundStyle(theme.onSurface)
                                    Text(AppText.string("jumps.timing.warning", language: language))
                                        .font(.footnote)
                                        .foregroundStyle(theme.onSurfaceVariant)
                                        .fixedSize(horizontal: false, vertical: true)
                                } else {
                                    Text(AppText.string("jumps.error.timing", language: language))
                                        .font(.footnote)
                                        .foregroundStyle(theme.onSurfaceVariant)
                                }
                            }
                        }
                    }
                }
                notesCard
                if let horizontalData {
                    horizontalSpatialCard(horizontalData)
                } else if initial.protocolKey == .horizontal && horizontalDataLoaded {
                    manualHorizontalCard
                }
                if let alert {
                    Text(verbatim: alert)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("measurement.alert")
                }
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.vertical, OpenJumpSpacing.md)
            .frame(maxWidth: horizontalSizeClass == .regular ? 920 : 680)
            .frame(maxWidth: .infinity)
        }
    }

    private func statusCard<Content: View>(@ViewBuilder content: @escaping () -> Content) -> some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
            content()
        }
    }

    private var contextCard: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: 10) {
                Label(AppText.string("jumps.analysis.title", language: language), systemImage: "doc.text.magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primary)
                contextRow(AppText.string("history.protocol", language: language), protocolName)
                contextRow(
                    AppText.string("history.date", language: language),
                    initial.recordedAt.formatted(Date.FormatStyle(date: .long, time: .shortened).locale(locale))
                )
                contextRow(
                    AppText.string("history.athlete", language: language),
                    ownerName ?? AppText.string("history.unassigned", language: language)
                )
                if let side = initial.side {
                    contextRow(
                        AppText.string("history.side", language: language),
                        side == "LEFT" ? AppText.string("history.left", language: language) : (side == "RIGHT" ? AppText.string("history.right", language: language) : side)
                    )
                }
                if let drop = initial.dropHeightCm {
                    let height = formattedShortLength(drop, unit: state.preferences.units.shortLength, locale: locale)
                    contextRow(AppText.string("history.drop", language: language), height.combined)
                }
                if let analysis = temporalAnalysis {
                    Divider().overlay(theme.outlineVariant.opacity(0.35))
                    contextRow(
                        AppText.string("jumps.analysis.source", language: language),
                        AppText.string("jumps.source.\(analysis.source.rawValue)", language: language)
                    )
                    contextRow(
                        AppText.string("jumps.video.frame", language: language),
                        analysis.sourceFrameCount.formatted(.number.locale(locale))
                    )
                    if analysis.sourceOriginUs != 0 {
                        contextRow(AppText.string("jumps.video.time", language: language), formattedVideoTime(analysis.sourceOriginUs))
                    }
                    contextRow(
                        AppText.string("jumps.analysis.events", language: language),
                        analysis.events.count.formatted(.number.locale(locale))
                    )
                } else if initial.protocolKey != .horizontal {
                    Text(AppText.string(
                        ExternalAppSource.from(sessionKey: initial.sessionKey) == .myJump2
                            ? "externalImport.myJump2.detailNotice"
                            : "history.legacyNotice",
                        language: language
                    ))
                        .font(.footnote)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("measurement.legacyNotice")
                }
            }
        }
    }

    private func contextRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(theme.onSurfaceVariant)
            Spacer(minLength: 12)
            Text(verbatim: value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(theme.onSurface)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private var eventsAndMethodCard: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            DisclosureGroup {
                if let analysis = temporalAnalysis {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                        ForEach(Array(analysis.events.enumerated()), id: \.offset) { element in
                            let mark = element.element
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle()
                                    .fill(jumpEventMarkerColor(mark.kind, theme: theme))
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(jumpEventTitle(mark.kind, language: language))
                                        .font(.subheadline.weight(.medium))
                                    Text(verbatim: "\(AppText.string("jumps.video.frame", language: language)) \(mark.frameIndex + 1) · \(AppText.string("jumps.video.time", language: language)): \(formattedVideoTime(mark.ptsUs))")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(theme.onSurfaceVariant)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                        Divider().overlay(theme.outlineVariant.opacity(0.35))
                        if analysis.temporalState == .realtimeDeclared {
                            Text(AppText.string("jumps.timing.declared", language: language))
                                .font(.footnote)
                                .foregroundStyle(theme.onSurface)
                            Text(AppText.string("jumps.timing.warning", language: language))
                                .font(.footnote)
                                .foregroundStyle(theme.onSurfaceVariant)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text(AppText.string("jumps.error.timing", language: language))
                                .font(.footnote)
                                .foregroundStyle(theme.onSurfaceVariant)
                        }
                        if let ownerID = initial.ownerID {
                            JumpSensitivitySection(
                                draft: TemporalJumpDraft(
                                    sessionKey: initial.sessionKey,
                                    ownerID: ownerID,
                                    protocolKey: initial.protocolKey,
                                    side: initial.side,
                                    dropHeightCm: initial.dropHeightCm,
                                    recordedAt: initial.recordedAt,
                                    notes: initial.notes,
                                    source: analysis.source,
                                    sourceFrameCount: analysis.sourceFrameCount,
                                    sourceOriginUs: analysis.sourceOriginUs,
                                    temporalState: analysis.temporalState,
                                    events: analysis.events
                                ),
                                language: language,
                                units: state.preferences.units,
                                locale: locale
                            )
                        }
                    }
                    .padding(.top, OpenJumpSpacing.xs)
                }
            } label: {
                HStack(spacing: OpenJumpSpacing.sm) {
                    Image(systemName: "list.bullet.clipboard")
                        .foregroundStyle(theme.primary)
                    Text(AppText.string("jumps.result.eventsAndMethod", language: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                }
            }
        }
    }

    @ViewBuilder
    private var estimatesCard: some View {
        if ownerAthlete != nil {
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                JumpDerivedEstimatesSection(
                    metrics: initial.metrics,
                    protocolKey: initial.protocolKey,
                    athlete: ownerAthlete,
                    language: language,
                    units: state.preferences.units,
                    locale: locale
                )
            }
        }
    }

    private var notesCard: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    Image(systemName: "note.text")
                        .foregroundStyle(theme.primary)
                    Text(AppText.string("history.notes", language: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                    Spacer()
                }
                TextField(
                    "",
                    text: $notes,
                    prompt: Text(AppText.string("history.notesHint", language: language))
                        .foregroundColor(theme.onSurfaceVariant),
                    axis: .vertical
                )
                .lineLimit(3...6)
                .textFieldStyle(.plain)
                .foregroundStyle(theme.onSurface)
                .tint(theme.primary)
                .padding(OpenJumpSpacing.sm)
                .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                        .stroke(theme.outlineVariant.opacity(0.65), lineWidth: 1)
                )
                .disabled(busy)
                .accessibilityIdentifier("measurement.notes")
                    .onChange(of: notes) { value in
                        if value.count > 500 { notes = String(value.prefix(500)) }
                    }
                if notesDirty {
                    Button {
                        Task { await persistNotes() }
                    } label: {
                        Label(AppText.string("common.save", language: language), systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(theme.primary)
                    .disabled(busy)
                    .accessibilityIdentifier("measurement.save")
                }
            }
        }
    }

    @ViewBuilder
    private func horizontalSpatialCard(_ data: SavedHorizontalSpatialData) -> some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: 10) {
                Label(AppText.string("horizontal.calibration", language: language), systemImage: "ruler")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primary)
                contextRow(
                    AppText.string("horizontal.referenceLength", language: language),
                    formattedMetricValue(key: "DISTANCE_M", unit: "METER", value: data.calibration.referenceLengthM)
                )
                contextRow(
                    "px/m",
                    (1.0 / data.calibration.metersPerPixel).formatted(.number.precision(.fractionLength(0...1)).locale(locale))
                )
            }
        }
    }

    /// Horizontal entries without calibration/marks are direct manual
    /// distances (tape/mat), matching Android's `DIRECT_MANUAL_DISTANCE`.
    private var manualHorizontalCard: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: 6) {
                Label(AppText.string("horizontal.method.direct", language: language), systemImage: "ruler")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primary)
                Text(AppText.string("horizontal.manual.detailNote", language: language))
                    .font(.footnote)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("measurement.manualHorizontal")
    }

    // MARK: - Actions

    private var shareCardContent: ShareCardContent? {
        let estimates = ownerAthlete.map {
            JumpEstimates.calculate(
                protocolKey: initial.protocolKey,
                metrics: initial.metrics,
                athlete: AthleteAnthropometrics(athlete: $0)
            )
        } ?? []
        let group = initial.protocolKey == .unilateral
            ? BilateralComparisonGrouper.groups(
                measurements: shareMeasurements, athleteID: initial.ownerID
            ).first { $0.dayStart == Calendar.current.startOfDay(for: initial.recordedAt) }
            : nil
        return ShareCardContent.make(
            metrics: initial.metrics,
            protocolKey: initial.protocolKey,
            side: initial.side,
            athleteName: ownerName,
            date: initial.recordedAt,
            estimates: estimates,
            bilateralGroup: group
        )
    }

    private func exportCSV() {
        let csv = JumpResultCsvExport.write(
            protocolKey: initial.protocolKey,
            protocolTitle: protocolName,
            athleteName: ownerName,
            recordedAt: initial.recordedAt,
            notes: notes.isEmpty ? nil : notes,
            metrics: initial.metrics,
            events: temporalAnalysis?.events ?? []
        )
        guard let file = ResultCSVWriter.write(csv, filePrefix: "openjump-jump") else { return }
        csvTempURL = file.url
        csvShareFile = file
    }

    private func close() {
        guard !busy else { return }
        if notesDirty {
            Task { if await persistNotes() { finishClose() } }
        } else {
            finishClose()
        }
    }

    private func finishClose() {
        if let onClose { onClose() } else { dismiss() }
    }

    @discardableResult
    private func persistNotes() async -> Bool {
        guard !busy, let store = state.store else {
            alert = AppText.string("error.save", language: language)
            return false
        }
        guard notesDirty else { return true }
        busy = true
        defer { busy = false }
        do {
            try await store.updateNotes(id: initial.id, notes: notes)
            savedNotes = notes
            state.historyDidCommit()
            return true
        } catch {
            alert = displayError(error, language: language)
            return false
        }
    }

    private func delete() async {
        guard !busy, let store = state.store else { return }
        busy = true
        defer { busy = false }
        do {
            try await store.deleteMeasurement(id: initial.id)
            state.measurementDeleted(id: initial.id)
            SavedJumpVideoStore.delete(
                measurementID: initial.id,
                baseDirectory: state.savedJumpVideoDirectory
            )
            state.historyDidCommit()
            finishClose()
        } catch {
            alert = displayError(error, language: language)
        }
    }

    private func formattedVideoTime(_ ptsUs: Int64) -> String {
        let seconds = Double(ptsUs) / 1_000_000.0
        return "\(seconds.formatted(.number.precision(.fractionLength(3)).locale(locale))) s"
    }

    private func formattedMetricValue(key: String, unit: String, value: Double) -> String {
        guard let metric = try? SavedMetric(key: key, unit: unit, value: value, ordinal: 0) else { return "\(value)" }
        return formattedMetric(metric, units: state.preferences.units, locale: locale)
    }

    private func loadShareMeasurements() async {
        guard let store = state.store, let ownerID = initial.ownerID else { return }
        async let priorBestTask: JumpPriorBest? = {
            do {
                let best = try await store.previousEligiblePrimaryBest(
                    ownerID: ownerID,
                    protocolKey: initial.protocolKey,
                    side: initial.side,
                    dropHeightCm: initial.dropHeightCm,
                    beforeDate: initial.recordedAt,
                    beforeID: initial.id
                )
                return best.map(JumpPriorBest.value) ?? .noPriorRecord
            } catch {
                return nil
            }
        }()
        var collected: [SavedMeasurement] = []
        var cursor: (date: Date, id: UUID)? = nil
        var pages = 0
        do {
            while pages < 20 {
                let page = try await store.history(ownerID: ownerID, limit: 200, before: cursor)
                collected.append(contentsOf: page.items)
                guard let next = page.nextBefore else { break }
                cursor = next
                pages += 1
            }
            guard !Task.isCancelled else { return }
            shareMeasurements = collected
            shareMeasurementsLoaded = true
        } catch {
            // Share context is decorative derivation; keep prior state.
        }
        let priorBest = await priorBestTask
        guard !Task.isCancelled else { return }
        authoritativePriorBest = priorBest
    }

    private func loadHorizontalData() async {
        guard initial.protocolKey == .horizontal, let store = state.store else {
            horizontalDataLoaded = true
            return
        }
        do {
            horizontalData = try await store.horizontalSpatialData(measurementID: initial.id)
            horizontalDataLoaded = true
        } catch {
            horizontalData = nil
            horizontalDataLoaded = false
            alert = AppText.string("history.analysisInvalid", language: language)
        }
    }

    private func makeVideoExportContext(
        videoURL: URL,
        inspection: EncoderVideoTracker.VideoInspection
    ) -> VideoExportContext? {
        let events = temporalAnalysis?.events ?? []
        let lastEventPts = events.map(\.ptsUs).max() ?? 0
        let durationUs = max(inspection.durationUs, lastEventPts + 1)
        return JumpVideoExportContextBuilder.make(
            protocolKey: initial.protocolKey,
            metrics: initial.metrics,
            events: events,
            athlete: ownerAthlete,
            recordedAt: initial.recordedAt,
            notes: notes,
            videoURL: videoURL,
            frameTimesUs: inspection.frameTimesUs,
            durationUs: durationUs,
            presentationSize: (width: inspection.width, height: inspection.height),
            language: language,
            locale: locale,
            units: state.preferences.units
        )
    }

    private func loadTemporalAnalysis() async {
        guard let store = state.store else {
            temporalAnalysisError = AppText.string("history.analysisInvalid", language: language)
            return
        }
        loadingTemporalAnalysis = true
        temporalAnalysisError = nil
        defer { loadingTemporalAnalysis = false }
        do { temporalAnalysis = try await store.temporalAnalysis(measurementID: initial.id) }
        catch { temporalAnalysisError = AppText.string("history.analysisInvalid", language: language) }
    }
}

/// Unified Android v1.6-style chronological day-grouped History screen hosting
/// Jumps, Encoder, Mobility, Angles, and FVP in a single NavigationStack with
/// direct navigation to each saved item's native detail view.
struct HistorySegmentedView: View {
    @ObservedObject var state: AppState
    let fixedOwnerID: UUID?
    let embeddedInNavigationStack: Bool
    let openHome: (() -> Void)?
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var segment: HistorySegment = .all
    @State private var query = ""
    @State private var selectedOwner: UUID?
    @State private var selectedGroupID: UUID?
    @State private var selectedPeriod: HistoryPeriodPreset = .allTime
    @State private var customFrom = Date()
    @State private var customThrough = Date()
    @State private var selectedProtocol: SavedProtocol?
    @State private var selectedExercise: EncoderExercise?
    @State private var selectedFamily: HistoryFamily = .all
    @State private var selectedRegion: MobilityRegion?
    @State private var selectedMethod: HistoryMethod?
    @State private var groups: [AthleteGroup] = []
    @State private var showFilters = false

    @State private var entries: [UnifiedHistoryEntry] = []
    @State private var mobilityAll: [SavedMobilityEvaluation] = []
    @State private var hasAnyMobility = false
    @State private var hasMore = false
    @State private var loading = true
    @State private var loadingMore = false
    @State private var errorText: String?
    @State private var loadMoreError: String?
    @State private var loadGeneration = 0
    @State private var searchGeneration = 0
    @State private var jumpCursor: (date: Date, id: UUID)?
    @State private var encoderCursor: (date: Date, id: UUID)?
    @State private var mobilityCursor: (date: Date, id: UUID)?
    @State private var angleCursor: (date: Date, id: UUID)?
    @State private var fvpCursor: (date: Date, id: UUID)?
    @State private var jumpHasMore = false
    @State private var encoderHasMore = false
    @State private var mobilityHasMore = false
    @State private var angleHasMore = false
    @State private var fvpHasMore = false

    @State private var activeJump: SavedMeasurement?
    @State private var showJumpDetail = false
    @State private var activeEncoder: SavedEncoderSession?
    @State private var activeMobility: SavedMobilityEvaluation?
    @State private var activeAngle: SavedAngleAnalysis?
    @State private var activeFvp: SavedFvpAssessment?
    @State private var showTrends = false
    @State private var pendingDelete: UnifiedHistoryEntry?
    @State private var showEncoderFlow = false
    @State private var showMobilityFlow = false
    @State private var showAnglesFlow = false
    @State private var showFvpFlow = false
    @State private var quickShare: HistoryQuickShare?
    /// Monotonic token cancelling stale async angle quick-share preparation
    /// when another quick-share tap (angle or non-angle) supersedes it.
    @State private var quickShareToken = 0

    init(state: AppState, fixedOwnerID: UUID? = nil, initialGroupID: UUID? = nil, embeddedInNavigationStack: Bool = true, openHome: (() -> Void)? = nil) {
        self.state = state
        self.fixedOwnerID = fixedOwnerID
        self.embeddedInNavigationStack = embeddedInNavigationStack
        self.openHome = openHome
        _selectedGroupID = State(initialValue: fixedOwnerID == nil ? initialGroupID : nil)
    }

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var units: UnitProfile { state.preferences.units }

    private var fixedOwnerName: String {
        guard let fixedOwnerID else { return AppText.string("tab.history", language: language) }
        return state.athletes.first(where: { $0.id == fixedOwnerID })?.name
            ?? AppText.string("tab.history", language: language)
    }

    /// Family comes from the segment for non-All chips; only the All segment
    /// exposes the explicit family picker. Region/method normalize away when
    /// the family/segment cannot use them (e.g. jumps/encoder, video+region).
    private var effectiveFilter: HistoryFilterSelection {
        switch segment {
        case .all:
            return HistoryFilterSelection(
                family: selectedFamily, region: selectedRegion, method: selectedMethod
            ).normalized
        case .jumps, .fvp:
            return HistoryFilterSelection(family: .jumps).normalized
        case .encoder:
            return HistoryFilterSelection(family: .encoder).normalized
        case .mobility:
            // This chip is manual mobility evaluations only; region applies,
            // stale All-segment method selection does not.
            return HistoryFilterSelection(
                family: .mobility, region: selectedRegion, method: nil
            ).normalized
        case .angles:
            // This chip is video angle analyses only; region/method do not apply.
            return HistoryFilterSelection(
                family: .mobility, region: nil, method: .video
            ).normalized
        }
    }

    /// PR banner is contextual: jumps/all views only, matching the current
    /// owner/fixed-owner filter, hidden under group/protocol/date/search
    /// narrowing so it can never be attributed to the wrong athlete or filter.
    private var visiblePersonalRecordFeedback: PersonalRecordFeedback? {
        guard let feedback = state.personalRecordFeedback else { return nil }
        guard segment == .all || segment == .jumps else { return nil }
        guard effectiveFilter.includesJumps else { return nil }
        if segment == .all, selectedExercise != nil { return nil }
        if let fixedOwnerID {
            guard feedback.ownerID == fixedOwnerID else { return nil }
        } else if let selectedOwner {
            guard feedback.ownerID == selectedOwner else { return nil }
        }
        // Allow PR banner in "All athletes" coach view when unfiltered so
        // athletes' newly hit records are still visible immediately.
        guard selectedGroupID == nil else { return nil }
        if let selectedProtocol, selectedProtocol != feedback.protocolKey { return nil }
        guard selectedPeriod == .allTime else { return nil }
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return feedback
    }

    private var activeFilterCount: Int {
        var count = 0
        let selection = effectiveFilter
        if fixedOwnerID == nil && selectedOwner != nil { count += 1 }
        if fixedOwnerID == nil && selectedGroupID != nil { count += 1 }
        if selectedPeriod != .allTime { count += 1 }
        if segment == .all && selection.family != .all { count += 1 }
        if selection.region != nil { count += 1 }
        if segment == .all && selection.method != nil { count += 1 }
        if selectedProtocol != nil && (segment == .all || segment == .jumps) { count += 1 }
        if selectedExercise != nil && (segment == .all || segment == .encoder) { count += 1 }
        return count
    }

    private var hasAnyFilterOrQuery: Bool {
        activeFilterCount > 0 || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var daySections: [(day: Date, items: [UnifiedHistoryEntry])] {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: entries) { cal.startOfDay(for: $0.date) }
        return grouped
            .map { (day: $0.key, items: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.day > $1.day }
    }

    var body: some View {
        if embeddedInNavigationStack {
            NavigationStack {
                withFlowSheets(withDetailSheets(withFilterObservers(mainContent)))
                    .openJumpEnsureTabBarVisible(
                        when: !showJumpDetail
                            && activeEncoder == nil
                            && activeMobility == nil
                            && activeAngle == nil
                            && activeFvp == nil
                    )
            }
        } else {
            withFlowSheets(withDetailSheets(withFilterObservers(mainContent)))
        }
    }

    private var mainContent: some View {
        VStack(spacing: OpenJumpSpacing.sm) {
            if let feedback = visiblePersonalRecordFeedback {
                PersonalRecordFeedbackBanner(
                    feedback: feedback,
                    athleteName: state.athletes.first { $0.id == feedback.ownerID }?.name,
                    language: language,
                    units: units,
                    locale: locale,
                    onAnnounce: { state.announcePersonalRecordIfNeeded(feedback, announcement: $0) },
                    onDismiss: { state.dismissPersonalRecordFeedback() }
                )
                .padding(.horizontal, OpenJumpSpacing.lg)
            }
            categoryChips
            searchAndFilterBar
            if state.preferences.experienceMode == .coach && fixedOwnerID == nil {
                coachQuickFilterBar
            }
            if hasAnyFilterOrQuery {
                activeFilterStrip
            }
            contentArea
        }
        .padding(.top, OpenJumpSpacing.md)
        .background(theme.background.ignoresSafeArea())
        .openJumpNavigationBarBackground()
        .toolbar {
            if fixedOwnerID == nil && embeddedInNavigationStack {
                ToolbarItem(placement: .navigationBarLeading) {
                    HStack(spacing: OpenJumpSpacing.sm) {
                        OpenJumpBrandBadge(size: 32, iconSize: 19)
                        Text(AppText.string("tab.history", language: language))
                            .font(.title3.bold())
                            .foregroundStyle(theme.onSurface)
                    }
                    .accessibilityAddTraits(.isHeader)
                }
            } else if fixedOwnerID == nil {
                ToolbarItem(placement: .principal) {
                    let groupTitle = selectedGroupID.flatMap { gid in groups.first(where: { $0.id == gid })?.name }
                    Text(verbatim: groupTitle ?? AppText.string("tab.history", language: language))
                        .font(.headline)
                        .lineLimit(1)
                }
            } else {
                ToolbarItem(placement: .principal) {
                    Text(verbatim: fixedOwnerName)
                        .font(.headline)
                        .lineLimit(1)
                }
                if embeddedInNavigationStack {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(AppText.string("common.close", language: language)) { dismiss() }
                            .accessibilityIdentifier("history.close")
                    }
                }
            }
            if segment == .angles {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showTrends = true
                    } label: {
                        Image(systemName: "chart.xyaxis.line")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(AppText.string("angles.trends.entry", language: language))
                    .accessibilityIdentifier("history.trends")
                }
            }
        }
        .task {
            await loadGroups()
            await reload()
        }
        .navigationDestination(isPresented: $showJumpDetail) {
            if let item = activeJump {
                MeasurementDetailView(state: state, initial: item)
            }
        }
        .sheet(isPresented: $showTrends) {
            AngleTrendsView(
                state: state,
                initialOwnerID: fixedOwnerID ?? selectedOwner
            )
        }
    }

    private func withFilterObservers<V: View>(_ content: V) -> some View {
        let step1 = content
            .onChange(of: state.historyRevision) { _ in
                Task {
                    await loadGroups()
                    await reload()
                }
            }
            .onChange(of: state.preferences.units) { _ in
                Task { await reload() }
            }
            .onChange(of: state.preferences.language) { _ in
                Task { await reload() }
            }
            .onChange(of: state.athletes.map(\.name)) { _ in
                if let sel = selectedOwner, !state.athletes.contains(where: { $0.id == sel }) {
                    selectedOwner = nil
                }
                Task { await reload() }
            }
            .onChange(of: segment) { _ in Task { await reload() } }
            .onChange(of: selectedOwner) { _ in Task { await reload() } }
            .onChange(of: selectedGroupID) { _ in Task { await reload() } }
            .onChange(of: selectedPeriod) { _ in Task { await reload() } }
        return step1
            .onChange(of: customFrom) { _ in Task { await reload() } }
            .onChange(of: customThrough) { _ in Task { await reload() } }
            .onChange(of: selectedProtocol) { _ in Task { await reload() } }
            .onChange(of: selectedExercise) { _ in Task { await reload() } }
            .onChange(of: selectedFamily) { _ in Task { await reload() } }
            .onChange(of: selectedRegion) { _ in Task { await reload() } }
            .onChange(of: selectedMethod) { _ in Task { await reload() } }
            .onChange(of: query) { _ in
                searchGeneration += 1
                let req = searchGeneration
                Task {
                    try? await Task.sleep(for: .milliseconds(220))
                    guard req == searchGeneration else { return }
                    await reload()
                }
            }
    }

    private func withDetailSheets<V: View>(_ content: V) -> some View {
        let step1 = content
            .sheet(isPresented: $showFilters) {
                UnifiedHistoryFilterSheet(
                    segment: segment,
                    fixedOwnerID: fixedOwnerID,
                    athletes: state.athletes,
                    groups: groups,
                    language: language,
                    hasActiveFilters: hasAnyFilterOrQuery,
                    selectedOwner: $selectedOwner,
                    selectedGroupID: $selectedGroupID,
                    selectedPeriod: $selectedPeriod,
                    customFrom: $customFrom,
                    customThrough: $customThrough,
                    selectedProtocol: $selectedProtocol,
                    selectedExercise: $selectedExercise,
                    selectedFamily: $selectedFamily,
                    selectedRegion: $selectedRegion,
                    selectedMethod: $selectedMethod,
                    onReset: resetFilters
                )
                .presentationDetents([.medium, .large])
            }
            .alert(
                AppText.string("history.deleteConfirm", language: language),
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                )
            ) {
                if let entry = pendingDelete {
                    Button(AppText.string("common.delete", language: language), role: .destructive) {
                        pendingDelete = nil
                        Task { await deleteEntry(entry) }
                    }
                }
                Button(AppText.string("common.cancel", language: language), role: .cancel) {
                    pendingDelete = nil
                }
            }
        return step1
            .encoderDestination($activeEncoder, state: state)
            .mobilityDestination($activeMobility, history: mobilityAll, state: state) {
                Task { await reload() }
            }
            .angleDestination($activeAngle, state: state) {
                Task { await reload() }
            }
            .fvpDestination($activeFvp, state: state) {
                Task { await reload() }
            }
            .sheet(item: $quickShare) { share in
                quickShareSheet(share)
            }
    }

    // MARK: - Quick share from a history row

    private func ownerName(for ownerID: UUID?) -> String? {
        guard let ownerID else { return nil }
        return state.athletes.first { $0.id == ownerID }?.name
    }

    private func jumpShareContent(for measurement: SavedMeasurement) -> ShareCardContent? {
        let owner = measurement.ownerID.flatMap { id in
            state.athletes.first { $0.id == id }
        }
        let estimates = owner.map {
            JumpEstimates.calculate(
                protocolKey: measurement.protocolKey,
                metrics: measurement.metrics,
                athlete: AthleteAnthropometrics(athlete: $0)
            )
        } ?? []
        return ShareCardContent.make(
            metrics: measurement.metrics,
            protocolKey: measurement.protocolKey,
            side: measurement.side,
            athleteName: owner?.name,
            date: measurement.recordedAt,
            estimates: estimates
        )
    }

    private func canQuickShare(_ entry: UnifiedHistoryEntry) -> Bool {
        switch entry.target {
        case .jump(let measurement):
            return jumpShareContent(for: measurement) != nil
        case .encoder(let session):
            return session.makeAnalysis() != nil
        case .mobility:
            return true
        case .angle(let analysis):
            return analysis.frames.first != nil
        case .fvp:
            return true
        }
    }

    private func prepareQuickShare(_ entry: UnifiedHistoryEntry) {
        quickShareToken &+= 1
        let token = quickShareToken
        switch entry.target {
        case .jump(let measurement):
            if let content = jumpShareContent(for: measurement) {
                quickShare = HistoryQuickShare(payload: .jump(content))
            }
        case .encoder(let session):
            guard let analysis = session.makeAnalysis(),
                  let image = EncoderShareCardRenderer.render(
                      analysis: analysis,
                      athleteName: ownerName(for: session.ownerID),
                      date: session.recordedAt,
                      dark: colorScheme == .dark,
                      colorblindMode: state.preferences.colorblindMode,
                      language: language,
                      locale: locale,
                      units: units
                  ) else { return }
            quickShare = HistoryQuickShare(payload: .encoderImage(image))
        case .mobility(let evaluation):
            quickShare = HistoryQuickShare(payload: .mobility(evaluation))
        case .angle(let analysis):
            guard let frame = analysis.frames.first else { return }
            Task { await prepareAngleQuickShare(analysis: analysis, frame: frame, token: token) }
        case .fvp(let assessment):
            quickShare = HistoryQuickShare(payload: .fvp(assessment))
        }
    }

    private func prepareAngleQuickShare(
        analysis: SavedAngleAnalysis,
        frame: SavedAngleFrame,
        token: Int
    ) async {
        guard let imageStore = try? PrivateAngleImageStore.defaultStore() else { return }
        let angleTemplates = (try? await state.store?.angleTemplates(includeArchived: true)) ?? []
        let resolvedTitle = resolvedAngleTitle(
            for: analysis, templates: angleTemplates, language: language
        )
        let key = frame.imageKey
        let expectedSha = frame.imageSha256
        let expectedBytes = frame.imageByteCount
        // Full-file verify+read runs off the main actor; then decode/cache.
        let data: Data? = await Task.detached(priority: .userInitiated) {
            try? imageStore.readVerified(
                key: key,
                expectedSha256: expectedSha,
                expectedByteCount: expectedBytes
            )
        }.value
        guard !Task.isCancelled, token == quickShareToken, let data,
              let image = await ImageDownsampleCache.shared.image(
                  for: data,
                  key: key,
                  maxPixel: ImageDownsamplePolicy.displayMaxPixel
              ) else { return }
        guard !Task.isCancelled, token == quickShareToken else { return }
        quickShare = HistoryQuickShare(
            payload: .angle(
                analysis: analysis, frame: frame, image: image,
                resolvedTitle: resolvedTitle
            )
        )
    }

    private func mobilityPrevious(
        for evaluation: SavedMobilityEvaluation
    ) -> SavedMobilityEvaluation? {
        mobilityAll
            .filter {
                $0.id != evaluation.id
                    && $0.ownerID == evaluation.ownerID
                    && $0.createdAt < evaluation.createdAt
            }
            .max { $0.createdAt < $1.createdAt }
    }

    @ViewBuilder
    private func quickShareSheet(_ share: HistoryQuickShare) -> some View {
        switch share.payload {
        case .jump(let content):
            ShareCardSheet(
                content: content,
                language: language,
                units: units,
                locale: locale,
                colorblindMode: state.preferences.colorblindMode
            )
        case .encoderImage(let image):
            ShareActivityView(items: [image])
        case .mobility(let evaluation):
            MobilityShareCardSheet(
                evaluation: evaluation,
                previous: mobilityPrevious(for: evaluation),
                athleteName: ownerName(for: evaluation.ownerID),
                language: language,
                locale: locale,
                units: units,
                colorblindMode: state.preferences.colorblindMode
            )
        case .angle(let analysis, let frame, let image, let resolvedTitle):
            AngleShareSheet(
                analysis: analysis,
                frame: frame,
                frameImage: image,
                athleteName: ownerName(for: analysis.ownerID),
                language: language,
                locale: locale,
                colorblindMode: state.preferences.colorblindMode,
                resolvedTitle: resolvedTitle
            )
        case .fvp(let assessment):
            FvpShareSheet(
                assessment: assessment,
                athleteName: ownerName(for: assessment.ownerID),
                language: language,
                locale: locale,
                colorblindMode: state.preferences.colorblindMode
            )
        }
    }

    private func withFlowSheets<V: View>(_ content: V) -> some View {
        content
            .sheet(isPresented: $showEncoderFlow, onDismiss: { Task { await reload() } }) {
                EncoderFlowView(state: state)
            }
            .sheet(isPresented: $showMobilityFlow, onDismiss: { Task { await reload() } }) {
                MobilityFlowView(state: state)
            }
            .fullScreenCover(isPresented: $showAnglesFlow, onDismiss: { Task { await reload() } }) {
                AnglesEditorView(state: state)
            }
            .sheet(isPresented: $showFvpFlow, onDismiss: { Task { await reload() } }) {
                FvpFlowView(state: state)
            }
            .onChange(of: hasAnyMobility) { hasAny in
                if segment == .mobility && !hasAny { segment = .all }
            }
    }

    private var visibleSegments: [HistorySegment] {
        HistorySegment.allCases.filter { $0 != .mobility || hasAnyMobility }
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: OpenJumpSpacing.xs) {
                ForEach(visibleSegments, id: \.self) { item in
                    let isSelected = segment == item
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { segment = item }
                    } label: {
                        Text(AppText.string(item.titleKey, language: language))
                            .font(.subheadline.weight(isSelected ? .semibold : .medium))
                            .lineLimit(1)
                            .padding(.horizontal, OpenJumpSpacing.md)
                            .frame(minHeight: 38)
                            .background(
                                isSelected ? accentColor : theme.surfaceContainerHigh,
                                in: Capsule()
                            )
                            .foregroundStyle(isSelected ? theme.onPrimary : theme.onSurfaceVariant)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : [.isButton])
                    .accessibilityIdentifier("history.segment.\(item.rawValue)")
                }
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
        }
        .accessibilityIdentifier("history.segment")
    }

    private var searchAndFilterBar: some View {
        HStack(spacing: OpenJumpSpacing.sm) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(theme.onSurfaceVariant)
                    .accessibilityHidden(true)
                TextField(
                    "",
                    text: $query,
                    prompt: Text(AppText.string("history.search", language: language))
                        .foregroundColor(theme.onSurfaceVariant)
                )
                .foregroundStyle(theme.onSurface)
                .tint(theme.primary)
                .textContentType(.none)
                .autocorrectionDisabled()
                .accessibilityIdentifier("history.search")
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 42)
            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(theme.outlineVariant.opacity(0.65), lineWidth: 1)
            )

            Button {
                showFilters = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold))
                    if activeFilterCount > 0 {
                        Text(verbatim: "\(activeFilterCount)")
                            .font(.caption.bold().monospacedDigit())
                    }
                }
                .padding(.horizontal, activeFilterCount > 0 ? 12 : 0)
                .frame(minWidth: 42, minHeight: 42)
                .foregroundStyle(activeFilterCount > 0 ? theme.onPrimary : theme.onSurface)
                .background(
                    activeFilterCount > 0 ? theme.primary : theme.surfaceContainerHigh,
                    in: RoundedRectangle(cornerRadius: 12)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AppText.string("history.filters", language: language))
            .accessibilityIdentifier("history.filters")
        }
        .padding(.horizontal, OpenJumpSpacing.lg)
    }

    private var coachQuickFilterBar: some View {
        let activeAthletes = state.athletes.filter { $0.archivedAt == nil }
        let selectedAthleteName = selectedOwner.flatMap { id in state.athletes.first(where: { $0.id == id })?.name }
        let selectedGroupName = selectedGroupID.flatMap { id in groups.first(where: { $0.id == id })?.name }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: OpenJumpSpacing.xs) {
                Menu {
                    Button(AppText.string("history.category.all", language: language)) {
                        selectedOwner = nil
                    }
                    ForEach(activeAthletes) { athlete in
                        Button {
                            selectedOwner = athlete.id
                        } label: {
                            if selectedOwner == athlete.id {
                                Label(athlete.name, systemImage: "checkmark")
                            } else {
                                Text(verbatim: athlete.name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "person")
                            .font(.caption.weight(.semibold))
                        Text(verbatim: selectedAthleteName ?? AppText.string("team.tool.athletes", language: language))
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                    }
                    .foregroundStyle(selectedOwner != nil ? theme.onPrimary : theme.onSurfaceVariant)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 34)
                    .background(selectedOwner != nil ? theme.primary : theme.surfaceContainerHigh, in: Capsule())
                }
                .accessibilityIdentifier("history.quickFilter.athlete")

                if !groups.isEmpty {
                    Menu {
                        Button(AppText.string("groups.all", language: language)) {
                            selectedGroupID = nil
                        }
                        ForEach(groups) { group in
                            Button {
                                selectedGroupID = group.id
                            } label: {
                                if selectedGroupID == group.id {
                                    Label(group.name, systemImage: "checkmark")
                                } else {
                                    Text(verbatim: group.name)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "person.3")
                                .font(.caption.weight(.semibold))
                            Text(verbatim: selectedGroupName ?? AppText.string("groups.title", language: language))
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                        }
                        .foregroundStyle(selectedGroupID != nil ? theme.onPrimary : theme.onSurfaceVariant)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(selectedGroupID != nil ? theme.primary : theme.surfaceContainerHigh, in: Capsule())
                    }
                    .accessibilityIdentifier("history.quickFilter.group")
                }
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
        }
    }

    private var activeFilterStrip: some View {
        HStack {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: OpenJumpSpacing.xs) {
                    if let ownerID = selectedOwner,
                       let owner = state.athletes.first(where: { $0.id == ownerID }) {
                        Text(verbatim: owner.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(theme.primaryContainer.opacity(0.35), in: Capsule())
                    }
                    if let groupID = fixedOwnerID == nil ? selectedGroupID : nil,
                       let group = groups.first(where: { $0.id == groupID }) {
                        Text(verbatim: group.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(theme.primaryContainer.opacity(0.35), in: Capsule())
                    }
                    if selectedPeriod != .allTime {
                        Text(periodLabel(selectedPeriod))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(theme.primaryContainer.opacity(0.35), in: Capsule())
                    }
                    if let proto = selectedProtocol, segment == .all || segment == .jumps {
                        Text(AppText.string(proto.titleKey, language: language))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(theme.primaryContainer.opacity(0.35), in: Capsule())
                    }
                    if let ex = selectedExercise, segment == .all || segment == .encoder {
                        Text(encoderExerciseName(ex, language: language))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(theme.primaryContainer.opacity(0.35), in: Capsule())
                    }
                    if segment == .all, effectiveFilter.family != .all {
                        Text(AppText.string("history.family.\(effectiveFilter.family.rawValue)", language: language))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(theme.primaryContainer.opacity(0.35), in: Capsule())
                    }
                    if let region = effectiveFilter.region {
                        Text(AppText.string("mobility.region.\(region.rawValue)", language: language))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(theme.primaryContainer.opacity(0.35), in: Capsule())
                    }
                    if let method = effectiveFilter.method {
                        Text(AppText.string("history.method.\(method.rawValue)", language: language))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(theme.primaryContainer.opacity(0.35), in: Capsule())
                    }
                }
            }
            Button(AppText.string("history.resetFilters", language: language)) {
                resetFilters()
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(theme.primary)
            .fixedSize()
            .accessibilityIdentifier("history.resetFilters")
        }
        .padding(.horizontal, OpenJumpSpacing.lg)
    }

    @ViewBuilder
    private var contentArea: some View {
        if let errorText {
            VStack(spacing: OpenJumpSpacing.sm) {
                Text(verbatim: errorText)
                    .font(.footnote)
                    .foregroundStyle(theme.error)
                    .multilineTextAlignment(.center)
                Button(AppText.string("common.retry", language: language)) {
                    Task { await reload() }
                }
                .buttonStyle(.bordered)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if loading && entries.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if entries.isEmpty {
            if hasAnyFilterOrQuery {
                OpenJumpEmptyState(
                    title: AppText.string("history.noResults", language: language),
                    systemImage: "clock",
                    description: Text(AppText.string("history.noResultsBody", language: language))
                )
                .accessibilityIdentifier("history.noResults")
            } else {
                OpenJumpEmptyState(
                    title: AppText.string(segment == .mobility ? "mobility.empty" : "history.emptyTitle", language: language),
                    systemImage: emptyIcon(for: segment),
                    description: Text(AppText.string("history.emptyBody", language: language))
                ) {
                    OpenJumpPrimaryButton(
                        title: AppText.string("testing.measureNow", language: language),
                        systemImage: "plus"
                    ) {
                        triggerEmptyStateCTA()
                    }
                    .frame(maxWidth: 260)
                    .padding(.top, OpenJumpSpacing.xs)
                    .accessibilityIdentifier("history.empty.cta")
                }
                .accessibilityIdentifier("history.empty")
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                    ForEach(daySections, id: \.day) { section in
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                            Text(dayHeading(for: section.day))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.onSurfaceVariant)
                                .textCase(.uppercase)
                                .padding(.horizontal, 4)
                                .padding(.top, OpenJumpSpacing.xs)

                            ForEach(section.items) { entry in
                                Button {
                                    open(entry)
                                } label: {
                                    UnifiedHistoryRowCard(entry: entry, theme: theme)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    if canQuickShare(entry) {
                                        Button {
                                            prepareQuickShare(entry)
                                        } label: {
                                            Label(
                                                AppText.string("share.button", language: language),
                                                systemImage: "square.and.arrow.up"
                                            )
                                        }
                                    }
                                    Button {
                                        open(entry)
                                    } label: {
                                        Label(AppText.string("common.open", language: language), systemImage: "arrow.up.right.square")
                                    }
                                    Button(role: .destructive) {
                                        pendingDelete = entry
                                    } label: {
                                        Label(AppText.string("common.delete", language: language), systemImage: "trash")
                                    }
                                }
                                .accessibilityIdentifier("history.row.\(entry.id)")
                            }
                        }
                    }
                    if let loadMoreError {
                        VStack(spacing: OpenJumpSpacing.xs) {
                            Text(verbatim: loadMoreError)
                                .font(.footnote)
                                .foregroundStyle(theme.error)
                                .multilineTextAlignment(.center)
                            Button(AppText.string("common.retry", language: language)) {
                                Task { await reload(resetLimit: false) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(loadingMore)
                            .accessibilityIdentifier("history.loadMoreRetry")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, OpenJumpSpacing.xs)
                    } else if hasMore {
                        Button {
                            Task { await reload(resetLimit: false) }
                        } label: {
                            HStack(spacing: OpenJumpSpacing.xs) {
                                if loadingMore {
                                    ProgressView().controlSize(.small)
                                }
                                Text(AppText.string("history.more", language: language))
                                    .font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity, minHeight: 46)
                        }
                        .buttonStyle(.bordered)
                        .disabled(loading || loadingMore)
                        .accessibilityIdentifier("history.more")
                    }
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.bottom, OpenJumpSpacing.xl)
                .frame(maxWidth: horizontalSizeClass == .regular ? 920 : 680)
                .frame(maxWidth: .infinity)
            }
            .refreshable {
                await loadGroups()
                await reload()
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func emptyIcon(for seg: HistorySegment) -> String {
        switch seg {
        case .all: return "clock"
        case .jumps: return "figure.run"
        case .encoder: return "speedometer"
        case .mobility: return "figure.flexibility"
        case .angles: return "angle"
        case .fvp: return "function"
        }
    }

    private func triggerEmptyStateCTA() {
        switch segment {
        case .all:
            if let openHome {
                openHome()
            } else {
                dismiss()
            }
        case .jumps:
            state.jumpTabRequested = true
            if fixedOwnerID != nil { dismiss() }
        case .encoder:
            showEncoderFlow = true
        case .mobility:
            showMobilityFlow = true
        case .angles:
            showAnglesFlow = true
        case .fvp:
            showFvpFlow = true
        }
    }

    private func open(_ entry: UnifiedHistoryEntry) {
        switch entry.target {
        case .jump(let m): activeJump = m; showJumpDetail = true
        case .encoder(let s): activeEncoder = s
        case .mobility(let ev): activeMobility = ev
        case .angle(let an): activeAngle = an
        case .fvp(let fvp): activeFvp = fvp
        }
    }

    private func deleteEntry(_ entry: UnifiedHistoryEntry) async {
        guard let store = state.store else { return }
        do {
            switch entry.target {
            case .jump(let m):
                try await store.deleteMeasurement(id: m.id)
                state.measurementDeleted(id: m.id)
                SavedJumpVideoStore.delete(
                    measurementID: m.id,
                    baseDirectory: state.savedJumpVideoDirectory
                )
            case .encoder(let s):
                try await store.deleteEncoderSession(id: s.id)
                SavedEncoderVideoStore.delete(
                    sessionID: s.id,
                    baseDirectory: state.savedEncoderVideoDirectory
                )
            case .mobility(let ev):
                try await store.deleteMobilityEvaluation(id: ev.id)
            case .angle(let an):
                let keys = try await store.deleteAngleAnalysis(id: an.id)
                if let imageStore = try? PrivateAngleImageStore.defaultStore() {
                    for key in keys { try? imageStore.delete(key: key) }
                }
            case .fvp(let fvp):
                try await store.deleteFvpAssessment(id: fvp.id)
            }
            state.historyDidCommit()
            await reload()
        } catch {
            errorText = AppText.string("error.database", language: language)
        }
    }

    private func resetFilters() {
        if fixedOwnerID == nil {
            selectedOwner = nil
            selectedGroupID = nil
        }
        selectedPeriod = .allTime
        customFrom = Date()
        customThrough = Date()
        selectedProtocol = nil
        selectedExercise = nil
        selectedFamily = .all
        selectedRegion = nil
        selectedMethod = nil
        query = ""
        Task { await reload() }
    }

    private func periodLabel(_ period: HistoryPeriodPreset) -> String {
        switch period {
        case .allTime: return AppText.string("history.allTime", language: language)
        case .last7Days: return AppText.string("history.last7Days", language: language)
        case .last30Days: return AppText.string("history.last30Days", language: language)
        case .custom: return AppText.string("history.custom", language: language)
        }
    }

    private func dayHeading(for day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) {
            return AppText.string("history.today", language: language)
        }
        if cal.isDateInYesterday(day) {
            return AppText.string("history.yesterday", language: language)
        }
        return day.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
    }

    private func loadGroups() async {
        guard let store = state.store, let loaded = try? await store.groups() else { return }
        groups = loaded
        if let selectedGroupID, !loaded.contains(where: { $0.id == selectedGroupID }) {
            self.selectedGroupID = nil
        }
    }

    private func reload(resetLimit: Bool = true) async {
        loadGeneration += 1
        let request = loadGeneration
        guard let store = state.store else {
            errorText = AppText.string("error.database", language: language)
            loading = false
            loadingMore = false
            return
        }
        let bounds: HistoryDateBounds
        do {
            bounds = try HistoryFilters.bounds(for: selectedPeriod, customFrom: customFrom, customThrough: customThrough, calendar: .current)
        } catch {
            errorText = AppText.string((error as? HistoryFilterError)?.localizationKey ?? "history.invalidRange", language: language)
            loading = false
            loadingMore = false
            return
        }

        if resetLimit {
            loading = true
            loadingMore = false
            errorText = nil
            loadMoreError = nil
            jumpCursor = nil
            encoderCursor = nil
            mobilityCursor = nil
            angleCursor = nil
            fvpCursor = nil
            jumpHasMore = false
            encoderHasMore = false
            mobilityHasMore = false
            angleHasMore = false
            fvpHasMore = false
        } else {
            guard !loadingMore else { return }
            loadingMore = true
            loadMoreError = nil
        }

        if let sel = selectedOwner, !state.athletes.contains(where: { $0.id == sel }) {
            selectedOwner = nil
        }
        let owner = fixedOwnerID ?? selectedOwner
        let groupID = fixedOwnerID == nil ? selectedGroupID : nil
        let seg = segment
        let rawNeedle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let needle = SearchText.normalizeForSearch(rawNeedle)
        let proto = (seg == .all || seg == .jumps) ? selectedProtocol : nil
        let exercise = (seg == .all || seg == .encoder) ? selectedExercise : nil
        let selection = effectiveFilter
        let athletesByID = Dictionary(uniqueKeysWithValues: state.athletes.map { ($0.id, $0) })

        let pageSize = 100
        let scanPageSize = 200
        let maxScanPages = 50
        let targetMatchesWhenFiltering = 50

        func inDateRange(_ date: Date) -> Bool {
            if let from = bounds.from, date < from { return false }
            if let before = bounds.before, date >= before { return false }
            return true
        }

        func matchesSearch(_ fields: String...) -> Bool {
            guard !needle.isEmpty else { return true }
            return fields.contains { SearchText.normalizeForSearch($0).contains(needle) }
        }

        func ownerName(_ id: UUID?) -> String {
            guard let id, let a = athletesByID[id] else {
                return AppText.string("history.unassigned", language: language)
            }
            return a.archivedAt == nil ? a.name : "\(a.name) · \(AppText.string("profiles.archived", language: language))"
        }

        var nextJumpCursor = resetLimit ? nil : jumpCursor
        var nextEncoderCursor = resetLimit ? nil : encoderCursor
        var nextMobilityCursor = resetLimit ? nil : mobilityCursor
        var nextAngleCursor = resetLimit ? nil : angleCursor
        var nextFvpCursor = resetLimit ? nil : fvpCursor

        var nextJumpHasMore = resetLimit ? true : jumpHasMore
        var nextEncoderHasMore = resetLimit ? true : encoderHasMore
        var nextMobilityHasMore = resetLimit ? true : mobilityHasMore
        var nextAngleHasMore = resetLimit ? true : angleHasMore
        var nextFvpHasMore = resetLimit ? true : fvpHasMore

        let wantJumps = (seg == .all || seg == .jumps) && exercise == nil && selection.includesJumps
        let wantEncoder = (seg == .all || seg == .encoder) && proto == nil && selection.includesEncoder
        let wantMobility = (seg == .all || seg == .mobility) && proto == nil && exercise == nil && selection.includesMobility
        let wantAngles = (seg == .all || seg == .angles) && proto == nil && exercise == nil && selection.includesAngles
        let wantFvp = (seg == .all || seg == .fvp) && exercise == nil && (proto == nil || proto == .sj || proto == .cmj) && selection.includesFVP

        if !wantJumps { nextJumpHasMore = false }
        if !wantEncoder { nextEncoderHasMore = false }
        if !wantMobility { nextMobilityHasMore = false }
        if !wantAngles { nextAngleHasMore = false }
        if !wantFvp { nextFvpHasMore = false }

        var newEntries: [UnifiedHistoryEntry] = []
        var newMobilityRows: [SavedMobilityEvaluation] = []
        let timeFmt = Date.FormatStyle(date: .omitted, time: .shortened).locale(locale)

        do {
            if wantJumps && (resetLimit || nextJumpHasMore) {
                let page = try await store.history(
                    ownerID: owner,
                    protocolKey: proto,
                    search: rawNeedle.isEmpty ? nil : rawNeedle,
                    limit: pageSize,
                    before: nextJumpCursor,
                    recordedFrom: bounds.from,
                    recordedBefore: bounds.before,
                    groupID: groupID
                )
                nextJumpCursor = page.nextBefore
                nextJumpHasMore = page.nextBefore != nil
                for m in page.items {
                    let primary = ProtocolPresentation.primaryMetric(in: m.metrics, protocolKey: m.protocolKey)
                    let value = primary.map { formattedMetric($0, units: units, locale: locale) } ?? "—"
                    var subParts = [ownerName(m.ownerID)]
                    if let side = m.side {
                        subParts.append(side == "LEFT" ? AppText.string("history.left", language: language)
                                        : (side == "RIGHT" ? AppText.string("history.right", language: language) : side))
                    }
                    if let drop = m.dropHeightCm {
                        subParts.append(formattedShortLength(drop, unit: units.shortLength, locale: locale).combined)
                    }
                    newEntries.append(UnifiedHistoryEntry(
                        id: "jump-\(m.id.uuidString)",
                        date: m.recordedAt,
                        icon: "figure.run",
                        categoryLabel: "\(AppText.string("home.jumps.title", language: language)) · \(m.recordedAt.formatted(timeFmt))",
                        title: AppText.string(m.protocolKey.titleKey, language: language),
                        subtitle: subParts.joined(separator: " · "),
                        valueText: value,
                        target: .jump(m)
                    ))
                }
            }

            if wantEncoder && (resetLimit || nextEncoderHasMore) {
                var matchedCount = 0
                var pages = 0
                let shouldScan = !needle.isEmpty
                var localCursor = nextEncoderCursor
                var more = true
                repeat {
                    let fetchLimit = shouldScan ? scanPageSize : pageSize
                    let sessions = try await store.encoderSessions(
                        ownerID: owner, exercise: exercise, limit: fetchLimit, groupID: groupID,
                        from: bounds.from, before: bounds.before, includeTraces: false,
                        beforeCursor: localCursor
                    )
                    more = sessions.count >= fetchLimit
                    if let last = sessions.last {
                        localCursor = (last.recordedAt, last.id)
                    }
                    for s in sessions where inDateRange(s.recordedAt) {
                        let exerciseTitle = encoderExerciseName(s.exercise, language: language)
                        let athleteText = ownerName(s.ownerID)
                        guard matchesSearch(exerciseTitle, athleteText, s.notes ?? "") else { continue }
                        let loadStr = EncoderParse.formatLoad(s.loadKg, units: units, locale: locale)
                        var subParts = [
                            athleteText,
                            "\(s.repetitions.count) \(AppText.string("encoder.tab.reps", language: language).lowercased())"
                        ]
                        if let vl = s.setVelocityLoss {
                            subParts.append("-\(EncoderParse.format(vl, locale: locale, decimals: 0))%")
                        }
                        let valText = s.bestMcv.map { EncoderParse.formatSpeed($0, units: units, locale: locale) } ?? "—"
                        newEntries.append(UnifiedHistoryEntry(
                            id: "enc-\(s.id.uuidString)",
                            date: s.recordedAt,
                            icon: "speedometer",
                            categoryLabel: "\(AppText.string("home.strength.title", language: language)) · \(s.recordedAt.formatted(timeFmt))",
                            title: "\(exerciseTitle) · \(loadStr)",
                            subtitle: subParts.joined(separator: " · "),
                            valueText: valText,
                            target: .encoder(s)
                        ))
                        matchedCount += 1
                    }
                    pages += 1
                } while shouldScan && more && matchedCount < targetMatchesWhenFiltering && pages < maxScanPages
                nextEncoderCursor = localCursor
                nextEncoderHasMore = more
            }

            var sharedHistoryAnalyses: [SavedAngleAnalysis]?
            let needsSharedAnalysisScan =
                (seg == .all && (wantMobility || wantAngles))
                || wantMobility
            if needsSharedAnalysisScan && (wantMobility || (wantAngles && (resetLimit || nextAngleHasMore))) {
                sharedHistoryAnalyses = (try? await store.angleAnalyses(
                    ownerID: owner, limit: 500, from: bounds.from, before: bounds.before, groupID: groupID
                )) ?? []
            }

            if wantMobility && (resetLimit || nextMobilityHasMore) {
                var matchedCount = 0
                var pages = 0
                let shouldScan = !needle.isEmpty || selection.region != nil
                var localCursor = nextMobilityCursor
                var more = true
                repeat {
                    let fetchLimit = shouldScan ? scanPageSize : pageSize
                    let evals = try await store.mobilityEvaluations(
                        ownerID: owner, groupID: groupID, limit: fetchLimit,
                        from: bounds.from, before: bounds.before,
                        beforeCursor: localCursor
                    )
                    more = evals.count >= fetchLimit
                    if let last = evals.last {
                        localCursor = (last.createdAt, last.id)
                    }
                    newMobilityRows.append(contentsOf: evals)
                    let linkedCounts = MobilityAngleLink.linkedFrameCounts(
                        evaluations: evals, analyses: sharedHistoryAnalyses ?? []
                    )
                    for ev in evals where inDateRange(ev.createdAt) && selection.acceptsMobility(ev) {
                        let athleteText = ownerName(ev.ownerID)
                        let title = AppText.string("mobility.title", language: language)
                        guard matchesSearch(title, athleteText, ev.notes) else { continue }
                        var subtitle = "\(ev.readings.count) \(AppText.string("history.unit.tests", language: language))"
                        if let linked = linkedCounts[ev.id], linked > 0 {
                            subtitle += " · " + String(
                                format: AppText.string("mobility.linked.badge", language: language),
                                locale: locale,
                                arguments: [linked]
                            )
                        }
                        newEntries.append(UnifiedHistoryEntry(
                            id: "mob-\(ev.id.uuidString)",
                            date: ev.createdAt,
                            icon: "figure.flexibility",
                            categoryLabel: "\(title) · \(ev.createdAt.formatted(timeFmt))",
                            title: athleteText,
                            subtitle: subtitle,
                            valueText: "\(ev.readings.count)",
                            target: .mobility(ev)
                        ))
                        matchedCount += 1
                    }
                    pages += 1
                } while shouldScan && more && matchedCount < targetMatchesWhenFiltering && pages < maxScanPages
                nextMobilityCursor = localCursor
                nextMobilityHasMore = more
            }

            if wantAngles && (resetLimit || nextAngleHasMore) {
                var matchedCount = 0
                var pages = 0
                let shouldScan = !needle.isEmpty
                var localCursor = nextAngleCursor
                var more = true
                let angleTemplates = (try? await store.angleTemplates(includeArchived: true)) ?? []
                repeat {
                    let fetchLimit = shouldScan ? scanPageSize : pageSize
                    let analyses: [SavedAngleAnalysis]
                    if pages == 0 && resetLimit && !shouldScan, let shared = sharedHistoryAnalyses {
                        more = shared.count >= fetchLimit
                        analyses = Array(shared.prefix(fetchLimit))
                    } else {
                        analyses = try await store.angleAnalyses(
                            ownerID: owner, limit: fetchLimit, from: bounds.from, before: bounds.before,
                            groupID: groupID, beforeCursor: localCursor
                        )
                        more = analyses.count >= fetchLimit
                    }
                    if let last = analyses.last {
                        localCursor = (last.createdAt, last.id)
                    }
                    var linkedEvaluationOwners: [UUID: UUID] = [:]
                    if analyses.contains(where: { MobilityAngleLink.isMobilityLinked(sessionKey: $0.sessionKey) }) {
                        let evals = (try? await store.mobilityEvaluations(
                            ownerID: owner, groupID: groupID, limit: 500
                        )) ?? []
                        linkedEvaluationOwners = Dictionary(
                            evals.map { ($0.id, $0.ownerID) },
                            uniquingKeysWith: { first, _ in first }
                        )
                    }
                    for an in analyses where inDateRange(an.createdAt) {
                        let athleteText = ownerName(an.ownerID)
                        let title = AppText.string("angles.title", language: language)
                        let presetText = resolvedAngleTitle(
                            for: an, templates: angleTemplates, language: language
                        )
                        let sideText = an.side.map { AppText.string($0.titleKey, language: language) }
                        guard matchesSearch(title, athleteText, presetText, sideText ?? "") else { continue }
                        var subtitle = "\(athleteText) · \(presetText) · \(an.frames.count) \(AppText.string("history.unit.frames", language: language))"
                        if let sideText { subtitle += " · \(sideText)" }
                        if let linkedID = MobilityAngleLink.evaluationID(fromSessionKey: an.sessionKey),
                           let linkedOwner = linkedEvaluationOwners[linkedID],
                           linkedOwner == an.ownerID {
                            subtitle += " · " + AppText.string("mobility.linked.token", language: language)
                        }
                        newEntries.append(UnifiedHistoryEntry(
                            id: "ang-\(an.id.uuidString)",
                            date: an.createdAt,
                            icon: "angle",
                            categoryLabel: "\(title) · \(an.createdAt.formatted(timeFmt))",
                            title: title,
                            subtitle: subtitle,
                            valueText: an.angleValue(locale: locale),
                            target: .angle(an)
                        ))
                        matchedCount += 1
                    }
                    pages += 1
                } while shouldScan && more && matchedCount < targetMatchesWhenFiltering && pages < maxScanPages
                nextAngleCursor = localCursor
                nextAngleHasMore = more
            }

            if wantFvp && (resetLimit || nextFvpHasMore) {
                var matchedCount = 0
                var pages = 0
                let shouldScan = !needle.isEmpty || proto == .sj || proto == .cmj
                var localCursor = nextFvpCursor
                var more = true
                repeat {
                    let fetchLimit = shouldScan ? scanPageSize : pageSize
                    let assessments = try await store.fvpAssessments(
                        ownerID: owner, limit: fetchLimit, from: bounds.from, before: bounds.before,
                        groupID: groupID, beforeCursor: localCursor
                    )
                    more = assessments.count >= fetchLimit
                    if let last = assessments.last {
                        localCursor = (last.recordedAt, last.id)
                    }
                    for fvp in assessments where inDateRange(fvp.recordedAt) {
                        if proto == .sj && fvp.fvpProtocol != .sj { continue }
                        if proto == .cmj && fvp.fvpProtocol != .cmj { continue }
                        let athleteText = ownerName(fvp.ownerID)
                        let title = AppText.string("fvp.title", language: language)
                        guard matchesSearch(title, athleteText, fvp.fvpProtocol.rawValue, fvp.notes ?? "") else { continue }
                        let valText = fvp.pmaxW.map { formattedMetricParts(value: $0, unit: "W", locale: locale).combined } ?? "—"
                        newEntries.append(UnifiedHistoryEntry(
                            id: "fvp-\(fvp.id.uuidString)",
                            date: fvp.recordedAt,
                            icon: "function",
                            categoryLabel: "\(title) · \(fvp.recordedAt.formatted(timeFmt))",
                            title: "\(AppText.string("protocol." + fvp.fvpProtocol.rawValue, language: language)) · \(title)",
                            subtitle: "\(athleteText) · \(fvp.conditionCount) \(AppText.string("history.unit.loads", language: language))",
                            valueText: valText,
                            target: .fvp(fvp)
                        ))
                        matchedCount += 1
                    }
                    pages += 1
                } while shouldScan && more && matchedCount < targetMatchesWhenFiltering && pages < maxScanPages
                nextFvpCursor = localCursor
                nextFvpHasMore = more
            }

            if !wantMobility {
                let exists = ((try? await store.mobilityEvaluations(ownerID: owner, groupID: groupID, limit: 1))?.isEmpty == false)
                if request == loadGeneration {
                    hasAnyMobility = exists
                }
            }

            guard request == loadGeneration else { return }

            var mergedByID: [String: UnifiedHistoryEntry] = [:]
            if !resetLimit {
                for existing in entries {
                    mergedByID[existing.id] = existing
                }
            }
            for item in newEntries {
                mergedByID[item.id] = item
            }

            if wantMobility {
                var mobByID: [UUID: SavedMobilityEvaluation] = [:]
                if !resetLimit {
                    for existing in mobilityAll {
                        mobByID[existing.id] = existing
                    }
                }
                for ev in newMobilityRows {
                    mobByID[ev.id] = ev
                }
                mobilityAll = Array(mobByID.values)
                hasAnyMobility = !mobilityAll.isEmpty
            }

            jumpCursor = nextJumpCursor
            encoderCursor = nextEncoderCursor
            mobilityCursor = nextMobilityCursor
            angleCursor = nextAngleCursor
            fvpCursor = nextFvpCursor

            jumpHasMore = nextJumpHasMore
            encoderHasMore = nextEncoderHasMore
            mobilityHasMore = nextMobilityHasMore
            angleHasMore = nextAngleHasMore
            fvpHasMore = nextFvpHasMore

            entries = mergedByID.values.sorted(by: activityNewestFirst)
            hasMore = jumpHasMore || encoderHasMore || mobilityHasMore || angleHasMore || fvpHasMore
            loading = false
            loadingMore = false
        } catch {
            guard request == loadGeneration else { return }
            if resetLimit {
                errorText = displayError(error, language: language)
                entries = []
                hasMore = false
                loading = false
            } else {
                loadMoreError = AppText.string("history.loadMoreError", language: language)
                loadingMore = false
            }
        }
    }
}

private enum HistorySegment: String, CaseIterable, Hashable {
    case all, jumps, encoder, mobility, angles, fvp

    var titleKey: String {
        switch self {
        case .all: return "history.category.all"
        case .jumps: return "history.category.jumps"
        case .encoder: return "encoder.title"
        case .mobility: return "mobility.title"
        case .angles: return "angles.title"
        case .fvp: return "fvp.title"
        }
    }
}

protocol ActivityEntry: Identifiable where ID == String {
    var date: Date { get }
}

func activityNewestFirst<T: ActivityEntry>(_ lhs: T, _ rhs: T) -> Bool {
    lhs.date == rhs.date ? lhs.id > rhs.id : lhs.date > rhs.date
}

private struct UnifiedHistoryEntry: ActivityEntry {
    enum Target {
        case jump(SavedMeasurement)
        case encoder(SavedEncoderSession)
        case mobility(SavedMobilityEvaluation)
        case angle(SavedAngleAnalysis)
        case fvp(SavedFvpAssessment)
    }
    let id: String
    let date: Date
    let icon: String
    let categoryLabel: String
    let title: String
    let subtitle: String
    let valueText: String
    let target: Target
}

private struct HistoryQuickShare: Identifiable {
    enum Payload {
        case jump(ShareCardContent)
        case encoderImage(UIImage)
        case mobility(SavedMobilityEvaluation)
        case angle(analysis: SavedAngleAnalysis, frame: SavedAngleFrame, image: UIImage, resolvedTitle: String?)
        case fvp(SavedFvpAssessment)
    }
    let id = UUID()
    let payload: Payload

    init(payload: Payload) {
        self.payload = payload
    }
}

private struct UnifiedHistoryRowCard: View {
    let entry: UnifiedHistoryEntry
    let theme: OpenJumpThemeColors

    var body: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
            HStack(spacing: OpenJumpSpacing.md) {
                OpenJumpIconBadge(systemImage: entry.icon, size: 38, iconSize: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: entry.categoryLabel)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(theme.onSurfaceVariant)
                        .lineLimit(1)
                    Text(verbatim: entry.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(theme.onSurface)
                        .lineLimit(1)
                    Text(verbatim: entry.subtitle)
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Text(verbatim: entry.valueText)
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(theme.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.onSurfaceVariant.opacity(0.6))
            }
        }
    }
}

private struct UnifiedHistoryFilterSheet: View {
    let segment: HistorySegment
    let fixedOwnerID: UUID?
    let athletes: [Athlete]
    let groups: [AthleteGroup]
    let language: AppLanguage
    let hasActiveFilters: Bool
    @Binding var selectedOwner: UUID?
    @Binding var selectedGroupID: UUID?
    @Binding var selectedPeriod: HistoryPeriodPreset
    @Binding var customFrom: Date
    @Binding var customThrough: Date
    @Binding var selectedProtocol: SavedProtocol?
    @Binding var selectedExercise: EncoderExercise?
    @Binding var selectedFamily: HistoryFamily
    @Binding var selectedRegion: MobilityRegion?
    @Binding var selectedMethod: HistoryMethod?
    let onReset: () -> Void
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    private var familyBinding: Binding<HistoryFamily> {
        Binding(
            get: { selectedFamily },
            set: { newValue in
                selectedFamily = newValue
                if newValue != .all && newValue != .mobility {
                    selectedRegion = nil
                    selectedMethod = nil
                }
            }
        )
    }

    private var regionBinding: Binding<MobilityRegion?> {
        Binding(
            get: { selectedRegion },
            set: { newValue in
                selectedRegion = newValue
                if newValue != nil && selectedMethod == .video {
                    selectedMethod = nil
                }
            }
        )
    }

    private var methodBinding: Binding<HistoryMethod?> {
        Binding(
            get: { selectedMethod },
            set: { newValue in
                selectedMethod = newValue
                if newValue == .video { selectedRegion = nil }
            }
        )
    }

    private var showsRegionPicker: Bool {
        segment == .mobility
            || (segment == .all && (selectedFamily == .all || selectedFamily == .mobility))
    }

    private var showsMethodPicker: Bool {
        segment == .all && (selectedFamily == .all || selectedFamily == .mobility)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if fixedOwnerID == nil {
                        Picker(AppText.string("history.athlete", language: language), selection: $selectedOwner) {
                            Text(AppText.string("history.all", language: language)).tag(UUID?.none)
                            ForEach(athletes) { athlete in
                                Text(verbatim: athlete.archivedAt == nil ? athlete.name : "\(athlete.name) · \(AppText.string("profiles.archived", language: language))")
                                    .tag(Optional(athlete.id))
                            }
                        }
                        if !groups.isEmpty {
                            Picker(AppText.string("groups.title", language: language), selection: $selectedGroupID) {
                                Text(AppText.string("groups.all", language: language)).tag(UUID?.none)
                                ForEach(groups) { group in
                                    Text(verbatim: group.name).tag(Optional(group.id))
                                }
                            }
                        }
                    }
                    Picker(AppText.string("history.period", language: language), selection: $selectedPeriod) {
                        Text(AppText.string("history.allTime", language: language)).tag(HistoryPeriodPreset.allTime)
                        Text(AppText.string("history.last7Days", language: language)).tag(HistoryPeriodPreset.last7Days)
                        Text(AppText.string("history.last30Days", language: language)).tag(HistoryPeriodPreset.last30Days)
                        Text(AppText.string("history.custom", language: language)).tag(HistoryPeriodPreset.custom)
                    }
                    if selectedPeriod == .custom {
                        DatePicker(AppText.string("history.from", language: language), selection: $customFrom, displayedComponents: .date)
                        DatePicker(AppText.string("history.through", language: language), selection: $customThrough, displayedComponents: .date)
                    }
                    if segment == .all {
                        Picker(AppText.string("history.family", language: language), selection: familyBinding) {
                            ForEach(HistoryFamily.allCases, id: \.self) { family in
                                Text(AppText.string("history.family.\(family.rawValue)", language: language))
                                    .tag(family)
                            }
                        }
                        .accessibilityIdentifier("history.family")
                    }
                    if showsRegionPicker {
                        Picker(AppText.string("history.region", language: language), selection: regionBinding) {
                            Text(AppText.string("history.all", language: language)).tag(MobilityRegion?.none)
                            ForEach(MobilityRegion.allCases, id: \.self) { region in
                                Text(AppText.string("mobility.region.\(region.rawValue)", language: language))
                                    .tag(Optional(region))
                            }
                        }
                        .accessibilityIdentifier("history.region")
                    }
                    if showsMethodPicker {
                        Picker(AppText.string("history.method", language: language), selection: methodBinding) {
                            Text(AppText.string("history.all", language: language)).tag(HistoryMethod?.none)
                            Text(AppText.string("history.method.manual", language: language))
                                .tag(Optional(HistoryMethod.manual))
                            Text(AppText.string("history.method.video", language: language))
                                .tag(Optional(HistoryMethod.video))
                        }
                        .accessibilityIdentifier("history.method")
                    }
                }
                .listRowBackground(theme.surfaceContainerLow)

                if segment == .all || segment == .jumps {
                    Section(AppText.string("history.category.jumps", language: language)) {
                        Picker(AppText.string("history.protocol", language: language), selection: $selectedProtocol) {
                            Text(AppText.string("history.all", language: language)).tag(SavedProtocol?.none)
                            ForEach(SavedProtocol.allCases, id: \.self) { p in
                                Text(AppText.string(p.titleKey, language: language)).tag(Optional(p))
                            }
                        }
                    }
                    .listRowBackground(theme.surfaceContainerLow)
                }

                if segment == .all || segment == .encoder {
                    Section(AppText.string("encoder.title", language: language)) {
                        Picker(AppText.string("encoder.exercise", language: language), selection: $selectedExercise) {
                            Text(AppText.string("history.all", language: language)).tag(EncoderExercise?.none)
                            ForEach(EncoderExercise.allCases, id: \.self) { ex in
                                Text(encoderExerciseName(ex, language: language)).tag(Optional(ex))
                            }
                        }
                    }
                    .listRowBackground(theme.surfaceContainerLow)
                }

                Section {
                    Button(role: .destructive) {
                        onReset()
                        dismiss()
                    } label: {
                        Text(AppText.string("history.resetFilters", language: language))
                    }
                    .disabled(!hasActiveFilters)
                }
                .listRowBackground(theme.surfaceContainerLow)
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .tint(theme.primary)
            .navigationTitle(AppText.string("history.filters", language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                }
            }
        }
    }
}

/// Mobility tab screen: titled list hosted in its own navigation stack.
struct MobilityScreen: View {
    @ObservedObject var state: AppState
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        NavigationStack {
            MobilityHistoryListView(state: state, fixedOwnerID: nil)
                .background(theme.background.ignoresSafeArea())
                .navigationTitle(AppText.string("mobility.title", language: state.preferences.language))
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}
#endif
