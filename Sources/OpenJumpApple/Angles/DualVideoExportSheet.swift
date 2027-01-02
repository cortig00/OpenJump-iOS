#if os(iOS)
import SwiftUI
import OpenJumpCore

struct DualVideoExportSheet: View {
    private struct SharePayload: Identifiable {
        let id = UUID()
        let items: [Any]
        let cleanupDirectory: URL?
    }

    let urlA: URL?
    let timesA: [Int64]
    let urlB: URL?
    let timesB: [Int64]
    let imageA: CGImage?
    let imageB: CGImage?
    let navigation: DualVideoNavigation
    let canvasSize: CGSize
    let baseOptions: DualVideoRenderOptions
    @Binding var snapshots: [DualVideoKeyframeSnapshot]
    let language: AppLanguage
    let locale: Locale
    let onAddCurrentSnapshot: () -> Void
    var onPrepareExport: () async -> Void = {}

    @Environment(\.dismiss) private var dismiss

    @State private var playbackRate: Double = 0.5
    @State private var includeHud = true
    @State private var includeGuides = true
    @State private var exporting = false
    @State private var generatingSequence = false
    @State private var progressValue: Double = 0
    @State private var projectedDurationSec: Double = 0
    @State private var exceedsLimit = false
    @State private var exportTask: Task<Void, Never>?
    @State private var sequenceTask: Task<Void, Never>?
    @State private var progressTask: Task<Void, Never>?
    @State private var sharePayload: SharePayload?
    @State private var errorText: String?

    private let exporter = DualVideoExporter()
    private let rates: [Double] = [1.0, 0.5, 0.25]

    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    private var effectiveOptions: DualVideoRenderOptions {
        DualVideoRenderOptions(
            layout: baseOptions.layout,
            overlayBlend: baseOptions.overlayBlend,
            opacity: baseOptions.opacity,
            wipeFraction: baseOptions.wipeFraction,
            viewportA: baseOptions.viewportA,
            viewportB: baseOptions.viewportB,
            referenceOverlay: includeGuides ? baseOptions.referenceOverlay : nil,
            anglesA: baseOptions.anglesA,
            anglesB: baseOptions.anglesB,
            labelA: baseOptions.labelA,
            labelB: baseOptions.labelB,
            showHud: includeHud,
            phaseNormalized: baseOptions.phaseNormalized,
            angleSummary: baseOptions.angleSummary,
            locale: locale
        )
    }

    private func recomputeProjection() {
        let plan = DualVideoExportSchedule.build(
            navigation: navigation, timesA: timesA, timesB: timesB, playbackRate: playbackRate
        )
        projectedDurationSec = Double(plan.totalOutputDurationUs) / 1_000_000.0
        exceedsLimit = plan.totalOutputDurationUs > VideoExportValidator.maxDurationUs
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(text("angles.dual.includeHud"), isOn: $includeHud)
                    if baseOptions.referenceOverlay?.isActive == true {
                        Toggle(text("angles.overlay.title"), isOn: $includeGuides)
                    }
                }

                // Still image
                Section {
                    Button {
                        shareStill()
                    } label: {
                        Label(text("angles.dual.exportPhoto"), systemImage: "photo")
                    }
                    .disabled(exporting || generatingSequence || (imageA == nil && imageB == nil))
                }

                // Keyframe sequence (kinogram)
                Section {
                    Text(text("angles.dual.sequenceHint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if !snapshots.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(snapshots) { snap in
                                    VStack(spacing: 3) {
                                        ZStack(alignment: .topTrailing) {
                                            if let preview = snap.imageA ?? snap.imageB {
                                                Image(uiImage: UIImage(cgImage: preview))
                                                    .resizable()
                                                    .scaledToFill()
                                                    .frame(width: 72, height: 54)
                                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                            }
                                            Button {
                                                snapshots.removeAll { $0.id == snap.id }
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.caption)
                                                    .foregroundStyle(.white, .black.opacity(0.75))
                                            }
                                            .buttonStyle(.plain)
                                            .padding(2)
                                        }
                                        Text(verbatim: snap.timeLabel)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    if snapshots.count < 4 && (imageA != nil || imageB != nil) {
                        Button {
                            onAddCurrentSnapshot()
                        } label: {
                            Label(
                                text("angles.dual.addKeyframe") + " (\(snapshots.count)/4)",
                                systemImage: "plus.rectangle.on.rectangle"
                            )
                        }
                        .disabled(exporting || generatingSequence)
                    }

                    Button {
                        generateAutoSequence()
                    } label: {
                        HStack {
                            Label(text("angles.dual.autoSequence"), systemImage: "wand.and.stars")
                            if generatingSequence {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(exporting || generatingSequence || (urlA == nil && urlB == nil))

                    if !snapshots.isEmpty {
                        Button {
                            shareStrip()
                        } label: {
                            Label(
                                String(format: text("angles.dual.exportSequence"), snapshots.count),
                                systemImage: "square.grid.3x2"
                            )
                        }
                        .disabled(exporting || generatingSequence)

                        Button(role: .destructive) {
                            snapshots = []
                        } label: {
                            Label(text("angles.dual.clearKeyframes"), systemImage: "trash")
                        }
                        .disabled(exporting || generatingSequence)
                    }
                }

                // Video MP4 export
                Section {
                    Picker(text("angles.videoExport.speed"), selection: $playbackRate) {
                        ForEach(rates, id: \.self) { rate in
                            Text(rate.formatted(.number.precision(.fractionLength(0...2)).locale(locale)) + "×")
                                .tag(rate)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(exporting)

                    Text(
                        text("videoExport.outputDuration").replacingOccurrences(
                            of: "%@",
                            with: projectedDurationSec.formatted(.number.precision(.fractionLength(1)).locale(locale))
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(exceedsLimit ? .red : .secondary)

                    if exceedsLimit {
                        Text(text("videoExport.errorDurationTooLong"))
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    if exporting {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: progressValue)
                            Button(text("common.cancel"), role: .cancel) {
                                exportTask?.cancel()
                            }
                        }
                    } else {
                        Button {
                            startVideoExport()
                        } label: {
                            Label(text("angles.dual.exportVideo"), systemImage: "film")
                        }
                        .disabled(generatingSequence || exceedsLimit || (timesA.count < 2 && timesB.count < 2))
                    }
                }

                if let errorText {
                    Section {
                        Text(verbatim: errorText)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle(text("angles.dual.exportTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.close")) {
                        exportTask?.cancel()
                        sequenceTask?.cancel()
                        dismiss()
                    }
                }
            }
            .sheet(item: $sharePayload) { payload in
                ShareActivityView(items: payload.items)
                    .onDisappear {
                        if let dir = payload.cleanupDirectory {
                            try? FileManager.default.removeItem(at: dir)
                        }
                    }
            }
            .onAppear { recomputeProjection() }
            .onChange(of: playbackRate) { _ in recomputeProjection() }
            .onDisappear {
                exportTask?.cancel()
                sequenceTask?.cancel()
            }
        }
    }

    private func shareStill() {
        let image = DualVideoCompositor.renderStillImage(
            size: canvasSize,
            imageA: imageA,
            imageB: imageB,
            options: effectiveOptions,
            relativeTimeUs: navigation.relativeTimeUs,
            phaseProgress: navigation.isPhaseNormalizedActive ? navigation.phaseProgress : nil,
            offsetUs: (imageA != nil && imageB != nil) ? navigation.offsetUs : nil
        )
        sharePayload = SharePayload(items: [image], cleanupDirectory: nil)
    }

    private func shareStrip() {
        let image = DualVideoCompositor.renderKeyframeStrip(
            snapshots: snapshots,
            title: "\(baseOptions.labelA) vs \(baseOptions.labelB)",
            locale: locale
        )
        sharePayload = SharePayload(items: [image], cleanupDirectory: nil)
    }

    private func generateAutoSequence() {
        sequenceTask?.cancel()
        generatingSequence = true
        errorText = nil
        let options = effectiveOptions
        sequenceTask = Task {
            let extracted = await DualVideoCompositor.extractAutoSnapshots(
                urlA: urlA,
                timesA: timesA,
                urlB: urlB,
                timesB: timesB,
                navigation: navigation,
                options: options,
                maxMoments: 4
            )
            guard !Task.isCancelled else { return }
            snapshots = extracted
            generatingSequence = false
        }
    }

    private func startVideoExport() {
        errorText = nil
        progressValue = 0
        exporting = true
        let options = effectiveOptions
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
                await onPrepareExport()
                try Task.checkCancellation()
                let output = try await exporter.export(
                    urlA: urlA,
                    timesA: timesA,
                    urlB: urlB,
                    timesB: timesB,
                    navigation: navigation,
                    playbackRate: playbackRate,
                    canvasSize: canvasSize,
                    options: options,
                    availableCapacityBytes: available,
                    progress: { box.set($0) }
                )
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: output.deletingLastPathComponent())
                    return
                }
                progressValue = 1
                exporting = false
                sharePayload = SharePayload(
                    items: [output],
                    cleanupDirectory: output.deletingLastPathComponent()
                )
            } catch is CancellationError {
                exporting = false
            } catch {
                exporting = false
                if StorageFailureClassifier.isOutOfSpace(error) {
                    errorText = text("error.storageFull")
                } else if case DualVideoExporter.ExportError.durationTooLong = error {
                    errorText = text("videoExport.errorDurationTooLong")
                } else {
                    errorText = text("jumps.error.video")
                }
            }
        }
    }
}
#endif
