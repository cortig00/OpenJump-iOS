#if os(iOS)
import SwiftUI
import UIKit
import Combine
import OpenJumpCore

/// Active testing session context displayed inside the Jumps flow.
struct ActiveTestingContext: Equatable {
    let session: TestingSession
    let participant: TestingParticipantProgress
    let completedParticipants: Int
    let totalParticipants: Int

    var nextAttemptNumber: Int {
        min(participant.targetAttempts, participant.completedAttempts + 1)
    }
}

@MainActor final class AppState: ObservableObject {
    @Published var preferences: AppPreferences
    @Published var store: SQLiteStore?
    @Published var athletes: [Athlete] = []
    @Published private(set) var historyRevision = 0
    /// Group testing session awaiting saved jump(s).
    @Published var activeTestingSessionID: UUID?
    /// Live context shown in the Jumps banner while a testing session is active.
    @Published var activeTestingContext: ActiveTestingContext?
    /// Outcome of the most recent jump saved into an active testing session.
    @Published var lastTestingPostRecordOutcome: TestingPostRecordOutcome?
    /// Visible error surfaced when linking a saved jump into the active session fails.
    @Published var testingRecordError: String?
    /// One-shot testing session configuration to apply when opening Jumps (testing "Measure now").
    @Published var pendingTestingSetup: TestingSession?
    /// One-shot request to switch to the Team tab and push a specific testing session detail.
    @Published var openTestingSessionInTeamID: UUID?
    enum PendingDemoRequest: Equatable {
        case jumpCMJ
        case encoderSquat
        case encoderPullUp
    }
    /// One-shot request to switch to the Home tab and open Jumps (testing "Measure now").
    @Published var jumpTabRequested = false
    @Published var openJumpsRequested = false
    @Published var pendingDemoRequest: PendingDemoRequest?
    @Published private(set) var returnToHomeToken = 0
    @Published private(set) var tabRetapToken = 0

    @Published var loadError: String?

    func clearActiveTestingSession() {
        activeTestingSessionID = nil
        pendingTestingSetup = nil
        activeTestingContext = nil
        lastTestingPostRecordOutcome = nil
        testingRecordError = nil
    }

    func refreshActiveTestingContext(sessionID: UUID, athleteID: UUID? = nil) async {
        guard let store else { return }
        guard let session = try? await store.testingSession(id: sessionID),
              session.status == .active,
              let progress = try? await store.testingSessionProgress(sessionID: sessionID) else {
            return
        }
        let target: TestingParticipantProgress?
        if let athleteID {
            target = progress.first { $0.participant.athleteID == athleteID }
        } else {
            target = progress.first { $0.participant.ordinal == session.currentOrdinal }
        }
        guard let participant = target else { return }
        let finished = progress.filter { $0.isComplete || $0.isOmitted }.count
        activeTestingContext = ActiveTestingContext(
            session: session,
            participant: participant,
            completedParticipants: finished,
            totalParticipants: progress.count
        )
    }

    func requestReturnToHome() {
        returnToHomeToken &+= 1
    }

    func requestTabRetap() {
        tabRetapToken &+= 1
    }
    @Published var loading = true
    /// Ephemeral new-personal-record feedback announced after saving a jump.
    /// In memory only; cleared on dismiss or overwritten by the next save.
    @Published private(set) var personalRecordFeedback: PersonalRecordFeedback?
    private var lastAnnouncedPersonalRecordKey: String?
    private var deletedMeasurementIDs: Set<UUID> = []
    /// Result of the one-shot R3 temporary-artifact sweep at launch (nil until
    /// it runs; diagnostic only, not shown in UI).
    private(set) var launchCleanupReport: TemporaryStorageCleanupReport?
    /// Archive staging/old folders removed by the launch sweep (diagnostic).
    private(set) var launchVideoStaleArtifactsRemoved: [String] = []
    private var didRunLaunchMaintenance = false
    private var preferencesObservation: AnyCancellable?
    private let databaseURL: URL?
    /// App-private folder holding archived source videos for saved jump
    /// results. Isolated alongside a custom database path (UI tests) and
    /// excluded from device backups like the database itself.
    var savedJumpVideoDirectory: URL {
        if let databaseURL {
            return databaseURL.deletingLastPathComponent()
                .appendingPathComponent("SavedJumpVideos", isDirectory: true)
        }
        let support = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("OpenJump", isDirectory: true)
            .appendingPathComponent("SavedJumpVideos", isDirectory: true)
    }

    /// App-private folder holding archived source videos for saved encoder
    /// sessions. Excluded from device backups like the database itself.
    var savedEncoderVideoDirectory: URL {
        if let databaseURL {
            return databaseURL.deletingLastPathComponent()
                .appendingPathComponent("SavedEncoderVideos", isDirectory: true)
        }
        let support = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("OpenJump", isDirectory: true)
            .appendingPathComponent("SavedEncoderVideos", isDirectory: true)
    }
    init(preferences: AppPreferences? = nil, databaseURL: URL? = nil) {
        // Construct production defaults only when no preferences were injected.
        // The observation must subscribe to the injected object, not a temporary
        // object using UserDefaults.standard.
        self.preferences = preferences ?? AppPreferences()
        self.databaseURL = databaseURL
        preferencesObservation = self.preferences.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.objectWillChange.send() }
        }
    }
    /// R3 launch maintenance: remove stale app-owned temporary artifacts
    /// (orphaned exports/share files/capture staging) and always clear the
    /// PII-bearing report temp directory before any report can be active.
    /// Runs at most once per process; failures are collected by Core and never
    /// block the database load.
    func runLaunchMaintenanceIfNeeded() async {
        guard !didRunLaunchMaintenance else { return }
        didRunLaunchMaintenance = true
        let directory = FileManager.default.temporaryDirectory
        let videoDirectories = ArchivedVideoDirectories(
            jump: savedJumpVideoDirectory, encoder: savedEncoderVideoDirectory
        )
        let importedVideosDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("OpenJumpImportedVideos", isDirectory: true)
        let outcome = await Task.detached(priority: .utility) {
            // Temp exports/import stage are swept by the shared policy; hidden
            // `.restore-*`/`.old-*`/`.archive-*` video artifacts from an
            // interrupted restore/archive are cleaned here (no restore runs at
            // launch, so any matching folder is stale).
            let temp = TemporaryStoragePolicy.cleanup(directory: directory)
            if let importedVideosDir {
                _ = TemporaryStoragePolicy.cleanupImportedVideos(directory: importedVideosDir)
            }
            let stale = ArchivedVideoStore.cleanupStaleArtifacts(directories: videoDirectories)
            return (temp, stale)
        }.value
        launchCleanupReport = outcome.0
        launchVideoStaleArtifactsRemoved = outcome.1
    }

    func load() async {
        loading = true; loadError = nil
        do {
            let capturedURL = databaseURL
            let database = try await Task.detached { try SQLiteStore(databaseURL: capturedURL) }.value
            let roster = try await database.athletes(includeArchived: true)
            store = database
            athletes = roster
            if preferences.hasSeenOnboarding && athletes.isEmpty {
                await ensureDefaultAthleteIfNeeded(onlyWhenCompletelyEmpty: true)
            } else {
                _ = preferences.resolveActiveAthlete(in: athletes)
            }
            loading = false
        } catch {
            store = nil
            athletes = []
            loadError = AppText.string("error.database", language: preferences.language)
            loading = false
        }
    }
    func ensureDefaultAthleteIfNeeded(onlyWhenCompletelyEmpty: Bool = false) async {
        guard let store else { return }
        if onlyWhenCompletelyEmpty {
            guard athletes.isEmpty else { return }
        } else {
            guard athletes.filter({ $0.archivedAt == nil }).isEmpty else { return }
        }
        do {
            let name = AppText.string("profiles.defaultName", language: preferences.language)
            let created = try await store.createAthlete(name: name, avatarKey: "avatar_frog_jump")
            preferences.selectedAthleteID = created.id
            athletes = try await store.athletes(includeArchived: true)
            _ = preferences.resolveActiveAthlete(in: athletes)
        } catch {
            // Keep launch/onboarding smooth; user can still create an athlete manually.
        }
    }
    func refresh() async throws {
        guard let store else { return }
        athletes = try await store.athletes(includeArchived: true)
        _ = preferences.resolveActiveAthlete(in: athletes)
    }
    func historyDidCommit() { historyRevision += 1 }

    /// Computes post-save PR feedback against the athlete's earlier
    /// measurements for the same eligible series. Uses one indexed SQL
    /// aggregate (`previousEligiblePrimaryBest`) — no history pagination,
    /// truncation or N+1 decoding. Returns nil for unassigned rows, missing
    /// store, ineligible series, non-records, or any load failure — never
    /// blocks or fails the save.
    func loadPersonalRecordFeedback(for saved: SavedMeasurement) async -> PersonalRecordFeedback? {
        guard let ownerID = saved.ownerID, let store else { return nil }
        // Eligibility + normalized series description from Core; nil for
        // unowned/asymmetry/non-positive/wrong-unit rows.
        guard let candidate = PersonalRecordEvaluator.feedback(for: saved, previousBest: nil) else {
            return nil
        }
        do {
            let previous = try await store.previousEligiblePrimaryBest(
                ownerID: ownerID,
                protocolKey: saved.protocolKey,
                side: candidate.side,
                dropHeightCm: candidate.dropHeightCm,
                beforeDate: saved.recordedAt,
                beforeID: saved.id
            )
            return PersonalRecordEvaluator.feedback(for: saved, previousBest: previous)
        } catch {
            return nil
        }
    }

    /// Computes and announces post-save feedback; used by the vertical jump
    /// workflow and both horizontal save paths so every measurement save
    /// shares the same behavior. A failed lookup clears stale feedback rather
    /// than leaving an unrelated banner.
    func refreshPersonalRecordFeedback(for saved: SavedMeasurement) async {
        let feedback = await loadPersonalRecordFeedback(for: saved)
        // If the just-saved row was deleted while the lookup was in flight,
        // never announce or leave a banner referring to a missing measurement.
        guard !deletedMeasurementIDs.contains(saved.id) else {
            announcePersonalRecordFeedback(nil)
            return
        }
        announcePersonalRecordFeedback(feedback)
    }

    func announcePersonalRecordFeedback(_ feedback: PersonalRecordFeedback?) {
        personalRecordFeedback = feedback
    }

    func dismissPersonalRecordFeedback() {
        personalRecordFeedback = nil
    }

    /// Removes stale feedback when a measurement is deleted and records the
    /// deletion so an in-flight PR lookup cannot re-announce it.
    func measurementDeleted(id: UUID) {
        if deletedMeasurementIDs.count > 64 { deletedMeasurementIDs.removeAll() }
        deletedMeasurementIDs.insert(id)
        if personalRecordFeedback?.measurementID == id {
            personalRecordFeedback = nil
        }
    }

    /// Posts one VoiceOver announcement per feedback identity across Home and
    /// History (tab switches / banner re-renders must not repeat it).
    func announcePersonalRecordIfNeeded(_ feedback: PersonalRecordFeedback, announcement: String) {
        guard personalRecordFeedback?.measurementID == feedback.measurementID else { return }
        let key = "\(feedback.measurementID.uuidString)#\(feedback.ownerID.uuidString)"
        guard lastAnnouncedPersonalRecordKey != key else { return }
        lastAnnouncedPersonalRecordKey = key
        UIAccessibility.post(notification: .announcement, argument: announcement)
    }
}

@MainActor struct AppShell: View {
    private enum Tab: Hashable { case home, history, team, settings }
    @StateObject private var state: AppState
    @State private var selectedTab: Tab = .home
    @State private var showOnboarding = false
    @State private var pendingOnboardingDemo: AppState.PendingDemoRequest?
    @Environment(\.colorScheme) private var scheme
    init(preferences: AppPreferences? = nil, databaseURL: URL? = nil) {
        _state = StateObject(wrappedValue: AppState(preferences: preferences, databaseURL: databaseURL))
    }
    private var effectiveColorScheme: ColorScheme {
        state.preferences.theme == .dark ? .dark : (state.preferences.theme == .light ? .light : scheme)
    }
    private var accentColor: Color {
        OpenJumpPalette.accent(colorblindMode: state.preferences.colorblindMode, colorScheme: effectiveColorScheme)
    }
    private var windowInterfaceStyle: UIUserInterfaceStyle {
        state.preferences.theme == .dark ? .dark : (state.preferences.theme == .light ? .light : .unspecified)
    }
    private var accentUIColor: UIColor {
        OpenJumpPalette.accentUIColor(colorblindMode: state.preferences.colorblindMode, colorScheme: effectiveColorScheme)
    }
    private func applyWindowAppearance() {
        let style = windowInterfaceStyle
        let uiAccent = accentUIColor
        UITabBar.appearance().tintColor = uiAccent
        UINavigationBar.appearance().tintColor = uiAccent
        for window in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows) {
            window.overrideUserInterfaceStyle = style
            window.tintColor = uiAccent
        }
    }
    var body: some View {
        let accent = accentColor
        Group {
            if state.loading {
                ProgressView(AppText.string("app.loading", language: state.preferences.language))
            } else if let error = state.loadError {
                OpenJumpEmptyState(title: AppText.string("app.problem", language: state.preferences.language), systemImage: "externaldrive.badge.exclamationmark", description: Text(verbatim: error))
                    .overlay(alignment: .bottom) { Button(AppText.string("common.retry", language: state.preferences.language)) { Task { await state.load(); evaluateOnboarding() } }.padding(24) }
            } else {
                let tabSelection = Binding<Tab>(
                    get: { selectedTab },
                    set: { newTab in
                        if newTab == selectedTab {
                            if newTab == .home {
                                state.requestReturnToHome()
                            }
                            state.requestTabRetap()
                        } else {
                            selectedTab = newTab
                        }
                    }
                )
                TabView(selection: tabSelection) {
                    HomeView(state: state,
                             openHistory: { selectedTab = .history },
                             openTeam: { selectedTab = .team })
                        .tabItem { Label(AppText.string("tab.home", language: state.preferences.language), systemImage: "house") }
                        .tag(Tab.home)
                    HistorySegmentedView(state: state, openHome: { selectedTab = .home })
                        .tabItem { Label(AppText.string("tab.history", language: state.preferences.language), systemImage: "clock") }
                        .tag(Tab.history)
                    Group {
                        if state.preferences.experienceMode == .coach {
                            TeamHubView(state: state, openHistory: { selectedTab = .history })
                        } else {
                            ProfilesView(state: state)
                        }
                    }
                        .tabItem {
                            if state.preferences.experienceMode == .coach {
                                Label(AppText.string("tab.team", language: state.preferences.language), systemImage: "person.2")
                            } else {
                                Label(AppText.string("tab.profile", language: state.preferences.language), systemImage: "person")
                            }
                        }
                        .tag(Tab.team)
                    SettingsView(state: state) { demo in
                        selectedTab = .home
                        state.pendingDemoRequest = demo
                    }
                        .tabItem { Label(AppText.string("tab.settings", language: state.preferences.language), systemImage: "gearshape") }
                        .tag(Tab.settings)
                }
            }
        }
        .tint(accent)
        .accentColor(accent)
        .overlay(
            WindowAppearanceBridge(style: windowInterfaceStyle, tintColor: accentUIColor)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        )
        .environment(\.openJumpAccent, accent)
        .environment(\.guideModel, state.preferences.guideModel)
        .environment(\.openJumpColorblindMode, state.preferences.colorblindMode)
        .environment(\.openJumpTheme, OpenJumpThemeColors.resolve(colorScheme: effectiveColorScheme, colorblindMode: state.preferences.colorblindMode))
        // Mirror the effective theme into SwiftUI's colorScheme so default
        // .primary/.secondary text and native controls never resolve from a
        // stale/system dark trait while the custom theme is light (observed on
        // iPhone XR: Encoder card title/load field rendered white on the light
        // #EDF2EE card; accessibility audit contrast 1.13).
        .environment(\.colorScheme, effectiveColorScheme)
        .preferredColorScheme(state.preferences.theme == .system ? nil : (state.preferences.theme == .dark ? .dark : .light))
        .appLocale(state.preferences.language)
        .onAppear { applyWindowAppearance() }
        .onChange(of: state.preferences.theme) { _ in applyWindowAppearance() }
        .onChange(of: state.preferences.colorblindMode) { _ in applyWindowAppearance() }
        .onChange(of: scheme) { _ in applyWindowAppearance() }
        .fullScreenCover(isPresented: $showOnboarding, onDismiss: {
            if !state.preferences.hasSeenOnboarding {
                state.preferences.hasSeenOnboarding = true
                Task { await state.ensureDefaultAthleteIfNeeded() }
            }
            if let demo = pendingOnboardingDemo {
                pendingOnboardingDemo = nil
                selectedTab = .home
                state.pendingDemoRequest = demo
            }
        }) {
            OnboardingView(state: state) { demo in
                pendingOnboardingDemo = demo
            }
            .environment(\.openJumpAccent, accent)
            .environment(\.openJumpColorblindMode, state.preferences.colorblindMode)
            .environment(\.openJumpTheme, OpenJumpThemeColors.resolve(colorScheme: effectiveColorScheme, colorblindMode: state.preferences.colorblindMode))
            .environment(\.colorScheme, effectiveColorScheme)
        }
        .onChange(of: state.returnToHomeToken) { _ in
            selectedTab = .home
        }
        .onChange(of: state.openTestingSessionInTeamID) { sessionID in
            if sessionID != nil {
                selectedTab = .team
            }
        }
        .onChange(of: state.jumpTabRequested) { requested in
            guard requested else { return }
            selectedTab = .home
            Task { @MainActor in
                state.jumpTabRequested = false
                await Task.yield()
                state.openJumpsRequested = true
            }
        }
        .task {
            await state.runLaunchMaintenanceIfNeeded()
            await state.load()
            evaluateOnboarding()
        }
    }

    private func evaluateOnboarding() {
        showOnboarding = !state.loading
            && state.loadError == nil
            && !state.preferences.hasSeenOnboarding
            && state.athletes.isEmpty
    }
}

/// iOS 16-compatible centered empty/error state replacing the iOS 17-only
/// `ContentUnavailableView`. Title, icon, description and actions mirror the
/// previous call sites; all user strings remain `AppText`-localized at the call
/// site. The stack fills and centers within the available area without
/// imposing an unbounded minimum height, so it stays neutral inside
/// `ScrollView`/`Form`. The icon is decorative (titles already convey meaning)
/// and the title is exposed as a heading; text wraps with Dynamic Type.
struct OpenJumpEmptyState<Actions: View>: View {
    let title: String
    let systemImage: String
    let description: Text?
    let actions: Actions
    init(title: String, systemImage: String, description: Text? = nil, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
        self.actions = actions()
    }
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let description {
                description
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            actions
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

extension OpenJumpEmptyState where Actions == EmptyView {
    init(title: String, systemImage: String, description: Text? = nil) {
        self.init(title: title, systemImage: systemImage, description: description) { EmptyView() }
    }
}

struct WindowAppearanceBridge: UIViewRepresentable {
    let style: UIUserInterfaceStyle
    let tintColor: UIColor

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.style = style
        view.targetTintColor = tintColor
        return view
    }

    func updateUIView(_ uiView: HostView, context: Context) {
        uiView.style = style
        uiView.targetTintColor = tintColor
        uiView.apply()
    }

    final class HostView: UIView {
        var style: UIUserInterfaceStyle = .unspecified
        var targetTintColor: UIColor = .systemBlue

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
            DispatchQueue.main.async { [weak self] in
                self?.apply()
            }
        }

        func apply() {
            UITabBar.appearance().tintColor = targetTintColor
            UINavigationBar.appearance().tintColor = targetTintColor
            if let window {
                window.overrideUserInterfaceStyle = style
                window.tintColor = targetTintColor
            }
            for window in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows) {
                window.overrideUserInterfaceStyle = style
                window.tintColor = targetTintColor
            }
        }
    }
}
#endif
