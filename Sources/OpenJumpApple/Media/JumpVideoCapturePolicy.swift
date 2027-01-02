#if os(iOS)
import AVFoundation
import Combine
import CoreMedia
import Foundation
import UIKit
import OpenJumpCore

// C1 camera foundation: video-only capture engine + thin MainActor facade.
// Real implementation (not stubs). No UI preview hosting here (C2); no
// JumpWorkflowState mutation; no import/index; no measurement history writes.
//
// Threading contract:
// - ALL AVCaptureSession verbs (begin/commit/canAdd/add, device lock,
//   startRunning/stopRunning, startRecording/stopRecording) run on ONE private
//   serial queue, never MainActor. MainActor owns observable UI values only.
// - Delegate / notification / permission callbacks enter the serial queue.
//   UI events bridge to MainActor via DispatchQueue.main.async with
//   epoch/active guards. No DispatchQueue.main.sync, no assumeIsolated.
// - Permission uses the closure requestAccess(for:completionHandler:) path.
// - Target floor is iOS 16: no videoRotationAngle, no
//   isVideoFrameDurationLocked, no isInUseByAnotherApplication, no async
//   requestAccess, no 2-arg onChange, no ContentUnavailableView.
// - Video-only: .video authorization, video input + movie file output. No
//   audio input, no microphone key, no Photos/gallery write, no cloud/upload.

// MARK: - Safety bounds (bounds, never measurement inputs)

enum JumpVideoCaptureLimits {
    /// Maximum wall-clock recording length (3 minutes). Safety bound only.
    static let maximumDuration = CMTime(value: 180, timescale: 1)
    /// Maximum file size (1 GiB), below the 2 GiB importer limit.
    static let maximumFileSize: Int64 = 1024 * 1024 * 1024
    static let stagingRootName = "OpenJumpCapture"
    static let captureFileName = "capture.mov"
    /// Upper bound accepted from runtime format discovery (matches indexer).
    static let maximumDimension: CGFloat = 4096
}

// MARK: - Phases and static UI keys

/// Engine/facade phase. `starting` is the native start intent after
/// startRecording(to:) until didStartRecordingTo proves the writer actually
/// began; `recording` is only after real native start; `finalizing` persists
/// from stopRecording() until didFinishRecordingTo proves all pending data
/// was written. stopRecording() returning is NOT finalization.
enum JumpVideoCapturePhase: Equatable {
    case idle
    case requestingPermission
    case preparing
    case ready
    case starting
    case recording
    case finalizing
    case recorded
    case denied
    case unavailable
    case failed
}

/// Static Localizable.strings keys used by the facade. Raw NSError text and
/// file paths are never exposed to UI.
enum JumpVideoCaptureStrings {
    static let permissionDenied = "jumps.camera.permissionDenied"
    static let unavailable = "jumps.camera.unavailable"
    static let configurationFailed = "jumps.camera.configurationFailed"
    static let recordingFailed = "jumps.camera.recordingFailed"
    static let interrupted = "jumps.camera.interrupted"
    static let backgroundStopped = "jumps.camera.backgroundStopped"
    static let finalizing = "jumps.camera.finalizing"
    static let preparing = "jumps.camera.preparing"
    static let ready = "jumps.camera.ready"
    static let recording = "jumps.camera.recording"
    static let review = "jumps.camera.review"
    static let limitReached = "jumps.camera.limitReached"
}

// MARK: - Pure permission + gate policy (used by engine AND unit tests)

/// Internal permission snapshot. Maps 1:1 from AVAuthorizationStatus for
/// .video; no microphone/gallery status is consulted anywhere.
enum JumpVideoCapturePermission: Equatable {
    case authorized
    case denied
    case restricted
    case notDetermined
}

enum JumpVideoCapturePolicy {
    static func permission(for status: AVAuthorizationStatus) -> JumpVideoCapturePermission {
        switch status {
        case .authorized: return .authorized
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .denied
        }
    }

    /// Fail-closed phase for a resolved permission. Late grants are handled
    /// separately by shouldStartCaptureAfterGrant (never auto-start).
    static func phase(for permission: JumpVideoCapturePermission) -> JumpVideoCapturePhase {
        switch permission {
        case .authorized: return .preparing
        case .denied, .restricted: return .denied
        case .notDetermined: return .requestingPermission
        }
    }

    /// Late-grant guard: a permission grant received while the request is no
    /// longer active (cancelled, backgrounded, view invisible, disposed) must
    /// NOT start capture. Used by the engine prepare path (gate BEFORE any
    /// .preparing publish/config/start). Actual recording start follows
    /// session readiness, never the grant itself. No automatic recording ever.
    /// Active idle/retry (idle/denied/failed when active) may proceed;
    /// starting/recording/finalizing/recorded/ready/unavailable never start
    /// from a grant until explicitly discarded/re-prepared.
    static func shouldStartCaptureAfterGrant(
        requestWasActive: Bool,
        isActiveNow: Bool,
        phase: JumpVideoCapturePhase
    ) -> Bool {
        guard requestWasActive && isActiveNow else { return false }
        switch phase {
        case .idle, .requestingPermission, .preparing, .denied, .failed:
            return true
        case .ready, .starting, .recording, .finalizing, .recorded, .unavailable:
            return false
        }
    }

    static func canStartRecording(phase: JumpVideoCapturePhase) -> Bool {
        phase == .ready
    }

    /// Idempotent stop: exactly one stop is honoured from a live take.
    /// `.starting` parks the stop intent until real native start (never lost
    /// as a no-op); `.recording` stops immediately. Second stops while
    /// finalizing, and stops from idle/denied/unavailable/failed/recorded/
    /// preparing/requesting/ready, are rejected (no duplicate stop/finalize).
    /// Used by the engine stop entry (starting parks, recording stops).
    static func canStopRecording(phase: JumpVideoCapturePhase) -> Bool {
        phase == .starting || phase == .recording
    }

    /// Use / repeat / new recording are only valid from a finalized recorded
    /// candidate. Never from finalizing (writer not finalized yet).
    static func canUseRecorded(phase: JumpVideoCapturePhase) -> Bool {
        phase == .recorded
    }

    static func canBeginNewRecording(phase: JumpVideoCapturePhase) -> Bool {
        phase == .ready || phase == .recorded || phase == .failed
    }

    /// Whether a stop arriving during `.starting` must be parked (not lost).
    /// Used by the engine stop/didStart path (park until real native start,
    /// execute exactly once); pure so unit tests and engine agree.
    static func shouldParkStopDuringStarting(phase: JumpVideoCapturePhase) -> Bool {
        phase == .starting
    }

    /// Suspend intent survives cancel during finalizing: a cancel must never
    /// clear an already-parked suspend/dispose. Always false (never clear).
    /// Used by the engine cancel path; pure so tests pin the invariant.
    static func cancelClearsSuspendDuringFinalizing() -> Bool {
        false
    }

    /// View-exit/background recovery decision consumed by the engine
    /// viewDisappeared/background blocks: requesting/preparing/ready/failed/
    /// recorded converge to an eligible idle WITHOUT auto-recording, so an
    /// explicit visible retry is accepted afterwards. Starting/recording/
    /// finalizing take the parked take-intent path instead (never here).
    /// Pure so unit tests and the engine agree.
    static func idleResetPhaseForViewExit(phase: JumpVideoCapturePhase) -> JumpVideoCapturePhase? {
        switch phase {
        case .requestingPermission, .preparing, .ready, .failed, .recorded:
            return .idle
        case .idle, .denied, .unavailable, .starting, .recording, .finalizing:
            return nil
        }
    }

    /// Epoch/UI acceptance for delegate + notification callbacks. Stale
    /// callbacks (superseded epoch, torn-down session, foreign URL) are
    /// rejected for UI purposes. Cleanup of their OWN finalized raw-file
    /// context still runs separately (see engine); foreign directories are
    /// never touched.
    static func acceptsUICallback(
        capturedEpoch: UInt64,
        currentEpoch: UInt64,
        capturedURL: URL,
        currentURL: URL?
    ) -> Bool {
        guard capturedEpoch == currentEpoch else { return false }
        guard let currentURL else { return false }
        return capturedURL == currentURL
    }

    /// Success classifier used by the real engine delegate:
    /// error == nil OR NSError.userInfo[AVErrorRecordingSuccessfullyFinishedKey]
    /// as? Bool == true. Every other error fails closed.
    static func isRecordingSuccess(error: Error?) -> Bool {
        guard let error else { return true }
        let nsError = error as NSError
        return nsError.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
    }

    static func statusKey(for phase: JumpVideoCapturePhase) -> String {
        switch phase {
        case .idle: return JumpVideoCaptureStrings.ready
        case .requestingPermission, .preparing: return JumpVideoCaptureStrings.preparing
        case .ready: return JumpVideoCaptureStrings.ready
        case .starting, .recording: return JumpVideoCaptureStrings.recording
        case .finalizing: return JumpVideoCaptureStrings.finalizing
        case .recorded: return JumpVideoCaptureStrings.review
        case .denied: return JumpVideoCaptureStrings.permissionDenied
        case .unavailable: return JumpVideoCaptureStrings.unavailable
        case .failed: return JumpVideoCaptureStrings.recordingFailed
        }
    }
}

/// Authoritative readiness consumed by the engine start/reprepare path:
/// `.ready` must imply a live graph + running session + not suspended + a
/// live originating ticket + foreground visibility. Built by the engine from
/// live session state on its serial queue; pure so unit tests pin the exact
/// predicate the engine enforces (never a bare phase check).
struct JumpVideoCaptureReadiness: Equatable, Sendable {
    var graphPresent: Bool
    var sessionRunning: Bool
    var suspended: Bool
    var ticketLive: Bool
    var activeNow: Bool
    var isReady: Bool {
        graphPresent && sessionRunning && !suspended && ticketLive && activeNow
    }
}

#endif
