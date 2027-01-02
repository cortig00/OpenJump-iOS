#if os(iOS)
import SwiftUI
import OpenJumpCore

/// Shared top-right overflow menu for exercise results: export CSV, understand
/// the metrics, and delete the result. Share stays as its own toolbar button.
struct ResultOverflowMenu: View {
    @Environment(\.openJumpTheme) private var theme
    let language: AppLanguage
    let menuIdentifier: String
    let exportIdentifier: String
    let helpIdentifier: String
    let deleteIdentifier: String
    let onExportCSV: (() -> Void)?
    var onExportReport: (() -> Void)? = nil
    let onUnderstandMetrics: (() -> Void)?
    let onDelete: (() -> Void)?

    var body: some View {
        Menu {
            if let onExportCSV {
                Button(action: onExportCSV) {
                    Label(AppText.string("common.exportCSV", language: language), systemImage: "tablecells")
                }
                .accessibilityIdentifier(exportIdentifier)
            }
            if let onExportReport {
                Button(action: onExportReport) {
                    Label(AppText.string("report.export", language: language), systemImage: "doc.richtext")
                }
                .accessibilityIdentifier("\(menuIdentifier).report")
            }
            if let onUnderstandMetrics {
                Button(action: onUnderstandMetrics) {
                    Label(AppText.string("common.understandMetrics", language: language), systemImage: "questionmark.circle")
                }
                .accessibilityIdentifier(helpIdentifier)
            }
            if let onDelete {
                Divider()
                Button(role: .destructive, action: onDelete) {
                    Label(AppText.string("common.deleteResult", language: language), systemImage: "trash")
                }
                .accessibilityIdentifier(deleteIdentifier)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .foregroundStyle(theme.primary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier(menuIdentifier)
        .accessibilityLabel(AppText.string("common.moreInfo", language: language))
    }
}

/// Shared trailing toolbar actions for result and detail screens: Share button + overflow menu.
struct ResultToolbarActions: ToolbarContent {
    @Environment(\.openJumpTheme) private var theme
    let language: AppLanguage
    let shareIdentifier: String
    var shareLabelKey: String = "share.button"
    var shareDisabled: Bool = false
    let onShare: (() -> Void)?
    let menuIdentifier: String
    let exportIdentifier: String
    let helpIdentifier: String
    let deleteIdentifier: String
    var menuDisabled: Bool = false
    let onExportCSV: (() -> Void)?
    var onExportReport: (() -> Void)? = nil
    let onUnderstandMetrics: (() -> Void)?
    let onDelete: (() -> Void)?

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if let onShare {
                Button(action: onShare) {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundStyle(shareDisabled ? theme.onSurfaceVariant.opacity(0.45) : theme.primary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .disabled(shareDisabled)
                .accessibilityLabel(AppText.string(shareLabelKey, language: language))
                .accessibilityIdentifier(shareIdentifier)
            }
            ResultOverflowMenu(
                language: language,
                menuIdentifier: menuIdentifier,
                exportIdentifier: exportIdentifier,
                helpIdentifier: helpIdentifier,
                deleteIdentifier: deleteIdentifier,
                onExportCSV: onExportCSV,
                onExportReport: onExportReport,
                onUnderstandMetrics: onUnderstandMetrics,
                onDelete: onDelete
            )
            .disabled(menuDisabled)
        }
    }
}

/// Temp CSV file used with the system share sheet.
struct ResultCSVFile: Identifiable {
    let id = UUID()
    let url: URL
}

enum ResultCSVWriter {
    static func write(_ content: String, filePrefix: String) -> ResultCSVFile? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(filePrefix)-\(UUID().uuidString).csv")
        do {
            try Data(content.utf8).write(to: url, options: [.atomic])
            return ResultCSVFile(url: url)
        } catch {
            return nil
        }
    }

    static func cleanup(_ file: ResultCSVFile?) {
        guard let file else { return }
        try? FileManager.default.removeItem(at: file.url)
    }
}

/// Jump metrics explainer opened from the result overflow menu.
struct JumpMetricsHelpSheet: View {
    let language: AppLanguage
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                            Label(AppText.string("jumps.analysis.title", language: language), systemImage: "function")
                                .font(.headline)
                                .foregroundStyle(theme.primary)
                            Text(AppText.string("jumps.help.body", language: language))
                                .font(.subheadline)
                                .foregroundStyle(theme.onSurface)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                        MetricGlossary(language: language, topic: .jumps)
                    }
                    Text(AppText.string("jumps.results.estimatesNote", language: language))
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(OpenJumpSpacing.lg)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(AppText.string("common.understandMetrics", language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppText.string("common.done", language: language)) { dismiss() }
                        .accessibilityIdentifier("result.help.done")
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

/// Angle metrics explainer opened from the saved angle result overflow menu.
struct AngleMetricsHelpSheet: View {
    let language: AppLanguage
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                            Label(AppText.string("angles.title", language: language), systemImage: "angle")
                                .font(.headline)
                                .foregroundStyle(theme.primary)
                            Text(AppText.string("angles.help.body", language: language))
                                .font(.subheadline)
                                .foregroundStyle(theme.onSurface)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                            Label(AppText.string("angles.intro.mark", language: language), systemImage: "hand.tap")
                                .font(.subheadline)
                                .foregroundStyle(theme.onSurface)
                                .fixedSize(horizontal: false, vertical: true)
                            Label(AppText.string("angles.intro.camera", language: language), systemImage: "camera")
                                .font(.subheadline)
                                .foregroundStyle(theme.onSurfaceVariant)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(OpenJumpSpacing.lg)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(AppText.string("common.understandMetrics", language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppText.string("common.done", language: language)) { dismiss() }
                        .accessibilityIdentifier("result.help.done")
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

/// Mobility metrics explainer opened from the mobility flow/detail toolbar.
struct MobilityMetricsHelpSheet: View {
    let language: AppLanguage
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                            Label(AppText.string("mobility.title", language: language), systemImage: "figure.flexibility")
                                .font(.headline)
                                .foregroundStyle(theme.primary)
                            Text(AppText.string("mobility.help.body", language: language))
                                .font(.subheadline)
                                .foregroundStyle(theme.onSurface)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                            Label(AppText.string("mobility.help.symmetryTitle", language: language), systemImage: "arrow.left.arrow.right")
                                .font(.headline)
                                .foregroundStyle(theme.primary)
                            Text(AppText.string("mobility.help.symmetryBody", language: language))
                                .font(.subheadline)
                                .foregroundStyle(theme.onSurface)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                        HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
                            Image(systemName: "info.circle")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.onSurfaceVariant)
                                .padding(.top, 1)
                            Text(AppText.string("mobility.experimentalNote", language: language))
                                .font(.caption)
                                .foregroundStyle(theme.onSurfaceVariant)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(OpenJumpSpacing.lg)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(AppText.string("common.understandMetrics", language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppText.string("common.done", language: language)) { dismiss() }
                        .accessibilityIdentifier("result.help.done")
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}
#endif
