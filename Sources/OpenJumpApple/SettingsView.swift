#if os(iOS)
import SwiftUI
import Photos
import PhotosUI
import OpenJumpCore

/// Shared layout for settings destinations, including export and restore.
struct SettingsPage<Content: View>: View {
    @Environment(\.openJumpTheme) private var theme
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16, content: content)
                .padding(16)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .background(theme.background.ignoresSafeArea())
        .openJumpNavigationBarBackground()
        // Keep native swipe-back without a system-language "Back" label
        // next to an independently localized app title.
        .toolbarRole(.editor)
    }
}

struct SettingsCard<Content: View>: View {
    @Environment(\.openJumpTheme) private var theme
    let title: String?
    let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.headline).foregroundStyle(theme.onSurface).accessibilityAddTraits(.isHeader)
            }
            OpenJumpCard {
                VStack(alignment: .leading, spacing: 14) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private enum SettingsSheet: String, Identifiable {
    case mode = "settings.experienceMode"
    case camera = "settings.camera"
    case jumps = "home.jumps.title"
    case sampleVideos = "settings.sampleVideos"
    var id: String { rawValue }
}

/// Fixed-detent bottom sheet wrapper for compact Settings pickers.
/// Uses deterministic detents so iOS 16.0 never loops inside `_transitionWillBegin:`.
struct CompactSettingsSheet<Content: View>: View {
    let title: String
    let closeTitle: String
    let themeMode: ThemeMode
    let idealHeight: CGFloat
    let onDismiss: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var sheetDetents: Set<PresentationDetent> {
        if typeSize.isAccessibilitySize || horizontalSizeClass == .regular {
            return [.large]
        }
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let windowHeight = (scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first)?.bounds.height ?? 640
        let maxHeight = max(360, windowHeight * 0.85)
        let target = min(idealHeight, maxHeight)
        return target >= maxHeight ? [.large] : [.height(target), .large]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: OpenJumpSpacing.sm) {
                Text(title)
                    .font(.title3.bold())
                    .foregroundStyle(theme.onSurface)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(closeTitle, action: onDismiss)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(theme.primary)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("settings.done")
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 8)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)

            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                    content()
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 24)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(theme.onSurface)
        .background(theme.background.ignoresSafeArea())
        .presentationDetents(sheetDetents)
        .presentationDragIndicator(.visible)
        .preferredColorScheme(themeMode == .system ? nil : (themeMode == .dark ? .dark : .light))
    }
}

private extension AppLanguage {
    var nativeName: String {
        switch self {
        case .system: AppText.string("settings.system", language: self)
        case .es: "Español"
        case .es419: "Español (Latinoamérica)"
        case .en: "English"
        case .fr: "Français"
        case .de: "Deutsch"
        case .ptBR: "Português (Brasil)"
        case .ptPT: "Português (Portugal)"
        case .it: "Italiano"
        case .tr: "Türkçe"
        case .pl: "Polski"
        case .ja: "日本語"
        case .ko: "한국어"
        case .hi: "हिन्दी"
        case .zhHans: "简体中文"
        }
    }
}

private extension ThemeMode {
    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        }
    }
}

private extension UnitPreset {
    var labelKey: String {
        switch self {
        case .metric: "settings.metric"
        case .unitedStates: "settings.us"
        case .custom: "settings.custom"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var state: AppState
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openURL) private var openURL
    let openDemo: (AppState.PendingDemoRequest) -> Void
    @State private var selectedDemo: AppState.PendingDemoRequest?
    @State private var activeSheet: SettingsSheet?
    @State private var showOnboarding = false
    @State private var storageSummary: ArchivedVideoStorageSummary?
    @Environment(\.scenePhase) private var scenePhase
    @State private var photosAccess = PHPhotoLibrary.authorizationStatus(for: .readWrite)

    private var preferences: AppPreferences { state.preferences }
    private func text(_ key: String) -> String { AppText.string(key, language: preferences.language) }

    private var appearanceSummary: String {
        var parts = [text("settings." + preferences.theme.rawValue)]
        if preferences.colorblindMode {
            parts.append(text("settings.colorblindMode"))
        }
        return parts.joined(separator: " · ")
    }

    private var cameraFpsSummary: String {
        if preferences.jumpCameraFps == preferences.encoderCameraFps {
            return preferences.jumpCameraFps == 0 ? text("settings.autoFps") : "\(preferences.jumpCameraFps) fps"
        }
        let jumpLabel = preferences.jumpCameraFps == 0 ? text("settings.autoFps") : "\(preferences.jumpCameraFps) fps"
        let encoderLabel = preferences.encoderCameraFps == 0 ? text("settings.autoFps") : "\(preferences.encoderCameraFps) fps"
        return "\(text("home.jumps.title")): \(jumpLabel) · \(text("encoder.title")): \(encoderLabel)"
    }

    private var lastBackupDetail: String {
        guard let date = preferences.lastBackupCreatedAt else { return "JSON · CSV · ZIP" }
        let formatted = date.formatted(
            .dateTime.day().month(.abbreviated).year().hour().minute().locale(preferences.effectiveLocale)
        )
        return String(format: text("settings.backupLast"), locale: preferences.effectiveLocale, formatted)
    }

    private var photosAccessSummary: String {
        switch photosAccess {
        case .authorized: return text("settings.fastPhotos.active")
        case .limited: return text("settings.fastPhotos.limited")
        case .denied, .restricted: return text("settings.fastPhotos.denied")
        case .notDetermined: return text("settings.fastPhotos.off")
        @unknown default: return text("settings.fastPhotos.off")
        }
    }

    private var storageSummaryText: String {
        guard let storageSummary else { return "—" }
        guard storageSummary.videoCount > 0 else { return text("settings.storage.noVideos") }
        let count = storageSummary.videoCount.formatted(.number.locale(preferences.effectiveLocale))
        let size = storageSummary.totalBytes.formatted(.byteCount(style: .file).locale(preferences.effectiveLocale))
        return "\(count) · \(size)"
    }

    private var buildSummary: String {
        let identity = AppBuildIdentity(infoDictionary: Bundle.main.infoDictionary)
        if let version = identity.version, let build = identity.build {
            return "\(text("help.build.version")) \(version) (\(build))"
        }
        return text("help.build.unknown")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    general
                    measurement
                    data
                    about
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .background(theme.background.ignoresSafeArea())
            .openJumpEnsureTabBarVisible()
            .openJumpNavigationBarBackground()
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    HStack(spacing: 8) {
                        OpenJumpBrandBadge(size: 32, iconSize: 19)
                        Text(text("tab.settings")).font(.title3.bold()).foregroundStyle(theme.onSurface)
                    }
                    .accessibilityAddTraits(.isHeader)
                }
            }
            .accessibilityIdentifier("settings.content")
            .onAppear {
                photosAccess = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            }
            .task(id: state.historyRevision) {
                await reloadStorageSummary()
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    photosAccess = PHPhotoLibrary.authorizationStatus(for: .readWrite)
                }
            }
            .fullScreenCover(isPresented: $showOnboarding, onDismiss: {
                guard let demo = selectedDemo else { return }
                selectedDemo = nil
                openDemo(demo)
            }) {
                OnboardingView(state: state) { demo in
                    selectedDemo = demo
                }
            }
            .sheet(item: $activeSheet, onDismiss: {
                guard let demo = selectedDemo else { return }
                selectedDemo = nil
                openDemo(demo)
            }) { item in
                if item == .sampleVideos {
                    SampleVideosSheet(state: state) { demo in
                        selectedDemo = demo
                        activeSheet = nil
                    }
                } else {
                    SettingsCompactSheet(sheet: item, preferences: preferences)
                }
            }
        }
    }

    private func reloadStorageSummary() async {
        let dirs = ArchivedVideoDirectories(
            jump: state.savedJumpVideoDirectory,
            encoder: state.savedEncoderVideoDirectory
        )
        storageSummary = await Task.detached(priority: .utility) {
            ArchivedVideoStore.storageSummary(directories: dirs)
        }.value
    }

    private var general: some View {
        group("settings.general") {
            Button { activeSheet = .mode } label: {
                rowContent(
                    "settings.experienceMode",
                    summary: text("settings.experienceMode." + preferences.experienceMode.rawValue)
                ) {
                    AthleteAvatarView(
                        name: "",
                        key: preferences.experienceMode == .personal ? "avatar_frog_jump" : "avatar_frog_coach",
                        size: 36
                    )
                    .accessibilityHidden(true)
                }
            }
            .accessibilityIdentifier(SettingsSheet.mode.rawValue)
            separator
            NavigationLink {
                LanguageSettingsView(preferences: preferences)
            } label: {
                row("settings.appLanguage", "globe", summary: preferences.language == .system ? text("settings.system") : preferences.language.nativeName)
            }
            .accessibilityIdentifier("settings.language")
            separator
            NavigationLink {
                AppearanceSettingsView(preferences: preferences)
            } label: {
                row("settings.appearance", "paintpalette.fill", summary: appearanceSummary)
            }
            .accessibilityIdentifier("settings.theme")
            separator
            NavigationLink {
                UnitPreferencesView(preferences: preferences)
            } label: {
                row("settings.units", "ruler.fill", summary: text(preferences.units.preset.labelKey))
            }
            .accessibilityIdentifier("settings.units")
            separator
            NavigationLink {
                ReportBrandingSettingsView(preferences: preferences)
            } label: {
                row("report.branding.title", "doc.richtext", summary: reportBrandingSummary)
            }
            .accessibilityIdentifier("settings.reports")
        }
    }

    private var reportBrandingSummary: String {
        let org = preferences.reportOrganizationName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !org.isEmpty { return org }
        switch preferences.reportVisualStyle {
        case .modern: return text("report.style.modern")
        case .brand: return text("report.style.brand")
        case .print: return text("report.style.print")
        }
    }

    private var measurement: some View {
        group("settings.measurement") {
            entry(.camera, "video.fill", summary: cameraFpsSummary, id: "settings.camera")
            separator
            entry(
                .jumps,
                "figure.run",
                summary: text(preferences.markMovementStart ? "settings.advanced" : "settings.basic"),
                id: "settings.movement"
            )
            separator
            NavigationLink {
                EncoderSettingsView(preferences: preferences)
            } label: {
                row("encoder.title", "speedometer", summary: preferences.plateLabel)
            }
            .accessibilityIdentifier("settings.encoder")
        }
    }

    private var data: some View {
        group("settings.data") {
            Button {
                if photosAccess == .notDetermined {
                    Task { photosAccess = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
                } else if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                row(
                    "settings.fastPhotos",
                    "photo.on.rectangle",
                    summary: photosAccessSummary,
                    detail: text("settings.fastPhotos.hint"),
                    summaryColor: (photosAccess == .authorized) ? theme.primary : (photosAccess == .limited ? theme.warning : theme.onSurfaceVariant)
                )
            }
            .accessibilityIdentifier("settings.fastPhotos")
            separator
            NavigationLink {
                SettingsPage {
                    ArchivedVideoStorageCard(state: state)
                    Label(text("export.privacy"), systemImage: "lock.shield")
                        .font(.footnote)
                        .foregroundStyle(theme.onSurfaceVariant)
                }
                .navigationTitle(text("export.archivedVideos"))
                .navigationBarTitleDisplayMode(.inline)
            } label: {
                row(
                    "export.archivedVideos",
                    "film.stack.fill",
                    summary: storageSummaryText,
                    detail: text("settings.storage.rowHint")
                )
            }
            .accessibilityIdentifier("settings.storage")
            separator
            NavigationLink {
                SettingsPage {
                    OpenJumpCard(padding: 0) {
                        VStack(spacing: 0) {
                            NavigationLink { AppleDataExportView(state: state) } label: {
                                row("export.title", "square.and.arrow.up", detail: lastBackupDetail)
                            }
                            .accessibilityIdentifier("settings.dataExport")
                            separator
                            NavigationLink { BackupRestoreView(state: state) } label: {
                                row("backup.title", "arrow.down.doc")
                            }
                            .accessibilityIdentifier("settings.backup")
                        }
                        .buttonStyle(.plain)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(text("externalImport.sectionTitle"))
                            .font(.headline)
                            .foregroundStyle(theme.onSurface)
                            .accessibilityAddTraits(.isHeader)
                        OpenJumpCard(padding: 0) {
                            VStack(spacing: 0) {
                                NavigationLink { ExternalAppImportView(state: state, source: .myJump2) } label: {
                                    row(
                                        "externalImport.myJump2.title",
                                        "square.and.arrow.down.on.square",
                                        detail: text("externalImport.myJump2.subtitle")
                                    )
                                }
                                .accessibilityIdentifier("settings.importMyJump2")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Label(text("export.privacy"), systemImage: "lock.shield")
                        .font(.footnote).foregroundStyle(theme.onSurfaceVariant)
                }
                .navigationTitle(text("settings.backupGroup"))
                .navigationBarTitleDisplayMode(.inline)
            } label: {
                row("settings.backupGroup", "tray.and.arrow.down.fill", detail: lastBackupDetail)
            }
            .accessibilityIdentifier("settings.backupGroup")
            separator
            NavigationLink {
                PrivacyPolicyView(language: preferences.language)
            } label: {
                row("settings.privacy", "hand.raised.fill", detail: text("settings.privacyHint"))
            }
            .accessibilityIdentifier("settings.privacy")
        }
    }

    private var about: some View {
        group("settings.about") {
            Button { activeSheet = .sampleVideos } label: {
                row("settings.sampleVideos", "play.rectangle.fill", detail: text("settings.sampleVideos.summary"))
            }
            .accessibilityIdentifier("settings.sampleVideos")
            separator
            Button { showOnboarding = true } label: { row("settings.replayOnboarding", "sparkles") }
                .accessibilityIdentifier("settings.replayOnboarding")
            separator
            NavigationLink { HelpView(language: preferences.language, markMovementStart: preferences.markMovementStart) } label: {
                row("settings.help", "questionmark.circle.fill")
            }
            .accessibilityIdentifier("settings.help")
            separator
            Button {
                if AboutDiagnostics.isAllowedExternalURL(AboutDiagnostics.appStoreReviewURL),
                   let url = URL(string: AboutDiagnostics.appStoreReviewURL) {
                    openURL(url)
                }
            } label: {
                row("settings.rateApp", "star.fill", detail: text("settings.rateApp.hint"))
            }
            .accessibilityIdentifier("settings.rateApp")
            separator
            NavigationLink { AboutView(state: state) } label: {
                row("settings.about", "info.circle.fill", summary: buildSummary)
            }
            .accessibilityIdentifier("settings.about")
        }
    }

    private func group<Content: View>(_ key: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text(key)).font(.headline).foregroundStyle(theme.onSurface).accessibilityAddTraits(.isHeader)
            OpenJumpCard(padding: 0) {
                VStack(spacing: 0, content: content).buttonStyle(.plain)
            }
        }
    }

    private var separator: some View {
        Rectangle().fill(theme.outlineVariant.opacity(0.55)).frame(height: 0.5).padding(.leading, 60)
    }

    private func entry(_ item: SettingsSheet, _ icon: String, summary: String? = nil,
                       detail: String? = nil, id: String? = nil) -> some View {
        Button { activeSheet = item } label: { row(item.rawValue, icon, summary: summary, detail: detail) }
            .accessibilityIdentifier(id ?? item.rawValue)
    }

    private func row(
        _ key: String,
        _ symbol: String,
        summary: String? = nil,
        detail: String? = nil,
        summaryColor: Color? = nil
    ) -> some View {
        rowContent(key, summary: summary, detail: detail, summaryColor: summaryColor) {
            OpenJumpIconBadge(systemImage: symbol, size: 36, iconSize: 17)
        }
    }

    private func rowContent<Leading: View>(
        _ key: String,
        summary: String? = nil,
        detail: String? = nil,
        summaryColor: Color? = nil,
        @ViewBuilder leading: () -> Leading
    ) -> some View {
        HStack(spacing: 12) {
            leading()
            VStack(alignment: .leading, spacing: 3) {
                Text(text(key))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                    .fixedSize(horizontal: false, vertical: true)
                if let summary {
                    Text(summary)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(summaryColor ?? theme.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(theme.onSurfaceVariant)
                .accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
    }
}

private extension AppPreferences {
    var plateLabel: String {
        formattedShortLength(plateDiameterCm, unit: units.shortLength, locale: effectiveLocale).combined
    }
}

private struct SettingsCompactSheet: View {
    let sheet: SettingsSheet
    @ObservedObject var preferences: AppPreferences
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private func text(_ key: String) -> String { AppText.string(key, language: preferences.language) }

    private var idealHeight: CGFloat {
        switch sheet {
        case .mode: return 340
        case .camera: return 470
        case .jumps: return 620
        case .sampleVideos: return 380
        }
    }

    var body: some View {
        CompactSettingsSheet(
            title: text(sheet.rawValue),
            closeTitle: text("common.done"),
            themeMode: preferences.theme,
            idealHeight: idealHeight,
            onDismiss: { dismiss() }
        ) {
            switch sheet {
            case .mode:
                experienceModeCards
            case .camera:
                CameraFpsSheetContent(preferences: preferences)
            case .jumps:
                jumpMarkingCards
            case .sampleVideos:
                EmptyView()
            }
        }
    }

    private var experienceModeCards: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: OpenJumpSpacing.sm))
            : AnyLayout(HStackLayout(spacing: OpenJumpSpacing.sm))
        return VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            Text(text("onboarding.step2.modeQuestion"))
                .font(.subheadline)
                .foregroundStyle(theme.onSurfaceVariant)
            layout {
                ForEach(ExperienceMode.allCases, id: \.self) { mode in
                    let key = "settings.experienceMode." + mode.rawValue
                    let selected = preferences.experienceMode == mode
                    let avatarKey = mode == .personal ? "avatar_frog_jump" : "avatar_frog_coach"
                    previewChoiceCard(
                        title: text(key),
                        description: text(key + "Body"),
                        selected: selected,
                        id: "settings.experienceMode." + mode.rawValue
                    ) {
                        preferences.experienceMode = mode
                        dismiss()
                    } preview: {
                        AthleteAvatarView(name: "", key: avatarKey, size: 78)
                            .padding(.top, OpenJumpSpacing.xs)
                            .accessibilityHidden(true)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var jumpMarkingCards: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: OpenJumpSpacing.sm))
            : AnyLayout(HStackLayout(spacing: OpenJumpSpacing.sm))
        return VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            Text(text("settings.movement"))
                .font(.subheadline)
                .foregroundStyle(theme.onSurfaceVariant)
            layout {
                previewChoiceCard(
                    title: text("settings.basic"),
                    description: "\(text("jumps.event.takeoff")) · \(text("jumps.event.landing"))",
                    selected: !preferences.markMovementStart,
                    id: "settings.jump.basic"
                ) {
                    preferences.markMovementStart = false
                    dismiss()
                } preview: {
                    JumpMarkingPreviewCanvas(advanced: false)
                        .frame(maxWidth: .infinity)
                        .frame(height: 92)
                }

                previewChoiceCard(
                    title: text("settings.advanced"),
                    description: "\(text("jumps.event.movementStart")) · \(text("jumps.event.takeoff")) · \(text("jumps.event.landing"))",
                    selected: preferences.markMovementStart,
                    id: "settings.jump.advanced"
                ) {
                    preferences.markMovementStart = true
                    dismiss()
                } preview: {
                    JumpMarkingPreviewCanvas(advanced: true)
                        .frame(maxWidth: .infinity)
                        .frame(height: 92)
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                Text(text("settings.advanced"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primary)
                Text(text("settings.movementHint"))
                    .font(.footnote)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }

            OpenJumpCard(padding: OpenJumpSpacing.md) {
                MetricGlossary(language: preferences.language, topic: .jumps)
            }
        }
    }

    private func previewChoiceCard<Preview: View>(
        title: String,
        description: String,
        selected: Bool,
        id: String,
        action: @escaping () -> Void,
        @ViewBuilder preview: () -> Preview
    ) -> some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: OpenJumpSpacing.sm) {
                    preview()
                        .frame(maxWidth: .infinity, minHeight: 88, alignment: .center)
                    VStack(spacing: 4) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(theme.onSurface)
                            .multilineTextAlignment(.center)
                        Text(description)
                            .font(.footnote)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(OpenJumpSpacing.md)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(theme.primary)
                        .padding(8)
                        .accessibilityHidden(true)
                }
            }
            .background(
                selected ? theme.primaryContainer.opacity(0.45) : theme.surfaceContainerLow,
                in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    .stroke(selected ? theme.primary : theme.outlineVariant, lineWidth: selected ? 2 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

/// Full-screen Language destination pushed laterally like iOS Settings.
private struct LanguageSettingsView: View {
    @ObservedObject var preferences: AppPreferences
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    private func text(_ key: String) -> String { AppText.string(key, language: preferences.language) }

    var body: some View {
        SettingsPage {
            OpenJumpCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(AppLanguage.allCases.enumerated()), id: \.element) { index, language in
                        if index > 0 {
                            Rectangle()
                                .fill(theme.outlineVariant.opacity(0.5))
                                .frame(height: 0.5)
                                .padding(.leading, 16)
                        }
                        let selected = preferences.language == language
                        Button {
                            preferences.language = language
                            dismiss()
                        } label: {
                            HStack {
                                Text(language == .system ? text("settings.system") : language.nativeName)
                                    .font(.body.weight(selected ? .semibold : .regular))
                                    .foregroundStyle(theme.onSurface)
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(theme.primary)
                                        .accessibilityHidden(true)
                                }
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 52)
                            .background(selected ? theme.primaryContainer.opacity(0.28) : Color.clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("settings.language.\(language.rawValue)")
                    }
                }
            }
        }
        .navigationTitle(text("settings.appLanguage"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Full-screen Appearance destination pushed laterally (Theme previews, Guide model, Colorblind mode).
private struct AppearanceSettingsView: View {
    @ObservedObject var preferences: AppPreferences
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    private func text(_ key: String) -> String { AppText.string(key, language: preferences.language) }

    var body: some View {
        SettingsPage {
            themeChoices
            guideModelChoices
            OpenJumpCard {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(isOn: $preferences.colorblindMode) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(text("settings.colorblindMode")).font(.body.weight(.semibold))
                            Text(text("settings.colorblindMode.hint"))
                                .font(.footnote)
                                .foregroundStyle(theme.onSurfaceVariant)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(theme.primary)
                    .accessibilityIdentifier("settings.colorblindMode")
                    HStack(spacing: 6) {
                        ForEach([theme.primary, theme.dataBlue, theme.warning, theme.error], id: \.self) { color in
                            Capsule().fill(color).frame(height: 8)
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
        }
        .navigationTitle(text("settings.appearance"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ title: String, detail: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.medium))
                    if let detail { Text(detail).font(.footnote).foregroundStyle(theme.onSurfaceVariant) }
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? theme.primary : theme.onSurfaceVariant)
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minHeight: 50)
            .background(selected ? theme.primaryContainer.opacity(0.35) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var guideModelChoices: some View {
        OpenJumpCard {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                Text(text("guide.model.title")).font(.headline)
                HStack {
                    JumpSequenceArtwork(protocolKey: .cmj)
                    JumpSequenceArtwork(protocolKey: .sj)
                }
                .environment(\.guideModel, preferences.guideModel)
                .accessibilityHidden(true)
                ForEach(GuideAthleteModel.allCases, id: \.self) { model in
                    choice(text("guide.model." + model.rawValue),
                           detail: model == .mixed ? text("guide.model.hint") : nil,
                           selected: preferences.guideModel == model) {
                        preferences.guideModel = model
                    }
                    .accessibilityIdentifier("settings.guideModel." + model.rawValue)
                }
            }
        }
    }

    private var themeChoices: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: OpenJumpSpacing.sm)) : AnyLayout(HStackLayout(spacing: OpenJumpSpacing.sm))
        return layout {
            ForEach(ThemeMode.allCases, id: \.self) { mode in
                let selected = preferences.theme == mode
                Button {
                    preferences.theme = mode
                } label: {
                    ZStack(alignment: .topTrailing) {
                        VStack(spacing: 8) {
                            ThemePreviewCanvas(mode: mode, colorblindMode: preferences.colorblindMode)
                                .frame(maxWidth: .infinity)
                                .frame(height: 68)
                            Text(text("settings." + mode.rawValue))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(selected ? theme.primary : theme.onSurface)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)

                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(theme.primary)
                                .padding(6)
                                .accessibilityHidden(true)
                        }
                    }
                    .background(
                        selected ? theme.primaryContainer.opacity(0.45) : theme.surfaceContainerLow,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(selected ? theme.primary : theme.outlineVariant, lineWidth: selected ? 2 : 1)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("settings.theme." + mode.rawValue)
            }
        }
    }
}

/// Full-screen Default Loads destination pushed from Encoder settings.
private struct DefaultLoadsSettingsView: View {
    @ObservedObject var preferences: AppPreferences

    var body: some View {
        SettingsPage {
            EncoderDefaultLoadsSection(preferences: preferences)
        }
        .navigationTitle(AppText.string("encoder.defaultLoads.title", language: preferences.language))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Dedicated Encoder settings subpage mirroring Android 1.6 (`PlateDiameterCard`,
/// default loads, and Live Encoder configuration).
private struct EncoderSettingsView: View {
    private enum EncoderSheet: String, Identifiable {
        case plate, liveAlerts
        var id: String { rawValue }
    }

    @ObservedObject var preferences: AppPreferences
    @Environment(\.openJumpTheme) private var theme
    @State private var activeSheet: EncoderSheet?

    private func text(_ key: String) -> String { AppText.string(key, language: preferences.language) }

    private var defaultLoadsSummary: String {
        let count = EncoderExercise.allCases.filter { preferences.defaultLoadKg(for: $0) > 0 }.count
        if count == 0 {
            return text("encoder.defaultLoads.hint")
        }
        return String(
            format: text("settings.defaultLoads.configured"),
            locale: preferences.effectiveLocale,
            count,
            EncoderExercise.allCases.count
        )
    }

    private var liveAlertsSummary: String {
        let config = preferences.liveEncoderAlertConfig
        let locale = preferences.effectiveLocale
        let speedSymbol = preferences.units.speed == .feetPerSecond ? "ft/s" : "m/s"
        var parts: [String] = []
        if config.voiceEnabled {
            parts.append(text("encoder.live.config.voice"))
        } else if config.beepsEnabled {
            parts.append(text("encoder.live.config.beeps"))
        }
        if let minV = config.minVelocityMps {
            let minStr = EncoderParse.format(MeasurementPresentation.speed(minV, as: preferences.units.speed), locale: locale, decimals: 2)
            if let maxV = config.targetMaxVelocityMps, maxV > minV {
                let maxStr = EncoderParse.format(MeasurementPresentation.speed(maxV, as: preferences.units.speed), locale: locale, decimals: 2)
                parts.append("\(minStr)–\(maxStr) \(speedSymbol)")
            } else {
                parts.append("≥ \(minStr) \(speedSymbol)")
            }
        }
        if let loss = config.maxVelocityLossPercent {
            parts.append("VL \(Int(loss.rounded()))%")
        }
        if let rom = config.romDropThresholdPercent {
            parts.append("ROM -\(rom)%")
        }
        if let pause = config.eccentricPauseCueSeconds {
            parts.append("⏸ \(pause) s")
        }
        if let idle = config.autoStopIdleSeconds {
            parts.append("Auto \(idle) s")
        }
        if config.barPathMode == .liveAndSummary {
            parts.append("X–Y")
        }
        if config.recordVideo {
            parts.append("MP4")
        }
        return parts.isEmpty ? text("encoder.live.off") : parts.joined(separator: " · ")
    }

    var body: some View {
        SettingsPage {
            VStack(alignment: .leading, spacing: 8) {
                Text(text("encoder.title"))
                    .font(.headline)
                    .foregroundStyle(theme.onSurface)
                    .accessibilityAddTraits(.isHeader)
                OpenJumpCard(padding: 0) {
                    VStack(spacing: 0) {
                        Button { activeSheet = .plate } label: {
                            PlateDiameterCard(title: text("settings.plate"), value: preferences.plateLabel)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings.plate")

                        Rectangle()
                            .fill(theme.outlineVariant.opacity(0.5))
                            .frame(height: 0.5)

                        NavigationLink {
                            DefaultLoadsSettingsView(preferences: preferences)
                        } label: {
                            HStack(spacing: 12) {
                                OpenJumpIconBadge(systemImage: "scalemass.fill", size: 36, iconSize: 17)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(text("encoder.defaultLoads.title"))
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(theme.onSurface)
                                    Text(defaultLoadsSummary)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(theme.primary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.footnote.bold())
                                    .foregroundStyle(theme.onSurfaceVariant)
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(minHeight: 64)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings.defaultLoads")
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(text("encoder.live.title"))
                    .font(.headline)
                    .foregroundStyle(theme.onSurface)
                    .accessibilityAddTraits(.isHeader)
                OpenJumpCard(padding: 0) {
                    Button { activeSheet = .liveAlerts } label: {
                        HStack(spacing: 12) {
                            OpenJumpIconBadge(systemImage: "speaker.wave.2.fill", size: 36, iconSize: 17)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(text("encoder.live.config.title"))
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(theme.onSurface)
                                Text(liveAlertsSummary)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(theme.primary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.footnote.bold())
                                .foregroundStyle(theme.onSurfaceVariant)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(minHeight: 64)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.liveAlerts")
                }
            }
        }
        .navigationTitle(text("encoder.title"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $activeSheet) { item in
            switch item {
            case .plate:
                CompactSettingsSheet(
                    title: text("settings.plate"),
                    closeTitle: text("common.done"),
                    themeMode: preferences.theme,
                    idealHeight: 330,
                    onDismiss: { activeSheet = nil }
                ) {
                    PlateDiameterSheetContent(preferences: preferences)
                }
            case .liveAlerts:
                LiveEncoderConfigSheet(
                    config: $preferences.liveEncoderAlertConfig,
                    language: preferences.language,
                    locale: preferences.effectiveLocale,
                    units: preferences.units,
                    onChange: { _ in }
                )
                .preferredColorScheme(preferences.theme == .system ? nil : (preferences.theme == .dark ? .dark : .light))
                .presentationDetents([.large])
            }
        }
    }
}

/// Olympic plate diameter illustration matching Android 1.6's `PlateDiameterCard`.
private struct PlateDiameterCard: View {
    let title: String
    let value: String
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        HStack(spacing: OpenJumpSpacing.md) {
            Canvas { context, size in
                let radius = min(size.width, size.height) / 2
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let rim = theme.onPrimaryContainer

                context.fill(
                    Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                    with: .color(theme.primaryContainer)
                )
                let outerR = radius * 0.94
                context.stroke(
                    Path(ellipseIn: CGRect(x: center.x - outerR, y: center.y - outerR, width: outerR * 2, height: outerR * 2)),
                    with: .color(rim),
                    lineWidth: radius * 0.06
                )
                let midR = radius * 0.77
                context.stroke(
                    Path(ellipseIn: CGRect(x: center.x - midR, y: center.y - midR, width: midR * 2, height: midR * 2)),
                    with: .color(rim.opacity(0.32)),
                    lineWidth: radius * 0.035
                )
                let hubR = radius * 0.24
                context.fill(
                    Path(ellipseIn: CGRect(x: center.x - hubR, y: center.y - hubR, width: hubR * 2, height: hubR * 2)),
                    with: .color(rim)
                )
                let boreR = radius * 0.12
                context.fill(
                    Path(ellipseIn: CGRect(x: center.x - boreR, y: center.y - boreR, width: boreR * 2, height: boreR * 2)),
                    with: .color(theme.surface)
                )

                let dx: CGFloat = 0.7071
                let dy: CGFloat = -0.7071
                for sign: CGFloat in [-1, 1] {
                    let start = CGPoint(x: center.x + dx * radius * 0.24 * sign, y: center.y + dy * radius * 0.24 * sign)
                    let tip = CGPoint(x: center.x + dx * radius * 0.88 * sign, y: center.y + dy * radius * 0.88 * sign)
                    var shaft = Path()
                    shaft.move(to: start)
                    shaft.addLine(to: tip)
                    context.stroke(shaft, with: .color(rim), style: StrokeStyle(lineWidth: 2, lineCap: .round))

                    var headA = Path()
                    headA.move(to: tip)
                    headA.addLine(to: CGPoint(x: tip.x, y: tip.y + radius * 0.20 * sign))
                    context.stroke(headA, with: .color(rim), style: StrokeStyle(lineWidth: 2, lineCap: .round))

                    var headB = Path()
                    headB.move(to: tip)
                    headB.addLine(to: CGPoint(x: tip.x - radius * 0.20 * sign, y: tip.y))
                    context.stroke(headB, with: .color(rim), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
            }
            .frame(width: 80, height: 80)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                Text(verbatim: value)
                    .font(.title2.bold().monospacedDigit())
                    .foregroundStyle(theme.primary)
            }
            Spacer(minLength: 0)
            Image(systemName: "pencil")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.onSurfaceVariant)
                .accessibilityHidden(true)
        }
        .padding(OpenJumpSpacing.md)
        .contentShape(Rectangle())
    }
}

/// Mini app-window preview for System / Light / Dark matching Android 1.6's `ThemePreview`.
private struct ThemePreviewCanvas: View {
    let mode: ThemeMode
    let colorblindMode: Bool

    private func drawMiniScreen(context: inout GraphicsContext, size: CGSize, colors: OpenJumpThemeColors) {
        let unit = min(size.width / 88, size.height / 68)
        let frameW = 62 * unit
        let frameH = 55 * unit
        let origin = CGPoint(x: size.width / 2 - frameW / 2, y: size.height - frameH)
        let frameRect = CGRect(x: origin.x, y: origin.y, width: frameW, height: frameH)
        let framePath = Path(roundedRect: frameRect, cornerRadius: 8 * unit)
        context.fill(framePath, with: .color(colors.surface))
        context.stroke(framePath, with: .color(colors.outlineVariant), lineWidth: max(1, unit))

        let headerRect = CGRect(x: origin.x + 7 * unit, y: origin.y + 7 * unit, width: 22 * unit, height: 4 * unit)
        context.fill(Path(roundedRect: headerRect, cornerRadius: 2 * unit), with: .color(colors.primary))

        for index in 0...2 {
            let rowY = origin.y + (20 + CGFloat(index) * 12) * unit
            let dotR = 3 * unit
            context.fill(
                Path(ellipseIn: CGRect(x: origin.x + 10 * unit - dotR, y: rowY - dotR, width: dotR * 2, height: dotR * 2)),
                with: .color(colors.primary)
            )
            let barW: CGFloat = (index == 1 ? 28 : 37) * unit
            let barRect = CGRect(x: origin.x + 17 * unit, y: rowY - 1.5 * unit, width: barW, height: 3 * unit)
            context.fill(Path(roundedRect: barRect, cornerRadius: 1.5 * unit), with: .color(colors.onSurface.opacity(0.32)))
        }
    }

    var body: some View {
        let lightColors = OpenJumpThemeColors.resolve(colorScheme: .light, colorblindMode: colorblindMode)
        let darkColors = OpenJumpThemeColors.resolve(colorScheme: .dark, colorblindMode: colorblindMode)
        Canvas { context, size in
            switch mode {
            case .light:
                drawMiniScreen(context: &context, size: size, colors: lightColors)
            case .dark:
                drawMiniScreen(context: &context, size: size, colors: darkColors)
            case .system:
                var left = context
                left.clip(to: Path(CGRect(x: 0, y: 0, width: size.width / 2, height: size.height)))
                drawMiniScreen(context: &left, size: size, colors: lightColors)
                var right = context
                right.clip(to: Path(CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height)))
                drawMiniScreen(context: &right, size: size, colors: darkColors)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct CameraFpsSheetContent: View {
    @ObservedObject var preferences: AppPreferences
    @Environment(\.openJumpTheme) private var theme

    private func text(_ key: String) -> String { AppText.string(key, language: preferences.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            Text(text("settings.cameraHint"))
                .font(.subheadline)
                .foregroundStyle(theme.onSurfaceVariant)
            OpenJumpCard(padding: 0) {
                VStack(spacing: 0) {
                    fpsRow(
                        title: text("home.jumps.title"),
                        symbol: "figure.run",
                        options: [RecordingFpsPolicy.autoFps] + RecordingFpsPolicy.effectiveCandidates(selected: preferences.jumpCameraFps),
                        selection: $preferences.jumpCameraFps,
                        idPrefix: "settings.camera"
                    )
                    Rectangle().fill(theme.outlineVariant.opacity(0.5)).frame(height: 0.5)
                    fpsRow(
                        title: text("encoder.title"),
                        symbol: "speedometer",
                        options: [RecordingFpsPolicy.autoFps] + RecordingFpsPolicy.effectiveCandidates(selected: preferences.encoderCameraFps),
                        selection: $preferences.encoderCameraFps,
                        idPrefix: "settings.encoderCamera"
                    )
                }
            }
        }
    }

    private func fpsRow(
        title: String,
        symbol: String,
        options: [Int],
        selection: Binding<Int>,
        idPrefix: String
    ) -> some View {
        let currentText = selection.wrappedValue == 0 ? text("settings.autoFps") : "\(selection.wrappedValue) fps"
        return VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            HStack(spacing: OpenJumpSpacing.md) {
                OpenJumpIconBadge(systemImage: symbol, size: 36, iconSize: 17)
                Text(title).font(.body.weight(.semibold))
                Spacer()
                Text(verbatim: currentText)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(theme.primary)
            }
            HStack(spacing: 4) {
                ForEach(options, id: \.self) { fps in
                    let isSelected = selection.wrappedValue == fps
                    let shortLabel = fps == 0 ? text("settings.autoFps") : "\(fps)"
                    Button {
                        selection.wrappedValue = fps
                    } label: {
                        Text(verbatim: shortLabel)
                            .font(.subheadline.weight(isSelected ? .semibold : .medium).monospacedDigit())
                            .foregroundStyle(isSelected ? theme.onPrimary : theme.onSurfaceVariant)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                isSelected ? theme.primary : Color.clear,
                                in: RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(fps == 0 ? text("jumps.camera.fpsAuto") : "\(fps) fps")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("\(idPrefix).\(fps)")
                }
            }
            .padding(4)
            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))

            if selection.wrappedValue > 0 {
                let selectedFps = selection.wrappedValue
                let intervalMs = 1000.0 / Double(selectedFps)
                let formattedInterval = intervalMs.formatted(
                    .number.precision(.fractionLength(1...2)).locale(preferences.effectiveLocale)
                )
                VStack(alignment: .leading, spacing: 6) {
                    Canvas { context, size in
                        let count = max(1, selectedFps / 20)
                        let stroke: CGFloat = 3
                        for i in 0...count {
                            let x = stroke + (size.width - 2 * stroke) * CGFloat(i) / CGFloat(count)
                            var tick = Path()
                            tick.move(to: CGPoint(x: x, y: 0))
                            tick.addLine(to: CGPoint(x: x, y: size.height))
                            context.stroke(tick, with: .color(theme.primary), lineWidth: stroke)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 16)
                    .accessibilityHidden(true)

                    Text(String(format: text("settings.frameInterval"), locale: preferences.effectiveLocale, formattedInterval))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(theme.primary)
                }
                .padding(.top, 2)
            }
        }
        .padding(OpenJumpSpacing.md)
    }
}

private struct PlateDiameterSheetContent: View {
    @ObservedObject var preferences: AppPreferences
    @Environment(\.openJumpTheme) private var theme

    private static let presetsCm: [Double] = [45.0, 35.0, 25.0]
    private var isInches: Bool { preferences.units.shortLength == .inches }
    private var stepCm: Double { isInches ? 1.27 : 0.5 }
    private func text(_ key: String) -> String { AppText.string(key, language: preferences.language) }

    private var displayBinding: Binding<Double> {
        Binding(
            get: {
                isInches
                    ? MeasurementPresentation.shortLength(preferences.plateDiameterCm, as: .inches)
                    : preferences.plateDiameterCm
            },
            set: { newVal in
                let cm = isInches ? MeasurementPresentation.centimeters(newVal, from: .inches) : newVal
                preferences.plateDiameterCm = min(max(cm, AppPreferences.plateRangeCm.lowerBound), AppPreferences.plateRangeCm.upperBound)
            }
        )
    }

    private var displayRange: ClosedRange<Double> {
        if isInches {
            return (AppPreferences.plateRangeCm.lowerBound / 2.54)...(AppPreferences.plateRangeCm.upperBound / 2.54)
        }
        return AppPreferences.plateRangeCm
    }

    var body: some View {
        OpenJumpCard {
            VStack(alignment: .leading, spacing: 14) {
                Stepper(
                    value: Binding(
                        get: { preferences.plateDiameterCm },
                        set: { preferences.plateDiameterCm = min(max($0, AppPreferences.plateRangeCm.lowerBound), AppPreferences.plateRangeCm.upperBound) }
                    ),
                    in: AppPreferences.plateRangeCm,
                    step: stepCm
                ) {
                    Text(preferences.plateLabel)
                        .font(.title.bold().monospacedDigit())
                        .foregroundStyle(theme.primary)
                }
                .accessibilityIdentifier("settings.plate")

                Slider(
                    value: displayBinding,
                    in: displayRange,
                    step: isInches ? 0.5 : 0.5
                )
                .tint(theme.primary)
                .accessibilityLabel(text("settings.plate"))

                HStack(spacing: OpenJumpSpacing.sm) {
                    ForEach(Self.presetsCm, id: \.self) { presetCm in
                        let isSelected = abs(preferences.plateDiameterCm - presetCm) < 0.25
                        let label = formattedShortLength(presetCm, unit: preferences.units.shortLength, locale: preferences.effectiveLocale).combined
                        Button {
                            preferences.plateDiameterCm = presetCm
                        } label: {
                            Text(verbatim: label)
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(isSelected ? theme.onPrimary : theme.onSurface)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(
                                    isSelected ? theme.primary : theme.surfaceContainerHigh,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityIdentifier("settings.plate.preset.\(Int(presetCm))")
                    }
                }

                Text(text("settings.plateHint"))
                    .font(.subheadline)
                    .foregroundStyle(theme.onSurfaceVariant)
            }
        }
    }
}

private struct EncoderDefaultLoadsSection: View {
    @ObservedObject var preferences: AppPreferences
    @Environment(\.openJumpTheme) private var theme
    @FocusState private var focusedExercise: EncoderExercise?
    @State private var confirmReset = false

    private var isPounds: Bool { preferences.units.mass == .pounds }
    private var unitLabel: String { isPounds ? "lb" : "kg" }
    private var factor: Double { isPounds ? 2.20462262 : 1.0 }
    private var hasNonZeroLoad: Bool {
        EncoderExercise.allCases.contains { preferences.defaultLoadKg(for: $0) > 0 }
    }
    private func text(_ key: String) -> String { AppText.string(key, language: preferences.language) }

    private func exerciseLabel(_ exercise: EncoderExercise) -> String {
        if exercise == .pullUp {
            return text("settings.defaultLoads.pullUp")
        }
        return text("encoder.exercise.\(exercise.rawValue.lowercased())")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            OpenJumpCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(text("encoder.defaultLoads.hint"))
                        .font(.footnote)
                        .foregroundStyle(theme.onSurfaceVariant)
                    ForEach(EncoderExercise.allCases, id: \.self) { exercise in
                        HStack {
                            Text(exerciseLabel(exercise))
                                .font(.body)
                            Spacer(minLength: 8)
                            TextField("0", value: Binding(
                                get: { (preferences.defaultLoadKg(for: exercise) * factor * 10).rounded() / 10 },
                                set: { preferences.setDefaultLoadKg($0 / factor, for: exercise) }
                            ), format: .number.precision(.fractionLength(0...1)).locale(preferences.effectiveLocale))
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.decimalPad)
                            .focused($focusedExercise, equals: exercise)
                            .frame(minWidth: 84, minHeight: 40)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(theme.onSurface)
                            .tint(theme.primary)
                            .padding(.horizontal, 10)
                            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(theme.outlineVariant.opacity(0.7), lineWidth: 1)
                            )
                            .accessibilityIdentifier("settings.defaultLoad.\(exercise.rawValue)")
                            Text(unitLabel)
                                .font(.subheadline)
                                .foregroundStyle(theme.onSurfaceVariant)
                                .frame(width: 24, alignment: .leading)
                        }
                    }
                }
            }
            if hasNonZeroLoad {
                Button(role: .destructive) {
                    confirmReset = true
                } label: {
                    Label(text("settings.defaultLoads.reset"), systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .accessibilityIdentifier("settings.defaultLoads.reset")
            }
        }
        .alert(
            text("settings.defaultLoads.resetConfirm"),
            isPresented: $confirmReset
        ) {
            Button(text("settings.defaultLoads.reset"), role: .destructive) {
                preferences.resetEncoderDefaultLoads()
            }
            Button(text("common.cancel"), role: .cancel) {}
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(text("common.done")) {
                    focusedExercise = nil
                }
                .font(.body.weight(.semibold))
            }
        }
    }
}

@MainActor
private struct ArchivedVideoStorageCard: View {
    @ObservedObject var state: AppState
    @Environment(\.openJumpTheme) private var theme
    @State private var summary: ArchivedVideoStorageSummary?
    @State private var busy = false
    @State private var confirmClear = false

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var directories: ArchivedVideoDirectories {
        ArchivedVideoDirectories(
            jump: state.savedJumpVideoDirectory,
            encoder: state.savedEncoderVideoDirectory
        )
    }

    private func text(_ key: String) -> String {
        AppText.string(key, language: language)
    }

    private var summaryText: String {
        guard let summary else { return "—" }
        guard summary.videoCount > 0 else { return text("settings.storage.noVideos") }
        let count = summary.videoCount.formatted(.number.locale(locale))
        let size = summary.totalBytes.formatted(.byteCount(style: .file).locale(locale))
        return "\(count) · \(size)"
    }

    var body: some View {
        SettingsCard(text("export.archivedVideos")) {
            HStack {
                Text(text("export.archivedVideos"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.onSurface)
                Spacer()
                Text(verbatim: summaryText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(theme.onSurfaceVariant)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings.storage.summary")

            Text(text("settings.storage.clearVideosHint"))
                .font(.footnote)
                .foregroundStyle(theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)

            if let summary, summary.videoCount > 0 {
                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Label(text("settings.storage.clearVideos"), systemImage: "trash")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .disabled(busy)
                .accessibilityIdentifier("settings.storage.clearVideos")
            }
        }
        .task {
            await reloadSummary()
        }
        .alert(
            text("settings.storage.clearVideosConfirm"),
            isPresented: $confirmClear
        ) {
            Button(text("settings.storage.clearVideos"), role: .destructive) {
                Task { await clearAllVideos() }
            }
            Button(text("common.cancel"), role: .cancel) {}
        }
    }

    private func reloadSummary() async {
        let dirs = directories
        summary = await Task.detached(priority: .utility) {
            ArchivedVideoStore.storageSummary(directories: dirs)
        }.value
    }

    private func clearAllVideos() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let dirs = directories
        await Task.detached(priority: .userInitiated) {
            _ = ArchivedVideoStore.deleteAll(directories: dirs)
        }.value
        await reloadSummary()
        state.historyDidCommit()
    }
}

/// Settings screen for PDF report visual style (modern vs ink-saving print)
/// and optional local club/coach branding.
struct ReportBrandingSettingsView: View {
    @ObservedObject var preferences: AppPreferences
    @Environment(\.openJumpTheme) private var theme
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var logoImage: UIImage?
    @State private var errorMessage: String?

    private func text(_ key: String) -> String { AppText.string(key, language: preferences.language) }

    var body: some View {
        SettingsPage {
            OpenJumpCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(text("report.style")).font(.headline)
                    Picker(text("report.style"), selection: $preferences.reportVisualStyle) {
                        Text(text("report.style.modern")).tag(ReportVisualStyle.modern)
                        Text(text("report.style.brand")).tag(ReportVisualStyle.brand)
                        Text(text("report.style.printShort")).tag(ReportVisualStyle.print)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.reports.style")
                }
            }

            OpenJumpCard {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(text("report.branding.organization")).font(.subheadline.weight(.semibold))
                        TextField(
                            "",
                            text: $preferences.reportOrganizationName,
                            prompt: Text(text("report.branding.organizationPlaceholder"))
                                .foregroundColor(theme.onSurfaceVariant)
                        )
                        .textFieldStyle(.plain)
                        .foregroundStyle(theme.onSurface)
                        .tint(theme.primary)
                        .padding(.horizontal, OpenJumpSpacing.md)
                        .frame(minHeight: 44)
                        .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                                .stroke(theme.outlineVariant.opacity(0.65), lineWidth: 1)
                        )
                        .accessibilityIdentifier("settings.reports.organization")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(text("report.branding.coach")).font(.subheadline.weight(.semibold))
                        TextField(
                            "",
                            text: $preferences.reportCoachName,
                            prompt: Text(text("report.branding.coachPlaceholder"))
                                .foregroundColor(theme.onSurfaceVariant)
                        )
                        .textFieldStyle(.plain)
                        .foregroundStyle(theme.onSurface)
                        .tint(theme.primary)
                        .padding(.horizontal, OpenJumpSpacing.md)
                        .frame(minHeight: 44)
                        .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                                .stroke(theme.outlineVariant.opacity(0.65), lineWidth: 1)
                        )
                        .accessibilityIdentifier("settings.reports.coach")
                    }
                }
            }

            OpenJumpCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(text("report.branding.logo")).font(.headline)
                    HStack(spacing: 14) {
                        Group {
                            if let logoImage {
                                Image(uiImage: logoImage)
                                    .resizable()
                                    .scaledToFit()
                                    .padding(6)
                            } else {
                                Image(systemName: "photo.badge.plus")
                                    .font(.title2)
                                    .foregroundStyle(theme.onSurfaceVariant)
                            }
                        }
                        .frame(width: 64, height: 64)
                        .background(theme.surfaceContainer.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(theme.outlineVariant.opacity(0.6), lineWidth: 1)
                        )

                        VStack(alignment: .leading, spacing: 8) {
                            PhotosPicker(selection: $selectedPhoto, matching: .images) {
                                Label(text("report.branding.chooseLogo"), systemImage: "photo")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("settings.reports.chooseLogo")

                            if logoImage != nil {
                                Button(role: .destructive) {
                                    ReportBrandLogoStore.remove()
                                    logoImage = nil
                                    preferences.reportLogoRevision &+= 1
                                } label: {
                                    Label(text("report.branding.removeLogo"), systemImage: "trash")
                                }
                                .font(.footnote.weight(.medium))
                                .accessibilityIdentifier("settings.reports.removeLogo")
                            }
                        }
                    }
                    if let errorMessage {
                        Text(verbatim: errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
        }
        .navigationTitle(text("report.branding.title"))
        .onAppear {
            if let data = ReportBrandLogoStore.loadData() {
                logoImage = UIImage(data: data)
            }
        }
        .onChange(of: selectedPhoto) { item in
            guard let item else { return }
            Task {
                errorMessage = nil
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else { return }
                    let saved = try ReportBrandLogoStore.save(imageData: data)
                    logoImage = UIImage(data: saved)
                    preferences.reportLogoRevision &+= 1
                } catch {
                    errorMessage = text("report.failed")
                }
                selectedPhoto = nil
            }
        }
    }
}
#endif
