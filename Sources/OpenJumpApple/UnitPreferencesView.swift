#if os(iOS)
import OpenJumpCore
import SwiftUI

/// Native iOS port of Android 1.6's `UnitPreferencesScreen` + `UnitPresetIllustration`.
/// Features 3 illustrated preset cards (Metric, US, Custom), live CMJ/Squat sports preview,
/// and tonal segmented unit rows with live examples.
struct UnitPreferencesView: View {
    @ObservedObject var preferences: AppPreferences
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var customizing = false

    private func text(_ key: String) -> String { AppText.string(key, language: preferences.language) }
    private var locale: Locale { preferences.effectiveLocale }
    private var profile: UnitProfile { preferences.units }

    private var activePreset: UnitPreset {
        customizing ? .custom : profile.preset
    }

    private func applyUnitChange(_ mutate: (inout UnitProfile) -> Void) {
        customizing = false
        var updated = preferences.units
        mutate(&updated)
        preferences.units = updated
    }

    var body: some View {
        ScrollViewReader { proxy in
            SettingsPage {
                presetSection(proxy: proxy)
                sportsPreviewSection
                customUnitsSection
                    .id("units.customize")
                Text(text("settings.units.hint"))
                    .font(.footnote)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .onChange(of: customizing) { isCustom in
                if isCustom {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo("units.customize", anchor: .top)
                    }
                }
            }
        }
        .navigationTitle(text("settings.units"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("units.content")
    }

    // MARK: - Presets

    private func presetSection(proxy: ScrollViewProxy) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: OpenJumpSpacing.sm))
            : AnyLayout(HStackLayout(spacing: OpenJumpSpacing.sm))
        return VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(text("settings.preset"))
                .font(.headline)
                .foregroundStyle(theme.onSurface)
                .accessibilityAddTraits(.isHeader)

            layout {
                presetCard(.metric, title: text("settings.metric"), id: "unit-preset-metric") {
                    customizing = false
                    preferences.selectPreset(.metric)
                }
                presetCard(.unitedStates, title: text("settings.us"), id: "unit-preset-us") {
                    customizing = false
                    preferences.selectPreset(.unitedStates)
                }
                presetCard(.custom, title: text("settings.custom"), id: "unit-preset-custom") {
                    if let saved = preferences.lastCustomUnits {
                        customizing = false
                        preferences.units = saved
                    } else {
                        customizing = true
                    }
                }
            }
        }
    }

    private func presetCard(
        _ preset: UnitPreset,
        title: String,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        let isSelected = activePreset == preset
        return Button(action: action) {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: OpenJumpSpacing.sm) {
                    UnitPresetIllustrationView(preset: preset)
                        .frame(maxWidth: .infinity)
                        .frame(height: 68)
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
                .padding(.horizontal, OpenJumpSpacing.xs)
                .padding(.vertical, OpenJumpSpacing.md)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(theme.primary)
                        .padding(6)
                        .accessibilityHidden(true)
                }
            }
            .background(
                isSelected ? theme.primaryContainer.opacity(0.45) : theme.surfaceContainerLow,
                in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    .stroke(isSelected ? theme.primary : theme.outlineVariant, lineWidth: isSelected ? 2 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    // MARK: - Live Sports Preview

    private var sportsPreviewSection: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: OpenJumpSpacing.sm))
            : AnyLayout(HStackLayout(spacing: OpenJumpSpacing.sm))
        let cmjHeight = formattedShortLength(42.5, unit: profile.shortLength, locale: locale).combined
        let flightValue: String = {
            if let metric = try? SavedMetric(key: "FLIGHT_TIME_MS", unit: "ms", value: 589, ordinal: 0) {
                return formattedMetricParts(metric, units: profile, locale: locale).combined
            }
            return "589 ms"
        }()
        let squatSpeed = MeasurementPresentation.speed(0.85, as: profile.speed)
            .formatted(.number.precision(.fractionLength(2)).locale(locale))
            + " " + (profile.speed == .metersPerSecond ? "m/s" : "ft/s")
        let squatMass = MeasurementPresentation.mass(80, as: profile.mass)
            .formatted(.number.precision(.fractionLength(0...1)).locale(locale))
            + " " + profile.mass.rawValue

        return VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(text("onboarding.step3.preview"))
                .font(.headline)
                .foregroundStyle(theme.onSurface)
                .accessibilityAddTraits(.isHeader)

            layout {
                previewCard(
                    symbol: "figure.run",
                    title: "CMJ",
                    value: cmjHeight,
                    context: text("metric.flight"),
                    detail: flightValue
                )
                previewCard(
                    symbol: "speedometer",
                    title: text("encoder.exercise.squat"),
                    value: squatSpeed,
                    context: squatMass,
                    detail: "× 5"
                )
            }
        }
    }

    private func previewCard(
        symbol: String,
        title: String,
        value: String,
        context: String,
        detail: String
    ) -> some View {
        OpenJumpCard(padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                HStack(spacing: 6) {
                    Image(systemName: symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.primary)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                        .lineLimit(1)
                }
                Text(verbatim: value)
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(theme.primary)
                HStack(spacing: 4) {
                    Text(context)
                    Text(verbatim: detail)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(theme.onSurfaceVariant)
                .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Individual Unit Rows

    private var customUnitsSection: some View {
        let horizExample: String = {
            if let metric = try? SavedMetric(key: "DISTANCE_M", unit: "m", value: 2.4, ordinal: 0) {
                return formattedMetricParts(metric, units: profile, locale: locale).combined
            }
            return "2.4 m"
        }()
        let dispExample = formattedEncoderDisplacement(0.45, unit: profile.encoderDisplacement, locale: locale).combined

        return VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(text("settings.custom"))
                .font(.headline)
                .foregroundStyle(theme.onSurface)
                .accessibilityAddTraits(.isHeader)

            OpenJumpCard(padding: 0) {
                VStack(spacing: 0) {
                    unitRow(
                        title: text("settings.short"),
                        options: ShortLengthUnit.allCases,
                        selected: profile.shortLength,
                        label: { $0.rawValue },
                        onSelect: { val in applyUnitChange { $0.shortLength = val } }
                    )
                    rowDivider
                    unitRow(
                        title: text("settings.horizontal"),
                        example: horizExample,
                        options: HorizontalDistanceUnit.allCases,
                        selected: profile.horizontalDistance,
                        label: { $0.rawValue },
                        onSelect: { val in applyUnitChange { $0.horizontalDistance = val } }
                    )
                    rowDivider
                    unitRow(
                        title: text("settings.mass"),
                        options: MassUnit.allCases,
                        selected: profile.mass,
                        label: { $0.rawValue },
                        onSelect: { val in applyUnitChange { $0.mass = val } }
                    )
                    rowDivider
                    unitRow(
                        title: text("settings.speed"),
                        options: SpeedUnit.allCases,
                        selected: profile.speed,
                        label: { $0 == .metersPerSecond ? "m/s" : "ft/s" },
                        onSelect: { val in applyUnitChange { $0.speed = val } }
                    )
                    rowDivider
                    unitRow(
                        title: text("settings.timing"),
                        options: TimingUnit.allCases,
                        selected: profile.timing,
                        label: { $0.rawValue },
                        onSelect: { val in applyUnitChange { $0.timing = val } }
                    )
                    rowDivider
                    unitRow(
                        title: text("settings.encoderDisplacement"),
                        example: dispExample,
                        options: EncoderDisplacementUnit.allCases,
                        selected: profile.encoderDisplacement,
                        label: { $0.rawValue },
                        onSelect: { val in applyUnitChange { $0.encoderDisplacement = val } }
                    )
                }
            }
        }
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(theme.outlineVariant.opacity(0.45))
            .frame(height: 0.5)
            .padding(.horizontal, OpenJumpSpacing.md)
    }

    private func unitRow<T: Equatable>(
        title: String,
        example: String? = nil,
        options: [T],
        selected: T,
        label: @escaping (T) -> String,
        onSelect: @escaping (T) -> Void
    ) -> some View {
        let stackVertically = typeSize.isAccessibilitySize || options.count > 2
        let pillWidth = CGFloat(options.count) * 54
        let choices = HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let isSelected = option == selected
                let optionLabel = label(option)
                Button {
                    onSelect(option)
                } label: {
                    Text(verbatim: optionLabel)
                        .font(.subheadline.weight(isSelected ? .bold : .medium))
                        .foregroundStyle(isSelected ? theme.onPrimary : theme.onSurfaceVariant)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(
                            isSelected ? theme.primary : Color.clear,
                            in: RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
                        )
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("unit-option-\(optionLabel)")
            }
        }
        .padding(.horizontal, 3)
        .background(
            RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
                .fill(theme.surfaceContainerHigh)
                .frame(height: 40)
        )

        let labelView = VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.body.weight(.medium))
                .foregroundStyle(theme.onSurface)
                .fixedSize(horizontal: false, vertical: true)
            if let example {
                Text(verbatim: example)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.onSurfaceVariant)
            }
        }

        return Group {
            if stackVertically {
                VStack(alignment: .leading, spacing: 6) {
                    labelView
                    choices
                        .frame(maxWidth: .infinity)
                }
            } else {
                HStack(spacing: OpenJumpSpacing.sm) {
                    labelView
                    Spacer(minLength: 0)
                    choices
                        .frame(width: pillWidth)
                }
            }
        }
        .padding(.horizontal, OpenJumpSpacing.md)
        .padding(.vertical, 8)
    }
}

/// Kettlebell & ruler artwork for Metric / US presets and 3 sliders for Custom,
/// mirroring Android 1.6's `UnitPresetIllustration.kt`.
private struct UnitPresetIllustrationView: View {
    let preset: UnitPreset
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        ZStack {
            Canvas { context, size in
                let cx = size.width / 2
                let cy = size.height / 2

                if preset == .custom {
                    let knobs: [CGFloat] = [-10, 12, -3]
                    for (index, offset) in knobs.enumerated() {
                        let lineY = cy + CGFloat(index - 1) * 15
                        var track = Path()
                        track.move(to: CGPoint(x: cx - 25, y: lineY))
                        track.addLine(to: CGPoint(x: cx + 25, y: lineY))
                        context.stroke(
                            track,
                            with: .color(theme.onSurfaceVariant),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round)
                        )
                        let knobCenter = CGPoint(x: cx + offset, y: lineY)
                        let outerRect = CGRect(x: knobCenter.x - 6, y: knobCenter.y - 6, width: 12, height: 12)
                        context.fill(Path(ellipseIn: outerRect), with: .color(theme.primary))
                        let innerRect = CGRect(x: knobCenter.x - 2.5, y: knobCenter.y - 2.5, width: 5, height: 5)
                        context.fill(Path(ellipseIn: innerRect), with: .color(theme.onPrimary))
                    }
                } else {
                    let handleRect = CGRect(x: cx - 13, y: cy - 22, width: 26, height: 22)
                    context.stroke(
                        Path(roundedRect: handleRect, cornerRadius: 8),
                        with: .color(theme.onSurfaceVariant),
                        lineWidth: 5
                    )
                    let bodyRect = CGRect(x: cx - 24, y: cy - 12, width: 48, height: 29)
                    context.fill(
                        Path(roundedRect: bodyRect, cornerRadius: 11),
                        with: .color(theme.primary)
                    )
                    let baseY = cy + 26
                    var baseline = Path()
                    baseline.move(to: CGPoint(x: cx - 27, y: baseY))
                    baseline.addLine(to: CGPoint(x: cx + 27, y: baseY))
                    context.stroke(baseline, with: .color(theme.onSurfaceVariant), lineWidth: 1.5)
                    for i in -6...6 {
                        let tickX = cx + CGFloat(i) * 4.5
                        let tickHeight: CGFloat = (i % 3 == 0) ? 5 : 3
                        var tick = Path()
                        tick.move(to: CGPoint(x: tickX, y: baseY))
                        tick.addLine(to: CGPoint(x: tickX, y: baseY - tickHeight))
                        context.stroke(tick, with: .color(theme.onSurfaceVariant), lineWidth: 1.5)
                    }
                }
            }

            if preset != .custom {
                Text(verbatim: preset == .metric ? "20 kg" : "45 lb")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(theme.onPrimary)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .frame(width: 42)
                    .offset(y: 2.5)
            }
        }
        .accessibilityHidden(true)
    }
}
#endif
