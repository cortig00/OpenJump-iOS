#if os(iOS)
import SwiftUI
import OpenJumpCore

struct HomeView: View {
    @ObservedObject var state: AppState
    let openHistory: () -> Void
    let openTeam: () -> Void

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private enum HomeFlow: String, Identifiable {
        case jumps, demoCMJ, encoder, demoEncoderSquat, demoEncoderPullUp, mobility, videoAnalysis, fvp
        var id: String { rawValue }
    }
    private enum HomeRecentScope: String {
        case activeAthlete, all
    }

    @State private var activeFlow: HomeFlow?
    @State private var activeFlowToken = UUID()
    @State private var showHomeDemo = false
    @State private var hasAnyActivity = false
    @State private var showAthletePicker = false
    @State private var recentScope: HomeRecentScope = .activeAthlete
    @State private var recentItems: [HomeRecentItem] = []
    @State private var selectedRecentJump: SavedMeasurement?
    @State private var showRecentJumpDetail = false
    @State private var selectedAngle: SavedAngleAnalysis?
    @State private var selectedMobility: SavedMobilityEvaluation?
    @State private var selectedFvp: SavedFvpAssessment?
    @State private var mobilityHistory: [SavedMobilityEvaluation] = []
    @State private var recentGeneration = 0
    @State private var selectedRecentEncoder: SavedEncoderSession?

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var isCoachMode: Bool { state.preferences.experienceMode == .coach }
    private var activeAthletes: [Athlete] { state.athletes.filter { $0.archivedAt == nil } }
    private var activeAthlete: Athlete? {
        guard let id = state.preferences.resolvedActiveAthleteID(in: state.athletes) else { return nil }
        return activeAthletes.first(where: { $0.id == id })
    }

    private var isShowingRecentDetail: Bool {
        showRecentJumpDetail
            || selectedRecentEncoder != nil
            || selectedAngle != nil
            || selectedMobility != nil
            || selectedFvp != nil
    }

    private var homeNavigationStack: some View {
        NavigationStack {
            homeScroll
                .openJumpEnsureTabBarVisible(when: !isShowingRecentDetail)
                .openJumpNavigationBar(title: "")
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        HStack(spacing: OpenJumpSpacing.sm) {
                            OpenJumpBrandBadge(size: 28, iconSize: 16)
                            Text(verbatim: "OpenJump")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        OpenJumpAthleteChip(
                            athlete: activeAthlete,
                            fallbackLabel: AppText.string("home.athletePicker.title", language: language)
                        ) {
                            showAthletePicker = true
                        }
                        .accessibilityIdentifier("home.athleteChip")
                    }
                }
                .navigationDestination(isPresented: $showRecentJumpDetail) {
                    if let measurement = selectedRecentJump {
                        MeasurementDetailView(state: state, initial: measurement)
                            .id(measurement.id)
                    }
                }
                .encoderDestination($selectedRecentEncoder, state: state)
                .angleDestination($selectedAngle, state: state)
                .mobilityDestination($selectedMobility, history: mobilityHistory, state: state)
                .fvpDestination($selectedFvp, state: state)
        }
    }

    var body: some View {
        Group {
            if let activeFlow {
                flowContent(activeFlow)
                    .id(activeFlowToken)
                    .background(theme.background.ignoresSafeArea())
            } else {
                homeNavigationStack
            }
        }
        .background(theme.background.ignoresSafeArea())
        .onAppear {
            consumeOpenJumpsRequest()
            consumePendingDemoRequest()
        }
        .onChange(of: state.openJumpsRequested) { _ in
            consumeOpenJumpsRequest()
        }
        .onChange(of: state.pendingDemoRequest) { _ in
            consumePendingDemoRequest()
        }
        .onChange(of: state.returnToHomeToken) { _ in
            activeFlow = nil
            resetOverlays()
        }
        .onChange(of: showRecentJumpDetail) { presented in
            if !presented {
                selectedRecentJump = nil
                Task { await loadRecent() }
            }
        }
    }

    /// Exercise hubs open in-place on the Home tab so the bottom tab bar stays
    /// visible during exercise selection and the flow keeps its own stack.
    private func openFlow(_ flow: HomeFlow) {
        activeFlowToken = UUID()
        activeFlow = flow
    }

    @ViewBuilder
    private func flowContent(_ flow: HomeFlow) -> some View {
        switch flow {
        case .jumps:
            JumpHomeView(
                state: state,
                openProfiles: { activeFlow = nil; openTeam() },
                openHistory: { activeFlow = nil; openHistory() },
                onClose: { activeFlow = nil },
                autoStartDemoCMJ: false
            )
        case .demoCMJ:
            JumpHomeView(
                state: state,
                openProfiles: { activeFlow = nil; openTeam() },
                openHistory: { activeFlow = nil; openHistory() },
                onClose: { activeFlow = nil },
                autoStartDemoCMJ: true
            )
        case .encoder:
            EncoderFlowView(state: state, onClose: { activeFlow = nil }, openTeam: { activeFlow = nil; openTeam() })
        case .demoEncoderSquat:
            EncoderFlowView(state: state, onClose: { activeFlow = nil }, autoStartDemo: .squat, openTeam: { activeFlow = nil; openTeam() })
        case .demoEncoderPullUp:
            EncoderFlowView(state: state, onClose: { activeFlow = nil }, autoStartDemo: .pullUp, openTeam: { activeFlow = nil; openTeam() })
        case .mobility:
            MobilityHubView(state: state, onClose: { activeFlow = nil }, openTeam: { activeFlow = nil; openTeam() })
        case .videoAnalysis:
            AnglesEditorView(state: state, launchMode: .videoAnalysis, onClose: { activeFlow = nil }, openTeam: { activeFlow = nil; openTeam() })
        case .fvp:
            FvpFlowView(state: state, onClose: { activeFlow = nil }, openTeam: { activeFlow = nil; openTeam() })
        }
    }

    private var refreshKey: String {
        let athleteKey = state.preferences.selectedAthleteID?.uuidString ?? "none"
        let unitKey = [
            state.preferences.units.shortLength.rawValue,
            state.preferences.units.horizontalDistance.rawValue,
            state.preferences.units.encoderDisplacement.rawValue,
            state.preferences.units.mass.rawValue,
            state.preferences.units.speed.rawValue,
        ].joined(separator: ",")
        return "\(state.historyRevision)|\(state.preferences.language.rawValue)|\(state.preferences.experienceMode.rawValue)|\(athleteKey)|\(recentScope.rawValue)|\(unitKey)|\(state.athletes.map(\.name).joined(separator: ","))"
    }

    private var homeScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                if let testingSessionID = state.activeTestingSessionID {
                    activeTestingBanner(sessionID: testingSessionID)
                }

                if let feedback = state.personalRecordFeedback,
                   feedback.ownerID == activeAthlete?.id {
                    PersonalRecordFeedbackBanner(
                        feedback: feedback,
                        athleteName: activeAthlete?.name,
                        language: language,
                        units: state.preferences.units,
                        locale: locale,
                        onAnnounce: { state.announcePersonalRecordIfNeeded(feedback, announcement: $0) },
                        onDismiss: { state.dismissPersonalRecordFeedback() }
                    )
                }

                if !hasAnyActivity {
                    introHeader
                }

                analysisEntriesCard

                if showHomeDemo { demoJumpCard }

                if !recentItems.isEmpty || (isCoachMode && activeAthletes.count > 1 && hasAnyActivity) {
                    recentActivitySection
                }

                advancedEvaluationsSection
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.top, OpenJumpSpacing.sm)
            .padding(.bottom, OpenJumpSpacing.xl)
            .frame(maxWidth: horizontalSizeClass == .regular ? 920 : 680)
            .frame(maxWidth: .infinity)
            .foregroundStyle(theme.onSurface)
        }
        .background(theme.background.ignoresSafeArea())
        .task(id: refreshKey) { await loadRecent() }
        .sheet(isPresented: $showAthletePicker) {
            AthleteQuickPickerSheet(
                state: state,
                onOpenTeam: {
                    showAthletePicker = false
                    openTeam()
                }
            )
        }
    }

    // MARK: - Active Testing Banner

    private func activeTestingBanner(sessionID: UUID) -> some View {
        let context = state.activeTestingContext
        return OpenJumpCard(surface: .container, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    Image(systemName: "checklist.checked")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(theme.onPrimary)
                        .frame(width: 30, height: 30)
                        .background(theme.primary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(AppText.string("home.testing.activeBadge", language: language).uppercased())
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(theme.primary)
                        Text(verbatim: context.map { "\($0.session.groupNameSnapshot) · \($0.session.protocolKey.rawValue)" } ?? AppText.string("home.testing.activeFallback", language: language))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(theme.onSurface)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if let context {
                        Text(verbatim: "\(context.completedParticipants)/\(context.totalParticipants)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(theme.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(theme.primary.opacity(0.14), in: Capsule())
                    }
                }

                if let context {
                    let athleteName = state.athletes.first(where: { $0.id == context.participant.participant.athleteID })?.name ?? "—"
                    Text(String(
                        format: AppText.string("home.testing.nextFormat", language: language),
                        athleteName,
                        context.nextAttemptNumber,
                        context.participant.targetAttempts
                    ))
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .lineLimit(1)
                }

                HStack(spacing: OpenJumpSpacing.sm) {
                    Button {
                        openFlow(.jumps)
                    } label: {
                        Label(AppText.string("home.testing.resume", language: language), systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.onPrimary)
                            .padding(.horizontal, OpenJumpSpacing.md)
                            .frame(minHeight: 36)
                            .background(theme.primary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.testing.resume")

                    Button {
                        state.openTestingSessionInTeamID = sessionID
                    } label: {
                        Text(AppText.string("home.testing.inspect", language: language))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .padding(.horizontal, OpenJumpSpacing.md)
                            .frame(minHeight: 36)
                            .background(theme.surface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.testing.inspect")
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
                .stroke(theme.primary.opacity(0.32), lineWidth: 1)
        )
        .accessibilityIdentifier("home.testingBanner")
    }

    // MARK: - Intro Header (first-run only)

    private var introHeader: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
            Text(AppText.string("home.question", language: language))
                .font(.title2.bold())
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
            Text(AppText.string("home.intro", language: language))
                .font(.subheadline)
                .foregroundStyle(theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Primary Full-Width Vertical Module List

    private var analysisEntriesCard: some View {
        OpenJumpCard(surface: .low, padding: 0, cornerRadius: OpenJumpRadius.lg) {
            VStack(spacing: 0) {
                OpenJumpActionRow(
                    title: AppText.string("home.jumps.title", language: language),
                    subtitle: AppText.string("home.jumps.body", language: language),
                    systemImage: "figure.run",
                    action: { openFlow(.jumps) }
                )
                .accessibilityIdentifier("home.entry.jumps")

                Divider()
                    .padding(.leading, 74)
                    .overlay(theme.outlineVariant.opacity(0.35))

                OpenJumpActionRow(
                    title: AppText.string("home.strength.title", language: language),
                    subtitle: AppText.string("home.strength.body", language: language),
                    systemImage: "speedometer",
                    action: { openFlow(.encoder) }
                )
                .accessibilityIdentifier("home.entry.encoder")

                Divider()
                    .padding(.leading, 74)
                    .overlay(theme.outlineVariant.opacity(0.35))

                OpenJumpActionRow(
                    title: AppText.string("home.mobility.title", language: language),
                    subtitle: AppText.string("home.bento.mobility.subtitle", language: language),
                    systemImage: "figure.flexibility",
                    action: { openFlow(.mobility) }
                )
                .accessibilityIdentifier("home.entry.mobility")

                Divider()
                    .padding(.leading, 74)
                    .overlay(theme.outlineVariant.opacity(0.35))

                OpenJumpActionRow(
                    title: AppText.string("home.videoAnalysis.title", language: language),
                    subtitle: AppText.string("home.bento.video.subtitle", language: language),
                    systemImage: "viewfinder",
                    action: { openFlow(.videoAnalysis) }
                )
                .accessibilityIdentifier("home.entry.videoAnalysis")
            }
        }
    }

    // MARK: - Demo Card

    private var demoJumpCard: some View {
        let isDark = colorScheme == .dark
        return HStack(spacing: OpenJumpSpacing.md) {
            JumpGuideFrame(protocolKey: .cmj, time: 2900)
                .frame(width: 204, height: 112)
                .offset(x: 18)
                .frame(width: 92, height: 112)
                .clipShape(RoundedRectangle(cornerRadius: OpenJumpRadius.md))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                Text(AppText.string("home.demo.title", language: language))
                    .font(.headline.bold())
                    .foregroundStyle(isDark ? .primary : theme.onPrimaryContainer)
                Text(AppText.string("home.demo.body", language: language))
                    .font(.subheadline)
                    .foregroundStyle(isDark ? theme.onSurfaceVariant : theme.onPrimaryContainer.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    openFlow(.demoCMJ)
                } label: {
                    Text(AppText.string("home.demo.cta", language: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onPrimary)
                        .padding(.horizontal, OpenJumpSpacing.lg)
                        .frame(minHeight: 44)
                        .background(theme.primary, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
                .accessibilityIdentifier("home.demo.cta")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(OpenJumpSpacing.lg)
        .background(
            isDark ? theme.primaryContainer.opacity(0.45) : theme.primaryContainer.opacity(0.42),
            in: RoundedRectangle(cornerRadius: OpenJumpRadius.xl, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OpenJumpRadius.xl, style: .continuous)
                .stroke(theme.primary.opacity(isDark ? 0.35 : 0.22), lineWidth: 1)
        )
    }

    // MARK: - Recent Activity

    private var recentActivitySection: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            HStack(spacing: OpenJumpSpacing.sm) {
                Text(AppText.string("home.recent.title", language: language))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)

                if isCoachMode && activeAthletes.count > 1 {
                    HStack(spacing: 2) {
                        scopePill(.activeAthlete, title: AppText.string("home.recent.scope.athlete", language: language))
                        scopePill(.all, title: AppText.string("home.recent.scope.all", language: language))
                    }
                    .padding(2)
                    .background(theme.surfaceContainer, in: Capsule())
                    .accessibilityIdentifier("home.recent.scope")
                }

                Spacer()
                Button {
                    openHistory()
                } label: {
                    Text(AppText.string("home.recent.viewAll", language: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.primary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.recent.viewAll")
            }

            if recentItems.isEmpty {
                OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.md) {
                    Text(AppText.string("home.recent.emptyAthlete", language: language))
                        .font(.subheadline)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            } else {
                VStack(spacing: OpenJumpSpacing.sm) {
                    ForEach(recentItems) { item in
                        Button {
                            switch item.target {
                            case .jump(let m):
                                selectedRecentJump = m
                                showRecentJumpDetail = true
                            case .encoder(let s):
                                selectedRecentEncoder = s
                            case .angle(let analysis):
                                selectedAngle = analysis
                            case .mobility(let evaluation):
                                Task {
                                    if let store = state.store {
                                        let loaded = (try? await store.mobilityEvaluations(limit: 100)) ?? [evaluation]
                                        mobilityHistory = loaded
                                    } else {
                                        mobilityHistory = [evaluation]
                                    }
                                    selectedMobility = evaluation
                                }
                            case .fvp(let assessment):
                                selectedFvp = assessment
                            }
                        } label: {
                            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.md) {
                                HStack(alignment: .center, spacing: OpenJumpSpacing.md) {
                                    if case .angle(let analysis) = item.target {
                                        AngleThumbnail(frame: analysis.frames.first)
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.category)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(theme.onSurfaceVariant)
                                        Text(item.title)
                                            .font(.headline.weight(.bold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(item.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(theme.onSurfaceVariant)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: OpenJumpSpacing.sm)
                                    Text(verbatim: item.valueText)
                                        .font(.title3.bold())
                                        .monospacedDigit()
                                        .foregroundStyle(theme.primary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func scopePill(_ scope: HomeRecentScope, title: String) -> some View {
        let selected = recentScope == scope
        return Button {
            recentScope = scope
        } label: {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(selected ? theme.onPrimary : theme.onSurfaceVariant)
                .padding(.horizontal, 10)
                .frame(minHeight: 26)
                .background(selected ? theme.primary : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - Discreet Advanced Evaluations Section

    private var advancedEvaluationsSection: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(AppText.string("home.advanced.title", language: language))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.onSurfaceVariant)
                .accessibilityAddTraits(.isHeader)

            OpenJumpCard(surface: .low, padding: 0, cornerRadius: OpenJumpRadius.lg) {
                OpenJumpActionRow(
                    title: AppText.string("fvp.title", language: language),
                    subtitle: AppText.string("fvp.entry.subtitle", language: language),
                    systemImage: "function",
                    action: { openFlow(.fvp) }
                )
                .accessibilityIdentifier("home.entry.fvp")
            }
        }
    }

    // MARK: - One-shot Requests

    private func consumeOpenJumpsRequest() {
        guard state.openJumpsRequested else { return }
        state.openJumpsRequested = false
        resetOverlays()
        openFlow(.jumps)
    }

    private func consumePendingDemoRequest() {
        guard let request = state.pendingDemoRequest else { return }
        state.pendingDemoRequest = nil
        resetOverlays()
        switch request {
        case .jumpCMJ: openFlow(.demoCMJ)
        case .encoderSquat: openFlow(.demoEncoderSquat)
        case .encoderPullUp: openFlow(.demoEncoderPullUp)
        }
    }

    private func resetOverlays() {
        showAthletePicker = false
        selectedRecentJump = nil
        showRecentJumpDetail = false
        selectedRecentEncoder = nil
        selectedAngle = nil
        selectedMobility = nil
        selectedFvp = nil
    }

    // MARK: - Recent Activity Loader

    private struct HomeRecentItem: ActivityEntry {
        enum Target {
            case jump(SavedMeasurement)
            case encoder(SavedEncoderSession)
            case angle(SavedAngleAnalysis)
            case mobility(SavedMobilityEvaluation)
            case fvp(SavedFvpAssessment)
        }
        let id: String
        let date: Date
        let category: String
        let title: String
        let subtitle: String
        let valueText: String
        let target: Target
    }

    private func loadRecent() async {
        recentGeneration += 1
        let request = recentGeneration
        guard let store = state.store else {
            showHomeDemo = false
            hasAnyActivity = false
            recentItems = []
            return
        }

        if let sid = state.activeTestingSessionID, state.activeTestingContext == nil {
            await state.refreshActiveTestingContext(sessionID: sid)
        }

        let currentAthleteID = activeAthlete?.id
        let filterOwnerID: UUID? = (isCoachMode && recentScope == .all) ? nil : currentAthleteID
        let namesByID = Dictionary(uniqueKeysWithValues: state.athletes.map { ($0.id, $0.name) })

        async let anyJumpsTask = try? store.history(limit: 1)
        async let anyEncTask = try? store.encoderSessions(limit: 1, includeTraces: false)
        async let anyAngTask = try? store.angleAnalyses(limit: 1)
        async let anyMobTask = try? store.mobilityEvaluations(limit: 1)
        async let anyFvpTask = try? store.fvpAssessments(limit: 1)

        async let pageTask = try? store.history(ownerID: filterOwnerID, limit: 5)
        async let encTask = try? store.encoderSessions(ownerID: filterOwnerID, limit: 5, includeTraces: false)
        async let angTask = try? store.angleAnalyses(ownerID: filterOwnerID, limit: 5)
        async let mobTask = try? store.mobilityEvaluations(ownerID: filterOwnerID, limit: 5)
        async let fvpTask = try? store.fvpAssessments(ownerID: filterOwnerID, limit: 5)

        let anyJumps = await anyJumpsTask
        let anyEnc = await anyEncTask
        let anyAng = await anyAngTask
        let anyMob = await anyMobTask
        let anyFvp = await anyFvpTask

        let page = await pageTask
        let sessions = await encTask
        let angles = (await angTask) ?? []
        let evaluations = (await mobTask) ?? []
        let fvps = (await fvpTask) ?? []

        var items: [HomeRecentItem] = []

        if let page {
            for m in page.items {
                let primary = ProtocolPresentation.primaryMetric(in: m.metrics, protocolKey: m.protocolKey)
                let valueText = primary.map { formattedMetric($0, units: state.preferences.units, locale: locale) } ?? "—"
                let athleteName = m.ownerID.flatMap { namesByID[$0] } ?? ""
                let dateText = m.recordedAt.formatted(.dateTime.day().month(.twoDigits).year().hour().minute().locale(locale))
                let subtitle = athleteName.isEmpty ? dateText : "\(athleteName) · \(dateText)"
                items.append(HomeRecentItem(
                    id: "jump-\(m.id.uuidString)",
                    date: m.recordedAt,
                    category: AppText.string("home.jumps.title", language: language),
                    title: AppText.string(m.protocolKey.titleKey, language: language),
                    subtitle: subtitle,
                    valueText: valueText,
                    target: .jump(m)
                ))
            }
        }

        if let sessions {
            for s in sessions {
                let valueText = s.bestMcv.map { EncoderParse.formatSpeed($0, units: state.preferences.units, locale: locale) } ?? "—"
                let athleteName = s.ownerID.flatMap { namesByID[$0] } ?? ""
                let dateText = s.recordedAt.formatted(.dateTime.day().month(.twoDigits).year().hour().minute().locale(locale))
                let subtitle = athleteName.isEmpty ? dateText : "\(athleteName) · \(dateText)"
                let loadText = EncoderParse.formatLoad(s.loadKg, units: state.preferences.units, locale: locale)
                let title = "\(encoderExerciseName(s.exercise, language: language)) · \(loadText)"
                items.append(HomeRecentItem(
                    id: "enc-\(s.id.uuidString)",
                    date: s.recordedAt,
                    category: AppText.string("home.strength.title", language: language),
                    title: title,
                    subtitle: subtitle,
                    valueText: valueText,
                    target: .encoder(s)
                ))
            }
        }

        func subtitle(_ date: Date, _ owner: UUID?) -> String {
            let time = date.formatted(.dateTime.day().month(.twoDigits).year().hour().minute().locale(locale))
            return owner.flatMap { namesByID[$0] }.map { "\($0) · \(time)" } ?? time
        }

        let templates = angles.isEmpty ? [] : (try? await store.angleTemplates(includeArchived: true)) ?? []
        for analysis in angles {
            items.append(HomeRecentItem(
                id: "ang-\(analysis.id.uuidString)", date: analysis.createdAt,
                category: AppText.string("angles.title", language: language),
                title: resolvedAngleTitle(for: analysis, templates: templates, language: language),
                subtitle: subtitle(analysis.createdAt, analysis.ownerID),
                valueText: analysis.angleValue(locale: locale),
                target: .angle(analysis)
            ))
        }
        for evaluation in evaluations {
            items.append(HomeRecentItem(
                id: "mob-\(evaluation.id.uuidString)", date: evaluation.createdAt,
                category: AppText.string("mobility.title", language: language),
                title: AppText.string("history.unit.tests", language: language),
                subtitle: subtitle(evaluation.createdAt, evaluation.ownerID),
                valueText: String(evaluation.readings.count),
                target: .mobility(evaluation)
            ))
        }
        for assessment in fvps {
            items.append(HomeRecentItem(
                id: "fvp-\(assessment.id.uuidString)", date: assessment.recordedAt,
                category: AppText.string("fvp.title", language: language),
                title: AppText.string("protocol." + assessment.fvpProtocol.rawValue, language: language),
                subtitle: subtitle(assessment.recordedAt, assessment.ownerID),
                valueText: assessment.pmaxW.map { formattedMetricParts(value: $0, unit: "W", locale: locale).combined } ?? "—",
                target: .fvp(assessment)
            ))
        }

        guard !Task.isCancelled, request == recentGeneration else { return }

        let hasJumps = anyJumps.map { !$0.items.isEmpty } ?? false
        let hasEnc = anyEnc.map { !$0.isEmpty } ?? false
        let hasAng = anyAng.map { !$0.isEmpty } ?? false
        let hasMob = anyMob.map { !$0.isEmpty } ?? false
        let hasFvp = anyFvp.map { !$0.isEmpty } ?? false

        hasAnyActivity = hasJumps || hasEnc || hasAng || hasMob || hasFvp
        showHomeDemo = state.preferences.shouldShowHomeDemo(
            hasJumps: anyJumps.map { !$0.items.isEmpty },
            hasEncoderSessions: anyEnc.map { !$0.isEmpty }
        )

        recentItems = Array(items.sorted(by: activityNewestFirst).prefix(5))
    }
}
#endif
