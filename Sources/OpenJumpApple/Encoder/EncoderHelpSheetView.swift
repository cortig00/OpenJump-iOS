#if os(iOS)
import OpenJumpCore
import SwiftUI

/// Encoder visual guide & metrics/methodology sheet (ported from Android 1.6 `EncoderHelpUi.kt`).
struct EncoderHelpSheetView: View {
    let language: AppLanguage
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    Text(AppText.string("encoder.help.tabGuide", language: language)).tag(0)
                    Text(AppText.string("encoder.help.tabMetrics", language: language)).tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.vertical, OpenJumpSpacing.sm)

                ScrollView {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                        EncoderExperimentalNoticeCard(language: language)
                        if tab == 0 {
                            EncoderAnimationGuideView(language: language)
                            OpenJumpCard {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(AppText.string("encoder.help.filmingTitle", language: language))
                                        .font(.headline)
                                    Text(AppText.string("encoder.help.filmingBody", language: language))
                                        .font(.subheadline)
                                        .foregroundStyle(theme.onSurfaceVariant)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        } else {
                            OpenJumpCard {
                                VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                                    metric("encoder.bestMcv", "mcv", "speedometer")
                                    Divider()
                                    metric("encoder.peakVelocity", "pv", "arrow.up.right")
                                    Divider()
                                    metric("encoder.velocityLoss", "vl", "chart.line.downtrend.xyaxis")
                                    Divider()
                                    metric("encoder.rom", "rom", "arrow.up.and.down")
                                }
                            }
                            OpenJumpCard {
                                VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                                    metric("encoder.meanPower", "power", "bolt.fill")
                                    Divider()
                                    metric("encoder.rir", "rir", "repeat")
                                    Divider()
                                    metric("encoder.help.lvpTitle", "lvp", "chart.xyaxis.line")
                                }
                            }
                            OpenJumpCard {
                                metric("encoder.help.methodTitle", "method", "scope")
                            }
                        }
                    }
                    .padding(OpenJumpSpacing.lg)
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                }
                .id(tab)
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(AppText.string("encoder.help.title", language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppText.string("common.done", language: language)) { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func metric(_ titleKey: String, _ name: String, _ icon: String) -> some View {
        HStack(alignment: .top, spacing: OpenJumpSpacing.md) {
            Image(systemName: icon)
                .foregroundStyle(theme.primary)
                .frame(width: 28, height: 28)
                .background(theme.primaryContainer, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(AppText.string(titleKey, language: language)).font(.headline)
                Text(AppText.string("encoder.help.\(name)Body", language: language))
                    .font(.subheadline)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
