#if os(iOS)
import AVFoundation
import Combine
import CoreMedia
import Foundation
import UIKit
import OpenJumpCore

// MARK: - Thin MainActor facade (observable UI only, no capture verbs)

/// Explicit-lifecycle facade. Owns the engine strongly; the engine retains
/// itself while a writer is active, so teardown/cancel cannot deallocate the
/// pipeline before finalization. Exposes a recorded-owner lease as a
/// CANDIDATE only: no JumpWorkflowState mutation, no import/index, no old
/// analysis disposal in C1. Cancel/denial/error/failed candidates leave any
/// previous video/manifest/events/notes/metrics/savedMeasurement untouched
/// (this facade owns none of them).
@MainActor
final class JumpVideoCaptureFacade: ObservableObject {
    @Published private(set) var phase: JumpVideoCapturePhase = .idle
    /// Static Localizable key (never raw NSError text or file paths).
    @Published private(set) var errorKey: String?
    /// Candidate owner lease after successful finalization. Borrow (never a
    /// raw URL) for any future preview/import worker.
    @Published private(set) var recordedLease: JumpVideoCaptureLease?
    @Published private(set) var capabilities: JumpVideoCaptureCapabilities?
    /// Actual locked capture rate (nil on the preset fallback path).
    @Published private(set) var activeFps: Int?
    /// Discrete fps tiers some discovered format can satisfy.
    @Published private(set) var availableFps: [Int] = []
    @Published private(set) var afAeLocked = false
    /// Current user preference (0 = Auto), applied on the engine queue.
    @Published private(set) var preferredFps = RecordingFpsPolicy.autoFps
    @Published private(set) var resolutionPreference: CameraResolutionPreference = .auto

    /// Readonly session seam for the future main-thread preview host.
    /// Same rule as the engine: host on main only, never configure.
    var previewSessionForFutureHost: AVCaptureSession? {
        engine?.previewSessionForFutureHost
    }

    private var engine: JumpVideoCaptureEngine?

    init(engine: JumpVideoCaptureEngine? = JumpVideoCaptureEngine()) {
        self.engine = engine
        // Allocated != visible: a fresh facade is HIDDEN until the first
        // explicit viewAppeared (never visible-just-allocated). App
        // foreground mirrors the live MainActor app state (a temporary
        // inactive permission alert is NOT background). Both set
        // synchronously before any capture event can run.
        engine?.eventGate.setViewVisible(false)
        engine?.eventGate.setForegroundActive(UIApplication.shared.applicationState != .background)
        // Shared locked gate (not unrestricted main-reading of serial-queue
        // properties, no weak-self substitute, no lastAppliedEpoch-only).
        // The facade synchronously invalidates it on cancel/dispose/
        // viewDisappeared before old queued callbacks deliver; the engine
        // stamps every Event with the generation at publish time.
        let gate = engine?.eventGate
        engine?.onEvent = { [weak self] event in
            // Already on MainActor via the engine's async hop. No
            // assumeIsolated needed. Reject any queued event already
            // invalidated synchronously, even before a newer engine event
            // arrives. Legitimate idle/preparing/ready events after an
            // explicit new request carry the NEW generation and are accepted.
            // Dispose is terminal: never resurrect through late events.
            // Never retains the facade via the bridge (weak self).
            guard let self else { return }
            if let gate {
                guard gate.accepts(eventGeneration: event.generation) else { return }
                // Ticket-generation match alone is not enough: UI delivery
                // additionally requires combined eligibility (true app
                // foreground AND view visible). The flags are owned by the
                // locked gate and flipped synchronously by explicit lifecycle
                // entries only (viewAppeared marks view visible;
                // viewDisappeared hides the view; true background clears app
                // foreground; permission alerts never touch the gate).
                // Inactive always pairs with an invalidate/dispose, so this
                // never rejects a legitimate live event.
                guard gate.isForegroundActive() else { return }
            }
            self.phase = event.phase
            self.errorKey = event.errorKey
            self.recordedLease = event.lease
            self.capabilities = event.capabilities
            self.activeFps = event.activeFps
            self.availableFps = event.availableFps
            self.afAeLocked = event.afAeLocked
        }
    }

    var statusKey: String { JumpVideoCapturePolicy.statusKey(for: phase) }

    var canStartRecording: Bool { JumpVideoCapturePolicy.canStartRecording(phase: phase) }
    var canStopRecording: Bool { JumpVideoCapturePolicy.canStopRecording(phase: phase) }
    var canUseRecorded: Bool { JumpVideoCapturePolicy.canUseRecorded(phase: phase) }

    /// Borrow the finalized candidate for a future worker. The borrower must
    /// be retained INSIDE that worker until real exit/ownership-transfer, and
    /// any player/item/observers torn down BEFORE releasing. Nil until a
    /// finalized .recorded candidate exists.
    func borrowRecorded() -> JumpVideoCaptureBorrower? {
        guard phase == .recorded else { return nil }
        return recordedLease?.acquireBorrower()
    }

    // MARK: Explicit lifecycle (no automatic recording anywhere)

    func requestPermissionAndPrepare(isActive: Bool) {
        // No provisional .requestingPermission publish here: the engine drives
        // phase via gated events. An inactive request stays idle (never stuck
        // in a provisional phase the engine rejected).
        engine?.requestPermissionAndPrepare(isActive: isActive)
    }

    func prepare() {
        engine?.prepare()
    }

    /// Stores the preference locally for the picker and forwards it to the
    /// engine serial queue (reconfigures a ready preview in place).
    func setPreferredCapture(fps: Int, resolution: CameraResolutionPreference) {
        preferredFps = RecordingFpsPolicy.normalizePreferredFps(fps)
        resolutionPreference = resolution
        engine?.setPreferredCapture(fps: fps, resolution: resolution)
    }

    /// Forwards the AF/AE lock request; the published state follows the
    /// engine event (and is also set optimistically for the toggle UI).
    func setAfAeLocked(_ locked: Bool) {
        afAeLocked = locked
        engine?.setAfAeLocked(locked)
    }

    func updateVideoOrientation(_ orientation: AVCaptureVideoOrientation) {
        engine?.updateVideoOrientation(orientation)
    }

    func startRecording() {
        guard canStartRecording else { return }
        engine?.startRecording()
    }

    func stopRecording() {
        guard canStopRecording else { return }
        // Pause/stop UI phase is distinct from file finalized: this provisional
        // UI never claims the file. For .starting the provisional stays
        // .starting (parked until real native start); only .recording shows
        // .finalizing provisionally.
        if phase == .recording {
            phase = .finalizing
            errorKey = JumpVideoCaptureStrings.finalizing
        }
        engine?.stopRecording()
    }

    func cancel() {
        // Synchronous MainActor invalidation BEFORE old queued callbacks:
        // clears the UI candidate now (never deletes under writer/readers;
        // the engine-owned lease still finalizes separately) and bumps the
        // shared ticket so stale ready/recorded events are rejected.
        engine?.eventGate.invalidate()
        if recordedLease != nil {
            recordedLease = nil
        }
        engine?.cancel()
    }

    func discardRecorded() {
        engine?.eventGate.invalidate()
        recordedLease = nil
        engine?.discardRecorded()
    }

    func prepareForNewRecording() {
        // Explicit new request: old queued events (prior generation) stay
        // rejected; new idle/ready events with the new generation accepted.
        engine?.eventGate.invalidate()
        recordedLease = nil
        engine?.prepareForNewRecording()
    }

    /// View appeared (visible). Never auto-records. Marks VIEW visible ONLY:
    /// appearance can never overwrite a true-background app state with true.
    /// A stale background is corrected only from the live MainActor app
    /// state (never unconditionally); the engine validates the originating
    /// ticket + both flags before restarting the preview.
    func viewAppeared() {
        // Explicit visible entry marks view visibility synchronously,
        // before the engine async block runs. App foreground is corrected
        // toward false only when the OS reports true background now.
        engine?.eventGate.setViewVisible(true)
        if UIApplication.shared.applicationState == .background {
            engine?.eventGate.setForegroundActive(false)
        }
        engine?.viewAppeared()
    }

    /// View disappeared (not background). Preserves permission-alert context:
    /// a permission alert keeps the request active; true background does not.
    /// Marks VIEW hidden (never app state) and synchronously invalidates
    /// queued UI before the engine async block runs.
    func viewDisappeared() {
        // Synchronous invalidation + view-hidden BEFORE old queued
        // callbacks: stale take/ready/recorded events are rejected even
        // before the engine async block runs.
        engine?.eventGate.setViewVisible(false)
        engine?.eventGate.invalidate()
        // The engine resets requesting/preparing/ready/failed/recorded to
        // idle on view exit (idleResetPhaseForViewExit) and its gated event is
        // rejected after invalidation. Mirror that reset synchronously so the
        // published facade phase cannot stay stale: leaving a recorded take
        // otherwise reopens camera as `.recorded` with no recordedLease and
        // shows the auto-use spinner forever on the next entry.
        if let reset = JumpVideoCapturePolicy.idleResetPhaseForViewExit(phase: phase) {
            phase = reset
            errorKey = nil
        }
        if recordedLease != nil {
            recordedLease = nil
        }
        engine?.viewDisappeared()
    }

    func dispose() {
        // Terminal: sever future events synchronously (locked gate, not a
        // racy onEvent nil), clear view eligibility + mark disposed, clear UI
        // candidate now, keep the engine alive
        // until its strongly-retained queued cleanup runs. Cannot resurrect
        // through late events/prepare. Never retains the facade via bridge.
        engine?.eventGate.setViewVisible(false)
        engine?.eventGate.markDisposed()
        recordedLease = nil
        phase = .idle
        errorKey = nil
        capabilities = nil
        activeFps = nil
        afAeLocked = false
        let engineToDispose = engine
        // Release the facade reference now; dispose() retains strongly until
        // queued FULL teardown completes (graph+observers+idle after finish).
        engine = nil
        engineToDispose?.dispose()
    }
}
#endif
