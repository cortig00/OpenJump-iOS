#if os(iOS)
import OpenJumpCore
import SwiftUI
import UIKit

enum VideoExportMode: String, Identifiable, CaseIterable {
    case image
    case video
    var id: String { rawValue }
}

/// One-shot request to present the unified share studio on a given tab.
/// Using an item-based sheet guarantees a freshly initialized tab state for
/// each entry point (toolbar Share opens Image; "Export video" opens Video).
struct VideoExportShareRequest: Identifiable, Equatable {
    let id = UUID()
    let mode: VideoExportMode
}

/// Jump-only clip bounds (source PTS of the first and last marked events).
struct VideoExportJumpClip: Equatable, Sendable {
    let firstEventPtsUs: Int64
    let lastEventPtsUs: Int64
}

/// Default export scope selected when the studio opens.
enum VideoExportDefaultScope: Equatable, Sendable {
    case full
    case jumpOnly
    case bestRep
}

/// Everything the studio needs to preview and export one analyzed video
/// (Android `VideoExportSource` parity): source video, frame index for
/// frame-accurate clip scopes, rich HUD spec, optional trajectory and
/// encoder repetition candidates.
struct VideoExportContext {
    let url: URL
    /// Container duration in µs (clip bounds are absolute source PTS).
    let durationUs: Int64
    /// Absolute source PTS of time zero (first frame PTS; 0 when unknown).
    let sourceStartUs: Int64
    let presentationSize: (width: Int, height: Int)
    let timeline: TrajectoryTimeline?
    let frameIndex: VideoFrameIndex?
    let hudSpec: VideoHudSpec?
    let jumpClip: VideoExportJumpClip?
    let encoderClips: [VideoExportRepClipSelection]
    let trackedFirstFrameIndex: Int?
    let trackedLastFrameIndex: Int?
    let defaultScope: VideoExportDefaultScope
    /// Contextual frame used for the preview (mid-flight / mid-rep).
    let previewPtsUs: Int64?
    let suggestedFileName: String
    let isEncoder: Bool

    var hasTrajectory: Bool { timeline != nil }

    init(
        url: URL,
        durationUs: Int64,
        sourceStartUs: Int64 = 0,
        presentationSize: (width: Int, height: Int),
        timeline: TrajectoryTimeline? = nil,
        frameIndex: VideoFrameIndex? = nil,
        hudSpec: VideoHudSpec? = nil,
        jumpClip: VideoExportJumpClip? = nil,
        encoderClips: [VideoExportRepClipSelection] = [],
        trackedFirstFrameIndex: Int? = nil,
        trackedLastFrameIndex: Int? = nil,
        defaultScope: VideoExportDefaultScope = .full,
        previewPtsUs: Int64? = nil,
        suggestedFileName: String = "openjump_video.mp4",
        isEncoder: Bool = false
    ) {
        self.url = url
        self.durationUs = durationUs
        self.sourceStartUs = sourceStartUs
        self.presentationSize = presentationSize
        self.timeline = timeline
        self.frameIndex = frameIndex
        self.hudSpec = hudSpec
        self.jumpClip = jumpClip
        self.encoderClips = encoderClips
        self.trackedFirstFrameIndex = trackedFirstFrameIndex
        self.trackedLastFrameIndex = trackedLastFrameIndex
        self.defaultScope = defaultScope
        self.previewPtsUs = previewPtsUs
        self.suggestedFileName = suggestedFileName
        self.isEncoder = isEncoder
    }
}

final class VideoExportProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Double = 0
    func set(_ value: Double) { lock.lock(); stored = value; lock.unlock() }
    var value: Double { lock.lock(); defer { lock.unlock() }; return stored }
}

// MARK: - Preview renderer

/// Renders a single contextual frame with the exact same HUD/trajectory
/// renderer as the MP4 export (Android studio preview parity: a composite
/// frame, not video playback).
enum VideoExportPreviewRenderer {
    static let maxPreviewEdge: CGFloat = 960

    static func render(
        baseImage: UIImage,
        context: VideoExportContext,
        options: VideoExportOptions,
        previewPtsUs: Int64,
        clipStartUs: Int64,
        colorblindMode: Bool
    ) -> UIImage? {
        let aspect = CGFloat(max(context.presentationSize.width, 1)) / CGFloat(max(context.presentationSize.height, 1))
        let width: CGFloat
        let height: CGFloat
        if aspect >= 1 {
            width = maxPreviewEdge
            height = (width / aspect).rounded()
        } else {
            height = maxPreviewEdge
            width = (height * aspect).rounded()
        }
        let targetSize = CGSize(width: max(width, 2), height: max(height, 2))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let logo = AppResources.image(named: "ic_openjump_logo")
        return renderer.image { _ in
            baseImage.draw(in: CGRect(origin: .zero, size: targetSize))
            guard options.showTrajectory || options.showLogo || options.showHud else { return }
            let repStartsUs = context.hudSpec?.encoderReps.map(\.startPtsUs) ?? []
            let spec = context.hudSpec ?? VideoHudSpec(title: "", primaryLabel: "", primaryValue: "")
            let frameState = VideoHudResolver.frameState(spec: spec, atSourcePtsUs: previewPtsUs)
            if let context2D = UIGraphicsGetCurrentContext() {
                UIGraphicsPushContext(context2D)
                VideoHudRenderer.drawOverlays(
                    videoWidth: Int(targetSize.width),
                    videoHeight: Int(targetSize.height),
                    presentationSize: CGSize(width: context.presentationSize.width, height: context.presentationSize.height),
                    spec: spec,
                    frameState: frameState,
                    options: options,
                    logo: logo,
                    timeline: context.timeline,
                    sourcePtsUs: previewPtsUs,
                    clipStartUs: clipStartUs,
                    repStartsUs: repStartsUs,
                    colorblind: colorblindMode
                )
                UIGraphicsPopContext()
            }
        }
    }
}

// MARK: - Studio section

/// Reusable video export studio: contextual composite preview, Android-parity
/// overlay options, frame-accurate clip scopes, and the export state machine
/// (indexing/exporting/validating → ready → share/save/regenerate).
struct VideoExportStudioSection: View {
    let language: AppLanguage
    let locale: Locale
    let colorblindMode: Bool
    let context: VideoExportContext
    @Binding var lightTheme: Bool
    var onBusyChange: (Bool) -> Void = { _ in }

    @Environment(\.openJumpTheme) private var theme

    private enum Phase: Equatable {
        case idle
        case exporting
        case ready
        case error
    }

    @State private var showHud = true
    @State private var showLogo = true
    @State private var showTrajectory: Bool
    @State private var logoCorner: VideoOverlayCorner = .topLeft
    @State private var hudCorner: VideoOverlayCorner = .bottomLeft
    @State private var showLiveChart = true
    @State private var includeEstimatedPower = true
    @State private var includeAthleteName = false
    @State private var trajectoryMode: VideoTrajectoryMode = .perRep
    @State private var playbackRate: Double = 1.0
    @State private var jumpClipSelected: Bool
    @State private var repClipSelected: Bool
    @State private var selectedRepNumber: Int?

    @State private var previewImage: UIImage?
    @State private var previewLoading = true
    @State private var previewFailed = false
    @State private var phase: Phase = .idle
    @State private var progressValue: Double = 0
    @State private var exportedURL: URL?
    @State private var errorText: String?
    @State private var exportTask: Task<Void, Never>?
    @State private var exportToken: UInt64 = 0
    @State private var showShareSheet = false
    @State private var showSavePicker = false

    init(
        language: AppLanguage,
        locale: Locale,
        colorblindMode: Bool,
        context: VideoExportContext,
        lightTheme: Binding<Bool>,
        onBusyChange: @escaping (Bool) -> Void = { _ in }
    ) {
        self.language = language
        self.locale = locale
        self.colorblindMode = colorblindMode
        self.context = context
        self._lightTheme = lightTheme
        self.onBusyChange = onBusyChange
        let initialTrajectory = context.timeline != nil
        _showTrajectory = State(initialValue: initialTrajectory)
        _jumpClipSelected = State(initialValue: context.defaultScope == .jumpOnly)
        _repClipSelected = State(initialValue: context.defaultScope == .bestRep)
        let bestNumber = context.encoderClips.isEmpty ? nil : VideoExportClipSelector.bestRep(context.encoderClips)?.repNumber
        _selectedRepNumber = State(initialValue: bestNumber)
    }

    // MARK: Scopes

    private var jumpClipAvailable: Bool {
        context.jumpClip != nil && context.frameIndex != nil && resolvedJumpClipRange != nil
    }

    private var resolvedJumpClipRange: VideoExportClipRange? {
        guard let index = context.frameIndex, let clip = context.jumpClip,
              let range = VideoExportClipSelector.resolveJumpClip(
                  index: index, firstEventPtsUs: clip.firstEventPtsUs, lastEventPtsUs: clip.lastEventPtsUs
              ) else { return nil }
        let start = VideoExportClipSelector.clipStartPtsUs(index: index, range: range)
        let end = VideoExportClipSelector.clipEndPtsUsExclusive(index: index, range: range)
        return VideoExportClipRange(startUs: start, endUs: end, durationUs: max(context.durationUs, end))
    }

    private var eligibleReps: [VideoExportRepClipSelection] {
        guard let index = context.frameIndex else { return [] }
        return context.encoderClips
            .sorted { $0.repNumber < $1.repNumber }
            .filter { selection in
                guard let range = VideoExportClipSelector.resolve(index: index, selection: selection) else {
                    return false
                }
                let start = VideoExportClipSelector.clipStartPtsUs(index: index, range: range)
                let end = VideoExportClipSelector.clipEndPtsUsExclusive(index: index, range: range)
                return VideoExportClipRange(startUs: start, endUs: end, durationUs: max(context.durationUs, end)) != nil
            }
    }

    private var bestRep: VideoExportRepClipSelection? {
        VideoExportClipSelector.bestRep(eligibleReps)
    }

    private var repClipAvailable: Bool {
        !eligibleReps.isEmpty && bestRep != nil
    }

    private var selectedRep: VideoExportRepClipSelection? {
        guard repClipSelected, repClipAvailable else { return nil }
        return eligibleReps.first { $0.repNumber == selectedRepNumber } ?? bestRep
    }

    private var trackedClipRange: VideoExportClipRange? {
        guard context.isEncoder, let index = context.frameIndex,
              let first = context.trackedFirstFrameIndex, let last = context.trackedLastFrameIndex,
              let range = VideoExportClipSelector.resolveTrackedRange(
                  index: index, firstFrameIndex: first, lastFrameIndex: last
              ) else { return nil }
        let start = VideoExportClipSelector.clipStartPtsUs(index: index, range: range)
        let end = VideoExportClipSelector.clipEndPtsUsExclusive(index: index, range: range)
        return VideoExportClipRange(startUs: start, endUs: end, durationUs: max(context.durationUs, end))
    }

    private var resolvedRepClipRange: VideoExportClipRange? {
        guard let index = context.frameIndex, let selection = selectedRep,
              let range = VideoExportClipSelector.resolve(index: index, selection: selection) else { return nil }
        let start = VideoExportClipSelector.clipStartPtsUs(index: index, range: range)
        let end = VideoExportClipSelector.clipEndPtsUsExclusive(index: index, range: range)
        return VideoExportClipRange(startUs: start, endUs: end, durationUs: max(context.durationUs, end))
    }

    /// Effective frame-resolved clip window. Jump-only and rep clips strict;
    /// encoder full-set trims to the tracked range when it covers only part
    /// of the video (Android tracked range default).
    private var effectiveClipRange: VideoExportClipRange? {
        if repClipSelected, let range = resolvedRepClipRange { return range }
        if !context.isEncoder, jumpClipSelected, let range = resolvedJumpClipRange { return range }
        if context.isEncoder, !repClipSelected, let range = trackedClipRange { return range }
        return nil
    }

    private var effectiveDurationSec: Double {
        Double(effectiveClipRange?.durationUs ?? context.durationUs) / 1_000_000.0
    }

    private var previewPtsUs: Int64 {
        if let selection = selectedRep {
            return min(max((selection.startPtsUs + selection.endPtsUs) / 2, 0), max(context.durationUs - 1, 0))
        }
        return min(max(context.previewPtsUs ?? context.sourceStartUs, 0), max(context.durationUs - 1, 0))
    }

    private var clipStartUs: Int64 {
        effectiveClipRange?.startUs ?? 0
    }

    private var currentOptions: VideoExportOptions {
        VideoExportOptions(
            showHud: showHud && context.hudSpec != nil,
            showTrajectory: showTrajectory && context.timeline != nil,
            showLogo: showLogo,
            colorblindMode: colorblindMode,
            clipRange: effectiveClipRange,
            logoCorner: logoCorner,
            hudCorner: hudCorner,
            trajectoryMode: trajectoryMode,
            showLiveChart: showLiveChart,
            includeEstimatedPower: includeEstimatedPower,
            includeAthleteName: includeAthleteName,
            lightTheme: lightTheme,
            playbackRate: playbackRate
        )
    }

    private var hasAnyLayer: Bool {
        showLogo || (showHud && context.hudSpec != nil) || (showTrajectory && context.timeline != nil)
    }

    private var previewKey: String {
        [
            "\(previewPtsUs)",
            "\(clipStartUs)",
            "\(showHud)", "\(showLogo)", "\(showTrajectory)",
            logoCorner.rawValue, hudCorner.rawValue, trajectoryMode.rawValue,
            "\(showLiveChart)", "\(includeEstimatedPower)", "\(includeAthleteName)",
            "\(lightTheme)", "\(colorblindMode)", "\(repClipSelected)", "\(selectedRepNumber ?? -1)",
            "\(jumpClipSelected)",
        ].joined(separator: "|")
    }

    /// Export-affecting key. Preview stays rate-free (the still preview is
    /// source-keyed), but speed changes must invalidate a ready export so
    /// Share/Save never hands out a 1× file after the UI shows 0.5× (or vice
    /// versa).
    private var exportKey: String { previewKey + "|rate=\(playbackRate)" }

    /// Source duration the engine will export (clip range length or full clip).
    private var sourceExportDurationUs: Int64 {
        if let range = effectiveClipRange {
            return max(range.endUs - range.startUs, 1)
        }
        return max(context.durationUs, 1)
    }

    private var outputExportDurationSec: Double {
        Double(PlaybackSpeed.outputDurationUs(
            sourceDurationUs: sourceExportDurationUs, rate: playbackRate
        )) / 1_000_000.0
    }

    private var slowMotionTooLong: Bool {
        PlaybackSpeed.outputDurationUs(
            sourceDurationUs: sourceExportDurationUs, rate: playbackRate
        ) > VideoExportValidator.maxDurationUs
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            previewCard
            optionsCard
            if jumpClipAvailable || repClipAvailable {
                scopeCard
            }
            exportCard
        }
        .task(id: previewKey) { await updatePreview() }
        .onChange(of: exportKey) { _ in
            if phase == .ready { invalidateReadyExport() }
        }
        .onDisappear {
            exportTask?.cancel()
            exportTask = nil
            onBusyChange(false)
            cleanupExportedFile()
        }
        .sheet(isPresented: $showShareSheet) {
            if let exportedURL {
                ShareActivityView(items: [exportedURL])
            }
        }
        .sheet(isPresented: $showSavePicker) {
            if let exportedURL {
                DocumentExporterView(url: exportedURL, onFinish: { showSavePicker = false })
            }
        }
    }

    // MARK: Preview

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            HStack(spacing: OpenJumpSpacing.sm) {
                Label(AppText.string("videoExport.preview.title", language: language), systemImage: "play.rectangle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                Spacer()
                if effectiveClipRange != nil {
                    Text(verbatim: formattedSeconds(effectiveDurationSec))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(theme.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(theme.primary.opacity(0.12), in: Capsule())
                        .accessibilityIdentifier("videoExport.scopeDuration")
                }
            }
            ZStack {
                RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
                    .fill(theme.surfaceContainerHigh)
                if let previewImage {
                    Image(uiImage: previewImage)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous))
                        .accessibilityLabel(AppText.string("videoExport.preview.title", language: language))
                        .accessibilityIdentifier("videoExport.preview")
                } else if previewFailed {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.title2)
                            .foregroundStyle(theme.warning)
                        Text(AppText.string("videoExport.previewFailed", language: language))
                            .font(.footnote)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                    .accessibilityIdentifier("videoExport.previewFailed")
                } else {
                    ProgressView()
                        .accessibilityIdentifier("videoExport.previewLoading")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 200, maxHeight: 340)
            .accessibilityIdentifier("videoExport.previewContainer")
        }
        .padding(OpenJumpSpacing.md)
        .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
                .stroke(theme.outlineVariant.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: Options

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(AppText.string("videoExport.theme", language: language))
                    .font(.subheadline)
                    .foregroundStyle(theme.onSurfaceVariant)
                Spacer()
                Picker(AppText.string("videoExport.theme", language: language), selection: $lightTheme) {
                    Text(AppText.string("videoExport.themeLight", language: language)).tag(true)
                    Text(AppText.string("videoExport.themeDark", language: language)).tag(false)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 170)
                .disabled(isBusy)
                .accessibilityIdentifier("videoExport.theme")
            }
            Divider().overlay(theme.outlineVariant.opacity(0.3))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(AppText.string("playback.speed", language: language))
                        .font(.subheadline)
                        .foregroundStyle(theme.onSurfaceVariant)
                    Spacer(minLength: 8)
                    Picker(AppText.string("playback.speed", language: language), selection: $playbackRate) {
                        ForEach(PlaybackSpeed.supportedRates, id: \.self) { rate in
                            Text(verbatim: PlaybackSpeed.label(rate, locale: locale)).tag(rate)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 190)
                    .disabled(isBusy)
                    .accessibilityValue(
                        playbackRate != 1.0
                            ? "\(PlaybackSpeed.label(playbackRate, locale: locale)) — \(AppText.string("videoExport.slowMotionSilent", language: language))"
                            : PlaybackSpeed.label(1.0, locale: locale)
                    )
                    .accessibilityIdentifier("videoExport.playbackRate")
                }
                if playbackRate != 1.0 || slowMotionTooLong {
                    Text(verbatim: String(
                        format: AppText.string("videoExport.outputDuration", language: language),
                        outputExportDurationSec.formatted(
                            .number.precision(.fractionLength(2)).locale(locale)
                        )
                    ))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(slowMotionTooLong ? theme.error : theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("videoExport.outputDuration")
                }
                if playbackRate != 1.0 {
                    Text(AppText.string("videoExport.slowMotionSilent", language: language))
                        .font(.caption2)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("videoExport.slowMotionSilent")
                }
                if slowMotionTooLong {
                    Text(AppText.string("videoExport.slowMotionTooLong", language: language))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(theme.error)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("videoExport.slowMotionTooLong")
                }
            }
            Divider().overlay(theme.outlineVariant.opacity(0.3))
            toggleRow("videoExport.showLogo", isOn: $showLogo, id: "videoExport.showLogo")
            if showLogo {
                cornerPicker(titleKey: "videoExport.logoPosition", selection: $logoCorner, idPrefix: "videoExport.logoCorner")
            }
            Divider().overlay(theme.outlineVariant.opacity(0.3))
            toggleRow("videoExport.showHud", isOn: $showHud, id: "videoExport.showHud")
                .disabled(context.hudSpec == nil)
            if showHud, context.hudSpec != nil {
                cornerPicker(titleKey: "videoExport.hudPosition", selection: $hudCorner, idPrefix: "videoExport.hudCorner")
                if context.hudSpec?.hasLiveTelemetryChart == true {
                    Divider().overlay(theme.outlineVariant.opacity(0.3))
                    toggleRow("videoExport.showLiveChart", isOn: $showLiveChart, id: "videoExport.showLiveChart")
                }
                if context.hudSpec?.hasEstimatedPower == true {
                    Divider().overlay(theme.outlineVariant.opacity(0.3))
                    toggleRow("videoExport.includeEstimatedPower", isOn: $includeEstimatedPower, id: "videoExport.includeEstimatedPower")
                }
            }
            if context.hasTrajectory {
                Divider().overlay(theme.outlineVariant.opacity(0.3))
                toggleRow("videoExport.showTrajectory", isOn: $showTrajectory, id: "videoExport.showTrajectory")
                if showTrajectory, let spec = context.hudSpec, spec.encoderReps.count >= 2, !repClipSelected {
                    HStack(spacing: 8) {
                        Text(AppText.string("videoExport.trajectoryMode", language: language))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                        Spacer()
                        Picker("", selection: $trajectoryMode) {
                            Text(AppText.string("videoExport.trajectoryPerRep", language: language)).tag(VideoTrajectoryMode.perRep)
                            Text(AppText.string("videoExport.trajectoryFullSet", language: language)).tag(VideoTrajectoryMode.fullSet)
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 190)
                        .disabled(isBusy)
                        .accessibilityIdentifier("videoExport.trajectoryMode")
                    }
                }
            }
            if (context.hudSpec?.athleteName ?? "").isEmpty == false {
                Divider().overlay(theme.outlineVariant.opacity(0.3))
                toggleRow("videoExport.includeAthlete", isOn: $includeAthleteName, id: "videoExport.includeAthlete")
            }
        }
        .padding(OpenJumpSpacing.md)
        .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
                .stroke(theme.outlineVariant.opacity(0.35), lineWidth: 1)
        )
    }

    private func toggleRow(_ titleKey: String, isOn: Binding<Bool>, id: String) -> some View {
        Toggle(isOn: isOn) {
            Text(AppText.string(titleKey, language: language))
                .font(.subheadline)
                .foregroundStyle(theme.onSurface)
        }
        .disabled(isBusy)
        .accessibilityIdentifier(id)
    }

    private func cornerPicker(titleKey: String, selection: Binding<VideoOverlayCorner>, idPrefix: String) -> some View {
        HStack(spacing: 8) {
            Text(AppText.string(titleKey, language: language))
                .font(.caption)
                .foregroundStyle(theme.onSurfaceVariant)
            Spacer(minLength: 8)
            ForEach(VideoOverlayCorner.allCases, id: \.self) { corner in
                let selected = selection.wrappedValue == corner
                Button {
                    selection.wrappedValue = corner
                } label: {
                    Text(verbatim: cornerGlyph(corner))
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 38, height: 36)
                        .background(selected ? theme.primary : theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(selected ? theme.onPrimary : theme.onSurfaceVariant)
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
                .accessibilityLabel(AppText.string(cornerLabelKey(corner), language: language))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("\(idPrefix).\(corner.rawValue.lowercased())")
            }
        }
    }

    private func cornerGlyph(_ corner: VideoOverlayCorner) -> String {
        switch corner {
        case .topLeft: return "↖"
        case .topRight: return "↗"
        case .bottomLeft: return "↙"
        case .bottomRight: return "↘"
        }
    }

    private func cornerLabelKey(_ corner: VideoOverlayCorner) -> String {
        switch corner {
        case .topLeft: return "videoExport.corner.topLeft"
        case .topRight: return "videoExport.corner.topRight"
        case .bottomLeft: return "videoExport.corner.bottomLeft"
        case .bottomRight: return "videoExport.corner.bottomRight"
        }
    }

    // MARK: Scope

    private var scopeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(AppText.string("videoExport.scope.title", language: language), systemImage: "scissors")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                Spacer()
                Text(verbatim: formattedSeconds(effectiveDurationSec))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.primary)
                    .accessibilityIdentifier("videoExport.clipDuration")
            }
            if context.isEncoder, repClipAvailable {
                HStack(spacing: 8) {
                    scopeButton(
                        title: scopeFullSetTitle,
                        selected: !repClipSelected,
                        id: "videoExport.scope.fullSet"
                    ) {
                        repClipSelected = false
                    }
                    scopeButton(
                        title: AppText.string(
                            eligibleReps.count >= 2 ? "videoExport.scope.chooseRep" : "videoExport.scope.bestRep",
                            language: language
                        ),
                        selected: repClipSelected,
                        id: "videoExport.scope.bestRep"
                    ) {
                        repClipSelected = true
                        if selectedRepNumber == nil || !eligibleReps.contains(where: { $0.repNumber == selectedRepNumber }) {
                            selectedRepNumber = bestRep?.repNumber
                        }
                    }
                }
                if repClipSelected {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(eligibleReps, id: \.repNumber) { candidate in
                                let isBest = candidate.repNumber == bestRep?.repNumber
                                let isSelected = (selectedRep?.repNumber ?? bestRep?.repNumber) == candidate.repNumber
                                Button {
                                    selectedRepNumber = candidate.repNumber
                                } label: {
                                    let mcv = candidate.mcvMps.map { EncoderParse.format($0, locale: locale, decimals: 2) + " m/s" } ?? ""
                                    Text(verbatim: "\(isBest ? "★ " : "")REP \(candidate.repNumber)\(mcv.isEmpty ? "" : " · \(mcv)")")
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 34)
                                        .background(isSelected ? theme.primary : theme.surfaceContainerHigh, in: Capsule())
                                        .foregroundStyle(isSelected ? theme.onPrimary : theme.onSurfaceVariant)
                                }
                                .buttonStyle(.plain)
                                .disabled(isBusy)
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                                .accessibilityIdentifier("videoExport.rep.\(candidate.repNumber)")
                            }
                        }
                    }
                    .accessibilityIdentifier("videoExport.repPicker")
                }
            } else if !context.isEncoder, jumpClipAvailable {
                HStack(spacing: 8) {
                    scopeButton(
                        title: AppText.string("videoExport.scope.jumpOnly", language: language),
                        selected: jumpClipSelected,
                        id: "videoExport.scope.jumpOnly"
                    ) {
                        jumpClipSelected = true
                    }
                    scopeButton(
                        title: AppText.string("videoExport.scope.full", language: language),
                        selected: !jumpClipSelected,
                        id: "videoExport.scope.full"
                    ) {
                        jumpClipSelected = false
                    }
                }
            } else if context.isEncoder {
                Text(AppText.string("videoExport.scope.fullSet", language: language))
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
            }
            if repClipSelected, let selection = selectedRep {
                Text(verbatim: "REP \(selection.repNumber) · \(formattedSeconds(Double(max(selection.endPtsUs - selection.startPtsUs, 0)) / 1_000_000.0))")
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
            } else if !context.isEncoder, jumpClipSelected, effectiveClipRange != nil {
                Text(AppText.string("videoExport.scope.jumpOnlyHint", language: language))
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
            }
        }
        .padding(OpenJumpSpacing.md)
        .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
                .stroke(theme.outlineVariant.opacity(0.35), lineWidth: 1)
        )
    }

    private var scopeFullSetTitle: String {
        if trackedClipRange != nil {
            return AppText.string("videoExport.scope.fullSetTrimmed", language: language)
        }
        return AppText.string("videoExport.scope.fullSet", language: language)
    }

    private func scopeButton(title: String, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(selected ? theme.primary : theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(selected ? theme.onPrimary : theme.onSurfaceVariant)
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    // MARK: Export actions

    private var exportCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !hasAnyLayer {
                Text(AppText.string("videoExport.noLayers", language: language))
                    .font(.footnote)
                    .foregroundStyle(theme.warning)
            }
            switch phase {
            case .exporting:
                ProgressView(value: progressValue)
                    .accessibilityIdentifier("videoExport.progress")
                HStack {
                    Text(verbatim: progressText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(theme.onSurfaceVariant)
                    Spacer()
                    Button(role: .destructive) {
                        cancelExport()
                    } label: {
                        Label(AppText.string("common.cancel", language: language), systemImage: "xmark.circle")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("videoExport.cancel")
                }
            case .ready:
                if let exportedURL {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(theme.positive)
                        Text(AppText.string("videoExport.readyVerified", language: language))
                            .font(.footnote)
                            .foregroundStyle(theme.onSurfaceVariant)
                        Spacer()
                        Text(verbatim: exportedURL.lastPathComponent)
                            .font(.caption2.monospaced())
                            .foregroundStyle(theme.onSurfaceVariant)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .accessibilityIdentifier("videoExport.readySummary")
                }
                OpenJumpPrimaryButton(
                    title: AppText.string("videoExport.shareAction", language: language),
                    systemImage: "square.and.arrow.up"
                ) {
                    showShareSheet = true
                }
                .accessibilityIdentifier("videoExport.share")
                HStack(spacing: 8) {
                    OpenJumpSecondaryButton(
                        title: AppText.string("videoExport.saveAction", language: language),
                        systemImage: "folder"
                    ) {
                        showSavePicker = true
                    }
                    .accessibilityIdentifier("videoExport.save")
                    Button {
                        startExport()
                    } label: {
                        Text(AppText.string("videoExport.regenerate", language: language))
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .padding(.horizontal, 8)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.primary)
                    .accessibilityIdentifier("videoExport.regenerate")
                }
            case .idle, .error:
                if let errorText {
                    Text(verbatim: errorText)
                        .font(.footnote)
                        .foregroundStyle(theme.error)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("videoExport.error")
                }
                OpenJumpPrimaryButton(
                    title: AppText.string("videoExport.export", language: language),
                    systemImage: "film",
                    disabled: !hasAnyLayer || previewFailed || isBusy || slowMotionTooLong
                ) {
                    startExport()
                }
                .accessibilityIdentifier("videoExport.export")
            }
        }
        .padding(OpenJumpSpacing.md)
        .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
                .stroke(theme.outlineVariant.opacity(0.35), lineWidth: 1)
        )
    }

    private var progressText: String {
        "\(Int((progressValue * 100).rounded())) %"
    }

    private var isBusy: Bool { phase == .exporting }

    private func formattedSeconds(_ seconds: Double) -> String {
        "\(seconds.formatted(.number.precision(.fractionLength(2)).locale(locale))) s"
    }

    // MARK: Preview + export operations

    @MainActor
    private func updatePreview() async {
        if previewImage == nil { previewLoading = true }
        previewFailed = false
        let targetPts = previewPtsUs
        let base = await EncoderVideoTracker.frameImage(url: context.url, atPtsUs: targetPts)
        guard !Task.isCancelled else { return }
        guard let base else {
            previewImage = nil
            previewFailed = true
            previewLoading = false
            return
        }
        let rendered = VideoExportPreviewRenderer.render(
            baseImage: base,
            context: context,
            options: currentOptions,
            previewPtsUs: targetPts,
            clipStartUs: clipStartUs,
            colorblindMode: colorblindMode
        )
        guard !Task.isCancelled else { return }
        previewImage = rendered
        previewFailed = rendered == nil
        previewLoading = false
    }

    private func startExport() {
        guard !isBusy, hasAnyLayer, !slowMotionTooLong else { return }
        errorText = nil
        cleanupExportedFile()
        exportToken &+= 1
        let token = exportToken
        phase = .exporting
        progressValue = 0
        onBusyChange(true)
        let options = currentOptions
        let url = context.url
        let timeline = options.showTrajectory ? context.timeline : nil
        let spec = options.showHud ? context.hudSpec : nil
        let fileName = context.suggestedFileName
        let language = language
        let box = VideoExportProgressBox()
        exportTask = Task {
            do {
                let engine = VideoExportEngine()
                let output = try await engine.export(
                    url: url,
                    options: options,
                    timeline: timeline,
                    hudSpec: spec,
                    outputFileName: fileName,
                    availableCapacityBytes: DeviceStorage.availableCapacityBytes(),
                    progress: { box.set($0) }
                )
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: output.deletingLastPathComponent())
                    await MainActor.run {
                        guard exportToken == token else { return }
                        phase = .idle
                        onBusyChange(false)
                    }
                    return
                }
                await MainActor.run {
                    guard exportToken == token else {
                        try? FileManager.default.removeItem(at: output.deletingLastPathComponent())
                        return
                    }
                    exportedURL = output
                    phase = .ready
                    progressValue = 1
                    onBusyChange(false)
                }
            } catch is CancellationError {
                await MainActor.run {
                    guard exportToken == token else { return }
                    phase = .idle
                    onBusyChange(false)
                    cleanupExportedFile()
                }
            } catch {
                let errorKey: String
                if StorageFailureClassifier.isOutOfSpace(error) {
                    errorKey = "error.storageFull"
                } else if case VideoExportEngine.ExportError.durationTooLong = error {
                    errorKey = "videoExport.errorDurationTooLong"
                } else {
                    errorKey = "videoExport.errorGeneric"
                }
                await MainActor.run {
                    guard exportToken == token else { return }
                    errorText = AppText.string(errorKey, language: language)
                    phase = .error
                    onBusyChange(false)
                    cleanupExportedFile()
                }
            }
        }
        Task { @MainActor in
            while phase == .exporting && exportToken == token {
                progressValue = box.value
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
    }

    private func cancelExport() {
        exportToken &+= 1
        exportTask?.cancel()
        exportTask = nil
        phase = .idle
        progressValue = 0
        onBusyChange(false)
        cleanupExportedFile()
    }

    private func invalidateReadyExport() {
        guard phase == .ready else { return }
        phase = .idle
        progressValue = 0
        errorText = nil
        cleanupExportedFile()
    }

    private func cleanupExportedFile() {
        if let exportedURL {
            try? FileManager.default.removeItem(at: exportedURL.deletingLastPathComponent())
            self.exportedURL = nil
        }
    }
}

// MARK: - Standalone studio sheet

/// Sheet wrapper used by direct "Export video" entry points and trajectory
/// export. The unified share studios embed `VideoExportStudioSection` directly.
struct VideoExportStudioSheet: View {
    @ObservedObject var state: AppState
    let context: VideoExportContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openJumpTheme) private var theme
    @State private var lightTheme: Bool?
    @State private var busy = false

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }

    var body: some View {
        NavigationStack {
            ScrollView {
                VideoExportStudioSection(
                    language: language,
                    locale: locale,
                    colorblindMode: state.preferences.colorblindMode,
                    context: context,
                    lightTheme: Binding(
                        get: { lightTheme ?? (colorScheme != .dark) },
                        set: { lightTheme = $0 }
                    ),
                    onBusyChange: { busy = $0 }
                )
                .padding(OpenJumpSpacing.lg)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(AppText.string("videoExport.title", language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) {
                        dismiss()
                    }
                    .disabled(busy)
                    .accessibilityIdentifier("videoExport.close")
                }
            }
            .interactiveDismissDisabled(busy)
        }
    }
}

/// Minimal Files export picker (`UIDocumentPickerViewController(forExporting:)`),
/// equivalent to Android's `CreateDocument("video/mp4")` save flow.
struct DocumentExporterView: UIViewControllerRepresentable {
    let url: URL
    let onFinish: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onFinish: () -> Void
        init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onFinish()
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onFinish()
        }
    }
}
#endif
