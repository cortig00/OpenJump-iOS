#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import OpenJumpCore

/// Athlete groups list with tonal cards, avatar previews, detail navigation,
/// and swipe shortcuts for starting testing or archiving.
struct GroupsView: View {
    @ObservedObject var state: AppState
    var embeddedInNavigationStack: Bool = true
    var onOpenGroup: ((AthleteGroup) -> Void)? = nil
    var onStartTesting: ((AthleteGroup) -> Void)? = nil

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.dismiss) private var dismiss

    @State private var summaries: [AthleteGroupSummary] = []
    @State private var membersByGroup: [UUID: [Athlete]] = [:]
    @State private var showArchived = false
    @State private var activeSheet: GroupsSheet?
    @State private var nextSheet: GroupsSheet?
    @State private var pendingArchive: AthleteGroup?
    @State private var error: String?
    @State private var loading = true

    private enum GroupsSheet: Identifiable {
        case sessions
        case createTesting(AthleteGroup)
        case openTesting(TestingSession)
        case createGroup
        case detailGroup(AthleteGroup)

        var id: String {
            switch self {
            case .sessions: return "sessions"
            case .createTesting(let group): return "createTesting-\(group.id.uuidString)"
            case .openTesting(let session): return "openTesting-\(session.id.uuidString)"
            case .createGroup: return "createGroup"
            case .detailGroup(let group): return "detailGroup-\(group.id.uuidString)"
            }
        }
    }

    private var language: AppLanguage { state.preferences.language }

    private var activeGroups: [AthleteGroupSummary] {
        summaries.filter { $0.group.archivedAt == nil }
    }

    var body: some View {
        if embeddedInNavigationStack {
            NavigationStack {
                groupsContent
            }
        } else {
            groupsContent
        }
    }

    private var groupsContent: some View {
        let visibleGroups = showArchived ? summaries.filter { $0.group.archivedAt != nil } : activeGroups
        return VStack(spacing: OpenJumpSpacing.sm) {
            Picker(AppText.string("groups.title", language: language), selection: $showArchived) {
                Text(AppText.string("profiles.active", language: language)).tag(false)
                Text(AppText.string("profiles.archived", language: language)).tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.top, OpenJumpSpacing.xs)
            .accessibilityIdentifier("groups.scope")

            Group {
                if loading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if visibleGroups.isEmpty {
                    OpenJumpEmptyState(
                        title: AppText.string(showArchived ? "groups.archivedEmpty" : "groups.empty", language: language),
                        systemImage: showArchived ? "archivebox" : "person.3",
                        description: Text(AppText.string(showArchived ? "groups.archivedHint" : "groups.emptyHint", language: language))
                    ) {
                        if !showArchived {
                            OpenJumpPrimaryButton(title: AppText.string("groups.new", language: language), systemImage: "plus") {
                                activeSheet = .createGroup
                            }
                            .accessibilityIdentifier("groups.empty.add")
                        }
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: OpenJumpSpacing.sm) {
                            ForEach(visibleGroups) { summary in
                                groupCard(summary)
                            }
                        }
                        .padding(.horizontal, OpenJumpSpacing.lg)
                        .padding(.bottom, OpenJumpSpacing.xl)
                        .frame(maxWidth: 680)
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(theme.onSurface)
                    }
                }
            }
        }
        .background(theme.background.ignoresSafeArea())
        .openJumpNavigationBar(title: AppText.string("groups.title", language: language))
        .toolbar {
            if embeddedInNavigationStack {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { activeSheet = .sessions } label: {
                        Label(AppText.string("testing.title", language: language), systemImage: "checklist")
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("groups.testingSessions")
                }
            }
            if !showArchived {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { activeSheet = .createGroup } label: {
                        Label(AppText.string("groups.new", language: language), systemImage: "plus")
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("groups.add")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let error {
                Text(verbatim: error).font(.footnote).foregroundStyle(.red).padding()
            }
        }
        .task(id: state.historyRevision) { await load() }
        .onChange(of: state.jumpTabRequested) { requested in
            if requested && embeddedInNavigationStack { dismiss() }
        }
        .sheet(item: $activeSheet, onDismiss: {
            if let nextSheet {
                self.nextSheet = nil
                activeSheet = nextSheet
            }
        }) { sheet in
            switch sheet {
            case .sessions:
                NavigationStack {
                    TestingSessionsView(state: state, activeGroups: activeGroups) { selection in
                        showArchived = false
                        if let selection {
                            nextSheet = selection.activeMemberCount > 0
                                ? .createTesting(selection.group) : .detailGroup(selection.group)
                        } else {
                            nextSheet = .createGroup
                        }
                        activeSheet = nil
                    }
                }
            case .createTesting(let group):
                TestingSessionCreatorView(state: state, group: group) { session in
                    nextSheet = .openTesting(session)
                }
            case .openTesting(let session):
                TestingSessionDetailView(state: state, sessionID: session.id) {
                    Task { await load() }
                }
            case .createGroup:
                GroupEditorView(state: state, group: nil) { Task { await load() } }
            case .detailGroup(let group):
                NavigationStack {
                    GroupDetailView(
                        state: state,
                        groupID: group.id,
                        onStartTesting: { g in nextSheet = .createTesting(g); activeSheet = nil },
                        onCompareGroup: { _ in activeSheet = nil },
                        onOpenHistory: { _ in activeSheet = nil },
                        onOpenAthlete: nil,
                        onOpenTestingSession: nil
                    )
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(AppText.string("common.close", language: language)) { activeSheet = nil }
                        }
                    }
                }
            }
        }
        .alert(
            AppText.string(pendingArchive?.archivedAt == nil ? "groups.archive" : "groups.restore", language: language),
            isPresented: Binding(
                get: { pendingArchive != nil },
                set: { if !$0 { pendingArchive = nil } }
            )
        ) {
            if let pendingArchive {
                let archive = pendingArchive.archivedAt == nil
                Button(
                    AppText.string(archive ? "groups.archive" : "groups.restore", language: language),
                    role: archive ? .destructive : nil
                ) {
                    Task { await setArchived(pendingArchive, archived: archive) }
                }
            }
            Button(AppText.string("common.cancel", language: language), role: .cancel) {}
        }
    }

    private func groupCard(_ summary: AthleteGroupSummary) -> some View {
        let members = membersByGroup[summary.group.id] ?? []
        return Button {
            if let onOpenGroup {
                onOpenGroup(summary.group)
            } else {
                activeSheet = .detailGroup(summary.group)
            }
        } label: {
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                HStack(spacing: OpenJumpSpacing.md) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: OpenJumpSpacing.xs) {
                            Text(verbatim: summary.group.name)
                                .font(.headline)
                                .foregroundStyle(theme.onSurface)
                                .lineLimit(2)
                        }
                        if let notes = summary.group.notes, !notes.isEmpty {
                            Text(verbatim: notes)
                                .font(.caption)
                                .foregroundStyle(theme.onSurfaceVariant)
                                .lineLimit(2)
                        }
                        HStack(spacing: OpenJumpSpacing.sm) {
                            if !members.isEmpty {
                                HStack(spacing: -8) {
                                    ForEach(members.prefix(4)) { member in
                                        AthleteAvatarView(name: member.name, key: member.avatarKey, size: 24)
                                            .overlay(Circle().stroke(theme.surfaceContainerLow, lineWidth: 1.5))
                                    }
                                }
                            }
                            Text("\(summary.activeMemberCount) · \(AppText.string("groups.activeMembers", language: language))")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(theme.onSurfaceVariant)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.onSurfaceVariant.opacity(0.6))
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if summary.group.archivedAt == nil, summary.activeMemberCount > 0 {
                Button {
                    if let onStartTesting {
                        onStartTesting(summary.group)
                    } else {
                        activeSheet = .createTesting(summary.group)
                    }
                } label: {
                    Label(AppText.string("testing.start", language: language), systemImage: "checklist")
                }
            }
            Button(role: summary.group.archivedAt == nil ? .destructive : nil) {
                pendingArchive = summary.group
            } label: {
                Label(
                    AppText.string(summary.group.archivedAt == nil ? "groups.archive" : "groups.restore", language: language),
                    systemImage: summary.group.archivedAt == nil ? "archivebox" : "arrow.uturn.backward"
                )
            }
        }
        .accessibilityIdentifier("group.row.\(summary.group.id.uuidString)")
    }

    private func load() async {
        guard let store = state.store else { return }
        loading = summaries.isEmpty
        do {
            let loaded = try await store.groupsWithActiveMemberCount(includeArchived: true)
            var memberPreview: [UUID: [Athlete]] = [:]
            for s in loaded {
                memberPreview[s.group.id] = (try? await store.groupMembers(groupID: s.group.id, includeArchived: false)) ?? []
            }
            summaries = loaded
            membersByGroup = memberPreview
        } catch {
            self.error = displayError(error, language: language)
        }
        loading = false
    }

    private func setArchived(_ group: AthleteGroup, archived: Bool) async {
        guard let store = state.store else { return }
        do {
            try await store.setGroupArchived(group.id, archived: archived)
            state.historyDidCommit()
            pendingArchive = nil
            await load()
        } catch {
            self.error = displayError(error, language: language)
        }
    }
}

/// Rich tonal Group Detail view with quick actions (Start testing, Compare,
/// History, Group PDF report), member list, and recent testing sessions.
struct GroupDetailView: View {
    @ObservedObject var state: AppState
    let groupID: UUID
    var onStartTesting: ((AthleteGroup) -> Void)? = nil
    var onCompareGroup: ((UUID) -> Void)? = nil
    var onOpenHistory: ((UUID) -> Void)? = nil
    var onOpenAthlete: ((Athlete) -> Void)? = nil
    var onOpenTestingSession: ((UUID) -> Void)? = nil

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor

    @State private var group: AthleteGroup?
    @State private var members: [Athlete] = []
    @State private var sessions: [TestingSessionSummary] = []
    @State private var showEditor = false
    @State private var showReport = false
    @State private var loading = true

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                if loading && group == nil {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 160)
                } else if let group {
                    headerCard(group)
                    actionsGrid(group)
                    membersSection
                    if !sessions.isEmpty {
                        sessionsSection
                    }
                } else {
                    OpenJumpEmptyState(
                        title: AppText.string("groups.empty", language: language),
                        systemImage: "person.3"
                    )
                }
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.vertical, OpenJumpSpacing.md)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .foregroundStyle(theme.onSurface)
        }
        .background(theme.background.ignoresSafeArea())
        .openJumpNavigationBar(title: group?.name ?? AppText.string("groups.title", language: language))
        .toolbar {
            if group != nil {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(AppText.string("groups.edit", language: language)) {
                        showEditor = true
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("group.detail.edit")
                }
            }
        }
        .task(id: "\(groupID.uuidString)-\(state.historyRevision)") { await load() }
        .sheet(isPresented: $showEditor) {
            if let group {
                GroupEditorView(state: state, group: group) {
                    Task { await load() }
                }
            }
        }
        .sheet(isPresented: $showReport) {
            if let group {
                GroupReportSheet(state: state, group: group)
            }
        }
    }

    private func headerCard(_ group: AthleteGroup) -> some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.xl) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                HStack(spacing: OpenJumpSpacing.md) {
                    OpenJumpIconBadge(systemImage: "person.3", size: 48, iconSize: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: group.name)
                            .font(.title3.bold())
                            .foregroundStyle(theme.onSurface)
                        Text("\(members.count) · \(AppText.string("groups.activeMembers", language: language))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primary)
                    }
                    Spacer()
                }
                if let notes = group.notes, !notes.isEmpty {
                    Text(verbatim: notes)
                        .font(.subheadline)
                        .foregroundStyle(theme.onSurfaceVariant)
                }
            }
        }
    }

    private func actionsGrid(_ group: AthleteGroup) -> some View {
        VStack(spacing: OpenJumpSpacing.sm) {
            OpenJumpPrimaryButton(
                title: AppText.string("testing.start", language: language),
                systemImage: "checklist",
                disabled: group.archivedAt != nil || members.isEmpty
            ) {
                onStartTesting?(group)
            }
            .accessibilityIdentifier("group.detail.startTesting")

            HStack(spacing: OpenJumpSpacing.sm) {
                compactActionButton(titleKey: "comparison.title", icon: "chart.bar.xaxis", disabled: members.count < 2) {
                    onCompareGroup?(group.id)
                }
                compactActionButton(titleKey: "tab.history", icon: "clock", disabled: false) {
                    onOpenHistory?(group.id)
                }
                compactActionButton(titleKey: "report.shortLabel", icon: "doc.richtext", disabled: members.isEmpty) {
                    showReport = true
                }
            }
        }
    }

    private func compactActionButton(titleKey: String, icon: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                Text(AppText.string(titleKey, language: language))
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(disabled ? theme.onSurfaceVariant.opacity(0.5) : theme.primary)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    .stroke(theme.outlineVariant.opacity(0.35), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private var membersSection: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(AppText.string("groups.members", language: language))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if members.isEmpty {
                OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                    HStack {
                        Text(AppText.string("testing.needsMembers", language: language))
                            .font(.subheadline)
                            .foregroundStyle(theme.onSurfaceVariant)
                        Spacer()
                        Button(AppText.string("testing.addMembers", language: language)) {
                            showEditor = true
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.primary)
                    }
                }
            } else {
                OpenJumpCard(surface: .low, padding: 0, cornerRadius: OpenJumpRadius.lg) {
                    VStack(spacing: 0) {
                        ForEach(Array(members.enumerated()), id: \.element.id) { idx, member in
                            if idx > 0 {
                                Divider().padding(.horizontal, OpenJumpSpacing.md)
                                    .overlay(theme.outlineVariant.opacity(0.35))
                            }
                            Button {
                                onOpenAthlete?(member)
                            } label: {
                                HStack(spacing: OpenJumpSpacing.md) {
                                    AthleteAvatarView(name: member.name, key: member.avatarKey, size: 38)
                                    Text(verbatim: member.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(theme.onSurface)
                                    Spacer()
                                    if onOpenAthlete != nil {
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(theme.onSurfaceVariant.opacity(0.6))
                                    }
                                }
                                .padding(.horizontal, OpenJumpSpacing.md)
                                .padding(.vertical, OpenJumpSpacing.sm)
                                .frame(minHeight: 54)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var sessionsSection: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(AppText.string("testing.title", language: language))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(sessions.prefix(5)) { summary in
                Button {
                    onOpenTestingSession?(summary.session.id)
                } label: {
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                        HStack(spacing: OpenJumpSpacing.md) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(AppText.string(summary.session.protocolKey.titleKey, language: language))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.onSurface)
                                Text(summary.session.createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)))
                                    .font(.caption)
                                    .foregroundStyle(theme.onSurfaceVariant)
                            }
                            Spacer()
                            Text(verbatim: "\(summary.finishedParticipantCount)/\(summary.participantCount)")
                                .font(.caption.bold().monospacedDigit())
                                .foregroundStyle(theme.primary)
                            if onOpenTestingSession != nil {
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(theme.onSurfaceVariant.opacity(0.6))
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func load() async {
        guard let store = state.store else { loading = false; return }
        loading = true
        let allGroups = (try? await store.groups(includeArchived: true)) ?? []
        group = allGroups.first { $0.id == groupID }
        members = (try? await store.groupMembers(groupID: groupID, includeArchived: false)) ?? []
        sessions = (try? await store.testingSessionSummaries(activeOnly: false, groupID: groupID)) ?? []
        loading = false
    }
}

/// Create/edit one group with tonal UI, search, avatars, Select All/None,
/// notes character counter, discard confirmation, and ghost-member fix.
struct GroupEditorView: View {
    @ObservedObject var state: AppState
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.dismiss) private var dismiss
    let group: AthleteGroup?
    let onSaved: () -> Void

    @State private var name = ""
    @State private var notes = ""
    @State private var selectedIDs = Set<UUID>()
    @State private var initialName = ""
    @State private var initialNotes = ""
    @State private var initialSelectedIDs = Set<UUID>()
    @State private var memberQuery = ""
    @State private var loadedMembers = false
    @State private var saving = false
    @State private var confirmArchive = false
    @State private var confirmDiscard = false
    @State private var error: String?

    private var language: AppLanguage { state.preferences.language }
    private var activeAthletes: [Athlete] { state.athletes.filter { $0.archivedAt == nil } }
    private var filteredAthletes: [Athlete] {
        let trimmed = memberQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return activeAthletes }
        return activeAthletes.filter {
            $0.name.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isDirty: Bool {
        name != initialName || notes != initialNotes || selectedIDs != initialSelectedIDs
    }
    private var isValid: Bool {
        !trimmedName.isEmpty && trimmedName.count <= 120 && notes.count <= 500
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.xl) {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(AppText.string("groups.name", language: language))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.onSurfaceVariant)
                                TextField(
                                    "",
                                    text: $name,
                                    prompt: Text(AppText.string("groups.name", language: language))
                                        .foregroundColor(theme.onSurfaceVariant)
                                )
                                    .foregroundStyle(theme.onSurface)
                                    .tint(theme.primary)
                                    .padding(.horizontal, OpenJumpSpacing.md)
                                    .frame(minHeight: 48)
                                    .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                                            .stroke(theme.outlineVariant.opacity(0.65), lineWidth: 1)
                                    )
                                    .accessibilityIdentifier("group.name")
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(AppText.string("groups.notes", language: language))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.onSurfaceVariant)
                                    Spacer()
                                    Text(verbatim: "\(notes.count)/500")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(notes.count > 500 ? theme.error : theme.onSurfaceVariant)
                                }
                                TextField(
                                    "",
                                    text: $notes,
                                    prompt: Text(AppText.string("groups.notes", language: language))
                                        .foregroundColor(theme.onSurfaceVariant),
                                    axis: .vertical
                                )
                                    .lineLimit(2...4)
                                    .foregroundStyle(theme.onSurface)
                                    .tint(theme.primary)
                                    .padding(OpenJumpSpacing.md)
                                    .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                                            .stroke(theme.outlineVariant.opacity(0.65), lineWidth: 1)
                                    )
                                    .accessibilityIdentifier("group.notes")
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                        HStack {
                            Text("\(AppText.string("groups.members", language: language)) (\(selectedIDs.count))")
                                .font(.headline)
                            Spacer()
                            if !activeAthletes.isEmpty {
                                let allSelected = activeAthletes.allSatisfy { selectedIDs.contains($0.id) }
                                Button(AppText.string(allSelected ? "groups.selectNone" : "groups.selectAll", language: language)) {
                                    if allSelected {
                                        selectedIDs.removeAll()
                                    } else {
                                        selectedIDs = Set(activeAthletes.map(\.id))
                                    }
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.primary)
                            }
                        }

                        if activeAthletes.count > 5 {
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass").foregroundStyle(theme.onSurfaceVariant)
                                TextField(
                                    "",
                                    text: $memberQuery,
                                    prompt: Text(AppText.string("profiles.search", language: language))
                                        .foregroundColor(theme.onSurfaceVariant)
                                )
                                    .foregroundStyle(theme.onSurface)
                                    .tint(theme.primary)
                                    .autocorrectionDisabled()
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 40)
                            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(theme.outlineVariant.opacity(0.65), lineWidth: 1)
                            )
                        }

                        if activeAthletes.isEmpty {
                            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                                Text(AppText.string("team.emptyRoster", language: language))
                                    .font(.subheadline)
                                    .foregroundStyle(theme.onSurfaceVariant)
                            }
                        } else {
                            OpenJumpCard(surface: .low, padding: 0, cornerRadius: OpenJumpRadius.lg) {
                                VStack(spacing: 0) {
                                    ForEach(Array(filteredAthletes.enumerated()), id: \.element.id) { idx, athlete in
                                        if idx > 0 {
                                            Divider().padding(.horizontal, OpenJumpSpacing.md)
                                                .overlay(theme.outlineVariant.opacity(0.35))
                                        }
                                        let isMember = selectedIDs.contains(athlete.id)
                                        Button {
                                            if isMember { selectedIDs.remove(athlete.id) }
                                            else { selectedIDs.insert(athlete.id) }
                                        } label: {
                                            HStack(spacing: OpenJumpSpacing.md) {
                                                AthleteAvatarView(name: athlete.name, key: athlete.avatarKey, size: 36)
                                                Text(verbatim: athlete.name)
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(theme.onSurface)
                                                Spacer()
                                                Image(systemName: isMember ? "checkmark.circle.fill" : "circle")
                                                    .font(.title3)
                                                    .foregroundStyle(isMember ? accentColor : theme.onSurfaceVariant.opacity(0.55))
                                            }
                                            .padding(.horizontal, OpenJumpSpacing.md)
                                            .frame(minHeight: 52)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityIdentifier("group.member.\(athlete.id.uuidString)")
                                        .accessibilityAddTraits(isMember ? [.isSelected] : [])
                                    }
                                }
                            }
                        }
                    }

                    if let group {
                        Button {
                            if group.archivedAt == nil {
                                confirmArchive = true
                            } else {
                                Task { await setArchived(false) }
                            }
                        } label: {
                            Text(AppText.string(group.archivedAt == nil ? "groups.archive" : "groups.restore", language: language))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(group.archivedAt == nil ? theme.error : theme.primary)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(group.archivedAt == nil ? "group.archive" : "group.restore")
                    }

                    if let error {
                        Text(verbatim: error).font(.footnote).foregroundStyle(theme.error)
                    }
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.vertical, OpenJumpSpacing.md)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .foregroundStyle(theme.onSurface)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.background.ignoresSafeArea())
            .openJumpNavigationBar(title: AppText.string(group == nil ? "groups.new" : "groups.edit", language: language))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.cancel", language: language)) {
                        if isDirty { confirmDiscard = true } else { dismiss() }
                    }
                    .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppText.string("common.save", language: language)) {
                        Task { await save() }
                    }
                    .disabled(saving || !isValid)
                    .accessibilityIdentifier("group.save")
                }
            }
            .interactiveDismissDisabled(saving || isDirty)
            .task { await loadMembersIfEditing() }
            .alert(
                AppText.string("profiles.discardTitle", language: language),
                isPresented: $confirmDiscard
            ) {
                Button(AppText.string("common.discard", language: language), role: .destructive) { dismiss() }
                Button(AppText.string("common.cancel", language: language), role: .cancel) {}
            } message: {
                Text(AppText.string("profiles.discardBody", language: language))
            }
            .alert(
                AppText.string("groups.archive", language: language),
                isPresented: $confirmArchive
            ) {
                Button(AppText.string("groups.archive", language: language), role: .destructive) {
                    Task { await setArchived(true) }
                }
                Button(AppText.string("common.cancel", language: language), role: .cancel) {}
            }
        }
    }

    private func loadMembersIfEditing() async {
        guard !loadedMembers else { return }
        if let group {
            name = group.name
            notes = group.notes ?? ""
            initialName = name
            initialNotes = notes
            if let store = state.store,
               let members = try? await store.groupMembers(groupID: group.id, includeArchived: false) {
                let ids = Set(members.map(\.id))
                selectedIDs = ids
                initialSelectedIDs = ids
            }
        }
        loadedMembers = true
    }

    private func save() async {
        guard let store = state.store, !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let cleanNotes = notes.isEmpty ? nil : notes
            if let group {
                let updated = try AthleteGroup(
                    id: group.id, name: trimmedName, notes: cleanNotes,
                    createdAt: group.createdAt, updatedAt: Date(), archivedAt: group.archivedAt
                )
                _ = try await store.updateGroup(updated, memberIDs: Array(selectedIDs))
            } else {
                _ = try await store.createGroup(
                    name: trimmedName, notes: cleanNotes, memberIDs: Array(selectedIDs)
                )
            }
            state.historyDidCommit()
            onSaved()
            dismiss()
        } catch {
            self.error = displayError(error, language: language)
        }
    }

    private func setArchived(_ archived: Bool) async {
        guard let group, let store = state.store else { return }
        do {
            try await store.setGroupArchived(group.id, archived: archived)
            state.historyDidCommit()
            onSaved()
            dismiss()
        } catch {
            self.error = displayError(error, language: language)
        }
    }
}

/// Backup import/restore sheet (Slice 4D): pick a JSON backup, auto-detect
/// Apple v1/v2 vs Android, preview counts, explicit confirmation, run,
/// and show the resulting report.
struct BackupRestoreView: View {
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var showImporter = false
    @State private var pendingURL: URL?
    @State private var pendingDirectory: URL?
    @State private var pendingKind: BackupSourceKind?
    @State private var pendingPreview: BackupPreviewSummary?
    @State private var pendingHasVideoSection = false
    @State private var restoreArchivedVideos = true
    @State private var mode: BackupImportMode = .mergeSkippingExisting
    @State private var confirmReplace = false
    @State private var busy = false
    @State private var preparingImport = false
    @State private var importPreparationTask: Task<Void, Never>?
    @State private var viewVisible = true
    @State private var report: BackupImportReport?
    @State private var error: String?

    private var language: AppLanguage { state.preferences.language }

    private var pendingScopeKey: String {
        guard let pendingKind else { return "export.jsonExclusions" }
        if pendingKind == .appleMediaV1 {
            return pendingHasVideoSection ? "export.mediaBackupScopeVideos" : "backup.mediaBackupScope"
        }
        return "export.jsonExclusions"
    }

    private var replaceDialogTitle: String {
        guard let preview = pendingPreview else {
            return AppText.string("backup.replaceWarning", language: language)
        }
        let counts = String(
            format: AppText.string("backup.previewCounts", language: language),
            locale: state.preferences.effectiveLocale,
            preview.athleteCount,
            preview.measurementCount,
            preview.encoderSessionCount
        )
        return "\(counts)\n\n\(AppText.string("backup.replaceWarning", language: language))"
    }

    var body: some View {
        SettingsPage {
            SettingsCard {
                Label("JSON / ZIP · OpenJump", systemImage: "doc.text")
                    .font(.subheadline).foregroundStyle(.secondary)
                if pendingKind == nil {
                    OpenJumpPrimaryButton(
                        title: AppText.string("backup.choose", language: language),
                        systemImage: "folder",
                        disabled: busy || preparingImport
                    ) {
                        showImporter = true
                    }
                    .accessibilityIdentifier("backup.choose")
                } else {
                    OpenJumpSecondaryButton(
                        title: AppText.string("backup.choose", language: language),
                        systemImage: "folder"
                    ) {
                        showImporter = true
                    }
                    .disabled(busy || preparingImport)
                    .accessibilityIdentifier("backup.choose")
                }
            }
            if preparingImport {
                SettingsCard {
                    HStack(spacing: OpenJumpSpacing.sm) {
                        ProgressView()
                        Text(AppText.string("backup.preparing", language: language))
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("backup.preparing")
                }
            }
            if let pendingKind {
                SettingsCard(AppText.string("backup.source", language: language)) {
                    Text(verbatim: sourceLabel(pendingKind))
                        .font(.headline)
                        .accessibilityIdentifier("backup.source")
                    if let preview = pendingPreview {
                        VStack(spacing: 6) {
                            reportRow("export.profiles", preview.athleteCount)
                            reportRow("export.measurements", preview.measurementCount)
                            reportRow("encoder.title", preview.encoderSessionCount)
                            if preview.mobilityCount > 0 { reportRow("backup.mobility", preview.mobilityCount) }
                            if preview.angleAnalysisCount > 0 { reportRow("backup.angles", preview.angleAnalysisCount) }
                            if preview.fvpAssessmentCount > 0 { reportRow("fvp.title", preview.fvpAssessmentCount) }
                            if preview.archivedVideoCount > 0 { reportRow("export.archivedVideos", preview.archivedVideoCount) }
                        }
                        .accessibilityIdentifier("backup.previewCounts")
                    }
                    if pendingKind == .androidV1 {
                        Picker(AppText.string("backup.merge", language: language), selection: $mode) {
                            Text(AppText.string("backup.merge", language: language)).tag(BackupImportMode.mergeSkippingExisting)
                            Text(AppText.string("backup.replace", language: language)).tag(BackupImportMode.replaceAll)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("backup.mode")
                    } else {
                        Text(AppText.string(pendingScopeKey, language: language))
                            .font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if pendingKind == .appleMediaV1, pendingHasVideoSection {
                            Toggle(isOn: $restoreArchivedVideos) {
                                Text(AppText.string("backup.restoreVideos", language: language))
                                    .font(.subheadline.weight(.semibold))
                            }
                            .disabled(busy)
                            .accessibilityIdentifier("backup.restoreVideos")
                            Text(AppText.string("backup.restoreVideosHint", language: language))
                                .font(.footnote).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(AppText.string("backup.replaceWarning", language: language))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    OpenJumpPrimaryButton(
                        title: AppText.string("backup.confirm", language: language),
                        systemImage: "arrow.down.doc",
                        disabled: busy || preparingImport || pendingURL == nil
                    ) {
                        if pendingKind == .androidV1, mode == .replaceAll {
                            confirmReplace = true
                        } else if pendingKind == .appleV1 || pendingKind == .appleV2 || pendingKind == .appleMediaV1 {
                            confirmReplace = true
                        } else {
                            Task { await executeImport() }
                        }
                    }
                    .accessibilityIdentifier("backup.confirm")
                }
            }
            if busy {
                SettingsCard { ProgressView().frame(maxWidth: .infinity) }
            }
            if let report {
                SettingsCard(AppText.string("backup.done", language: language)) {
                    reportRow("tab.profiles", report.athletesImported)
                    reportRow("groups.title", report.groupsImported)
                    reportRow("export.measurements", report.measurementsImported)
                    reportRow("backup.mobility", report.mobilityEvaluationsImported)
                    reportRow("backup.angles", report.angleAnalysesImported)
                    reportRow("backup.templates", report.angleTemplatesImported)
                    if report.testingSessionsImported > 0 {
                        reportRow("testing.title", report.testingSessionsImported)
                    }
                    if report.angleImagesRestored + report.angleImagesReused > 0 {
                        reportRow("export.angleImages", report.angleImagesRestored + report.angleImagesReused)
                    }
                    if report.archivedVideosRestored > 0 {
                        reportRow("export.archivedVideos", report.archivedVideosRestored)
                    }
                    if report.archivedVideosSkipped > 0 {
                        reportRow("backup.videosSkipped", report.archivedVideosSkipped)
                    }
                    reportRow("fvp.title", report.fvpAssessmentsImported)
                    reportRow("encoder.title", report.encoderSessionsImported)
                    let skipped = report.skippedEncoderSessions + report.skippedFvpAssessments
                        + report.skippedTestingSessions + report.skippedLegacyAngleAnalyses
                        + report.skippedUnsupportedAssessments
                    if skipped > 0 {
                        Text(AppText.string("backup.skippedDomains", language: language).replacingOccurrences(of: "%d", with: "\(skipped)"))
                            .font(.footnote).foregroundStyle(.secondary)
                            .accessibilityIdentifier("backup.skipped")
                    }
                    ForEach(report.warnings, id: \.self) { warning in
                        Text(verbatim: warning).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let error {
                SettingsCard {
                    Text(verbatim: error).foregroundStyle(.red)
                        .accessibilityIdentifier("backup.error")
                }
            }
        }
        .navigationTitle(AppText.string("backup.title", language: language))
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json, .zip]) { result in
            handlePickedFile(result)
        }
        .onAppear { viewVisible = true }
        .onDisappear {
            viewVisible = false
            // A running restore keeps ownership of the local temp archive and
            // cleans it when it finishes; only idle/copy-phase state is
            // cancelled and cleaned here.
            if !busy {
                importPreparationTask?.cancel()
                importPreparationTask = nil
                preparingImport = false
                cleanupPendingImport()
                pendingKind = nil
                pendingPreview = nil
                pendingHasVideoSection = false
            }
        }
        .interactiveDismissDisabled(busy || preparingImport)
        .alert(
            replaceDialogTitle,
            isPresented: $confirmReplace
        ) {
            Button(AppText.string("backup.confirm", language: language), role: .destructive) {
                Task { await executeImport() }
            }
            Button(AppText.string("common.cancel", language: language), role: .cancel) {}
        }
    }

    private func reportRow(_ key: String, _ value: Int) -> some View {
        LabeledContent(AppText.string(key, language: language)) {
            Text(value.formatted(.number.locale(state.preferences.effectiveLocale)))
        }
    }

    private func sourceLabel(_ kind: BackupSourceKind) -> String {
        switch kind {
        case .appleV1: return "OpenJump Apple v1"
        case .appleV2: return "OpenJump Apple v2"
        case .appleMediaV1: return "OpenJump Apple media v1 (.zip)"
        case .androidV1: return "OpenJump (.ojbackup.json)"
        }
    }

    private func handlePickedFile(_ result: Result<URL, Error>) {
        guard viewVisible, !busy, !preparingImport else { return }
        cleanupPendingImport()
        pendingKind = nil
        pendingPreview = nil
        pendingHasVideoSection = false
        restoreArchivedVideos = true
        mode = .mergeSkippingExisting
        report = nil
        error = nil
        let url: URL
        switch result {
        case .success(let selected):
            url = selected
        case .failure(let err):
            if (err as NSError).domain == NSCocoaErrorDomain && (err as NSError).code == CocoaError.userCancelled.rawValue {
                return
            }
            self.error = AppText.string("backup.failed", language: language)
            return
        }
        let fm = FileManager.default
        let directory = fm.temporaryDirectory
            .appendingPathComponent("openjump-export-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            self.error = backupErrorMessage(error)
            return
        }
        pendingDirectory = directory
        preparingImport = true
        let scoped = url.startAccessingSecurityScopedResource()
        importPreparationTask?.cancel()
        importPreparationTask = Task {
            do {
                // Copy the security-scoped selection into app temp storage and
                // detect it off-main; large media ZIPs are never read whole.
                let picked = try await Task.detached(priority: .userInitiated) {
                    () -> (URL, BackupSourceKind, BackupPreviewSummary?, Bool) in
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let limits = AppleExportLimits.standard
                    let handle = try FileHandle(forReadingFrom: url)
                    let probe = try handle.read(upToCount: 4) ?? Data()
                    try? handle.close()
                    let isZip = probe.starts(with: [0x50, 0x4B, 0x03, 0x04])
                    let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    let maxZip = Int64(limits.maxMediaBytes) + limits.maxArchivedVideoBytes
                        + Int64(limits.maxBytes) + 8 * 1024 * 1024
                    if Int64(fileSize) > (isZip ? maxZip : Int64(limits.maxBytes)) {
                        throw AppleDataExportError.tooLarge
                    }
                    // Advisory copy preflight: avoid starting a multi-GB copy
                    // when free space is already clearly below archive size
                    // plus the shared safety margin. Unknown capacity proceeds.
                    try StorageSpacePreflight.requireSpace(
                        requiredBytes: Int64(fileSize),
                        availableBytes: DeviceStorage.availableCapacityBytes()
                    )
                    let ext = url.pathExtension.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
                    let localURL = directory.appendingPathComponent("import.\(ext.isEmpty ? "dat" : String(ext.prefix(8)))")
                    try FileManager.default.copyItem(at: url, to: localURL)
                    guard let kind = SQLiteStore.detectBackup(at: localURL) else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    let preview = SQLiteStore.inspectBackup(at: localURL)
                    let hasVideos = preview?.hasVideoSection ?? (
                        kind == .appleMediaV1 && SQLiteStore.mediaBackupHasVideoSection(at: localURL)
                    )
                    return (localURL, kind, preview, hasVideos)
                }.value
                guard !Task.isCancelled else {
                    try? fm.removeItem(at: directory)
                    return
                }
                pendingURL = picked.0
                pendingKind = picked.1
                pendingPreview = picked.2
                pendingHasVideoSection = picked.3
                error = nil
                report = nil
                preparingImport = false
                importPreparationTask = nil
            } catch {
                try? fm.removeItem(at: directory)
                if pendingDirectory == directory { pendingDirectory = nil }
                pendingURL = nil
                pendingKind = nil
                pendingPreview = nil
                pendingHasVideoSection = false
                preparingImport = false
                importPreparationTask = nil
                if !Task.isCancelled { self.error = backupErrorMessage(error) }
            }
        }
    }

    private func cleanupPendingImport() {
        if let directory = pendingDirectory {
            try? FileManager.default.removeItem(at: directory)
        }
        pendingDirectory = nil
        pendingURL = nil
    }

    private func backupErrorMessage(_ error: Error) -> String {
        if StorageFailureClassifier.isOutOfSpace(error) {
            return AppText.string("error.storageFull", language: language)
        }
        if let exportError = error as? AppleDataExportError {
            switch exportError {
            case .tooLarge: return AppText.string("backup.tooLarge", language: language)
            case .mediaUnavailable: return AppText.string("backup.mediaUnavailable", language: language)
            case .invalidSnapshot: return AppText.string("backup.failed", language: language)
            }
        }
        return AppText.string("backup.failed", language: language)
    }

    private func executeImport() async {
        guard let url = pendingURL, let kind = pendingKind, let store = state.store,
              !busy, !preparingImport else { return }
        busy = true
        defer { busy = false }
        do {
            let result: BackupImportReport
            switch kind {
            case .appleV1, .appleV2:
                let data = try await Task.detached(priority: .userInitiated) {
                    try Data(contentsOf: url)
                }.value
                result = try await store.restoreAppleBackup(from: data)
            case .appleMediaV1:
                guard let imageStore = try? PrivateAngleImageStore.defaultStore() else {
                    throw AppleDataExportError.mediaUnavailable
                }
                result = try await store.restoreAppleMediaBackup(
                    from: url,
                    imageStore: imageStore,
                    archivedVideos: ArchivedVideoDirectories(
                        jump: state.savedJumpVideoDirectory,
                        encoder: state.savedEncoderVideoDirectory
                    ),
                    options: AppleMediaRestoreOptions(restoreArchivedVideos: restoreArchivedVideos),
                    availableCapacityBytes: DeviceStorage.availableCapacityBytes()
                )
            case .androidV1:
                let data = try await Task.detached(priority: .userInitiated) {
                    try Data(contentsOf: url)
                }.value
                result = try await store.importAndroidBackup(from: data, mode: mode)
            }
            report = result
            ImageDownsampleCache.shared.removeAll()
            if let imageStore = try? PrivateAngleImageStore.defaultStore(),
               let referencedKeys = try? await store.allAngleImageKeys() {
                _ = try? imageStore.reclaimOrphans(referencedKeys: Set(referencedKeys))
            }
            let replacedAll = (kind == .appleV1 || kind == .appleV2 || (kind == .androidV1 && mode == .replaceAll))
            if replacedAll, let refs = try? await store.allReferencedVideoEntityIDs() {
                let jumpDir = state.savedJumpVideoDirectory
                let encoderDir = state.savedEncoderVideoDirectory
                await Task.detached(priority: .utility) {
                    _ = ArchivedVideoStore.reclaimOrphans(
                        referencedEntityIDs: refs.measurements, kind: .jump, baseDirectory: jumpDir
                    )
                    _ = ArchivedVideoStore.reclaimOrphans(
                        referencedEntityIDs: refs.encoderSessions, kind: .encoder, baseDirectory: encoderDir
                    )
                }.value
            }
            cleanupPendingImport()
            pendingKind = nil
            pendingPreview = nil
            pendingHasVideoSection = false
            if kind != .androidV1 || mode == .replaceAll {
                state.activeTestingSessionID = nil
                state.dismissPersonalRecordFeedback()
            }
            error = nil
            try? await state.refresh()
            state.historyDidCommit()
        } catch {
            // If the user navigated away mid-restore, do not retain the local
            // temp archive for a retry that can no longer happen.
            if !viewVisible {
                cleanupPendingImport()
                pendingKind = nil
                pendingPreview = nil
                pendingHasVideoSection = false
            }
            self.error = backupErrorMessage(error)
        }
    }
}
#endif
