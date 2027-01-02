#if os(iOS)
import OpenJumpCore
import SwiftUI
import UIKit

/// Phase 3 encoder trajectory-only export (Android FrameSelector
/// "Export video with trajectory" parity): full source video + cumulative bar
/// path + audio, without HUD or logo. iOS auto-advances from tracking to the
/// result, so this entry point lives in the encoder Video tab.
struct TrajectoryExportSheet: View {
    @ObservedObject var state: AppState
    let videoURL: URL
    let presentationSize: (width: Int, height: Int)
    let timeline: TrajectoryTimeline
    let previewPtsUs: Int64
    let suggestedFileName: String
    let durationUs: Int64
    let sourceStartUs: Int64

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openJumpTheme) private var theme

    private enum Phase: Equatable { case idle, exporting, ready, error }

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

    private var language: AppLanguage { state.preferences.language }
    private var locale: Locale { state.preferences.effectiveLocale }
    private var isBusy: Bool { phase == .exporting }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                    previewCard
                    Text(AppText.string("encoder.trajectorySheet.subtitle", language: language))
                        .font(.footnote)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                    exportCard
                }
                .padding(OpenJumpSpacing.lg)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(AppText.string("encoder.trajectorySheet.title", language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                        .disabled(isBusy)
                        .accessibilityIdentifier("encoder.trajectory.close")
                }
            }
            .interactiveDismissDisabled(isBusy || exportedURL != nil)
            .task(id: previewPtsUs) { await loadPreview() }
            .onDisappear {
                exportTask?.cancel()
                exportTask = nil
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
    }

    private var previewCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
                .fill(theme.surfaceContainerHigh)
            if let previewImage {
                Image(uiImage: previewImage)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous))
                    .accessibilityLabel(AppText.string("encoder.trajectorySheet.title", language: language))
                    .accessibilityIdentifier("encoder.trajectory.preview")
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
                .accessibilityIdentifier("encoder.trajectory.previewFailed")
            } else {
                ProgressView()
                    .accessibilityIdentifier("encoder.trajectory.previewLoading")
            }
        }
        .frame(maxWidth: .infinity, minHeight: 200, maxHeight: 340)
        .overlay(
            RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
                .stroke(theme.outlineVariant.opacity(0.35), lineWidth: 1)
        )
    }

    private var exportCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch phase {
            case .exporting:
                ProgressView(value: progressValue)
                    .accessibilityIdentifier("encoder.trajectory.progress")
                HStack {
                    Text(verbatim: "\(Int((progressValue * 100).rounded())) %")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(theme.onSurfaceVariant)
                    Spacer()
                    Button(role: .destructive) {
                        cancelExport()
                    } label: {
                        Label(AppText.string("common.cancel", language: language), systemImage: "xmark.circle")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("encoder.trajectory.cancel")
                }
            case .ready:
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(theme.positive)
                    Text(AppText.string("videoExport.readyVerified", language: language))
                        .font(.footnote)
                        .foregroundStyle(theme.onSurfaceVariant)
                    Spacer()
                    if let exportedURL {
                        Text(verbatim: exportedURL.lastPathComponent)
                            .font(.caption2.monospaced())
                            .foregroundStyle(theme.onSurfaceVariant)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .accessibilityIdentifier("encoder.trajectory.ready")
                OpenJumpPrimaryButton(
                    title: AppText.string("videoExport.shareAction", language: language),
                    systemImage: "square.and.arrow.up"
                ) {
                    showShareSheet = true
                }
                .accessibilityIdentifier("encoder.trajectory.share")
                HStack(spacing: 8) {
                    OpenJumpSecondaryButton(
                        title: AppText.string("videoExport.saveAction", language: language),
                        systemImage: "folder"
                    ) {
                        showSavePicker = true
                    }
                    .accessibilityIdentifier("encoder.trajectory.save")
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
                    .accessibilityIdentifier("encoder.trajectory.regenerate")
                }
            case .idle, .error:
                if let errorText {
                    Text(verbatim: errorText)
                        .font(.footnote)
                        .foregroundStyle(theme.error)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("encoder.trajectory.error")
                }
                OpenJumpPrimaryButton(
                    title: AppText.string("videoExport.export", language: language),
                    systemImage: "film",
                    disabled: previewFailed || isBusy
                ) {
                    startExport()
                }
                .accessibilityIdentifier("encoder.trajectory.export")
            }
        }
        .padding(OpenJumpSpacing.md)
        .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
                .stroke(theme.outlineVariant.opacity(0.35), lineWidth: 1)
        )
    }

    private func context() -> VideoExportContext {
        VideoExportContext(
            url: videoURL,
            durationUs: max(durationUs, 1),
            sourceStartUs: sourceStartUs,
            presentationSize: presentationSize,
            timeline: timeline,
            frameIndex: nil,
            hudSpec: nil,
            jumpClip: nil,
            encoderClips: [],
            trackedFirstFrameIndex: nil,
            trackedLastFrameIndex: nil,
            defaultScope: .full,
            previewPtsUs: previewPtsUs,
            suggestedFileName: suggestedFileName,
            isEncoder: true
        )
    }

    private func options() -> VideoExportOptions {
        VideoExportOptions(
            showHud: false,
            showTrajectory: true,
            showLogo: false,
            colorblindMode: state.preferences.colorblindMode,
            clipRange: nil,
            logoCorner: .topLeft,
            hudCorner: .bottomLeft,
            trajectoryMode: .fullSet,
            showLiveChart: false,
            includeEstimatedPower: false,
            includeAthleteName: false,
            lightTheme: false
        )
    }

    @MainActor
    private func loadPreview() async {
        previewLoading = true
        previewFailed = false
        guard let base = await EncoderVideoTracker.frameImage(url: videoURL, atPtsUs: previewPtsUs) else {
            previewImage = nil
            previewFailed = true
            previewLoading = false
            return
        }
        guard !Task.isCancelled else { return }
        previewImage = VideoExportPreviewRenderer.render(
            baseImage: base,
            context: context(),
            options: options(),
            previewPtsUs: previewPtsUs,
            clipStartUs: 0,
            colorblindMode: state.preferences.colorblindMode
        )
        previewFailed = previewImage == nil
        previewLoading = false
    }

    private func startExport() {
        guard !isBusy else { return }
        errorText = nil
        cleanupExportedFile()
        exportToken &+= 1
        let token = exportToken
        phase = .exporting
        progressValue = 0
        let options = options()
        let url = videoURL
        let timeline = timeline
        let fileName = suggestedFileName
        let language = language
        let box = VideoExportProgressBox()
        exportTask = Task {
            do {
                let output = try await VideoExportEngine().export(
                    url: url,
                    options: options,
                    timeline: timeline,
                    hudSpec: nil,
                    outputFileName: fileName,
                    availableCapacityBytes: DeviceStorage.availableCapacityBytes(),
                    progress: { box.set($0) }
                )
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: output.deletingLastPathComponent())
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
                }
            } catch is CancellationError {
                await MainActor.run {
                    guard exportToken == token else { return }
                    phase = .idle
                    cleanupExportedFile()
                }
            } catch {
                let message = StorageFailureClassifier.isOutOfSpace(error)
                    ? AppText.string("error.storageFull", language: language)
                    : AppText.string("videoExport.errorGeneric", language: language)
                await MainActor.run {
                    guard exportToken == token else { return }
                    errorText = message
                    phase = .error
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
        cleanupExportedFile()
    }

    private func cleanupExportedFile() {
        if let exportedURL {
            try? FileManager.default.removeItem(at: exportedURL.deletingLastPathComponent())
            self.exportedURL = nil
        }
    }
}
#endif
