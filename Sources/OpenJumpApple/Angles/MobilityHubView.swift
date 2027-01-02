#if os(iOS)
import SwiftUI
import OpenJumpCore

/// Dedicated hub for clinical Mobility & Technique assessments:
/// bilateral pre-recorded mobility battery, guided goniometry exercises,
/// ROM trends, and custom template management.
struct MobilityHubView: View {
    @ObservedObject var state: AppState
    var onClose: (() -> Void)? = nil
    var openTeam: (() -> Void)? = nil

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accent
    @Environment(\.dismiss) private var dismiss

    private enum HubTab: Int, Hashable {
        case battery
        case guided
    }

    private enum Route: Hashable {
        case battery
        case guided(AnglePlacementTemplate)
        case trends
        case templates
    }

    @State private var selectedTab: HubTab = .battery
    @State private var navPath: [Route] = []
    @State private var showAthletePicker = false

    private var language: AppLanguage { state.preferences.language }
    private var activeAthlete: Athlete? {
        guard let id = state.preferences.resolvedActiveAthleteID(in: state.athletes) else { return nil }
        return state.athletes.first(where: { $0.id == id && $0.archivedAt == nil })
    }
    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    private var guidedTemplates: [AnglePlacementTemplate] {
        AnglePlacementTemplate.allCases.filter { $0 != .free }
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            VStack(spacing: 0) {
                OpenJumpUnderlineTabBar(
                    tabs: [
                        (tab: .battery, title: text("mobility.hub.tab.battery"), accessibilityID: "mobility.hub.tab.battery"),
                        (tab: .guided, title: text("mobility.hub.tab.guided"), accessibilityID: "mobility.hub.tab.guided"),
                    ],
                    selection: $selectedTab
                )

                ScrollView {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                        switch selectedTab {
                        case .battery:
                            batteryHeroCard
                            toolsSection
                        case .guided:
                            guidedSection
                        }
                    }
                    .padding(.horizontal, OpenJumpSpacing.lg)
                    .padding(.vertical, OpenJumpSpacing.md)
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(theme.onSurface)
                }
            }
            .background(theme.background.ignoresSafeArea())
            .openJumpEnsureTabBarVisible(when: navPath.isEmpty)
            .openJumpModuleHeader(
                title: text("mobility.title"),
                language: language,
                showBackButton: true,
                backIdentifier: "mobility.hub.close",
                onBack: { if let onClose { onClose() } else { dismiss() } },
                showAthleteChip: true,
                athlete: activeAthlete,
                athleteChipIdentifier: "mobility.hub.athleteChip",
                onSelectAthlete: { showAthletePicker = true }
            )
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .battery:
                    MobilityFlowView(
                        state: state,
                        onClose: { if !navPath.isEmpty { navPath.removeLast() } },
                        isPushed: true,
                        openTeam: openTeam
                    )
                case .guided(let template):
                    AnglesEditorView(
                        state: state,
                        launchMode: .guidedMobility(template),
                        onClose: { if !navPath.isEmpty { navPath.removeLast() } },
                        isPushed: true,
                        openTeam: openTeam
                    )
                case .trends:
                    AngleTrendsView(state: state, isPushed: true)
                case .templates:
                    AngleTemplatesView(state: state, isPushed: true) {}
                }
            }
            .sheet(isPresented: $showAthletePicker) {
                AthleteQuickPickerSheet(state: state, onOpenTeam: openTeam)
            }
        }
    }

    private var batteryHeroCard: some View {
        Button {
            navPath.append(.battery)
        } label: {
            OpenJumpCard(surface: .container, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.xl) {
                HStack(spacing: OpenJumpSpacing.md) {
                    Image(systemName: "figure.flexibility")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(theme.onPrimary)
                        .frame(width: 52, height: 52)
                        .background(accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(text("mobility.hub.batteryTitle"))
                            .font(.headline.bold())
                            .foregroundStyle(theme.onSurface)
                        Text(text("mobility.hub.batteryBody"))
                            .font(.subheadline)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.subheadline.bold())
                        .foregroundStyle(theme.onSurfaceVariant)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("mobility.hub.battery")
    }

    private var guidedSection: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(text("mobility.hub.guidedTitle"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(text("mobility.hub.guidedSubtitle"))
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
            }

            OpenJumpCard(surface: .low, padding: 0, cornerRadius: OpenJumpRadius.lg) {
                VStack(spacing: 0) {
                    ForEach(Array(guidedTemplates.enumerated()), id: \.element.id) { index, template in
                        Button {
                            navPath.append(.guided(template))
                        } label: {
                            HStack(spacing: OpenJumpSpacing.md) {
                                if let scene = template.artwork {
                                    GuideArtwork(scene: scene)
                                        .frame(width: 66, height: 42)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .accessibilityHidden(true)
                                } else {
                                    Image(systemName: "angle")
                                        .font(.headline)
                                        .foregroundStyle(accent)
                                        .frame(width: 66, height: 42)
                                        .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .accessibilityHidden(true)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(text(template.titleKey))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(theme.onSurface)
                                        .lineLimit(1)
                                    Text(text(template.suggestedPreset.titleKey))
                                        .font(.caption)
                                        .foregroundStyle(theme.onSurfaceVariant)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption.bold())
                                    .foregroundStyle(theme.onSurfaceVariant)
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, OpenJumpSpacing.md)
                            .padding(.vertical, 10)
                            .frame(minHeight: 56)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("mobility.hub.guided.\(template.key)")

                        if index + 1 < guidedTemplates.count {
                            Divider()
                                .padding(.leading, 94)
                                .overlay(theme.outlineVariant.opacity(0.35))
                        }
                    }
                }
            }
        }
    }

    private var toolsSection: some View {
        OpenJumpCard(surface: .low, padding: 0, cornerRadius: OpenJumpRadius.lg) {
            VStack(spacing: 0) {
                OpenJumpActionRow(
                    title: text("angles.trends.title"),
                    subtitle: text("mobility.hub.trendsBody"),
                    systemImage: "chart.xyaxis.line",
                    action: { navPath.append(.trends) }
                )
                .accessibilityIdentifier("mobility.hub.trends")

                Divider()
                    .padding(.leading, 74)
                    .overlay(theme.outlineVariant.opacity(0.35))

                OpenJumpActionRow(
                    title: text("angles.templates.manage"),
                    subtitle: text("mobility.hub.templatesBody"),
                    systemImage: "slider.horizontal.3",
                    action: { navPath.append(.templates) }
                )
                .accessibilityIdentifier("mobility.hub.templates")
            }
        }
    }
}
#endif
