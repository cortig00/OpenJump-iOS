#if os(iOS)
import SwiftUI
import OpenJumpCore

/// Scalable inline athlete quick-picker shared across Home, Jumps, Mobility,
/// Angles/Video Analysis, and FVP. Supports local search, active group
/// filtering, quick creation of a new athlete, and optional jump to Team/Profile.
struct AthleteQuickPickerSheet: View {
    @ObservedObject var state: AppState
    var onSelect: ((Athlete) -> Void)? = nil
    var onOpenTeam: (() -> Void)? = nil

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var activeGroups: [AthleteGroupSummary] = []
    @State private var groupMap: [UUID: [AthleteGroup]] = [:]
    @State private var selectedGroupID: UUID?
    @State private var showCreateAthlete = false

    private var language: AppLanguage { state.preferences.language }
    private var activeAthletes: [Athlete] {
        state.athletes.filter { $0.archivedAt == nil }
    }
    private var currentAthleteID: UUID? {
        state.preferences.resolvedActiveAthleteID(in: state.athletes)
    }

    private var filteredAthletes: [Athlete] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return activeAthletes.filter { athlete in
            if let groupID = selectedGroupID {
                let groups = groupMap[athlete.id] ?? []
                if !groups.contains(where: { $0.id == groupID }) { return false }
            }
            if trimmed.isEmpty { return true }
            return athlete.name.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: OpenJumpSpacing.sm) {
                if activeAthletes.count > 4 || !query.isEmpty {
                    searchBar
                        .foregroundStyle(theme.onSurface)
                }
                if !activeGroups.isEmpty {
                    groupChips
                        .foregroundStyle(theme.onSurface)
                }
                ScrollView {
                    VStack(spacing: OpenJumpSpacing.sm) {
                        if filteredAthletes.isEmpty {
                            OpenJumpEmptyState(
                                title: AppText.string("profiles.noResults", language: language),
                                systemImage: "person.crop.circle"
                            ) {
                                if !query.isEmpty || selectedGroupID != nil {
                                    Button(AppText.string("common.clearSearch", language: language)) {
                                        query = ""
                                        selectedGroupID = nil
                                    }
                                    .buttonStyle(.bordered)
                                    .frame(minHeight: 44)
                                }
                            }
                            .frame(minHeight: 200)
                        } else {
                            ForEach(filteredAthletes) { athlete in
                                athleteRow(athlete)
                            }
                        }

                        if let onOpenTeam {
                            OpenJumpSecondaryButton(
                                title: AppText.string(
                                    state.preferences.experienceMode == .coach ? "tab.team" : "tab.profile",
                                    language: language
                                ),
                                systemImage: state.preferences.experienceMode == .coach ? "person.2" : "person"
                            ) {
                                dismiss()
                                onOpenTeam()
                            }
                            .padding(.top, OpenJumpSpacing.sm)
                        }
                    }
                    .padding(.horizontal, OpenJumpSpacing.lg)
                    .padding(.bottom, OpenJumpSpacing.xl)
                    .foregroundStyle(theme.onSurface)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .padding(.top, OpenJumpSpacing.sm)
            .background(theme.background.ignoresSafeArea())
            .openJumpNavigationBar(title: AppText.string("home.athletePicker.title", language: language))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                        .frame(minHeight: 44)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showCreateAthlete = true
                    } label: {
                        Image(systemName: "plus")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(AppText.string("profiles.add", language: language))
                    .accessibilityIdentifier("athletePicker.add")
                }
            }
            .task { await loadGroups() }
            .sheet(isPresented: $showCreateAthlete) {
                AthleteEditor(state: state, athlete: nil, autoSelectOnCreate: true) {
                    Task {
                        try? await state.refresh()
                        await loadGroups()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(theme.onSurfaceVariant)
                .accessibilityHidden(true)
            TextField(
                "",
                text: $query,
                prompt: Text(AppText.string("profiles.search", language: language))
                    .foregroundColor(theme.onSurfaceVariant)
            )
            .foregroundStyle(theme.onSurface)
            .tint(theme.primary)
            .textContentType(.none)
            .autocorrectionDisabled()
            .accessibilityIdentifier("athletePicker.search")
            if !query.isEmpty {
                Button { query = "" } label: {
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
        .padding(.horizontal, OpenJumpSpacing.lg)
    }

    private var groupChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: OpenJumpSpacing.xs) {
                filterChip(title: AppText.string("groups.all", language: language), isSelected: selectedGroupID == nil) {
                    selectedGroupID = nil
                }
                ForEach(activeGroups) { summary in
                    filterChip(title: summary.group.name, isSelected: selectedGroupID == summary.group.id) {
                        selectedGroupID = summary.group.id
                    }
                }
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
        }
    }

    private func filterChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? theme.onPrimary : theme.onSurfaceVariant)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(isSelected ? accentColor : theme.surfaceContainerHigh, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func athleteRow(_ athlete: Athlete) -> some View {
        let isSelected = athlete.id == currentAthleteID
        let groups = groupMap[athlete.id] ?? []
        return Button {
            state.preferences.selectedAthleteID = athlete.id
            onSelect?(athlete)
            dismiss()
        } label: {
            OpenJumpCard(surface: isSelected ? .container : .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                HStack(spacing: OpenJumpSpacing.md) {
                    AthleteAvatarView(name: athlete.name, key: athlete.avatarKey, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(athlete.name)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(theme.onSurface)
                            .lineLimit(1)
                        if !groups.isEmpty {
                            Text(verbatim: groups.prefix(2).map(\.name).joined(separator: " · ") + (groups.count > 2 ? " +\(groups.count - 2)" : ""))
                                .font(.caption)
                                .foregroundStyle(theme.onSurfaceVariant)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(theme.primary)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("athletePicker.row.\(athlete.id.uuidString)")
    }

    private func loadGroups() async {
        guard let store = state.store else { return }
        async let loadedGroups = store.groupsWithActiveMemberCount(includeArchived: false)
        async let loadedMap = store.activeGroupsByAthleteID()
        activeGroups = (try? await loadedGroups) ?? []
        groupMap = (try? await loadedMap) ?? [:]
    }
}
#endif
