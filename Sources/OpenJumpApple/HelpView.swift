#if os(iOS)
import SwiftUI
import OpenJumpCore

/// Native guidance for the five implemented, imported-video temporal protocols.
/// No video, measurement, preference or database state is changed here.
struct HelpView: View {
    let language: AppLanguage
    /// Active preference snapshot: the per-protocol marking summary lists
    /// the optional movement start only when it will actually be marked.
    var markMovementStart: Bool = false
    private let protocols = TemporalJumpDraft.supportedProtocols

    private var buildIdentity: AppBuildIdentity {
        AppBuildIdentity(infoDictionary: Bundle.main.infoDictionary)
    }

    var body: some View {
        SettingsPage {
            OpenJumpCard { MetricGlossary(language: language) }
            SettingsCard(AppText.string("help.workflow.title", language: language)) {
                guideRow(titleKey: "jumps.flow.prepare", bodyKey: "help.guide.prepare")
                guideRow(titleKey: "jumps.flow.import", bodyKey: "help.guide.import")
                guideRow(titleKey: "jumps.playback.scrub", bodyKey: "help.guide.preview")
                guideRow(titleKey: "jumps.flow.mark", bodyKey: "help.guide.mark")
                guideRow(titleKey: "jumps.flow.results", bodyKey: "help.guide.save")
                guideRow(titleKey: "jumps.video.retry", bodyKey: "help.guide.recovery")
                guideRow(titleKey: "help.marking.title", bodyKey: "help.guide.timing")
            }
            SettingsCard(AppText.string("help.protocols.title", language: language)) {
                Text(AppText.string("help.protocols.body", language: language))
                    .foregroundStyle(.secondary)
                ForEach(protocols, id: \.self) { protocolKey in
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                        Text(AppText.string(protocolKey.titleKey, language: language))
                            .font(.headline)
                        JumpSequenceArtwork(protocolKey: protocolKey)
                            .frame(maxHeight: 232)
                            .frame(maxWidth: .infinity)
                            .accessibilityHidden(true)
                        if let guidance = ProtocolGuidanceCatalog.guidance(
                            for: protocolKey, markMovementStart: markMovementStart) {
                            ForEach(Array(guidance.executionCueKeys.enumerated()), id: \.offset) { index, key in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(verbatim: "\(index + 1)")
                                        .fontWeight(.bold)
                                        .foregroundStyle(Color.accentColor)
                                    Text(AppText.string(key, language: language))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Text(AppText.string(guidance.cameraCueKey, language: language))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(AppText.string(guidance.markingSummaryKey, language: language))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(protocolHelpLabel(for: protocolKey))
                    .accessibilityIdentifier("help.protocol." + protocolKey.rawValue)
                }
            }
            SettingsCard(AppText.string("help.marking.title", language: language)) {
                Text(AppText.string("jumps.help.marking", language: language))
                Text(AppText.string("jumps.timing.warning", language: language))
                    .foregroundStyle(.secondary)
            }
            SettingsCard(AppText.string("help.accuracy.title", language: language)) {
                Text(AppText.string("help.accuracy.body", language: language))
            }
        }
        .navigationTitle(AppText.string("settings.help", language: language))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("help.content")
    }

    private func guideRow(titleKey: String, bodyKey: String) -> some View {
        DisclosureGroup {
            Text(AppText.string(bodyKey, language: language))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
        } label: {
            Text(AppText.string(titleKey, language: language))
                .font(.body.weight(.medium))
                .frame(minHeight: 36)
        }
    }

    private func protocolHelpLabel(for protocolKey: SavedProtocol) -> String {
        let name = AppText.string(protocolKey.titleKey, language: language)
        guard let guidance = ProtocolGuidanceCatalog.guidance(
            for: protocolKey, markMovementStart: markMovementStart) else { return name }
        return name + ", " + AppText.string(guidance.markingSummaryKey, language: language)
    }
}

/// Pure build identity read from real bundle metadata.
/// No invented fallback version and no hardcoded source hash.
struct AppBuildIdentity {
    let version: String?
    let build: String?
    let sourceRevision: String?

    init(infoDictionary: [String: Any]?) {
        self.version = Self.trimmedMetadata(infoDictionary?["CFBundleShortVersionString"])
        self.build = Self.trimmedMetadata(infoDictionary?["CFBundleVersion"])
        self.sourceRevision = Self.validatedRevision(infoDictionary?["OpenJumpSourceRevision"])
    }

    var shortSourceRevision: String? {
        sourceRevision.map { String($0.prefix(7)) }
    }

    private static func trimmedMetadata(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 32 else { return nil }
        return trimmed
    }

    private static func validatedRevision(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 40 || trimmed.count == 64 else { return nil }
        guard trimmed.allSatisfy({ $0.isHexDigit && $0.isASCII }) else { return nil }
        return trimmed
    }
}
#endif
