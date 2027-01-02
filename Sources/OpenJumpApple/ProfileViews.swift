#if os(iOS)
import SwiftUI
import OpenJumpCore

struct ProfilesView: View {
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.openJumpTheme) private var theme
    @ObservedObject var state: AppState
    /// Optional explicit close used when the roster is presented modally from
    /// the coach Team Hub; the tab-root usage leaves it nil.
    let onClose: (() -> Void)?
    let embeddedInNavigationStack: Bool
    let onSelectAthlete: ((Athlete) -> Void)?
    @State private var showArchived = false

    enum RosterSort: String, CaseIterable {
        case name
        case recentActivity
    }

    init(
        state: AppState,
        onClose: (() -> Void)? = nil,
        embeddedInNavigationStack: Bool = true,
        onSelectAthlete: ((Athlete) -> Void)? = nil
    ) {
        _state = ObservedObject(wrappedValue: state)
        self.onClose = onClose
        self.embeddedInNavigationStack = embeddedInNavigationStack
        self.onSelectAthlete = onSelectAthlete
    }
    @State private var query = ""
    @State private var sortMode: RosterSort = .name
    @State private var activeGroups: [AthleteGroupSummary] = []
    @State private var groupMap: [UUID: [AthleteGroup]] = [:]
    @State private var selectedGroupID: UUID?
    @State private var activeSheet: ProfilesSheet?
    @State private var pendingEditor: Athlete?
    @State private var error: String?

    private enum ProfilesSheet: Identifiable {
        case groups
        case create
        case edit(Athlete)
        case detail(Athlete)
        case history(Athlete)
        case report(Athlete)
        case comparison

        var id: String {
            switch self {
            case .groups: return "groups"
            case .create: return "create"
            case .edit(let athlete): return "edit-\(athlete.id.uuidString)"
            case .detail(let athlete): return "detail-\(athlete.id.uuidString)"
            case .history(let athlete): return "history-\(athlete.id.uuidString)"
            case .report(let athlete): return "report-\(athlete.id.uuidString)"
            case .comparison: return "comparison"
            }
        }
    }
    private var isCoachMode: Bool { state.preferences.experienceMode == .coach }
    private var primaryActiveAthlete: Athlete? {
        let active = state.athletes.filter { $0.archivedAt == nil }
        return active.first(where: { $0.id == state.preferences.selectedAthleteID }) ?? active.first
    }
    private var language: AppLanguage { state.preferences.language }
    private var filtered: [Athlete] {
        let matching = state.athletes.filter { athlete in
            guard (athlete.archivedAt != nil) == showArchived else { return false }
            if let groupID = selectedGroupID {
                let groups = groupMap[athlete.id] ?? []
                if !groups.contains(where: { $0.id == groupID }) { return false }
            }
            return matches(athlete, query: query)
        }
        switch sortMode {
        case .name:
            return matching
        case .recentActivity:
            return matching.sorted { $0.updatedAt > $1.updatedAt }
        }
    }
    private func matches(_ athlete: Athlete, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        // Local name search only: case- and diacritic-insensitive, no
        // database migration or ownership rewrite.
        return athlete.name.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
    private func isProfileSelected(_ athlete: Athlete) -> Bool {
        athlete.archivedAt == nil && state.preferences.selectedAthleteID == athlete.id
    }
    private func profileRowAccessibilityLabel(for athlete: Athlete, isSelected: Bool) -> String {
        let status: String
        if athlete.archivedAt != nil {
            status = AppText.string("profiles.archived", language: language)
        } else if isSelected {
            status = AppText.string("profiles.active", language: language) + " · " + AppText.string("profiles.selected", language: language)
        } else {
            status = AppText.string("profiles.active", language: language)
        }
        return athlete.name + ", " + status
    }
    var body: some View {
        if embeddedInNavigationStack {
            NavigationStack {
                profilesContent
                    .openJumpEnsureTabBarVisible()
            }
        } else {
            profilesContent
        }
    }

    private var profilesContent: some View {
        VStack(spacing: OpenJumpSpacing.sm) {
            if isCoachMode || showArchived {
                if !embeddedInNavigationStack {
                    Picker(AppText.string("profiles.active", language: language), selection: $showArchived) {
                        Text(AppText.string("profiles.active", language: language)).tag(false)
                        Text(AppText.string("profiles.archived", language: language)).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, OpenJumpSpacing.lg)
                    .padding(.top, OpenJumpSpacing.xs)
                    .accessibilityIdentifier("profiles.scope")
                }
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(theme.onSurfaceVariant).accessibilityHidden(true)
                    TextField(
                        "",
                        text: $query,
                        prompt: Text(AppText.string("profiles.search", language: language))
                            .foregroundColor(theme.onSurfaceVariant)
                    )
                    .foregroundStyle(theme.onSurface)
                    .tint(theme.primary)
                    .accessibilityIdentifier("profiles.search")
                    .textContentType(.none)
                    .autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(theme.onSurfaceVariant)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
                .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.outlineVariant.opacity(0.65), lineWidth: 1))
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.top, OpenJumpSpacing.xs)

                if !activeGroups.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: OpenJumpSpacing.xs) {
                            groupFilterChip(title: AppText.string("groups.all", language: language), selected: selectedGroupID == nil) {
                                selectedGroupID = nil
                            }
                            ForEach(activeGroups) { summary in
                                groupFilterChip(title: summary.group.name, selected: selectedGroupID == summary.group.id) {
                                    selectedGroupID = summary.group.id
                                }
                            }
                        }
                        .padding(.horizontal, OpenJumpSpacing.lg)
                    }
                }
            }

            Group {
                if filtered.isEmpty {
                    let emptyQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selectedGroupID == nil
                    OpenJumpEmptyState(
                        title: AppText.string(
                            emptyQuery
                                ? (showArchived ? "profiles.archivedEmpty" : "profiles.empty")
                                : "profiles.noResults",
                            language: language
                        ),
                        systemImage: "person.crop.circle",
                        description: (emptyQuery && !showArchived)
                            ? Text(AppText.string("profiles.emptyBody", language: language)) : nil
                    ) {
                        if emptyQuery && !showArchived {
                            Button(AppText.string("profiles.add", language: language)) { activeSheet = .create }
                                .buttonStyle(.borderedProminent).tint(accentColor)
                                .frame(minHeight: 48)
                        } else if !emptyQuery {
                            Button(AppText.string("common.clearSearch", language: language)) {
                                query = ""
                                selectedGroupID = nil
                            }
                            .buttonStyle(.bordered)
                            .frame(minHeight: 48)
                            .accessibilityIdentifier("profiles.clearSearch")
                        }
                    }
                } else if !isCoachMode && !showArchived, let active = primaryActiveAthlete {
                    personalProfileContent(active: active)
                } else {
                    ScrollView {
                        LazyVStack(spacing: OpenJumpSpacing.sm) {
                            ForEach(filtered) { athlete in
                                tonalAthleteCard(athlete)
                            }
                        }
                        .padding(.horizontal, OpenJumpSpacing.lg)
                        .padding(.bottom, OpenJumpSpacing.xl)
                        .frame(maxWidth: 680)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
        }
        .background(theme.background.ignoresSafeArea())
        .openJumpNavigationBarBackground()
        .toolbar {
            if !embeddedInNavigationStack {
                ToolbarItem(placement: .principal) {
                    Text(AppText.string("team.tool.athletes", language: language))
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                }
            } else if onClose != nil {
                ToolbarItem(placement: .principal) {
                    Text(AppText.string("team.tool.athletes", language: language))
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            if embeddedInNavigationStack {
                ToolbarItem(placement: .navigationBarLeading) {
                    if let onClose {
                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(AppText.string("common.close", language: language))
                        .accessibilityIdentifier("profiles.close")
                    } else {
                        HStack(spacing: OpenJumpSpacing.sm) {
                            OpenJumpBrandBadge(size: 32, iconSize: 19)
                            Text(AppText.string(isCoachMode ? "tab.team" : "tab.profile", language: language))
                                .font(.title3.bold())
                                .foregroundStyle(theme.onSurface)
                        }
                        .accessibilityAddTraits(.isHeader)
                    }
                }
            }
            if (isCoachMode || showArchived) && embeddedInNavigationStack {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(showArchived
                        ? AppText.string("profiles.active", language: language)
                        : AppText.string("profiles.archived", language: language)) { showArchived.toggle() }
                        .accessibilityIdentifier("profiles.scope")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { activeSheet = .groups } label: {
                        Image(systemName: "person.3")
                    }
                    .accessibilityLabel(AppText.string("groups.title", language: language))
                    .accessibilityIdentifier("profiles.groups")
                }
            }
            if isCoachMode && !embeddedInNavigationStack {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { sortMode = .name } label: {
                            if sortMode == .name { Label(AppText.string("profiles.sort.name", language: language), systemImage: "checkmark") }
                            else { Text(AppText.string("profiles.sort.name", language: language)) }
                        }
                        Button { sortMode = .recentActivity } label: {
                            if sortMode == .recentActivity { Label(AppText.string("profiles.sort.recent", language: language), systemImage: "checkmark") }
                            else { Text(AppText.string("profiles.sort.recent", language: language)) }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .frame(minWidth: 36, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(AppText.string("profiles.sort", language: language))
                }
            }
            if embeddedInNavigationStack && state.athletes.count >= 2 {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { activeSheet = .comparison } label: {
                        Image(systemName: "chart.bar.xaxis")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(AppText.string("comparison.title", language: language))
                    .accessibilityIdentifier("profiles.compare")
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { activeSheet = .create } label: {
                    Image(systemName: "plus")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(AppText.string("profiles.add", language: language))
                .accessibilityIdentifier("profiles.add")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let error {
                Text(verbatim: error).font(.footnote).foregroundStyle(.red).padding()
            }
        }
        .task(id: state.historyRevision) { await loadGroups() }
        .onChange(of: state.jumpTabRequested) { requested in
            if requested { activeSheet = nil }
        }
        .sheet(item: $activeSheet, onDismiss: {
            if let person = pendingEditor {
                pendingEditor = nil
                activeSheet = .edit(person)
            }
        }) { sheet in
            switch sheet {
            case .groups:
                GroupsView(state: state)
            case .create:
                AthleteEditor(state: state, athlete: nil) { Task { await reload(); await loadGroups() } }
            case .edit(let person):
                AthleteEditor(state: state, athlete: person) { Task { await reload(); await loadGroups() } }
            case .detail(let person):
                AthleteDetail(
                    state: state,
                    athlete: person,
                    edit: { pendingEditor = person; activeSheet = nil },
                    changed: { Task { await reload(); await loadGroups() } }
                )
            case .history(let person):
                HistorySegmentedView(state: state, fixedOwnerID: person.id)
            case .report(let person):
                AthleteReportSheet(state: state, athleteID: person.id)
            case .comparison:
                ComparisonView(state: state)
            }
        }
    }

    private func groupFilterChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(selected ? theme.onPrimary : theme.onSurfaceVariant)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(selected ? accentColor : theme.surfaceContainerHigh, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func loadGroups() async {
        guard let store = state.store else { return }
        async let loadedGroups = store.groupsWithActiveMemberCount(includeArchived: false)
        async let loadedMap = store.activeGroupsByAthleteID()
        activeGroups = (try? await loadedGroups) ?? []
        groupMap = (try? await loadedMap) ?? [:]
    }

    private func personalProfileContent(active: Athlete) -> some View {
        let others = filtered.filter { $0.id != active.id }
        return ScrollView {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                AthleteProfileDashboard(
                    state: state,
                    athlete: active,
                    isSelected: true,
                    showSelectButton: false,
                    showArchiveButton: false,
                    onEdit: { activeSheet = .edit(active) },
                    onHistory: { activeSheet = .history(active) },
                    onReport: { activeSheet = .report(active) },
                    onSelect: nil,
                    onArchive: nil
                )
                .accessibilityIdentifier("profile.row.\(active.id.uuidString)")

                if !others.isEmpty {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                        ForEach(others) { athlete in
                            tonalAthleteCard(athlete)
                        }
                    }
                }

                if !isCoachMode {
                    Button {
                        state.preferences.experienceMode = .coach
                    } label: {
                        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                            HStack(spacing: OpenJumpSpacing.md) {
                                Image(systemName: "person.2.fill")
                                    .font(.headline)
                                    .foregroundStyle(accentColor)
                                    .frame(width: 40, height: 40)
                                    .background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(AppText.string("profiles.switchCoach.title", language: language))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(theme.onSurface)
                                    Text(AppText.string("profiles.switchCoach.body", language: language))
                                        .font(.caption)
                                        .foregroundStyle(theme.onSurfaceVariant)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption.bold())
                                    .foregroundStyle(theme.onSurfaceVariant)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("profiles.switchCoach")
                }
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.top, OpenJumpSpacing.xs)
            .padding(.bottom, OpenJumpSpacing.xl)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
    }

    private func tonalAthleteCard(_ athlete: Athlete) -> some View {
        let selected = isProfileSelected(athlete)
        let locale = state.preferences.effectiveLocale
        let athleteGroups = groupMap[athlete.id] ?? []
        return Button {
            if let onSelectAthlete {
                onSelectAthlete(athlete)
            } else {
                activeSheet = .detail(athlete)
            }
        } label: {
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                HStack(spacing: OpenJumpSpacing.md) {
                    AthleteAvatarView(name: athlete.name, key: athlete.avatarKey, size: 44)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(athlete.name)
                            .font(.headline)
                            .foregroundStyle(theme.onSurface)
                            .lineLimit(2)
                        HStack(spacing: OpenJumpSpacing.xs) {
                            Text(AppText.string(
                                athlete.archivedAt != nil ? "profiles.archived" : (selected ? "profiles.selected" : "profiles.active"),
                                language: language
                            ))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                            if let w = athlete.weightKg {
                                Text(verbatim: EncoderParse.formatLoad(w, units: state.preferences.units, locale: locale))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(theme.onSurfaceVariant)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(theme.surfaceContainerHigh, in: Capsule())
                            }
                            if let h = athlete.heightCm {
                                Text(verbatim: formattedShortLength(h, unit: state.preferences.units.shortLength, locale: locale).combined)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(theme.onSurfaceVariant)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(theme.surfaceContainerHigh, in: Capsule())
                            }
                        }
                        if !athleteGroups.isEmpty {
                            HStack(spacing: 4) {
                                ForEach(athleteGroups.prefix(2)) { g in
                                    Text(verbatim: g.name)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(theme.primary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(theme.primaryContainer.opacity(0.45), in: Capsule())
                                }
                                if athleteGroups.count > 2 {
                                    Text(verbatim: "+\(athleteGroups.count - 2)")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(theme.onSurfaceVariant)
                                }
                            }
                        }
                    }
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(accentColor)
                            .accessibilityLabel(AppText.string("profiles.selected", language: language))
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.onSurfaceVariant.opacity(0.6))
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if athlete.archivedAt == nil && !selected {
                Button { state.preferences.selectedAthleteID = athlete.id } label: {
                    Label(AppText.string("profiles.select", language: language), systemImage: "checkmark.circle")
                }
            }
            Button { activeSheet = .history(athlete) } label: {
                Label(AppText.string("profiles.history", language: language), systemImage: "clock")
            }
            Button { activeSheet = .report(athlete) } label: {
                Label(AppText.string("report.export", language: language), systemImage: "doc.richtext")
            }
            Button { activeSheet = .edit(athlete) } label: {
                Label(AppText.string("profiles.edit", language: language), systemImage: "pencil")
            }
        }
        .accessibilityIdentifier("profile.row.\(athlete.id.uuidString)")
        .accessibilityLabel(profileRowAccessibilityLabel(for: athlete, isSelected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func reload() async {
        do { try await state.refresh() } catch { self.error = displayError(error, language: language) }
    }
}

struct AvatarPicker: View {
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.dismiss) private var dismiss
    let language: AppLanguage
    let name: String
    let selectedKey: String?
    let apply: (String?) -> Void
    @State private var pending: String?
    @State private var initialized = false
    /// Stable 1-based ordinals for the localized "Avatar %ld" labels.
    /// Precomputed once (no force-unwrapped `firstIndex`, preventive only).
    private static let ordinals: [String: Int] = Dictionary(
        uniqueKeysWithValues: AthleteAvatarCatalog.options.enumerated().map { ($0.element.key, $0.offset + 1) }
    )
    /// Alias resolution applies to the highlight only; `pending` itself keeps
    /// the raw key so Confirm without an explicit selection preserves
    /// unknown/legacy keys byte-for-byte.
    private var highlightedKey: String? { pending.flatMap { AthleteAvatarCatalog.resolve($0)?.key } }
    private func optionLabel(_ key: String) -> String {
        let ordinal = Self.ordinals[key] ?? 0
        return AppText.string("avatars.option", language: language)
            .replacingOccurrences(of: "%ld", with: "\(ordinal)")
    }
    /// Localized preview label: initials, the selected face ordinal, or the
    /// legacy placeholder for unknown pending keys. The raw pending key is
    /// never shown and never normalized; Confirm applies it byte-for-byte.
    private var previewLabel: String {
        if pending == nil {
            return AppText.string("avatars.initials", language: language)
        }
        if let highlighted = highlightedKey {
            return optionLabel(highlighted)
        }
        return AppText.string("avatars.legacy", language: language)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    previewHeader
                    categoryMenu(proxy: proxy)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                            initialsRow
                            ForEach(AthleteAvatarCatalog.groups) { group in
                                groupSection(group)
                                    .id(group.id)
                            }
                        }
                        .padding(OpenJumpSpacing.md)
                    }
                }
                .background(theme.background.ignoresSafeArea())
                .foregroundStyle(theme.onSurface)
            }
            .openJumpNavigationBar(title: AppText.string("avatars.title", language: language))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.cancel", language: language)) { dismiss() }
                        .frame(minHeight: 48)
                        .accessibilityIdentifier("avatar.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    // Confirm only edits the draft; the editor's Save persists.
                    Button(AppText.string("common.confirm", language: language)) { apply(pending); dismiss() }
                        .frame(minHeight: 48)
                        .accessibilityIdentifier("avatar.confirm")
                }
            }
            .onAppear {
                if !initialized {
                    pending = selectedKey
                    initialized = true
                }
            }
        }
        .tint(theme.primary)
    }

    /// Pinned compact preview: stays visible while the grids scroll so the
    /// selected face never scrolls off-screen.
    private var previewHeader: some View {
        HStack(spacing: OpenJumpSpacing.md) {
            AthleteAvatarView(name: name, key: pending, size: 72)
                .accessibilityHidden(true)
            Text(previewLabel)
                .font(.headline)
                .foregroundStyle(theme.onSurface)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(OpenJumpSpacing.md)
        .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(theme.outlineVariant.opacity(0.55), lineWidth: 1)
        )
        .padding([.horizontal, .top], OpenJumpSpacing.md)
    }

    private func categoryMenu(proxy: ScrollViewProxy) -> some View {
        Menu {
            ForEach(AthleteAvatarCatalog.groups) { group in
                Button {
                    withAnimation {
                        proxy.scrollTo(group.id, anchor: .top)
                    }
                } label: {
                    Text(AppText.string("avatars.group.\(group.id)", language: language))
                }
                .accessibilityIdentifier("avatar.jump.\(group.id)")
            }
        } label: {
            HStack {
                Label {
                    Text(AppText.string("avatars.categories", language: language))
                        .foregroundStyle(theme.onSurface)
                } icon: {
                    Image(systemName: "square.grid.2x2")
                        .foregroundStyle(theme.primary)
                }
                Spacer()
                Image(systemName: "chevron.down")
                    .foregroundStyle(theme.primary)
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, OpenJumpSpacing.md)
            .frame(minHeight: 48)
            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(theme.outlineVariant.opacity(0.55), lineWidth: 1)
            )
        }
        .padding(.horizontal, OpenJumpSpacing.md)
        .padding(.vertical, OpenJumpSpacing.sm)
        .accessibilityIdentifier("avatar.categories")
    }

    /// Full-width initials row: circle plus localized label, 48pt minimum.
    private var initialsRow: some View {
        Button { pending = nil } label: {
            HStack(spacing: OpenJumpSpacing.md) {
                AthleteAvatarView(name: name, key: nil, size: 56)
                    .accessibilityHidden(true)
                Text(AppText.string("avatars.initials", language: language))
                    .font(.body)
                    .foregroundStyle(theme.onSurface)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(2)
                if pending == nil {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(accentColor)
                        .accessibilityHidden(true)
                }
            }
            .padding(OpenJumpSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .stroke(pending == nil ? accentColor : theme.outlineVariant.opacity(0.55), lineWidth: pending == nil ? 3 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("avatar.initials")
        .accessibilityLabel(AppText.string("avatars.initials", language: language))
        .accessibilityAddTraits(pending == nil ? .isSelected : [])
    }

    /// One full-width header plus its own adaptive grid per group.
    /// Same 84 options, same order, same stable keys as the catalog.
    private func groupSection(_ group: AthleteAvatarGroup) -> some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(AppText.string("avatars.group.\(group.id)", language: language))
                .font(.headline)
                .foregroundStyle(theme.onSurface)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("avatar.group.\(group.id)")
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72))], spacing: OpenJumpSpacing.sm) {
                ForEach(group.options) { option in
                    let isSelected = highlightedKey == option.key
                    Button { pending = option.key } label: {
                        AthleteAvatarView(name: name, key: option.key, size: 64)
                            .padding(4)
                            .overlay(Circle().strokeBorder(isSelected ? accentColor : .clear, lineWidth: 3))
                            .overlay(alignment: .bottomTrailing) {
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 24, weight: .bold))
                                        .foregroundStyle(.white, accentColor)
                                        .background(theme.background, in: Circle())
                                        .accessibilityHidden(true)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .frame(minWidth: 72, minHeight: 72)
                    .accessibilityIdentifier("avatar.option.\(option.key)")
                    .accessibilityLabel(optionLabel(option.key))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }
}

struct AthleteEditor: View {
    @ObservedObject var state: AppState
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?
    let athlete: Athlete?
    let autoSelectOnCreate: Bool
    let saved: () -> Void
    @State private var draft: AthleteEditorDraft
    @State private var selectAfterCreate: Bool
    @State private var activeGroups: [AthleteGroupSummary] = []
    @State private var selectedGroupIDs = Set<UUID>()
    @State private var initialGroupIDs = Set<UUID>()
    @State private var error: String?
    @State private var showAvatarPicker = false
    @State private var confirmDiscard = false
    @State private var busy = false
    private enum Field: Hashable { case name, weight, height, notes }
    private var language: AppLanguage { state.preferences.language }
    init(state: AppState, athlete: Athlete?, autoSelectOnCreate: Bool = false, saved: @escaping () -> Void) {
        self.state = state
        self.athlete = athlete
        self.autoSelectOnCreate = autoSelectOnCreate
        self.saved = saved
        _selectAfterCreate = State(initialValue: autoSelectOnCreate)
        _draft = State(initialValue: AthleteEditorDraft(
            initial: athlete,
            locale: state.preferences.effectiveLocale,
            massUnit: state.preferences.units.mass,
            lengthUnit: state.preferences.units.shortLength
        ))
    }
    private var weightInvalid: Bool {
        !draft.weightText.isEmpty && (try? draft.canonicalWeightKg()) == nil
    }
    private var heightInvalid: Bool {
        !draft.heightText.isEmpty && (try? draft.canonicalHeightCm()) == nil
    }
    private var groupsDirty: Bool { selectedGroupIDs != initialGroupIDs }
    private var hasUnsavedChanges: Bool { draft.isDirty || groupsDirty }
    private var canSave: Bool {
        !busy && draft.isNameValid && (athlete == nil || hasUnsavedChanges)
    }
    private var physicalLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: OpenJumpSpacing.md))
            : AnyLayout(HStackLayout(alignment: .top, spacing: OpenJumpSpacing.md))
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: OpenJumpSpacing.lg) {
                    avatarHero
                    identityCard
                    physicalCard
                    if state.preferences.experienceMode == .coach && !activeGroups.isEmpty {
                        groupsCard
                    }
                    if athlete == nil && state.preferences.experienceMode == .coach {
                        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                            Toggle(AppText.string("profiles.selectOnCreate", language: language), isOn: $selectAfterCreate)
                                .font(.subheadline.weight(.medium))
                                .accessibilityIdentifier("profile.selectOnCreate")
                        }
                    }
                    notesCard
                    if let error {
                        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                    }
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.top, OpenJumpSpacing.md)
                .padding(.bottom, OpenJumpSpacing.xl)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .foregroundStyle(theme.onSurface)
            }
            .task { await loadGroupMemberships() }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.background.ignoresSafeArea())
            .openJumpNavigationBar(title: AppText.string(athlete == nil ? "profiles.add" : "profiles.edit", language: language))
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    OpenJumpPrimaryButton(
                        title: AppText.string("common.save", language: language),
                        systemImage: "checkmark",
                        disabled: !canSave
                    ) {
                        Task { await save() }
                    }
                    .accessibilityIdentifier("profile.save")
                    .padding(.horizontal, OpenJumpSpacing.lg)
                    .padding(.vertical, OpenJumpSpacing.md)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
                .background(theme.background)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(theme.outlineVariant.opacity(0.35))
                        .frame(height: 0.5)
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(AppText.string("common.done", language: language)) { focusedField = nil }
                        .frame(minHeight: 44)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.cancel", language: language)) {
                        // Cancel with no edits closes directly; a dirty draft
                        // confirms, and confirming discards without any
                        // store or preference mutation.
                        if hasUnsavedChanges { confirmDiscard = true } else { dismiss() }
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("profile.cancel")
                    .disabled(busy)
                }
            }
            .interactiveDismissDisabled(busy || hasUnsavedChanges)
            .alert(
                AppText.string("profiles.discardTitle", language: language),
                isPresented: $confirmDiscard
            ) {
                Button(AppText.string("common.discard", language: language), role: .destructive) { dismiss() }
                Button(AppText.string("common.cancel", language: language), role: .cancel) {}
            } message: {
                Text(AppText.string("profiles.discardBody", language: language))
            }
            .sheet(isPresented: $showAvatarPicker) {
                AvatarPicker(language: language, name: draft.name, selectedKey: draft.avatarKey) {
                    draft.avatarKey = $0
                }
                .environment(\.openJumpTheme, theme)
                .environment(\.openJumpAccent, theme.primary)
            }
        }
    }

    private var avatarHero: some View {
        Button { showAvatarPicker = true } label: {
            VStack(spacing: OpenJumpSpacing.sm) {
                ZStack(alignment: .bottomTrailing) {
                    AthleteAvatarView(name: draft.name, key: draft.avatarKey, size: 96)
                        .accessibilityHidden(true)
                    Image(systemName: "pencil")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(theme.onPrimary)
                        .frame(width: 30, height: 30)
                        .background(theme.primary, in: Circle())
                        .overlay(Circle().stroke(theme.background, lineWidth: 2.5))
                        .accessibilityHidden(true)
                }
                Text(AppText.string("profiles.avatar", language: language))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(theme.primaryContainer.opacity(0.55), in: Capsule())
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .padding(.vertical, OpenJumpSpacing.xs)
        .accessibilityIdentifier("profile.avatar")
    }

    private var identityCard: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.xl) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                Label(AppText.string("profiles.identity", language: language), systemImage: "person")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onSurfaceVariant)
                TextField(
                    "",
                    text: $draft.name,
                    prompt: Text(AppText.string("profiles.name", language: language))
                        .foregroundColor(theme.onSurfaceVariant)
                )
                    .textContentType(.name)
                    .focused($focusedField, equals: .name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(theme.onSurface)
                    .tint(theme.primary)
                    .padding(.horizontal, OpenJumpSpacing.md)
                    .frame(minHeight: 48)
                    .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                            .stroke(focusedField == .name ? theme.primary : theme.outlineVariant.opacity(0.7), lineWidth: focusedField == .name ? 1.5 : 1)
                    )
                    .accessibilityIdentifier("profile.name")
                    .disabled(busy)
            }
        }
    }

    private var physicalCard: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.xl) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                Label(AppText.string("profiles.physical", language: language), systemImage: "ruler")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onSurfaceVariant)
                physicalLayout {
                    measurementField(
                        title: AppText.string("profiles.weight", language: language),
                        unit: draft.massUnit.rawValue,
                        text: $draft.weightText,
                        field: .weight,
                        invalid: weightInvalid,
                        id: "profile.weight"
                    )
                    measurementField(
                        title: AppText.string("profiles.height", language: language),
                        unit: draft.lengthUnit.rawValue,
                        text: $draft.heightText,
                        field: .height,
                        invalid: heightInvalid,
                        id: "profile.height"
                    )
                }
                Text(AppText.string("profiles.physicalHint", language: language))
                    .font(.footnote)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func measurementField(
        title: String,
        unit: String,
        text: Binding<String>,
        field: Field,
        invalid: Bool,
        id: String
    ) -> some View {
        let isFocused = focusedField == field
        return VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(theme.onSurfaceVariant)
            HStack(spacing: OpenJumpSpacing.xs) {
                TextField(
                    "",
                    text: text,
                    prompt: Text("—").foregroundColor(theme.onSurfaceVariant)
                )
                    .keyboardType(.decimalPad)
                    .focused($focusedField, equals: field)
                    .font(.body.weight(.medium).monospacedDigit())
                    .foregroundStyle(theme.onSurface)
                    .tint(theme.primary)
                    .accessibilityLabel("\(title) (\(unit))")
                    .accessibilityIdentifier(id)
                    .disabled(busy)
                Text(verbatim: unit)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.onSurfaceVariant)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(theme.surfaceContainerLow, in: Capsule())
            }
            .padding(.horizontal, OpenJumpSpacing.md)
            .frame(minHeight: 48)
            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    .stroke(
                        invalid ? theme.error : (isFocused ? theme.primary : theme.outlineVariant.opacity(0.7)),
                        lineWidth: (invalid || isFocused) ? 1.5 : 1
                    )
            )
            if invalid {
                Text(AppText.string("error.invalidNumber", language: language))
                    .font(.caption)
                    .foregroundStyle(theme.error)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var notesCard: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.xl) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                Label(AppText.string("profiles.notes", language: language), systemImage: "note.text")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onSurfaceVariant)
                TextField(
                    "",
                    text: $draft.notes,
                    prompt: Text(AppText.string("profiles.notesHint", language: language))
                        .foregroundColor(theme.onSurfaceVariant),
                    axis: .vertical
                )
                .lineLimit(3...6)
                .focused($focusedField, equals: .notes)
                .foregroundStyle(theme.onSurface)
                .tint(theme.primary)
                .padding(OpenJumpSpacing.md)
                .frame(minHeight: 88, alignment: .topLeading)
                .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                        .stroke(focusedField == .notes ? theme.primary : theme.outlineVariant.opacity(0.7), lineWidth: focusedField == .notes ? 1.5 : 1)
                )
                .accessibilityIdentifier("profile.notes")
                .disabled(busy)
            }
        }
    }
    private var groupsCard: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.xl) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                Label(AppText.string("groups.title", language: language), systemImage: "person.3")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onSurfaceVariant)
                ForEach(activeGroups) { summary in
                    let isSelected = selectedGroupIDs.contains(summary.group.id)
                    Button {
                        if isSelected { selectedGroupIDs.remove(summary.group.id) }
                        else { selectedGroupIDs.insert(summary.group.id) }
                    } label: {
                        HStack {
                            Text(verbatim: summary.group.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(theme.onSurface)
                            Spacer()
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? theme.primary : theme.onSurfaceVariant.opacity(0.6))
                        }
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func loadGroupMemberships() async {
        guard let store = state.store else { return }
        activeGroups = (try? await store.groupsWithActiveMemberCount(includeArchived: false)) ?? []
        if let athlete {
            let memberGroups = (try? await store.groupsForAthlete(athleteID: athlete.id, includeArchived: false)) ?? []
            let ids = Set(memberGroups.map(\.id))
            selectedGroupIDs = ids
            initialGroupIDs = ids
        }
    }

    private func save() async {
        guard !busy, let store = state.store else { return }
        let candidate: Athlete
        do {
            // Domain validation before marking busy; no store call yet.
            candidate = try draft.validatedAthlete()
        } catch {
            self.error = displayError(error, language: language)
            return
        }
        busy = true
        defer { busy = false }
        do {
            // One persistence call against the existing store APIs only.
            let persistedID: UUID
            if draft.initial != nil {
                let updated = try await store.updateAthlete(candidate)
                persistedID = updated.id
            } else {
                let created = try await store.createAthlete(
                    name: candidate.name,
                    weightKg: candidate.weightKg,
                    heightCm: candidate.heightCm,
                    notes: candidate.notes,
                    avatarKey: candidate.avatarKey
                )
                persistedID = created.id
                if selectAfterCreate || autoSelectOnCreate {
                    state.preferences.selectedAthleteID = created.id
                }
            }
            if state.preferences.experienceMode == .coach && (draft.initial == nil ? !selectedGroupIDs.isEmpty : groupsDirty) {
                try? await store.setGroupsForAthlete(athleteID: persistedID, groupIDs: Array(selectedGroupIDs))
            }
            state.historyDidCommit()
            // Commit succeeded; a later refresh failure surfaces through the
            // existing list error pattern and never reinserts the athlete.
            saved()
            dismiss()
        } catch {
            self.error = displayError(error, language: language)
        }
    }
}

/// Push-friendly athlete detail view used inside TeamHubView's NavigationStack.
struct AthleteDetailPushedView: View {
    @ObservedObject var state: AppState
    let athlete: Athlete
    let onOpenHistory: () -> Void

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var error: String?
    @State private var confirm = false
    @State private var showEditor = false
    @State private var showReport = false

    private var language: AppLanguage { state.preferences.language }
    private var liveAthlete: Athlete {
        state.athletes.first { $0.id == athlete.id } ?? athlete
    }
    private var isArchived: Bool { liveAthlete.archivedAt != nil }
    private var isSelected: Bool {
        !isArchived && state.preferences.selectedAthleteID == liveAthlete.id
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                AthleteProfileDashboard(
                    state: state,
                    athlete: liveAthlete,
                    isSelected: isSelected,
                    showSelectButton: !isArchived && !isSelected,
                    showArchiveButton: true,
                    busy: busy,
                    onEdit: { showEditor = true },
                    onHistory: onOpenHistory,
                    onReport: { showReport = true },
                    onSelect: { state.preferences.selectedAthleteID = liveAthlete.id },
                    onArchive: { confirm = true }
                )
                if let error {
                    Text(verbatim: error).font(.footnote).foregroundStyle(.red)
                }
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.top, OpenJumpSpacing.sm)
            .padding(.bottom, OpenJumpSpacing.xl)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .foregroundStyle(theme.onSurface)
        }
        .background(theme.background.ignoresSafeArea())
        .openJumpNavigationBar(title: liveAthlete.name)
        .alert(
            AppText.string(isArchived ? "profiles.restoreTitle" : "profiles.archiveTitle", language: language),
            isPresented: $confirm
        ) {
            Button(
                AppText.string(isArchived ? "profiles.restore" : "profiles.archive", language: language),
                role: isArchived ? nil : .destructive
            ) { Task { await toggleArchive() } }
            Button(AppText.string("common.cancel", language: language), role: .cancel) {}
        }
        .sheet(isPresented: $showEditor) {
            AthleteEditor(state: state, athlete: liveAthlete) {
                Task { try? await state.refresh() }
            }
        }
        .sheet(isPresented: $showReport) {
            AthleteReportSheet(state: state, athleteID: liveAthlete.id)
        }
    }

    private func toggleArchive() async {
        guard !busy, let store = state.store else { return }
        busy = true
        defer { busy = false }
        do {
            try await store.setArchived(liveAthlete.id, archived: !isArchived)
            if !isArchived, state.preferences.selectedAthleteID == liveAthlete.id {
                state.preferences.selectedAthleteID = nil
            }
            try? await state.refresh()
            state.historyDidCommit()
            dismiss()
        } catch {
            self.error = displayError(error, language: language)
        }
    }
}

private struct AthleteDetail: View {
    @ObservedObject var state: AppState
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let athlete: Athlete
    let edit: () -> Void
    let changed: () -> Void
    @State private var busy = false
    @State private var error: String?
    @State private var confirm = false
    @State private var showHistory = false
    @State private var showReport = false

    private var language: AppLanguage { state.preferences.language }
    private var liveAthlete: Athlete {
        state.athletes.first { $0.id == athlete.id } ?? athlete
    }
    private var isArchived: Bool { liveAthlete.archivedAt != nil }
    private var isSelected: Bool {
        !isArchived && state.preferences.selectedAthleteID == liveAthlete.id
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    AthleteProfileDashboard(
                        state: state,
                        athlete: liveAthlete,
                        isSelected: isSelected,
                        showSelectButton: !isArchived && !isSelected,
                        showArchiveButton: true,
                        busy: busy,
                        onEdit: edit,
                        onHistory: { showHistory = true },
                        onReport: { showReport = true },
                        onSelect: {
                            state.preferences.selectedAthleteID = liveAthlete.id
                            dismiss()
                        },
                        onArchive: { confirm = true }
                    )
                    if let error {
                        Text(verbatim: error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.top, OpenJumpSpacing.sm)
                .padding(.bottom, OpenJumpSpacing.xl)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
                .foregroundStyle(theme.onSurface)
            }
            .background(theme.background.ignoresSafeArea())
            .openJumpNavigationBar(title: liveAthlete.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                        .frame(minHeight: 44)
                        .disabled(busy)
                }
            }
            .alert(
                AppText.string(isArchived ? "profiles.restoreTitle" : "profiles.archiveTitle", language: language),
                isPresented: $confirm
            ) {
                Button(
                    AppText.string(isArchived ? "profiles.restore" : "profiles.archive", language: language),
                    role: isArchived ? nil : .destructive
                ) { Task { await toggleArchive() } }
                Button(AppText.string("common.cancel", language: language), role: .cancel) {}
            }
            .sheet(isPresented: $showHistory) {
                // Fixed history owner: this detail athlete, showing all modalities.
                HistorySegmentedView(state: state, fixedOwnerID: liveAthlete.id)
            }
            .sheet(isPresented: $showReport) {
                AthleteReportSheet(state: state, athleteID: liveAthlete.id)
            }
        }
    }

    private func toggleArchive() async {
        guard !busy, let store = state.store else { return }
        busy = true
        defer { busy = false }
        do {
            // Last-active guard stays in the SQLite API; no permanent delete.
            try await store.setArchived(liveAthlete.id, archived: !isArchived)
            if !isArchived, state.preferences.selectedAthleteID == liveAthlete.id {
                state.preferences.selectedAthleteID = nil
            }
            state.historyDidCommit()
            changed()
            dismiss()
        } catch {
            self.error = displayError(error, language: language)
        }
    }
}

/// Shared tonal card-based athlete dashboard used both inline in Personal mode
/// and inside the modal `AthleteDetail` sheet.
private struct AthleteProfileDashboard: View {
    @ObservedObject var state: AppState
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor
    let athlete: Athlete
    let isSelected: Bool
    let showSelectButton: Bool
    let showArchiveButton: Bool
    var busy: Bool = false
    let onEdit: () -> Void
    let onHistory: () -> Void
    let onReport: () -> Void
    let onSelect: (() -> Void)?
    let onArchive: (() -> Void)?

    @State private var count: Int? = nil
    @State private var countLoading = true
    @State private var countError: String?
    @State private var countRequest = 0
    @State private var loadedAthleteID: UUID?
    @State private var analyticsMeasurements: [SavedMeasurement] = []
    @State private var encoderCount: Int? = nil
    @State private var lastEncoderSession: SavedEncoderSession?
    @State private var angleCount: Int? = nil
    @State private var lastAngleAnalysis: SavedAngleAnalysis?
    @State private var angleTemplates: [AngleCustomTemplate] = []
    @State private var mobilityCount: Int? = nil
    @State private var lastMobility: SavedMobilityEvaluation?
    @State private var fvpCount: Int? = nil
    @State private var lastFvp: SavedFvpAssessment?
    @State private var athleteGroups: [AthleteGroup] = []
    @State private var selectedEncoder: SavedEncoderSession?
    @State private var selectedAngle: SavedAngleAnalysis?
    @State private var selectedMobility: SavedMobilityEvaluation?
    @State private var mobilityHistory: [SavedMobilityEvaluation] = []
    @State private var selectedFvp: SavedFvpAssessment?
    @State private var bilateralAggregation: BilateralAggregation = .best

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var isArchived: Bool { athlete.archivedAt != nil }

    private var statusText: String {
        if isArchived { return AppText.string("profiles.archived", language: language) }
        if isSelected {
            return AppText.string("profiles.active", language: language) + " · " + AppText.string("profiles.selected", language: language)
        }
        return AppText.string("profiles.active", language: language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
            heroCard
            activitySummaryStrip
            personalRecordsSection
            progressChartsSection
            consistencySection
            bilateralSection
            encoderSummarySection
            anglesSummarySection
            mobilitySummarySection
            fvpSummarySection
            if !athleteGroups.isEmpty {
                athleteGroupsSection
            }
            notesSection
            if showArchiveButton, let onArchive {
                Button(action: onArchive) {
                    Text(AppText.string(isArchived ? "profiles.restore" : "profiles.archive", language: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isArchived ? theme.primary : .red)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                                .stroke((isArchived ? theme.primary : Color.red).opacity(0.28), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .accessibilityIdentifier("profile.archive")
            }
        }
        .task(id: "\(athlete.id.uuidString)-\(state.historyRevision)") {
            await loadCount()
            await loadAnalytics()
        }
        .encoderDestination($selectedEncoder, state: state)
        .sheet(item: $selectedAngle) { analysis in
            SavedAngleDetailView(state: state, analysis: analysis) {
                Task { await loadAnalytics() }
            }
        }
        .sheet(item: $selectedMobility) { evaluation in
            MobilityDetailView(state: state, evaluation: evaluation, history: mobilityHistory) {
                Task { await loadAnalytics() }
            }
        }
        .sheet(item: $selectedFvp) { assessment in
            FvpDetailView(state: state, assessment: assessment) {
                Task { await loadAnalytics() }
            }
        }
    }

    // MARK: - Hero

    private var heroCard: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.xl) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                HStack(spacing: OpenJumpSpacing.md) {
                    AthleteAvatarView(name: athlete.name, key: athlete.avatarKey, size: 76)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(athlete.name)
                            .font(.title2.bold())
                            .foregroundStyle(theme.onSurface)
                            .lineLimit(3)
                        Text(statusText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isSelected ? theme.primary : theme.onSurfaceVariant)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                (isSelected ? theme.primaryContainer.opacity(0.6) : theme.surfaceContainerHigh),
                                in: Capsule()
                            )
                        HStack(spacing: OpenJumpSpacing.xs) {
                            if let w = athlete.weightKg {
                                physicalChip(EncoderParse.formatLoad(w, units: state.preferences.units, locale: locale))
                            }
                            if let h = athlete.heightCm {
                                physicalChip(formattedShortLength(h, unit: state.preferences.units.shortLength, locale: locale).combined)
                            }
                            if athlete.weightKg == nil && athlete.heightCm == nil {
                                Button(action: onEdit) {
                                    Label(AppText.string("profiles.physical", language: language), systemImage: "plus")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.primary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(theme.primaryContainer.opacity(0.45), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .disabled(busy)
                                .accessibilityIdentifier("profile.personal.addPhysical")
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }

                if showSelectButton, let onSelect {
                    OpenJumpPrimaryButton(
                        title: AppText.string("profiles.select", language: language),
                        systemImage: "checkmark.circle.fill",
                        disabled: busy,
                        action: onSelect
                    )
                    .accessibilityIdentifier("profile.select")
                }

                HStack(spacing: OpenJumpSpacing.sm) {
                    Button(action: onHistory) {
                        Label(AppText.string("tab.history", language: language), systemImage: "clock")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(showSelectButton ? theme.surfaceContainerHigh : theme.primary, in: Capsule())
                            .foregroundStyle(showSelectButton ? theme.onSurface : theme.onPrimary)
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    .accessibilityLabel(AppText.string("profiles.history", language: language))
                    .accessibilityIdentifier("profile.history")

                    Button(action: onEdit) {
                        Label(AppText.string("profiles.edit", language: language), systemImage: "pencil")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(theme.surfaceContainerHigh, in: Capsule())
                            .foregroundStyle(theme.onSurface)
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    .accessibilityIdentifier("profile.edit")

                    Button(action: onReport) {
                        Label(AppText.string("report.shortLabel", language: language), systemImage: "doc.richtext")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, OpenJumpSpacing.md)
                            .frame(minHeight: 44)
                            .background(theme.surfaceContainerHigh, in: Capsule())
                            .foregroundStyle(theme.primary)
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    .accessibilityLabel(AppText.string("report.export", language: language))
                    .accessibilityIdentifier("profile.report")
                }
            }
        }
    }

    private func physicalChip(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(theme.onSurfaceVariant)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(theme.surfaceContainerHigh, in: Capsule())
    }

    // MARK: - Activity KPI Strip

    private var activitySummaryStrip: some View {
        let columns = [
            GridItem(.flexible(), spacing: OpenJumpSpacing.sm),
            GridItem(.flexible(), spacing: OpenJumpSpacing.sm),
        ]
        return VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            LazyVGrid(columns: columns, spacing: OpenJumpSpacing.sm) {
                OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(AppText.string("home.jumps.title", language: language), systemImage: "figure.run")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.onSurfaceVariant)
                            .lineLimit(1)
                        if countLoading {
                            ProgressView()
                                .frame(height: 28, alignment: .leading)
                                .accessibilityIdentifier("profile.historyCount.loading")
                                .accessibilityLabel(AppText.string("app.loading", language: language))
                        } else if let count {
                            Text(count.formatted(.number.locale(locale)))
                                .font(.title2.bold().monospacedDigit())
                                .foregroundStyle(theme.primary)
                        } else {
                            Text(verbatim: "—")
                                .font(.title2.bold())
                                .foregroundStyle(theme.onSurfaceVariant)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityIdentifier("profile.historyCount")

                kpiTile(
                    titleKey: "encoder.title",
                    systemImage: "speedometer",
                    value: encoderCount
                )
                kpiTile(
                    titleKey: "angles.title",
                    systemImage: "angle",
                    value: angleCount
                )
                kpiTile(
                    titleKey: "mobility.title",
                    systemImage: "figure.flexibility",
                    value: mobilityCount
                )
                kpiTile(
                    titleKey: "fvp.title",
                    systemImage: "function",
                    value: fvpCount
                )
            }
            if let countError {
                OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                    HStack(spacing: OpenJumpSpacing.sm) {
                        Text(verbatim: countError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("profile.historyCount.error")
                        Spacer(minLength: 0)
                        Button(AppText.string("common.retry", language: language)) {
                            Task { await loadCount() }
                        }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                        .disabled(countLoading)
                        .accessibilityIdentifier("profile.historyCount.retry")
                    }
                }
            }
        }
    }

    private func kpiTile(titleKey: String, systemImage: String, value: Int?, subtitle: String? = nil) -> some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
            VStack(alignment: .leading, spacing: 4) {
                Label(AppText.string(titleKey, language: language), systemImage: systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.onSurfaceVariant)
                    .lineLimit(1)
                Text(verbatim: value.map { $0.formatted(.number.locale(locale)) } ?? "—")
                    .font(.title2.bold().monospacedDigit())
                    .foregroundStyle(theme.onSurface)
                if let subtitle {
                    Text(verbatim: subtitle)
                        .font(.caption2)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Personal Records

    @ViewBuilder
    private var personalRecordsSection: some View {
        let records = PersonalRecords.calculate(
            measurements: analyticsMeasurements, athleteID: athlete.id
        )
        if !records.isEmpty {
            sectionBlock(titleKey: "profiles.personalRecords", systemImage: "trophy") {
                OpenJumpCard(surface: .low, padding: 0, cornerRadius: OpenJumpRadius.lg) {
                    VStack(spacing: 0) {
                        ForEach(Array(records.enumerated()), id: \.element.seriesKey) { index, record in
                            if index > 0 {
                                Divider().padding(.horizontal, OpenJumpSpacing.md)
                                    .overlay(theme.outlineVariant.opacity(0.35))
                            }
                            HStack(spacing: OpenJumpSpacing.md) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(seriesLabel(record.seriesKey))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(theme.onSurface)
                                    Text(record.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)))
                                        .font(.caption)
                                        .foregroundStyle(theme.onSurfaceVariant)
                                }
                                Spacer(minLength: OpenJumpSpacing.sm)
                                Text(formattedRecordValue(record))
                                    .font(.headline.bold().monospacedDigit())
                                    .foregroundStyle(theme.primary)
                            }
                            .padding(.horizontal, OpenJumpSpacing.lg)
                            .padding(.vertical, OpenJumpSpacing.md)
                            .frame(minHeight: 52)
                            .accessibilityIdentifier("profile.personalRecord")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Progress Charts

    @ViewBuilder
    private var progressChartsSection: some View {
        let seriesList = ProgressSeriesBuilder.build(
            measurements: analyticsMeasurements, athleteID: athlete.id
        )
        if !seriesList.isEmpty {
            sectionBlock(titleKey: "charts.title", systemImage: "chart.xyaxis.line") {
                OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                    ProgressChartsView(
                        seriesList: seriesList,
                        language: language,
                        locale: locale,
                        units: state.preferences.units,
                        colorblindMode: state.preferences.colorblindMode
                    )
                }
            }
        }
    }

    // MARK: - Consistency

    @ViewBuilder
    private var consistencySection: some View {
        let seriesList = ProgressSeriesBuilder.build(
            measurements: analyticsMeasurements, athleteID: athlete.id
        )
        let rows = seriesList.compactMap { series -> (series: AthleteProgressSeries, variability: SeriesVariability)? in
            guard let variability = ProgressSeriesBuilder.variability(of: series) else { return nil }
            return (series, variability)
        }
        if !rows.isEmpty {
            sectionBlock(titleKey: "profiles.consistency", systemImage: "waveform.path.ecg") {
                OpenJumpCard(surface: .low, padding: 0, cornerRadius: OpenJumpRadius.lg) {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.series.seriesKey) { index, row in
                            if index > 0 {
                                Divider().padding(.horizontal, OpenJumpSpacing.md)
                                    .overlay(theme.outlineVariant.opacity(0.35))
                            }
                            HStack(spacing: OpenJumpSpacing.md) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(seriesLabel(row.series.seriesKey))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(theme.onSurface)
                                    Text(rangeText(row.variability, metricKey: row.series.personalBest.metricKey, unit: row.series.personalBest.unit))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(theme.onSurfaceVariant)
                                }
                                Spacer(minLength: OpenJumpSpacing.sm)
                                Text(consistencyValue(row.variability, metricKey: row.series.personalBest.metricKey, unit: row.series.personalBest.unit))
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(theme.onSurface)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(theme.surfaceContainerHigh, in: Capsule())
                            }
                            .padding(.horizontal, OpenJumpSpacing.lg)
                            .padding(.vertical, OpenJumpSpacing.md)
                            .frame(minHeight: 52)
                            .accessibilityIdentifier("profile.consistency")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Bilateral Comparison

    @ViewBuilder
    private var bilateralSection: some View {
        if let group = BilateralComparisonGrouper.latestCompleteGroup(
            measurements: analyticsMeasurements, athleteID: athlete.id
        ), let summary = bilateralAggregation == .best ? group.best : group.mean {
            let leftColor = OpenJumpPalette.leftColor(colorblindMode: state.preferences.colorblindMode)
            let rightColor = OpenJumpPalette.rightColor(colorblindMode: state.preferences.colorblindMode)
            sectionBlock(titleKey: "bilateral.title", systemImage: "arrow.left.arrow.right") {
                OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                        Picker(
                            AppText.string("bilateral.title", language: language),
                            selection: $bilateralAggregation
                        ) {
                            Text(AppText.string("bilateral.best", language: language)).tag(BilateralAggregation.best)
                            Text(AppText.string("bilateral.mean", language: language)).tag(BilateralAggregation.mean)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("profile.bilateral.aggregation")

                        HStack(spacing: OpenJumpSpacing.sm) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(AppText.string("jumps.setup.left", language: language))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(leftColor)
                                Text(formattedMetricValue(key: group.metricKey, unit: group.unit, value: summary.leftValue))
                                    .font(.title3.bold().monospacedDigit())
                                    .foregroundStyle(theme.onSurface)
                            }
                            .padding(OpenJumpSpacing.md)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(leftColor.opacity(0.10), in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))

                            VStack(alignment: .leading, spacing: 4) {
                                Text(AppText.string("jumps.setup.right", language: language))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(rightColor)
                                Text(formattedMetricValue(key: group.metricKey, unit: group.unit, value: summary.rightValue))
                                    .font(.title3.bold().monospacedDigit())
                                    .foregroundStyle(theme.onSurface)
                            }
                            .padding(OpenJumpSpacing.md)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(rightColor.opacity(0.10), in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                        }

                        HStack {
                            Text(AppText.string("bilateral.asymmetry", language: language))
                                .font(.subheadline)
                                .foregroundStyle(theme.onSurfaceVariant)
                            Text(summary.asymmetryPercent.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + "%")
                                .font(.subheadline.bold().monospacedDigit())
                                .foregroundStyle(theme.primary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(theme.primaryContainer.opacity(0.5), in: Capsule())
                            Spacer()
                            Text(bilateralHigherSideText(summary))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.onSurface)
                        }
                        Text(group.dayStart.formatted(Date.FormatStyle(date: .abbreviated).locale(locale)))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                }
            }
        }
    }

    // MARK: - Latest Assessments

    @ViewBuilder
    private var encoderSummarySection: some View {
        if let session = lastEncoderSession {
            sectionBlock(titleKey: "encoder.title", systemImage: "speedometer") {
                Button { selectedEncoder = session } label: {
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                        HStack(spacing: OpenJumpSpacing.md) {
                            OpenJumpIconBadge(systemImage: "speedometer", size: 44, iconSize: 20)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: "\(encoderExerciseName(session.exercise, language: language)) · \(EncoderParse.formatLoad(session.loadKg, units: state.preferences.units, locale: locale))")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.onSurface)
                                Text(verbatim: "\(session.repetitions.count) \(AppText.string("encoder.tab.reps", language: language).lowercased()) · \(session.recordedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)))")
                                    .font(.caption)
                                    .foregroundStyle(theme.onSurfaceVariant)
                            }
                            Spacer(minLength: OpenJumpSpacing.sm)
                            if let best = session.bestMcv {
                                Text(verbatim: EncoderParse.formatSpeed(best, units: state.preferences.units, locale: locale))
                                    .font(.headline.bold().monospacedDigit())
                                    .foregroundStyle(theme.primary)
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var anglesSummarySection: some View {
        if let lastAngleAnalysis {
            sectionBlock(titleKey: "angles.title", systemImage: "angle") {
                Button { selectedAngle = lastAngleAnalysis } label: {
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                        HStack(spacing: OpenJumpSpacing.md) {
                            AngleThumbnail(frame: lastAngleAnalysis.frames.first)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: resolvedAngleTitle(for: lastAngleAnalysis, templates: angleTemplates, language: language))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.onSurface)
                                    .lineLimit(2)
                                Text(verbatim: "\(lastAngleAnalysis.frames.count) · \(lastAngleAnalysis.createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)))")
                                    .font(.caption)
                                    .foregroundStyle(theme.onSurfaceVariant)
                            }
                            Spacer(minLength: OpenJumpSpacing.sm)
                            Text(verbatim: lastAngleAnalysis.angleValue(locale: locale))
                                .font(.headline.bold().monospacedDigit())
                                .foregroundStyle(theme.primary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profile.recentAngles")
            }
        }
    }

    @ViewBuilder
    private var mobilitySummarySection: some View {
        if let lastMobility {
            let readings = lastMobility.readings.filter { $0.left != nil || $0.right != nil }
            sectionBlock(titleKey: "mobility.title", systemImage: "figure.flexibility") {
                Button {
                    Task {
                        if let store = state.store {
                            mobilityHistory = (try? await store.mobilityEvaluations(ownerID: athlete.id, limit: 100)) ?? [lastMobility]
                        } else {
                            mobilityHistory = [lastMobility]
                        }
                        selectedMobility = lastMobility
                    }
                } label: {
                    OpenJumpCard(surface: .low, padding: 0, cornerRadius: OpenJumpRadius.lg) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(readings.enumerated()), id: \.element.test) { index, reading in
                                if index > 0 {
                                    Divider().padding(.horizontal, OpenJumpSpacing.md)
                                        .overlay(theme.outlineVariant.opacity(0.35))
                                }
                                HStack {
                                    Text(AppText.string("mobility.test.\(reading.test.rawValue)", language: language))
                                        .font(.subheadline)
                                        .foregroundStyle(theme.onSurface)
                                    Spacer()
                                    Text(verbatim: mobilitySideSummary(reading))
                                        .font(.subheadline.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(theme.primary)
                                }
                                .padding(.horizontal, OpenJumpSpacing.lg)
                                .padding(.vertical, OpenJumpSpacing.md)
                                .frame(minHeight: 44)
                            }
                            Text(lastMobility.createdAt.formatted(
                                Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)
                            ))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .padding(.horizontal, OpenJumpSpacing.lg)
                            .padding(.bottom, OpenJumpSpacing.md)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var fvpSummarySection: some View {
        if let lastFvp {
            sectionBlock(titleKey: "fvp.title", systemImage: "function") {
                Button { selectedFvp = lastFvp } label: {
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                            HStack {
                                Text(AppText.string("protocol." + lastFvp.fvpProtocol.rawValue, language: language))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.onSurface)
                                Spacer()
                                Text(lastFvp.recordedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)))
                                    .font(.caption)
                                    .foregroundStyle(theme.onSurfaceVariant)
                            }
                            HStack(spacing: OpenJumpSpacing.sm) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(AppText.string("fvp.f0", language: language))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.onSurfaceVariant)
                                    Text(verbatim: formattedMetricParts(value: lastFvp.f0N, unit: "N", locale: locale).combined)
                                        .font(.title3.bold().monospacedDigit())
                                        .foregroundStyle(theme.primary)
                                }
                                .padding(OpenJumpSpacing.md)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                                .accessibilityIdentifier("profile.recentFvpF0")

                                if let pmax = lastFvp.pmaxW {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(AppText.string("fvp.pmax", language: language))
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(theme.onSurfaceVariant)
                                        Text(verbatim: formattedMetricParts(value: pmax, unit: "W", locale: locale).combined)
                                            .font(.title3.bold().monospacedDigit())
                                            .foregroundStyle(theme.primary)
                                    }
                                    .padding(OpenJumpSpacing.md)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                                    .accessibilityIdentifier("profile.recentFvpPmax")
                                }
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var athleteGroupsSection: some View {
        sectionBlock(titleKey: "groups.title", systemImage: "person.3") {
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: OpenJumpSpacing.xs) {
                        ForEach(athleteGroups) { group in
                            Text(verbatim: group.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(theme.primaryContainer.opacity(0.5), in: Capsule())
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var notesSection: some View {
        if let notes = athlete.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
            sectionBlock(titleKey: "profiles.notes", systemImage: "note.text") {
                OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                    Text(notes)
                        .font(.subheadline)
                        .foregroundStyle(theme.onSurface)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func sectionBlock<Content: View>(
        titleKey: String,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Label(AppText.string(titleKey, language: language), systemImage: systemImage)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(theme.onSurfaceVariant)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    // MARK: - Formatting helpers

    private func formattedShortLengthValue(centimeters: Double) -> String {
        formattedShortLength(centimeters, unit: state.preferences.units.shortLength, locale: locale).combined
    }

    private func bilateralHigherSideText(_ summary: BilateralSummary) -> String {
        switch summary.higherSide {
        case .left: return AppText.string("jumps.setup.left", language: language)
        case .right: return AppText.string("jumps.setup.right", language: language)
        case nil: return AppText.string("bilateral.tie", language: language)
        }
    }

    private func seriesLabel(_ key: PersonalRecordSeriesKey) -> String {
        var label = AppText.string(key.protocolKey.titleKey, language: language)
        if let side = key.side {
            label += " · " + AppText.string(side == "LEFT" ? "jumps.setup.left" : "jumps.setup.right", language: language)
        }
        if let dropHeightCm = key.dropHeightCm {
            label += " · " + formattedShortLengthValue(centimeters: dropHeightCm)
        }
        return label
    }

    private func formattedMetricValue(key: String, unit: String, value: Double) -> String {
        guard let metric = try? SavedMetric(key: key, unit: unit, value: value, ordinal: 0) else {
            return "\(value)"
        }
        return formattedMetric(metric, units: state.preferences.units, locale: locale)
    }

    private func formattedRecordValue(_ record: PersonalRecord) -> String {
        formattedMetricValue(key: record.metricKey, unit: record.unit, value: record.value)
    }

    private func consistencyValue(
        _ variability: SeriesVariability, metricKey: String, unit: String
    ) -> String {
        var parts: [String] = []
        if let cv = variability.coefficientOfVariationPercent {
            parts.append(cv.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + "%")
        }
        parts.append(formattedMetricValue(key: metricKey, unit: unit, value: variability.mean))
        return parts.joined(separator: " · ")
    }

    private func rangeText(
        _ variability: SeriesVariability, metricKey: String, unit: String
    ) -> String {
        formattedMetricValue(key: metricKey, unit: unit, value: variability.minimum)
            + " – "
            + formattedMetricValue(key: metricKey, unit: unit, value: variability.maximum)
    }

    private func mobilitySideSummary(_ reading: MobilityReading) -> String {
        let units = state.preferences.units
        func sideText(_ value: Double?) -> String {
            guard let value else { return "—" }
            let unit = mobilityDisplayUnit(for: reading.test, units: units)
            return MobilityFormState.formatValue(
                mobilityDisplayValue(value, test: reading.test, units: units),
                locale: locale,
                decimals: mobilityDisplayDecimals(for: reading.test, units: units)
            ) + MobilityFormState.unitSuffix(test: reading.test, unit: unit)
        }
        return "\(sideText(reading.left)) · \(sideText(reading.right))"
    }

    // MARK: - Data loading

    private func loadAnalytics() async {
        if loadedAthleteID != athlete.id {
            loadedAthleteID = athlete.id
            analyticsMeasurements = []
            encoderCount = nil
            lastEncoderSession = nil
            angleCount = nil
            lastAngleAnalysis = nil
            angleTemplates = []
            mobilityCount = nil
            lastMobility = nil
            fvpCount = nil
            lastFvp = nil
        }
        guard let store = state.store else { return }
        var collected: [SavedMeasurement] = []
        var cursor: (date: Date, id: UUID)? = nil
        var pages = 0
        do {
            while pages < 20 {
                let page = try await store.history(
                    ownerID: athlete.id, limit: 200, before: cursor
                )
                collected.append(contentsOf: page.items)
                guard let next = page.nextBefore else { break }
                cursor = next
                pages += 1
            }
            guard !Task.isCancelled else { return }
            async let countsTask = store.athleteActivityCounts(ownerID: athlete.id)
            async let encodersTask = store.encoderSessions(ownerID: athlete.id, limit: 1, includeTraces: false)
            async let anglesTask = store.angleAnalyses(ownerID: athlete.id, limit: 1)
            async let mobilityTask = store.mobilityEvaluations(ownerID: athlete.id, limit: 1)
            async let fvpTask = store.fvpAssessments(ownerID: athlete.id, limit: 1)
            async let groupsTask = store.groupsForAthlete(athleteID: athlete.id, includeArchived: false)
            let counts = try? await countsTask
            let encoders = (try? await encodersTask) ?? []
            let angles = (try? await anglesTask) ?? []
            let templates = angles.isEmpty ? [] : ((try? await store.angleTemplates(includeArchived: true)) ?? [])
            let mobility = (try? await mobilityTask) ?? []
            let fvp = (try? await fvpTask) ?? []
            let groups = (try? await groupsTask) ?? []
            guard !Task.isCancelled else { return }
            analyticsMeasurements = collected
            encoderCount = counts?.encoder ?? encoders.count
            lastEncoderSession = encoders.first
            angleCount = counts?.angles ?? angles.count
            lastAngleAnalysis = angles.first
            angleTemplates = templates
            mobilityCount = counts?.mobility ?? mobility.count
            lastMobility = mobility.first
            fvpCount = counts?.fvp ?? fvp.count
            lastFvp = fvp.first
            athleteGroups = groups
        } catch {
            // Analytics are decorative derivation; keep prior state.
        }
    }

    private func loadCount() async {
        guard !Task.isCancelled else { return }
        countRequest += 1
        let request = countRequest
        countLoading = true
        count = nil
        countError = nil
        guard let store = state.store else {
            if request == countRequest {
                countError = AppText.string("error.database", language: language)
                countLoading = false
            }
            return
        }
        do {
            let value = try await store.measurementCount(ownerID: athlete.id)
            guard !Task.isCancelled, request == countRequest else { return }
            count = value
            countLoading = false
        } catch {
            guard !Task.isCancelled, request == countRequest else { return }
            countError = displayError(error, language: language)
            countLoading = false
        }
    }
}
#endif
