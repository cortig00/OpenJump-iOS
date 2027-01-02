#if os(iOS)
import AVFoundation
import OpenJumpCore
import SwiftUI
import UIKit

/// Live camera preview layer using `.resizeAspect` so coordinates match `aspectFitRect` 1:1.
struct LiveCameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    var lockOrientation: Bool = false
    var onOrientationChange: ((AVCaptureVideoOrientation) -> Void)? = nil

    final class ContainerView: UIView {
        var previewLayer: AVCaptureVideoPreviewLayer?
        var lockOrientation: Bool = false
        var onOrientationChange: ((AVCaptureVideoOrientation) -> Void)?
        private var lastAppliedOrientation: AVCaptureVideoOrientation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            syncOrientation()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            previewLayer?.frame = bounds
            syncOrientation()
        }

        func syncOrientation() {
            guard !lockOrientation else { return }
            guard let interfaceOrientation = window?.windowScene?.interfaceOrientation,
                  let orientation = AVCaptureVideoOrientation(interfaceOrientation: interfaceOrientation) else {
                return
            }
            if let connection = previewLayer?.connection, connection.isVideoOrientationSupported,
               connection.videoOrientation != orientation {
                connection.videoOrientation = orientation
            }
            if orientation != lastAppliedOrientation {
                lastAppliedOrientation = orientation
                onOrientationChange?(orientation)
            }
        }
    }

    func makeUIView(context: Context) -> ContainerView {
        let view = ContainerView()
        view.backgroundColor = .black
        view.lockOrientation = lockOrientation
        view.onOrientationChange = onOrientationChange
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspect
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        view.previewLayer = layer
        view.syncOrientation()
        return view
    }

    func updateUIView(_ uiView: ContainerView, context: Context) {
        uiView.lockOrientation = lockOrientation
        uiView.onOrientationChange = onOrientationChange
        if uiView.previewLayer?.session !== session {
            uiView.previewLayer?.session = session
        }
        uiView.previewLayer?.frame = uiView.bounds
        uiView.syncOrientation()
    }

    static func dismantleUIView(_ uiView: ContainerView, coordinator: ()) {
        uiView.previewLayer?.removeFromSuperlayer()
        uiView.previewLayer = nil
        uiView.onOrientationChange = nil
    }
}

/// Compact live velocity magnitude trace (capacity-wide x-axis so the line
/// grows from the left and never jumps when the ring fills). Shows shaded
/// acceptable min→max band when configured, dashed min/target reference lines,
/// latest value and peak. Purely derived from `LiveVelocityHistory`.
struct LiveVelocityChartCanvas: View {
    let history: LiveVelocityHistory
    let minCutoffMps: Double?
    let targetMaxMps: Double?
    let units: UnitProfile
    let language: AppLanguage
    let locale: Locale

    private var unitSymbol: String {
        units.speed == .metersPerSecond ? "m/s" : "ft/s"
    }

    private func displaySpeed(_ value: Double) -> String {
        EncoderParse.format(
            MeasurementPresentation.speed(value, as: units.speed),
            locale: locale,
            decimals: 2
        )
    }

    private var minLabelText: String? {
        guard let minCutoffMps, minCutoffMps.isFinite, minCutoffMps > 0 else { return nil }
        return String(
            format: AppText.string("encoder.live.velocityMin", language: language),
            displaySpeed(minCutoffMps), unitSymbol
        )
    }

    private var targetLabelText: String? {
        guard let targetMaxMps, targetMaxMps.isFinite, targetMaxMps > 0 else { return nil }
        return String(
            format: AppText.string("encoder.live.velocityTarget", language: language),
            displaySpeed(targetMaxMps), unitSymbol
        )
    }

    var body: some View {
        let scale = history.chartScale(minCutoffMps: minCutoffMps, targetMaxMps: targetMaxMps)
        let latestText = history.latest.map(displaySpeed) ?? "—"
        let peakText = history.peak.map(displaySpeed) ?? "—"
        let minText = minLabelText
        let targetText = targetLabelText
        let a11yValue: String = {
            var text = String(
                format: AppText.string("encoder.live.velocityChartValue", language: language),
                latestText, unitSymbol, peakText, unitSymbol
            )
            if let minText { text += ", " + minText }
            if let targetText { text += ", " + targetText }
            return text
        }()
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(AppText.string("encoder.live.velocityChart", language: language))
                    .font(.caption2.bold())
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(verbatim: unitSymbol)
                    .font(.caption2.bold())
                    .foregroundStyle(.white.opacity(0.75))
                Spacer(minLength: 0)
                Text(verbatim: latestText)
                    .font(.caption2.bold().monospacedDigit())
                    .foregroundStyle(.white)
            }
            Canvas { context, size in
                let pad: CGFloat = 4
                let w = max(size.width - pad * 2, 1)
                let h = max(size.height - pad * 2, 1)
                func y(_ value: Double) -> CGFloat {
                    pad + h * CGFloat(scale.yFraction(value: value))
                }
                // Acceptable velocity band.
                if let minV = minCutoffMps, let maxV = targetMaxMps,
                   minV.isFinite, maxV.isFinite, maxV > minV {
                    let top = y(maxV)
                    let bottom = y(minV)
                    context.fill(
                        Path(CGRect(x: pad, y: top, width: w, height: max(bottom - top, 0))),
                        with: .color(Color.green.opacity(0.16))
                    )
                }
                if let minV = minCutoffMps, minV.isFinite, minV > 0 {
                    var line = Path()
                    line.move(to: CGPoint(x: pad, y: y(minV)))
                    line.addLine(to: CGPoint(x: pad + w, y: y(minV)))
                    context.stroke(
                        line, with: .color(Color.yellow.opacity(0.75)),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                    )
                }
                if let maxV = targetMaxMps, maxV.isFinite, maxV > 0 {
                    var line = Path()
                    line.move(to: CGPoint(x: pad, y: y(maxV)))
                    line.addLine(to: CGPoint(x: pad + w, y: y(maxV)))
                    context.stroke(
                        line, with: .color(Color.orange.opacity(0.85)),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                    )
                }
                var trace = Path()
                for (index, sample) in history.samples.enumerated() {
                    guard let fraction = history.xFraction(at: index) else { continue }
                    let point = CGPoint(x: pad + w * CGFloat(fraction), y: y(sample))
                    if index == 0 {
                        trace.move(to: point)
                    } else {
                        trace.addLine(to: point)
                    }
                }
                context.stroke(
                    trace, with: .color(.cyan),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                )
                if let last = history.latest,
                   let fraction = history.xFraction(at: history.samples.count - 1) {
                    let point = CGPoint(x: pad + w * CGFloat(fraction), y: y(last))
                    context.fill(
                        Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)),
                        with: .color(.white)
                    )
                }
            }
            .frame(height: 40)
            HStack(spacing: 10) {
                Text(verbatim: "\(AppText.string("encoder.live.velocityPeak", language: language)) \(peakText) \(unitSymbol)")
                if minText != nil {
                    HStack(spacing: 3) {
                        Circle().fill(.yellow).frame(width: 6, height: 6)
                        Text(verbatim: minText ?? "")
                    }
                }
                if targetText != nil {
                    HStack(spacing: 3) {
                        Circle().fill(.orange).frame(width: 6, height: 6)
                        Text(verbatim: targetText ?? "")
                    }
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.78))
            .lineLimit(1)
            .minimumScaleFactor(0.65)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppText.string("encoder.live.velocityChart", language: language))
        .accessibilityValue(a11yValue)
        .accessibilityIdentifier("encoder.live.velocityChart")
    }
}

/// Normalized X–Y barbell trajectory canvas with plumb line, cyan eccentric descent,
/// and velocity-graded concentric ascent.
struct LiveBarPathCanvas: View {
    let snapshot: LiveBarPathSnapshot
    let minVelocityCutoffMps: Double?
    let locale: Locale
    var displacementUnit: EncoderDisplacementUnit = .centimeters
    let height: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: "X–Y")
                    .font(.caption2.bold())
                    .foregroundStyle(.white.opacity(0.75))
                Spacer()
                Text(verbatim: "ΔX \(formattedEncoderDisplacement(snapshot.horizontalDriftMeters, unit: displacementUnit, locale: locale).combined)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
            }
            Canvas { context, size in
                let pts = snapshot.points
                guard pts.count >= 2 else { return }
                let pad: CGFloat = 10
                let w = max(size.width - pad * 2, 1)
                let h = max(size.height - pad * 2, 1)
                let minY = pts.map(\.yMeters).min() ?? -0.5
                let maxY = pts.map(\.yMeters).max() ?? 0.0
                let spanY = max(maxY - minY, 0.25)
                let maxAbsX = max(max(snapshot.maxPositiveXMeters, snapshot.maxNegativeXMeters), 0.12)
                let midX = size.width * 0.5

                func map(_ p: LiveBarPathPoint) -> CGPoint {
                    let nx = CGFloat(p.xMeters / maxAbsX) * (w * 0.44)
                    let ny = CGFloat((maxY - p.yMeters) / spanY) * h
                    return CGPoint(x: midX + nx, y: pad + ny)
                }

                // Vertical plumb line at X = 0
                var plumb = Path()
                plumb.move(to: CGPoint(x: midX, y: pad))
                plumb.addLine(to: CGPoint(x: midX, y: size.height - pad))
                context.stroke(
                    plumb,
                    with: .color(.white.opacity(0.25)),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                )

                for i in 1..<pts.count {
                    let a = pts[i - 1]
                    let b = pts[i]
                    var seg = Path()
                    seg.move(to: map(a))
                    seg.addLine(to: map(b))
                    let color: Color
                    if b.phase == .eccentric {
                        color = Color(red: 0.22, green: 0.74, blue: 0.97)
                    } else if let cutoff = minVelocityCutoffMps, b.velocityYMps < cutoff {
                        color = Color(red: 0.98, green: 0.32, blue: 0.32)
                    } else if let cutoff = minVelocityCutoffMps, b.velocityYMps < cutoff + 0.12 {
                        color = Color(red: 0.98, green: 0.75, blue: 0.15)
                    } else {
                        color = Color(red: 0.13, green: 0.85, blue: 0.48)
                    }
                    context.stroke(seg, with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
            }
            .frame(height: height)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Full-screen gym HUD for real-time VBT tracking (Android v1.6 `LiveEncoderScreen` parity).
@MainActor
struct LiveEncoderView: View {
    @ObservedObject var flow: EncoderFlowModel
    @ObservedObject var preferences: AppPreferences
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @AccessibilityFocusState private var countdownFocused: Bool

    @StateObject private var controller = LiveEncoderCameraController()
    @StateObject private var audio = LiveEncoderAudioFeedback()
    @State private var showConfigSheet = false
    @State private var showQuickSetupSheet = false
    @State private var showCloseConfirm = false
    @State private var restTimerStart: Date? = nil
    @State private var plateDragStartCenter: TrackingPoint? = nil
    @State private var centerHandleDragStart: TrackingPoint? = nil
    @State private var liveStageDragOffset: CGSize? = nil
    @State private var liveEllipseDragStart: PlateEllipseGeometry? = nil
    @State private var liveEllipseDragOffsets: PlateHandleGrabOffsets? = nil
    @State private var liveEllipseDragMode: PlateDragMode? = nil
    @State private var showPlateFineAdjust = false
    @State private var didDragLivePlate = false
    @State private var savingSet = false
    @State private var saveErrorText: String?
    @State private var showArchiveExportSheet = false
    @State private var startCountdownRemaining: Int?
    @State private var startCountdownTask: Task<Void, Never>?
    @State private var savedBannerVisible = false
    @State private var guided1RmMode = false
    @State private var savedEncoderRecords: [EncoderComparisonRecord] = []
    @State private var cachedReadiness: LiveReadinessEstimate?
    @State private var cachedTodayProfile: LiveTodayProfileEstimate?
    @State private var cachedTodaySessionSummary: LiveTodaySessionSummary? = nil
    @State private var freeRefText = "100"
    @State private var freeRefError: String?
    @State private var freePointADragStart: ImagePoint? = nil
    @State private var freePointBDragStart: ImagePoint? = nil
    @State private var freeTargetDragStart: TrackingPoint? = nil
    @State private var liveFreeNudgeTarget: LiveFreeNudgeTarget = .target

    private var isImperialFreeRef: Bool {
        preferences.units.shortLength == .inches
    }

    private var liveFreeDiagnostics: ABCalibrationDiagnostics? {
        guard let a = controller.freePointA, let b = controller.freePointB,
              controller.frameWidth > 0, controller.frameHeight > 0 else { return nil }
        return LiveFreePointCalibration.diagnose(
            pointA: a,
            pointB: b,
            referenceLengthM: controller.freeReferenceLengthCm / 100.0,
            frameWidth: controller.frameWidth,
            frameHeight: controller.frameHeight,
            minimumSeparationPx: LiveFreePointCalibration.minimumSeparationPx
        )
    }

    private var language: AppLanguage { preferences.language }
    private var locale: Locale { preferences.effectiveLocale }
    private var alertConfig: LiveEncoderAlertConfig { preferences.liveEncoderAlertConfig }
    private var loadKg: Double {
        flow.displayLoadKg()
    }
    private var loadIsValid: Bool {
        flow.validLoadKg != nil
    }
    private var loadUnit: String { preferences.units.mass == .pounds ? "lb" : "kg" }
    private var speedUnit: String { preferences.units.speed == .feetPerSecond ? "ft/s" : "m/s" }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            LiveCameraPreviewView(
                session: controller.session,
                lockOrientation: controller.stage == .tracking || controller.stage == .finalizing,
                onOrientationChange: { controller.updateOrientation($0) }
            )
                .ignoresSafeArea()

            cameraOverlayStage
                .accessibilityHidden(startCountdownRemaining != nil)

            VStack(spacing: 0) {
                topBar
                if controller.stage == .calibrating || controller.stage == .ready {
                    let statusRow = HStack(spacing: 8) {
                        if let tilt = controller.horizonTiltDegrees, alertConfig.showHorizonLevel {
                            horizonLevelPill(tiltDegrees: tilt)
                        }
                        if controller.availableZoomPresets.count > 1 {
                            zoomPresetBar
                        }
                        if controller.stage == .ready, let restStart = restTimerStart {
                            restTimerPill(since: restStart)
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        statusRow
                        ScrollView(.horizontal, showsIndicators: false) {
                            statusRow
                        }
                    }
                    .padding(.top, 6)
                }
                Spacer()
                if controller.stage == .tracking {
                    trackingStageDock
                } else {
                    ViewThatFits(in: .vertical) {
                        bottomStageControls.fixedSize(horizontal: false, vertical: true)
                        ScrollView { bottomStageControls }
                    }
                }
            }
            .padding(.horizontal, OpenJumpSpacing.md)
            .padding(.vertical, OpenJumpSpacing.sm)
            .accessibilityHidden(startCountdownRemaining != nil)

            if controller.stage == .finalizing {
                Color.black.opacity(0.55).ignoresSafeArea()
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.3)
            }

            if controller.stage == .summary {
                summaryOverlay
            }

            if let remaining = startCountdownRemaining, controller.stage == .ready {
                Color.black.opacity(0.62).ignoresSafeArea()
                VStack(spacing: 14) {
                    Text(AppText.string("encoder.live.getReady", language: language))
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(.white)
                    Text(verbatim: "\(remaining)")
                        .font(.system(size: 86, weight: .black, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.55), radius: 8, y: 2)
                        .accessibilityLabel(String(
                            format: AppText.string("encoder.live.startCountdown", language: language),
                            remaining
                        ))
                        .accessibilityFocused($countdownFocused)
                        .accessibilityIdentifier("encoder.live.startCountdown")
                    Button {
                        cancelStartCountdown()
                    } label: {
                        Text(AppText.string("encoder.live.startCountdownCancel", language: language))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 48)
                            .background(Color.white.opacity(0.18), in: Capsule())
                    }
                    .accessibilityIdentifier("encoder.live.startCountdownCancel")
                }
                .padding(26)
                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 26))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("encoder.live.startCountdownOverlay")
            }
        }
        .navigationBarHidden(true)
        .statusBarHidden(false)
        .sheet(isPresented: $showConfigSheet) {
            LiveEncoderConfigSheet(
                config: $preferences.liveEncoderAlertConfig,
                language: language,
                locale: locale,
                units: preferences.units,
                onChange: { updated in
                    controller.updateAlertConfig(updated)
                    controller.setHorizonEnabled(updated.showHorizonLevel)
                },
                onTestAudio: { cfg in
                    audio.playTestCue(
                        config: cfg,
                        units: preferences.units,
                        language: language,
                        locale: locale
                    )
                }
            )
            .preferredColorScheme(preferences.theme == .system ? nil : (preferences.theme == .dark ? .dark : .light))
            .presentationDetents([.large])
        }
        .sheet(isPresented: $showQuickSetupSheet, onDismiss: { recomputeLvpContext() }) {
            LiveQuickSetupSheet(
                flow: flow,
                controller: controller,
                preferences: preferences
            ) {
                showQuickSetupSheet = false
            }
            .preferredColorScheme(preferences.theme == .system ? nil : (preferences.theme == .dark ? .dark : .light))
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            controller.onRepCompleted = { rep in
                audio.announceRep(
                    rep,
                    config: alertConfig,
                    units: preferences.units,
                    language: language,
                    locale: locale
                )
            }
            controller.onEccentricPauseReached = {
                audio.announceEccentricPauseReached(config: alertConfig)
            }
            controller.onTrackingLost = {
                audio.announceTrackingLost(config: alertConfig)
            }
            controller.onAutoStop = {
                audio.announceAutoStop(config: alertConfig, language: language, locale: locale)
            }
            controller.start(
                plateDiameterCm: preferences.plateDiameterCm,
                showHorizonLevel: alertConfig.showHorizonLevel,
                initialMode: flow.exercise == .pullUp ? .freePoint : .plate
            )
            syncFreeReferenceText()
            recomputeLvpContext()
        }
        .alert(AppText.string("encoder.live.discard", language: language), isPresented: $showCloseConfirm) {
            Button(AppText.string("encoder.live.discard", language: language), role: .destructive) {
                controller.stop()
                if flow.flowPath.last == .live {
                    flow.flowPath.removeLast()
                } else {
                    dismiss()
                }
            }
            Button(AppText.string("common.cancel", language: language), role: .cancel) {}
        }
        .onChange(of: loadKg) { _ in
            recomputeLvpContext()
        }
        .onChange(of: controller.repetitions.first?.mcvMps) { _ in
            recomputeLvpContext()
        }
        .onChange(of: controller.calibrationMode) { _ in
            freeRefError = nil
            showPlateFineAdjust = false
            syncFreeReferenceText()
        }
        .onChange(of: controller.freeReferenceLengthCm) { _ in
            if freeRefError == nil { syncFreeReferenceText() }
        }
        .onChange(of: preferences.units.shortLength) { _ in
            freeRefError = nil
            syncFreeReferenceText()
        }
        .onChange(of: guided1RmMode) { enabled in
            if enabled { Task { await reloadEncoderRecords() } }
        }
        .onChange(of: controller.stage) { stage in
            if stage == .tracking || stage == .finalizing {
                showConfigSheet = false
                showQuickSetupSheet = false
            }
            if stage != .ready {
                cancelStartCountdown()
                showPlateFineAdjust = false
                centerHandleDragStart = nil
                liveStageDragOffset = nil
                liveEllipseDragStart = nil
                liveEllipseDragOffsets = nil
                liveEllipseDragMode = nil
            }
            if stage != .summary { saveErrorText = nil }
        }
        .onChange(of: startCountdownRemaining) { remaining in
            countdownFocused = remaining != nil
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active { cancelStartCountdown() }
        }
        .task(id: flow.exercise) { await reloadEncoderRecords() }
        .onDisappear {
            cancelStartCountdown()
            UIApplication.shared.isIdleTimerDisabled = false
            audio.stop()
            controller.stop()
        }
    }

    /// Three-second get-ready countdown before live tracking starts. Cancels
    /// on overlay button, Start Set tap, phase change away from ready, scene
    /// background/inactive, or disappear; recording only starts if still ready
    /// with a valid load/calibration when the countdown hits zero.
    private var appIsActiveForCapture: Bool {
        UIApplication.shared.applicationState == .active && scenePhase == .active
    }

    private func beginStartCountdown() {
        guard let plate = controller.plate,
              LiveStartCountdownPolicy.canBegin(
                  isReady: controller.stage == .ready,
                  loadValid: loadIsValid,
                  calibrationAccepted: plate.autoCalibrationAccepted || controller.obliqueConfirmed,
                  appActive: appIsActiveForCapture
              ) else { return }
        cancelStartCountdown()
        let totalSeconds = alertConfig.startCountdownSeconds
        if totalSeconds <= 0 {
            restTimerStart = nil
            audio.announceStartGo(config: alertConfig)
            controller.startSet(exercise: flow.exercise, loadKg: loadKg, alertConfig: alertConfig)
            return
        }
        startCountdownRemaining = totalSeconds
        startCountdownTask = Task { @MainActor in
            for remaining in stride(from: totalSeconds, through: 1, by: -1) {
                if Task.isCancelled { return }
                if UIApplication.shared.applicationState != .active {
                    cancelStartCountdown()
                    return
                }
                startCountdownRemaining = remaining
                audio.announceCountdownTick(config: alertConfig)
                UIAccessibility.post(
                    notification: .announcement,
                    argument: String(
                        format: AppText.string("encoder.live.startCountdown", language: language),
                        remaining
                    )
                )
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if Task.isCancelled { return }
            startCountdownRemaining = nil
            startCountdownTask = nil
            guard let plate = controller.plate,
                  LiveStartCountdownPolicy.canBegin(
                      isReady: controller.stage == .ready,
                      loadValid: loadIsValid,
                      calibrationAccepted: plate.autoCalibrationAccepted || controller.obliqueConfirmed,
                      appActive: appIsActiveForCapture
                  ) else { return }
            restTimerStart = nil
            audio.announceStartGo(config: alertConfig)
            UIAccessibility.post(
                notification: .announcement,
                argument: AppText.string("encoder.live.startNow", language: language)
            )
            controller.startSet(exercise: flow.exercise, loadKg: loadKg, alertConfig: alertConfig)
        }
    }

    private func cancelStartCountdown() {
        startCountdownTask?.cancel()
        startCountdownTask = nil
        startCountdownRemaining = nil
    }

    // MARK: - Top bar

    private var topBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                closeButton
                loadMenu.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                cameraButtons
            }
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    closeButton
                    Spacer(minLength: 0)
                    cameraButtons
                }
                loadMenu
            }
        }
    }

    private var closeButton: some View {
        Button {
            if controller.stage == .tracking || controller.stage == .finalizing {
                showCloseConfirm = true
                return
            }
            controller.stop()
            if flow.flowPath.last == .live {
                flow.flowPath.removeLast()
            } else {
                dismiss()
            }
        } label: {
            Image(systemName: "xmark")
                .font(.body.bold())
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Color.black.opacity(0.60), in: Circle())
        }
        .accessibilityIdentifier("encoder.live.close")
        .accessibilityLabel(AppText.string("common.close", language: language))
    }

    @ViewBuilder
    private var loadMenu: some View {
        let shownLoadRaw = flow.loadText
        let shownLoad = shownLoadRaw.isEmpty ? "0" : shownLoadRaw
        let fpsVal = controller.observedFps > 1 ? Int(controller.observedFps.rounded()) : controller.targetFps
        let isInteractive = controller.stage == .calibrating || controller.stage == .ready
        let pill = HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(encoderExerciseName(flow.exercise, language: language))
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)

                Text(verbatim: "\(shownLoad) \(loadUnit) · \(fpsVal) fps")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.8))
            }
            if isInteractive {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.8))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(minHeight: 44)
        .background(Color.black.opacity(0.60), in: RoundedRectangle(cornerRadius: 18))

        if isInteractive {
            Button {
                showQuickSetupSheet = true
            } label: {
                pill
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("encoder.live.quickSetup")
        } else {
            pill
        }
    }

    private var zoomPresetBar: some View {
        HStack(spacing: 4) {
            ForEach(controller.availableZoomPresets, id: \.self) { preset in
                let active = controller.activeZoomPreset == preset
                Button {
                    controller.setZoomPreset(preset)
                } label: {
                    Text(verbatim: preset.label)
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(active ? .black : .white)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 30)
                        .background(active ? Color.yellow : Color.black.opacity(0.65), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(controller.isSwitchingCamera)
                .accessibilityIdentifier("encoder.live.zoom.\(preset.rawValue)")
            }
        }
    }

    private func restTimerPill(since start: Date) -> some View {
        TimelineView(.periodic(from: start, by: 1.0)) { ctx in
            let elapsed = max(0, Int(ctx.date.timeIntervalSince(start)))
            let mm = elapsed / 60
            let ss = elapsed % 60
            HStack(spacing: 4) {
                Image(systemName: "timer")
                    .font(.caption2.bold())
                Text(verbatim: String(format: "%d:%02d", mm, ss))
                    .font(.caption.bold().monospacedDigit())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(minHeight: 30)
            .background(Color.black.opacity(0.72), in: Capsule())
            .accessibilityLabel(AppText.string("encoder.live.restTimer", language: language))
        }
    }

    private var cameraButtons: some View {
        HStack(spacing: 6) {
            if controller.hasTorch {
                hudIconButton(controller.torchEnabled ? "bolt.fill" : "bolt.slash", label: "encoder.live.torch", active: controller.torchEnabled) {
                    controller.toggleTorch()
                }
            }
            hudIconButton(controller.focusLocked ? "lock.fill" : "lock.open", label: "jumps.camera.afAeLock", active: controller.focusLocked) {
                controller.toggleFocusLock()
            }
            hudIconButton("camera.rotate", label: "encoder.live.flip") {
                controller.flipCamera()
            }
            .disabled(controller.stage == .tracking || controller.stage == .finalizing || controller.isSwitchingCamera)
            let settingsDisabled = controller.stage == .tracking || controller.stage == .finalizing
            hudIconButton("slider.horizontal.3", label: "encoder.live.config.title") {
                showConfigSheet = true
            }
            .disabled(settingsDisabled)
            .opacity(settingsDisabled ? 0.4 : 1.0)
            .accessibilityIdentifier("encoder.live.config")
        }
    }

    private func hudIconButton(_ icon: String, label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body.bold())
                .foregroundStyle(active ? .black : .white)
                .frame(width: 44, height: 44)
                .background(active ? Color.yellow : Color.black.opacity(0.60), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AppText.string(label, language: language))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func horizonLevelPill(tiltDegrees: Double) -> some View {
        let isLevel = abs(tiltDegrees) <= 2.0
        return HStack(spacing: 6) {
            Image(systemName: isLevel ? "checkmark.circle.fill" : "level")
                .font(.body)
            Text(verbatim: "\(EncoderParse.format(tiltDegrees, locale: locale, decimals: 1))°")
                .font(.body.bold().monospacedDigit())
        }
        .foregroundStyle(isLevel ? Color.green : .white)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.72), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppText.string("encoder.live.config.horizonLevel", language: language))
        .accessibilityValue(Text(verbatim: "\(EncoderParse.format(tiltDegrees, locale: locale, decimals: 1))°"))
    }

    // MARK: - Camera geometry overlay

    private var cameraOverlayStage: some View {
        GeometryReader { proxy in
            let container = proxy.size
            let contentSize = CGSize(
                width: max(controller.frameWidth, 9),
                height: max(controller.frameHeight, 16)
            )
            let fitRect = aspectFitRect(container: container, content: contentSize)
            ZStack(alignment: .topLeading) {
                Color.clear
                    .frame(width: container.width, height: container.height)
                    .contentShape(Rectangle())
                    .gesture(stageGesture(fitRect: fitRect, contentSize: contentSize))
                    .accessibilityHidden(true)

                let freeMode = controller.calibrationMode == .freePoint || controller.plate?.isFreePoint == true
                if freeMode, controller.stage == .calibrating || controller.stage == .ready || controller.stage == .tracking {
                    freePointMarkers(in: fitRect, contentSize: contentSize)
                }
                if controller.stage == .ready, let plate = controller.plate {
                    plateCalibrationOverlay(plate: plate, in: fitRect, contentSize: contentSize)
                }
                if controller.stage == .tracking {
                    liveTrackingOverlay(in: fitRect, contentSize: contentSize)
                    if let plate = controller.plate, plate.isFreePoint {
                        let center = controller.currentCenter ?? plate.center
                        let statusColor: Color = {
                            switch controller.trackingStatus {
                            case .lost: return .red
                            case .uncertain: return .yellow
                            default: return theme.positive
                            }
                        }()
                        freeReticle(
                            center: center,
                            diameterPx: plate.majorAxisPx,
                            color: statusColor,
                            in: fitRect,
                            contentSize: contentSize,
                            identifier: "encoder.live.free.trackingReticle"
                        )
                    }
                }
            }
            .frame(width: container.width, height: container.height, alignment: .topLeading)
            .coordinateSpace(name: "live.cameraStage")
        }
        .ignoresSafeArea()
    }

    private func framePoint(from location: CGPoint, in fitRect: CGRect, contentSize: CGSize) -> TrackingPoint {
        let fx = min(max((location.x - fitRect.minX) / max(fitRect.width, 1), 0), 1)
        let fy = min(max((location.y - fitRect.minY) / max(fitRect.height, 1), 0), 1)
        return TrackingPoint(
            x: Double(fx) * Double(contentSize.width),
            y: Double(fy) * Double(contentSize.height)
        )
    }

    private func stageGesture(fitRect: CGRect, contentSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                guard controller.stage == .ready, let plate = controller.plate else { return }
                let moved = hypot(gesture.translation.width, gesture.translation.height)
                guard moved >= 3 else { return }
                didDragLivePlate = true
                let origin = plateDragStartCenter ?? plate.center
                let offset = liveStageDragOffset ?? gesture.translation
                if plateDragStartCenter == nil {
                    plateDragStartCenter = origin
                    liveStageDragOffset = offset
                }
                let dxPx = Double((gesture.translation.width - offset.width) / max(fitRect.width, 1)) * Double(contentSize.width)
                let dyPx = Double((gesture.translation.height - offset.height) / max(fitRect.height, 1)) * Double(contentSize.height)
                controller.movePlateCenter(to: TrackingPoint(x: origin.x + dxPx, y: origin.y + dyPx))
            }
            .onEnded { gesture in
                let dragged = didDragLivePlate
                plateDragStartCenter = nil
                liveStageDragOffset = nil
                didDragLivePlate = false
                if dragged {
                    if controller.stage == .ready, controller.plate?.isFreePoint == true {
                        controller.finishFreeTargetDrag()
                    }
                    return
                }
                let isFree = controller.calibrationMode == .freePoint || controller.plate?.isFreePoint == true
                let trackingFree = controller.stage == .tracking && isFree
                    && controller.trackingStatus == .lost
                guard controller.stage == .calibrating || trackingFree else { return }
                let moved = hypot(gesture.translation.width, gesture.translation.height)
                guard moved < 8, controller.frameWidth > 0, controller.frameHeight > 0 else { return }
                let pt = framePoint(from: gesture.location, in: fitRect, contentSize: contentSize)
                if isFree {
                    if controller.stage == .tracking {
                        controller.relockFreePoint(at: pt)
                    } else if controller.stage == .calibrating {
                        controller.handleFreeTap(at: pt)
                    }
                } else if controller.stage == .calibrating {
                    controller.detectPlate(
                        atFramePoint: pt,
                        notFoundMessage: AppText.string("encoder.live.tapPlate", language: language)
                    )
                }
            }
    }

    @ViewBuilder
    private func freePointMarkers(in rect: CGRect, contentSize: CGSize) -> some View {
        let sx = rect.width / max(contentSize.width, 1)
        let sy = rect.height / max(contentSize.height, 1)
        let canDrag = controller.stage == .calibrating || controller.stage == .ready
        let diag = liveFreeDiagnostics
        Group {
            if let a = controller.freePointA, let b = controller.freePointB {
                let pA = CGPoint(x: rect.minX + CGFloat(a.x) * sx, y: rect.minY + CGFloat(a.y) * sy)
                let pB = CGPoint(x: rect.minX + CGFloat(b.x) * sx, y: rect.minY + CGFloat(b.y) * sy)
                let mid = CGPoint(x: (pA.x + pB.x) * 0.5, y: (pA.y + pB.y) * 0.5)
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
                .stroke(Color.black.opacity(0.6), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                .allowsHitTesting(false)
                Path { path in
                    path.move(to: pA)
                    path.addLine(to: pB)
                }
                .stroke(lineColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                .allowsHitTesting(false)

                if let diag {
                    let axisTag = diag.isAlignedToAxis ? (diag.alignment == .vertical ? " · 90°" : " · 0°") : ""
                    Text(verbatim: "\(Int(diag.pixelDistance.rounded())) px\(axisTag)")
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(lineColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.76), in: Capsule())
                        .overlay(Capsule().stroke(lineColor.opacity(0.45), lineWidth: 1))
                        .position(x: mid.x, y: mid.y - 16)
                        .allowsHitTesting(false)
                }
            }
            if let a = controller.freePointA {
                let pos = CGPoint(x: rect.minX + CGFloat(a.x) * sx, y: rect.minY + CGFloat(a.y) * sy)
                liveFreeCrosshairMarker(label: "A", color: .yellow, badgeOffsetX: -17)
                    .position(pos)
                    .allowsHitTesting(canDrag)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("live.cameraStage"))
                            .onChanged { drag in
                                guard canDrag else { return }
                                let origin = freePointADragStart ?? a
                                if freePointADragStart == nil {
                                    freePointADragStart = origin
                                    liveFreeNudgeTarget = .pointA
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                                let dxPx = Double(drag.translation.width / max(rect.width, 1)) * Double(contentSize.width)
                                let dyPx = Double(drag.translation.height / max(rect.height, 1)) * Double(contentSize.height)
                                controller.moveFreePointA(to: TrackingPoint(x: origin.x + dxPx, y: origin.y + dyPx))
                            }
                            .onEnded { _ in
                                freePointADragStart = nil
                            }
                    )
                    .accessibilityLabel(AppText.string("encoder.pointA", language: language))
            }
            if let b = controller.freePointB {
                let pos = CGPoint(x: rect.minX + CGFloat(b.x) * sx, y: rect.minY + CGFloat(b.y) * sy)
                liveFreeCrosshairMarker(label: "B", color: .cyan, badgeOffsetX: 17)
                    .position(pos)
                    .allowsHitTesting(canDrag)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("live.cameraStage"))
                            .onChanged { drag in
                                guard canDrag else { return }
                                let origin = freePointBDragStart ?? b
                                if freePointBDragStart == nil {
                                    freePointBDragStart = origin
                                    liveFreeNudgeTarget = .pointB
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                                let dxPx = Double(drag.translation.width / max(rect.width, 1)) * Double(contentSize.width)
                                let dyPx = Double(drag.translation.height / max(rect.height, 1)) * Double(contentSize.height)
                                controller.moveFreePointB(to: TrackingPoint(x: origin.x + dxPx, y: origin.y + dyPx))
                            }
                            .onEnded { _ in
                                freePointBDragStart = nil
                            }
                    )
                    .accessibilityLabel(AppText.string("encoder.pointB", language: language))
            }
        }
    }

    private func liveFreeCrosshairMarker(label: String, color: Color, badgeOffsetX: CGFloat) -> some View {
        ZStack {
            Circle()
                .stroke(Color.black.opacity(0.75), lineWidth: 3.5)
                .frame(width: 24, height: 24)
            Circle()
                .stroke(color, lineWidth: 2.0)
                .frame(width: 24, height: 24)
            Path { path in
                let c: CGFloat = 22
                let outer: CGFloat = 13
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
            Text(verbatim: label)
                .font(.system(size: 10, weight: .black))
                .foregroundStyle(.black)
                .frame(width: 17, height: 17)
                .background(color, in: Circle())
                .overlay(Circle().stroke(.black.opacity(0.6), lineWidth: 0.8))
                .offset(x: badgeOffsetX, y: -17)
        }
        .frame(width: 44, height: 44)
        .contentShape(Circle())
    }

    @ViewBuilder
    private func freeReticleOverlay(_ plate: LivePlateCalibrationState, in rect: CGRect, contentSize: CGSize) -> some View {
        let sx = rect.width / max(contentSize.width, 1)
        let sy = rect.height / max(contentSize.height, 1)
        let cx = rect.minX + CGFloat(plate.center.x) * sx
        let cy = rect.minY + CGFloat(plate.center.y) * sy
        let color: Color = {
            if controller.trackingStatus == .lost { return .red }
            if controller.stage == .ready, controller.freeSeedQuality?.level == .weak { return theme.warning }
            return theme.warning
        }()
        ZStack(alignment: .topLeading) {
            freeReticle(
                center: plate.center,
                diameterPx: plate.majorAxisPx,
                color: color,
                in: rect,
                contentSize: contentSize,
                identifier: "encoder.live.free.reticle"
            )
            Color.clear
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .position(x: cx, y: cy)
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named("live.cameraStage"))
                        .onChanged { drag in
                            let origin = freeTargetDragStart ?? plate.center
                            if freeTargetDragStart == nil {
                                freeTargetDragStart = origin
                                liveFreeNudgeTarget = .target
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                            let dxPx = Double(drag.translation.width / max(rect.width, 1)) * Double(contentSize.width)
                            let dyPx = Double(drag.translation.height / max(rect.height, 1)) * Double(contentSize.height)
                            controller.movePlateCenter(to: TrackingPoint(x: origin.x + dxPx, y: origin.y + dyPx))
                        }
                        .onEnded { _ in
                            freeTargetDragStart = nil
                            controller.finishFreeTargetDrag()
                        }
                )
        }
    }

    @ViewBuilder
    private func freeReticle(
        center: TrackingPoint,
        diameterPx: Double,
        color: Color,
        in rect: CGRect,
        contentSize: CGSize,
        identifier: String
    ) -> some View {
        let sx = rect.width / max(contentSize.width, 1)
        let sy = rect.height / max(contentSize.height, 1)
        let cx = rect.minX + CGFloat(center.x) * sx
        let cy = rect.minY + CGFloat(center.y) * sy
        let radius = max(CGFloat(diameterPx) * 0.5 * min(sx, sy), 8)
        ZStack {
            // Circles are positioned in the overlay ZStack; the crosshair Path
            // is drawn in the same outer coordinate space (not inside the
            // positioned sub-ZStack) so it stays centered on the reticle.
            ZStack {
                Circle()
                    .stroke(Color.black.opacity(0.7), lineWidth: 4)
                    .frame(width: radius * 2, height: radius * 2)
                Circle()
                    .stroke(color, lineWidth: 2.5)
                    .frame(width: radius * 2, height: radius * 2)
                Circle()
                    .fill(Color.white)
                    .frame(width: 5, height: 5)
            }
            .position(x: cx, y: cy)
            Path { path in
                path.move(to: CGPoint(x: cx - 14, y: cy))
                path.addLine(to: CGPoint(x: cx + 14, y: cy))
                path.move(to: CGPoint(x: cx, y: cy - 14))
                path.addLine(to: CGPoint(x: cx, y: cy + 14))
            }
            .stroke(Color.white, lineWidth: 1.5)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppText.string("encoder.live.free.reticle", language: language))
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func plateCalibrationOverlay(plate: LivePlateCalibrationState, in rect: CGRect, contentSize: CGSize) -> some View {
        if plate.isFreePoint {
            freeReticleOverlay(plate, in: rect, contentSize: contentSize)
        } else {
            plateEllipseOverlay(plate, in: rect, contentSize: contentSize)
        }
    }

    @ViewBuilder
    private func plateEllipseOverlay(_ plate: LivePlateCalibrationState, in rect: CGRect, contentSize: CGSize) -> some View {
        let sx = rect.width / max(contentSize.width, 1)
        let sy = rect.height / max(contentSize.height, 1)
        let cx = rect.minX + CGFloat(plate.center.x) * sx
        let cy = rect.minY + CGFloat(plate.center.y) * sy
        let majorW = CGFloat(plate.majorAxisPx) * sx
        let minorH = CGFloat(plate.minorAxisPx) * sy
        let color: Color = plate.autoCalibrationAccepted ? theme.positive : theme.warning
        let geometry = PlateEllipseGeometry(
            center: ImagePoint(x: plate.center.x, y: plate.center.y),
            majorAxisPx: plate.majorAxisPx,
            minorAxisPx: plate.minorAxisPx,
            angleRadians: plate.angleRadians
        )
        let majorFrame = PlateProposalGeometry.handlePoint(geometry)
        let minorFrame = PlateProposalGeometry.minorHandlePoint(geometry)
        let majorScreen = CGPoint(x: rect.minX + CGFloat(majorFrame.x) * sx, y: rect.minY + CGFloat(majorFrame.y) * sy)
        let minorScreen = CGPoint(x: rect.minX + CGFloat(minorFrame.x) * sx, y: rect.minY + CGFloat(minorFrame.y) * sy)
        let screenMajorR = majorW * 0.5
        let handleHitSize: CGFloat = screenMajorR < 34 ? max(28, min(44, screenMajorR * 1.15)) : 44

        Path { path in
            path.move(to: CGPoint(x: cx, y: cy))
            path.addLine(to: majorScreen)
            path.move(to: CGPoint(x: cx, y: cy))
            path.addLine(to: minorScreen)
        }
        .stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
        .allowsHitTesting(false)

        Ellipse()
            .stroke(Color.black.opacity(0.65), lineWidth: 5)
            .frame(width: majorW, height: minorH)
            .rotationEffect(.radians(plate.angleRadians))
            .position(x: cx, y: cy)
            .allowsHitTesting(false)

        Ellipse()
            .stroke(color, lineWidth: 2.5)
            .frame(width: majorW, height: minorH)
            .rotationEffect(.radians(plate.angleRadians))
            .position(x: cx, y: cy)
            .allowsHitTesting(false)

        if let perspective = plate.perspective, plate.perspectiveRatio < 0.96 {
            let halfVert = CGFloat(perspective.effectiveVerticalDiameterPx * 0.5) * sy
            Path { path in
                path.move(to: CGPoint(x: cx, y: cy - halfVert))
                path.addLine(to: CGPoint(x: cx, y: cy + halfVert))
            }
            .stroke(
                color.opacity(0.6),
                style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
            )
            .allowsHitTesting(false)
        }

        ZStack {
            Circle()
                .fill(Color.black.opacity(liveEllipseDragMode == .center ? 0.18 : 0.36))
                .frame(width: 18, height: 18)
            Circle()
                .stroke(color, lineWidth: liveEllipseDragMode == .center ? 2.0 : 1.5)
                .frame(width: 18, height: 18)
            Path { path in
                path.move(to: CGPoint(x: 3, y: 9))
                path.addLine(to: CGPoint(x: 15, y: 9))
                path.move(to: CGPoint(x: 9, y: 3))
                path.addLine(to: CGPoint(x: 9, y: 15))
            }
            .stroke(color.opacity(0.95), lineWidth: 1.3)
            .frame(width: 18, height: 18)
            Circle()
                .fill(color)
                .frame(width: 4, height: 4)
        }
        .frame(width: handleHitSize, height: handleHitSize)
        .contentShape(Circle())
        .scaleEffect(liveEllipseDragMode == .center ? 1.12 : 1.0)
        .position(x: cx, y: cy)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("live.cameraStage"))
                .onChanged { drag in
                    let origin = centerHandleDragStart ?? plate.center
                    if centerHandleDragStart == nil {
                        centerHandleDragStart = origin
                        liveEllipseDragMode = .center
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    let dxPx = Double(drag.translation.width / max(rect.width, 1)) * Double(contentSize.width)
                    let dyPx = Double(drag.translation.height / max(rect.height, 1)) * Double(contentSize.height)
                    controller.movePlateCenter(to: TrackingPoint(x: origin.x + dxPx, y: origin.y + dyPx))
                }
                .onEnded { _ in
                    centerHandleDragStart = nil
                    liveEllipseDragMode = nil
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(AppText.string("encoder.plate.centerHandle", language: language))
        .accessibilityHint(AppText.string("encoder.plate.centerHint", language: language))
        .accessibilityIdentifier("encoder.live.plateCenterHandle")

        livePlateRimHandle(
            .handle,
            at: majorScreen,
            geometry: geometry,
            hitSize: handleHitSize,
            rect: rect,
            contentSize: contentSize
        )
        livePlateRimHandle(
            .minorHandle,
            at: minorScreen,
            geometry: geometry,
            hitSize: handleHitSize,
            rect: rect,
            contentSize: contentSize
        )
    }

    @ViewBuilder
    private func livePlateRimHandle(
        _ mode: PlateDragMode,
        at point: CGPoint,
        geometry: PlateEllipseGeometry,
        hitSize: CGFloat,
        rect: CGRect,
        contentSize: CGSize
    ) -> some View {
        let isMajor = mode == .handle
        let dragging = liveEllipseDragMode == mode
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
        .position(point)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("live.cameraStage"))
                .onChanged { drag in
                    if liveEllipseDragStart == nil {
                        liveEllipseDragStart = geometry
                        let startFrame = framePoint(from: drag.startLocation, in: rect, contentSize: contentSize)
                        liveEllipseDragOffsets = PlateProposalGeometry.grabOffsets(
                            geometry: geometry,
                            grabPoint: ImagePoint(x: startFrame.x, y: startFrame.y)
                        )
                        liveEllipseDragMode = mode
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    guard let start = liveEllipseDragStart,
                          let offsets = liveEllipseDragOffsets else { return }
                    let startFrame = framePoint(from: drag.startLocation, in: rect, contentSize: contentSize)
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
                    controller.updatePlateEllipse(
                        center: TrackingPoint(x: next.center.x, y: next.center.y),
                        majorAxisPx: next.majorAxisPx,
                        minorAxisPx: next.minorAxisPx,
                        angleRadians: next.angleRadians
                    )
                }
                .onEnded { _ in
                    liveEllipseDragStart = nil
                    liveEllipseDragOffsets = nil
                    liveEllipseDragMode = nil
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
            if isMajor {
                controller.updatePlateEllipse(
                    center: TrackingPoint(x: geometry.center.x, y: geometry.center.y),
                    majorAxisPx: geometry.majorAxisPx,
                    minorAxisPx: geometry.minorAxisPx,
                    angleRadians: geometry.angleRadians - 0.0873
                )
            } else {
                controller.adjustPlateDiameter(deltaPx: 4)
            }
        }
        .accessibilityAction(named: AppText.string(
            isMajor ? "encoder.plate.rotateRight" : "encoder.plate.shrink", language: language
        )) {
            if isMajor {
                controller.updatePlateEllipse(
                    center: TrackingPoint(x: geometry.center.x, y: geometry.center.y),
                    majorAxisPx: geometry.majorAxisPx,
                    minorAxisPx: geometry.minorAxisPx,
                    angleRadians: geometry.angleRadians + 0.0873
                )
            } else {
                controller.adjustPlateDiameter(deltaPx: -4)
            }
        }
        .accessibilityIdentifier(isMajor ? "encoder.live.plateMajorHandle" : "encoder.live.plateMinorHandle")
    }

    @ViewBuilder
    private func liveTrackingOverlay(in rect: CGRect, contentSize: CGSize) -> some View {
        let sx = rect.width / max(contentSize.width, 1)
        let sy = rect.height / max(contentSize.height, 1)
        let statusColor: Color = {
            switch controller.trackingStatus {
            case .lost: return .red
            case .uncertain: return .yellow
            case .reanchored: return .cyan
            default: return theme.positive
            }
        }()

        if controller.recentTrail.count >= 2 {
            Path { path in
                for (idx, pt) in controller.recentTrail.enumerated() {
                    let p = CGPoint(x: rect.minX + CGFloat(pt.x) * sx, y: rect.minY + CGFloat(pt.y) * sy)
                    if idx == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
            }
            .stroke(statusColor.opacity(0.75), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            .allowsHitTesting(false)
        }

        if let center = controller.currentCenter {
            let px = rect.minX + CGFloat(center.x) * sx
            let py = rect.minY + CGFloat(center.y) * sy
            Circle()
                .stroke(statusColor, lineWidth: 3)
                .frame(width: 24, height: 24)
                .position(x: px, y: py)
                .allowsHitTesting(false)
            Circle()
                .fill(statusColor)
                .frame(width: 7, height: 7)
                .position(x: px, y: py)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Bottom controls per stage

    @ViewBuilder
    private var bottomStageControls: some View {
        switch controller.stage {
        case .binding:
            HStack(spacing: 10) {
                ProgressView().tint(.white)
                Text(AppText.string("encoder.live.preparing", language: language))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.black.opacity(0.65), in: Capsule())

        case .permissionDenied:
            VStack(spacing: 10) {
                Text(AppText.string("encoder.live.cameraDenied", language: language))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Link(AppText.string("tab.settings", language: language), destination: url)
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(18)
            .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))

        case .error(let msg):
            VStack(spacing: 10) {
                Text(AppText.string(msg, language: language))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Button(AppText.string("common.retry", language: language)) {
                    controller.start(
                        plateDiameterCm: preferences.plateDiameterCm,
                        showHorizonLevel: alertConfig.showHorizonLevel
                    )
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(18)
            .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))

        case .calibrating:
            calibratingControls

        case .ready:
            readyControls

        case .tracking:
            trackingHud

        case .finalizing, .summary:
            EmptyView()
        }
    }

    private func syncFreeReferenceText() {
        let displayVal = LiveFreePointCalibration.displayReferenceValue(
            cm: controller.freeReferenceLengthCm,
            isImperial: isImperialFreeRef
        )
        if let current = EncoderParse.double(freeRefText, locale: locale),
           abs(current - displayVal) < 0.05 {
            return
        }
        if isImperialFreeRef {
            freeRefText = EncoderParse.format(displayVal, locale: locale, decimals: 1)
        } else {
            freeRefText = displayVal.rounded() == displayVal
                ? "\(Int(displayVal))"
                : EncoderParse.format(displayVal, locale: locale, decimals: 1)
        }
    }

    private var calibratingControls: some View {
        VStack(spacing: 10) {
            if savedBannerVisible {
                Text(AppText.string("encoder.live.savedBanner", language: language))
                    .font(.caption.bold())
                    .foregroundStyle(theme.positive)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.72), in: Capsule())
            }
            EncoderExperimentalBadge(language: language, onDarkOverlay: true)
            EncoderCalibrationReminderBanner(language: language, onDarkOverlay: true)
            Picker("", selection: Binding(
                get: { controller.calibrationMode },
                set: { controller.setCalibrationMode($0) }
            )) {
                Text(AppText.string("encoder.live.mode.plate", language: language)).tag(LiveCalibrationMode.plate)
                Text(AppText.string("encoder.live.mode.freePoint", language: language)).tag(LiveCalibrationMode.freePoint)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("encoder.live.calibrationMode")

            if controller.calibrationMode == .freePoint {
                freeCalibratingControls
            } else {
                plateCalibratingControls
            }
        }
    }

    private var plateCalibratingControls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: controller.statusMessage == nil ? "viewfinder.circle" : "exclamationmark.triangle")
                    .font(.body.weight(.semibold))
                    .accessibilityHidden(true)
                Text(controller.statusMessage ?? AppText.string("encoder.live.tapPlate", language: language))
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .allowsHitTesting(false)
            Button {
                let fallbackW: Double = verticalSizeClass == .compact ? 640 : 360
                let fallbackH: Double = verticalSizeClass == .compact ? 360 : 640
                let w = controller.frameWidth > 0 ? Double(controller.frameWidth) : fallbackW
                let h = controller.frameHeight > 0 ? Double(controller.frameHeight) : fallbackH
                let cx = w * 0.5
                let cy = h * 0.5
                let diam = min(w, h) * 0.30
                controller.setManualPlate(center: TrackingPoint(x: cx, y: cy), diameterPx: diam)
            } label: {
                Text(AppText.string("encoder.live.manualCircle", language: language))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(Color.black.opacity(0.72), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.75)))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("encoder.live.manualCircle")
        }
    }

    private var freeInstructionText: String {
        if controller.freePointTooClose {
            return AppText.string("encoder.live.free.tooClose", language: language)
        }
        if controller.freePointA == nil {
            return AppText.string("encoder.live.free.instructionA", language: language)
        }
        if controller.freePointB == nil {
            return AppText.string("encoder.live.free.instructionB", language: language)
        }
        return AppText.string("encoder.live.free.instructionTarget", language: language)
    }

    private var freeRefLabel: some View {
        Text(AppText.string("encoder.live.free.referenceLength", language: language))
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
    }

    private var freeRefField: some View {
        let imperial = isImperialFreeRef
        return TextField(imperial ? "39.4" : "100", text: $freeRefText)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .font(.subheadline.bold().monospacedDigit())
            .frame(width: 64, height: 44)
            .padding(.horizontal, 6)
            .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(.white)
            .accessibilityIdentifier("encoder.live.free.referenceField")
            .accessibilityLabel(AppText.string("encoder.live.free.referenceLength", language: language))
            .onChange(of: freeRefText) { newValue in
                let parsedDisplay = EncoderParse.double(newValue, locale: locale)
                let parsedCm = parsedDisplay.map {
                    LiveFreePointCalibration.referenceLengthCm(fromDisplayValue: $0, isImperial: imperial)
                }
                if controller.updateFreeReferenceInput(parsedCm) {
                    freeRefError = nil
                } else {
                    freeRefError = AppText.string(
                        imperial ? "encoder.ab.referenceInvalid" : "encoder.live.free.referenceInvalid",
                        language: language
                    )
                }
            }
    }

    private var freeRefUnit: some View {
        Text(verbatim: isImperialFreeRef ? "in" : "cm")
            .font(.caption)
            .foregroundStyle(.white.opacity(0.8))
    }

    private var freeRefMenu: some View {
        let presets = LiveFreePointCalibration.presetReferenceLengthsCm + [150.0]
        let imperial = isImperialFreeRef
        return Menu {
            ForEach(presets, id: \.self) { presetCm in
                let displayVal = LiveFreePointCalibration.displayReferenceValue(cm: presetCm, isImperial: imperial)
                let label = imperial
                    ? "\(EncoderParse.format(displayVal, locale: locale, decimals: 1)) in"
                    : "\(Int(presetCm)) cm"
                Button {
                    freeRefText = imperial
                        ? EncoderParse.format(displayVal, locale: locale, decimals: 1)
                        : "\(Int(presetCm))"
                    freeRefError = nil
                    _ = controller.setFreeReferenceLengthCm(presetCm)
                } label: {
                    Text(verbatim: label)
                }
            }
        } label: {
            Text(AppText.string("encoder.live.free.presets", language: language))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .background(Color.white.opacity(0.16), in: Capsule())
        }
        .accessibilityIdentifier("encoder.live.free.presets")
    }

    private var freeCalibratingControls: some View {
        VStack(spacing: 10) {
            VStack(spacing: 6) {
                Image(systemName: controller.freePointTooClose ? "exclamationmark.triangle" : "scope")
                    .font(.title)
                    .accessibilityHidden(true)
                Text(freeInstructionText)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("encoder.live.free.instruction")
                    .accessibilityLabel(AppText.string("encoder.live.free.instruction", language: language))
                    .accessibilityValue(freeInstructionText)
                Text(AppText.string("encoder.live.free.modeHint", language: language))
                    .font(.footnote)
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(12)
            .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
            .allowsHitTesting(false)

            VStack(spacing: 6) {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) {
                        freeRefLabel
                        HStack(spacing: 8) {
                            freeRefField
                            freeRefUnit
                            Spacer(minLength: 4)
                            freeRefMenu
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        freeRefLabel
                        freeRefField
                        freeRefUnit
                        Spacer(minLength: 4)
                        freeRefMenu
                    }
                }
                if let freeRefError {
                    Text(verbatim: freeRefError)
                        .font(.caption)
                        .foregroundStyle(theme.error)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("encoder.live.free.referenceError")
                }
                if controller.freePointA != nil {
                    Button {
                        controller.clearFreeCalibrationPoints()
                        freeRefError = nil
                        syncFreeReferenceText()
                    } label: {
                        Label(AppText.string("encoder.live.free.reset", language: language), systemImage: "arrow.counterclockwise")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("encoder.live.free.reset")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var readyControls: some View {
        VStack(spacing: 10) {
            if let plate = controller.plate {
                let row = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 6))
                    : AnyLayout(HStackLayout(spacing: 6))
                row {
                    if plate.isFreePoint {
                        let refCm = plate.freeReferenceLengthCm ?? controller.freeReferenceLengthCm
                        let displayVal = LiveFreePointCalibration.displayReferenceValue(cm: refCm, isImperial: isImperialFreeRef)
                        let refLabel = isImperialFreeRef
                            ? "\(EncoderParse.format(displayVal, locale: locale, decimals: 1)) in"
                            : "\(Int(refCm.rounded())) cm"
                        let pxSuffix = liveFreeDiagnostics.map { " · \(Int($0.pixelDistance.rounded())) px" } ?? ""
                        VStack(alignment: .leading, spacing: 1) {
                            Text(AppText.string("encoder.live.free.target", language: language))
                                .font(.caption.bold())
                                .foregroundStyle(theme.positive)
                            Text(verbatim: "\(refLabel)\(pxSuffix)")
                                .font(.caption2.bold().monospacedDigit())
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) { showPlateFineAdjust.toggle() }
                        } label: {
                            Image(systemName: "scope")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(showPlateFineAdjust ? .black : .white)
                                .frame(width: 38, height: 44)
                                .background(showPlateFineAdjust ? theme.positive : Color.white.opacity(0.18), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(AppText.string("encoder.plate.fineAdjust", language: language))
                        .accessibilityIdentifier("encoder.live.free.fineAdjust")
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: "\(Int(plate.majorAxisPx.rounded())) px")
                                .font(.caption.bold().monospacedDigit())
                                .foregroundStyle(plate.autoCalibrationAccepted ? theme.positive : theme.warning)
                            if plate.perspective != nil && plate.estimatedTiltDegrees >= 10 {
                                Text(verbatim: "~\(Int(plate.estimatedTiltDegrees.rounded()))°")
                                    .font(.caption2.bold().monospacedDigit())
                                    .foregroundStyle(.cyan)
                            }
                        }
                        RepeatingStepButton(isCoarse: false, isEnabled: true, action: { controller.adjustPlateDiameter(deltaPx: -2) }) {
                            Image(systemName: "minus.circle.fill").font(.title3).foregroundStyle(.white)
                                .frame(width: 38, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel(AppText.string("encoder.plate.shrink", language: language))
                        RepeatingStepButton(isCoarse: false, isEnabled: true, action: { controller.adjustPlateDiameter(deltaPx: 2) }) {
                            Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(.white)
                                .frame(width: 38, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel(AppText.string("encoder.plate.grow", language: language))
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) { showPlateFineAdjust.toggle() }
                        } label: {
                            Image(systemName: "scope")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(showPlateFineAdjust ? .black : .white)
                                .frame(width: 38, height: 44)
                                .background(showPlateFineAdjust ? theme.positive : Color.white.opacity(0.18), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(AppText.string("encoder.plate.fineAdjust", language: language))
                        .accessibilityIdentifier("encoder.live.plateFineAdjust")
                    }
                    Spacer()
                    Button {
                        restTimerStart = nil
                        if plate.isFreePoint {
                            controller.clearFreeCalibrationPoints()
                            freeRefError = nil
                            syncFreeReferenceText()
                        } else {
                            controller.recalibrate()
                        }
                    } label: {
                        Label(
                            AppText.string(plate.isFreePoint ? "encoder.live.free.reset" : "encoder.live.recalibrate", language: language),
                            systemImage: "arrow.counterclockwise"
                        )
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .background(Color.white.opacity(0.18), in: Capsule())
                    }
                    .accessibilityIdentifier(plate.isFreePoint ? "encoder.live.free.readyReset" : "encoder.live.recalibrate")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))

                if showPlateFineAdjust {
                    if plate.isFreePoint {
                        VStack(spacing: 6) {
                            HStack(spacing: 6) {
                                liveFreeTargetChip("A", target: .pointA)
                                liveFreeTargetChip("B", target: .pointB)
                                liveFreeTargetChip("◎", target: .target)
                            }
                            HStack(spacing: 8) {
                                liveFreeNudgeButton("arrow.left", label: "angles.cursor.left", dx: -1, dy: 0)
                                liveFreeNudgeButton("arrow.up", label: "angles.cursor.up", dx: 0, dy: -1)
                                liveFreeNudgeButton("arrow.down", label: "angles.cursor.down", dx: 0, dy: 1)
                                liveFreeNudgeButton("arrow.right", label: "angles.cursor.right", dx: 1, dy: 0)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
                    } else {
                        HStack(spacing: 8) {
                            livePlateNudgeButton("arrow.left", label: "angles.cursor.left", dx: -1, dy: 0)
                            livePlateNudgeButton("arrow.up", label: "angles.cursor.up", dx: 0, dy: -1)
                            livePlateNudgeButton("arrow.down", label: "angles.cursor.down", dx: 0, dy: 1)
                            livePlateNudgeButton("arrow.right", label: "angles.cursor.right", dx: 1, dy: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.65), in: Capsule())
                    }
                }

                if plate.isFreePoint {
                    if liveFreeDiagnostics?.precisionTier == .lowPrecision {
                        liveFreeWarningPill(
                            AppText.string("encoder.ab.lowPrecisionWarning", language: language),
                            identifier: "encoder.live.free.lowPrecisionWarning"
                        )
                    }
                    if controller.freeSeedQuality?.level == .weak {
                        liveFreeWarningPill(
                            AppText.string("encoder.ab.weakSeedWarning", language: language),
                            identifier: "encoder.live.free.weakSeedWarning"
                        )
                    }
                } else if plate.majorAxisPx < LiveEncoderEngine.minimumRecommendedPlateDiameterPx {
                    liveFreeWarningPill(
                        AppText.string("encoder.live.plate.tooSmallWarning", language: language),
                        identifier: "encoder.live.plate.tooSmallWarning"
                    )
                }

                if !plate.autoCalibrationAccepted {
                    Toggle(isOn: $controller.obliqueConfirmed) {
                        Text(AppText.string("encoder.plate.confirmOblique", language: language))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.warning)
                    }
                    .tint(theme.warning)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 10))
                }

                Button {
                    beginStartCountdown()
                } label: {
                    Label(AppText.string("encoder.live.startSet", language: language), systemImage: "play.fill")
                        .font(.headline.bold())
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(
                            (plate.autoCalibrationAccepted || controller.obliqueConfirmed) && loadIsValid
                                ? theme.positive : Color.gray,
                            in: Capsule()
                        )
                }
                .disabled(
                    (!plate.autoCalibrationAccepted && !controller.obliqueConfirmed)
                        || !loadIsValid || startCountdownRemaining != nil
                )
                .accessibilityIdentifier("encoder.live.startSet")
                .accessibilityHint(loadIsValid ? "" : AppText.string("encoder.loadInvalid", language: language))
            }
            todayStripView
            if !guided1RmMode, let todayProfile {
                let oneRm = EncoderParse.formatLoad(
                    todayProfile.estimated1RmKg,
                    units: preferences.units,
                    locale: locale
                )
                Text(
                    String(
                        format: AppText.string("encoder.live.today1rm", language: language),
                        locale: locale,
                        oneRm
                    )
                )
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(Color.white.opacity(0.12), in: Capsule())
                .accessibilityIdentifier("encoder.live.today1rm")
            }
            readinessExpectedView
            if guided1RmMode, let status = guided1RmStatus {
                guided1RmCard(status)
            } else {
                Button {
                    guided1RmMode = true
                } label: {
                    Text(AppText.string("encoder.live.guided.action", language: language))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.yellow)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(Color.black.opacity(0.65), in: Capsule())
                        .overlay(Capsule().stroke(Color.yellow.opacity(0.7), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("encoder.live.guided.toggle")
            }
        }
    }

    // MARK: - Guided progressive 1RM ramp

    private var guided1RmStatus: LiveGuided1RmStatus? {
        guard guided1RmMode else { return nil }
        return LiveGuided1RmEngine.evaluate(
            exercise: flow.exercise,
            savedRecords: savedEncoderRecords,
            currentLoadKg: loadKg,
            bodyWeightKg: flow.activeAthlete?.weightKg,
            massUnit: preferences.units.mass,
            now: Date(),
            calendar: .current
        )
    }

    private var todayProfile: LiveTodayProfileEstimate? { cachedTodayProfile }

    private func recomputeLvpContext() {
        let now = Date()
        let cal = Calendar.current
        let bw = flow.activeAthlete?.weightKg
        cachedReadiness = LiveLvpContext.evaluateReadiness(
            exercise: flow.exercise,
            currentLoadKg: loadKg,
            firstRepMcvMps: controller.repetitions.first?.mcvMps,
            savedRecords: savedEncoderRecords,
            bodyWeightKg: bw,
            now: now,
            calendar: cal
        )
        cachedTodayProfile = LiveLvpContext.evaluateTodayLive1Rm(
            exercise: flow.exercise,
            savedRecords: savedEncoderRecords,
            pendingLoadKg: nil,
            pendingBestMcvMps: nil,
            bodyWeightKg: bw,
            now: now,
            calendar: cal
        )
        cachedTodaySessionSummary = LiveLvpContext.summarizeTodaySets(
            exercise: flow.exercise,
            savedRecords: savedEncoderRecords,
            currentLoadKg: loadKg,
            now: now,
            calendar: cal
        )
    }

    private func reloadEncoderRecords() async {
        guard let store = flow.state.store, let owner = flow.activeAthlete?.id else {
            savedEncoderRecords = []
            recomputeLvpContext()
            return
        }
        savedEncoderRecords = (try? await store.encoderComparisonRecords(ownerID: owner)) ?? []
        recomputeLvpContext()
    }

    private func guided1RmCard(_ status: LiveGuided1RmStatus) -> some View {
        let isReady = status.stage == .readyProfile
        let header: String
        if isReady, let profile = status.profile {
            let oneRm = EncoderParse.formatLoad(
                profile.estimatedExternal1RmKg,
                units: preferences.units,
                locale: locale
            )
            header = String(
                format: AppText.string("encoder.live.guided.ready", language: language),
                locale: locale,
                oneRm
            )
        } else {
            header = String(
                format: AppText.string("encoder.live.guided.step", language: language),
                locale: locale,
                min(status.points.count, 3)
            )
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(header)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(isReady ? theme.positive : .white)
                    .lineLimit(2)
                Spacer(minLength: 0)
                Button {
                    guided1RmMode = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppText.string("common.cancel", language: language))
                .accessibilityIdentifier("encoder.live.guided.close")
            }

            if isReady, status.profile != nil {
                if let r2 = status.profile?.rSquared {
                    Text(
                        String(
                            format: AppText.string("encoder.live.guided.todayR2", language: language),
                            locale: locale,
                            r2.formatted(.number.precision(.fractionLength(2)).locale(locale)),
                            status.points.count
                        )
                    )
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.72))
                    .accessibilityIdentifier("encoder.live.guided.r2")
                }
            } else if let suggested = status.suggestedNextLoadKg {
                let suggestedText = EncoderParse.formatLoad(
                    suggested,
                    units: preferences.units,
                    locale: locale
                )
                let hint: String = status.stage == .needFirstLoad
                    ? AppText.string("encoder.live.guided.firstHint", language: language)
                    : String(
                        format: AppText.string("encoder.live.guided.nextHint", language: language),
                        locale: locale,
                        suggestedText,
                        status.recommendedRepsText
                    )
                HStack(alignment: .center, spacing: 8) {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if abs(loadKg - suggested) >= 0.25 {
                        Button {
                            flow.setLiveLoadKg(suggested)
                        } label: {
                            Text(
                                String(
                                    format: AppText.string("encoder.live.guided.applyLoad", language: language),
                                    locale: locale,
                                    suggestedText
                                )
                            )
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(Color.yellow, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("encoder.live.guided.applyLoad")
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isReady ? theme.positive : Color.yellow.opacity(0.8), lineWidth: 1.2)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("encoder.live.guided.card")
    }

    /// Keeps the Stop Set button permanently pinned at the bottom while
    /// telemetry scrolls above it on compact screens.
    private var trackingStageDock: some View {
        VStack(spacing: 8) {
            ViewThatFits(in: .vertical) {
                trackingHud.fixedSize(horizontal: false, vertical: true)
                ScrollView(.vertical, showsIndicators: false) {
                    trackingHud
                }
            }
            Button {
                controller.stopSet()
            } label: {
                Label(AppText.string("encoder.live.stopSet", language: language), systemImage: "stop.fill")
                    .font(.headline.bold())
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Color.red, in: Capsule())
            }
            .accessibilityIdentifier("encoder.live.stopSet")
        }
    }

    private var trackingHud: some View {
        let lastRep = controller.repetitions.last
        let velocityColor: Color = {
            guard let rep = lastRep else { return .white }
            if rep.alertKind.isTriggered { return .red }
            if let minV = alertConfig.minVelocityMps, let maxV = alertConfig.targetMaxVelocityMps {
                return (rep.mcvMps >= minV && rep.mcvMps <= maxV) ? theme.positive : .yellow
            }
            return theme.positive
        }()

        return VStack(spacing: 8) {
            if controller.trackingStatus == .lost {
                if controller.plate?.isFreePoint == true {
                    Text(AppText.string("encoder.live.free.lostRelock", language: language))
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.red.opacity(0.82), in: Capsule())
                        .accessibilityIdentifier("encoder.live.free.lostRelock")
                } else {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini).tint(.white)
                        Text(AppText.string("encoder.live.plate.reacquiring", language: language))
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.88), in: Capsule())
                    .accessibilityIdentifier("encoder.live.plate.reacquiring")
                }
            }
            if controller.observedFps > 1 && controller.observedFps < LiveEncoderEngine.minimumRecommendedLiveFps {
                Text(
                    String(
                        format: AppText.string("encoder.live.lowFpsWarning", language: language),
                        Int(controller.observedFps.rounded())
                    )
                )
                .font(.caption2.bold().monospacedDigit())
                .foregroundStyle(.black)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.yellow.opacity(0.92), in: Capsule())
                .accessibilityIdentifier("encoder.live.lowFpsWarning")
            }
            if let countdown = controller.autoStopCountdownSec {
                Text(verbatim: "\(AppText.string("encoder.live.autoStopIn", language: language)) \(countdown)s")
                    .font(.headline.bold().monospacedDigit())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color.yellow, in: Capsule())
            } else if let pauseSec = controller.bottomPauseElapsedSec,
                      let target = alertConfig.eccentricPauseCueSeconds {
                Text(verbatim: "⏸ \(EncoderParse.format(pauseSec, locale: locale, decimals: 1)) / \(target)s")
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.cyan, in: Capsule())
            }

            if alertConfig.barPathMode == .liveAndSummary, let path = controller.liveBarPath {
                LiveBarPathCanvas(
                    snapshot: path,
                    minVelocityCutoffMps: alertConfig.minVelocityMps,
                    locale: locale,
                    displacementUnit: preferences.units.encoderDisplacement,
                    height: 82
                )
            }

            // Reserve chart space from the start of tracking (no mid-set layout
            // jump); omit it in compact-height landscape where vertical room is
            // tight.
            if verticalSizeClass != .compact {
                LiveVelocityChartCanvas(
                    history: controller.velocityHistory,
                    minCutoffMps: alertConfig.minVelocityMps,
                    targetMaxMps: alertConfig.targetMaxVelocityMps,
                    units: preferences.units,
                    language: language,
                    locale: locale
                )
            }

            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "MCV (\(speedUnit))")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                    let shownMcvMps = lastRep?.mcvMps ?? controller.currentVelocityMps.map { abs($0) }
                    let shownMcv = shownMcvMps.map {
                        MeasurementPresentation.speed($0, as: preferences.units.speed)
                    }
                    Text(verbatim: shownMcv.map { EncoderParse.format($0, locale: locale, decimals: 2) } ?? "—")
                        .font(.system(size: 46, weight: .black, design: .rounded).monospacedDigit())
                        .foregroundStyle(velocityColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 12) {
                        statPill(label: "REPS", value: "\(controller.repetitions.count)")
                        let lossText = controller.latestVelocityLossPercent.map {
                            "-\(Int($0.rounded()))%"
                        } ?? "—"
                        statPill(
                            label: "VL",
                            value: lossText,
                            tint: (lastRep?.alertKind == .velocityLossExceeded || lastRep?.alertKind == .both) ? .red : .white
                        )
                    }
                    if alertConfig.advancedMetricsMode == .hudAndSummary, let rep = lastRep {
                        let power = LiveVbtMetrics.estimatePower(
                            exercise: flow.exercise, loadKg: loadKg,
                            bodyWeightKg: flow.activeAthlete?.weightKg,
                            mcvMps: rep.mcvMps, peakVelocityMps: rep.peakVelocityMps
                        )
                        let rir = LiveVbtMetrics.estimateRir(exercise: flow.exercise, lastRepMcvMps: rep.mcvMps)
                        HStack(spacing: 8) {
                            if let p = power {
                                Text(verbatim: "\(Int(p.meanPowerWatts.rounded())) W")
                                    .font(.caption2.bold().monospacedDigit())
                                    .foregroundStyle(.cyan)
                            }
                            if let r = rir {
                                Text(verbatim: "RIR \(r.rirCount)\(r.cappedPlus ? "+" : "")")
                                    .font(.caption2.bold().monospacedDigit())
                                    .foregroundStyle(.yellow)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 16))

            zoneCueView
            readinessDeltaView
            shortRomBanner
        }
    }

    private var liveZoneCue: LiveZoneCueKind {
        LiveLvpContext.evaluateZoneCue(
            bestMcvMps: controller.repetitions.last?.mcvMps,
            minVelocityMps: alertConfig.minVelocityMps,
            maxVelocityMps: alertConfig.targetMaxVelocityMps
        )
    }

    private var liveReadiness: LiveReadinessEstimate? { cachedReadiness }

    private var todaySessionSummary: LiveTodaySessionSummary? { cachedTodaySessionSummary }

    @ViewBuilder
    private var todayStripView: some View {
        if alertConfig.showTodaySessionStrip, let summary = todaySessionSummary, !summary.sets.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(summary.sets, id: \.setNumber) { entry in
                        todaySetChip(entry)
                    }
                }
            }
            .accessibilityIdentifier("encoder.live.todayStrip")
        }
    }

    private func todaySetChip(_ entry: LiveTodaySetEntry) -> some View {
        let load = EncoderParse.formatLoad(
            entry.loadKg, units: preferences.units, locale: locale
        )
        let velocity = EncoderParse.formatSpeed(
            entry.bestMcvMps, units: preferences.units, locale: locale
        )
        let deltaText: String
        if let delta = entry.deltaVsFirstSameLoadPercent {
            let rounded = Int(delta.rounded())
            let sign = rounded > 0 ? "+" : ""
            deltaText = " (\(sign)\(rounded)%)"
        } else {
            deltaText = ""
        }
        let text: String
        if entry.setNumber == 1 {
            let prefix = AppText.string("encoder.live.todayStrip.prefix", language: language)
            text = "\(prefix) · S1 · \(load) · \(velocity)"
        } else {
            text = "S\(entry.setNumber) · \(load) · \(velocity)\(deltaText)"
        }
        let tint: Color
        if let delta = entry.deltaVsFirstSameLoadPercent {
            if delta <= -8 { tint = .orange } else if delta >= 3 { tint = theme.positive } else { tint = .white }
        } else {
            tint = .white.opacity(0.9)
        }
        return Text(verbatim: text)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.72), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
    }

    @ViewBuilder
    private var readinessExpectedView: some View {
        if let readiness = liveReadiness {
            let speed = EncoderParse.formatSpeed(
                readiness.expectedVelocityMps,
                units: preferences.units,
                locale: locale
            )
            let text = String(
                format: AppText.string("encoder.live.expectedSpeed", language: language),
                locale: locale,
                speed,
                readiness.estimatedPercent1Rm
            )
            Text(verbatim: text)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(theme.positive)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(Color.black.opacity(0.65), in: Capsule())
                .overlay(Capsule().stroke(theme.positive.opacity(0.65), lineWidth: 1))
                .accessibilityIdentifier("encoder.live.readiness")
        }
    }

    @ViewBuilder
    private var readinessDeltaView: some View {
        if let readiness = liveReadiness,
           let status = readiness.status,
           let delta = readiness.deltaMps {
            let content = readinessDeltaContent(status: status, delta: delta)
            Text(verbatim: content.text)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(content.color)
                .accessibilityIdentifier("encoder.live.readinessDelta")
        }
    }

    private func readinessDeltaContent(
        status: LiveReadinessStatus,
        delta: Double
    ) -> (text: String, color: Color) {
        let deltaText = EncoderParse.formatSpeed(
            abs(delta),
            units: preferences.units,
            locale: locale
        )
        switch status {
        case .fast:
            return (
                String(
                    format: AppText.string("encoder.live.readiness.fast", language: language),
                    locale: locale,
                    deltaText
                ),
                theme.positive
            )
        case .normal:
            return (
                AppText.string("encoder.live.readiness.normal", language: language),
                .white.opacity(0.8)
            )
        case .fatigued:
            return (
                String(
                    format: AppText.string("encoder.live.readiness.fatigued", language: language),
                    locale: locale,
                    deltaText
                ),
                .orange
            )
        }
    }

    @ViewBuilder
    private var shortRomBanner: some View {
        if let lastRep = controller.repetitions.last,
           lastRep.shortRomAlert,
           let drop = lastRep.romDropPercent {
            let text = String(
                format: AppText.string("encoder.live.shortRomBanner", language: language),
                locale: locale,
                Int(drop.rounded())
            )
            Text(verbatim: text)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.72), in: Capsule())
                .overlay(Capsule().stroke(Color.orange.opacity(0.55), lineWidth: 1))
                .accessibilityIdentifier("encoder.live.shortRomBanner")
        }
    }

    @ViewBuilder
    private var zoneCueView: some View {
        switch liveZoneCue {
        case .none:
            EmptyView()
        case .inZone:
            if let minV = alertConfig.minVelocityMps,
               let maxV = alertConfig.targetMaxVelocityMps {
                let text = String(
                    format: AppText.string("encoder.live.zone.cueInZone", language: language),
                    locale: locale,
                    EncoderParse.formatSpeed(minV, units: preferences.units, locale: locale),
                    EncoderParse.formatSpeed(maxV, units: preferences.units, locale: locale)
                )
                zoneCuePill(text, color: theme.positive)
            }
        case .tooFastAddLoad:
            zoneCuePill(
                AppText.string("encoder.live.zone.cueAddLoad", language: language),
                color: .yellow
            )
        case .tooSlowReduceLoad:
            zoneCuePill(
                AppText.string("encoder.live.zone.cueReduceLoad", language: language),
                color: .orange
            )
        }
    }

    private func zoneCuePill(_ text: String, color: Color) -> some View {
        Text(verbatim: text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.72), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.55), lineWidth: 1))
            .accessibilityIdentifier("encoder.live.zoneCue")
    }

    private func statPill(label: String, value: String, tint: Color = .white) -> some View {
        VStack(spacing: 1) {
            Text(verbatim: label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.65))
            Text(verbatim: value)
                .font(.title2.bold().monospacedDigit())
                .foregroundStyle(tint)
        }
    }

    // MARK: - Post-set summary overlay

    private var summaryOverlay: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                HStack {
                    Text(AppText.string("encoder.live.setSummary", language: language))
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                    Spacer()
                    Text(verbatim: encoderExerciseName(flow.exercise, language: language))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }

                let repCount = controller.finalAnalysis?.repetitions.count ?? controller.repetitions.count
                let resolvedVl: Double? = {
                    if let final = controller.finalAnalysis {
                        return final.setVelocityLoss
                    }
                    return repCount >= 2 ? controller.latestVelocityLossPercent : nil
                }()
                HStack(spacing: 12) {
                    summaryKpi(
                        label: AppText.string("encoder.tab.reps", language: language),
                        value: "\(repCount)"
                    )
                    summaryKpi(
                        label: AppText.string(repCount == 1 ? "encoder.repMcv" : "encoder.bestRepMcv", language: language),
                        value: (controller.finalAnalysis?.bestMcv ?? controller.bestMcvMps)
                            .map { EncoderParse.formatSpeed($0, units: preferences.units, locale: locale) } ?? "—"
                    )
                    summaryKpi(
                        label: AppText.string("encoder.velocityLoss", language: language),
                        value: resolvedVl.map { "-\(EncoderParse.format($0, locale: locale, decimals: 1))%" } ?? "—"
                    )
                }

                if alertConfig.barPathMode != .off,
                   let path = controller.finalAnalysis.flatMap({ LiveBarPathAnalyzer.fromAnalysis($0) }) ?? controller.liveBarPath {
                    LiveBarPathCanvas(
                        snapshot: path,
                        minVelocityCutoffMps: alertConfig.minVelocityMps,
                        locale: locale,
                        displacementUnit: preferences.units.encoderDisplacement,
                        height: 96
                    )
                }

                if let reps = controller.finalAnalysis?.repetitions, !reps.isEmpty {
                    let best = controller.finalAnalysis?.bestMcv ?? 0
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(reps, id: \.ordinal) { rep in
                                let mcv = rep.metric(.mcv)?.value ?? 0
                                let isBest = best > 0 && abs(mcv - best) < 0.005
                                let speedStr = EncoderParse.format(
                                    MeasurementPresentation.speed(mcv, as: preferences.units.speed),
                                    locale: locale,
                                    decimals: 2
                                )
                                VStack(spacing: 1) {
                                    Text(verbatim: "R\(rep.ordinal + 1)")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.65))
                                    Text(verbatim: speedStr)
                                        .font(.caption.bold().monospacedDigit())
                                        .foregroundStyle(isBest ? theme.positive : .white)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(isBest ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                } else if !controller.repetitions.isEmpty {
                    let best = controller.bestMcvMps ?? 0
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(controller.repetitions, id: \.repNumber) { rep in
                                let isBest = best > 0 && abs(rep.mcvMps - best) < 0.005
                                let speedStr = EncoderParse.format(
                                    MeasurementPresentation.speed(rep.mcvMps, as: preferences.units.speed),
                                    locale: locale,
                                    decimals: 2
                                )
                                VStack(spacing: 1) {
                                    Text(verbatim: "R\(rep.repNumber)")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.65))
                                    Text(verbatim: speedStr)
                                        .font(.caption.bold().monospacedDigit())
                                        .foregroundStyle(rep.alertKind.isTriggered ? .red : (isBest ? theme.positive : .white))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(isBest ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                }

                if controller.videoRecordingUnavailable {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption.bold())
                            .foregroundStyle(theme.warning)
                        Text(AppText.string("encoder.video.unavailable", language: language))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.warning)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(theme.warning.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityIdentifier("encoder.live.videoUnavailable")
                }

                if flow.videoArchiveFailed {
                    VStack(spacing: 8) {
                        Label(
                            AppText.string("videoArchive.failedTitle", language: language),
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(theme.warning)
                        Text(AppText.string("videoArchive.failedBody", language: language))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .multilineTextAlignment(.center)
                        HStack(spacing: 8) {
                            Button {
                                Task {
                                    await flow.retryVideoArchive()
                                    if !flow.videoArchiveFailed {
                                        saveErrorText = nil
                                        controller.startNextSet()
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    if flow.isRetryingVideoArchive { ProgressView().controlSize(.small) }
                                    Text(AppText.string("common.retry", language: language))
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(flow.isRetryingVideoArchive)
                            if flow.failedArchiveVideoURL != nil {
                                Button(AppText.string("videoArchive.saveToFiles", language: language)) {
                                    showArchiveExportSheet = true
                                }
                                .buttonStyle(.bordered)
                            }
                            Button(AppText.string("videoArchive.discard", language: language), role: .destructive) {
                                flow.dismissVideoArchiveFailure()
                                saveErrorText = nil
                                controller.startNextSet()
                            }
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.semibold))
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(theme.warning.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                    .sheet(isPresented: $showArchiveExportSheet) {
                        if let url = flow.failedArchiveVideoURL {
                            ShareActivityView(items: [url])
                        }
                    }
                    .accessibilityIdentifier("encoder.live.archiveFailed")
                } else if let saveErrorText {
                    Text(verbatim: saveErrorText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("encoder.live.saveError")
                }

                VStack(spacing: 10) {
                    if let analysis = controller.finalAnalysis {
                        Button {
                            guard !savingSet else { return }
                            Task {
                                savingSet = true
                                saveErrorText = nil
                                let saved = await flow.saveSession(
                                    analysis,
                                    sourceKindOverride: "LIVE",
                                    videoURLOverride: .some(controller.recordedVideoURL),
                                    notesOverride: "",
                                    showAlert: false,
                                    returnHomeOnSave: false,
                                    onCommitted: {
                                        _ = controller.detachRecordedVideoURL()
                                    }
                                )
                                savingSet = false
                                guard saved else {
                                    saveErrorText = flow.errorText ?? AppText.string("encoder.errorGeneric", language: language)
                                    return
                                }
                                if flow.videoArchiveFailed {
                                    saveErrorText = AppText.string("videoArchive.failedTitle", language: language)
                                    await reloadEncoderRecords()
                                    return
                                }
                                await reloadEncoderRecords()
                                restTimerStart = Date()
                                savedBannerVisible = true
                                controller.startNextSet()
                                Task {
                                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                                    savedBannerVisible = false
                                }
                            }
                        } label: {
                            Label(AppText.string("encoder.live.saveAndNext", language: language), systemImage: "checkmark.circle.fill")
                                .font(.headline.bold())
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(theme.positive, in: Capsule())
                        }
                        .disabled(savingSet)
                        .accessibilityIdentifier("encoder.live.saveAndNext")

                        Button {
                            guard !savingSet else { return }
                            Task {
                                savingSet = true
                                saveErrorText = nil
                                let saved = await flow.saveSession(
                                    analysis,
                                    sourceKindOverride: "LIVE",
                                    videoURLOverride: .some(controller.recordedVideoURL),
                                    notesOverride: "",
                                    showAlert: false,
                                    returnHomeOnSave: true,
                                    onCommitted: {
                                        _ = controller.detachRecordedVideoURL()
                                    }
                                )
                                savingSet = false
                                if !saved {
                                    saveErrorText = flow.errorText ?? AppText.string("encoder.errorGeneric", language: language)
                                } else if flow.videoArchiveFailed {
                                    saveErrorText = AppText.string("videoArchive.failedTitle", language: language) + " " + AppText.string("videoArchive.failedBody", language: language)
                                }
                            }
                        } label: {
                            Label(AppText.string("encoder.live.saveAndFinish", language: language), systemImage: "house.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(Color.white.opacity(0.22), in: Capsule())
                        }
                        .disabled(savingSet)
                        .accessibilityIdentifier("encoder.live.saveAndFinish")

                        Button {
                            flow.adoptLiveResult(analysis: analysis, recordedVideoURL: controller.detachRecordedVideoURL())
                        } label: {
                            Label(AppText.string("encoder.live.fullAnalysis", language: language), systemImage: "chart.bar.xaxis")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(Color.white.opacity(0.18), in: Capsule())
                        }
                        .disabled(savingSet)
                        .accessibilityIdentifier("encoder.live.fullAnalysis")
                    }

                    Button {
                        controller.startNextSet()
                    } label: {
                        Text(AppText.string("encoder.live.discard", language: language))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.75))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .disabled(savingSet)
                    .accessibilityIdentifier("encoder.live.discard")
                }
            }
            .padding(20)
            .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.white.opacity(0.14), lineWidth: 1))
            .padding(.horizontal, 18)
        }
    }

    private func summaryKpi(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
            Text(verbatim: value)
                .font(.headline.bold().monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private func livePlateNudgeButton(_ icon: String, label: String, dx: Double, dy: Double) -> some View {
        RepeatingStepButton(isCoarse: false, isEnabled: true, action: {
            guard let plate = controller.plate, !plate.isFreePoint else { return }
            controller.movePlateCenter(to: TrackingPoint(x: plate.center.x + dx, y: plate.center.y + dy))
        }) {
            Image(systemName: icon)
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 44, height: 38)
                .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityLabel(AppText.string(label, language: language))
    }

    private func liveFreeTargetChip(_ symbol: String, target: LiveFreeNudgeTarget) -> some View {
        let active = liveFreeNudgeTarget == target
        return Button {
            liveFreeNudgeTarget = target
        } label: {
            Text(verbatim: symbol)
                .font(.caption.bold())
                .foregroundStyle(active ? .black : .white)
                .padding(.horizontal, 12)
                .frame(minHeight: 30)
                .background(active ? theme.positive : Color.white.opacity(0.16), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func liveFreeNudgeButton(_ icon: String, label: String, dx: Double, dy: Double) -> some View {
        RepeatingStepButton(isCoarse: false, isEnabled: true, action: {
            controller.nudgeFreePoint(liveFreeNudgeTarget, dx: dx, dy: dy)
        }) {
            Image(systemName: icon)
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 44, height: 38)
                .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityLabel(AppText.string(label, language: language))
    }

    private func liveFreeWarningPill(_ text: String, identifier: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption.bold())
                .foregroundStyle(theme.warning)
            Text(verbatim: text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.warning)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityIdentifier(identifier)
    }

    private func aspectFitRect(container: CGSize, content: CGSize) -> CGRect {
        guard content.width > 0, content.height > 0 else { return .zero }
        let scale = min(container.width / content.width, container.height / content.height)
        let w = content.width * scale
        let h = content.height * scale
        return CGRect(x: (container.width - w) / 2, y: (container.height - h) / 2, width: w, height: h)
    }
}

/// Gym-ready tonal quick-setup sheet for Live Encoder (exercise chip strip,
/// editable load with steppers & quick delta pills, and Olympic plate presets).
@MainActor
private struct LiveQuickSetupSheet: View {
    @ObservedObject var flow: EncoderFlowModel
    @ObservedObject var controller: LiveEncoderCameraController
    @ObservedObject var preferences: AppPreferences
    let onDismiss: () -> Void

    private enum QuickField: Hashable {
        case load
        case plateDiameter
    }

    @Environment(\.openJumpTheme) private var theme
    @FocusState private var focusedField: QuickField?
    @State private var sheetDetent: PresentationDetent = .medium
    @State private var diameterText: String = ""
    @State private var diameterInvalid: Bool = false

    private var language: AppLanguage { preferences.language }
    private var locale: Locale { preferences.effectiveLocale }
    private var isPounds: Bool { preferences.units.mass == .pounds }
    private var loadUnit: String { isPounds ? "lb" : "kg" }
    private var isImperialLen: Bool { preferences.units.shortLength == .inches }
    private var plateUnit: String { isImperialLen ? "in" : "cm" }

    private var loadText: String {
        flow.loadText
    }

    private var loadInputIsInvalid: Bool {
        flow.loadInputIsInvalid
    }

    private func commitLoad() {
        flow.commitActiveLoad()
    }

    private func adjustLoad(displayDelta: Double) {
        flow.adjustLoad(displayDelta: displayDelta)
    }

    private func editLoadText(_ newValue: String) {
        flow.loadText = newValue
    }

    private var platePresets: [(cm: Double, label: String)] {
        isImperialLen
            ? [(45, "17.7"), (40, "15.7"), (35, "13.8"), (25, "9.8"), (20, "7.9")]
            : [(45, "45"), (40, "40"), (35, "35"), (25, "25"), (20, "20")]
    }

    private func formattedDiameterInput(_ cm: Double) -> String {
        if isImperialLen {
            return EncoderParse.format(MeasurementPresentation.shortLength(cm, as: .inches), locale: locale, decimals: 1)
        }
        return cm.rounded() == cm ? "\(Int(cm.rounded()))" : EncoderParse.format(cm, locale: locale, decimals: 1)
    }

    private func applyPlateDiameterCm(_ cm: Double, updateText: Bool = true) {
        let clamped = min(max(cm, AppPreferences.plateRangeCm.lowerBound), AppPreferences.plateRangeCm.upperBound)
        let rounded = (clamped * 10.0).rounded() / 10.0
        preferences.plateDiameterCm = rounded
        controller.updatePlateDiameterCm(rounded)
        diameterInvalid = false
        if updateText {
            diameterText = formattedDiameterInput(rounded)
        }
    }

    private func handleDiameterTextChange(_ raw: String) {
        guard let val = EncoderParse.double(raw, locale: locale), val.isFinite else {
            diameterInvalid = true
            return
        }
        let cm = isImperialLen ? MeasurementPresentation.centimeters(val, from: .inches) : val
        guard AppPreferences.plateRangeCm.contains(cm) else {
            diameterInvalid = true
            return
        }
        applyPlateDiameterCm(cm, updateText: false)
    }

    private func commitDiameterText() {
        diameterText = formattedDiameterInput(preferences.plateDiameterCm)
        diameterInvalid = false
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                    exerciseSection
                    loadCard
                    if controller.calibrationMode == .plate && controller.plate?.isFreePoint != true {
                        plateDiameterCard
                    }
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.vertical, OpenJumpSpacing.md)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
                .foregroundStyle(theme.onSurface)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.background.ignoresSafeArea())
            .openJumpNavigationBar(title: AppText.string("encoder.live.quickSetup.title", language: language))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppText.string("common.done", language: language)) {
                        focusedField = nil
                        commitLoad()
                        commitDiameterText()
                        onDismiss()
                    }
                    .font(.body.weight(.semibold))
                    .accessibilityIdentifier("encoder.live.quickSetup.done")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(AppText.string("common.done", language: language)) {
                        focusedField = nil
                        commitLoad()
                        commitDiameterText()
                    }
                    .font(.body.weight(.semibold))
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $sheetDetent)
        .presentationDragIndicator(.visible)
        .onAppear {
            diameterText = formattedDiameterInput(preferences.plateDiameterCm)
        }
        .onChange(of: focusedField) { focused in
            if focused != nil {
                sheetDetent = .large
            }
            if focused != .load {
                commitLoad()
            }
            if focused != .plateDiameter {
                commitDiameterText()
            }
        }
        .onDisappear {
            commitLoad()
            commitDiameterText()
        }
    }

    private var exerciseSection: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: OpenJumpSpacing.xs) {
                Text(AppText.string("encoder.exercise", language: language))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                Spacer(minLength: 0)
                Text(AppText.string(encoderMovementPatternKey(flow.exercise.movementPattern), language: language))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.primary)
            }
            ScrollViewReader { proxy in
                OpenJumpChipStrip(
                    items: EncoderExercise.allCases,
                    selection: flow.exercise,
                    label: { encoderExerciseName($0, language: language) },
                    accessibilityIdentifier: { "encoder.live.quickSetup.exercise.\($0.rawValue)" }
                ) { newEx in
                    let oldEx = flow.exercise
                    if newEx != oldEx {
                        flow.selectExercise(newEx)
                    }
                    if newEx == .pullUp && controller.calibrationMode != .freePoint {
                        if controller.stage == .ready {
                            controller.recalibrate()
                        }
                        controller.setCalibrationMode(.freePoint)
                    } else if newEx != .pullUp && oldEx == .pullUp && controller.calibrationMode == .freePoint {
                        if controller.stage == .ready {
                            controller.recalibrate()
                        }
                        controller.setCalibrationMode(.plate)
                    }
                }
                .onAppear {
                    proxy.scrollTo(flow.exercise, anchor: .center)
                }
            }
        }
    }

    private var loadCard: some View {
        let step: Double = isPounds ? 5.0 : 2.5
        let deltas: [Double] = [-10, -5, -2.5, 2.5, 5, 10]
        let loadFocused = focusedField == .load
        let strokeColor: Color = loadInputIsInvalid
            ? theme.error
            : (loadFocused ? theme.primary : theme.outlineVariant.opacity(0.45))

        return OpenJumpCard(padding: OpenJumpSpacing.md) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    OpenJumpIconBadge(systemImage: "scalemass.fill", size: 32, iconSize: 15, emphasized: true)
                    Text(AppText.string("encoder.load", language: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                    Spacer(minLength: 0)
                    Text(verbatim: loadUnit)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(theme.onSurfaceVariant)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(theme.surfaceContainerHigh, in: Capsule())
                }

                HStack(spacing: OpenJumpSpacing.sm) {
                    loadStepCircle(symbol: "minus", label: "-") {
                        adjustLoad(displayDelta: -step)
                    }

                    TextField("0", text: Binding(
                        get: { loadText },
                        set: { editLoadText($0) }
                    ))
                    .keyboardType(.decimalPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.center)
                    .font(.title.bold().monospacedDigit())
                    .foregroundStyle(theme.onSurface)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .padding(.horizontal, 10)
                    .background(
                        theme.surfaceContainerHigh,
                        in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                            .stroke(strokeColor, lineWidth: (loadFocused || loadInputIsInvalid) ? 1.5 : 1)
                    )
                    .focused($focusedField, equals: .load)
                    .accessibilityIdentifier("encoder.live.quickSetup.loadField")

                    loadStepCircle(symbol: "plus", label: "+") {
                        adjustLoad(displayDelta: step)
                    }
                }

                if loadInputIsInvalid {
                    Text(AppText.string("encoder.loadInvalid", language: language))
                        .font(.caption)
                        .foregroundStyle(theme.error)
                        .accessibilityIdentifier("encoder.live.quickSetup.loadError")
                }

                HStack(spacing: 6) {
                    ForEach(deltas, id: \.self) { delta in
                        let isPositive = delta > 0
                        let sign = isPositive ? "+" : ""
                        let hasFrac = abs(delta - delta.rounded()) >= 0.05
                        let label = "\(sign)\(EncoderParse.format(delta, locale: locale, decimals: hasFrac ? 1 : 0))"
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            adjustLoad(displayDelta: delta)
                        } label: {
                            Text(verbatim: label)
                                .font(.caption.weight(.bold).monospacedDigit())
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .foregroundStyle(isPositive ? theme.onPrimaryContainer : theme.onSurface)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(
                                    isPositive ? theme.primaryContainer.opacity(0.65) : theme.surfaceContainerHigh,
                                    in: RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
                                        .stroke(isPositive ? theme.primary.opacity(0.25) : theme.outlineVariant.opacity(0.45), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func loadStepCircle(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.headline.bold())
                .foregroundStyle(theme.onSurface)
                .frame(width: 48, height: 48)
                .background(theme.surfaceContainerHigh, in: Circle())
                .overlay(Circle().stroke(theme.outlineVariant.opacity(0.45), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var plateDiameterCard: some View {
        let activeDiameterCm = preferences.plateDiameterCm
        let stepCm: Double = isImperialLen ? 1.27 : 1.0
        let canDecrease = activeDiameterCm > AppPreferences.plateRangeCm.lowerBound + 0.05
        let canIncrease = activeDiameterCm < AppPreferences.plateRangeCm.upperBound - 0.05
        let isFocused = focusedField == .plateDiameter
        let strokeColor: Color = diameterInvalid
            ? theme.error
            : (isFocused ? theme.primary : theme.outlineVariant.opacity(0.45))

        return OpenJumpCard(padding: OpenJumpSpacing.md) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    OpenJumpIconBadge(systemImage: "circle.circle", size: 32, iconSize: 15, emphasized: true)
                    Text(AppText.string("encoder.live.quickSetup.plateDiameter", language: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                    Spacer(minLength: 0)
                    Text(verbatim: plateUnit)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(theme.onSurfaceVariant)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(theme.surfaceContainerHigh, in: Capsule())
                }

                HStack(spacing: OpenJumpSpacing.sm) {
                    loadStepCircle(symbol: "minus", label: "-") {
                        applyPlateDiameterCm(activeDiameterCm - stepCm)
                    }
                    .disabled(!canDecrease)
                    .opacity(canDecrease ? 1.0 : 0.4)

                    TextField("45", text: Binding(
                        get: { diameterText },
                        set: { newValue in
                            diameterText = newValue
                            handleDiameterTextChange(newValue)
                        }
                    ))
                    .keyboardType(.decimalPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.center)
                    .font(.title2.bold().monospacedDigit())
                    .foregroundStyle(theme.onSurface)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .padding(.horizontal, 10)
                    .background(
                        theme.surfaceContainerHigh,
                        in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                            .stroke(strokeColor, lineWidth: (isFocused || diameterInvalid) ? 1.5 : 1)
                    )
                    .focused($focusedField, equals: .plateDiameter)
                    .accessibilityIdentifier("encoder.live.quickSetup.plateDiameterField")

                    loadStepCircle(symbol: "plus", label: "+") {
                        applyPlateDiameterCm(activeDiameterCm + stepCm)
                    }
                    .disabled(!canIncrease)
                    .opacity(canIncrease ? 1.0 : 0.4)
                }

                if diameterInvalid {
                    Text(verbatim: isImperialLen ? "3.9–23.6 in" : "10–60 cm")
                        .font(.caption)
                        .foregroundStyle(theme.error)
                        .accessibilityIdentifier("encoder.live.quickSetup.plateDiameterError")
                }

                HStack(spacing: 6) {
                    ForEach(platePresets, id: \.cm) { preset in
                        let active = abs(activeDiameterCm - preset.cm) < 0.25
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            applyPlateDiameterCm(preset.cm)
                        } label: {
                            Text(verbatim: preset.label)
                                .font(.caption.weight(active ? .bold : .semibold).monospacedDigit())
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .foregroundStyle(active ? theme.onPrimary : theme.onSurface)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(
                                    active ? theme.primary : theme.surfaceContainerHigh,
                                    in: RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: OpenJumpRadius.sm, style: .continuous)
                                        .stroke(active ? Color.clear : theme.outlineVariant.opacity(0.5), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
            }
        }
    }
}
#endif
