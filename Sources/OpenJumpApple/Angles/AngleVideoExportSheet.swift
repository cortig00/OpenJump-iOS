#if os(iOS)
import SwiftUI
import OpenJumpCore

/// Sheet to configure and export an annotated Angles MP4 clip with automatic
/// pauses at every measured keyframe.
struct AngleVideoExportSheet: View {
    let manifest: JumpVideoManifest
    let keyframes: [AngleVideoExportKeyframePayload]
    let formula: AngleReadingFormula
    let referenceOverlay: AngleReferenceOverlay
    var tracks: [AnglePointTrack] = []
    var trailMode: AngleTrailMode = .tail
    let language: AppLanguage
    let locale: Locale

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openJumpAccent) private var accent
    @Environment(\.openJumpTheme) private var theme

    private enum Scope: String, CaseIterable, Identifiable {
        case annotatedRange
        case fullVideo
        var id: String { rawValue }
    }

    @State private var scope: Scope = .annotatedRange
    @State private var playbackRate: Double = 1.0
    @State private var holdSeconds: Double = 1.5
    @State private var includeGuides = true
    @State private var includeTracks = true
    @State private var includeLogo = true
    @State private var exporting = false
    @State private var progressValue: Double = 0
    @State private var exportedURL: URL?
    @State private var errorText: String?
    @State private var exportTask: Task<Void, Never>?
    @State private var progressTask: Task<Void, Never>?
    @State private var showShare = false

    private let exporter = AngleVideoExporter()
    private let holdOptions: [Double] = [1.0, 1.5, 2.0, 3.0]

    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    private var sourceTimesUs: [Int64] { manifest.frames.map(\.ptsUs) }

    private var clipBounds: (startUs: Int64?, endUs: Int64?) {
        guard scope == .annotatedRange else { return (nil, nil) }
        let scheduleKeyframes = keyframes.map {
            AngleExportKeyframe(
                frameIndex: $0.frameIndex,
                sourcePtsUs: $0.sourcePtsUs,
                holdDurationUs: Int64((holdSeconds * 1_000_000).rounded())
            )
        }
        guard let bounds = AngleVideoExportSchedule.clipBoundsForKeyframes(
            sourceFrameTimesUs: sourceTimesUs,
            keyframes: scheduleKeyframes,
            marginUs: 750_000
        ) else {
            return (nil, nil)
        }
        return (bounds.startUs, bounds.endUs)
    }

    private var projectedDurationSec: Double {
        let bounds = clipBounds
        let scheduleKeyframes = keyframes.map {
            AngleExportKeyframe(
                frameIndex: $0.frameIndex,
                sourcePtsUs: $0.sourcePtsUs,
                holdDurationUs: Int64((holdSeconds * 1_000_000).rounded())
            )
        }
        let schedule = AngleVideoExportSchedule.build(
            sourceFrameTimesUs: sourceTimesUs,
            keyframes: scheduleKeyframes,
            playbackRate: playbackRate,
            clipStartUs: bounds.startUs,
            clipEndUs: bounds.endUs
        )
        return Double(schedule.totalOutputDurationUs) / 1_000_000.0
    }

    private var exceedsLimit: Bool {
        projectedDurationSec > Double(VideoExportValidator.maxDurationUs) / 1_000_000.0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text(text("angles.frames"))
                        Spacer()
                        Text(verbatim: "\(keyframes.count)").monospacedDigit().bold()
                    }
                    HStack {
                        Text(text("videoExport.outputDuration").replacingOccurrences(of: "%@", with: projectedDurationSec.formatted(.number.precision(.fractionLength(1)).locale(locale))))
                            .foregroundStyle(exceedsLimit ? .red : .secondary)
                        Spacer()
                    }
                    if exceedsLimit {
                        Text(text("videoExport.errorDurationTooLong"))
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    if !keyframes.isEmpty {
                        Picker(text("angles.videoExport.range"), selection: $scope) {
                            Text(text("angles.videoExport.rangeAnnotated")).tag(Scope.annotatedRange)
                            Text(text("angles.videoExport.rangeFull")).tag(Scope.fullVideo)
                        }
                    }
                    Picker(text("angles.videoExport.speed"), selection: $playbackRate) {
                        ForEach(PlaybackSpeed.supportedRates, id: \.self) { rate in
                            Text(PlaybackSpeed.label(rate, locale: locale)).tag(rate)
                        }
                    }
                    if !keyframes.isEmpty {
                        Picker(text("angles.videoExport.pauseDuration"), selection: $holdSeconds) {
                            ForEach(holdOptions, id: \.self) { sec in
                                Text(verbatim: sec.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + " s")
                                    .tag(sec)
                            }
                        }
                    }
                }
                .disabled(exporting)

                Section {
                    if referenceOverlay.isActive {
                        Toggle(text("angles.overlay.includeInShare"), isOn: $includeGuides)
                    }
                    if !tracks.isEmpty {
                        Toggle(text("angles.track.includeInExport"), isOn: $includeTracks)
                    }
                    Toggle("OpenJump", isOn: $includeLogo)
                } footer: {
                    Text(text("angles.videoExport.silentNote"))
                }
                .disabled(exporting)

                if let errorText {
                    Section {
                        Text(verbatim: errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    if exporting {
                        VStack(spacing: 10) {
                            ProgressView(value: progressValue) {
                                Text(text("angles.videoExport.exporting"))
                            }
                            Text(verbatim: progressValue.formatted(.percent.precision(.fractionLength(0)).locale(locale)))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Button(text("common.cancel"), role: .cancel) {
                                exportTask?.cancel()
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    } else {
                        Button {
                            startExport()
                        } label: {
                            Label(text("angles.videoExport.export"), systemImage: "film.stack")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .disabled((keyframes.isEmpty && tracks.isEmpty) || exceedsLimit)
                        .tint(accent)
                        .accessibilityIdentifier("angles.videoExport.start")
                    }
                }
            }
            .navigationTitle(text("angles.videoExport.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.close")) {
                        progressTask?.cancel()
                        progressTask = nil
                        exportTask?.cancel()
                        cleanupExport()
                        dismiss()
                    }
                }
            }
            .onDisappear {
                progressTask?.cancel()
                progressTask = nil
                exportTask?.cancel()
                if !showShare { cleanupExport() }
            }
            .sheet(isPresented: $showShare, onDismiss: { cleanupExport() }) {
                if let exportedURL {
                    ShareActivityView(items: [exportedURL])
                }
            }
        }
    }

    private func startExport() {
        cleanupExport()
        errorText = nil
        progressValue = 0
        exporting = true
        let bounds = clipBounds
        let config = AngleVideoExportConfig(
            playbackRate: playbackRate,
            holdDurationUs: Int64((holdSeconds * 1_000_000).rounded()),
            clipStartUs: bounds.startUs,
            clipEndUs: bounds.endUs,
            formula: formula,
            referenceOverlay: (includeGuides && referenceOverlay.isActive) ? referenceOverlay : nil,
            tracks: includeTracks ? tracks : [],
            trailMode: trailMode,
            showLogo: includeLogo,
            locale: locale,
            outputFileName: "openjump_angles.mp4"
        )
        let url = manifest.video.url
        let times = sourceTimesUs
        let payloads = keyframes
        let available = DeviceStorage.availableCapacityBytes()
        let box = VideoExportProgressBox()
        progressTask?.cancel()
        progressTask = Task { @MainActor in
            while !Task.isCancelled && exporting {
                progressValue = box.value
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        exportTask = Task {
            defer {
                progressTask?.cancel()
                progressTask = nil
            }
            do {
                let output = try await exporter.export(
                    url: url,
                    sourceFrameTimesUs: times,
                    keyframes: payloads,
                    config: config,
                    availableCapacityBytes: available,
                    progress: { box.set($0) }
                )
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: output.deletingLastPathComponent())
                    return
                }
                progressValue = 1.0
                exportedURL = output
                exporting = false
                showShare = true
            } catch is CancellationError {
                exporting = false
            } catch {
                exporting = false
                errorText = StorageFailureClassifier.isOutOfSpace(error)
                    ? text("error.storageFull")
                    : text("jumps.error.video")
            }
        }
    }

    private func cleanupExport() {
        if let exportedURL {
            try? FileManager.default.removeItem(at: exportedURL.deletingLastPathComponent())
        }
        exportedURL = nil
    }
}
#endif
