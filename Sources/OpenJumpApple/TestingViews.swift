#if os(iOS)
import SwiftUI
import OpenJumpCore

/// Group testing sessions list: tonal cards grouped by status (Active,
/// Completed, Cancelled) with progress bars, dates, and delete confirmation
/// for finished sessions.
struct TestingSessionsView: View {
    @ObservedObject var state: AppState
    let activeGroups: [AthleteGroupSummary]
    var embeddedInNavigationStack: Bool = true
    let onStart: (AthleteGroupSummary?) -> Void
    var onOpenSession: ((TestingSession) -> Void)? = nil

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.dismiss) private var dismiss

    @State private var choosingGroup = false
    @State private var summaries: [TestingSessionSummary] = []
    @State private var loading = true
    @State private var openSession: TestingSession?
    @State private var pendingDelete: TestingSession?

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var units: UnitProfile { state.preferences.units }

    private var activeList: [TestingSessionSummary] { summaries.filter { $0.session.status == .active } }
    private var completedList: [TestingSessionSummary] { summaries.filter { $0.session.status == .completed } }
    private var cancelledList: [TestingSessionSummary] { summaries.filter { $0.session.status == .cancelled } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                if loading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 160)
                } else if summaries.isEmpty {
                    emptyState
                } else {
                    if !activeList.isEmpty {
                        sessionSection(titleKey: "testing.active", items: activeList)
                    }
                    if !completedList.isEmpty {
                        sessionSection(titleKey: "testing.completed", items: completedList)
                    }
                    if !cancelledList.isEmpty {
                        sessionSection(titleKey: "testing.cancelled", items: cancelledList)
                    }
                }
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.vertical, OpenJumpSpacing.md)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .foregroundStyle(theme.onSurface)
        }
        .background(theme.background.ignoresSafeArea())
        .openJumpNavigationBar(title: AppText.string("testing.title", language: language))
        .toolbar {
            if embeddedInNavigationStack {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { beginNewSession() } label: {
                    Label(AppText.string("testing.newSession", language: language), systemImage: "plus")
                }
                .disabled(loading)
                .frame(minHeight: 44)
                .accessibilityIdentifier("testing.newSession")
            }
        }
        .task(id: state.historyRevision) { await load() }
        .onChange(of: state.jumpTabRequested) { requested in
            if requested && embeddedInNavigationStack { dismiss() }
        }
        .sheet(item: $openSession) { session in
            TestingSessionDetailView(state: state, sessionID: session.id) {
                Task { await load() }
            }
        }
        .confirmationDialog(
            AppText.string("groups.title", language: language),
            isPresented: $choosingGroup,
            titleVisibility: .visible
        ) {
            ForEach(choices) { summary in
                Button(summary.group.name) { onStart(summary) }
            }
            if choices.isEmpty {
                Button(AppText.string("groups.new", language: language)) { onStart(nil) }
            }
        }
        .alert(
            AppText.string("history.deleteConfirm", language: language),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )
        ) {
            if let target = pendingDelete {
                Button(AppText.string("common.delete", language: language), role: .destructive) {
                    pendingDelete = nil
                    Task { await deleteSession(target) }
                }
            }
            Button(AppText.string("common.cancel", language: language), role: .cancel) {
                pendingDelete = nil
            }
        }
    }

    private func sessionSection(titleKey: String, items: [TestingSessionSummary]) -> some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(AppText.string(titleKey, language: language))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(theme.onSurfaceVariant)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(items) { summary in
                sessionCard(summary)
            }
        }
    }

    private func sessionCard(_ summary: TestingSessionSummary) -> some View {
        let session = summary.session
        let statusColor: Color = {
            switch session.status {
            case .active: return theme.primary
            case .completed: return theme.positive
            case .cancelled: return theme.onSurfaceVariant
            }
        }()
        return Button {
            if let onOpenSession {
                onOpenSession(session)
            } else {
                openSession = session
            }
        } label: {
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: session.groupNameSnapshot)
                                .font(.headline)
                                .foregroundStyle(theme.onSurface)
                                .lineLimit(1)
                            Text(verbatim: conditionSubtitle(session))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(theme.onSurfaceVariant)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(statusLabel(session.status))
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(statusColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(statusColor.opacity(0.14), in: Capsule())
                    }
                    ProgressView(value: summary.completionFraction)
                        .tint(statusColor)
                    HStack {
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
                        Spacer()
                        Text(session.createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)))
                            .font(.caption2)
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if session.status != .active {
                Button(role: .destructive) {
                    pendingDelete = session
                } label: {
                    Label(AppText.string("common.delete", language: language), systemImage: "trash")
                }
            }
        }
        .accessibilityIdentifier("testing.session.\(session.id.uuidString)")
    }

    private func conditionSubtitle(_ session: TestingSession) -> String {
        var parts = [AppText.string(session.protocolKey.titleKey, language: language)]
        if let side = session.side {
            parts.append(AppText.string(side == "LEFT" ? "jumps.setup.left" : "jumps.setup.right", language: language))
        }
        if let drop = session.dropHeightCm {
            parts.append(formattedShortLength(drop, unit: units.shortLength, locale: locale).combined)
        }
        return parts.joined(separator: " · ")
    }

    private var readyGroups: [AthleteGroupSummary] {
        activeGroups.filter { $0.activeMemberCount > 0 }
    }

    private var choices: [AthleteGroupSummary] {
        let ready = readyGroups
        return ready.isEmpty ? activeGroups : ready
    }

    private func beginNewSession() {
        let choices = choices
        if choices.isEmpty {
            onStart(nil)
        } else if choices.count > 1 {
            choosingGroup = true
        } else {
            onStart(choices.first)
        }
    }

    private var emptyState: some View {
        let ready = readyGroups
        let choices = choices
        let actionKey = choices.isEmpty ? "groups.new" : (ready.isEmpty ? "testing.addMembers" : "testing.start")
        return OpenJumpEmptyState(
            title: AppText.string("testing.empty", language: language),
            systemImage: "checklist",
            description: Text(AppText.string(ready.isEmpty ? "testing.needsMembers" : "testing.emptyHint", language: language))
        ) {
            OpenJumpPrimaryButton(title: AppText.string(actionKey, language: language), systemImage: "plus") {
                beginNewSession()
            }
            .accessibilityIdentifier("testing.empty.start")
        }
        .frame(minHeight: 320)
    }

    private func statusLabel(_ status: TestingStatus) -> String {
        switch status {
        case .active: return AppText.string("testing.active", language: language)
        case .completed: return AppText.string("testing.completed", language: language)
        case .cancelled: return AppText.string("testing.cancelled", language: language)
        }
    }

    private func load() async {
        guard let store = state.store else { return }
        loading = summaries.isEmpty
        summaries = (try? await store.testingSessionSummaries(activeOnly: false)) ?? []
        loading = false
    }

    private func deleteSession(_ session: TestingSession) async {
        guard let store = state.store else { return }
        _ = try? await store.deleteTestingSession(sessionID: session.id)
        if state.activeTestingSessionID == session.id {
            state.clearActiveTestingSession()
        }
        state.historyDidCommit()
        await load()
    }
}

/// Create-session sheet with tonal cards and group context header.
struct TestingSessionCreatorView: View {
    @ObservedObject var state: AppState
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.dismiss) private var dismiss
    let group: AthleteGroup
    let onCreated: (TestingSession) -> Void

    @State private var protocolKey: SavedProtocol = .cmj
    @State private var side = "LEFT"
    @State private var dropHeightText = "30"
    @State private var targetAttempts = 3
    @State private var busy = false
    @State private var errorText: String?

    private var language: AppLanguage { state.preferences.language }
    private let protocols = TemporalJumpDraft.supportedProtocols

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    OpenJumpCard(surface: .container, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                        HStack(spacing: OpenJumpSpacing.md) {
                            OpenJumpIconBadge(systemImage: "person.3", size: 40, iconSize: 19, emphasized: true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: group.name)
                                    .font(.headline)
                                    .foregroundStyle(theme.onSurface)
                                Text(AppText.string("testing.newSession", language: language))
                                    .font(.caption)
                                    .foregroundStyle(theme.onSurfaceVariant)
                            }
                            Spacer()
                        }
                    }

                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.xl) {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                            Text(AppText.string("jumps.setup.protocol", language: language))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.onSurfaceVariant)
                            Picker(AppText.string("jumps.setup.protocol", language: language), selection: $protocolKey) {
                                ForEach(protocols, id: \.self) { pk in
                                    Text(AppText.string(pk.titleKey, language: language)).tag(pk)
                                }
                            }
                            .pickerStyle(.menu)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("testing.protocol")

                            if protocolKey == .unilateral {
                                Divider().overlay(theme.outlineVariant.opacity(0.35))
                                Picker(AppText.string("jumps.setup.side", language: language), selection: $side) {
                                    Text(AppText.string("jumps.setup.left", language: language)).tag("LEFT")
                                    Text(AppText.string("jumps.setup.right", language: language)).tag("RIGHT")
                                }
                                .pickerStyle(.segmented)
                                .accessibilityIdentifier("testing.side")
                            }

                            if protocolKey == .dropJump {
                                Divider().overlay(theme.outlineVariant.opacity(0.35))
                                HStack {
                                    Text(AppText.string("jumps.setup.dropHeight", language: language))
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    TextField(
                                        "",
                                        text: $dropHeightText,
                                        prompt: Text(AppText.string("jumps.setup.dropHeight", language: language))
                                            .foregroundColor(theme.onSurfaceVariant)
                                    )
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                    .foregroundStyle(theme.onSurface)
                                    .tint(theme.primary)
                                    .frame(width: 84)
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 38)
                                    .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(theme.outlineVariant.opacity(0.7), lineWidth: 1)
                                    )
                                    .accessibilityIdentifier("testing.dropHeight")
                                    Text(verbatim: state.preferences.units.shortLength.rawValue)
                                        .foregroundStyle(theme.onSurfaceVariant)
                                }
                            }

                            Divider().overlay(theme.outlineVariant.opacity(0.35))
                            Stepper(value: $targetAttempts, in: 1...20) {
                                LabeledContent(AppText.string("testing.targetAttempts", language: language)) {
                                    Text("\(targetAttempts)")
                                        .font(.headline.monospacedDigit())
                                        .foregroundStyle(theme.primary)
                                }
                            }
                            .accessibilityIdentifier("testing.targetAttempts")
                        }
                    }

                    if let errorText {
                        Text(verbatim: errorText)
                            .font(.footnote)
                            .foregroundStyle(theme.error)
                            .accessibilityIdentifier("testing.error")
                    }

                    OpenJumpPrimaryButton(
                        title: AppText.string("testing.start", language: language),
                        systemImage: "play.fill",
                        disabled: busy || !formIsValid
                    ) {
                        Task { await create() }
                    }
                    .accessibilityIdentifier("testing.create")
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.vertical, OpenJumpSpacing.md)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .foregroundStyle(theme.onSurface)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.background.ignoresSafeArea())
            .openJumpNavigationBar(title: AppText.string("testing.newSession", language: language))
            .onAppear {
                if dropHeightText == "30", state.preferences.units.shortLength == .inches {
                    dropHeightText = "12"
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(AppText.string("common.done", language: language)) {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.cancel", language: language)) { dismiss() }
                }
            }
        }
    }

    private var formIsValid: Bool {
        if protocolKey == .dropJump {
            return MeasurementPresentation.parsePositive(
                dropHeightText, locale: state.preferences.effectiveLocale
            ) != nil
        }
        return true
    }

    private func create() async {
        guard let store = state.store, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let dropHeightCm: Double? = protocolKey == .dropJump
                ? MeasurementPresentation.parsePositive(
                    dropHeightText, locale: state.preferences.effectiveLocale
                ).map { MeasurementPresentation.centimeters($0, from: state.preferences.units.shortLength) }
                : nil
            let session = try await store.createTestingSession(
                groupID: group.id,
                protocolKey: protocolKey,
                side: protocolKey == .unilateral ? side : nil,
                dropHeightCm: dropHeightCm,
                targetAttempts: targetAttempts
            )
            state.historyDidCommit()
            onCreated(session)
            dismiss()
        } catch {
            errorText = displayError(error, language: language)
        }
    }
}

/// Interactive testing session detail: live controls, clickable roster,
/// unskip, recorded attempt chips, ranking bar chart, PDF & CSV exports.
struct TestingSessionDetailView: View {
    @ObservedObject var state: AppState
    let sessionID: UUID
    var embeddedInNavigationStack: Bool = true
    let onChanged: () -> Void

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.dismiss) private var dismiss

    @State private var session: TestingSession?
    @State private var progress: [TestingParticipantProgress] = []
    @State private var measurements: [SavedMeasurement] = []
    @State private var athleteMap: [UUID: Athlete] = [:]
    @State private var busy = false
    @State private var confirmFinish: FinishKind?
    @State private var pendingSkip: TestingParticipantProgress?
    @State private var confirmDelete = false
    @State private var selectedMeasurement: SavedMeasurement?
    @State private var showReport = false
    @State private var csvShareURL: URL?
    @State private var errorText: String?

    private enum FinishKind { case complete, cancel }

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var units: UnitProfile { state.preferences.units }

    private var analytics: TestingSessionAnalytics? {
        guard let session else { return nil }
        return TestingSessionAnalytics.build(session: session, progress: progress, measurements: measurements)
    }

    private var currentProgress: TestingParticipantProgress? {
        guard let session else { return nil }
        return progress.first { $0.participant.ordinal == session.currentOrdinal }
    }

    private var canGoPrevious: Bool {
        guard let session else { return false }
        return progress.contains { $0.participant.ordinal < session.currentOrdinal && !$0.isOmitted }
    }

    private var canGoNext: Bool {
        guard let session else { return false }
        return progress.contains { $0.participant.ordinal > session.currentOrdinal && !$0.isOmitted && !$0.isComplete }
    }

    private var allFinished: Bool {
        !progress.isEmpty && progress.allSatisfy { $0.isComplete || $0.isOmitted }
    }

    var body: some View {
        if embeddedInNavigationStack {
            NavigationStack { detailContent }
        } else {
            detailContent
        }
    }

    private var detailContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                if let session, let analytics {
                    headerCard(session, analytics: analytics)
                    if session.status == .active && TemporalJumpDraft.supportedProtocols.contains(session.protocolKey) {
                        activeControls(session)
                    }
                    participantsSection(session, analytics: analytics)
                    if analytics.totalAttemptsRecorded > 0 {
                        rankingAndSummarySection(session, analytics: analytics)
                    }
                    if session.status == .active {
                        finishButtons(session)
                    } else {
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Label(AppText.string("common.delete", language: language), systemImage: "trash")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.error)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("testing.deleteSession")
                    }
                } else if errorText == nil {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    Button(AppText.string("common.retry", language: language)) {
                        errorText = nil
                        Task { await load() }
                    }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                if let errorText {
                    Text(verbatim: errorText)
                        .font(.footnote)
                        .foregroundStyle(theme.error)
                        .accessibilityIdentifier("testing.detailError")
                }
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.vertical, OpenJumpSpacing.md)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .foregroundStyle(theme.onSurface)
        }
        .background(theme.background.ignoresSafeArea())
        .openJumpNavigationBar(title: session?.groupNameSnapshot ?? AppText.string("testing.title", language: language))
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            if embeddedInNavigationStack {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                }
            }
            if let session, let analytics, analytics.totalAttemptsRecorded > 0 {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { showReport = true } label: {
                            Label(AppText.string("report.export", language: language), systemImage: "doc.richtext")
                        }
                        Button { exportCSV(session: session, analytics: analytics) } label: {
                            Label(AppText.string("common.exportCSV", language: language), systemImage: "tablecells")
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(AppText.string("share.button", language: language))
                }
            }
        }
        .task(id: "\(sessionID.uuidString)-\(state.historyRevision)") { await load() }
        .onChange(of: state.jumpTabRequested) { requested in
            if requested && embeddedInNavigationStack { dismiss() }
        }
        .sheet(item: $selectedMeasurement, onDismiss: { Task { await load() } }) { m in
            NavigationStack {
                MeasurementDetailView(state: state, initial: m, onClose: { selectedMeasurement = nil })
            }
        }
        .sheet(isPresented: $showReport) {
            if let session, let analytics {
                TestingSessionReportSheet(state: state, session: session, analytics: analytics)
            }
        }
        .sheet(item: Binding(
            get: { csvShareURL.map { IdentifiableURL(url: $0) } },
            set: { if $0 == nil { if let u = csvShareURL { try? FileManager.default.removeItem(at: u) }; csvShareURL = nil } }
        )) { item in
            ShareActivityView(items: [item.url])
        }
        .alert(
            AppText.string(confirmFinish == .complete ? "testing.complete" : "testing.cancel", language: language),
            isPresented: Binding(
                get: { confirmFinish != nil },
                set: { if !$0 { confirmFinish = nil } }
            )
        ) {
            Button(
                AppText.string(confirmFinish == .complete ? "testing.complete" : "testing.cancel", language: language),
                role: confirmFinish == .cancel ? .destructive : nil
            ) {
                if let confirmFinish { Task { await finish(confirmFinish) } }
            }
            Button(AppText.string("common.cancel", language: language), role: .cancel) { confirmFinish = nil }
        }
        .alert(
            AppText.string("testing.skip.confirmTitle", language: language),
            isPresented: Binding(
                get: { pendingSkip != nil },
                set: { if !$0 { pendingSkip = nil } }
            )
        ) {
            if let target = pendingSkip {
                Button(AppText.string("testing.skip", language: language), role: .destructive) {
                    pendingSkip = nil
                    Task { await skip(target) }
                }
            }
            Button(AppText.string("common.cancel", language: language), role: .cancel) { pendingSkip = nil }
        }
        .alert(
            AppText.string("history.deleteConfirm", language: language),
            isPresented: $confirmDelete
        ) {
            Button(AppText.string("common.delete", language: language), role: .destructive) {
                Task { await deleteCurrentSession() }
            }
            Button(AppText.string("common.cancel", language: language), role: .cancel) {}
        }
    }

    private struct IdentifiableURL: Identifiable {
        let url: URL
        var id: String { url.absoluteString }
    }

    private func headerCard(_ session: TestingSession, analytics: TestingSessionAnalytics) -> some View {
        var subtitle = AppText.string(session.protocolKey.titleKey, language: language)
        if let side = session.side {
            subtitle += " · " + AppText.string(side == "LEFT" ? "jumps.setup.left" : "jumps.setup.right", language: language)
        }
        if let drop = session.dropHeightCm {
            subtitle += " · " + formattedShortLength(drop, unit: units.shortLength, locale: locale).combined
        }
        let finished = analytics.completedCount + analytics.omittedCount
        let total = max(1, analytics.athleteSummaries.count)
        let statusColor: Color = {
            switch session.status {
            case .active: return theme.primary
            case .completed: return theme.positive
            case .cancelled: return theme.onSurfaceVariant
            }
        }()
        return OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.xl) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: subtitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.onSurface)
                        Text(session.createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                    Spacer()
                    Text(AppText.string("testing.\(session.status.rawValue.lowercased())", language: language))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(statusColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(statusColor.opacity(0.14), in: Capsule())
                }
                ProgressView(value: Double(finished) / Double(total))
                    .tint(statusColor)
                Text(
                    String(
                        format: AppText.string("testing.progress", language: language),
                        locale: locale,
                        finished,
                        analytics.athleteSummaries.count
                    )
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(theme.onSurfaceVariant)
            }
        }
    }

    private func activeControls(_ session: TestingSession) -> some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            if allFinished {
                OpenJumpCard(surface: .container, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                        Label(AppText.string("testing.allFinished.title", language: language), systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(theme.primary)
                        Text(AppText.string("testing.allFinished.body", language: language))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                        OpenJumpPrimaryButton(title: AppText.string("testing.complete", language: language), systemImage: "checkmark") {
                            confirmFinish = .complete
                        }
                    }
                }
            } else if let current = currentProgress, !current.isOmitted {
                OpenJumpCard(surface: .container, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                        HStack(spacing: OpenJumpSpacing.md) {
                            AthleteAvatarView(name: current.athleteName, key: athleteMap[current.participant.athleteID]?.avatarKey, size: 46)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: current.athleteName)
                                    .font(.headline)
                                    .foregroundStyle(theme.onSurface)
                                Text("\(current.completedAttempts)/\(current.targetAttempts)")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(theme.primary)
                                    .accessibilityIdentifier("testing.currentProgress")
                            }
                            Spacer()
                        }
                        OpenJumpPrimaryButton(
                            title: AppText.string("testing.measureNow", language: language),
                            systemImage: "figure.run",
                            disabled: busy
                        ) {
                            measureNow()
                        }
                        .accessibilityIdentifier("testing.measureNow")
                    }
                }
            }

            if !allFinished {
                HStack(spacing: OpenJumpSpacing.sm) {
                    Button {
                        Task { await navigate(direction: -1) }
                    } label: {
                        Label(AppText.string("testing.previous", language: language), systemImage: "chevron.left")
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .disabled(busy || !canGoPrevious)
                    .accessibilityIdentifier("testing.previous")

                    Button {
                        if let currentProgress, !currentProgress.isOmitted {
                            pendingSkip = currentProgress
                        }
                    } label: {
                        Label(AppText.string("testing.skip", language: language), systemImage: "forward.end")
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .disabled(busy || currentProgress == nil || currentProgress?.isOmitted == true)
                    .accessibilityIdentifier("testing.skip")

                    Button {
                        Task { await navigate(direction: 1) }
                    } label: {
                        Label(AppText.string("testing.next", language: language), systemImage: "chevron.right")
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .disabled(busy || !canGoNext)
                    .accessibilityIdentifier("testing.next")
                }
            }
        }
    }

    private func participantsSection(_ session: TestingSession, analytics: TestingSessionAnalytics) -> some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(AppText.string("testing.participants", language: language))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            OpenJumpCard(surface: .low, padding: 0, cornerRadius: OpenJumpRadius.lg) {
                VStack(spacing: 0) {
                    ForEach(Array(analytics.athleteSummaries.enumerated()), id: \.element.id) { idx, entry in
                        if idx > 0 {
                            Divider().padding(.horizontal, OpenJumpSpacing.md)
                                .overlay(theme.outlineVariant.opacity(0.35))
                        }
                        participantRow(entry, session: session, analytics: analytics)
                    }
                }
            }
        }
    }

    private func participantRow(
        _ entry: TestingSessionAthleteSummary,
        session: TestingSession,
        analytics: TestingSessionAnalytics
    ) -> some View {
        let isCurrent = session.status == .active && entry.progress.participant.ordinal == session.currentOrdinal && !entry.progress.isOmitted
        return VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
            HStack(spacing: OpenJumpSpacing.sm) {
                Image(systemName: participantIcon(entry.progress, session: session))
                    .foregroundStyle(participantColor(entry.progress, session: session))
                AthleteAvatarView(name: entry.progress.athleteName, key: athleteMap[entry.progress.participant.athleteID]?.avatarKey, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: entry.progress.athleteName)
                        .font(.subheadline.weight(isCurrent ? .bold : .medium))
                        .foregroundStyle(theme.onSurface)
                    Text(verbatim: "\(entry.progress.completedAttempts)/\(entry.progress.targetAttempts) · \(participantStatusText(entry.progress))")
                        .font(.caption2)
                        .foregroundStyle(theme.onSurfaceVariant)
                }
                Spacer()
                if entry.progress.isOmitted && session.status == .active {
                    Button(AppText.string("testing.unskip", language: language)) {
                        Task { await unskip(entry.progress) }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.primary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 32)
                    .background(theme.primaryContainer.opacity(0.55), in: Capsule())
                } else if let best = entry.bestValue {
                    Text(verbatim: formatPrimaryValue(best, key: entry.metricKey ?? analytics.metricKey, unit: entry.metricUnit ?? analytics.metricUnit))
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(theme.primary)
                }
            }
            if !entry.measurements.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(entry.measurements) { m in
                            let valText = ProtocolPresentation.primaryMetric(in: m.metrics, protocolKey: m.protocolKey)
                                .map { formattedMetric($0, units: units, locale: locale) } ?? "—"
                            Button {
                                selectedMeasurement = m
                            } label: {
                                Text(verbatim: valText)
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(theme.onSurface)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(theme.surfaceContainerHigh, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.leading, 56)
                }
            }
        }
        .padding(.horizontal, OpenJumpSpacing.md)
        .padding(.vertical, OpenJumpSpacing.sm)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .background(isCurrent ? theme.primaryContainer.opacity(0.25) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            guard session.status == .active, !entry.progress.isOmitted, !busy else { return }
            Task { await selectParticipant(entry.progress) }
        }
        .accessibilityIdentifier("testing.participant.\(entry.id.uuidString)")
    }

    private func rankingAndSummarySection(_ session: TestingSession, analytics: TestingSessionAnalytics) -> some View {
        let best = analytics.groupBest ?? 1
        return VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(AppText.string("testing.ranking", language: language))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            HStack(spacing: OpenJumpSpacing.sm) {
                statBox(labelKey: "comparison.best", value: analytics.groupBest.map { formatPrimaryValue($0, key: analytics.metricKey, unit: analytics.metricUnit) } ?? "—")
                statBox(labelKey: "comparison.average", value: analytics.groupMean.map { formatPrimaryValue($0, key: analytics.metricKey, unit: analytics.metricUnit) } ?? "—")
                statBox(labelKey: "profiles.consistency", value: analytics.groupCVPercent.map { $0.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + "%" } ?? "—")
            }

            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                VStack(spacing: OpenJumpSpacing.sm) {
                    ForEach(Array(analytics.rankedSummaries.filter { $0.bestValue != nil }.enumerated()), id: \.element.id) { idx, entry in
                        let val = entry.bestValue ?? 0
                        let fraction = best > 0 ? max(0.05, min(1.0, val / best)) : 0
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(verbatim: "\(idx + 1). \(entry.progress.athleteName)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.onSurface)
                                Spacer()
                                Text(verbatim: formatPrimaryValue(val, key: entry.metricKey ?? analytics.metricKey, unit: entry.metricUnit ?? analytics.metricUnit))
                                    .font(.caption.bold().monospacedDigit())
                                    .foregroundStyle(idx == 0 ? theme.primary : theme.onSurface)
                            }
                            GeometryReader { geo in
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(idx == 0 ? theme.primary : theme.primary.opacity(0.45))
                                    .frame(width: geo.size.width * fraction, height: 8)
                            }
                            .frame(height: 8)
                        }
                    }
                }
            }

            HStack(spacing: OpenJumpSpacing.sm) {
                OpenJumpSecondaryButton(title: AppText.string("report.export", language: language), systemImage: "doc.richtext") {
                    showReport = true
                }
                OpenJumpSecondaryButton(title: AppText.string("common.exportCSV", language: language), systemImage: "tablecells") {
                    exportCSV(session: session, analytics: analytics)
                }
            }
        }
    }

    private func statBox(labelKey: String, value: String) -> some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(AppText.string(labelKey, language: language))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.onSurfaceVariant)
                    .lineLimit(1)
                Text(verbatim: value)
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(theme.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func participantIcon(_ entry: TestingParticipantProgress, session: TestingSession) -> String {
        if entry.isOmitted { return "forward.end.fill" }
        if entry.isComplete { return "checkmark.circle.fill" }
        if entry.participant.ordinal == session.currentOrdinal { return "play.circle.fill" }
        return "circle"
    }

    private func participantColor(_ entry: TestingParticipantProgress, session: TestingSession) -> Color {
        if entry.isOmitted { return .secondary }
        if entry.isComplete { return accentColor }
        if entry.participant.ordinal == session.currentOrdinal { return accentColor }
        return .secondary
    }

    private func participantStatusText(_ entry: TestingParticipantProgress) -> String {
        if entry.isOmitted { return AppText.string("testing.omitted", language: language) }
        if entry.isComplete { return AppText.string("testing.completed", language: language) }
        return AppText.string("testing.pending", language: language)
    }

    private func finishButtons(_ session: TestingSession) -> some View {
        HStack(spacing: OpenJumpSpacing.sm) {
            Button {
                confirmFinish = .complete
            } label: {
                Text(AppText.string("testing.complete", language: language))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.borderedProminent).tint(accentColor)
            .disabled(busy)
            .accessibilityIdentifier("testing.completeSession")
            Button(role: .destructive) {
                confirmFinish = .cancel
            } label: {
                Text(AppText.string("testing.cancel", language: language))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.bordered)
            .disabled(busy)
            .accessibilityIdentifier("testing.cancelSession")
        }
    }

    private func formatPrimaryValue(_ value: Double, key: String?, unit: String?) -> String {
        if let key, let unit, let metric = try? SavedMetric(key: key, unit: unit, value: value, ordinal: 0) {
            return formattedMetric(metric, units: units, locale: locale)
        }
        return value.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
    }

    // MARK: - Actions

    private func load() async {
        guard let store = state.store else { return }
        athleteMap = Dictionary(uniqueKeysWithValues: state.athletes.map { ($0.id, $0) })
        do {
            let loadedSession = try await store.testingSession(id: sessionID)
            async let loadedProgress = store.testingSessionProgress(sessionID: sessionID)
            async let loadedMeasurements = store.testingSessionMeasurements(sessionID: sessionID)
            session = loadedSession
            progress = (try? await loadedProgress) ?? []
            measurements = (try? await loadedMeasurements) ?? []
            errorText = nil
        } catch {
            session = nil
            errorText = AppText.string("error.database", language: language)
        }
    }

    private func selectParticipant(_ entry: TestingParticipantProgress) async {
        guard let store = state.store else { return }
        busy = true
        defer { busy = false }
        _ = try? await store.setCurrentTestingOrdinal(sessionID: sessionID, ordinal: entry.participant.ordinal)
        await load()
    }

    private func navigate(direction: Int) async {
        guard let store = state.store, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if direction > 0 {
                _ = try await store.nextTestingParticipant(sessionID: sessionID)
            } else {
                _ = try await store.previousTestingParticipant(sessionID: sessionID)
            }
            await load()
        } catch {
            errorText = displayError(error, language: language)
        }
    }

    private func skip(_ entry: TestingParticipantProgress) async {
        guard let store = state.store, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await store.skipTestingParticipant(sessionID: sessionID, athleteID: entry.participant.athleteID)
            state.historyDidCommit()
            await load()
        } catch {
            errorText = displayError(error, language: language)
        }
    }

    private func unskip(_ entry: TestingParticipantProgress) async {
        guard let store = state.store, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await store.unskipTestingParticipant(sessionID: sessionID, athleteID: entry.participant.athleteID)
            state.historyDidCommit()
            await load()
        } catch {
            errorText = displayError(error, language: language)
        }
    }

    private func measureNow() {
        guard let session, TemporalJumpDraft.supportedProtocols.contains(session.protocolKey),
              let currentProgress, !currentProgress.isOmitted else { return }
        state.pendingTestingSetup = session
        state.preferences.selectedAthleteID = currentProgress.participant.athleteID
        state.activeTestingSessionID = sessionID
        state.lastTestingPostRecordOutcome = nil
        state.testingRecordError = nil
        state.activeTestingContext = ActiveTestingContext(
            session: session,
            participant: currentProgress,
            completedParticipants: progress.filter { $0.isComplete || $0.isOmitted }.count,
            totalParticipants: progress.count
        )
        state.jumpTabRequested = true
        if embeddedInNavigationStack { dismiss() }
    }

    private func finish(_ kind: FinishKind) async {
        guard let store = state.store, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            switch kind {
            case .complete: _ = try await store.completeTestingSession(sessionID: sessionID)
            case .cancel: _ = try await store.cancelTestingSession(sessionID: sessionID)
            }
            if state.activeTestingSessionID == sessionID {
                state.clearActiveTestingSession()
            }
            state.historyDidCommit()
            confirmFinish = nil
            onChanged()
            await load()
        } catch {
            errorText = displayError(error, language: language)
        }
    }

    private func deleteCurrentSession() async {
        guard let store = state.store else { return }
        _ = try? await store.deleteTestingSession(sessionID: sessionID)
        if state.activeTestingSessionID == sessionID {
            state.clearActiveTestingSession()
        }
        state.historyDidCommit()
        onChanged()
        dismiss()
    }

    private func exportCSV(session: TestingSession, analytics: TestingSessionAnalytics) {
        let csv = TestingSessionCsvExport.write(
            session: session,
            analytics: analytics,
            protocolTitle: AppText.string(session.protocolKey.titleKey, language: language)
        )
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenJump-testing-\(Int(Date().timeIntervalSince1970)).csv")
        if (try? csv.data(using: .utf8)?.write(to: url, options: .atomic)) != nil {
            csvShareURL = url
        }
    }
}
#endif
