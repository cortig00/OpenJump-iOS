#if os(iOS)
import Photos
import SwiftUI
import UIKit
import OpenJumpCore

/// Four-step onboarding matching the full OpenJump Studio toolkit:
/// 1. Discover tools — 4 animated previews, contextual chips, compact 2×2 grid
/// 2. More than measuring — share cards/HUD videos, 2-video comparator, PDF reports & privacy
/// 3. Personalize — editable frog avatar, athlete name, Personal vs Coach mode
/// 4. Preferences — unit system cards, live preview, theme cards, Fast Photos, optional sample jump
struct OnboardingView: View {
    @ObservedObject var state: AppState
    var onOpenDemo: ((AppState.PendingDemoRequest) -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    private var effectiveColorScheme: ColorScheme {
        state.preferences.theme == .dark ? .dark : (state.preferences.theme == .light ? .light : colorScheme)
    }

    private var theme: OpenJumpThemeColors {
        OpenJumpThemeColors.resolve(
            colorScheme: effectiveColorScheme,
            colorblindMode: state.preferences.colorblindMode
        )
    }

    private var windowInterfaceStyle: UIUserInterfaceStyle {
        state.preferences.theme == .dark ? .dark : (state.preferences.theme == .light ? .light : .unspecified)
    }

    private var accentUIColor: UIColor {
        OpenJumpPalette.accentUIColor(
            colorblindMode: state.preferences.colorblindMode,
            colorScheme: effectiveColorScheme
        )
    }

    enum PreviewTool: CaseIterable, Identifiable {
        case jumps, strength, videoAnalysis, mobility
        var id: Self { self }
    }

    private let totalSteps = 4

    @State private var step: Int = 1
    @State private var selectedTool: PreviewTool = .jumps
    @State private var athleteName: String = ""
    @State private var firstGroupName: String = ""
    @State private var avatarKey: String? = "avatar_frog_jump"
    @State private var targetAthleteID: UUID?
    @State private var createdGroupID: UUID?
    @State private var createdGroupSnapshot: AthleteGroup?
    @State private var stepThreeError: String?
    @State private var experienceMode: ExperienceMode = .personal
    @State private var showAvatarPicker = false
    @State private var savingAthlete = false
    @State private var initializedProfile = false
    @State private var showCustomUnits = false
    @State private var photosAccess = PHPhotoLibrary.authorizationStatus(for: .readWrite)

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }

    /// Card rows stack vertically at accessibility Dynamic Type sizes
    /// instead of truncating (same pattern as Settings).
    private var cardLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: OpenJumpSpacing.sm))
            : AnyLayout(HStackLayout(spacing: OpenJumpSpacing.sm))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            OpenJumpStepProgressBar(
                current: step,
                total: totalSteps,
                label: stepCounterLabel
            )
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.bottom, OpenJumpSpacing.md)

            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    switch step {
                    case 1: stepOneView
                    case 2: stepTwoCapabilitiesView
                    case 3: stepThreePersonalizeView
                    default: stepFourPreferencesView
                    }
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.vertical, OpenJumpSpacing.sm)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)

            bottomBar
        }
        .sheet(isPresented: $showAvatarPicker) {
            AvatarPicker(language: language, name: athleteName, selectedKey: avatarKey) { chosen in
                avatarKey = chosen
            }
            .environment(\.openJumpTheme, theme)
            .environment(\.openJumpAccent, Color(uiColor: accentUIColor))
            .environment(\.colorScheme, effectiveColorScheme)
            .preferredColorScheme(state.preferences.theme == .system ? nil : (state.preferences.theme == .dark ? .dark : .light))
        }
        .background(theme.background.ignoresSafeArea())
        .foregroundStyle(theme.onSurface)
        .environment(\.openJumpTheme, theme)
        .environment(\.colorScheme, effectiveColorScheme)
        .environment(\.guideModel, state.preferences.guideModel)
        .preferredColorScheme(state.preferences.theme == .system ? nil : (state.preferences.theme == .dark ? .dark : .light))
        .overlay(
            WindowAppearanceBridge(style: windowInterfaceStyle, tintColor: accentUIColor)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        )
        .onAppear {
            initializeIfNeeded()
            photosAccess = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                photosAccess = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            }
        }
    }

    private var stepCounterLabel: String {
        AppText.string("onboarding.stepCounter", language: language)
            .replacingOccurrences(of: "%1$ld", with: "\(step)")
            .replacingOccurrences(of: "%2$ld", with: "\(totalSteps)")
    }

    private func initializeIfNeeded() {
        guard !initializedProfile else { return }
        initializedProfile = true
        experienceMode = state.preferences.experienceMode
        if let active = state.athletes.first(where: { $0.id == state.preferences.selectedAthleteID && $0.archivedAt == nil })
            ?? state.athletes.first(where: { $0.archivedAt == nil }) {
            targetAthleteID = active.id
            athleteName = active.name
            avatarKey = active.avatarKey ?? "avatar_frog_jump"
        }
    }

    // MARK: Header & Footer

    private var header: some View {
        HStack(spacing: OpenJumpSpacing.sm) {
            OpenJumpBrandBadge(size: 34, iconSize: 20)
            Text(verbatim: "OpenJump Studio")
                .font(.title3.weight(.bold))
                .foregroundStyle(theme.onSurface)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer()
            Button(AppText.string("onboarding.skip", language: language)) {
                skipOnboarding()
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(theme.primary)
            .frame(minHeight: 44)
            .disabled(savingAthlete)
            .accessibilityIdentifier("onboarding.skip")
        }
        .padding(.horizontal, OpenJumpSpacing.lg)
        .padding(.vertical, OpenJumpSpacing.md)
    }

    private var bottomBar: some View {
        VStack(spacing: OpenJumpSpacing.xs) {
            HStack(spacing: OpenJumpSpacing.md) {
                if step > 1 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { step -= 1 }
                    } label: {
                        Text(AppText.string("onboarding.back", language: language))
                            .font(.body.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .padding(.horizontal, OpenJumpSpacing.md)
                            .frame(minHeight: 52)
                    }
                    .accessibilityIdentifier("onboarding.back")
                }
                OpenJumpPrimaryButton(
                    title: step == totalSteps
                        ? AppText.string("onboarding.start", language: language)
                        : AppText.string("onboarding.continue", language: language),
                    disabled: savingAthlete
                ) {
                    advance()
                }
                .accessibilityIdentifier(step == totalSteps ? "onboarding.start" : "onboarding.next")
            }

            if step == totalSteps && onOpenDemo != nil {
                let isStrength = selectedTool == .strength
                Button {
                    finishOnboarding(openDemo: isStrength ? .encoderSquat : .jumpCMJ)
                } label: {
                    Label(
                        AppText.string(isStrength ? "onboarding.trySampleSquat" : "onboarding.trySampleJump", language: language),
                        systemImage: "play.circle"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primary)
                    .frame(maxWidth: .infinity, minHeight: 38)
                }
                .buttonStyle(.plain)
                .disabled(savingAthlete)
                .accessibilityIdentifier("onboarding.tryDemo")
            }
        }
        .padding(.horizontal, OpenJumpSpacing.lg)
        .padding(.vertical, OpenJumpSpacing.md)
        .background(theme.background)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(theme.outlineVariant.opacity(0.35))
                .frame(height: 0.5)
        }
    }

    private func advance() {
        if step == 1 {
            withAnimation(.easeInOut(duration: 0.2)) { step = 2 }
        } else if step == 2 {
            withAnimation(.easeInOut(duration: 0.2)) { step = 3 }
        } else if step == 3 {
            state.preferences.experienceMode = experienceMode
            Task {
                let ok = await persistStepThreeProfileAndGroup()
                if ok {
                    withAnimation(.easeInOut(duration: 0.2)) { step = 4 }
                }
            }
        } else {
            finishOnboarding()
        }
    }

    @discardableResult
    private func persistStepThreeProfileAndGroup() async -> Bool {
        guard let store = state.store else { return true }
        let trimmed = athleteName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedGroup = experienceMode == .coach ? firstGroupName.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        guard !trimmed.isEmpty || !trimmedGroup.isEmpty else { return true }
        savingAthlete = true
        stepThreeError = nil
        defer { savingAthlete = false }
        do {
            if !trimmed.isEmpty {
                if let existingID = targetAthleteID,
                   let existing = state.athletes.first(where: { $0.id == existingID && $0.archivedAt == nil }) {
                    let updated = try Athlete(
                        id: existing.id,
                        name: trimmed,
                        weightKg: existing.weightKg,
                        heightCm: existing.heightCm,
                        notes: existing.notes,
                        createdAt: existing.createdAt,
                        updatedAt: Date(),
                        archivedAt: existing.archivedAt,
                        avatarKey: avatarKey
                    )
                    _ = try await store.updateAthlete(updated)
                    state.preferences.selectedAthleteID = existing.id
                } else {
                    let created = try await store.createAthlete(name: trimmed, avatarKey: avatarKey ?? "avatar_frog_jump")
                    targetAthleteID = created.id
                    state.preferences.selectedAthleteID = created.id
                }
                try await state.refresh()
            }
            if experienceMode == .coach && !trimmedGroup.isEmpty {
                let memberID = targetAthleteID ?? state.preferences.resolvedActiveAthleteID(in: state.athletes)
                let memberIDs = memberID.map { [$0] } ?? []
                if let existingGroup = createdGroupSnapshot {
                    let updatedGroup = try AthleteGroup(
                        id: existingGroup.id,
                        name: trimmedGroup,
                        notes: existingGroup.notes,
                        createdAt: existingGroup.createdAt,
                        updatedAt: Date(),
                        archivedAt: nil
                    )
                    createdGroupSnapshot = try await store.updateGroup(updatedGroup, memberIDs: memberIDs)
                } else {
                    let created = try await store.createGroup(name: trimmedGroup, memberIDs: memberIDs)
                    createdGroupID = created.id
                    createdGroupSnapshot = created
                }
                state.historyDidCommit()
            }
            return true
        } catch {
            stepThreeError = displayError(error, language: language)
            return false
        }
    }

    private func skipOnboarding() {
        Task {
            if step >= 3 {
                _ = await persistStepThreeProfileAndGroup()
            }
            await state.ensureDefaultAthleteIfNeeded()
            state.preferences.hasSeenOnboarding = true
            dismiss()
        }
    }

    private func finishOnboarding(openDemo demo: AppState.PendingDemoRequest? = nil) {
        state.preferences.experienceMode = experienceMode
        Task {
            _ = await persistStepThreeProfileAndGroup()
            await state.ensureDefaultAthleteIfNeeded()
            state.preferences.hasSeenOnboarding = true
            if let demo {
                onOpenDemo?(demo)
            }
            dismiss()
        }
    }

    // MARK: Step 1 — Discover OpenJump

    private var toolGridColumns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible(), spacing: OpenJumpSpacing.sm)]
        }
        return [
            GridItem(.flexible(), spacing: OpenJumpSpacing.sm),
            GridItem(.flexible(), spacing: OpenJumpSpacing.sm),
        ]
    }

    private var selectedToolChips: [(icon: String, key: String)] {
        switch selectedTool {
        case .jumps:
            return [
                ("speedometer", "onboarding.step1.chip.jumps.fps"),
                ("chart.xyaxis.line", "onboarding.step1.chip.jumps.fvp"),
                ("square.and.arrow.up", "onboarding.step1.chip.jumps.share"),
            ]
        case .strength:
            return [
                ("waveform.path.ecg", "onboarding.step1.chip.strength.live"),
                ("chart.line.uptrend.xyaxis", "onboarding.step1.chip.strength.curve"),
                ("film", "onboarding.step1.chip.strength.export"),
            ]
        case .videoAnalysis:
            return [
                ("angle", "onboarding.step1.chip.video.angles"),
                ("rectangle.split.2x1", "onboarding.step1.chip.video.dual"),
                ("film", "onboarding.step1.chip.video.export"),
            ]
        case .mobility:
            return [
                ("figure.flexibility", "onboarding.step1.chip.mobility.protocols"),
                ("arrow.left.and.right", "onboarding.step1.chip.mobility.symmetry"),
                ("chart.bar.xaxis", "onboarding.step1.chip.mobility.trends"),
            ]
        }
    }

    private var stepOneView: some View {
        let isDark = effectiveColorScheme == .dark
        return VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                Text(AppText.string("onboarding.step1.title", language: language))
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(AppText.string("onboarding.step1.subtitle", language: language))
                    .font(.subheadline)
                    .foregroundStyle(theme.onSurfaceVariant)
            }

            previewHeroCard

            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(selectedToolChips, id: \.key) { chip in
                    HStack(spacing: 4) {
                        Image(systemName: chip.icon)
                            .font(.caption2.weight(.semibold))
                            .accessibilityHidden(true)
                        Text(AppText.string(chip.key, language: language))
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(theme.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        theme.primaryContainer.opacity(isDark ? 0.48 : 0.65),
                        in: Capsule()
                    )
                }
            }
            .animation(.easeInOut(duration: 0.18), value: selectedTool)

            LazyVGrid(columns: toolGridColumns, spacing: OpenJumpSpacing.sm) {
                toolGridCard(
                    tool: .jumps,
                    icon: "figure.run",
                    title: AppText.string("home.jumps.title", language: language),
                    subtitle: AppText.string("home.bento.jumps.subtitle", language: language)
                )
                toolGridCard(
                    tool: .strength,
                    icon: "speedometer",
                    title: AppText.string("home.strength.title", language: language),
                    subtitle: AppText.string("home.bento.encoder.subtitle", language: language)
                )
                toolGridCard(
                    tool: .videoAnalysis,
                    icon: "viewfinder",
                    title: AppText.string("home.videoAnalysis.title", language: language),
                    subtitle: AppText.string("home.bento.video.subtitle", language: language)
                )
                toolGridCard(
                    tool: .mobility,
                    icon: "figure.flexibility",
                    title: AppText.string("home.mobility.title", language: language),
                    subtitle: AppText.string("home.bento.mobility.subtitle", language: language)
                )
            }
        }
        .accessibilityIdentifier("onboarding.step1")
    }

    private var previewHeroCard: some View {
        Group {
            switch selectedTool {
            case .jumps:
                OnboardingJumpPreview(language: language, units: state.preferences.units, locale: locale)
            case .strength: GuideVideoLoopView(scene: "PLATE")
            case .videoAnalysis: GuideVideoLoopView(scene: "angle-squat")
            case .mobility: MobilityMotionGuide(test: .kneeFlexion, language: language, showBadge: false)
            }
        }
        .id(selectedTool)
        .frame(maxHeight: horizontalSizeClass == .regular ? 260 : 196)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(selectedTool != .jumps)
    }

    private func toolGridCard(tool: PreviewTool, icon: String, title: String, subtitle: String) -> some View {
        let isSelected = selectedTool == tool
        let isDark = effectiveColorScheme == .dark
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) { selectedTool = tool }
        } label: {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                HStack(spacing: OpenJumpSpacing.xs) {
                    OpenJumpIconBadge(systemImage: icon, size: 36, iconSize: 16, emphasized: isSelected)
                    Spacer(minLength: 4)
                    ZStack {
                        Circle()
                            .stroke(isSelected ? theme.primary : theme.outlineVariant, lineWidth: 2)
                            .frame(width: 20, height: 20)
                        if isSelected {
                            Circle()
                                .fill(theme.primary)
                                .frame(width: 10, height: 10)
                        }
                    }
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            .padding(OpenJumpSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .background(
                isSelected
                    ? (isDark ? theme.primaryContainer.opacity(0.45) : theme.primaryContainer.opacity(0.38))
                    : theme.surfaceContainerLow,
                in: RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
                    .stroke(isSelected ? theme.primary.opacity(0.55) : theme.outlineVariant.opacity(0.4), lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Step 2 — More Than Measuring

    private var stepTwoCapabilitiesView: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                Text(AppText.string("onboarding.capabilities.title", language: language))
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(AppText.string("onboarding.capabilities.subtitle", language: language))
                    .font(.subheadline)
                    .foregroundStyle(theme.onSurfaceVariant)
            }

            VStack(spacing: OpenJumpSpacing.sm) {
                capabilityRow(
                    icon: .shareVideo,
                    titleKey: "onboarding.capabilities.share.title",
                    bodyKey: "onboarding.capabilities.share.body"
                )
                capabilityRow(
                    icon: .dualCompare,
                    titleKey: "onboarding.capabilities.compare.title",
                    bodyKey: "onboarding.capabilities.compare.body"
                )
                capabilityRow(
                    icon: .pdfReport,
                    titleKey: "onboarding.capabilities.reports.title",
                    bodyKey: "onboarding.capabilities.reports.body"
                )
                capabilityRow(
                    icon: .localPrivate,
                    titleKey: "onboarding.capabilities.local.title",
                    bodyKey: "onboarding.capabilities.local.body"
                )
            }
        }
        .accessibilityIdentifier("onboarding.step2")
    }

    private func capabilityRow(
        icon: OnboardingCapabilityIcon.Kind,
        titleKey: String,
        bodyKey: String
    ) -> some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            HStack(alignment: .top, spacing: OpenJumpSpacing.md) {
                OnboardingCapabilityIcon(kind: icon)
                    .frame(width: 52, height: 52)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(AppText.string(titleKey, language: language))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(AppText.string(bodyKey, language: language))
                        .font(.subheadline)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "80 kg × 5" sample load in the active mass unit (shared by the
    /// step-1 hero secondary and the step-3 live preview).
    private var sampleLoadText: String {
        let isLb = state.preferences.units.mass == .pounds
        let value = isLb ? 80.0 * 2.20462 : 80.0
        let unit = isLb ? "lb" : "kg"
        let num = value.formatted(.number.precision(.fractionLength(1)).locale(locale))
        return "\(num) \(unit) × 5"
    }

    // MARK: Step 3 — Personalize Experience

    private var stepThreePersonalizeView: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.xl) {
            Text(AppText.string("onboarding.step2.title", language: language))
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)

            HStack {
                Spacer()
                Button {
                    showAvatarPicker = true
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        AthleteAvatarView(name: athleteName.isEmpty ? "OJ" : athleteName, key: avatarKey, size: 108)
                            .padding(6)
                            .background(theme.surfaceContainerHigh, in: Circle())
                            .overlay(Circle().stroke(theme.primary.opacity(0.65), lineWidth: 3))
                        Image(systemName: "pencil")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(theme.onPrimary)
                            .frame(width: 32, height: 32)
                            .background(theme.primary, in: Circle())
                            .overlay(Circle().stroke(theme.background, lineWidth: 2))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppText.string("profiles.avatar", language: language))
                Spacer()
            }

            TextField(
                "",
                text: $athleteName,
                prompt: Text(
                    AppText.string(
                        experienceMode == .coach ? "onboarding.step2.firstAthletePlaceholder" : "onboarding.step2.namePlaceholder",
                        language: language
                    )
                )
                .foregroundColor(theme.onSurfaceVariant)
            )
            .textFieldStyle(.plain)
            .font(.body)
            .foregroundStyle(theme.onSurface)
            .tint(theme.primary)
            .padding(.horizontal, OpenJumpSpacing.lg)
            .frame(minHeight: 54)
            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    .stroke(theme.outlineVariant.opacity(0.85), lineWidth: 1.2)
            )
            .submitLabel(.done)
            .accessibilityIdentifier("onboarding.nameField")

            if experienceMode == .coach {
                TextField(
                    "",
                    text: $firstGroupName,
                    prompt: Text(AppText.string("onboarding.step2.firstGroupPlaceholder", language: language))
                        .foregroundColor(theme.onSurfaceVariant)
                )
                .textFieldStyle(.plain)
                .font(.body)
                .foregroundStyle(theme.onSurface)
                .tint(theme.primary)
                .padding(.horizontal, OpenJumpSpacing.lg)
                .frame(minHeight: 54)
                .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                        .stroke(theme.outlineVariant.opacity(0.85), lineWidth: 1.2)
                )
                .submitLabel(.done)
                .accessibilityIdentifier("onboarding.groupField")
            }

            if let stepThreeError {
                Label(stepThreeError, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(theme.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("onboarding.step3.error")
            }

            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                Text(AppText.string("onboarding.step2.modeQuestion", language: language))
                    .font(.headline)
                cardLayout {
                    modeCard(
                        mode: .personal,
                        avatar: "avatar_frog_jump",
                        title: AppText.string("settings.experienceMode.personal", language: language),
                        subtitle: AppText.string("settings.experienceMode.personalBody", language: language),
                        id: "onboarding.mode.personal"
                    )
                    modeCard(
                        mode: .coach,
                        avatar: "avatar_frog_coach",
                        title: AppText.string("settings.experienceMode.coach", language: language),
                        subtitle: AppText.string("settings.experienceMode.coachBody", language: language),
                        id: "onboarding.mode.coach"
                    )
                }
            }
        }
        .accessibilityIdentifier("onboarding.step3")
    }

    private func modeCard(mode: ExperienceMode, avatar: String, title: String, subtitle: String, id: String) -> some View {
        let isSelected = experienceMode == mode
        let isDark = effectiveColorScheme == .dark
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) { experienceMode = mode }
        } label: {
            VStack(spacing: OpenJumpSpacing.sm) {
                ZStack(alignment: .topTrailing) {
                    AthleteAvatarView(name: title, key: avatar, size: 72)
                        .frame(maxWidth: .infinity)
                        .padding(.top, OpenJumpSpacing.xs)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(theme.primary)
                            .background(Circle().fill(theme.surface))
                    }
                }
                Text(title)
                    .font(.headline)
                    .foregroundStyle(theme.onSurface)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(OpenJumpSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 162, alignment: .top)
            .background(
                isSelected
                    ? (isDark ? theme.primaryContainer.opacity(0.45) : theme.primaryContainer.opacity(0.38))
                    : theme.surfaceContainerLow,
                in: RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
                    .stroke(isSelected ? theme.primary : theme.outlineVariant.opacity(0.45), lineWidth: isSelected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Step 4 — Preferences & Live Preview

    private var stepFourPreferencesView: some View {
        let currentPreset = state.preferences.units.preset
        let cmjPreview = formattedShortLength(42.5, unit: state.preferences.units.shortLength, locale: locale).combined
        let flightPreview: String = {
            if let m = try? SavedMetric(key: "FLIGHT_TIME_MS", unit: "ms", value: 589, ordinal: 1) {
                return formattedMetric(m, units: state.preferences.units, locale: locale)
            }
            return "589 ms"
        }()
        let squatSpeedPreview: String = {
            let isFt = state.preferences.units.speed == .feetPerSecond
            let value = isFt ? 0.85 * 3.28084 : 0.85
            let unit = isFt ? "ft/s" : "m/s"
            let num = value.formatted(.number.precision(.fractionLength(2)).locale(locale))
            return "\(num) \(unit)"
        }()
        let squatLoadPreview = sampleLoadText

        return VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                Text(AppText.string("onboarding.step3.title", language: language))
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(AppText.string("onboarding.step3.subtitle", language: language))
                    .font(.subheadline)
                    .foregroundStyle(theme.onSurfaceVariant)
            }

            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                Text(AppText.string("onboarding.step3.unitsTitle", language: language))
                    .font(.headline)
                cardLayout {
                    unitCard(
                        selected: currentPreset == .metric && !showCustomUnits,
                        badge: "20 kg",
                        icon: "ruler",
                        title: AppText.string("settings.metric", language: language)
                    ) {
                        showCustomUnits = false
                        state.preferences.selectPreset(.metric)
                    }
                    unitCard(
                        selected: currentPreset == .unitedStates && !showCustomUnits,
                        badge: "45 lb",
                        icon: "ruler",
                        title: AppText.string("settings.us", language: language)
                    ) {
                        showCustomUnits = false
                        state.preferences.selectPreset(.unitedStates)
                    }
                    unitCard(
                        selected: currentPreset == .custom || showCustomUnits,
                        badge: nil,
                        icon: "slider.horizontal.3",
                        title: AppText.string("settings.custom", language: language)
                    ) {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showCustomUnits = true
                        }
                    }
                }
                if showCustomUnits || currentPreset == .custom {
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                        VStack(spacing: 10) {
                            customUnitRow("settings.short", $state.preferences.units.shortLength)
                            customUnitRow("settings.horizontal", $state.preferences.units.horizontalDistance)
                            customUnitRow("settings.encoderDisplacement", $state.preferences.units.encoderDisplacement)
                            customUnitRow("settings.mass", $state.preferences.units.mass)
                            customUnitRow("settings.speed", $state.preferences.units.speed) { $0 == .metersPerSecond ? "m/s" : "ft/s" }
                            customUnitRow("settings.timing", $state.preferences.units.timing)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                Text(AppText.string("onboarding.step3.preview", language: language))
                    .font(.headline)
                cardLayout {
                    previewMiniCard(icon: "figure.run", label: "CMJ", value: cmjPreview, detail: flightPreview)
                    previewMiniCard(icon: "speedometer", label: AppText.string("encoder.exercise.squat", language: language), value: squatSpeedPreview, detail: squatLoadPreview)
                }
            }

            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                Text(AppText.string("settings.theme", language: language))
                    .font(.headline)
                cardLayout {
                    themeCard(mode: .system, icon: "circle.lefthalf.filled", title: AppText.string("settings.system", language: language))
                    themeCard(mode: .light, icon: "sun.max.fill", title: AppText.string("settings.light", language: language))
                    themeCard(mode: .dark, icon: "moon.fill", title: AppText.string("settings.dark", language: language))
                }
            }

            fastPhotosCard
        }
        .accessibilityIdentifier("onboarding.step4")
    }

    private var fastPhotosCard: some View {
        let statusPill: (text: String, color: Color)? = {
            switch photosAccess {
            case .authorized:
                return (AppText.string("settings.fastPhotos.active", language: language), theme.primary)
            case .limited:
                return (AppText.string("settings.fastPhotos.limited", language: language), theme.warning)
            case .denied, .restricted:
                return (AppText.string("settings.fastPhotos.denied", language: language), theme.onSurfaceVariant)
            case .notDetermined:
                return nil
            @unknown default:
                return nil
            }
        }()

        return OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    OpenJumpIconBadge(systemImage: "photo.on.rectangle", size: 36, iconSize: 17)
                    Text(AppText.string("settings.fastPhotos", language: language))
                        .font(.headline)
                        .foregroundStyle(theme.onSurface)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: OpenJumpSpacing.xs)
                    if let statusPill {
                        HStack(spacing: 4) {
                            if photosAccess == .authorized {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption.weight(.semibold))
                            }
                            Text(verbatim: statusPill.text)
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(statusPill.color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(statusPill.color.opacity(0.14), in: Capsule())
                    }
                }

                Text(AppText.string("onboarding.step3.fastPhotosBody", language: language))
                    .font(.subheadline)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)

                Label(AppText.string("onboarding.step3.fastPhotosPrivacy", language: language), systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)

                if photosAccess == .notDetermined {
                    Button {
                        Task { photosAccess = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
                    } label: {
                        Text(AppText.string("onboarding.step3.fastPhotosAction", language: language))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("onboarding.fastPhotos.enable")
                } else if photosAccess == .limited || photosAccess == .denied || photosAccess == .restricted {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text(AppText.string("tab.settings", language: language))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func customUnitRow<T: CaseIterable & Hashable & RawRepresentable>(
        _ key: String, _ selection: Binding<T>, label: @escaping (T) -> String = { $0.rawValue }
    ) -> some View where T.RawValue == String {
        LabeledContent(AppText.string(key, language: language)) {
            Picker(AppText.string(key, language: language), selection: selection) {
                ForEach(Array(T.allCases), id: \.self) { option in
                    Text(label(option)).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 132)
        }
    }

    private func unitCard(selected: Bool, badge: String?, icon: String, title: String, action: @escaping () -> Void) -> some View {
        let isDark = effectiveColorScheme == .dark
        return Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let badge {
                            Text(verbatim: badge)
                                .font(.caption.bold())
                                .monospacedDigit()
                                .foregroundStyle(theme.onPrimary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(theme.primary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        } else {
                            Image(systemName: icon)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(theme.primary)
                                .frame(height: 28)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 36)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(theme.primary)
                            .offset(x: 4, y: -4)
                    }
                }
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(OpenJumpSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 90)
            .background(
                selected
                    ? (isDark ? theme.primaryContainer.opacity(0.45) : theme.primaryContainer.opacity(0.38))
                    : theme.surfaceContainerLow,
                in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    .stroke(selected ? theme.primary : theme.outlineVariant.opacity(0.45), lineWidth: selected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func previewMiniCard(icon: String, label: String, value: String, detail: String) -> some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: icon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.onSurfaceVariant)
                    Text(label)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.onSurfaceVariant)
                        .lineLimit(1)
                }
                Text(verbatim: value)
                    .font(.title3.bold())
                    .monospacedDigit()
                    .foregroundStyle(theme.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(verbatim: detail)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(theme.onSurfaceVariant)
                    .lineLimit(1)
            }
        }
    }

    private func themeCard(mode: ThemeMode, icon: String, title: String) -> some View {
        let selected = state.preferences.theme == mode
        let isDark = effectiveColorScheme == .dark
        return Button {
            state.preferences.theme = mode
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: icon)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(selected ? theme.primary : theme.onSurfaceVariant)
                        .frame(maxWidth: .infinity, minHeight: 36)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(theme.primary)
                            .offset(x: 4, y: -4)
                    }
                }
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
            }
            .padding(OpenJumpSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 82)
            .background(
                selected
                    ? (isDark ? theme.primaryContainer.opacity(0.45) : theme.primaryContainer.opacity(0.38))
                    : theme.surfaceContainerLow,
                in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    .stroke(selected ? theme.primary : theme.outlineVariant.opacity(0.45), lineWidth: selected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct OnboardingCapabilityIcon: View {
    enum Kind {
        case shareVideo, dualCompare, pdfReport, localPrivate
    }

    let kind: Kind
    @Environment(\.openJumpTheme) private var theme

    private var tint: Color {
        switch kind {
        case .shareVideo: return theme.primary
        case .dualCompare: return theme.dataBlue
        case .pdfReport: return theme.warning
        case .localPrivate: return theme.positive
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(0.09), tint.opacity(0.20)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            switch kind {
            case .shareVideo:
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 28))
                    .offset(x: -2, y: -2)
                badge("arrow.up.right")
            case .dualCompare:
                HStack(spacing: 3) {
                    videoPane(theme.primary)
                    videoPane(tint)
                }
                .offset(y: -2)
                badge("arrow.left.arrow.right", x: 0)
            case .pdfReport:
                Image(systemName: "doc.fill")
                    .font(.system(size: 33))
                    .offset(x: -2, y: -1)
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach([5, 8, 11], id: \.self) { height in
                        Capsule().frame(width: 3, height: CGFloat(height))
                    }
                }
                .foregroundStyle(theme.surface)
                .offset(x: -3, y: 1)
                Text(verbatim: "PDF")
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .foregroundStyle(theme.onSurface)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 4))
                    .offset(x: 7, y: 12)
            case .localPrivate:
                Image(systemName: "shield.fill")
                    .font(.system(size: 33))
                Image(systemName: "lock.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(theme.surface)
                    .offset(y: -1)
            }
        }
        .foregroundStyle(tint.gradient)
    }

    private func videoPane(_ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(color.gradient)
            .frame(width: 16, height: 25)
            .overlay {
                Image(systemName: "play.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(theme.surface)
                    .offset(y: -2)
            }
    }

    private func badge(_ symbol: String, x: CGFloat = 11) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .heavy))
            .foregroundStyle(tint)
            .frame(width: 19, height: 19)
            .background(theme.surface, in: Circle())
            .offset(x: x, y: 11)
    }
}
#endif
