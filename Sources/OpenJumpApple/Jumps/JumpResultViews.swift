#if os(iOS)
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import OpenJumpCore

extension JumpHomeView {
    /// Hero result screen matching Android `24_demo_cmj_result`:
    /// underline tabs (`Resumen | Vídeo`), hero tonal ALTURA card, 2-column
    /// secondary metrics, metadata card, expandable sensitivity/method/notes,
    /// and pinned `Corregir | Guardar medición` bar.
    var resultScreen: some View {
        let protocolName = AppText.string(workflow.setup.protocolKey.titleKey, language: language)
        let shareAthlete = workflow.isDemo ? nil : activeAthletes.first { $0.id == workflow.activeOwnerID }
        let shareContent: ShareCardContent? = workflow.metrics.flatMap { metrics in
            ShareCardContent.make(
                metrics: metrics,
                protocolKey: workflow.setup.protocolKey,
                side: workflow.setup.protocolKey == .unilateral ? workflow.setup.side : nil,
                athleteName: shareAthlete?.name,
                date: workflow.presentationDraft?.recordedAt ?? Date(),
                estimates: shareAthlete.map {
                    JumpEstimates.calculate(
                        protocolKey: workflow.setup.protocolKey,
                        metrics: metrics,
                        athlete: AthleteAnthropometrics(athlete: $0)
                    )
                } ?? []
            )
        }
        return VStack(spacing: 0) {
            // Underline tabs: Resumen | Vídeo
            OpenJumpUnderlineTabBar(
                tabs: [
                    (tab: 0, title: AppText.string("jumps.result.tabSummary", language: language), accessibilityID: "jumps.result.summaryTab"),
                    (tab: 1, title: AppText.string("jumps.result.tabVideo", language: language), accessibilityID: "jumps.result.videoTab"),
                ],
                selection: $stageUI.resultTab
            )

            if stageUI.resultTab == 0 {
                ScrollView {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                        activeTestingBanner
                        if let recordError = state.testingRecordError {
                            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                                Label(recordError, systemImage: "exclamationmark.triangle.fill")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(theme.error)
                            }
                            .accessibilityIdentifier("jumps.result.testingRecordError")
                        }
                        if let metrics = workflow.metrics {
                            resultHeroContent(metrics: metrics, athlete: shareAthlete)
                        }

                        if workflow.videoArchiveFailed {
                            videoArchiveRecoveryCard
                        }

                        if workflow.savedMeasurement != nil {
                            if let outcome = state.lastTestingPostRecordOutcome {
                                testingOutcomeCard(outcome)
                            } else {
                                savedRoutes
                            }
                        }
                    }
                    .padding(.horizontal, OpenJumpSpacing.lg)
                    .padding(.vertical, OpenJumpSpacing.md)
                    .frame(maxWidth: horizontalSizeClass == .regular ? 880 : 680)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(theme.onSurface)
                }
            } else {
                resultVideoTab
            }
        }
        .background(theme.background.ignoresSafeArea())
        .openJumpNavigationBar(title: protocolName)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(workflow.isDemo ? AppText.string("home.demo.title", language: language) : protocolName)
                    .font(.headline)
                    .foregroundStyle(theme.onSurface)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
            }
            ResultToolbarActions(
                language: language,
                shareIdentifier: "jumps.result.share",
                onShare: shareContent == nil ? nil : { stageUI.shareRequest = VideoExportShareRequest(mode: .image) },
                menuIdentifier: "jumps.result.moreActions",
                exportIdentifier: "jumps.result.exportCSV",
                helpIdentifier: "jumps.result.help",
                deleteIdentifier: "jumps.result.delete",
                onExportCSV: workflow.metrics != nil ? { exportJumpCSV() } : nil,
                onExportReport: workflow.savedMeasurement == nil ? nil : { stageUI.showReport = true },
                onUnderstandMetrics: { stageUI.showMetricsHelp = true },
                onDelete: workflow.metrics != nil ? { stageUI.showDeleteResultConfirmation = true } : nil
            )
        }
        .sheet(item: $stageUI.shareRequest) { request in
            if let shareContent {
                JumpShareCardSheet(
                    content: shareContent,
                    language: language,
                    units: state.preferences.units,
                    locale: locale,
                    colorblindMode: state.preferences.colorblindMode,
                    videoContext: makeJumpVideoExportContext(),
                    initialMode: request.mode,
                    videoURL: workflow.manifest?.video.url,
                    events: workflow.events
                )
            }
        }
        .safeAreaInset(edge: .bottom) {
            resultPrimaryBar
        }
        .task(id: resultInsightsLoadKey) {
            await loadResultInsightsData()
        }
        .onChange(of: stageUI.resultTab) { tab in
            if tab == 0 {
                stageUI.pendingReviewSeekPtsUs = nil
            }
        }
        .sheet(isPresented: $stageUI.showReport) {
            if let saved = workflow.savedMeasurement {
                SessionReportSheet(state: state, request: .measurement(saved, notes: workflow.notes, videoURL: workflow.manifest?.video.url))
            }
        }
        .sheet(isPresented: $stageUI.showMetricsHelp) {
            JumpMetricsHelpSheet(language: language)
        }
        .sheet(item: $stageUI.csvShareFile, onDismiss: { cleanupJumpCSV() }) { file in
            ShareActivityView(items: [file.url])
        }
        .sheet(isPresented: $stageUI.showArchiveExportSheet) {
            if let url = workflow.video?.url {
                ShareActivityView(items: [url])
            }
        }
        .alert(
            AppText.string("common.deleteResult", language: language),
            isPresented: $stageUI.showDeleteResultConfirmation
        ) {
            Button(AppText.string("common.deleteResult", language: language), role: .destructive) {
                deleteCurrentJumpResult()
            }
            Button(AppText.string("common.cancel", language: language), role: .cancel) {}
        }
    }

    private var resultInsightsLoadKey: String {
        let vid = workflow.manifest?.video.url.absoluteString ?? ""
        let owner = workflow.activeOwnerID?.uuidString ?? ""
        let marks = workflow.events.map { "\($0.kind.rawValue):\($0.ptsUs)" }.joined(separator: ",")
        let dayBucket = Int(workflow.sessionDate.timeIntervalSince1970)
        return "\(vid)|\(owner)|\(workflow.setup.protocolKey.rawValue)|\(workflow.isDemo)|\(marks)|\(dayBucket)"
    }

    private func loadResultInsightsData() async {
        let videoURL = workflow.manifest?.video.url
        let events = workflow.events
        let ownerID = workflow.activeOwnerID
        let protocolKey = workflow.setup.protocolKey
        let isDemo = workflow.isDemo
        let store = state.store

        stageUI.resultKeyPhotos = []
        stageUI.resultHistory = []
        stageUI.resultHistoryLoaded = false
        stageUI.resultPriorBest = nil

        let recordedAt = workflow.presentationDraft?.recordedAt ?? workflow.sessionDate
        let currentID = workflow.savedMeasurement?.id
        let side = protocolKey == .unilateral ? workflow.setup.side : nil
        let dropHeightCm = workflow.presentationDraft?.dropHeightCm

        async let photosTask: [JumpKeyFramePhoto] = {
            guard let videoURL, !events.isEmpty else { return [] }
            let detached = Task.detached(priority: .userInitiated) {
                await JumpShareKeyPhotoLoader.loadEventPhotos(videoURL: videoURL, events: events)
            }
            return await withTaskCancellationHandler {
                await detached.value
            } onCancel: {
                detached.cancel()
            }
        }()

        async let historyTask: [SavedMeasurement]? = {
            guard !isDemo, let ownerID, let store else { return nil }
            return try? await store.history(
                ownerID: ownerID,
                protocolKey: protocolKey,
                limit: 40
            ).items
        }()

        async let priorBestTask: JumpPriorBest? = {
            guard !isDemo, let ownerID, let store else { return nil }
            do {
                let best = try await store.previousEligiblePrimaryBest(
                    ownerID: ownerID,
                    protocolKey: protocolKey,
                    side: side,
                    dropHeightCm: dropHeightCm,
                    beforeDate: recordedAt,
                    beforeID: currentID
                )
                return best.map(JumpPriorBest.value) ?? .noPriorRecord
            } catch {
                return nil
            }
        }()

        let photos = await photosTask
        guard !Task.isCancelled else { return }
        stageUI.resultKeyPhotos = photos

        let history = await historyTask
        guard !Task.isCancelled else { return }
        if let history {
            stageUI.resultHistory = history
            stageUI.resultHistoryLoaded = true
        }

        let priorBest = await priorBestTask
        guard !Task.isCancelled else { return }
        stageUI.resultPriorBest = priorBest
    }

    @ViewBuilder
    func resultHeroContent(metrics: [SavedMetric], athlete: Athlete?) -> some View {
        let sensitivity = workflow.presentationDraft.flatMap { JumpTemporalSensitivity.compute(draft: $0) }
        let insights = JumpResultInsights.make(
            protocolKey: workflow.setup.protocolKey,
            side: workflow.setup.protocolKey == .unilateral ? workflow.setup.side : nil,
            dropHeightCm: workflow.presentationDraft?.dropHeightCm,
            metrics: metrics,
            recordedAt: workflow.presentationDraft?.recordedAt ?? workflow.sessionDate,
            currentMeasurementID: workflow.savedMeasurement?.id,
            isDemo: workflow.isDemo,
            athleteHistory: stageUI.resultHistoryLoaded ? stageUI.resultHistory : nil,
            authoritativePriorBest: stageUI.resultPriorBest,
            sensitivity: sensitivity
        )

        JumpResultOverview(
            protocolKey: workflow.setup.protocolKey,
            metrics: metrics,
            athleteName: athlete?.name,
            date: workflow.presentationDraft?.recordedAt ?? workflow.sessionDate,
            sourceText: workflow.sourceNameKey.map { AppText.string($0, language: language) },
            fps: workflow.manifest?.detectedFps,
            language: language,
            units: state.preferences.units,
            locale: locale,
            events: workflow.events,
            primaryAccessibilityID: "jumps.result.primary",
            insights: insights,
            showHeightBreakdownInline: false,
            onReviewMarks: workflow.savedMeasurement == nil ? { reviewEventsFromResult() } : nil
        )

        if let timeline = JumpPhaseTimeline.make(
            protocolKey: workflow.setup.protocolKey,
            events: workflow.events
        ), timeline.isDisplayable {
            JumpPhaseTimelineView(
                timeline: timeline,
                language: language,
                locale: locale,
                accessibilityIdentifier: "jumps.result.timeline"
            )
        }

        if workflow.manifest?.temporalContinuity?.hasGaps == true {
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                Label(
                    AppText.string("jumps.video.gapsWarning", language: language),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.footnote)
                .foregroundStyle(theme.warning)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("jumps.video.gapsWarning")
            }
        }

        if !stageUI.resultKeyPhotos.isEmpty {
            JumpKeyFramesCard(
                photos: stageUI.resultKeyPhotos,
                language: language,
                locale: locale
            ) { mark in
                stageUI.pendingReviewSeekPtsUs = mark.ptsUs
                withAnimation(.easeInOut(duration: 0.16)) {
                    stageUI.resultTab = 1
                }
            }
        }

        JumpEstimatedPerformanceCard(
            metrics: metrics,
            protocolKey: workflow.setup.protocolKey,
            athlete: athlete,
            language: language,
            units: state.preferences.units,
            locale: locale
        )

        if let bilateral = insights?.bilateralDay {
            JumpBilateralCard(
                group: bilateral,
                language: language,
                units: state.preferences.units,
                locale: locale
            )
        }

        if let insights, insights.trendPoints.count >= 2 {
            JumpRecentTrendCard(
                insights: insights,
                language: language,
                units: state.preferences.units,
                locale: locale
            )
        }

        JumpTechnicalDetailCard(
            protocolKey: workflow.setup.protocolKey,
            metrics: metrics,
            events: workflow.events,
            sensitivity: sensitivity,
            language: language,
            units: state.preferences.units,
            locale: locale
        ) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                reviewContextCard
                timingDisclosure
            }
        }

        if !workflow.isDemo {
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                VStack(alignment: .leading, spacing: 4) {
                    DatePicker(
                        AppText.string("session.date.label", language: language),
                        selection: Binding(
                            get: { workflow.sessionDate },
                            set: { workflow.updateSessionDate($0) }
                        ),
                        in: ...Date(),
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .datePickerStyle(.compact)
                    .font(.subheadline.weight(.semibold))
                    .disabled(workflow.savedMeasurement != nil || workflow.isSaving)
                    .accessibilityIdentifier("jumps.result.sessionDate")
                    if workflow.sessionDateFromVideo && workflow.savedMeasurement == nil {
                        Text(AppText.string("session.date.suggestedFromVideo", language: language))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                }
            }
        }

        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            DisclosureGroup(isExpanded: $stageUI.showNotesEditor) {
                TextField(
                    "",
                    text: Binding(
                        get: { workflow.notes },
                        set: { workflow.updateResultNotes($0) }
                    ),
                    prompt: Text(AppText.string("jumps.results.notes", language: language))
                        .foregroundColor(theme.onSurfaceVariant),
                    axis: .vertical
                )
                .lineLimit(2...4)
                .textFieldStyle(.plain)
                .foregroundStyle(theme.onSurface)
                .tint(theme.primary)
                .padding(OpenJumpSpacing.sm)
                .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                        .stroke(theme.outlineVariant.opacity(0.65), lineWidth: 1)
                )
                .disabled(workflow.savedMeasurement != nil || workflow.isSaving)
                .padding(.top, OpenJumpSpacing.xs)
                .accessibilityIdentifier("jumps.result.notes")
            } label: {
                HStack(spacing: OpenJumpSpacing.sm) {
                    Image(systemName: "note.text")
                        .foregroundStyle(theme.primary)
                    Text(AppText.string("jumps.result.addNote", language: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.primary)
                    Spacer()
                    if workflow.notes.isEmpty {
                        Text(AppText.string("jumps.event.movementStartOptional", language: language))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    func exportJumpCSV() {
        guard let metrics = workflow.metrics else { return }
        let athleteName = activeAthletes.first(where: { $0.id == workflow.activeOwnerID })?.name
        let csv = JumpResultCsvExport.write(
            protocolKey: workflow.setup.protocolKey,
            protocolTitle: AppText.string(workflow.setup.protocolKey.titleKey, language: language),
            athleteName: athleteName,
            recordedAt: workflow.presentationDraft?.recordedAt,
            notes: workflow.notes.isEmpty ? nil : workflow.notes,
            metrics: metrics,
            events: workflow.events
        )
        guard let file = ResultCSVWriter.write(csv, filePrefix: "openjump-jump") else { return }
        stageUI.csvTempURL = file.url
        stageUI.csvShareFile = file
    }

    func cleanupJumpCSV() {
        if let url = stageUI.csvTempURL { try? FileManager.default.removeItem(at: url) }
        stageUI.csvTempURL = nil
    }

    func deleteCurrentJumpResult() {
        let saved = workflow.savedMeasurement
        Task {
            var deleted = true
            if let saved, let store = state.store {
                do {
                    try await store.deleteMeasurement(id: saved.id)
                    state.measurementDeleted(id: saved.id)
                    SavedJumpVideoStore.delete(
                        measurementID: saved.id,
                        baseDirectory: state.savedJumpVideoDirectory
                    )
                    state.historyDidCommit()
                } catch {
                    // Deletion failed: keep the measurement, PR banner and
                    // result screen so the user can retry (no false success).
                    deleted = false
                }
            }
            guard deleted else { return }
            await MainActor.run {
                workflow.discardResultImmediately()
                flowPath = []
            }
        }
    }

    var resultVideoTab: some View {
        Group {
            if let manifest = workflow.manifest {
                JumpReviewPlayer(
                    url: manifest.video.url, manifest: manifest,
                    events: workflow.events, language: language, locale: locale,
                    initialSeekPtsUs: stageUI.pendingReviewSeekPtsUs
                )
                .id(manifest.sourceID)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                OpenJumpEmptyState(
                    title: AppText.string("encoder.video.unavailable", language: language),
                    systemImage: "film.slash"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.background)
            }
        }
    }


    func resultPreview(_ metrics: [SavedMetric]) -> some View {
        let shareAthlete = activeAthletes.first { $0.id == workflow.activeOwnerID }
        let shareContent = ShareCardContent.make(
            metrics: metrics,
            protocolKey: workflow.setup.protocolKey,
            side: workflow.setup.protocolKey == .unilateral ? workflow.setup.side : nil,
            athleteName: shareAthlete?.name,
            date: workflow.presentationDraft?.recordedAt ?? Date(),
            estimates: shareAthlete.map {
                JumpEstimates.calculate(
                    protocolKey: workflow.setup.protocolKey,
                    metrics: metrics,
                    athlete: AthleteAnthropometrics(athlete: $0)
                )
            } ?? []
        )
        // Directly on the parent analysis surface: no nested card-within-card.
        // The duplicate timing warning is omitted here because the analysis
        // tools panel already shows it; realtime/slow-motion disclosures stay
        // in that panel and the Calculate gate is untouched.
        return VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(AppText.string("jumps.results.title", language: language)).font(.title2.bold())
            OpenJumpMetricSummary(
                metrics: metrics,
                protocolKey: workflow.setup.protocolKey,
                language: language,
                units: state.preferences.units,
                locale: locale,
                primaryAccessibilityID: "jumps.result.primary"
            )
            JumpDerivedEstimatesSection(
                metrics: metrics,
                protocolKey: workflow.setup.protocolKey,
                athlete: activeAthletes.first { $0.id == workflow.activeOwnerID },
                language: language,
                units: state.preferences.units,
                locale: locale
            )
            if let presentationDraft = workflow.presentationDraft {
                JumpSensitivitySection(
                    draft: presentationDraft,
                    language: language,
                    units: state.preferences.units,
                    locale: locale
                )
            }
            if let shareContent {
                Button {
                    stageUI.shareRequest = VideoExportShareRequest(mode: .image)
                } label: {
                    Label(AppText.string("share.button", language: language), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("jumps.result.share")
                .sheet(item: $stageUI.shareRequest) { request in
                    JumpShareCardSheet(
                        content: shareContent,
                        language: language,
                        units: state.preferences.units,
                        locale: locale,
                        colorblindMode: state.preferences.colorblindMode,
                        videoContext: makeJumpVideoExportContext(),
                        initialMode: request.mode,
                        videoURL: workflow.manifest?.video.url,
                        events: workflow.events
                    )
                }
            }
            DisclosureGroup {
                reviewContextCard
            } label: {
                Text(AppText.string("jumps.results.review", language: language))
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(minHeight: 44)
            }
        }
    }

    var reviewContextCard: some View {
        let ownerName = activeAthletes.first(where: { $0.id == workflow.activeOwnerID })?.name
        let notesText = workflow.notes.isEmpty ? nil : workflow.notes
        return VStack(alignment: .leading, spacing: 6) {
            LabeledContent(AppText.string("jumps.setup.protocol", language: language), value: AppText.string(workflow.setup.protocolKey.titleKey, language: language))
            if let ownerName {
                LabeledContent(AppText.string("jumps.setup.owner", language: language), value: ownerName)
            }
            if workflow.setup.protocolKey == .unilateral {
                LabeledContent(AppText.string("jumps.setup.side", language: language), value: unilateralSideName)
            }
            if workflow.setup.protocolKey == .dropJump {
                LabeledContent(AppText.string("jumps.setup.dropHeight", language: language), value: dropHeightSummary)
            }
            if let sourceKey = workflow.sourceNameKey {
                LabeledContent(AppText.string("jumps.analysis.source", language: language), value: AppText.string(sourceKey, language: language))
            }
            if let notesText {
                LabeledContent(AppText.string("jumps.results.notes", language: language), value: notesText)
            }
        }
        .font(.footnote).foregroundStyle(.secondary)
    }

    var savedRoutes: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(AppText.string("jumps.results.saved", language: language), systemImage: "checkmark.circle.fill")
                .font(.headline).foregroundStyle(accentColor).accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("jumps.saved")
            // The single primary history action lives in the result bottom bar;
            // trial/video routes keep their original IDs here.
            Button {
                anotherTrialAndRoute()
            } label: {
                Label(AppText.string("jumps.results.anotherTrial", language: language), systemImage: "repeat")
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.bordered).disabled(workflow.isSaving || workflow.isImporting || workflow.isIndexing)
            .accessibilityIdentifier("jumps.anotherTrial")
            Button {
                newVideoAndRoute()
            } label: {
                Label(AppText.string("jumps.results.newVideo", language: language), systemImage: "video.badge.plus")
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.bordered).disabled(workflow.isSaving)
            .accessibilityIdentifier("jumps.newVideo")
        }
    }


    /// Result bottom primary. One 48pt primary only: saved measurements
    /// open History, calculated metrics offer Save. Existing IDs render
    /// exactly once per visible stage.

    /// Builds the rich export context for the analyzed jump (Android
    /// `buildJumpVideoExportSource` parity): HUD spec, Sayers power, jump
    /// timeline, frame index and the default "Jump only" clip.
    func makeJumpVideoExportContext() -> VideoExportContext? {
        guard let video = workflow.video, let manifest = workflow.manifest,
              let metrics = workflow.metrics,
              !manifest.frames.isEmpty else { return nil }
        let times = manifest.frames.map(\.ptsUs)
        let firstPts = times.first ?? 0
        let lastPts = times.last ?? firstPts
        let medianDelta = max(manifest.temporalContinuity?.medianDeltaUs ?? 0, 0)
        let durationUs = max((lastPts - firstPts) + medianDelta, lastPts + 1)
        let athlete = activeAthletes.first { $0.id == workflow.activeOwnerID }
        return JumpVideoExportContextBuilder.make(
            protocolKey: workflow.setup.protocolKey,
            metrics: metrics,
            events: workflow.events,
            athlete: athlete,
            recordedAt: workflow.presentationDraft?.recordedAt ?? Date(),
            notes: workflow.notes,
            videoURL: video.url,
            frameTimesUs: times,
            durationUs: durationUs,
            presentationSize: (width: manifest.presentationWidth, height: manifest.presentationHeight),
            language: language,
            locale: locale,
            units: state.preferences.units
        )
    }

    var resultPrimaryBar: some View {
        OpenJumpBottomBar {
            if workflow.savedMeasurement == nil, let key = workflow.errorKey {
                Text(AppText.string(key, language: language))
                    .font(.footnote)
                    .foregroundStyle(theme.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("jumps.result.error")
            }
            resultActions
        }
    }

    private var resultActions: some View {
        Group {
            if workflow.savedMeasurement != nil, let outcome = state.lastTestingPostRecordOutcome {
                testingNextStepBar(outcome)
            } else {
                HStack(spacing: OpenJumpSpacing.md) {
                    Button {
                        reviewEventsFromResult()
                    } label: {
                        Text(AppText.string("jumps.result.correct", language: language))
                            .font(.body.weight(.semibold))
                            .foregroundStyle(theme.primary)
                            .padding(.horizontal, OpenJumpSpacing.lg)
                            .frame(minHeight: 52)
                            .background(theme.surface, in: Capsule())
                            .overlay(Capsule().stroke(theme.outlineVariant, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(workflow.isSaving || workflow.savedMeasurement != nil)
                    .accessibilityIdentifier("jumps.flow.reviewEvents")

                    if workflow.isDemo {
                        OpenJumpPrimaryButton(
                            title: AppText.string("jumps.demo.measureOwn", language: language),
                            allowsTitleWrapping: true
                        ) {
                            workflow.discardResultImmediately()
                            flowPath = []
                        }
                        .accessibilityIdentifier("jumps.demo.measureOwn")
                    } else if workflow.isSaving {
                        ProgressView(AppText.string("jumps.result.saving", language: language))
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .accessibilityIdentifier("jumps.result.saving")
                    } else if workflow.savedMeasurement != nil {
                        OpenJumpPrimaryButton(
                            title: AppText.string("jumps.results.history", language: language),
                            systemImage: "clock"
                        ) {
                            flowPath = []
                            openHistory()
                        }
                        .accessibilityIdentifier("jumps.viewHistory")
                    } else if workflow.metrics != nil {
                        OpenJumpPrimaryButton(
                            title: AppText.string(
                                workflow.errorKey == "jumps.error.save"
                                    ? "common.retry"
                                    : "jumps.result.saveMeasurement",
                                language: language
                            ),
                            systemImage: "square.and.arrow.down",
                            disabled: workflow.isSaving || workflow.isCalculating
                        ) {
                            Task {
                                await workflow.save(using: state, openHistory: {
                                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                                    if let onSavedMeasurement, let saved = workflow.savedMeasurement {
                                        let fps = workflow.manifest?.detectedFps.map(Double.init)
                                        flowPath = []
                                        onSavedMeasurement(saved, fps)
                                        return
                                    }
                                    flowPath = []
                                    if let onClose { onClose() }
                                    state.requestReturnToHome()
                                })
                            }
                        }
                        .accessibilityIdentifier("jumps.save")
                    }
                }
            }
        }
    }

    private var videoArchiveRecoveryCard: some View {
        OpenJumpCard(surface: .container, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                Label(
                    AppText.string("videoArchive.failedTitle", language: language),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.subheadline.weight(.bold))
                .foregroundStyle(theme.warning)
                Text(AppText.string("videoArchive.failedBody", language: language))
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: OpenJumpSpacing.sm) {
                    Button {
                        Task { _ = await workflow.retryVideoArchive(using: state) }
                    } label: {
                        HStack(spacing: 4) {
                            if workflow.isRetryingVideoArchive { ProgressView().controlSize(.small) }
                            Text(AppText.string("common.retry", language: language))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(workflow.isRetryingVideoArchive)
                    .accessibilityIdentifier("jumps.archive.retry")

                    if workflow.video?.url != nil {
                        Button(AppText.string("videoArchive.saveToFiles", language: language)) {
                            stageUI.showArchiveExportSheet = true
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("jumps.archive.saveToFiles")
                    }

                    Button(AppText.string("videoArchive.discard", language: language), role: .destructive) {
                        workflow.dismissVideoArchiveFailure()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.semibold))
                    .accessibilityIdentifier("jumps.archive.dismiss")
                }
            }
        }
        .accessibilityIdentifier("jumps.archive.failedCard")
    }

    @ViewBuilder
    private func testingOutcomeCard(_ outcome: TestingPostRecordOutcome) -> some View {
        OpenJumpCard(surface: .container, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                Label(
                    AppText.string(outcome.allFinished ? "testing.allFinished.title" : "testing.recorded.title", language: language),
                    systemImage: "checkmark.circle.fill"
                )
                .font(.subheadline.weight(.bold))
                .foregroundStyle(theme.primary)
                if outcome.allFinished {
                    Text(AppText.string("testing.allFinished.body", language: language))
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                } else if outcome.advancedToNextAthlete, let next = outcome.nextParticipant {
                    Text(String(format: AppText.string("testing.nextAthlete.body", language: language), locale: locale, next.athleteName))
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                } else if let rec = outcome.recordedAthleteProgress {
                    Text(String(format: AppText.string("testing.nextAttempt.body", language: language), locale: locale, rec.completedAttempts, rec.targetAttempts))
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("jumps.result.testingOutcome")
    }

    @ViewBuilder
    private func testingNextStepBar(_ outcome: TestingPostRecordOutcome) -> some View {
        if outcome.allFinished {
            OpenJumpPrimaryButton(
                title: AppText.string("testing.viewSummary", language: language),
                systemImage: "checklist"
            ) {
                let sid = outcome.session.id
                state.clearActiveTestingSession()
                flowPath = []
                if let onClose { onClose() }
                state.openTestingSessionInTeamID = sid
            }
            .accessibilityIdentifier("jumps.testing.viewSummary")
        } else if let next = outcome.nextParticipant {
            let isNextAthlete = outcome.advancedToNextAthlete
            let buttonTitle: String = isNextAthlete
                ? String(format: AppText.string("testing.measureNextAthlete", language: language), locale: locale, next.athleteName)
                : String(format: AppText.string("testing.nextAttempt.cta", language: language), locale: locale, min(next.targetAttempts, next.completedAttempts + 1), next.targetAttempts)
            HStack(spacing: OpenJumpSpacing.sm) {
                Button {
                    let sid = outcome.session.id
                    state.clearActiveTestingSession()
                    flowPath = []
                    if let onClose { onClose() }
                    state.openTestingSessionInTeamID = sid
                } label: {
                    Text(AppText.string("testing.banner.back", language: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.primary)
                        .padding(.horizontal, OpenJumpSpacing.md)
                        .frame(minHeight: 52)
                        .background(theme.surface, in: Capsule())
                        .overlay(Capsule().stroke(theme.outlineVariant, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("jumps.testing.backToSession")

                OpenJumpPrimaryButton(
                    title: buttonTitle,
                    systemImage: isNextAthlete ? "person.fill.checkmark" : "arrow.clockwise",
                    allowsTitleWrapping: true
                ) {
                    state.preferences.selectedAthleteID = next.participant.athleteID
                    state.lastTestingPostRecordOutcome = nil
                    state.testingRecordError = nil
                    workflow.discardResultImmediately()
                    workflow.requestOwner(next.participant.athleteID, app: state)
                    workflow.synchronize(with: state)
                    applyPendingTestingSetup()
                    let sid = outcome.session.id
                    let nextAID = next.participant.athleteID
                    Task { await state.refreshActiveTestingContext(sessionID: sid, athleteID: nextAID) }
                    flowPath = []
                }
                .accessibilityIdentifier("jumps.testing.nextStep")
            }
        }
    }
}
#endif
