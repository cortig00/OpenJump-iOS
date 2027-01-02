#if os(iOS)
import AVFoundation
import OpenJumpCore
import SwiftUI
import UIKit

/// Two-step guided Encoder video studio:
/// 1. **Trim (`1. Tramo`)**: unobstructed video with Play/Pause `FrameTransport`,
///    focal pinch-to-zoom, and draggable Apple Photos-style `[ … ]` trim handles.
/// 2. **Calibrate (`2. Calibrar`)**: locked on the exact start frame with
///    auto-detected plate (or 1→2→3 tap-guided A/B distance), floating
///    magnifying loupe while dragging, clean status/diameter card, and secondary
///    rescue tools tucked inside a compact `⋯` menu.
@MainActor
struct EncoderReferenceView: View {
    private enum WizardStep: Equatable {
        case trim
        case calibrate
    }

    @ObservedObject var flow: EncoderFlowModel
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.colorScheme) private var colorScheme

    @State private var step: WizardStep = .trim
    @State private var zoom: CGFloat = 1.0
    @State private var lastZoom: CGFloat = 1.0
    @State private var pan: CGSize = .zero
    @State private var lastPan: CGSize = .zero
    @State private var isPinching = false
    @State private var didPinchInGesture = false
    @State private var stageDragActive = false
    @State private var didPanInGesture = false
    @State private var didDragPlateInStage = false
    @State private var markerDragOrigin: CGPoint?
    @State private var plateDragStartCenter: TrackingPoint? = nil
    @State private var plateStageDragOffset: CGSize? = nil
    @State private var fourPointMode = false
    @State private var fourPoints: [TrackingPoint] = []
    @State private var fourPointMessage: String?
    @State private var ellipseDragStart: PlateEllipseGeometry?
    @State private var ellipseDragOffsets: PlateHandleGrabOffsets?
    @State private var ellipseDragMode: PlateDragMode?
    @State private var showPreflight = false
    @State private var showFineAdjust = false
    @State private var activeLoupeCanvasPoint: CGPoint? = nil

    // Progressive 1→2→3 manual A/B placement state
    @State private var placedA = false
    @State private var placedB = false
    @State private var placedTarget = false
    @State private var manualSeedQuality: FreePointSeedQuality? = nil
    @State private var seedQualityTask: Task<Void, Never>? = nil
    @State private var isDraggingMarker = false

    // Native playback preview state (Step 1)
    @State private var previewPlayer: AVPlayer?
    @State private var isPlaying = false
    @State private var playbackRate: Double = 1.0

    @FocusState private var referenceFieldFocused: Bool

    private var language: AppLanguage { flow.language }
    private var locale: Locale { flow.locale }
    private var frameCount: Int { flow.inspection?.frameTimesUs.count ?? 0 }
    private var lastFrameIndex: Int { max(frameCount - 1, 0) }

    private var manualDiagnostics: ABCalibrationDiagnostics? {
        guard placedA && placedB,
              let info = flow.inspection,
              info.width > 0, info.height > 0 else { return nil }
        let a = ImagePoint(x: Double(flow.pointA.x) * Double(info.width), y: Double(flow.pointA.y) * Double(info.height))
        let b = ImagePoint(x: Double(flow.pointB.x) * Double(info.width), y: Double(flow.pointB.y) * Double(info.height))
        return LiveFreePointCalibration.diagnose(
            pointA: a,
            pointB: b,
            referenceLengthM: flow.activePlateDiameterMeters,
            frameWidth: info.width,
            frameHeight: info.height,
            minimumSeparationPx: MetricScale.minimumReferencePixels
        )
    }

    private func refreshManualSeedQuality() {
        seedQualityTask?.cancel()
        guard step == .calibrate,
              flow.calibrationMethod == .manualAB,
              placedTarget,
              let img = flow.frameImage else {
            manualSeedQuality = nil
            return
        }
        let seed = flow.seed
        seedQualityTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled else { return }
            let quality = await Task.detached(priority: .userInitiated) {
                EncoderVideoTracker.evaluateFreeSeedQuality(
                    image: img,
                    normalizedSeed: seed
                )
            }.value
            guard !Task.isCancelled,
                  step == .calibrate,
                  flow.calibrationMethod == .manualAB,
                  placedTarget else { return }
            manualSeedQuality = quality
        }
    }

    private var manualStep: Int {
        if !placedA { return 0 }
        if !placedB { return 1 }
        if !placedTarget { return 2 }
        return 3
    }

    private var canSubmitAnalysis: Bool {
        guard flow.canStartAnalysis, !flow.isAnalyzing else { return false }
        if flow.calibrationMethod == .manualAB && flow.recoveryStartPtsUs == nil {
            return placedA && placedB && placedTarget
        }
        return true
    }

    private var calibratePrompt: (text: String, isAlert: Bool)? {
        guard step == .calibrate, activeLoupeCanvasPoint == nil else { return nil }
        if flow.calibrationMethod == .plate {
            if fourPointMode {
                return (
                    String(format: AppText.string("encoder.plate.fourPointsHint", language: language), fourPoints.count),
                    false
                )
            }
            if let message = fourPointMessage {
                return (message, true)
            }
            if flow.isDetectingPlate {
                return nil
            }
            if flow.detectedPlate == nil || !flow.plateMatchesCurrentFrame {
                if let hint = flow.plateHintMessage {
                    return (hint, true)
                }
                return (AppText.string("encoder.plate.tapHint", language: language), false)
            }
            if flow.plateReview?.canConfirm == true {
                return (AppText.string("encoder.plate.dragHint", language: language), false)
            }
            return nil
        }
        switch manualStep {
        case 0:
            return ("1/3 · " + AppText.string("encoder.live.free.instructionA", language: language), false)
        case 1:
            return ("2/3 · " + AppText.string("encoder.live.free.instructionB", language: language), false)
        case 2:
            return ("3/3 · " + AppText.string("encoder.live.free.instructionTarget", language: language), false)
        default:
            return (AppText.string("encoder.ab.dragHint", language: language), false)
        }
    }

    private var timestampPillText: String {
        let times = flow.inspection?.frameTimesUs ?? []
        let ptsUs = times.indices.contains(flow.currentFrameIndex) ? times[flow.currentFrameIndex] : 0
        let sec = Double(ptsUs) / 1_000_000.0
        var text = "\(EncoderParse.format(sec, locale: locale, decimals: 2)) s · \(flow.currentFrameIndex + 1)/\(max(frameCount, 1))"
        if playbackRate != 1.0 {
            text += " · \(PlaybackSpeed.label(playbackRate, locale: locale))"
        }
        return text
    }

    private var autoDetectTaskKey: String {
        let url = flow.videoURL?.absoluteString ?? ""
        let count = flow.inspection?.frameTimesUs.count ?? 0
        let start = flow.trimDraft.startFrameIndex
        return "\(step == .calibrate)|\(url)|\(flow.calibrationMethod.rawValue)|\(count)|\(start)"
    }

    var body: some View {
        VStack(spacing: 0) {
            videoStage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)

            if let demoTitle = flow.demoTitle {
                Text(demoTitle)
                    .font(.caption.bold())
                    .foregroundStyle(theme.primary)
                    .padding(.top, OpenJumpSpacing.xs)
            }
            if step == .trim {
                trimBottomDock
            } else {
                calibrateBottomDock
            }
        }
        .background(theme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(AppText.string("common.done", language: language)) {
                    referenceFieldFocused = false
                }
                .font(.body.weight(.semibold))
            }
        }
        .overlay {
            if flow.isAnalyzing {
                analyzingOverlay
            }
        }
        .sheet(isPresented: $showPreflight) {
            if let info = flow.inspection {
                VideoPreflightSheet(
                    report: VideoPreflightFactory.report(inspection: info, profile: .encoder),
                    language: language,
                    locale: locale
                )
            }
        }
        .onAppear {
            if flow.recoveryStartPtsUs != nil {
                step = .calibrate
                placedA = true
                placedB = true
                placedTarget = true
            }
        }
        .onChange(of: flow.calibrationMethod) { _ in
            fourPointMode = false
            fourPoints = []
            fourPointMessage = nil
            showFineAdjust = false
            activeLoupeCanvasPoint = nil
            seedQualityTask?.cancel()
            manualSeedQuality = nil
        }
        .onChange(of: flow.currentFrameIndex) { _ in
            fourPointMode = false
            fourPoints = []
            fourPointMessage = nil
            seedQualityTask?.cancel()
            manualSeedQuality = nil
        }
        .onChange(of: flow.frameImage) { _ in
            if step == .calibrate && flow.calibrationMethod == .manualAB && placedTarget && !isDraggingMarker {
                refreshManualSeedQuality()
            }
        }
        .onChange(of: flow.videoURL) { _ in
            teardownPlayback()
            zoom = 1.0
            lastZoom = 1.0
            pan = .zero
            lastPan = .zero
            isPinching = false
            didPinchInGesture = false
            stageDragActive = false
            showFineAdjust = false
            activeLoupeCanvasPoint = nil
            seedQualityTask?.cancel()
            manualSeedQuality = nil
            if flow.recoveryStartPtsUs != nil {
                step = .calibrate
                placedA = true
                placedB = true
                placedTarget = true
            } else {
                step = .trim
                placedA = false
                placedB = false
                placedTarget = false
            }
        }
        .onDisappear {
            seedQualityTask?.cancel()
            teardownPlayback()
        }
        .task(id: isPlaying) {
            guard isPlaying, let player = previewPlayer else { return }
            let times = flow.inspection?.frameTimesUs ?? []
            while !Task.isCancelled && isPlaying {
                let sec = player.currentTime().seconds
                if sec.isFinite && sec >= 0 && !times.isEmpty {
                    let ptsUs = Int64((sec * 1_000_000.0).rounded())
                    if let nearest = FrameNavigation.nearestIndex(ptsUs: ptsUs, frameTimesUs: times) {
                        flow.currentFrameIndex = nearest
                        if player.rate == 0 && nearest >= lastFrameIndex {
                            isPlaying = false
                            flow.seekFrame(to: nearest)
                            break
                        }
                    }
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
        .task(id: autoDetectTaskKey) {
            guard step == .calibrate,
                  flow.calibrationMethod == .plate,
                  flow.detectedPlate == nil,
                  !flow.isDetectingPlate,
                  (flow.inspection?.frameTimesUs.count ?? 0) >= 2 else { return }
            flow.detectPlate(hint: nil)
        }
    }

    // MARK: - Step Transitions

    private func advanceToCalibrate() {
        pausePlayback(snapToCurrentTime: false)
        referenceFieldFocused = false
        activeLoupeCanvasPoint = nil
        let maxStart = max(lastFrameIndex - 1, 0)
        let startIdx = min(max(flow.trimDraft.startFrameIndex, 0), maxStart)
        flow.trimDraft.startFrameIndex = startIdx
        if let end = flow.trimDraft.endFrameIndex, end <= startIdx {
            flow.trimDraft.endFrameIndex = nil
        }
        flow.seedFrameIndex = startIdx
        if flow.currentFrameIndex != startIdx {
            flow.seekFrame(to: startIdx)
        }
        if flow.calibrationMethod == .plate && flow.plateFrameIndex != startIdx {
            flow.detectedPlate = nil
            flow.plateFrameIndex = nil
            flow.obliqueConfirmed = false
            flow.plateAdjusted = false
            flow.plateHintMessage = nil
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            step = .calibrate
        }
    }

    private func returnToTrim() {
        referenceFieldFocused = false
        fourPointMode = false
        fourPoints = []
        fourPointMessage = nil
        showFineAdjust = false
        activeLoupeCanvasPoint = nil
        withAnimation(.easeInOut(duration: 0.2)) {
            step = .trim
        }
    }

    // MARK: - Full-bleed video stage

    private var videoStage: some View {
        GeometryReader { proxy in
            let container = proxy.size
            let contentSize = CGSize(
                width: max(flow.inspection?.width ?? 16, 1),
                height: max(flow.inspection?.height ?? 9, 1)
            )
            let fitRect = aspectFitRect(container: container, content: contentSize)
            let displayedTuple = (
                x: Double(fitRect.minX) * Double(zoom) + Double(container.width * 0.5) * (1 - Double(zoom)) + Double(pan.width),
                y: Double(fitRect.minY) * Double(zoom) + Double(container.height * 0.5) * (1 - Double(zoom)) + Double(pan.height),
                width: Double(fitRect.width) * Double(zoom),
                height: Double(fitRect.height) * Double(zoom)
            )
            ZStack {
                ZStack(alignment: .topLeading) {
                    Group {
                        if step == .trim, isPlaying, let player = previewPlayer {
                            NativePlayerLayer(player: player)
                                .frame(width: fitRect.width, height: fitRect.height)
                                .offset(x: fitRect.minX, y: fitRect.minY)
                        } else if let img = flow.frameImage {
                            Image(uiImage: img)
                                .resizable()
                                .frame(width: fitRect.width, height: fitRect.height)
                                .offset(x: fitRect.minX, y: fitRect.minY)
                        } else {
                            ProgressView().tint(.white)
                                .frame(width: container.width, height: container.height, alignment: .center)
                        }
                    }
                    .allowsHitTesting(false)

                    if step == .trim && isPlaying {
                        Color.clear
                            .frame(width: container.width, height: container.height)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                pausePlayback(snapToCurrentTime: true)
                            }
                            .accessibilityHidden(true)
                    } else {
                        Color.clear
                            .frame(width: container.width, height: container.height)
                            .contentShape(Rectangle())
                            .gesture(stageDragGesture(fitRect: fitRect, contentSize: contentSize, container: container))
                            .accessibilityHidden(true)
                    }

                    if step == .calibrate {
                        if flow.calibrationMethod == .manualAB {
                            manualOverlay(in: fitRect, container: container)
                        } else {
                            plateOverlay(in: fitRect, contentSize: contentSize, container: container)
                            if fourPointMode {
                                fourPointOverlay(in: fitRect, contentSize: contentSize)
                            }
                        }
                    }
                }
                .frame(width: container.width, height: container.height, alignment: .topLeading)
                .contentShape(Rectangle())
                .coordinateSpace(name: "encoder.calibration")
                .scaleEffect(zoom)
                .offset(pan)
                .clipped()

                // Floating magnifying loupe while dragging a point or handle in Step 2
                if step == .calibrate, let loupePt = activeLoupeCanvasPoint, let img = flow.frameImage {
                    let onRight = loupePt.x > container.width * 0.5
                    let loupeFactor = max(1.35, min(2.6, 5.0 / max(zoom, 1.0)))
                    VStack {
                        HStack {
                            if onRight {
                                AngleLoupeOverlay(image: img, displayedRect: displayedTuple, focusCanvas: loupePt, diameter: 108, factor: loupeFactor)
                                Spacer()
                            } else {
                                Spacer()
                                AngleLoupeOverlay(image: img, displayedRect: displayedTuple, focusCanvas: loupePt, diameter: 108, factor: loupeFactor)
                            }
                        }
                        Spacer()
                    }
                    .padding(.horizontal, OpenJumpSpacing.md)
                    .padding(.top, 64)
                    .allowsHitTesting(false)
                }

                // Floating top & bottom HUD
                VStack(spacing: OpenJumpSpacing.xs) {
                    topHudBar
                    if flow.timingMode != .realTime {
                        timingStatusBadge
                    }
                    if let banner = calibratePrompt {
                        Text(verbatim: banner.text)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(banner.isAlert ? Color.orange : .white)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(.black.opacity(0.74), in: Capsule())
                            .overlay(Capsule().stroke((banner.isAlert ? Color.orange : .white).opacity(0.24), lineWidth: 1))
                            .allowsHitTesting(false)
                    }
                    Spacer()
                    if step == .trim && frameCount > 1 {
                        trimTransportOverlay
                    }
                }
                .padding(.horizontal, OpenJumpSpacing.md)
                .padding(.top, OpenJumpSpacing.sm)
                .padding(.bottom, OpenJumpSpacing.sm)
            }
            .coordinateSpace(name: "encoder.outerStage")
            .focalPinch(
                onBegan: { _ in
                    isPinching = true
                    didPinchInGesture = true
                    plateDragStartCenter = nil
                    plateStageDragOffset = nil
                    ellipseDragStart = nil
                    ellipseDragOffsets = nil
                    ellipseDragMode = nil
                    didDragPlateInStage = false
                    activeLoupeCanvasPoint = nil
                    lastZoom = zoom
                    lastPan = pan
                },
                onChanged: { pinch in
                    let fitted = (
                        x: Double(fitRect.minX),
                        y: Double(fitRect.minY),
                        width: Double(fitRect.width),
                        height: Double(fitRect.height)
                    )
                    let result = AngleViewportTransform.anchoredPinch(
                        startZoom: Double(lastZoom),
                        proposedZoom: Double(lastZoom * pinch.scale),
                        startPanX: Double(lastPan.width),
                        startPanY: Double(lastPan.height),
                        startFocalX: Double(pinch.startLocation.x),
                        startFocalY: Double(pinch.startLocation.y),
                        currentFocalX: Double(pinch.currentLocation.x),
                        currentFocalY: Double(pinch.currentLocation.y),
                        fitted: fitted,
                        maxZoom: 6.0
                    )
                    zoom = CGFloat(result.zoom)
                    pan = CGSize(width: result.panX, height: result.panY)
                },
                onEnded: { _ in
                    isPinching = false
                    if !stageDragActive {
                        didPinchInGesture = false
                    }
                    if zoom <= 1.01 {
                        zoom = 1.0
                        lastZoom = 1.0
                        pan = .zero
                        lastPan = .zero
                    } else {
                        lastZoom = zoom
                        pan = clampPan(pan, zoom: zoom, fitRect: fitRect)
                        lastPan = pan
                    }
                }
            )
        }
    }

    private func stagePointToScreen(_ pt: CGPoint, container: CGSize) -> CGPoint {
        CGPoint(
            x: (pt.x - container.width * 0.5) * zoom + container.width * 0.5 + pan.width,
            y: (pt.y - container.height * 0.5) * zoom + container.height * 0.5 + pan.height
        )
    }

    // MARK: - Top HUD bar (2-step switcher)

    private var topHudBar: some View {
        HStack(spacing: OpenJumpSpacing.xs) {
            Button {
                if step == .calibrate && flow.recoveryStartPtsUs == nil {
                    returnToTrim()
                } else {
                    teardownPlayback()
                    if !flow.flowPath.isEmpty { flow.flowPath.removeLast() }
                }
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .background(.black.opacity(0.66), in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
            }
            .accessibilityLabel(AppText.string("common.back", language: language))

            Spacer(minLength: 4)

            // Compact 2-step indicator
            HStack(spacing: 3) {
                stepChip(.trim, titleKey: "encoder.step.trim") {
                    returnToTrim()
                }
                stepChip(.calibrate, titleKey: "encoder.step.calibrate") {
                    advanceToCalibrate()
                }
            }
            .padding(3)
            .background(.black.opacity(0.66), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))

            Spacer(minLength: 4)

            if zoom > 1.05 {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        zoom = 1.0
                        lastZoom = 1.0
                        pan = .zero
                        lastPan = .zero
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(verbatim: String(format: "%.1f×", locale: locale, Double(zoom)))
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .font(.caption2.bold().monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 38)
                    .background(.black.opacity(0.66), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            Menu {
                if step == .trim {
                    Picker(AppText.string("playback.speed", language: language), selection: Binding(
                        get: { playbackRate },
                        set: { newRate in
                            let normalized = PlaybackSpeed.normalized(newRate)
                            playbackRate = normalized
                            if let player = previewPlayer {
                                player.defaultRate = Float(normalized)
                                if isPlaying { player.rate = Float(normalized) }
                            }
                        }
                    )) {
                        ForEach(PlaybackSpeed.supportedRates, id: \.self) { rate in
                            Text(verbatim: PlaybackSpeed.label(rate, locale: locale)).tag(rate)
                        }
                    }
                    Divider()
                }

                Menu {
                    timingMenuItems
                } label: {
                    Label(AppText.string("encoder.timing", language: language), systemImage: "timer")
                }

                Divider()

                Button {
                    showPreflight = true
                } label: {
                    Label(AppText.string("preflight.title", language: language), systemImage: "checkmark.shield")
                }
                .disabled(flow.inspection == nil)

                Button {
                    flow.showHelpSheet = true
                } label: {
                    Label(AppText.string("encoder.help.title", language: language), systemImage: "questionmark.circle")
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .background(.black.opacity(0.66), in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
            }
            .accessibilityLabel(AppText.string("preflight.title", language: language))
            .accessibilityIdentifier("encoder.preflight")
        }
    }

    @ViewBuilder
    private var timingMenuItems: some View {
        Button {
            flow.timingMode = .realTime
        } label: {
            if flow.timingMode == .realTime {
                Label(AppText.string("encoder.timing.real", language: language), systemImage: "checkmark")
            } else {
                Text(AppText.string("encoder.timing.real", language: language))
            }
        }
        ForEach([2.0, 4.0, 8.0], id: \.self) { factor in
            let active = flow.timingMode == .slowMotion && abs(flow.slowFactor - factor) < 0.01
            let title = "\(AppText.string("encoder.timing.slow", language: language)) \(Int(factor))×"
            Button {
                flow.timingMode = .slowMotion
                flow.slowFactor = factor
            } label: {
                if active {
                    Label(title, systemImage: "checkmark")
                } else {
                    Text(verbatim: title)
                }
            }
        }
        Button {
            flow.timingMode = .unknown
        } label: {
            if flow.timingMode == .unknown {
                Label(AppText.string("encoder.timing.unknown", language: language), systemImage: "checkmark")
            } else {
                Text(AppText.string("encoder.timing.unknown", language: language))
            }
        }
    }

    private var timingStatusBadge: some View {
        let label: String = {
            switch flow.timingMode {
            case .slowMotion:
                return "\(AppText.string("encoder.timing.slow", language: language)) \(Int(flow.slowFactor))×"
            case .unknown:
                return AppText.string("encoder.timing.unknown", language: language)
            case .realTime:
                return AppText.string("encoder.timing.real", language: language)
            }
        }()
        return Menu {
            timingMenuItems
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "timer")
                    .font(.caption2.weight(.bold))
                Text(verbatim: label)
                    .font(.caption.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(Color.orange)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.black.opacity(0.76), in: Capsule())
            .overlay(Capsule().stroke(Color.orange.opacity(0.45), lineWidth: 1))
        }
        .accessibilityIdentifier("encoder.timingBadge")
    }

    private func stepChip(_ target: WizardStep, titleKey: String, action: @escaping () -> Void) -> some View {
        let active = step == target
        return Button(action: action) {
            Text(AppText.string(titleKey, language: language))
                .font(.caption.weight(.bold))
                .foregroundStyle(active ? theme.onPrimary : .white.opacity(0.75))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(active ? theme.primary : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: - Step 1: Playback transport & draggable trim timeline

    private var trimTransportOverlay: some View {
        VStack(spacing: OpenJumpSpacing.xs) {
            FrameTransport(
                language: language,
                prefix: "encoder",
                canGoBack: isPlaying || flow.currentFrameIndex > 0,
                canGoForward: isPlaying || flow.currentFrameIndex < lastFrameIndex,
                canPlay: flow.videoURL != nil && frameCount > 1,
                playing: isPlaying,
                step: { stepFrame(by: $0) },
                toggle: { togglePlayback() }
            )

            Text(verbatim: timestampPillText)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.black.opacity(0.68), in: Capsule())
        }
    }

    private var trimBottomDock: some View {
        VStack(spacing: 0) {
            if frameCount > 1 {
                draggableTrimBar
            }

            VStack(spacing: OpenJumpSpacing.sm) {
                OpenJumpPrimaryButton(
                    title: AppText.string("encoder.step.nextCalibrate", language: language),
                    systemImage: "arrow.right",
                    disabled: frameCount < 2
                ) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    advanceToCalibrate()
                }
            }
            .padding(.horizontal, OpenJumpSpacing.md)
            .padding(.top, OpenJumpSpacing.sm)
            .padding(.bottom, OpenJumpSpacing.md)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .background(theme.background)
        }
    }

    private var draggableTrimBar: some View {
        let count = max(frameCount, 1)
        let maxIdx = max(count - 1, 1)
        let times = flow.inspection?.frameTimesUs ?? []
        let startIdx = min(max(flow.trimDraft.startFrameIndex, 0), max(maxIdx - 1, 0))
        let endIdx = min(max(flow.trimDraft.endFrameIndex ?? lastFrameIndex, startIdx + 1), maxIdx)
        let startFrac = CGFloat(startIdx) / CGFloat(maxIdx)
        let endFrac = CGFloat(endIdx) / CGFloat(maxIdx)
        let currentFrac = CGFloat(min(max(flow.currentFrameIndex, 0), maxIdx)) / CGFloat(maxIdx)
        let isTrimmed = flow.resolvedTrimRange?.isTrimmed == true

        let startSec = times.indices.contains(startIdx) ? Double(times[startIdx]) / 1_000_000.0 : 0
        let endSec = times.indices.contains(endIdx) ? Double(times[endIdx]) / 1_000_000.0 : 0
        let durationSec = max(endSec - startSec, 0)

        return VStack(spacing: OpenJumpSpacing.xs) {
            GeometryReader { proxy in
                let handleW: CGFloat = 16
                let trackW = max(proxy.size.width - handleW * 2, 1)
                let h = proxy.size.height
                let startX = handleW + startFrac * trackW
                let endX = handleW + endFrac * trackW

                ZStack(alignment: .leading) {
                    // Base track + tick marks
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(white: 0.14))
                        .padding(.horizontal, handleW)
                        .overlay(
                            Canvas { context, size in
                                let innerW = max(size.width - handleW * 2, 1)
                                let ticks = min(max(12, count / 4), 36)
                                for i in 1..<ticks {
                                    let x = handleW + innerW * CGFloat(i) / CGFloat(ticks)
                                    let tall = i % 4 == 0
                                    let rect = CGRect(
                                        x: x - 0.5,
                                        y: tall ? size.height * 0.24 : size.height * 0.36,
                                        width: 1,
                                        height: tall ? size.height * 0.52 : size.height * 0.28
                                    )
                                    context.fill(Path(rect), with: .color(.white.opacity(tall ? 0.35 : 0.18)))
                                }
                            }
                            .allowsHitTesting(false)
                        )

                    // Dimmed excluded regions
                    if startFrac > 0 {
                        Rectangle()
                            .fill(Color.black.opacity(0.62))
                            .frame(width: max(startX - handleW, 0), height: h)
                            .offset(x: handleW)
                            .allowsHitTesting(false)
                    }
                    if endFrac < 1 {
                        Rectangle()
                            .fill(Color.black.opacity(0.62))
                            .frame(width: max(handleW + trackW - endX, 0), height: h)
                            .offset(x: endX)
                            .allowsHitTesting(false)
                    }

                    // Active trim frame borders (top + bottom rails)
                    Rectangle()
                        .fill(theme.primary.opacity(0.18))
                        .frame(width: max(endX - startX, 2), height: h)
                        .offset(x: startX)
                        .allowsHitTesting(false)
                    Rectangle()
                        .fill(theme.primary)
                        .frame(width: max(endX - startX, 2), height: 2.5)
                        .offset(x: startX, y: -(h / 2) + 1.25)
                        .allowsHitTesting(false)
                    Rectangle()
                        .fill(theme.primary)
                        .frame(width: max(endX - startX, 2), height: 2.5)
                        .offset(x: startX, y: (h / 2) - 1.25)
                        .allowsHitTesting(false)

                    // Scrub gesture across inner track
                    Color.clear
                        .contentShape(Rectangle())
                        .padding(.horizontal, handleW)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    if isPlaying { pausePlayback(snapToCurrentTime: false) }
                                    let f = min(max((value.location.x - handleW) / trackW, 0), 1)
                                    let target = Int((f * CGFloat(max(count - 1, 0))).rounded())
                                    flow.seekFrame(to: target)
                                }
                        )
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(AppText.string("jumps.video.frame", language: language))
                        .accessibilityValue("F\(flow.currentFrameIndex + 1)/\(count)")
                        .accessibilityAdjustableAction { direction in
                            switch direction {
                            case .increment: flow.seekFrame(to: min(flow.currentFrameIndex + 1, lastFrameIndex))
                            case .decrement: flow.seekFrame(to: max(flow.currentFrameIndex - 1, 0))
                            @unknown default: break
                            }
                        }
                        .accessibilityIdentifier("encoder.frameScrubber")

                    // Playhead
                    RoundedRectangle(cornerRadius: 2)
                        .fill(.white)
                        .frame(width: 3, height: h + 6)
                        .offset(x: handleW + currentFrac * trackW - 1.5)
                        .allowsHitTesting(false)

                    // Left draggable bracket handle `[`
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(theme.primary)
                            .frame(width: handleW, height: h)
                        Image(systemName: "chevron.compact.left")
                            .font(.caption.bold())
                            .foregroundStyle(theme.onPrimary)
                    }
                    .frame(width: 44, height: h)
                    .contentShape(Rectangle())
                    .offset(x: startX - handleW - 14)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if isPlaying { pausePlayback(snapToCurrentTime: false) }
                                let f = min(max((value.location.x - handleW) / trackW, 0), 1)
                                let rawIdx = Int((f * CGFloat(max(count - 1, 0))).rounded())
                                let clamped = min(max(rawIdx, 0), max(endIdx - 1, 0))
                                if clamped != flow.trimDraft.startFrameIndex {
                                    flow.trimDraft.startFrameIndex = clamped
                                    flow.seekFrame(to: clamped)
                                }
                            }
                    )

                    // Right draggable bracket handle `]`
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(theme.primary)
                            .frame(width: handleW, height: h)
                        Image(systemName: "chevron.compact.right")
                            .font(.caption.bold())
                            .foregroundStyle(theme.onPrimary)
                    }
                    .frame(width: 44, height: h)
                    .contentShape(Rectangle())
                    .offset(x: endX - 14)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if isPlaying { pausePlayback(snapToCurrentTime: false) }
                                let f = min(max((value.location.x - handleW) / trackW, 0), 1)
                                let rawIdx = Int((f * CGFloat(max(count - 1, 0))).rounded())
                                let clamped = min(max(rawIdx, min(startIdx + 1, lastFrameIndex)), lastFrameIndex)
                                let nextEnd: Int? = clamped >= lastFrameIndex ? nil : clamped
                                if nextEnd != flow.trimDraft.endFrameIndex {
                                    flow.trimDraft.endFrameIndex = nextEnd
                                    flow.seekFrame(to: clamped)
                                }
                            }
                    )
                }
            }
            .frame(height: 44)

            HStack(spacing: OpenJumpSpacing.xs) {
                if isTrimmed {
                    Text(verbatim: "\(EncoderParse.format(startSec, locale: locale, decimals: 1))–\(EncoderParse.format(endSec, locale: locale, decimals: 1)) s · \(EncoderParse.format(durationSec, locale: locale, decimals: 1)) s")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                    Spacer(minLength: 4)
                    Button {
                        flow.resetTrimToFullVideo()
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Color(white: 0.22), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(AppText.string("encoder.trim.reset", language: language))
                } else {
                    Text(AppText.string("encoder.step.trimHint", language: language))
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(verbatim: "\(EncoderParse.format(durationSec, locale: locale, decimals: 1)) s")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .padding(.horizontal, OpenJumpSpacing.md)
        .padding(.vertical, OpenJumpSpacing.sm)
        .background(Color.black)
    }

    // MARK: - Step 2: Clean Calibrate Dock

    private var calibrateBottomDock: some View {
        VStack(spacing: OpenJumpSpacing.sm) {
            if flow.calibrationMethod == .plate {
                plateSimpleCard
            } else {
                manualSimpleCard
            }

            EncoderCalibrationReminderBanner(language: language)

            if let errorText = flow.errorText {
                Text(verbatim: errorText)
                    .font(.caption)
                    .foregroundStyle(theme.error)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            OpenJumpPrimaryButton(
                title: AppText.string("encoder.analyze", language: language),
                systemImage: "waveform.path.ecg",
                disabled: !canSubmitAnalysis
            ) {
                teardownPlayback()
                referenceFieldFocused = false
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                flow.startAnalysis()
            }
            .accessibilityIdentifier("encoder.analyze")
        }
        .padding(.horizontal, OpenJumpSpacing.md)
        .padding(.top, OpenJumpSpacing.sm)
        .padding(.bottom, OpenJumpSpacing.md)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .background(theme.background)
        .overlay(alignment: .top) {
            Rectangle().fill(theme.outlineVariant.opacity(0.35)).frame(height: 0.5)
        }
    }

    private var plateSimpleCard: some View {
        VStack(spacing: OpenJumpSpacing.xs) {
            VStack(spacing: OpenJumpSpacing.sm) {
                // Status + Fine-tune + More Options menu
                HStack(spacing: OpenJumpSpacing.sm) {
                    if fourPointMode {
                        Circle()
                            .fill(theme.warning)
                            .frame(width: 9, height: 9)
                        Text(AppText.string("encoder.plate.fourPoints", language: language))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.warning)
                            .lineLimit(1)
                        Spacer()
                        Button {
                            fourPointMode = false
                            fourPoints = []
                            fourPointMessage = nil
                        } label: {
                            Text(AppText.string("common.cancel", language: language))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.warning)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 34)
                                .background(theme.warning.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    } else if flow.isDetectingPlate {
                        ProgressView().controlSize(.small)
                        Text(AppText.string("encoder.plate.detecting", language: language))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.onSurfaceVariant)
                        Spacer()
                    } else if flow.plateMatchesCurrentFrame {
                        if flow.plateReview?.canConfirm == true {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(theme.positive)
                            Text(AppText.string("encoder.plate.ready", language: language))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(theme.onSurface)
                                .lineLimit(1)
                        } else {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(theme.warning)
                            Text(AppText.string("encoder.plate.needsCheck", language: language))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(theme.warning)
                                .lineLimit(1)
                        }

                        Spacer()

                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) { showFineAdjust.toggle() }
                        } label: {
                            Label(AppText.string("encoder.plate.fineAdjust", language: language), systemImage: "scope")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(showFineAdjust ? theme.onPrimary : theme.onSurface)
                                .padding(.horizontal, 11)
                                .frame(minHeight: 34)
                                .background(showFineAdjust ? theme.primary : theme.surfaceContainerHigh, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("encoder.plate.fineAdjust")
                    } else {
                        Button {
                            runPlateDetection(hint: nil)
                        } label: {
                            Label(AppText.string("encoder.plate.detect", language: language), systemImage: "viewfinder.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.onPrimary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 36)
                                .background(theme.primary, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("encoder.plate.detect")
                        Spacer()
                    }

                    if !fourPointMode {
                        Menu {
                            if flow.plateMatchesCurrentFrame {
                                Button {
                                    runPlateDetection(hint: nil)
                                } label: {
                                    Label(
                                        AppText.string("encoder.plate.redetect", language: language),
                                        systemImage: "viewfinder.circle.fill"
                                    )
                                }
                                .accessibilityIdentifier("encoder.plate.redetect")
                            }

                            Button {
                                let entering = !fourPointMode
                                fourPointMode = entering
                                fourPoints = []
                                fourPointMessage = nil
                                if entering {
                                    showFineAdjust = false
                                }
                            } label: {
                                Label(
                                    AppText.string("encoder.plate.fourPoints", language: language),
                                    systemImage: "hand.tap"
                                )
                            }
                            .accessibilityIdentifier("encoder.plate.fourPoints")

                            Divider()

                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    flow.calibrationMethod = .manualAB
                                }
                            } label: {
                                Label(AppText.string("encoder.method.switchToAB", language: language), systemImage: "ruler")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.title3)
                                .foregroundStyle(theme.onSurfaceVariant)
                                .frame(width: 36, height: 36)
                        }
                        .accessibilityIdentifier("encoder.calibrationMethod")
                    }
                }

                // Compact diameter selector
                let isImperial = flow.isImperialReference
                let platePresets: [(Double, String)] = isImperial
                    ? [(0.45, "17.7 in"), (0.35, "13.8 in"), (0.20, "7.9 in")]
                    : [(0.45, "45 cm"), (0.35, "35 cm"), (0.20, "20 cm")]
                HStack(spacing: 6) {
                    Text(verbatim: "Ø")
                        .font(.caption.bold())
                        .foregroundStyle(theme.onSurfaceVariant)
                    TextField(
                        "",
                        text: $flow.referenceText,
                        prompt: Text(isImperial ? "17.7" : "0.45")
                            .foregroundColor(theme.onSurfaceVariant)
                    )
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.decimalPad)
                        .focused($referenceFieldFocused)
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(theme.onSurface)
                        .tint(theme.primary)
                        .frame(width: 58, height: 34)
                        .padding(.horizontal, 6)
                        .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(theme.outlineVariant.opacity(0.7), lineWidth: 1)
                        )
                        .accessibilityLabel(AppText.string("settings.plate", language: language))
                    Text(verbatim: isImperial ? "in" : "m").font(.caption).foregroundStyle(theme.onSurfaceVariant)

                    ForEach(platePresets, id: \.1) { meters, label in
                        let formatted = flow.formattedReferenceText(forMeters: meters)
                        let isSelected = flow.activePlateDiameterMeters.map { abs($0 - meters) < 0.005 } ?? false
                        Button {
                            referenceFieldFocused = false
                            flow.referenceText = formatted
                        } label: {
                            Text(verbatim: label)
                                .font(.caption2.bold().monospacedDigit())
                                .foregroundStyle(isSelected ? theme.onPrimary : theme.onSurfaceVariant)
                                .padding(.horizontal, 9)
                                .frame(minHeight: 30)
                                .background(isSelected ? theme.primary : theme.surfaceContainerHigh, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer(minLength: 0)
                }
            }
            .padding(12)
            .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(theme.outlineVariant.opacity(0.45), lineWidth: 1)
            )

            if showFineAdjust && flow.plateMatchesCurrentFrame && !fourPointMode {
                HStack(spacing: OpenJumpSpacing.xs) {
                    nudgePad
                    Spacer()
                    RepeatingStepButton(isCoarse: false, isEnabled: true, action: { adjustPlateRadius(deltaPx: -2) }) {
                        Image(systemName: "minus.circle")
                            .font(.title3)
                            .foregroundStyle(theme.onSurface)
                            .frame(width: 44, height: 44)
                            .background(theme.surfaceContainerHigh, in: Circle())
                    }
                    .accessibilityLabel(AppText.string("encoder.plate.shrink", language: language))
                    RepeatingStepButton(isCoarse: false, isEnabled: true, action: { adjustPlateRadius(deltaPx: 2) }) {
                        Image(systemName: "plus.circle")
                            .font(.title3)
                            .foregroundStyle(theme.onSurface)
                            .frame(width: 44, height: 44)
                            .background(theme.surfaceContainerHigh, in: Circle())
                    }
                    .accessibilityLabel(AppText.string("encoder.plate.grow", language: language))
                }
            }

            plateReviewBanner
        }
    }

    private var manualSimpleCard: some View {
        let diag = manualDiagnostics
        return VStack(spacing: OpenJumpSpacing.xs) {
            VStack(spacing: OpenJumpSpacing.sm) {
                HStack(spacing: OpenJumpSpacing.xs) {
                    manualStepBadge("A", done: placedA, active: manualStep == 0 || (manualStep == 3 && flow.target == .pointA)) {
                        flow.target = .pointA
                    }
                    manualStepBadge("B", done: placedB, active: manualStep == 1 || (manualStep == 3 && flow.target == .pointB)) {
                        flow.target = .pointB
                    }
                    manualStepBadge("◎", done: placedTarget, active: manualStep == 2 || (manualStep == 3 && flow.target == .seed)) {
                        flow.target = .seed
                    }

                    Spacer(minLength: 4)

                    if placedA || placedB || placedTarget {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) { showFineAdjust.toggle() }
                        } label: {
                            Label(AppText.string("encoder.plate.fineAdjust", language: language), systemImage: "scope")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(showFineAdjust ? theme.onPrimary : theme.onSurface)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 34)
                                .background(showFineAdjust ? theme.primary : theme.surfaceContainerHigh, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("encoder.ab.fineAdjust")
                    }

                    Menu {
                        Button {
                            placedA = false
                            placedB = false
                            placedTarget = false
                            showFineAdjust = false
                            seedQualityTask?.cancel()
                            manualSeedQuality = nil
                            flow.target = .pointA
                            activeLoupeCanvasPoint = nil
                        } label: {
                            Label(AppText.string("encoder.live.free.reset", language: language), systemImage: "arrow.counterclockwise")
                        }

                        Divider()

                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                flow.calibrationMethod = .plate
                            }
                        } label: {
                            Label(AppText.string("encoder.method.switchToPlate", language: language), systemImage: "circle.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityIdentifier("encoder.calibrationMethod")
                }

                let isImperial = flow.isImperialReference
                let manualPresets: [(Double, String)] = isImperial
                    ? [(0.4572, "18 in"), (0.9144, "36 in"), (1.524, "60 in")]
                    : [(0.45, "0.45 m"), (1.0, "1.00 m"), (1.5, "1.50 m")]
                HStack(spacing: 6) {
                    TextField(
                        "",
                        text: $flow.referenceText,
                        prompt: Text(isImperial ? "18.0" : "1.00")
                            .foregroundColor(theme.onSurfaceVariant)
                    )
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.decimalPad)
                        .focused($referenceFieldFocused)
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(theme.onSurface)
                        .tint(theme.primary)
                        .frame(width: 62, height: 34)
                        .padding(.horizontal, 6)
                        .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(theme.outlineVariant.opacity(0.7), lineWidth: 1)
                        )
                        .accessibilityLabel(AppText.string("encoder.referenceLength", language: language))
                        .accessibilityIdentifier("encoder.referenceLength")
                    Text(verbatim: isImperial ? "in" : "m").font(.caption).foregroundStyle(theme.onSurfaceVariant)

                    ForEach(manualPresets, id: \.1) { meters, label in
                        let formatted = flow.formattedReferenceText(forMeters: meters)
                        let isSelected = flow.activePlateDiameterMeters.map { abs($0 - meters) < 0.008 } ?? false
                        Button {
                            referenceFieldFocused = false
                            flow.referenceText = formatted
                        } label: {
                            Text(verbatim: label)
                                .font(.caption2.bold().monospacedDigit())
                                .foregroundStyle(isSelected ? theme.onPrimary : theme.onSurfaceVariant)
                                .padding(.horizontal, 8)
                                .frame(minHeight: 30)
                                .background(isSelected ? theme.primary : theme.surfaceContainerHigh, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer(minLength: 0)
                }
            }
            .padding(12)
            .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(theme.outlineVariant.opacity(0.45), lineWidth: 1)
            )

            if showFineAdjust && (placedA || placedB || placedTarget) {
                nudgePad
                    .frame(maxWidth: .infinity, alignment: .center)
            }

            if placedA && placedB {
                if diag?.precisionTier == .tooShort {
                    manualStatusBanner(
                        AppText.string("encoder.live.free.tooClose", language: language),
                        color: theme.error,
                        identifier: "encoder.ab.tooClose"
                    )
                } else if flow.activePlateDiameterMeters == nil {
                    manualStatusBanner(
                        AppText.string("encoder.ab.referenceInvalid", language: language),
                        color: theme.error,
                        identifier: "encoder.ab.referenceInvalid"
                    )
                } else if diag?.precisionTier == .lowPrecision {
                    manualStatusBanner(
                        AppText.string("encoder.ab.lowPrecisionWarning", language: language),
                        color: theme.warning,
                        identifier: "encoder.ab.lowPrecisionWarning"
                    )
                }
            }

            if placedTarget && manualSeedQuality?.level == .weak {
                manualStatusBanner(
                    AppText.string("encoder.ab.weakSeedWarning", language: language),
                    color: theme.warning,
                    identifier: "encoder.ab.weakSeedWarning"
                )
            }
        }
    }

    private func manualStatusBanner(_ text: String, color: Color, identifier: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption.bold())
                .foregroundStyle(color)
            Text(verbatim: text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityIdentifier(identifier)
    }

    private func manualStepBadge(_ symbol: String, done: Bool, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if done {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption.bold())
                        .foregroundStyle(theme.positive)
                }
                Text(verbatim: symbol)
                    .font(.caption.bold())
                    .foregroundStyle(active ? theme.onPrimary : theme.onSurface)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(
                active ? theme.primary : theme.surfaceContainerHigh,
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var plateReviewBanner: some View {
        if flow.detectedPlate != nil, flow.plateMatchesCurrentFrame, let review = flow.plateReview {
            if !review.withinPresentationBounds {
                Text(AppText.string("encoder.plate.outsideFrame", language: language))
                    .font(.caption)
                    .foregroundStyle(theme.error)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(theme.error.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityIdentifier("encoder.plate.outsideFrame")
            } else if review.requiresAdjustment && !review.adjusted {
                if review.isOblique && review.obliqueOverrideEligible {
                    Toggle(isOn: $flow.obliqueConfirmed) {
                        Text(AppText.string("encoder.plate.confirmOblique", language: language))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.warning)
                    }
                    .tint(theme.warning)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityIdentifier("encoder.plate.confirmOblique")
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(AppText.string("encoder.plate.uncertain", language: language))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.warning)
                            .accessibilityIdentifier("encoder.plate.uncertain")
                        Button {
                            flow.plateAdjusted = true
                        } label: {
                            Text(AppText.string("encoder.plate.acceptAsIs", language: language))
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("encoder.plate.acceptAsIs")
                    }
                    .padding(10)
                    .background(theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    // MARK: - Playback helpers

    private func togglePlayback() {
        if isPlaying {
            pausePlayback(snapToCurrentTime: true)
            return
        }
        guard let url = flow.videoURL, let times = flow.inspection?.frameTimesUs, times.count > 1 else {
            return
        }
        let player: AVPlayer
        if let existing = previewPlayer, (existing.currentItem?.asset as? AVURLAsset)?.url == url {
            player = existing
        } else {
            let created = AVPlayer(url: url)
            created.actionAtItemEnd = .pause
            previewPlayer = created
            player = created
        }
        let startIndex = flow.currentFrameIndex >= lastFrameIndex ? 0 : flow.currentFrameIndex
        let targetPts = max(times[min(max(startIndex, 0), times.count - 1)], 0)
        flow.currentFrameIndex = startIndex
        player.seek(
            to: CMTime(value: targetPts, timescale: 1_000_000),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
        let floatRate = Float(PlaybackSpeed.normalized(playbackRate))
        player.defaultRate = floatRate
        player.rate = floatRate
        isPlaying = true
    }

    private func pausePlayback(snapToCurrentTime: Bool) {
        let times = flow.inspection?.frameTimesUs ?? []
        let resolvedIndex: Int?
        if snapToCurrentTime, let player = previewPlayer, !times.isEmpty {
            let sec = player.currentTime().seconds
            if sec.isFinite && sec >= 0 {
                let ptsUs = Int64((sec * 1_000_000.0).rounded())
                resolvedIndex = FrameNavigation.nearestIndex(ptsUs: ptsUs, frameTimesUs: times)
            } else {
                resolvedIndex = flow.currentFrameIndex
            }
        } else {
            resolvedIndex = nil
        }
        previewPlayer?.pause()
        isPlaying = false
        if let resolvedIndex {
            flow.seekFrame(to: resolvedIndex)
        }
    }

    private func teardownPlayback() {
        previewPlayer?.pause()
        previewPlayer = nil
        isPlaying = false
    }

    private func stepFrame(by delta: Int) {
        let times = flow.inspection?.frameTimesUs ?? []
        guard !times.isEmpty else { return }
        let baseIndex: Int
        if isPlaying, let player = previewPlayer {
            let sec = player.currentTime().seconds
            if sec.isFinite && sec >= 0,
               let nearest = FrameNavigation.nearestIndex(
                   ptsUs: Int64((sec * 1_000_000.0).rounded()),
                   frameTimesUs: times
               ) {
                baseIndex = nearest
            } else {
                baseIndex = flow.currentFrameIndex
            }
            previewPlayer?.pause()
            isPlaying = false
        } else {
            baseIndex = flow.currentFrameIndex
        }
        let target = min(max(baseIndex + delta, 0), lastFrameIndex)
        flow.seekFrame(to: target)
    }

    // MARK: - Gestures & coordinate mapping

    private func clampPan(_ proposed: CGSize, zoom: CGFloat, fitRect: CGRect) -> CGSize {
        guard zoom > 1.01, fitRect.width > 0, fitRect.height > 0 else { return .zero }
        let clamped = AngleViewportTransform.clampedPan(
            panX: Double(proposed.width),
            panY: Double(proposed.height),
            fitted: (
                x: Double(fitRect.minX),
                y: Double(fitRect.minY),
                width: Double(fitRect.width),
                height: Double(fitRect.height)
            ),
            zoom: Double(zoom)
        )
        return CGSize(width: clamped.x, height: clamped.y)
    }

    private func stageDragGesture(fitRect: CGRect, contentSize: CGSize, container: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("encoder.outerStage"))
            .onChanged { gesture in
                guard !isPinching, !didPinchInGesture else { return }
                stageDragActive = true
                let moved = hypot(gesture.translation.width, gesture.translation.height)
                if zoom > 1.05 {
                    if moved >= 6 {
                        didPanInGesture = true
                        pan = clampPan(
                            CGSize(
                                width: lastPan.width + gesture.translation.width,
                                height: lastPan.height + gesture.translation.height
                            ),
                            zoom: zoom,
                            fitRect: fitRect
                        )
                    }
                    return
                }
                guard step == .calibrate else { return }
                if flow.calibrationMethod == .plate, !fourPointMode,
                   flow.plateMatchesCurrentFrame, let plate = flow.detectedPlate, moved >= 4 {
                    let origin = plateDragStartCenter ?? plate.center
                    let offset = plateStageDragOffset ?? gesture.translation
                    if plateDragStartCenter == nil {
                        plateDragStartCenter = origin
                        plateStageDragOffset = offset
                        ellipseDragMode = .center
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    didDragPlateInStage = true
                    let dxPx = Double((gesture.translation.width - offset.width) / max(fitRect.width, 1)) * Double(contentSize.width)
                    let dyPx = Double((gesture.translation.height - offset.height) / max(fitRect.height, 1)) * Double(contentSize.height)
                    let nextCenter = TrackingPoint(x: origin.x + dxPx, y: origin.y + dyPx)
                    flow.updatePlateGeometry(
                        center: nextCenter,
                        majorAxisPx: plate.ellipseMajorAxisPx,
                        minorAxisPx: plate.ellipseMinorAxisPx,
                        angleRadians: plate.ellipseAngleRadians
                    )
                    let actualCenter = flow.detectedPlate?.center ?? nextCenter
                    let sx = fitRect.width / max(contentSize.width, 1)
                    let sy = fitRect.height / max(contentSize.height, 1)
                    let localPt = CGPoint(
                        x: fitRect.minX + CGFloat(actualCenter.x) * sx,
                        y: fitRect.minY + CGFloat(actualCenter.y) * sy
                    )
                    activeLoupeCanvasPoint = stagePointToScreen(localPt, container: container)
                }
            }
            .onEnded { gesture in
                plateDragStartCenter = nil
                plateStageDragOffset = nil
                ellipseDragMode = nil
                activeLoupeCanvasPoint = nil
                stageDragActive = false
                if didPinchInGesture {
                    if !isPinching {
                        didPinchInGesture = false
                    }
                    didPanInGesture = false
                    didDragPlateInStage = false
                    pan = clampPan(pan, zoom: zoom, fitRect: fitRect)
                    lastPan = pan
                    return
                }
                if didPanInGesture {
                    didPanInGesture = false
                    didDragPlateInStage = false
                    pan = clampPan(pan, zoom: zoom, fitRect: fitRect)
                    lastPan = pan
                    return
                }
                if didDragPlateInStage {
                    didDragPlateInStage = false
                    return
                }
                let moved = hypot(gesture.translation.width, gesture.translation.height)
                if zoom > 1.05 {
                    pan = clampPan(pan, zoom: zoom, fitRect: fitRect)
                    lastPan = pan
                }
                guard step == .calibrate, moved < 10 else { return }
                if referenceFieldFocused {
                    referenceFieldFocused = false
                    return
                }
                let localX = (gesture.location.x - container.width * 0.5 - pan.width) / max(zoom, 1) + container.width * 0.5
                let localY = (gesture.location.y - container.height * 0.5 - pan.height) / max(zoom, 1) + container.height * 0.5
                let fx = min(max((localX - fitRect.minX) / max(fitRect.width, 1), 0), 1)
                let fy = min(max((localY - fitRect.minY) / max(fitRect.height, 1), 0), 1)
                if flow.calibrationMethod == .plate {
                    let px = TrackingPoint(x: Double(fx) * Double(contentSize.width), y: Double(fy) * Double(contentSize.height))
                    if fourPointMode {
                        addFourPoint(px)
                    } else if !flow.plateMatchesCurrentFrame || flow.detectedPlate == nil {
                        runPlateDetection(hint: px)
                    }
                } else if manualStep < 3 {
                    let pt = CGPoint(x: fx, y: fy)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    switch manualStep {
                    case 0:
                        flow.pointA = pt
                        placedA = true
                        flow.target = .pointB
                    case 1:
                        flow.pointB = pt
                        placedB = true
                        flow.target = .seed
                    default:
                        flow.seed = pt
                        placedTarget = true
                        flow.target = .seed
                        refreshManualSeedQuality()
                    }
                    flow.noteManualCalibrationEdited()
                }
            }
    }

    // MARK: - Precision video overlays

    @ViewBuilder
    private func manualOverlay(in rect: CGRect, container: CGSize) -> some View {
        let pA = CGPoint(x: rect.minX + flow.pointA.x * rect.width, y: rect.minY + flow.pointA.y * rect.height)
        let pB = CGPoint(x: rect.minX + flow.pointB.x * rect.width, y: rect.minY + flow.pointB.y * rect.height)
        let mid = CGPoint(x: (pA.x + pB.x) * 0.5, y: (pA.y + pB.y) * 0.5)
        let invZoom = 1 / max(zoom, 1)
        let diag = manualDiagnostics

        if placedA && placedB {
            let lineColor: Color = {
                guard let diag else { return .yellow }
                switch diag.precisionTier {
                case .tooShort: return theme.error
                case .lowPrecision: return theme.warning
                case .good: return diag.isAlignedToAxis ? theme.positive : .yellow
                }
            }()

            Path { path in
                path.move(to: pA)
                path.addLine(to: pB)
            }
            .stroke(Color.black.opacity(0.6), style: StrokeStyle(lineWidth: 4.5 * invZoom, lineCap: .round))
            .allowsHitTesting(false)

            Path { path in
                path.move(to: pA)
                path.addLine(to: pB)
            }
            .stroke(lineColor, style: StrokeStyle(lineWidth: 2.2 * invZoom, dash: [6 * invZoom, 4 * invZoom]))
            .allowsHitTesting(false)

            let badgeParts: [String] = {
                var parts: [String] = []
                if !flow.referenceText.isEmpty {
                    let unitLabel = flow.isImperialReference ? "in" : "m"
                    parts.append("\(flow.referenceText) \(unitLabel)")
                }
                if let diag {
                    parts.append("\(Int(diag.pixelDistance.rounded())) px")
                    if diag.isAlignedToAxis {
                        parts.append(diag.alignment == .vertical ? "90°" : "0°")
                    }
                }
                return parts
            }()
            if !badgeParts.isEmpty {
                Text(verbatim: badgeParts.joined(separator: " · "))
                    .font(.caption2.bold().monospacedDigit())
                    .foregroundStyle(lineColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.78), in: Capsule())
                    .overlay(Capsule().stroke(lineColor.opacity(0.5), lineWidth: 1))
                    .scaleEffect(invZoom)
                    .position(x: mid.x, y: mid.y - 16 * invZoom)
                    .allowsHitTesting(false)
            }
        }

        if placedA {
            marker(.pointA, position: $flow.pointA, in: rect, container: container, label: "A", key: "encoder.pointA")
        }
        if placedB {
            marker(.pointB, position: $flow.pointB, in: rect, container: container, label: "B", key: "encoder.pointB")
        }
        if placedTarget {
            marker(.seed, position: $flow.seed, in: rect, container: container, label: "◎", key: "encoder.seed")
        }
    }

    @ViewBuilder
    private func fourPointOverlay(in rect: CGRect, contentSize: CGSize) -> some View {
        let sx = rect.width / max(contentSize.width, 1)
        let sy = rect.height / max(contentSize.height, 1)
        ForEach(Array(fourPoints.enumerated()), id: \.offset) { index, point in
            let pos = CGPoint(x: rect.minX + CGFloat(point.x) * sx, y: rect.minY + CGFloat(point.y) * sy)
            Text(verbatim: "\(index + 1)")
                .font(.caption.bold())
                .foregroundStyle(.black)
                .frame(width: 28, height: 28)
                .background(Color.yellow, in: Circle())
                .overlay(Circle().stroke(.white, lineWidth: 1.5))
                .scaleEffect(1 / max(zoom, 1))
                .position(pos)
                .allowsHitTesting(false)
        }
    }

    private func framePoint(_ location: CGPoint, in rect: CGRect, contentSize: CGSize) -> ImagePoint {
        let fx = min(max((location.x - rect.minX) / max(rect.width, 1), 0), 1)
        let fy = min(max((location.y - rect.minY) / max(rect.height, 1), 0), 1)
        return ImagePoint(x: Double(fx) * Double(contentSize.width), y: Double(fy) * Double(contentSize.height))
    }

    private func addFourPoint(_ point: TrackingPoint) {
        guard fourPointMode, fourPoints.count < 4 else { return }
        fourPoints.append(point)
        fourPointMessage = nil
        if fourPoints.count == 4 {
            let accepted = flow.applyPlateBoundaryPoints(fourPoints.map { ImagePoint(x: $0.x, y: $0.y) })
            if accepted {
                fourPointMode = false
                fourPoints = []
                fourPointMessage = nil
                return
            }
            fourPoints = []
            fourPointMessage = flow.plateHintMessage
                ?? AppText.string("encoder.plate.fourPointsRetry", language: language)
        }
    }

    @ViewBuilder
    private func plateOverlay(in rect: CGRect, contentSize: CGSize, container: CGSize) -> some View {
        if let plate = flow.detectedPlate, flow.plateMatchesCurrentFrame {
            let sx = rect.width / max(contentSize.width, 1)
            let sy = rect.height / max(contentSize.height, 1)
            let cx = rect.minX + CGFloat(plate.center.x) * sx
            let cy = rect.minY + CGFloat(plate.center.y) * sy
            let majorW = CGFloat(plate.ellipseMajorAxisPx) * sx
            let minorH = CGFloat(plate.ellipseMinorAxisPx) * sy
            let review = flow.plateReview
            let strokeColor: Color = review?.canConfirm == true ? theme.positive : theme.warning
            let invZoom = 1 / max(zoom, 1)
            let geometry = PlateEllipseGeometry(
                center: ImagePoint(x: plate.center.x, y: plate.center.y),
                majorAxisPx: plate.ellipseMajorAxisPx,
                minorAxisPx: plate.ellipseMinorAxisPx,
                angleRadians: plate.ellipseAngleRadians
            )

            let majorFrame = PlateProposalGeometry.handlePoint(geometry)
            let minorFrame = PlateProposalGeometry.minorHandlePoint(geometry)
            let majorScreen = CGPoint(x: rect.minX + CGFloat(majorFrame.x) * sx, y: rect.minY + CGFloat(majorFrame.y) * sy)
            let minorScreen = CGPoint(x: rect.minX + CGFloat(minorFrame.x) * sx, y: rect.minY + CGFloat(minorFrame.y) * sy)

            if !fourPointMode {
                Path { path in
                    path.move(to: CGPoint(x: cx, y: cy))
                    path.addLine(to: majorScreen)
                    path.move(to: CGPoint(x: cx, y: cy))
                    path.addLine(to: minorScreen)
                }
                .stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1.2 * invZoom, dash: [5 * invZoom, 4 * invZoom]))
                .allowsHitTesting(false)
            }

            Ellipse()
                .stroke(Color.black.opacity(0.55), lineWidth: 5.0 * invZoom)
                .frame(width: majorW, height: minorH)
                .rotationEffect(.radians(plate.ellipseAngleRadians))
                .position(x: cx, y: cy)
                .allowsHitTesting(false)

            Ellipse()
                .stroke(strokeColor, lineWidth: 2.5 * invZoom)
                .frame(width: majorW, height: minorH)
                .rotationEffect(.radians(plate.ellipseAngleRadians))
                .position(x: cx, y: cy)
                .allowsHitTesting(false)

            if let perspective = plate.perspectiveModel(), plate.perspectiveRatio < 0.96 {
                let halfVert = CGFloat(perspective.effectiveVerticalDiameterPx * 0.5) * sy
                Path { path in
                    path.move(to: CGPoint(x: cx, y: cy - halfVert))
                    path.addLine(to: CGPoint(x: cx, y: cy + halfVert))
                }
                .stroke(
                    strokeColor.opacity(0.6),
                    style: StrokeStyle(lineWidth: 1.5 * invZoom, dash: [4 * invZoom, 3 * invZoom])
                )
                .allowsHitTesting(false)
            }

            if !fourPointMode {
                let screenMajorR = majorW * zoom * 0.5
                let handleHitSize: CGFloat = screenMajorR < 34 ? max(28, min(44, screenMajorR * 1.15)) : 44
                plateCenterHandle(
                    plate: plate,
                    at: CGPoint(x: cx, y: cy),
                    strokeColor: strokeColor,
                    hitSize: handleHitSize,
                    rect: rect,
                    contentSize: contentSize,
                    container: container
                )
                handleView(.handle, at: majorScreen, geometry: geometry, hitSize: handleHitSize, rect: rect, contentSize: contentSize, container: container)
                handleView(.minorHandle, at: minorScreen, geometry: geometry, hitSize: handleHitSize, rect: rect, contentSize: contentSize, container: container)
            } else {
                let arm = 8.0 * invZoom
                Path { path in
                    path.move(to: CGPoint(x: cx - arm, y: cy))
                    path.addLine(to: CGPoint(x: cx + arm, y: cy))
                    path.move(to: CGPoint(x: cx, y: cy - arm))
                    path.addLine(to: CGPoint(x: cx, y: cy + arm))
                }
                .stroke(strokeColor.opacity(0.85), lineWidth: 1.4 * invZoom)
                .allowsHitTesting(false)

                Circle()
                    .fill(strokeColor)
                    .frame(width: 7 * invZoom, height: 7 * invZoom)
                    .position(x: cx, y: cy)
                    .allowsHitTesting(false)
            }

            let badgeText: String = {
                let px = "\(Int(plate.ellipseMajorAxisPx.rounded())) px"
                if plate.perspectiveModel() != nil && plate.estimatedTiltDegrees >= 10 {
                    return "\(px) · ~\(Int(plate.estimatedTiltDegrees.rounded()))°"
                }
                return px
            }()
            Text(verbatim: badgeText)
                .font(.caption2.bold().monospacedDigit())
                .foregroundStyle(strokeColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.75), in: Capsule())
                .overlay(Capsule().stroke(strokeColor.opacity(0.45), lineWidth: 1))
                .scaleEffect(invZoom)
                .position(x: cx, y: max(rect.minY + 18 * invZoom, cy - max(majorW, minorH) * 0.5 - 16 * invZoom))
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func plateCenterHandle(
        plate: PlateDetection,
        at point: CGPoint,
        strokeColor: Color,
        hitSize: CGFloat,
        rect: CGRect,
        contentSize: CGSize,
        container: CGSize
    ) -> some View {
        let dragging = ellipseDragMode == .center
        let invZoom = 1 / max(zoom, 1)
        ZStack {
            Circle()
                .fill(Color.black.opacity(dragging ? 0.18 : 0.36))
                .frame(width: 18, height: 18)
            Circle()
                .stroke(strokeColor, lineWidth: dragging ? 2.0 : 1.5)
                .frame(width: 18, height: 18)
            Path { path in
                path.move(to: CGPoint(x: 3, y: 9))
                path.addLine(to: CGPoint(x: 15, y: 9))
                path.move(to: CGPoint(x: 9, y: 3))
                path.addLine(to: CGPoint(x: 9, y: 15))
            }
            .stroke(strokeColor.opacity(0.95), lineWidth: 1.3)
            .frame(width: 18, height: 18)
            Circle()
                .fill(strokeColor)
                .frame(width: 4, height: 4)
        }
        .frame(width: hitSize, height: hitSize)
        .contentShape(Circle())
        .scaleEffect(dragging ? 1.12 : 1.0)
        .scaleEffect(invZoom)
        .position(point)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("encoder.calibration"))
                .onChanged { drag in
                    guard !isPinching else { return }
                    let origin = plateDragStartCenter ?? plate.center
                    if plateDragStartCenter == nil {
                        plateDragStartCenter = origin
                        ellipseDragMode = .center
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    let dxPx = Double(drag.translation.width / max(rect.width, 1)) * Double(contentSize.width)
                    let dyPx = Double(drag.translation.height / max(rect.height, 1)) * Double(contentSize.height)
                    let nextCenter = TrackingPoint(x: origin.x + dxPx, y: origin.y + dyPx)
                    flow.updatePlateGeometry(
                        center: nextCenter,
                        majorAxisPx: plate.ellipseMajorAxisPx,
                        minorAxisPx: plate.ellipseMinorAxisPx,
                        angleRadians: plate.ellipseAngleRadians
                    )
                    let actualCenter = flow.detectedPlate?.center ?? nextCenter
                    let sx = rect.width / max(contentSize.width, 1)
                    let sy = rect.height / max(contentSize.height, 1)
                    let localPt = CGPoint(
                        x: rect.minX + CGFloat(actualCenter.x) * sx,
                        y: rect.minY + CGFloat(actualCenter.y) * sy
                    )
                    activeLoupeCanvasPoint = stagePointToScreen(localPt, container: container)
                }
                .onEnded { _ in
                    plateDragStartCenter = nil
                    ellipseDragMode = nil
                    activeLoupeCanvasPoint = nil
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(AppText.string("encoder.plate.centerHandle", language: language))
        .accessibilityHint(AppText.string("encoder.plate.centerHint", language: language))
        .accessibilityIdentifier("encoder.plate.centerHandle")
    }

    @ViewBuilder
    private func handleView(
        _ mode: PlateDragMode,
        at point: CGPoint,
        geometry: PlateEllipseGeometry,
        hitSize: CGFloat,
        rect: CGRect,
        contentSize: CGSize,
        container: CGSize
    ) -> some View {
        let isMajor = mode == .handle
        let dragging = ellipseDragMode == mode
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.75))
                .frame(width: isMajor ? 26 : 22, height: isMajor ? 26 : 22)
            Circle()
                .fill(isMajor ? theme.warning : Color.white)
                .frame(width: isMajor ? 16 : 12, height: isMajor ? 16 : 12)
            if !isMajor {
                Circle().stroke(theme.warning, lineWidth: 2).frame(width: 20, height: 20)
            }
        }
        .frame(width: hitSize, height: hitSize)
        .contentShape(Circle())
        .scaleEffect(dragging ? 1.15 : 1.0)
        .scaleEffect(1 / max(zoom, 1))
        .position(point)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("encoder.calibration"))
                .onChanged { drag in
                    guard !isPinching else { return }
                    if ellipseDragStart == nil {
                        ellipseDragStart = geometry
                        let startFrame = framePoint(drag.startLocation, in: rect, contentSize: contentSize)
                        ellipseDragOffsets = PlateProposalGeometry.grabOffsets(geometry: geometry, grabPoint: startFrame)
                        ellipseDragMode = mode
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    guard let start = ellipseDragStart,
                          let offsets = ellipseDragOffsets else { return }
                    let startFrame = framePoint(drag.startLocation, in: rect, contentSize: contentSize)
                    let dx = Double(drag.translation.width / max(rect.width, 1)) * Double(contentSize.width)
                    let dy = Double(drag.translation.height / max(rect.height, 1)) * Double(contentSize.height)
                    let dragPoint = ImagePoint(x: startFrame.x + dx, y: startFrame.y + dy)
                    let next: PlateEllipseGeometry
                    switch mode {
                    case .handle:
                        next = PlateProposalGeometry.draggedMajorHandle(
                            start: start, dragPoint: dragPoint, offsets: offsets
                        )
                    case .minorHandle:
                        next = PlateProposalGeometry.draggedMinorHandle(
                            start: start, dragPoint: dragPoint, offsets: offsets
                        )
                    case .center:
                        next = start
                    }
                    flow.updatePlateGeometry(
                        center: TrackingPoint(x: next.center.x, y: next.center.y),
                        majorAxisPx: next.majorAxisPx,
                        minorAxisPx: next.minorAxisPx,
                        angleRadians: next.angleRadians
                    )
                    activeLoupeCanvasPoint = stagePointToScreen(drag.location, container: container)
                }
                .onEnded { _ in
                    ellipseDragStart = nil
                    ellipseDragOffsets = nil
                    ellipseDragMode = nil
                    activeLoupeCanvasPoint = nil
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(AppText.string(
            isMajor ? "encoder.plate.handleMajor" : "encoder.plate.handleMinor", language: language
        ))
        .accessibilityHint(AppText.string("encoder.plate.handleHint", language: language))
        .accessibilityAction(named: AppText.string(
            isMajor ? "encoder.plate.rotateLeft" : "encoder.plate.grow", language: language
        )) {
            if isMajor { rotatePlate(byRadians: -0.0873) } else { growPlate(by: 4) }
        }
        .accessibilityAction(named: AppText.string(
            isMajor ? "encoder.plate.rotateRight" : "encoder.plate.shrink", language: language
        )) {
            if isMajor { rotatePlate(byRadians: 0.0873) } else { growPlate(by: -4) }
        }
        .accessibilityIdentifier(isMajor ? "encoder.plate.majorHandle" : "encoder.plate.minorHandle")
    }

    private func marker(
        _ target: CalibrationTarget,
        position: Binding<CGPoint>,
        in rect: CGRect,
        container: CGSize,
        label: String,
        key: String
    ) -> some View {
        let active = flow.target == target
        let color: Color = {
            switch target {
            case .pointA: return .yellow
            case .pointB: return .cyan
            case .seed: return manualSeedQuality?.level == .weak ? theme.warning : accentColor
            }
        }()
        let point = position.wrappedValue
        let ringSize: CGFloat = target == .seed ? (active ? 32 : 26) : (active ? 26 : 22)
        let badgeOffsetX: CGFloat = target == .pointA ? -17 : 17
        return ZStack {
            // Hollow crosshair reticle so the exact alignment pixel stays visible
            Circle()
                .stroke(Color.black.opacity(0.75), lineWidth: 3.5)
                .frame(width: ringSize, height: ringSize)
            Circle()
                .stroke(color, lineWidth: active ? 2.2 : 1.7)
                .frame(width: ringSize, height: ringSize)
            Path { path in
                let c: CGFloat = 22
                let outer: CGFloat = target == .seed ? 15 : 13
                let gap: CGFloat = 3.5
                path.move(to: CGPoint(x: c - outer, y: c))
                path.addLine(to: CGPoint(x: c - gap, y: c))
                path.move(to: CGPoint(x: c + gap, y: c))
                path.addLine(to: CGPoint(x: c + outer, y: c))
                path.move(to: CGPoint(x: c, y: c - outer))
                path.addLine(to: CGPoint(x: c, y: c - gap))
                path.move(to: CGPoint(x: c, y: c + gap))
                path.addLine(to: CGPoint(x: c, y: c + outer))
            }
            .stroke(color, lineWidth: 1.4)
            Circle()
                .fill(color)
                .frame(width: 3, height: 3)

            if target != .seed {
                Text(verbatim: label)
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(.black)
                    .frame(width: 17, height: 17)
                    .background(color, in: Circle())
                    .overlay(Circle().stroke(.black.opacity(0.6), lineWidth: 0.8))
                    .offset(x: badgeOffsetX, y: -17)
            }
        }
        .frame(width: 44, height: 44)
        .shadow(color: .black.opacity(0.5), radius: 1.5)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("encoder.calibration"))
                .onChanged { drag in
                    guard !isPinching else { return }
                    let origin = markerDragOrigin ?? point
                    if markerDragOrigin == nil {
                        markerDragOrigin = origin
                        flow.target = target
                        isDraggingMarker = true
                    }
                    let next = CGPoint(
                        x: min(max(origin.x + drag.translation.width / max(rect.width, 1), 0), 1),
                        y: min(max(origin.y + drag.translation.height / max(rect.height, 1), 0), 1)
                    )
                    position.wrappedValue = next
                    flow.noteManualCalibrationEdited()
                    let localPt = CGPoint(x: rect.minX + next.x * rect.width, y: rect.minY + next.y * rect.height)
                    activeLoupeCanvasPoint = stagePointToScreen(localPt, container: container)
                }
                .onEnded { _ in
                    markerDragOrigin = nil
                    isDraggingMarker = false
                    activeLoupeCanvasPoint = nil
                    if target == .seed {
                        refreshManualSeedQuality()
                    }
                }
        )
        .accessibilityLabel(AppText.string(key, language: language))
        .accessibilityHint(AppText.string("encoder.calibrateTarget", language: language))
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { flow.target = target }
        .scaleEffect(1 / max(zoom, 1))
        .position(x: rect.minX + point.x * rect.width, y: rect.minY + point.y * rect.height)
    }

    private func aspectFitRect(container: CGSize, content: CGSize) -> CGRect {
        guard content.width > 0, content.height > 0 else { return .zero }
        let scale = min(container.width / content.width, container.height / content.height)
        let w = content.width * scale
        let h = content.height * scale
        return CGRect(x: (container.width - w) / 2, y: (container.height - h) / 2, width: w, height: h)
    }

    // MARK: - Fine adjustment helpers

    private var nudgePad: some View {
        HStack(spacing: 6) {
            nudgeButton("arrow.left", label: "angles.cursor.left", dx: -1, dy: 0)
            nudgeButton("arrow.up", label: "angles.cursor.up", dx: 0, dy: -1)
            nudgeButton("arrow.down", label: "angles.cursor.down", dx: 0, dy: 1)
            nudgeButton("arrow.right", label: "angles.cursor.right", dx: 1, dy: 0)
        }
    }

    private func nudgeButton(_ icon: String, label: String, dx: CGFloat, dy: CGFloat) -> some View {
        RepeatingStepButton(isCoarse: false, isEnabled: true, action: { nudgeActiveTarget(dx: dx, dy: dy) }) {
            Image(systemName: icon)
                .font(.caption.bold())
                .foregroundStyle(theme.onSurface)
                .frame(width: 44, height: 40)
                .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityLabel(AppText.string(label, language: language))
    }

    private func nudgeActiveTarget(dx: CGFloat, dy: CGFloat) {
        guard let info = flow.inspection, info.width > 0, info.height > 0 else { return }
        if flow.calibrationMethod == .plate {
            guard flow.plateMatchesCurrentFrame, let plate = flow.detectedPlate else { return }
            let newCenter = TrackingPoint(x: plate.center.x + Double(dx), y: plate.center.y + Double(dy))
            flow.updatePlateGeometry(
                center: newCenter,
                majorAxisPx: plate.ellipseMajorAxisPx,
                minorAxisPx: plate.ellipseMinorAxisPx,
                angleRadians: plate.ellipseAngleRadians
            )
            return
        }
        let stepX = dx / CGFloat(info.width)
        let stepY = dy / CGFloat(info.height)
        func shift(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(max(p.x + stepX, 0), 1), y: min(max(p.y + stepY, 0), 1))
        }
        switch flow.target {
        case .pointA: flow.pointA = shift(flow.pointA)
        case .pointB: flow.pointB = shift(flow.pointB)
        case .seed:
            flow.seed = shift(flow.seed)
            refreshManualSeedQuality()
        }
        flow.noteManualCalibrationEdited()
    }

    private func rotatePlate(byRadians delta: Double) {
        guard flow.plateMatchesCurrentFrame, let plate = flow.detectedPlate else { return }
        flow.updatePlateGeometry(
            center: plate.center,
            majorAxisPx: plate.ellipseMajorAxisPx,
            minorAxisPx: plate.ellipseMinorAxisPx,
            angleRadians: plate.ellipseAngleRadians + delta
        )
    }

    private func growPlate(by deltaPx: Double) {
        guard flow.plateMatchesCurrentFrame, let plate = flow.detectedPlate else { return }
        let ratio = max(plate.ellipseMinorAxisPx / max(plate.ellipseMajorAxisPx, 1), 0.3)
        let nextMajor = max(plate.ellipseMajorAxisPx + deltaPx, 16)
        flow.updatePlateGeometry(
            center: plate.center,
            majorAxisPx: nextMajor,
            minorAxisPx: min(max(nextMajor * ratio, 8), nextMajor),
            angleRadians: plate.ellipseAngleRadians
        )
    }

    private func adjustPlateRadius(deltaPx: Double) {
        guard flow.plateMatchesCurrentFrame, let plate = flow.detectedPlate else { return }
        let ratio = max(plate.ellipseMinorAxisPx / max(plate.ellipseMajorAxisPx, 1), 0.3)
        let nextMajor = max(plate.ellipseMajorAxisPx + deltaPx, 16)
        let nextMinor = max(nextMajor * ratio, 12)
        flow.updatePlateGeometry(
            center: plate.center,
            majorAxisPx: nextMajor,
            minorAxisPx: min(nextMinor, nextMajor),
            angleRadians: plate.ellipseAngleRadians
        )
    }

    private func runPlateDetection(hint: TrackingPoint?) {
        if isPlaying { pausePlayback(snapToCurrentTime: true) }
        fourPointMode = false
        fourPoints = []
        fourPointMessage = nil
        flow.detectPlate(hint: hint)
    }

    private var analyzingOverlay: some View {
        let isPounds = flow.state.preferences.units.mass == .pounds
        let factor = isPounds ? 2.20462262 : 1.0
        let unit = isPounds ? "lb" : "kg"
        let header = "\(encoderExerciseName(flow.exercise, language: language)) · \(EncoderParse.format(flow.displayLoadKg() * factor, locale: locale, decimals: 1)) \(unit)"
        return ZStack {
            Color.black.opacity(0.60).ignoresSafeArea()
            VStack(spacing: OpenJumpSpacing.md) {
                Text(verbatim: header)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
                Text(verbatim: "\(Int((flow.progressValue * 100).rounded()))%")
                    .font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                ProgressView(value: flow.progressValue)
                    .tint(theme.primary)
                    .frame(width: 220)
                    .accessibilityIdentifier("encoder.progress")
                Button(role: .destructive) {
                    flow.analyzeTask?.cancel()
                } label: {
                    Text(AppText.string("common.cancel", language: language))
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 22)
                        .frame(minHeight: 44)
                        .background(Color.white.opacity(0.18), in: Capsule())
                        .foregroundStyle(.white)
                }
                .accessibilityIdentifier("encoder.cancel")
            }
            .padding(28)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
        }
    }
}
#endif
