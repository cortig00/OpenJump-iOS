#if os(iOS)
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import ImageIO
import UIKit
import OpenJumpCore

/// ARGB <-> Color helpers shared by the angles canvas/inspector/share.
enum AngleColorCoding {
    static func argb(from color: UIColor) -> Int32 {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let value = (UInt32(alpha * 255) << 24) | (UInt32(red * 255) << 16)
            | (UInt32(green * 255) << 8) | UInt32(blue * 255)
        return Int32(bitPattern: value)
    }

    static func uiColor(fromArgb value: Int32) -> UIColor {
        let raw = UInt32(bitPattern: value)
        return UIColor(
            red: CGFloat((raw >> 16) & 0xFF) / 255,
            green: CGFloat((raw >> 8) & 0xFF) / 255,
            blue: CGFloat(raw & 0xFF) / 255,
            alpha: CGFloat((raw >> 24) & 0xFF) / 255
        )
    }

    static func color(fromArgb value: Int32) -> Color {
        let raw = UInt32(bitPattern: value)
        return Color(uiColor: UIColor(
            red: CGFloat((raw >> 16) & 0xFF) / 255,
            green: CGFloat((raw >> 8) & 0xFF) / 255,
            blue: CGFloat(raw & 0xFF) / 255,
            alpha: CGFloat((raw >> 24) & 0xFF) / 255
        ))
    }

    static let okabePaletteARGB: [Int32] = [
        argb(from: OpenJumpPalette.okabeBlue),
        argb(from: OpenJumpPalette.okabeVermilion),
        argb(from: OpenJumpPalette.okabeSkyBlue),
        argb(from: OpenJumpPalette.okabeAmber),
        argb(from: OpenJumpPalette.okabeBluishGreen),
    ]
}

/// Shared angle-drawing routine for the editor canvas,saved viewer and
/// share renderer: rays B→A / B→C, interior arc and degree label.
enum AngleCanvasDrawing {
    static func draw(
        context: GraphicsContext,
        size: CGSize,
        angles: [OpenJumpCore.Angle],
        selectedAngleId: AngleId?,
        transform: AngleViewportTransform,
        labelFor: (OpenJumpCore.Angle) -> String?
    ) {
        let rect = transform.displayedRect
        draw(
            context: context,
            size: size,
            angles: angles,
            selectedAngleId: selectedAngleId,
            sourceSize: CGSize(width: transform.geometry.width, height: transform.geometry.height),
            displayedRect: CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height),
            labelFor: labelFor
        )
    }

    static func draw(
        context: GraphicsContext,
        size: CGSize,
        angles: [OpenJumpCore.Angle],
        selectedAngleId: AngleId?,
        sourceSize: CGSize,
        displayedRect: CGRect,
        labelFor: (OpenJumpCore.Angle) -> String?
    ) {
        let srcW = max(Double(sourceSize.width), 1)
        let srcH = max(Double(sourceSize.height), 1)
        for angle in angles where angle.visible {
            let color = AngleColorCoding.color(fromArgb: angle.colorArgb)
            let a = AngleImageCoordinateMap.canvasPoint(
                angle.markers.a, sourceWidth: srcW, sourceHeight: srcH,
                originX: Double(displayedRect.minX), originY: Double(displayedRect.minY),
                drawnWidth: Double(displayedRect.width), drawnHeight: Double(displayedRect.height)
            )
            let b = AngleImageCoordinateMap.canvasPoint(
                angle.markers.b, sourceWidth: srcW, sourceHeight: srcH,
                originX: Double(displayedRect.minX), originY: Double(displayedRect.minY),
                drawnWidth: Double(displayedRect.width), drawnHeight: Double(displayedRect.height)
            )
            let c = AngleImageCoordinateMap.canvasPoint(
                angle.markers.c, sourceWidth: srcW, sourceHeight: srcH,
                originX: Double(displayedRect.minX), originY: Double(displayedRect.minY),
                drawnWidth: Double(displayedRect.width), drawnHeight: Double(displayedRect.height)
            )
            let isSelected = angle.id == selectedAngleId
            let width: CGFloat = isSelected ? 3.5 : 2.5

            var rayA = Path()
            rayA.move(to: CGPoint(x: b.x, y: b.y))
            rayA.addLine(to: CGPoint(x: a.x, y: a.y))
            context.stroke(rayA, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
            var rayC = Path()
            rayC.move(to: CGPoint(x: b.x, y: b.y))
            rayC.addLine(to: CGPoint(x: c.x, y: c.y))
            context.stroke(rayC, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))

            // Interior arc (minor sweep) between the two rays.
            let radius = min(52.0, min(hypot(a.x - b.x, a.y - b.y), hypot(c.x - b.x, c.y - b.y)) * 0.45)
            if radius > 2 {
                let start = atan2(a.y - b.y, a.x - b.x)
                var end = atan2(c.y - b.y, c.x - b.x)
                var delta = end - start
                while delta > .pi { delta -= 2 * .pi }
                while delta < -.pi { delta += 2 * .pi }
                end = start + delta
                var arc = Path()
                let steps = 24
                for step in 0...steps {
                    let angle = start + delta * Double(step) / Double(steps)
                    let point = CGPoint(x: b.x + CGFloat(cos(angle)) * radius, y: b.y + CGFloat(sin(angle)) * radius)
                    if step == 0 { arc.move(to: point) } else { arc.addLine(to: point) }
                }
                context.stroke(arc, with: .color(color), style: StrokeStyle(lineWidth: 2))
            }

            if let label = labelFor(angle) {
                let text = context.resolve(Text(verbatim: label).font(.caption.bold()).foregroundColor(.white))
                let textSize = text.measure(in: size)
                let center = CGPoint(
                    x: min(max(b.x + 18 + textSize.width / 2, textSize.width / 2 + 8), size.width - textSize.width / 2 - 8),
                    y: min(max(b.y - 16, textSize.height / 2 + 8), size.height - textSize.height / 2 - 8)
                )
                let pillRect = CGRect(
                    x: center.x - textSize.width / 2 - 6,
                    y: center.y - textSize.height / 2 - 3,
                    width: textSize.width + 12,
                    height: textSize.height + 6
                )
                context.fill(Path(roundedRect: pillRect, cornerRadius: 6), with: .color(Color.black.opacity(0.72)))
                context.stroke(Path(roundedRect: pillRect, cornerRadius: 6), with: .color(color), lineWidth: 1.5)
                context.draw(text, at: center, anchor: .center)
            }
        }
    }
}

// MARK: - Editor session

enum AnglesLaunchMode: Equatable {
    case videoAnalysis
    case guidedMobility(AnglePlacementTemplate)
}

/// Interactive multi-frame angles editor (Slice 6B): import a video,
/// scrub exact frames, freeze them into the pure draft session (images
/// in `PrivateAngleImageStore`), mark/measure angles on the frozen
/// canvas with zoom/pan and an accessible cursor, then save atomically.
struct AnglesEditorView: View {
    @ObservedObject var state: AppState
    /// Optional mobility-evaluation context: preselects the test guide and
    /// links the saved analysis to the evaluation (read-only reference).
    var mobilityContext: MobilityAngleEditorContext? = nil
    var launchMode: AnglesLaunchMode = .videoAnalysis
    var onClose: (() -> Void)? = nil
    var isPushed: Bool = false
    var openTeam: (() -> Void)? = nil
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var video: ImportedJumpVideo?
    @State private var manifest: JumpVideoManifest?
    @State private var presented: PresentedJumpFrame?
    @State private var frameIndex = 0
    @State private var editingFrame = false
    @State private var addingAngle = false
    @State private var pinching = false
    @State private var didPinchInGesture = false
    @State private var canvasDragActive = false
    @State private var still: PhotosPickerItem?
    @State private var showReport = false
    @State private var draftState: AngleAnalysisDraftState?
    @State private var sessionKey = UUID().uuidString
    @State private var nextFrameCounter: Int64 = 1
    @State private var saveRevision = 0
    @State private var imageStore: PrivateAngleImageStore?
    @State private var frameImages: [AngleFrameId: UIImage] = [:]
    @State private var frameThumbnails: [AngleFrameId: UIImage] = [:]
    @State private var storedImageMeta: [String: StoredAngleImageMetadata] = [:]
    @State private var pendingImagePersists: [String: Task<StoredAngleImageMetadata, Error>] = [:]
    @State private var preset: AngleClinicalPreset = .direct
    /// Optional side for this analysis (P2-8); nil until explicitly chosen.
    @State private var side: AngleBodySide?
    /// Revision-chain origin (first save's session key); retained across
    /// revisions so trends treat one session's saves as one point.
    @State private var originSessionKey: String?
    @State private var zoom: Double = 1
    @State private var panX: Double = 0
    @State private var panY: Double = 0
    @State private var pinchBaseZoom: Double = 0
    @State private var pinchBasePanX: Double = 0
    @State private var pinchBasePanY: Double = 0
    @State private var panStartX: Double = 0
    @State private var panStartY: Double = 0
    @State private var dragging: DragTarget?
    @State private var cursorEnabled = false
    @State private var cursorPoint: AnglePoint?
    @State private var cursorTarget: (angleId: AngleId, marker: AngleMarker)?
    @State private var cursorDraftMarker: AngleMarker?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var showSetupPhotosPicker = false
    @State private var showCamera = false
    @State private var showAthletePicker = false
    @State private var busy = false
    @State private var importProgress: Double?
    @State private var importTask: Task<Void, Never>?
    @State private var errorText: String?
    @State private var frameLoadFailed = false
    @State private var savedAnalysis: SavedAngleAnalysis?
    @State private var persistedImageKeys: Set<String> = []
    @State private var showShare = false
    @State private var showMetricsHelp = false
    @State private var csvShareFile: ResultCSVFile?
    @State private var csvTempURL: URL?
    @State private var confirmDeleteSaved = false
    @State private var confirmDialog: AnglesConfirmDialog?
    @State private var renameTarget: AngleId?
    @State private var renameText = ""
    @State private var frameLoadTask: Task<Void, Never>?
    // P1-2 Angle Studio presentation state.
    @State private var template: AnglePlacementTemplate = .free
    /// Selected user-defined template (P2-8); nil means the built-in
    /// `template`. `template` always mirrors the custom base when selected so
    /// auto-axis/Vision/gating logic keeps one source of truth.
    @State private var customTemplate: AngleCustomTemplate?
    @State private var customTemplates: [AngleCustomTemplate] = []
    @State private var showTemplatePicker = false
    @State private var showTemplateManager = false
    @State private var showInspector = false
    @State private var showLoupe = false
    @State private var showComparison = false
    @State private var showVisionSuggestions = false
    /// Use the assessment side only when explicitly selected.
    @State private var visionSide: VisionLandmarkSide?
    @State private var visionBusy = false
    @State private var visionSuggestion: VisionLandmarkSuggestion?
    @State private var visionErrorKey: String?
    @State private var visionTask: Task<Void, Never>?
    /// Monotonic token invalidating late detached Vision completions across
    /// close/reopen or superseding requests.
    @State private var visionRequestToken = 0
    @State private var pendingCompare = false
    @State private var pendingRenameTarget: AngleId?
    @State private var pendingRenameText = ""
    @State private var undoStack: [AngleAnalysisDraftState] = []
    @State private var redoStack: [AngleAnalysisDraftState] = []
    @State private var dragUndoBase: AngleAnalysisDraftState?
    @State private var referenceOverlay = AngleReferenceOverlay()
    @State private var drawingTool: AngleDrawingTool = .angle3Point
    @State private var showDualVideoCompare = false
    @State private var showVideoExport = false
    @State private var showVideoAnalysisHelp = false
    @State private var didApplyLaunchMode = false
    @State private var tracks: [AnglePointTrack] = []
    @State private var selectedTrackId: UUID?
    @State private var trailMode: AngleTrailMode = .tail
    @State private var trackPointMode = false
    @State private var trackingProgress: Double?
    @State private var trackingTask: Task<Void, Never>?
    @State private var trackCounter = 1
    @State private var placingPreviewPoint: AnglePoint?
    private var snapEnabled: Bool {
        get { state.preferences.anglesEdgeSnapEnabled }
        nonmutating set { state.preferences.anglesEdgeSnapEnabled = newValue }
    }
    private var snapEnabledBinding: Binding<Bool> {
        Binding(
            get: { state.preferences.anglesEdgeSnapEnabled },
            set: { state.preferences.anglesEdgeSnapEnabled = $0 }
        )
    }
    @State private var snapAnnounced = false
    @Namespace private var angleRotorNamespace

    private enum AnglesConfirmDialog: Equatable {
        case discardDraft
        case deleteFrame(AngleFrameId)
    }

    private enum DragTarget: Equatable {
        case angle(AngleId, AngleMarker)
        case track(UUID)
        case plumb
        case place
        case pan
    }

    private var language: AppLanguage { state.preferences.language }
    @State private var videoService = JumpVideoService()

    private var activeFrameDraft: AngleFrameDraft? {
        guard let draftState, let activeID = draftState.activeFrameId else { return nil }
        return draftState.frame(frameId: activeID)
    }

    private var activeImage: UIImage? {
        guard let active = activeFrameDraft, active.image != nil else { return nil }
        return frameImages[active.id]
    }

    private var isStudio: Bool {
        (manifest != nil || activeFrameDraft != nil) && savedAnalysis == nil
    }

    private var resolvedTemplate: AngleResolvedTemplate {
        if let customTemplate { return .custom(customTemplate) }
        return .builtIn(template)
    }

    private var templateDisplayTitle: String {
        if let customTemplate { return customTemplate.name }
        return AppText.string(template.titleKey, language: language)
    }

    private func guideText(_ text: AngleTemplateText?) -> String? {
        text?.resolved(language: language)
    }

    private var resolvedGuide: AngleResolvedGuide? { resolvedTemplate.guide }

    /// Three landmark labels for display; a custom template based on `.free`
    /// may leave individual labels blank (never fabricated).
    private var guideLandmarkLabels: (a: String, b: String, c: String)? {
        guard let guide = resolvedGuide else { return nil }
        func label(_ value: AngleTemplateText?) -> String { guideText(value) ?? "—" }
        return (label(guide.landmarkA), label(guide.landmarkB), label(guide.landmarkC))
    }

    private var activeAutoAxis: AngleAutoAxis {
        let base = resolvedTemplate.autoAxis
        return base != .none ? base : preset.autoAxis
    }

    private var otherMeasuredFrames: [AngleFrameDraft] {
        guard let active = activeFrameDraft, let draftState else { return [] }
        return draftState.frames.filter { $0.id != active.id && !$0.editor.angles.isEmpty }
    }

    private var activeGeometry: VideoPresentationGeometry? {
        guard let image = activeImage else { return nil }
        let width = image.cgImage?.width ?? Int(image.size.width)
        let height = image.cgImage?.height ?? Int(image.size.height)
        guard width > 0, height > 0 else { return nil }
        return try? VideoPresentationGeometry(width: width, height: height)
    }

    var body: some View {
        if isPushed {
            editorContent
        } else {
            NavigationStack {
                editorContent
            }
        }
    }

    private var setupBottomBar: some View {
        OpenJumpBottomBar {
            OpenJumpPrimaryButton(
                title: text("jumps.camera.open"),
                systemImage: "video.fill",
                disabled: busy
            ) {
                showCamera = true
            }
            .accessibilityIdentifier("angles.import.camera")

            HStack(spacing: OpenJumpSpacing.sm) {
                Menu {
                    Button { showSetupPhotosPicker = true } label: {
                        Label(text("jumps.import.photos"), systemImage: "photo.on.rectangle")
                    }
                    Button { showFileImporter = true } label: {
                        Label(text("jumps.import.files"), systemImage: "folder")
                    }
                } label: {
                    OpenJumpPillLabel(title: text("jumps.import.title"), systemImage: "film")
                }
                .accessibilityIdentifier("angles.import.video")

                PhotosPicker(selection: $still, matching: .images) {
                    OpenJumpPillLabel(title: text("angles.photo"), systemImage: "photo")
                }
                .accessibilityIdentifier("angles.import.still")
            }
            .buttonStyle(.plain)
            .disabled(busy)
        }
    }

    private var nonStudioContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                if let mobilityContext {
                    mobilityContextCard(mobilityContext)
                }
                if let errorText { studioErrorBanner(errorText) }
                if let savedAnalysis {
                    Label(text("jumps.results.saved"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(accentColor)
                        .accessibilityIdentifier("angles.saved")
                    Text(verbatim: templateDisplayTitle).font(.title2.bold())
                    if let draft = draftState {
                        AngleFrameTray(draft: draft, images: frameImages, thumbnails: frameThumbnails, formula: preset.formula,
                            selected: draft.activeFrameId, language: language, select: editFrame,
                            move: moveFrame, delete: { confirmDialog = .deleteFrame($0) },
                            canDelete: manifest != nil)
                            .padding(6).background(.black, in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(.white)
                    }
                    canvasSection
                    if cursorEnabled { cursorPanel }
                    if savedAnalysis.frames.count > 1 {
                        Button(text("angle_ref_compare")) { showComparison = true }.buttonStyle(.bordered)
                    }
                    if manifest != nil {
                        Button {
                            showVideoExport = true
                        } label: {
                            Label(text("angles.videoExport.title"), systemImage: "film.stack")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("angles.exportVideo")
                    }
                    inspectorSection
                } else if launchMode == .videoAnalysis && mobilityContext == nil {
                    VideoAnalysisSetupView(
                        state: state,
                        selection: $selectedPhoto,
                        still: $still,
                        files: $showFileImporter,
                        busy: busy,
                        importProgress: importProgress,
                        record: { showCamera = true },
                        demo: {
                            guard let url = AppResources.rawURL(named: "demo_cmj_sample", extension: "mp4") else {
                                errorText = text("jumps.error.video")
                                return
                            }
                            startImportVideo { try await JumpVideoImporter.importFile(url) }
                        },
                        compareVideos: { showDualVideoCompare = true },
                        openGuide: { showVideoAnalysisHelp = true }
                    )
                } else {
                    AngleSetupView(state: state, template: template, title: templateDisplayTitle,
                        setup: guideText(resolvedGuide?.setup), side: $side, selection: $selectedPhoto,
                        still: $still, files: $showFileImporter, busy: busy,
                        importProgress: importProgress,
                        choose: { showTemplatePicker = true }, record: { showCamera = true },
                        demo: {
                            guard let url = AppResources.rawURL(named: "demo_cmj_sample", extension: "mp4") else {
                                errorText = text("jumps.error.video")
                                return
                            }
                            startImportVideo { try await JumpVideoImporter.importFile(url) }
                        })
                }
            }
            .padding(.horizontal, OpenJumpSpacing.lg)
            .padding(.top, OpenJumpSpacing.sm)
            .padding(.bottom, OpenJumpSpacing.xl)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
            .foregroundStyle(theme.onSurface)
        }
    }

    private var editorPrimaryStage: some View {
        AnyView(
            Group {
                if isStudio {
                    studioBody
                } else {
                    nonStudioContent
                }
            }
            .background(theme.background.ignoresSafeArea())
            .navigationBarBackButtonHidden(isPushed)
            .toolbar(manifest != nil || activeFrameDraft != nil ? .hidden : .visible, for: .tabBar)
            .openJumpEnsureTabBarVisible(when: manifest == nil && activeFrameDraft == nil, declareVisibleToolbar: false)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !isStudio && savedAnalysis == nil {
                    setupBottomBar
                }
            }
            .overlay {
                if busy && !isStudio {
                    VideoImportOverlay(
                        title: text("jumps.video.loading"),
                        progress: importProgress,
                        language: language,
                        onCancel: { cancelImport() }
                    )
                }
            }
            .photosPicker(
                isPresented: $showSetupPhotosPicker,
                selection: $selectedPhoto,
                matching: .videos,
                preferredItemEncoding: .current,
                photoLibrary: .shared()
            )
            .openJumpModuleHeader(
                title: AppText.string(
                    (launchMode == .videoAnalysis && mobilityContext == nil) ? "videoAnalysis.title" : "angles.title",
                    language: language
                ),
                language: language,
                showBackButton: true,
                backIdentifier: "angles.close",
                onBack: requestClose,
                showAthleteChip: savedAnalysis == nil && manifest == nil && mobilityContext == nil,
                athlete: state.preferences.resolvedActiveAthleteID(in: state.athletes).flatMap { id in state.athletes.first { $0.id == id && $0.archivedAt == nil } },
                athleteChipIdentifier: "angles.athleteChip",
                onSelectAthlete: { showAthletePicker = true }
            )
            .toolbar {
                if let savedAnalysis {
                    ResultToolbarActions(
                        language: language,
                        shareIdentifier: "angles.share",
                        shareDisabled: busy || activeShareFrame(in: savedAnalysis) == nil,
                        onShare: { showShare = true },
                        menuIdentifier: "angles.moreActions",
                        exportIdentifier: "angles.exportCSV",
                        helpIdentifier: "angles.help",
                        deleteIdentifier: "angles.delete",
                        onExportCSV: { exportSavedCSV(savedAnalysis) },
                        onExportReport: { showReport = true },
                        onUnderstandMetrics: { showMetricsHelp = true },
                        onDelete: { confirmDeleteSaved = true }
                    )
                }
            }
            .toolbarBackground(isStudio ? .hidden : .visible, for: .navigationBar)
            .toolbar(isStudio ? .hidden : .visible, for: .navigationBar)
            .interactiveDismissDisabled(busy || (draftState?.hasUnsavedData == true && savedAnalysis == nil))
        )
    }

    private var editorLifecycleStage: some View {
        AnyView(
            editorPrimaryStage
                .task { await loadCustomTemplates() }
                .onAppear {
                    if imageStore == nil { imageStore = try? PrivateAngleImageStore.defaultStore() }
                    if let mobilityContext, savedAnalysis == nil,
                       MobilityAngleLink.evaluationID(fromSessionKey: sessionKey) != mobilityContext.evaluationID {
                        sessionKey = MobilityAngleLink.sessionKey(evaluationID: mobilityContext.evaluationID)
                        template = mobilityContext.template
                        preset = template.suggestedPreset
                    } else if !didApplyLaunchMode && mobilityContext == nil && draftState == nil {
                        didApplyLaunchMode = true
                        if case .guidedMobility(let initialTemplate) = launchMode {
                            template = initialTemplate
                            preset = initialTemplate.suggestedPreset
                        } else {
                            template = .free
                            preset = .direct
                        }
                    }
                }
                .onChange(of: preset) { _ in
                    // A reading/formula change after save must dirty the analysis:
                    // show Save, prompt on close, and stop Share from using the old
                    // saved preset while the canvas shows the new one.
                    if savedAnalysis != nil { savedAnalysis = nil }
                }
                .onChange(of: side) { _ in
                    if savedAnalysis != nil { savedAnalysis = nil }
                }
                .onChange(of: draftState?.activeFrameId) { activeID in
                    if let activeID {
                        ensureFrameImageLoaded(for: activeID)
                        evictPersistedNonActiveFrameImages()
                    }
                }
                .onChange(of: savedAnalysis) { analysis in
                    // Never leave a Share sheet presented for a cleared analysis
                    // (import/delete-saved during an in-flight presentation).
                    if analysis == nil { showShare = false }
                }
                .onChange(of: selectedPhoto) { item in
                    if let item {
                        selectedPhoto = nil
                        startImportVideo {
                            try await JumpVideoImporter.importPhotos(item) { value in
                                Task { @MainActor in
                                    importProgress = value
                                }
                            }
                        }
                    }
                }
                .onChange(of: still) { item in
                    guard let item else { return }
                    still = nil
                    Task { await importStill(item) }
                }
                .onDisappear {
                    // A full-screen child borrows the editor's video and draft.
                    guard !showCamera, !showDualVideoCompare else { return }
                    importTask?.cancel()
                    importTask = nil
                    trackingTask?.cancel()
                    trackingTask = nil
                    trackingProgress = nil
                    frameLoadTask?.cancel()
                    frameLoadTask = nil
                    video?.dispose()
                    video = nil
                    // Covers interactive swipe-dismiss after a saved revision:
                    // persist keys stay, draft-only originals are reclaimed. Never
                    // clean while a save/delete is still committing keys.
                    if !busy { cleanupDraftOnlyImages(except: persistedImageKeys) }
                }
                .alert(
                    AppText.string(
                        {
                            if case .deleteFrame = confirmDialog { return "angles.deleteFrame" }
                            return "angles.discardDraft"
                        }(),
                        language: language
                    ),
                    isPresented: Binding(
                        get: { confirmDialog != nil },
                        set: { if !$0 { confirmDialog = nil } }
                    )
                ) {
                    switch confirmDialog {
                    case .discardDraft:
                        Button(AppText.string("angles.discardDraft", language: language), role: .destructive) {
                            Task { await discardAndClose() }
                        }
                        Button(AppText.string("common.cancel", language: language), role: .cancel) { confirmDialog = nil }
                    case .deleteFrame(let frameID):
                        Button(AppText.string("angles.deleteFrame", language: language), role: .destructive) {
                            deleteFrame(frameID)
                        }
                        Button(AppText.string("common.cancel", language: language), role: .cancel) { confirmDialog = nil }
                    case nil:
                        EmptyView()
                    }
                }
                .alert(
                    AppText.string("angles.rename", language: language),
                    isPresented: Binding(
                        get: { renameTarget != nil },
                        set: { if !$0 { renameTarget = nil } }
                    )
                ) {
                    TextField(AppText.string("angles.rename", language: language), text: $renameText)
                    Button(AppText.string("common.save", language: language)) {
                        if let renameTarget { applyRename(renameTarget, renameText) }
                        renameTarget = nil
                    }
                    Button(AppText.string("common.cancel", language: language), role: .cancel) { renameTarget = nil }
                }
                .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.movie]) { result in
                    if case .success(let url) = result {
                        startImportVideo { try await JumpVideoImporter.importFile(url) }
                    }
                }
                .fullScreenCover(isPresented: $showCamera) {
                    VideoCameraRecorderSheet(
                        title: AppText.string("angles.title", language: language),
                        preferredFps: state.preferences.jumpCameraFps,
                        language: language
                    ) { imported in
                        await importVideo { imported }
                    }
                }
                .alert(
                    AppText.string("common.deleteResult", language: language),
                    isPresented: $confirmDeleteSaved
                ) {
                    Button(AppText.string("common.deleteResult", language: language), role: .destructive) {
                        Task { await deleteSavedAnalysisFromEditor() }
                    }
                    Button(AppText.string("common.cancel", language: language), role: .cancel) {}
                }
        )
    }

    private var editorSheetsStage1: some View {
        AnyView(
            editorLifecycleStage
                .sheet(isPresented: $showAthletePicker) {
                    AthleteQuickPickerSheet(state: state, onOpenTeam: openTeam)
                }
                .sheet(isPresented: $showShare) {
                    if let savedAnalysis,
                       let targetFrame = activeShareFrame(in: savedAnalysis),
                       let targetImage = imageForSavedFrame(targetFrame, in: savedAnalysis) {
                        AngleShareSheet(
                            analysis: savedAnalysis,
                            frame: targetFrame,
                            frameImage: targetImage,
                            athleteName: athleteName,
                            language: language,
                            locale: state.preferences.effectiveLocale,
                            colorblindMode: state.preferences.colorblindMode,
                            resolvedTitle: resolvedAngleTitle(
                                for: savedAnalysis, templates: customTemplates, language: language
                            ),
                            referenceOverlay: referenceOverlay.isActive ? referenceOverlay : nil
                        )
                    }
                }
                .background(
                    Color.clear.fullScreenCover(isPresented: $showDualVideoCompare) {
                        DualVideoComparisonView(
                            state: state,
                            initialManifest: manifest,
                            initialIndex: frameIndex,
                            initialAngles: activeFrameDraft?.editor.angles ?? [],
                            language: language
                        )
                    }
                )
                .sheet(isPresented: $showVideoExport) {
                    if let manifest {
                        let payloads = (draftState?.frames ?? []).compactMap { frame -> AngleVideoExportKeyframePayload? in
                            guard !frame.editor.angles.isEmpty else { return nil }
                            let width: Int
                            let height: Int
                            if let img = frameImages[frame.id] {
                                width = img.cgImage?.width ?? Int(img.size.width)
                                height = img.cgImage?.height ?? Int(img.size.height)
                            } else if let token = frame.image?.token, let meta = storedImageMeta[token] {
                                width = meta.width
                                height = meta.height
                            } else if let token = frame.image?.token,
                                      let store = imageStore,
                                      let data = try? store.read(key: token),
                                      let info = try? PrivateAngleImageStore.inspectPNG(data) {
                                width = info.width
                                height = info.height
                            } else {
                                return nil
                            }
                            return AngleVideoExportKeyframePayload(
                                frameIndex: frame.anchor.frameIndex,
                                sourcePtsUs: frame.anchor.sourcePtsUs,
                                angles: frame.editor.angles,
                                sourceWidth: max(1, width),
                                sourceHeight: max(1, height)
                            )
                        }
                        AngleVideoExportSheet(
                            manifest: manifest,
                            keyframes: payloads,
                            formula: preset.formula,
                            referenceOverlay: referenceOverlay,
                            tracks: tracks,
                            trailMode: trailMode,
                            language: language,
                            locale: state.preferences.effectiveLocale
                        )
                    }
                }
                .sheet(isPresented: $showMetricsHelp) {
                    AngleMetricsHelpSheet(language: language)
                }
                .sheet(isPresented: $showVideoAnalysisHelp) {
                    VideoAnalysisHelpSheetView(language: language)
                }
        )
    }

    private var editorContent: some View {
        editorSheetsStage1
            .sheet(isPresented: $showTemplatePicker) {
                templatePickerSheet
            }
            .sheet(isPresented: $showInspector, onDismiss: {
                handleInspectorDismissal()
            }) {
                inspectorSheet
            }
            .sheet(isPresented: $showReport) {
                if let savedAnalysis { SessionReportSheet(state: state, request: .angle(savedAnalysis)) }
            }
            .sheet(isPresented: $showComparison) {
                editorComparisonSheet
            }
            .sheet(isPresented: $showVisionSuggestions, onDismiss: {
                visionRequestToken &+= 1
                visionTask?.cancel()
                visionTask = nil
                visionBusy = false
                visionSuggestion = nil
                visionErrorKey = nil
            }) {
                visionSuggestionsSheet
            }
            .sheet(item: $csvShareFile, onDismiss: {
                if let url = csvTempURL { try? FileManager.default.removeItem(at: url) }
                csvTempURL = nil
            }) { file in
                ShareActivityView(items: [file.url])
            }
    }

    // MARK: - Angle Studio full-screen workspace

    private func text(_ key: String) -> String { AppText.string(key, language: language) }

    private var isMarking: Bool {
        guard let editor = activeFrameDraft?.editor else { return false }
        return AngleWorkspace.acceptsPoint(completed: editor.angles.count,
                                           pending: editor.draft.points.count, adding: addingAngle)
    }

    private var workspaceCanvas: some View {
        GeometryReader { proxy in
            let activeAlign = loupeAlignment(in: proxy.size)
            canvasContent(viewSize: proxy.size)
                .overlay(alignment: activeAlign) { studioLoupeOverlay(viewSize: proxy.size) }
                .overlay(alignment: .bottomTrailing) {
                    if zoom > 1.05 {
                        Button {
                            zoom = 1
                            panX = 0
                            panY = 0
                        } label: {
                            Text(verbatim: zoom.formatted(.number.precision(.fractionLength(1))) + "×")
                                .font(.caption.bold()).frame(minWidth: 48, minHeight: 44)
                                .background(.black.opacity(0.65), in: Capsule())
                        }
                        .accessibilityLabel(text("angles.zoomReset"))
                        .padding(6)
                    }
                }
        }
        .clipped()
        .accessibilityIdentifier("angles.canvas")
    }

    private func loupeAlignment(in viewSize: CGSize) -> Alignment {
        guard activeImage != nil, let geometry = activeGeometry,
              let focus = loupeFocusImagePoint else { return .topTrailing }
        let transform = AngleViewportTransform(
            geometry: geometry,
            canvasWidth: Double(viewSize.width),
            canvasHeight: Double(viewSize.height),
            zoom: zoom, panX: panX, panY: panY
        )
        let pt = transform.imageToCanvas(focus)
        let fracX = viewSize.width > 0 ? pt.x / Double(viewSize.width) : 0.5
        let fracY = viewSize.height > 0 ? pt.y / Double(viewSize.height) : 0.5
        return (fracX > 0.62 && fracY < 0.42) ? .topLeading : .topTrailing
    }

    private var studioBody: some View {
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                Button(action: requestClose) {
                    Image(systemName: "xmark")
                        .font(.subheadline.bold())
                        .frame(width: 40, height: 40)
                        .background(Color.white.opacity(0.1), in: Circle())
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(text("common.close"))
                .accessibilityIdentifier("angles.close")

                Button { showTemplatePicker = true } label: {
                    HStack(spacing: 4) {
                        Text(verbatim: templateDisplayTitle).lineLimit(1)
                        if let side {
                            Text(verbatim: "· " + text(side.titleKey))
                                .foregroundStyle(.white.opacity(0.65))
                                .lineLimit(1)
                        }
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .frame(minHeight: 36)
                    .background(Color.white.opacity(0.1), in: Capsule())
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("angles.template")

                Spacer(minLength: 0)

                if manifest != nil {
                    Button {
                        showVideoAnalysisHelp = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                            .font(.body.weight(.semibold))
                            .frame(width: 40, height: 40)
                            .background(Color.white.opacity(0.1), in: Circle())
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(text("videoAnalysis.help.title"))
                    .accessibilityIdentifier("angles.studioHelp")

                    Menu {
                        Button {
                            showDualVideoCompare = true
                        } label: {
                            Label(text("angles.dual.title"), systemImage: "rectangle.split.2x1")
                        }
                        if !otherMeasuredFrames.isEmpty {
                            Button {
                                showComparison = true
                            } label: {
                                Label(text("angle_ref_compare"), systemImage: "arrow.left.arrow.right")
                            }
                        }
                        if presetlessReady || !tracks.isEmpty {
                            Button {
                                showVideoExport = true
                            } label: {
                                Label(text("angles.videoExport.title"), systemImage: "film.stack")
                            }
                        }
                        Divider()
                        Button {
                            showVideoAnalysisHelp = true
                        } label: {
                            Label(text("videoAnalysis.help.title"), systemImage: "questionmark.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.body.weight(.semibold))
                            .frame(width: 40, height: 40)
                            .background(Color.white.opacity(0.1), in: Circle())
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(text("share.button"))
                    .accessibilityIdentifier("angles.studioActions")
                }

                if draftState?.frames.isEmpty == false {
                    Button(action: attemptStudioSave) {
                        Text(text("common.save"))
                            .font(.subheadline.bold())
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(presetlessReady ? Color.mint : Color.white.opacity(0.16), in: Capsule())
                            .foregroundStyle(presetlessReady ? Color.black : Color.white)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("angles.save")
                }
            }
            if let errorText {
                studioErrorBanner(errorText)
            }
            if let progress = trackingProgress {
                HStack(spacing: 8) {
                    ProgressView(value: progress)
                        .tint(.orange)
                    Text(text("angles.track.tracking"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                    Button(text("common.cancel")) {
                        trackingTask?.cancel()
                        trackingTask = nil
                        trackingProgress = nil
                    }
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityIdentifier("angles.track.progress")
            }
            if manifest != nil && presented == nil && !editingFrame && frameLoadFailed {
                Button(text("common.retry")) {
                    frameLoadTask?.cancel()
                    frameLoadFailed = false
                    frameLoadTask = Task { await loadFrame(frameIndex) }
                }
                .frame(minHeight: 44)
            }
            studioModeStrip
            if let manifest {
                let previewAngles = draftState?.frames.first(where: { $0.anchor.frameIndex == frameIndex })?.editor.angles ?? []
                AngleFrameViewer(manifest: manifest, language: language, index: frameIndex,
                                 presented: presented, select: browseFrame, editing: editingFrame,
                                 marks: draftState?.frames.map { $0.anchor.frameIndex } ?? [],
                                 overlayAngles: previewAngles,
                                 overlayLabelFor: clinicalLabel(for:),
                                 referenceOverlay: referenceOverlay,
                                 tracks: tracks,
                                 trailMode: trailMode,
                                 selectedTrackId: selectedTrackId,
                                 trackPointMode: trackPointMode,
                                 onDirectTap: { normalized in
                                     Task { await freezeAndTap(normalizedPoint: normalized) }
                                 },
                                 onSeedTrack: { normalized in
                                     startNewTrack(atNormalized: normalized)
                                 },
                                 onDragTrack: { trackId, normalized in
                                     correctTrackPoint(trackId: trackId, normalized: normalized)
                                 },
                                 onSelectTrack: { trackId in
                                     selectedTrackId = trackId
                                 },
                                 onDragPlumb: { nx, ny in
                                     referenceOverlay.setPlumb(normalizedX: nx, normalizedY: ny)
                                 },
                                 zoom: $zoom,
                                 panX: $panX,
                                 panY: $panY,
                                 analyze: {
                                     trackPointMode = false
                                     Task { await freezeCurrentFrame() }
                                 },
                                 editor: { workspaceCanvas },
                                 dock: { studioToolDock })
                .id(manifest.sourceID)
            } else {
                workspaceCanvas
                if editingFrame {
                    if cursorEnabled { cursorPanel }
                    studioToolDock
                }
            }
            if editingFrame && manifest != nil && cursorEnabled {
                cursorPanel
            }
            if manifest != nil && !tracks.isEmpty {
                tracksChipBar
            }
            if manifest != nil, let draft = draftState, !draft.frames.isEmpty {
                AngleFrameTray(draft: draft, images: frameImages, thumbnails: frameThumbnails, formula: preset.formula,
                               selected: editingFrame ? draft.activeFrameId : nil, language: language,
                               select: editFrame, move: moveFrame,
                               delete: { confirmDialog = .deleteFrame($0) })
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .disabled(busy)
        .overlay { if busy { ProgressView().tint(.white) } }
    }

    private var studioModeStrip: some View {
        HStack(spacing: 8) {
            if editingFrame {
                if isMarking {
                    let stepLabels = drawingTool.isInclination ? ["A", "B"] : ["A", "B", "C"]
                    ForEach(stepLabels.indices, id: \.self) { i in
                        let count = activeFrameDraft?.editor.draft.points.count ?? 0
                        Text(verbatim: i < count ? "✓" : stepLabels[i])
                            .font(.caption.bold())
                            .foregroundStyle(i == count ? Color.black : Color.white)
                            .frame(width: 22, height: 22)
                            .background(i == count ? Color.mint : Color.white.opacity(0.18), in: Circle())
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: studioGuideText ?? "")
                        .font(.caption.weight(.medium))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .accessibilityIdentifier("angles.guide")
                } else if let editor = activeFrameDraft?.editor,
                          let angle = editor.angles.first(where: { $0.id == editor.selectedAngleId }) ?? editor.angles.last {
                    Text(verbatim: angle.name).font(.subheadline.bold()).lineLimit(1)
                    Text(verbatim: clinicalLabel(for: angle) ?? "—")
                        .font(.title3.bold().monospacedDigit()).foregroundStyle(.mint)
                }
                Spacer(minLength: 0)
                if manifest != nil {
                    Button(text("common.done")) { returnToVideo() }
                        .font(.caption.bold())
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(Color.mint, in: Capsule())
                        .foregroundStyle(.black)
                        .accessibilityIdentifier("angles.done")
                }
            } else {
                let badgeInfo: (symbol: String, shortKey: String, hintKey: String, tint: Color) = {
                    if trackPointMode {
                        return ("point.topleft.down.curvedto.point.bottomright.up", "videoAnalysis.dock.track", "videoAnalysis.mode.trackHint", .orange)
                    }
                    switch drawingTool {
                    case .angle3Point:
                        return ("angle", "videoAnalysis.dock.angle", "videoAnalysis.mode.angle3Hint", .mint)
                    case .inclinationHorizontal:
                        return ("arrow.left.and.right", "videoAnalysis.dock.horiz", "videoAnalysis.mode.inclHHint", .mint)
                    case .inclinationVertical:
                        return ("arrow.up.and.down", "videoAnalysis.dock.vert", "videoAnalysis.mode.inclVHint", .mint)
                    }
                }()
                HStack(spacing: 4) {
                    Image(systemName: badgeInfo.symbol).font(.caption2.bold())
                    Text(text(badgeInfo.shortKey)).font(.caption2.bold())
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(badgeInfo.tint, in: Capsule())
                Text(text(badgeInfo.hintKey))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .accessibilityIdentifier("angles.modeHint")
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 38)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var studioToolDock: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                dockToolTile(
                    symbol: "angle",
                    titleKey: "videoAnalysis.dock.angle",
                    a11yKey: "angles.tool.angle3Point",
                    active: !trackPointMode && drawingTool == .angle3Point
                ) {
                    trackPointMode = false
                    drawingTool = .angle3Point
                }
                dockToolTile(
                    symbol: "arrow.left.and.right",
                    titleKey: "videoAnalysis.dock.horiz",
                    a11yKey: "angles.tool.inclinationHorizontal",
                    active: !trackPointMode && drawingTool == .inclinationHorizontal
                ) {
                    trackPointMode = false
                    drawingTool = .inclinationHorizontal
                    if let active = activeFrameDraft, active.editor.draft.points.count >= 2 {
                        applyEditor({ $0.cancelDraft() }, frameId: active.id)
                    }
                }
                dockToolTile(
                    symbol: "arrow.up.and.down",
                    titleKey: "videoAnalysis.dock.vert",
                    a11yKey: "angles.tool.inclinationVertical",
                    active: !trackPointMode && drawingTool == .inclinationVertical
                ) {
                    trackPointMode = false
                    drawingTool = .inclinationVertical
                    if let active = activeFrameDraft, active.editor.draft.points.count >= 2 {
                        applyEditor({ $0.cancelDraft() }, frameId: active.id)
                    }
                }
                if manifest != nil {
                    dockToolTile(
                        symbol: "point.topleft.down.curvedto.point.bottomright.up",
                        titleKey: "videoAnalysis.dock.track",
                        a11yKey: "angles.track.title",
                        active: trackPointMode,
                        activeTint: .orange
                    ) {
                        if editingFrame {
                            returnToVideo()
                        }
                        trackPointMode.toggle()
                    }
                }

                Rectangle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 1, height: 30)
                    .padding(.horizontal, 2)

                dockCustomTile(
                    titleKey: "videoAnalysis.dock.plumb",
                    a11yKey: "angles.overlay.plumbVertical",
                    active: referenceOverlay.showPlumbVertical,
                    activeTint: .cyan
                ) {
                    PlumbLineIcon(vertical: true)
                } action: {
                    referenceOverlay.showPlumbVertical.toggle()
                }

                dockCustomTile(
                    titleKey: "videoAnalysis.dock.level",
                    a11yKey: "angles.overlay.plumbHorizontal",
                    active: referenceOverlay.showPlumbHorizontal,
                    activeTint: .cyan
                ) {
                    PlumbLineIcon(vertical: false)
                } action: {
                    referenceOverlay.showPlumbHorizontal.toggle()
                }

                dockToolTile(
                    symbol: "square.grid.3x3",
                    titleKey: "videoAnalysis.dock.grid",
                    a11yKey: "angles.overlay.grid",
                    active: referenceOverlay.showGrid,
                    activeTint: .cyan
                ) {
                    referenceOverlay.showGrid.toggle()
                }

                Rectangle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 1, height: 30)
                    .padding(.horizontal, 2)

                dockToolTile(
                    symbol: "magnifyingglass",
                    titleKey: "videoAnalysis.dock.loupe",
                    a11yKey: "angles.loupe",
                    active: showLoupe,
                    activeTint: .white
                ) {
                    showLoupe.toggle()
                }

                if editingFrame {
                    dockToolTile(
                        symbol: "arrow.uturn.backward",
                        titleKey: "videoAnalysis.dock.undo",
                        a11yKey: "angles.undo",
                        disabled: undoStack.isEmpty
                    ) {
                        performUndo()
                    }
                    if !isMarking {
                        dockToolTile(
                            symbol: "plus",
                            titleKey: "videoAnalysis.dock.add",
                            a11yKey: "angles.addAngle"
                        ) {
                            addingAngle = true
                            cursorTarget = nil
                            cursorDraftMarker = nil
                        }
                    } else if showsReferenceBar {
                        referenceActions
                    } else if customTemplate == nil && VisionLandmarkSuggestionPolicy.mapping(for: template) != nil && activeFrameDraft?.editor.draft.points.isEmpty == true {
                        dockToolTile(
                            symbol: "sparkles",
                            titleKey: "videoAnalysis.dock.ai",
                            a11yKey: "angles.vision.title"
                        ) {
                            openVisionSuggestions()
                        }
                    }
                    dockToolTile(
                        symbol: "slider.horizontal.3",
                        titleKey: "videoAnalysis.dock.edit",
                        a11yKey: "angles.precision"
                    ) {
                        showInspector = true
                    }
                }

                Menu {
                    if editingFrame {
                        Button(text("angles.redo"), action: performRedo).disabled(redoStack.isEmpty)
                    }
                    Toggle(text("angles.snap"), isOn: snapEnabledBinding)
                    if referenceOverlay.hasPlumb {
                        Button(text("angles.overlay.resetCenter")) {
                            referenceOverlay.resetPlumbCenter()
                        }
                    }
                    if !tracks.isEmpty {
                        Picker(text("angles.track.title"), selection: $trailMode) {
                            ForEach(AngleTrailMode.allCases, id: \.self) { mode in
                                Text(text(mode.titleKey)).tag(mode)
                            }
                        }
                    }
                    if editingFrame, let active = activeFrameDraft, !active.editor.draft.points.isEmpty {
                        Button(text("common.cancel")) {
                            applyEditor({ $0.cancelDraft() }, frameId: active.id)
                            addingAngle = false
                        }
                    }
                    if editingFrame, let active = activeFrameDraft {
                        Button(text("angles.deleteFrame"), role: .destructive) {
                            confirmDialog = .deleteFrame(active.id)
                        }.disabled(manifest == nil)
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "ellipsis")
                            .font(.subheadline.weight(.semibold))
                            .frame(height: 18)
                        Text(text("videoAnalysis.dock.more"))
                            .font(.system(size: 9.5, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 52, minHeight: 50)
                    .background(Color.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .accessibilityLabel(text("common.moreInfo"))
            }
            .padding(.horizontal, 2)
        }
        .frame(height: 54)
    }

    private func dockToolTile(
        symbol: String,
        titleKey: String,
        a11yKey: String,
        active: Bool = false,
        activeTint: Color = .mint,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        dockCustomTile(
            titleKey: titleKey,
            a11yKey: a11yKey,
            active: active,
            activeTint: activeTint,
            disabled: disabled
        ) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(height: 18)
        } action: {
            action()
        }
    }

    private func dockCustomTile<Icon: View>(
        titleKey: String,
        a11yKey: String,
        active: Bool = false,
        activeTint: Color = .mint,
        disabled: Bool = false,
        @ViewBuilder icon: () -> Icon,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                icon()
                    .frame(height: 18)
                Text(text(titleKey))
                    .font(.system(size: 9.5, weight: active ? .bold : .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .foregroundStyle(active ? Color.black : Color.white)
            .padding(.horizontal, 6)
            .frame(minWidth: 54, minHeight: 50)
            .background(
                active ? activeTint : Color.white.opacity(0.11),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(active ? Color.clear : Color.white.opacity(0.08), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.42 : 1)
        .accessibilityLabel(text(a11yKey))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var tracksChipBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tracks) { track in
                    let isSelected = track.id == selectedTrackId
                    HStack(spacing: 4) {
                        Button {
                            selectedTrackId = track.id
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(AngleColorCoding.color(fromArgb: track.colorArgb))
                                    .frame(width: 10, height: 10)
                                Text(verbatim: track.name)
                                    .font(.caption.bold())
                                    .lineLimit(1)
                            }
                            .padding(.leading, 8)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)

                        Menu {
                            Button {
                                selectedTrackId = track.id
                                retrackSelectedFromCurrentFrame()
                            } label: {
                                Label(text("angles.track.retrack"), systemImage: "arrow.triangle.2.circlepath")
                            }
                            .disabled(trackingProgress != nil)
                            Button {
                                if let idx = tracks.firstIndex(where: { $0.id == track.id }) {
                                    tracks[idx].visible.toggle()
                                }
                            } label: {
                                Label(
                                    track.visible ? text("angles.track.hide") : text("angles.track.show"),
                                    systemImage: track.visible ? "eye.slash" : "eye"
                                )
                            }
                            Button(role: .destructive) {
                                tracks.removeAll { $0.id == track.id }
                                if selectedTrackId == track.id {
                                    selectedTrackId = tracks.first?.id
                                }
                            } label: {
                                Label(text("common.delete"), systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.caption)
                                .frame(width: 30, height: 32)
                                .contentShape(Rectangle())
                        }
                    }
                    .background(isSelected ? Color.white.opacity(0.22) : Color.white.opacity(0.1), in: Capsule())
                    .overlay(Capsule().strokeBorder(isSelected ? AngleColorCoding.color(fromArgb: track.colorArgb) : .clear, lineWidth: 1.5))
                }
            }
        }
        .frame(height: 36)
        .accessibilityIdentifier("angles.tracksBar")
    }

    private func editFrame(_ frame: AngleFrameDraft) {
        guard !busy, let current = draftState,
              let selected = try? appliedOutcome(current.selectFrame(frameId: frame.id)) else { return }
        if editingFrame, frame.id == current.activeFrameId { return }
        draftState = selected
        selectFrame(frame.anchor.frameIndex)
        editingFrame = true
        resetCanvasInteraction()
        errorText = nil
    }

    private func returnToVideo() {
        guard let active = activeFrameDraft else { return }
        if !active.editor.draft.points.isEmpty {
            errorText = text("angles.completeFrame")
            return
        }
        if active.editor.angles.isEmpty { deleteFrame(active.id) }
        editingFrame = false
        errorText = nil
    }

    private func browseFrame(_ target: Int) {
        guard target != frameIndex, !busy else { return }
        if editingFrame {
            returnToVideo()
            guard !editingFrame else { return }
        }
        selectFrame(target)
    }

    // MARK: - Experimental Vision landmark suggestions (P2-7)

    private func openVisionSuggestions() {
        // Custom templates are disabled for Vision in v1: custom landmark
        // labels may diverge from the base template's joint mapping.
        guard customTemplate == nil else {
            UIAccessibility.post(
                notification: .announcement,
                argument: AppText.string("angles.vision.unsupported", language: language)
            )
            return
        }
        visionRequestToken &+= 1
        visionSide = side.map { $0 == .left ? .left : .right }
        visionSuggestion = nil
        visionErrorKey = nil
        visionBusy = false
        visionTask?.cancel()
        visionTask = nil
        showVisionSuggestions = true
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func closeVisionSuggestions() {
        visionRequestToken &+= 1
        visionTask?.cancel()
        visionTask = nil
        visionBusy = false
        showVisionSuggestions = false
    }

    private func selectVisionSide(_ side: VisionLandmarkSide) {
        guard !visionBusy else { return }
        guard visionSide != side else { return }
        // Never apply a left/right result after the choice changed.
        visionSide = side
        visionSuggestion = nil
        visionErrorKey = nil
        visionRequestToken &+= 1
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func visionErrorKey(for failure: VisionSuggestionFailure) -> String {
        switch failure {
        case .noPersonDetected: return "angles.vision.errorNoPose"
        case .multiplePeople: return "angles.vision.errorMultiplePeople"
        case .missingLandmarks: return "angles.vision.errorMissing"
        case .landmarksOutOfFrame: return "angles.vision.errorOutOfFrame"
        case .unsupportedTemplate, .requestFailed: return "angles.vision.errorVisionFailed"
        }
    }

    private func requestVisionSuggestion() {
        guard !visionBusy else { return }
        guard let side = visionSide else {
            visionErrorKey = "angles.vision.sideHint"
            return
        }
        guard let active = activeFrameDraft, let image = activeImage, let cgImage = image.cgImage else {
            visionErrorKey = "angles.vision.errorVisionFailed"
            return
        }
        guard active.editor.draft.points.isEmpty else {
            visionErrorKey = "angles.vision.draftInProgress"
            return
        }
        let frameID = active.id
        let template = self.template
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        visionRequestToken &+= 1
        let requestToken = visionRequestToken
        visionSuggestion = nil
        visionErrorKey = nil
        visionBusy = true
        visionTask?.cancel()
        visionTask = Task {
            let result = await VisionLandmarkSuggestionService().suggest(
                cgImage: cgImage,
                orientation: orientation,
                template: template,
                side: side
            )
            await MainActor.run {
                // Accept a completion only if it still belongs to the open
                // sheet, same frame/template/side and newest request token.
                guard requestToken == visionRequestToken,
                      showVisionSuggestions,
                      visionSide == side,
                      visionBusy,
                      self.template == template,
                      activeFrameDraft?.id == frameID,
                      activeFrameDraft?.editor.draft.points.isEmpty == true else { return }
                visionBusy = false
                switch result {
                case .success(let suggestion):
                    guard suggestion.side == side else {
                        visionSuggestion = nil
                        visionErrorKey = "angles.vision.errorApplyFailed"
                        return
                    }
                    visionSuggestion = suggestion
                    visionErrorKey = nil
                    UISelectionFeedbackGenerator().selectionChanged()
                case .failure(let failure):
                    visionSuggestion = nil
                    visionErrorKey = visionErrorKey(for: failure)
                }
            }
        }
    }

    /// Applies the reviewed suggestion via the pure Core application helper:
    /// all three points validate against real angle geometry (rollback is
    /// total on failure), exactly one editable angle is added and selected,
    /// and the caller pushes a single undo snapshot. Nothing is saved and the
    /// normal Save confirmation is still required.
    private func applyVisionSuggestion() {
        guard !busy else { return }
        guard let suggestion = visionSuggestion,
              let side = visionSide,
              suggestion.side == side,
              let active = activeFrameDraft,
              let original = draftState,
              active.editor.draft.points.isEmpty,
              let state = VisionLandmarkSuggestionApplication.apply(
                  points: [suggestion.a, suggestion.b, suggestion.c],
                  to: original,
                  frameId: active.id
              ) else {
            visionSuggestion = nil
            visionErrorKey = "angles.vision.errorApplyFailed"
            return
        }
        pushUndo(original)
        addingAngle = false
        self.side = side == .left ? .left : .right
        draftState = state
        savedAnalysis = nil
        errorText = nil
        snapAnnounced = false
        visionSuggestion = nil
        visionErrorKey = nil
        visionRequestToken &+= 1
        closeVisionSuggestions()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIAccessibility.post(
            notification: .announcement,
            argument: AppText.string("angles.vision.applied", language: language)
        )
    }

    private func visionSideLabel(_ side: VisionLandmarkSide) -> String {
        AppText.string(
            side == .left ? "angles.vision.sideLeft" : "angles.vision.sideRight",
            language: language
        )
    }

    private var visionSuggestionsSheet: some View {
        let supported = customTemplate == nil
            && VisionLandmarkSuggestionPolicy.mapping(for: template) != nil
        let hasDraftPoints = activeFrameDraft?.editor.draft.points.isEmpty == false
        let selectedSide = visionSide
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                    HStack(spacing: OpenJumpSpacing.sm) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(accentColor)
                        Text(verbatim: templateDisplayTitle)
                            .font(.headline)
                            .foregroundStyle(theme.onSurface)
                    }
                    Text(AppText.string("angles.vision.intro", language: language))
                        .font(.subheadline)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                    if !supported {
                        // Reachable only if a guide changes while the sheet is
                        // presented; kept as an honest dead-end explanation.
                        Text(AppText.string("angles.vision.unsupported", language: language))
                            .font(.subheadline)
                            .foregroundStyle(theme.onSurface)
                            .padding(OpenJumpSpacing.md)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                            .accessibilityIdentifier("angles.vision.unsupported")
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(AppText.string("angles.vision.side", language: language))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.onSurfaceVariant)
                            HStack(spacing: 8) {
                                ForEach(VisionLandmarkSide.allCases, id: \.self) { side in
                                    let selected = selectedSide == side
                                    Button {
                                        selectVisionSide(side)
                                    } label: {
                                        Text(verbatim: visionSideLabel(side))
                                            .font(.subheadline.weight(selected ? .semibold : .regular))
                                            .foregroundStyle(selected ? theme.onPrimary : theme.onSurface)
                                            .frame(maxWidth: .infinity, minHeight: 44)
                                            .padding(.horizontal, 8)
                                            .background(
                                                selected ? accentColor : theme.surfaceContainerHigh,
                                                in: RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(visionBusy)
                                    .accessibilityAddTraits(selected ? .isSelected : [])
                                    .accessibilityIdentifier("angles.vision.side.\(side.rawValue)")
                                }
                            }
                            if selectedSide == nil {
                                Text(AppText.string("angles.vision.sideHint", language: language))
                                    .font(.caption)
                                    .foregroundStyle(theme.onSurfaceVariant)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityIdentifier("angles.vision.sideHint")
                            }
                        }
                        if visionBusy {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text(AppText.string("angles.vision.suggest", language: language))
                                    .font(.subheadline)
                                    .foregroundStyle(theme.onSurfaceVariant)
                            }
                            .accessibilityIdentifier("angles.vision.busy")
                        }
                        if hasDraftPoints {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "info.circle.fill")
                                    .foregroundStyle(theme.onSurfaceVariant)
                                Text(AppText.string("angles.vision.draftInProgress", language: language))
                                    .font(.footnote)
                                    .foregroundStyle(theme.onSurface)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityIdentifier("angles.vision.draftBlocked")
                        }
                        if let errorKey = visionErrorKey {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(theme.error)
                                Text(AppText.string(errorKey, language: language))
                                    .font(.footnote)
                                    .foregroundStyle(theme.error)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityIdentifier("angles.vision.error")
                        }
                        if let suggestion = visionSuggestion {
                            let percent = suggestion.minimumConfidence.formatted(
                                .percent.precision(.fractionLength(0...1))
                                    .locale(state.preferences.effectiveLocale)
                            )
                            Text(verbatim: String(
                                format: AppText.string("angles.vision.confidence", language: language),
                                visionSideLabel(suggestion.side),
                                percent
                            ))
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("angles.vision.confidence")
                            if suggestion.isLowConfidence {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(theme.warning)
                                    Text(AppText.string("angles.vision.lowConfidence", language: language))
                                        .font(.footnote)
                                        .foregroundStyle(theme.onSurface)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .accessibilityIdentifier("angles.vision.lowConfidence")
                            }
                        }
                        if visionSuggestion != nil {
                            OpenJumpPrimaryButton(
                                title: AppText.string("angles.vision.apply", language: language),
                                systemImage: "checkmark.circle",
                                disabled: visionBusy || hasDraftPoints
                                    || selectedSide == nil || visionSuggestion?.side != selectedSide,
                                allowsTitleWrapping: true
                            ) {
                                applyVisionSuggestion()
                            }
                            .accessibilityIdentifier("angles.vision.apply")
                        }
                        OpenJumpPrimaryButton(
                            title: AppText.string("angles.vision.suggest", language: language),
                            systemImage: "sparkles",
                            disabled: visionBusy || hasDraftPoints || selectedSide == nil,
                            allowsTitleWrapping: true
                        ) {
                            requestVisionSuggestion()
                        }
                        .accessibilityIdentifier("angles.vision.suggest")
                    }
                }
                .padding(OpenJumpSpacing.lg)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(AppText.string("angles.vision.title", language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) {
                        closeVisionSuggestions()
                    }
                }
            }
        }
        // Always use the large detent: long localized instructions,
        // confidence rows and the Apply/Suggest actions must be visible
        // without hunting for a hidden scroll area on small screens.
        .presentationDetents([.large])
        .accessibilityIdentifier("angles.visionSheet")
    }

    private func attemptStudioSave() {
        guard !busy, let current = draftState else { return }
        switch current.finalization() {
        case .ready:
            Task { await saveAnalysis() }
        case .blocked(let blockers):
            guard let first = blockers.first else { return }
            let id: AngleFrameId
            switch first {
            case .noFrames: return
            case .missingImage(let frame), .noCompleteAngle(let frame), .pendingDraft(let frame, _):
                id = frame
            }
            if let frame = current.frame(frameId: id) { editFrame(frame) }
            errorText = AppText.string("angles.completeFrame", language: language)
            impact(.rigid)
        }
    }

    /// Root-presented sheets/alerts cannot be triggered while the Precision
    /// sheet is still on screen. Queue them and present after dismissal.
    private func handleInspectorDismissal() {
        if let target = pendingRenameTarget {
            pendingRenameTarget = nil
            renameText = pendingRenameText
            renameTarget = target
        } else if pendingCompare {
            pendingCompare = false
            showComparison = true
        }
    }

    private func requestRename(_ angle: OpenJumpCore.Angle) {
        if showInspector {
            pendingRenameTarget = angle.id
            pendingRenameText = angle.name
            showInspector = false
        } else {
            renameText = angle.name
            renameTarget = angle.id
        }
    }

    private func studioErrorBanner(_ text: String) -> some View {
        HStack(spacing: OpenJumpSpacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(verbatim: text)
                .font(.footnote)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("angles.error")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 10)
    }

    @ViewBuilder
    private func mobilityContextCard(
        _ context: MobilityAngleEditorContext,
        compact: Bool = false
    ) -> some View {
        let testName = AppText.string("mobility.test.\(context.test.rawValue)", language: language)
        // Show the template currently selected in the editor once a draft is
        // active (the user may switch guides); before import show the
        // preselected test template.
        let templateTitle = activeFrameDraft == nil
            ? AppText.string(context.template.titleKey, language: language)
            : templateDisplayTitle
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
                Image(systemName: "figure.flexibility")
                    .foregroundStyle(accentColor)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: String(
                        format: AppText.string("angles.mobility.contextTitle", language: language),
                        locale: state.preferences.effectiveLocale,
                        arguments: [testName]
                    ))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                    if let athleteName = context.athleteName, !athleteName.isEmpty {
                        Text(verbatim: "\(athleteName) · \(templateTitle)")
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                    } else {
                        Text(verbatim: templateTitle)
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                }
                Spacer(minLength: 0)
                if compact {
                    // Keep the test's visual guide visible in studio mode
                    // without taking canvas height: compact static thumbnail.
                    GuideArtwork(scene: context.test.rawValue)
                        .frame(width: 92, height: 51)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                }
                Image(systemName: "link")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.primary)
                    .accessibilityHidden(true)
            }
            if !compact {
                MobilityMotionGuide(test: context.test, language: language)
                    .frame(maxHeight: 160)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("angles.mobility.guide")
            }
            Text(AppText.string("angles.mobility.contextBody", language: language))
                .font(.caption)
                .foregroundStyle(theme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(compact ? 2 : nil)
        }
        .padding(OpenJumpSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surfaceContainerLow, in: RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OpenJumpRadius.lg, style: .continuous)
                .stroke(theme.outlineVariant.opacity(0.35), lineWidth: 1)
        )
        .padding(.horizontal, compact ? 10 : 0)
        .accessibilityIdentifier("angles.mobility.context")
    }

    private func landmarkLabel(for marker: AngleMarker) -> String? {
        guard let guide = resolvedGuide else { return nil }
        switch marker {
        case .a: return guideText(guide.landmarkA)
        case .b: return guideText(guide.landmarkB)
        case .c: return guideText(guide.landmarkC)
        }
    }

    private var studioGuideText: String? {
        guard let active = activeFrameDraft else { return nil }
        let draftCount = active.editor.draft.points.count
        let locale = state.preferences.effectiveLocale
        if drawingTool.isInclination {
            let axisText = AppText.string(
                drawingTool == .inclinationHorizontal ? "angle_ref_horizontal" : "angle_ref_vertical",
                language: language
            )
            return String(
                format: AppText.string("angles.tool.guide2Step", language: language),
                locale: locale,
                min(draftCount + 1, 2),
                axisText
            )
        }
        let marker: AngleMarker
        switch min(draftCount, 2) {
        case 0: marker = .a
        case 1: marker = .b
        default: marker = .c
        }
        if resolvedGuide == nil {
            return String(
                format: AppText.string("angle_workspace_guidance", language: language),
                locale: locale,
                marker.rawValue
            )
        }
        guard let landmark = landmarkLabel(for: marker) else {
            // Custom template based on `.free` without a label for this point:
            // show generic workspace guidance rather than inventing a landmark.
            return String(
                format: AppText.string("angle_workspace_guidance", language: language),
                locale: locale,
                marker.rawValue
            )
        }
        return String(
            format: AppText.string("angle_placement_hint_guided", language: language),
            locale: locale,
            marker.rawValue,
            min(draftCount + 1, 3),
            landmark
        )
    }

    private var loupeFocusImagePoint: AnglePoint? {
        if let placingPreviewPoint { return placingPreviewPoint }
        if cursorEnabled, let cursorPoint { return cursorPoint }
        if case .angle(let id, let marker) = dragging,
           let angle = activeFrameDraft?.editor.angles.first(where: { $0.id == id }) {
            switch marker {
            case .a: return angle.markers.a
            case .b: return angle.markers.b
            case .c: return angle.markers.c
            }
        }
        if case .track(let trackId) = dragging,
           let active = activeFrameDraft,
           let geometry = activeGeometry,
           let pt = tracks.first(where: { $0.id == trackId })?
               .interpolatedNormalizedPoint(atPtsUs: active.anchor.sourcePtsUs) {
            return AnglePoint(x: pt.x * Double(geometry.width), y: pt.y * Double(geometry.height))
        }
        if let selectedId = activeFrameDraft?.editor.selectedAngleId,
           let angle = activeFrameDraft?.editor.angles.first(where: { $0.id == selectedId }) {
            return angle.markers.b
        }
        return activeFrameDraft?.editor.draft.points.last
    }

    @ViewBuilder
    private func studioLoupeOverlay(viewSize: CGSize) -> some View {
        if showLoupe || dragUndoBase != nil || placingPreviewPoint != nil,
           let image = activeImage, let geometry = activeGeometry {
            let transform = AngleViewportTransform(
                geometry: geometry,
                canvasWidth: Double(viewSize.width),
                canvasHeight: Double(viewSize.height),
                zoom: zoom, panX: panX, panY: panY
            )
            let focus = loupeFocusImagePoint
                ?? AnglePoint(x: Double(geometry.width) / 2, y: Double(geometry.height) / 2)
            let canvasPoint = transform.imageToCanvas(focus)
            AngleLoupeOverlay(
                image: image,
                displayedRect: transform.displayedRect,
                focusCanvas: CGPoint(x: canvasPoint.x, y: canvasPoint.y)
            )
            .padding(8)
            .allowsHitTesting(false)
            .accessibilityIdentifier("angles.loupeOverlay")
        }
    }

    private func studioToolButton(
        _ symbol: String,
        labelKey: String,
        disabled: Bool = false,
        active: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.white)
                .frame(width: 44, height: 44)
                .background(active ? accentColor : Color.white.opacity(0.16), in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.55 : 1)
        .accessibilityLabel(AppText.string(labelKey, language: language))
        .accessibilityIdentifier("angles.tool.\(labelKey)")
    }

    // MARK: Reference actions (Horizontal / Vertical / Reuse BC)

    private var showsReferenceBar: Bool {
        guard let active = activeFrameDraft else { return false }
        return active.editor.draft.points.count == 2
    }

    private var referenceActions: some View {
        Menu {
            if activeAutoAxis != .none {
                Button(text("angles.applyAxis")) { applyAutoAxis() }
            } else {
                Button(text("angle_ref_horizontal")) { placeReference(horizontal: true, reuse: nil) }
                Button(text("angle_ref_vertical")) { placeReference(horizontal: false, reuse: nil) }
                ForEach(otherReferenceAngles, id: \.id) { item in
                    Button(item.label) { placeReference(horizontal: false, reuse: item.markers) }
                }
            }
        } label: {
            Image(systemName: "ruler").frame(width: 44, height: 44)
                .background(Color.white.opacity(0.16), in: Circle()).contentShape(Rectangle())
        }
        .accessibilityLabel(text("angles.applyAxis"))
        .accessibilityIdentifier("angles.referenceActions")
    }

    private var otherReferenceAngles: [(id: String, label: String, markers: AngleMarkers)] {
        var items: [(id: String, label: String, markers: AngleMarkers)] = []
        for frame in otherMeasuredFrames {
            let frameText = editorFrameLabel(frame)
            for angle in frame.editor.angles {
                let label = String(
                    format: AppText.string("angle_ref_reuse", language: language),
                    locale: state.preferences.effectiveLocale,
                    "\(frameText) · \(angle.name)"
                )
                items.append((id: "\(frame.id.value)-\(angle.id.value)", label: label, markers: angle.markers))
            }
        }
        return items
    }

    private func editorFrameLabel(_ frame: AngleFrameDraft) -> String {
        String(
            format: AppText.string("angle_multi_frame_frame_label", language: language),
            locale: state.preferences.effectiveLocale,
            frame.anchor.frameIndex + 1
        )
    }

    private func placeReference(horizontal: Bool, reuse: AngleMarkers?) {
        guard let active = activeFrameDraft,
              active.editor.draft.points.count == 2,
              let geometry = activeGeometry else { return }
        let points = active.editor.draft.points
        guard let endpoint = AngleReferenceGeometry.endpoint(
            a: points[0], b: points[1], horizontal: horizontal,
            reuse: reuse, geometry: geometry
        ) else {
            impact(.rigid)
            return
        }
        let confirmation = AngleFrameConfirmation(frame: active.anchor, generation: generation, paused: true)
        if applyEditorOutcome(
            active.editor.placePoint(point: endpoint, confirmation: confirmation),
            frameId: active.id
        ) {
            impact(.medium)
        }
    }

    // MARK: Studio sheets

    private func selectTemplate(_ selected: AnglePlacementTemplate) {
        guard !busy else { return }
        let changed = customTemplate != nil || template != selected
        customTemplate = nil
        template = selected
        preset = selected.suggestedPreset
        if selected != .free { drawingTool = .angle3Point }
        // Templates are saved by key/generation: changing the selected template
        // after a save dirties it, but manager renames/guide refreshes of the
        // same custom template (loadCustomTemplates) do not.
        if changed, savedAnalysis != nil { savedAnalysis = nil }
        showTemplatePicker = false
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func selectCustomTemplate(_ selected: AngleCustomTemplate) {
        guard !busy else { return }
        let changed = customTemplate?.id != selected.id || template != (selected.baseTemplate ?? .free)
        customTemplate = selected
        template = selected.baseTemplate ?? .free
        preset = selected.defaultPreset
        if selected.baseTemplate != nil && selected.baseTemplate != .free { drawingTool = .angle3Point }
        if changed, savedAnalysis != nil { savedAnalysis = nil }
        showTemplatePicker = false
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func loadCustomTemplates() async {
        guard let store = state.store else { return }
        let loaded = (try? await store.angleTemplates(includeArchived: true)) ?? []
        customTemplates = loaded
        // Keep a selected custom template in sync when edited in the manager
        // (rename/base/labels); archived templates still resolve. A deleted
        // template stays as a local snapshot until the draft ends so the
        // current measurements preserve their key; future reads show fallback.
        if let selected = customTemplate, let updated = loaded.first(where: { $0.id == selected.id }) {
            customTemplate = updated
            if template != (updated.baseTemplate ?? .free) {
                template = updated.baseTemplate ?? .free
            }
        }
    }

    private func builtInTemplateRow(_ item: AnglePlacementTemplate) -> some View {
        let isSelected = customTemplate == nil && item == template
        return Button {
            selectTemplate(item)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    if let scene = item.artwork { GuideArtwork(scene: scene).frame(width: 86) }
                    Text(AppText.string(item.titleKey, language: language))
                        .font(.subheadline.weight(isSelected ? .bold : .semibold))
                        .foregroundStyle(theme.onSurface)
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(accentColor)
                    }
                }
                if let guide = item.guide {
                    Text(String(
                        format: AppText.string("angle_template_landmarks_abc", language: language),
                        locale: state.preferences.effectiveLocale,
                        AppText.string(guide.landmarkAKey, language: language),
                        AppText.string(guide.landmarkBKey, language: language),
                        AppText.string(guide.landmarkCKey, language: language)
                    ))
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                    if isSelected {
                        Text(AppText.string(guide.setupKey, language: language))
                            .font(.caption2)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text(AppText.string("angle_template_free_guide", language: language))
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("angles.template.option.\(item.key)")
    }

    private func customTemplateRow(_ item: AngleCustomTemplate) -> some View {
        let isSelected = customTemplate?.id == item.id
        // Include the row's own snapshot so a deleted-but-selected draft
        // template still shows the overrides the draft is actually using.
        let resolved = AngleTemplateCatalog(templates: customTemplates + [item])
            .resolve(item.templateKey)
        return Button {
            selectCustomTemplate(item)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(verbatim: item.name)
                        .font(.subheadline.weight(isSelected ? .bold : .semibold))
                        .foregroundStyle(theme.onSurface)
                        .lineLimit(2)
                    if item.archivedAt != nil {
                        Text(AppText.string("angles.templates.archived", language: language))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(theme.surfaceContainerHigh, in: Capsule())
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(accentColor)
                    }
                }
                if let guide = resolved.guide {
                    let a = guideText(guide.landmarkA) ?? "—"
                    let b = guideText(guide.landmarkB) ?? "—"
                    let c = guideText(guide.landmarkC) ?? "—"
                    Text(String(
                        format: AppText.string("angle_template_landmarks_abc", language: language),
                        locale: state.preferences.effectiveLocale,
                        a, b, c
                    ))
                    .font(.caption)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                    if isSelected, let setup = guideText(guide.setup) {
                        Text(verbatim: setup)
                            .font(.caption2)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text(AppText.string("angle_template_free_guide", language: language))
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let baseTitle = AppText.string((item.baseTemplate ?? .free).titleKey, language: language)
                let presetTitle = AppText.string(item.defaultPreset.titleKey, language: language)
                Text("\(baseTitle) · \(presetTitle)")
                    .font(.caption2)
                    .foregroundStyle(theme.onSurfaceVariant)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("angles.template.option.custom.\(item.id.uuidString)")
    }

    private var templatePickerSheet: some View {
        let activeCustom = customTemplates.filter { $0.archivedAt == nil }
        // Show the selected template even when it was archived or (for an
        // unsaved draft) deleted from the manager: the draft keeps its key
        // snapshot until the draft ends.
        let selectedNotInActive = customTemplate.flatMap { selected in
            activeCustom.contains(where: { $0.id == selected.id }) ? nil : selected
        }
        return NavigationStack {
            List {
                Section {
                    ForEach(AnglePlacementTemplate.allCases) { item in
                        builtInTemplateRow(item)
                    }
                } header: {
                    Text(AppText.string("angle_template_dialog_title", language: language))
                } footer: {
                    Text(AppText.string("angle_template_notice_no_inference", language: language))
                        .font(.caption2)
                        .foregroundStyle(theme.onSurfaceVariant)
                }
                Section {
                    if activeCustom.isEmpty && selectedNotInActive == nil {
                        Text(AppText.string("angles.templates.empty", language: language))
                            .font(.footnote)
                            .foregroundStyle(theme.onSurfaceVariant)
                    } else {
                        ForEach(activeCustom) { item in
                            customTemplateRow(item)
                        }
                        if let selectedNotInActive {
                            customTemplateRow(selectedNotInActive)
                        }
                    }
                } header: {
                    Text(AppText.string("angles.templates.my", language: language))
                } footer: {
                    Text(AppText.string("angles.templates.notice", language: language))
                        .font(.caption2)
                        .foregroundStyle(theme.onSurfaceVariant)
                }
                Section {
                    Button {
                        showTemplateManager = true
                    } label: {
                        Label(AppText.string("angles.templates.manage", language: language), systemImage: "slider.horizontal.3")
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("angles.templates.manage")
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(AppText.string("angle_template_dialog_title", language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) {
                        showTemplatePicker = false
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showTemplateManager = true
                    } label: {
                        Label(AppText.string("angles.templates.manage", language: language), systemImage: "slider.horizontal.3")
                    }
                    .accessibilityIdentifier("angles.templates.manageToolbar")
                }
            }
            .task { await loadCustomTemplates() }
            .sheet(isPresented: $showTemplateManager) {
                AngleTemplatesView(state: state) {
                    Task { await loadCustomTemplates() }
                }
            }
        }
        .accessibilityIdentifier("angles.templateSheet")
    }

    private var inspectorSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    templateSummaryCard
                    OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                            HStack {
                                Label(AppText.string("angles.cursor", language: language), systemImage: "scope")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.onSurface)
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { cursorEnabled },
                                    set: { enabled in
                                        cursorEnabled = enabled
                                        if enabled {
                                            cursorTarget = nil
                                            cursorDraftMarker = nil
                                            if cursorPoint == nil, let geometry = activeGeometry {
                                                cursorPoint = AngleAccessibleCursor.centered(geometry: geometry)
                                            }
                                            showInspector = false
                                        } else {
                                            cursorTarget = nil
                                            cursorDraftMarker = nil
                                        }
                                    }
                                ))
                                .labelsHidden()
                                .tint(accentColor)
                                .accessibilityLabel(AppText.string("angles.cursor", language: language))
                            }
                            if let active = activeFrameDraft, !active.editor.draft.points.isEmpty {
                                HStack(spacing: OpenJumpSpacing.sm) {
                                    Text(AppText.string("angles.adjustDraft", language: language))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.onSurfaceVariant)
                                    Spacer(minLength: 0)
                                    ForEach(Array(active.editor.draft.points.indices), id: \.self) { index in
                                        let marker: AngleMarker = index == 0 ? .a : .b
                                        Button(marker.rawValue) {
                                            cursorEnabled = true
                                            cursorTarget = nil
                                            cursorDraftMarker = marker
                                            cursorPoint = active.editor.draft.points[index]
                                            showInspector = false
                                            impact(.light)
                                        }
                                        .buttonStyle(.bordered)
                                        .font(.caption.bold())
                                        .frame(minWidth: 44, minHeight: 44)
                                        .tint(cursorDraftMarker == marker ? accentColor : nil)
                                        .accessibilityIdentifier("angles.cursorDraft.\(marker.rawValue)")
                                    }
                                }
                                Button(role: .destructive) {
                                    applyEditor({ $0.cancelDraft() }, frameId: active.id)
                                    impact(.light)
                                } label: {
                                    Label(AppText.string("angles.cancelDraft", language: language), systemImage: "xmark.circle")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("angles.cancelDraft")
                            }
                        }
                    }
                    inspectorSection
                }
                .padding()
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(AppText.string("angles.precision", language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) {
                        showInspector = false
                    }
                }
            }
        }
        .accessibilityIdentifier("angles.inspectorSheet")
    }

    @ViewBuilder
    private var templateSummaryCard: some View {
        if let guide = resolvedGuide, let labels = guideLandmarkLabels {
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    HStack(spacing: 6) {
                        Image(systemName: "ruler").foregroundStyle(accentColor)
                        Text(verbatim: templateDisplayTitle)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onSurface)
                    Text(String(
                        format: AppText.string("angle_template_landmarks_abc", language: language),
                        locale: state.preferences.effectiveLocale,
                        labels.a, labels.b, labels.c
                    ))
                    .font(.footnote)
                    .foregroundStyle(theme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                    if let setup = guideText(guide.setup) {
                        Text(verbatim: setup)
                            .font(.caption)
                            .foregroundStyle(theme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(AppText.string("angle_template_notice_no_inference", language: language))
                        .font(.caption2)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    HStack(spacing: 6) {
                        Image(systemName: "ruler").foregroundStyle(accentColor)
                        Text(verbatim: templateDisplayTitle)
                    }
                    .font(.subheadline.weight(.semibold))
                    Text(AppText.string("angle_template_free_guide", language: language))
                        .font(.footnote)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var editorComparisonSheet: some View {
        let frames = draftState?.frames.compactMap { frame -> AngleReviewFrame? in
            guard !frame.editor.angles.isEmpty else { return nil }
            let image: UIImage? = frameImages[frame.id] ?? {
                guard let token = frame.image?.token,
                      let store = imageStore,
                      let data = try? store.read(key: token) else { return nil }
                return UIImage(data: data)
            }()
            guard let image, let cg = image.cgImage else { return nil }
            return AngleReviewFrame(id: "\(frame.id.value)", frameIndex: frame.anchor.frameIndex, image: image,
                size: CGSize(width: cg.width, height: cg.height), angles: frame.editor.angles,
                ptsUs: frame.anchor.sourcePtsUs)
        } ?? []
        return AngleComparisonSheet(language: language, sections: editorComparisonSections,
                                    frames: frames, formula: preset.formula)
    }

    private var editorComparisonSections: [AngleComparisonSection] {
        guard let active = activeFrameDraft,
              let selectedId = active.editor.selectedAngleId,
              let selected = active.editor.angles.first(where: { $0.id == selectedId }),
              let baseline = AngleClinicalMath.evaluate(angle: selected, formula: preset.formula) else {
            return []
        }
        let locale = state.preferences.effectiveLocale
        func readingText(_ reading: AngleClinicalReading) -> String {
            let rounded = AngleComparisonMath.roundedDisplayDegrees(reading.displayDegrees)
                ?? reading.displayDegrees
            return rounded.formatted(
                .number.precision(.fractionLength(0...1)).locale(locale)
            ) + "°"
        }
        var entries: [AngleComparisonEntry] = []
        for frame in otherMeasuredFrames {
            for angle in frame.editor.angles where angle.name == selected.name {
                guard let reading = AngleClinicalMath.evaluate(angle: angle, formula: preset.formula) else { continue }
                entries.append(AngleComparisonEntry(
                    id: "\(frame.id.value)-\(angle.id.value)",
                    label: "\(editorFrameLabel(frame)) · \(angle.name)",
                    valueText: readingText(reading),
                    deltaText: AngleComparisonMath.delta(
                        baselineDegrees: baseline.displayDegrees,
                        otherDegrees: reading.displayDegrees
                    ).flatMap { comparisonDelta($0, locale: locale) }
                ))
            }
        }
        return [AngleComparisonSection(
            id: "\(active.id.value)-\(selected.id.value)",
            baselineLabel: "\(editorFrameLabel(active)) · \(selected.name)",
            baselineText: readingText(baseline),
            entries: entries
        )]
    }

    private var athleteName: String? {
        guard let ownerID = savedAnalysis?.ownerID else { return nil }
        return state.athletes.first { $0.id == ownerID }?.name
    }

    // MARK: Import / scrub / freeze

    private func selectFrame(_ target: Int) {
        guard let manifest, manifest.frames.indices.contains(target), target != frameIndex else { return }
        frameLoadFailed = false
        frameIndex = target
        let shouldCoalesce = frameLoadTask != nil
        frameLoadTask?.cancel()
        frameLoadTask = Task {
            if shouldCoalesce {
                // Show a fast relaxed-tolerance preview while scrubbing continuously,
                // then settle to the exact full-resolution frame after 80 ms.
                if let preview = try? await videoService.previewFrame(manifest: manifest, index: target),
                   !Task.isCancelled, frameIndex == target, preview.sourceID == video?.id {
                    errorText = nil
                    frameLoadFailed = false
                    presented = preview
                }
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            }
            await loadFrame(target)
            if !Task.isCancelled { frameLoadTask = nil }
        }
    }

    private func loadFrame(_ index: Int) async {
        guard let manifest, manifest.frames.indices.contains(index) else { return }
        do {
            let loaded = try await videoService.frame(manifest: manifest, index: index)
            guard !Task.isCancelled, frameIndex == index, loaded.sourceID == video?.id,
                  loaded.index == index else { return }
            errorText = nil
            frameLoadFailed = false
            presented = loaded
            Task(priority: .utility) {
                await videoService.prefetchNeighbors(manifest: manifest, around: index)
            }
        } catch {
            if !Task.isCancelled, frameIndex == index, manifest.sourceID == video?.id {
                presented = nil
                frameLoadFailed = true
                errorText = AppText.string("jumps.error.frame", language: language)
            }
        }
    }

    private func startImportVideo(_ importer: @escaping () async throws -> ImportedJumpVideo) {
        importTask?.cancel()
        importTask = Task {
            await importVideo(importer)
            importTask = nil
        }
    }

    private func cancelImport() {
        importTask?.cancel()
        importTask = nil
        busy = false
        importProgress = nil
    }

    private func importVideo(_ importer: @escaping () async throws -> ImportedJumpVideo) async {
        guard !busy else { return }
        busy = true
        importProgress = nil
        defer {
            busy = false
            importProgress = nil
        }
        do {
            let imported = try await importer()
            defer { if video?.id != imported.id { imported.dispose() } }
            guard !Task.isCancelled else { return }
            let indexed = try await videoService.inspect(imported)
            guard !Task.isCancelled else { return }
            let defaults = try AngleEditorDefaults(
                namePrefix: AppText.string("angles.defaultNamePrefix", language: language),
                colorArgb: AngleColorCoding.okabePaletteARGB[0],
                colorPalette: AngleColorCoding.okabePaletteARGB
            )
            let newState = try AngleAnalysisDraftState.initial(
                sourceIdentity: imported.id.uuidString, generation: Int64.random(in: 1...Int64.max), defaults: defaults
            )
            await cleanupDraftImages(except: persistedImageKeys)
            trackingTask?.cancel()
            trackingTask = nil
            trackingProgress = nil
            tracks = []
            selectedTrackId = nil
            trackPointMode = false
            trackCounter = 1
            frameLoadTask?.cancel()
            frameLoadTask = nil
            presented = nil
            frameLoadFailed = false
            video?.dispose()
            video = imported
            manifest = indexed
            draftState = newState
            sessionKey = mobilityContext.map {
                MobilityAngleLink.sessionKey(evaluationID: $0.evaluationID)
            } ?? UUID().uuidString
            editingFrame = false
            originSessionKey = nil
            nextFrameCounter = 1
            saveRevision = 0
            savedAnalysis = nil
            // Persisted keys from earlier saves in this editor session stay
            // tracked (and on disk) across imports; only draft-only images
            // were cleaned above.
            frameImages = [:]
            frameThumbnails = [:]
            storedImageMeta = [:]
            frameIndex = 0
            showInspector = false
            resetCanvasInteraction()
            errorText = nil
            await loadFrame(0)
        } catch is CancellationError {
            return
        } catch {
            errorText = AppText.string(
                JumpVideoImporter.errorKey(for: error, fallback: "jumps.error.video"),
                language: language
            )
        }
    }

    /// Render to standard opaque sRGB capped at 1920 px max edge so 4K/HDR/P3
    /// video frames always encode safely under PrivateAngleImageStore's 16 MB limit.
    nonisolated private static func normalizedFrameImage(from cgImage: CGImage) -> UIImage {
        if cgImage.width <= 1920 && cgImage.height <= 1920,
           cgImage.colorSpace?.name == CGColorSpace.sRGB,
           (cgImage.alphaInfo == .none || cgImage.alphaInfo == .noneSkipFirst || cgImage.alphaInfo == .noneSkipLast) {
            return UIImage(cgImage: cgImage)
        }
        let srcW = CGFloat(cgImage.width)
        let srcH = CGFloat(cgImage.height)
        let maxEdge: CGFloat = 1920
        let scaleFactor = min(1.0, maxEdge / max(srcW, srcH, 1))
        let targetSize = CGSize(
            width: max(1, (srcW * scaleFactor).rounded()),
            height: max(1, (srcH * scaleFactor).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let raw = UIImage(cgImage: cgImage)
        return renderer.image { _ in
            raw.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    nonisolated private static func thumbnailImage(from image: UIImage, maxEdge: CGFloat = 120) -> UIImage {
        let srcW = image.size.width
        let srcH = image.size.height
        guard srcW > maxEdge || srcH > maxEdge, srcW > 0, srcH > 0 else { return image }
        let scaleFactor = min(1.0, maxEdge / max(srcW, srcH, 1))
        let targetSize = CGSize(
            width: max(1, (srcW * scaleFactor).rounded()),
            height: max(1, (srcH * scaleFactor).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    nonisolated private static func encodePNG(_ cgImage: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private func ensureImageStore() throws -> PrivateAngleImageStore {
        if let imageStore { return imageStore }
        let created = try PrivateAngleImageStore.defaultStore()
        imageStore = created
        return created
    }

    private func importStill(_ item: PhotosPickerItem) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw StoreError.invalidMeasurement
            }
            let image = await Task.detached(priority: .userInitiated) {
                ImageDownsampleCache.decode(data: data, maxPixel: 1920)
            }.value
            guard let cgImage = image?.cgImage else { throw StoreError.invalidMeasurement }
            let source = UUID().uuidString
            let draft = try AngleAnalysisDraftState.initial(
                sourceIdentity: source, generation: Int64.random(in: 1...Int64.max),
                defaults: AngleEditorDefaults(namePrefix: text("angles.defaultNamePrefix"),
                    colorArgb: AngleColorCoding.okabePaletteARGB[0],
                    colorPalette: AngleColorCoding.okabePaletteARGB))
            await cleanupDraftImages(except: persistedImageKeys)
            trackingTask?.cancel()
            trackingTask = nil
            trackingProgress = nil
            tracks = []
            selectedTrackId = nil
            trackPointMode = false
            trackCounter = 1
            frameLoadTask?.cancel()
            frameLoadTask = nil
            presented = nil
            frameLoadFailed = false
            video?.dispose()
            video = nil
            manifest = nil
            frameIndex = 0
            frameImages = [:]
            frameThumbnails = [:]
            storedImageMeta = [:]
            nextFrameCounter = 1
            saveRevision = 0
            originSessionKey = nil
            savedAnalysis = nil
            showInspector = false
            sessionKey = mobilityContext.map {
                MobilityAngleLink.sessionKey(evaluationID: $0.evaluationID)
            } ?? UUID().uuidString
            errorText = nil
            try await addImage(cgImage, index: 0, ptsUs: 0, to: draft)
        } catch {
            errorText = text("angles.imageDamaged")
        }
    }

    private func freezeCurrentFrame() async {
        guard !busy else { return }
        guard let manifest, let presented, let video,
              presented.index == frameIndex, presented.sourceID == video.id,
              let currentDraft = draftState,
              manifest.frames.indices.contains(frameIndex) else { return }
        let frame = manifest.frames[frameIndex]
        errorText = nil

        // If this exact frame is already frozen, just select it cleanly.
        if let existing = currentDraft.frames.first(where: {
            $0.anchor.frameIndex == frame.index && $0.anchor.sourcePtsUs == frame.ptsUs
        }) {
            if let selected = try? appliedOutcome(currentDraft.selectFrame(frameId: existing.id)) {
                draftState = selected
            }
            resetCanvasInteraction()
            editingFrame = true
            return
        }

        busy = true
        defer { busy = false }
        do {
            let exactImage: CGImage
            if presented.isPreview {
                let exact = try await videoService.frame(manifest: manifest, index: frame.index)
                guard exact.sourceID == video.id, frameIndex == frame.index else { return }
                self.presented = exact
                exactImage = exact.image
            } else {
                exactImage = presented.image
            }
            try await addImage(exactImage, index: frame.index, ptsUs: frame.ptsUs, to: currentDraft)
        } catch {
            errorText = displayError(error, language: language)
        }
    }

    private func startNewTrack(atNormalized point: AnglePoint) {
        guard let manifest, manifest.frames.indices.contains(frameIndex) else { return }
        guard tracks.count < 3 else {
            errorText = text("angles.track.limitReached")
            return
        }
        trackingTask?.cancel()
        errorText = nil
        let seedFrame = manifest.frames[frameIndex]
        let palette = AngleColorCoding.okabePaletteARGB
        let color = palette[(trackCounter - 1) % palette.count]
        let name = String(
            format: text("angles.track.defaultName"),
            locale: state.preferences.effectiveLocale,
            trackCounter
        )
        trackCounter += 1
        let seedSample = AngleTrackedSample(
            frameIndex: seedFrame.index,
            ptsUs: seedFrame.ptsUs,
            normalizedX: point.x,
            normalizedY: point.y,
            confidence: 1.0,
            isManual: true
        )
        let newTrack = AnglePointTrack(
            name: name,
            colorArgb: color,
            visible: true,
            samples: [seedSample]
        )
        tracks.append(newTrack)
        selectedTrackId = newTrack.id
        trackPointMode = false
        runTracker(for: newTrack.id, seedNormalized: point, startFrameIndex: seedFrame.index, seedPtsUs: seedFrame.ptsUs)
    }

    private func correctTrackPoint(trackId: UUID, normalized: AnglePoint) {
        guard let manifest, manifest.frames.indices.contains(frameIndex),
              let idx = tracks.firstIndex(where: { $0.id == trackId }) else { return }
        let frame = manifest.frames[frameIndex]
        tracks[idx].setManualPoint(
            frameIndex: frame.index,
            ptsUs: frame.ptsUs,
            normalizedX: normalized.x,
            normalizedY: normalized.y
        )
        selectedTrackId = trackId
    }

    private func retrackSelectedFromCurrentFrame() {
        guard let manifest, manifest.frames.indices.contains(frameIndex),
              let trackId = selectedTrackId,
              let track = tracks.first(where: { $0.id == trackId }) else { return }
        let frame = manifest.frames[frameIndex]
        guard let seed = track.interpolatedNormalizedPoint(atPtsUs: frame.ptsUs)
            ?? track.sample(atFrameIndex: frame.index)?.normalizedPoint else { return }
        runTracker(for: trackId, seedNormalized: seed, startFrameIndex: frame.index, seedPtsUs: frame.ptsUs)
    }

    private func runTracker(
        for trackId: UUID,
        seedNormalized: AnglePoint,
        startFrameIndex: Int,
        seedPtsUs: Int64
    ) {
        guard let manifest else { return }
        trackingTask?.cancel()
        trackingProgress = 0
        let url = manifest.video.url
        let frameTimes = manifest.frames.map(\.ptsUs)
        trackingTask = Task(priority: .userInitiated) {
            let tracker = EncoderVideoTracker()
            do {
                let tracked = try await tracker.trackFreePoint(
                    url: url,
                    seedNormalized: seedNormalized,
                    seedPtsUs: seedPtsUs,
                    frameTimesUs: frameTimes,
                    progress: { value in
                        Task { @MainActor in
                            guard !Task.isCancelled else { return }
                            guard let current = trackingProgress else { return }
                            if value >= 1.0 || abs(current - value) >= 0.02 {
                                trackingProgress = value
                            }
                        }
                    }
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    if let idx = tracks.firstIndex(where: { $0.id == trackId }) {
                        tracks[idx].mergeTrackedTail(tracked, fromFrameIndex: startFrameIndex)
                    }
                    trackingProgress = nil
                    trackingTask = nil
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
            } catch is CancellationError {
                await MainActor.run {
                    trackingProgress = nil
                    trackingTask = nil
                }
            } catch {
                await MainActor.run {
                    trackingProgress = nil
                    trackingTask = nil
                    errorText = text("jumps.error.video")
                }
            }
        }
    }

    private func freezeAndTap(normalizedPoint: AnglePoint) async {
        guard !busy, let manifest, let presented, let video,
              presented.index == frameIndex, presented.sourceID == video.id,
              let currentDraft = draftState,
              manifest.frames.indices.contains(frameIndex) else { return }
        let frame = manifest.frames[frameIndex]
        errorText = nil

        if let existing = currentDraft.frames.first(where: {
            $0.anchor.frameIndex == frame.index && $0.anchor.sourcePtsUs == frame.ptsUs
        }) {
            if let selected = try? appliedOutcome(currentDraft.selectFrame(frameId: existing.id)) {
                draftState = selected
            }
            resetCanvasInteraction(resetZoom: false)
            editingFrame = true
            if let active = activeFrameDraft,
               let geometry = activeGeometry,
               AngleWorkspace.acceptsPoint(
                   completed: active.editor.angles.count,
                   pending: active.editor.draft.points.count,
                   adding: addingAngle
               ) {
                let target = AnglePoint(
                    x: normalizedPoint.x * Double(max(1, geometry.width - 1)),
                    y: normalizedPoint.y * Double(max(1, geometry.height - 1))
                )
                _ = placePointWithActiveTool(point: target, in: active, geometry: geometry)
            }
            return
        }

        busy = true
        var freezeSucceeded = false
        do {
            let exactImage: CGImage
            if presented.isPreview {
                let exact = try await videoService.frame(manifest: manifest, index: frame.index)
                guard exact.sourceID == video.id, frameIndex == frame.index else {
                    busy = false
                    return
                }
                self.presented = exact
                exactImage = exact.image
            } else {
                exactImage = presented.image
            }
            try await addImage(exactImage, index: frame.index, ptsUs: frame.ptsUs, to: currentDraft)
            freezeSucceeded = true
        } catch {
            errorText = displayError(error, language: language)
        }
        busy = false

        guard freezeSucceeded, let active = activeFrameDraft, let geometry = activeGeometry else { return }
        let target = AnglePoint(
            x: normalizedPoint.x * Double(max(1, geometry.width - 1)),
            y: normalizedPoint.y * Double(max(1, geometry.height - 1))
        )
        _ = placePointWithActiveTool(point: target, in: active, geometry: geometry)
    }

    private func addImage(_ image: CGImage, index: Int, ptsUs: Int64, to currentDraft: AngleAnalysisDraftState) async throws {
        let store = try ensureImageStore()
        let anchor = try AngleFrameAnchor(sourceIdentity: currentDraft.sourceIdentity,
                                          frameIndex: index, sourcePtsUs: ptsUs)
        let key = UUID().uuidString.lowercased() + ".png"
        let uiImage = Self.normalizedFrameImage(from: image)
        let thumbImage = Self.thumbnailImage(from: uiImage)
        let frameId = try AngleFrameId(nextFrameCounter)
        nextFrameCounter += 1
        var draft = currentDraft
        switch draft.addFrame(frameId: frameId, anchor: anchor) {
        case .applied(let newState): draft = newState
        case .rejected(let reason):
            errorText = String(describing: reason)
            return
        }
        guard let expectation = draft.expectationFor(frameId: frameId) else {
            return
        }
        let frozen = try AngleFrozenImage(token: key, anchor: anchor)
        switch draft.adoptFrozenImage(expectation: expectation, image: frozen) {
        case .applied(let newState): draft = newState
        case .rejected(let reason):
            errorText = String(describing: reason)
            return
        }
        // Commit frame immediately to the UI and persist PNG in the background.
        draftState = draft
        if let selected = try? appliedOutcome(draft.selectFrame(frameId: frameId)) {
            draftState = selected
        }
        frameImages[frameId] = uiImage
        frameThumbnails[frameId] = thumbImage
        savedAnalysis = nil
        resetCanvasInteraction(resetZoom: false)
        editingFrame = true

        let capturedStore = store
        let capturedImage = uiImage
        let task = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let pngData: Data?
            if let cg = capturedImage.cgImage {
                pngData = Self.encodePNG(cg) ?? capturedImage.pngData()
            } else {
                pngData = capturedImage.pngData()
            }
            guard let pngData else { throw PrivateAngleImageStoreError.invalidPNG }
            try Task.checkCancellation()
            return try capturedStore.savePNG(pngData, key: key)
        }
        pendingImagePersists[key] = task
        Task { @MainActor in
            if let meta = try? await task.value {
                storedImageMeta[key] = meta
                pendingImagePersists.removeValue(forKey: key)
                evictPersistedNonActiveFrameImages()
            }
        }
    }

    private func evictPersistedNonActiveFrameImages() {
        guard frameImages.count > 3, let draft = draftState else { return }
        let activeID = draft.activeFrameId
        var keep = Set<AngleFrameId>()
        if let activeID { keep.insert(activeID) }
        for frame in draft.frames.reversed() {
            if keep.count >= 3 { break }
            if frameImages[frame.id] != nil {
                keep.insert(frame.id)
            }
        }
        for frame in draft.frames where frameImages[frame.id] != nil && !keep.contains(frame.id) {
            if let token = frame.image?.token, pendingImagePersists[token] == nil, storedImageMeta[token] != nil {
                frameImages.removeValue(forKey: frame.id)
            }
        }
    }

    private func ensureFrameImageLoaded(for frameId: AngleFrameId) {
        guard frameImages[frameId] == nil,
              let draft = draftState,
              let frame = draft.frame(frameId: frameId),
              let token = frame.image?.token,
              let store = imageStore else { return }
        let expectedMeta = storedImageMeta[token]
        Task {
            let data: Data? = await Task.detached(priority: .userInitiated) {
                if let expectedMeta {
                    return try? store.readVerified(
                        key: token,
                        expectedSha256: expectedMeta.sha256,
                        expectedByteCount: expectedMeta.byteCount
                    )
                }
                return try? store.read(key: token)
            }.value
            guard let data,
                  let image = await ImageDownsampleCache.shared.image(
                      for: data,
                      key: token,
                      maxPixel: ImageDownsamplePolicy.displayMaxPixel
                  ) else { return }
            await MainActor.run {
                if self.draftState?.frame(frameId: frameId)?.image?.token == token {
                    self.frameImages[frameId] = image
                }
            }
        }
    }

    // MARK: - Filmstrip

    private func moveFrame(_ frameId: AngleFrameId, by offset: Int) {
        guard !busy else { return }
        guard let currentDraft = draftState, let from = currentDraft.frames.firstIndex(where: { $0.id == frameId }) else { return }
        let target = from + offset
        guard currentDraft.frames.indices.contains(target),
              let moved = try? appliedOutcome(currentDraft.moveFrame(frameId: frameId, toIndex: target)) else { return }
        draftState = moved
        clearEditorHistory()
        savedAnalysis = nil
    }

    private func deleteFrame(_ frameId: AngleFrameId) {
        guard !busy else { return }
        guard let currentDraft = draftState, let expectation = currentDraft.expectationFor(frameId: frameId) else { return }
        let token = currentDraft.frame(frameId: frameId)?.image?.token
        switch currentDraft.removeFrame(expectation: expectation, confirmation: .confirmed) {
        case .applied(let newState):
            draftState = newState
            resetCanvasInteraction()
            if currentDraft.activeFrameId == frameId {
                editingFrame = false
                if let first = newState.frames.first,
                   let selected = try? appliedOutcome(newState.selectFrame(frameId: first.id)) {
                    draftState = selected
                }
            }
            frameImages.removeValue(forKey: frameId)
            frameThumbnails.removeValue(forKey: frameId)
            if let token, !persistedImageKeys.contains(token) {
                deleteDraftToken(token)
            }
            savedAnalysis = nil
        case .rejected(let reason):
            errorText = String(describing: reason)
        }
        confirmDialog = nil
    }

    // MARK: - Canvas

    private var canvasSection: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.sm, cornerRadius: OpenJumpRadius.xl) {
            VStack(spacing: OpenJumpSpacing.sm) {
                canvasToolbar
                GeometryReader { geometry in
                    canvasContent(viewSize: geometry.size)
                }
                .frame(height: 380)
                .clipShape(RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
                .accessibilityIdentifier("angles.canvas")
            }
        }
    }

    @ViewBuilder
    private var canvasToolbar: some View {
        if let active = activeFrameDraft {
            let draftCount = active.editor.draft.points.count
            HStack(spacing: OpenJumpSpacing.xs) {
                if draftCount == 1 {
                    Text(verbatim: "A ✓ → B → C")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(theme.primaryContainer.opacity(0.55), in: Capsule())
                    Button {
                        applyEditor({ $0.cancelDraft() }, frameId: active.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.bold())
                            .frame(width: 36, height: 36)
                            .background(theme.surfaceContainerHigh, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(AppText.string("common.cancel", language: language))
                } else if draftCount == 2 {
                    Text(verbatim: "A ✓ · B ✓ → C")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(theme.primaryContainer.opacity(0.55), in: Capsule())
                    Button {
                        applyEditor({ $0.cancelDraft() }, frameId: active.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.bold())
                            .frame(width: 36, height: 36)
                            .background(theme.surfaceContainerHigh, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(AppText.string("common.cancel", language: language))
                } else if active.editor.angles.isEmpty {
                    Label(AppText.string("angles.intro.mark", language: language), systemImage: "hand.tap")
                        .font(.caption)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .lineLimit(2)
                }
                Spacer(minLength: OpenJumpSpacing.xs)
                if zoom > 1.05 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            zoom = 1; panX = 0; panY = 0
                        }
                    } label: {
                        Text(verbatim: "1×")
                            .font(.caption.bold().monospacedDigit())
                            .foregroundStyle(theme.onSurface)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 36)
                            .background(theme.surfaceContainerHigh, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    cursorEnabled.toggle()
                } label: {
                    Image(systemName: "scope")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(cursorEnabled ? theme.onPrimary : theme.onSurface)
                        .frame(width: 40, height: 40)
                        .background(cursorEnabled ? theme.primary : theme.surfaceContainerHigh, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppText.string("angles.cursor", language: language))
                .accessibilityIdentifier("angles.cursorToggle")
            }
            .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private func canvasContent(viewSize: CGSize) -> some View {
        if let active = activeFrameDraft, let image = activeImage {
            let geometry = (try? VideoPresentationGeometry(
                width: image.cgImage?.width ?? Int(image.size.width),
                height: image.cgImage?.height ?? Int(image.size.height)
            )) ?? (try! VideoPresentationGeometry(width: 1, height: 1))
            let transform = AngleViewportTransform(
                geometry: geometry, canvasWidth: Double(viewSize.width),
                canvasHeight: Double(viewSize.height), zoom: zoom, panX: panX, panY: panY
            )
            let rect = transform.displayedRect
            ZStack {
                Color.black
                Image(uiImage: image)
                    .resizable()
                    .frame(width: CGFloat(rect.width), height: CGFloat(rect.height))
                    .position(x: CGFloat(rect.x + rect.width / 2), y: CGFloat(rect.y + rect.height / 2))
                Canvas { context, size in
                    let cgRect = CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
                    if referenceOverlay.isActive {
                        AngleReferenceOverlayDrawing.draw(
                            context: context,
                            displayedRect: cgRect,
                            overlay: referenceOverlay,
                            accent: accentColor
                        )
                    }
                    if !tracks.isEmpty {
                        AngleTrackDrawing.draw(
                            context: context,
                            displayedRect: cgRect,
                            tracks: tracks,
                            currentPtsUs: active.anchor.sourcePtsUs,
                            mode: trailMode,
                            selectedTrackId: selectedTrackId
                        )
                    }
                    AngleCanvasDrawing.draw(
                        context: context, size: size,
                        angles: active.editor.angles,
                        selectedAngleId: active.editor.selectedAngleId,
                        transform: transform
                    ) { angle in
                        clinicalLabel(for: angle)
                    }
                }
                markersOverlay(editor: active.editor, transform: transform)
                if let preview = placingPreviewPoint {
                    let pt = transform.imageToCanvas(preview)
                    AnglePrecisionReticle(color: trackPointMode ? .orange : .mint, diameter: 28)
                        .position(CGPoint(x: pt.x, y: pt.y))
                        .allowsHitTesting(false)
                }
                if let cursorPoint, cursorEnabled {
                    let canvasPoint = transform.imageToCanvas(cursorPoint)
                    Circle().strokeBorder(accentColor, lineWidth: 2)
                        .frame(width: 36, height: 36)
                        .position(CGPoint(x: canvasPoint.x, y: canvasPoint.y))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard !pinching, !didPinchInGesture else { return }
                        canvasDragActive = true
                        handleDragChanged(value, transform: transform, geometry: geometry)
                    }
                    .onEnded { value in
                        let moved = hypot(value.translation.width, value.translation.height)
                        if !pinching && !didPinchInGesture {
                            if case .place = dragging {
                                if let preview = placingPreviewPoint {
                                    let canvasPt = transform.imageToCanvas(preview)
                                    handleCanvasTap(
                                        at: CGPoint(x: canvasPt.x, y: canvasPt.y),
                                        transform: transform,
                                        geometry: geometry
                                    )
                                }
                            } else if dragging == nil && moved < 8 {
                                handleCanvasTap(at: value.location, transform: transform, geometry: geometry)
                            }
                        }
                        canvasDragActive = false
                        if !pinching {
                            didPinchInGesture = false
                        }
                        placingPreviewPoint = nil
                        finishAngleDragUndo()
                        dragging = nil
                        snapAnnounced = false
                    }
            )
            .focalPinch(
                onBegan: { _ in
                    pinching = true
                    didPinchInGesture = true
                    placingPreviewPoint = nil
                    finishAngleDragUndo()
                    dragging = nil
                    pinchBaseZoom = zoom
                    pinchBasePanX = panX
                    pinchBasePanY = panY
                },
                onChanged: { pinch in
                    let result = AngleViewportTransform.anchoredPinch(
                        startZoom: pinchBaseZoom > 0 ? pinchBaseZoom : zoom,
                        proposedZoom: (pinchBaseZoom > 0 ? pinchBaseZoom : zoom) * Double(pinch.scale),
                        startPanX: pinchBasePanX,
                        startPanY: pinchBasePanY,
                        startFocalX: Double(pinch.startLocation.x),
                        startFocalY: Double(pinch.startLocation.y),
                        currentFocalX: Double(pinch.currentLocation.x),
                        currentFocalY: Double(pinch.currentLocation.y),
                        fitted: transform.fittedRect,
                        maxZoom: 6.0
                    )
                    zoom = result.zoom
                    panX = result.panX
                    panY = result.panY
                },
                onEnded: { _ in
                    pinchBaseZoom = 0
                    pinching = false
                    if !canvasDragActive {
                        didPinchInGesture = false
                    }
                }
            )
        } else {
            theme.surface
                .overlay(ProgressView())
        }
    }

    private func markersOverlay(editor: AngleEditorState, transform: AngleViewportTransform) -> some View {
        ZStack {
            ForEach(editor.angles.filter(\.visible), id: \.id) { angle in
                marker(at: angle.markers.a, label: "A", color: AngleColorCoding.color(fromArgb: angle.colorArgb), transform: transform)
                marker(at: angle.markers.b, label: "B", color: AngleColorCoding.color(fromArgb: angle.colorArgb), transform: transform)
                marker(at: angle.markers.c, label: "C", color: AngleColorCoding.color(fromArgb: angle.colorArgb), transform: transform)
            }
            ForEach(Array(editor.draft.points.enumerated()), id: \.offset) { index, point in
                marker(at: point, label: index == 0 ? "A" : "B", color: accentColor, transform: transform)
            }
        }
    }

    private func marker(at imagePoint: AnglePoint, label: String, color: Color, transform: AngleViewportTransform) -> some View {
        let canvasPoint = transform.imageToCanvas(imagePoint)
        return AnglePrecisionReticle(color: color, label: label, diameter: 22)
            .position(CGPoint(x: canvasPoint.x, y: canvasPoint.y))
            .accessibilityHidden(true)
    }

    private func handleCanvasTap(at location: CGPoint, transform: AngleViewportTransform, geometry: VideoPresentationGeometry) {
        snapAnnounced = false
        let rect = transform.displayedRect
        guard CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height).contains(location),
              let active = activeFrameDraft,
              let imagePoint = transform.canvasToImage(AnglePoint(x: Double(location.x), y: Double(location.y))) else { return }
        if cursorEnabled, let draftMarker = cursorDraftMarker {
            let confirmation = AngleFrameConfirmation(frame: active.anchor, generation: generation, paused: true)
            let target = snapEnabled ? snapped(imagePoint) : imagePoint
            let didSnap = snapEnabled && target != imagePoint
            if applyEditorOutcome(
                active.editor.moveDraftMarker(marker: draftMarker, point: target, confirmation: confirmation),
                frameId: active.id
            ) {
                cursorPoint = target
                impact(.light)
                announceSnapState(didSnap)
            } else {
                if !didSnap { snapAnnounced = false }
            }
            return
        }
        if let cursorTarget {
            applyMove(angleId: cursorTarget.angleId, marker: cursorTarget.marker, to: imagePoint)
            return
        }
        guard isMarking, savedAnalysis == nil else { return }
        _ = placePointWithActiveTool(point: imagePoint, in: active, geometry: geometry)
    }

    @discardableResult
    private func placePointWithActiveTool(
        point imagePoint: AnglePoint,
        in active: AngleFrameDraft,
        geometry: VideoPresentationGeometry
    ) -> Bool {
        let confirmation = AngleFrameConfirmation(
            frame: active.anchor, generation: generation, paused: true
        )
        let target = snapEnabled ? snapped(imagePoint) : imagePoint
        let didSnap = snapEnabled && target != imagePoint
        let firstOutcome = active.editor.placePoint(point: target, confirmation: confirmation)
        let finalOutcome: AngleEditorOutcome
        if drawingTool.isInclination,
           active.editor.draft.points.count == 1,
           case .applied(let midState) = firstOutcome,
           let syntheticC = AngleKinoveaMath.completeInclination(
               a: active.editor.draft.points[0],
               b: target,
               tool: drawingTool,
               geometry: geometry
           ) {
            finalOutcome = midState.placePoint(point: syntheticC, confirmation: confirmation)
        } else {
            finalOutcome = firstOutcome
        }
        if applyEditorOutcome(finalOutcome, frameId: active.id) {
            impact(.light)
            announceSnapState(didSnap)
            return true
        } else if !didSnap {
            snapAnnounced = false
        }
        return false
    }

    private func handleDragChanged(
        _ value: DragGesture.Value,
        transform: AngleViewportTransform,
        geometry: VideoPresentationGeometry
    ) {
        guard let active = activeFrameDraft else { return }
        guard !pinching, !didPinchInGesture else { return }
        if dragging == nil {
            let rect = transform.displayedRect
            let cgRect = CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
            if let hit = transform.hitTest(
                markers: active.editor.angles,
                atCanvasPoint: AnglePoint(x: Double(value.startLocation.x), y: Double(value.startLocation.y))
            ) {
                guard hypot(value.translation.width, value.translation.height) >= 2 else { return }
                dragging = .angle(hit.angleId, hit.marker)
                dragUndoBase = draftState
            } else if !tracks.isEmpty,
                      let trackId = AngleTrackDrawing.hitTestTrack(
                          atCanvasPoint: value.startLocation,
                          displayedRect: cgRect,
                          tracks: tracks,
                          currentPtsUs: active.anchor.sourcePtsUs
                      ) {
                guard hypot(value.translation.width, value.translation.height) >= 2 else { return }
                dragging = .track(trackId)
                selectedTrackId = trackId
            } else if referenceOverlay.hasPlumb,
                      AngleReferenceOverlayDrawing.hitTestPlumbHandle(
                          value.startLocation,
                          displayedRect: cgRect,
                          overlay: referenceOverlay
                      ) {
                guard hypot(value.translation.width, value.translation.height) >= 2 else { return }
                dragging = .plumb
            } else if isMarking, savedAnalysis == nil, zoom <= 1.05,
                      cgRect.contains(value.startLocation),
                      let imagePoint = transform.canvasToImage(AnglePoint(x: Double(value.location.x), y: Double(value.location.y))) {
                dragging = .place
                placingPreviewPoint = imagePoint
            } else if hypot(value.translation.width, value.translation.height) >= 8 {
                dragging = .pan
                panStartX = panX
                panStartY = panY
            } else {
                return
            }
        }
        switch dragging {
        case .angle(let angleId, let marker):
            if let imagePoint = transform.canvasToImage(AnglePoint(x: Double(value.location.x), y: Double(value.location.y))) {
                applyMove(angleId: angleId, marker: marker, to: imagePoint, recordUndo: false)
            }
        case .track(let trackId):
            let rect = transform.displayedRect
            if rect.width > 0, rect.height > 0 {
                let normX = min(1, max(0, (Double(value.location.x) - rect.x) / rect.width))
                let normY = min(1, max(0, (Double(value.location.y) - rect.y) / rect.height))
                if let idx = tracks.firstIndex(where: { $0.id == trackId }) {
                    tracks[idx].setManualPoint(
                        frameIndex: active.anchor.frameIndex,
                        ptsUs: active.anchor.sourcePtsUs,
                        normalizedX: normX,
                        normalizedY: normY
                    )
                }
            }
        case .place:
            if let imagePoint = transform.canvasToImage(AnglePoint(x: Double(value.location.x), y: Double(value.location.y))) {
                placingPreviewPoint = imagePoint
            }
        case .plumb:
            let rect = transform.displayedRect
            if rect.width > 0, rect.height > 0 {
                referenceOverlay.setPlumb(
                    normalizedX: (Double(value.location.x) - rect.x) / rect.width,
                    normalizedY: (Double(value.location.y) - rect.y) / rect.height
                )
            }
        case .pan:
            let fitted = transform.fittedRect
            let clamped = AngleViewportTransform.clampedPan(
                panX: panStartX + Double(value.translation.width),
                panY: panStartY + Double(value.translation.height),
                fitted: fitted, zoom: zoom
            )
            panX = clamped.x
            panY = clamped.y
        case nil:
            break
        }
    }

    private var generation: Int64 { draftState?.generation ?? 0 }

    // MARK: - Editor outcome application

    private func appliedOutcome(_ outcome: AngleAnalysisDraftOutcome) throws -> AngleAnalysisDraftState {
        guard case .applied(let state) = outcome else {
            throw AngleContractError("expected applied draft outcome")
        }
        return state
    }

    @discardableResult
    private func applyEditorOutcome(
        _ outcome: AngleEditorOutcome,
        frameId: AngleFrameId,
        recordUndo: Bool = true
    ) -> Bool {
        // While a save/delete awaits the store, no draft/frame mutation may
        // change order, content or image ownership under the committing row.
        guard !busy else { return false }
        guard let currentDraft = draftState,
              let oldEditor = currentDraft.frame(frameId: frameId)?.editor,
              let expectation = currentDraft.expectationFor(frameId: frameId) else { return false }
        switch currentDraft.applyEditorOutcome(expectation: expectation, outcome: outcome) {
        case .applied(let newState):
            guard newState != currentDraft else { return true }
            let newEditor = newState.frame(frameId: frameId)?.editor
            errorText = nil
            if (newEditor?.angles.count ?? 0) > oldEditor.angles.count { addingAngle = false }
            let onlySelectionChanged = newEditor.map { editor in
                oldEditor.angles == editor.angles
                    && oldEditor.draft == editor.draft
                    && oldEditor.anchor == editor.anchor
                    && oldEditor.selectedAngleId != editor.selectedAngleId
            } ?? false
            if recordUndo, !onlySelectionChanged {
                pushUndo(currentDraft)
            }
            draftState = newState
            if newState.frame(frameId: frameId)?.editor.draft.points.isEmpty == true {
                cursorDraftMarker = nil
            }
            if let target = cursorTarget,
               newState.frame(frameId: frameId)?.editor.angles.contains(where: { $0.id == target.angleId }) != true {
                cursorTarget = nil
            }
            if !onlySelectionChanged {
                editingFrame = true
                savedAnalysis = nil
            }
            return true
        case .rejected:
            errorText = AppText.string("jumps.error.events", language: language)
            return false
        }
    }

    private func applyEditor(_ transform: (AngleEditorState) -> AngleEditorOutcome, frameId: AngleFrameId) {
        guard let frame = draftState?.frame(frameId: frameId) else { return }
        applyEditorOutcome(transform(frame.editor), frameId: frameId)
    }

    private func applyMove(
        angleId: AngleId,
        marker: AngleMarker,
        to point: AnglePoint,
        recordUndo: Bool = true,
        snap: Bool = true
    ) {
        guard let active = activeFrameDraft else { return }
        let target = snap && snapEnabled ? snapped(point) : point
        let didSnap = snap && snapEnabled && target != point
        let confirmation = AngleFrameConfirmation(frame: active.anchor, generation: generation, paused: true)
        if applyEditorOutcome(
            active.editor.moveMarker(angleId: angleId, marker: marker, point: target, confirmation: confirmation),
            frameId: active.id,
            recordUndo: recordUndo
        ) {
            announceSnapState(didSnap, angleId: angleId)
        } else if !didSnap {
            snapAnnounced = false
        }
    }

    /// Posts a single announcement when a drag/tap enters the edge-snapped
    /// state, including the selected angle's current reading when available.
    private func announceSnapState(_ isSnapped: Bool, angleId: AngleId? = nil) {
        guard AngleVoiceOver.shouldAnnounceSnap(
            isSnapped: isSnapped, alreadyAnnounced: snapAnnounced
        ) else {
            if !isSnapped { snapAnnounced = false }
            return
        }
        snapAnnounced = true
        let locale = state.preferences.effectiveLocale
        if let angleId,
           let angle = activeFrameDraft?.editor.angles.first(where: { $0.id == angleId }),
           case .measured(let rawDegrees) = AngleGeometry.measure(markers: angle.markers) {
            let clinical = AngleClinicalMath.evaluate(angle: angle, formula: preset.formula)
            let displayDegrees = clinical?.displayDegrees ?? rawDegrees
            let text = AngleVoiceOver.snapAnnouncement(
                template: AppText.string("angles.a11y.snapped", language: language),
                angleName: angle.name,
                displayDegrees: displayDegrees,
                qualifierText: localizedQualifier(clinical),
                locale: locale
            )
            UIAccessibility.post(notification: .announcement, argument: text)
        } else {
            UIAccessibility.post(
                notification: .announcement,
                argument: AppText.string("angles.a11y.snappedEdge", language: language)
            )
        }
    }

    private func snapped(_ point: AnglePoint) -> AnglePoint {
        guard let geometry = activeGeometry else { return point }
        return AngleEdgeSnap.snap(
            point: point,
            geometry: geometry,
            threshold: AngleEdgeSnap.threshold(geometry: geometry) / max(zoom, 1)
        )
    }

    private func pushUndo(_ previous: AngleAnalysisDraftState) {
        guard undoStack.last != previous else { return }
        undoStack.append(previous)
        if undoStack.count > 60 { undoStack.removeFirst(undoStack.count - 60) }
        redoStack.removeAll()
    }

    private func finishAngleDragUndo() {
        if let base = dragUndoBase, let current = draftState, base != current {
            pushUndo(base)
        }
        dragUndoBase = nil
    }

    private func clearEditorHistory() {
        undoStack.removeAll()
        redoStack.removeAll()
        dragUndoBase = nil
    }

    private func resetCanvasInteraction(resetZoom: Bool = true) {
        addingAngle = false
        pinching = false
        cursorEnabled = false
        cursorPoint = nil
        cursorTarget = nil
        cursorDraftMarker = nil
        dragging = nil
        dragUndoBase = nil
        snapAnnounced = false
        clearEditorHistory()
        if resetZoom {
            zoom = 1
            panX = 0
            panY = 0
            pinchBaseZoom = 0
        }
    }

    private func reconcileCursor(with state: AngleAnalysisDraftState?) {
        guard let state,
              let activeId = state.activeFrameId,
              let editor = state.frame(frameId: activeId)?.editor else {
            cursorPoint = nil
            cursorTarget = nil
            cursorDraftMarker = nil
            return
        }
        if let target = cursorTarget,
           !editor.angles.contains(where: { $0.id == target.angleId }) {
            cursorTarget = nil
        }
        if let marker = cursorDraftMarker,
           !editor.draft.points.indices.contains(draftIndex(marker)) {
            cursorDraftMarker = nil
        }
        if cursorTarget == nil, cursorDraftMarker == nil {
            cursorPoint = nil
        } else if let point = cursorPoint, let geometry = activeGeometry {
            cursorPoint = AngleAccessibleCursor.clamp(geometry: geometry, point: point)
        }
    }

    private func performUndo() {
        guard !busy else { return }
        guard let previous = undoStack.popLast() else { return }
        if let current = draftState { redoStack.append(current) }
        dragging = nil
        dragUndoBase = nil
        draftState = previous
        reconcileCursor(with: previous)
        savedAnalysis = nil
        errorText = nil
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func performRedo() {
        guard !busy else { return }
        guard let next = redoStack.popLast() else { return }
        if let current = draftState { undoStack.append(current) }
        dragging = nil
        dragUndoBase = nil
        draftState = next
        reconcileCursor(with: next)
        savedAnalysis = nil
        errorText = nil
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    // MARK: - Accessible cursor panel

    private var cursorPanel: some View {
        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                HStack {
                    Label(AppText.string("angles.cursor", language: language), systemImage: "scope")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button {
                        cursorEnabled = false
                        cursorTarget = nil
                        cursorDraftMarker = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.bold())
                            .frame(width: 32, height: 32)
                            .background(theme.surfaceContainerHigh, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                HStack(spacing: OpenJumpSpacing.sm) {
                    cursorButton(systemImage: "arrow.left", dx: -1, dy: 0) { "angles.cursor.left" }
                    cursorButton(systemImage: "arrow.up", dx: 0, dy: -1) { "angles.cursor.up" }
                    cursorButton(systemImage: "arrow.down", dx: 0, dy: 1) { "angles.cursor.down" }
                    cursorButton(systemImage: "arrow.right", dx: 1, dy: 0) { "angles.cursor.right" }
                    Button {
                        confirmCursor()
                    } label: {
                        Text(AppText.string("angles.cursor.confirm", language: language))
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent).tint(accentColor)
                    .frame(minHeight: 44)
                    .disabled(cursorPoint == nil)
                    .accessibilityIdentifier("angles.cursorConfirm")
                }
            }
        }
    }

    private func cursorButton(systemImage: String, dx: Double, dy: Double, labelKey: @escaping () -> String) -> some View {
        Button {
            moveCursor(dx: dx, dy: dy)
        } label: {
            Image(systemName: systemImage).frame(width: 44, height: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(AppText.string(labelKey(), language: language))
    }

    private func cursorGeometry() -> VideoPresentationGeometry? {
        guard let activeImage else { return nil }
        let width = Int(activeImage.size.width)
        let height = Int(activeImage.size.height)
        guard width > 0, height > 0 else { return nil }
        return try? VideoPresentationGeometry(width: width, height: height)
    }

    private func moveCursor(dx: Double, dy: Double) {
        snapAnnounced = false
        guard let geometry = cursorGeometry() else { return }
        let step = AngleAccessibleCursor.step(geometry: geometry)
        let start: AnglePoint
        if let cursorPoint {
            start = cursorPoint
        } else if let draftMarker = cursorDraftMarker,
                  let active = activeFrameDraft,
                  let point = draftPoint(active.editor.draft, marker: draftMarker) {
            start = point
        } else if let target = cursorTarget,
                  let active = activeFrameDraft,
                  let angle = active.editor.angles.first(where: { $0.id == target.angleId }) {
            start = target.marker == .a ? angle.markers.a : (target.marker == .b ? angle.markers.b : angle.markers.c)
        } else {
            start = AngleAccessibleCursor.centered(geometry: geometry)
        }
        cursorPoint = AngleAccessibleCursor.moved(
            geometry: geometry, from: start, dx: dx * step, dy: dy * step
        )
    }

    private func draftIndex(_ marker: AngleMarker) -> Int {
        switch marker {
        case .a: return 0
        case .b: return 1
        case .c: return 2
        }
    }

    private func draftPoint(_ draft: AngleDraft, marker: AngleMarker) -> AnglePoint? {
        let index = draftIndex(marker)
        return draft.points.indices.contains(index) ? draft.points[index] : nil
    }

    private func confirmCursor() {
        snapAnnounced = false
        guard let cursorPoint, let active = activeFrameDraft else { return }
        if let draftMarker = cursorDraftMarker {
            let confirmation = AngleFrameConfirmation(frame: active.anchor, generation: generation, paused: true)
            let target = snapEnabled ? snapped(cursorPoint) : cursorPoint
            let didSnap = snapEnabled && target != cursorPoint
            if applyEditorOutcome(
                active.editor.moveDraftMarker(marker: draftMarker, point: target, confirmation: confirmation),
                frameId: active.id
            ) {
                impact(.light)
                announceSnapState(didSnap)
            } else if !didSnap {
                snapAnnounced = false
            }
        } else if let target = cursorTarget {
            applyMove(angleId: target.angleId, marker: target.marker, to: cursorPoint)
        } else {
            guard isMarking, let geometry = activeGeometry else { return }
            _ = placePointWithActiveTool(point: cursorPoint, in: active, geometry: geometry)
        }
    }

    // MARK: - Inspector

    private var inspectorSection: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                    HStack {
                        Label(AppText.string("angles.preset", language: language), systemImage: "angle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.onSurfaceVariant)
                        Spacer()
                        Picker(AppText.string("angles.preset", language: language), selection: $preset) {
                            ForEach(AngleClinicalPreset.allCases) { presetCase in
                                Text(AppText.string(presetCase.titleKey, language: language)).tag(presetCase)
                            }
                        }
                        .labelsHidden()
                        .tint(accentColor)
                        .disabled(busy)
                        .accessibilityIdentifier("angles.preset")
                    }
                    HStack {
                        Label(AppText.string("angles.side", language: language), systemImage: "figure.stand")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.onSurfaceVariant)
                        Spacer()
                        Picker(AppText.string("angles.side", language: language), selection: $side) {
                            Text(AppText.string("angles.side.unspecified", language: language)).tag(AngleBodySide?.none)
                            ForEach(AngleBodySide.allCases, id: \.self) { value in
                                Text(AppText.string(value.titleKey, language: language)).tag(AngleBodySide?.some(value))
                            }
                        }
                        .labelsHidden()
                        .tint(accentColor)
                        .disabled(busy)
                        .accessibilityIdentifier("angles.side")
                    }
                    if activeAutoAxis != .none {
                        Button {
                            applyAutoAxis()
                        } label: {
                            Label(AppText.string("angles.applyAxis", language: language), systemImage: "scope")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(accentColor)
                        .accessibilityIdentifier("angles.applyAxis")
                    }
                }
            }
            if let active = activeFrameDraft {
                if let selected = active.editor.angles.first(where: { $0.id == active.editor.selectedAngleId }) {
                    clinicalReadingView(angle: selected)
                }
                ForEach(active.editor.angles, id: \.id) { angle in
                    angleRow(angle)
                }
                if active.editor.selectedAngleId != nil {
                    Button {
                        if showInspector {
                            pendingCompare = true
                            showInspector = false
                        } else {
                            showComparison = true
                        }
                    } label: {
                        Label(AppText.string("angle_ref_compare", language: language),
                              systemImage: "arrow.left.arrow.right")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("angles.compare")
                }
            }
        }
        .accessibilityRotor(AppText.string("angles.a11y.rotor", language: language)) {
            ForEach(activeFrameDraft?.editor.angles ?? [], id: \.id) { angle in
                AccessibilityRotorEntry(
                    Text(verbatim: angleRotorLabel(angle)),
                    id: angle.id.value,
                    in: angleRotorNamespace
                )
            }
        }
    }

    private func angleRotorLabel(_ angle: OpenJumpCore.Angle) -> String {
        let reading = AngleClinicalMath.evaluate(angle: angle, formula: preset.formula)
        return AngleVoiceOver.angleLabel(
            name: angle.name,
            degrees: reading?.displayDegrees,
            qualifier: localizedQualifier(reading),
            locale: state.preferences.effectiveLocale
        )
    }

    private func localizedQualifier(_ reading: AngleClinicalReading?) -> String? {
        guard let key = reading.flatMap({ qualifierLocalizationKey($0.qualifier) }) else { return nil }
        return AppText.string(key, language: language)
    }

    private func clinicalLabel(for angle: OpenJumpCore.Angle) -> String? {
        guard case .measured(let degrees) = angle.measurement else { return nil }
        let reading = AngleClinicalMath.evaluate(angle: angle, formula: preset.formula)
        let value = reading?.displayDegrees ?? degrees
        return value.formatted(.number.precision(.fractionLength(0...1)).locale(state.preferences.effectiveLocale)) + "°"
    }

    @ViewBuilder
    private func clinicalReadingView(angle: OpenJumpCore.Angle) -> some View {
        if let reading = AngleClinicalMath.evaluate(angle: angle, formula: preset.formula) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(angle.name): \(reading.displayDegrees.formatted(.number.precision(.fractionLength(0...1)).locale(state.preferences.effectiveLocale)))°")
                    .font(.headline)
                if let qualifierKey = qualifierLocalizationKey(reading.qualifier) {
                    Text(AppText.string(qualifierKey, language: language))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AppText.string("angles.a11y.readout", language: language))
            .accessibilityValue(AngleVoiceOver.angleLabel(
                name: angle.name,
                degrees: reading.displayDegrees,
                qualifier: localizedQualifier(reading),
                locale: state.preferences.effectiveLocale
            ))
            .accessibilityIdentifier("angles.reading")
        }
    }

    private func angleRow(_ angle: OpenJumpCore.Angle) -> some View {
        let isSelected = activeFrameDraft?.editor.selectedAngleId == angle.id
        let reading = AngleClinicalMath.evaluate(angle: angle, formula: preset.formula)
        let degreeText = reading.map {
            $0.displayDegrees.formatted(.number.precision(.fractionLength(0...1)).locale(state.preferences.effectiveLocale)) + "°"
        }
        return OpenJumpCard(surface: isSelected ? .container : .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                HStack(spacing: OpenJumpSpacing.sm) {
                    Button {
                        selectAngle(angle.id)
                    } label: {
                        HStack(spacing: OpenJumpSpacing.sm) {
                            Circle().fill(AngleColorCoding.color(fromArgb: angle.colorArgb)).frame(width: 14, height: 14)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: angle.name)
                                    .font(.subheadline.weight(isSelected ? .bold : .semibold))
                                    .foregroundStyle(theme.onSurface)
                                if let qualifierKey = reading.flatMap({ qualifierLocalizationKey($0.qualifier) }) {
                                    Text(AppText.string(qualifierKey, language: language))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(theme.primary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(theme.primaryContainer.opacity(0.6), in: Capsule())
                                }
                            }
                            Spacer(minLength: OpenJumpSpacing.xs)
                            if let degreeText {
                                Text(verbatim: degreeText)
                                    .font(.title3.bold().monospacedDigit())
                                    .foregroundStyle(theme.primary)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(AngleVoiceOver.angleLabel(
                        name: angle.name,
                        degrees: reading?.displayDegrees,
                        qualifier: localizedQualifier(reading),
                        locale: state.preferences.effectiveLocale
                    ))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityRotorEntry(id: angle.id.value, in: angleRotorNamespace)
                    .accessibilityIdentifier("angles.row.\(angle.id.value)")
                }

                HStack(spacing: OpenJumpSpacing.xs) {
                    Button {
                        requestRename(angle)
                    } label: {
                        Image(systemName: "pencil")
                            .frame(width: 44, height: 44)
                            .background(theme.surfaceContainerHigh, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(AppText.string("angles.rename", language: language))
                    .accessibilityIdentifier("angles.rename.\(angle.id.value)")

                    Button {
                        if let activeId = activeFrameDraft?.id {
                            applyEditor({ $0.setVisible(angleId: angle.id, visible: !angle.visible) }, frameId: activeId)
                        }
                    } label: {
                        Image(systemName: angle.visible ? "eye" : "eye.slash")
                            .frame(width: 44, height: 44)
                            .background(theme.surfaceContainerHigh, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("angles.visibility.\(angle.id.value)")

                    Spacer()

                    Button(role: .destructive) {
                        if let activeId = activeFrameDraft?.id {
                            applyEditor({ $0.deleteAngle(angleId: angle.id) }, frameId: activeId)
                        }
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(.red)
                            .frame(width: 44, height: 44)
                            .background(theme.surfaceContainerHigh, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("angles.delete.\(angle.id.value)")
                }

                if isSelected {
                    Divider().overlay(theme.outlineVariant.opacity(0.35))
                    HStack(spacing: OpenJumpSpacing.xs) {
                        ForEach(AngleColorCoding.okabePaletteARGB, id: \.self) { argb in
                            Button {
                                if let activeId = activeFrameDraft?.id {
                                    applyEditor({ $0.setColor(angleId: angle.id, colorArgb: argb) }, frameId: activeId)
                                }
                            } label: {
                                Circle()
                                    .fill(AngleColorCoding.color(fromArgb: argb))
                                    .frame(width: 26, height: 26)
                                    .overlay(Circle().stroke(angle.colorArgb == argb ? theme.onSurface : .clear, lineWidth: 2.5))
                                    .frame(width: 34, height: 34)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("angles.color.\(angle.id.value)")
                        }
                        Spacer()
                        ForEach(AngleMarker.allCases, id: \.self) { marker in
                            Button(marker.rawValue) {
                                cursorTarget = (angle.id, marker)
                                cursorDraftMarker = nil
                                cursorEnabled = true
                                showInspector = false
                            }
                            .buttonStyle(.bordered)
                            .font(.caption.bold())
                            .frame(minWidth: 44, minHeight: 44)
                            .accessibilityIdentifier("angles.cursorTarget.\(marker.rawValue)")
                        }
                    }
                }
            }
        }
    }

    private func qualifierLocalizationKey(_ qualifier: AngleClinicalQualifier) -> String? {
        switch qualifier {
        case .hyperextension: return "angles.qualifier.hyperextension"
        case .aboveHorizontal: return "angles.qualifier.aboveHorizontal"
        case .belowHorizontal: return "angles.qualifier.belowHorizontal"
        case .none: return nil
        }
    }

    /// Saved frames use copied image keys after a revision, so map the active
    /// draft frame by its ordered position (finalization preserves draft
    /// frame order) before trying token equality; never pair one frame's
    /// angles with another frame's image.
    private func activeShareFrame(in analysis: SavedAngleAnalysis) -> SavedAngleFrame? {
        if let active = activeFrameDraft,
           let draftState,
           let index = draftState.frames.firstIndex(where: { $0.id == active.id }),
           analysis.frames.indices.contains(index) {
            return analysis.frames[index]
        }
        if let token = activeFrameDraft?.image?.token,
           let matched = analysis.frames.first(where: { $0.imageKey == token }) {
            return matched
        }
        return analysis.frames.first
    }

    /// Resolve the image for a saved frame by the same ordered draft position
    /// used for `activeShareFrame` (or by token for the first-save case);
    /// fall back to the active image only for the active frame.
    private func imageForSavedFrame(_ frame: SavedAngleFrame, in analysis: SavedAngleAnalysis) -> UIImage? {
        guard let draftState else { return activeImage }
        if let index = analysis.frames.firstIndex(where: { $0.id == frame.id }),
           draftState.frames.indices.contains(index) {
            let draftFrame = draftState.frames[index]
            if let image = frameImages[draftFrame.id] { return image }
        }
        if let draftFrame = draftState.frames.first(where: { $0.image?.token == frame.imageKey }),
           let image = frameImages[draftFrame.id] {
            return image
        }
        if let store = imageStore,
           let data = try? store.readVerified(
               key: frame.imageKey,
               expectedSha256: frame.imageSha256,
               expectedByteCount: frame.imageByteCount
           ),
           let image = UIImage(data: data) {
            return image
        }
        return activeImage
    }

    private func selectAngle(_ angleId: AngleId) {
        guard let active = activeFrameDraft else { return }
        applyEditorOutcome(active.editor.select(angleId: angleId), frameId: active.id)
    }

    private func applyRename(_ angleId: AngleId, _ name: String) {
        guard let active = activeFrameDraft else { return }
        applyEditorOutcome(active.editor.rename(angleId: angleId, name: name), frameId: active.id)
    }

    private func applyAutoAxis() {
        guard let active = activeFrameDraft, let geometry = activeGeometry else { return }
        let imageWidth = Double(geometry.width)
        let imageHeight = Double(geometry.height)
        let axis = activeAutoAxis
        guard axis != .none else { return }
        if active.editor.draft.points.count >= 2 {
            let vertexB = active.editor.draft.points[1]
            guard let pointA = AngleClinicalMath.computeAutoAxisPoint(
                axis: axis, vertexB: vertexB, referenceC: nil,
                imageWidth: imageWidth, imageHeight: imageHeight
            ) else {
                errorText = AppText.string("angles.autoAxisNoRoom", language: language)
                impact(.rigid)
                return
            }
            errorText = nil
            let confirmation = AngleFrameConfirmation(frame: active.anchor, generation: generation, paused: true)
            applyEditorOutcome(
                active.editor.moveDraftMarker(marker: .a, point: pointA, confirmation: confirmation),
                frameId: active.id
            )
        } else if let selectedId = active.editor.selectedAngleId,
                  let angle = active.editor.angles.first(where: { $0.id == selectedId }) {
            guard let pointA = AngleClinicalMath.computeAutoAxisPoint(
                axis: axis, vertexB: angle.markers.b, referenceC: angle.markers.c,
                imageWidth: imageWidth, imageHeight: imageHeight
            ) else {
                errorText = AppText.string("angles.autoAxisNoRoom", language: language)
                impact(.rigid)
                return
            }
            errorText = nil
            // Auto-axis geometry must not be pulled off-axis by magnetic snap.
            applyMove(angleId: angle.id, marker: .a, to: pointA, snap: false)
        }
    }

    // MARK: - Save / share / close

    private var presetlessReady: Bool {
        guard let draftState, case .ready = draftState.finalization() else { return false }
        return true
    }

    private func saveAnalysis() async {
        guard let draftState, let store = state.store, !busy, savedAnalysis == nil,
              case .ready(_, _, let readyFrames) = draftState.finalization() else { return }
        busy = true
        errorText = nil
        defer { busy = false }
        // A revision/new analysis row must not reuse image keys already owned
        // by a previously saved analysis (frames.image_key is globally unique).
        // Copy frozen PNGs under fresh keys for the new row; the old row keeps
        // its files and the draft continues referencing the originals so it can
        // be saved/deleted/retried safely.
        var copiedImageKeys: [String] = []
        // A revision save writes a new analysis row whose frames need fresh
        // keys; a first save uses the draft/frozen keys directly.
        let isRevisionSave = saveRevision > 0
        do {
            // Keep every saved revision linked to the mobility evaluation;
            // ensure the key carries it even if state was restored late.
            if isRevisionSave {
                if let mobilityContext {
                    sessionKey = MobilityAngleLink.sessionKey(evaluationID: mobilityContext.evaluationID)
                } else {
                    sessionKey = UUID().uuidString
                }
            } else if let mobilityContext,
                      MobilityAngleLink.evaluationID(fromSessionKey: sessionKey) != mobilityContext.evaluationID {
                sessionKey = MobilityAngleLink.sessionKey(evaluationID: mobilityContext.evaluationID)
            }
            if originSessionKey == nil {
                originSessionKey = sessionKey
            }
            let imgStore = try ensureImageStore()
            var frames: [SavedAngleFrame] = []
            for (index, ready) in readyFrames.enumerated() {
                if let pending = pendingImagePersists.removeValue(forKey: ready.image.token) {
                    if let meta = try? await pending.value {
                        storedImageMeta[meta.key] = meta
                    }
                }
                if storedImageMeta[ready.image.token] == nil,
                   (try? imgStore.fileURL(forKey: ready.image.token)) == nil,
                   let fallbackImage = frameImages[ready.id] {
                    let meta = try await Task.detached(priority: .userInitiated) {
                        let pngData = fallbackImage.cgImage.flatMap { Self.encodePNG($0) } ?? fallbackImage.pngData()
                        guard let pngData else { throw PrivateAngleImageStoreError.invalidPNG }
                        return try imgStore.savePNG(pngData, key: ready.image.token)
                    }.value
                    storedImageMeta[meta.key] = meta
                }
                let info: AnglePNGInfo
                if !isRevisionSave, let cached = storedImageMeta[ready.image.token] {
                    info = AnglePNGInfo(
                        width: cached.width,
                        height: cached.height,
                        byteCount: Int(cached.byteCount),
                        sha256: cached.sha256
                    )
                } else {
                    info = try await Task.detached(priority: .userInitiated) {
                        let data = try imgStore.read(key: ready.image.token)
                        return try PrivateAngleImageStore.inspectPNG(data)
                    }.value
                }
                let imageKey: String
                if isRevisionSave {
                    let copy = try await Task.detached(priority: .userInitiated) {
                        try imgStore.copyPNG(from: ready.image.token)
                    }.value
                    copiedImageKeys.append(copy.key)
                    imageKey = copy.key
                } else {
                    imageKey = ready.image.token
                }
                let width = info.width
                let height = info.height
                let maxX = Double(max(width - 1, 0))
                let maxY = Double(max(height - 1, 0))
                func clampX(_ v: Double) -> Double { min(max(v, 0), maxX) }
                func clampY(_ v: Double) -> Double { min(max(v, 0), maxY) }
                let marks = try ready.angles.enumerated().map { markIndex, angle -> SavedAngleMark in
                    try SavedAngleMark(
                        id: AndroidBackupImporter.deterministicUUID(
                            entity: "angle-mark",
                            key: "\(sessionKey):\(saveRevision + 1):\(ready.id.value):\(angle.id.value)"
                        ),
                        ordinal: markIndex, name: angle.name, colorArgb: angle.colorArgb,
                        visible: angle.visible,
                        pointAX: clampX(angle.markers.a.x), pointAY: clampY(angle.markers.a.y),
                        pointBX: clampX(angle.markers.b.x), pointBY: clampY(angle.markers.b.y),
                        pointCX: clampX(angle.markers.c.x), pointCY: clampY(angle.markers.c.y)
                    )
                }
                frames.append(try SavedAngleFrame(
                    id: AndroidBackupImporter.deterministicUUID(
                        entity: "angle-frame",
                        key: "\(sessionKey):\(saveRevision + 1):\(ready.id.value)"
                    ),
                    ordinal: index,
                    assignedFrameIndex: ready.anchor.frameIndex,
                    reportedFrameIndex: ready.anchor.frameIndex,
                    assignedPtsUs: ready.anchor.sourcePtsUs,
                    reportedPtsUs: ready.anchor.sourcePtsUs,
                    encodedWidth: width, encodedHeight: height,
                    presentationWidth: width, presentationHeight: height,
                    rotationDegrees: 0, geometryVersion: 1,
                    imageKey: imageKey,
                    imageWidth: width, imageHeight: height,
                    imageByteCount: Int64(info.byteCount),
                    imageSha256: info.sha256,
                    marks: marks
                ))
            }
            let nextRevision = saveRevision + 1
            let analysis = try SavedAngleAnalysis(
                id: AndroidBackupImporter.deterministicUUID(entity: "angle-analysis", key: "\(sessionKey):\(nextRevision)"),
                sessionKey: sessionKey,
                // A mobility-linked analysis always belongs to the
                // evaluation's athlete, even if a different athlete is
                // currently active in the switcher.
                ownerID: mobilityContext?.ownerID
                    ?? state.preferences.resolveActiveAthlete(in: state.athletes),
                createdAt: Date(),
                updatedAt: Date(),
                revision: nextRevision,
                frames: frames,
                readingPreset: preset,
                readingFormula: preset.formula,
                placementTemplateKey: customTemplate?.templateKey ?? template.key,
                side: side,
                originSessionKey: originSessionKey
            )
            savedAnalysis = try await store.saveAngleAnalysis(analysis)
            saveRevision = nextRevision
            editingFrame = true
            if let active = activeFrameDraft { selectFrame(active.anchor.frameIndex) }
            // Track only keys actually referenced by a persisted analysis:
            // first save owns the frozen draft keys; revisions own their
            // fresh copies. Unreferenced draft originals are reclaimed on
            // close/import (or immediately on failed save).
            if !isRevisionSave {
                persistedImageKeys.formUnion(readyFrames.map(\.image.token))
            }
            persistedImageKeys.formUnion(copiedImageKeys)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            state.historyDidCommit()
            errorText = nil
            cleanupDraftOnlyImages(except: persistedImageKeys)
            closeFlow()
            if mobilityContext == nil {
                state.requestReturnToHome()
            }
        } catch {
            // Copies are unreferenced on failure; remove them. Source draft
            // tokens and previously persisted keys stay untouched.
            if let imgStore = imageStore {
                for key in copiedImageKeys { try? imgStore.delete(key: key) }
            }
            errorText = displayError(error, language: language)
        }
    }

    private func requestClose() {
        guard !busy else { return }
        if let draftState, draftState.hasUnsavedData, savedAnalysis == nil {
            confirmDialog = .discardDraft
        } else {
            cleanupDraftOnlyImages(except: persistedImageKeys)
            closeFlow()
        }
    }

    private func discardAndClose() async {
        guard !busy else { return }
        cleanupDraftOnlyImages(except: persistedImageKeys)
        closeFlow()
    }

    private func closeFlow() {
        if let onClose { onClose() } else { dismiss() }
    }

    /// Deletes PNGs referenced by the live draft that no saved analysis in
    /// this session owns (e.g. draft originals left behind after a revision
    /// copied them under new keys). Persisted keys are never removed here.
    private func deleteDraftToken(_ token: String) {
        let imgStore = imageStore
        if let pending = pendingImagePersists.removeValue(forKey: token) {
            pending.cancel()
            Task.detached(priority: .utility) {
                _ = try? await pending.value
                try? imgStore?.delete(key: token)
            }
        } else {
            try? imgStore?.delete(key: token)
        }
    }

    private func cleanupDraftOnlyImages(except referenced: Set<String>) {
        guard let draftState else { return }
        for frame in draftState.frames {
            if let token = frame.image?.token, !referenced.contains(token) {
                deleteDraftToken(token)
            }
        }
    }

    private func exportSavedCSV(_ analysis: SavedAngleAnalysis) {
        let csv = AngleResultCsvExport.write(
            analysis: analysis,
            athleteName: state.athletes.first { $0.id == analysis.ownerID }?.name,
            locale: state.preferences.effectiveLocale
        )
        guard let file = ResultCSVWriter.write(csv, filePrefix: "openjump-angles") else { return }
        csvTempURL = file.url
        csvShareFile = file
    }

    private func deleteSavedAnalysisFromEditor() async {
        guard let analysis = savedAnalysis, let store = state.store, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let keys = try await store.deleteAngleAnalysis(id: analysis.id)
            let draftTokens = Set(draftState?.frames.compactMap { $0.image?.token } ?? [])
            if let imageStore {
                // Keep PNGs still referenced by the live draft so the user can
                // save again after deleting the stored analysis; unreferenced
                // files are reclaimed immediately.
                for key in keys where !draftTokens.contains(key) {
                    try? imageStore.delete(key: key)
                }
            }
            persistedImageKeys.subtract(keys)
            savedAnalysis = nil
            state.historyDidCommit()
        } catch {
            errorText = displayError(error, language: language)
        }
    }

    private func cleanupDraftImages(except referenced: Set<String>) async {
        guard let draftState else { return }
        for frame in draftState.frames {
            if let token = frame.image?.token, !referenced.contains(token) {
                deleteDraftToken(token)
            }
        }
    }
}

// MARK: - Share rendering

/// CoreGraphics angle share card: frozen image cover-filled with the
/// visible angles overlaid, preset/degrees header, brand footer.
enum AngleShareCardRenderer {
    static func render(
        image: UIImage,
        angles: [OpenJumpCore.Angle],
        sourceSize: CGSize? = nil,
        preset: AngleClinicalPreset,
        formula: AngleReadingFormula? = nil,
        titleKey: String? = nil,
        titleText: String? = nil,
        athleteName: String?,
        date: Date,
        format: ShareCardFormat,
        theme: ShareCardTheme,
        colorblindMode: Bool,
        language: AppLanguage,
        locale: Locale,
        referenceOverlay: AngleReferenceOverlay? = nil,
        crop: ShareCardPhotoCrop = .fit
    ) -> UIImage {
        let effectiveFormula = formula ?? preset.formula
        let size = format.size
        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = 1
        rendererFormat.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: rendererFormat)
        let dark = theme == .dark
        let background: UIColor = dark ? UIColor(red: 0.06, green: 0.08, blue: 0.10, alpha: 1) : .white
        let accent: UIColor = colorblindMode
            ? (dark ? OpenJumpPalette.okabeSkyBlue : OpenJumpPalette.okabeBlue)
            : (dark ? UIColor(red: 0.40, green: 0.82, blue: 0.70, alpha: 1) : UIColor(red: 0.02, green: 0.43, blue: 0.35, alpha: 1))
        let primaryText: UIColor = dark ? .white : UIColor(red: 0.08, green: 0.10, blue: 0.12, alpha: 1)

        return renderer.image { context in
            let cg = context.cgContext
            cg.setFillColor(background.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
            let headerHeight = size.height * 0.145
            let footerHeight = size.height * 0.065
            let photoViewport = CGRect(
                x: 0,
                y: headerHeight,
                width: size.width,
                height: max(size.height - headerHeight - footerHeight, 1)
            )
            // Aspect-fit the full frame inside photoViewport over a darkened
            // cover backdrop so 100% of the athlete and all measured angles
            // stay visible across 4:5, 9:16, and 1:1 with zero cropping.
            let imageWidth = max(sourceSize?.width ?? image.size.width, 1)
            let imageHeight = max(sourceSize?.height ?? image.size.height, 1)
            let computedRect = ShareCardPhotoLayout.drawRect(
                imageWidth: Double(imageWidth),
                imageHeight: Double(imageHeight),
                cell: ShareCardPhotoRect(
                    x: Double(photoViewport.minX),
                    y: Double(photoViewport.minY),
                    width: Double(photoViewport.width),
                    height: Double(photoViewport.height)
                ),
                crop: crop
            )
            let drawnRect = CGRect(
                x: CGFloat(computedRect.x),
                y: CGFloat(computedRect.y),
                width: CGFloat(computedRect.width),
                height: CGFloat(computedRect.height)
            )

            cg.saveGState()
            cg.clip(to: photoViewport)
            if crop.mode == .fit {
                let coverScale = max(photoViewport.width / imageWidth, photoViewport.height / imageHeight)
                let coverW = imageWidth * coverScale
                let coverH = imageHeight * coverScale
                image.draw(in: CGRect(
                    x: photoViewport.midX - coverW / 2,
                    y: photoViewport.midY - coverH / 2,
                    width: coverW,
                    height: coverH
                ))
                cg.setFillColor(UIColor.black.withAlphaComponent(0.62).cgColor)
                cg.fill(photoViewport)
            }
            image.draw(in: drawnRect)

            if let referenceOverlay, referenceOverlay.isActive {
                AngleReferenceOverlayDrawing.draw(
                    cgContext: cg,
                    rect: drawnRect,
                    overlay: referenceOverlay,
                    accent: accent,
                    viewportRect: photoViewport
                )
            }

            AngleReferenceOverlayDrawing.drawAngles(
                cgContext: cg,
                angles: angles,
                sourceSize: CGSize(width: imageWidth, height: imageHeight),
                targetRect: drawnRect,
                formula: effectiveFormula,
                darkPill: true,
                locale: locale,
                viewportRect: photoViewport
            )
            cg.restoreGState()

            // Dedicated opaque header band.
            cg.setFillColor(background.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: size.width, height: headerHeight))
            cg.setFillColor(accent.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: size.width, height: max(12, size.height * 0.01)))
            cg.setStrokeColor(accent.withAlphaComponent(0.28).cgColor)
            cg.setLineWidth(1.5)
            cg.move(to: CGPoint(x: 0, y: headerHeight))
            cg.addLine(to: CGPoint(x: size.width, y: headerHeight))
            cg.strokePath()

            let title = [
                titleText ?? AppText.string(titleKey ?? preset.titleKey, language: language),
                athleteName ?? "",
            ].filter { !$0.isEmpty }.joined(separator: " · ")
            var titleSize = size.width * 0.044
            while titleSize > size.width * 0.026,
                  (title as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: titleSize, weight: .bold)]).width > size.width - 96 {
                titleSize -= 1
            }
            drawText(title, font: .systemFont(ofSize: titleSize, weight: .bold), color: primaryText,
                     width: size.width, centerY: headerHeight * 0.42, in: cg)
            let dateText = date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))
            drawText(dateText, font: .systemFont(ofSize: size.width * 0.031), color: primaryText.withAlphaComponent(0.75),
                     width: size.width, centerY: headerHeight * 0.74, in: cg)

            // Dedicated opaque footer band with centered brand lockup.
            let footerTop = size.height - footerHeight
            cg.setFillColor(background.cgColor)
            cg.fill(CGRect(x: 0, y: footerTop, width: size.width, height: footerHeight))
            cg.setStrokeColor(accent.withAlphaComponent(0.25).cgColor)
            cg.setLineWidth(1.2)
            cg.move(to: CGPoint(x: 0, y: footerTop))
            cg.addLine(to: CGPoint(x: size.width, y: footerTop))
            cg.strokePath()
            drawCenteredBrandLockup(
                in: cg,
                width: size.width,
                centerY: footerTop + footerHeight / 2,
                logoSide: min(footerHeight * 0.56, size.width * 0.044),
                fontSize: min(footerHeight * 0.40, size.width * 0.032),
                color: accent
            )
        }
    }

    private static func drawText(_ text: String, font: UIFont, color: UIColor, width: CGFloat, centerY: CGFloat, in context: CGContext) {
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let maxWidth = max(width - 100, 100)
        let bounds = attributed.boundingRect(
            with: CGSize(width: maxWidth, height: 100_000),
            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
        )
        attributed.draw(in: CGRect(x: (width - bounds.width) / 2, y: centerY - bounds.height / 2, width: bounds.width, height: bounds.height))
    }
}

/// Share sheet for a saved angle analysis (same temp-file lifecycle as
/// the jump share sheet).
struct AngleShareSheet: View {
    let analysis: SavedAngleAnalysis
    let frame: SavedAngleFrame
    let frameImage: UIImage?
    let athleteName: String?
    let language: AppLanguage
    let locale: Locale
    let colorblindMode: Bool
    let resolvedTitle: String?
    let referenceOverlay: AngleReferenceOverlay?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var format: ShareCardFormat = .post4x5
    @State private var theme: ShareCardTheme = .light
    @State private var preset: AngleClinicalPreset = .direct
    @State private var presetOverridden = false
    @State private var includeGuides = true
    @State private var photoCrop: ShareCardPhotoCrop = .fit
    @State private var showCropSheet = false
    @State private var renderedImage: UIImage?
    @State private var showActivity = false

    init(
        analysis: SavedAngleAnalysis,
        frame: SavedAngleFrame,
        frameImage: UIImage?,
        athleteName: String?,
        language: AppLanguage,
        locale: Locale,
        colorblindMode: Bool,
        resolvedTitle: String? = nil,
        referenceOverlay: AngleReferenceOverlay? = nil
    ) {
        self.analysis = analysis
        self.frame = frame
        self.frameImage = frameImage
        self.athleteName = athleteName
        self.language = language
        self.locale = locale
        self.colorblindMode = colorblindMode
        self.resolvedTitle = resolvedTitle
        self.referenceOverlay = referenceOverlay
        _preset = State(initialValue: analysis.effectivePreset)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let renderedImage {
                        Image(uiImage: renderedImage)
                            .resizable().scaledToFit()
                            .frame(maxHeight: 380)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .accessibilityIdentifier("angles.sharePreview")
                    }
                    Picker(AppText.string("angles.preset", language: language), selection: $preset) {
                        ForEach(AngleClinicalPreset.allCases) { presetCase in
                            Text(AppText.string(presetCase.titleKey, language: language)).tag(presetCase)
                        }
                    }
                    .accessibilityIdentifier("angles.sharePreset")
                    Picker(AppText.string("share.format", language: language), selection: $format) {
                        ForEach(ShareCardFormat.allCases) { format in
                            Text(verbatim: format.label).tag(format)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("angles.shareFormat")
                    Picker(AppText.string("share.theme", language: language), selection: $theme) {
                        Text(AppText.string("settings.light", language: language)).tag(ShareCardTheme.light)
                        Text(AppText.string("settings.dark", language: language)).tag(ShareCardTheme.dark)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("angles.shareTheme")
                    if frameImage != nil {
                        let accentColor = OpenJumpPalette.accent(colorblindMode: colorblindMode, colorScheme: colorScheme)
                        let isFit = photoCrop.mode == .fit
                        let isFillCenter = photoCrop.mode == .fill
                            && photoCrop.zoom <= 1.05
                            && abs(photoCrop.focusX - 0.5) <= 0.02
                            && abs(photoCrop.focusY - 0.5) <= 0.02
                        let isCustom = photoCrop.mode == .fill && !isFillCenter
                        HStack(spacing: 8) {
                            inlineCropButton(
                                title: AppText.string("share.crop.preset.full", language: language),
                                symbol: "arrow.down.right.and.arrow.up.left",
                                isActive: isFit,
                                accent: accentColor,
                                identifier: "angles.shareCrop.full"
                            ) {
                                photoCrop = .fit
                                updatePreview()
                            }
                            inlineCropButton(
                                title: AppText.string("share.crop.preset.fill", language: language),
                                symbol: "aspectratio",
                                isActive: isFillCenter,
                                accent: accentColor,
                                identifier: "angles.shareCrop.fill"
                            ) {
                                photoCrop = .fillCenter
                                updatePreview()
                            }
                            inlineCropButton(
                                title: AppText.string("share.crop.adjust", language: language),
                                symbol: "crop",
                                isActive: isCustom,
                                accent: accentColor,
                                identifier: "angles.shareCrop"
                            ) {
                                showCropSheet = true
                            }
                        }
                    }
                    if referenceOverlay?.isActive == true {
                        Toggle(AppText.string("angles.overlay.includeInShare", language: language), isOn: $includeGuides)
                            .accessibilityIdentifier("angles.shareIncludeGuides")
                    }
                    Button {
                        if renderedImage != nil { showActivity = true }
                    } label: {
                        Label(AppText.string("share.exportPNG", language: language), systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(OpenJumpPalette.accent(colorblindMode: colorblindMode, colorScheme: colorScheme))
                    .disabled(renderedImage == nil)
                    .accessibilityIdentifier("angles.shareExport")
                }
                .padding()
            }
            .navigationTitle(AppText.string("share.title", language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                }
            }
            .onAppear { updatePreview() }
            .onChange(of: format) { _ in updatePreview() }
            .onChange(of: theme) { _ in updatePreview() }
            .onChange(of: preset) { _ in
                presetOverridden = true
                updatePreview()
            }
            .onChange(of: colorblindMode) { _ in updatePreview() }
            .onChange(of: includeGuides) { _ in updatePreview() }
            .sheet(isPresented: $showActivity) {
                if let renderedImage {
                    ShareActivityView(items: [renderedImage])
                }
            }
            .fullScreenCover(isPresented: $showCropSheet) {
                if let frameImage {
                    let viewportAspect = format.size.width / (format.size.height * (1.0 - 0.145 - 0.065))
                    let item = SharePhotoCropItem(
                        id: frame.id.uuidString,
                        title: resolvedTitle ?? AppText.string(analysis.displayTitleKey, language: language),
                        image: frameImage,
                        sourceSize: CGSize(width: frame.imageWidth, height: frame.imageHeight),
                        angles: currentAngles,
                        angleFormula: effectiveFormula,
                        referenceOverlay: includeGuides ? referenceOverlay : nil
                    )
                    SharePhotoCropSheet(
                        items: [item],
                        targetAspectRatio: viewportAspect,
                        showFeetPreset: false,
                        language: language,
                        locale: locale,
                        accent: OpenJumpPalette.accent(colorblindMode: colorblindMode, colorScheme: colorScheme),
                        initialCrops: [frame.id.uuidString: photoCrop],
                        initialSyncAll: false
                    ) { nextCrops, _ in
                        photoCrop = nextCrops[frame.id.uuidString] ?? .fit
                        updatePreview()
                    }
                }
            }
        }
    }

    private func inlineCropButton(
        title: String,
        symbol: String,
        isActive: Bool,
        accent: Color,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 40)
                .foregroundStyle(isActive ? Color.white : Color.primary)
                .background(
                    isActive ? accent : Color.secondary.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private var effectiveFormula: AngleReadingFormula {
        presetOverridden ? preset.formula : analysis.effectiveFormula
    }

    private var currentAngles: [OpenJumpCore.Angle] {
        frame.marks.compactMap { mark -> OpenJumpCore.Angle? in
            guard let id = try? AngleId(Int64(mark.ordinal + 1)) else { return nil }
            return try? OpenJumpCore.Angle(
                id: id, name: mark.name, colorArgb: mark.colorArgb,
                visible: mark.visible,
                markers: AngleMarkers(
                    a: AnglePoint(x: mark.pointAX, y: mark.pointAY),
                    b: AnglePoint(x: mark.pointBX, y: mark.pointBY),
                    c: AnglePoint(x: mark.pointCX, y: mark.pointCY)
                )
            )
        }
    }

    private func updatePreview() {
        guard let frameImage else {
            renderedImage = nil
            return
        }
        renderedImage = AngleShareCardRenderer.render(
            image: frameImage, angles: currentAngles,
            sourceSize: CGSize(width: frame.imageWidth, height: frame.imageHeight),
            preset: preset,
            formula: effectiveFormula,
            titleKey: presetOverridden ? preset.titleKey : nil,
            titleText: presetOverridden
                ? nil
                : (resolvedTitle ?? AppText.string(analysis.displayTitleKey, language: language)),
            athleteName: athleteName, date: analysis.createdAt,
            format: format, theme: theme, colorblindMode: colorblindMode,
            language: language, locale: locale,
            referenceOverlay: includeGuides ? referenceOverlay : nil,
            crop: photoCrop
        )
    }
}

// MARK: - Saved analyses viewer (6B)

/// List of saved angle analyses with a read-only multi-frame viewer:
/// verifies each frozen PNG (SHA-256) before display, shares via
/// `AngleShareSheet`, and deletes through the store + image reclaim.
struct SavedAnglesListView: View {
    @ObservedObject var state: AppState
    @Environment(\.openJumpAccent) private var accentColor
    let fixedOwnerID: UUID?

    @State private var analyses: [SavedAngleAnalysis] = []
    @State private var selectedOwnerID: UUID?
    @State private var detail: SavedAngleAnalysis?
    @State private var loading = true

    private var language: AppLanguage { state.preferences.language }

    var body: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            if fixedOwnerID == nil {
                Picker(AppText.string("history.athlete", language: language), selection: $selectedOwnerID) {
                    Text(AppText.string("history.all", language: language)).tag(UUID?.none)
                    ForEach(state.athletes) { athlete in
                        Text(verbatim: athlete.name).tag(Optional(athlete.id))
                    }
                }
                .accessibilityIdentifier("angles.historyOwner")
                .padding(.horizontal, 16)
            }
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if analyses.isEmpty {
                OpenJumpEmptyState(
                    title: AppText.string("angles.empty", language: language),
                    systemImage: "angle"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(analyses) { analysis in
                        Button { detail = analysis } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(analysis.createdAt.formatted(
                                    Date.FormatStyle(date: .abbreviated, time: .shortened)
                                        .locale(state.preferences.effectiveLocale)
                                ))
                                .font(.headline)
                                Text("\(analysis.frames.count) \(AppText.string("angles.frames", language: language))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 48)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("angles.savedRow.\(analysis.id.uuidString)")
                    }
                }
                .listStyle(.plain)
            }
        }
        .task(id: state.historyRevision) { await load() }
        .onChange(of: selectedOwnerID) { _ in Task { await load() } }
        .sheet(item: $detail) { analysis in
            SavedAngleDetailView(state: state, analysis: analysis) {
                Task { await load() }
            }
        }
    }

    private func load() async {
        guard let store = state.store else { return }
        loading = true
        analyses = (try? await store.angleAnalyses(
            ownerID: fixedOwnerID ?? selectedOwnerID, limit: 100
        )) ?? []
        loading = false
    }
}

struct SavedAngleDetailView: View {
    @ObservedObject var state: AppState
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    let analysis: SavedAngleAnalysis
    var isPushed: Bool = false
    let onDeleted: () -> Void

    @State private var images: [UUID: UIImage] = [:]
    @State private var damagedFrameIDs: Set<UUID> = []
    @State private var showShare = false
    @State private var showShareAll = false
    @State private var shareAllImages: [UIImage] = []
    @State private var confirmDelete = false
    @State private var showHelp = false
    @State private var showCompare = false
    @State private var csvShareFile: ResultCSVFile?
    @State private var csvTempURL: URL?
    @State private var showReport = false
    @State private var showTrends = false
    @State private var selectedFrameID: UUID?
    @State private var showPreviousCompare = false
    @State private var customTemplates: [AngleCustomTemplate] = []

    private var language: AppLanguage { state.preferences.language }
    private var resolvedTitleText: String {
        resolvedAngleTitle(for: analysis, templates: customTemplates, language: language)
    }

    var body: some View {
        if isPushed {
            detailContent
        } else {
            NavigationStack {
                detailContent
            }
        }
    }

    private var detailContent: some View {
        ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    if !damagedFrameIDs.isEmpty {
                        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.md) {
                            Label(AppText.string("angles.imageDamaged", language: language), systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(theme.error)
                        }
                        .accessibilityIdentifier("angles.damaged")
                    }

                    // Modern Hero Header Card
                    OpenJumpCard(surface: .container, padding: OpenJumpSpacing.lg, cornerRadius: OpenJumpRadius.xl) {
                        let ownerName = analysis.ownerID.flatMap { id in state.athletes.first { $0.id == id }?.name }
                        let primaryMark = selectedFrame?.marks.first
                        let primaryReading = primaryMark.flatMap { savedReading(for: $0) }
                        let primaryQualifier = primaryMark.flatMap { mark -> AngleClinicalQualifier? in
                            guard let id = try? AngleId(Int64(mark.ordinal + 1)),
                                  let angle = try? OpenJumpCore.Angle(
                                    id: id, name: mark.name,
                                    colorArgb: mark.colorArgb, visible: mark.visible,
                                    markers: AngleMarkers(
                                        a: AnglePoint(x: mark.pointAX, y: mark.pointAY),
                                        b: AnglePoint(x: mark.pointBX, y: mark.pointBY),
                                        c: AnglePoint(x: mark.pointCX, y: mark.pointCY)
                                    )
                                  ) else { return nil }
                            return AngleClinicalMath.evaluate(angle: angle, formula: analysis.effectiveFormula)?.qualifier
                        }

                        VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
                            HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
                                Image(systemName: "angle")
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(theme.onPrimary)
                                    .frame(width: 40, height: 40)
                                    .background(accentColor, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: resolvedTitleText)
                                        .font(.headline.weight(.bold))
                                        .foregroundStyle(theme.onSurface)
                                        .lineLimit(2)
                                    HStack(spacing: 6) {
                                        if let ownerName, !ownerName.isEmpty {
                                            Text(verbatim: ownerName)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(theme.onSurfaceVariant)
                                        }
                                        Text(analysis.createdAt.formatted(
                                            Date.FormatStyle(date: .abbreviated, time: .shortened).locale(state.preferences.effectiveLocale)
                                        ))
                                        .font(.caption)
                                        .foregroundStyle(theme.onSurfaceVariant)
                                    }
                                }
                                Spacer(minLength: 4)
                                if let side = analysis.side {
                                    Text(AppText.string(side.titleKey, language: language))
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(theme.primary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(theme.primary.opacity(0.14), in: Capsule())
                                        .accessibilityIdentifier("angles.savedSide")
                                }
                            }

                            if let primaryMark, let primaryReading {
                                HStack(alignment: .firstTextBaseline, spacing: OpenJumpSpacing.sm) {
                                    Text(verbatim: primaryReading.text)
                                        .font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(theme.onSurface)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: primaryMark.name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(theme.onSurfaceVariant)
                                        if let primaryQualifier,
                                           let key = savedQualifierLocalizationKey(primaryQualifier) {
                                            Text(AppText.string(key, language: language))
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(theme.primary)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(theme.primary.opacity(0.12), in: Capsule())
                                        }
                                    }
                                    Spacer()
                                    if let frameCount = selectedFrame?.marks.count, frameCount > 1 {
                                        Text(verbatim: "\(frameCount) \(AppText.string("angles.result.readingsTitle", language: language).lowercased())")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(theme.onSurfaceVariant)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(theme.surface, in: Capsule())
                                    }
                                }
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("angles.savedPreset")

                    frameReview

                    // 2-Column Trends & Compare Cards
                    HStack(spacing: OpenJumpSpacing.sm) {
                        Button {
                            showTrends = true
                        } label: {
                            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                                HStack(spacing: OpenJumpSpacing.sm) {
                                    Image(systemName: "chart.xyaxis.line")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(theme.primary)
                                        .frame(width: 34, height: 34)
                                        .background(theme.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    Text(AppText.string("angles.trends.view", language: language))
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(theme.onSurface)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("angles.savedTrend")

                        Button {
                            showPreviousCompare = true
                        } label: {
                            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                                HStack(spacing: OpenJumpSpacing.sm) {
                                    Image(systemName: "arrow.left.arrow.right")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(theme.primary)
                                        .frame(width: 34, height: 34)
                                        .background(theme.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    Text(AppText.string("angles.trends.compare.button", language: language))
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(theme.onSurface)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("angles.savedComparePrevious")
                    }

                    // Multi-frame-only actions (PDF export lives in the top-right overflow menu)
                    if analysis.frames.count > 1 {
                        VStack(spacing: OpenJumpSpacing.sm) {
                            OpenJumpSecondaryButton(
                                title: AppText.string("angle_ref_compare", language: language),
                                systemImage: "square.split.2x1"
                            ) {
                                showCompare = true
                            }
                            .disabled(images.count < 2)
                            .opacity(images.count < 2 ? 0.5 : 1)
                            .accessibilityIdentifier("angles.savedCompare")

                            OpenJumpPrimaryButton(
                                title: String(
                                    format: AppText.string("angles.shareAll", language: language),
                                    locale: state.preferences.effectiveLocale,
                                    analysis.frames.count
                                ),
                                systemImage: "square.stack.3d.up",
                                disabled: analysis.frames.contains { images[$0.id] == nil }
                            ) {
                                prepareShareAll()
                            }
                            .accessibilityIdentifier("angles.savedShareAll")
                        }
                    }
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.vertical, OpenJumpSpacing.md)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
                .foregroundStyle(theme.onSurface)
            }
            .background(theme.background.ignoresSafeArea())
            .openJumpNavigationBar(title: AppText.string("angles.title", language: language))
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                if !isPushed {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(AppText.string("common.close", language: language)) { dismiss() }
                    }
                }
                ResultToolbarActions(
                    language: language,
                    shareIdentifier: "angles.savedShare",
                    shareDisabled: firstImage == nil,
                    onShare: { showShare = true },
                    menuIdentifier: "angles.saved.moreActions",
                    exportIdentifier: "angles.savedExportCSV",
                    helpIdentifier: "angles.savedHelp",
                    deleteIdentifier: "angles.savedDelete",
                    onExportCSV: { exportCSV() },
                    onExportReport: { showReport = true },
                    onUnderstandMetrics: { showHelp = true },
                    onDelete: { confirmDelete = true }
                )
            }
            .alert(
                AppText.string("angles.deleteAnalysis", language: language),
                isPresented: $confirmDelete
            ) {
                Button(AppText.string("angles.deleteAnalysis", language: language), role: .destructive) {
                    Task { await deleteAnalysis() }
                }
                Button(AppText.string("common.cancel", language: language), role: .cancel) {}
            }
            .task {
                await loadImages()
                await loadTemplates()
            }
            .sheet(isPresented: $showShare) {
                if let firstFrame = selectedFrame, let firstImage {
                    AngleShareSheet(
                        analysis: analysis,
                        frame: firstFrame,
                        frameImage: firstImage,
                        athleteName: state.athletes.first { $0.id == analysis.ownerID }?.name,
                        language: language,
                        locale: state.preferences.effectiveLocale,
                        colorblindMode: state.preferences.colorblindMode,
                        resolvedTitle: resolvedTitleText
                    )
                }
            }
            .sheet(isPresented: $showShareAll, onDismiss: { shareAllImages = [] }) {
                ShareActivityView(items: shareAllImages)
            }
            .sheet(isPresented: $showHelp) {
                AngleMetricsHelpSheet(language: language)
            }
            .sheet(isPresented: $showReport) {
                SessionReportSheet(state: state, request: .angle(analysis))
            }
            .sheet(isPresented: $showTrends) {
                AngleTrendsView(
                    state: state,
                    initialOwnerID: analysis.ownerID,
                    initialAnalysis: analysis
                )
            }
            .sheet(isPresented: $showPreviousCompare) {
                AnglePreviousSessionCompareSheet(state: state, analysis: analysis)
            }
            .sheet(isPresented: $showCompare) {
                AngleComparisonSheet(
                    language: language,
                    sections: savedComparisonSections(),
                    frames: analysis.frames.compactMap { frame in
                        guard let image = images[frame.id] else { return nil }
                        return AngleReviewFrame(id: frame.id.uuidString, frameIndex: frame.assignedFrameIndex, image: image,
                            size: CGSize(width: frame.imageWidth, height: frame.imageHeight),
                            angles: angles(for: frame),
                            ptsUs: frame.assignedPtsUs)
                    }, formula: analysis.effectiveFormula
                )
            }
            .sheet(item: $csvShareFile, onDismiss: {
                if let url = csvTempURL { try? FileManager.default.removeItem(at: url) }
                csvTempURL = nil
            }) { file in
                ShareActivityView(items: [file.url])
            }
    }

    private var selectedFrame: SavedAngleFrame? {
        analysis.frames.first { $0.id == selectedFrameID } ?? analysis.frames.first
    }

    @ViewBuilder private var frameReview: some View {
        if let frame = selectedFrame {
            Group {
                if let image = images[frame.id] {
                    savedFrameCanvas(frame: frame, image: image).id(frame.id)
                } else if !damagedFrameIDs.contains(frame.id) {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 280)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: OpenJumpRadius.xl, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: OpenJumpRadius.xl, style: .continuous)
                    .stroke(theme.outlineVariant.opacity(0.35), lineWidth: 1)
            )
            if analysis.frames.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: OpenJumpSpacing.sm) {
                        ForEach(analysis.frames) { item in
                            let selected = (item.id == frame.id)
                            Button { selectedFrameID = item.id } label: {
                                VStack(spacing: 4) {
                                    if let thumb = images[item.id] {
                                        Image(uiImage: thumb).resizable().scaledToFill()
                                            .frame(width: 72, height: 50)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                    Text(verbatim: "#\(item.assignedFrameIndex + 1)")
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .foregroundStyle(selected ? theme.primary : theme.onSurfaceVariant)
                                }
                                .padding(5)
                                .background(selected ? theme.primary.opacity(0.14) : theme.surfaceContainerLow,
                                            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .stroke(selected ? theme.primary.opacity(0.5) : Color.clear, lineWidth: 1.2)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 2)
                }.accessibilityIdentifier("angles.savedPager")
            }
            angleList(frame: frame)
        }
    }

    private var firstImage: UIImage? {
        selectedFrame.flatMap { images[$0.id] }
    }

    private func angles(for frame: SavedAngleFrame) -> [OpenJumpCore.Angle] {
        frame.marks.compactMap { mark in
            guard let id = try? AngleId(Int64(mark.ordinal + 1)) else { return nil }
            return try? OpenJumpCore.Angle(
                id: id, name: mark.name,
                colorArgb: mark.colorArgb, visible: mark.visible,
                markers: AngleMarkers(
                    a: AnglePoint(x: mark.pointAX, y: mark.pointAY),
                    b: AnglePoint(x: mark.pointBX, y: mark.pointBY),
                    c: AnglePoint(x: mark.pointCX, y: mark.pointCY)
                )
            )
        }
    }

    private func prepareShareAll() {
        let ownerName = analysis.ownerID.flatMap { id in
            state.athletes.first { $0.id == id }?.name
        }
        let rendered = analysis.frames.compactMap { frame -> UIImage? in
            guard let image = images[frame.id] else { return nil }
            return AngleShareCardRenderer.render(
                image: image,
                angles: angles(for: frame),
                sourceSize: CGSize(width: frame.imageWidth, height: frame.imageHeight),
                preset: analysis.effectivePreset,
                formula: analysis.effectiveFormula,
                titleKey: nil,
                titleText: resolvedTitleText,
                athleteName: ownerName,
                date: analysis.createdAt,
                format: .post4x5,
                theme: colorScheme == .dark ? .dark : .light,
                colorblindMode: state.preferences.colorblindMode,
                language: language,
                locale: state.preferences.effectiveLocale
            )
        }
        guard rendered.count == analysis.frames.count, !rendered.isEmpty else { return }
        shareAllImages = rendered
        showShareAll = true
    }

    private func exportCSV() {
        let csv = AngleResultCsvExport.write(
            analysis: analysis,
            athleteName: state.athletes.first { $0.id == analysis.ownerID }?.name,
            locale: state.preferences.effectiveLocale
        )
        guard let file = ResultCSVWriter.write(csv, filePrefix: "openjump-angles") else { return }
        csvTempURL = file.url
        csvShareFile = file
    }

    @ViewBuilder
    private func savedFrameCanvas(frame: SavedAngleFrame, image: UIImage) -> some View {
        SavedAngleFrameCanvas(
            image: image,
            angles: angles(for: frame),
            sourceSize: CGSize(width: frame.imageWidth, height: frame.imageHeight),
            formula: analysis.effectiveFormula,
            language: language,
            locale: state.preferences.effectiveLocale
        )
    }

    private func savedComparisonSections() -> [AngleComparisonSection] {
        guard let reference = analysis.frames.first else { return [] }
        let locale = state.preferences.effectiveLocale
        var sections: [AngleComparisonSection] = []
        for mark in reference.marks {
            guard let baseline = savedReading(for: mark) else { continue }
            var entries: [AngleComparisonEntry] = []
            for frame in analysis.frames where frame.id != reference.id {
                let sameName = frame.marks.filter { $0.name == mark.name }
                let chosen: [SavedAngleMark]
                if !sameName.isEmpty {
                    chosen = sameName

                } else {
                    chosen = []
                }
                for other in chosen {
                    guard let reading = savedReading(for: other) else { continue }
                    entries.append(AngleComparisonEntry(
                        id: "\(frame.id.uuidString)-\(other.id.uuidString)-\(mark.id.uuidString)",
                        label: "\(savedFrameLabel(frame)) · \(other.name)",
                        valueText: reading.text,
                        deltaText: AngleComparisonMath.delta(
                            baselineDegrees: baseline.degrees,
                            otherDegrees: reading.degrees
                        ).flatMap { comparisonDelta($0, locale: locale) }
                    ))
                }
            }
            sections.append(AngleComparisonSection(
                id: mark.id.uuidString,
                baselineLabel: "\(savedFrameLabel(reference)) · \(mark.name)",
                baselineText: baseline.text,
                entries: entries
            ))
        }
        return sections
    }

    private func savedFrameLabel(_ frame: SavedAngleFrame) -> String {
        String(
            format: AppText.string("angle_multi_frame_frame_label", language: language),
            locale: state.preferences.effectiveLocale,
            frame.assignedFrameIndex + 1
        )
    }

    private func savedReading(for mark: SavedAngleMark) -> (degrees: Double, text: String)? {
        guard let id = try? AngleId(Int64(mark.ordinal + 1)),
              let angle = try? OpenJumpCore.Angle(
                id: id, name: mark.name,
                colorArgb: mark.colorArgb, visible: mark.visible,
                markers: AngleMarkers(
                    a: AnglePoint(x: mark.pointAX, y: mark.pointAY),
                    b: AnglePoint(x: mark.pointBX, y: mark.pointBY),
                    c: AnglePoint(x: mark.pointCX, y: mark.pointCY)
                )
              ),
              let reading = AngleClinicalMath.evaluate(angle: angle, formula: analysis.effectiveFormula) else {
            return nil
        }
        let rounded = AngleComparisonMath.roundedDisplayDegrees(reading.displayDegrees)
            ?? reading.displayDegrees
        let text = rounded.formatted(
            .number.precision(.fractionLength(0...1)).locale(state.preferences.effectiveLocale)
        ) + "°"
        return (rounded, text)
    }

    private func angleList(frame: SavedAngleFrame) -> some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
            Text(AppText.string("angles.result.readingsTitle", language: language))
                .font(.headline.weight(.bold))
                .foregroundStyle(theme.onSurface)
                .accessibilityAddTraits(.isHeader)

            OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                VStack(spacing: 0) {
                    ForEach(Array(frame.marks.enumerated()), id: \.element.id) { idx, mark in
                        HStack(spacing: OpenJumpSpacing.sm) {
                            Circle()
                                .fill(AngleColorCoding.color(fromArgb: mark.colorArgb))
                                .frame(width: 10, height: 10)
                            Text(verbatim: mark.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(theme.onSurface)
                            Spacer()
                            if let id = try? AngleId(Int64(mark.ordinal + 1)),
                               let angle = try? OpenJumpCore.Angle(
                                id: id, name: mark.name,
                                colorArgb: mark.colorArgb, visible: mark.visible,
                                markers: AngleMarkers(
                                    a: AnglePoint(x: mark.pointAX, y: mark.pointAY),
                                    b: AnglePoint(x: mark.pointBX, y: mark.pointBY),
                                    c: AnglePoint(x: mark.pointCX, y: mark.pointCY)
                                )
                            ),
                               let reading = AngleClinicalMath.evaluate(angle: angle, formula: analysis.effectiveFormula) {
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(verbatim: reading.displayDegrees.formatted(.number.precision(.fractionLength(0...1)).locale(state.preferences.effectiveLocale)) + "°")
                                        .font(.title3.weight(.bold).monospacedDigit())
                                        .foregroundStyle(theme.onSurface)
                                    if let key = savedQualifierLocalizationKey(reading.qualifier) {
                                        Text(AppText.string(key, language: language))
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(theme.primary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(theme.primary.opacity(0.12), in: Capsule())
                                    }
                                }
                            }
                        }
                        .frame(minHeight: 48)
                        .padding(.vertical, 4)
                        if idx + 1 < frame.marks.count {
                            Divider().overlay(theme.outlineVariant.opacity(0.35))
                        }
                    }
                }
            }
        }
    }

    private func savedQualifierLocalizationKey(_ qualifier: AngleClinicalQualifier) -> String? {
        switch qualifier {
        case .hyperextension: return "angles.qualifier.hyperextension"
        case .aboveHorizontal: return "angles.qualifier.aboveHorizontal"
        case .belowHorizontal: return "angles.qualifier.belowHorizontal"
        case .none: return nil
        }
    }

    private func loadTemplates() async {
        guard let store = state.store else { return }
        customTemplates = (try? await store.angleTemplates(includeArchived: true)) ?? []
    }

    private func loadImages() async {
        guard let store = try? PrivateAngleImageStore.defaultStore() else { return }
        for frame in analysis.frames {
            if Task.isCancelled { return }
            // Verify (size + SHA-256) and read in one off-main pass; both are
            // full-file I/O and must not block the saved viewer's main actor.
            let key = frame.imageKey
            let expectedSha = frame.imageSha256
            let expectedBytes = frame.imageByteCount
            let data: Data? = await Task.detached(priority: .userInitiated) {
                try? store.readVerified(
                    key: key,
                    expectedSha256: expectedSha,
                    expectedByteCount: expectedBytes
                )
            }.value
            if Task.isCancelled { return }
            guard let data,
                  let image = await ImageDownsampleCache.shared.image(
                      for: data,
                      key: key,
                      maxPixel: ImageDownsamplePolicy.displayMaxPixel
                  ) else {
                damagedFrameIDs.insert(frame.id)
                continue
            }
            if Task.isCancelled { return }
            images[frame.id] = image
        }
    }

    private func deleteAnalysis() async {
        guard let store = state.store else { return }
        do {
            let keys = try await store.deleteAngleAnalysis(id: analysis.id)
            if let imageStore = try? PrivateAngleImageStore.defaultStore() {
                for key in keys { try? imageStore.delete(key: key) }
            }
            state.historyDidCommit()
            onDeleted()
            dismiss()
        } catch {
            // Keep the viewer open; the list reload surfaces the failure.
        }
    }
}

// MARK: - Angle Studio precision overlays and comparison

/// Circular magnifier over the displayed image, centred on a canvas point.
struct AngleLoupeOverlay: View {
    let image: UIImage
    let displayedRect: (x: Double, y: Double, width: Double, height: Double)
    let focusCanvas: CGPoint
    var diameter: CGFloat = 118
    var factor: CGFloat = 2.6
    @Environment(\.openJumpAccent) private var accentColor

    var body: some View {
        let safeDiameter = max(diameter.isFinite ? diameter : 108, 1)
        let safeFactor = max(factor.isFinite ? factor : 1, 1)
        let safeW = displayedRect.width.isFinite && displayedRect.width > 0 ? CGFloat(displayedRect.width) : 0
        let safeH = displayedRect.height.isFinite && displayedRect.height > 0 ? CGFloat(displayedRect.height) : 0
        let safeX = displayedRect.x.isFinite ? CGFloat(displayedRect.x) : 0
        let safeY = displayedRect.y.isFinite ? CGFloat(displayedRect.y) : 0
        let focusX = focusCanvas.x.isFinite ? focusCanvas.x : 0
        let focusY = focusCanvas.y.isFinite ? focusCanvas.y : 0

        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            if safeW > 0, safeH > 0 {
                let rectWidth = safeW * safeFactor
                let rectHeight = safeH * safeFactor
                let originX = size.width * 0.5 - (focusX - safeX) * safeFactor
                let originY = size.height * 0.5 - (focusY - safeY) * safeFactor
                let drawRect = CGRect(x: originX, y: originY, width: rectWidth, height: rectHeight)
                if drawRect.origin.x.isFinite, drawRect.origin.y.isFinite,
                   drawRect.size.width.isFinite, drawRect.size.height.isFinite {
                    context.draw(Image(uiImage: image), in: drawRect)
                }
            }
            let crossColor = accentColor.opacity(0.7)
            context.fill(
                Path(CGRect(x: size.width * 0.5 - 0.5, y: 0, width: 1, height: size.height)),
                with: .color(crossColor)
            )
            context.fill(
                Path(CGRect(x: 0, y: size.height * 0.5 - 0.5, width: size.width, height: 1)),
                with: .color(crossColor)
            )
        }
        .frame(width: safeDiameter, height: safeDiameter)
        .clipShape(Circle())
        .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 2))
        .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
        .accessibilityHidden(true)
    }
}

private func comparisonDelta(_ delta: Double, locale: Locale) -> String? {
    guard delta.isFinite else { return nil }
    let rounded = (delta * 10).rounded() / 10
    guard abs(rounded) >= 0.05 else { return "0°" }
    let text = abs(rounded).formatted(
        .number.precision(.fractionLength(0...1)).locale(locale)
    )
    return (rounded > 0 ? "+" : "−") + text + "°"
}

private struct AngleComparisonEntry: Identifiable {
    let id: String
    let label: String
    let valueText: String
    let deltaText: String?
}

private struct AngleComparisonSection: Identifiable {
    let id: String
    let baselineLabel: String
    let baselineText: String
    let entries: [AngleComparisonEntry]
}

/// Read-only comparison sheet shared by the editor and the saved viewer.
private struct AngleComparisonSheet: View {
    let language: AppLanguage
    let sections: [AngleComparisonSection]
    let frames: [AngleReviewFrame]
    let formula: AngleReadingFormula
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openJumpTheme) private var theme

    private var hasEntries: Bool { sections.contains { !$0.entries.isEmpty } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenJumpSpacing.lg) {
                    AngleComparisonView(frames: frames, formula: formula, language: language)
                    Text(AppText.string("angle_ref_difference", language: language))
                        .font(.footnote)
                        .foregroundStyle(theme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                    if sections.isEmpty || !hasEntries {
                        Text(AppText.string("angles.compare.empty", language: language))
                            .font(.subheadline)
                            .foregroundStyle(theme.onSurfaceVariant)
                    }
                    ForEach(sections) { section in
                        OpenJumpCard(surface: .low, padding: OpenJumpSpacing.md, cornerRadius: OpenJumpRadius.lg) {
                            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                                HStack(alignment: .firstTextBaseline, spacing: OpenJumpSpacing.sm) {
                                    Text(verbatim: section.baselineLabel)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(theme.onSurface)
                                    Spacer(minLength: OpenJumpSpacing.xs)
                                    Text(verbatim: section.baselineText)
                                        .font(.title3.bold().monospacedDigit())
                                        .foregroundStyle(theme.primary)
                                }
                                if !section.entries.isEmpty {
                                    Divider()
                                    ForEach(section.entries) { entry in
                                        HStack(alignment: .firstTextBaseline, spacing: OpenJumpSpacing.sm) {
                                            Text(verbatim: entry.label)
                                                .font(.subheadline)
                                                .foregroundStyle(theme.onSurfaceVariant)
                                                .lineLimit(2)
                                            Spacer(minLength: OpenJumpSpacing.xs)
                                            Text(verbatim: entry.valueText)
                                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                                .foregroundStyle(theme.onSurface)
                                            if let deltaText = entry.deltaText {
                                                Text(verbatim: deltaText)
                                                    .font(.caption.weight(.bold).monospacedDigit())
                                                    .foregroundStyle(theme.primary)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(theme.primaryContainer.opacity(0.55), in: Capsule())
                                            }
                                        }
                                        .frame(minHeight: 36)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding()
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(AppText.string("angle_ref_compare", language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppText.string("common.close", language: language)) { dismiss() }
                }
            }
        }
        .accessibilityIdentifier("angles.compareSheet")
    }
}

/// Read-only saved frame canvas with pinch/zoom, pan, double-tap zoom and a
/// loupe. The scientific overlay is still drawn from the frozen model; zoom and
/// pan only change the presentation transform.
private struct SavedAngleFrameCanvas: View {
    let image: UIImage
    let angles: [OpenJumpCore.Angle]
    /// Original stored PNG pixel size. Markers are in this coordinate space;
    /// `image` may be a downsampled decode, so viewport geometry must use the
    /// source size while the image is drawn into the fitted rect.
    let sourceSize: CGSize
    let formula: AngleReadingFormula
    let language: AppLanguage
    let locale: Locale
    @Environment(\.openJumpAccent) private var accentColor
    @Environment(\.openJumpTheme) private var theme
    @State private var zoom: Double = 1
    @State private var panX: Double = 0
    @State private var panY: Double = 0
    @State private var pinchBaseZoom: Double = 0
    @State private var pinchBasePanX: Double = 0
    @State private var pinchBasePanY: Double = 0
    @State private var panActive = false
    @State private var panStartX: Double = 0
    @State private var panStartY: Double = 0
    @State private var showLoupe = false
    @State private var pinching = false
    @State private var didPinchInGesture = false

    private var geometry: VideoPresentationGeometry {
        let width = Int(sourceSize.width) > 0
            ? Int(sourceSize.width)
            : (image.cgImage?.width ?? Int(image.size.width))
        let height = Int(sourceSize.height) > 0
            ? Int(sourceSize.height)
            : (image.cgImage?.height ?? Int(image.size.height))
        return (try? VideoPresentationGeometry(width: width, height: height))
            ?? (try! VideoPresentationGeometry(width: 1, height: 1))
    }

    var body: some View {
        GeometryReader { proxy in
            let transform = AngleViewportTransform(
                geometry: geometry,
                canvasWidth: Double(proxy.size.width),
                canvasHeight: Double(proxy.size.height),
                zoom: zoom, panX: panX, panY: panY
            )
            let rect = transform.displayedRect
            let focusImage = angles.first?.markers.b
                ?? AnglePoint(x: Double(geometry.width) / 2, y: Double(geometry.height) / 2)
            let focusCanvas = transform.imageToCanvas(focusImage)
            ZStack {
                Color.black
                Image(uiImage: image)
                    .resizable()
                    .frame(width: CGFloat(rect.width), height: CGFloat(rect.height))
                    .position(x: CGFloat(rect.x + rect.width / 2), y: CGFloat(rect.y + rect.height / 2))
                Canvas { context, size in
                    AngleCanvasDrawing.draw(
                        context: context, size: size,
                        angles: angles,
                        selectedAngleId: nil,
                        transform: transform
                    ) { angle in
                        guard case .measured(let degrees) = angle.measurement else { return nil }
                        let reading = AngleClinicalMath.evaluate(angle: angle, formula: formula)
                        let value = reading?.displayDegrees ?? degrees
                        return value.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + "°"
                    }
                }
            }
            .contentShape(Rectangle())
            .overlay {
                if zoom > 1.05 {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 4)
                                .onChanged { value in
                                    guard !pinching, !didPinchInGesture else { return }
                                    if !panActive {
                                        panActive = true
                                        panStartX = panX
                                        panStartY = panY
                                    }
                                    let fitted = transform.fittedRect
                                    let clamped = AngleViewportTransform.clampedPan(
                                        panX: panStartX + Double(value.translation.width),
                                        panY: panStartY + Double(value.translation.height),
                                        fitted: fitted, zoom: zoom
                                    )
                                    panX = clamped.x
                                    panY = clamped.y
                                }
                                .onEnded { _ in
                                    panActive = false
                                    if !pinching {
                                        didPinchInGesture = false
                                    }
                                }
                        )
                }
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 4) {
                    savedZoomButton("minus.magnifyingglass", labelKey: "angles.zoomOut") {
                        savedZoom(zoom - 0.5)
                    }
                    Text(verbatim: "\(zoom.formatted(.number.precision(.fractionLength(0...1)).locale(locale)))×")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .frame(minHeight: 36)
                        .background(Color.black.opacity(0.55), in: Capsule())
                    savedZoomButton("plus.magnifyingglass", labelKey: "angles.zoomIn") {
                        savedZoom(zoom + 0.5)
                    }
                    savedZoomButton("arrow.counterclockwise", labelKey: "angles.zoomReset") {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            zoom = 1; panX = 0; panY = 0
                        }
                    }
                    savedZoomButton(showLoupe ? "magnifyingglass.circle.fill" : "magnifyingglass.circle", labelKey: "angles.loupe") {
                        showLoupe.toggle()
                    }
                }
                .padding(8)
            }
            .overlay(alignment: .topLeading) {
                if showLoupe {
                    AngleLoupeOverlay(
                        image: image,
                        displayedRect: rect,
                        focusCanvas: CGPoint(x: focusCanvas.x, y: focusCanvas.y)
                    )
                    .padding(8)
                    .allowsHitTesting(false)
                }
            }
            .focalPinch(
                onBegan: { _ in
                    pinching = true
                    didPinchInGesture = true
                    pinchBaseZoom = zoom
                    pinchBasePanX = panX
                    pinchBasePanY = panY
                },
                onChanged: { pinch in
                    let result = AngleViewportTransform.anchoredPinch(
                        startZoom: pinchBaseZoom > 0 ? pinchBaseZoom : zoom,
                        proposedZoom: (pinchBaseZoom > 0 ? pinchBaseZoom : zoom) * Double(pinch.scale),
                        startPanX: pinchBasePanX,
                        startPanY: pinchBasePanY,
                        startFocalX: Double(pinch.startLocation.x),
                        startFocalY: Double(pinch.startLocation.y),
                        currentFocalX: Double(pinch.currentLocation.x),
                        currentFocalY: Double(pinch.currentLocation.y),
                        fitted: transform.fittedRect,
                        maxZoom: 6.0
                    )
                    zoom = result.zoom
                    panX = result.panX
                    panY = result.panY
                },
                onEnded: { _ in
                    pinching = false
                    if !panActive {
                        didPinchInGesture = false
                    }
                    pinchBaseZoom = 0
                    if zoom <= 1.05 { zoom = 1; panX = 0; panY = 0 }
                }
            )
            .onTapGesture(count: 2) {
                withAnimation(.easeInOut(duration: 0.15)) {
                    if zoom > 1.05 {
                        zoom = 1; panX = 0; panY = 0
                    } else {
                        zoom = 2
                    }
                }
            }
        }
        .frame(height: 360)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("angles.savedCanvas")
    }

    private func savedZoom(_ value: Double) {
        let clamped = AngleViewportTransform.clampedZoom(value)
        withAnimation(.easeInOut(duration: 0.12)) {
            zoom = clamped
            if clamped <= 1.05 { panX = 0; panY = 0 }
        }
    }

    private func savedZoomButton(_ symbol: String, labelKey: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .background(Color.black.opacity(0.55), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AppText.string(labelKey, language: language))
    }
}

extension View {
    /// Pushes `SavedAngleDetailView` horizontally inside a `NavigationStack`
    /// matching `encoderDestination`.
    func angleDestination(
        _ selection: Binding<SavedAngleAnalysis?>,
        state: AppState,
        onDeleted: @escaping () -> Void = {}
    ) -> some View {
        navigationDestination(isPresented: Binding(
            get: { selection.wrappedValue != nil },
            set: { if !$0 { selection.wrappedValue = nil } }
        )) {
            if let analysis = selection.wrappedValue {
                SavedAngleDetailView(
                    state: state,
                    analysis: analysis,
                    isPushed: true,
                    onDeleted: onDeleted
                )
                .id(analysis.id)
            }
        }
    }
}
#endif
