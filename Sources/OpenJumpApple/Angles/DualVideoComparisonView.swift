#if os(iOS)
import AVFoundation
import PhotosUI
import Photos
import SwiftUI
import UniformTypeIdentifiers
import OpenJumpCore

/// Kinovea-style synchronized two-video comparator supporting mixed frame rates,
/// master-track selection, swap, horizontal mirror, opacity/wipe overlay,
/// interactive plumb/grid guides, quick angles, phase normalization, 2-point
/// spatial alignment, OpenJump history loading, saved sessions, and MP4/strip export.
struct DualVideoComparisonView: View {
    @ObservedObject var state: AppState
    let initialManifest: JumpVideoManifest?
    let initialIndex: Int
    let initialAngles: [OpenJumpCore.Angle]
    let language: AppLanguage

    init(
        state: AppState,
        initialManifest: JumpVideoManifest?,
        initialIndex: Int = 0,
        initialAngles: [OpenJumpCore.Angle] = [],
        language: AppLanguage
    ) {
        self.state = state
        self.initialManifest = initialManifest
        self.initialIndex = initialIndex
        self.initialAngles = initialAngles
        self.language = language
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openJumpAccent) private var accent

    private typealias SyncControlMode = DualVideoNavigation.Mode
    private typealias ImportSlot = DualVideoNavigation.Slot

    @State private var serviceA = JumpVideoService()
    @State private var serviceB = JumpVideoService()
    @State private var manifestA: JumpVideoManifest?
    @State private var manifestB: JumpVideoManifest?
    @State private var ownsA = false
    @State private var ownsB = false
    @State private var sourceRefA: DualVideoSavedSource?
    @State private var sourceRefB: DualVideoSavedSource?
    @State private var customLabelA: String?
    @State private var customLabelB: String?
    @State private var displayed = DualVideoFramePair()
    @State private var navigation = DualVideoNavigation()
    @State private var failedSlot: ImportSlot?
    @State private var scrubbing = false

    @State private var layout: DualVideoLayoutMode = .sideBySide
    @State private var overlayBlend: DualVideoOverlayBlend = .opacity
    @State private var didAutoPickLayout = false
    @State private var opacity = 0.5
    @State private var wipeFraction = 0.5
    @State private var viewports = DualVideoViewports()
    @State private var linkedZoom = false
    @State private var timelineZoom = 1.0
    @State private var overlaySelection: ImportSlot = .b
    @State private var syncBackup: DualVideoNavigation?
    @State private var guidedSync = false
    @State private var previousSync: DualVideoNavigation?
    @State private var previewSize = CGSize(width: 360, height: 320)
    @State private var referenceOverlay = AngleReferenceOverlay()
    @State private var plumbDragActive = false
    @State private var cleanView = false

    // Quick angles & 2-point alignment
    @State private var quickAnglesA: [DualVideoQuickAngle] = []
    @State private var quickAnglesB: [DualVideoQuickAngle] = []
    @State private var measuringAngle = false
    @State private var draftAngleSlot: ImportSlot?
    @State private var draftAnglePoints: [AnglePoint] = []
    @State private var aligningTwoPoints = false
    @State private var alignPoints: [CGPoint] = []
    @State private var didSeedInitialAngles = false

    private enum ActiveSheet: String, Identifiable {
        case history, sessions, export
        var id: String { rawValue }
    }

    // Keyframe sequence strip & saved presets
    @State private var keyframeSnapshots: [DualVideoKeyframeSnapshot] = []
    @State private var savedSessions: [DualVideoComparisonPreset] = []
    @State private var activeSheet: ActiveSheet?

    @State private var rate: Double = 1.0
    @State private var playback: DualVideoPlayback?
    @State private var playTask: Task<Void, Never>?
    @State private var playerReady = false
    @State private var loadTask: Task<Void, Never>?
    @State private var importTask: Task<Void, Never>?
    @State private var importID = UUID()
    @State private var busySlot: ImportSlot?
    @State private var importProgress: Double?
    @State private var errorText: String?

    @State private var activeImportSlot: ImportSlot = .a
    @State private var showPhotosPicker = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var showCamera = false

    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    private var presentedA: PresentedJumpFrame? { displayed.a }
    private var presentedB: PresentedJumpFrame? { displayed.b }
    private var hasBoth: Bool { manifestA != nil && manifestB != nil }
    private var isPlaying: Bool { playTask != nil }
    private var canConfirm: Bool {
        playback == nil && !scrubbing && busySlot == nil && failedSlot == nil
            && displayed.isExact(navigation, a: manifestA, b: manifestB)
    }

    private var displayLabelA: String { customLabelA ?? text("angles.dual.videoA") }
    private var displayLabelB: String { customLabelB ?? text("angles.dual.videoB") }

    private var angleComparison: DualVideoAngleComparison? {
        DualVideoAngleComparison.summarize(anglesA: quickAnglesA, anglesB: quickAnglesB)
    }

    private var angleSummaryString: String? {
        guard let cmp = angleComparison else { return nil }
        let a = cmp.degreesA.formatted(.number.precision(.fractionLength(1)).locale(locale))
        let b = cmp.degreesB.formatted(.number.precision(.fractionLength(1)).locale(locale))
        let sign = cmp.deltaDegrees >= 0 ? "+" : "−"
        let d = abs(cmp.deltaDegrees).formatted(.number.precision(.fractionLength(1)).locale(locale))
        return "∠ \(a)°/\(b)° (\(sign)\(d)°)"
    }

    private var relativeLabel: String {
        if !isPlaying && !scrubbing && !canConfirm { return "—" }
        if navigation.isPhaseNormalizedActive, let p = navigation.phaseProgress {
            return "\(Int((p * 100).rounded()))%"
        }
        let prefix = navigation.mode == .adjustB ? "B · " : ""
        return prefix + AngleStopwatch.formatDelta(fromPtsUs: 0, toPtsUs: navigation.relativeTimeUs, locale: locale)
    }

    private var higherFpsSuggestionSlot: ImportSlot? {
        guard hasBoth, navigation.mode == .locked,
              let fpsA = manifestA?.detectedFps, let fpsB = manifestB?.detectedFps else { return nil }
        if navigation.effectiveMasterSlot == .a && fpsB > fpsA + 15 { return .b }
        if navigation.effectiveMasterSlot == .b && fpsA > fpsB + 15 { return .a }
        return nil
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let compact = proxy.size.height < 460 && proxy.size.width >= 540
                let controlsWidth: CGFloat = horizontalSizeClass == .regular ? 980 : .infinity
                ZStack {
                    VStack(spacing: compact ? 5 : 6) {
                        if compact {
                            HStack(spacing: 10) {
                                comparisonCanvas
                                if !cleanView {
                                    ScrollView {
                                        VStack(spacing: 6) {
                                            statusMessage
                                            transport
                                            controlTools
                                        }
                                    }
                                    .frame(width: min(360, max(276, proxy.size.width * 0.4)))
                                }
                            }
                        } else {
                            statusMessage
                            comparisonCanvas
                            if !cleanView {
                                controlTools.frame(maxWidth: controlsWidth)
                            }
                        }
                        if !cleanView {
                            timelines.frame(maxWidth: controlsWidth)
                            if !compact { transport }
                        }
                    }
                    if cleanView {
                        VStack {
                            Spacer()
                            HStack(spacing: 12) {
                                Button { togglePlayback() } label: {
                                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                        .font(.headline)
                                        .foregroundStyle(.black)
                                        .frame(width: 44, height: 44)
                                        .background(Color.mint, in: Circle())
                                }
                                .buttonStyle(.plain)
                                Text(verbatim: relativeLabel)
                                    .font(.caption.bold().monospacedDigit())
                                    .foregroundStyle(.white)
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) { cleanView = false }
                                } label: {
                                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                                        .font(.subheadline.bold())
                                        .foregroundStyle(.white)
                                        .frame(width: 36, height: 36)
                                        .background(Color.white.opacity(0.16), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(text("angles.dual.exitCleanView"))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.black.opacity(0.75), in: Capsule())
                            .padding(.bottom, 12)
                        }
                    }
                }
            }
            .padding(.horizontal, horizontalSizeClass == .regular ? 18 : 8)
            .padding(.bottom, horizontalSizeClass == .regular ? 12 : 6)
            .foregroundStyle(.white)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(text("angles.dual.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(cleanView ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.close")) {
                        stopPlayback()
                        dismiss()
                    }
                    .foregroundStyle(.white)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    // Speed menu directly in toolbar (reclaims topStatusBar height)
                    Menu {
                        ForEach(DualVideoNavigation.rates, id: \.self) { speed in
                            Button(speedLabel(speed)) {
                                rate = speed
                                playback?.changeRate(speed)
                            }
                        }
                    } label: {
                        Text(speedLabel(rate))
                            .font(.caption.bold().monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.14), in: Capsule())
                    }

                    // Reference guides & tools menu
                    Menu {
                        Toggle(text("angles.overlay.plumbVertical"), isOn: $referenceOverlay.showPlumbVertical)
                        Toggle(text("angles.overlay.plumbHorizontal"), isOn: $referenceOverlay.showPlumbHorizontal)
                        Toggle(text("angles.overlay.grid"), isOn: $referenceOverlay.showGrid)
                        if referenceOverlay.hasPlumb {
                            Button(text("angles.overlay.resetCenter")) { referenceOverlay.resetPlumbCenter() }
                        }
                        if hasBoth {
                            Divider()
                            Button { swapSlots() } label: {
                                Label(text("angles.dual.swap"), systemImage: "arrow.left.arrow.right")
                            }
                            if layout == .overlay {
                                Button { startTwoPointAlignment() } label: {
                                    Label(text("angles.dual.alignTwoPoints"), systemImage: "scope")
                                }
                            }
                        }
                        Divider()
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { cleanView = true }
                        } label: {
                            Label(text("angles.dual.cleanView"), systemImage: "arrow.up.left.and.arrow.down.right")
                        }
                        Divider()
                        Button {
                            savedSessions = DualVideoSessionStore.loadAll()
                            activeSheet = .sessions
                        } label: {
                            Label(text("angles.dual.sessions"), systemImage: "bookmark")
                        }
                        if sourceRefA != nil || sourceRefB != nil {
                            Button { saveCurrentSession() } label: {
                                Label(text("angles.dual.saveSession"), systemImage: "bookmark.fill")
                            }
                        }
                    } label: {
                        Image(systemName: referenceOverlay.isActive ? "grid.circle.fill" : "slider.horizontal.3")
                            .foregroundStyle(referenceOverlay.isActive ? .mint : .white)
                    }
                    .accessibilityLabel(text("angles.overlay.title"))

                    Button {
                        activeSheet = .export
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(.white)
                    }
                    .disabled(!canConfirm)
                    .accessibilityLabel(text("share.button"))
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if manifestA == nil, let initialManifest {
                manifestA = initialManifest
                ownsA = false
                navigation.setTimes(initialManifest.frames.map(\.ptsUs), for: .a, startingAt: initialIndex)
                if !didSeedInitialAngles, !initialAngles.isEmpty {
                    didSeedInitialAngles = true
                    quickAnglesA = initialAngles.map { angle in
                        DualVideoQuickAngle(
                            slot: .a,
                            frameIndex: initialIndex,
                            a: angle.markers.a,
                            b: angle.markers.b,
                            c: angle.markers.c,
                            colorArgb: angle.colorArgb,
                            label: angle.name
                        )
                    }
                }
                requestExact()
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active { pauseAndResolve() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            let a = serviceA, b = serviceB
            Task {
                await a.releaseFrameCache()
                await b.releaseFrameCache()
            }
        }
        .onDisappear {
            stopPlayback()
            guard !showCamera, !showPhotosPicker, !showFileImporter,
                  activeSheet == nil else { return }
            cancelImport()
            cancelLoad()
            displayed = DualVideoFramePair()
            keyframeSnapshots = []
            if ownsA { manifestA?.video.dispose() }
            if ownsB { manifestB?.video.dispose() }
            manifestA = nil
            manifestB = nil
        }
        .overlay {
            if busySlot != nil {
                VideoImportOverlay(
                    title: text("jumps.import.busy"),
                    progress: importProgress,
                    language: language,
                    onCancel: {
                        cancelImport()
                        requestExact()
                    }
                )
            }
        }
        .photosPicker(
            isPresented: $showPhotosPicker,
            selection: $selectedPhoto,
            matching: .videos,
            preferredItemEncoding: .current,
            photoLibrary: .shared()
        )
        .onChange(of: selectedPhoto) { item in
            guard let item else { return }
            selectedPhoto = nil
            let slot = activeImportSlot
            startImportTask(slot: slot, sourceRef: nil, label: nil) { id in
                try await JumpVideoImporter.importPhotos(item) { value in
                    Task { @MainActor in
                        guard busySlot == slot, importID == id else { return }
                        importProgress = min(max(value, 0), 1)
                    }
                }
            }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.movie]) { result in
            if case .success(let url) = result {
                let slot = activeImportSlot
                startImportTask(slot: slot, sourceRef: nil, label: nil) { _ in
                    try await JumpVideoImporter.importFile(url)
                }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            let slot = activeImportSlot
            VideoCameraRecorderSheet(
                title: slot == .a ? text("angles.dual.videoA") : text("angles.dual.videoB"),
                preferredFps: state.preferences.jumpCameraFps,
                language: language
            ) { imported in
                await importVideo(slot: slot, id: beginImport(slot), sourceRef: nil, label: nil) { imported }
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .history:
                DualVideoHistoryPickerSheet(
                    state: state,
                    language: language,
                    locale: locale
                ) { item in
                    let slot = activeImportSlot
                    let label = item.metricText.isEmpty ? item.title : "\(item.title) · \(item.metricText)"
                    startImportTask(slot: slot, sourceRef: item.source, label: label) { _ in
                        try await JumpVideoImporter.importFile(item.url)
                    }
                }
            case .sessions:
                savedSessionsSheet
            case .export:
                DualVideoExportSheet(
                    urlA: manifestA?.video.url,
                    timesA: manifestA?.frames.map(\.ptsUs) ?? [],
                    urlB: manifestB?.video.url,
                    timesB: manifestB?.frames.map(\.ptsUs) ?? [],
                    imageA: displayed.a?.image,
                    imageB: displayed.b?.image,
                    navigation: navigation,
                    canvasSize: previewSize,
                    baseOptions: DualVideoRenderOptions(
                        layout: layout,
                        overlayBlend: overlayBlend,
                        opacity: opacity,
                        wipeFraction: wipeFraction,
                        viewportA: viewports[.a],
                        viewportB: viewports[.b],
                        referenceOverlay: referenceOverlay.isActive ? referenceOverlay : nil,
                        anglesA: quickAnglesA,
                        anglesB: quickAnglesB,
                        labelA: displayLabelA,
                        labelB: displayLabelB,
                        showHud: true,
                        phaseNormalized: navigation.isPhaseNormalizedActive,
                        angleSummary: angleSummaryString,
                        locale: locale
                    ),
                    snapshots: $keyframeSnapshots,
                    language: language,
                    locale: locale,
                    onAddCurrentSnapshot: { captureKeyframeSnapshot() },
                    onPrepareExport: {
                        await serviceA.releaseFrameCache()
                        await serviceB.releaseFrameCache()
                    }
                )
            }
        }
    }

    // MARK: - Subviews

    @ViewBuilder
    private var statusMessage: some View {
        if let failedSlot {
            HStack {
                Text(text(failedSlot == .a ? "angles.dual.videoA" : "angles.dual.videoB") + " · " + text("jumps.error.frame"))
                Button(text("common.retry")) { requestExact() }.buttonStyle(.bordered)
            }
            .font(.footnote)
            .foregroundStyle(.orange)
        } else if let errorText {
            Text(verbatim: errorText)
                .font(.footnote)
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if aligningTwoPoints {
            HStack {
                Text(text(alignPromptKey))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.mint)
                Spacer()
                Button(text("common.cancel")) {
                    aligningTwoPoints = false
                    alignPoints = []
                }
                .font(.caption.bold())
            }
        } else if measuringAngle {
            HStack {
                Text(text("angles.dual.anglePrompt") + " (\(draftAnglePoints.count)/3)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.mint)
                Spacer()
                if !quickAnglesA.isEmpty || !quickAnglesB.isEmpty {
                    Button(text("angles.dual.clearAngles")) {
                        quickAnglesA = []
                        quickAnglesB = []
                        draftAnglePoints = []
                        draftAngleSlot = nil
                    }
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
                Button(text("common.close")) {
                    measuringAngle = false
                    draftAnglePoints = []
                    draftAngleSlot = nil
                }
                .font(.caption.bold())
            }
        }
    }

    private var alignPromptKey: String {
        switch alignPoints.count {
        case 0: return "angles.dual.alignStepA1"
        case 1: return "angles.dual.alignStepA2"
        case 2: return "angles.dual.alignStepB1"
        default: return "angles.dual.alignStepB2"
        }
    }

    private var comparisonCanvas: some View {
        viewerArea
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .bottom) {
                VStack(spacing: 4) {
                    if let summary = angleSummaryString {
                        Text(verbatim: summary)
                            .font(.caption2.bold().monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.75), in: Capsule())
                    }
                    if navigation.isPhaseNormalizedActive {
                        Text(text("angles.dual.phaseNormalizedBadge"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.yellow)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.75), in: Capsule())
                    }
                    if navigation.secondaryLimit != .inside {
                        let follower = navigation.effectiveMasterSlot == .b ? "A" : "B"
                        Text("\(follower) · " + text(navigation.secondaryLimit == .before ? "videoExport.start" : "angles.dual.endOfClip"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.75), in: Capsule())
                    }
                }
                .padding(6)
                .allowsHitTesting(false)
            }
            .overlay {
                if (isPlaying && !playerReady) || (!isPlaying && !scrubbing && loadTask != nil && !canConfirm) {
                    ProgressView()
                        .tint(.white)
                        .padding(12)
                        .background(.black.opacity(0.65), in: Circle())
                        .accessibilityLabel(text(isPlaying ? "jumps.playback.preparing" : "jumps.playback.settling"))
                        .allowsHitTesting(false)
                }
            }
    }

    private func speedLabel(_ speed: Double) -> String {
        speed.formatted(.number.precision(.fractionLength(0...2)).locale(locale)) + "×"
    }

    private var overlayTarget: ImportSlot {
        if manifestA == nil { return .b }
        if manifestB == nil { return .a }
        return overlaySelection
    }

    private func gestureLayer(for slot: ImportSlot) -> some View {
        DualVideoGestures(
            viewport: Binding(get: { viewports[slot] }, set: { viewports[slot] = $0 }),
            allowsAlignment: layout == .overlay && hasBoth,
            label: slot == .a ? "A" : "B",
            resetLabel: text("angles.zoomReset"),
            interactive: !measuringAngle && !aligningTwoPoints && !plumbDragActive,
            onViewportChanged: { updated in
                if linkedZoom && layout != .overlay && hasBoth {
                    let other: ImportSlot = slot == .a ? .b : .a
                    var copy = viewports[other]
                    copy.copyZoomAndPan(from: updated)
                    viewports[other] = copy
                }
            }
        )
        .id(slot)
    }

    private func scaledVideo(_ slot: ImportSlot, frame: PresentedJumpFrame) -> some View {
        GeometryReader { proxy in
            let viewport = viewports[slot]
            videoMediaLayer(slot: slot, presented: frame)
                .scaleEffect(x: viewport.mirrored ? -1 : 1, y: 1)
                .scaleEffect(viewport.zoom)
                .offset(viewport.offset(in: proxy.size))
        }
    }

    private func videoPane(_ slot: ImportSlot) -> some View {
        let presented = slot == .a ? presentedA : presentedB
        let manifest = slot == .a ? manifestA : manifestB
        let angles = slot == .a ? quickAnglesA : quickAnglesB
        return ZStack {
            Color.white.opacity(0.06)
            if let presented {
                scaledVideo(slot, frame: presented)
                quickAnglesCanvas(slot: slot, image: presented.image, angles: angles)
            } else if manifest == nil {
                emptyLoadButton(slot: slot)
            }
        }
        .overlay {
            if presented != nil && !cleanView {
                gestureLayer(for: slot)
            }
        }
        .overlay {
            if referenceOverlay.isActive && layout != .overlay {
                plumbOverlay(in: slot)
            }
        }
        .overlay {
            if measuringAngle, let presented {
                angleTapSurface(slot: slot, image: presented.image)
            }
        }
        .overlay(alignment: .topLeading) {
            if !cleanView {
                paneBadgeMenu(slot: slot, manifest: manifest)
            }
        }
        .clipped()
    }

    private var viewerArea: some View {
        GeometryReader { proxy in
            Group {
                switch layout {
                case .overlay:
                    ZStack {
                        Color.white.opacity(0.06)
                        if let presentedA { scaledVideo(.a, frame: presentedA) }
                        if let presentedB {
                            GeometryReader { inner in
                                scaledVideo(.b, frame: presentedB)
                                    .opacity(overlayBlend == .opacity && presentedA != nil ? opacity : 1)
                                    .mask(alignment: .topLeading) {
                                        switch overlayBlend {
                                        case .opacity:
                                            Rectangle()
                                        case .wipeVertical:
                                            Rectangle().frame(width: inner.size.width * wipeFraction)
                                        case .wipeHorizontal:
                                            Rectangle().frame(height: inner.size.height * wipeFraction)
                                        }
                                    }
                            }
                        }
                        if presentedA == nil && presentedB == nil {
                            emptyLoadButton(slot: .a)
                        }
                    }
                    .overlay {
                        if let presentedA, !quickAnglesA.isEmpty {
                            quickAnglesCanvas(slot: .a, image: presentedA.image, angles: quickAnglesA)
                        }
                        if let presentedB, !quickAnglesB.isEmpty {
                            quickAnglesCanvas(slot: .b, image: presentedB.image, angles: quickAnglesB)
                        }
                    }
                    .overlay {
                        if !cleanView && (presentedA != nil || presentedB != nil) {
                            gestureLayer(for: overlayTarget)
                        }
                    }
                    .overlay {
                        if hasBoth && overlayBlend != .opacity && !measuringAngle && !aligningTwoPoints {
                            wipeHandleOverlay
                        }
                    }
                    .overlay {
                        if referenceOverlay.isActive {
                            plumbOverlay(in: nil)
                        }
                    }
                    .overlay {
                        if aligningTwoPoints {
                            twoPointAlignOverlay
                        } else if measuringAngle {
                            let target = overlayTarget
                            if let img = (target == .a ? presentedA : presentedB)?.image {
                                angleTapSurface(slot: target, image: img)
                            }
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        if !cleanView {
                            VStack(alignment: .leading, spacing: 2) {
                                paneBadgeMenu(slot: .a, manifest: manifestA)
                                paneBadgeMenu(slot: .b, manifest: manifestB)
                            }
                        }
                    }
                    .clipped()

                case .topBottom:
                    VStack(spacing: 2) {
                        videoPane(.a)
                        videoPane(.b)
                    }

                case .sideBySide:
                    HStack(spacing: 2) {
                        videoPane(.a)
                        videoPane(.b)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .onAppear { previewSize = proxy.size }
            .onChange(of: proxy.size) { size in
                if scrubbing { requestExact() }
                previewSize = size
            }
        }
    }

    private func videoMediaLayer(slot: ImportSlot, presented: PresentedJumpFrame) -> some View {
        GeometryReader { proxy in
            let geometry = (try? VideoPresentationGeometry(
                width: presented.image.width,
                height: presented.image.height
            )) ?? (try! VideoPresentationGeometry(width: 1, height: 1))
            let transform = AngleViewportTransform(
                geometry: geometry,
                canvasWidth: Double(proxy.size.width),
                canvasHeight: Double(proxy.size.height),
                zoom: 1, panX: 0, panY: 0
            )
            let rect = transform.displayedRect
            let cgRect = CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
            ZStack {
                if playerReady, let player = slot == .a ? playback?.a : playback?.b {
                    NativePlayerLayer(player: player, backgroundColor: .clear)
                        .frame(width: cgRect.width, height: cgRect.height)
                        .position(x: cgRect.midX, y: cgRect.midY)
                        .allowsHitTesting(false)
                } else {
                    Image(uiImage: UIImage(cgImage: presented.image))
                        .resizable()
                        .frame(width: cgRect.width, height: cgRect.height)
                        .position(x: cgRect.midX, y: cgRect.midY)
                }
            }
        }
    }

    // MARK: - Interactive Overlays (Plumb, Wipe, Quick Angles, 2-Point Align)

    private func plumbOverlay(in slot: ImportSlot?) -> some View {
        let spaceName = "plumbSpace-\(slot == .a ? "a" : (slot == .b ? "b" : "all"))"
        return GeometryReader { proxy in
            let rect = CGRect(origin: .zero, size: proxy.size)
            ZStack {
                Canvas { context, _ in
                    AngleReferenceOverlayDrawing.draw(
                        context: context,
                        displayedRect: rect,
                        overlay: referenceOverlay,
                        accent: accent
                    )
                }
                .allowsHitTesting(false)

                if referenceOverlay.hasPlumb && !measuringAngle && !aligningTwoPoints && !cleanView {
                    if let handle = AngleReferenceOverlayDrawing.plumbHandleCanvasPoint(
                        displayedRect: rect, overlay: referenceOverlay
                    ) {
                        Circle()
                            .fill(Color.clear)
                            .frame(width: 56, height: 56)
                            .contentShape(Circle())
                            .position(handle)
                            .gesture(
                                DragGesture(minimumDistance: 1, coordinateSpace: .named(spaceName))
                                    .onChanged { value in
                                        plumbDragActive = true
                                        let nx = Double(value.location.x / max(1, rect.width))
                                        let ny = Double(value.location.y / max(1, rect.height))
                                        referenceOverlay.setPlumb(normalizedX: nx, normalizedY: ny)
                                    }
                                    .onEnded { _ in plumbDragActive = false }
                            )
                    }
                    if referenceOverlay.showPlumbVertical {
                        let x = rect.minX + rect.width * referenceOverlay.plumbNormalizedX
                        Rectangle()
                            .fill(Color.clear)
                            .frame(width: 28, height: rect.height)
                            .contentShape(Rectangle())
                            .position(x: x, y: rect.midY)
                            .gesture(
                                DragGesture(minimumDistance: 1, coordinateSpace: .named(spaceName))
                                    .onChanged { value in
                                        plumbDragActive = true
                                        let nx = Double(value.location.x / max(1, rect.width))
                                        referenceOverlay.setPlumb(normalizedX: nx, normalizedY: referenceOverlay.plumbNormalizedY)
                                    }
                                    .onEnded { _ in plumbDragActive = false }
                            )
                    }
                    if referenceOverlay.showPlumbHorizontal {
                        let y = rect.minY + rect.height * referenceOverlay.plumbNormalizedY
                        Rectangle()
                            .fill(Color.clear)
                            .frame(width: rect.width, height: 28)
                            .contentShape(Rectangle())
                            .position(x: rect.midX, y: y)
                            .gesture(
                                DragGesture(minimumDistance: 1, coordinateSpace: .named(spaceName))
                                    .onChanged { value in
                                        plumbDragActive = true
                                        let ny = Double(value.location.y / max(1, rect.height))
                                        referenceOverlay.setPlumb(normalizedX: referenceOverlay.plumbNormalizedX, normalizedY: ny)
                                    }
                                    .onEnded { _ in plumbDragActive = false }
                            )
                    }
                }
            }
            .coordinateSpace(name: spaceName)
        }
    }

    private var wipeHandleOverlay: some View {
        GeometryReader { proxy in
            let vertical = overlayBlend == .wipeVertical
            let pos = vertical ? proxy.size.width * wipeFraction : proxy.size.height * wipeFraction
            ZStack {
                if vertical {
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 2, height: proxy.size.height)
                        .position(x: pos, y: proxy.size.height / 2)
                        .allowsHitTesting(false)
                    Circle()
                        .fill(.black.opacity(0.75))
                        .overlay(Circle().stroke(Color.white, lineWidth: 2))
                        .overlay(Image(systemName: "arrow.left.and.right").font(.caption2.bold()).foregroundStyle(.white))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .position(x: pos, y: proxy.size.height / 2)
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named("wipeSpace"))
                                .onChanged { value in
                                    let frac = value.location.x / max(1, proxy.size.width)
                                    wipeFraction = min(0.95, max(0.05, Double(frac)))
                                }
                        )
                } else {
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: proxy.size.width, height: 2)
                        .position(x: proxy.size.width / 2, y: pos)
                        .allowsHitTesting(false)
                    Circle()
                        .fill(.black.opacity(0.75))
                        .overlay(Circle().stroke(Color.white, lineWidth: 2))
                        .overlay(Image(systemName: "arrow.up.and.down").font(.caption2.bold()).foregroundStyle(.white))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .position(x: proxy.size.width / 2, y: pos)
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named("wipeSpace"))
                                .onChanged { value in
                                    let frac = value.location.y / max(1, proxy.size.height)
                                    wipeFraction = min(0.95, max(0.05, Double(frac)))
                                }
                        )
                }
            }
            .coordinateSpace(name: "wipeSpace")
        }
    }

    private func screenPoint(
        for imagePoint: AnglePoint,
        slot: ImportSlot,
        image: CGImage,
        paneSize: CGSize
    ) -> CGPoint {
        let geometry = (try? VideoPresentationGeometry(width: image.width, height: image.height))
            ?? (try! VideoPresentationGeometry(width: 1, height: 1))
        let transform = AngleViewportTransform(
            geometry: geometry,
            canvasWidth: Double(paneSize.width),
            canvasHeight: Double(paneSize.height),
            zoom: 1, panX: 0, panY: 0
        )
        let r = transform.displayedRect
        let base = AngleImageCoordinateMap.canvasPoint(
            imagePoint,
            sourceWidth: Double(image.width),
            sourceHeight: Double(image.height),
            originX: r.x, originY: r.y, drawnWidth: r.width, drawnHeight: r.height
        )
        let vp = viewports[slot]
        let pan = vp.offset(in: paneSize)
        let cx = paneSize.width / 2
        let cy = paneSize.height / 2
        let dx = (CGFloat(base.x) - cx) * (vp.mirrored ? -1 : 1) * vp.zoom
        let dy = (CGFloat(base.y) - cy) * vp.zoom
        return CGPoint(x: cx + dx + pan.width, y: cy + dy + pan.height)
    }

    private func imagePoint(
        for screen: CGPoint,
        slot: ImportSlot,
        image: CGImage,
        paneSize: CGSize
    ) -> AnglePoint {
        let vp = viewports[slot]
        let pan = vp.offset(in: paneSize)
        let cx = paneSize.width / 2
        let cy = paneSize.height / 2
        let ux = ((screen.x - pan.width - cx) / max(0.01, vp.zoom)) * (vp.mirrored ? -1 : 1) + cx
        let uy = ((screen.y - pan.height - cy) / max(0.01, vp.zoom)) + cy
        let geometry = (try? VideoPresentationGeometry(width: image.width, height: image.height))
            ?? (try! VideoPresentationGeometry(width: 1, height: 1))
        let transform = AngleViewportTransform(
            geometry: geometry,
            canvasWidth: Double(paneSize.width),
            canvasHeight: Double(paneSize.height),
            zoom: 1, panX: 0, panY: 0
        )
        let r = transform.displayedRect
        let ix = (Double(ux) - r.x) / max(1, r.width) * Double(image.width)
        let iy = (Double(uy) - r.y) / max(1, r.height) * Double(image.height)
        return AnglePoint(
            x: min(Double(image.width), max(0, ix)),
            y: min(Double(image.height), max(0, iy))
        )
    }

    private func quickAnglesCanvas(slot: ImportSlot, image: CGImage, angles: [DualVideoQuickAngle]) -> some View {
        GeometryReader { proxy in
            let color: Color = slot == .a ? .mint : .cyan
            Canvas { context, _ in
                for item in angles {
                    let pa = screenPoint(for: item.a, slot: slot, image: image, paneSize: proxy.size)
                    let pb = screenPoint(for: item.b, slot: slot, image: image, paneSize: proxy.size)
                    let pc = screenPoint(for: item.c, slot: slot, image: image, paneSize: proxy.size)
                    var path = Path()
                    path.move(to: pa); path.addLine(to: pb); path.addLine(to: pc)
                    context.stroke(path, with: .color(.black.opacity(0.6)), lineWidth: 4.5)
                    context.stroke(path, with: .color(color), lineWidth: 2.5)
                    for pt in [pa, pb, pc] {
                        let dot = CGRect(x: pt.x - 5, y: pt.y - 5, width: 10, height: 10)
                        context.fill(Path(ellipseIn: dot), with: .color(color))
                        context.stroke(Path(ellipseIn: dot), with: .color(.white), lineWidth: 1.5)
                    }
                    if let deg = item.degrees {
                        let label = Text(verbatim: deg.formatted(.number.precision(.fractionLength(1)).locale(locale)) + "°")
                            .font(.caption2.bold().monospacedDigit())
                            .foregroundColor(.white)
                        let pillW: CGFloat = 46
                        let pillH: CGFloat = 20
                        let px = min(max(4, pb.x + 8), max(4, proxy.size.width - pillW - 4))
                        let py = min(max(4, pb.y - 24), max(4, proxy.size.height - pillH - 4))
                        let pill = CGRect(x: px, y: py, width: pillW, height: pillH)
                        context.fill(Path(roundedRect: pill, cornerRadius: 5), with: .color(.black.opacity(0.75)))
                        context.draw(label, at: CGPoint(x: pill.midX, y: pill.midY))
                    }
                }
                if draftAngleSlot == slot && !draftAnglePoints.isEmpty {
                    let pts = draftAnglePoints.map { screenPoint(for: $0, slot: slot, image: image, paneSize: proxy.size) }
                    if pts.count >= 2 {
                        var line = Path()
                        line.move(to: pts[0]); line.addLine(to: pts[1])
                        context.stroke(line, with: .color(.yellow), lineWidth: 2.5)
                    }
                    for pt in pts {
                        let dot = CGRect(x: pt.x - 6, y: pt.y - 6, width: 12, height: 12)
                        context.fill(Path(ellipseIn: dot), with: .color(.yellow))
                        context.stroke(Path(ellipseIn: dot), with: .color(.black), lineWidth: 1.5)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }

    private func angleTapSurface(slot: ImportSlot, image: CGImage) -> some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture()
                        .onEnded { value in
                            if draftAngleSlot != slot {
                                draftAngleSlot = slot
                                draftAnglePoints = []
                            }
                            let pt = imagePoint(for: value.location, slot: slot, image: image, paneSize: proxy.size)
                            draftAnglePoints.append(pt)
                            if draftAnglePoints.count == 3 {
                                let colorArgb = slot == .a
                                    ? Int32(bitPattern: 0xFF2DD4BF)
                                    : Int32(bitPattern: 0xFF22D3EE)
                                let newAngle = DualVideoQuickAngle(
                                    slot: slot,
                                    frameIndex: slot == .a ? navigation.indexA : navigation.indexB,
                                    a: draftAnglePoints[0],
                                    b: draftAnglePoints[1],
                                    c: draftAnglePoints[2],
                                    colorArgb: colorArgb
                                )
                                if newAngle.degrees != nil {
                                    if slot == .a { quickAnglesA.append(newAngle) } else { quickAnglesB.append(newAngle) }
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                                draftAnglePoints = []
                                draftAngleSlot = nil
                            }
                        }
                )
        }
    }

    private var twoPointAlignOverlay: some View {
        GeometryReader { proxy in
            ZStack {
                Canvas { context, _ in
                    for (i, pt) in alignPoints.enumerated() {
                        let color: Color = i < 2 ? .mint : .cyan
                        let dot = CGRect(x: pt.x - 8, y: pt.y - 8, width: 16, height: 16)
                        context.fill(Path(ellipseIn: dot), with: .color(color.opacity(0.85)))
                        context.stroke(Path(ellipseIn: dot), with: .color(.white), lineWidth: 2)
                        let tag = i < 2 ? "A\(i + 1)" : "B\(i - 1)"
                        context.draw(Text(verbatim: tag).font(.system(size: 10, weight: .bold)).foregroundColor(.black), at: pt)
                    }
                }
                .allowsHitTesting(false)

                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        SpatialTapGesture()
                            .onEnded { value in
                                alignPoints.append(value.location)
                                if alignPoints.count == 4 {
                                    let ok = viewports.alignByTwoPoints(
                                        a1: alignPoints[0], a2: alignPoints[1],
                                        b1: alignPoints[2], b2: alignPoints[3],
                                        in: proxy.size
                                    )
                                    aligningTwoPoints = false
                                    alignPoints = []
                                    if ok {
                                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                                    }
                                }
                            }
                    )
            }
        }
    }

    private func emptyLoadButton(slot: ImportSlot) -> some View {
        Menu {
            slotImportMenuItems(slot: slot)
        } label: {
            VStack(spacing: 8) {
                Image(systemName: "film.stack").font(.title2)
                Text(text(slot == .a ? "angles.dual.loadA" : "angles.dual.loadB"))
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.white.opacity(0.85))
            .padding()
        }
    }

    @ViewBuilder
    private func slotImportMenuItems(slot: ImportSlot) -> some View {
        Button {
            pauseAndResolve()
            activeImportSlot = slot
            activeSheet = .history
        } label: {
            Label(text("angles.dual.fromHistory"), systemImage: "clock.arrow.circlepath")
        }
        Button {
            pauseAndResolve()
            activeImportSlot = slot
            showCamera = true
        } label: {
            Label(text("jumps.camera.open"), systemImage: "video.fill")
        }
        Button {
            pauseAndResolve()
            activeImportSlot = slot
            showPhotosPicker = true
        } label: {
            Label(text("jumps.import.photos"), systemImage: "photo.on.rectangle")
        }
        Button {
            pauseAndResolve()
            activeImportSlot = slot
            showFileImporter = true
        } label: {
            Label(text("jumps.import.files"), systemImage: "folder")
        }
        if AppResources.rawURL(named: "demo_cmj_sample", extension: "mp4") != nil {
            Divider()
            Button {
                guard let url = AppResources.rawURL(named: "demo_cmj_sample", extension: "mp4") else { return }
                startImportTask(slot: slot, sourceRef: .demo, label: text("angles.demo")) { _ in
                    try await JumpVideoImporter.importFile(url)
                }
            } label: {
                Label(text("angles.demo"), systemImage: "play.circle")
            }
        }
    }

    private func paneBadgeMenu(slot: ImportSlot, manifest: JumpVideoManifest?) -> some View {
        let label = slot == .a ? "A" : "B"
        let shown = slot == .a ? displayed.a : displayed.b
        let anchor = slot == .a ? navigation.syncIndexA : navigation.syncIndexB
        let isMaster = hasBoth && navigation.mode == .locked && navigation.effectiveMasterSlot == slot
        let color: Color = slot == .a ? .mint : .cyan
        return Menu {
            slotImportMenuItems(slot: slot)
            if manifest != nil {
                Divider()
                Button {
                    viewports[slot].toggleMirror()
                } label: {
                    Label(
                        text("angles.dual.flipHorizontal"),
                        systemImage: viewports[slot].mirrored ? "checkmark.circle.fill" : "arrow.left.and.right.righttriangle.left.righttriangle.right"
                    )
                }
                if hasBoth {
                    Button {
                        navigation.setMaster(slot)
                        requestExact()
                    } label: {
                        Label(
                            text("angles.dual.masterTrack") + " (\(label))",
                            systemImage: isMaster ? "checkmark.circle.fill" : "star"
                        )
                    }
                    Button { swapSlots() } label: {
                        Label(text("angles.dual.swap"), systemImage: "arrow.left.arrow.right")
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                if isMaster {
                    Circle().fill(color).frame(width: 6, height: 6)
                }
                if let manifest {
                    if playback != nil || scrubbing || shown?.isPreview == true {
                        Text(verbatim: label)
                        Image(systemName: "play.rectangle")
                    } else if let shown, shown.sourceID == manifest.sourceID {
                        Text(verbatim: "\(label) · #\(shown.index + 1)")
                        if shown.index == anchor {
                            Image(systemName: "flag.fill").foregroundStyle(.orange)
                        }
                    } else {
                        Text(verbatim: label)
                    }
                    if let fps = manifest.detectedFps {
                        Text(verbatim: "· \(fps) fps").foregroundStyle(.white.opacity(0.8))
                    }
                    if viewports[slot].mirrored {
                        Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.yellow)
                    }
                } else {
                    Text(text(slot == .a ? "angles.dual.videoA" : "angles.dual.videoB"))
                }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).opacity(0.75)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .font(.caption2.bold().monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.68), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.45), lineWidth: 1))
            .padding(6)
        }
        .disabled(busySlot != nil || syncBackup != nil)
        .accessibilityIdentifier(slot == .a ? "angles.dual.slotA" : "angles.dual.slotB")
    }

    // MARK: - Controls

    private var controlTools: some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                layoutButton(.sideBySide, symbol: "rectangle.split.2x1", labelKey: "angles.dual.layoutSideBySide")
                layoutButton(.topBottom, symbol: "rectangle.split.1x2", labelKey: "angles.dual.layoutTopBottom")
                layoutButton(.overlay, symbol: "square.stack.3d.up", labelKey: "angles.overlay")

                if layout != .overlay && hasBoth {
                    Button { linkedZoom.toggle() } label: {
                        Image(systemName: linkedZoom ? "link.circle.fill" : "link.circle")
                            .font(.caption.bold())
                            .foregroundStyle(linkedZoom ? .black : .white)
                            .frame(width: 34, height: 34)
                            .background(linkedZoom ? Color.mint : Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(text("angles.dual.linkZoom"))
                }

                if timelineZoom > 1 {
                    Button { timelineZoom = 1 } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "arrow.counterclockwise")
                            Text(verbatim: speedLabel(timelineZoom))
                        }
                        .font(.caption2.bold().monospacedDigit())
                        .padding(.horizontal, 6)
                        .frame(minHeight: 34)
                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(text("angles.zoomReset"))
                }

                Spacer(minLength: 2)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(verbatim: relativeLabel)
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(navigation.isPhaseNormalizedActive ? .yellow : .mint)
                    if hasBoth {
                        let offset = AngleStopwatch.formatDelta(fromPtsUs: 0, toPtsUs: navigation.offsetUs, locale: locale)
                        if let res = navigation.residualOffsetUs, abs(res) >= 500 {
                            let ms = (Double(abs(res)) / 1000.0).formatted(.number.precision(.fractionLength(0...1)).locale(locale))
                            Text(verbatim: "B−A \(offset) · ±\(ms) ms")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.8))
                                .accessibilityLabel("B − A \(offset), " + String(format: text("angles.dual.residualError"), ms))
                        } else {
                            Text(verbatim: "B − A  " + offset)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }

            if let suggest = higherFpsSuggestionSlot,
               let fps = (suggest == .a ? manifestA : manifestB)?.detectedFps {
                Button {
                    navigation.setMaster(suggest)
                    requestExact()
                } label: {
                    Label(
                        String(format: text("angles.dual.masterHigherFps"), suggest == .a ? "A" : "B", fps),
                        systemImage: "sparkles"
                    )
                    .font(.caption2.bold())
                    .foregroundStyle(.cyan)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.cyan.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if layout == .overlay && hasBoth {
                HStack(spacing: 6) {
                    Picker(text("angles.dual.zoomTarget"), selection: $overlaySelection) {
                        Text("A").tag(ImportSlot.a)
                        Text("B").tag(ImportSlot.b)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 72)
                    .accessibilityIdentifier("angles.dual.zoomTarget")

                    Menu {
                        Button(text("angles.dual.overlayOpacity")) { overlayBlend = .opacity }
                        Button(text("angles.dual.wipeVertical")) { overlayBlend = .wipeVertical }
                        Button(text("angles.dual.wipeHorizontal")) { overlayBlend = .wipeHorizontal }
                    } label: {
                        Image(systemName: overlayBlend == .opacity ? "circle.lefthalf.filled" : (overlayBlend == .wipeVertical ? "rectangle.split.2x1.fill" : "rectangle.split.1x2.fill"))
                            .font(.subheadline)
                            .foregroundStyle(.mint)
                            .frame(width: 32, height: 32)
                            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    }

                    if overlayBlend == .opacity {
                        Slider(value: $opacity, in: 0...1)
                            .tint(.mint)
                            .accessibilityLabel(text("angles.overlay"))
                    } else {
                        Slider(value: $wipeFraction, in: 0.05...0.95)
                            .tint(.mint)
                            .accessibilityLabel(text("angles.dual.overlayWipe"))
                    }
                }
            }

            if let durA = navigation.phaseDurationAUs, let durB = navigation.phaseDurationBUs {
                HStack(spacing: 8) {
                    let sA = AngleStopwatch.formatDelta(fromPtsUs: 0, toPtsUs: durA, locale: locale)
                    let sB = AngleStopwatch.formatDelta(fromPtsUs: 0, toPtsUs: durB, locale: locale)
                    let delta = AngleStopwatch.formatDelta(fromPtsUs: durA, toPtsUs: durB, locale: locale)
                    Text(verbatim: "Δ \(delta) (A \(sA) · B \(sB))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.yellow)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer()
                    Toggle("", isOn: $navigation.phaseNormalized)
                        .labelsHidden()
                        .tint(.yellow)
                        .scaleEffect(0.8)
                        .onChange(of: navigation.phaseNormalized) { _ in
                            navigation.seek(navigation.activeIndex)
                            requestExact()
                        }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Color.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            if syncBackup != nil {
                syncAssistant
            } else if manifestA != nil || manifestB != nil {
                HStack(spacing: 5) {
                    if hasBoth {
                        Button { beginSync() } label: {
                            Label(text("angles.dual.sync"), systemImage: "flag.fill")
                        }
                        .accessibilityIdentifier("angles.dual.beginSync")
                        Button {
                            navigation.returnToSync()
                            requestExact()
                        } label: {
                            Text(verbatim: "0 s").monospacedDigit()
                        }
                        .accessibilityLabel(text("angles.dual.toSync"))
                        if let previousSync {
                            Button {
                                navigation = previousSync
                                self.previousSync = nil
                                requestExact()
                            } label: {
                                Image(systemName: "arrow.uturn.backward")
                            }
                            .accessibilityLabel(text("angles.undo") + " · " + text("angles.dual.sync"))
                        }
                    }

                    // Quick angle toggle
                    Button {
                        if !measuringAngle { pauseAndResolve() }
                        measuringAngle.toggle()
                        draftAnglePoints = []
                        draftAngleSlot = nil
                    } label: {
                        Image(systemName: "angle")
                            .foregroundStyle(measuringAngle ? .black : .white)
                    }
                    .tint(measuringAngle ? .mint : nil)
                    .accessibilityLabel(text("angles.dual.measureAngle"))

                    // Phase timing & keyframe strip menu
                    Menu {
                        if hasBoth {
                            Section(text("angles.dual.phaseTitle")) {
                                Button {
                                    navigation.setPhaseEnd(for: .a, index: navigation.indexA)
                                } label: {
                                    Label(text("angles.dual.markPhaseEndA") + " (#\(navigation.indexA + 1))", systemImage: "stopwatch")
                                }
                                .disabled(navigation.indexA <= navigation.syncIndexA)
                                Button {
                                    navigation.setPhaseEnd(for: .b, index: navigation.indexB)
                                } label: {
                                    Label(text("angles.dual.markPhaseEndB") + " (#\(navigation.indexB + 1))", systemImage: "stopwatch")
                                }
                                .disabled(navigation.indexB <= navigation.syncIndexB)
                                if navigation.canNormalizePhase {
                                    Toggle(text("angles.dual.normalizePhase"), isOn: $navigation.phaseNormalized)
                                }
                                if navigation.phaseEndIndexA != nil || navigation.phaseEndIndexB != nil {
                                    Button(role: .destructive) { navigation.clearPhases() } label: {
                                        Label(text("angles.dual.clearPhase"), systemImage: "trash")
                                    }
                                }
                            }
                        }
                        Button {
                            captureKeyframeSnapshot()
                        } label: {
                            Label(
                                text("angles.dual.addKeyframe") + " (\(keyframeSnapshots.count)/4)",
                                systemImage: "plus.rectangle.on.rectangle"
                            )
                        }
                        .disabled(keyframeSnapshots.count >= 4)
                        if !keyframeSnapshots.isEmpty {
                            Button(role: .destructive) { keyframeSnapshots = [] } label: {
                                Label(text("angles.dual.clearKeyframes"), systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: keyframeSnapshots.isEmpty ? "stopwatch" : "square.stack.fill")
                    }

                    Spacer(minLength: 0)
                    loopMenu
                }
                .buttonStyle(.bordered)
                .font(.caption.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .disabled(!canConfirm)
            }
        }
    }

    @ViewBuilder
    private var timelines: some View {
        if manifestA != nil || manifestB != nil {
            DualVideoTimeline(
                a: manifestA, b: manifestB, navigation: navigation, language: language, zoom: $timelineZoom,
                settled: canConfirm,
                adjust: { slot in
                    if syncBackup == nil {
                        beginSync(slot)
                    } else {
                        changeMode(slot == .a ? .adjustA : .adjustB)
                    }
                },
                scrub: { slot, target in
                    let mode: SyncControlMode = slot == .a ? .adjustA : .adjustB
                    if syncBackup != nil && navigation.mode != mode { changeMode(mode) }
                    scrubActive(target)
                },
                endScrub: { if scrubbing { requestExact() } }
            )
            .disabled(busySlot != nil)
        }
    }

    private var transport: some View {
        FrameTransport(
            language: language,
            prefix: "angles.dual",
            canGoBack: navigation.activeIndex > 0,
            canGoForward: navigation.activeIndex < navigation.activeLast,
            canPlay: isPlaying || (canConfirm && navigation.activeLast > 0),
            playing: isPlaying,
            step: { delta in
                stopPlayback()
                navigation.seek(navigation.activeIndex + delta)
                requestExact()
            },
            toggle: togglePlayback
        )
    }

    private var hasRange: Bool {
        navigation.startMark != nil || navigation.endMark != nil || navigation.commonOnly
    }

    private var loopMenu: some View {
        Menu {
            let frame = navigation.activeIndex + 1
            Button {
                navigation.markStart()
            } label: {
                Label(text("videoExport.start") + " · #\(frame)", systemImage: "arrow.right.to.line")
            }
            .disabled(!navigation.canMarkStart)
            Button {
                navigation.markEnd()
                if navigation.startMark != nil { navigation.repeating = true }
            } label: {
                Label(text("videoExport.end") + " · #\(frame)", systemImage: "arrow.left.to.line")
            }
            .disabled(!navigation.canMarkEnd)
            Toggle(text("angles.dual.loop"), isOn: $navigation.repeating)
            if hasBoth {
                Toggle(text("angles.dual.commonOnly"), isOn: Binding(
                    get: { navigation.commonOnly }, set: { navigation.setCommonOnly($0) }
                ))
                .disabled((navigation.commonRange?.count ?? 0) < 2)
            }
            Divider()
            Button(text("encoder.live.config.reset")) { navigation.resetPlaybackRange() }
            Button {
                navigation.resetPlaybackRange()
                togglePlayback(fromBeginning: true)
            } label: {
                Label(text("angles.dual.replayAll"), systemImage: "backward.end.fill")
            }
        } label: {
            let range = navigation.playbackRange
            let title = hasRange ? "#\(range.lowerBound + 1)–\(range.upperBound + 1)" : text("angles.dual.loop")
            Label(title, systemImage: navigation.repeating ? "repeat.circle.fill" : "repeat")
                .foregroundStyle(navigation.repeating ? .mint : .white)
                .padding(.horizontal, 8)
                .frame(minHeight: 34)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
        }
        .accessibilityIdentifier("angles.dual.loop")
    }

    private var syncAssistant: some View {
        let second = navigation.mode == .adjustB
        return VStack(spacing: 5) {
            if guidedSync {
                Text(verbatim: (second ? "2/2 · " : "1/2 · ") + text(second ? "angles.dual.pickB" : "angles.dual.pickA"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.mint)
                    .multilineTextAlignment(.center)
            }
            HStack {
                Button(text("common.cancel")) { cancelSync() }
                Spacer(minLength: 2)
                if !guidedSync {
                    Text(text(second ? "angles.dual.mode.adjustB" : "angles.dual.mode.adjustA"))
                        .foregroundStyle(second ? .cyan : .mint)
                    Spacer(minLength: 2)
                }
                if second || !guidedSync {
                    if guidedSync { Button(text("common.back")) { changeMode(.adjustA) } }
                    Button(text("common.confirm")) { syncHere() }
                        .buttonStyle(.borderedProminent)
                        .tint(.mint)
                        .foregroundStyle(.black)
                        .disabled(!canConfirm)
                        .accessibilityIdentifier("angles.dual.syncHere")
                } else {
                    Button(text("testing.next")) { changeMode(.adjustB) }
                        .buttonStyle(.borderedProminent)
                        .tint(.mint)
                        .foregroundStyle(.black)
                        .disabled(!canConfirm)
                }
            }
            .buttonStyle(.bordered)
            .font(.caption.bold())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }

    private var savedSessionsSheet: some View {
        NavigationStack {
            Group {
                if savedSessions.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "bookmark")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text(text("angles.dual.sessionsEmpty"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                } else {
                    List {
                        ForEach(savedSessions) { preset in
                            Button {
                                activeSheet = nil
                                Task { await loadPreset(preset) }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: preset.title).font(.subheadline.bold())
                                    Text(preset.savedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                DualVideoSessionStore.delete(id: savedSessions[idx].id)
                            }
                            savedSessions.remove(atOffsets: offsets)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle(text("angles.dual.sessions"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.close")) { activeSheet = nil }
                }
            }
        }
    }

    // MARK: - Actions

    private func layoutButton(_ target: DualVideoLayoutMode, symbol: String, labelKey: String) -> some View {
        let active = layout == target
        return Button {
            layout = target
        } label: {
            Image(systemName: symbol)
                .font(.caption.bold())
                .foregroundStyle(active ? .black : .white)
                .frame(width: 34, height: 34)
                .background(active ? Color.mint : Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text(labelKey))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func swapSlots() {
        guard hasBoth, canConfirm else { return }
        stopPlayback()
        swap(&serviceA, &serviceB)
        swap(&manifestA, &manifestB)
        swap(&ownsA, &ownsB)
        swap(&sourceRefA, &sourceRefB)
        swap(&customLabelA, &customLabelB)
        swap(&quickAnglesA, &quickAnglesB)
        displayed = DualVideoFramePair(a: displayed.b, b: displayed.a)
        viewports.swapSlots()
        navigation.swapSlots()
        requestExact()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func startTwoPointAlignment() {
        guard hasBoth, canConfirm else { return }
        pauseAndResolve()
        layout = .overlay
        measuringAngle = false
        alignPoints = []
        aligningTwoPoints = true
    }

    private func captureKeyframeSnapshot() {
        guard canConfirm, keyframeSnapshots.count < 4 else { return }
        let snap = DualVideoKeyframeSnapshot(
            imageA: displayed.a?.image,
            imageB: displayed.b?.image,
            labelA: displayLabelA,
            labelB: displayLabelB,
            frameLabelA: displayed.a.map { "A #\($0.index + 1)" },
            frameLabelB: displayed.b.map { "B #\($0.index + 1)" },
            timeLabel: relativeLabel,
            angleSummary: angleSummaryString,
            viewportA: viewports[.a],
            viewportB: viewports[.b],
            anglesA: quickAnglesA,
            anglesB: quickAnglesB
        )
        keyframeSnapshots.append(snap)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func saveCurrentSession() {
        guard sourceRefA != nil || sourceRefB != nil else { return }
        let title = "\(displayLabelA) vs \(displayLabelB)"
        let preset = DualVideoComparisonPreset(
            title: title,
            sourceA: sourceRefA,
            sourceB: sourceRefB,
            labelA: customLabelA,
            labelB: customLabelB,
            syncIndexA: navigation.syncIndexA,
            syncIndexB: navigation.syncIndexB,
            phaseEndIndexA: navigation.phaseEndIndexA,
            phaseEndIndexB: navigation.phaseEndIndexB,
            phaseNormalized: navigation.phaseNormalized,
            masterIsB: navigation.effectiveMasterSlot == .b,
            mirroredA: viewports[.a].mirrored,
            mirroredB: viewports[.b].mirrored,
            startMark: navigation.startMark,
            endMark: navigation.endMark,
            commonOnly: navigation.commonOnly,
            layoutRaw: layout.rawValue,
            overlayBlendRaw: overlayBlend.rawValue,
            opacity: opacity,
            wipeFraction: wipeFraction
        )
        DualVideoSessionStore.save(preset)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func loadPreset(_ preset: DualVideoComparisonPreset) async {
        stopPlayback()
        cancelLoad()
        errorText = nil
        let jumpDir = state.savedJumpVideoDirectory
        let encDir = state.savedEncoderVideoDirectory

        var missing = false
        if let srcA = preset.sourceA {
            if let url = DualVideoSessionStore.resolveURL(for: srcA, jumpDir: jumpDir, encoderDir: encDir) {
                let id = beginImport(.a)
                await importVideo(slot: .a, id: id, sourceRef: srcA, label: preset.labelA) {
                    try await JumpVideoImporter.importFile(url)
                }
            } else {
                missing = true
            }
        }
        if let srcB = preset.sourceB {
            if let url = DualVideoSessionStore.resolveURL(for: srcB, jumpDir: jumpDir, encoderDir: encDir) {
                let id = beginImport(.b)
                await importVideo(slot: .b, id: id, sourceRef: srcB, label: preset.labelB) {
                    try await JumpVideoImporter.importFile(url)
                }
            } else {
                missing = true
            }
        }
        if missing {
            errorText = text("angles.dual.sessionMissingMedia")
        }

        if let restoredLayout = DualVideoLayoutMode(rawValue: preset.layoutRaw) {
            layout = restoredLayout
        }
        if let restoredBlend = DualVideoOverlayBlend(rawValue: preset.overlayBlendRaw) {
            overlayBlend = restoredBlend
        }
        opacity = preset.opacity
        wipeFraction = preset.wipeFraction
        viewports[.a].mirrored = preset.mirroredA
        viewports[.b].mirrored = preset.mirroredB

        if hasBoth {
            navigation.select(.adjustA)
            navigation.seek(preset.syncIndexA)
            navigation.select(.adjustB)
            navigation.seek(preset.syncIndexB)
            navigation.syncHere()
            if let endA = preset.phaseEndIndexA { navigation.setPhaseEnd(for: .a, index: endA) }
            if let endB = preset.phaseEndIndexB { navigation.setPhaseEnd(for: .b, index: endB) }
            navigation.phaseNormalized = preset.phaseNormalized && navigation.canNormalizePhase
            if preset.masterIsB { navigation.setMaster(.b) }
            if preset.commonOnly { navigation.setCommonOnly(true) }
            if let s = preset.startMark { navigation.seek(s); navigation.markStart() }
            if let e = preset.endMark { navigation.seek(e); navigation.markEnd() }
            navigation.returnToSync()
            requestExact()
        }
    }

    private func beginSync(_ slot: ImportSlot? = nil) {
        guard hasBoth, canConfirm else { return }
        syncBackup = navigation
        guidedSync = slot == nil
        changeMode(slot == .b ? .adjustB : .adjustA)
    }

    private func cancelSync() {
        guard let syncBackup else { return }
        stopPlayback()
        navigation = syncBackup
        self.syncBackup = nil
        requestExact()
    }

    private func syncHere() {
        guard hasBoth, canConfirm, syncBackup != nil, !guidedSync || navigation.mode == .adjustB else { return }
        previousSync = syncBackup
        syncBackup = nil
        navigation.syncHere()
        requestExact()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func changeMode(_ mode: SyncControlMode) {
        stopPlayback()
        navigation.select(mode)
        overlaySelection = mode == .adjustA ? .a : .b
        requestExact()
    }

    private func scrubActive(_ target: Int) {
        if !scrubbing {
            stopPlayback()
            cancelLoad()
            failedSlot = nil
            scrubbing = true
        }
        navigation.seek(target)
        guard loadTask == nil, !displayed.isExact(navigation, a: manifestA, b: manifestB) else { return }
        loadTask = Task { @MainActor in
            defer { if !Task.isCancelled { loadTask = nil } }
            while scrubbing && !Task.isCancelled {
                let target = navigation
                let preview = try? await displayed.loading(
                    target, a: manifestA, b: manifestB, serviceA: serviceA, serviceB: serviceB, preview: true
                )
                guard !Task.isCancelled, scrubbing else { return }
                if let preview { displayed = preview }
                if navigation.activeIndex == target.activeIndex { return }
            }
        }
    }

    private func cancelLoad() {
        loadTask?.cancel()
        loadTask = nil
        scrubbing = false
    }

    private func requestExact() {
        cancelLoad()
        failedSlot = nil
        let target = navigation
        let a = manifestA, b = manifestB
        guard a != nil || b != nil else { return }
        loadTask = Task { @MainActor in
            defer { if !Task.isCancelled { loadTask = nil } }
            do {
                try Task.checkCancellation()
                if !displayed.isExact(target, a: a, b: b) {
                    let pair = try await displayed.loading(
                        target, a: a, b: b, serviceA: serviceA, serviceB: serviceB, preview: false
                    )
                    guard !Task.isCancelled, pair.isExact(navigation, a: manifestA, b: manifestB) else { return }
                    displayed = pair
                }
                releasePreview()
                try await Task.sleep(for: .milliseconds(90))
                if let a { await serviceA.prefetch(manifest: a, indices: target.neighbors(for: .a)) }
                try Task.checkCancellation()
                if let b { await serviceB.prefetch(manifest: b, indices: target.neighbors(for: .b)) }
            } catch let failure as DualVideoFramePair.Failure {
                if !Task.isCancelled {
                    releasePreview()
                    failedSlot = failure.slot
                }
            } catch { /* Cancelled by newer navigation. */ }
        }
    }

    private func togglePlayback() { togglePlayback(fromBeginning: false) }

    private func togglePlayback(fromBeginning: Bool) {
        if isPlaying {
            pauseAndResolve()
            return
        }
        guard canConfirm, navigation.activeLast > 0 else { return }
        cancelLoad()
        errorText = nil
        navigation.seek(fromBeginning ? 0 : navigation.playbackStart)
        guard let session = DualVideoPlayback(a: manifestA, b: manifestB, navigation: navigation, rate: rate) else { return }
        playback = session
        playTask = Task { @MainActor in
            do {
                await serviceA.cancelPrefetch()
                await serviceB.cancelPrefetch()
                try Task.checkCancellation()
                try await session.start()
                guard !Task.isCancelled, playback === session else { return }
                playerReady = true
                try await session.monitor { index in
                    if playback === session, index != navigation.activeIndex { navigation.seek(index) }
                }
            } catch {
                guard !Task.isCancelled, playback === session else { return }
                errorText = text("jumps.playback.unavailable")
            }
            guard !Task.isCancelled, playback === session else { return }
            pauseAndResolve()
        }
    }

    private func pauseAndResolve() {
        guard isPlaying || scrubbing else { return }
        stopPlayback(holdPreview: true)
        requestExact()
    }

    private func stopPlayback(holdPreview: Bool = false) {
        if let index = playback?.currentIndex { navigation.seek(index) }
        playTask?.cancel()
        playTask = nil
        playback?.stop()
        if !holdPreview || !playerReady { releasePreview() }
    }

    private func releasePreview() {
        playback = nil
        playerReady = false
    }

    private func beginImport(_ slot: ImportSlot) -> UUID {
        stopPlayback()
        cancelLoad()
        cancelImport()
        busySlot = slot
        errorText = nil
        return importID
    }

    private func startImportTask(
        slot: ImportSlot,
        sourceRef: DualVideoSavedSource?,
        label: String?,
        _ importer: @escaping (UUID) async throws -> ImportedJumpVideo
    ) {
        let id = beginImport(slot)
        importTask = Task {
            await importVideo(slot: slot, id: id, sourceRef: sourceRef, label: label) { try await importer(id) }
        }
    }

    private func cancelImport() {
        importID = UUID()
        importTask?.cancel()
        importTask = nil
        busySlot = nil
        importProgress = nil
    }

    private func importVideo(
        slot: ImportSlot,
        id: UUID,
        sourceRef: DualVideoSavedSource?,
        label: String?,
        _ importer: () async throws -> ImportedJumpVideo
    ) async {
        defer {
            if id == importID {
                busySlot = nil
                importProgress = nil
                importTask = nil
                requestExact()
            }
        }
        do {
            try Task.checkCancellation()
            let imported = try await importer()
            var adopted = false
            defer { if !adopted { imported.dispose() } }
            guard id == importID, !Task.isCancelled else { return }
            let service = JumpVideoService()
            let indexed = try await service.inspect(imported)
            try Task.checkCancellation()
            let first = try await service.frame(manifest: indexed, index: 0)
            try Task.checkCancellation()
            var next = navigation
            next.setTimes(indexed.frames.map(\.ptsUs), for: slot)
            let a = slot == .a ? indexed : manifestA
            let b = slot == .b ? indexed : manifestB
            var candidate = displayed
            if slot == .a { candidate.a = first } else { candidate.b = first }
            let pair = try await candidate.loading(
                next, a: a, b: b, serviceA: slot == .a ? service : serviceA,
                serviceB: slot == .b ? service : serviceB, preview: false
            )
            guard id == importID, !Task.isCancelled, pair.isExact(next, a: a, b: b) else { return }
            adopted = true
            if slot == .a {
                if ownsA { manifestA?.video.dispose() }
                serviceA = service
                manifestA = indexed
                ownsA = true
                sourceRefA = sourceRef
                customLabelA = label
                quickAnglesA = []
            } else {
                if ownsB { manifestB?.video.dispose() }
                serviceB = service
                manifestB = indexed
                ownsB = true
                sourceRefB = sourceRef
                customLabelB = label
                quickAnglesB = []
            }
            displayed = pair
            navigation = next
            viewports[slot] = .init()
            syncBackup = nil
            previousSync = nil
            if !didAutoPickLayout, let a = manifestA, let b = manifestB {
                didAutoPickLayout = true
                let aLandscape = a.presentationWidth > a.presentationHeight
                let bLandscape = b.presentationWidth > b.presentationHeight
                let isWideCanvas = previewSize.width >= 760 && previewSize.width > previewSize.height
                layout = (!isWideCanvas && aLandscape && bLandscape) ? .topBottom : .sideBySide
            }
        } catch is CancellationError {
            return
        } catch {
            guard importID == id, !Task.isCancelled else { return }
            let source = (error as? DualVideoFramePair.Failure)?.slot ?? slot
            let label = text(source == .a ? "angles.dual.videoA" : "angles.dual.videoB")
            let key = error is DualVideoFramePair.Failure ? "jumps.error.frame"
                : JumpVideoImporter.errorKey(for: error, fallback: "jumps.error.video")
            errorText = label + " · " + text(key)
        }
    }
}
#endif
