#if os(iOS)
import SwiftUI
import UIKit
import OpenJumpCore

/// Display-unit helpers for mobility measurements (ankle lunge follows `units.shortLength`,
/// goniometry tests remain in degrees). Canonical storage is always cm / degrees.
func mobilityDisplayUnit(for test: MobilityTest, units: UnitProfile) -> String {
    test == .ankleLunge ? units.shortLength.rawValue : "°"
}

func mobilityDisplayValue(_ canonicalValue: Double, test: MobilityTest, units: UnitProfile) -> Double {
    test == .ankleLunge ? MeasurementPresentation.shortLength(canonicalValue, as: units.shortLength) : canonicalValue
}

func mobilityDisplayDecimals(for test: MobilityTest, units: UnitProfile) -> Int {
    test == .ankleLunge ? (units.shortLength == .inches ? 1 : 2) : 0
}

func mobilityCanonicalTextForAnkleInches(_ text: String, test: MobilityTest, locale: Locale) -> String {
    guard test == .ankleLunge else { return text }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
          let parsedIn = parseMobilityInput(text: trimmed, test: test, locale: locale) else {
        return text
    }
    let cm = MeasurementPresentation.centimeters(parsedIn, from: .inches)
    guard test.accepts(cm) else { return "invalid" }
    return MobilityFormState.formatValue(cm, locale: locale, decimals: 2)
}

/// Mobility evaluation flow (Slice 5B): routine configurator grouped by
/// region, bilateral form with explicit "not measured" toggles and live
/// deltas against the previous comparable evaluation, notes, save and
/// share card. All form semantics live in `MobilityFormState` (core).
struct MobilityFlowView: View {
    @ObservedObject var state: AppState
    var onClose: (() -> Void)? = nil
    var isPushed: Bool = false
    var openTeam: (() -> Void)? = nil
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var included: Set<MobilityTest> = Set(defaultMobilityRoutine)
    @State private var showRoutineConfig = false
    @State private var draft = MobilityDraft()
    @State private var errorText: String?
    private var savedEvaluation: SavedMobilityEvaluation? { draft.saved }
    @State private var history: [SavedMobilityEvaluation] = []
    @State private var showShare = false
    @State private var showReport = false
    @State private var showMetricsHelp = false
    @State private var confirmDelete = false
    @State private var confirmDiscard = false
    @State private var csvShareFile: ResultCSVFile?
    @State private var csvTempURL: URL?
    @State private var showAthletePicker = false
    @State private var draftBinding = DraftAthleteBinding()
    @State private var pendingAthleteSwitch: (currentOwnerID: UUID, incomingOwnerID: UUID?)?
    @State private var showAthleteSwitchAlert = false
    @State private var angleContext: MobilityAngleEditorContext?
    @State private var previewAngleTemplate: AnglePlacementTemplate?
    @State private var showAngleEditor = false
    @State private var historyLoadGeneration = 0
    @FocusState private var isFieldFocused: Bool

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }

    private var ownerID: UUID? {
        if draft.hasUnsavedInput, let pinned = draftBinding.pinnedOwnerID {
            return pinned
        }
        return state.preferences.resolveActiveAthlete(in: state.athletes)
    }

    private var units: UnitProfile { state.preferences.units }

    private var canonicalInputs: [MobilityTest: (left: String, right: String)] {
        guard units.shortLength == .inches else { return draft.inputs }
        var converted = draft.inputs
        if let pair = draft.inputs[.ankleLunge] {
            converted[.ankleLunge] = (
                left: mobilityCanonicalTextForAnkleInches(pair.left, test: .ankleLunge, locale: locale),
                right: mobilityCanonicalTextForAnkleInches(pair.right, test: .ankleLunge, locale: locale)
            )
        }
        return converted
    }

    private var currentReadings: [MobilityReading] {
        MobilityFormState.readings(
            included: Array(included), inputs: canonicalInputs, locale: locale, omitted: draft.omitted
        )
    }

    private var previousEvaluation: SavedMobilityEvaluation? {
        guard let ownerID else { return nil }
        let cutoff = savedEvaluation?.createdAt ?? Date()
        let priorHistory = history.filter { $0.id != savedEvaluation?.id }
        let candidate = SavedMobilityEvaluation(
            id: UUID(), ownerID: ownerID, createdAt: cutoff, readings: currentReadings
        )
        return candidate.previousComparable(in: priorHistory)
    }

    private var canSave: Bool {
        ownerID != nil
            && MobilityFormState.canSave(included: Array(included), inputs: canonicalInputs, locale: locale, omitted: draft.omitted)
    }

    var body: some View {
        if isPushed {
            flowContent
        } else {
            NavigationStack {
                flowContent
            }
        }
    }

    private var readyTestsCount: Int {
        currentReadings.filter { $0.left != nil || $0.right != nil }.count
    }

    private func requestClose() {
        if draft.hasUnsavedInput {
            confirmDiscard = true
        } else {
            if let onClose { onClose() } else { dismiss() }
        }
    }

    private var flowContent: some View {
        ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    if let savedEvaluation {
                        HStack(spacing: OpenJumpSpacing.sm) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(theme.positive)
                            Text(AppText.string("mobility.saved", language: language))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(theme.onSurface)
                        }
                        .padding(OpenJumpSpacing.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.positive.opacity(0.10), in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                        .accessibilityIdentifier("mobility.saved")

                        let ownerIsActive = state.athletes.contains {
                            $0.id == savedEvaluation.ownerID && $0.archivedAt == nil
                        }
                        MobilityResultsDashboard(
                            evaluation: savedEvaluation,
                            previous: previousEvaluation,
                            athleteName: athleteName,
                            language: language,
                            locale: locale,
                            units: units,
                            colorblindMode: state.preferences.colorblindMode,
                            canMeasureAngles: ownerIsActive,
                            onMeasureAngle: { test in
                                angleContext = MobilityAngleEditorContext(
                                    evaluationID: savedEvaluation.id,
                                    test: test,
                                    ownerID: savedEvaluation.ownerID,
                                    athleteName: athleteName
                                )
                                showAngleEditor = true
                            },
                            measureAccessibilityPrefix: "mobility.angle.measure",
                            guideAccessibilityPrefix: "mobility.saved.guide"
                        )
                    } else {
                        Group {
                            routineSection
                            formSection
                            notesSection
                        }
                        .disabled(!draft.isEditable)
                    }
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.vertical, OpenJumpSpacing.md)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .id(draft.id)
            .scrollDismissesKeyboard(.interactively)
            .background(theme.background.ignoresSafeArea())
            .openJumpModuleHeader(
                title: AppText.string("mobility.title", language: language),
                language: language,
                showBackButton: !isPushed || draft.hasUnsavedInput,
                backIdentifier: "mobility.back",
                onBack: requestClose,
                showAthleteChip: savedEvaluation == nil,
                athlete: ownerID.flatMap { id in state.athletes.first { $0.id == id } },
                athleteChipIdentifier: "mobility.athleteChip",
                athleteLocked: !draft.isEditable,
                onSelectAthlete: { showAthletePicker = true }
            )
            .navigationBarBackButtonHidden(isPushed && draft.hasUnsavedInput)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !isFieldFocused {
                    bottomActionBar
                }
            }
            .toolbar {
                if let savedEvaluation {
                    ResultToolbarActions(
                        language: language,
                        shareIdentifier: "mobility.toolbarShare",
                        shareLabelKey: "share.title",
                        onShare: { showShare = true },
                        menuIdentifier: "mobility.moreActions",
                        exportIdentifier: "mobility.exportCSV",
                        helpIdentifier: "mobility.help",
                        deleteIdentifier: "mobility.delete",
                        onExportCSV: { exportCSV(for: savedEvaluation) },
                        onExportReport: { showReport = true },
                        onUnderstandMetrics: { showMetricsHelp = true },
                        onDelete: { confirmDelete = true }
                    )
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(AppText.string("common.done", language: language)) {
                        isFieldFocused = false
                    }
                }
            }
            .task {
                draftBinding.bindIfNeeded(ownerID: ownerID, hasUnsavedData: draft.hasUnsavedInput)
                await loadHistory()
            }
            .onChange(of: draft.hasUnsavedInput) { hasInput in
                if hasInput && draftBinding.pinnedOwnerID == nil {
                    draftBinding.bindIfNeeded(
                        ownerID: state.preferences.resolveActiveAthlete(in: state.athletes),
                        hasUnsavedData: true
                    )
                }
            }
            .onChange(of: state.preferences.selectedAthleteID) { _ in
                guard draft.isEditable else { return }
                let incoming = state.preferences.resolveActiveAthlete(in: state.athletes)
                switch draftBinding.switchDecision(incomingOwnerID: incoming, hasUnsavedData: draft.hasUnsavedInput) {
                case .allowDirectly:
                    draftBinding.clearBinding(newOwnerID: incoming)
                    Task { await loadHistory() }
                case .requiresConfirmation(let currentOwnerID, let incomingOwnerID):
                    pendingAthleteSwitch = (currentOwnerID: currentOwnerID, incomingOwnerID: incomingOwnerID)
                    showAthleteSwitchAlert = true
                }
            }
            .alert(
                athleteSwitchTitle,
                isPresented: $showAthleteSwitchAlert,
                presenting: pendingAthleteSwitch
            ) { pending in
                Button(athleteSwitchKeepTitle(for: pending.currentOwnerID), role: .cancel) {
                    state.preferences.selectedAthleteID = pending.currentOwnerID
                    pendingAthleteSwitch = nil
                }
                Button(athleteSwitchFreshTitle(for: pending.incomingOwnerID), role: .destructive) {
                    draft = MobilityDraft()
                    draftBinding.clearBinding(newOwnerID: pending.incomingOwnerID)
                    errorText = nil
                    pendingAthleteSwitch = nil
                    Task { await loadHistory() }
                }
            } message: { _ in
                Text(AppText.string("draft.switchAthlete.message", language: language))
            }
            .sheet(isPresented: $showAthletePicker) {
                AthleteQuickPickerSheet(state: state, onOpenTeam: openTeam)
            }
            .sheet(isPresented: $showMetricsHelp) {
                MobilityMetricsHelpSheet(language: language)
            }
            .sheet(isPresented: $showShare) {
                if let savedEvaluation {
                    MobilityShareCardSheet(
                        evaluation: savedEvaluation,
                        previous: previousEvaluation,
                        athleteName: athleteName,
                        language: language,
                        locale: locale,
                        units: state.preferences.units,
                        colorblindMode: state.preferences.colorblindMode
                    )
                }
            }
            .sheet(isPresented: $showReport) {
                if let savedEvaluation {
                    SessionReportSheet(state: state, request: .mobility(savedEvaluation))
                }
            }
            .sheet(item: $csvShareFile, onDismiss: { cleanupCSV() }) { file in
                ShareActivityView(items: [file.url])
            }
            .fullScreenCover(isPresented: $showAngleEditor, onDismiss: {
                angleContext = nil
                Task { await loadHistory() }
            }) {
                if let angleContext {
                    AnglesEditorView(
                        state: state,
                        mobilityContext: angleContext,
                        onClose: { showAngleEditor = false }
                    )
                }
            }
            .fullScreenCover(item: $previewAngleTemplate) { template in
                AnglesEditorView(
                    state: state,
                    launchMode: .guidedMobility(template),
                    onClose: { previewAngleTemplate = nil }
                )
            }
            .alert(
                AppText.string("mobility.discard.title", language: language),
                isPresented: $confirmDiscard
            ) {
                Button(AppText.string("mobility.discard.action", language: language), role: .destructive) {
                    if let onClose { onClose() } else { dismiss() }
                }
                Button(AppText.string("common.cancel", language: language), role: .cancel) {}
            }
            .alert(
                AppText.string("mobility.delete", language: language),
                isPresented: $confirmDelete
            ) {
                Button(AppText.string("mobility.delete", language: language), role: .destructive) {
                    Task { await deleteSavedEvaluation() }
                }
                Button(AppText.string("common.cancel", language: language), role: .cancel) {}
            }
    }

    private var bottomActionBar: some View {
        OpenJumpBottomBar {
            if let _ = savedEvaluation {
                HStack(spacing: OpenJumpSpacing.sm) {
                    OpenJumpSecondaryButton(
                        title: AppText.string("mobility.newEvaluation", language: language),
                        systemImage: "plus"
                    ) {
                        draft = MobilityDraft()
                        showRoutineConfig = false
                        errorText = nil
                    }
                    .accessibilityIdentifier("mobility.newEvaluation")

                    OpenJumpPrimaryButton(
                        title: AppText.string("common.done", language: language),
                        systemImage: "checkmark"
                    ) {
                        if let onClose { onClose() } else { dismiss() }
                    }
                    .accessibilityIdentifier("mobility.done")
                }
            } else {
                if ownerID == nil {
                    Text(AppText.string("jumps.action.ownerRequired", language: language))
                        .font(.footnote)
                        .foregroundStyle(theme.onSurfaceVariant)
                }
                if let errorText {
                    Text(verbatim: errorText)
                        .font(.footnote)
                        .foregroundStyle(theme.error)
                }
                HStack(spacing: OpenJumpSpacing.sm) {
                    Text(verbatim: "\(readyTestsCount)/\(included.count)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(readyTestsCount > 0 ? theme.primary : theme.onSurfaceVariant)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 52)
                        .background(theme.surfaceContainerLow, in: Capsule())
                        .overlay(Capsule().stroke(theme.outlineVariant.opacity(0.45), lineWidth: 1))
                        .accessibilityLabel(String(format: AppText.string("mobility.form.readyCount", language: language), readyTestsCount, included.count))

                    if draft.busy {
                        ProgressView(AppText.string("jumps.result.saving", language: language))
                            .frame(maxWidth: .infinity, minHeight: 52)
                    } else {
                        OpenJumpPrimaryButton(
                            title: saveButtonTitle,
                            systemImage: "square.and.arrow.down",
                            disabled: !canSave
                        ) {
                            Task { await save() }
                        }
                        .accessibilityIdentifier("mobility.save")
                    }
                }
            }
        }
    }

    private var saveButtonTitle: String {
        if state.preferences.experienceMode == .coach, let athleteName, !athleteName.isEmpty {
            return String(format: AppText.string("common.saveForAthlete", language: language), locale: locale, athleteName)
        }
        return AppText.string("common.save", language: language)
    }

    private func athleteDisplayName(for id: UUID?) -> String {
        id.flatMap { targetID in state.athletes.first { $0.id == targetID }?.name }
            ?? AppText.string("history.unassigned", language: language)
    }

    private var athleteSwitchTitle: String {
        let name = athleteDisplayName(for: pendingAthleteSwitch?.currentOwnerID)
        return String(format: AppText.string("draft.switchAthlete.title", language: language), locale: locale, name)
    }

    private func athleteSwitchKeepTitle(for id: UUID) -> String {
        String(format: AppText.string("draft.switchAthlete.keep", language: language), locale: locale, athleteDisplayName(for: id))
    }

    private func athleteSwitchFreshTitle(for id: UUID?) -> String {
        String(format: AppText.string("draft.switchAthlete.startFresh", language: language), locale: locale, athleteDisplayName(for: id))
    }

    private var athleteName: String? {
        ownerID.flatMap { id in state.athletes.first { $0.id == id }?.name }
    }

    // MARK: - Routine configurator

    private var routineSection: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
            VStack(alignment: .leading, spacing: showRoutineConfig ? OpenJumpSpacing.sm : 0) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showRoutineConfig.toggle() }
                    } label: {
                        HStack(spacing: OpenJumpSpacing.sm) {
                            Text(AppText.string("mobility.routine", language: language))
                                .font(.headline)
                                .foregroundStyle(theme.onSurface)
                            Text(verbatim: "\(included.count)")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(theme.primary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(theme.primaryContainer.opacity(0.65), in: Capsule())
                            Image(systemName: showRoutineConfig ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.primary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: OpenJumpSpacing.sm)

                    Button {
                        showMetricsHelp = true
                    } label: {
                        Label(AppText.string("jumps.cta.guide", language: language), systemImage: "questionmark.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(AppText.string("common.understandMetrics", language: language))
                    .accessibilityIdentifier("mobility.helpButton")
                }

                if showRoutineConfig {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                        ForEach(MobilityRegion.allCases, id: \.self) { region in
                            VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                                Text(AppText.string("mobility.region.\(region.rawValue)", language: language))
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                                ForEach(region.tests(), id: \.self) { test in
                                    Toggle(isOn: includedBinding(test)) {
                                        Text(AppText.string("mobility.test.\(test.rawValue)", language: language))
                                    }
                                    .accessibilityIdentifier("mobility.routine.\(test.rawValue)")
                                }
                            }
                        }
                    }
                    .padding(.top, OpenJumpSpacing.xs)
                    .tint(accentColor)
                }
            }
        }
    }

    private func includedBinding(_ test: MobilityTest) -> Binding<Bool> {
        Binding(
            get: { included.contains(test) },
            set: { isIncluded in
                if isIncluded { included.insert(test) } else { included.remove(test) }
            }
        )
    }

    // MARK: - Bilateral form (2-column tonal cards)

    private var formSection: some View {
        let leftTint = OpenJumpPalette.leftColor(colorblindMode: state.preferences.colorblindMode)
        let rightTint = OpenJumpPalette.rightColor(colorblindMode: state.preferences.colorblindMode)
        return LazyVStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            ForEach(MobilityTest.allCases.filter { included.contains($0) }, id: \.self) { test in
                OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                        HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(AppText.string("mobility.test.\(test.rawValue)", language: language))
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(theme.onSurface)
                                Text(AppText.string("mobility.region.\(test.region.rawValue)", language: language))
                                    .font(.caption)
                                    .foregroundStyle(theme.onSurfaceVariant)
                            }
                            Spacer(minLength: 4)
                            Button {
                                previewAngleTemplate = MobilityAngleLink.template(for: test)
                            } label: {
                                Image(systemName: "angle")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.primary)
                                    .frame(width: 36, height: 36)
                                    .background(theme.primary.opacity(0.12), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(AppText.string("mobility.angle.measure", language: language))
                        }

                        MobilityMotionGuide(test: test, language: language)
                            .frame(maxHeight: 132)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))

                        HStack(spacing: OpenJumpSpacing.sm) {
                            sideTile(test: test, side: .left, tint: leftTint)
                            sideTile(test: test, side: .right, tint: rightTint)
                        }
                    }
                }
            }
        }
    }

    private func sideTile(test: MobilityTest, side: MobilitySide, tint: Color) -> some View {
        let key = MobilitySideKey(test: test, side: side)
        let rawText = textBinding(test: test, side: side).wrappedValue
        let canonicalText = (test == .ankleLunge && units.shortLength == .inches)
            ? mobilityCanonicalTextForAnkleInches(rawText, test: test, locale: locale)
            : rawText
        let fieldState = MobilityFormState.fieldState(
            text: canonicalText, test: test, locale: locale
        )
        let isOmitted = draft.omitted.contains(key)
        let isInvalid = fieldStateIsInvalid(fieldState) && !isOmitted
        let sideLabel = AppText.string(side == .left ? "jumps.setup.left" : "jumps.setup.right", language: language)
        let delta = (!isOmitted && !isInvalid && !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            ? deltaText(test: test, side: side)
            : nil

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Circle()
                    .fill(tint)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(sideLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.onSurfaceVariant)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Button {
                    if isOmitted { draft.omitted.remove(key) } else { draft.omitted.insert(key) }
                } label: {
                    Image(systemName: isOmitted ? "eye.slash.fill" : "eye.slash")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(isOmitted ? theme.warning : theme.onSurfaceVariant.opacity(0.65))
                        .frame(width: 28, height: 28)
                        .background(isOmitted ? theme.warning.opacity(0.14) : Color.clear, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppText.string("mobility.notMeasured", language: language))
                .accessibilityAddTraits(isOmitted ? .isSelected : [])
                .accessibilityIdentifier("mobility.omitted.\(test.rawValue).\(side.rawValue)")
            }

            HStack(spacing: 4) {
                TextField(
                    "",
                    text: textBinding(test: test, side: side),
                    prompt: Text("—").foregroundColor(theme.onSurfaceVariant)
                )
                    .keyboardType(.decimalPad)
                    .focused($isFieldFocused)
                    .multilineTextAlignment(.center)
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(isInvalid ? theme.error : theme.onSurface)
                    .tint(theme.primary)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .disabled(isOmitted)
                    .accessibilityLabel(AppText.string("mobility.test.\(test.rawValue)", language: language) + ", " + sideLabel)
                    .accessibilityIdentifier("mobility.field.\(test.rawValue).\(side.rawValue)")

                Text(unitLabel(test))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.onSurfaceVariant)
            }
            .padding(.horizontal, OpenJumpSpacing.sm)
            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isInvalid ? theme.error : theme.outlineVariant.opacity(0.55), lineWidth: isInvalid ? 1.2 : 1)
            )
            .opacity(isOmitted ? 0.45 : 1.0)

            if let delta {
                Text(verbatim: delta)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(delta.hasPrefix("+") ? theme.positive : (delta.hasPrefix("-") || delta.hasPrefix("−") ? theme.warning : theme.onSurfaceVariant))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(theme.surfaceContainerHigh, in: Capsule())
                    .accessibilityIdentifier("mobility.delta.\(test.rawValue).\(side.rawValue)")
            } else if isOmitted {
                Text(AppText.string("mobility.notMeasured", language: language))
                    .font(.caption2)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .lineLimit(1)
            }
        }
        .padding(OpenJumpSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.06), in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                .stroke(tint.opacity(0.18), lineWidth: 0.8)
        )
    }

    private func fieldStateIsInvalid(_ state: MobilityFieldState) -> Bool {
        if case .invalid = state { return true }
        return false
    }

    private func unitLabel(_ test: MobilityTest) -> String {
        mobilityDisplayUnit(for: test, units: units)
    }

    private func deltaText(test: MobilityTest, side: MobilitySide) -> String? {
        guard let previous = previousEvaluation,
              let delta = MobilityFormState.delta(
                  current: currentReadings, previous: previous.readings, test: test, side: side
              ) else { return nil }
        return MobilityFormState.formatDifference(
            current: mobilityDisplayValue(delta, test: test, units: units), previous: 0,
            locale: locale, decimals: mobilityDisplayDecimals(for: test, units: units)
        )
    }

    private func value(_ readings: [MobilityReading], _ test: MobilityTest, _ side: MobilitySide) -> Double? {
        guard let reading = readings.first(where: { $0.test == test }) else { return nil }
        return side == .left ? reading.left : reading.right
    }

    private func textBinding(test: MobilityTest, side: MobilitySide) -> Binding<String> {
        Binding(
            get: {
                let pair = draft.inputs[test] ?? (left: "", right: "")
                return side == .left ? pair.left : pair.right
            },
            set: { newValue in
                var pair = draft.inputs[test] ?? (left: "", right: "")
                if side == .left { pair.left = newValue } else { pair.right = newValue }
                draft.inputs[test] = pair
            }
        )
    }

    private func omittedBinding(_ key: MobilitySideKey) -> Binding<Bool> {
        Binding(
            get: { draft.omitted.contains(key) },
            set: { isOmitted in
                if isOmitted { draft.omitted.insert(key) } else { draft.omitted.remove(key) }
            }
        )
    }

    // MARK: - Notes + save

    private var notesSection: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                HStack {
                    Text(AppText.string("mobility.notes", language: language))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(theme.onSurface)
                    Spacer()
                    Text("\(draft.notes.count)/\(maxMobilityNotes)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(theme.onSurfaceVariant)
                }
                TextField(
                    "",
                    text: $draft.notes,
                    prompt: Text(AppText.string("mobility.notes", language: language))
                        .foregroundColor(theme.onSurfaceVariant),
                    axis: .vertical
                )
                    .lineLimit(2...4)
                    .focused($isFieldFocused)
                    .foregroundStyle(theme.onSurface)
                    .tint(theme.primary)
                    .padding(OpenJumpSpacing.md)
                    .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(theme.outlineVariant.opacity(0.65), lineWidth: 1)
                    )
                    .accessibilityIdentifier("mobility.notes")
            }
        }
    }

    private func loadHistory() async {
        historyLoadGeneration += 1
        let request = historyLoadGeneration
        guard let ownerID, let store = state.store else { return }
        let loaded = (try? await store.mobilityEvaluations(ownerID: ownerID, limit: 200)) ?? []
        guard !Task.isCancelled, request == historyLoadGeneration, ownerID == self.ownerID else { return }
        history = loaded
    }

    private func save() async {
        guard let ownerID, let store = state.store, canSave, draft.beginSave() else { return }
        isFieldFocused = false
        errorText = nil
        let evaluation = SavedMobilityEvaluation(
            ownerID: ownerID, createdAt: Date(), readings: currentReadings,
            notes: String(draft.notes.prefix(maxMobilityNotes))
        )
        do {
            let saved = try await store.saveMobilityEvaluation(evaluation)
            draft.finishSave(saved)
            state.historyDidCommit()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            await loadHistory()
        } catch {
            draft.finishSave(nil)
            errorText = displayError(error, language: language)
        }
    }

    private func deleteSavedEvaluation() async {
        guard let savedEvaluation, let store = state.store else { return }
        do {
            try await store.deleteMobilityEvaluation(id: savedEvaluation.id)
            state.historyDidCommit()
            draft = MobilityDraft()
            showRoutineConfig = false
            errorText = nil
            await loadHistory()
        } catch {
            errorText = displayError(error, language: language)
        }
    }

    private func exportCSV(for evaluation: SavedMobilityEvaluation) {
        let csv = MobilityResultCsvExport.write(evaluation: evaluation, athleteName: athleteName)
        guard let file = ResultCSVWriter.write(csv, filePrefix: "openjump-mobility") else { return }
        cleanupCSV()
        csvTempURL = file.url
        csvShareFile = file
    }

    private func cleanupCSV() {
        if let url = csvTempURL { try? FileManager.default.removeItem(at: url) }
        csvTempURL = nil
    }
}

/// Chronological mobility history for one athlete (or all when owner nil
/// picker is shown by the caller segment).
struct MobilityHistoryListView: View {
    @ObservedObject var state: AppState
    let fixedOwnerID: UUID?
    @State private var evaluations: [SavedMobilityEvaluation] = []
    @State private var linkedCounts: [UUID: Int] = [:]
    @State private var selectedOwnerID: UUID?
    @State private var detail: SavedMobilityEvaluation?
    @State private var loading = true
    @State private var loadGeneration = 0

    private var language: AppLanguage { state.preferences.language }

    var body: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            if fixedOwnerID == nil {
                Picker(AppText.string("history.athlete", language: language), selection: $selectedOwnerID) {
                    Text(AppText.string("history.all", language: language)).tag(UUID?.none)
                    ForEach(state.athletes) { athlete in
                        Text(verbatim: athlete.name).tag(Optional(athlete.id))
                    }
                }
                .accessibilityIdentifier("mobility.historyOwner")
                .padding(.horizontal, 16)
            }
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if evaluations.isEmpty {
                OpenJumpEmptyState(
                    title: AppText.string("mobility.empty", language: language),
                    systemImage: "figure.flexibility"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(evaluations) { evaluation in
                        Button { detail = evaluation } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(evaluation.createdAt.formatted(
                                    Date.FormatStyle(date: .abbreviated, time: .shortened)
                                        .locale(state.preferences.effectiveLocale)
                                ))
                                .font(.headline)
                                Text(verbatim: summaryText(evaluation))
                                    .font(.caption).foregroundStyle(.secondary)
                                if let linked = linkedCounts[evaluation.id], linked > 0 {
                                    Label(
                                        String(
                                            format: AppText.string("mobility.linked.badge", language: language),
                                            locale: state.preferences.effectiveLocale,
                                            arguments: [linked]
                                        ),
                                        systemImage: "link"
                                    )
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityIdentifier("mobility.row.linked.\(evaluation.id.uuidString)")
                                }
                            }
                            .frame(minHeight: 48)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("mobility.row.\(evaluation.id.uuidString)")
                    }
                }
                .listStyle(.plain)
            }
        }
        // One cancellable load keyed by history revision + owner selection;
        // older completions are discarded by generation inside load().
        .task(id: "\(state.historyRevision)|\(fixedOwnerID?.uuidString ?? "-")|\(selectedOwnerID?.uuidString ?? "-")") {
            await load()
        }
        .mobilityDestination($detail, history: evaluations, state: state) {
            Task { await load() }
        }
    }

    private func summaryText(_ evaluation: SavedMobilityEvaluation) -> String {
        let units = state.preferences.units
        return evaluation.readings.compactMap { reading -> String? in
            guard let value = reading.left ?? reading.right else { return nil }
            let name = AppText.string("mobility.test.\(reading.test.rawValue)", language: language)
            let formatted = MobilityFormState.formatValue(
                mobilityDisplayValue(value, test: reading.test, units: units),
                locale: state.preferences.effectiveLocale,
                decimals: mobilityDisplayDecimals(for: reading.test, units: units)
            )
            return "\(name): \(formatted)\(MobilityFormState.unitSuffix(test: reading.test, unit: mobilityDisplayUnit(for: reading.test, units: units)))"
        }.joined(separator: " · ")
    }

    private func load() async {
        loadGeneration += 1
        let request = loadGeneration
        guard let store = state.store else {
            loading = false
            return
        }
        loading = true
        let owner = fixedOwnerID ?? selectedOwnerID
        let loaded = (try? await store.mobilityEvaluations(ownerID: owner, limit: 200)) ?? []
        // Owner-filtered linked account (frame counts) derived from angle
        // session keys; 500 covers realistic per-athlete histories.
        let analyses = (try? await store.angleAnalyses(ownerID: owner, limit: 500)) ?? []
        let counts = MobilityAngleLink.linkedFrameCounts(
            evaluations: loaded, analyses: analyses
        )
        guard !Task.isCancelled, request == loadGeneration else { return }
        // Commit evaluations and their counts together from one snapshot.
        evaluations = loaded
        linkedCounts = counts
        loading = false
    }
}

/// Read-only mobility evaluation detail with per-side previous deltas,
/// delete (with confirmation) and share.
struct MobilityDetailView: View {
    @ObservedObject var state: AppState
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    let evaluation: SavedMobilityEvaluation
    let history: [SavedMobilityEvaluation]
    var isPushed: Bool = false
    let onDeleted: () -> Void

    @State private var confirmDelete = false
    @State private var showShare = false
    @State private var showReport = false
    @State private var showMetricsHelp = false
    @State private var csvShareFile: ResultCSVFile?
    @State private var csvTempURL: URL?
    @State private var linkedFrames: [LinkedMobilityAngleFrame] = []
    @State private var linkedAnalyses: [SavedAngleAnalysis] = []
    @State private var linkedImages: [String: UIImage] = [:]
    @State private var linkedAnalysis: SavedAngleAnalysis?
    @State private var angleContext: MobilityAngleEditorContext?
    @State private var showAngleEditor = false
    @State private var linkedLoadGeneration = 0

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var athleteName: String? {
        state.athletes.first { $0.id == evaluation.ownerID }?.name
    }

    /// Angle Studio can save only for an active (non-archived) owner; archived
    /// athletes' evaluations remain readable/shareable but not extendable.
    private var canMeasureAngles: Bool {
        state.athletes.contains { $0.id == evaluation.ownerID && $0.archivedAt == nil }
    }

    private var previous: SavedMobilityEvaluation? {
        evaluation.previousComparable(in: history)
    }

    var body: some View {
        if isPushed {
            detailContent
        } else {
            NavigationStack {
                detailContent
            }
        }
    }

    private var detailContent: some View {
        ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    MobilityResultsDashboard(
                        evaluation: evaluation,
                        previous: previous,
                        athleteName: athleteName,
                        language: language,
                        locale: locale,
                        units: state.preferences.units,
                        colorblindMode: state.preferences.colorblindMode,
                        canMeasureAngles: canMeasureAngles,
                        onMeasureAngle: { test in
                            angleContext = MobilityAngleEditorContext(
                                evaluationID: evaluation.id,
                                test: test,
                                ownerID: evaluation.ownerID,
                                athleteName: athleteName
                            )
                            showAngleEditor = true
                        },
                        measureAccessibilityPrefix: "mobility.detail.measure",
                        guideAccessibilityPrefix: "mobility.detail.guide"
                    )

                    if !linkedFrames.isEmpty {
                        linkedAnglesSection
                    }
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.vertical, OpenJumpSpacing.md)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
                .foregroundStyle(theme.onSurface)
            }
            .background(theme.background.ignoresSafeArea())
            .openJumpNavigationBar(title: AppText.string("mobility.title", language: language))
            .toolbar(.hidden, for: .tabBar)
            .alert(
                AppText.string("mobility.delete", language: language),
                isPresented: $confirmDelete
            ) {
                Button(AppText.string("mobility.delete", language: language), role: .destructive) {
                    Task { await deleteEvaluation() }
                }
                Button(AppText.string("common.cancel", language: language), role: .cancel) {}
            }
            .toolbar {
                if !isPushed {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(AppText.string("common.close", language: language)) { dismiss() }
                    }
                }
                ResultToolbarActions(
                    language: language,
                    shareIdentifier: "mobility.detail.toolbarShare",
                    onShare: { showShare = true },
                    menuIdentifier: "mobility.detail.moreActions",
                    exportIdentifier: "mobility.detail.exportCSV",
                    helpIdentifier: "mobility.detail.help",
                    deleteIdentifier: "mobility.detail.delete",
                    onExportCSV: { exportCSV() },
                    onExportReport: { showReport = true },
                    onUnderstandMetrics: { showMetricsHelp = true },
                    onDelete: { confirmDelete = true }
                )
            }
            .task(id: state.historyRevision) { await loadLinked() }
            .task(id: linkedFrames.map(\.id)) { await loadLinkedImages() }
            .sheet(isPresented: $showShare) {
                MobilityShareCardSheet(
                    evaluation: evaluation,
                    previous: previous,
                    athleteName: athleteName,
                    language: language,
                    locale: locale,
                    units: state.preferences.units,
                    colorblindMode: state.preferences.colorblindMode
                )
            }
            .sheet(isPresented: $showReport) {
                SessionReportSheet(state: state, request: .mobility(evaluation))
            }
            .sheet(isPresented: $showMetricsHelp) {
                MobilityMetricsHelpSheet(language: language)
            }
            .sheet(item: $csvShareFile, onDismiss: { cleanupCSV() }) { file in
                ShareActivityView(items: [file.url])
            }
            .angleDestination($linkedAnalysis, state: state) {
                Task { await loadLinked() }
            }
            .fullScreenCover(isPresented: $showAngleEditor, onDismiss: {
                angleContext = nil
                Task { await loadLinked() }
            }) {
                if let angleContext {
                    AnglesEditorView(
                        state: state,
                        mobilityContext: angleContext,
                        onClose: { showAngleEditor = false }
                    )
                }
            }
    }

    // MARK: - Linked angle reference (P2-1)

    @ViewBuilder
    private var linkedAnglesSection: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(AppText.string("mobility.linked.title", language: language))
                .font(.headline.weight(.bold))
                .foregroundStyle(theme.onSurface)
                .accessibilityAddTraits(.isHeader)

            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                VStack(spacing: OpenJumpSpacing.sm) {
                    ForEach(Array(linkedFrames.enumerated()), id: \.element.id) { index, frame in
                        Button {
                            linkedAnalysis = linkedAnalyses.first { $0.id == frame.analysisID }
                        } label: {
                            HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
                                linkedThumbnail(frame)
                                    .frame(width: 72, height: 72)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: linkedFrameTitle(frame))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.onSurface)
                                        .fixedSize(horizontal: false, vertical: true)
                                    ForEach(frame.angles, id: \.ordinal) { angle in
                                        Text(verbatim: linkedAngleSummary(angle))
                                            .font(.caption2)
                                            .foregroundStyle(theme.onSurfaceVariant)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Text(AppText.string("mobility.linked.readOnlyNote", language: language))
                                        .font(.caption2)
                                        .foregroundStyle(theme.onSurfaceVariant.opacity(0.85))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.onSurfaceVariant)
                                    .padding(.top, 4)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(linkedFrameAccessibilityLabel(frame))
                        .accessibilityIdentifier("mobility.detail.linkedFrame.\(frame.id)")
                        if index + 1 < linkedFrames.count {
                            Divider().overlay(theme.outlineVariant.opacity(0.35))
                        }
                    }
                }
            }
        }
    }

    /// Source-frame label (matches editor/comparison `Frame N`), analysis
    /// title, creation time and revision so repeated linked analyses for one
    /// evaluation are distinguishable.
    private func linkedFrameTitle(_ frame: LinkedMobilityAngleFrame) -> String {
        let frameLabel = String(
            format: AppText.string("angle_multi_frame_frame_label", language: language),
            locale: locale,
            frame.assignedFrameIndex + 1
        )
        let time = frame.analysisCreatedAt.formatted(
            Date.FormatStyle(date: .abbreviated, time: .standard).locale(locale)
        )
        let title: String
        if let custom = frame.resolvedCustomTitle {
            title = custom
        } else if frame.isCustomTemplateMissing {
            let missing = AppText.string("angles.template.customMissing", language: language)
            title = "\(missing) · \(AppText.string(frame.displayTitleKey, language: language))"
        } else {
            title = AppText.string(frame.displayTitleKey, language: language)
        }
        let ref = String(
            format: AppText.string("mobility.linked.analysisRef", language: language),
            locale: locale,
            arguments: [String(frame.analysisID.uuidString.prefix(6))]
        )
        return "\(frameLabel) · \(title) · \(time) · "
            + String(
                format: AppText.string("mobility.linked.revision", language: language),
                locale: locale,
                frame.analysisRevision
            )
            + " · \(ref)"
    }

    @ViewBuilder
    private func linkedThumbnail(_ frame: LinkedMobilityAngleFrame) -> some View {
        if let image = linkedImages[frame.id] {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                theme.surface
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func linkedAngleSummary(_ angle: LinkedMobilityAngle) -> String {
        let value = angle.displayDegrees.formatted(
            .number.precision(.fractionLength(0...1)).locale(locale)
        ) + "°"
        var text = "\(angle.name) · \(value)"
        switch angle.qualifier {
        case .none: break
        case .hyperextension: text += " · \(AppText.string("angles.qualifier.hyperextension", language: language))"
        case .aboveHorizontal: text += " · \(AppText.string("angles.qualifier.aboveHorizontal", language: language))"
        case .belowHorizontal: text += " · \(AppText.string("angles.qualifier.belowHorizontal", language: language))"
        }
        return text
    }

    private func linkedFrameAccessibilityLabel(_ frame: LinkedMobilityAngleFrame) -> String {
        var parts = [linkedFrameTitle(frame)]
        parts.append(contentsOf: frame.angles.map(linkedAngleSummary))
        parts.append(AppText.string("mobility.linked.open", language: language))
        return parts.joined(separator: ", ")
    }

    private func loadLinked() async {
        linkedLoadGeneration += 1
        let request = linkedLoadGeneration
        guard let store = state.store else { return }
        let analyses = (try? await store.angleAnalyses(ownerID: evaluation.ownerID, limit: 500)) ?? []
        let templates = (try? await store.angleTemplates(includeArchived: true)) ?? []
        guard !Task.isCancelled, request == linkedLoadGeneration else { return }
        let linked = MobilityAngleLink.linkedAnalyses(for: evaluation, analyses: analyses)
        let frames = MobilityAngleLink.linkedFrames(for: evaluation, analyses: analyses, templates: templates)
        // Commit one snapshot atomically on the main actor.
        linkedAnalyses = linked
        linkedFrames = frames
        linkedImages = linkedImages.filter { key, _ in frames.contains { $0.id == key } }
    }

    private func loadLinkedImages() async {
        guard !linkedFrames.isEmpty,
              let imageStore = try? PrivateAngleImageStore.defaultStore() else { return }
        for frame in linkedFrames {
            if Task.isCancelled { return }
            if linkedImages[frame.id] != nil { continue }
            let image = await Self.linkedThumbnail(frame: frame, imageStore: imageStore)
            if Task.isCancelled { return }
            if let image { linkedImages[frame.id] = image }
        }
    }

    private static func linkedThumbnail(
        frame: LinkedMobilityAngleFrame,
        imageStore: PrivateAngleImageStore
    ) async -> UIImage? {
        let key = frame.imageKey
        let sha = frame.imageSha256
        let bytes = frame.imageByteCount
        let data: Data? = await Task.detached(priority: .utility) {
            try? imageStore.readVerified(
                key: key, expectedSha256: sha, expectedByteCount: bytes
            )
        }.value
        guard let data else { return nil }
        return await ImageDownsampleCache.shared.image(
            for: data,
            key: key,
            maxPixel: ImageDownsamplePolicy.listThumbnailMaxPixel
        )
    }

    private func exportCSV() {
        let csv = MobilityResultCsvExport.write(evaluation: evaluation, athleteName: athleteName)
        guard let file = ResultCSVWriter.write(csv, filePrefix: "openjump-mobility") else { return }
        cleanupCSV()
        csvTempURL = file.url
        csvShareFile = file
    }

    private func cleanupCSV() {
        if let url = csvTempURL { try? FileManager.default.removeItem(at: url) }
        csvTempURL = nil
    }

    private func deleteEvaluation() async {
        guard let store = state.store else { return }
        do {
            try await store.deleteMobilityEvaluation(id: evaluation.id)
            state.historyDidCommit()
            onDeleted()
            dismiss()
        } catch {
            // Detail stays open; the list reload surfaces the failure.
        }
    }
}

// MARK: - Mobility share card (modern CoreGraphics summary + table)

/// Modern deterministic mobility share card matching Encoder / FVP styling:
/// subtle gradient, brand lockup, 3-tile summary KPI row, rounded L/R/Δ table
/// card with color-coded asymmetry badges, light/dark, Okabe-Ito aware.
enum MobilityShareCardRenderer {
    static func render(
        evaluation: SavedMobilityEvaluation,
        previous: SavedMobilityEvaluation?,
        athleteName: String?,
        format: ShareCardFormat,
        theme: ShareCardTheme,
        colorblindMode: Bool,
        language: AppLanguage,
        locale: Locale,
        units: UnitProfile,
        guideModel: GuideAthleteModel = .mixed
    ) -> UIImage {
        let size = format.size
        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = 1
        rendererFormat.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: rendererFormat)
        let dark = (theme == .dark)
        let palette = OpenJumpThemeColors.resolve(
            colorScheme: dark ? .dark : .light,
            colorblindMode: colorblindMode
        )

        let bgTop = dark
            ? UIColor(red: 0.055, green: 0.08, blue: 0.095, alpha: 1)
            : UIColor(red: 0.985, green: 0.988, blue: 0.98, alpha: 1)
        let bgBottom = dark
            ? UIColor(red: 0.03, green: 0.045, blue: 0.06, alpha: 1)
            : UIColor(red: 0.94, green: 0.955, blue: 0.95, alpha: 1)
        let cardSurface = dark
            ? UIColor(red: 0.10, green: 0.14, blue: 0.16, alpha: 0.94)
            : UIColor.white.withAlphaComponent(0.95)
        let cardBorder = dark
            ? UIColor.white.withAlphaComponent(0.10)
            : UIColor(red: 0.08, green: 0.12, blue: 0.14, alpha: 0.09)
        let primaryText = dark
            ? UIColor(red: 0.95, green: 0.96, blue: 0.97, alpha: 1)
            : UIColor(red: 0.08, green: 0.10, blue: 0.12, alpha: 1)
        let secondaryText = dark
            ? UIColor(red: 0.65, green: 0.72, blue: 0.76, alpha: 1)
            : UIColor(red: 0.35, green: 0.40, blue: 0.45, alpha: 1)
        let accent = UIColor(palette.primary)
        let positive = UIColor(palette.positive)
        let warning = UIColor(palette.warning)
        let errorColor = UIColor(palette.error)
        let insights = MobilitySummaryInsights.make(
            evaluation: evaluation,
            previous: previous,
            units: units
        )

        return renderer.image { context in
            let cg = context.cgContext
            let w = size.width
            let h = size.height
            let margin = w * 0.065
            let contentW = w - 2 * margin
            let isSquare = (format == .square1x1)
            let isStory = (format == .story9x16)

            // 1. Subtle vertical gradient backdrop
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [bgTop.cgColor, bgBottom.cgColor] as CFArray,
                locations: [0, 1]
            ) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: h), options: [])
            } else {
                cg.setFillColor(bgTop.cgColor)
                cg.fill(CGRect(origin: .zero, size: size))
            }

            // 2. Top accent bar + brand lockup
            cg.setFillColor(accent.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: w, height: isSquare ? 14 : 18))
            let brandY: CGFloat = isStory ? h * 0.055 : (isSquare ? h * 0.070 : h * 0.062)
            drawCenteredBrandLockup(
                in: cg,
                width: w,
                centerY: brandY,
                logoSide: w * 0.058,
                fontSize: w * 0.044,
                color: accent
            )

            // 3. Title + subtitle
            let titleY = brandY + (isStory ? h * 0.048 : (isSquare ? h * 0.065 : h * 0.055))
            drawCentered(
                AppText.string("mobility.title", language: language),
                font: .systemFont(ofSize: w * 0.048, weight: .bold),
                color: primaryText,
                width: w,
                centerY: titleY,
                maxWidth: contentW,
                in: cg
            )

            let metaY = titleY + (isStory ? h * 0.028 : (isSquare ? h * 0.042 : h * 0.033))
            let dateStr = evaluation.createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))
            let metaParts = [athleteName?.isEmpty == false ? athleteName : nil, dateStr].compactMap { $0 }
            drawCentered(
                metaParts.joined(separator: "  ·  "),
                font: .systemFont(ofSize: w * 0.028, weight: .medium),
                color: secondaryText,
                width: w,
                centerY: metaY,
                maxWidth: contentW,
                in: cg
            )

            // 4. 3-Tile Summary KPI Row
            let gap: CGFloat = isSquare ? h * 0.020 : h * 0.018
            var cursorY = metaY + (isStory ? h * 0.035 : (isSquare ? h * 0.035 : h * 0.032))
            let kpiGap: CGFloat = 18
            let kpiW = (contentW - 2 * kpiGap) / 3
            let kpiH: CGFloat = isStory ? h * 0.095 : (isSquare ? h * 0.130 : h * 0.115)

            let maxAsymText: String = insights.maxAsymmetry.map {
                "\($0.percent.formatted(.number.precision(.fractionLength(0)).locale(locale)))%"
            } ?? "—"
            let maxAsymColor: UIColor = {
                guard let maxA = insights.maxAsymmetry else { return primaryText }
                if maxA.percent <= 10.0 { return positive }
                return maxA.percent <= 20.0 ? warning : errorColor
            }()
            let kpis: [(label: String, value: String, color: UIColor)] = [
                (AppText.string("mobility.result.kpi.tests", language: language), "\(insights.measuredCount)", primaryText),
                (
                    AppText.string("mobility.result.kpi.symmetry", language: language),
                    insights.bilateralCount > 0 ? "\(insights.symmetricCount)/\(insights.bilateralCount)" : "—",
                    (insights.bilateralCount > 0 && insights.symmetricCount == insights.bilateralCount) ? positive : primaryText
                ),
                (AppText.string("mobility.share.maxAsymmetry", language: language), maxAsymText, maxAsymColor),
            ]
            for (idx, kpi) in kpis.enumerated() {
                let rect = CGRect(x: margin + CGFloat(idx) * (kpiW + kpiGap), y: cursorY, width: kpiW, height: kpiH)
                fillRounded(cg, rect: rect, radius: 20, fill: cardSurface, stroke: cardBorder, lineWidth: 1.5)
                drawCenteredAt(
                    kpi.label,
                    font: .systemFont(ofSize: w * 0.022, weight: .bold),
                    color: secondaryText,
                    centerX: rect.midX,
                    centerY: rect.minY + kpiH * 0.28,
                    maxWidth: kpiW - 20,
                    in: cg
                )
                drawCenteredAt(
                    kpi.value,
                    font: .monospacedDigitSystemFont(ofSize: w * 0.048, weight: .heavy),
                    color: kpi.color,
                    centerX: rect.midX,
                    centerY: rect.minY + kpiH * 0.66,
                    maxWidth: kpiW - 20,
                    in: cg
                )
            }
            cursorY += kpiH + gap

            // 5. Rounded Table Card
            let measured = evaluation.readings.filter { $0.left != nil || $0.right != nil }
            let footerReserve: CGFloat = isStory ? h * 0.072 : (isSquare ? h * 0.075 : h * 0.068)
            let tableCardRect = CGRect(x: margin, y: cursorY, width: contentW, height: max(200, h - cursorY - footerReserve))
            fillRounded(cg, rect: tableCardRect, radius: 24, fill: cardSurface, stroke: cardBorder, lineWidth: 1.5)

            var innerTop = tableCardRect.minY + 34
            // Preserve pose illustration when sharing a single test.
            if measured.count == 1, let test = measured.first?.test,
               let image = AppResources.image(named: guideModel.artworkName(for: test.rawValue, dark: dark)) {
                let artW = min(tableCardRect.width * 0.78, tableCardRect.height * 0.85)
                let artH = min(artW * 0.54, tableCardRect.height * 0.48)
                let artRect = CGRect(x: tableCardRect.midX - artW / 2, y: innerTop, width: artW, height: artH)
                cg.saveGState()
                UIBezierPath(roundedRect: artRect, cornerRadius: 18).addClip()
                image.draw(in: artRect)
                cg.restoreGState()
                innerTop = artRect.maxY + 36
            }

            let padX: CGFloat = 34
            let headerH: CGFloat = 46
            let leftColX = tableCardRect.minX + padX
            let leftCenterX = tableCardRect.minX + tableCardRect.width * 0.55
            let rightCenterX = tableCardRect.minX + tableCardRect.width * 0.71
            let deltaCenterX = tableCardRect.minX + tableCardRect.width * 0.88
            let headerFont = UIFont.systemFont(ofSize: w * 0.023, weight: .bold)

            drawCenteredAt(AppText.string("jumps.setup.left", language: language), font: headerFont, color: accent, centerX: leftCenterX, centerY: innerTop + headerH / 2, maxWidth: w * 0.14, in: cg)
            drawCenteredAt(AppText.string("jumps.setup.right", language: language), font: headerFont, color: accent, centerX: rightCenterX, centerY: innerTop + headerH / 2, maxWidth: w * 0.14, in: cg)
            drawCenteredAt("Δ", font: headerFont, color: accent, centerX: deltaCenterX, centerY: innerTop + headerH / 2, maxWidth: w * 0.12, in: cg)

            cg.setStrokeColor(cardBorder.cgColor)
            cg.setLineWidth(1.5)
            cg.move(to: CGPoint(x: leftColX, y: innerTop + headerH))
            cg.addLine(to: CGPoint(x: tableCardRect.maxX - padX, y: innerTop + headerH))
            cg.strokePath()

            let rowsTop = innerTop + headerH + 8
            let availRowsH = max(60, tableCardRect.maxY - rowsTop - 24)
            let rowH = measured.isEmpty ? 60 : min(94, availRowsH / CGFloat(max(measured.count, 1)))
            let cellFont = UIFont.monospacedDigitSystemFont(ofSize: min(w * 0.028, rowH * 0.36), weight: .semibold)
            let nameFont = UIFont.systemFont(ofSize: min(w * 0.026, rowH * 0.34), weight: .semibold)

            for (idx, reading) in measured.enumerated() {
                let rowY = rowsTop + CGFloat(idx) * rowH
                let centerY = rowY + rowH / 2
                if idx % 2 == 1 {
                    let zebra = CGRect(x: tableCardRect.minX + 16, y: rowY + 3, width: tableCardRect.width - 32, height: rowH - 6)
                    fillRounded(cg, rect: zebra, radius: 12, fill: primaryText.withAlphaComponent(dark ? 0.045 : 0.03))
                }
                let test = reading.test
                let decimals = mobilityDisplayDecimals(for: test, units: units)
                let unit = mobilityDisplayUnit(for: test, units: units)
                func formatted(_ value: Double?) -> String {
                    guard let value else { return "—" }
                    return MobilityFormState.formatValue(
                        mobilityDisplayValue(value, test: test, units: units),
                        locale: locale, decimals: decimals
                    ) + MobilityFormState.unitSuffix(test: test, unit: unit)
                }

                let name = AppText.string("mobility.test.\(test.rawValue)", language: language)
                let style = NSMutableParagraphStyle()
                style.lineBreakMode = .byTruncatingTail
                let nameMaxW = tableCardRect.width * 0.42
                (name as NSString).draw(
                    with: CGRect(x: leftColX, y: centerY - nameFont.lineHeight / 2, width: nameMaxW, height: nameFont.lineHeight + 4),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    attributes: [.font: nameFont, .foregroundColor: primaryText, .paragraphStyle: style],
                    context: nil
                )
                drawCenteredAt(formatted(reading.left), font: cellFont, color: primaryText, centerX: leftCenterX, centerY: centerY, maxWidth: w * 0.14, in: cg)
                drawCenteredAt(formatted(reading.right), font: cellFont, color: primaryText, centerX: rightCenterX, centerY: centerY, maxWidth: w * 0.14, in: cg)

                if let left = reading.left, let right = reading.right {
                    let pct = MobilitySummaryInsights.bilateralAsymmetryPercent(left: left, right: right) ?? 0
                    let badgeTint: UIColor = pct <= 10.0 ? positive : (pct <= 20.0 ? warning : errorColor)
                    let badgeText = "\(pct.formatted(.number.precision(.fractionLength(0)).locale(locale)))%"
                    let bFont = UIFont.monospacedDigitSystemFont(ofSize: min(w * 0.023, rowH * 0.30), weight: .bold)
                    let bW = min(w * 0.13, max(78, (badgeText as NSString).size(withAttributes: [.font: bFont]).width + 26))
                    let bH = min(38, rowH * 0.56)
                    let bRect = CGRect(x: deltaCenterX - bW / 2, y: centerY - bH / 2, width: bW, height: bH)
                    fillRounded(cg, rect: bRect, radius: bH / 2, fill: badgeTint.withAlphaComponent(dark ? 0.24 : 0.13))
                    drawCenteredAt(badgeText, font: bFont, color: badgeTint, centerX: bRect.midX, centerY: bRect.midY, maxWidth: bW - 10, in: cg)
                } else {
                    drawCenteredAt("—", font: cellFont, color: secondaryText, centerX: deltaCenterX, centerY: centerY, maxWidth: w * 0.12, in: cg)
                }
            }

            // 6. Footer
            drawCentered(
                "OpenJump",
                font: .systemFont(ofSize: w * 0.025, weight: .semibold),
                color: secondaryText.withAlphaComponent(0.8),
                width: w,
                centerY: h - footerReserve * 0.45,
                maxWidth: contentW,
                in: cg
            )
        }
    }

    private static func fillRounded(_ cg: CGContext, rect: CGRect, radius: CGFloat, fill: UIColor, stroke: UIColor? = nil, lineWidth: CGFloat = 1) {
        let path = UIBezierPath(roundedRect: rect, cornerRadius: radius)
        cg.saveGState()
        cg.addPath(path.cgPath)
        cg.setFillColor(fill.cgColor)
        cg.fillPath()
        if let stroke {
            cg.addPath(path.cgPath)
            cg.setStrokeColor(stroke.cgColor)
            cg.setLineWidth(lineWidth)
            cg.strokePath()
        }
        cg.restoreGState()
    }

    private static func drawCentered(_ text: String, font: UIFont, color: UIColor, width: CGFloat, centerY: CGFloat, maxWidth: CGFloat, in context: CGContext) {
        drawCenteredAt(text, font: font, color: color, centerX: width / 2, centerY: centerY, maxWidth: maxWidth, in: context)
    }

    private static func drawCenteredAt(_ text: String, font: UIFont, color: UIColor, centerX: CGFloat, centerY: CGFloat, maxWidth: CGFloat, in context: CGContext) {
        let naturalWidth = (text as NSString).size(withAttributes: [.font: font]).width
        let font = font.withSize(font.pointSize * min(1, maxWidth / max(1, naturalWidth)))
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let bounds = attributed.boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        attributed.draw(in: CGRect(x: centerX - bounds.width / 2, y: centerY - bounds.height / 2, width: bounds.width, height: bounds.height))
    }
}

/// Share sheet for a mobility evaluation (same temp-file lifecycle & visual
/// polish as `EncoderShareSheet` and `FvpShareSheet`).
struct MobilityShareCardSheet: View {
    @Environment(\.guideModel) private var guideModel
    @Environment(\.openJumpTheme) private var openJumpTheme
    let evaluation: SavedMobilityEvaluation
    let previous: SavedMobilityEvaluation?
    let athleteName: String?
    let language: AppLanguage
    let locale: Locale
    let units: UnitProfile
    let colorblindMode: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var format: ShareCardFormat = .post4x5
    @State private var theme: ShareCardTheme = .light
    @State private var didAppear = false
    @State private var renderedImage: UIImage?
    @State private var sharedFile: ShareCardSheet.SharedPNGFile?
    @State private var tempFileURL: URL?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let renderedImage {
                        HStack {
                            Spacer(minLength: 0)
                            Image(uiImage: renderedImage)
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 420)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(openJumpTheme.outlineVariant.opacity(0.35), lineWidth: 1)
                                )
                                .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
                                .accessibilityIdentifier("mobility.sharePreview")
                            Spacer(minLength: 0)
                        }
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 220)
                    }
                    Picker(AppText.string("share.format", language: language), selection: $format) {
                        ForEach(ShareCardFormat.allCases) { format in
                            Text(verbatim: format.label).tag(format)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("mobility.shareFormat")
                    Picker(AppText.string("share.theme", language: language), selection: $theme) {
                        Text(AppText.string("settings.light", language: language)).tag(ShareCardTheme.light)
                        Text(AppText.string("settings.dark", language: language)).tag(ShareCardTheme.dark)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("mobility.shareTheme")
                    Button {
                        exportAndShare()
                    } label: {
                        Label(AppText.string("share.exportPNG", language: language), systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(openJumpTheme.primary)
                    .foregroundStyle(openJumpTheme.onPrimary)
                    .disabled(renderedImage == nil)
                    .accessibilityIdentifier("mobility.shareExport")
                }
                .padding()
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .background(openJumpTheme.background.ignoresSafeArea())
            .navigationTitle(AppText.string("share.title", language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                }
            }
            .onAppear {
                if !didAppear {
                    theme = colorScheme == .dark ? .dark : .light
                    didAppear = true
                    updatePreview()
                }
            }
            .onChange(of: format) { _ in updatePreview() }
            .onChange(of: theme) { _ in updatePreview() }
            .onChange(of: colorblindMode) { _ in updatePreview() }
            .onDisappear { cleanupTempFile() }
            .sheet(item: $sharedFile, onDismiss: { cleanupTempFile() }) { file in
                ShareActivityView(items: [file.url])
            }
        }
    }

    private func updatePreview() {
        renderedImage = MobilityShareCardRenderer.render(
            evaluation: evaluation,
            previous: previous,
            athleteName: athleteName,
            format: format,
            theme: theme,
            colorblindMode: colorblindMode,
            language: language,
            locale: locale,
            units: units,
            guideModel: guideModel
        )
    }

    private func exportAndShare() {
        guard let renderedImage, let data = renderedImage.pngData() else { return }
        cleanupTempFile()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump-mobility-\(UUID().uuidString).png")
        do {
            try data.write(to: url, options: [.atomic])
            tempFileURL = url
            sharedFile = ShareCardSheet.SharedPNGFile(url: url)
        } catch {
            // Fail closed: no share sheet without a written artifact.
        }
    }

    private func cleanupTempFile() {
        if let tempFileURL {
            try? FileManager.default.removeItem(at: tempFileURL)
            self.tempFileURL = nil
        }
    }
}

extension View {
    /// Pushes `MobilityDetailView` horizontally inside a `NavigationStack`
    /// matching `encoderDestination`.
    func mobilityDestination(
        _ selection: Binding<SavedMobilityEvaluation?>,
        history: [SavedMobilityEvaluation],
        state: AppState,
        onDeleted: @escaping () -> Void = {}
    ) -> some View {
        navigationDestination(isPresented: Binding(
            get: { selection.wrappedValue != nil },
            set: { if !$0 { selection.wrappedValue = nil } }
        )) {
            if let evaluation = selection.wrappedValue {
                MobilityDetailView(
                    state: state,
                    evaluation: evaluation,
                    history: history,
                    isPushed: true,
                    onDeleted: onDeleted
                )
                .id(evaluation.id)
            }
        }
    }
}
#endif
