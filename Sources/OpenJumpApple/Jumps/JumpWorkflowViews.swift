#if os(iOS)
import AVFoundation
import AVKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import OpenJumpCore

/// Inline native preview layer (P1b). The view never owns transport:
/// no observers, seeks, cancels or disposal here. The state controller owns
/// the single AVPlayer; this wrapper only renders it aspect-fit.
struct NativePlayerLayer: UIViewRepresentable {
    let player: AVPlayer?
    var backgroundColor: UIColor = .black

    func makeUIView(context: Context) -> PlayerBackedView {
        let view = PlayerBackedView()
        view.isUserInteractionEnabled = false
        view.isMultipleTouchEnabled = true
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        view.backgroundColor = backgroundColor
        return view
    }

    func updateUIView(_ uiView: PlayerBackedView, context: Context) {
        uiView.isUserInteractionEnabled = false
        uiView.playerLayer.videoGravity = .resizeAspect
        uiView.backgroundColor = backgroundColor
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    static func dismantleUIView(_ uiView: PlayerBackedView, coordinator: ()) {
        uiView.playerLayer.player = nil
    }

    final class PlayerBackedView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isMultipleTouchEnabled = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }
}

/// Live capture preview host (C2b). Mirrors `NativePlayerLayer` teardown:
/// the view never owns capture — it only renders the readonly session handle
/// from `previewSessionForFutureHost`, and only on the main thread, via
/// `AVCaptureVideoPreviewLayer` (iOS 4.0 floor) with `.resizeAspectFill`.
/// The handle is never configured through this view: no begin/commit, no
/// add/remove, no device locks. Orientation stays on the existing guarded
/// engine seam (`updateVideoOrientation`, rejected while starting/recording/
/// finalizing); this host never touches `videoRotationAngle` (iOS 17).
/// Dismantle removes the layer and nils it BEFORE any borrower release or
/// facade dispose runs.
extension AVCaptureVideoOrientation {
    init?(interfaceOrientation: UIInterfaceOrientation) {
        switch interfaceOrientation {
        case .portrait: self = .portrait
        case .portraitUpsideDown: self = .portraitUpsideDown
        case .landscapeLeft: self = .landscapeLeft
        case .landscapeRight: self = .landscapeRight
        default: return nil
        }
    }
}

struct CameraPreviewHost: UIViewRepresentable {
    /// Readonly session handle from the facade. Nil renders black until the
    /// engine publishes a session.
    let session: AVCaptureSession?
    var onOrientationChange: ((AVCaptureVideoOrientation) -> Void)? = nil

    func makeUIView(context: Context) -> CameraPreviewContainerView {
        let view = CameraPreviewContainerView()
        view.backgroundColor = .black
        view.onOrientationChange = onOrientationChange
        attach(session: session, to: view)
        return view
    }

    func updateUIView(_ uiView: CameraPreviewContainerView, context: Context) {
        // SwiftUI invokes representable methods on the main thread. Reattach
        // only when the session identity actually changed; never reconfigure.
        uiView.onOrientationChange = onOrientationChange
        if uiView.previewLayer?.session !== session {
            attach(session: session, to: uiView)
        }
        uiView.syncOrientation()
    }

    static func dismantleUIView(_ uiView: CameraPreviewContainerView, coordinator: ()) {
        uiView.previewLayer?.removeFromSuperlayer()
        uiView.previewLayer = nil
        uiView.onOrientationChange = nil
    }

    private func attach(session: AVCaptureSession?, to view: CameraPreviewContainerView) {
        view.previewLayer?.removeFromSuperlayer()
        view.previewLayer = nil
        guard let session else { return }
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        view.previewLayer = layer
        view.syncOrientation()
    }

    final class CameraPreviewContainerView: UIView {
        var previewLayer: AVCaptureVideoPreviewLayer?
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
}

/// Available content width for the analysis section (P2c adaptive layout).
/// Passive read-only geometry: defaults to 0 (single column until known).
/// Never persisted, never drives measurement or workflow state.
struct AnalysisWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

// Navigation destinations are rendered independently from the catalog.
// Observe their transient controls here too, including changes that do not
// mutate the measurement (tab selection, zoom, sheets and video review).
@MainActor
final class JumpStageUI: ObservableObject {
    @Published var analyseZoom: CGFloat = 1.0
    @Published var analyseLastZoom: CGFloat = 1.0
    @Published var analysePan: CGSize = .zero
    @Published var analyseLastPan: CGSize = .zero
    var analyseIsPinching = false
    var analyseDidPinch = false
    var analyseIsDragging = false
    @Published var showAnalyseToolsSheet = false
    @Published var cameraTimerSeconds = 0
    @Published var cameraCountdownRemaining: Int?
    @Published var resultTab: Int = 0
    @Published var pendingReviewSeekPtsUs: Int64?
    @Published var resultHistory: [SavedMeasurement] = []
    @Published var resultHistoryLoaded = false
    @Published var resultPriorBest: JumpPriorBest? = nil
    @Published var resultKeyPhotos: [JumpKeyFramePhoto] = []
    // Release the player before its borrowed camera file.
    var reviewBorrower: JumpVideoCaptureBorrower?
    @Published var reviewPlayer: AVPlayer?
    @Published var isReviewPlaying = false
    @Published var showNotesEditor = false
    @Published var shareRequest: VideoExportShareRequest?
    @Published var showReport = false
    @Published var showMetricsHelp = false
    @Published var csvShareFile: ResultCSVFile?
    @Published var csvTempURL: URL?
    @Published var showDeleteResultConfirmation = false
    @Published var showArchiveExportSheet = false
    @Published var analyseFineWindow: TimelineFineWindow? = nil
}

struct ObservedStageView<Content: View>: View {
    @ObservedObject var stageUI: JumpStageUI
    @ObservedObject var workflow: JumpWorkflowState
    @ObservedObject var state: AppState
    @ObservedObject var camera: JumpVideoCaptureFacade
    let content: () -> Content
    var body: some View { content() }
}

func jumpProtocolCatalogDescriptionKey(for protocolKey: SavedProtocol) -> String {
    switch protocolKey {
    case .cmj: "jumps.catalog.cmj"
    case .sj: "jumps.catalog.sj"
    case .abalakov: "jumps.catalog.abalakov"
    case .unilateral: "jumps.catalog.unilateral"
    case .dropJump: "jumps.catalog.dropJump"
    case .horizontal: "jumps.catalog.horizontal"
    case .asymmetry: "jumps.catalog.asymmetry"
    }
}

@MainActor
struct JumpHomeView: View {
    @Environment(\.openJumpAccent) var accentColor
    @Environment(\.openJumpTheme) var theme
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @ObservedObject var state: AppState
    let openProfiles: () -> Void
    let openHistory: () -> Void
    var onClose: (() -> Void)? = nil
    var autoStartDemoCMJ: Bool = false
    var initialProtocol: SavedProtocol? = nil
    var onSavedMeasurement: ((SavedMeasurement, Double?) -> Void)? = nil
    @State var didAutoStartDemo = false
    @State var didApplyInitialProtocol = false
    /// One-shot guard so a finalized camera take is imported into analysis
    /// automatically without a review/Use step, and so an import failure
    /// never loops until the user explicitly retries.
    @State var autoUseCameraAttempted = false
    @StateObject var stageUI = JumpStageUI()
    @StateObject var workflow = JumpWorkflowState(isViewerActive: false)
    /// ONE persistent capture facade for the whole Home lifetime. It survives
    /// typed-route changes and is never re-created per appearance or per
    /// route; the camera section drives it with viewAppeared/viewDisappeared
    /// only on real visibility. `dispose()` is intentionally NOT called on
    /// transient disappear (it is terminal: engine released, never
    /// resurrected); parking via viewDisappeared preserves the draft, and the
    /// engine deinit removes its observers when Home truly deallocates.
    @StateObject var camera = JumpVideoCaptureFacade()
    @State var selectedPhoto: PhotosPickerItem?
    @State var showFileImporter = false
    @State var showProtocolGuide = false
    @State var showAthletePicker = false
    @State var showPreflightReport = false
    @State var cameraCountdownTask: Task<Void, Never>?
    @State var flowPath: [JumpFlowRoute] = []
    /// Actual Jumps-tab visibility. Path-last alone cannot prove on-screen
    /// when tabs exist, so async auto-advance and viewer activation gate on
    /// this flag plus scene activity. Set true on root appear, false before
    /// pausing on root disappear. Never drives measurement or persistence.
    @State var isJumpsVisible = false
    @State var lastRenderedFrame: PresentedJumpFrame?
    @Environment(\.scenePhase) var scenePhase

    var language: AppLanguage { state.preferences.language }
    @ScaledMetric(relativeTo: .body) var resultColumnWidth: CGFloat = 135
    var locale: Locale { state.preferences.effectiveLocale }
    var activeAthletes: [Athlete] { state.athletes.filter { $0.archivedAt == nil } }
    var requiredProtocolOptions: [SavedProtocol] { TemporalJumpDraft.supportedProtocols }

    var body: some View {
        NavigationStack(path: $flowPath) {
            catalogRoot
                .openJumpEnsureTabBarVisible(when: flowPath.isEmpty)
                .openJumpModuleHeader(
                    title: AppText.string("tab.jumps", language: language),
                    language: language,
                    showBackButton: onClose != nil,
                    backIdentifier: "jumps.close",
                    onBack: {
                        if state.activeTestingSessionID != nil {
                            state.clearActiveTestingSession()
                        }
                        onClose?()
                    },
                    showAthleteChip: true,
                    athlete: activeAthleteForHeader,
                    athleteChipIdentifier: "jumps.athleteChip",
                    athleteLocked: state.activeTestingSessionID != nil,
                    onSelectAthlete: { showAthletePicker = true }
                )
                .navigationDestination(for: JumpFlowRoute.self) { route in
                    ObservedStageView(stageUI: stageUI, workflow: workflow, state: state, camera: camera) {
                        stageDestination(for: route)
                    }
                    .toolbar(.hidden, for: .tabBar)
                }
        }
        .appLocale(state.preferences.language)
        .background(theme.background.ignoresSafeArea())
        .task {
            workflow.synchronize(with: state)
            applyPendingTestingSetup()
            if camera.preferredFps != state.preferences.jumpCameraFps {
                camera.setPreferredCapture(fps: state.preferences.jumpCameraFps, resolution: camera.resolutionPreference)
            }
            if autoStartDemoCMJ && !didAutoStartDemo {
                didAutoStartDemo = true
                startDemoCMJ()
            }
        }
        .sheet(isPresented: $showAthletePicker) {
            AthleteQuickPickerSheet(state: state, onOpenTeam: openProfiles)
        }
        .onChange(of: state.pendingTestingSetup) { _ in
            applyPendingTestingSetup()
        }
        .onAppear {
            isJumpsVisible = true
            if let proto = initialProtocol,
               !didApplyInitialProtocol,
               state.activeTestingSessionID == nil,
               state.pendingTestingSetup == nil {
                didApplyInitialProtocol = true
                workflow.requestProtocol(proto, app: state)
            }
            synchronizeViewerForVisibleRoute()
            openAnalysisIfReady()
        }
        .onDisappear {
            isJumpsVisible = false
            workflow.viewerDisappeared()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                openAnalysisIfReady()
                if JumpWorkflowPresentation.shouldActivateViewer(isVisible: isJumpsVisible, isActiveScene: true, visibleRoute: visibleRoute) { workflow.resumeViewerFromBackground() }
            }
            else if phase == .background { workflow.suspendViewerForBackground() }
        }
        .onChange(of: selectedPhoto) { item in
            if let item {
                workflow.requestPhotos(item, app: state)
                selectedPhoto = nil
            }
        }
        .onChange(of: state.preferences.units) { _ in workflow.preferenceContextChanged(app: state) }
        .onChange(of: state.preferences.language) { _ in workflow.preferenceContextChanged(app: state) }
        .onChange(of: state.preferences.selectedAthleteID) { id in
            if id != workflow.activeOwnerID { workflow.requestOwner(id, app: state) }
        }
        .onChange(of: workflow.presentedFrame?.ptsUs) { _ in
            if let frame = workflow.presentedFrame { lastRenderedFrame = frame }
        }
        .onChange(of: workflow.video?.id) { id in
            if lastRenderedFrame?.sourceID != id { lastRenderedFrame = nil }
            stageUI.resultTab = 0
            stageUI.pendingReviewSeekPtsUs = nil
            stageUI.resultHistory = []
            stageUI.resultHistoryLoaded = false
            stageUI.resultPriorBest = nil
            stageUI.showArchiveExportSheet = false
            stageUI.analyseFineWindow = nil
            stageUI.resultKeyPhotos = []
            stageUI.analyseZoom = 1
            stageUI.analyseLastZoom = 1
            stageUI.analysePan = .zero
            stageUI.analyseLastPan = .zero
            stageUI.analyseIsPinching = false
            stageUI.analyseDidPinch = false
            stageUI.analyseIsDragging = false
        }
        .onChange(of: flowPath) { _ in synchronizeViewerForVisibleRoute() }
        .onChange(of: workflow.video == nil) { _ in reconcilePathAfterStateChange() }
        .onChange(of: workflow.manifest?.sourceID) { id in
            // A successful camera replacement swaps one non-nil manifest for
            // another. Observe identity, not just whether a manifest exists.
            guard let id else { reconcilePathAfterStateChange(); return }
            guard workflow.video?.id == id,
                  JumpFlowRoute.shouldOpenAnalysis(
                    isVisible: isJumpsVisible,
                    isActiveScene: UIApplication.shared.applicationState == .active,
                    from: visibleRoute
                  ) else { return }
            flowPath = [.analyse]
        }
        .onChange(of: workflow.metrics == nil) { missing in
            if missing && visibleRoute == .result { reconcilePathAfterStateChange() }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.movie]) { result in
            switch result {
            case .success(let url):
                workflow.requestFile(url, app: state)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    workflow.reportVideoImportFailure()
                }
            }
        }
        .alert(
            AppText.string("jumps.discard.title", language: language),
            isPresented: $workflow.showDiscardConfirmation
        ) {
            Button(AppText.string("jumps.discard.confirm", language: language), role: .destructive) {
                workflow.confirmDiscard()
                reconcilePathAfterStateChange()
            }
            Button(AppText.string("common.cancel", language: language), role: .cancel) {
                workflow.cancelDiscard()
            }
        } message: {
            Text(AppText.string("jumps.discard.body", language: language))
        }
    }


    // MARK: - Staged value-route navigation (single StateObject above path)

    /// Visible staged route, if any. Nil at the illustrated catalog root.
    var visibleRoute: JumpFlowRoute? { flowPath.last }

    /// Single viewer lifecycle sync for route/scene changes: the editor
    /// viewer attaches only when the Jumps root is appeared, the scene is
    /// active, and Analyse is the visible route. Everywhere else (catalog,
    /// camera, result with its own review player, background) it pauses
    /// without discarding artifacts, so returning to Analyse reactivates
    /// the kept exact frame instead of a suspended player.
    func synchronizeViewerForVisibleRoute() {
        if JumpWorkflowPresentation.shouldActivateViewer(isVisible: isJumpsVisible, isActiveScene: scenePhase == .active, visibleRoute: visibleRoute) {
            workflow.viewerAppeared()
        } else {
            workflow.viewerDisappeared()
        }
    }

    /// Pushes a stage only when it is not already visible. Never duplicates
    /// entries from repeated appearance callbacks.
    func pushRoute(_ route: JumpFlowRoute) {
        if flowPath.last != route { flowPath.append(route) }
    }

    func openAnalysisIfReady() {
        guard flowPath.isEmpty,
              let manifest = workflow.manifest,
              workflow.video?.id == manifest.sourceID,
              workflow.savedMeasurement == nil,
              JumpFlowRoute.shouldOpenAnalysis(
                isVisible: isJumpsVisible,
                isActiveScene: UIApplication.shared.applicationState == .active,
                from: visibleRoute
              ) else { return }
        flowPath = [.analyse]
    }

    /// Trims stages whose content no longer exists (discard, invalidation),
    /// preserving order. Never pushes and never touches workflow data.
    func reconcilePathAfterStateChange() {
        var valid: [JumpFlowRoute] = []
        for route in flowPath {
            switch route {
            case .camera:
                valid.append(route)
            case .analyse:
                if workflow.manifest != nil, workflow.video != nil { valid.append(route) }
            case .result:
                if workflow.metrics != nil || workflow.savedMeasurement != nil { valid.append(route) }
            }
        }
        if valid != flowPath { flowPath = valid }
    }

    func applyPendingTestingSetup() {
        guard let pending = state.pendingTestingSetup else { return }
        state.pendingTestingSetup = nil
        guard requiredProtocolOptions.contains(pending.protocolKey) else {
            state.clearActiveTestingSession()
            return
        }
        workflow.requestProtocol(pending.protocolKey, app: state)
        if pending.protocolKey == .unilateral, let side = pending.side {
            workflow.requestSide(side, app: state)
        } else if pending.protocolKey == .dropJump, let drop = pending.dropHeightCm {
            workflow.applyTestingDropHeightCm(drop, app: state)
        }
        let targetSessionID = pending.id
        let athleteID = state.preferences.selectedAthleteID
        Task {
            await state.refreshActiveTestingContext(sessionID: targetSessionID, athleteID: athleteID)
        }
    }

    @ViewBuilder
    var activeTestingBanner: some View {
        if let context = state.activeTestingContext {
            HStack(spacing: OpenJumpSpacing.sm) {
                Image(systemName: "checklist")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onPrimary)
                    .frame(width: 30, height: 30)
                    .background(theme.primary, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "\(context.session.groupNameSnapshot) · \(AppText.string(context.session.protocolKey.titleKey, language: language))")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(theme.onPrimaryContainer)
                        .lineLimit(1)
                    Text(verbatim: "\(context.participant.athleteName) · \(String(format: AppText.string("testing.banner.attempt", language: language), locale: locale, context.nextAttemptNumber, context.participant.targetAttempts))")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(theme.onPrimaryContainer.opacity(0.85))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button {
                    let sid = context.session.id
                    state.clearActiveTestingSession()
                    flowPath = []
                    if let onClose { onClose() }
                    state.openTestingSessionInTeamID = sid
                } label: {
                    Text(AppText.string("testing.banner.back", language: language))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.primary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 32)
                        .background(theme.surface, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("jumps.testingBanner.back")
            }
            .padding(.horizontal, OpenJumpSpacing.md)
            .padding(.vertical, OpenJumpSpacing.sm)
            .background(theme.primaryContainer.opacity(0.65), in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                    .stroke(theme.primary.opacity(0.35), lineWidth: 1)
            )
            .accessibilityIdentifier("jumps.testingBanner")
        }
    }

    func cancelFlow() {
        workflow.cancelAnalysis()
        if !workflow.showDiscardConfirmation {
            reconcilePathAfterStateChange()
        }
    }

    /// Result Review events: returns to Analyse for precise frame
    /// inspection with no reset, no recalculation, and no data change.
    func reviewEventsFromResult() {
        guard workflow.savedMeasurement == nil else { return }
        stageUI.resultTab = 0
        if let index = flowPath.lastIndex(of: .result) {
            flowPath.remove(at: index)
        }
        if workflow.manifest != nil, workflow.video != nil {
            pushRoute(.analyse)
        } else {
            reconcilePathAfterStateChange()
        }
    }

    /// Saved Another trial reuses the confirmed video lease with a fresh
    /// session, then routes to Analyse. Guard no-ops stay on Result.
    func anotherTrialAndRoute() {
        let before = workflow.savedMeasurement?.id
        workflow.startAnotherTrial(using: state)
        if before != nil, workflow.savedMeasurement == nil {
            flowPath = [.analyse]
        }
    }

    func newVideoAndRoute() {
        workflow.cancelAnalysis()
        if !workflow.showDiscardConfirmation { flowPath = [] }
    }


    /// Value-route dispatcher: each stage renders only its own content in
    /// a local scroll view with a pinned stage action. The single workflow
    /// StateObject is captured from the root, never reinstantiated per route.
    @ViewBuilder
    func stageDestination(for route: JumpFlowRoute) -> some View {
        switch route {
        case .camera: cameraScreen
        case .analyse: analyseScreen
        case .result: resultScreen
        }
    }

}
#endif
