#if os(iOS)
import AVFoundation
import Combine
import CoreMedia
import Foundation
import UIKit
import OpenJumpCore

// MARK: - Serial capture engine (NSObject + file-output delegate)

/// Owns AVCaptureSession / video input / movie file output on ONE private
/// serial queue. Never MainActor. The engine retains itself while a writer is
/// active so facade teardown/cancel cannot deallocate the recording pipeline
/// before didFinishRecordingTo proves all pending data was written.
final class JumpVideoCaptureEngine: NSObject {
    struct Event {
        let phase: JumpVideoCapturePhase
        let errorKey: String?
        let lease: JumpVideoCaptureLease?
        let capabilities: JumpVideoCaptureCapabilities?
        /// Actual locked capture rate when a high-speed format was applied
        /// (nil on the preset fallback path).
        let activeFps: Int?
        /// Discrete fps tiers some discovered format can satisfy.
        let availableFps: [Int]
        let afAeLocked: Bool
        let epoch: UInt64
        let generation: UInt64
    }

    private let sessionQueue = DispatchQueue(label: "org.openjump.apple.capture.session")
    private let session = AVCaptureSession()
    private var videoInput: AVCaptureDeviceInput?
    private var movieOutput: AVCaptureMovieFileOutput?
    private var activeCameraIsFront = false

    // All mutable state below is confined to sessionQueue except eventGate,
    // which is a locked shared ticket also touched synchronously from MainActor.
    // The facade synchronously invalidates it on cancel/dispose/viewDisappeared
    // before old queued callbacks deliver; background invalidates on the queue.
    let eventGate = JumpVideoCaptureEventGate()
    private var epoch: UInt64 = 0
    private var phase: JumpVideoCapturePhase = .idle
    private var errorKey: String?
    private var pendingURL: URL?
    private var pendingLease: JumpVideoCaptureLease?
    private var pendingTake: JumpVideoCaptureTakeContext?
    private var recordedLease: JumpVideoCaptureLease?
    /// Single authoritative take-intent context (replaces the former
    /// stop/suspend/dispose parked + requested flag cluster). Reset at every
    /// startRecording; merged by ALL lifecycle/interruption paths; consumed
    /// exactly once by didStart/finish. sessionSuspended below is live
    /// session state (not intent duplication) and stays separate.
    private var takeIntent = JumpVideoCaptureTakeIntent()
    private var sessionSuspended = false
    private var permissionRequestActive = false
    private var notificationTokens: [NSObjectProtocol] = []
    private var retainedSelfDuringRecording: JumpVideoCaptureEngine?
    private var capabilities: JumpVideoCaptureCapabilities?
    // Capture preferences (sessionQueue-confined). Defaults: Auto fps
    // (which resolves through the Android-matching 120→60→240→30 order), auto resolution,
    // auto-fallback allowed, AF/AE unlocked.
    private var preferredFps = RecordingFpsPolicy.autoFps
    private var captureResolutionPreference: CameraResolutionPreference = .auto
    private var allowAutoFallback = true
    private var afAeLocked = false
    private var preferredVideoOrientation: AVCaptureVideoOrientation = .portrait
    private var activeFps: Int?
    private var availableFps: [Int] = []

    /// UI bridge. Invoked on MainActor via async hop with epoch guards.
    /// Never retains the facade: the facade owns the engine, not vice versa.
    var onEvent: ((Event) -> Void)?

    /// Readonly session seam for a FUTURE main-thread preview host (C2).
    /// The host may only pass this to AVCaptureVideoPreviewLayer on the main
    /// thread. It must NOT begin/commit configuration, add/remove
    /// inputs/outputs, or lock devices through this handle. No preview UI is
    /// created or mutated on the serial queue in this slice.
    var previewSessionForFutureHost: AVCaptureSession { session }

    override init() {
        super.init()
        installObservers()
    }

    // MARK: Entry points (all hop to the serial queue)

    /// Requests .video authorization with the closure API, then prepares only
    /// if still active. `isActive` distinguishes a permission alert (still
    /// active, may proceed) from true background/invisibility (must not).
    func requestPermissionAndPrepare(isActive: Bool) {
        // Originating ticket frozen BEFORE the queue hop: old queued work
        // keeps its OLD generation even if Main invalidates synchronously
        // before this block runs (never borrows the new generation).
        let ticket = eventGate.issueTicket()
        sessionQueue.async { [weak self, ticket] in
            guard let self else { return }
            // Validate the ORIGINATING ticket + LIVE foreground/visibility
            // before touching permissions/config (a stale isActive bool
            // alone is not authoritative).
            guard self.eventGate.isTicketLive(ticket) else { return }
            let liveActive = self.eventGate.isForegroundActive()
            guard self.phase == .idle || self.phase == .denied || self.phase == .failed else { return }
            // Inactive (invisible/backgrounded/cancelled/disposed) must never
            // configure or request permission. Stay out entirely (never enter
            // .preparing/config/start). No permission request when inactive.
            guard isActive && liveActive else { return }
            guard !self.eventGate.isDisposed() else { return }
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            let permission = JumpVideoCapturePolicy.permission(for: status)
            switch permission {
            case .authorized:
                // Gate BEFORE publishing .preparing/config: inactive or wrong
                // phase never enters preparing.
                guard JumpVideoCapturePolicy.shouldStartCaptureAfterGrant(
                    requestWasActive: true, isActiveNow: liveActive, phase: self.phase) else { return }
                self.permissionRequestActive = liveActive
                self.setPhase(.preparing, errorKey: nil, ticket: ticket)
                self.prepareOnQueue(wasActiveAtRequest: true, isActiveNow: liveActive, ticket: ticket)
            case .denied, .restricted:
                self.permissionRequestActive = false
                self.setPhase(.denied, errorKey: JumpVideoCaptureStrings.permissionDenied)
            case .notDetermined:
                // Gate before publishing .requestingPermission and before any
                // requestAccess call (no request when inactive).
                guard JumpVideoCapturePolicy.shouldStartCaptureAfterGrant(
                    requestWasActive: true, isActiveNow: liveActive, phase: self.phase) else { return }
                self.permissionRequestActive = liveActive
                self.setPhase(.requestingPermission, errorKey: nil, ticket: ticket)
                let requestWasActive = liveActive
                let requestEpoch = self.epoch
                AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                    guard let self else { return }
                    self.sessionQueue.async { [ticket] in
                        // Enqueue-time ticket + native permission-request epoch
                        // must BOTH still hold: a grant after hidden/cancel/
                        // background can neither start nor leave a provisional
                        // state forever (recovery is explicit + eligible idle).
                        guard self.eventGate.isTicketLive(ticket) else { return }
                        guard requestEpoch == self.epoch else { return }
                        guard !self.eventGate.isDisposed() else { return }
                        guard granted else {
                            self.permissionRequestActive = false
                            self.setPhase(.denied, errorKey: JumpVideoCaptureStrings.permissionDenied)
                            return
                        }
                        // Grant uses the LIVE visibility flag (background
                        // cleared it); it cannot clear suspend implicitly.
                        let isActiveNow = self.permissionRequestActive && self.eventGate.isForegroundActive()
                        guard JumpVideoCapturePolicy.shouldStartCaptureAfterGrant(
                            requestWasActive: requestWasActive,
                            isActiveNow: isActiveNow,
                            phase: self.phase) else {
                            // Stale grant while still requesting: fall back to
                            // eligible idle (never stuck requesting).
                            if self.phase == .requestingPermission {
                                self.setPhase(.idle, errorKey: nil)
                            }
                            return
                        }
                        self.setPhase(.preparing, errorKey: nil, ticket: ticket)
                        self.prepareOnQueue(wasActiveAtRequest: requestWasActive,
                                            isActiveNow: isActiveNow,
                                            ticket: ticket)
                    }
                }
            }
        }
    }

    func prepare(isActive: Bool = true) {
        let ticket = eventGate.issueTicket()
        sessionQueue.async { [weak self, ticket] in
            guard let self else { return }
            guard self.eventGate.isTicketLive(ticket) else { return }
            let liveActive = self.eventGate.isForegroundActive()
            guard !self.eventGate.isDisposed() else { return }
            // Inactive prepare never configures (stays out entirely).
            guard isActive && liveActive else { return }
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
                self.setPhase(.denied, errorKey: JumpVideoCaptureStrings.permissionDenied)
                return
            }
            // Usable prep: idle/failed/retry when active; never during
            // starting/recording/finalizing/recorded/ready. Gate before publish.
            guard JumpVideoCapturePolicy.shouldStartCaptureAfterGrant(
                requestWasActive: true, isActiveNow: liveActive, phase: self.phase) else { return }
            self.permissionRequestActive = liveActive
            self.prepareOnQueue(wasActiveAtRequest: true, isActiveNow: liveActive, ticket: ticket)
        }
    }

    /// Explicit visibility entry: the view appeared. Never auto-records; if a
    /// suspended session was left by backgrounding, re-prepare the preview
    /// pipeline only (configuration + startRunning), never start recording.
    /// The originating ticket is frozen BEFORE the queue hop; the restart is
    /// validated against the LIVE ticket + both flags before AND after the
    /// blocking start (hidden/backgrounded/disposed appearance never restarts).
    func viewAppeared() {
        let ticket = eventGate.issueTicket()
        sessionQueue.async { [weak self, ticket] in
            guard let self else { return }
            // Pre-restart gate: appearance while backgrounded, view-hidden,
            // stale-ticket, or disposed never restarts the preview.
            guard self.eventGate.canBeginNativeStart(ticket: ticket) else { return }
            self.permissionRequestActive = true
            // Explicit re-prepare of a READY preview only. A failed pipeline
            // never bare-starts an empty graph here (explicit prepare owns
            // reconfigure); requesting/preparing are never promoted.
            if self.sessionSuspended, self.phase == .ready {
                self.sessionSuspended = false
                self.startSessionOnQueue(ticket: ticket)
                // Post-start validation: an invalidate raced the blocking
                // start (never atomically interrupted, only rolled back).
                guard self.eventGate.canBeginNativeStart(ticket: ticket) else {
                    if self.session.isRunning { self.session.stopRunning() }
                    self.tearDownSessionOnQueue()
                    self.sessionSuspended = true
                    if self.phase == .ready {
                        self.setPhase(.idle, errorKey: nil)
                    }
                    return
                }
            }
        }
    }

    /// Explicit visibility entry: the view disappeared (not background).
    /// Stops the session preview; a recording in flight auto-stops first and
    /// still finalizes through the delegate. A starting take parks stop/
    /// suspend intent until real native start (never lost). The facade already
    /// invalidated the shared gate synchronously, so old queued events are
    /// rejected even before this async block runs.
    func viewDisappeared() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.permissionRequestActive = false
            self.epoch &+= 1
            if self.phase == .starting {
                // Park through the authoritative intent (never lost, never
                // cleared by a later cancel); session marked inactive now.
                self.takeIntent.request(.suspend)
                self.sessionSuspended = true
            } else if self.phase == .recording {
                self.takeIntent.request(.suspend)
                self.sessionSuspended = true
                self.stopRecordingOnQueue(reason: .interrupted)
            } else if self.phase == .finalizing {
                // Park suspend for finalizing; executes after delegate.
                // Never cleared by a later cancel (see cancel path).
                self.takeIntent.request(.suspend)
                self.sessionSuspended = true
            }
            // Requesting/preparing/ready/failed/recorded converge to eligible
            // idle via the ACTUAL recovery decision (explicit retry accepted
            // afterwards, never auto-record). Starting/recording/finalizing
            // stay on the parked-intent path above.
            if let reset = JumpVideoCapturePolicy.idleResetPhaseForViewExit(phase: self.phase) {
                if self.phase == .recorded {
                    self.recordedLease?.markDiscard()
                    self.recordedLease = nil
                }
                self.tearDownSessionOnQueue()
                self.setPhase(reset, errorKey: nil)
            }
        }
    }

    func startRecording() {
        let ticket = eventGate.issueTicket()
        sessionQueue.async { [weak self, ticket] in
            guard let self else { return }
            guard JumpVideoCapturePolicy.canStartRecording(phase: self.phase) else { return }
            // Authoritative readiness: READY must mean a live graph + running
            // session + not suspended + live originating ticket + foreground.
            let readiness = JumpVideoCaptureReadiness(
                graphPresent: self.movieOutput != nil && self.videoInput != nil && self.capabilities != nil,
                sessionRunning: self.session.isRunning,
                suspended: self.sessionSuspended,
                ticketLive: self.eventGate.isTicketLive(ticket),
                activeNow: self.eventGate.isForegroundActive())
            guard readiness.isReady else { return }
            guard !self.eventGate.isDisposed() else { return }
            guard let output = self.movieOutput else {
                self.setPhase(.failed, errorKey: JumpVideoCaptureStrings.configurationFailed)
                return
            }
            do {
                let (directory, fileURL) = try JumpVideoCapturePaths.makeOwnedCaptureDirectory()
                let lease = JumpVideoCaptureLease(ownedDirectory: directory, fileURL: fileURL)
                // Fresh authoritative intent for THIS owned take (actual reset,
                // never a comment-only no-op): the prior take left
                // finished/finishConsumed, which would ignore the next native
                // start (.ignore, stuck .starting) and drop deferred
                // suspend/dispose (.none). Reset AFTER readiness/disposed/
                // output guards and owned dir/lease success, BEFORE storing
                // pendingTake/.starting/nativeStart. Never in didStart/
                // finish/background/stop/cancel (would lose parked intents).
                self.takeIntent.resetForNewTake()
                self.pendingURL = fileURL
                self.pendingLease = lease
                // Immutable take epoch + URL stored now; delegate acceptance
                // later uses the ACTUAL policy (never current==current).
                self.pendingTake = JumpVideoCaptureTakeContext(epoch: self.epoch, fileURL: fileURL, ticketGeneration: ticket.generation)
                self.recordedLease = nil
                // Strong retention: the pipeline (and this engine) survives
                // facade teardown/cancel until the delegate finalizes.
                self.retainedSelfDuringRecording = self
                output.maxRecordedDuration = JumpVideoCaptureLimits.maximumDuration
                output.maxRecordedFileSize = JumpVideoCaptureLimits.maximumFileSize
                // Mark starting (NOT recording) until real native didStart.
                self.setPhase(.starting, errorKey: nil, ticket: ticket)
                output.startRecording(to: fileURL, recordingDelegate: self)
            } catch {
                self.pendingURL = nil
                self.pendingLease = nil
                self.pendingTake = nil
                self.setPhase(.failed, errorKey: JumpVideoCaptureStrings.recordingFailed)
            }
        }
    }

    func stopRecording() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            // Idempotent: live take honours stop; starting parks until real
            // native start (never lost as a no-op); finalizing/others ignored.
            // stopRecording() returning is NOT finalization; finalizing
            // persists until the delegate fires (or never, retaining ownership).
            guard JumpVideoCapturePolicy.canStopRecording(phase: self.phase) else { return }
            if self.phase == .starting {
                // Park stop intent in the authoritative context; didStart
                // executes exactly once. Uses the pure helper so tests and
                // engine agree (never lost no-op).
                if JumpVideoCapturePolicy.shouldParkStopDuringStarting(phase: self.phase) {
                    self.takeIntent.request(.stop)
                }
                return
            }
            self.stopRecordingOnQueue(reason: .userStop)
        }
    }

    /// User cancel: no second stop, no teardown before finalization. Suspend
    /// intent executes safely after the delegate finalizes. The raw temp dir
    /// is removed only after writer-finalized + all borrowers released.
    /// Starting takes park discard/stop/suspend until real native start.
    func cancel() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.epoch &+= 1
            self.permissionRequestActive = false
            // Facade already invalidated the gate synchronously; old queued
            // events are rejected even before this block runs.
            switch self.phase {
            case .starting:
                // Park discard/stop/suspend for the starting take through the
                // authoritative intent; survives late native start (never dropped).
                self.pendingLease?.markDiscard()
                self.takeIntent.request(.suspend)
            case .recording:
                self.pendingLease?.markDiscard()
                self.stopRecordingOnQueue(reason: .cancelled)
            case .finalizing:
                self.pendingLease?.markDiscard()
                // Parked suspend/dispose must NOT be cleared by another
                // cancel (pure helper pins the invariant for tests/engine).
                if JumpVideoCapturePolicy.cancelClearsSuspendDuringFinalizing() {
                    self.takeIntent.request(.none)
                }
            case .recorded:
                self.recordedLease?.markDiscard()
                self.recordedLease = nil
                self.setPhase(.ready, errorKey: nil)
            case .requestingPermission, .preparing:
                self.setPhase(.idle, errorKey: nil)
            case .idle, .denied, .unavailable, .failed, .ready:
                break
            }
        }
    }

    /// Discard a finalized recorded candidate. Leaves any previous video /
    /// manifest / events / notes / metrics untouched (this engine owns no
    /// measurement state at all).
    func discardRecorded() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard self.phase == .recorded else { return }
            self.epoch &+= 1
            self.recordedLease?.markDiscard()
            self.recordedLease = nil
            self.pendingURL = nil
            self.pendingLease = nil
            self.pendingTake = nil
            self.setPhase(.ready, errorKey: nil)
        }
    }

    /// Repeat / new recording after a finalized candidate: allowed only from
    /// ready/recorded/failed, never from finalizing (writer not finalized).
    /// From failed, readiness (live graph + running + not suspended + live
    /// ticket + foreground) is required; otherwise the phase remains failed
    /// for an explicit prepare (never a false ready on an empty graph).
    func prepareForNewRecording() {
        let ticket = eventGate.issueTicket()
        sessionQueue.async { [weak self, ticket] in
            guard let self else { return }
            guard JumpVideoCapturePolicy.canBeginNewRecording(phase: self.phase) else { return }
            guard self.eventGate.isTicketLive(ticket) else { return }
            self.epoch &+= 1
            if self.phase == .recorded {
                self.recordedLease?.markDiscard()
                self.recordedLease = nil
            }
            self.pendingURL = nil
            self.pendingLease = nil
            self.pendingTake = nil
            if self.phase == .failed {
                let readiness = JumpVideoCaptureReadiness(
                    graphPresent: self.movieOutput != nil && self.videoInput != nil && self.capabilities != nil,
                    sessionRunning: self.session.isRunning,
                    suspended: self.sessionSuspended,
                    ticketLive: self.eventGate.isTicketLive(ticket),
                    activeNow: self.eventGate.isForegroundActive())
                guard readiness.isReady else { return }
                self.setPhase(.ready, errorKey: nil)
                return
            }
            if self.phase != .ready {
                self.setPhase(.ready, errorKey: nil)
            }
        }
    }

    /// Orientation/update seam for the future main-thread preview host.
    /// Applies only when NOT recording; mid-recording transform changes are
    /// rejected to prevent incompatible output.
    func updateVideoOrientation(_ orientation: AVCaptureVideoOrientation) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard self.phase != .starting && self.phase != .recording && self.phase != .finalizing else { return }
            self.preferredVideoOrientation = orientation
            guard let output = self.movieOutput,
                  let connection = output.connection(with: .video),
                  connection.isVideoOrientationSupported else { return }
            connection.videoOrientation = orientation
        }
    }

    func dispose() {
        // Strong retention for the queued cleanup: the facade release cannot
        // drop it. The engine stays alive until this block runs even if the
        // facade released its reference immediately after calling dispose().
        // Recording/dispose intents are distinct: suspend stops running after
        // finish, dispose does FULL teardown (graph+observers+idle) after finish.
        let retainedEngine = self
        sessionQueue.async { [retainedEngine] in
            let strongSelf = retainedEngine
            strongSelf.epoch &+= 1
            strongSelf.permissionRequestActive = false
            // Facade already marked the shared gate disposed synchronously;
            // all old queued events are rejected at delivery.
            if strongSelf.phase == .starting {
                // Defer FULL teardown until real finish; retain ownership.
                // Never manufacture finalization/delete on timeout.
                strongSelf.pendingLease?.markDiscard()
                strongSelf.takeIntent.request(.dispose)
                return
            }
            if strongSelf.phase == .recording {
                // Never tear down the pipeline before the file delegate
                // finishes. Mark discard; suspend + FULL teardown run after
                // finalization. If the delegate stalls, ownership is retained;
                // finalization is never manufactured and nothing is deleted
                // on timeout.
                strongSelf.pendingLease?.markDiscard()
                strongSelf.takeIntent.request(.dispose)
                strongSelf.stopRecordingOnQueue(reason: .disposed)
                return
            }
            if strongSelf.phase == .finalizing {
                strongSelf.pendingLease?.markDiscard()
                strongSelf.takeIntent.request(.dispose)
                return
            }
            strongSelf.recordedLease?.dispose()
            strongSelf.recordedLease = nil
            strongSelf.pendingLease?.dispose()
            strongSelf.pendingLease = nil
            strongSelf.pendingURL = nil
            strongSelf.pendingTake = nil
            strongSelf.tearDownSessionOnQueue()
            strongSelf.setPhase(.idle, errorKey: nil)
            strongSelf.removeObservers()
        }
    }

    // MARK: - Serial-queue internals

    private enum StopReason {
        case userStop
        case interrupted
        case background
        case cancelled
        case disposed
        case runtimeError
    }

    private func prepareOnQueue(wasActiveAtRequest: Bool, isActiveNow: Bool, ticket: JumpVideoCaptureRequestTicket) {
        // No unconditional || phase==.preparing bypass: inactive late grants
        // never configure/start. Gate BEFORE any .preparing publish/config.
        guard JumpVideoCapturePolicy.shouldStartCaptureAfterGrant(
            requestWasActive: wasActiveAtRequest,
            isActiveNow: isActiveNow,
            phase: phase
        ) else {
            // Inactive late grant: stay out of capture entirely.
            return
        }
        guard !eventGate.isDisposed() else { return }
        // Re-validate the ORIGINATING ticket + live visibility on the queue
        // immediately before configuring (never trust the stale bool alone).
        guard eventGate.isTicketLive(ticket), eventGate.isForegroundActive() else { return }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            setPhase(.denied, errorKey: JumpVideoCaptureStrings.permissionDenied)
            return
        }
        // Publish .preparing only AFTER the gate passed (never before).
        // Usable prep from idle/requesting/denied/failed when active; never
        // during starting/recording/finalizing/recorded/ready/unavailable.
        if phase == .idle || phase == .requestingPermission || phase == .denied || phase == .failed {
            setPhase(.preparing, errorKey: nil, ticket: ticket)
        } else if phase != .preparing {
            return
        }
        guard configureSessionOnQueue() else {
            setPhase(.unavailable, errorKey: JumpVideoCaptureStrings.unavailable, ticket: ticket)
            return
        }
        // Pre-start gate: the blocking configure above may have spanned a
        // synchronous invalidate (view exit/cancel/background). A stale
        // ticket, lost foreground/visibility, or disposal must prevent the
        // NEW native startRunning (never start-while-stale and rely on
        // rollback alone). The own non-recording graph is torn down; the
        // original operation ticket is preserved (no nil/current-stamp
        // preparing/ready). Snapshots only; no lock held across the
        // blocking calls above. The post-start rollback below is KEPT for an
        // invalidate racing startRunning itself.
        guard eventGate.canBeginNativeStart(ticket: ticket) else {
            tearDownSessionOnQueue()
            if phase == .preparing || phase == .requestingPermission || phase == .ready {
                setPhase(.idle, errorKey: nil)
            }
            return
        }
        startSessionOnQueue(ticket: ticket)
        // The blocking configure/start above may have spanned a synchronous
        // invalidate (view exit/cancel/background): re-validate the ticket +
        // live visibility BEFORE the ready publication stands. Stale work
        // rolls back (stop + teardown + idle) instead of laundering ready
        // with the new generation. No lock is held across the blocking calls
        // above (snapshots only); a native blocking call is never
        // atomically interrupted, only rolled back after it returns.
        guard eventGate.isTicketLive(ticket), eventGate.isForegroundActive(), !eventGate.isDisposed() else {
            if session.isRunning { session.stopRunning() }
            tearDownSessionOnQueue()
            if phase == .preparing || phase == .requestingPermission || phase == .ready {
                setPhase(.idle, errorKey: nil)
            }
            return
        }
    }

    /// Real configuration: video-only session + video input + movie output.
    /// Discovers real wide-angle back/front cameras (prefer back; fall back to
    /// front), fails gracefully when none. No device-name checks, no model
    /// caps. Format-first selection (Slice 2C) with preset fallback (checked profile validated
    /// below), SDR preserved (automatic HDR off under device lock with support
    /// guard), guarded H264 preference if advertised else compatible default.
    /// Capabilities report the post-preset active format as facts only.
    private func configureSessionOnQueue() -> Bool {
        // Never reconfigure while a writer is active (starting/recording/
        // finalizing): reprepare cannot tear down under a take.
        if phase == .starting || phase == .recording || phase == .finalizing {
            return false
        }
        session.beginConfiguration()
        // Discover real cameras. Back preferred; front fallback.
        guard let camera = JumpVideoCaptureEngine.discoverVideoCamera(isFront: nil) else {
            session.commitConfiguration()
            return false
        }
        activeCameraIsFront = camera.position == .front
        // Remove old graph BEFORE canAdd checks: evaluation must see the
        // post-removal capacity, not the occupied graph. Failure below leaves
        // a clean (empty) graph fail-closed, never the old graph running as
        // unavailable. Fields are cleared so they never point at removed
        // resources; every path below balances begin/commit.
        for oldInput in session.inputs {
            session.removeInput(oldInput)
        }
        for oldOutput in session.outputs {
            session.removeOutput(oldOutput)
        }
        videoInput = nil
        movieOutput = nil
        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: camera)
        } catch {
            session.commitConfiguration()
            return false
        }
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            return false
        }
        session.addInput(input)
        videoInput = input

        // Format selection (Slice 2C): add the movie output BEFORE locking a
        // high-speed activeFormat, use `.inputPriority` so session preset
        // resolution never overrides it, commitConfiguration(), and then
        // re-confirm frame durations under device lock on the final graph.
        // The `.high` preset path is only the fallback when no format can be
        // locked. SDR is preserved in both paths.
        let output = AVCaptureMovieFileOutput()
        output.maxRecordedDuration = JumpVideoCaptureLimits.maximumDuration
        output.maxRecordedFileSize = JumpVideoCaptureLimits.maximumFileSize
        guard session.canAddOutput(output) else {
            session.removeInput(input)
            videoInput = nil
            session.commitConfiguration()
            return false
        }
        session.addOutput(output)
        movieOutput = output
        // Guarded codec preference: H264 only if advertised, else default.
        if output.availableVideoCodecTypes.contains(.h264),
           let connection = output.connection(with: .video) {
            output.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.h264], for: connection)
        }
        // Orientation/mirroring guards (pre-17 videoOrientation path).
        if let connection = output.connection(with: .video) {
            if connection.isVideoOrientationSupported {
                connection.videoOrientation = self.preferredVideoOrientation
            }
            if connection.isVideoMirroringSupported {
                // Front cameras mirror for preview consistency; rear never.
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = activeCameraIsFront
            }
            _ = output.recordsVideoOrientationAndMirroringChangesAsMetadataTrack(for: connection)
        }

        let discovered = Self.discoveredFormats(for: camera)
        availableFps = Self.availableFpsTiers(from: discovered.map(\.descriptor))
        let chosenEntry = CameraProfilePolicy.selectBestFormat(
            from: discovered.map(\.descriptor),
            preferredFps: preferredFps,
            resolution: captureResolutionPreference,
            allowAutoFallback: allowAutoFallback
        ).flatMap { chosen in
            discovered.first { $0.descriptor.formatID == chosen.formatID }
        }
        var appliedFormat = false
        var selectedTarget: (fps: Int, duration: CMTime)?
        activeFps = nil
        if let chosenEntry,
           let target = Self.targetFps(for: chosenEntry.format, tiers: fpsTiers()) {
            do {
                if session.canSetSessionPreset(.inputPriority) {
                    session.sessionPreset = .inputPriority
                }
                try camera.lockForConfiguration()
                camera.activeFormat = chosenEntry.format
                camera.activeVideoMinFrameDuration = target.duration
                camera.activeVideoMaxFrameDuration = target.duration
                if camera.activeFormat.isVideoHDRSupported {
                    camera.automaticallyAdjustsVideoHDREnabled = false
                    camera.isVideoHDREnabled = false
                }
                applyAfAeLockState(to: camera)
                camera.unlockForConfiguration()
                if camera.activeFormat == chosenEntry.format {
                    appliedFormat = true
                    selectedTarget = target
                    activeFps = target.fps
                }
            } catch {
                appliedFormat = false
                selectedTarget = nil
                activeFps = nil
            }
        }
        if !appliedFormat {
            // Preset fallback (previous behavior), runtime-checked via
            // supportsSessionPreset (pre-16); never forced.
            if camera.supportsSessionPreset(.high) {
                session.sessionPreset = .high
            }
            // SDR preservation + runtime format sanity under device lock.
            do {
                try camera.lockForConfiguration()
                if camera.activeFormat.isVideoHDRSupported {
                    camera.automaticallyAdjustsVideoHDREnabled = false
                    camera.isVideoHDREnabled = false
                }
                applyAfAeLockState(to: camera)
                camera.unlockForConfiguration()
            } catch {
                session.removeOutput(output)
                session.removeInput(input)
                movieOutput = nil
                videoInput = nil
                session.commitConfiguration()
                return false
            }
        }
        session.commitConfiguration()

        // Re-confirm activeFormat and frame durations after commitConfiguration()
        // because iOS may reset durations during session graph commits.
        if appliedFormat, let chosenEntry, let target = selectedTarget {
            if camera.activeFormat == chosenEntry.format {
                do {
                    try camera.lockForConfiguration()
                    camera.activeVideoMinFrameDuration = target.duration
                    camera.activeVideoMaxFrameDuration = target.duration
                    camera.unlockForConfiguration()
                    activeFps = target.fps
                } catch {
                    activeFps = nil
                }
            } else {
                activeFps = nil
            }
        }

        // Runtime-checked dimensions (format description extents of the
        // actually active format after commit are the source of truth).
        let dimensions = CMVideoFormatDescriptionGetDimensions(camera.activeFormat.formatDescription)
        guard dimensions.width > 0, dimensions.height > 0,
              CGFloat(dimensions.width) <= JumpVideoCaptureLimits.maximumDimension,
              CGFloat(dimensions.height) <= JumpVideoCaptureLimits.maximumDimension else {
            session.beginConfiguration()
            session.removeOutput(output)
            session.removeInput(input)
            session.commitConfiguration()
            movieOutput = nil
            videoInput = nil
            activeFps = nil
            return false
        }
        // Report actual capabilities (dimensions + finite FPS ranges only).
        var ranges: [JumpVideoCaptureCapabilities.FrameRateRange] = []
        for range in camera.activeFormat.videoSupportedFrameRateRanges {
            let minFPS = range.minFrameRate
            let maxFPS = range.maxFrameRate
            guard minFPS.isFinite, maxFPS.isFinite, minFPS > 0, maxFPS >= minFPS else { continue }
            ranges.append(JumpVideoCaptureCapabilities.FrameRateRange(minFPS: minFPS, maxFPS: maxFPS))
        }
        capabilities = JumpVideoCaptureCapabilities(
            width: Int(dimensions.width),
            height: Int(dimensions.height),
            frameRateRanges: ranges,
            codec: output.availableVideoCodecTypes.contains(.h264) ? AVVideoCodecType.h264.rawValue : "default",
            isFrontCamera: activeCameraIsFront
        )
        return true
    }

    /// Real device discovery: wide-angle back preferred, front fallback.
    /// Returns nil when no video camera exists (fail gracefully upstream).
    static func discoverVideoCamera(isFront: Bool?) -> AVCaptureDevice? {
        if let isFront {
            let position: AVCaptureDevice.Position = isFront ? .front : .back
            if let direct = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) {
                return direct
            }
            let discovery = AVCaptureDevice.DiscoverySession(
                deviceTypes: [.builtInWideAngleCamera, .builtInDualCamera, .builtInDualWideCamera,
                              .builtInTripleCamera, .builtInTrueDepthCamera, .builtInUltraWideCamera,
                              .builtInTelephotoCamera],
                mediaType: .video,
                position: position
            )
            return discovery.devices.first
        }
        if let back = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
            return back
        }
        let backDiscovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .builtInDualCamera, .builtInDualWideCamera,
                          .builtInTripleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera],
            mediaType: .video,
            position: .back
        )
        if let back = backDiscovery.devices.first {
            return back
        }
        if let front = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) {
            return front
        }
        let frontDiscovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .builtInTrueDepthCamera],
            mediaType: .video,
            position: .front
        )
        return frontDiscovery.devices.first
    }

    /// Stores a new capture preference on the serial queue. When the
    /// preview graph is already READY the session is reconfigured in place
    /// (stop → configure → start, never during a take); in every other
    /// phase the preference simply applies at the next prepare. FPS
    /// fallback never changes the requested resolution scope.
    func setPreferredCapture(fps: Int, resolution: CameraResolutionPreference) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.preferredFps = RecordingFpsPolicy.normalizePreferredFps(fps)
            self.captureResolutionPreference = resolution
            if self.phase == .ready {
                self.reconfigureForPreferenceChangeOnQueue()
            } else {
                self.publishLocked()
            }
        }
    }

    /// Locks/unlocks focus+exposure on the serial queue. Locking pins both
    /// modes to `.locked` when supported; unlocking restores continuous
    /// auto modes when supported. Stored-only when no input exists yet
    /// (applied again at configure time).
    func setAfAeLocked(_ locked: Bool) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.afAeLocked = locked
            if let device = self.videoInput?.device {
                do {
                    try device.lockForConfiguration()
                    self.applyAfAeLockState(to: device)
                    device.unlockForConfiguration()
                } catch {
                    // Fail closed: keep the stored state, never crash on a
                    // busy/locked device; configure retries when locked.
                }
            }
            self.publishLocked()
        }
    }

    private func reconfigureForPreferenceChangeOnQueue() {
        // Only called for .ready; configure itself refuses during takes.
        let wasRunning = session.isRunning
        if wasRunning { session.stopRunning() }
        guard configureSessionOnQueue() else {
            setPhase(.unavailable, errorKey: JumpVideoCaptureStrings.unavailable)
            return
        }
        sessionSuspended = false
        if wasRunning { startSessionOnQueue() }
        publishLocked()
    }

    /// Caller must hold `lockForConfiguration`.
    private func applyAfAeLockState(to camera: AVCaptureDevice) {
        if afAeLocked {
            if camera.isFocusModeSupported(.locked) {
                camera.focusMode = .locked
            }
            if camera.isExposureModeSupported(.locked) {
                camera.exposureMode = .locked
            }
        } else {
            if camera.isFocusModeSupported(.continuousAutoFocus) {
                camera.focusMode = .continuousAutoFocus
            }
            if camera.isExposureModeSupported(.continuousAutoExposure) {
                camera.exposureMode = .continuousAutoExposure
            }
        }
    }

    private func fpsTiers() -> [Int] {
        if preferredFps > 0 {
            return allowAutoFallback
                ? [preferredFps] + CameraProfilePolicy.autoOrder.filter { $0 != preferredFps }
                : [preferredFps]
        }
        return CameraProfilePolicy.autoOrder
    }

    /// First tier supported by one of the format's ranges (allowing
    /// `CameraProfilePolicy.fpsMatchTolerance` for NTSC/floating-point rates
    /// such as 239.976 or 59.94). The returned duration is clamped inside
    /// `[range.minFrameDuration, range.maxFrameDuration]` via `CMTimeCompare`
    /// so AVFoundation never throws on an out-of-range assignment.
    private static func targetFps(
        for format: AVCaptureDevice.Format,
        tiers: [Int]
    ) -> (fps: Int, duration: CMTime)? {
        let tolerance = CameraProfilePolicy.fpsMatchTolerance
        for tier in tiers where tier > 0 && tier <= Int(Int32.max) {
            let requested = CMTime(value: 1, timescale: CMTimeScale(tier))
            for range in format.videoSupportedFrameRateRanges {
                guard range.minFrameRate.isFinite, range.maxFrameRate.isFinite,
                      range.minFrameRate > 0, range.maxFrameRate >= range.minFrameRate else {
                    continue
                }
                if Double(tier) >= range.minFrameRate - tolerance
                    && Double(tier) <= range.maxFrameRate + tolerance {
                    let clamped: CMTime
                    if CMTimeCompare(requested, range.minFrameDuration) < 0 {
                        clamped = range.minFrameDuration
                    } else if CMTimeCompare(requested, range.maxFrameDuration) > 0 {
                        clamped = range.maxFrameDuration
                    } else {
                        clamped = requested
                    }
                    return (tier, clamped)
                }
            }
        }
        return nil
    }

    private static func availableFpsTiers(from descriptors: [CaptureFormatDescriptor]) -> [Int] {
        let tolerance = CameraProfilePolicy.fpsMatchTolerance
        return CameraProfilePolicy.autoOrder.filter { tier in
            descriptors.contains {
                Double(tier) >= $0.minFPS - tolerance && Double(tier) <= $0.maxFPS + tolerance
            }
        }
    }

    /// Real format discovery: video-media formats only, finite fps ranges
    /// only, dimensions inside the shared capture bound. `formatID` is the
    /// index into `camera.formats` (stable for this configure pass).
    private static func discoveredFormats(
        for camera: AVCaptureDevice
    ) -> [(descriptor: CaptureFormatDescriptor, format: AVCaptureDevice.Format)] {
        camera.formats.enumerated().compactMap { index, format in
            let description = format.formatDescription
            guard CMFormatDescriptionGetMediaType(description) == kCMMediaType_Video else {
                return nil
            }
            let dimensions = CMVideoFormatDescriptionGetDimensions(description)
            guard dimensions.width > 0, dimensions.height > 0,
                  CGFloat(dimensions.width) <= JumpVideoCaptureLimits.maximumDimension,
                  CGFloat(dimensions.height) <= JumpVideoCaptureLimits.maximumDimension else {
                return nil
            }
            var minFPS = Double.infinity
            var maxFPS = 0.0
            for range in format.videoSupportedFrameRateRanges {
                let rangeMin = range.minFrameRate
                let rangeMax = range.maxFrameRate
                guard rangeMin.isFinite, rangeMax.isFinite, rangeMin > 0, rangeMax >= rangeMin else {
                    continue
                }
                minFPS = min(minFPS, rangeMin)
                maxFPS = max(maxFPS, rangeMax)
            }
            guard minFPS.isFinite, maxFPS.isFinite, maxFPS > 0 else { return nil }
            let descriptor = CaptureFormatDescriptor(
                formatID: index,
                width: Int(dimensions.width),
                height: Int(dimensions.height),
                minFPS: minFPS,
                maxFPS: maxFPS,
                isVideoHDRSupported: format.isVideoHDRSupported,
                isBinned: format.isVideoBinned,
                mediaSubType: CMFormatDescriptionGetMediaSubType(description)
            )
            return (descriptor, format)
        }
    }

    private func startSessionOnQueue(ticket: JumpVideoCaptureRequestTicket? = nil) {
        guard !session.isRunning else {
            if phase == .preparing { setPhase(.ready, errorKey: nil, ticket: ticket) }
            return
        }
        session.startRunning()
        if session.isRunning {
            sessionSuspended = false
            if phase == .preparing { setPhase(.ready, errorKey: nil, ticket: ticket) }
        } else {
            setPhase(.unavailable, errorKey: JumpVideoCaptureStrings.unavailable, ticket: ticket)
        }
    }

    private func tearDownSessionOnQueue() {
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        for output in session.outputs { session.removeOutput(output) }
        for input in session.inputs { session.removeInput(input) }
        session.commitConfiguration()
        videoInput = nil
        movieOutput = nil
    }

    private func stopRecordingOnQueue(reason: StopReason) {
        // Single funnel: the authoritative intent allows exactly one
        // recording->finalizing transition per take (no duplicate stops from
        // observers bypassing the context). Plain stop merges monotonically
        // and never downgrades a parked suspend/dispose.
        guard phase == .recording, takeIntent.stopFromRecording() else { return }
        setPhase(.finalizing, errorKey: nil)
        // stopRecording() is async: finalizing persists until the delegate
        // fires. Never stopRunning/tear down the pipeline here; suspend/
        // dispose intents execute only after finalization.
        movieOutput?.stopRecording()
        switch reason {
        case .background:
            errorKey = JumpVideoCaptureStrings.backgroundStopped
            publishLocked()
        case .interrupted, .runtimeError:
            errorKey = JumpVideoCaptureStrings.interrupted
            publishLocked()
        case .userStop, .cancelled, .disposed:
            break
        }
    }

    private func setPhase(_ next: JumpVideoCapturePhase, errorKey: String?, ticket: JumpVideoCaptureRequestTicket? = nil) {
        phase = next
        self.errorKey = errorKey
        publishLocked(ticket: ticket)
    }

    private func publishLocked(ticket: JumpVideoCaptureRequestTicket? = nil) {
        // Called on sessionQueue. Operation progress stamps its ORIGINATING
        // ticket (never the current generation at publish time), so old work
        // running after a synchronous invalidate cannot borrow the new
        // generation. Lifecycle/cleanup convergence publishes the current
        // generation (nil ticket). MainActor invalidates queued events at
        // delivery even before the matching async block runs.
        let capturedPhase = phase
        let capturedError = errorKey
        let capturedLease: JumpVideoCaptureLease? = (capturedPhase == .recorded) ? recordedLease : nil
        let capturedCapabilities = capabilities
        let capturedActiveFps = activeFps
        let capturedAvailableFps = availableFps
        let capturedAfAeLocked = afAeLocked
        let capturedEpoch = epoch
        let capturedGeneration = ticket?.generation ?? eventGate.currentGeneration()
        let bridge = onEvent
        DispatchQueue.main.async {
            bridge?(Event(phase: capturedPhase,
                          errorKey: capturedError,
                          lease: capturedLease,
                          capabilities: capturedCapabilities,
                          activeFps: capturedActiveFps,
                          availableFps: capturedAvailableFps,
                          afAeLocked: capturedAfAeLocked,
                          epoch: capturedEpoch,
                          generation: capturedGeneration))
        }
    }

    // MARK: Observers (serial-queue callbacks)

    private func installObservers() {
        // Audited typed notification constants (AVCaptureSession.*Notification,
        // iOS 4.0 floor): never uncertain aliases. Runtime/interruption/
        // background fail closed for preview-ready states as well as recording.
        let center = NotificationCenter.default
        let runtime = center.addObserver(forName: AVCaptureSession.runtimeErrorNotification,
                                         object: session,
                                         queue: nil) { [weak self] _ in
            self?.sessionQueue.async { [weak self] in
                guard let self else { return }
                if self.phase == .starting {
                    // Park suspend/stop for the starting take through the
                    // authoritative intent; the take fails closed via didFinish
                    // error (never manufactured here).
                    self.takeIntent.request(.suspend)
                    self.errorKey = JumpVideoCaptureStrings.interrupted
                    self.publishLocked()
                    return
                }
                if self.phase == .recording {
                    // Park suspend BEFORE stop so the deferred finish stops
                    // the session (stop alone never sets the flag).
                    self.takeIntent.request(.suspend)
                    self.sessionSuspended = true
                    self.eventGate.invalidate()
                    self.stopRecordingOnQueue(reason: .runtimeError)
                    return
                }
                if self.phase == .finalizing {
                    // Already finalizing: keep suspend parked, no second stop.
                    self.takeIntent.request(.suspend)
                    self.sessionSuspended = true
                    return
                }
                // Fail closed for preview states (never stay ready on
                // a broken session): invalidate pending permission/take UI,
                // stop a running session (never rely on OS auto-shutdown),
                // explicit prepare recovers.
                if self.phase == .ready || self.phase == .preparing || self.phase == .requestingPermission {
                    self.permissionRequestActive = false
                    self.epoch &+= 1
                    self.eventGate.invalidate()
                    if self.session.isRunning { self.session.stopRunning() }
                    self.setPhase(.failed, errorKey: JumpVideoCaptureStrings.recordingFailed)
                }
            }
        }
        let interrupted = center.addObserver(forName: AVCaptureSession.wasInterruptedNotification,
                                             object: session,
                                             queue: nil) { [weak self] _ in
            self?.sessionQueue.async { [weak self] in
                guard let self else { return }
                if self.phase == .starting {
                    self.takeIntent.request(.suspend)
                    self.errorKey = JumpVideoCaptureStrings.interrupted
                    self.publishLocked()
                    return
                }
                if self.phase == .recording {
                    // Park suspend BEFORE stop so the deferred finish stops
                    // the session (stop alone never sets the flag).
                    self.takeIntent.request(.suspend)
                    self.sessionSuspended = true
                    self.eventGate.invalidate()
                    self.stopRecordingOnQueue(reason: .interrupted)
                    return
                }
                if self.phase == .finalizing {
                    // Already finalizing: keep suspend parked, no second stop.
                    self.takeIntent.request(.suspend)
                    self.sessionSuspended = true
                    return
                }
                // Fail closed for preview states (never stay ready on a
                // broken session): invalidate pending permission/take UI,
                // stop a running session (never rely on OS auto-shutdown),
                // explicit prepare recovers.
                if self.phase == .ready || self.phase == .preparing || self.phase == .requestingPermission {
                    self.permissionRequestActive = false
                    self.epoch &+= 1
                    self.eventGate.invalidate()
                    if self.session.isRunning { self.session.stopRunning() }
                    self.setPhase(.failed, errorKey: JumpVideoCaptureStrings.recordingFailed)
                }
            }
        }
        let ended = center.addObserver(forName: AVCaptureSession.interruptionEndedNotification,
                                       object: session,
                                       queue: nil) { [weak self] _ in
            self?.sessionQueue.async { [weak self] in
                guard let self else { return }
                // Interruption ended: NEVER auto-record and never silently
                // restart while suspended. The facade may re-prepare the
                // preview via an explicit lifecycle entrypoint.
                _ = self
            }
        }
        let background = center.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                            object: nil,
                                            queue: nil) { [weak self] _ in
            // True background (never a permission alert): update the shared
            // gate/app-foreground SYNCHRONOUSLY at delivery, BEFORE the queue
            // hop, so old engine work cannot slip through first. View
            // visibility is NOT faked here (stays as the facade left it).
            guard let self else { return }
            self.eventGate.setForegroundActive(false)
            self.eventGate.invalidate()
            self.sessionQueue.async { [weak self] in
                guard let self else { return }
                // A late grant cannot start capture and cannot clear suspend
                // implicitly (gate already bumped synchronously above).
                self.permissionRequestActive = false
                self.sessionSuspended = true
                if self.phase == .requestingPermission || self.phase == .preparing {
                    self.epoch &+= 1
                }
                if self.phase == .starting {
                    self.takeIntent.request(.suspend)
                    self.sessionSuspended = true
                } else if self.phase == .recording {
                    // Park suspend BEFORE stop so finish stops running after
                    // delegate (stop alone does not set the flag).
                    self.takeIntent.request(.suspend)
                    self.stopRecordingOnQueue(reason: .background)
                } else if self.phase == .finalizing {
                    // Park suspend for finalizing; executes after delegate.
                    // A later cancel must NOT clear it.
                    self.takeIntent.request(.suspend)
                    self.sessionSuspended = true
                } else if self.phase == .requestingPermission || self.phase == .preparing {
                    // Eligible idle via the ACTUAL recovery decision: explicit
                    // retry accepted afterwards, never auto-record.
                    self.tearDownSessionOnQueue()
                    self.setPhase(.idle, errorKey: nil)
                } else if self.phase == .ready {
                    if self.session.isRunning { self.session.stopRunning() }
                }
            }
        }
        let foreground = center.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                            object: nil,
                                            queue: nil) { [weak self] _ in
            // Explicit OS foreground: restore the APP-foreground flag ONLY
            // (synchronously at delivery, before the queue hop). Never
            // view visibility, never start/configure/record by itself; if the
            // view is still invisible the combined gate stays ineligible
            // until an explicit viewAppeared. No UIKit read on the engine
            // queue (literal bool, lock-protected gate).
            self?.eventGate.setForegroundActive(true)
            self?.sessionQueue.async { [weak self] in
                guard let self else { return }
                // Foreground alone does not resume capture or start a
                // recording, but it MUST re-publish the authoritative state:
                // background finalization/teardown events were rejected while
                // the foreground gate was false, leaving the facade stuck on
                // a stale .recording/.finalizing phase (observed on iPhone XR
                // after backgrounding mid-recording). Re-publishing lets the
                // facade converge to idle/finalizing; explicit camera view
                // lifecycle handles preview re-preparation.
                guard !self.eventGate.isDisposed() else { return }
                self.publishLocked()
            }
        }
        notificationTokens = [runtime, interrupted, ended, background, foreground]
    }

    private func removeObservers() {
        let center = NotificationCenter.default
        for token in notificationTokens { center.removeObserver(token) }
        notificationTokens = []
    }

    // MARK: AVCaptureFileOutputRecordingDelegate (serial queue)

    private func handleStartedRecording(to fileURL: URL) {
        // didStart may arrive off-main; re-enter the serial queue to
        // serialize with stop/cancel/dispose/parked intents.
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.didStartRecordingOnQueue(fileURL: fileURL)
        }
    }

    private func didStartRecordingOnQueue(fileURL: URL) {
        // Official didStart (iOS/iPadOS 4.0 floor): marks ACTUAL recording only
        // upon real native start, matched to the current owned take URL AND
        // immutable context. Late start after cancel/dispose/background cannot
        // reopen visible UI nor drop parked cancellation. Never manufactures
        // finalization; no polling/sleeps.
        guard let expectedURL = pendingURL, let take = pendingTake,
              fileURL == expectedURL, fileURL == take.fileURL else {
            // Foreign/wrong-URL start: never finalize/publish/delete current,
            // and never touch the authoritative intent.
            return
        }
        guard phase == .starting else { return }
        // Originating-take UI liveness: immutable take vs current epoch/URL,
        // take ticket vs live gate, live foreground, suspension, disposal.
        // A superseded take's OWN cleanup still runs via the matching
        // didFinish (never skipped here).
        let uiLive = take.acceptsUI(currentEpoch: epoch, currentURL: pendingURL)
            && take.acceptsTicket(currentGeneration: eventGate.currentGeneration())
            && eventGate.isForegroundActive()
            && !sessionSuspended && !eventGate.isDisposed()
        // The authoritative intent executes the parked stop exactly once or
        // marks genuine recording; duplicates are ignored.
        switch takeIntent.nativeStarted(uiLive: uiLive) {
        case .markRecording:
            setPhase(.recording, errorKey: nil, ticket: take.originatingTicket)
        case .stopOnce:
            // Native started but intent already parked or UI not live: move
            // to finalizing and stop exactly ONCE now; UI stays hidden and
            // suspend is preserved so finish stops the session afterwards.
            setPhase(.finalizing, errorKey: nil, ticket: take.originatingTicket)
            movieOutput?.stopRecording()
        case .ignore:
            return
        }
    }

    private func handleFinishedRecording(to outputFileURL: URL, error: Error?) {
        // Delegate work stays on the serial queue (AVFoundation may call off
        // main; we re-enter our queue to serialize with stop/cancel/dispose).
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.finishRecordingOnQueue(outputFileURL: outputFileURL, error: error)
        }
    }

    private func finishRecordingOnQueue(outputFileURL: URL, error: Error?) {
        // Foreign/wrong-URL callback must not finalize/publish/delete the
        // current recording. Only OUR OWN pending context is touched. Uses the
        // ACTUAL take policy (immutable epoch+URL), never a tautology.
        guard let expectedURL = pendingURL, let lease = pendingLease,
              let take = pendingTake, outputFileURL == expectedURL,
              outputFileURL == take.fileURL else {
            // Foreign callback: ignore for UI AND filesystem.
            return
        }
        // UI acceptance: immutable take vs current + originating ticket vs
        // live gate + foreground + suspension. Stale/backgrounded/hidden/
        // disposed UI is rejected, but OWN lease finalization below still runs
        // (never skipped); URL cleanup is separate from UI (pending cleared
        // even when UI rejected).
        let acceptedForUI = take.acceptsUI(currentEpoch: epoch, currentURL: pendingURL)
            && take.acceptsTicket(currentGeneration: eventGate.currentGeneration())
            && eventGate.isForegroundActive()
            && !sessionSuspended && !eventGate.isDisposed()
        let success = JumpVideoCapturePolicy.isRecordingSuccess(error: error)
        // This delegate is the matching finish for the take (whether or not
        // didStart fired: start failure surfaces as didFinish error without
        // start). The authoritative intent moves to finished so a late start
        // after this point cannot reopen UI (phase leaves starting/finalizing).
        // Transient termination below is consumed exactly once at the tail.
        if success {
            // Verify OUR OWN output is a regular nonempty file before exposing
            // any recorded candidate. No gallery/cloud/audio side effects.
            if Self.isRegularNonemptyFile(at: outputFileURL) {
                lease.markWriterFinalized()
                // Never expose a newly recorded candidate while
                // backgrounded/hidden/disposed; owned cleanup still occurs.
                if acceptedForUI {
                    recordedLease = lease
                    pendingLease = nil
                    pendingURL = nil
                    pendingTake = nil
                    retainedSelfDuringRecording = nil
                    if leaseAcquiredButDiscarded(lease) {
                        setPhase(.ready, errorKey: nil)
                        recordedLease = nil
                    } else {
                        setPhase(.recorded, errorKey: nil, ticket: take.originatingTicket)
                    }
                } else {
                    // Stale/hidden success: finalize OWN lease, clear
                    // pending/retention, transition OUT of starting/
                    // finalizing/recording to idle (never stuck, never publish
                    // stale UI). Unpublished file is disposed (own dir only).
                    recordedLease = nil
                    pendingLease = nil
                    pendingURL = nil
                    pendingTake = nil
                    retainedSelfDuringRecording = nil
                    if !leaseAcquiredButDiscarded(lease) {
                        lease.dispose()
                    }
                    if phase == .starting || phase == .finalizing || phase == .recording {
                        setPhase(.idle, errorKey: nil)
                    }
                }
            } else {
                lease.markWriterFinalized()
                lease.dispose()
                pendingLease = nil
                pendingURL = nil
                pendingTake = nil
                recordedLease = nil
                retainedSelfDuringRecording = nil
                // Stale empty file still exits starting/finalizing (never
                // stuck); internal fail-closed for explicit retry.
                setPhase(.failed, errorKey: JumpVideoCaptureStrings.recordingFailed)
            }
        } else {
            let limitReached = (error as NSError?)?.code == AVError.diskFull.rawValue
                || outputFileURLExceededLimits()
            lease.markWriterFinalized()
            lease.dispose()
            pendingLease = nil
            pendingURL = nil
            pendingTake = nil
            recordedLease = nil
            retainedSelfDuringRecording = nil
            // Stale failure still exits starting/finalizing (never stuck).
            if limitReached {
                setPhase(.failed, errorKey: JumpVideoCaptureStrings.limitReached)
            } else {
                setPhase(.failed, errorKey: JumpVideoCaptureStrings.recordingFailed)
            }
        }
        // Parked suspend/dispose intents execute ONLY after real finish (never
        // before). Consumed exactly once by the authoritative intent: suspend
        // stops running for hidden/background/interruption; dispose does FULL
        // teardown (graph+observers+idle) after finalization. A duplicate
        // finish emits none. Strong retention already kept the engine alive.
        switch takeIntent.nativeFinished() {
        case .fullTeardown:
            sessionSuspended = true
            if session.isRunning { session.stopRunning() }
            tearDownSessionOnQueue()
            removeObservers()
            if phase != .idle {
                setPhase(.idle, errorKey: nil)
            }
        case .stopSession:
            sessionSuspended = true
            if session.isRunning { session.stopRunning() }
        case .none:
            break
        }
    }

    private func leaseAcquiredButDiscarded(_ lease: JumpVideoCaptureLease) -> Bool {
        // A discard/dispose raced finalization: the lease exposes no borrower
        // once disposed, and our sweep runs when borrowers drain. Detect by
        // attempting a borrow: nil means already discarded/disposed.
        return lease.acquireBorrower() == nil
    }

    private func outputFileURLExceededLimits() -> Bool {
        // Best-effort limit attribution: if the pending file reached either
        // bound, surface the limit key instead of the generic failure key.
        guard let url = pendingURL ?? recordedLease?.fileURL else { return false }
        guard let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber else {
            return false
        }
        return size.int64Value >= JumpVideoCaptureLimits.maximumFileSize
    }

    static func isRegularNonemptyFile(at url: URL) -> Bool {
        guard url.isFileURL else { return false }
        guard JumpVideoCapturePaths.isOwnedCaptureURL(url) else { return false }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return false }
        guard attributes[.type] as? FileAttributeType == .typeRegular else { return false }
        guard let size = (attributes[.size] as? NSNumber)?.uint64Value, size > 0 else { return false }
        return true
    }

    deinit {
        // Authoritative cleanup is dispose() on the serial queue. deinit only
        // runs when no writer is active (self-retention released in the
        // delegate), so removing observers here cannot strand a recording.
        // Never manufacture finalization or delete on timeout.
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
    }
}

// AVCaptureFileOutputRecordingDelegate conformance is deliberately in an
// extension (not an actor-isolated context) to avoid deinit/actor traps. The
// delegate bodies immediately re-enter the serial queue.
extension JumpVideoCaptureEngine: AVCaptureFileOutputRecordingDelegate {
    // Official exact declaration (iOS/iPadOS 4.0 floor, see
    // apple-flow-camera-foundation-didstart-api.json): informs the delegate
    // when the output has started writing to a file. Handled on the serial
    // queue; matched to the current owned take URL AND context. Marks ACTUAL
    // recording only upon real native start (never permission grant).
    func fileOutput(
        _ output: AVCaptureFileOutput,
        didStartRecordingTo fileURL: URL,
        from connections: [AVCaptureConnection]
    ) {
        handleStartedRecording(to: fileURL)
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        handleFinishedRecording(to: outputFileURL, error: error)
    }
}

#endif
