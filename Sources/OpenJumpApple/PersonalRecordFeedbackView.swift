#if os(iOS)
import OpenJumpCore
import SwiftUI

/// Post-save new-personal-record banner (P3-4). Shows the protocol/series
/// (including unilateral side or drop height when part of the series), the
/// new value and, for improvements, the positive delta over the previous best.
/// Ephemeral UI only: never writes records and is not persisted.
struct PersonalRecordFeedbackBanner: View {
    let feedback: PersonalRecordFeedback
    let athleteName: String?
    let language: AppLanguage
    let units: UnitProfile
    let locale: Locale
    let onAnnounce: (String) -> Void
    let onDismiss: () -> Void

    @Environment(\.openJumpTheme) private var theme

    private var isFirstRecord: Bool {
        feedback.isFirstRecord || feedback.improvement == nil
    }

    private var title: String {
        AppText.string(
            isFirstRecord ? "pr.banner.firstTitle" : "pr.banner.newTitle",
            language: language
        )
    }

    private var seriesDescription: String {
        var parts: [String] = []
        if let athleteName, !athleteName.isEmpty { parts.append(athleteName) }
        parts.append(AppText.string(feedback.protocolKey.titleKey, language: language))
        if feedback.protocolKey == .unilateral, let side = feedback.side {
            parts.append(AppText.string(
                side == "LEFT" ? "history.left" : "history.right", language: language
            ))
        }
        if let drop = feedback.dropHeightCm, drop.isFinite, drop > 0 {
            let formatted = formattedShortLength(drop, unit: units.shortLength, locale: locale)
            parts.append("\(AppText.string("history.drop", language: language)) \(formatted.combined)")
        }
        return parts.joined(separator: " · ")
    }

    private func metricText(_ value: Double) -> String {
        guard let metric = try? SavedMetric(
            key: feedback.metricKey, unit: feedback.unit, value: value, ordinal: 0
        ) else { return "\(value)" }
        return formattedMetric(metric, units: units, locale: locale)
    }

    private var detail: String {
        let value = metricText(feedback.value)
        if !isFirstRecord, let improvement = feedback.improvement, improvement > 0 {
            let delta = formattedMetricDelta(
                improvement,
                key: feedback.metricKey,
                unit: feedback.unit,
                units: units,
                locale: locale
            )
            return String(
                format: AppText.string("pr.banner.improvedDetail", language: language),
                locale: locale,
                arguments: [seriesDescription, value, delta]
            )
        }
        return String(
            format: AppText.string("pr.banner.firstDetail", language: language),
            locale: locale,
            arguments: [seriesDescription, value]
        )
    }

    var body: some View {
        HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
            Image(systemName: "trophy.fill")
                .foregroundStyle(theme.primary)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title), \(detail)")
            .accessibilityIdentifier("pr.banner.text")
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.onSurfaceVariant)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AppText.string("pr.banner.dismiss", language: language))
            .accessibilityIdentifier("pr.banner.dismiss")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            theme.surfaceContainerHigh,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(theme.primary.opacity(0.35), lineWidth: 1)
        )
        .accessibilityIdentifier("pr.banner")
        .onAppear {
            // AppState dedupes by measurement+owner; calling on every
            // appearance/change lets a replacement PR announce even when the
            // previous pending banner stays mounted in the same view slot.
            onAnnounce("\(title), \(detail)")
        }
        .onChange(of: feedback) { _ in
            onAnnounce("\(title), \(detail)")
        }
    }
}
#endif
