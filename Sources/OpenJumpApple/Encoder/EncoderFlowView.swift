#if os(iOS)
import AVFoundation
import Combine
import OpenJumpCore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Persistent `ObservableObject` backing the staged Encoder / VBT flow so
/// `NavigationStack` destinations and `.sheet`s always subscribe to state updates
/// instead of capturing a value copy of `EncoderFlowView`.
@MainActor
final class EncoderFlowModel: ObservableObject {
    let state: AppState
    let camera = JumpVideoCaptureFacade()
    var onDismissFlow: (() -> Void)?
    private var stateObservation: AnyCancellable?

    @Published var flowPath: [EncoderFlowRoute] = []
    @Published var exercise: EncoderExercise
    @Published var loadDrafts: EncoderLoadDrafts
    @Published var timingMode: VideoTimingMode = .realTime
    @Published var slowFactor: Double = 2.0
    @Published var detectedSlowMotionFactor: Double? = nil

    @Published var videoURL: URL?
    var importedVideo: ImportedJumpVideo?
    @Published var sourceKind: String = "FILES"
    var demoTitle: String? {
        guard sourceKind == "DEMO" else { return nil }
        return AppText.string(exercise == .pullUp ? EncoderDemo.pullUp.titleKey : EncoderDemo.squat.titleKey, language: language)
    }
    @Published var inspection: EncoderVideoTracker.VideoInspection?
    @Published var currentFrameIndex: Int = 0
    @Published var frameImage: UIImage?
    var frameLoadTask: Task<Void, Never>?
    var framePrefetchTask: Task<Void, Never>?
    @Published var trimDraft = EncoderTrimDraft()
    @Published var selectedPhoto: PhotosPickerItem?
    @Published var showFileImporter = false
    @Published var isImporting = false
    @Published var importProgress: Double? = nil
    var importTask: Task<Void, Never>? = nil

    @Published var calibrationMethod: EncoderCalibrationMethod = .manualAB
    @Published var target: CalibrationTarget = .pointA
    @Published var pointA = CGPoint(x: 0.30, y: 0.50)
    @Published var pointB = CGPoint(x: 0.70, y: 0.50)
    @Published var seed = CGPoint(x: 0.50, y: 0.50)
    @Published var referenceText: String
    private var referenceIsImperial: Bool

    // E3 plate detection & tracking recovery hooks
    @Published var detectedPlate: PlateDetection? = nil
    /// Frame where `detectedPlate` geometry was measured (canonical frame index).
    @Published var plateFrameIndex: Int? = nil
    /// Frame where the manual seed (A/B mode) was placed.
    @Published var seedFrameIndex: Int = 0
    @Published var obliqueConfirmed: Bool = false
    /// True after any interactive geometry edit/4-point fit; explicit user
    /// adjustment satisfies the review policy even when perspective is oblique.
    @Published var plateAdjusted: Bool = false
    /// Provenance of the current plate proposal for review/diagnostics.
    @Published var plateProvenance: PlateProposalProvenance? = nil
    /// Invalidates in-flight detect/relock tasks when geometry/four-point edits
    /// or a newer detection start.
    var plateDetectionToken: Int = 0
    @Published var isDetectingPlate: Bool = false
    @Published var plateHintMessage: String? = nil
    var recoveryPriorObservations: [TrackingObservation] = []
    @Published var recoveryStartPtsUs: Int64? = nil

    @Published var analysis: EncoderAnalysis?
    @Published var sessionNotes: String = ""
    @Published var progressValue: Double = 0
    @Published var isAnalyzing = false
    var analyzeTask: Task<Void, Never>?
    @Published var errorText: String?
    private var loadErrorActive = false
    @Published var savedSession: SavedEncoderSession?
    @Published var savedFlag = false
    @Published var saving = false
    @Published var sessionDate: Date = Date()
    @Published var sessionDateFromVideo = false
    @Published var videoArchiveFailed = false
    @Published var isRetryingVideoArchive = false
    @Published var failedArchiveVideoURL: URL?
    private var failedArchiveSessionID: UUID?
    private var failedArchiveIsLiveTemp = false
    private var failedArchiveOwnedImport: ImportedJumpVideo?
    @Published var showHelpSheet = false
    @Published var showDeleteResultConfirmation = false

    init(state: AppState, autoStartDemo: EncoderDemo? = nil, onDismissFlow: (() -> Void)? = nil) {
        self.state = state
        self.onDismissFlow = onDismissFlow
        let locale = state.preferences.effectiveLocale
        let isImperial = state.preferences.units.shortLength == .inches
        let initialRef: String
        if isImperial {
            let inches = MeasurementPresentation.shortLength(state.preferences.plateDiameterCm, as: .inches)
            initialRef = inches.formatted(.number.precision(.fractionLength(1)).locale(locale))
        } else {
            let meters = state.preferences.plateDiameterCm / 100
            initialRef = meters.formatted(.number.precision(.fractionLength(2...3)).locale(locale))
        }
        self.exercise = autoStartDemo?.exercise ?? state.preferences.lastEncoderExercise
        self.referenceText = initialRef
        self.referenceIsImperial = isImperial
        self.loadDrafts = EncoderLoadDrafts(
            defaultsKg: state.preferences.encoderDefaultLoadsKg,
            units: state.preferences.units,
            locale: locale
        )
        stateObservation = state.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.objectWillChange.send() }
        }
    }

    func dispose() {
        importTask?.cancel()
        importTask = nil
        analyzeTask?.cancel()
        analyzeTask = nil
        frameLoadTask?.cancel()
        frameLoadTask = nil
        framePrefetchTask?.cancel()
        framePrefetchTask = nil
        if importedVideo == nil, let url = videoURL,
           url.standardizedFileURL.path.hasPrefix(FileManager.default.temporaryDirectory.standardizedFileURL.path) {
            try? FileManager.default.removeItem(at: url)
        }
        importedVideo?.dispose()
        importedVideo = nil
    }

    var language: AppLanguage { state.preferences.language }
    var locale: Locale { state.preferences.effectiveLocale }

    /// Temporary text for the active exercise. It is intentionally kept apart
    /// from the canonical kg value in `EncoderLoadDrafts`.
    var loadText: String {
        get { loadDrafts.text(exercise) }
        set {
            var updated = loadDrafts
            updated.edit(exercise, text: newValue, units: state.preferences.units)
            loadDrafts = updated
            clearLoadErrorIfResolved()
        }
    }

    var validLoadKg: Double? {
        loadDrafts.canonicalKg(exercise, units: state.preferences.units, locale: locale)
    }

    var loadInputIsInvalid: Bool {
        loadDrafts.hasInvalidCurrentValue(exercise, units: state.preferences.units, locale: locale)
    }

    var activeAthlete: Athlete? {
        let selected = state.preferences.selectedAthleteID
        return state.athletes.first(where: { $0.id == selected && $0.archivedAt == nil })
            ?? state.athletes.first(where: { $0.archivedAt == nil })
    }

    var resolvedTrimRange: EncoderTrackingRange? {
        EncoderTrackingRangePolicy.resolvePreCalibration(draft: trimDraft, frameTimesUs: inspection?.frameTimesUs)
    }

    var lastFrameIndex: Int {
        max((inspection?.frameTimesUs.count ?? 1) - 1, 0)
    }

    var plateMatchesCurrentFrame: Bool {
        detectedPlate != nil && plateFrameIndex == currentFrameIndex
    }

    var plateMatchesStartFrame: Bool {
        detectedPlate != nil && plateFrameIndex == trimDraft.startFrameIndex
    }

    var manualSeedMatchesStartFrame: Bool {
        seedFrameIndex == trimDraft.startFrameIndex
    }

    /// Removes the result currently on screen: an already-saved session is
    /// deleted from the store, an unsaved analysis is simply discarded and
    /// the flow returns to the previous calibration/setup step.
    func deleteCurrentResult() {
        analyzeTask?.cancel()
        let savedID = savedSession?.id
        analysis = nil
        savedSession = nil
        savedFlag = false
        flowPath.removeAll(where: { $0 == .result })
        if let savedID, let store = state.store {
            let videoBase = state.savedEncoderVideoDirectory
            Task {
                _ = try? await store.deleteEncoderSession(id: savedID)
                SavedEncoderVideoStore.delete(sessionID: savedID, baseDirectory: videoBase)
                state.historyDidCommit()
            }
        }
    }

    func removeRepetition(ordinal: Int, from currentAnalysis: EncoderAnalysis) {
        guard let updated = try? EncoderAnalyzer.removeRepetition(analysis: currentAnalysis, ordinal: ordinal) else {
            return
        }
        self.analysis = updated
        guard let saved = savedSession, let store = state.store else { return }
        let savedReps = updated.repetitions.map { SavedEncoderRepetition($0) }
        Task {
            do {
                try await store.replaceEncoderSessionRepetitions(
                    id: saved.id,
                    repetitions: savedReps,
                    bestMcv: updated.bestMcv,
                    setVelocityLoss: updated.setVelocityLoss
                )
                if let reloaded = try? await store.encoderSession(id: saved.id) {
                    self.savedSession = reloaded
                }
                state.historyDidCommit()
            } catch {
                self.errorText = AppText.string("encoder.errorGeneric", language: language)
            }
        }
    }

    // MARK: - Calibration math

    /// Reference length (plate diameter or A→B) valid for 10...300 cm, matching
    /// the live free-point reference range and covering plate sizes 10...60 cm.
    static let referenceLengthRangeM: ClosedRange<Double> = 0.10...3.00

    var isImperialReference: Bool { state.preferences.units.shortLength == .inches }

    var activePlateDiameterMeters: Double? {
        EncoderParse.double(referenceText, locale: locale).flatMap { raw in
            let meters = isImperialReference ? raw * 0.0254 : raw
            return meters.isFinite && Self.referenceLengthRangeM.contains(meters) ? meters : nil
        }
    }

    func formattedReferenceText(forMeters meters: Double) -> String {
        if isImperialReference {
            return EncoderParse.format(meters / 0.0254, locale: locale, decimals: 1)
        }
        return EncoderParse.format(meters, locale: locale, decimals: 2)
    }

    func rebaseReferenceLength(to newUnits: UnitProfile) {
        let nextImperial = newUnits.shortLength == .inches
        guard nextImperial != referenceIsImperial else { return }
        if let raw = EncoderParse.double(referenceText, locale: locale), raw.isFinite, raw > 0 {
            let meters = referenceIsImperial ? raw * 0.0254 : raw
            if Self.referenceLengthRangeM.contains(meters) {
                referenceText = nextImperial
                    ? EncoderParse.format(meters / 0.0254, locale: locale, decimals: 1)
                    : EncoderParse.format(meters, locale: locale, decimals: 2)
            }
        }
        referenceIsImperial = nextImperial
    }

    var metersPerPixel: Double? {
        guard let inspection, inspection.width > 0, inspection.height > 0,
              let reference = activePlateDiameterMeters else { return nil }
        switch calibrationMethod {
        case .manualAB:
            let a = ImagePoint(x: Double(pointA.x) * Double(inspection.width), y: Double(pointA.y) * Double(inspection.height))
            let b = ImagePoint(x: Double(pointB.x) * Double(inspection.width), y: Double(pointB.y) * Double(inspection.height))
            // Enforce the shared 8 px minimum reference separation and positive
            // finite reference length instead of trusting an unvalidated division.
            return (try? MetricScale.create(
                frameIndex: 0, pointA: a, pointB: b, referenceLengthM: reference
            ))?.metersPerPixel
        case .plate:
            guard let plate = detectedPlate else { return nil }
            if let perspective = plate.perspectiveModel() {
                let effectiveDiameter = perspective.effectiveVerticalDiameterPx
                guard effectiveDiameter >= MetricScale.minimumReferencePixels else { return nil }
                return reference / effectiveDiameter
            }
            guard plate.diameterPx >= MetricScale.minimumReferencePixels else { return nil }
            return reference / plate.diameterPx
        }
    }

    /// Review state of the current plate proposal: frame bounds, oblique
    /// warning, explicit adjustment/override and provenance.
    var plateReview: PlateProposalReview? {
        guard let plate = detectedPlate, let info = inspection,
              info.width > 0, info.height > 0 else { return nil }
        return PlateProposalPolicy.review(
            detection: plate,
            frameWidth: info.width,
            frameHeight: info.height,
            obliqueConfirmed: obliqueConfirmed,
            adjusted: plateAdjusted,
            provenance: plateProvenance
        )
    }

    var canStartAnalysis: Bool {
        guard videoURL != nil, metersPerPixel != nil else { return false }
        guard resolvedTrimRange != nil else { return false }
        let isRecovery = recoveryStartPtsUs != nil
        switch calibrationMethod {
        case .plate:
            guard detectedPlate != nil, let review = plateReview, review.canConfirm else { return false }
            if !isRecovery {
                guard plateFrameIndex == trimDraft.startFrameIndex else { return false }
            }
        case .manualAB:
            if !isRecovery {
                guard seedFrameIndex == trimDraft.startFrameIndex else { return false }
            }
        }
        return true
    }

    /// Stable per-exercise selection. The outgoing draft is confirmed before
    /// the active exercise changes, so switching never overwrites another
    /// exercise's text.
    func selectExercise(_ newExercise: EncoderExercise, persist: Bool = true) {
        guard newExercise != exercise else { return }
        commitActiveLoad()
        exercise = newExercise
        if persist {
            state.preferences.lastEncoderExercise = newExercise
        }
    }

    /// Validates/normalizes the active text. Blank reverts to the last valid
    /// value; invalid text stays visible and blocks starting the analysis.
    func commitActiveLoad() {
        var updated = loadDrafts
        updated.commit(exercise, units: state.preferences.units, locale: locale)
        loadDrafts = updated
        clearLoadErrorIfResolved()
    }

    /// Re-expresses all per-exercise drafts in the current mass unit and locale.
    func rebaseLoads() {
        var updated = loadDrafts
        updated.rebase(to: state.preferences.units, locale: locale)
        loadDrafts = updated
        refreshLoadError()
    }

    /// Applies a stepper delta in the visible mass unit through the canonical
    /// kilogram anchor so kg/lb toggles do not accumulate rounding error.
    func adjustLoad(displayDelta: Double) {
        var updated = loadDrafts
        updated.adjust(
            exercise,
            displayDelta: displayDelta,
            units: state.preferences.units,
            locale: locale
        )
        loadDrafts = updated
        clearLoadErrorIfResolved()
    }

    private func clearLoadErrorIfResolved() {
        guard loadErrorActive, validLoadKg != nil else { return }
        loadErrorActive = false
        errorText = nil
    }

    private func refreshLoadError() {
        guard loadErrorActive else { return }
        if validLoadKg != nil {
            loadErrorActive = false
            errorText = nil
        } else {
            errorText = AppText.string("encoder.loadInvalid", language: language)
        }
    }

    /// Commits the draft and reports whether a finite, non-negative load is
    /// available. Called before leaving setup or starting analysis.
    @discardableResult
    func prepareLoadForUse() -> Bool {
        commitActiveLoad()
        guard validLoadKg != nil else {
            loadErrorActive = true
            errorText = AppText.string("encoder.loadInvalid", language: language)
            return false
        }
        loadErrorActive = false
        errorText = nil
        return true
    }

    /// Fallback display value only; calculations/start actions must use
    /// `prepareLoadForUse()` or `validLoadKg` first.
    func displayLoadKg() -> Double {
        validLoadKg ?? loadDrafts.lastValidKg(exercise)
    }

    /// Writes a guided/programmatic load back into the visible input using
    /// the user's selected mass unit, preserving manual-edit ownership.
    func setLiveLoadKg(_ kilograms: Double) {
        guard kilograms.isFinite, kilograms >= 0 else { return }
        var updated = loadDrafts
        updated.setCanonicalKg(
            kilograms,
            for: exercise,
            units: state.preferences.units,
            locale: locale
        )
        loadDrafts = updated
    }

    // MARK: - Video import & frame scrubbing

    func adoptVideo(_ imported: ImportedJumpVideo, source: String) async {
        if importedVideo == nil, let oldURL = videoURL,
           oldURL.standardizedFileURL.path.hasPrefix(FileManager.default.temporaryDirectory.standardizedFileURL.path) {
            try? FileManager.default.removeItem(at: oldURL)
        }
        importedVideo?.dispose()
        importedVideo = imported
        sourceKind = source
        if source == "CAMERA" || source == "DEMO" {
            timingMode = .realTime
            detectedSlowMotionFactor = nil
        }
        videoURL = imported.url
        analysis = nil
        savedSession = nil
        sessionNotes = ""
        sessionDate = imported.captureDate ?? Date()
        sessionDateFromVideo = imported.captureDate != nil
        videoArchiveFailed = false
        failedArchiveVideoURL = nil
        failedArchiveSessionID = nil
        if source != "CAMERA" && source != "DEMO" {
            let url = imported.url
            Task {
                if let detected = await ImportedJumpVideo.extractCaptureDate(from: url) {
                    await MainActor.run {
                        guard self.videoURL == url, self.savedSession == nil else { return }
                        self.sessionDate = detected
                        self.sessionDateFromVideo = true
                    }
                }
            }
        }
        errorText = nil
        recoveryPriorObservations = []
        recoveryStartPtsUs = nil
        detectedPlate = nil
        plateFrameIndex = nil
        seedFrameIndex = 0
        obliqueConfirmed = false
        plateAdjusted = false
        plateProvenance = nil
        plateHintMessage = nil
        isDetectingPlate = false
        calibrationMethod = exercise == .pullUp ? .manualAB : .plate
        target = .pointA
        pointA = CGPoint(x: 0.30, y: 0.50)
        pointB = CGPoint(x: 0.70, y: 0.50)
        seed = CGPoint(x: 0.50, y: 0.50)
        currentFrameIndex = 0
        trimDraft = EncoderTrimDraft()
        let info = await EncoderVideoTracker.inspectVideo(url: imported.url)
        guard !Task.isCancelled else {
            imported.dispose()
            if importedVideo?.id == imported.id {
                importedVideo = nil
                videoURL = nil
            }
            importProgress = nil
            isImporting = false
            return
        }
        inspection = info
        if source != "CAMERA" && source != "DEMO" {
            if let suggested = info?.suggestedSlowMotionFactor {
                detectedSlowMotionFactor = suggested
                timingMode = .slowMotion
                slowFactor = suggested
            } else {
                detectedSlowMotionFactor = nil
                timingMode = .realTime
            }
        }
        let initialFrame = await EncoderVideoTracker.frameImage(url: imported.url, atPtsUs: info?.frameTimesUs.first ?? 0)
        guard !Task.isCancelled else {
            imported.dispose()
            if importedVideo?.id == imported.id {
                importedVideo = nil
                videoURL = nil
            }
            importProgress = nil
            isImporting = false
            return
        }
        frameImage = initialFrame
        importProgress = nil
        isImporting = false
        var nextPath = flowPath.filter { $0 != .camera }
        if !nextPath.contains(.reference) {
            nextPath.append(.reference)
        }
        flowPath = nextPath
    }

    // MARK: - Plate detection and seed/start-frame alignment

    /// Runs plate detection on the currently rendered frame. On success the
    /// detection frame becomes the tracking start (Android tracks forward from
    /// the confirmed seed frame). On failure any previous geometry is cleared
    /// so a stale disk from another frame can never seed a new analysis.
    func detectPlate(hint: TrackingPoint?, allowAutoFallback: Bool = false) {
        guard let videoURL, let inspection, inspection.frameTimesUs.count >= 2 else { return }
        let times = inspection.frameTimesUs
        let frameIndex = min(max(currentFrameIndex, 0), times.count - 1)
        guard frameIndex < times.count - 1 else {
            plateHintMessage = AppText.string("encoder.plate.notFound", language: language)
            return
        }
        let ptsUs = times[frameIndex]
        let language = language
        let frameWidth = inspection.width
        let frameHeight = inspection.height
        isDetectingPlate = true
        plateHintMessage = nil
        plateDetectionToken += 1
        let token = plateDetectionToken
        Task { @MainActor in
            var result = await EncoderVideoTracker.detectPlate(
                url: videoURL, atPtsUs: ptsUs, hintPresentationPoint: hint
            )
            if result == nil, allowAutoFallback, hint != nil {
                result = await EncoderVideoTracker.detectPlate(
                    url: videoURL, atPtsUs: ptsUs, hintPresentationPoint: nil
                )
            }
            guard self.videoURL == videoURL, self.plateDetectionToken == token,
                  self.currentFrameIndex == frameIndex else {
                isDetectingPlate = false
                return
            }
            isDetectingPlate = false
            if let result {
                // Detectors allow a few working-frame pixels of overhang; clamp
                // into the presentation frame so review bounds do not reject a
                // valid edge detection (including recovery relocks).
                let bounded = PlateProposalPolicy.clampedDetection(
                    result, frameWidth: frameWidth, frameHeight: frameHeight
                ) ?? result
                let changed = abs(bounded.center.x - result.center.x) > 1e-6
                    || abs(bounded.center.y - result.center.y) > 1e-6
                    || abs(bounded.ellipseMajorAxisPx - result.ellipseMajorAxisPx) > 1e-6
                    || abs(bounded.ellipseMinorAxisPx - result.ellipseMinorAxisPx) > 1e-6
                detectedPlate = bounded
                plateFrameIndex = frameIndex
                obliqueConfirmed = false
                plateAdjusted = changed
                plateProvenance = changed ? .adjusted : nil
                plateHintMessage = nil
                if let existingRecovery = recoveryStartPtsUs, ptsUs >= existingRecovery {
                    recoveryPriorObservations = recoveryPriorObservations.filter { $0.timestampUs < ptsUs }
                    recoveryStartPtsUs = ptsUs
                } else if recoveryStartPtsUs != nil {
                    recoveryPriorObservations = []
                    recoveryStartPtsUs = nil
                }
                trimDraft.startFrameIndex = frameIndex
                if let end = trimDraft.endFrameIndex, end <= frameIndex {
                    trimDraft.endFrameIndex = nil
                }
                if currentFrameIndex != frameIndex {
                    seekFrame(to: frameIndex)
                }
            } else {
                detectedPlate = nil
                plateFrameIndex = nil
                obliqueConfirmed = false
                plateAdjusted = false
                plateProvenance = nil
                plateHintMessage = AppText.string("encoder.plate.notFound", language: language)
            }
        }
    }

    /// Applies interactively edited ellipse geometry: normalized, then clamped
    /// inside the presentation frame. Marks the proposal adjusted (explicit user
    /// edit, bypassing the oblique warning) and clears any recovery anchor.
    @discardableResult
    func updatePlateGeometry(
        center: TrackingPoint,
        majorAxisPx: Double,
        minorAxisPx: Double,
        angleRadians: Double? = nil
    ) -> Bool {
        guard let plate = detectedPlate, let info = inspection,
              info.width > 0, info.height > 0 else { return false }
        let angle = angleRadians ?? plate.ellipseAngleRadians
        let normalized = PlateProposalGeometry.normalizeEllipseAxes(
            axis1DiameterPx: max(majorAxisPx, minorAxisPx),
            axis2DiameterPx: min(majorAxisPx, minorAxisPx),
            axis1AngleRadians: angle
        )
        guard let clamped = PlateProposalGeometry.boundedEllipseGeometry(
            center: ImagePoint(x: center.x, y: center.y),
            requestedMajorAxisPx: normalized.majorAxisPx,
            requestedMinorAxisPx: normalized.minorAxisPx,
            angleRadians: normalized.angleRadians,
            width: info.width,
            height: info.height
        ) else { return false }
        detectedPlate = plate.withGeometry(
            center: TrackingPoint(x: clamped.center.x, y: clamped.center.y),
            majorAxisPx: clamped.majorAxisPx,
            minorAxisPx: clamped.minorAxisPx,
            angleRadians: normalized.angleRadians
        )
        plateAdjusted = true
        plateProvenance = .adjusted
        plateDetectionToken += 1
        plateHintMessage = nil
        return true
    }

    /// Fits a plate ellipse from 4+ rim taps on the current reported frame and
    /// enters review with explicit adjusted/four-point provenance. Returns false
    /// for degenerate taps or when the current frame is not markable.
    @discardableResult
    func applyPlateBoundaryPoints(_ points: [ImagePoint]) -> Bool {
        guard let videoURL, !videoURL.absoluteString.isEmpty,
              let info = inspection, info.width > 0, info.height > 0,
              info.frameTimesUs.count >= 2 else {
            plateHintMessage = AppText.string("encoder.plate.fourPointsSeek", language: language)
            return false
        }
        let times = info.frameTimesUs
        let frameIndex = min(max(currentFrameIndex, 0), times.count - 1)
        guard frameIndex < times.count - 1 else {
            plateHintMessage = AppText.string("encoder.plate.fourPointsSeek", language: language)
            return false
        }
        guard let fitted = PlateProposalGeometry.fitPlateEllipseFromBoundaryPoints(
            points, frameWidth: info.width, frameHeight: info.height
        ), let detection = PlateProposalPolicy.detection(
            from: fitted, frameWidth: info.width, frameHeight: info.height,
            mode: .manual, confidence: 0.9, provenance: .fourPoint
        ) else {
            plateHintMessage = AppText.string("encoder.plate.fourPointsRetry", language: language)
            return false
        }
        detectedPlate = detection
        plateFrameIndex = frameIndex
        obliqueConfirmed = false
        plateAdjusted = true
        plateProvenance = .fourPoint
        plateDetectionToken += 1
        plateHintMessage = nil
        let framePts = times[frameIndex]
        if let existingRecovery = recoveryStartPtsUs, framePts >= existingRecovery {
            recoveryPriorObservations = recoveryPriorObservations.filter { $0.timestampUs < framePts }
            recoveryStartPtsUs = framePts
        } else if recoveryStartPtsUs != nil {
            recoveryPriorObservations = []
            recoveryStartPtsUs = nil
        }
        trimDraft.startFrameIndex = frameIndex
        if let end = trimDraft.endFrameIndex, end <= frameIndex {
            trimDraft.endFrameIndex = nil
        }
        if currentFrameIndex != frameIndex {
            seekFrame(to: frameIndex)
        }
        return true
    }

    /// Manual A/B seed was edited at the current frame: that frame becomes the
    /// tracking start so the seed coordinates always belong to the first frame.
    func noteManualCalibrationEdited() {
        guard calibrationMethod == .manualAB else { return }
        let clamped = min(max(currentFrameIndex, 0), max(lastFrameIndex - 1, 0))
        seedFrameIndex = clamped
        trimDraft.startFrameIndex = clamped
        if let end = trimDraft.endFrameIndex, end <= clamped {
            trimDraft.endFrameIndex = nil
        }
        if let existingRecovery = recoveryStartPtsUs,
           let times = inspection?.frameTimesUs,
           times.indices.contains(clamped),
           times[clamped] >= existingRecovery {
            let newPts = times[clamped]
            recoveryPriorObservations = recoveryPriorObservations.filter { $0.timestampUs < newPts }
            recoveryStartPtsUs = newPts
        } else if recoveryStartPtsUs != nil {
            recoveryPriorObservations = []
            recoveryStartPtsUs = nil
        }
    }

    /// "Start here": moves the tracking start to the settled current frame.
    /// In plate mode Android re-locks the calibrated disk at the new start
    /// (assisted near the previous center, then automatic); if none is
    /// consistent the user is asked to tap the disk.
    func setStartAtCurrentFrame() {
        guard lastFrameIndex > 0 else { return }
        let clamped = min(currentFrameIndex, lastFrameIndex - 1)
        let previousCenter = detectedPlate?.center
        trimDraft.startFrameIndex = clamped
        if let end = trimDraft.endFrameIndex, end <= clamped {
            trimDraft.endFrameIndex = nil
        }
        recoveryPriorObservations = []
        recoveryStartPtsUs = nil
        if currentFrameIndex != clamped {
            seekFrame(to: clamped)
        }
        if calibrationMethod == .plate {
            // Allow a relock only against a plausible same-size disk.
            let previous = detectedPlate
            detectedPlate = nil
            plateFrameIndex = nil
            obliqueConfirmed = false
            plateAdjusted = false
            plateProvenance = nil
            if let previous {
                relockPlate(
                    at: clamped, hint: previousCenter,
                    referenceDiameterPx: previous.diameterPx
                )
            } else {
                detectPlate(hint: nil)
            }
        } else {
            seedFrameIndex = clamped
        }
    }

    func setEndAtCurrentFrame() {
        guard currentFrameIndex > trimDraft.startFrameIndex else { return }
        trimDraft.endFrameIndex = currentFrameIndex
        recoveryPriorObservations = []
        recoveryStartPtsUs = nil
    }

    func resetTrimToFullVideo() {
        trimDraft = EncoderTrimDraft()
        recoveryPriorObservations = []
        recoveryStartPtsUs = nil
        seekFrame(to: 0)
        if calibrationMethod == .plate {
            detectedPlate = nil
            plateFrameIndex = nil
            obliqueConfirmed = false
            plateAdjusted = false
            plateProvenance = nil
            detectPlate(hint: nil)
        } else {
            seedFrameIndex = 0
            seed = CGPoint(x: 0.50, y: 0.50)
            target = .seed
        }
    }

    private func relockPlate(at frameIndex: Int, hint: TrackingPoint?, referenceDiameterPx: Double) {
        guard let videoURL, let inspection, inspection.frameTimesUs.indices.contains(frameIndex) else { return }
        let times = inspection.frameTimesUs
        let ptsUs = times[frameIndex]
        let language = language
        let frameWidth = inspection.width
        let frameHeight = inspection.height
        isDetectingPlate = true
        plateHintMessage = nil
        plateDetectionToken += 1
        let token = plateDetectionToken
        Task { @MainActor in
            var accepted: PlateDetection?
            if let hint,
               let assisted = await EncoderVideoTracker.detectPlate(
                   url: videoURL, atPtsUs: ptsUs, hintPresentationPoint: hint
               ),
               EncoderTrackingRangePolicy.isAutoRelockPlateConsistent(
                   detectedDiameterPx: assisted.diameterPx,
                   referenceDiameterPx: referenceDiameterPx,
                   confidence: assisted.confidence
               ) {
                accepted = assisted
            }
            if accepted == nil,
               let automatic = await EncoderVideoTracker.detectPlate(
                   url: videoURL, atPtsUs: ptsUs, hintPresentationPoint: nil
               ),
               EncoderTrackingRangePolicy.isAutoRelockPlateConsistent(
                   detectedDiameterPx: automatic.diameterPx,
                   referenceDiameterPx: referenceDiameterPx,
                   confidence: automatic.confidence
               ) {
                accepted = automatic
            }
            guard self.videoURL == videoURL, self.currentFrameIndex == frameIndex,
                  self.plateDetectionToken == token else {
                isDetectingPlate = false
                return
            }
            isDetectingPlate = false
            if let accepted {
                let bounded = PlateProposalPolicy.clampedDetection(
                    accepted, frameWidth: frameWidth, frameHeight: frameHeight
                ) ?? accepted
                let changed = abs(bounded.center.x - accepted.center.x) > 1e-6
                    || abs(bounded.center.y - accepted.center.y) > 1e-6
                    || abs(bounded.ellipseMajorAxisPx - accepted.ellipseMajorAxisPx) > 1e-6
                    || abs(bounded.ellipseMinorAxisPx - accepted.ellipseMinorAxisPx) > 1e-6
                detectedPlate = bounded
                plateFrameIndex = frameIndex
                obliqueConfirmed = false
                plateAdjusted = changed
                plateProvenance = changed ? .adjusted : nil
                plateHintMessage = nil
            } else {
                detectedPlate = nil
                plateFrameIndex = nil
                obliqueConfirmed = false
                plateAdjusted = false
                plateProvenance = nil
                plateHintMessage = AppText.string("encoder.plate.notFound", language: language)
            }
        }
    }

    func startImportPhoto(_ item: PhotosPickerItem) {
        importTask?.cancel()
        importTask = Task {
            await importPhoto(item)
            importTask = nil
        }
    }

    func startImportFile(_ url: URL) {
        importTask?.cancel()
        importTask = Task {
            await importFile(url)
            importTask = nil
        }
    }

    func cancelImport() {
        importTask?.cancel()
        importTask = nil
        isImporting = false
        importProgress = nil
    }

    func importPhoto(_ item: PhotosPickerItem) async {
        errorText = nil
        importProgress = nil
        isImporting = true
        do {
            let imported = try await JumpVideoImporter.importPhotos(item) { [weak self] value in
                Task { @MainActor [weak self] in
                    guard let self, self.isImporting else { return }
                    self.importProgress = min(max(value, 0), 1)
                }
            }
            if Task.isCancelled {
                imported.dispose()
                importProgress = nil
                isImporting = false
                return
            }
            importProgress = nil
            await adoptVideo(imported, source: "PHOTOS")
        } catch is CancellationError {
            importProgress = nil
            isImporting = false
        } catch {
            importProgress = nil
            isImporting = false
            errorText = AppText.string(
                JumpVideoImporter.errorKey(for: error, fallback: "encoder.errorGeneric"),
                language: language
            )
        }
    }

    func importFile(_ url: URL) async {
        errorText = nil
        importProgress = nil
        isImporting = true
        do {
            let imported = try await JumpVideoImporter.importFile(url)
            if Task.isCancelled {
                imported.dispose()
                importProgress = nil
                isImporting = false
                return
            }
            await adoptVideo(imported, source: "FILES")
        } catch is CancellationError {
            importProgress = nil
            isImporting = false
        } catch {
            importProgress = nil
            isImporting = false
            errorText = AppText.string(
                JumpVideoImporter.errorKey(for: error, fallback: "encoder.errorGeneric"),
                language: language
            )
        }
    }

    func importDemo(_ demo: EncoderDemo) {
        guard !isImporting else { return }
        selectExercise(demo.exercise, persist: false)
        errorText = nil
        guard let url = AppResources.rawURL(named: demo.rawValue, extension: "mp4") else {
            errorText = AppText.string("encoder.errorGeneric", language: language)
            return
        }
        importProgress = nil
        isImporting = true
        importTask?.cancel()
        importTask = Task {
            defer { importTask = nil }
            do {
                let imported = try await JumpVideoImporter.importFile(url)
                if Task.isCancelled {
                    imported.dispose()
                    importProgress = nil
                    isImporting = false
                    return
                }
                await adoptVideo(imported, source: "DEMO")
            } catch is CancellationError {
                importProgress = nil
                isImporting = false
            } catch {
                importProgress = nil
                isImporting = false
                errorText = AppText.string(
                    JumpVideoImporter.errorKey(for: error, fallback: "encoder.errorGeneric"),
                    language: language
                )
            }
        }
    }

    func seekFrame(to index: Int) {
        guard let videoURL, let times = inspection?.frameTimesUs, !times.isEmpty else { return }
        let clamped = min(max(index, 0), times.count - 1)
        currentFrameIndex = clamped
        let targetPts = times[clamped]
        let shouldCoalesce = frameLoadTask != nil
        frameLoadTask?.cancel()
        framePrefetchTask?.cancel()
        frameLoadTask = Task {
            if shouldCoalesce {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            }
            if let img = await EncoderVideoTracker.frameImage(url: videoURL, atPtsUs: targetPts),
               !Task.isCancelled {
                let neighborPts = [clamped + 1, clamped - 1, clamped + 2, clamped - 2]
                    .filter { $0 != clamped && times.indices.contains($0) }
                    .map { times[$0] }
                await MainActor.run {
                    self.frameImage = img
                    if !neighborPts.isEmpty {
                        self.framePrefetchTask?.cancel()
                        self.framePrefetchTask = Task(priority: .utility) {
                            await EncoderVideoTracker.prefetchFrames(url: videoURL, ptsUsList: neighborPts)
                        }
                    }
                }
            }
            if !Task.isCancelled {
                await MainActor.run { self.frameLoadTask = nil }
            }
        }
    }

    // MARK: - Recovery from tracking loss

    func startRecoveryFromLoss(ptsUs: Int64, currentAnalysis: EncoderAnalysis) {
        guard let times = inspection?.frameTimesUs, !times.isEmpty else { return }
        let prior = currentAnalysis.samples
            .filter { $0.sourcePtsUs < ptsUs && $0.trackingStatus != .lost && $0.rawPixelPoint != nil }
            .map { sample in
                TrackingObservation(
                    timestampUs: sample.sourcePtsUs,
                    point: sample.rawPixelPoint,
                    confidence: sample.confidence,
                    status: sample.trackingStatus,
                    kind: sample.trackingStatus == .uncertain ? .templateReanchor : .klt
                )
            }
        recoveryPriorObservations = prior
        recoveryStartPtsUs = ptsUs
        let idx = times.firstIndex(where: { $0 >= ptsUs }) ?? (times.count - 1)
        let clamped = min(idx, max(times.count - 2, 0))
        trimDraft.startFrameIndex = clamped
        seedFrameIndex = clamped
        if let end = trimDraft.endFrameIndex, end <= clamped {
            trimDraft.endFrameIndex = nil
        }
        seekFrame(to: clamped)
        if let lastValid = prior.last?.point, let inspection, inspection.width > 0, inspection.height > 0 {
            seed = CGPoint(
                x: min(max(CGFloat(lastValid.x / Double(inspection.width)), 0), 1),
                y: min(max(CGFloat(lastValid.y / Double(inspection.height)), 0), 1)
            )
        }
        target = .seed
        if calibrationMethod == .manualAB || detectedPlate == nil {
            calibrationMethod = .manualAB
            detectedPlate = nil
            plateFrameIndex = nil
            if let inspection, inspection.width > 0, inspection.height > 0 {
                let cal = currentAnalysis.calibration
                let w = Double(inspection.width)
                let h = Double(inspection.height)
                pointA = CGPoint(
                    x: min(max(CGFloat(cal.pointA.x / w), 0), 1),
                    y: min(max(CGFloat(cal.pointA.y / h), 0), 1)
                )
                pointB = CGPoint(
                    x: min(max(CGFloat(cal.pointB.x / w), 0), 1),
                    y: min(max(CGFloat(cal.pointB.y / h), 0), 1)
                )
                if Self.referenceLengthRangeM.contains(cal.referenceLengthM) {
                    referenceText = formattedReferenceText(forMeters: cal.referenceLengthM)
                }
            }
        }
        if flowPath.last == .result {
            flowPath.removeLast()
        }
        if flowPath.last != .reference {
            flowPath.append(.reference)
        }
    }

    // MARK: - Analysis

    func startAnalysis() {
        guard let videoURL, let inspection, metersPerPixel != nil,
              let reference = activePlateDiameterMeters else { return }
        guard prepareLoadForUse(), let loadKg = validLoadKg else { return }
        errorText = nil
        isAnalyzing = true
        progressValue = 0

        let startFrameIdx = trimDraft.startFrameIndex
        let isRecovery = recoveryStartPtsUs != nil
        if !isRecovery {
            if calibrationMethod == .plate {
                guard detectedPlate != nil, plateFrameIndex == startFrameIdx,
                      let review = plateReview, review.canConfirm, review.withinPresentationBounds else {
                    errorText = AppText.string("encoder.errorGeneric", language: language)
                    isAnalyzing = false
                    return
                }
            } else if seedFrameIndex != startFrameIdx {
                errorText = AppText.string("encoder.errorGeneric", language: language)
                isAnalyzing = false
                return
            }
        }
        let seedPoint: TrackingPoint
        let plateTarget: PlateEllipseTarget?
        let calibration: MetricCalibration

        if calibrationMethod == .plate, let plate = detectedPlate {
            // On recovery the seed is the last valid center near the loss
            // frame; the original plate center would re-lock a stale position.
            // Clamp both to the tracker's interior seed range before analysis.
            let rawSeed = isRecovery
                ? TrackingPoint(
                    x: Double(seed.x) * Double(inspection.width),
                    y: Double(seed.y) * Double(inspection.height)
                )
                : plate.center
            seedPoint = TrackingPoint(
                x: min(max(rawSeed.x, 1), Double(max(inspection.width - 2, 1))),
                y: min(max(rawSeed.y, 1), Double(max(inspection.height - 2, 1)))
            )
            plateTarget = plate.ellipseTarget
            guard let plateCalibration = try? plate.makeCalibration(
                frameIndex: startFrameIdx,
                referenceLengthM: reference
            ) else {
                errorText = AppText.string("encoder.errorGeneric", language: language)
                isAnalyzing = false
                return
            }
            calibration = plateCalibration
        } else {
            let aPx = ImagePoint(x: Double(pointA.x) * Double(inspection.width), y: Double(pointA.y) * Double(inspection.height))
            let bPx = ImagePoint(x: Double(pointB.x) * Double(inspection.width), y: Double(pointB.y) * Double(inspection.height))
            let rawSeed = TrackingPoint(x: Double(seed.x) * Double(inspection.width), y: Double(seed.y) * Double(inspection.height))
            seedPoint = TrackingPoint(
                x: min(max(rawSeed.x, 1), Double(max(inspection.width - 2, 1))),
                y: min(max(rawSeed.y, 1), Double(max(inspection.height - 2, 1)))
            )
            plateTarget = nil
            guard let manualCalibration = try? MetricScale.create(
                frameIndex: startFrameIdx,
                pointA: aPx,
                pointB: bPx,
                referenceLengthM: reference
            ) else {
                errorText = AppText.string("encoder.errorGeneric", language: language)
                isAnalyzing = false
                return
            }
            calibration = manualCalibration
        }

        guard let setup = try? EncoderSetup(exercise: exercise, loadKg: loadKg) else {
            errorText = AppText.string("encoder.errorGeneric", language: language)
            isAnalyzing = false
            return
        }

        let decision: VideoTimingDecision
        do {
            switch timingMode {
            case .realTime: decision = try VideoTimingDecision(mode: .realTime)
            case .slowMotion: decision = try VideoTimingDecision(mode: .slowMotion, slowMotionFactor: slowFactor)
            case .unknown: decision = try VideoTimingDecision(mode: .unknown)
            }
        } catch {
            errorText = AppText.string("encoder.errorGeneric", language: language)
            isAnalyzing = false
            return
        }

        guard let range = resolvedTrimRange else {
            errorText = AppText.string("encoder.errorGeneric", language: language)
            isAnalyzing = false
            return
        }
        let startUs = recoveryStartPtsUs ?? range.startPtsUs
        let endUs = range.customEnd ? range.endPtsUs : nil
        let prior = recoveryPriorObservations

        let box = EncoderProgressBox()
        let tracker = EncoderVideoTracker()
        analyzeTask = Task {
            do {
                let result = try await tracker.analyze(
                    url: videoURL,
                    seed: seedPoint,
                    setup: setup,
                    timingDecision: decision,
                    calibration: calibration,
                    startPtsUs: startUs,
                    endPtsUs: endUs,
                    seedPtsUs: startUs,
                    frameTimesUs: inspection.frameTimesUs,
                    plateTarget: plateTarget,
                    priorObservations: prior,
                    progress: { box.set($0) }
                )
                await MainActor.run {
                    analysis = result
                    savedSession = nil
                    recoveryPriorObservations = []
                    recoveryStartPtsUs = nil
                    isAnalyzing = false
                    progressValue = 1
                    if flowPath.last != .result {
                        flowPath.append(.result)
                    }
                }
            } catch is CancellationError {
                await MainActor.run { isAnalyzing = false }
            } catch {
                await MainActor.run {
                    errorText = AppText.string("encoder.errorGeneric", language: language)
                    isAnalyzing = false
                }
            }
        }

        Task { @MainActor [weak self] in
            while self?.isAnalyzing == true {
                self?.progressValue = box.value
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
    }

    func adoptLiveResult(analysis: EncoderAnalysis, recordedVideoURL: URL?) {
        if importedVideo == nil,
           let oldURL = videoURL,
           oldURL != recordedVideoURL,
           oldURL.standardizedFileURL.path.hasPrefix(FileManager.default.temporaryDirectory.standardizedFileURL.path) {
            try? FileManager.default.removeItem(at: oldURL)
        }
        self.analysis = analysis
        self.sourceKind = "LIVE"
        self.timingMode = .realTime
        self.detectedSlowMotionFactor = nil
        self.trimDraft = EncoderTrimDraft()
        self.detectedPlate = nil
        self.plateFrameIndex = nil
        self.calibrationMethod = .manualAB
        self.recoveryPriorObservations = []
        self.recoveryStartPtsUs = nil
        self.savedSession = nil
        self.savedFlag = false
        self.sessionNotes = ""
        self.sessionDate = Date()
        self.sessionDateFromVideo = false
        self.videoArchiveFailed = false
        self.failedArchiveVideoURL = nil
        self.failedArchiveSessionID = nil
        self.errorText = nil
        self.importedVideo?.dispose()
        self.importedVideo = nil
        self.videoURL = recordedVideoURL
        self.inspection = nil
        if let url = recordedVideoURL {
            Task {
                let info = await EncoderVideoTracker.inspectVideo(url: url)
                await MainActor.run {
                    if self.videoURL == url {
                        self.inspection = info
                        if let info, info.width > 0, info.height > 0 {
                            let cal = analysis.calibration
                            let w = Double(info.width)
                            let h = Double(info.height)
                            self.pointA = CGPoint(
                                x: min(max(CGFloat(cal.pointA.x / w), 0), 1),
                                y: min(max(CGFloat(cal.pointA.y / h), 0), 1)
                            )
                            self.pointB = CGPoint(
                                x: min(max(CGFloat(cal.pointB.x / w), 0), 1),
                                y: min(max(CGFloat(cal.pointB.y / h), 0), 1)
                            )
                            if Self.referenceLengthRangeM.contains(cal.referenceLengthM) {
                                self.referenceText = self.formattedReferenceText(forMeters: cal.referenceLengthM)
                            }
                        }
                    }
                }
            }
        }
        flowPath.removeAll(where: { $0 == .live })
        if flowPath.last != .result {
            flowPath.append(.result)
        }
    }

    // MARK: - Save & export context

    /// Persists load/notes edits before updating in-memory state for an
    /// already-saved set. A failed write leaves both UI and store untouched and
    /// reports failure back to the edit sheet's owner.
    func applyResultLoadEdit(
        newLoadKg: Double,
        notes: String?,
        currentAnalysis: EncoderAnalysis,
        completion: @escaping (Bool) -> Void
    ) {
        let loadChanged = newLoadKg != currentAnalysis.setup.loadKg
        if let saved = savedSession {
            guard let store = state.store else {
                completion(false)
                return
            }
            Task {
                do {
                    try await store.updateEncoderSessionLoadAndNotes(
                        id: saved.id, loadKg: newLoadKg, notes: notes
                    )
                    let reloaded = try? await store.encoderSession(id: saved.id)
                    await MainActor.run {
                        if let reloaded { savedSession = reloaded }
                        sessionNotes = notes ?? ""
                        if loadChanged {
                            applyLoadToAnalysis(newLoadKg, currentAnalysis: currentAnalysis)
                        }
                        state.historyDidCommit()
                        completion(true)
                    }
                } catch {
                    await MainActor.run { completion(false) }
                }
            }
            return
        }

        sessionNotes = notes ?? ""
        if loadChanged {
            applyLoadToAnalysis(newLoadKg, currentAnalysis: currentAnalysis)
        }
        completion(true)
    }

    private func applyLoadToAnalysis(_ newLoadKg: Double, currentAnalysis: EncoderAnalysis) {
        var updatedDrafts = loadDrafts
        updatedDrafts.setCanonicalKg(
            newLoadKg,
            for: currentAnalysis.setup.exercise,
            units: state.preferences.units,
            locale: locale
        )
        loadDrafts = updatedDrafts
        let base = self.analysis ?? currentAnalysis
        guard let newSetup = try? EncoderSetup(exercise: base.setup.exercise, loadKg: newLoadKg) else { return }
        self.analysis = EncoderAnalysis(
            setup: newSetup,
            timingDecision: base.timingDecision,
            calibration: base.calibration,
            samples: base.samples,
            repetitions: base.repetitions,
            effectiveFps: base.effectiveFps,
            smoothingWindowSamples: base.smoothingWindowSamples,
            velocityEnterMps: base.velocityEnterMps,
            velocityExitMps: base.velocityExitMps,
            warnings: base.warnings,
            config: base.config
        )
    }

    func retryVideoArchive() async {
        guard let sourceURL = failedArchiveVideoURL,
              let sessionID = failedArchiveSessionID,
              !isRetryingVideoArchive else { return }
        isRetryingVideoArchive = true
        defer { isRetryingVideoArchive = false }
        let base = state.savedEncoderVideoDirectory
        let isLiveTemp = failedArchiveIsLiveTemp
        let ownedImport = failedArchiveOwnedImport
        let archiveError: Error? = await Task.detached(priority: .userInitiated) {
            do {
                _ = try SavedEncoderVideoStore.archive(
                    sourceURL: sourceURL,
                    sessionID: sessionID,
                    baseDirectory: base
                )
                return nil
            } catch {
                return error
            }
        }.value
        if archiveError == nil {
            if isLiveTemp {
                try? FileManager.default.removeItem(at: sourceURL)
            }
            ownedImport?.dispose()
            failedArchiveOwnedImport = nil
            failedArchiveVideoURL = nil
            failedArchiveSessionID = nil
            failedArchiveIsLiveTemp = false
            videoArchiveFailed = false
            state.historyDidCommit()
        }
    }

    func dismissVideoArchiveFailure() {
        if failedArchiveIsLiveTemp, let url = failedArchiveVideoURL {
            try? FileManager.default.removeItem(at: url)
        }
        failedArchiveOwnedImport?.dispose()
        failedArchiveOwnedImport = nil
        failedArchiveVideoURL = nil
        failedArchiveSessionID = nil
        failedArchiveIsLiveTemp = false
        videoArchiveFailed = false
    }

    @discardableResult
    func saveSession(
        _ analysis: EncoderAnalysis,
        sourceKindOverride: String? = nil,
        videoURLOverride: URL?? = nil,
        notesOverride: String? = nil,
        showAlert: Bool = true,
        returnHomeOnSave: Bool = true,
        onCommitted: (() -> Void)? = nil
    ) async -> Bool {
        let resolvedSourceKind = sourceKindOverride ?? sourceKind
        guard resolvedSourceKind != "DEMO", let store = state.store, !saving else { return false }
        saving = true
        defer { saving = false }
        let resolvedVideoURL: URL? = videoURLOverride ?? videoURL
        let resolvedNotes = notesOverride ?? sessionNotes
        do {
            let owner: Athlete
            if let existing = activeAthlete {
                owner = existing
            } else {
                let defaultName = AppText.string("history.athlete", language: language)
                let created = try await store.createAthlete(name: defaultName)
                state.preferences.selectedAthleteID = created.id
                try? await state.refresh()
                owner = created
            }
            let session = SavedEncoderSession.make(
                sessionKey: "apple-encoder-\(UUID().uuidString)",
                ownerID: owner.id,
                analysis: analysis,
                recordedAt: sessionDate,
                sourceKind: resolvedSourceKind,
                observedFps: analysis.effectiveFps,
                notes: resolvedNotes.isEmpty ? nil : resolvedNotes
            )
            let saved = try await store.saveEncoderSession(session)
            savedSession = saved
            onCommitted?()
            state.historyDidCommit()
            // Archive the source video (never silently swallow failures or
            // delete the source file if copying fails).
            var archiveFailed = false
            if let sourceURL = resolvedVideoURL {
                let base = state.savedEncoderVideoDirectory
                let sessionID = saved.id
                let transferOwnership = returnHomeOnSave && videoURLOverride == nil
                let ownedImport: ImportedJumpVideo? = transferOwnership ? importedVideo : nil
                let retainedImport: ImportedJumpVideo? = videoURLOverride == nil ? importedVideo : nil
                let isLiveTemp = videoURLOverride != nil
                    && sourceURL.standardizedFileURL.path.hasPrefix(FileManager.default.temporaryDirectory.standardizedFileURL.path)
                let ownedTempURL: URL? = (transferOwnership && ownedImport == nil
                    && sourceURL.standardizedFileURL.path.hasPrefix(FileManager.default.temporaryDirectory.standardizedFileURL.path))
                    ? sourceURL : nil
                let archiveError: Error? = await Task.detached(priority: .userInitiated) {
                    defer { _ = retainedImport }
                    do {
                        _ = try SavedEncoderVideoStore.archive(
                            sourceURL: sourceURL,
                            sessionID: sessionID,
                            baseDirectory: base
                        )
                        return nil
                    } catch {
                        return error
                    }
                }.value
                if archiveError != nil {
                    archiveFailed = true
                    videoArchiveFailed = true
                    failedArchiveVideoURL = sourceURL
                    failedArchiveSessionID = saved.id
                    failedArchiveIsLiveTemp = isLiveTemp || ownedTempURL != nil
                    if transferOwnership {
                        failedArchiveOwnedImport = ownedImport
                        importedVideo = nil
                    }
                } else {
                    videoArchiveFailed = false
                    failedArchiveVideoURL = nil
                    failedArchiveSessionID = nil
                    failedArchiveIsLiveTemp = false
                    if isLiveTemp {
                        try? FileManager.default.removeItem(at: sourceURL)
                    } else if let ownedTempURL {
                        try? FileManager.default.removeItem(at: ownedTempURL)
                    }
                    if transferOwnership {
                        importedVideo = nil
                        videoURL = nil
                        ownedImport?.dispose()
                    }
                }
            }
            if showAlert && !returnHomeOnSave && !archiveFailed {
                savedFlag = true
            }
            if returnHomeOnSave && !archiveFailed {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                flowPath.removeAll()
                onDismissFlow?()
                state.requestReturnToHome()
            }
            return true
        } catch {
            errorText = AppText.string("encoder.errorGeneric", language: language)
            return false
        }
    }

    func makeEncoderExportContext(analysis: EncoderAnalysis) -> VideoExportContext? {
        guard let videoURL, let inspection else { return nil }
        return EncoderVideoExportContextBuilder.make(
            analysis: analysis,
            videoURL: videoURL,
            inspection: inspection,
            athlete: activeAthlete,
            recordedAt: Date(),
            language: language,
            locale: locale,
            units: state.preferences.units
        )
    }
}

/// Staged Encoder / VBT flow matching Android 1.6 (`setup -> camera/reference -> result | lvp`).
/// Keeps one persistent `EncoderFlowModel` (`@StateObject`) above the `NavigationStack` so
/// pushed destinations and sheets always observe real state updates.
@MainActor
struct EncoderFlowView: View {
    @ObservedObject var state: AppState
    var onClose: (() -> Void)? = nil
    let autoStartDemo: EncoderDemo?
    var openTeam: (() -> Void)? = nil
    @StateObject private var flow: EncoderFlowModel
    @State private var didAutoStartDemo = false
    @State private var showAthletePicker = false
    @Environment(\.openJumpAccent) var accentColor
    @Environment(\.openJumpTheme) var theme
    @Environment(\.dismiss) var dismiss

    init(state: AppState, onClose: (() -> Void)? = nil, autoStartDemo: EncoderDemo? = nil, openTeam: (() -> Void)? = nil) {
        self.state = state
        self.onClose = onClose
        self.autoStartDemo = autoStartDemo
        self.openTeam = openTeam
        _flow = StateObject(wrappedValue: EncoderFlowModel(
            state: state,
            autoStartDemo: autoStartDemo,
            onDismissFlow: onClose
        ))
    }

    var body: some View {
        NavigationStack(path: $flow.flowPath) {
            EncoderSetupView(flow: flow)
                .openJumpEnsureTabBarVisible(when: flow.flowPath.isEmpty)
                .openJumpModuleHeader(
                    title: AppText.string("home.strength.title", language: flow.language),
                    language: flow.language,
                    showBackButton: true,
                    backIdentifier: "encoder.close",
                    onBack: { if let onClose { onClose() } else { dismiss() } },
                    showAthleteChip: true,
                    athlete: flow.activeAthlete,
                    athleteChipIdentifier: "encoder.athleteChip",
                    onSelectAthlete: { showAthletePicker = true }
                )
                .sheet(isPresented: $showAthletePicker) {
                    AthleteQuickPickerSheet(state: state, onOpenTeam: openTeam)
                }
                .navigationDestination(for: EncoderFlowRoute.self) { route in
                    switch route {
                    case .camera:
                        EncoderCameraView(flow: flow, camera: flow.camera)
                            .toolbar(.hidden, for: .tabBar)
                    case .live:
                        LiveEncoderView(flow: flow, preferences: state.preferences)
                            .toolbar(.hidden, for: .tabBar)
                    case .reference:
                        EncoderReferenceView(flow: flow)
                            .toolbar(.hidden, for: .tabBar)
                    case .result:
                        encoderResultDestination
                            .toolbar(.hidden, for: .tabBar)
                    case .lvp:
                        EncoderLvpView(state: state, initialExercise: flow.exercise) { selected in
                            flow.selectExercise(selected)
                            flow.flowPath.removeAll()
                        }
                        .toolbar(.hidden, for: .tabBar)
                    }
                }
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            flow.onDismissFlow = {
                if let onClose { onClose() } else { dismiss() }
            }
        }
        .onChange(of: flow.selectedPhoto) { item in
            if let item {
                flow.selectedPhoto = nil
                flow.startImportPhoto(item)
            }
        }
        .onChange(of: state.preferences.units) { newUnits in
            flow.rebaseLoads()
            flow.rebaseReferenceLength(to: newUnits)
        }
        .onChange(of: state.preferences.language) { _ in flow.rebaseLoads() }
        .fileImporter(isPresented: $flow.showFileImporter, allowedContentTypes: [.movie]) { result in
            switch result {
            case .success(let url): flow.startImportFile(url)
            case .failure: break
            }
        }
        .sheet(isPresented: $flow.showHelpSheet) {
            EncoderHelpSheetView(language: flow.language)
        }
        .alert(
            AppText.string("common.deleteResult", language: flow.language),
            isPresented: $flow.showDeleteResultConfirmation
        ) {
            Button(AppText.string("common.deleteResult", language: flow.language), role: .destructive) {
                flow.deleteCurrentResult()
            }
            Button(AppText.string("common.cancel", language: flow.language), role: .cancel) {}
        }
        .alert(AppText.string("encoder.saved", language: flow.language), isPresented: $flow.savedFlag) {
            Button(AppText.string("common.close", language: flow.language), role: .cancel) {}
        }
        .task {
            if flow.onDismissFlow == nil {
                flow.onDismissFlow = {
                    if let onClose { onClose() } else { dismiss() }
                }
            }
            if let autoStartDemo, !didAutoStartDemo {
                didAutoStartDemo = true
                flow.importDemo(autoStartDemo)
            }
        }
        .onDisappear {
            flow.dispose()
        }
    }

    @ViewBuilder
    private var encoderResultDestination: some View {
        if let currentAnalysis = flow.analysis {
            EncoderResultView(
                analysis: currentAnalysis,
                session: flow.savedSession,
                state: state,
                localVideoURL: flow.videoURL,
                initialNotes: flow.savedSession?.notes ?? flow.sessionNotes,
                onSave: flow.sourceKind == "DEMO" ? nil : { Task { await flow.saveSession(currentAnalysis) } },
                isSaved: flow.savedSession != nil,
                onRemoveRep: { ordinal in
                    flow.removeRepetition(ordinal: ordinal, from: currentAnalysis)
                },
                onEditLoadAndNotes: { newLoadKg, newNotes, completion in
                    flow.applyResultLoadEdit(
                        newLoadKg: newLoadKg,
                        notes: newNotes,
                        currentAnalysis: currentAnalysis,
                        completion: completion
                    )
                },
                onRecoverFromLoss: { lossPtsUs in
                    flow.startRecoveryFromLoss(ptsUs: lossPtsUs, currentAnalysis: currentAnalysis)
                },
                saving: flow.saving,
                canSave: true,
                videoExportContext: flow.makeEncoderExportContext(analysis: currentAnalysis),
                onShowHelp: { flow.showHelpSheet = true },
                onDeleteSession: { flow.showDeleteResultConfirmation = true },
                sessionDate: $flow.sessionDate,
                sessionDateFromVideo: flow.sessionDateFromVideo,
                videoArchiveFailed: flow.videoArchiveFailed,
                isRetryingVideoArchive: flow.isRetryingVideoArchive,
                failedArchiveVideoURL: flow.failedArchiveVideoURL,
                onRetryVideoArchive: { Task { await flow.retryVideoArchive() } },
                onDismissVideoArchiveFailure: { flow.dismissVideoArchiveFailure() }
            )
            .openJumpNavigationBar(title: flow.demoTitle ?? encoderExerciseName(currentAnalysis.setup.exercise, language: flow.language))
        } else {
            OpenJumpEmptyState(
                title: AppText.string("encoder.errorGeneric", language: flow.language),
                systemImage: "exclamationmark.triangle"
            )
        }
    }
}
#endif
