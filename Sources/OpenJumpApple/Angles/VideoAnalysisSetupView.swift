#if os(iOS)
import SwiftUI
import Photos
import PhotosUI
import OpenJumpCore

/// Standalone entry view for the Kinovea-style Video Analysis module:
/// emphasizes free biomechanics analysis, Dual-Video Comparison, and the
/// interactive User Guide without clinical mobility template clutter.
struct VideoAnalysisSetupView: View {
    @ObservedObject var state: AppState
    @Binding var selection: PhotosPickerItem?
    @Binding var still: PhotosPickerItem?
    @Binding var files: Bool
    let busy: Bool
    var importProgress: Double? = nil
    let record: () -> Void
    let demo: () -> Void
    let compareVideos: () -> Void
    let openGuide: () -> Void

    @Environment(\.openJumpAccent) private var accent
    @Environment(\.openJumpTheme) private var theme

    private var language: AppLanguage { state.preferences.language }
    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    var body: some View {
        VStack(spacing: 14) {
            OpenJumpCard(padding: OpenJumpSpacing.md) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    AngleIntroGuide()
                        .frame(maxHeight: 164)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    Text(text("videoAnalysis.setup.subtitle"))
                        .font(.subheadline)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)

                    Button(action: openGuide) {
                        HStack(spacing: 6) {
                            Image(systemName: "questionmark.circle.fill")
                            Text(text("videoAnalysis.help.openButton"))
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(accent)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 38)
                        .background(accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("videoAnalysis.openGuide")
                }
            }

            Button(action: compareVideos) {
                OpenJumpCard(surface: .container, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                    HStack(spacing: OpenJumpSpacing.md) {
                        Image(systemName: "rectangle.split.2x1")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(theme.onPrimary)
                            .frame(width: 44, height: 44)
                            .background(accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(text("angles.dual.title"))
                                .font(.headline)
                                .foregroundStyle(theme.onSurface)
                            Text(text("videoAnalysis.dual.cardBody"))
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
            .disabled(busy)
            .accessibilityIdentifier("angles.dual.open")

            Button(action: demo) {
                Label(text("angles.demo"), systemImage: "play.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .accessibilityIdentifier("angles.demo")
        }
        .disabled(busy)
    }
}
#endif
