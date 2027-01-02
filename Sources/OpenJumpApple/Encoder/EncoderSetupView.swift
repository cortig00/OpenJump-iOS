#if os(iOS)
import OpenJumpCore
import Photos
import PhotosUI
import SwiftUI

/// Modern tonal setup screen for Encoder/VBT matching `JumpCatalogViews` and Android 1.6 `EncoderSetupScreen`.
@MainActor
struct EncoderSetupView: View {
    @ObservedObject var flow: EncoderFlowModel
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor
    @State private var showPhotosPicker = false
    @FocusState private var loadFieldFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var language: AppLanguage { flow.language }
    private var isPounds: Bool { flow.state.preferences.units.mass == .pounds }
    private var loadUnitLabel: String { isPounds ? "lb" : "kg" }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    exerciseChips
                    setupCard
                    lvpShortcutCard
                    demosSection
                    if let errorText = flow.errorText {
                        Text(verbatim: errorText)
                            .font(.footnote)
                            .foregroundStyle(theme.error)
                            .padding(.horizontal, 4)
                            .accessibilityIdentifier("encoder.error")
                    }
                }
                .padding(OpenJumpSpacing.lg)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
                .foregroundStyle(theme.onSurface)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: loadFieldFocused) { focused in
                if focused {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo("encoder.loadRow", anchor: .center)
                    }
                } else {
                    flow.commitActiveLoad()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !loadFieldFocused {
                    pinnedActionBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(AppText.string("common.done", language: language)) {
                    loadFieldFocused = false
                }
                .font(.body.weight(.semibold))
            }
        }
        .background(theme.background.ignoresSafeArea())
        .photosPicker(
            isPresented: $showPhotosPicker,
            selection: $flow.selectedPhoto,
            matching: .videos,
            preferredItemEncoding: .current,
            photoLibrary: .shared()
        )
        .overlay {
            if flow.isImporting {
                VideoImportOverlay(
                    title: AppText.string("jumps.import.busy", language: language),
                    progress: flow.importProgress,
                    language: language,
                    onCancel: { flow.cancelImport() }
                )
            }
        }
    }

    private var exerciseChips: some View {
        OpenJumpChipStrip(
            items: EncoderExercise.allCases,
            selection: flow.exercise,
            label: { encoderExerciseName($0, language: language) },
            accessibilityIdentifier: { "encoder.exercise.\($0.rawValue)" }
        ) { ex in
            withAnimation(.easeInOut(duration: 0.16)) {
                flow.selectExercise(ex)
            }
        }
    }

    private var setupCard: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(AppText.string(encoderMovementPatternKey(flow.exercise.movementPattern), language: language))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primary)
                        Text(encoderExerciseName(flow.exercise, language: language))
                            .font(.title3.bold())
                            .foregroundStyle(theme.onSurface)
                    }
                    Spacer(minLength: OpenJumpSpacing.xs)
                    Button {
                        flow.showHelpSheet = true
                    } label: {
                        Label(AppText.string("jumps.cta.guide", language: language), systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .padding(.horizontal, OpenJumpSpacing.sm)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("encoder.helpButton")
                }

                EncoderExercisePreviewCanvas(exercise: flow.exercise)
                    .frame(maxHeight: 148)
                    .frame(maxWidth: .infinity)
                    .background(
                        theme.surfaceContainerHigh.opacity(0.6),
                        in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                    .accessibilityHidden(true)

                Divider().overlay(theme.outlineVariant.opacity(0.45))

                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                            Text(AppText.string("encoder.loadLabel", language: language))
                                .font(.subheadline.weight(.semibold))
                            timingMenu(fullWidth: true)
                        }
                    } else {
                        HStack {
                            Text(AppText.string("encoder.loadLabel", language: language))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            timingMenu(fullWidth: false)
                        }
                    }

                    HStack(spacing: OpenJumpSpacing.sm) {
                        let step: Double = isPounds ? 5.0 : 2.5
                        Button { stepLoad(by: -step) } label: {
                            Image(systemName: "minus")
                                .font(.subheadline.bold())
                                .frame(width: 44, height: 44)
                                .background(theme.surfaceContainerHigh, in: Circle())
                                .foregroundStyle(theme.onSurface)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("-")

                        TextField("0", text: Binding(
                            get: { flow.loadText },
                            set: { value in
                                flow.loadText = value
                            }
                        ))
                        .multilineTextAlignment(.center)
                        .keyboardType(.decimalPad)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.title2.bold().monospacedDigit())
                        .foregroundStyle(theme.onSurface)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .padding(.horizontal, 8)
                        .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 12))
                        .focused($loadFieldFocused)
                        .accessibilityIdentifier("encoder.load")

                        Button { stepLoad(by: step) } label: {
                            Image(systemName: "plus")
                                .font(.subheadline.bold())
                                .frame(width: 44, height: 44)
                                .background(theme.surfaceContainerHigh, in: Circle())
                                .foregroundStyle(theme.onSurface)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("+")

                        Text(loadUnitLabel)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.onSurfaceVariant)
                            .frame(minWidth: 24, alignment: .leading)
                    }
                    if flow.loadInputIsInvalid {
                        Text(AppText.string("encoder.loadInvalid", language: language))
                            .font(.caption)
                            .foregroundStyle(theme.error)
                            .accessibilityIdentifier("encoder.load.error")
                    }

                    // Quick load delta chips for fast gym adjustments without keyboard
                    let quickDeltas: [Double] = isPounds ? [-20, -5, 5, 20] : [-10, -2.5, 2.5, 10]
                    HStack(spacing: OpenJumpSpacing.xs) {
                        ForEach(quickDeltas, id: \.self) { delta in
                            let sign = delta > 0 ? "+" : ""
                            let hasFrac = abs(delta - delta.rounded()) > 0.05
                            let label = sign + EncoderParse.format(delta, locale: flow.locale, decimals: hasFrac ? 1 : 0)
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                stepLoad(by: delta)
                            } label: {
                                Text(verbatim: label)
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(theme.onSurfaceVariant)
                                    .frame(maxWidth: .infinity, minHeight: 34)
                                    .background(theme.surfaceContainerHigh, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if flow.timingMode == .slowMotion {
                        Picker(AppText.string("encoder.timing.factor", language: language), selection: $flow.slowFactor) {
                            Text(verbatim: "×2").tag(2.0)
                            Text(verbatim: "×4").tag(4.0)
                            Text(verbatim: "×8").tag(8.0)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("encoder.timing.factor")
                    }
                }
                .id("encoder.loadRow")
            }
        }
    }

    @ViewBuilder
    private func timingMenu(fullWidth: Bool) -> some View {
        let isDefault = flow.timingMode == .realTime
        let menu = Menu {
            Picker(AppText.string("encoder.timing", language: language), selection: $flow.timingMode) {
                Text(AppText.string("encoder.timing.real", language: language)).tag(VideoTimingMode.realTime)
                Text(AppText.string("encoder.timing.slow", language: language)).tag(VideoTimingMode.slowMotion)
                Text(AppText.string("encoder.timing.unknown", language: language)).tag(VideoTimingMode.unknown)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isDefault ? "clock" : "tortoise.fill")
                    .font(.caption2.weight(.semibold))
                if !isDefault {
                    Text(AppText.string(timingLabelKey, language: language))
                        .font(.caption.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if flow.timingMode == .slowMotion {
                        Text(verbatim: "×\(Int(flow.slowFactor))")
                            .font(.caption.bold().monospacedDigit())
                    }
                }
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(isDefault ? theme.onSurfaceVariant : theme.warning)
            .padding(.horizontal, isDefault ? 10 : 12)
            .padding(.vertical, 6)
            .frame(maxWidth: fullWidth ? .infinity : nil, alignment: .leading)
            .background(
                isDefault ? theme.surfaceContainerHigh : theme.warning.opacity(0.16),
                in: Capsule()
            )
        }
        .accessibilityLabel(AppText.string("encoder.timing", language: language))
        .accessibilityIdentifier("encoder.timing")
        if fullWidth {
            menu.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            menu
        }
    }

    private var timingLabelKey: String {
        switch flow.timingMode {
        case .realTime: return "encoder.timing.real"
        case .slowMotion: return "encoder.timing.slow"
        case .unknown: return "encoder.timing.unknown"
        }
    }

    private func stepLoad(by delta: Double) {
        flow.adjustLoad(displayDelta: delta)
    }

    private var lvpShortcutCard: some View {
        Button {
            flow.flowPath.append(.lvp)
        } label: {
            OpenJumpCard {
                HStack(spacing: OpenJumpSpacing.md) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(theme.primary.opacity(0.14))
                            .frame(width: 44, height: 44)
                        Image(systemName: "chart.xyaxis.line")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(theme.primary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(AppText.string("encoder.lvp", language: language))
                            .font(.headline)
                            .foregroundStyle(theme.onSurface)
                        Text(AppText.string("encoder.lvp.subtitle", language: language))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.bold())
                        .foregroundStyle(theme.onSurfaceVariant)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("encoder.openLvp")
    }

    private var demosSection: some View {
        HStack(spacing: OpenJumpSpacing.sm) {
            demoPill(.squat)
            demoPill(.pullUp)
        }
    }

    private func demoPill(_ demo: EncoderDemo) -> some View {
        Button {
            flow.importDemo(demo)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "play.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(accentColor)
                Text(AppText.string(demo.titleKey, language: language))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(theme.surfaceContainerLow, in: Capsule())
            .overlay(Capsule().stroke(theme.outlineVariant.opacity(0.45), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(flow.isImporting)
        .accessibilityIdentifier(demo.titleKey)
    }

    private var pinnedActionBar: some View {
        let currentLanguage = language
        return OpenJumpBottomBar {
            HStack(spacing: OpenJumpSpacing.sm) {
                Button {
                    if flow.prepareLoadForUse() {
                        flow.flowPath.append(.camera)
                    }
                } label: {
                    Label(AppText.string("encoder.record", language: currentLanguage), systemImage: "video.fill")
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .foregroundStyle(theme.onPrimary)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(theme.primary, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(flow.isImporting)
                .accessibilityIdentifier("encoder.record")

                Button {
                    if flow.prepareLoadForUse() {
                        flow.flowPath.append(.live)
                    }
                } label: {
                    Label(AppText.string("encoder.live.short", language: currentLanguage), systemImage: "waveform.path.ecg")
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .foregroundStyle(theme.primary)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(theme.primaryContainer.opacity(0.45), in: Capsule())
                        .overlay(
                            Capsule()
                                .stroke(theme.primary.opacity(0.45), lineWidth: 1.2)
                        )
                }
                .buttonStyle(.plain)
                .disabled(flow.isImporting)
                .accessibilityIdentifier("encoder.live")
            }

            HStack(spacing: OpenJumpSpacing.sm) {
                Button {
                    showPhotosPicker = true
                } label: {
                    OpenJumpPillLabel(
                        title: AppText.string("encoder.import.photos", language: currentLanguage),
                        systemImage: "photo.on.rectangle"
                    )
                }
                .buttonStyle(.plain)
                .disabled(flow.isImporting)
                .accessibilityIdentifier("encoder.import.photos")

                Button {
                    flow.showFileImporter = true
                } label: {
                    OpenJumpPillLabel(
                        title: AppText.string("encoder.import.files", language: currentLanguage),
                        systemImage: "folder"
                    )
                }
                .buttonStyle(.plain)
                .disabled(flow.isImporting)
                .accessibilityIdentifier("encoder.import.files")
            }
        }
    }
}
#endif
