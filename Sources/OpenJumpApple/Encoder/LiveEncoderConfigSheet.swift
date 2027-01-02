#if os(iOS)
import OpenJumpCore
import SwiftUI

/// Native iOS 3-tab settings sheet for Live Encoder alerts, voice cues,
/// coaching aids, bar path, and concurrent MP4 recording.
/// Styled with OpenJump's tonal card grammar (`OpenJumpCard` / `OpenJumpIconBadge`).
@MainActor
struct LiveEncoderConfigSheet: View {
    @Binding var config: LiveEncoderAlertConfig
    let language: AppLanguage
    let locale: Locale
    var units: UnitProfile = UnitProfile()
    let onChange: (LiveEncoderAlertConfig) -> Void
    var onTestAudio: ((LiveEncoderAlertConfig) -> Void)? = nil

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var localAudio: LiveEncoderAudioFeedback? = nil
    @State private var activeTab: ConfigTab = .audioLimits
    @State private var showResetConfirm = false

    private enum ConfigTab: String, CaseIterable, Identifiable {
        case audioLimits
        case technique
        case display
        var id: String { rawValue }
    }

    private static let velocityMinMps: Double = 0.10
    private static let velocityMaxMps: Double = 2.00
    private static let velocityStepMps: Double = 0.05
    private static let velocityChipsMps: [Double?] = [nil, 0.30, 0.35, 0.40, 0.50, 0.55, 0.60, 0.75, 0.90, 1.00, 1.20, 1.50]
    private static let lossChipsPct: [Double?] = [nil, 10, 15, 20, 25, 30, 40]
    private static let autoStopOptions: [Int?] = [nil, 5, 8, 10, 15]
    private static let countdownOptions: [Int] = [0, 3, 5, 10]
    private static let romDropOptions: [Int?] = [nil, 10, 15, 20]
    private static let pauseCueOptions: [Int?] = [nil, 1, 2, 3]

    private func text(_ key: String) -> String {
        AppText.string(key, language: language)
    }

    private var speedUnitSymbol: String {
        units.speed == .feetPerSecond ? "ft/s" : "m/s"
    }

    private var isDefault: Bool {
        config == LiveEncoderAlertConfig()
    }

    private func formattedSpeed(_ mps: Double) -> String {
        let converted = MeasurementPresentation.speed(mps, as: units.speed)
        return EncoderParse.format(converted, locale: locale, decimals: 2)
    }

    private var activeVelocityReadout: String {
        guard let minV = config.minVelocityMps else { return text("encoder.live.off") }
        if let maxV = config.targetMaxVelocityMps, maxV > minV {
            return "\(formattedSpeed(minV))–\(formattedSpeed(maxV)) \(speedUnitSymbol)"
        }
        return "\(formattedSpeed(minV)) \(speedUnitSymbol)"
    }

    private func update(_ mutate: (inout LiveEncoderAlertConfig) -> Void) {
        var next = config
        mutate(&next)
        if let minV = next.minVelocityMps, let maxV = next.targetMaxVelocityMps, maxV <= minV {
            next.targetMaxVelocityMps = nil
        }
        config = next
        onChange(next)
    }

    private func resetToDefaults() {
        let defaults = LiveEncoderAlertConfig()
        config = defaults
        onChange(defaults)
    }

    private func triggerTestAudio() {
        if let onTestAudio {
            onTestAudio(config)
        } else {
            let feedback = localAudio ?? LiveEncoderAudioFeedback()
            localAudio = feedback
            feedback.playTestCue(config: config, units: units, language: language, locale: locale)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                tabBar
                    .padding(.horizontal, OpenJumpSpacing.lg)
                    .padding(.top, OpenJumpSpacing.sm)
                    .padding(.bottom, OpenJumpSpacing.md)

                Divider().overlay(theme.outlineVariant.opacity(0.45))

                ScrollView {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                        switch activeTab {
                        case .audioLimits:
                            audioAndLimitsTab
                        case .technique:
                            techniqueTab
                        case .display:
                            displayTab
                        }
                    }
                    .padding(.horizontal, OpenJumpSpacing.lg)
                    .padding(.vertical, OpenJumpSpacing.md)
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(theme.onSurface)
                }
            }
            .background(theme.background.ignoresSafeArea())
            .openJumpNavigationBar(title: text("encoder.live.config.title"))
            .toolbar {
                if !isDefault {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button(text("encoder.live.config.reset")) {
                            showResetConfirm = true
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.primary)
                        .accessibilityIdentifier("encoder.live.config.reset")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(text("common.done")) { dismiss() }
                        .font(.body.weight(.semibold))
                        .accessibilityIdentifier("encoder.live.config.done")
                }
            }
            .alert(text("encoder.live.config.reset"), isPresented: $showResetConfirm) {
                Button(text("encoder.live.config.reset"), role: .destructive) {
                    resetToDefaults()
                }
                Button(text("common.cancel"), role: .cancel) {}
            }
        }
        .onDisappear { localAudio?.stop() }
        .presentationDragIndicator(.visible)
    }

    private var tabBar: some View {
        Picker(text("encoder.live.config.title"), selection: $activeTab) {
            Text(text("encoder.live.config.tab.audioLimits")).tag(ConfigTab.audioLimits)
            Text(text("encoder.live.config.tab.technique")).tag(ConfigTab.technique)
            Text(text("encoder.live.config.tab.display")).tag(ConfigTab.display)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("encoder.live.config.tabs")
    }

    // MARK: - Tab 1: Audio & limits

    private var audioAndLimitsTab: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
            sectionBlock(text("encoder.live.config.audio")) {
                toggleRow(
                    symbol: config.voiceEnabled ? "waveform" : "speaker.slash",
                    title: text("encoder.live.config.voice"),
                    isOn: Binding(
                        get: { config.voiceEnabled },
                        set: { val in update { $0.voiceEnabled = val } }
                    ),
                    id: "encoder.live.config.voice"
                )
                if config.voiceEnabled {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                        Text(text("encoder.live.config.voiceMode"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.onSurfaceVariant)
                        segmentedOptionRow(
                            options: [
                                (value: LiveVoiceMode.velocityOnly, label: text("encoder.live.voiceMode.velocityOnly")),
                                (value: LiveVoiceMode.velocityAndLoss, label: text("encoder.live.voiceMode.velocityAndLoss")),
                                (value: LiveVoiceMode.limitOnly, label: text("encoder.live.voiceMode.limitOnly")),
                            ],
                            selected: config.voiceMode
                        ) { val in
                            update { $0.voiceMode = val }
                        }
                        if config.voiceMode == .limitOnly && config.minVelocityMps == nil && config.maxVelocityLossPercent == nil {
                            inlineWarning(text("encoder.live.config.limitOnlyHint"))
                                .padding(.top, 4)
                        }
                    }
                    .padding(.top, 2)
                }
                rowDivider
                toggleRow(
                    symbol: "bell.fill",
                    title: text("encoder.live.config.beeps"),
                    isOn: Binding(
                        get: { config.beepsEnabled },
                        set: { val in update { $0.beepsEnabled = val } }
                    ),
                    id: "encoder.live.config.beeps"
                )
                rowDivider
                Button {
                    triggerTestAudio()
                } label: {
                    HStack(spacing: OpenJumpSpacing.xs) {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.subheadline.weight(.semibold))
                        Text(text("encoder.live.config.testAudio"))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .foregroundStyle((config.voiceEnabled || config.beepsEnabled) ? theme.primary : theme.onSurfaceVariant)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(theme.surfaceContainerHigh, in: Capsule())
                    .overlay(Capsule().stroke(theme.outlineVariant.opacity(0.6), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(!config.voiceEnabled && !config.beepsEnabled)
                .accessibilityIdentifier("encoder.live.config.testAudio")
            }

            sectionBlock(text("encoder.live.config.velocityZone")) {
                let tileLayout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: OpenJumpSpacing.xs))
                    : AnyLayout(HStackLayout(spacing: OpenJumpSpacing.xs))
                tileLayout {
                    zoneTile(text("encoder.live.zone.speedStrength"), preset: .speedStrength)
                    zoneTile(text("encoder.live.zone.strengthSpeed"), preset: .strengthSpeed)
                    zoneTile(text("encoder.live.zone.maxStrength"), preset: .maxStrength)
                }

                rowDivider

                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    HStack(alignment: .center, spacing: OpenJumpSpacing.sm) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(text("encoder.live.config.minVelocity"))
                                .font(.subheadline.weight(.semibold))
                            Text(verbatim: activeVelocityReadout)
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(config.minVelocityMps != nil ? theme.primary : theme.onSurfaceVariant)
                                .accessibilityIdentifier("encoder.live.config.velocityReadout")
                        }
                        Spacer(minLength: OpenJumpSpacing.xs)
                        if let currentMin = config.minVelocityMps {
                            let currentMax = config.targetMaxVelocityMps
                            HStack(spacing: 8) {
                                stepperCircle(symbol: "minus", label: text("encoder.live.config.minVelocityDecrease"), enabled: currentMin > Self.velocityMinMps + 0.005) {
                                    if let maxV = currentMax, maxV > currentMin {
                                        let width = maxV - currentMin
                                        let nextMin = max(Self.velocityMinMps, ((currentMin - Self.velocityStepMps) * 100).rounded() / 100)
                                        let nextMax = min(Self.velocityMaxMps, ((nextMin + width) * 100).rounded() / 100)
                                        update {
                                            $0.minVelocityMps = nextMin
                                            $0.targetMaxVelocityMps = nextMax
                                        }
                                    } else {
                                        let next = max(Self.velocityMinMps, ((currentMin - Self.velocityStepMps) * 100).rounded() / 100)
                                        update {
                                            $0.minVelocityMps = next
                                            $0.targetMaxVelocityMps = nil
                                        }
                                    }
                                }
                                stepperCircle(symbol: "plus", label: text("encoder.live.config.minVelocityIncrease"), enabled: (currentMax ?? currentMin) < Self.velocityMaxMps - 0.005) {
                                    if let maxV = currentMax, maxV > currentMin {
                                        let width = maxV - currentMin
                                        let nextMax = min(Self.velocityMaxMps, ((maxV + Self.velocityStepMps) * 100).rounded() / 100)
                                        let nextMin = max(Self.velocityMinMps, ((nextMax - width) * 100).rounded() / 100)
                                        update {
                                            $0.minVelocityMps = nextMin
                                            $0.targetMaxVelocityMps = nextMax
                                        }
                                    } else {
                                        let next = min(Self.velocityMaxMps, ((currentMin + Self.velocityStepMps) * 100).rounded() / 100)
                                        update {
                                            $0.minVelocityMps = next
                                            $0.targetMaxVelocityMps = nil
                                        }
                                    }
                                }
                            }
                        }
                    }

                    let selectedVelocityIdx: Int? = {
                        guard config.targetMaxVelocityMps == nil else { return nil }
                        return Self.velocityChipsMps.firstIndex { option in
                            if let option, let minV = config.minVelocityMps {
                                return abs(minV - option) < 0.005
                            }
                            return option == nil && config.minVelocityMps == nil
                        }
                    }()
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: OpenJumpSpacing.xs) {
                                ForEach(Array(Self.velocityChipsMps.enumerated()), id: \.offset) { index, option in
                                    let selected = selectedVelocityIdx == index
                                    chipButton(
                                        label: option.map { formattedSpeed($0) } ?? text("encoder.live.off"),
                                        selected: selected
                                    ) {
                                        update {
                                            $0.minVelocityMps = option
                                            $0.targetMaxVelocityMps = nil
                                        }
                                    }
                                    .id(index)
                                }
                            }
                        }
                        .onAppear {
                            if let selectedVelocityIdx {
                                proxy.scrollTo(selectedVelocityIdx, anchor: .center)
                            }
                        }
                    }
                }

                rowDivider

                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    HStack {
                        Text(text("encoder.live.config.velocityLoss"))
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(verbatim: config.maxVelocityLossPercent.map { "\(Int($0.rounded()))%" } ?? text("encoder.live.off"))
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(config.maxVelocityLossPercent != nil ? theme.primary : theme.onSurfaceVariant)
                    }
                    let selectedLossIdx: Int? = Self.lossChipsPct.firstIndex { option in
                        if let option, let current = config.maxVelocityLossPercent {
                            return abs(current - option) < 0.5
                        }
                        return option == nil && config.maxVelocityLossPercent == nil
                    }
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: OpenJumpSpacing.xs) {
                                ForEach(Array(Self.lossChipsPct.enumerated()), id: \.offset) { index, option in
                                    let selected = selectedLossIdx == index
                                    chipButton(
                                        label: option.map { "\(Int($0))%" } ?? text("encoder.live.off"),
                                        selected: selected
                                    ) {
                                        update { $0.maxVelocityLossPercent = option }
                                    }
                                    .id(index)
                                }
                            }
                        }
                        .onAppear {
                            if let selectedLossIdx {
                                proxy.scrollTo(selectedLossIdx, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: Technique

    private var techniqueTab: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
            sectionBlock(text("encoder.live.config.coaching")) {
                optionChipsRow(
                    symbol: "timer",
                    title: text("encoder.live.config.autoStop"),
                    summary: config.autoStopIdleSeconds.map { "\($0) s" } ?? text("encoder.live.off"),
                    options: Self.autoStopOptions,
                    selected: config.autoStopIdleSeconds,
                    labelFor: { $0.map { "\($0) s" } ?? text("encoder.live.off") }
                ) { value in
                    update { $0.autoStopIdleSeconds = value }
                }

                rowDivider

                optionChipsRow(
                    symbol: "hourglass",
                    title: text("encoder.live.config.startCountdown"),
                    summary: config.startCountdownSeconds == 0 ? text("encoder.live.off") : "\(config.startCountdownSeconds) s",
                    options: Self.countdownOptions,
                    selected: config.startCountdownSeconds,
                    labelFor: { $0 == 0 ? text("encoder.live.off") : "\($0) s" }
                ) { value in
                    update { $0.startCountdownSeconds = value }
                }

                rowDivider

                optionChipsRow(
                    symbol: "arrow.up.and.down",
                    title: text("encoder.live.config.romDrop"),
                    summary: config.romDropThresholdPercent.map { "\($0)%" } ?? text("encoder.live.off"),
                    options: Self.romDropOptions,
                    selected: config.romDropThresholdPercent,
                    labelFor: { $0.map { "\($0)%" } ?? text("encoder.live.off") }
                ) { value in
                    update { $0.romDropThresholdPercent = value }
                }

                if config.romDropThresholdPercent != nil {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                        toggleRow(
                            symbol: "speaker.wave.2",
                            title: text("encoder.live.config.speakRom"),
                            isOn: Binding(
                                get: { config.speakRomAlerts },
                                set: { val in update { $0.speakRomAlerts = val } }
                            ),
                            id: "encoder.live.config.speakRom"
                        )
                        .disabled(!config.voiceEnabled)
                        .opacity(config.voiceEnabled ? 1.0 : 0.55)
                        if !config.voiceEnabled {
                            inlineWarning(text("encoder.live.config.speakRomNeedsVoice"))
                                .padding(.leading, 48)
                        }
                    }
                }

                rowDivider

                optionChipsRow(
                    symbol: "pause.circle",
                    title: text("encoder.live.config.pauseCue"),
                    summary: config.eccentricPauseCueSeconds.map { "\($0) s" } ?? text("encoder.live.off"),
                    options: Self.pauseCueOptions,
                    selected: config.eccentricPauseCueSeconds,
                    labelFor: { $0.map { "\($0) s" } ?? text("encoder.live.off") }
                ) { value in
                    update { $0.eccentricPauseCueSeconds = value }
                }
            }

            sectionBlock(text("protocol.guide.camera")) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                    toggleRow(
                        symbol: "video.fill",
                        title: text("encoder.live.config.recordVideo"),
                        isOn: Binding(
                            get: { config.recordVideo },
                            set: { val in update { $0.recordVideo = val } }
                        ),
                        id: "encoder.live.config.recordVideo"
                    )
                    Text(text("encoder.live.config.recordVideoHint"))
                        .font(.footnote)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .padding(.leading, 48)
                }
                rowDivider
                toggleRow(
                    symbol: "lock.fill",
                    title: text("encoder.live.config.autoLockFocus"),
                    isOn: Binding(
                        get: { config.autoLockFocusDuringSet },
                        set: { val in update { $0.autoLockFocusDuringSet = val } }
                    ),
                    id: "encoder.live.config.autoLockFocus"
                )
                rowDivider
                toggleRow(
                    symbol: "level",
                    title: text("encoder.live.config.horizonLevel"),
                    isOn: Binding(
                        get: { config.showHorizonLevel },
                        set: { val in update { $0.showHorizonLevel = val } }
                    ),
                    id: "encoder.live.config.horizonLevel"
                )
            }
        }
    }

    // MARK: - Tab 3: Display

    private var displayTab: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
            sectionBlock(text("encoder.live.config.display")) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    Label(text("encoder.live.config.barPath"), systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                        .font(.subheadline.weight(.semibold))
                    segmentedOptionRow(
                        options: [
                            (value: LiveBarPathMode.off, label: text("encoder.live.off")),
                            (value: LiveBarPathMode.summaryOnly, label: text("encoder.live.mode.summary")),
                            (value: LiveBarPathMode.liveAndSummary, label: text("encoder.live.mode.liveAndSummary")),
                        ],
                        selected: config.barPathMode
                    ) { val in
                        update { $0.barPathMode = val }
                    }
                }

                rowDivider

                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    Label(text("encoder.live.config.advancedMetrics"), systemImage: "bolt.fill")
                        .font(.subheadline.weight(.semibold))
                    segmentedOptionRow(
                        options: [
                            (value: LiveAdvancedMetricsMode.off, label: text("encoder.live.off")),
                            (value: LiveAdvancedMetricsMode.summaryOnly, label: text("encoder.live.mode.summary")),
                            (value: LiveAdvancedMetricsMode.hudAndSummary, label: text("encoder.live.mode.hudAndSummary")),
                        ],
                        selected: config.advancedMetricsMode
                    ) { val in
                        update { $0.advancedMetricsMode = val }
                    }
                }

                rowDivider

                VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                    toggleRow(
                        symbol: "list.bullet.rectangle",
                        title: text("encoder.live.todayStrip.label"),
                        isOn: Binding(
                            get: { config.showTodaySessionStrip },
                            set: { val in update { $0.showTodaySessionStrip = val } }
                        ),
                        id: "encoder.live.todayStrip.label"
                    )
                    Text(text("encoder.live.todayStrip.body"))
                        .font(.footnote)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .padding(.leading, 48)
                }
            }
        }
    }

    // MARK: - Reusable Tonal Components

    private func sectionBlock<Content: View>(_ title: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(title)
                .font(.headline)
                .foregroundStyle(theme.onSurface)
                .accessibilityAddTraits(.isHeader)
            OpenJumpCard(padding: OpenJumpSpacing.md) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.md, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var rowDivider: some View {
        Rectangle().fill(theme.outlineVariant.opacity(0.45)).frame(height: 0.5)
    }

    private func toggleRow(symbol: String, title: String, isOn: Binding<Bool>, id: String) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: OpenJumpSpacing.md) {
                OpenJumpIconBadge(systemImage: symbol, size: 36, iconSize: 16, emphasized: isOn.wrappedValue)
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(theme.onSurface)
            }
        }
        .tint(theme.primary)
        .frame(minHeight: 48)
        .accessibilityIdentifier(id)
    }

    private func zoneTile(_ title: String, preset: LiveVelocityZonePreset) -> some View {
        let active: Bool = {
            guard let minV = config.minVelocityMps, let maxV = config.targetMaxVelocityMps else { return false }
            return abs(minV - preset.minMps) < 0.005 && abs(maxV - preset.maxMps) < 0.005
        }()
        let rangeText = "\(formattedSpeed(preset.minMps))–\(formattedSpeed(preset.maxMps)) \(speedUnitSymbol)"
        return Button {
            update {
                if active {
                    $0.minVelocityMps = nil
                    $0.targetMaxVelocityMps = nil
                } else {
                    $0.minVelocityMps = preset.minMps
                    $0.targetMaxVelocityMps = preset.maxMps
                }
            }
        } label: {
            VStack(spacing: 3) {
                Text(verbatim: title)
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                Text(verbatim: rangeText)
                    .font(.caption2.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(active ? theme.onPrimaryContainer.opacity(0.85) : theme.onSurfaceVariant)
            }
            .foregroundStyle(active ? theme.onPrimaryContainer : theme.onSurface)
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(
                active ? theme.primaryContainer : theme.surfaceContainerHigh,
                in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    .stroke(active ? theme.primary : theme.outlineVariant.opacity(0.5), lineWidth: active ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("encoder.live.zone.\(preset.rawValue)")
    }

    private func stepperCircle(symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(enabled ? theme.primary : theme.onSurfaceVariant.opacity(0.45))
                .frame(width: 44, height: 44)
                .background(theme.surfaceContainerHigh, in: Circle())
                .overlay(Circle().stroke(theme.outlineVariant.opacity(0.5), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func chipButton(label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: label)
                .font(.subheadline.weight(selected ? .semibold : .medium).monospacedDigit())
                .foregroundStyle(selected ? theme.onPrimary : theme.onSurface)
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(
                    selected ? theme.primary : theme.surfaceContainerHigh,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func segmentedOptionRow<T: Hashable>(
        options: [(value: T, label: String)],
        selected: T,
        onSelect: @escaping (T) -> Void
    ) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 6))
            : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let isSelected = option.value == selected
                Button {
                    onSelect(option.value)
                } label: {
                    Text(verbatim: option.label)
                        .font(.caption.weight(isSelected ? .bold : .medium))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.80)
                        .foregroundStyle(isSelected ? theme.onPrimary : theme.onSurface)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(
                            isSelected ? theme.primary : theme.surfaceContainerHigh,
                            in: RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
                                .stroke(isSelected ? Color.clear : theme.outlineVariant.opacity(0.45), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func inlineWarning(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(theme.warning)
                .accessibilityHidden(true)
            Text(verbatim: message)
                .font(.caption)
                .foregroundStyle(theme.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func optionChipsRow<T: Equatable>(
        symbol: String,
        title: String,
        summary: String,
        options: [T],
        selected: T,
        labelFor: @escaping (T) -> String,
        onSelect: @escaping (T) -> Void
    ) -> some View {
        let headerLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: OpenJumpSpacing.md))
        let selectedIdx = options.firstIndex(of: selected)
        return VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            headerLayout {
                HStack(spacing: OpenJumpSpacing.md) {
                    OpenJumpIconBadge(systemImage: symbol, size: 36, iconSize: 16)
                    Text(title).font(.body.weight(.medium))
                }
                if !typeSize.isAccessibilitySize {
                    Spacer()
                }
                Text(verbatim: summary)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(theme.primary)
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: OpenJumpSpacing.xs) {
                        ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                            chipButton(label: labelFor(option), selected: option == selected) {
                                onSelect(option)
                            }
                            .id(index)
                        }
                    }
                }
                .onAppear {
                    if let selectedIdx {
                        proxy.scrollTo(selectedIdx, anchor: .center)
                    }
                }
            }
        }
    }
}
#endif
