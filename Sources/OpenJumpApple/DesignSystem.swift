#if os(iOS)
import SwiftUI
import UIKit
import OpenJumpCore

/// Minimal reusable OpenJump visual foundation (S1 identity slice).
///
/// Only patterns already repeated across near-term screens live here:
/// spacing tokens (mirroring public Android `Spacing`), the existing brand
/// green as a dynamic iOS 16 color, semantic surface colors, one section
/// container and one metric hero. No gradient/glass framework.
enum OpenJumpSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

/// Okabe-Ito colorblind palette (Slice 3C). When colorblind mode is on,
/// green/red accents are replaced by blue/vermillion/sky/amber/teal tones
/// that stay distinguishable under red-green color vision deficiency.
enum OpenJumpPalette {
    static let okabeBlue = UIColor(red: 0.0, green: 114.0 / 255.0, blue: 178.0 / 255.0, alpha: 1)       // #0072B2
    static let okabeVermilion = UIColor(red: 213.0 / 255.0, green: 94.0 / 255.0, blue: 0.0, alpha: 1)   // #D55E00
    static let okabeSkyBlue = UIColor(red: 86.0 / 255.0, green: 180.0 / 255.0, blue: 233.0 / 255.0, alpha: 1) // #56B4E9
    static let okabeAmber = UIColor(red: 230.0 / 255.0, green: 159.0 / 255.0, blue: 0.0, alpha: 1)      // #E69F00
    static let okabeBluishGreen = UIColor(red: 0.0, green: 158.0 / 255.0, blue: 115.0 / 255.0, alpha: 1) // #009E73

    /// Primary accent: brand green normally, Okabe blue/sky in colorblind mode.
    static func accent(colorblindMode: Bool, colorScheme: ColorScheme) -> Color {
        guard colorblindMode else { return .openJumpGreen }
        return Color(uiColor: colorScheme == .dark ? okabeSkyBlue : okabeBlue)
    }

    static func accentUIColor(colorblindMode: Bool, colorScheme: ColorScheme) -> UIColor {
        if colorblindMode {
            return colorScheme == .dark ? okabeSkyBlue : okabeBlue
        }
        return colorScheme == .dark
            ? UIColor(red: 103.0 / 255.0, green: 209.0 / 255.0, blue: 184.0 / 255.0, alpha: 1) // #67D1B8
            : UIColor(red: 0, green: 107.0 / 255.0, blue: 90.0 / 255.0, alpha: 1) // #006B5A
    }

    /// Left-series color (bilateral/share cards).
    static func leftColor(colorblindMode: Bool) -> Color {
        colorblindMode ? Color(uiColor: okabeSkyBlue) : .openJumpGreen
    }

    /// Right-series color (bilateral/share cards).
    static func rightColor(colorblindMode: Bool) -> Color {
        colorblindMode ? Color(uiColor: okabeVermilion) : Color(uiColor: .systemOrange)
    }
}

extension Color {
    init(oJHex hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1.0
        )
    }
}

/// Exact Android semantic palette (`Color.kt`): light, dark OLED-green and
/// both Okabe-Ito colorblind variants. Values are injected reactively from
/// `AppShell` through `EnvironmentValues.openJumpTheme` — never read from
/// `UserDefaults` inside a `Color` factory.
enum OpenJumpRadius {
    static let xs: CGFloat = 6
    static let sm: CGFloat = 10
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let pill: CGFloat = 999
}

struct OpenJumpThemeColors: Equatable {
    let primary: Color
    let onPrimary: Color
    let primaryContainer: Color
    let onPrimaryContainer: Color
    let background: Color
    let surface: Color
    let surfaceContainerLow: Color
    let surfaceContainer: Color
    let surfaceContainerHigh: Color
    let onSurface: Color
    let onSurfaceVariant: Color
    let outlineVariant: Color
    let dataBlue: Color
    let positive: Color
    let warning: Color
    let error: Color

    static let light = OpenJumpThemeColors(
        primary: Color(oJHex: 0x006B5A), onPrimary: .white, primaryContainer: Color(oJHex: 0x8CF8D8),
        onPrimaryContainer: Color(oJHex: 0x002019), background: Color(oJHex: 0xF4F8F6),
        surface: Color(oJHex: 0xFBFDFB), surfaceContainerLow: Color(oJHex: 0xEDF2EF),
        surfaceContainer: Color(oJHex: 0xE6ECE9), surfaceContainerHigh: Color(oJHex: 0xE0E8E4),
        onSurface: Color(oJHex: 0x161D1A), onSurfaceVariant: Color(oJHex: 0x46524D), outlineVariant: Color(oJHex: 0xBFC9C4),
        dataBlue: Color(oJHex: 0x3F5F90), positive: Color(oJHex: 0x1B7A43),
        warning: Color(oJHex: 0x8A4F00), error: Color(oJHex: 0xBA1A1A)
    )
    static let dark = OpenJumpThemeColors(
        primary: Color(oJHex: 0x67D1B8), onPrimary: Color(oJHex: 0x00382D), primaryContainer: Color(oJHex: 0x0F4D3D),
        onPrimaryContainer: Color(oJHex: 0xA4F3DC), background: Color(oJHex: 0x0D1210),
        surface: Color(oJHex: 0x111714), surfaceContainerLow: Color(oJHex: 0x141B18),
        surfaceContainer: Color(oJHex: 0x18201C), surfaceContainerHigh: Color(oJHex: 0x1D2722),
        onSurface: Color(oJHex: 0xE1E9E5), onSurfaceVariant: Color(oJHex: 0xB6C5BE), outlineVariant: Color(oJHex: 0x394B43),
        dataBlue: Color(oJHex: 0xA9C7FF), positive: Color(oJHex: 0x79D991),
        warning: Color(oJHex: 0xF2C76E), error: Color(oJHex: 0xFFB4AB)
    )
    static let colorblindLight = OpenJumpThemeColors(
        primary: Color(oJHex: 0x0068A3), onPrimary: .white, primaryContainer: Color(oJHex: 0xCCE8FF),
        onPrimaryContainer: Color(oJHex: 0x002019), background: Color(oJHex: 0xF4F8F6),
        surface: Color(oJHex: 0xFBFDFB), surfaceContainerLow: Color(oJHex: 0xEDF2EF),
        surfaceContainer: Color(oJHex: 0xE6ECE9), surfaceContainerHigh: Color(oJHex: 0xE0E8E4),
        onSurface: Color(oJHex: 0x161D1A), onSurfaceVariant: Color(oJHex: 0x46524D), outlineVariant: Color(oJHex: 0xBFC9C4),
        dataBlue: Color(oJHex: 0x7E3B8A), positive: Color(oJHex: 0x0072B2),
        warning: Color(oJHex: 0x9E6300), error: Color(oJHex: 0xC94B00)
    )
    static let colorblindDark = OpenJumpThemeColors(
        primary: Color(oJHex: 0x56B4E9), onPrimary: Color(oJHex: 0x002019), primaryContainer: Color(oJHex: 0x0B3A57),
        onPrimaryContainer: Color(oJHex: 0xA4F3DC), background: Color(oJHex: 0x0D1210),
        surface: Color(oJHex: 0x111714), surfaceContainerLow: Color(oJHex: 0x141B18),
        surfaceContainer: Color(oJHex: 0x18201C), surfaceContainerHigh: Color(oJHex: 0x1D2722),
        onSurface: Color(oJHex: 0xE1E9E5), onSurfaceVariant: Color(oJHex: 0xB6C5BE), outlineVariant: Color(oJHex: 0x394B43),
        dataBlue: Color(oJHex: 0xE09AD0), positive: Color(oJHex: 0x56B4E9),
        warning: Color(oJHex: 0xF0E442), error: Color(oJHex: 0xFF8A4C)
    )

    static func resolve(colorScheme: ColorScheme, colorblindMode: Bool) -> OpenJumpThemeColors {
        switch (colorScheme == .dark, colorblindMode) {
        case (true, true): return .colorblindDark
        case (true, false): return .dark
        case (false, true): return .colorblindLight
        case (false, false): return .light
        }
    }
}

extension Color {
    /// Existing OpenJump brand green, dynamic for light/dark (moved here from
    /// `AppShell.swift`; the single declaration lives in this file). Always
    /// pure brand green — colorblind mode is applied reactively via
    /// `EnvironmentValues.openJumpAccent` and `OpenJumpPalette`.
    static let openJumpGreen = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 103.0 / 255.0, green: 209.0 / 255.0, blue: 184.0 / 255.0, alpha: 1) // #67D1B8
            : UIColor(red: 0, green: 107.0 / 255.0, blue: 90.0 / 255.0, alpha: 1) // #006B5A
    })
}

private struct OpenJumpAccentKey: EnvironmentKey {
    static let defaultValue: Color = .openJumpGreen
}

private struct OpenJumpColorblindModeKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

private struct OpenJumpThemeKey: EnvironmentKey {
    static let defaultValue: OpenJumpThemeColors = .light
}

extension EnvironmentValues {
    /// Reactive primary accent driven by `AppPreferences.colorblindMode` and
    /// the effective color scheme in `AppShell`.
    var openJumpAccent: Color {
        get { self[OpenJumpAccentKey.self] }
        set { self[OpenJumpAccentKey.self] = newValue }
    }

    var openJumpColorblindMode: Bool {
        get { self[OpenJumpColorblindModeKey.self] }
        set { self[OpenJumpColorblindModeKey.self] = newValue }
    }

    /// Exact Android semantic palette, injected from `AppShell`.
    var openJumpTheme: OpenJumpThemeColors {
        get { self[OpenJumpThemeKey.self] }
        set { self[OpenJumpThemeKey.self] = newValue }
    }
}

/// Hero display for one saved metric. Uses the typed
/// `formattedMetricParts(_:units:locale:)` only; no canonical conversion
/// rewrite. Value is dominant native SF largeTitle, unit is secondary
/// title3, localized name is secondary below (value → unit → label).
/// ViewThatFits keeps value+unit horizontal when it fits and stacks them
/// when narrow or Dynamic Type needs room; no fixed height, truncation or
/// shrink factor. The combined VoiceOver label is name + combined value/unit.
struct OpenJumpMetricHero: View {
    let metric: SavedMetric
    let language: AppLanguage
    let units: UnitProfile
    let locale: Locale
    var body: some View {
        let parts = formattedMetricParts(metric, units: units, locale: locale)
        let name = metricName(metric.key, language: language)
        VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: OpenJumpSpacing.sm) {
                    Text(verbatim: parts.valueString)
                        .font(.largeTitle.bold())
                        .monospacedDigit()
                    Text(verbatim: parts.unitString)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: parts.valueString)
                        .font(.largeTitle.bold())
                        .monospacedDigit()
                    Text(verbatim: parts.unitString)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Text(name)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name), \(parts.combined)")
    }
}

/// Shared primary + secondary summary used by the Jumps result preview and
/// the History detail. Primary comes only from the frozen
/// `ProtocolPresentation.primaryMetric`; secondaries are the remaining stored
/// metrics in input order (keyed by ordinal), rendered as native
/// LabeledContent rows. No zero fallback, no discarded metric, no duplicated
/// primary, no cards. Accessibility-large text stacks label/value so nothing
/// clips.
struct OpenJumpMetricSummary: View {
    let metrics: [SavedMetric]
    let protocolKey: SavedProtocol
    let language: AppLanguage
    let units: UnitProfile
    let locale: Locale
    let primaryAccessibilityID: String
    var body: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            if let primary = ProtocolPresentation.primaryMetric(in: metrics, protocolKey: protocolKey) {
                OpenJumpMetricHero(metric: primary, language: language, units: units, locale: locale)
                    .accessibilityIdentifier(primaryAccessibilityID)
                ForEach(metrics.filter { $0.ordinal != primary.ordinal }, id: \.ordinal) { metric in
                    secondaryRow(for: metric)
                }
            }
        }
    }
    @ViewBuilder
    private func secondaryRow(for metric: SavedMetric) -> some View {
        ViewThatFits(in: .horizontal) {
            LabeledContent {
                Text(formattedMetric(metric, units: units, locale: locale))
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
            } label: {
                Text(metricName(metric.key, language: language))
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(metricName(metric.key, language: language))
                    .foregroundStyle(.secondary)
                Text(formattedMetric(metric, units: units, locale: locale))
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(metricName(metric.key, language: language)), \(formattedMetric(metric, units: units, locale: locale))")
        }
    }
}

/// Derived athlete-dependent estimates (Slice 2D, presentation only).
/// Computed on the fly from the stored/calculated metrics and the current
/// athlete profile; never persisted and never shown as direct measures.
struct JumpDerivedEstimatesSection: View {
    let metrics: [SavedMetric]
    let protocolKey: SavedProtocol
    let athlete: Athlete?
    let language: AppLanguage
    let units: UnitProfile
    let locale: Locale

    var body: some View {
        if let athlete, athlete.weightKg != nil || athlete.heightCm != nil {
            let estimates = JumpEstimates.calculate(
                protocolKey: protocolKey,
                metrics: metrics,
                athlete: AthleteAnthropometrics(athlete: athlete)
            )
            if !estimates.isEmpty {
                DisclosureGroup {
                    Text(AppText.string("jumps.results.estimatesNote", language: language))
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(estimates, id: \.ordinal) { metric in
                        LabeledContent {
                            Text(formattedMetric(metric, units: units, locale: locale))
                                .font(.body.weight(.semibold))
                                .monospacedDigit()
                        } label: {
                            Text(metricName(metric.key, language: language))
                                .foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 44)
                    }
                } label: {
                    Text(AppText.string("jumps.results.estimates", language: language))
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("jumps.results.estimates")
            }
        }
    }
}

/// ±1-frame sensitivity ranges (Slice 2D, presentation only). Recomputed
/// from the draft on appear; ranges come from the pure core calculator
/// and are never stored.
struct JumpSensitivitySection: View {
    let draft: TemporalJumpDraft
    let language: AppLanguage
    let units: UnitProfile
    let locale: Locale

    var body: some View {
        if let sensitivity = JumpTemporalSensitivity.compute(draft: draft),
           !sensitivity.ranges.isEmpty {
            DisclosureGroup {
                Text(AppText.string("jumps.results.sensitivityNote", language: language))
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(sensitivity.ranges, id: \.key) { range in
                    LabeledContent {
                        Text(rangeText(range))
                            .font(.body.weight(.semibold))
                            .monospacedDigit()
                    } label: {
                        Text(metricName(range.key, language: language))
                            .foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                }
            } label: {
                Text(AppText.string("jumps.results.sensitivity", language: language))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .accessibilityIdentifier("jumps.results.sensitivity")
        }
    }

    private func formatValue(_ range: TemporalMetricRange, _ value: Double) -> String {
        guard let metric = try? SavedMetric(
            key: range.key, unit: range.unit, value: value, ordinal: 0
        ) else { return "\(value)" }
        return formattedMetric(metric, units: units, locale: locale)
    }

    private func rangeText(_ range: TemporalMetricRange) -> String {
        "\(formatValue(range, range.minimum)) – \(formatValue(range, range.maximum)) (\(formatValue(range, range.base)))"
    }
}

// MARK: - OpenJump 1.6 Tonal Components (Bloque 0)

/// Brand logo inside a rounded mint/teal badge matching Android `OpenJumpBrandBadge`.
struct OpenJumpBrandBadge: View {
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    var size: CGFloat = 34
    var iconSize: CGFloat = 20

    var body: some View {
        let isDark = colorScheme == .dark
        ZStack {
            RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
                .fill(isDark ? theme.primary.opacity(0.16) : theme.primaryContainer.opacity(0.55))
            RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
                .stroke(theme.primary.opacity(isDark ? 0.30 : 0.22), lineWidth: 1)
            AppResources.swiftUIImage(named: "ic_openjump_logo")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: iconSize, height: iconSize)
                .foregroundStyle(theme.primary)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Rounded square container for row/card SF Symbols matching Android `OpenJumpIconBadge`.
struct OpenJumpIconBadge: View {
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    let systemImage: String
    var size: CGFloat = 40
    var iconSize: CGFloat = 18
    var emphasized: Bool = false

    var body: some View {
        let isDark = colorScheme == .dark
        let fill: Color = emphasized
            ? (isDark ? theme.primary.opacity(0.16) : theme.primaryContainer.opacity(0.55))
            : theme.surfaceContainerHigh
        let tint: Color = emphasized ? theme.primary : theme.onSurface
        let shape = RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
        Image(systemName: systemImage)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: iconSize, weight: .semibold))
            .foregroundColor(tint)
            .frame(width: size, height: size)
            .background(fill, in: shape)
            .overlay {
                if emphasized {
                    shape.stroke(theme.primary.opacity(isDark ? 0.30 : 0.20), lineWidth: 1)
                }
            }
            .accessibilityHidden(true)
    }
}

/// Compact capsule athlete selector chip shown in the top bar.
struct OpenJumpAthleteChip: View {
    @Environment(\.openJumpTheme) private var theme
    let athlete: Athlete?
    let fallbackLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let athlete {
                    AthleteAvatarView(name: athlete.name, key: athlete.avatarKey, size: 26)
                    Text(athlete.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(theme.primary)
                    Text(fallbackLabel)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .padding(.leading, athlete != nil ? 4 : 8)
            .padding(.trailing, 12)
            .padding(.vertical, 4)
            .background(theme.surfaceContainerLow, in: Capsule())
            .overlay(Capsule().stroke(theme.outlineVariant.opacity(0.55), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

enum OpenJumpCardSurface {
    case low, surface, container, high
}

/// Tonal card container matching Android `ShapeTokens.large` (`16pt`) + hairline outline.
struct OpenJumpCard<Content: View>: View {
    @Environment(\.openJumpTheme) private var theme
    var surface: OpenJumpCardSurface = .low
    var padding: CGFloat = OpenJumpSpacing.lg
    var cornerRadius: CGFloat = OpenJumpRadius.lg
    @ViewBuilder let content: () -> Content

    var body: some View {
        let fill: Color = {
            switch surface {
            case .low: return theme.surfaceContainerLow
            case .surface: return theme.surface
            case .container: return theme.surfaceContainer
            case .high: return theme.surfaceContainerHigh
            }
        }()
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(theme.outlineVariant.opacity(0.45), lineWidth: 1)
            )
    }
}

enum OpenJumpBadgeTone {
    case accent, warning
}

/// Interactive row used in `HomeView` and hub cards (`>= 72pt` height).
struct OpenJumpActionRow: View {
    @Environment(\.openJumpTheme) private var theme
    let title: String
    var subtitle: String? = nil
    var badge: String? = nil
    var badgeTone: OpenJumpBadgeTone = .accent
    let systemImage: String
    var emphasizedIcon: Bool = false
    var showsChevron: Bool = true
    let action: () -> Void

    @ViewBuilder
    private func badgePill(_ text: String) -> some View {
        switch badgeTone {
        case .accent:
            Text(text)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(theme.primary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(theme.primaryContainer.opacity(0.65), in: Capsule())
        case .warning:
            Text(text)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(theme.warning)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(theme.warning.opacity(0.14), in: Capsule())
                .overlay(Capsule().stroke(theme.warning.opacity(0.35), lineWidth: 1))
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: OpenJumpSpacing.lg) {
                OpenJumpIconBadge(systemImage: systemImage, size: 42, iconSize: 19, emphasized: emphasizedIcon)
                VStack(alignment: .leading, spacing: 3) {
                    if let badge {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: OpenJumpSpacing.xs) {
                                Text(title)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(theme.onSurface)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: true, vertical: false)
                                badgePill(badge)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(title)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(theme.onSurface)
                                    .multilineTextAlignment(.leading)
                                badgePill(badge)
                            }
                        }
                    } else {
                        Text(title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(theme.onSurface)
                            .multilineTextAlignment(.leading)
                    }
                    if let subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: OpenJumpSpacing.sm)
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(theme.onSurfaceVariant.opacity(0.8))
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.vertical, OpenJumpSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Pill primary CTA matching Android `Button` (`52pt` height).
struct OpenJumpPrimaryButton: View {
    @Environment(\.openJumpTheme) private var theme
    let title: String
    var systemImage: String? = nil
    var disabled: Bool = false
    /// Opt-in wrapping for long localized titles (e.g. experimental Vision
    /// actions at accessibility Dynamic Type); existing callers keep the
    /// single-line pill behavior.
    var allowsTitleWrapping: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: OpenJumpSpacing.sm) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.subheadline.weight(.semibold))
                }
                Text(title)
                    .font(.body.weight(.semibold))
                    .lineLimit(allowsTitleWrapping ? nil : 1)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, allowsTitleWrapping ? 8 : 0)
            .foregroundStyle(disabled ? theme.onSurfaceVariant : theme.onPrimary)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(
                disabled ? theme.surfaceContainerHigh : theme.primary,
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

/// Pill secondary outlined CTA (`52pt` height).
struct OpenJumpSecondaryButton: View {
    @Environment(\.openJumpTheme) private var theme
    let title: String
    var systemImage: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: OpenJumpSpacing.sm) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.subheadline.weight(.semibold))
                }
                Text(title)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(theme.primary)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(theme.surface, in: Capsule())
            .overlay(Capsule().stroke(theme.outlineVariant, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// Segmented step indicator matching Android onboarding header (`1 de 3`).
struct OpenJumpStepProgressBar: View {
    @Environment(\.openJumpTheme) private var theme
    let current: Int
    let total: Int
    let label: String

    var body: some View {
        HStack(spacing: OpenJumpSpacing.md) {
            HStack(spacing: 6) {
                ForEach(1...max(1, total), id: \.self) { step in
                    Capsule()
                        .fill(step <= current ? theme.primary : theme.surfaceContainerHigh)
                        .frame(height: 5)
                        .frame(maxWidth: .infinity)
                }
            }
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.primary)
                .monospacedDigit()
                .fixedSize()
        }
    }
}

/// Shared underline tab bar used across Jumps, Encoder, Mobility Hub, FVP, and History detail screens.
struct OpenJumpUnderlineTabBar<Tab: Hashable>: View {
    let tabs: [(tab: Tab, title: String, accessibilityID: String)]
    @Binding var selection: Tab
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.tab) { item in
                let selected = selection == item.tab
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { selection = item.tab }
                } label: {
                    VStack(spacing: 10) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(selected ? theme.primary : theme.onSurfaceVariant)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.top, 12)
                        Rectangle()
                            .fill(selected ? theme.primary : Color.clear)
                            .frame(height: 2.5)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(item.accessibilityID)
            }
        }
        .background(theme.background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.outlineVariant.opacity(0.35)).frame(height: 0.5)
        }
    }
}

/// Shared top-left Back button for consistent navigation across all flows.
struct OpenJumpBackButton: View {
    @Environment(\.openJumpTheme) private var theme
    let language: AppLanguage
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                Text(AppText.string("common.back", language: language))
                    .font(.body)
            }
            .foregroundStyle(theme.primary)
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(AppText.string("common.back", language: language))
        .accessibilityIdentifier(identifier)
    }
}

/// Consistent themed inline navigation bar background without modifying the title.
private struct OpenJumpNavigationBarBackgroundStyle: ViewModifier {
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(theme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(colorScheme == .dark ? .dark : .light, for: .navigationBar)
    }
}

/// Consistent themed inline navigation bar styling across all OpenJump modules.
private struct OpenJumpNavigationBarStyle: ViewModifier {
    let title: String

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .openJumpNavigationBarBackground()
    }
}

/// Pinned bottom action bar container shared across setup, form, and result flows.
struct OpenJumpBottomBar<Content: View>: View {
    @Environment(\.openJumpTheme) private var theme
    var spacing: CGFloat = OpenJumpSpacing.sm
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: spacing) {
            content()
        }
        .padding(.horizontal, OpenJumpSpacing.lg)
        .padding(.vertical, OpenJumpSpacing.md)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .background(theme.background)
        .overlay(alignment: .top) {
            Rectangle().fill(theme.outlineVariant.opacity(0.35)).frame(height: 0.5)
        }
    }
}

/// Secondary capsule label shared by Photos/Files/Still import buttons (`48pt` height).
struct OpenJumpPillLabel: View {
    @Environment(\.openJumpTheme) private var theme
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(theme.primary)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.82)
            .padding(.horizontal, OpenJumpSpacing.sm)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(theme.surface, in: Capsule())
            .overlay(Capsule().stroke(theme.outlineVariant, lineWidth: 1))
            .contentShape(Capsule())
    }
}

/// Horizontal selectable chip strip shared across Saltos, Encoder setup, and LVP.
struct OpenJumpChipStrip<Item: Hashable>: View {
    @Environment(\.openJumpTheme) private var theme
    let items: [Item]
    let selection: Item
    let label: (Item) -> String
    var accessibilityLabel: ((Item) -> String)? = nil
    var accessibilityIdentifier: ((Item) -> String)? = nil
    var isDisabled: ((Item) -> Bool)? = nil
    let onSelect: (Item) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: OpenJumpSpacing.sm) {
                ForEach(items, id: \.self) { item in
                    let selected = item == selection
                    let disabled = isDisabled?(item) ?? false
                    chipButton(for: item, selected: selected, disabled: disabled)
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private func chipButton(for item: Item, selected: Bool, disabled: Bool) -> some View {
        let base = Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onSelect(item)
        } label: {
            Text(label(item))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? theme.onPrimary : theme.onSurface)
                .padding(.horizontal, OpenJumpSpacing.md)
                .frame(minHeight: 44)
                .background(
                    selected ? theme.primary : theme.surfaceContainerLow,
                    in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                        .stroke(selected ? Color.clear : theme.outlineVariant.opacity(0.45), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .accessibilityLabel(accessibilityLabel?(item) ?? label(item))
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])

        if let id = accessibilityIdentifier?(item) {
            base.accessibilityIdentifier(id)
        } else {
            base
        }
    }
}

/// Unified module header: themed inline bar, accent-tinted Back button on the
/// leading edge, and athlete selector chip (with optional lock) on trailing.
private struct OpenJumpModuleHeaderModifier: ViewModifier {
    @Environment(\.openJumpTheme) private var theme
    let title: String
    let language: AppLanguage
    let showBackButton: Bool
    let backIdentifier: String
    let onBack: (() -> Void)?
    let showAthleteChip: Bool
    let athlete: Athlete?
    let athleteChipIdentifier: String
    let athleteLocked: Bool
    let onSelectAthlete: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .openJumpNavigationBar(title: title)
            .toolbar {
                if showBackButton, let onBack {
                    ToolbarItem(placement: .navigationBarLeading) {
                        OpenJumpBackButton(language: language, identifier: backIdentifier, action: onBack)
                    }
                }
                if showAthleteChip, let onSelectAthlete {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        HStack(spacing: 4) {
                            if athleteLocked {
                                Image(systemName: "lock.fill")
                                    .font(.caption2)
                                    .foregroundStyle(theme.onSurfaceVariant)
                                    .accessibilityHidden(true)
                            }
                            OpenJumpAthleteChip(
                                athlete: athlete,
                                fallbackLabel: AppText.string("home.athletePicker.title", language: language),
                                action: onSelectAthlete
                            )
                            .disabled(athleteLocked)
                            .accessibilityIdentifier(athleteChipIdentifier)
                        }
                    }
                }
            }
    }
}

private struct TabBarVisibilityEnforcer: UIViewRepresentable {
    let shouldRestore: Bool
    let token: Int

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.shouldRestore = shouldRestore
        view.lastToken = token
        return view
    }

    func updateUIView(_ uiView: HostView, context: Context) {
        let becameActive = shouldRestore && !uiView.shouldRestore
        let tokenChanged = token != uiView.lastToken
        uiView.shouldRestore = shouldRestore
        uiView.lastToken = token
        if shouldRestore && (becameActive || tokenChanged) {
            uiView.scheduleRestoreIfNeeded()
        }
    }

    final class HostView: UIView {
        var shouldRestore: Bool = false
        var lastToken: Int = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil && shouldRestore {
                scheduleRestoreIfNeeded()
            }
        }

        func scheduleRestoreIfNeeded() {
            restoreIfAppropriate()
            if let coordinator = nearestViewController()?.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                    self?.restoreIfAppropriate()
                }
            }
            DispatchQueue.main.async { [weak self] in
                self?.restoreIfAppropriate()
            }
        }

        private func restoreIfAppropriate() {
            guard shouldRestore, window != nil else { return }
            guard let vc = nearestViewController(),
                  let tabBarController = vc.tabBarController,
                  let selectedVC = tabBarController.selectedViewController,
                  isContained(vc, in: selectedVC) else {
                return
            }
            if let nav = vc.navigationController {
                guard nav.viewControllers.count <= 1 || nav.topViewController === vc else { return }
            }
            let tabBar = tabBarController.tabBar
            var changed = false
            if #available(iOS 18.0, *) {
                // On iPadOS 18+ regular width the system manages the floating
                // tab bar and may intentionally keep the legacy bottom UITabBar
                // hidden; use only the container API here.
                if tabBarController.isTabBarHidden {
                    tabBarController.setTabBarHidden(false, animated: false)
                    changed = true
                }
                if !tabBar.isHidden && !tabBar.isUserInteractionEnabled {
                    tabBar.isUserInteractionEnabled = true
                    changed = true
                }
            } else {
                if tabBar.isHidden {
                    tabBar.isHidden = false
                    changed = true
                }
                if !tabBar.isUserInteractionEnabled {
                    tabBar.isUserInteractionEnabled = true
                    changed = true
                }
                if tabBar.alpha < 1 {
                    tabBar.alpha = 1
                    changed = true
                }
            }
            if changed {
                tabBarController.view.setNeedsLayout()
            }
        }

        private func nearestViewController() -> UIViewController? {
            var responder: UIResponder? = self
            while let next = responder?.next {
                if let vc = next as? UIViewController {
                    return vc
                }
                responder = next
            }
            return nil
        }

        private func isContained(_ child: UIViewController, in ancestor: UIViewController) -> Bool {
            var current: UIViewController? = child
            while let vc = current {
                if vc === ancestor { return true }
                current = vc.parent
            }
            return false
        }
    }
}

private struct OpenJumpEnsureTabBarVisibleModifier: ViewModifier {
    let shouldRestore: Bool
    let declareVisibleToolbar: Bool
    @State private var restoreToken = 0

    func body(content: Content) -> some View {
        Group {
            if declareVisibleToolbar {
                content.toolbar(.visible, for: .tabBar)
            } else {
                content
            }
        }
        .onAppear {
            if shouldRestore {
                restoreToken &+= 1
            }
        }
        .onChange(of: shouldRestore) { restore in
            if restore {
                restoreToken &+= 1
            }
        }
        .background(
            TabBarVisibilityEnforcer(shouldRestore: shouldRestore, token: restoreToken)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        )
    }
}

extension View {
    func openJumpEnsureTabBarVisible(when shouldRestore: Bool = true, declareVisibleToolbar: Bool = true) -> some View {
        modifier(OpenJumpEnsureTabBarVisibleModifier(
            shouldRestore: shouldRestore,
            declareVisibleToolbar: declareVisibleToolbar
        ))
    }

    func openJumpNavigationBarBackground() -> some View {
        modifier(OpenJumpNavigationBarBackgroundStyle())
    }

    func openJumpNavigationBar(title: String) -> some View {
        modifier(OpenJumpNavigationBarStyle(title: title))
    }

    func openJumpModuleHeader(
        title: String,
        language: AppLanguage,
        showBackButton: Bool = true,
        backIdentifier: String,
        onBack: (() -> Void)? = nil,
        showAthleteChip: Bool = true,
        athlete: Athlete? = nil,
        athleteChipIdentifier: String = "module.athleteChip",
        athleteLocked: Bool = false,
        onSelectAthlete: (() -> Void)? = nil
    ) -> some View {
        modifier(OpenJumpModuleHeaderModifier(
            title: title,
            language: language,
            showBackButton: showBackButton,
            backIdentifier: backIdentifier,
            onBack: onBack,
            showAthleteChip: showAthleteChip,
            athlete: athlete,
            athleteChipIdentifier: athleteChipIdentifier,
            athleteLocked: athleteLocked,
            onSelectAthlete: onSelectAthlete
        ))
    }
}
#endif
