#if os(iOS)
import AVFoundation
import OpenJumpCore
import SwiftUI
import UIKit

/// Four-tab Encoder result screen matching Android v1.6 `EncoderResultScreen`:
/// top-right Share + More/Export menu, `Resumen | Reps | Análisis | Vídeo`,
/// interactive MCV bar chart, rep-marked video timeline scrubber, and active rep card.
@MainActor
struct EncoderResultView: View {
    let analysis: EncoderAnalysis
    let session: SavedEncoderSession?
    @ObservedObject var state: AppState
    let localVideoURL: URL?
    let initialNotes: String
    let onSave: (() -> Void)?
    var isSaved: Bool = false
    var onRemoveRep: ((Int) -> Void)? = nil
    var onEditLoadAndNotes: ((Double, String?, @escaping (Bool) -> Void) -> Void)? = nil
    var onRecoverFromLoss: ((Int64) -> Void)? = nil
    let saving: Bool
    var canSave: Bool = true
    var videoExportContext: VideoExportContext? = nil
    var onShowHelp: (() -> Void)? = nil
    var onDeleteSession: (() -> Void)? = nil
    var sessionDate: Binding<Date>? = nil
    var sessionDateFromVideo: Bool = false
    var videoArchiveFailed: Bool = false
    var isRetryingVideoArchive: Bool = false
    var failedArchiveVideoURL: URL? = nil
    var onRetryVideoArchive: (() -> Void)? = nil
    var onDismissVideoArchiveFailure: (() -> Void)? = nil

    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase

    @State private var selection = EncoderResultSelectionState()
    @State private var showShareStudio = false
    @State private var shareInitialMode: VideoExportMode = .image
    @State private var showTrajectoryExport = false
    @State private var showEditSheet = false
    @State private var editLoadText = ""
    @State private var editNotesText = ""
    @State private var editOriginalLoadKg: Double?
    @State private var editErrorMessage: String?
    @State private var editSheetDetent: PresentationDetent = .medium
    @FocusState private var editFieldFocused: EditField?
    @State private var confirmDeleteOrdinal: Int?
    @State private var sharedFile: ShareCardSheet.SharedPNGFile?
    @State private var tempShareURL: URL?
    @State private var showReport = false
    @State private var showArchiveExportSheet = false

    private var reportAction: (() -> Void)? {
        guard session != nil else { return nil }
        return { showReport = true }
    }

    // Synchronized video tab state
    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var playbackRate: Float = 1.0
    @State private var currentPtsUs: Int64 = 0
    @State private var videoDurationUs: Int64 = 0
    @State private var videoInspection: EncoderVideoTracker.VideoInspection?
    @State private var videoExpanded = false
    @State private var videoFrameTimesUs: [Int64] = []
    /// Target of an in-flight programmatic seek; polling must not overwrite
    /// `currentPtsUs` with the player's pre-seek time until it lands.
    @State private var pendingVideoSeekPtsUs: Int64?
    @State private var videoSeekInFlight = false
    @State private var queuedVideoSeekPtsUs: Int64?
    @State private var videoSeekToken: Int = 0
    @State private var isScrubbingVideo = false
    @State private var playbackTimeline: TrajectoryTimeline?
    @State private var videoZoom: CGFloat = 1.0
    @State private var videoLastZoom: CGFloat = 1.0
    @State private var videoPan: CGSize = .zero
    @State private var videoLastPan: CGSize = .zero
    @State private var videoPinching = false
    @State private var videoDidPinch = false
    @State private var videoDragging = false

    private enum EditField: Hashable {
        case load
        case notes
    }

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var units: UnitProfile { state.preferences.units }
    private var speedUnitSymbol: String { units.speed == .feetPerSecond ? "ft/s" : "m/s" }
    private func speedValue(_ mps: Double) -> String {
        EncoderParse.format(MeasurementPresentation.speed(mps, as: units.speed), locale: locale, decimals: 2)
    }
    private func speedText(_ mps: Double) -> String {
        EncoderParse.formatSpeed(mps, units: units, locale: locale)
    }
    private var isSpanish: Bool {
        language == .es || language == .es419 || (language == .system && locale.language.languageCode?.identifier == "es")
    }
    private func repQualityCountText(count: Int, key: String, lowercase: Bool) -> String {
        var word = AppText.string(key, language: language)
        if isSpanish && count != 1 {
            word += "s"
        }
        if lowercase {
            word = word.lowercased(with: locale)
        }
        return "\(count) \(word)"
    }
    private var isPounds: Bool { state.preferences.units.mass == .pounds }
    private var insights: EncoderSetInsights { EncoderSummaryInsights.summarize(analysis) }

    private var ownerAthlete: Athlete? {
        let ownerID = session?.ownerID ?? state.preferences.selectedAthleteID
        if let ownerID, let match = state.athletes.first(where: { $0.id == ownerID }) {
            return match
        }
        return state.athletes.first(where: { $0.archivedAt == nil })
    }

    private var ownerBodyWeightKg: Double? { ownerAthlete?.weightKg }

    private var powerEstimate: LiveVbtMetrics.PowerEstimate? {
        LiveVbtMetrics.estimateSetBestPower(
            analysis: analysis,
            fallbackMcvMps: session?.bestMcv,
            fallbackPeakVelocityMps: nil,
            exercise: analysis.setup.exercise,
            loadKg: analysis.setup.loadKg,
            bodyWeightKg: ownerBodyWeightKg
        )
    }

    private var activeRepetition: EncoderRepetition? {
        if let ord = selection.selectedOrdinal,
           let match = analysis.repetitions.first(where: { $0.ordinal == ord }) {
            return match
        }
        return analysis.repetitions.first(where: { $0.quality == .valid }) ?? analysis.repetitions.first
    }

    private var repetitionSegments: [EncoderTimelineRepSegment] {
        guard !analysis.samples.isEmpty else { return [] }
        let lastIdx = analysis.samples.count - 1
        return analysis.repetitions.map { rep in
            let lo = min(max(rep.startSample, 0), lastIdx)
            let hi = min(max(rep.endSample, lo), lastIdx)
            return EncoderTimelineRepSegment(
                id: rep.ordinal,
                ordinal: rep.ordinal,
                startPtsUs: analysis.samples[lo].sourcePtsUs,
                endPtsUs: analysis.samples[hi].sourcePtsUs,
                quality: rep.quality
            )
        }
    }

    private var firstLossPtsUs: Int64? {
        analysis.samples.first(where: { $0.trackingStatus == .lost })?.sourcePtsUs
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider().overlay(theme.outlineVariant.opacity(0.45))

            if selection.tab == .analysis && !analysis.repetitions.isEmpty {
                repPills
                    .padding(.horizontal, OpenJumpSpacing.lg)
                    .padding(.vertical, OpenJumpSpacing.sm)
                    .background(theme.background)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(theme.outlineVariant.opacity(0.28)).frame(height: 0.5)
                    }
            }

            if selection.tab == .video {
                videoTab
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                        switch selection.tab {
                        case .summary: summaryTab
                        case .repetitions: repetitionsTab
                        case .analysis: analysisTab
                        case .video: EmptyView()
                        }
                    }
                    .padding(.horizontal, OpenJumpSpacing.lg)
                    .padding(.vertical, OpenJumpSpacing.md)
                    .frame(maxWidth: horizontalSizeClass == .regular ? 920 : 680)
                    .frame(maxWidth: .infinity)
                }
            }
            if onSave != nil && (!isSaved || selection.tab == .summary) {
                saveBar
            }
        }
        .background(theme.background.ignoresSafeArea())
        .toolbar {
            if videoExportContext != nil {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            shareInitialMode = .image
                            showShareStudio = true
                        } label: {
                            Label(AppText.string("share.tab.image", language: language), systemImage: "photo")
                        }
                        Button {
                            shareInitialMode = .video
                            showShareStudio = true
                        } label: {
                            Label(AppText.string("videoExport.button", language: language), systemImage: "film.stack")
                        }
                        .accessibilityIdentifier("encoder.exportVideo")
                        if videoExportContext?.timeline != nil {
                            Button {
                                showTrajectoryExport = true
                            } label: {
                                Label(AppText.string("encoder.exportTrajectory", language: language), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                            }
                            .accessibilityIdentifier("encoder.exportTrajectory")
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(theme.primary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(AppText.string("share.button", language: language))
                    .accessibilityIdentifier("encoder.share")
                    ResultOverflowMenu(
                        language: language,
                        menuIdentifier: "encoder.moreActions",
                        exportIdentifier: "encoder.exportCSV",
                        helpIdentifier: "encoder.understandMetrics",
                        deleteIdentifier: "encoder.delete",
                        onExportCSV: analysis.samples.isEmpty ? nil : { exportCSV() },
                        onExportReport: reportAction,
                        onUnderstandMetrics: onShowHelp,
                        onDelete: onDeleteSession
                    )
                }
            } else {
                ResultToolbarActions(
                    language: language,
                    shareIdentifier: "encoder.share",
                    onShare: {
                        shareInitialMode = .image
                        showShareStudio = true
                    },
                    menuIdentifier: "encoder.moreActions",
                    exportIdentifier: "encoder.exportCSV",
                    helpIdentifier: "encoder.understandMetrics",
                    deleteIdentifier: "encoder.delete",
                    onExportCSV: analysis.samples.isEmpty ? nil : { exportCSV() },
                    onExportReport: reportAction,
                    onUnderstandMetrics: onShowHelp,
                    onDelete: onDeleteSession
                )
            }
        }
        .onAppear {
            selection.reconcile(repetitions: analysis.repetitions)
            rebuildPlaybackTimeline()
        }
        .onChange(of: analysis.repetitions.count) { _ in
            selection.reconcile(repetitions: analysis.repetitions)
        }
        .onChange(of: selection.tab) { newTab in
            if newTab != .video && isPlaying {
                player?.pause()
                isPlaying = false
            }
        }
        .task(id: "\(selection.tab == .video)|\(localVideoURL?.absoluteString ?? "")") {
            if selection.tab == .video && localVideoURL != nil {
                ensurePlayerLoaded()
            }
        }
        .task(id: playbackTimelineKey) {
            rebuildPlaybackTimeline()
        }
        .onDisappear {
            if !videoExpanded {
                player?.pause()
                player = nil
                isPlaying = false
                videoSeekToken += 1
                videoSeekInFlight = false
                queuedVideoSeekPtsUs = nil
                pendingVideoSeekPtsUs = nil
                resetVideoZoom()
            }
            cleanupShareTempFile()
        }
        .sheet(isPresented: $showShareStudio) {
            EncoderShareSheet(
                analysis: analysis,
                athleteName: ownerAthlete?.name,
                date: session?.recordedAt,
                videoContext: videoExportContext,
                language: language,
                locale: locale,
                colorblindMode: state.preferences.colorblindMode,
                units: units,
                mode: $shareInitialMode
            )
        }
        .sheet(isPresented: $showTrajectoryExport) {
            if let context = videoExportContext, let timeline = context.timeline {
                TrajectoryExportSheet(
                    state: state,
                    videoURL: context.url,
                    presentationSize: context.presentationSize,
                    timeline: timeline,
                    previewPtsUs: context.previewPtsUs ?? context.sourceStartUs,
                    suggestedFileName: "openjump_encoder_trajectory_\(Int(Date().timeIntervalSince1970)).mp4",
                    durationUs: context.durationUs,
                    sourceStartUs: context.sourceStartUs
                )
            }
        }
        .sheet(isPresented: $showEditSheet) {
            editLoadNotesSheet
        }
        .sheet(isPresented: $showReport) {
            if let session {
                SessionReportSheet(state: state, request: .encoder(session))
            }
        }
        .sheet(item: $sharedFile, onDismiss: { cleanupShareTempFile() }) { file in
            ShareActivityView(items: [file.url])
        }
        .alert(
            AppText.string("encoder.removeRep", language: language),
            isPresented: Binding(
                get: { confirmDeleteOrdinal != nil },
                set: { if !$0 { confirmDeleteOrdinal = nil } }
            )
        ) {
            Button(AppText.string("encoder.removeRep", language: language), role: .destructive) {
                if let ordinal = confirmDeleteOrdinal {
                    onRemoveRep?(ordinal)
                }
                confirmDeleteOrdinal = nil
            }
            Button(AppText.string("common.cancel", language: language), role: .cancel) {
                confirmDeleteOrdinal = nil
            }
        }
        .alert(
            editErrorMessage ?? "",
            isPresented: Binding(
                get: { editErrorMessage != nil },
                set: { if !$0 { editErrorMessage = nil } }
            )
        ) {
            Button(AppText.string("common.close", language: language), role: .cancel) {
                editErrorMessage = nil
            }
        }
    }

    // MARK: - 4-tab underline bar

    private var tabBar: some View {
        OpenJumpUnderlineTabBar(
            tabs: [
                (tab: EncoderResultTab.summary, title: AppText.string("encoder.tab.summary", language: language), accessibilityID: "encoder.tab.summary"),
                (tab: EncoderResultTab.repetitions, title: AppText.string("encoder.tab.reps", language: language), accessibilityID: "encoder.tab.reps"),
                (tab: EncoderResultTab.analysis, title: AppText.string("encoder.tab.analysis", language: language), accessibilityID: "encoder.tab.analysis"),
                (tab: EncoderResultTab.video, title: AppText.string("encoder.tab.video", language: language), accessibilityID: "encoder.tab.video"),
            ],
            selection: Binding(
                get: { selection.tab },
                set: { newTab in
                    selection.show(newTab)
                    if newTab == .video { ensurePlayerLoaded() }
                }
            )
        )
    }

    // MARK: - Tab 1: Resumen (Android v1.6 layout)

    private var summaryTab: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            if videoArchiveFailed {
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
                            if let onRetryVideoArchive {
                                Button {
                                    onRetryVideoArchive()
                                } label: {
                                    HStack(spacing: 4) {
                                        if isRetryingVideoArchive { ProgressView().controlSize(.small) }
                                        Text(AppText.string("common.retry", language: language))
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(isRetryingVideoArchive)
                            }
                            if failedArchiveVideoURL != nil {
                                Button(AppText.string("videoArchive.saveToFiles", language: language)) {
                                    showArchiveExportSheet = true
                                }
                                .buttonStyle(.bordered)
                            }
                            if let onDismissVideoArchiveFailure {
                                Button(AppText.string("videoArchive.discard", language: language), role: .destructive) {
                                    onDismissVideoArchiveFailure()
                                }
                                .buttonStyle(.borderless)
                                .font(.caption.weight(.semibold))
                            }
                        }
                    }
                }
                .sheet(isPresented: $showArchiveExportSheet) {
                    if let url = failedArchiveVideoURL {
                        ShareActivityView(items: [url])
                    }
                }
                .accessibilityIdentifier("encoder.archive.failedCard")
            }
            if !isSaved, onSave != nil, let sessionDate {
                OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                    VStack(alignment: .leading, spacing: 4) {
                        DatePicker(
                            AppText.string("session.date.label", language: language),
                            selection: sessionDate,
                            in: ...Date(),
                            displayedComponents: [.date, .hourAndMinute]
                        )
                        .datePickerStyle(.compact)
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("encoder.result.sessionDate")
                        if sessionDateFromVideo {
                            Text(AppText.string("session.date.suggestedFromVideo", language: language))
                                .font(.caption)
                                .foregroundStyle(theme.onSurfaceVariant)
                        }
                    }
                }
            }
            if let lossPts = firstLossPtsUs, localVideoURL != nil, let onRecoverFromLoss {
                OpenJumpCard {
                    HStack(spacing: OpenJumpSpacing.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(theme.warning)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AppText.string("encoder.recovery.title", language: language))
                                .font(.subheadline.weight(.semibold))
                            Text(AppText.string("encoder.recovery.body", language: language))
                                .font(.caption)
                                .foregroundStyle(theme.onSurfaceVariant)
                        }
                        Spacer()
                        Button(AppText.string("encoder.recovery.action", language: language)) {
                            onRecoverFromLoss(lossPts)
                        }
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .background(theme.warning.opacity(0.18), in: Capsule())
                        .foregroundStyle(theme.warning)
                        .accessibilityIdentifier("encoder.recoverFromLoss")
                    }
                }
            }

            if !analysis.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(analysis.warnings, id: \.self) { warning in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(theme.warning)
                            Text(verbatim: warning)
                                .font(.footnote)
                        }
                    }
                }
                .padding(OpenJumpSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                .accessibilityIdentifier("encoder.warnings")
            }

            // Compact heading row
            HStack(alignment: .center, spacing: OpenJumpSpacing.sm) {
                VStack(alignment: .leading, spacing: 4) {
                    let factor = isPounds ? 2.20462262 : 1.0
                    let unit = isPounds ? "lb" : "kg"
                    Text(verbatim: "\(encoderExerciseName(analysis.setup.exercise, language: language)) · \(EncoderParse.format(analysis.setup.loadKg * factor, locale: locale, decimals: 1)) \(unit)")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(theme.onSurface)
                    if let name = ownerAthlete?.name, !name.isEmpty {
                        Text(verbatim: name)
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                    EncoderExperimentalBadge(language: language)
                }
                Spacer()
                if onEditLoadAndNotes != nil {
                    Button {
                        openEditSheet()
                    } label: {
                        Image(systemName: "pencil")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .background(theme.surfaceContainerHigh, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(AppText.string("encoder.edit.title", language: language))
                    .accessibilityIdentifier("encoder.editLoadNotes")
                }
            }

            // Left-aligned Hero card (Android v1.6 tonal hierarchy)
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                Text(AppText.string(insights.validCount == 1 ? "encoder.repMcv" : "encoder.bestRepMcv", language: language).uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(theme.onSurfaceVariant)

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: insights.bestMcvMps.map { speedValue($0) } ?? "—")
                        .font(.system(size: 42, weight: .bold).monospacedDigit())
                        .foregroundStyle(theme.primary)
                        .accessibilityIdentifier("encoder.bestMcv")
                    if insights.bestMcvMps != nil {
                        Text(verbatim: speedUnitSymbol)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                }

                if insights.setVelocityLossPercent != nil || insights.rirEstimate != nil {
                    HStack(spacing: OpenJumpSpacing.xs) {
                        if let loss = insights.setVelocityLossPercent, let severity = insights.velocityLossSeverity {
                            let color = severityColor(severity)
                            Text(verbatim: "VL -\(EncoderParse.format(loss, locale: locale, decimals: 1))%")
                                .font(.caption.bold().monospacedDigit())
                                .foregroundStyle(color)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(color.opacity(0.14), in: Capsule())
                                .accessibilityIdentifier("encoder.velocityLoss")
                        }
                        if let rir = insights.rirEstimate {
                            Text(verbatim: "RIR \(rir.rirCount)\(rir.cappedPlus ? "+" : "")")
                                .font(.caption.bold().monospacedDigit())
                                .foregroundStyle(theme.onSurface)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(theme.surfaceContainerHigh, in: Capsule())
                        }
                    }

                    if let loss = insights.setVelocityLossPercent, let severity = insights.velocityLossSeverity {
                        GeometryReader { geo in
                            let w = max(geo.size.width, 1)
                            let fillFrac = min(max(loss / 40.0, 0.04), 1.0)
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(theme.surfaceContainerLow)
                                Capsule()
                                    .fill(severityColor(severity))
                                    .frame(width: w * CGFloat(fillFrac))
                                // Subtle zone reference ticks at 15% and 25%
                                Rectangle()
                                    .fill(theme.onSurface.opacity(0.28))
                                    .frame(width: 1.5, height: 6)
                                    .offset(x: w * CGFloat(15.0 / 40.0))
                                Rectangle()
                                    .fill(theme.onSurface.opacity(0.28))
                                    .frame(width: 1.5, height: 6)
                                    .offset(x: w * CGFloat(25.0 / 40.0))
                            }
                        }
                        .frame(height: 6)
                        .accessibilityHidden(true)
                    }
                }

                Divider().overlay(theme.outlineVariant.opacity(0.45))

                HStack(spacing: 6) {
                    Text(verbatim: repQualityCountText(count: insights.validCount, key: "encoder.repValid", lowercase: false))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                    if insights.uncertainCount > 0 {
                        Text(verbatim: "· " + repQualityCountText(count: insights.uncertainCount, key: "encoder.repUncertain", lowercase: true))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.warning)
                    }
                    if insights.invalidCount > 0 {
                        Text(verbatim: "· " + repQualityCountText(count: insights.invalidCount, key: "encoder.repInvalid", lowercase: true))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.error)
                    }
                    Spacer()
                }
            }
            .padding(OpenJumpSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            // Smart 2x2 KPI grid (avoids wasting cards on empty dashes)
            let progressionSubtitle: String? = {
                guard insights.validCount >= 2,
                      let first = insights.firstValidMcvMps,
                      let last = insights.lastValidMcvMps else { return nil }
                return "\(speedValue(first)) → \(speedValue(last))"
            }()
            let romText = insights.meanRomM.map { formattedEncoderDisplacement($0, unit: units.encoderDisplacement, locale: locale).combined } ?? "—"
            let romRangeSubtitle: String? = {
                let values = analysis.repetitions
                    .filter { $0.quality == .valid }
                    .compactMap { $0.metric(.rom)?.value }
                guard values.count >= 2, let minVal = values.min(), let maxVal = values.max() else { return nil }
                let minText = formattedEncoderDisplacement(minVal, unit: units.encoderDisplacement, locale: locale).valueString
                let maxText = formattedEncoderDisplacement(maxVal, unit: units.encoderDisplacement, locale: locale).valueString
                return minText != maxText ? "\(minText) – \(maxText) \(units.encoderDisplacement.rawValue)" : nil
            }()

            if insights.validCount > 0 {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: OpenJumpSpacing.sm) {
                    if insights.validCount == 1 {
                        if let bestMpv = insights.bestMpvMps {
                            metricTile(
                                label: AppText.string("encoder.mpv", language: language),
                                value: speedText(bestMpv)
                            )
                        }
                        if let bestPv = insights.bestPeakVelocityMps {
                            metricTile(
                                label: AppText.string("encoder.peakVelocity", language: language),
                                value: speedText(bestPv)
                            )
                        } else if insights.bestMpvMps != nil {
                            metricTile(
                                label: AppText.string("encoder.peakVelocity", language: language),
                                value: "—",
                                subtitle: "≥60 fps"
                            )
                        }
                        if let power = powerEstimate {
                            metricTile(
                                label: AppText.string("encoder.meanPower", language: language),
                                value: "\(EncoderParse.format(power.meanPowerWatts, locale: locale, decimals: 0)) W",
                                subtitle: power.peakPowerWatts.map {
                                    "\(AppText.string("encoder.live.velocityPeak", language: language)) \(EncoderParse.format($0, locale: locale, decimals: 0)) W"
                                }
                            )
                        } else if let conc = insights.meanConcentricTimeSec {
                            metricTile(
                                label: AppText.string("encoder.concentricTime", language: language),
                                value: "\(EncoderParse.format(conc, locale: locale, decimals: 2)) s"
                            )
                        }
                        metricTile(
                            label: AppText.string("encoder.rom", language: language),
                            value: romText,
                            subtitle: romRangeSubtitle
                        )
                    } else {
                        metricTile(
                            label: AppText.string("encoder.setMeanMcv", language: language),
                            value: insights.meanMcvMps.map { speedText($0) } ?? "—",
                            subtitle: progressionSubtitle
                        )
                        if let bestPv = insights.bestPeakVelocityMps {
                            metricTile(
                                label: AppText.string("encoder.peakVelocity", language: language),
                                value: speedText(bestPv)
                            )
                        } else if let bestMpv = insights.bestMpvMps {
                            metricTile(
                                label: AppText.string("encoder.mpv", language: language),
                                value: speedText(bestMpv)
                            )
                        } else {
                            metricTile(
                                label: AppText.string("encoder.peakVelocity", language: language),
                                value: "—",
                                subtitle: "≥60 fps"
                            )
                        }
                        if let power = powerEstimate {
                            metricTile(
                                label: AppText.string("encoder.meanPower", language: language),
                                value: "\(EncoderParse.format(power.meanPowerWatts, locale: locale, decimals: 0)) W",
                                subtitle: power.peakPowerWatts.map {
                                    "\(AppText.string("encoder.live.velocityPeak", language: language)) \(EncoderParse.format($0, locale: locale, decimals: 0)) W"
                                }
                            )
                        } else if let bestMpv = insights.bestMpvMps, insights.bestPeakVelocityMps != nil {
                            metricTile(
                                label: AppText.string("encoder.mpv", language: language),
                                value: speedText(bestMpv)
                            )
                        } else if let conc = insights.meanConcentricTimeSec {
                            metricTile(
                                label: AppText.string("encoder.concentricTime", language: language),
                                value: "\(EncoderParse.format(conc, locale: locale, decimals: 2)) s"
                            )
                        }
                        metricTile(
                            label: AppText.string("encoder.rom", language: language),
                            value: romText,
                            subtitle: romRangeSubtitle
                        )
                    }
                }
            }

            // Interactive per-rep MCV bar chart
            if !analysis.repetitions.isEmpty {
                OpenJumpCard {
                    VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                        Text(AppText.string("encoder.repetitions", language: language))
                            .font(.subheadline.weight(.semibold))
                        EncoderMcvBarChart(
                            analysis: analysis,
                            insights: insights,
                            accent: accentColor,
                            warningColor: theme.warning,
                            errorColor: theme.error,
                            locale: locale,
                            units: units
                        ) { ordinal in
                            selection.selectFromList(repetitions: analysis.repetitions, ordinal: ordinal)
                        }
                    }
                }
            }

            // Compact notes card
            if onEditLoadAndNotes != nil || !initialNotes.isEmpty {
                Button {
                    if onEditLoadAndNotes != nil { openEditSheet() }
                } label: {
                    HStack(spacing: OpenJumpSpacing.sm) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AppText.string("encoder.edit.notes", language: language))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.onSurface)
                            Text(verbatim: initialNotes.isEmpty ? AppText.string("encoder.edit.title", language: language) : initialNotes)
                                .font(.caption)
                                .foregroundStyle(theme.onSurfaceVariant)
                                .lineLimit(2)
                        }
                        Spacer()
                        if onEditLoadAndNotes != nil {
                            Image(systemName: "pencil")
                                .font(.caption)
                                .foregroundStyle(theme.onSurfaceVariant)
                        }
                    }
                    .padding(OpenJumpSpacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.outlineVariant.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            EncoderExperimentalNoticeCard(language: language)
        }
    }

    private func metricTile(label: String, value: String, subtitle: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: label)
                .font(.caption)
                .foregroundStyle(theme.onSurfaceVariant)
                .lineLimit(1)
            Text(verbatim: value)
                .font(.headline.bold().monospacedDigit())
                .foregroundStyle(theme.onSurface)
            if let subtitle, !subtitle.isEmpty {
                Text(verbatim: subtitle)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(theme.onSurfaceVariant)
                    .lineLimit(1)
            }
        }
        .padding(OpenJumpSpacing.md)
        .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
        .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.outlineVariant.opacity(0.45), lineWidth: 1))
    }

    private func severityColor(_ severity: VelocityLossSeverity) -> Color {
        switch severity {
        case .low: return theme.positive
        case .moderate: return theme.warning
        case .high: return theme.error
        }
    }

    private func repVelocityLossPercent(for rep: EncoderRepetition) -> Double? {
        if let direct = rep.metric(.velocityLoss)?.value, direct.isFinite, direct > 0 {
            return direct
        }
        guard rep.quality == .valid,
              let best = insights.bestMcvMps, best > 0,
              let mcv = rep.metric(.mcv)?.value, mcv.isFinite, mcv > 0, mcv < best else {
            return nil
        }
        return ((best - mcv) / best) * 100.0
    }

    // MARK: - Tab 2: Repeticiones (summary strip + per-rep VL)

    private var repetitionsTab: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            if insights.validCount > 0 {
                HStack(spacing: OpenJumpSpacing.sm) {
                    stripCell(
                        label: AppText.string("encoder.repValid", language: language),
                        value: "\(insights.validCount)/\(insights.totalCount)"
                    )
                    stripCell(
                        label: AppText.string(insights.validCount == 1 ? "encoder.repMcv" : "encoder.bestRepMcv", language: language),
                        value: insights.bestMcvMps.map { speedText($0) } ?? "—"
                    )
                    stripCell(
                        label: AppText.string("encoder.velocityLoss", language: language),
                        value: insights.setVelocityLossPercent.map { "-\(EncoderParse.format($0, locale: locale, decimals: 1))%" } ?? "—"
                    )
                }
                .padding(OpenJumpSpacing.md)
                .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.outlineVariant.opacity(0.45), lineWidth: 1))
            }

            qualityReasonsSummary

            if analysis.repetitions.isEmpty {
                OpenJumpEmptyState(
                    title: AppText.string("encoder.noReps", language: language),
                    systemImage: "waveform.path"
                )
            } else {
                ForEach(analysis.repetitions, id: \.ordinal) { rep in
                    let isBest = rep.ordinal == insights.bestRepOrdinal
                    let loss = isBest ? nil : repVelocityLossPercent(for: rep)
                    VStack(alignment: .leading, spacing: 6) {
                    Button {
                        selection.selectFromList(repetitions: analysis.repetitions, ordinal: rep.ordinal)
                    } label: {
                        HStack(spacing: OpenJumpSpacing.md) {
                            Text(verbatim: "#\(rep.ordinal + 1)")
                                .font(.title3.bold().monospacedDigit())
                                .frame(width: 40, alignment: .leading)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    if let mcv = rep.metric(.mcv)?.value {
                                        Text(verbatim: speedText(mcv))
                                            .font(.headline.monospacedDigit())
                                    }
                                    if isBest {
                                        Text(AppText.string("encoder.bestBadge", language: language))
                                            .font(.caption2.bold())
                                            .foregroundStyle(theme.onPrimary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(theme.primary, in: Capsule())
                                    } else if let loss, loss > 0.05 {
                                        let color = severityColor(loss < 15 ? .low : (loss < 25 ? .moderate : .high))
                                        Text(verbatim: "-\(EncoderParse.format(loss, locale: locale, decimals: 1))%")
                                            .font(.caption2.bold().monospacedDigit())
                                            .foregroundStyle(color)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(color.opacity(0.14), in: Capsule())
                                    }
                                }
                                HStack(spacing: 8) {
                                    if let mpv = rep.metric(.mpv)?.value {
                                        let mpvLabel = AppText.string("encoder.mpvShort", language: language)
                                        Text(verbatim: "\(mpvLabel) \(speedText(mpv))")
                                    }
                                    if let pv = rep.metric(.peakVelocity)?.value {
                                        Text(verbatim: "PV \(speedText(pv))")
                                    }
                                    if let rom = rep.metric(.rom)?.value {
                                        Text(verbatim: "ROM \(formattedEncoderDisplacement(rom, unit: units.encoderDisplacement, locale: locale).combined)")
                                    }
                                }
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(theme.onSurfaceVariant)
                            }
                            Spacer()
                            Text(AppText.string(qualityKey(rep.quality), language: language))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(qualityColor(rep.quality))
                            if onRemoveRep != nil {
                                Button(role: .destructive) {
                                    confirmDeleteOrdinal = rep.ordinal
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(theme.error)
                                        .frame(width: 32, height: 32)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(OpenJumpSpacing.md)
                        .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(isBest ? theme.primary.opacity(0.6) : theme.outlineVariant.opacity(0.45), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("encoder.rep.\(rep.ordinal)")
                    repReasonsRow(rep)
                    }
                }
            }
        }
    }

    private func stripCell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: label)
                .font(.caption2)
                .foregroundStyle(theme.onSurfaceVariant)
                .lineLimit(1)
            Text(verbatim: value)
                .font(.subheadline.bold().monospacedDigit())
                .foregroundStyle(theme.onSurface)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Tab 3: Análisis (pinned selector + prev/next rep header)

    private var analysisTab: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            if let rep = activeRepetition {
                repHeaderCard(rep: rep, seekVideo: false)
                repReasonsRow(rep)

                let tempo = EncoderSummaryInsights.tempo(for: rep)
                if tempo.hasAnyPhase {
                    OpenJumpCard {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
                            Text(AppText.string("encoder.tempo", language: language))
                                .font(.subheadline.weight(.semibold))
                            GeometryReader { geo in
                                HStack(spacing: 2) {
                                    if tempo.eccentricFraction > 0 {
                                        RoundedRectangle(cornerRadius: 4)
                                            .fill(theme.dataBlue)
                                            .frame(width: max(geo.size.width * CGFloat(tempo.eccentricFraction) - 2, 4))
                                    }
                                    if tempo.pauseFraction > 0 {
                                        RoundedRectangle(cornerRadius: 4)
                                            .fill(theme.warning)
                                            .frame(width: max(geo.size.width * CGFloat(tempo.pauseFraction) - 2, 4))
                                    }
                                    if tempo.concentricFraction > 0 {
                                        RoundedRectangle(cornerRadius: 4)
                                            .fill(accentColor)
                                            .frame(width: max(geo.size.width * CGFloat(tempo.concentricFraction) - 2, 4))
                                    }
                                }
                            }
                            .frame(height: 12)
                            HStack(spacing: OpenJumpSpacing.md) {
                                if let ecc = tempo.eccentricSec {
                                    Label("\(EncoderParse.format(ecc, locale: locale, decimals: 2)) s", systemImage: "arrow.down")
                                        .foregroundStyle(theme.dataBlue)
                                }
                                if let pause = tempo.pauseSec {
                                    Label("\(EncoderParse.format(pause, locale: locale, decimals: 2)) s", systemImage: "pause.fill")
                                        .foregroundStyle(theme.warning)
                                }
                                if let conc = tempo.concentricSec {
                                    Label("\(EncoderParse.format(conc, locale: locale, decimals: 2)) s", systemImage: "arrow.up")
                                        .foregroundStyle(accentColor)
                                }
                            }
                            .font(.caption.monospacedDigit())
                        }
                    }
                }

                Text(AppText.string("encoder.chartVelocity", language: language)).font(.headline)
                EncoderVelocityChart(analysis: analysis, repetition: rep, accent: accentColor, dataBlue: theme.dataBlue, units: units, locale: locale)
                    .accessibilityIdentifier("encoder.chartVelocity")

                let traj = EncoderSummaryInsights.trajectoryMetrics(analysis: analysis, repetition: rep)
                if traj.allPointsCount >= 2 {
                    HStack {
                        Text(AppText.string("encoder.chartBarPath", language: language)).font(.headline)
                        Spacer()
                        Text(verbatim: "ΔX \(formattedEncoderDisplacement(traj.horizontalDriftM, unit: units.encoderDisplacement, locale: locale).combined)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                    EncoderBarPathChart(metrics: traj, locale: locale, accent: accentColor, dataBlue: theme.dataBlue, units: units)
                        .accessibilityIdentifier("encoder.chartBarPath")
                }

                if localVideoURL != nil {
                    Button {
                        selection.showInVideo(repetitions: analysis.repetitions, ordinal: rep.ordinal)
                        ensurePlayerLoaded()
                        seekPlayer(toRep: rep)
                    } label: {
                        Label(AppText.string("encoder.showInVideo", language: language), systemImage: "play.rectangle")
                            .frame(maxWidth: .infinity, minHeight: 46)
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                OpenJumpEmptyState(
                    title: AppText.string("encoder.noReps", language: language),
                    systemImage: "chart.xyaxis.line"
                )
            }
        }
    }

    // MARK: - Tab 4: Vídeo sincronizado (full-bleed cinema player + rep dock)

    private var videoTab: some View {
        let segments = repetitionSegments
        let ordinal = segments.last { $0.startPtsUs <= currentPtsUs }?.ordinal ?? segments.first?.ordinal
        let activeRep = analysis.repetitions.first { $0.ordinal == ordinal } ?? activeRepetition
        return Group {
            if localVideoURL != nil {
                if !videoExpanded {
                    encoderVideoPlayerLayout(segments: segments, activeRep: activeRep)
                } else {
                    Color.black
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                OpenJumpEmptyState(
                    title: AppText.string("encoder.video.unavailable", language: language),
                    systemImage: "video.slash"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.background)
            }
        }
        .fullScreenCover(isPresented: $videoExpanded) {
            encoderVideoPlayerLayout(segments: segments, activeRep: activeRep)
                .background(Color.black.ignoresSafeArea())
        }
        .onChange(of: videoExpanded) { _ in
            resetVideoZoom()
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active && isPlaying {
                player?.pause()
                isPlaying = false
            }
        }
        .task(id: "\(selection.tab == .video)-\(isPlaying)-\(player != nil)") {
            guard selection.tab == .video, isPlaying, let player else { return }
            let endToleranceUs: Int64 = {
                guard videoFrameTimesUs.count >= 2 else { return 50_000 }
                let step = max(videoFrameTimesUs[videoFrameTimesUs.count - 1] - videoFrameTimesUs[videoFrameTimesUs.count - 2], 15_000)
                return max(step + 5_000, 50_000)
            }()
            var observedPlaying = player.rate != 0 || player.timeControlStatus == .playing
            while !Task.isCancelled && selection.tab == .video && isPlaying {
                if player.rate != 0 || player.timeControlStatus == .playing {
                    observedPlaying = true
                }
                if !isScrubbingVideo, pendingVideoSeekPtsUs == nil {
                    let sec = CMTimeGetSeconds(player.currentTime())
                    if sec.isFinite && sec >= 0 {
                        currentPtsUs = Int64((sec * 1_000_000).rounded())
                    }
                    if player.rate == 0 && (
                        (videoDurationUs > 0 && currentPtsUs >= videoDurationUs - endToleranceUs)
                            || (observedPlaying && player.timeControlStatus == .paused)
                    ) {
                        isPlaying = false
                        break
                    }
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    private func encoderVideoPlayerLayout(
        segments: [EncoderTimelineRepSegment],
        activeRep: EncoderRepetition?
    ) -> some View {
        let readout = VideoReviewReadout(ptsUs: currentPtsUs, times: videoFrameTimesUs)
        return VStack(spacing: 0) {
            encoderVideoStage(readout: readout)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: 220)
            encoderCinemaDock(segments: segments, activeRep: activeRep, readout: readout)
        }
        .background(Color.black)
    }

    private func encoderVideoStage(readout: VideoReviewReadout) -> some View {
        GeometryReader { proxy in
            let fitted = encoderStageFittedRect(in: proxy.size)
            ZStack {
                // Interactive video canvas layer separated from HUD overlays
                // so tapping HUD buttons never toggles playback.
                ZStack {
                    Color.black
                    EncoderVideoStageView(
                        player: player,
                        timeline: playbackTimeline,
                        ptsUs: currentPtsUs,
                        presentationSize: resolvedVideoPresentationSize,
                        zoom: videoZoom,
                        pan: videoPan,
                        accentColor: UIColor(accentColor),
                        eccentricColor: UIColor(theme.dataBlue)
                    )
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .allowsHitTesting(false)
                    if player == nil {
                        ProgressView().tint(.white)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !videoPinching, !videoDidPinch else { return }
                    toggleVideoPlayback()
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            guard !videoPinching, !videoDidPinch, videoZoom > 1.02 else { return }
                            videoDragging = true
                            let clamped = AngleViewportTransform.clampedPan(
                                panX: Double(videoLastPan.width + value.translation.width),
                                panY: Double(videoLastPan.height + value.translation.height),
                                fitted: fitted,
                                zoom: Double(videoZoom)
                            )
                            videoPan = CGSize(width: clamped.x, height: clamped.y)
                        }
                        .onEnded { _ in
                            let wasPinch = videoDidPinch
                            videoDragging = false
                            if !videoPinching {
                                videoDidPinch = false
                            }
                            guard !wasPinch else { return }
                            if videoZoom <= 1.02 {
                                resetVideoZoom()
                            } else {
                                videoLastPan = videoPan
                            }
                        }
                )
                .focalPinch(
                    onBegan: { _ in
                        if videoDragging {
                            videoPan = videoLastPan
                        }
                        videoPinching = true
                        videoDidPinch = true
                        videoLastZoom = videoZoom
                        videoLastPan = videoPan
                    },
                    onChanged: { pinch in
                        let res = AngleViewportTransform.anchoredPinch(
                            startZoom: Double(videoLastZoom),
                            proposedZoom: Double(videoLastZoom * pinch.scale),
                            startPanX: Double(videoLastPan.width),
                            startPanY: Double(videoLastPan.height),
                            startFocalX: Double(pinch.startLocation.x),
                            startFocalY: Double(pinch.startLocation.y),
                            currentFocalX: Double(pinch.currentLocation.x),
                            currentFocalY: Double(pinch.currentLocation.y),
                            fitted: fitted,
                            maxZoom: 6.0
                        )
                        videoZoom = CGFloat(res.zoom)
                        videoPan = CGSize(width: res.panX, height: res.panY)
                    },
                    onEnded: { _ in
                        videoPinching = false
                        if !videoDragging {
                            videoDidPinch = false
                        }
                        if videoZoom <= 1.02 {
                            resetVideoZoom()
                        } else {
                            videoLastZoom = videoZoom
                            videoLastPan = videoPan
                        }
                    }
                )

                // Subtle bottom gradient scrim for floating transport legibility.
                LinearGradient(
                    colors: [.clear, .black.opacity(0.58)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 96)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .allowsHitTesting(false)
                .opacity(isPlaying ? 0 : 1)
                .animation(.easeInOut(duration: 0.2), value: isPlaying)

                // Top HUD bar: trajectory legend on the left; zoom reset, speed, fullscreen on the right.
                VStack {
                    HStack(alignment: .center, spacing: 6) {
                        if playbackTimeline != nil {
                            HStack(spacing: 6) {
                                Circle().fill(theme.dataBlue).frame(width: 7, height: 7)
                                Text(verbatim: "↓").font(.caption2.bold()).foregroundStyle(.white)
                                Circle().fill(accentColor).frame(width: 7, height: 7)
                                Text(verbatim: "↑").font(.caption2.bold()).foregroundStyle(.white)
                            }
                            .padding(.horizontal, 9)
                            .frame(minHeight: 34)
                            .background(.black.opacity(0.66), in: Capsule())
                            .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
                            .allowsHitTesting(false)
                        }
                        Spacer(minLength: 4)
                        HStack(spacing: 6) {
                            if videoZoom > 1.02 {
                                Button {
                                    withAnimation(.easeOut(duration: 0.18)) {
                                        resetVideoZoom()
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(verbatim: String(format: "%.1f×", locale: locale, Double(videoZoom)))
                                        Image(systemName: "arrow.counterclockwise")
                                    }
                                    .font(.caption2.bold().monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 9)
                                    .frame(minHeight: 34)
                                    .background(.black.opacity(0.66), in: Capsule())
                                    .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            encoderSpeedMenuPill
                            Button {
                                videoExpanded.toggle()
                            } label: {
                                Image(systemName: videoExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 36, height: 36)
                                    .background(.black.opacity(0.66), in: Circle())
                                    .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(player == nil)
                            .accessibilityLabel(AppText.string(videoExpanded ? "common.close" : "videoReview.fullScreen", language: language))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 10)

                    Spacer(minLength: 0)
                }

                // Bottom-center floating transport pill (auto-hides while playing).
                encoderFloatingTransport(readout)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .opacity(isPlaying ? 0 : 1)
                    .allowsHitTesting(!isPlaying)
                    .animation(.easeInOut(duration: 0.2), value: isPlaying)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .accessibilityIdentifier("encoder.video.player")
    }

    private func encoderStageFittedRect(in size: CGSize) -> (x: Double, y: Double, width: Double, height: Double) {
        let resolved: (width: Int, height: Int)? = {
            if let ctxSize = videoExportContext?.presentationSize, ctxSize.width > 1, ctxSize.height > 1 {
                return (ctxSize.width, ctxSize.height)
            }
            if let inspection = videoInspection, inspection.width > 0, inspection.height > 0 {
                return (inspection.width, inspection.height)
            }
            if let itemSize = player?.currentItem?.presentationSize, itemSize.width > 1, itemSize.height > 1 {
                return (Int(itemSize.width.rounded()), Int(itemSize.height.rounded()))
            }
            return nil
        }()
        if let resolved,
           let geometry = try? VideoPresentationGeometry(width: resolved.width, height: resolved.height) {
            return AngleViewportTransform.fittedRect(
                image: geometry,
                canvasWidth: Double(size.width),
                canvasHeight: Double(size.height)
            )
        }
        return (x: 0.0, y: 0.0, width: Double(size.width), height: Double(size.height))
    }

    private var encoderSpeedMenuPill: some View {
        let label = PlaybackSpeed.label(Double(playbackRate), locale: locale)
        return Menu {
            ForEach(PlaybackSpeed.supportedRates, id: \.self) { rate in
                let title = PlaybackSpeed.label(rate, locale: locale)
                Button {
                    playbackRate = Float(rate)
                    player?.defaultRate = Float(rate)
                    if isPlaying { player?.rate = Float(rate) }
                } label: {
                    if Float(rate) == playbackRate {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(verbatim: title)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "speedometer")
                Text(verbatim: label)
            }
            .font(.caption.bold().monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(minWidth: 62, minHeight: 34)
            .background(.black.opacity(0.66), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .fixedSize()
        .disabled(player == nil)
        .accessibilityLabel(AppText.string("playback.speed", language: language))
        .accessibilityValue(label)
        .accessibilityIdentifier("encoder.video.speed")
    }

    private func encoderFloatingTransport(_ readout: VideoReviewReadout) -> some View {
        HStack(spacing: 2) {
            if readout.frameLabel != nil {
                encoderFloatingStepButton(-10, readout: readout)
                encoderFloatingStepButton(-1, readout: readout)
            }
            Button(action: toggleVideoPlayback) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .offset(x: isPlaying ? 0 : 1)
                    .foregroundStyle(theme.onPrimary)
                    .frame(width: 46, height: 46)
                    .background(theme.primary, in: Circle())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(player == nil)
            .accessibilityLabel(AppText.string(isPlaying ? "jumps.playback.pause" : "jumps.playback.play", language: language))
            .accessibilityIdentifier("encoder.video.playPause")
            if readout.frameLabel != nil {
                encoderFloatingStepButton(1, readout: readout)
                encoderFloatingStepButton(10, readout: readout)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.black.opacity(0.68), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1).allowsHitTesting(false))
        .disabled(player == nil)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("encoder.video.frameTransport")
    }

    private func encoderFloatingStepButton(_ delta: Int, readout: VideoReviewReadout) -> some View {
        let back = delta < 0
        let coarse = abs(delta) == 10
        let key = coarse ? (back ? "frame.step.back10" : "frame.step.forward10")
                         : (back ? "jumps.video.previous" : "jumps.video.next")
        let enabled = readout.canStep(delta)
        return RepeatingStepButton(isCoarse: coarse, isEnabled: enabled) {
            stepVideoFrame(by: delta)
        } label: {
            Text(verbatim: back ? "−\(-delta)" : "+\(delta)")
                .font(.callout.bold().monospacedDigit())
                .foregroundStyle(.white.opacity(enabled ? 1 : 0.35))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(AppText.string(key, language: language))
        .accessibilityIdentifier("encoder.video." + (back ? "previous" : "next") + String(abs(delta)))
    }

    private func encoderCinemaDock(
        segments: [EncoderTimelineRepSegment],
        activeRep: EncoderRepetition?,
        readout: VideoReviewReadout
    ) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: OpenJumpSpacing.sm) {
                HStack(spacing: 3) {
                    Text(verbatim: VideoReviewReadout.clock(currentPtsUs, locale: locale))
                        .fontWeight(.bold)
                        .foregroundStyle(.white)
                    Text(verbatim: "/ " + VideoReviewReadout.clock(videoDurationUs, locale: locale))
                        .foregroundStyle(.white.opacity(0.62))
                }
                Spacer(minLength: 4)
                if let frameLabel = readout.frameLabel {
                    Text(verbatim: frameLabel)
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            .font(.caption.monospacedDigit())
            .lineLimit(1)

            if videoDurationUs > 0 {
                encoderCinemaTimeline(segments: segments, activeOrdinal: activeRep?.ordinal)
            }

            if let activeRep {
                encoderCinemaRepSelector(active: activeRep.ordinal)
                encoderCinemaRepBar(rep: activeRep)
            }
        }
        .padding(.horizontal, OpenJumpSpacing.md)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: horizontalSizeClass == .regular ? 880 : 680)
        .frame(maxWidth: .infinity)
        .background(Color(white: 0.08).ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(.white.opacity(0.12))
                .frame(height: 0.5)
        }
    }

    private func encoderCinemaTimeline(segments: [EncoderTimelineRepSegment], activeOrdinal: Int?) -> some View {
        let dockBackground = Color(white: 0.08)
        return GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let dur = max(Double(videoDurationUs), 1.0)
            let progress = CGFloat(min(max(Double(currentPtsUs) / dur, 0), 1))
            let playheadX = progress * w
            let trackMidY: CGFloat = 18

            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(.white.opacity(0.18))
                    .frame(width: w, height: 7)
                    .position(x: w * 0.5, y: trackMidY)

                if playheadX > 0 {
                    Capsule()
                        .fill(.white.opacity(0.35))
                        .frame(width: playheadX, height: 7)
                        .position(x: playheadX * 0.5, y: trackMidY)
                }

                ForEach(segments.indices, id: \.self) { i in
                    let segment = segments[i]
                    let left = CGFloat(min(max(Double(segment.startPtsUs) / dur, 0), 1)) * w
                    let right = CGFloat(min(max(Double(segment.endPtsUs) / dur, 0), 1)) * w
                    let width = min(max(right - left, 6), w)
                    Capsule()
                        .fill(segmentColor(segment, active: activeOrdinal))
                        .frame(width: width, height: 7)
                        .position(x: min(left + width / 2, w - width / 2), y: trackMidY)
                }

                Capsule()
                    .fill(Color.white)
                    .frame(width: isScrubbingVideo ? 7 : 5, height: isScrubbingVideo ? 28 : 22)
                    .overlay(Capsule().stroke(dockBackground, lineWidth: 1.5))
                    .position(x: min(max(playheadX, 4), w - 4), y: trackMidY)
                    .animation(.easeOut(duration: 0.12), value: isScrubbingVideo)
            }
            .frame(width: w, height: 36)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !isScrubbingVideo {
                            isScrubbingVideo = true
                            if isPlaying {
                                player?.pause()
                                isPlaying = false
                            }
                        }
                        let frac = min(max(Double(value.location.x / w), 0), 1)
                        seekVideo(to: Int64((frac * dur).rounded()))
                    }
                    .onEnded { value in
                        let frac = min(max(Double(value.location.x / w), 0), 1)
                        seekVideo(to: Int64((frac * dur).rounded()))
                        isScrubbingVideo = false
                    }
            )
        }
        .frame(height: 36)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppText.string("jumps.playback.scrub", language: language))
        .accessibilityValue(VideoReviewReadout.clock(currentPtsUs, locale: locale))
        .accessibilityAdjustableAction { direction in
            let delta = direction == .increment ? 1 : -1
            if videoFrameTimesUs.isEmpty {
                isScrubbingVideo = true
                seekVideo(to: min(max(currentPtsUs + Int64(delta) * 1_000_000, 0), videoDurationUs))
                isScrubbingVideo = false
            } else {
                stepVideoFrame(by: delta)
            }
        }
        .accessibilityIdentifier("encoder.videoTimeline")
    }

    private func encoderCinemaRepSelector(active: Int) -> some View {
        let prefix = AppText.string("encoder.repPrefix", language: language).capitalized(with: locale)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                ForEach(analysis.repetitions, id: \.ordinal) { rep in
                    encoderCinemaRepPill(rep: rep, active: active, prefix: prefix, compact: false)
                }
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(analysis.repetitions, id: \.ordinal) { rep in
                            encoderCinemaRepPill(rep: rep, active: active, prefix: prefix, compact: true)
                                .id(rep.ordinal)
                        }
                    }
                }
                .onAppear { proxy.scrollTo(active, anchor: .center) }
                .onChange(of: active) { ordinal in
                    withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(ordinal, anchor: .center) }
                }
            }
        }
    }

    private func encoderCinemaRepPill(
        rep: EncoderRepetition,
        active: Int,
        prefix: String,
        compact: Bool
    ) -> some View {
        let selected = active == rep.ordinal
        return Button {
            selection.selectInPlace(repetitions: analysis.repetitions, ordinal: rep.ordinal)
            seekPlayer(toRep: rep)
        } label: {
            Text(verbatim: "\(prefix) \(rep.ordinal + 1)")
                .font(.caption.weight(selected ? .bold : .medium).monospacedDigit())
                .lineLimit(1)
                .foregroundStyle(selected ? theme.onPrimary : .white.opacity(0.75))
                .padding(.horizontal, 11)
                .frame(maxWidth: compact ? nil : .infinity, minHeight: 36)
                .background(selected ? theme.primary : .white.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(selected ? Color.clear : qualityColor(rep.quality).opacity(0.45), lineWidth: 1)
                )
                .fixedSize(horizontal: compact, vertical: false)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func encoderCinemaRepBar(rep: EncoderRepetition) -> some View {
        let reps = analysis.repetitions
        let idx = reps.firstIndex(where: { $0.ordinal == rep.ordinal }) ?? 0
        let prevRep = idx > 0 ? reps[idx - 1] : nil
        let nextRep = idx + 1 < reps.count ? reps[idx + 1] : nil
        let isBest = rep.ordinal == insights.bestRepOrdinal
        let loss = isBest ? nil : repVelocityLossPercent(for: rep)
        let mcvPrefix = isSpanish ? "VCM " : "MCV "
        let mpvPrefix = AppText.string("encoder.mpvShort", language: language) + " "
        let parts: [String] = [
            rep.metric(.mcv)?.value.map { "\(mcvPrefix)\(speedText($0))" },
            rep.metric(.mpv)?.value.map { "\(mpvPrefix)\(speedText($0))" },
            rep.metric(.peakVelocity)?.value.map { "PV \(speedText($0))" },
            rep.metric(.rom)?.value.map { "ROM \(formattedEncoderDisplacement($0, unit: units.encoderDisplacement, locale: locale).combined)" },
        ].compactMap { $0 }

        return HStack(spacing: OpenJumpSpacing.xs) {
            Button {
                if let prevRep {
                    selection.selectInPlace(repetitions: reps, ordinal: prevRep.ordinal)
                    seekPlayer(toRep: prevRep)
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
                    .foregroundStyle(prevRep != nil ? .white : .white.opacity(0.28))
            }
            .buttonStyle(.plain)
            .disabled(prevRep == nil)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: "Rep #\(rep.ordinal + 1)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                    if isBest {
                        Text(AppText.string("encoder.bestBadge", language: language))
                            .font(.caption2.bold())
                            .foregroundStyle(theme.onPrimary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(theme.primary, in: Capsule())
                    } else if let loss, loss > 0.05 {
                        let color = severityColor(loss < 15 ? .low : (loss < 25 ? .moderate : .high))
                        Text(verbatim: "-\(EncoderParse.format(loss, locale: locale, decimals: 1))%")
                            .font(.caption2.bold().monospacedDigit())
                            .foregroundStyle(color)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(color.opacity(0.18), in: Capsule())
                    } else {
                        Text(AppText.string(qualityKey(rep.quality), language: language))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(qualityColor(rep.quality))
                    }
                }
                if !parts.isEmpty {
                    Text(verbatim: parts.joined(separator: " · "))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                if let nextRep {
                    selection.selectInPlace(repetitions: reps, ordinal: nextRep.ordinal)
                    seekPlayer(toRep: nextRep)
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
                    .foregroundStyle(nextRep != nil ? .white : .white.opacity(0.28))
            }
            .buttonStyle(.plain)
            .disabled(nextRep == nil)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func resetVideoZoom() {
        videoZoom = 1.0
        videoLastZoom = 1.0
        videoPan = .zero
        videoLastPan = .zero
        videoPinching = false
        videoDidPinch = false
        videoDragging = false
    }

    private func segmentColor(_ segment: EncoderTimelineRepSegment, active: Int?) -> Color {
        if segment.ordinal == active { return accentColor }
        switch segment.quality {
        case .valid: return accentColor.opacity(0.48)
        case .uncertain: return theme.warning.opacity(0.68)
        case .invalid: return theme.error.opacity(0.55)
        }
    }

    private func toggleVideoPlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
        } else {
            if videoDurationUs > 0 && currentPtsUs >= videoDurationUs - 50_000 {
                seekVideo(to: 0)
            }
            player.defaultRate = playbackRate
            player.rate = playbackRate
        }
        isPlaying.toggle()
    }

    private func repHeaderCard(rep: EncoderRepetition, seekVideo: Bool) -> some View {
        let reps = analysis.repetitions
        let idx = reps.firstIndex(where: { $0.ordinal == rep.ordinal }) ?? 0
        let prevRep = idx > 0 ? reps[idx - 1] : nil
        let nextRep = idx + 1 < reps.count ? reps[idx + 1] : nil
        let isBest = rep.ordinal == insights.bestRepOrdinal
        let loss = isBest ? nil : repVelocityLossPercent(for: rep)

        return HStack(spacing: OpenJumpSpacing.xs) {
            Button {
                if let prevRep {
                    selection.selectInPlace(repetitions: reps, ordinal: prevRep.ordinal)
                    if seekVideo { seekPlayer(toRep: prevRep) }
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .foregroundStyle(prevRep != nil ? theme.onSurface : theme.onSurfaceVariant.opacity(0.35))
            }
            .buttonStyle(.plain)
            .disabled(prevRep == nil)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: "Rep #\(rep.ordinal + 1)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(theme.onSurface)
                    if isBest {
                        Text(AppText.string("encoder.bestBadge", language: language))
                            .font(.caption2.bold())
                            .foregroundStyle(theme.onPrimary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(theme.primary, in: Capsule())
                    } else if let loss, loss > 0.05 {
                        let color = severityColor(loss < 15 ? .low : (loss < 25 ? .moderate : .high))
                        Text(verbatim: "-\(EncoderParse.format(loss, locale: locale, decimals: 1))%")
                            .font(.caption2.bold().monospacedDigit())
                            .foregroundStyle(color)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(color.opacity(0.14), in: Capsule())
                    } else {
                        Text(AppText.string(qualityKey(rep.quality), language: language))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(qualityColor(rep.quality))
                    }
                }
                let mcvPrefix = isSpanish ? "VCM " : "MCV "
                let mpvPrefix = AppText.string("encoder.mpvShort", language: language) + " "
                let parts: [String] = [
                    rep.metric(.mcv)?.value.map { "\(mcvPrefix)\(speedText($0))" },
                    rep.metric(.mpv)?.value.map { "\(mpvPrefix)\(speedText($0))" },
                    rep.metric(.peakVelocity)?.value.map { "PV \(speedText($0))" },
                    rep.metric(.rom)?.value.map { "ROM \(formattedEncoderDisplacement($0, unit: units.encoderDisplacement, locale: locale).combined)" },
                ].compactMap { $0 }
                if !parts.isEmpty {
                    Text(verbatim: parts.joined(separator: " · "))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(theme.onSurfaceVariant)
                        .lineLimit(seekVideo ? nil : 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                if let nextRep {
                    selection.selectInPlace(repetitions: reps, ordinal: nextRep.ordinal)
                    if seekVideo { seekPlayer(toRep: nextRep) }
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .foregroundStyle(nextRep != nil ? theme.onSurface : theme.onSurfaceVariant.opacity(0.35))
            }
            .buttonStyle(.plain)
            .disabled(nextRep == nil)
        }
        .padding(.horizontal, OpenJumpSpacing.xs)
        .padding(.vertical, 8)
        .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.outlineVariant.opacity(0.45), lineWidth: 1))
    }

    private var repPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: OpenJumpSpacing.xs) {
                ForEach(analysis.repetitions, id: \.ordinal) { rep in
                    let selected = rep.ordinal == activeRepetition?.ordinal
                    Button {
                        selection.selectInPlace(repetitions: analysis.repetitions, ordinal: rep.ordinal)
                    } label: {
                        Text(verbatim: "#\(rep.ordinal + 1)")
                            .font(.subheadline.weight(selected ? .bold : .medium).monospacedDigit())
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(selected ? theme.primary : theme.surfaceContainerHigh, in: Capsule())
                            .foregroundStyle(selected ? theme.onPrimary : theme.onSurfaceVariant)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func videoRepSelector(active: Int) -> some View {
        let prefix = AppText.string("encoder.repPrefix", language: language).capitalized(with: locale)
        let buttons = HStack(spacing: OpenJumpSpacing.xs) {
            ForEach(analysis.repetitions, id: \.ordinal) { rep in
                let selected = active == rep.ordinal
                Button {
                    selection.selectInPlace(repetitions: analysis.repetitions, ordinal: rep.ordinal)
                    seekPlayer(toRep: rep)
                } label: {
                    Text(verbatim: "\(prefix) \(rep.ordinal + 1)")
                        .font(.subheadline.weight(selected ? .bold : .medium).monospacedDigit())
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(selected ? theme.primary : theme.onSurfaceVariant)
                        .background(selected ? theme.primaryContainer.opacity(0.55) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 13))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .id(rep.ordinal)
            }
        }
        return ViewThatFits(in: .horizontal) {
            buttons
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) { buttons }
                    .onAppear { proxy.scrollTo(active, anchor: .center) }
                    .onChange(of: active) { ordinal in
                        withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(ordinal, anchor: .center) }
                    }
            }
        }
    }

    private var playbackTimelineKey: String {
        "\(analysis.samples.count)|\(analysis.samples.first?.sourcePtsUs ?? -1)|\(analysis.samples.last?.sourcePtsUs ?? -1)|\(videoExportContext?.timeline != nil)"
    }

    private func rebuildPlaybackTimeline() {
        if let built = try? TrajectoryTimeline(samples: analysis.samples.map {
            TrajectorySample(
                ptsUs: $0.sourcePtsUs,
                point: $0.rawPixelPoint,
                velocityMps: $0.velocityYMps,
                status: $0.trackingStatus
            )
        }) {
            playbackTimeline = built
        } else if let fallback = videoExportContext?.timeline {
            playbackTimeline = fallback
        }
    }

    private var resolvedVideoPresentationSize: CGSize? {
        if let ctxSize = videoExportContext?.presentationSize, ctxSize.width > 1, ctxSize.height > 1 {
            return CGSize(width: ctxSize.width, height: ctxSize.height)
        }
        if let inspection = videoInspection, inspection.width > 0, inspection.height > 0 {
            return CGSize(width: inspection.width, height: inspection.height)
        }
        if let itemSize = player?.currentItem?.presentationSize, itemSize.width > 1, itemSize.height > 1 {
            return itemSize
        }
        return nil
    }

    private func ensurePlayerLoaded() {
        guard player == nil, let url = localVideoURL else { return }
        let newPlayer = AVPlayer(url: url)
        player = newPlayer
        if currentPtsUs > 0 {
            let target = videoInspection?.seekTime(forPtsUs: currentPtsUs)
                ?? CMTime(value: JumpReviewTimeline.fallbackSeekPtsUs(for: currentPtsUs), timescale: 1_000_000)
            newPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        let fallbackUs = analysis.samples.last?.sourcePtsUs ?? 0
        Task {
            let asset = AVURLAsset(url: url)
            let loadedUs: Int64
            if let duration = try? await asset.load(.duration), duration.isValid, !duration.isIndefinite, duration.isNumeric {
                let sec = CMTimeGetSeconds(duration)
                loadedUs = (sec.isFinite && sec > 0) ? Int64((sec * 1_000_000.0).rounded()) : fallbackUs
            } else {
                loadedUs = fallbackUs
            }
            let inspection = await EncoderVideoTracker.inspectVideo(url: url)
            await MainActor.run {
                videoDurationUs = loadedUs
                videoInspection = inspection
                videoFrameTimesUs = inspection?.frameTimesUs ?? []
            }
        }
    }

    private func stepVideoFrame(by delta: Int) {
        guard let player,
              let target = FrameNavigation.steppedPtsUs(
                  currentPtsUs: currentPtsUs, frameTimesUs: videoFrameTimesUs, by: delta
              ) else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        }
        seekVideo(to: target)
    }

    /// Coalesced zero-tolerance seek (QA1820 chase) using exact track
    /// CMTimes so timescale-600 frames never stall or double-jump, and rapid
    /// scrub/±10 taps step smoothly without cancelling active decodes.
    private func seekVideo(to targetPtsUs: Int64) {
        guard let player else { return }
        pendingVideoSeekPtsUs = targetPtsUs
        currentPtsUs = targetPtsUs
        if videoSeekInFlight {
            queuedVideoSeekPtsUs = targetPtsUs
            return
        }
        dispatchVideoSeek(to: targetPtsUs, player: player)
    }

    private func dispatchVideoSeek(to targetPtsUs: Int64, player: AVPlayer) {
        let token = videoSeekToken
        let time = videoInspection?.seekTime(forPtsUs: targetPtsUs)
            ?? CMTime(value: JumpReviewTimeline.fallbackSeekPtsUs(for: targetPtsUs), timescale: 1_000_000)
        videoSeekInFlight = true
        player.seek(
            to: time,
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { finished in
            Task { @MainActor in
                guard videoSeekToken == token, self.player === player else { return }
                videoSeekInFlight = false
                if let next = queuedVideoSeekPtsUs {
                    queuedVideoSeekPtsUs = nil
                    dispatchVideoSeek(to: next, player: player)
                    return
                }
                pendingVideoSeekPtsUs = nil
                if finished {
                    currentPtsUs = targetPtsUs
                }
            }
        }
    }

    private func seekPlayer(toRep rep: EncoderRepetition) {
        guard player != nil, !analysis.samples.isEmpty else { return }
        let idx = min(max(rep.startSample, 0), max(analysis.samples.count - 1, 0))
        seekVideo(to: analysis.samples[idx].sourcePtsUs)
    }

    private var saveBar: some View {
        HStack(spacing: OpenJumpSpacing.md) {
            OpenJumpPrimaryButton(
                title: AppText.string(isSaved ? "encoder.saved" : "encoder.save", language: language),
                systemImage: isSaved ? "checkmark.circle.fill" : "square.and.arrow.down",
                disabled: saving || isSaved || !canSave
            ) {
                onSave?()
            }
            .accessibilityIdentifier("encoder.save")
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

    private func openEditSheet() {
        editFieldFocused = nil
        editOriginalLoadKg = analysis.setup.loadKg
        editLoadText = EncoderLoadInput.formatKilograms(
            analysis.setup.loadKg,
            massUnit: state.preferences.units.mass,
            locale: locale
        )
        editNotesText = initialNotes
        editSheetDetent = .medium
        showEditSheet = true
    }

    private var editLoadIsInvalid: Bool {
        EncoderLoadInput.parseKilograms(
            editLoadText,
            massUnit: state.preferences.units.mass,
            locale: locale,
            unchangedCanonicalKg: editOriginalLoadKg
        ) == nil
    }

    private var editLoadNotesSheet: some View {
        NavigationStack {
            Form {
                Section(AppText.string("encoder.edit.title", language: language)) {
                    LabeledContent(isPounds ? "lb" : "kg") {
                        TextField(
                            "",
                            text: $editLoadText,
                            prompt: Text("0").foregroundColor(theme.onSurfaceVariant)
                        )
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.decimalPad)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .foregroundStyle(theme.onSurface)
                            .tint(theme.primary)
                            .focused($editFieldFocused, equals: .load)
                            .accessibilityIdentifier("encoder.edit.load")
                    }
                    if editLoadIsInvalid {
                        Text(AppText.string("encoder.loadInvalid", language: language))
                            .font(.footnote)
                            .foregroundStyle(theme.error)
                            .accessibilityIdentifier("encoder.edit.load.error")
                    }
                    TextField(
                        "",
                        text: $editNotesText,
                        prompt: Text(AppText.string("encoder.edit.notes", language: language))
                            .foregroundColor(theme.onSurfaceVariant),
                        axis: .vertical
                    )
                        .lineLimit(3...6)
                        .foregroundStyle(theme.onSurface)
                        .tint(theme.primary)
                        .focused($editFieldFocused, equals: .notes)
                        .accessibilityIdentifier("encoder.edit.notes")
                }
                .listRowBackground(theme.surfaceContainerLow)
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .tint(theme.primary)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(AppText.string("encoder.edit.title", language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.cancel", language: language)) {
                        editFieldFocused = nil
                        showEditSheet = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppText.string("common.done", language: language)) {
                        guard let kg = EncoderLoadInput.parseKilograms(
                            editLoadText,
                            massUnit: state.preferences.units.mass,
                            locale: locale,
                            unchangedCanonicalKg: editOriginalLoadKg
                        ) else { return }
                        let trimmed = editNotesText.trimmingCharacters(in: .whitespacesAndNewlines)
                        editFieldFocused = nil
                        showEditSheet = false
                        onEditLoadAndNotes?(kg, trimmed.isEmpty ? nil : trimmed) { success in
                            if !success {
                                editErrorMessage = AppText.string("error.save", language: language)
                            }
                        }
                    }
                    .disabled(editLoadIsInvalid)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(AppText.string("common.done", language: language)) {
                        editFieldFocused = nil
                    }
                    .font(.body.weight(.semibold))
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $editSheetDetent)
        .presentationDragIndicator(.visible)
        .onChange(of: editFieldFocused) { focused in
            if focused != nil {
                editSheetDetent = .large
            }
        }
    }

    @ViewBuilder
    private func repReasonsRow(_ rep: EncoderRepetition) -> some View {
        let reasons = EncoderQualityReasonCatalog.sortedReasons(for: rep)
        if !reasons.isEmpty {
            let reasonText = reasons.map { AppText.string($0.localizationKey, language: language) }.joined(separator: ", ")
            VStack(alignment: .leading, spacing: 3) {
                ForEach(reasons, id: \.self) { reason in
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: reason.isStructuralFailure ? "exclamationmark.triangle.fill" : "info.circle.fill")
                            .font(.caption2)
                            .accessibilityHidden(true)
                        Text(AppText.string(reason.localizationKey, language: language))
                            .font(.caption2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(qualityColor(rep.quality))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(qualityColor(rep.quality).opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AppText.string("encoder.quality.reasons", language: language) + ": " + reasonText)
            .accessibilityIdentifier("encoder.rep.\(rep.ordinal).reasons")
        }
    }

    @ViewBuilder
    private var qualityReasonsSummary: some View {
        let saved = analysis.repetitions.map { SavedEncoderRepetition($0) }
        let grouped = EncoderQualityReasonCatalog.reasonsByQuality(for: saved)
        let counts = Dictionary(
            uniqueKeysWithValues: EncoderQualityReasonCatalog.reasonCounts(for: saved).map {
                ($0.reason, $0.count)
            }
        )
        if !grouped.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(AppText.string("encoder.quality.reasons", language: language))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.onSurfaceVariant)
                ForEach(grouped, id: \.quality) { group in
                    let reasonText = group.reasons.map { reason -> String in
                        let text = AppText.string(reason.localizationKey, language: language)
                        let count = counts[reason] ?? 1
                        return count > 1 ? "\(text) ×\(count)" : text
                    }.joined(separator: ", ")
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(AppText.string(qualityKey(group.quality), language: language))
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(qualityColor(group.quality))
                        Text(reasonText)
                            .font(.caption2)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("encoder.qualityReasonsSummary")
        }
    }

    private func qualityKey(_ quality: RepetitionQuality) -> String {
        switch quality {
        case .valid: return "encoder.repValid"
        case .uncertain: return "encoder.repUncertain"
        case .invalid: return "encoder.repInvalid"
        }
    }

    private func qualityColor(_ quality: RepetitionQuality) -> Color {
        switch quality {
        case .valid: return theme.positive
        case .uncertain: return theme.warning
        case .invalid: return theme.error
        }
    }

    private func exportCSV() {
        guard let csv = try? EncoderCsvExport.write(samples: analysis.samples) else { return }
        cleanupShareTempFile()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openjump_encoder_samples_\(UUID().uuidString).csv")
        do {
            try Data(csv.utf8).write(to: url, options: [.atomic])
            tempShareURL = url
            sharedFile = ShareCardSheet.SharedPNGFile(url: url)
        } catch {
            // Fail closed.
        }
    }

    private func cleanupShareTempFile() {
        if let tempShareURL {
            try? FileManager.default.removeItem(at: tempShareURL)
            self.tempShareURL = nil
        }
    }
}

/// Hosts `AVPlayerLayer` and a transparent UIKit trajectory overlay inside a
/// single `UIView` container so the bar path is guaranteed to stay composited
/// above the video on tab switches, fullscreen transitions, and zoom/pan.
private struct EncoderVideoStageView: UIViewRepresentable {
    let player: AVPlayer?
    let timeline: TrajectoryTimeline?
    let ptsUs: Int64
    let presentationSize: CGSize?
    let zoom: CGFloat
    let pan: CGSize
    let accentColor: UIColor
    let eccentricColor: UIColor

    func makeUIView(context: Context) -> ContainerView {
        ContainerView()
    }

    func updateUIView(_ uiView: ContainerView, context: Context) {
        uiView.update(
            player: player,
            timeline: timeline,
            ptsUs: ptsUs,
            presentationSize: presentationSize,
            zoom: zoom,
            pan: pan,
            accentColor: accentColor,
            eccentricColor: eccentricColor
        )
    }

    static func dismantleUIView(_ uiView: ContainerView, coordinator: ()) {
        uiView.playerView.playerLayer.player = nil
    }

    final class ContainerView: UIView {
        let playerView = NativePlayerLayer.PlayerBackedView()
        let trailView = TrailOverlayView()
        private var currentZoom: CGFloat = 1
        private var currentPan: CGSize = .zero

        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true
            backgroundColor = .black
            isUserInteractionEnabled = false
            isMultipleTouchEnabled = true

            playerView.playerLayer.videoGravity = .resizeAspect
            playerView.backgroundColor = .black
            playerView.isUserInteractionEnabled = false
            addSubview(playerView)

            trailView.backgroundColor = .clear
            trailView.isOpaque = false
            trailView.isUserInteractionEnabled = false
            trailView.contentMode = .redraw
            addSubview(trailView)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            playerView.bounds = bounds
            playerView.center = CGPoint(x: bounds.midX, y: bounds.midY)
            applyPlayerTransform()
            trailView.frame = bounds
            bringSubviewToFront(trailView)
            trailView.setNeedsDisplay()
        }

        func update(
            player: AVPlayer?,
            timeline: TrajectoryTimeline?,
            ptsUs: Int64,
            presentationSize: CGSize?,
            zoom: CGFloat,
            pan: CGSize,
            accentColor: UIColor,
            eccentricColor: UIColor
        ) {
            if playerView.playerLayer.player !== player {
                playerView.playerLayer.player = player
            }
            currentZoom = zoom
            currentPan = pan
            applyPlayerTransform()

            trailView.player = player
            trailView.timeline = timeline
            trailView.ptsUs = ptsUs
            trailView.presentationSize = presentationSize
            trailView.zoom = zoom
            trailView.pan = pan
            trailView.accentColor = accentColor
            trailView.eccentricColor = eccentricColor
            bringSubviewToFront(trailView)
            trailView.setNeedsDisplay()
        }

        private func applyPlayerTransform() {
            playerView.transform = CGAffineTransform(translationX: currentPan.width, y: currentPan.height)
                .scaledBy(x: currentZoom, y: currentZoom)
        }
    }

    final class TrailOverlayView: UIView {
        weak var player: AVPlayer?
        var timeline: TrajectoryTimeline?
        var ptsUs: Int64 = 0
        var presentationSize: CGSize?
        var zoom: CGFloat = 1
        var pan: CGSize = .zero
        var accentColor: UIColor = .systemGreen
        var eccentricColor: UIColor = .systemBlue

        override func draw(_ rect: CGRect) {
            guard let context = UIGraphicsGetCurrentContext(),
                  let timeline,
                  rect.width > 0, rect.height > 0 else { return }

            let resolvedSize: CGSize? = {
                if let presentationSize, presentationSize.width > 1, presentationSize.height > 1 {
                    return presentationSize
                }
                if let itemSize = player?.currentItem?.presentationSize, itemSize.width > 1, itemSize.height > 1 {
                    return itemSize
                }
                return nil
            }()
            guard let resolvedSize else { return }

            let presW = resolvedSize.width
            let presH = resolvedSize.height
            let baseScale = min(rect.width / presW, rect.height / presH)
            let baseOffX = (rect.width - presW * baseScale) * 0.5
            let baseOffY = (rect.height - presH * baseScale) * 0.5
            let cx = rect.width * 0.5
            let cy = rect.height * 0.5

            let trail = timeline.trail(atSourcePtsUs: ptsUs, windowUs: 2_500_000)
            let points: [(point: CGPoint, velocityMps: Double?)] = trail.compactMap { s in
                guard let p = s.point, s.status != .lost else { return nil }
                let x0 = baseOffX + CGFloat(p.x) * baseScale
                let y0 = baseOffY + CGFloat(p.y) * baseScale
                let mapped = CGPoint(
                    x: cx + (x0 - cx) * zoom + pan.width,
                    y: cy + (y0 - cy) * zoom + pan.height
                )
                return (mapped, s.velocityMps)
            }
            guard !points.isEmpty else { return }

            let resolvedAccent = accentColor.resolvedColor(with: traitCollection)
            let resolvedEccentric = eccentricColor.resolvedColor(with: traitCollection)

            context.saveGState()
            context.setLineCap(.round)
            context.setLineJoin(.round)

            var headColor = resolvedAccent
            if points.count >= 2 {
                let denom = CGFloat(max(points.count - 1, 1))
                for i in 1..<points.count {
                    let prev = points[i - 1]
                    let curr = points[i]
                    let color: UIColor
                    if let v = curr.velocityMps, abs(v) >= 0.05 {
                        color = v < 0 ? resolvedEccentric : resolvedAccent
                    } else {
                        color = curr.point.y > prev.point.y ? resolvedEccentric : resolvedAccent
                    }
                    let t = CGFloat(i) / denom
                    let opacity = 0.22 + 0.78 * t
                    let width = 2.0 + 1.4 * t
                    context.setStrokeColor(color.withAlphaComponent(opacity).cgColor)
                    context.setLineWidth(width)
                    context.move(to: prev.point)
                    context.addLine(to: curr.point)
                    context.strokePath()
                    headColor = color
                }
            }

            if let last = points.last?.point {
                context.setStrokeColor(headColor.withAlphaComponent(0.7).cgColor)
                context.setLineWidth(1.5)
                context.strokeEllipse(in: CGRect(x: last.x - 9, y: last.y - 9, width: 18, height: 18))
                context.setFillColor(headColor.cgColor)
                context.fillEllipse(in: CGRect(x: last.x - 5, y: last.y - 5, width: 10, height: 10))
            }

            context.restoreGState()
        }
    }
}
#endif
