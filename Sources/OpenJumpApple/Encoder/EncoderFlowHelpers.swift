#if os(iOS)
import Foundation
import OpenJumpCore
import SwiftUI

enum EncoderParse {
    static func double(_ text: String, locale: Locale) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        var normalized = cleaned
        if let separator = locale.decimalSeparator, separator != ".", separator != "," {
            normalized = normalized.replacingOccurrences(of: separator, with: ".")
        }
        if normalized.contains(","), !normalized.contains(".") {
            normalized = normalized.replacingOccurrences(of: ",", with: ".")
        }
        return Double(normalized)
    }

    static func format(_ value: Double, locale: Locale, decimals: Int) -> String {
        value.formatted(.number.precision(.fractionLength(decimals)).locale(locale))
    }

    static func formatLoad(_ kg: Double, units: UnitProfile, locale: Locale) -> String {
        let isLb = units.mass == .pounds
        let value = isLb ? kg * 2.20462262 : kg
        let decimals = abs(value - value.rounded()) < 0.05 ? 0 : 1
        return "\(format(value, locale: locale, decimals: decimals)) \(isLb ? "lb" : "kg")"
    }

    static func formatSpeed(_ mps: Double, units: UnitProfile, locale: Locale) -> String {
        let isFt = units.speed == .feetPerSecond
        let value = isFt ? mps * 3.28084 : mps
        return "\(format(value, locale: locale, decimals: 2)) \(isFt ? "ft/s" : "m/s")"
    }
}

final class EncoderProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Double = 0
    func set(_ value: Double) {
        lock.lock()
        stored = value
        lock.unlock()
    }
    var value: Double {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

enum EncoderCalibrationMethod: String, CaseIterable, Hashable {
    case manualAB
    case plate
}

enum CalibrationTarget: Hashable {
    case pointA, pointB, seed
}

func encoderMovementPatternKey(_ pattern: EncoderMovementPattern) -> String {
    switch pattern {
    case .eccentricFirst: return "encoder.pattern.eccentricFirst"
    case .concentricFirst: return "encoder.pattern.concentricFirst"
    case .olympicPull: return "encoder.pattern.olympicPull"
    }
}

func encoderExerciseName(_ exercise: EncoderExercise, language: AppLanguage) -> String {
    AppText.string("encoder.exercise.\(exercise.rawValue.lowercased())", language: language)
}

/// Compact pill marking the Encoder/VBT module as experimental.
struct EncoderExperimentalBadge: View {
    let language: AppLanguage
    var onDarkOverlay: Bool = false
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        let fg = onDarkOverlay ? OpenJumpThemeColors.dark.warning : theme.warning
        let bg = onDarkOverlay ? Color.black.opacity(0.72) : theme.warning.opacity(0.14)
        let stroke = onDarkOverlay ? OpenJumpThemeColors.dark.warning.opacity(0.55) : theme.warning.opacity(0.35)

        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption2.weight(.semibold))
                .accessibilityHidden(true)
            Text(AppText.string("common.experimental", language: language))
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(fg)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(bg, in: Capsule())
        .overlay(Capsule().stroke(stroke, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// Warning card stating that Encoder/VBT is experimental, not scientifically
/// validated, and heavily dependent on initial reference calibration.
struct EncoderExperimentalNoticeCard: View {
    let language: AppLanguage
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.warning)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(AppText.string("encoder.experimental.title", language: language))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                    .fixedSize(horizontal: false, vertical: true)
                Text(AppText.string("encoder.experimental.body", language: language))
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(OpenJumpSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            theme.warning.opacity(0.10),
            in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                .stroke(theme.warning.opacity(0.32), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("encoder.experimentalNotice")
    }
}

/// Compact reminder shown during calibration emphasizing that the initial
/// reference distance directly drives velocity and ROM estimates.
struct EncoderCalibrationReminderBanner: View {
    let language: AppLanguage
    var onDarkOverlay: Bool = false
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        let iconColor = onDarkOverlay ? OpenJumpThemeColors.dark.warning : theme.warning
        let textColor = onDarkOverlay ? Color.white.opacity(0.92) : theme.onSurfaceVariant
        let bg = onDarkOverlay ? Color.black.opacity(0.72) : theme.warning.opacity(0.10)
        let stroke = onDarkOverlay ? OpenJumpThemeColors.dark.warning.opacity(0.45) : theme.warning.opacity(0.30)

        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "ruler")
                .font(.caption.weight(.semibold))
                .foregroundStyle(iconColor)
                .padding(.top, 1)
                .accessibilityHidden(true)
            Text(AppText.string("encoder.experimental.calibrationHint", language: language))
                .font(.caption)
                .foregroundStyle(textColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(bg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(stroke, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("encoder.calibrationReminder")
    }
}
#endif
