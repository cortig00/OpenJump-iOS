#if os(iOS)
import Darwin
import OpenJumpCore
import SwiftUI
import UIKit

/// About OpenJump destination matching Android's `AboutScreen.kt`:
/// brand header, project links (source, support email draft, issues),
/// legal/privacy navigation, license view, and copy/share technical diagnostics.
/// Excludes donation links for App Store Guideline 3.1.1 compliance.
struct AboutView: View {
    @ObservedObject var state: AppState
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var feedbackKey: String?
    @State private var showDiagnosticsShare = false
    @State private var didCopyDiagnostics = false
    @State private var copiedResetTask: Task<Void, Never>?

    private var language: AppLanguage { state.preferences.language }
    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    private var buildIdentity: AppBuildIdentity {
        AppBuildIdentity(infoDictionary: Bundle.main.infoDictionary)
    }

    private func deviceHardwareModel() -> String {
        let fallback = UIDevice.current.model
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let identifier = mirror.children.reduce(into: "") { result, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            result.append(Character(UnicodeScalar(UInt8(value))))
        }
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "unknown" else { return fallback }
        return "\(fallback) (\(trimmed))"
    }

    private var diagnosticSnapshot: AppDiagnosticSnapshot {
        let device = UIDevice.current
        return AppDiagnosticSnapshot(
            appVersion: buildIdentity.version ?? "",
            appBuild: buildIdentity.build ?? "",
            systemName: device.systemName,
            systemVersion: device.systemVersion,
            deviceModel: deviceHardwareModel()
        )
    }

    private var diagnosticText: String {
        AboutDiagnostics.formatDiagnostics(
            diagnosticSnapshot,
            labels: DiagnosticLabels(
                app: "OpenJump Studio",
                os: text("about.diagnostics.os"),
                device: text("about.diagnostics.device")
            )
        )
    }

    private var versionText: String {
        if let version = buildIdentity.version, let build = buildIdentity.build {
            return "\(text("help.build.version")) \(version) (\(build))"
        }
        return text("help.build.unknown")
    }

    private var capabilityChips: [(symbol: String, title: String)] {
        [
            ("figure.run", text("home.jumps.title")),
            ("speedometer", text("encoder.title")),
            ("figure.flexibility", text("home.mobility.title")),
            ("viewfinder", text("home.videoAnalysis.title")),
        ]
    }

    var body: some View {
        SettingsPage {
            VStack(spacing: OpenJumpSpacing.sm) {
                OpenJumpBrandBadge(size: 76, iconSize: 48)
                Text(verbatim: "OpenJump Studio")
                    .font(.title2.bold())
                    .foregroundStyle(theme.onSurface)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    Text(verbatim: versionText)
                        .font(.subheadline.weight(.medium).monospacedDigit())
                        .foregroundStyle(theme.onSurfaceVariant)
                        .textSelection(.enabled)
                    Text(verbatim: "GPL-3.0")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(theme.primaryContainer.opacity(0.55), in: Capsule())
                        .overlay(Capsule().stroke(theme.primary.opacity(0.22), lineWidth: 1))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, OpenJumpSpacing.sm)

            SettingsCard(text("about.product.title")) {
                Text(text("settings.about.body"))
                    .font(.subheadline)
                    .lineSpacing(2)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(capabilityChips, id: \.symbol) { chip in
                        HStack(spacing: 6) {
                            Image(systemName: chip.symbol)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.primary)
                                .accessibilityHidden(true)
                            Text(chip.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.onSurface)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            theme.surfaceContainerHigh,
                            in: RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
                        )
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(text("about.project.title"))
                    .font(.headline)
                    .foregroundStyle(theme.onSurface)
                    .accessibilityAddTraits(.isHeader)
                OpenJumpCard(padding: 0) {
                    VStack(spacing: 0) {
                        actionRow(
                            title: text("about.source"),
                            subtitle: "github.com/cortig00/OpenJump-iOS",
                            symbol: "chevron.left.forwardslash.chevron.right",
                            external: true,
                            id: "about.source"
                        ) {
                            openAllowed(AboutDiagnostics.sourceURL)
                        }
                        rowDivider
                        actionRow(
                            title: text("about.email"),
                            subtitle: AboutDiagnostics.supportEmail,
                            symbol: "envelope.fill",
                            external: true,
                            id: "about.email"
                        ) {
                            openSupportEmail()
                        }
                        rowDivider
                        actionRow(
                            title: text("about.issues"),
                            subtitle: text("about.issues.summary"),
                            symbol: "ladybug.fill",
                            external: true,
                            id: "about.issues"
                        ) {
                            openAllowed(AboutDiagnostics.issuesURL)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(text("about.legal.title"))
                    .font(.headline)
                    .foregroundStyle(theme.onSurface)
                    .accessibilityAddTraits(.isHeader)
                OpenJumpCard(padding: 0) {
                    VStack(spacing: 0) {
                        NavigationLink {
                            PrivacyPolicyView(language: language)
                        } label: {
                            linkRowContent(
                                title: text("settings.privacy"),
                                subtitle: text("settings.privacyHint"),
                                symbol: "hand.raised.fill",
                                external: false
                            )
                        }
                        .accessibilityIdentifier("about.privacy")
                        rowDivider
                        actionRow(
                            title: text("about.publicPrivacy"),
                            subtitle: text("about.publicPrivacy.summary"),
                            symbol: "safari.fill",
                            external: true,
                            id: "about.publicPrivacy"
                        ) {
                            openAllowed(AboutDiagnostics.publicPrivacyURL)
                        }
                        rowDivider
                        NavigationLink {
                            LicenseView(language: language)
                        } label: {
                            linkRowContent(
                                title: text("settings.gplLicense"),
                                subtitle: "GPL-3.0-or-later",
                                symbol: "doc.text.fill",
                                external: false
                            )
                        }
                        .accessibilityIdentifier("about.license")
                    }
                    .buttonStyle(.plain)
                }
            }

            SettingsCard(text("about.diagnostics.title")) {
                Text(text("about.diagnostics.body"))
                    .font(.footnote)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: diagnosticText)
                    .font(.footnote.monospaced())
                    .foregroundStyle(theme.primary)
                    .textSelection(.enabled)
                    .padding(OpenJumpSpacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                            .stroke(theme.outlineVariant.opacity(0.45), lineWidth: 1)
                    )
                    .accessibilityIdentifier("about.diagnostics.text")
                let actionsLayout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: OpenJumpSpacing.sm))
                    : AnyLayout(HStackLayout(spacing: OpenJumpSpacing.sm))
                actionsLayout {
                    diagnosticActionButton(
                        title: text("about.diagnostics.copy"),
                        systemImage: didCopyDiagnostics ? "checkmark" : "doc.on.doc",
                        highlighted: didCopyDiagnostics,
                        id: "about.diagnostics.copy"
                    ) {
                        copyDiagnostics()
                    }
                    diagnosticActionButton(
                        title: text("about.diagnostics.share"),
                        systemImage: "square.and.arrow.up",
                        highlighted: false,
                        id: "about.diagnostics.share"
                    ) {
                        showDiagnosticsShare = true
                    }
                }
                if let feedbackKey {
                    let isCopied = feedbackKey == "about.diagnostics.copied"
                    Label(
                        text(feedbackKey),
                        systemImage: isCopied ? "checkmark.circle.fill" : "exclamationmark.circle"
                    )
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(isCopied ? theme.primary : theme.warning)
                    .accessibilityIdentifier("about.feedback")
                }
            }
        }
        .navigationTitle(text("settings.about"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("about.content")
        .onDisappear {
            copiedResetTask?.cancel()
            copiedResetTask = nil
        }
        .sheet(isPresented: $showDiagnosticsShare) {
            ShareActivityView(items: [diagnosticText])
        }
    }

    private func copyDiagnostics() {
        UIPasteboard.general.string = diagnosticText
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        didCopyDiagnostics = true
        feedbackKey = "about.diagnostics.copied"
        copiedResetTask?.cancel()
        copiedResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            didCopyDiagnostics = false
            if feedbackKey == "about.diagnostics.copied" {
                feedbackKey = nil
            }
        }
    }

    private func diagnosticActionButton(
        title: String,
        systemImage: String,
        highlighted: Bool,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(theme.primary)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                highlighted ? theme.primaryContainer.opacity(0.55) : theme.surface,
                in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    .stroke(highlighted ? theme.primary.opacity(0.45) : theme.outlineVariant, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func openAllowed(_ urlString: String) {
        guard AboutDiagnostics.isAllowedExternalURL(urlString),
              let url = URL(string: urlString) else {
            feedbackKey = "about.externalUnavailable"
            return
        }
        openURL(url) { accepted in
            if !accepted { feedbackKey = "about.externalUnavailable" }
        }
    }

    private func openSupportEmail() {
        let body = AboutDiagnostics.formatProblemReportBody(
            problemLabel: text("about.email.problem"),
            stepsLabel: text("about.email.steps"),
            expectedLabel: text("about.email.expected"),
            actualLabel: text("about.email.actual"),
            diagnosticsLabel: text("about.email.diagnostics"),
            diagnostics: diagnosticText
        )
        guard let url = AboutDiagnostics.problemReportMailtoURL(
            subject: text("about.email.subject"),
            body: body
        ) else {
            feedbackKey = "about.emailUnavailable"
            return
        }
        openURL(url) { accepted in
            if !accepted { feedbackKey = "about.emailUnavailable" }
        }
    }

    private var rowDivider: some View {
        Rectangle().fill(theme.outlineVariant.opacity(0.55)).frame(height: 0.5).padding(.leading, 60)
    }

    private func actionRow(
        title: String,
        subtitle: String,
        symbol: String,
        external: Bool,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            linkRowContent(title: title, subtitle: subtitle, symbol: symbol, external: external)
        }
        .accessibilityIdentifier(id)
    }

    private func linkRowContent(
        title: String,
        subtitle: String,
        symbol: String,
        external: Bool
    ) -> some View {
        HStack(spacing: OpenJumpSpacing.md) {
            OpenJumpIconBadge(systemImage: symbol, size: 36, iconSize: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: external ? "arrow.up.right" : "chevron.right")
                .font(.footnote.bold())
                .foregroundStyle(theme.onSurfaceVariant)
                .accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }
}

/// Full 7-section iOS-accurate privacy policy reflecting archived videos,
/// angle PNG images, optional Photos permission, and unencrypted Files exports.
struct PrivacyPolicyView: View {
    let language: AppLanguage
    @Environment(\.openJumpTheme) private var theme

    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    private let sections: [(title: String, body: String)] = [
        ("privacy.data.title", "privacy.data.body"),
        ("privacy.media.title", "privacy.media.body"),
        ("privacy.sharing.title", "privacy.sharing.body"),
        ("privacy.retention.title", "privacy.retention.body"),
        ("privacy.backup.title", "privacy.backup.body"),
        ("privacy.health.title", "privacy.health.body"),
        ("privacy.contact.title", "privacy.contact.body"),
    ]

    var body: some View {
        SettingsPage {
            Text(text("privacy.intro"))
                .font(.subheadline)
                .foregroundStyle(theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(sections, id: \.title) { section in
                SettingsCard(text(section.title)) {
                    Text(text(section.body))
                        .font(.subheadline)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .navigationTitle(text("settings.privacy"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("privacy.content")
    }
}

/// Reflowed GPLv3 license text so lines wrap cleanly on any iPhone width.
struct LicenseView: View {
    let language: AppLanguage
    @Environment(\.openJumpTheme) private var theme

    private var reflowedText: String {
        let raw = AppResources.rawText(named: "gpl_3_0", extension: "txt") ?? ""
        return AboutDiagnostics.reflowPlainTextLicense(raw)
    }

    var body: some View {
        SettingsPage {
            OpenJumpCard {
                Text(verbatim: reflowedText)
                    .font(.footnote)
                    .lineSpacing(4)
                    .foregroundStyle(theme.onSurface)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .navigationTitle(AppText.string("settings.gplLicense", language: language))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("license.content")
    }
}

/// Allows users to revisit bundled demo clips at any time after Home's demo card retires.
struct SampleVideosSheet: View {
    @ObservedObject var state: AppState
    let launch: (AppState.PendingDemoRequest) -> Void
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    private var language: AppLanguage { state.preferences.language }
    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    var body: some View {
        CompactSettingsSheet(
            title: text("settings.sampleVideos"),
            closeTitle: text("common.done"),
            themeMode: state.preferences.theme,
            idealHeight: 450,
            onDismiss: { dismiss() }
        ) {
            Text(text("settings.sampleVideos.summary"))
                .font(.subheadline)
                .foregroundStyle(theme.onSurfaceVariant)
            OpenJumpCard(padding: 0) {
                VStack(spacing: 0) {
                    sampleRow(
                        imageName: "demo_cmj_preview",
                        title: text("home.demo.title"),
                        subtitle: text("home.jumps.title"),
                        id: "settings.sampleVideos.jump"
                    ) {
                        launch(.jumpCMJ)
                    }
                    divider
                    sampleRow(
                        imageName: "demo_encoder_squat_preview",
                        title: text("encoder.demoSquat"),
                        subtitle: text("home.strength.title"),
                        id: "settings.sampleVideos.encoderSquat"
                    ) {
                        launch(.encoderSquat)
                    }
                    divider
                    sampleRow(
                        imageName: "demo_encoder_pullup_preview",
                        title: text("encoder.demoPullUp"),
                        subtitle: text("home.strength.title"),
                        id: "settings.sampleVideos.encoderPullUp"
                    ) {
                        launch(.encoderPullUp)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var divider: some View {
        Rectangle().fill(theme.outlineVariant.opacity(0.55)).frame(height: 0.5).padding(.leading, 80)
    }

    private func sampleRow(
        imageName: String,
        title: String,
        subtitle: String,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: OpenJumpSpacing.md) {
                ZStack(alignment: .bottomTrailing) {
                    AppResources.swiftUIImage(named: imageName)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 56, height: 88)
                        .clipShape(RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous))
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(theme.onPrimary)
                        .frame(width: 24, height: 24)
                        .background(theme.primary, in: Circle())
                        .padding(4)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(theme.onSurface)
                    Text(subtitle).font(.subheadline).foregroundStyle(theme.onSurfaceVariant)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.bold())
                    .foregroundStyle(theme.onSurfaceVariant)
                    .accessibilityHidden(true)
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier(id)
    }
}
#endif
