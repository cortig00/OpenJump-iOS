#if os(iOS)
import SwiftUI
import OpenJumpCore

/// Samozino FVP guided flow, tabbed results dashboard, charts, history and detail.
/// Pure math engine lives in `OpenJumpCore/Fvp`; this file collects inputs in
/// the user's preferred units, explains metrics clearly, records/reuses jumps,
/// renders interactive results and persists through `SQLiteStore.saveFvpAssessment`.

private enum FvpParse {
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
        guard let value = Double(normalized), value.isFinite else { return nil }
        return value
    }

    static func format(_ value: Double, locale: Locale, decimals: Int) -> String {
        value.formatted(.number.precision(.fractionLength(decimals)).locale(locale))
    }
}

private struct FvpAttemptEdit: Identifiable {
    let id = UUID()
    var heightText = ""
    var flightTimeText = ""
    var sourceFpsText = ""
    var method: FvpMeasureMethod = .manual
    var valid = true
    var exclusionReason = ""
    var sourceMeasurementID: UUID?
    var reusedAt: Date?
}

private struct FvpConditionEdit: Identifiable {
    let id = UUID()
    var loadText = ""
    var pushOffText = ""
    var attempts: [FvpAttemptEdit] = [FvpAttemptEdit()]
}

private struct FvpCalculationInput: Equatable {
    let series: FvpSeriesInput
    let bodyMassSource: FvpBodyMassSource
    let ownerID: UUID?
}

private struct FvpComputed {
    let sessionKey: String
    let input: FvpCalculationInput
    let result: FvpEvaluationResult
}

private enum FvpStep: Int, CaseIterable, Identifiable {
    case setup = 0
    case loads = 1
    case results = 2
    var id: Int { rawValue }
}

enum FvpResultTab: Int, Hashable, CaseIterable {
    case summary = 0
    case charts = 1
    case loads = 2
}

// MARK: - Guided FVP Flow

struct FvpFlowView: View {
    @ObservedObject var state: AppState
    var onClose: (() -> Void)? = nil
    var isPushed: Bool = false
    var openTeam: (() -> Void)? = nil

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var step: FvpStep = .setup
    @State private var resultTab: FvpResultTab = .summary
    @State private var protocolKey: FvpProtocol = .sj
    @State private var bodyMassText = ""
    @State private var useProfileMass = true
    @State private var pushOffMode: FvpPushOffMode = .common
    @State private var commonPushOffText = "40"
    @State private var pushOffEditedByUser = false
    @State private var recalledPushOffDate: Date?
    @State private var priorFvpCount = 0
    @State private var legLengthText = ""
    @State private var crouchHipText = ""
    @State private var showHpoDiagram = false
    @State private var showHpoCalculator = false
    @State private var showAdvancedSetup = false
    @State private var pushOffMeasuredFromCalc = false
    @State private var confirmOverwritePreset = false
    @State private var confirmDiscard = false
    @State private var confirmDeleteSaved = false
    @State private var conditions: [FvpConditionEdit] = [FvpConditionEdit(), FvpConditionEdit()]
    @State private var computed: FvpComputed?
    @State private var computeFailed = false
    @State private var saveError: String?
    @State private var savedAssessment: SavedFvpAssessment?
    @State private var savedSessionKey: String?
    @State private var saving = false
    @State private var reuseTarget: Int?
    @State private var recordTarget: Int?
    @State private var reusableJumps: [FvpReusableJump] = []
    @State private var loadingReusable = false
    @State private var showAthletePicker = false
    @State private var draftBinding = DraftAthleteBinding()
    @State private var pendingAthleteSwitch: (currentOwnerID: UUID, incomingOwnerID: UUID?)?
    @State private var showAthleteSwitchAlert = false
    @State private var showGuide = false
    @State private var showShareSheet = false
    @State private var showReport = false
    @State private var showTrends = false
    @State private var csvShareFile: ResultCSVFile?
    @State private var csvTempURL: URL?
    @State private var activeMassUnit: MassUnit = .kilograms
    @State private var activeLengthUnit: ShortLengthUnit = .cm
    @FocusState private var isFieldFocused: Bool

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var units: UnitProfile { state.preferences.units }
    private var massUnitLabel: String { units.mass == .pounds ? "lb" : "kg" }
    private var lengthUnitLabel: String { units.shortLength == .inches ? "in" : "cm" }
    private var isPounds: Bool { units.mass == .pounds }
    private var isInches: Bool { units.shortLength == .inches }

    private var activeAthlete: Athlete? {
        let id: UUID?
        if savedAssessment == nil, hasUnsavedDraft, let pinned = draftBinding.pinnedOwnerID {
            id = pinned
        } else {
            id = state.preferences.resolvedActiveAthleteID(in: state.athletes)
        }
        guard let id else { return nil }
        return state.athletes.first(where: { $0.id == id && $0.archivedAt == nil })
    }

    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    private func displayMass(_ kg: Double) -> Double {
        MeasurementPresentation.mass(kg, as: units.mass)
    }

    private func canonicalMassKg(_ value: Double) -> Double {
        MeasurementPresentation.kilograms(value, from: units.mass)
    }

    private func displayLength(_ cm: Double) -> Double {
        MeasurementPresentation.shortLength(cm, as: units.shortLength)
    }

    private func canonicalLengthCm(_ value: Double) -> Double {
        MeasurementPresentation.centimeters(value, from: units.shortLength)
    }

    private var hasUnsavedDraft: Bool {
        guard savedAssessment == nil else { return false }
        return pushOffEditedByUser || conditions.contains { cond in
            !cond.loadText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !cond.pushOffText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || cond.attempts.contains { att in
                    !att.heightText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || !att.flightTimeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || att.sourceMeasurementID != nil
                }
        }
    }

    var body: some View {
        if isPushed {
            flowContent
        } else {
            NavigationStack {
                flowContent
                    .openJumpEnsureTabBarVisible()
            }
        }
    }

    private var flowContent: some View {
        let input = calculationInput()
        let eligibility = fvpCheckSeries(input.series)
        let hasValidResults = computed.map { $0.input == input } ?? false

        return VStack(spacing: 0) {
            stepperBar(hasResults: hasValidResults)
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.vertical, OpenJumpSpacing.sm)
                .background(theme.background)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.outlineVariant.opacity(0.3)).frame(height: 0.5)
                }

            if step == .results && hasValidResults {
                OpenJumpUnderlineTabBar(
                    tabs: [
                        (tab: FvpResultTab.summary, title: text("fvp.tab.summary"), accessibilityID: "fvp.tab.summary"),
                        (tab: FvpResultTab.charts, title: text("fvp.tab.charts"), accessibilityID: "fvp.tab.charts"),
                        (tab: FvpResultTab.loads, title: text("fvp.tab.loads"), accessibilityID: "fvp.tab.loads"),
                    ],
                    selection: $resultTab
                )
            }

            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    switch step {
                    case .setup:
                        setupStep(input: input)
                    case .loads:
                        loadsStep(input: input, eligibility: eligibility)
                    case .results:
                        resultsStep(input: input, eligibility: eligibility)
                    }
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.vertical, OpenJumpSpacing.md)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
                .foregroundStyle(theme.onSurface)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(theme.background.ignoresSafeArea())
        .openJumpModuleHeader(
            title: text("fvp.shortTitle"),
            language: language,
            showBackButton: !isPushed || hasUnsavedDraft,
            backIdentifier: "fvp.close",
            onBack: requestClose,
            showAthleteChip: !(step == .results && hasValidResults && computed != nil),
            athlete: activeAthlete,
            athleteChipIdentifier: "fvp.athleteChip",
            onSelectAthlete: { showAthletePicker = true }
        )
        .navigationBarBackButtonHidden(isPushed && hasUnsavedDraft)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isFieldFocused {
                bottomActionBar(input: input, eligibility: eligibility, hasValidResults: hasValidResults)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(text("common.done")) {
                    isFieldFocused = false
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
            if step == .results, hasValidResults, computed != nil {
                ResultToolbarActions(
                    language: language,
                    shareIdentifier: "fvp.share",
                    onShare: { showShareSheet = true },
                    menuIdentifier: "fvp.moreActions",
                    exportIdentifier: "fvp.exportCSV",
                    helpIdentifier: "fvp.guideButton",
                    deleteIdentifier: "fvp.delete",
                    onExportCSV: savedAssessment.map { saved in { exportCSV(for: saved) } },
                    onExportReport: savedAssessment != nil ? { showReport = true } : nil,
                    onUnderstandMetrics: { showGuide = true },
                    onDelete: savedAssessment != nil ? { confirmDeleteSaved = true } : nil
                )
            }
        }
        .onAppear {
            syncInitialUnitsAndAthlete()
            draftBinding.bindIfNeeded(ownerID: activeAthlete?.id, hasUnsavedData: hasUnsavedDraft)
        }
        .task(id: activeAthlete?.id) {
            await loadAthleteFvpContext()
        }
        .onChange(of: hasUnsavedDraft) { hasDraft in
            if hasDraft && draftBinding.pinnedOwnerID == nil {
                draftBinding.bindIfNeeded(
                    ownerID: state.preferences.resolvedActiveAthleteID(in: state.athletes),
                    hasUnsavedData: true
                )
            }
        }
        .onChange(of: state.preferences.selectedAthleteID) { _ in
            let incoming = state.preferences.resolvedActiveAthleteID(in: state.athletes)
            if savedAssessment != nil {
                draftBinding.clearBinding(newOwnerID: incoming)
                resetDraftForNewAthlete()
                return
            }
            switch draftBinding.switchDecision(incomingOwnerID: incoming, hasUnsavedData: hasUnsavedDraft) {
            case .allowDirectly:
                draftBinding.clearBinding(newOwnerID: incoming)
                resetDraftForNewAthlete()
            case .requiresConfirmation(let currentOwnerID, let incomingOwnerID):
                pendingAthleteSwitch = (currentOwnerID: currentOwnerID, incomingOwnerID: incomingOwnerID)
                showAthleteSwitchAlert = true
            }
        }
        .alert(
            fvpAthleteSwitchTitle,
            isPresented: $showAthleteSwitchAlert,
            presenting: pendingAthleteSwitch
        ) { pending in
            Button(fvpAthleteSwitchKeepTitle(for: pending.currentOwnerID), role: .cancel) {
                state.preferences.selectedAthleteID = pending.currentOwnerID
                pendingAthleteSwitch = nil
            }
            Button(fvpAthleteSwitchFreshTitle(for: pending.incomingOwnerID), role: .destructive) {
                draftBinding.clearBinding(newOwnerID: pending.incomingOwnerID)
                resetDraftForNewAthlete(clearManualValues: true)
                pendingAthleteSwitch = nil
            }
        } message: { _ in
            Text(text("draft.switchAthlete.message"))
        }
        .onChange(of: protocolKey) { _ in
            stripReusedAttempts()
            reusableJumps = []
            computed = nil
            savedAssessment = nil
            savedSessionKey = nil
        }
        .onChange(of: pushOffMode) { newMode in
            if newMode == .perCondition {
                for i in conditions.indices where conditions[i].pushOffText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    conditions[i].pushOffText = commonPushOffText
                }
            }
        }
        .onChange(of: state.preferences.units.mass) { newMass in
            convertMassFields(from: activeMassUnit, to: newMass)
            activeMassUnit = newMass
        }
        .onChange(of: state.preferences.units.shortLength) { newLength in
            convertLengthFields(from: activeLengthUnit, to: newLength)
            activeLengthUnit = newLength
        }
        .sheet(isPresented: $showAthletePicker) {
            AthleteQuickPickerSheet(state: state, onOpenTeam: openTeam)
        }
        .sheet(isPresented: $showGuide) {
            FvpGuideSheet(language: language)
        }
        .sheet(isPresented: $showReport) {
            if let savedAssessment {
                SessionReportSheet(state: state, request: .fvp(savedAssessment))
            }
        }
        .sheet(isPresented: $showShareSheet) {
            if let computed {
                FvpShareSheet(
                    profile: computed.result.profile,
                    points: computed.result.points,
                    bodyMassKg: computed.input.series.bodyMassKg,
                    fvpProtocol: computed.input.series.fvpProtocol,
                    pushOffM: computed.result.points.isEmpty
                        ? computed.input.series.commonPushOffM
                        : computed.result.points.reduce(0.0) { $0 + $1.pushOffM } / Double(computed.result.points.count),
                    date: savedAssessment?.recordedAt ?? Date(),
                    athleteName: activeAthlete?.name,
                    language: language,
                    locale: locale,
                    colorblindMode: state.preferences.colorblindMode
                )
            }
        }
        .sheet(item: $csvShareFile, onDismiss: { cleanupCSV() }) { file in
            ShareActivityView(items: [file.url])
        }
        .sheet(isPresented: $showTrends) {
            FvpTrendsView(
                state: state,
                initialOwnerID: activeAthlete?.id,
                initialProtocol: protocolKey,
                isPushed: false
            )
        }
        .sheet(item: Binding(
            get: { reuseTarget.map { TargetIndex(index: $0) } },
            set: { reuseTarget = $0?.index }
        )) { target in
            reuseSheet(targetIndex: target.index)
        }
        .fullScreenCover(item: Binding(
            get: { recordTarget.map { TargetIndex(index: $0) } },
            set: { recordTarget = $0?.index }
        )) { target in
            JumpHomeView(
                state: state,
                openProfiles: {},
                openHistory: {},
                onClose: { recordTarget = nil },
                initialProtocol: protocolKey == .sj ? .sj : .cmj,
                onSavedMeasurement: { saved, fps in
                    applyRecordedJump(saved, fps: fps, to: target.index)
                    recordTarget = nil
                }
            )
        }
        .alert(
            text("fvp.preset.confirmTitle"),
            isPresented: $confirmOverwritePreset
        ) {
            Button(text("fvp.preset.confirmAction"), role: .destructive) {
                performApplySuggestedLoads(bodyMassKg: input.series.bodyMassKg)
            }
            Button(text("common.cancel"), role: .cancel) {}
        } message: {
            Text(text("fvp.preset.confirmBody"))
        }
        .alert(
            text("fvp.discard.title"),
            isPresented: $confirmDiscard
        ) {
            Button(text("fvp.discard.action"), role: .destructive) {
                if let onClose { onClose() } else { dismiss() }
            }
            Button(text("common.cancel"), role: .cancel) {}
        }
        .alert(
            text("fvp.delete"),
            isPresented: $confirmDeleteSaved
        ) {
            Button(text("fvp.delete"), role: .destructive) {
                Task { await deleteSaved() }
            }
            Button(text("common.cancel"), role: .cancel) {}
        }
    }

    private struct TargetIndex: Identifiable {
        let index: Int
        var id: Int { index }
    }

    // MARK: - Stepper

    private func stepperBar(hasResults: Bool) -> some View {
        HStack(spacing: OpenJumpSpacing.sm) {
            stepChip(.setup, number: "1", title: text("fvp.step.setup"), enabled: true)
            stepChip(.loads, number: "2", title: text("fvp.step.loads"), enabled: true)
            stepChip(.results, number: "3", title: text("fvp.step.results"), enabled: hasResults)
        }
    }

    private func stepChip(_ target: FvpStep, number: String, title: String, enabled: Bool) -> some View {
        let isActive = step == target
        let isDone = target.rawValue < step.rawValue
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) { step = target }
        } label: {
            HStack(spacing: 5) {
                Text(verbatim: isDone ? "✓" : number)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(isActive ? theme.onPrimary : (isDone ? theme.primary : theme.onSurfaceVariant))
                    .frame(width: 18, height: 18)
                    .background(
                        isActive ? theme.primary : (isDone ? theme.primary.opacity(0.16) : theme.surfaceContainerHigh),
                        in: Circle()
                    )
                Text(title)
                    .font(.caption.weight(isActive ? .bold : .semibold))
                    .foregroundStyle(isActive ? theme.onSurface : theme.onSurfaceVariant)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(
                isActive ? theme.surfaceContainerLow : Color.clear,
                in: RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
                    .stroke(isActive ? theme.primary.opacity(0.4) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityIdentifier("fvp.step.\(target.rawValue)")
    }

    // MARK: - Pinned Bottom Action Bar

    @ViewBuilder
    private func bottomActionBar(
        input: FvpCalculationInput,
        eligibility: FvpEligibility,
        hasValidResults: Bool
    ) -> some View {
        OpenJumpBottomBar {
            if computeFailed && step != .results {
                Text(text("fvp.computeFailed"))
                    .font(.footnote)
                    .foregroundStyle(theme.error)
                    .accessibilityIdentifier("fvp.computeFailed")
            }
            if let saveError, step == .results {
                Text(verbatim: saveError)
                    .font(.footnote)
                    .foregroundStyle(theme.error)
            }

            switch step {
            case .setup:
                let commonHpoOk = pushOffMode == .perCondition || isCommonHpoValid()
                OpenJumpPrimaryButton(
                    title: text("fvp.step.continueToLoads"),
                    systemImage: "arrow.right",
                    disabled: input.series.bodyMassKg <= 0 || !commonHpoOk
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) { step = .loads }
                }
                .accessibilityIdentifier("fvp.continueToLoads")

            case .loads:
                HStack(spacing: OpenJumpSpacing.sm) {
                    OpenJumpSecondaryButton(
                        title: text("common.back"),
                        systemImage: "chevron.left"
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) { step = .setup }
                    }
                    .frame(maxWidth: 132)

                    OpenJumpPrimaryButton(
                        title: text("fvp.compute"),
                        systemImage: "function",
                        disabled: !eligibility.canCompute || saving
                    ) {
                        compute(input)
                    }
                    .accessibilityIdentifier("fvp.compute")
                }

            case .results:
                if let computed, hasValidResults {
                    let isAlreadySaved = (savedSessionKey == computed.sessionKey && savedAssessment != nil)
                    HStack(spacing: OpenJumpSpacing.sm) {
                        OpenJumpSecondaryButton(
                            title: text("fvp.editLoads"),
                            systemImage: "slider.horizontal.3"
                        ) {
                            withAnimation(.easeInOut(duration: 0.2)) { step = .loads }
                        }
                        .frame(maxWidth: 152)

                        if isAlreadySaved {
                            OpenJumpPrimaryButton(
                                title: text("common.done"),
                                systemImage: "checkmark"
                            ) {
                                if let onClose { onClose() } else { dismiss() }
                            }
                            .accessibilityIdentifier("fvp.done")
                        } else {
                            OpenJumpPrimaryButton(
                                title: fvpSaveButtonTitle,
                                systemImage: "square.and.arrow.down",
                                disabled: saving || activeAthlete == nil
                            ) {
                                Task { await save(computed) }
                            }
                            .accessibilityIdentifier("fvp.save")
                        }
                    }
                } else {
                    OpenJumpPrimaryButton(
                        title: text("fvp.step.backToLoads"),
                        systemImage: "chevron.left"
                    ) {
                        step = .loads
                    }
                }
            }
        }
    }

    // MARK: - Step 1: Setup

    private func setupStep(input: FvpCalculationInput) -> some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
            // Protocol cards (SJ vs CMJ)
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    Text(text("fvp.protocol"))
                        .font(.headline.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { showGuide = true } label: {
                        Label(text("jumps.cta.guide"), systemImage: "questionmark.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(text("fvp.guide.title"))
                    .accessibilityIdentifier("fvp.guideButton")
                }

                HStack(spacing: OpenJumpSpacing.sm) {
                    protocolCard(.sj, subtitle: text("fvp.protocol.sj.desc"))
                    protocolCard(.cmj, subtitle: text("fvp.protocol.cmj.desc"))
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("fvp.protocol")
            }

            // Body mass card
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    Text(text("fvp.bodyMass"))
                        .font(.headline.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    if let athlete = activeAthlete, let weight = athlete.weightKg {
                        Toggle(text("fvp.bodyMassFromProfile"), isOn: $useProfileMass)
                            .accessibilityIdentifier("fvp.bodyMassFromProfile")
                        Text(verbatim: athlete.name)
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                        professionalMassField(weight: weight)
                    } else {
                        FvpTonalField(
                            title: text("fvp.bodyMass"),
                            text: $bodyMassText,
                            unit: massUnitLabel,
                            id: "fvp.bodyMass",
                            isFocused: $isFieldFocused
                        )
                    }
                }
            }

            // Push-off distance (h_po) card (compact by default; diagram & calculator expandable)
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(text("fvp.pushOffCm"))
                                .font(.headline.weight(.bold))
                                .accessibilityAddTraits(.isHeader)
                            if let recalledPushOffDate {
                                Text(String(
                                    format: text("fvp.hpo.recalled"),
                                    recalledPushOffDate.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
                                ))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(theme.primary)
                            }
                        }
                        Spacer()
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { showHpoDiagram.toggle() }
                        } label: {
                            Image(systemName: showHpoDiagram ? "chevron.up" : "figure.stand")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.primary)
                                .frame(width: 34, height: 34)
                                .background(theme.primary.opacity(0.12), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(text(showHpoDiagram ? "fvp.hpo.hideDiagram" : "fvp.hpo.showDiagram"))
                    }

                    if showHpoDiagram {
                        FvpPushOffDiagram(language: language)
                    }

                    if pushOffMode == .common {
                        FvpTonalField(
                            title: nil,
                            text: Binding(
                                get: { commonPushOffText },
                                set: {
                                    commonPushOffText = $0
                                    pushOffEditedByUser = true
                                    pushOffMeasuredFromCalc = false
                                    recalledPushOffDate = nil
                                }
                            ),
                            unit: lengthUnitLabel,
                            id: "fvp.pushOffCm",
                            isFocused: $isFieldFocused
                        )
                        if !isCommonHpoValid() {
                            Text(text("fvp.setup.invalidHpo"))
                                .font(.caption)
                                .foregroundStyle(theme.error)
                        }
                    }

                    Text(text("fvp.pushOffHint"))
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)

                    // Collapsible inline h_po calculator: L_leg - h_crouch
                    DisclosureGroup(isExpanded: $showHpoCalculator) {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                            HStack(spacing: OpenJumpSpacing.sm) {
                                FvpTonalField(
                                    title: text("fvp.hpo.legLength"),
                                    text: $legLengthText,
                                    unit: lengthUnitLabel,
                                    id: "fvp.hpo.legLength",
                                    isFocused: $isFieldFocused
                                )
                                FvpTonalField(
                                    title: text("fvp.hpo.crouchHeight"),
                                    text: $crouchHipText,
                                    unit: lengthUnitLabel,
                                    id: "fvp.hpo.crouchHeight",
                                    isFocused: $isFieldFocused
                                )
                            }
                            if let leg = FvpParse.double(legLengthText, locale: locale),
                               let crouch = FvpParse.double(crouchHipText, locale: locale) {
                                let hpoDisp = leg - crouch
                                let hpoCm = canonicalLengthCm(hpoDisp)
                                let valid = hpoCm > FvpDomain.minPushOffM * 100 && hpoCm <= FvpDomain.maxPushOffM * 100
                                HStack {
                                    Text(verbatim: "h_po = \(FvpParse.format(hpoDisp, locale: locale, decimals: 1)) \(lengthUnitLabel)")
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(valid ? theme.primary : theme.error)
                                    Spacer()
                                    if valid {
                                        Button {
                                            commonPushOffText = FvpParse.format(hpoDisp, locale: locale, decimals: 1)
                                            pushOffMode = .common
                                            pushOffEditedByUser = true
                                            pushOffMeasuredFromCalc = true
                                            recalledPushOffDate = nil
                                        } label: {
                                            Text(text("fvp.hpo.apply"))
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(theme.onPrimary)
                                                .padding(.horizontal, 12)
                                                .frame(minHeight: 32)
                                                .background(theme.primary, in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityIdentifier("fvp.hpo.apply")
                                    }
                                }
                            }
                        }
                        .padding(.top, OpenJumpSpacing.xs)
                    } label: {
                        Text(text("fvp.hpo.calcTitle"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primary)
                    }

                    DisclosureGroup(isExpanded: $showAdvancedSetup) {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                            Picker(text("fvp.pushOffMode"), selection: $pushOffMode) {
                                Text(text("fvp.pushOffMode.common")).tag(FvpPushOffMode.common)
                                Text(text("fvp.pushOffMode.perCondition")).tag(FvpPushOffMode.perCondition)
                            }
                            .pickerStyle(.segmented)
                            .accessibilityIdentifier("fvp.pushOffMode")
                            Text(text("fvp.pushOffMode.hint"))
                                .font(.caption2)
                                .foregroundStyle(theme.onSurfaceVariant)
                        }
                        .padding(.top, OpenJumpSpacing.xs)
                    } label: {
                        Text(text("fvp.advanced"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                }
            }

            // Longitudinal trends shortcut when athlete has prior F-V profiles
            if priorFvpCount > 0 {
                Button {
                    showTrends = true
                } label: {
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                        HStack(spacing: OpenJumpSpacing.md) {
                            OpenJumpIconBadge(systemImage: "chart.xyaxis.line", size: 40, iconSize: 18, emphasized: true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(text("fvp.trends.title"))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(theme.onSurface)
                                Text(String(format: text("fvp.trends.openSubtitle"), priorFvpCount))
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
                .accessibilityIdentifier("fvp.openTrends")
            }
        }
    }

    private func protocolCard(_ target: FvpProtocol, subtitle: String) -> some View {
        let selected = protocolKey == target
        return Button {
            protocolKey = target
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(text("protocol." + target.rawValue))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(selected ? theme.onPrimary : theme.onSurface)
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? theme.onPrimary : theme.onSurfaceVariant)
                        .accessibilityHidden(true)
                }
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(selected ? theme.onPrimary.opacity(0.9) : theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            .padding(OpenJumpSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .background(
                selected ? theme.primary : theme.surfaceContainerLow,
                in: RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
                    .stroke(selected ? Color.clear : theme.outlineVariant.opacity(0.45), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("fvp.protocol.\(target.rawValue)")
    }

    @ViewBuilder
    private func professionalMassField(weight: Double) -> some View {
        if useProfileMass {
            LabeledContent(text("fvp.bodyMass")) {
                Text(verbatim: "\(FvpParse.format(displayMass(weight), locale: locale, decimals: 1)) \(massUnitLabel)")
                    .font(.headline.monospacedDigit())
            }
            .accessibilityIdentifier("fvp.bodyMassProfileValue")
        } else {
            FvpTonalField(
                title: text("fvp.bodyMass"),
                text: $bodyMassText,
                unit: massUnitLabel,
                id: "fvp.bodyMass",
                isFocused: $isFieldFocused
            )
        }
    }

    // MARK: - Step 2: Loads & Attempts

    private func loadsStep(input: FvpCalculationInput, eligibility: FvpEligibility) -> some View {
        let validConditionsCount = input.series.conditions.filter { input.series.selectedValidAttempt($0) != nil && $0.addedLoadKg >= 0 }.count
        return VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
            // Readiness & progress card
            OpenJumpCard(surface: .container, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    HStack {
                        Text(String(
                            format: text("fvp.readiness.progress"),
                            validConditionsCount,
                            FvpDomain.recommendedMinConditions
                        ))
                        .font(.subheadline.weight(.bold))
                        Spacer()
                        Image(systemName: eligibility.canCompute ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(eligibility.canCompute ? theme.positive : theme.warning)
                            .accessibilityHidden(true)
                    }

                    ProgressView(value: min(1.0, Double(validConditionsCount) / Double(FvpDomain.recommendedMinConditions)))
                        .tint(eligibility.canCompute ? theme.primary : theme.warning)

                    if !eligibility.blocking.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(eligibility.blocking, id: \.rawValue) { problem in
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(theme.error)
                                        .padding(.top, 2)
                                    Text(text(fvpEligibilityProblemKey(problem)))
                                        .font(.caption)
                                        .foregroundStyle(theme.onSurface)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    } else if !eligibility.flags.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(eligibility.flags, id: \.rawValue) { flag in
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: "info.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(theme.warning)
                                        .padding(.top, 2)
                                    Text(text(fvpEligibilityFlagKey(flag)))
                                        .font(.caption)
                                        .foregroundStyle(theme.onSurfaceVariant)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    } else {
                        Text(text("fvp.readiness.ready"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.positive)
                    }

                    if input.series.bodyMassKg > 0 {
                        Button {
                            requestApplySuggestedLoads(bodyMassKg: input.series.bodyMassKg)
                        } label: {
                            Label(text("fvp.preset.apply"), systemImage: "wand.and.stars")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.primary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 34)
                                .background(theme.surface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("fvp.preset.apply")
                    }
                }
            }

            // Condition cards
            ForEach($conditions) { $condition in
                conditionCard(condition: $condition, input: input)
            }

            Button {
                conditions.append(FvpConditionEdit())
            } label: {
                Label(text("fvp.addCondition"), systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primary)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                            .stroke(theme.primary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("fvp.addCondition")
        }
    }

    private func conditionCard(condition: Binding<FvpConditionEdit>, input: FvpCalculationInput) -> some View {
        let conditionID = condition.wrappedValue.id
        let index = conditions.firstIndex(where: { $0.id == conditionID }) ?? 0
        let addedLoadDisplay = FvpParse.double(condition.wrappedValue.loadText, locale: locale)
        let addedLoadKg = addedLoadDisplay.map { canonicalMassKg($0) }
        let pctBW: Int? = (addedLoadKg != nil && input.series.bodyMassKg > 0)
            ? Int(((addedLoadKg! / input.series.bodyMassKg) * 100.0).rounded())
            : nil

        let previewPoint: FvpPointResult? = {
            guard input.series.bodyMassKg > 0,
                  let loadKg = addedLoadKg, loadKg >= 0 else { return nil }
            let pushOffM = pushOffMode == .common
                ? FvpParse.double(commonPushOffText, locale: locale).map { canonicalLengthCm($0) / 100.0 }
                : FvpParse.double(condition.wrappedValue.pushOffText, locale: locale).map { canonicalLengthCm($0) / 100.0 }
            guard let pushOffM else { return nil }
            let bestHeightCm = condition.wrappedValue.attempts
                .filter(\.valid)
                .compactMap { FvpParse.double($0.heightText, locale: locale) }
                .map { canonicalLengthCm($0) }
                .filter { $0 > 0 }
                .max()
            guard let bestHeightCm else { return nil }
            return try? fvpJumpPoint(massKg: input.series.bodyMassKg + loadKg, heightM: bestHeightCm / 100.0, pushOffM: pushOffM)
        }()

        let stepDisplay: Double = isPounds ? 5.0 : 2.5

        return OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                HStack {
                    Text(verbatim: "\(text("fvp.condition.label")) #\(index + 1)")
                        .font(.headline.weight(.bold))
                    if let pctBW {
                        Text(verbatim: String(format: text("fvp.load.pctBw"), pctBW))
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(theme.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(theme.primary.opacity(0.12), in: Capsule())
                    }
                    Spacer()
                    if conditions.count > 2 {
                        Button(role: .destructive) {
                            conditions.removeAll { $0.id == conditionID }
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(theme.error)
                                .frame(minWidth: 36, minHeight: 36)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(text("fvp.removeCondition"))
                        .accessibilityIdentifier("fvp.removeCondition.\(index)")
                    }
                }

                // Tonal load input with − / + steppers matching EncoderSetupView
                VStack(alignment: .leading, spacing: 4) {
                    Text(text("fvp.loadKg"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.onSurfaceVariant)
                    HStack(spacing: OpenJumpSpacing.sm) {
                        Button {
                            stepLoad(at: index, by: -stepDisplay)
                        } label: {
                            Image(systemName: "minus")
                                .font(.subheadline.bold())
                                .frame(width: 40, height: 40)
                                .background(theme.surfaceContainerHigh, in: Circle())
                                .foregroundStyle(theme.onSurface)
                        }
                        .buttonStyle(.plain)

                        HStack(spacing: 4) {
                            TextField(
                                "",
                                text: condition.loadText,
                                prompt: Text("0").foregroundColor(theme.onSurfaceVariant)
                            )
                                .multilineTextAlignment(.center)
                                .keyboardType(.decimalPad)
                                .focused($isFieldFocused)
                                .font(.title3.bold().monospacedDigit())
                                .foregroundStyle(theme.onSurface)
                                .tint(theme.primary)
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .accessibilityLabel(text("fvp.loadKg"))
                                .accessibilityIdentifier("fvp.load.\(index)")
                            Text(massUnitLabel)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.onSurfaceVariant)
                        }
                        .padding(.horizontal, OpenJumpSpacing.sm)
                        .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(theme.outlineVariant.opacity(0.55), lineWidth: 1)
                        )

                        Button {
                            stepLoad(at: index, by: stepDisplay)
                        } label: {
                            Image(systemName: "plus")
                                .font(.subheadline.bold())
                                .frame(width: 40, height: 40)
                                .background(theme.surfaceContainerHigh, in: Circle())
                                .foregroundStyle(theme.onSurface)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if pushOffMode == .perCondition {
                    FvpTonalField(
                        title: text("fvp.pushOffCm"),
                        text: condition.pushOffText,
                        unit: lengthUnitLabel,
                        id: "fvp.pushOff.\(index)",
                        isFocused: $isFieldFocused
                    )
                }

                // Per-card inline validation hint
                let cardHint: String? = {
                    guard let loadKg = addedLoadKg, loadKg >= 0 else {
                        return text("fvp.card.needLoad")
                    }
                    let dupCount = conditions.compactMap { FvpParse.double($0.loadText, locale: locale).map(canonicalMassKg) }
                        .filter { abs($0 - loadKg) < 0.001 }.count
                    if dupCount > 1 { return text("fvp.card.duplicateLoad") }
                    let hasValidHeight = condition.wrappedValue.attempts.contains { att in
                        att.valid && (FvpParse.double(att.heightText, locale: locale).map {
                            let cm = canonicalLengthCm($0)
                            return cm > 0 && cm <= FvpDomain.maxJumpHeightM * 100
                        } ?? false)
                    }
                    if !hasValidHeight { return text("fvp.card.needHeight") }
                    return nil
                }()
                if let cardHint {
                    Text(cardHint)
                        .font(.caption)
                        .foregroundStyle(theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Live Samozino point preview chips (F, V, P)
                if let pt = previewPoint {
                    HStack(spacing: OpenJumpSpacing.sm) {
                        previewChip(label: "F", value: "\(FvpParse.format(pt.forceN, locale: locale, decimals: 0)) N")
                        previewChip(label: "V", value: "\(FvpParse.format(pt.velocityMps, locale: locale, decimals: 2)) m/s")
                        previewChip(label: "P", value: "\(FvpParse.format(pt.powerW, locale: locale, decimals: 0)) W")
                    }
                }

                ForEach(condition.attempts) { $attempt in
                    let attemptID = attempt.id
                    FvpAttemptEditorRows(
                        attempt: $attempt,
                        language: language,
                        locale: locale,
                        units: units,
                        isFocused: $isFieldFocused,
                        onRemove: condition.wrappedValue.attempts.count > 1 ? {
                            if let idx = conditions.firstIndex(where: { $0.id == conditionID }) {
                                conditions[idx].attempts.removeAll { $0.id == attemptID }
                            }
                        } : nil
                    )
                }

                // Secondary tonal action capsules (only "Calculate profile" in bottom bar is solid primary)
                HStack(spacing: OpenJumpSpacing.sm) {
                    if activeAthlete != nil {
                        Button {
                            if let idx = conditions.firstIndex(where: { $0.id == conditionID }) {
                                recordTarget = idx
                            }
                        } label: {
                            Label(text("fvp.recordJump"), systemImage: "video.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 38)
                                .background(theme.primary.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("fvp.recordJump.\(index)")
                    }

                    Button {
                        if let idx = conditions.firstIndex(where: { $0.id == conditionID }) {
                            reuseTarget = idx
                            Task { await loadReusable() }
                        }
                    } label: {
                        Label(text("fvp.reuseJump"), systemImage: "clock.arrow.circlepath")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 38)
                            .background(theme.surfaceContainerHigh, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("fvp.reuseJump.\(index)")

                    Spacer(minLength: 0)

                    Button {
                        if let idx = conditions.firstIndex(where: { $0.id == conditionID }) {
                            conditions[idx].attempts.append(FvpAttemptEdit())
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(theme.primary)
                            .frame(width: 38, height: 38)
                            .background(theme.surfaceContainerHigh, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(text("fvp.addAttempt"))
                    .accessibilityIdentifier("fvp.addAttempt.\(index)")
                }
            }
        }
    }

    private func stepLoad(at index: Int, by delta: Double) {
        guard conditions.indices.contains(index) else { return }
        let current = FvpParse.double(conditions[index].loadText, locale: locale) ?? 0
        let next = max(0, current + delta)
        let isWhole = abs(next - next.rounded()) < 0.05
        conditions[index].loadText = FvpParse.format(next, locale: locale, decimals: isWhole ? 0 : 1)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func previewChip(label: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: label)
                .font(.caption2.weight(.bold))
                .foregroundStyle(theme.primary)
            Text(verbatim: value)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(theme.onSurface)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(theme.surfaceContainer, in: Capsule())
    }

    // MARK: - Step 3: Results

    @ViewBuilder
    private func resultsStep(input: FvpCalculationInput, eligibility: FvpEligibility) -> some View {
        if let computed, computed.input == input {
            if savedAssessment != nil {
                HStack(spacing: OpenJumpSpacing.sm) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(theme.positive)
                    Text(text("fvp.saved"))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(theme.onSurface)
                }
                .padding(OpenJumpSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.positive.opacity(0.10), in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                .accessibilityIdentifier("fvp.saved")
            }

            FvpResultsDashboard(
                profile: computed.result.profile,
                points: computed.result.points,
                bodyMassKg: input.series.bodyMassKg,
                eligibility: eligibility,
                language: language,
                locale: locale,
                units: units,
                selectedTab: resultTab
            )
        } else {
            OpenJumpEmptyState(
                title: text("fvp.results.stale"),
                systemImage: "function"
            )
        }
    }

    // MARK: - Actions & Computation

    private func syncInitialUnitsAndAthlete() {
        activeMassUnit = units.mass
        activeLengthUnit = units.shortLength
        if bodyMassText.isEmpty, let weight = activeAthlete?.weightKg {
            bodyMassText = FvpParse.format(displayMass(weight), locale: locale, decimals: 1)
        }
        if !pushOffEditedByUser && isInches && commonPushOffText == "40" {
            commonPushOffText = FvpParse.format(displayLength(40), locale: locale, decimals: 1)
        }
    }

    private func convertMassFields(from oldUnit: MassUnit, to newUnit: MassUnit) {
        guard oldUnit != newUnit else { return }
        if let val = FvpParse.double(bodyMassText, locale: locale) {
            let kg = MeasurementPresentation.kilograms(val, from: oldUnit)
            bodyMassText = FvpParse.format(MeasurementPresentation.mass(kg, as: newUnit), locale: locale, decimals: 1)
        }
        for i in conditions.indices {
            if let val = FvpParse.double(conditions[i].loadText, locale: locale) {
                let kg = MeasurementPresentation.kilograms(val, from: oldUnit)
                let next = MeasurementPresentation.mass(kg, as: newUnit)
                let whole = abs(next - next.rounded()) < 0.05
                conditions[i].loadText = FvpParse.format(next, locale: locale, decimals: whole ? 0 : 1)
            }
        }
    }

    private func convertLengthFields(from oldUnit: ShortLengthUnit, to newUnit: ShortLengthUnit) {
        guard oldUnit != newUnit else { return }
        func convert(_ s: String) -> String {
            guard let val = FvpParse.double(s, locale: locale) else { return s }
            let cm = MeasurementPresentation.centimeters(val, from: oldUnit)
            return FvpParse.format(MeasurementPresentation.shortLength(cm, as: newUnit), locale: locale, decimals: 1)
        }
        commonPushOffText = convert(commonPushOffText)
        legLengthText = convert(legLengthText)
        crouchHipText = convert(crouchHipText)
        for i in conditions.indices {
            conditions[i].pushOffText = convert(conditions[i].pushOffText)
            for j in conditions[i].attempts.indices {
                conditions[i].attempts[j].heightText = convert(conditions[i].attempts[j].heightText)
            }
        }
    }

    private func loadAthleteFvpContext() async {
        guard let athlete = activeAthlete, let store = state.store else {
            priorFvpCount = 0
            return
        }
        let history = (try? await store.fvpAssessments(ownerID: athlete.id, limit: 200)) ?? []
        guard !Task.isCancelled else { return }
        priorFvpCount = history.count
        if !pushOffEditedByUser, let latest = history.first {
            let hpoCm = latest.pushOffM * 100.0
            commonPushOffText = FvpParse.format(displayLength(hpoCm), locale: locale, decimals: 1)
            recalledPushOffDate = latest.recordedAt
        }
    }

    private func isCommonHpoValid() -> Bool {
        FvpParse.double(commonPushOffText, locale: locale)
            .map {
                let cm = canonicalLengthCm($0)
                return cm > FvpDomain.minPushOffM * 100 && cm <= FvpDomain.maxPushOffM * 100
            } ?? false
    }

    private func requestClose() {
        if hasUnsavedDraft {
            confirmDiscard = true
        } else {
            if let onClose { onClose() } else { dismiss() }
        }
    }

    private var fvpSaveButtonTitle: String {
        if state.preferences.experienceMode == .coach, let name = activeAthlete?.name, !name.isEmpty {
            return String(format: AppText.string("common.saveForAthlete", language: language), locale: locale, name)
        }
        return text("fvp.save")
    }

    private func fvpAthleteName(for id: UUID?) -> String {
        id.flatMap { targetID in state.athletes.first { $0.id == targetID }?.name }
            ?? AppText.string("history.unassigned", language: language)
    }

    private var fvpAthleteSwitchTitle: String {
        let name = fvpAthleteName(for: pendingAthleteSwitch?.currentOwnerID)
        return String(format: AppText.string("draft.switchAthlete.title", language: language), locale: locale, name)
    }

    private func fvpAthleteSwitchKeepTitle(for id: UUID) -> String {
        String(format: AppText.string("draft.switchAthlete.keep", language: language), locale: locale, fvpAthleteName(for: id))
    }

    private func fvpAthleteSwitchFreshTitle(for id: UUID?) -> String {
        String(format: AppText.string("draft.switchAthlete.startFresh", language: language), locale: locale, fvpAthleteName(for: id))
    }

    private func resetDraftForNewAthlete(clearManualValues: Bool = false) {
        if let weight = activeAthlete?.weightKg {
            bodyMassText = FvpParse.format(displayMass(weight), locale: locale, decimals: 1)
        } else {
            bodyMassText = ""
        }
        pushOffEditedByUser = false
        recalledPushOffDate = nil
        if clearManualValues {
            for i in conditions.indices {
                conditions[i].pushOffText = ""
                conditions[i].attempts = [FvpAttemptEdit()]
            }
            if step == .results { step = .loads }
        } else {
            stripReusedAttempts()
        }
        reusableJumps = []
        computed = nil
        savedAssessment = nil
        savedSessionKey = nil
    }

    private func stripReusedAttempts() {
        for i in conditions.indices {
            let kept = conditions[i].attempts.filter { $0.sourceMeasurementID == nil }
            conditions[i].attempts = kept.isEmpty ? [FvpAttemptEdit()] : kept
        }
    }

    private func requestApplySuggestedLoads(bodyMassKg: Double) {
        let hasUserData = conditions.contains { cond in
            cond.attempts.contains { att in
                !att.heightText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !att.flightTimeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || att.sourceMeasurementID != nil
            }
        }
        if hasUserData {
            confirmOverwritePreset = true
        } else {
            performApplySuggestedLoads(bodyMassKg: bodyMassKg)
        }
    }

    private func performApplySuggestedLoads(bodyMassKg: Double) {
        let percentages = [0.0, 0.20, 0.40, 0.60]
        conditions = percentages.map { pct in
            let kg = (bodyMassKg * pct / 5.0).rounded() * 5.0
            let disp = displayMass(max(0, kg))
            var edit = FvpConditionEdit()
            edit.loadText = FvpParse.format(disp, locale: locale, decimals: 0)
            return edit
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func currentBodyMass() -> (Double, FvpBodyMassSource) {
        if useProfileMass, let weight = activeAthlete?.weightKg {
            return (weight, .profile)
        }
        let disp = FvpParse.double(bodyMassText, locale: locale) ?? 0
        return (canonicalMassKg(disp), .manual)
    }

    private func calculationInput() -> FvpCalculationInput {
        let (massKg, source) = currentBodyMass()
        let commonPushOffM = FvpParse.double(commonPushOffText, locale: locale).map { canonicalLengthCm($0) / 100.0 }
        let drafts = conditions.enumerated().map { index, edit -> FvpConditionDraft in
            let loadKg = FvpParse.double(edit.loadText, locale: locale).map { canonicalMassKg($0) } ?? -1.0
            let key = loadKg >= 0
                ? "load-\(FvpParse.format(loadKg, locale: Locale(identifier: "en_US_POSIX"), decimals: 2))kg"
                : "condition-\(index)"
            let nonBlankAttempts = edit.attempts.filter { att in
                !att.heightText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !att.flightTimeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !att.sourceFpsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || att.sourceMeasurementID != nil
                    || !att.valid
            }
            let effectiveEdits = nonBlankAttempts.isEmpty ? edit.attempts : nonBlankAttempts
            let attempts = effectiveEdits.map { attempt -> FvpAttemptDraft in
                let heightM = FvpParse.double(attempt.heightText, locale: locale).map { canonicalLengthCm($0) / 100.0 } ?? 0
                return FvpAttemptDraft(
                    heightM: heightM,
                    method: attempt.method,
                    sourceFps: FvpParse.double(attempt.sourceFpsText, locale: locale),
                    flightTimeS: FvpParse.double(attempt.flightTimeText, locale: locale),
                    sourceMeasurementID: attempt.sourceMeasurementID,
                    valid: attempt.valid,
                    exclusionReason: attempt.valid ? nil : (attempt.exclusionReason.isEmpty ? nil : attempt.exclusionReason)
                )
            }
            return FvpConditionDraft(
                conditionKey: key, addedLoadKg: loadKg,
                pushOffM: FvpParse.double(edit.pushOffText, locale: locale).map { canonicalLengthCm($0) / 100.0 },
                attempts: attempts
            )
        }
        let series = FvpSeriesInput(
            fvpProtocol: protocolKey, bodyMassKg: massKg, pushOffMode: pushOffMode,
            commonPushOffM: commonPushOffM, conditions: drafts
        )
        return FvpCalculationInput(series: series, bodyMassSource: source, ownerID: activeAthlete?.id)
    }

    private func compute(_ input: FvpCalculationInput) {
        computeFailed = false
        saveError = nil
        let series = input.series
        let minFps = inputsMinFps(series)
        guard let inputs = series.selectedConditionInputs(),
              let points = try? inputs.map({ try $0.toPoint() }),
              let result = try? fvpEvaluate(
                evaluationID: "fvp-draft", fvpProtocol: series.fvpProtocol,
                bodyMassKg: series.bodyMassKg, points: points, sourceFps: minFps
              ) else {
            computeFailed = true
            computed = nil
            return
        }
        computed = FvpComputed(sessionKey: "fvp-\(UUID().uuidString)", input: input, result: result)
        savedAssessment = nil
        savedSessionKey = nil
        resultTab = .summary
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.easeInOut(duration: 0.24)) { step = .results }
    }

    private func inputsMinFps(_ series: FvpSeriesInput) -> Double? {
        let fpsValues = series.conditions.flatMap(\.attempts)
            .filter(\.valid)
            .compactMap(\.sourceFps)
            .filter { $0.isFinite && $0 > 0 }
        return fpsValues.min()
    }

    private func save(_ computed: FvpComputed) async {
        guard !saving, savedSessionKey != computed.sessionKey,
              computed.input == calculationInput(),
              let ownerID = computed.input.ownerID, let store = state.store else { return }
        saving = true
        saveError = nil
        defer { saving = false }
        do {
            let measuredCrouchCm = pushOffMeasuredFromCalc ? FvpParse.double(crouchHipText, locale: locale).map(canonicalLengthCm) : nil
            let measuredExtendedCm = pushOffMeasuredFromCalc ? FvpParse.double(legLengthText, locale: locale).map(canonicalLengthCm) : nil
            let assessment = try SavedFvpAssessment.make(
                sessionKey: computed.sessionKey, ownerID: ownerID,
                series: computed.input.series, result: computed.result,
                bodyMassSource: computed.input.bodyMassSource,
                pushOffSource: pushOffMeasuredFromCalc ? .measured : .manual,
                pushOffCrouchCm: measuredCrouchCm,
                pushOffExtendedCm: measuredExtendedCm,
                sourceFps: inputsMinFps(computed.input.series)
            )
            let persisted = try await store.saveFvpAssessment(assessment)
            savedAssessment = persisted
            savedSessionKey = computed.sessionKey
            priorFvpCount += 1
            state.historyDidCommit()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            saveError = text("fvp.computeFailed")
        }
    }

    private func deleteSaved() async {
        guard let savedAssessment, let store = state.store else { return }
        do {
            try await store.deleteFvpAssessment(id: savedAssessment.id)
            state.historyDidCommit()
            self.savedAssessment = nil
            self.savedSessionKey = nil
            self.computed = nil
            step = .loads
            await loadAthleteFvpContext()
        } catch {
            saveError = displayError(error, language: language)
        }
    }

    private func exportCSV(for assessment: SavedFvpAssessment) {
        let csv = FvpResultCsvExport.write(assessment: assessment, athleteName: activeAthlete?.name)
        guard let file = ResultCSVWriter.write(csv, filePrefix: "openjump-fvp") else { return }
        cleanupCSV()
        csvTempURL = file.url
        csvShareFile = file
    }

    private func cleanupCSV() {
        if let url = csvTempURL { try? FileManager.default.removeItem(at: url) }
        csvTempURL = nil
    }

    // MARK: - Direct Record & Reuse

    private func applyRecordedJump(_ saved: SavedMeasurement, fps: Double?, to index: Int) {
        guard let ownerID = saved.ownerID ?? activeAthlete?.id,
              let reusable = FvpReuseEligibility.eligible([saved], ownerID: ownerID, fvpProtocol: protocolKey).first else {
            return
        }
        let enriched = FvpReusableJump(
            measurement: reusable.measurement,
            heightM: reusable.heightM,
            flightTimeS: reusable.flightTimeS,
            sourceFps: fps
        )
        applyReuse(enriched, to: index)
    }

    private func loadReusable() async {
        guard let athlete = activeAthlete, let store = state.store else { return }
        loadingReusable = true
        defer { loadingReusable = false }
        let items = (try? await store.history(ownerID: athlete.id, limit: 200).items) ?? []
        let eligible = FvpReuseEligibility.eligible(items, ownerID: athlete.id, fvpProtocol: protocolKey)
        var enriched: [FvpReusableJump] = []
        enriched.reserveCapacity(eligible.count)
        for jump in eligible {
            var fps: Double? = jump.sourceFps
            if fps == nil, let temporal = try? await store.temporalAnalysis(measurementID: jump.measurement.id) {
                let deltas: [Int64] = temporal.events.flatMap { ev -> [Int64] in
                    var list: [Int64] = []
                    if let prev = ev.previousPtsUs, ev.ptsUs > prev { list.append(ev.ptsUs - prev) }
                    if let next = ev.nextPtsUs, next > ev.ptsUs { list.append(next - ev.ptsUs) }
                    return list
                }.sorted()
                if !deltas.isEmpty {
                    let median = deltas[deltas.count / 2]
                    if median > 0 {
                        fps = (1_000_000.0 / Double(median)).rounded()
                    }
                }
            }
            enriched.append(FvpReusableJump(
                measurement: jump.measurement,
                heightM: jump.heightM,
                flightTimeS: jump.flightTimeS,
                sourceFps: fps
            ))
        }
        reusableJumps = enriched.sorted {
            if $0.measurement.recordedAt != $1.measurement.recordedAt {
                return $0.measurement.recordedAt > $1.measurement.recordedAt
            }
            return $0.measurement.id.uuidString > $1.measurement.id.uuidString
        }
    }

    private func reuseSheet(targetIndex: Int) -> some View {
        NavigationStack {
            Group {
                if loadingReusable {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if reusableJumps.isEmpty {
                    OpenJumpEmptyState(
                        title: text("fvp.reuseEmpty"),
                        systemImage: "figure.run"
                    )
                } else {
                    List {
                        ForEach(reusableJumps, id: \.measurement.id) { jump in
                            Button {
                                applyReuse(jump, to: targetIndex)
                            } label: {
                                HStack(spacing: OpenJumpSpacing.md) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(verbatim: formattedShortLength(jump.heightM * 100, unit: units.shortLength, locale: locale).combined)
                                                .font(.headline.bold())
                                                .monospacedDigit()
                                            Text(text("protocol." + jump.measurement.protocolKey.rawValue))
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(theme.primary)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(theme.primary.opacity(0.12), in: Capsule())
                                        }
                                        Text(jump.measurement.recordedAt.formatted(
                                            Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)
                                        ))
                                        .font(.caption)
                                        .foregroundStyle(theme.onSurfaceVariant)
                                    }
                                    Spacer()
                                    if let flight = jump.flightTimeS {
                                        Text(verbatim: "\(FvpParse.format(flight, locale: locale, decimals: 3)) s")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(theme.onSurfaceVariant)
                                    }
                                    if let fps = jump.sourceFps {
                                        let q = fvpTimingQuality(sourceFps: fps)
                                        Text(verbatim: "\(Int(fps.rounded())) fps")
                                            .font(.caption2.weight(.bold).monospacedDigit())
                                            .foregroundStyle(q == .allow ? theme.positive : (q == .conditional ? theme.warning : theme.error))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 3)
                                            .background((q == .allow ? theme.positive : (q == .conditional ? theme.warning : theme.error)).opacity(0.14), in: Capsule())
                                    }
                                }
                                .frame(minHeight: 48)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("fvp.reuse.\(jump.measurement.id.uuidString)")
                        }
                    }
                }
            }
            .navigationTitle(text("fvp.reuseTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.close")) { reuseTarget = nil }
                }
            }
        }
    }

    private func applyReuse(_ jump: FvpReusableJump, to index: Int) {
        guard conditions.indices.contains(index) else { return }
        var attempt = FvpAttemptEdit()
        attempt.heightText = formattedShortLength(jump.heightM * 100, unit: units.shortLength, locale: locale).valueString
        if let flight = jump.flightTimeS {
            attempt.flightTimeText = FvpParse.format(flight, locale: locale, decimals: 3)
            attempt.method = .flightTimeVideo
        } else {
            attempt.method = .manual
        }
        if let fps = jump.sourceFps, fps > 0 {
            attempt.sourceFpsText = FvpParse.format(fps, locale: locale, decimals: 0)
        }
        attempt.sourceMeasurementID = jump.measurement.id
        attempt.reusedAt = Date()
        if let emptyIndex = conditions[index].attempts.firstIndex(where: {
            $0.heightText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && $0.flightTimeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && $0.sourceMeasurementID == nil
        }) {
            conditions[index].attempts[emptyIndex] = attempt
        } else {
            conditions[index].attempts.append(attempt)
        }
        reuseTarget = nil
    }
}

// MARK: - Tonal Form Fields & Attempt Editor

private struct FvpTonalField: View {
    let title: String?
    @Binding var text: String
    let unit: String?
    let id: String
    var isFocused: FocusState<Bool>.Binding
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 4) {
                TextField(title ?? "", text: $text, prompt: Text("—").foregroundColor(theme.onSurfaceVariant))
                    .keyboardType(.decimalPad)
                    .focused(isFocused)
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(theme.onSurface)
                    .tint(theme.primary)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .accessibilityLabel(title ?? id)
                    .accessibilityIdentifier(id)
                if let unit {
                    Text(verbatim: unit)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.onSurfaceVariant)
                }
            }
            .padding(.horizontal, OpenJumpSpacing.md)
            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

private struct FvpAttemptEditorRows: View {
    @Binding var attempt: FvpAttemptEdit
    let language: AppLanguage
    let locale: Locale
    let units: UnitProfile
    var isFocused: FocusState<Bool>.Binding
    var onRemove: (() -> Void)? = nil
    @State private var showAdvanced = false
    @State private var heightAutoDerived = false
    @Environment(\.openJumpTheme) private var theme

    private var lengthUnitLabel: String { units.shortLength == .inches ? "in" : "cm" }

    var body: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            HStack(alignment: .bottom, spacing: OpenJumpSpacing.sm) {
                FvpTonalField(
                    title: AppText.string("fvp.heightCm", language: language),
                    text: Binding(
                        get: { attempt.heightText },
                        set: {
                            attempt.heightText = $0
                            heightAutoDerived = false
                        }
                    ),
                    unit: lengthUnitLabel,
                    id: "fvp.attempt.height",
                    isFocused: isFocused
                )
                if let onRemove {
                    Button(role: .destructive, action: onRemove) {
                        Image(systemName: "trash")
                            .frame(minWidth: 40, minHeight: 42)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(AppText.string("fvp.removeAttempt", language: language))
                    .accessibilityIdentifier("fvp.attempt.remove")
                }
            }

            if attempt.sourceMeasurementID != nil {
                Label(AppText.string("fvp.attempt.fromHistory", language: language), systemImage: "checkmark.seal.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.primary)
            }

            DisclosureGroup(isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    HStack(spacing: OpenJumpSpacing.sm) {
                        FvpTonalField(
                            title: AppText.string("fvp.flightTimeS", language: language),
                            text: $attempt.flightTimeText,
                            unit: "s",
                            id: "fvp.attempt.flight",
                            isFocused: isFocused
                        )
                        FvpTonalField(
                            title: AppText.string("fvp.sourceFps", language: language),
                            text: $attempt.sourceFpsText,
                            unit: "fps",
                            id: "fvp.attempt.fps",
                            isFocused: isFocused
                        )
                    }
                    .onChange(of: attempt.flightTimeText) { newText in
                        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard heightAutoDerived || attempt.heightText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        if trimmed.isEmpty, heightAutoDerived {
                            attempt.heightText = ""
                            heightAutoDerived = false
                            return
                        }
                        guard let t = FvpParse.double(trimmed, locale: locale),
                              t > 0, t < 1.5 else { return }
                        let hCm = (FvpDomain.gravity * t * t / 8.0) * 100.0
                        let hDisp = MeasurementPresentation.shortLength(hCm, as: units.shortLength)
                        attempt.heightText = FvpParse.format(hDisp, locale: locale, decimals: 1)
                        heightAutoDerived = true
                    }
                    Picker(AppText.string("fvp.method", language: language), selection: $attempt.method) {
                        Text(AppText.string("fvp.method.flightTimeVideo", language: language)).tag(FvpMeasureMethod.flightTimeVideo)
                        Text(AppText.string("fvp.method.manual", language: language)).tag(FvpMeasureMethod.manual)
                        Text(AppText.string("fvp.method.imported", language: language)).tag(FvpMeasureMethod.imported)
                    }
                    .pickerStyle(.menu)
                    .frame(minHeight: 40)
                    Toggle(AppText.string("fvp.valid", language: language), isOn: $attempt.valid)
                        .frame(minHeight: 40)
                    if !attempt.valid {
                        TextField(
                            "",
                            text: $attempt.exclusionReason,
                            prompt: Text(AppText.string("fvp.exclusionReason", language: language))
                                .foregroundColor(theme.onSurfaceVariant)
                        )
                            .foregroundStyle(theme.onSurface)
                            .tint(theme.primary)
                            .padding(OpenJumpSpacing.sm)
                            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(theme.outlineVariant.opacity(0.65), lineWidth: 1)
                            )
                            .frame(minHeight: 40)
                            .accessibilityIdentifier("fvp.attempt.exclusion")
                    }
                }
                .padding(.top, OpenJumpSpacing.xs)
            } label: {
                Text(AppText.string("fvp.attempt.details", language: language))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.onSurfaceVariant)
            }
        }
        .padding(OpenJumpSpacing.sm)
        .background(theme.surfaceContainer.opacity(0.6), in: RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous))
    }
}

// MARK: - Results Dashboard (Shared by Flow & Detail, Tab-Aware)

struct FvpResultsDashboard: View {
    let profile: FvpProfileResult
    let points: [FvpConditionPoint]
    let bodyMassKg: Double
    let eligibility: FvpEligibility
    let language: AppLanguage
    let locale: Locale
    var units: UnitProfile = .metric
    /// When provided, renders only the selected tab section so the parent can
    /// pin `OpenJumpUnderlineTabBar` right under the navigation bar.
    var selectedTab: FvpResultTab? = nil
    var metadataCard: AnyView? = nil

    @State private var expandedMetricID: String?
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor

    private func text(_ key: String) -> String { AppText.string(key, language: language) }
    private var showSummary: Bool { selectedTab == nil || selectedTab == .summary }
    private var showCharts: Bool { selectedTab == nil || selectedTab == .charts }
    private var showLoads: Bool { selectedTab == nil || selectedTab == .loads }

    var body: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
            if showSummary {
                summarySection
            }
            if showCharts {
                chartsSection
            }
            if showLoads {
                if let metadataCard { metadataCard }
                loadsSection
            }
        }
    }

    private var summarySection: some View {
        let interp = FvpInterpretation.evaluate(profile: profile)
        let interpTint = interp.tint(in: theme)
        let qualityInput = eligibility.qualityInput(
            r2Finite: profile.r2 != nil,
            warningNames: Set(profile.warnings.map(\.rawValue))
        )
        let quality = fvpQualityState(qualityInput)

        return VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
            // 1. Coaching verdict + Imbalance gauge
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.xl) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                    HStack(spacing: OpenJumpSpacing.sm) {
                        Image(systemName: interp.zone == .balanced ? "checkmark.seal.fill" : "target")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(interpTint)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(text(interp.titleKey))
                                .font(.headline.weight(.bold))
                                .foregroundStyle(theme.onSurface)
                            Text(text("fvp.quality.\(quality.rawValue.lowercased())"))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(quality == .profile ? theme.positive : theme.warning)
                                .accessibilityIdentifier("fvp.quality")
                        }
                        Spacer()
                    }

                    if let imb = profile.fvImbalancePercent, imb.isFinite {
                        FvpImbalanceGauge(imbalancePercent: imb, language: language, locale: locale)
                    }

                    Text(text(interp.summaryKey))
                        .font(.subheadline)
                        .foregroundStyle(theme.onSurface)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(text("fvp.interp.focusLabel"))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(interpTint)
                        Text(text(interp.prescriptionKey))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(OpenJumpSpacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(interpTint.opacity(0.09), in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                }
            }

            // 2. Interactive 2x2 KPI Grid
            let columns = [
                GridItem(.flexible(), spacing: OpenJumpSpacing.sm),
                GridItem(.flexible(), spacing: OpenJumpSpacing.sm),
            ]
            let kpiExplanations: [String: (title: String, body: String)] = [
                "fvp.f0": ("F₀", text("fvp.explain.f0")),
                "fvp.v0": ("V₀", text("fvp.explain.v0")),
                "fvp.pmax": ("Pmax", text("fvp.explain.pmax")),
                "fvp.r2": ("R²", text("fvp.explain.r2")),
            ]
            LazyVGrid(columns: columns, spacing: OpenJumpSpacing.sm) {
                interactiveKpiCard(
                    id: "fvp.f0",
                    label: "F₀",
                    value: formattedMetricParts(value: profile.f0N, unit: "N", locale: locale).combined,
                    secondary: profile.f0RelNPerKg.map { "\(FvpParse.format($0, locale: locale, decimals: 1)) N/kg" }
                )
                interactiveKpiCard(
                    id: "fvp.v0",
                    label: "V₀",
                    value: profile.v0Mps.map { formattedMetricParts(value: $0, unit: "m/s", locale: locale).combined } ?? "—",
                    secondary: " "
                )
                interactiveKpiCard(
                    id: "fvp.pmax",
                    label: "Pmax",
                    value: profile.pmaxW.map { formattedMetricParts(value: $0, unit: "W", locale: locale).combined } ?? "—",
                    secondary: profile.pmaxRelWPerKg.map { "\(FvpParse.format($0, locale: locale, decimals: 1)) W/kg" }
                )
                interactiveKpiCard(
                    id: "fvp.r2",
                    label: "R²",
                    value: profile.r2.map { FvpParse.format($0, locale: locale, decimals: 3) } ?? "—",
                    secondary: "\(profile.n) \(text("history.unit.loads"))"
                )
            }
            if let selectedID = expandedMetricID, let info = kpiExplanations[selectedID] {
                OpenJumpCard(surface: .container, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: info.title)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(theme.primary)
                        Text(info.body)
                            .font(.caption)
                            .foregroundStyle(theme.onSurface)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            // 3. Slope Comparison Card
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    Text(text("fvp.slope.title"))
                        .font(.headline.weight(.bold))
                    slopeRow(
                        label: text("fvp.sfv"),
                        value: formattedMetricParts(value: profile.sfvNsPerM, unit: "N·s/m", locale: locale).combined,
                        id: "fvp.sfv"
                    )
                    if let opt = profile.sfvOptNsPerM {
                        slopeRow(
                            label: text("fvp.sfvOpt"),
                            value: formattedMetricParts(value: opt, unit: "N·s/m", locale: locale).combined,
                            id: "fvp.sfvOpt"
                        )
                    }
                    if let imb = profile.fvImbalancePercent {
                        slopeRow(
                            label: text("fvp.imbalance"),
                            value: "\(imb >= 0 ? "+" : "")\(FvpParse.format(imb, locale: locale, decimals: 1)) %",
                            id: "fvp.imbalance"
                        )
                    }
                    Text(text("fvp.explain.sfv"))
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // 4. Actionable Warnings
            if !profile.warnings.isEmpty {
                OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                        Label(text("fvp.warnings"), systemImage: "exclamationmark.triangle.fill")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(theme.warning)
                        ForEach(profile.warnings, id: \.rawValue) { warning in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(text(fvpWarningKey(warning)))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.onSurface)
                                    .accessibilityIdentifier("fvp.warning.\(warning.rawValue)")
                                Text(text(fvpWarningActionKey(warning)))
                                    .font(.caption2)
                                    .foregroundStyle(theme.onSurfaceVariant)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(OpenJumpSpacing.sm)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(theme.warning.opacity(0.09), in: RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous))
                        }
                    }
                }
            }
        }
    }

    private var chartsSection: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    Text(text("fvp.chartFV"))
                        .font(.headline.weight(.bold))
                    FvpChartFV(
                        points: points,
                        profile: profile,
                        bodyMassKg: bodyMassKg,
                        accent: accentColor,
                        dataBlue: theme.dataBlue,
                        language: language,
                        locale: locale,
                        units: units
                    )
                    .accessibilityIdentifier("fvp.chartFV")
                    .accessibilityLabel(text("fvp.chartFV"))
                }
            }

            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    Text(text("fvp.chartPV"))
                        .font(.headline.weight(.bold))
                    FvpChartPV(
                        points: points,
                        profile: profile,
                        bodyMassKg: bodyMassKg,
                        accent: accentColor,
                        dataBlue: theme.dataBlue,
                        language: language,
                        locale: locale,
                        units: units
                    )
                    .accessibilityIdentifier("fvp.chartPV")
                    .accessibilityLabel(text("fvp.chartPV"))
                }
            }
        }
    }

    @ViewBuilder
    private var loadsSection: some View {
        if !points.isEmpty {
            let sortedPts = points.sorted(by: { $0.totalMassKg < $1.totalMassKg })
            let massLabel = units.mass == .pounds ? "lb" : "kg"
            let lenLabel = units.shortLength == .inches ? "in" : "cm"
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.lg) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    Text(text("fvp.table.title"))
                        .font(.headline.weight(.bold))
                    HStack(spacing: 4) {
                        Text(verbatim: "\(text("fvp.table.col.load")) (\(massLabel))")
                            .frame(width: 68, alignment: .leading)
                        Text(text("fvp.table.col.height"))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(text("fvp.table.col.force"))
                            .frame(width: 50, alignment: .trailing)
                        Text(text("fvp.table.col.velocity"))
                            .frame(width: 52, alignment: .trailing)
                        Text(text("fvp.table.col.power"))
                            .frame(width: 56, alignment: .trailing)
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(theme.onSurfaceVariant)
                    Divider().overlay(theme.outlineVariant.opacity(0.5))

                    ForEach(Array(sortedPts.enumerated()), id: \.element.conditionID) { idx, pt in
                        let addedKg = max(0, pt.totalMassKg - bodyMassKg)
                        let addedDisp = MeasurementPresentation.mass(addedKg, as: units.mass)
                        let isWhole = abs(addedDisp - addedDisp.rounded()) < 0.05
                        let heightDisp = MeasurementPresentation.shortLength(pt.heightM * 100, as: units.shortLength)
                        HStack(spacing: 4) {
                            Text(verbatim: "+\(FvpParse.format(addedDisp, locale: locale, decimals: isWhole ? 0 : 1))")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .frame(width: 68, alignment: .leading)
                            Text(verbatim: "\(FvpParse.format(heightDisp, locale: locale, decimals: 1)) \(lenLabel)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(theme.onSurfaceVariant)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(verbatim: "\(FvpParse.format(pt.forceN, locale: locale, decimals: 0))")
                                .font(.caption.monospacedDigit())
                                .frame(width: 50, alignment: .trailing)
                            Text(verbatim: "\(FvpParse.format(pt.velocityMps, locale: locale, decimals: 2))")
                                .font(.caption.monospacedDigit())
                                .frame(width: 52, alignment: .trailing)
                            Text(verbatim: "\(FvpParse.format(pt.powerW, locale: locale, decimals: 0)) W")
                                .font(.caption.monospacedDigit())
                                .frame(width: 56, alignment: .trailing)
                        }
                        if idx + 1 < sortedPts.count {
                            Divider().overlay(theme.outlineVariant.opacity(0.3))
                        }
                    }
                }
            }
        }
    }

    private func interactiveKpiCard(
        id: String,
        label: String,
        value: String,
        secondary: String?
    ) -> some View {
        let isExpanded = expandedMetricID == id
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                expandedMetricID = isExpanded ? nil : id
            }
        } label: {
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(verbatim: label)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(theme.primary)
                        Spacer()
                        Image(systemName: isExpanded ? "info.circle.fill" : "info.circle")
                            .font(.caption2)
                            .foregroundStyle(isExpanded ? theme.primary : theme.onSurfaceVariant)
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: value)
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(theme.onSurface)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(verbatim: secondary ?? " ")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(theme.onSurfaceVariant)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
            }
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
                    .stroke(isExpanded ? theme.primary.opacity(0.6) : Color.clear, lineWidth: 1.2)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func slopeRow(label: String, value: String, id: String) -> some View {
        HStack {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(theme.onSurfaceVariant)
            Spacer()
            Text(verbatim: value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(theme.onSurface)
        }
        .accessibilityIdentifier(id)
    }
}

/// Legacy Form wrapper retained for compatibility with any caller expecting a Form section.
struct FvpResultsSection: View {
    let profile: FvpProfileResult
    let points: [FvpConditionPoint]
    let bodyMassKg: Double
    let eligibility: FvpEligibility
    let language: AppLanguage
    let locale: Locale

    var body: some View {
        Section {
            FvpResultsDashboard(
                profile: profile,
                points: points,
                bodyMassKg: bodyMassKg,
                eligibility: eligibility,
                language: language,
                locale: locale
            )
        }
    }
}

func fvpWarningKey(_ warning: FvpWarning) -> String {
    switch warning {
    case .fewPoints: return "fvp.warning.fewPoints"
    case .narrowVelocityRange: return "fvp.warning.narrowVelocityRange"
    case .lowR2: return "fvp.warning.lowR2"
    case .nonPhysical: return "fvp.warning.nonPhysical"
    case .highExtrapolation: return "fvp.warning.highExtrapolation"
    case .fps30Blocked: return "fvp.warning.fps30Blocked"
    }
}

// MARK: - History & Detail

struct FvpHistoryListView: View {
    @ObservedObject var state: AppState
    let fixedOwnerID: UUID?
    @State private var assessments: [SavedFvpAssessment] = []
    @State private var selectedOwnerID: UUID?
    @State private var detail: SavedFvpAssessment?
    @State private var loading = true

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
                .accessibilityIdentifier("fvp.historyOwner")
                .padding(.horizontal, 16)
            }
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if assessments.isEmpty {
                OpenJumpEmptyState(title: AppText.string("fvp.emptyHistory", language: language), systemImage: "function")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(assessments) { assessment in
                        Button { detail = assessment } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(assessment.recordedAt.formatted(
                                    Date.FormatStyle(date: .abbreviated, time: .shortened)
                                        .locale(state.preferences.effectiveLocale)
                                ))
                                .font(.headline)
                                Text(verbatim: summaryText(assessment))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 48)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("fvp.row.\(assessment.id.uuidString)")
                    }
                }
                .listStyle(.plain)
            }
        }
        .task(id: state.historyRevision) { await load() }
        .onChange(of: selectedOwnerID) { _ in Task { await load() } }
        .fvpDestination($detail, state: state) {
            Task { await load() }
        }
    }

    private func summaryText(_ a: SavedFvpAssessment) -> String {
        let locale = state.preferences.effectiveLocale
        var parts = ["\(AppText.string("protocol." + a.fvpProtocol.rawValue, language: language)) · F0 \(formattedMetricParts(value: a.f0N, unit: "N", locale: locale).combined)"]
        if let pmax = a.pmaxW {
            parts.append("Pmax \(formattedMetricParts(value: pmax, unit: "W", locale: locale).combined)")
        }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        guard let store = state.store else { return }
        loading = true
        assessments = (try? await store.fvpAssessments(
            ownerID: fixedOwnerID ?? selectedOwnerID, limit: 200
        )) ?? []
        loading = false
    }
}

struct FvpDetailView: View {
    @ObservedObject var state: AppState
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    let assessment: SavedFvpAssessment
    var isPushed: Bool = false
    let onDeleted: () -> Void

    @State private var selectedTab: FvpResultTab = .summary
    @State private var confirmDelete = false
    @State private var showReport = false
    @State private var showGuide = false
    @State private var showShareSheet = false
    @State private var showTrends = false
    @State private var csvShareFile: ResultCSVFile?
    @State private var csvTempURL: URL?

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var units: UnitProfile { state.preferences.units }

    private var reconstructed: (profile: FvpProfileResult, points: [FvpConditionPoint]) {
        fvpReconstructProfileAndPoints(for: assessment)
    }

    private var profile: FvpProfileResult { reconstructed.profile }
    private var points: [FvpConditionPoint] { reconstructed.points }

    private var eligibility: FvpEligibility {
        savedFvpEligibility(assessment)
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
        VStack(spacing: 0) {
            OpenJumpUnderlineTabBar(
                tabs: [
                    (tab: FvpResultTab.summary, title: AppText.string("fvp.tab.summary", language: language), accessibilityID: "fvp.detail.tab.summary"),
                    (tab: FvpResultTab.charts, title: AppText.string("fvp.tab.charts", language: language), accessibilityID: "fvp.detail.tab.charts"),
                    (tab: FvpResultTab.loads, title: AppText.string("fvp.tab.loads", language: language), accessibilityID: "fvp.detail.tab.loads"),
                ],
                selection: $selectedTab
            )

            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    FvpResultsDashboard(
                        profile: profile,
                        points: points,
                        bodyMassKg: assessment.bodyMassKg,
                        eligibility: eligibility,
                        language: language,
                        locale: locale,
                        units: units,
                        selectedTab: selectedTab,
                        metadataCard: AnyView(contextHeaderCard)
                    )

                    if selectedTab == .summary {
                        Button {
                            showTrends = true
                        } label: {
                            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                                HStack(spacing: OpenJumpSpacing.md) {
                                    OpenJumpIconBadge(systemImage: "chart.xyaxis.line", size: 38, iconSize: 17, emphasized: true)
                                    Text(AppText.string("fvp.trends.title", language: language))
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(theme.onSurface)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.bold())
                                        .foregroundStyle(theme.onSurfaceVariant)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("fvp.detail.openTrends")
                    }
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.vertical, OpenJumpSpacing.md)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
                .foregroundStyle(theme.onSurface)
            }
        }
        .background(theme.background.ignoresSafeArea())
        .openJumpNavigationBar(title: AppText.string("fvp.title", language: language))
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            if !isPushed {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                }
            }
            ResultToolbarActions(
                language: language,
                shareIdentifier: "fvp.detail.toolbarShare",
                onShare: { showShareSheet = true },
                menuIdentifier: "fvp.detail.moreActions",
                exportIdentifier: "fvp.detail.exportCSV",
                helpIdentifier: "fvp.detail.help",
                deleteIdentifier: "fvp.detail.delete",
                onExportCSV: { exportCSV() },
                onExportReport: { showReport = true },
                onUnderstandMetrics: { showGuide = true },
                onDelete: { confirmDelete = true }
            )
        }
        .alert(
            AppText.string("fvp.delete", language: language),
            isPresented: $confirmDelete
        ) {
            Button(AppText.string("fvp.delete", language: language), role: .destructive) {
                Task { await delete() }
            }
            Button(AppText.string("common.cancel", language: language), role: .cancel) {}
        }
        .sheet(isPresented: $showReport) {
            SessionReportSheet(state: state, request: .fvp(assessment))
        }
        .sheet(isPresented: $showShareSheet) {
            FvpShareSheet(
                assessment: assessment,
                athleteName: athleteName,
                language: language,
                locale: locale,
                colorblindMode: state.preferences.colorblindMode
            )
        }
        .sheet(isPresented: $showGuide) {
            FvpGuideSheet(language: language)
        }
        .sheet(item: $csvShareFile, onDismiss: { cleanupCSV() }) { file in
            ShareActivityView(items: [file.url])
        }
        .navigationDestination(isPresented: $showTrends) {
            FvpTrendsView(
                state: state,
                initialOwnerID: assessment.ownerID,
                initialProtocol: assessment.fvpProtocol,
                isPushed: true
            )
        }
    }

    private var contextHeaderCard: some View {
        let massDisp = MeasurementPresentation.mass(assessment.bodyMassKg, as: units.mass)
        let massUnit = units.mass == .pounds ? "lb" : "kg"
        let hpoDisp = MeasurementPresentation.shortLength(assessment.pushOffM * 100.0, as: units.shortLength)
        let lenUnit = units.shortLength == .inches ? "in" : "cm"
        let hpoExtra: String = {
            if let ext = assessment.pushOffExtendedCm, let crouch = assessment.pushOffCrouchCm {
                let extDisp = MeasurementPresentation.shortLength(ext, as: units.shortLength)
                let crouchDisp = MeasurementPresentation.shortLength(crouch, as: units.shortLength)
                return " (\(FvpParse.format(extDisp, locale: locale, decimals: 0)) − \(FvpParse.format(crouchDisp, locale: locale, decimals: 0)))"
            }
            return ""
        }()
        let fpsPart = assessment.sourceFps.map { " · \(Int($0.rounded())) fps" } ?? ""
        return OpenJumpCard(surface: .container, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    Text(AppText.string("protocol." + assessment.fvpProtocol.rawValue, language: language))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(theme.onPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(theme.primary, in: Capsule())
                    if let athleteName, !athleteName.isEmpty {
                        Text(verbatim: athleteName)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(theme.onSurface)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                Text(assessment.recordedAt.formatted(
                    Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)
                ))
                .font(.caption)
                .foregroundStyle(theme.onSurfaceVariant)
                Text(verbatim: "\(FvpParse.format(massDisp, locale: locale, decimals: 1)) \(massUnit) · h_po \(FvpParse.format(hpoDisp, locale: locale, decimals: 1)) \(lenUnit)\(hpoExtra)\(fpsPart)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.onSurfaceVariant)
            }
        }
    }

    private var athleteName: String? {
        guard let ownerID = assessment.ownerID else { return nil }
        return state.athletes.first(where: { $0.id == ownerID })?.name
    }

    private func exportCSV() {
        let csv = FvpResultCsvExport.write(assessment: assessment, athleteName: athleteName)
        guard let file = ResultCSVWriter.write(csv, filePrefix: "openjump-fvp") else { return }
        cleanupCSV()
        csvTempURL = file.url
        csvShareFile = file
    }

    private func cleanupCSV() {
        if let url = csvTempURL { try? FileManager.default.removeItem(at: url) }
        csvTempURL = nil
    }

    private func delete() async {
        guard let store = state.store else { return }
        do {
            try await store.deleteFvpAssessment(id: assessment.id)
            state.historyDidCommit()
            onDeleted()
            dismiss()
        } catch {
            // Keep view open if deletion failed.
        }
    }
}

extension View {
    /// Pushes `FvpDetailView` horizontally inside a `NavigationStack`
    /// matching `encoderDestination`.
    func fvpDestination(
        _ selection: Binding<SavedFvpAssessment?>,
        state: AppState,
        onDeleted: @escaping () -> Void = {}
    ) -> some View {
        navigationDestination(isPresented: Binding(
            get: { selection.wrappedValue != nil },
            set: { if !$0 { selection.wrappedValue = nil } }
        )) {
            if let assessment = selection.wrappedValue {
                FvpDetailView(
                    state: state,
                    assessment: assessment,
                    isPushed: true,
                    onDeleted: onDeleted
                )
                .id(assessment.id)
            }
        }
    }
}

#endif
