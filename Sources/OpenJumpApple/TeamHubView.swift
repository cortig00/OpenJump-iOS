#if os(iOS)
import OpenJumpCore
import SwiftUI

/// Coach-mode Team Hub: push-based NavigationStack with an active testing
/// banner, 3-metric summary card, quick-add toolbar menu, four tool cards,
/// experience mode switcher (with confirmation when testing is active), and
/// recent team activity across all 5 modalities.
struct TeamHubView: View {
    @ObservedObject var state: AppState
    var openHistory: (() -> Void)? = nil

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private enum TeamRoute: Hashable {
        case athletes
        case groups
        case groupDetail(UUID)
        case testingSessions
        case testingDetail(UUID)
        case comparison(groupID: UUID?)
        case athleteDetail(UUID)
        case athleteHistory(UUID)
        case groupHistory(UUID)
    }

    private enum TeamModal: Identifiable {
        case createAthlete
        case createGroup
        case createTesting(AthleteGroup)
        case jump(SavedMeasurement)

        var id: String {
            switch self {
            case .createAthlete: return "createAthlete"
            case .createGroup: return "createGroup"
            case .createTesting(let group): return "createTesting-\(group.id.uuidString)"
            case .jump(let m): return "jump-\(m.id.uuidString)"
            }
        }
    }

    private struct RecentItem: Identifiable {
        enum Target {
            case jump(SavedMeasurement)
            case encoder(SavedEncoderSession)
            case angle(SavedAngleAnalysis)
            case mobility(SavedMobilityEvaluation)
            case fvp(SavedFvpAssessment)
        }
        let id: String
        let date: Date
        let icon: String
        let category: String
        let title: String
        let subtitle: String
        let valueText: String
        let target: Target
    }

    @State private var navPath: [TeamRoute] = []
    @State private var activeModal: TeamModal?
    @State private var selectedEncoder: SavedEncoderSession?
    @State private var selectedAngle: SavedAngleAnalysis?
    @State private var selectedMobility: SavedMobilityEvaluation?
    @State private var selectedFvp: SavedFvpAssessment?
    @State private var activeGroups: [AthleteGroupSummary] = []
    @State private var activeTestingSummaries: [TestingSessionSummary] = []
    @State private var mobilityHistory: [SavedMobilityEvaluation] = []
    @State private var recent: [RecentItem] = []
    @State private var groupCount: Int?
    @State private var recentLoaded = false
    @State private var loadGeneration = 0
    @State private var confirmSwitchToPersonal = false
    @State private var choosingTestingGroup = false

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var units: UnitProfile { state.preferences.units }
    private var activeAthletesCount: Int {
        state.athletes.filter { $0.archivedAt == nil }.count
    }
    private var readyTestingGroups: [AthleteGroupSummary] {
        activeGroups.filter { $0.activeMemberCount > 0 }
    }
    private var refreshKey: String {
        let athleteFingerprint = state.athletes.map {
            "\($0.id.uuidString):\($0.name):\($0.archivedAt?.timeIntervalSince1970 ?? 0):\($0.avatarKey ?? "")"
        }.joined(separator: "|")
        return "\(state.historyRevision)|\(state.preferences.language.rawValue)|\(state.preferences.units.shortLength.rawValue)|\(state.preferences.units.horizontalDistance.rawValue)|\(state.preferences.units.mass.rawValue)|\(state.preferences.units.speed.rawValue)|\(athleteFingerprint)"
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    if activeAthletesCount == 0 {
                        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                            HStack(spacing: OpenJumpSpacing.sm) {
                                Image(systemName: "info.circle")
                                    .foregroundStyle(theme.primary)
                                Text(AppText.string("team.emptyRoster", language: language))
                                    .font(.footnote)
                                    .foregroundStyle(theme.onSurfaceVariant)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .accessibilityIdentifier("team.emptyRoster")
                    }
                    if let activeSummary = activeTestingSummaries.first {
                        activeTestingBanner(activeSummary)
                    }
                    summaryCard
                    toolsSection
                    recentSection
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.top, OpenJumpSpacing.sm)
                .padding(.bottom, OpenJumpSpacing.xl)
                .frame(maxWidth: horizontalSizeClass == .regular ? 920 : 680)
                .frame(maxWidth: .infinity)
                .foregroundStyle(theme.onSurface)
            }
            .background(theme.background.ignoresSafeArea())
            .openJumpEnsureTabBarVisible(
                when: navPath.isEmpty
                    && selectedEncoder == nil
                    && selectedAngle == nil
                    && selectedMobility == nil
                    && selectedFvp == nil
            )
            .openJumpNavigationBar(title: AppText.string("tab.team", language: language))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    OpenJumpBrandBadge(size: 32, iconSize: 19)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    quickAddMenu
                    experienceModeMenu
                }
            }
            .navigationDestination(for: TeamRoute.self) { route in
                destinationView(for: route)
            }
            .encoderDestination($selectedEncoder, state: state)
            .angleDestination($selectedAngle, state: state) {
                Task { await reload() }
            }
            .mobilityDestination($selectedMobility, history: mobilityHistory, state: state) {
                Task { await reload() }
            }
            .fvpDestination($selectedFvp, state: state) {
                Task { await reload() }
            }
        }
        .task(id: refreshKey) { await reload() }
        .onAppear { consumeOpenTestingSession() }
        .onChange(of: state.openTestingSessionInTeamID) { _ in consumeOpenTestingSession() }
        .onChange(of: state.tabRetapToken) { _ in navPath = [] }
        .onChange(of: state.jumpTabRequested) { requested in
            if requested {
                activeModal = nil
            }
        }
        .sheet(item: $activeModal, onDismiss: { Task { await reload() } }) { modal in
            modalContent(modal)
        }
        .confirmationDialog(
            AppText.string("groups.title", language: language),
            isPresented: $choosingTestingGroup,
            titleVisibility: .visible
        ) {
            ForEach(readyTestingGroups) { summary in
                Button(summary.group.name) {
                    activeModal = .createTesting(summary.group)
                }
            }
        }
        .alert(
            AppText.string("team.switchPersonal.confirmTitle", language: language),
            isPresented: $confirmSwitchToPersonal
        ) {
            Button(AppText.string("settings.experienceMode.personal", language: language)) {
                state.clearActiveTestingSession()
                state.preferences.experienceMode = .personal
            }
            Button(AppText.string("common.cancel", language: language), role: .cancel) {}
        } message: {
            Text(AppText.string("team.switchPersonal.confirmBody", language: language))
        }
    }

    private func consumeOpenTestingSession() {
        guard let sessionID = state.openTestingSessionInTeamID else { return }
        state.openTestingSessionInTeamID = nil
        activeModal = nil
        navPath = [.testingSessions, .testingDetail(sessionID)]
    }

    // MARK: - Navigation destinations

    @ViewBuilder
    private func destinationView(for route: TeamRoute) -> some View {
        switch route {
        case .athletes:
            ProfilesView(
                state: state,
                embeddedInNavigationStack: false,
                onSelectAthlete: { athlete in navPath.append(.athleteDetail(athlete.id)) }
            )
        case .groups:
            GroupsView(
                state: state,
                embeddedInNavigationStack: false,
                onOpenGroup: { group in navPath.append(.groupDetail(group.id)) },
                onStartTesting: { group in activeModal = .createTesting(group) }
            )
        case .groupDetail(let groupID):
            GroupDetailView(
                state: state,
                groupID: groupID,
                onStartTesting: { group in activeModal = .createTesting(group) },
                onCompareGroup: { gid in navPath.append(.comparison(groupID: gid)) },
                onOpenHistory: { gid in navPath.append(.groupHistory(gid)) },
                onOpenAthlete: { athlete in navPath.append(.athleteDetail(athlete.id)) },
                onOpenTestingSession: { sid in navPath.append(.testingDetail(sid)) }
            )
        case .testingSessions:
            TestingSessionsView(
                state: state,
                activeGroups: activeGroups,
                embeddedInNavigationStack: false,
                onStart: { selection in
                    if let selection {
                        if selection.activeMemberCount > 0 {
                            activeModal = .createTesting(selection.group)
                        } else {
                            navPath.append(.groupDetail(selection.group.id))
                        }
                    } else {
                        activeModal = .createGroup
                    }
                },
                onOpenSession: { session in
                    navPath.append(.testingDetail(session.id))
                }
            )
        case .testingDetail(let sessionID):
            TestingSessionDetailView(
                state: state,
                sessionID: sessionID,
                embeddedInNavigationStack: false,
                onChanged: { Task { await reload() } }
            )
        case .comparison(let groupID):
            ComparisonView(
                state: state,
                initialGroupID: groupID,
                embeddedInNavigationStack: false
            )
        case .athleteDetail(let athleteID):
            if let athlete = state.athletes.first(where: { $0.id == athleteID }) {
                AthleteDetailPushedView(
                    state: state,
                    athlete: athlete,
                    onOpenHistory: { navPath.append(.athleteHistory(athlete.id)) }
                )
            } else {
                OpenJumpEmptyState(
                    title: AppText.string("profiles.empty", language: language),
                    systemImage: "person.crop.circle"
                )
            }
        case .athleteHistory(let athleteID):
            HistorySegmentedView(state: state, fixedOwnerID: athleteID, embeddedInNavigationStack: false)
        case .groupHistory(let groupID):
            HistorySegmentedView(state: state, initialGroupID: groupID, embeddedInNavigationStack: false)
        }
    }

    // MARK: - Active Testing Banner

    private func activeTestingBanner(_ summary: TestingSessionSummary) -> some View {
        Button {
            navPath.append(.testingDetail(summary.session.id))
        } label: {
            OpenJumpCard(surface: .container, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.xl) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    HStack(spacing: OpenJumpSpacing.sm) {
                        OpenJumpIconBadge(systemImage: "checklist", size: 36, iconSize: 18, emphasized: true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AppText.string("team.activeTesting.badge", language: language))
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(theme.primary)
                            Text(verbatim: "\(summary.session.groupNameSnapshot) · \(AppText.string(summary.session.protocolKey.titleKey, language: language))")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(theme.onSurface)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(AppText.string("team.activeTesting.resume", language: language))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(theme.onPrimary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 32)
                            .background(theme.primary, in: Capsule())
                    }
                    ProgressView(value: summary.completionFraction)
                        .tint(theme.primary)
                    Text(
                        String(
                            format: AppText.string("testing.progress", language: language),
                            locale: locale,
                            summary.finishedParticipantCount,
                            summary.participantCount
                        )
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.onSurfaceVariant)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.xl, style: .continuous)
                    .stroke(theme.primary.opacity(0.35), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("team.activeTestingBanner")
    }

    // MARK: - Summary

    private var summaryCard: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.xl) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                Text(AppText.string("team.summary", language: language))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
                    summaryMetric(
                        value: "\(activeAthletesCount)",
                        labelKey: "team.summary.athletes",
                        identifier: "team.summary.athletes",
                        action: { navPath.append(.athletes) }
                    )
                    Divider().frame(height: 44)
                    summaryMetric(
                        value: groupCount.map(String.init) ?? "—",
                        labelKey: "team.summary.groups",
                        identifier: "team.summary.groups",
                        action: { navPath.append(.groups) }
                    )
                    Divider().frame(height: 44)
                    summaryMetric(
                        value: "\(activeTestingSummaries.count)",
                        labelKey: "team.summary.activeSessions",
                        identifier: "team.summary.sessions",
                        action: { navPath.append(.testingSessions) }
                    )
                }
            }
        }
        .accessibilityIdentifier("team.summary")
    }

    private func summaryMetric(
        value: String,
        labelKey: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: value)
                    .font(.title2.bold().monospacedDigit())
                    .foregroundStyle(theme.onSurface)
                Text(AppText.string(labelKey, language: language))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(value), \(AppText.string(labelKey, language: language))")
        .accessibilityHint(AppText.string("team.summary.openHint", language: language))
        .accessibilityIdentifier(identifier)
    }

    // MARK: - Tools

    private var toolsSection: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(AppText.string("team.tools", language: language))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: OpenJumpSpacing.sm),
                          GridItem(.flexible(), spacing: OpenJumpSpacing.sm)],
                spacing: OpenJumpSpacing.sm
            ) {
                toolCard(
                    icon: "person.2",
                    titleKey: "team.tool.athletes",
                    descriptionKey: "team.tool.athletes.description",
                    identifier: "team.tool.athletes"
                ) { navPath.append(.athletes) }
                toolCard(
                    icon: "person.3",
                    titleKey: "groups.title",
                    descriptionKey: "team.tool.groups.description",
                    identifier: "team.tool.groups"
                ) { navPath.append(.groups) }
                toolCard(
                    icon: "checklist",
                    titleKey: "testing.title",
                    descriptionKey: "team.tool.testing.description",
                    identifier: "team.tool.testing"
                ) { navPath.append(.testingSessions) }
                toolCard(
                    icon: "chart.bar.xaxis",
                    titleKey: "comparison.title",
                    descriptionKey: "team.tool.comparison.description",
                    identifier: "team.tool.comparison"
                ) { navPath.append(.comparison(groupID: nil)) }
            }
        }
    }

    private func toolCard(
        icon: String,
        titleKey: String,
        descriptionKey: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                HStack {
                    OpenJumpIconBadge(systemImage: icon, size: 36, iconSize: 19)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.onSurfaceVariant.opacity(0.6))
                        .accessibilityHidden(true)
                }
                Text(AppText.string(titleKey, language: language))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(theme.onSurface)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(AppText.string(descriptionKey, language: language))
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
            .padding(OpenJumpSpacing.md)
            .background(
                theme.surfaceContainerLow,
                in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    .stroke(theme.outlineVariant.opacity(0.35), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(AppText.string(titleKey, language: language)), \(AppText.string(descriptionKey, language: language))")
        .accessibilityIdentifier(identifier)
    }

    // MARK: - Recent team activity (all 5 modalities)

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            HStack {
                Text(AppText.string("team.recent.title", language: language))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let openHistory, !recent.isEmpty {
                    Button(action: openHistory) {
                        Text(AppText.string("home.recent.viewAll", language: language))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("team.recent.viewAll")
                }
            }
            if !recentLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .accessibilityIdentifier("team.recent.loading")
            } else if recent.isEmpty {
                Text(AppText.string("team.recent.empty", language: language))
                    .font(.subheadline)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(OpenJumpSpacing.md)
                    .background(
                        theme.surfaceContainerLow,
                        in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    )
                    .accessibilityIdentifier("team.recent.empty")
            } else {
                VStack(spacing: OpenJumpSpacing.sm) {
                    ForEach(recent) { item in
                        Button {
                            openRecentItem(item)
                        } label: {
                            HStack(spacing: OpenJumpSpacing.md) {
                                OpenJumpIconBadge(systemImage: item.icon, size: 38, iconSize: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: item.category)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(theme.onSurfaceVariant)
                                        .lineLimit(1)
                                    Text(verbatim: item.title)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(theme.onSurface)
                                        .lineLimit(1)
                                    Text(verbatim: item.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(theme.onSurfaceVariant)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                Text(verbatim: item.valueText)
                                    .font(.subheadline.bold().monospacedDigit())
                                    .foregroundStyle(theme.primary)
                                    .lineLimit(1)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(theme.onSurfaceVariant.opacity(0.6))
                            }
                            .padding(OpenJumpSpacing.md)
                            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                            .background(
                                theme.surfaceContainerLow,
                                in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(item.category), \(item.title), \(item.subtitle), \(item.valueText)")
                        .accessibilityIdentifier("team.recent.\(item.id)")
                    }
                }
            }
        }
    }

    private func openRecentItem(_ item: RecentItem) {
        switch item.target {
        case .jump(let m): activeModal = .jump(m)
        case .encoder(let s): selectedEncoder = s
        case .angle(let a): selectedAngle = a
        case .mobility(let e):
            Task {
                if let store = state.store {
                    mobilityHistory = (try? await store.mobilityEvaluations(limit: 100)) ?? [e]
                } else {
                    mobilityHistory = [e]
                }
                selectedMobility = e
            }
        case .fvp(let f): selectedFvp = f
        }
    }

    // MARK: - Toolbar menus

    private var quickAddMenu: some View {
        Menu {
            Button {
                activeModal = .createAthlete
            } label: {
                Label(AppText.string("profiles.add", language: language), systemImage: "person.badge.plus")
            }
            Button {
                activeModal = .createGroup
            } label: {
                Label(AppText.string("groups.new", language: language), systemImage: "person.3.fill")
            }
            if !readyTestingGroups.isEmpty {
                Button {
                    if readyTestingGroups.count == 1, let first = readyTestingGroups.first {
                        activeModal = .createTesting(first.group)
                    } else {
                        choosingTestingGroup = true
                    }
                } label: {
                    Label(AppText.string("testing.newSession", language: language), systemImage: "checklist")
                }
            }
        } label: {
            Image(systemName: "plus")
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(AppText.string("profiles.add", language: language))
        .accessibilityIdentifier("team.quickAdd")
    }

    private var experienceModeMenu: some View {
        Menu {
            ForEach(ExperienceMode.allCases, id: \.self) { mode in
                Button {
                    if state.preferences.experienceMode != mode {
                        if mode == .personal && !activeTestingSummaries.isEmpty {
                            confirmSwitchToPersonal = true
                        } else {
                            state.preferences.experienceMode = mode
                        }
                    }
                } label: {
                    if state.preferences.experienceMode == mode {
                        Label(AppText.string("settings.experienceMode.\(mode.rawValue)", language: language), systemImage: "checkmark")
                    } else {
                        Text(AppText.string("settings.experienceMode.\(mode.rawValue)", language: language))
                    }
                }
                .accessibilityIdentifier("team.mode.\(mode.rawValue)")
            }
        } label: {
            Image(systemName: "person.2.circle")
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(AppText.string("team.mode", language: language))
        .accessibilityValue(AppText.string(
            "settings.experienceMode.\(state.preferences.experienceMode.rawValue)", language: language
        ))
        .accessibilityIdentifier("team.mode")
    }

    // MARK: - Modal sheets (creation & result details)

    @ViewBuilder
    private func modalContent(_ modal: TeamModal) -> some View {
        switch modal {
        case .createAthlete:
            AthleteEditor(state: state, athlete: nil, autoSelectOnCreate: activeAthletesCount == 0) {
                Task { try? await state.refresh(); await reload() }
            }
        case .createGroup:
            GroupEditorView(state: state, group: nil) {
                Task { await reload() }
            }
        case .createTesting(let group):
            TestingSessionCreatorView(state: state, group: group) { session in
                Task { await reload() }
                navPath.append(.testingDetail(session.id))
            }
        case .jump(let measurement):
            NavigationStack {
                MeasurementDetailView(
                    state: state,
                    initial: measurement,
                    onClose: { activeModal = nil }
                )
            }
        }
    }

    // MARK: - Loading

    private func reload() async {
        loadGeneration += 1
        let request = loadGeneration
        guard let store = state.store else {
            activeGroups = []
            activeTestingSummaries = []
            recent = []
            groupCount = nil
            recentLoaded = true
            return
        }
        async let groupsTask = store.groupsWithActiveMemberCount(includeArchived: false)
        async let activeTestingTask = store.testingSessionSummaries(activeOnly: true)
        async let jumpsTask = store.history(limit: 5)
        async let encoderTask = store.encoderSessions(limit: 5, includeTraces: false)
        async let anglesTask = store.angleAnalyses(limit: 5)
        async let mobilityTask = store.mobilityEvaluations(limit: 5)
        async let fvpTask = store.fvpAssessments(limit: 5)

        let loadedGroups = try? await groupsTask
        let loadedTesting = (try? await activeTestingTask) ?? []
        let page = try? await jumpsTask
        let sessions = try? await encoderTask
        let angles = (try? await anglesTask) ?? []
        let evaluations = (try? await mobilityTask) ?? []
        let fvpList = (try? await fvpTask) ?? []
        let templates = angles.isEmpty ? [] : ((try? await store.angleTemplates(includeArchived: true)) ?? [])

        let namesByID = Dictionary(uniqueKeysWithValues: state.athletes.map { ($0.id, $0.name) })
        let dateFmt = Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)
        func subtitle(_ date: Date, _ ownerID: UUID?) -> String {
            let dateText = date.formatted(dateFmt)
            let athleteName = ownerID.flatMap { namesByID[$0] } ?? ""
            return athleteName.isEmpty ? dateText : "\(athleteName) · \(dateText)"
        }

        var items: [RecentItem] = []
        if let page {
            for m in page.items {
                let primary = ProtocolPresentation.primaryMetric(in: m.metrics, protocolKey: m.protocolKey)
                let valueText = primary.map { formattedMetric($0, units: units, locale: locale) } ?? "—"
                items.append(RecentItem(
                    id: "jump-\(m.id.uuidString)",
                    date: m.recordedAt,
                    icon: "figure.run",
                    category: AppText.string("home.jumps.title", language: language),
                    title: AppText.string(m.protocolKey.titleKey, language: language),
                    subtitle: subtitle(m.recordedAt, m.ownerID),
                    valueText: valueText,
                    target: .jump(m)
                ))
            }
        }
        if let sessions {
            for s in sessions {
                let valueText = s.bestMcv.map { EncoderParse.formatSpeed($0, units: units, locale: locale) } ?? "—"
                let loadText = EncoderParse.formatLoad(s.loadKg, units: units, locale: locale)
                items.append(RecentItem(
                    id: "enc-\(s.id.uuidString)",
                    date: s.recordedAt,
                    icon: "speedometer",
                    category: AppText.string("home.strength.title", language: language),
                    title: "\(encoderExerciseName(s.exercise, language: language)) · \(loadText)",
                    subtitle: subtitle(s.recordedAt, s.ownerID),
                    valueText: valueText,
                    target: .encoder(s)
                ))
            }
        }
        for analysis in angles {
            items.append(RecentItem(
                id: "ang-\(analysis.id.uuidString)",
                date: analysis.createdAt,
                icon: "angle",
                category: AppText.string("angles.title", language: language),
                title: resolvedAngleTitle(for: analysis, templates: templates, language: language),
                subtitle: subtitle(analysis.createdAt, analysis.ownerID),
                valueText: analysis.angleValue(locale: locale),
                target: .angle(analysis)
            ))
        }
        for evaluation in evaluations {
            items.append(RecentItem(
                id: "mob-\(evaluation.id.uuidString)",
                date: evaluation.createdAt,
                icon: "figure.flexibility",
                category: AppText.string("mobility.title", language: language),
                title: AppText.string("history.unit.tests", language: language),
                subtitle: subtitle(evaluation.createdAt, evaluation.ownerID),
                valueText: "\(evaluation.readings.count)",
                target: .mobility(evaluation)
            ))
        }
        for assessment in fvpList {
            items.append(RecentItem(
                id: "fvp-\(assessment.id.uuidString)",
                date: assessment.recordedAt,
                icon: "function",
                category: AppText.string("fvp.title", language: language),
                title: AppText.string("protocol." + assessment.fvpProtocol.rawValue, language: language),
                subtitle: subtitle(assessment.recordedAt, assessment.ownerID),
                valueText: assessment.pmaxW.map { formattedMetricParts(value: $0, unit: "W", locale: locale).combined } ?? "—",
                target: .fvp(assessment)
            ))
        }
        guard !Task.isCancelled, request == loadGeneration else { return }
        activeGroups = loadedGroups ?? []
        activeTestingSummaries = loadedTesting
        groupCount = loadedGroups.map(\.count)
        recent = Array(items.sorted { $0.date > $1.date }.prefix(5))
        recentLoaded = true
    }
}
#endif
