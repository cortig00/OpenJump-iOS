#if os(iOS)
import AVFoundation
import AVKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import OpenJumpCore

extension JumpHomeView {
    var cameraScreen: some View {
        let controls = JumpWorkflowPresentation.cameraControls(for: camera.phase)
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    cancelCameraCountdown()
                    teardownReviewPlayback()
                    camera.cancel()
                    flowPath = []
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.bold()).frame(width: 44, height: 44)
                        .background(.white.opacity(0.14), in: Circle())
                }
                .disabled(controls.showsStop || stagingActive)
                .accessibilityLabel(AppText.string("common.cancel", language: language))
                .accessibilityIdentifier("jumps.camera.cancel")
                Spacer(minLength: 8)
                if camera.phase == .ready {
                    cameraOptions
                } else if let fps = camera.activeFps {
                    Text(verbatim: "\(fps) fps")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .background(.white.opacity(0.14), in: Capsule())
                        .layoutPriority(2)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)

            ZStack {
                Color.black
                if cameraLifetimeVisible && controls.showsLivePreview {
                    CameraPreviewHost(session: camera.previewSessionForFutureHost, onOrientationChange: { camera.updateVideoOrientation($0) })
                        .accessibilityLabel(AppText.string(camera.statusKey, language: language))
                        .accessibilityIdentifier("jumps.camera.preview")
                    if camera.phase == .ready || camera.phase == .recording {
                        JumpCameraHorizonOverlay(
                            language: language,
                            locale: state.preferences.effectiveLocale
                        )
                    }
                }
                VStack {
                    cameraProtocolPill
                    Spacer()
                }
                .padding(.top, 10)
                .padding(.horizontal, 16)
                .allowsHitTesting(false)
                if let remaining = stageUI.cameraCountdownRemaining, camera.phase == .ready {
                    VStack(spacing: 12) {
                        Text(verbatim: "\(remaining)")
                            .font(.system(size: 76, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.6), radius: 8, y: 2)
                            .accessibilityLabel(String(
                                format: AppText.string("jumps.camera.countdown", language: language),
                                remaining
                            ))
                            .accessibilityIdentifier("jumps.camera.countdown")
                        Button {
                            cancelCameraCountdown()
                        } label: {
                            Text(AppText.string("jumps.camera.countdownCancel", language: language))
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(.white.opacity(0.18), in: Capsule())
                        }
                        .accessibilityIdentifier("jumps.camera.countdownCancel")
                    }
                    .padding(22)
                    .background(.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 24))
                }
                if camera.phase == .recorded && !controls.showsRetry {
                    VStack(spacing: 12) {
                        if stagingActive || workflow.showDiscardConfirmation {
                            ProgressView().tint(.white)
                            Text(AppText.string(stagingActive ? "jumps.import.busy" : "jumps.video.loading", language: language))
                                .font(.subheadline)
                                .foregroundStyle(.white)
                        }
                    }
                    .accessibilityIdentifier("jumps.camera.autoUse")
                }
                if controls.showsRetry {
                    VStack(spacing: 16) {
                        Image(systemName: "video.slash").font(.largeTitle)
                        Text(AppText.string(camera.errorKey ?? camera.statusKey, language: language))
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("jumps.camera.status")
                        if camera.phase == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                            Link(AppText.string("tab.settings", language: language), destination: url)
                                .buttonStyle(.bordered)
                        } else if camera.phase == .failed {
                            Button(AppText.string("common.retry", language: language)) {
                                camera.requestPermissionAndPrepare(isActive: cameraEligible)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("jumps.camera.retry")
                        }
                    }
                    .padding(24)
                } else if camera.phase == .idle || camera.phase == .preparing || camera.phase == .requestingPermission {
                    ProgressView(AppText.string("jumps.camera.preparing", language: language)).tint(.white)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            if !controls.showsRetry {
                VStack(spacing: 10) {
                    if stagingActive {
                        ProgressView(AppText.string(workflow.isImporting ? "jumps.import.busy" : "jumps.video.loading", language: language))
                            .tint(.white)
                        Button(AppText.string("common.cancel", language: language)) {
                            workflow.cancelCapturedImport()
                            camera.discardRecorded()
                        }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("jumps.camera.stagingCancel")
                    } else if camera.phase == .recorded {
                        if let key = workflow.errorKey ?? camera.errorKey {
                            Text(AppText.string(key, language: language))
                                .font(.footnote)
                                .multilineTextAlignment(.center)
                                .accessibilityIdentifier("jumps.camera.autoUseError")
                            HStack(spacing: 12) {
                                Button(AppText.string("common.retry", language: language)) {
                                    autoUseCameraAttempted = false
                                    autoUseCapturedRecording()
                                }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("jumps.camera.autoUseRetry")
                                Button(AppText.string("common.cancel", language: language)) {
                                    camera.cancel()
                                    flowPath = []
                                }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("jumps.camera.autoUseCancel")
                            }
                        } else if !workflow.showDiscardConfirmation {
                            HStack(spacing: 12) {
                                Button(AppText.string("common.retry", language: language)) {
                                    autoUseCameraAttempted = false
                                    autoUseCapturedRecording()
                                }
                                .buttonStyle(.bordered)
                                Button(AppText.string("common.cancel", language: language)) {
                                    camera.discardRecorded()
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    } else if camera.phase == .ready || controls.showsStop {
                        if let key = camera.errorKey ?? (controls.showsStop ? camera.statusKey : nil) {
                            Text(AppText.string(key, language: language)).font(.footnote)
                                .accessibilityIdentifier("jumps.camera.status")
                        }
                        cameraShutter(stopping: controls.showsStop)
                            .disabled(controls.showsStop ? !controls.stopEnabled : !camera.canStartRecording)
                    }
                }
                .padding(16)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .tint(.white)
        .statusBarHidden()
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            isJumpsVisible = true
            cameraSectionAppeared()
        }
        .onDisappear {
            cancelCameraCountdown()
            cameraSectionDisappeared()
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                cancelCameraCountdown()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // Do not gate on the published phase being idle/denied: after a
            // background interruption the facade can still show the stale
            // .recording/.finalizing phase until the engine foreground resync
            // arrives. Requesting prepare is safe because the engine checks
            // its own authoritative phase and only prepares from idle/denied/
            // failed; it never starts a recording.
            guard cameraEligible,
                  AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
            camera.requestPermissionAndPrepare(isActive: true)
        }
        .onChange(of: cameraLifetimeVisible) { visible in
            if visible {
                cameraSectionAppeared()
            } else {
                cancelCameraCountdown()
                cameraSectionDisappeared()
            }
        }
        .onChange(of: camera.phase) { phase in
            // Any transition away from `.ready` (including `.preparing` after
            // an app switch or `.starting`) cancels a pending timer countdown.
            if phase != .ready {
                cancelCameraCountdown()
            }
            if phase == .recorded {
                autoUseCapturedRecording()
            } else {
                autoUseCameraAttempted = false
                teardownReviewPlayback()
            }
            // If background finalization converged the engine to idle while
            // this camera screen is still visible/active, explicitly prepare
            // the preview again (never auto-record). Without this the view
            // could sit in idle after the foreground resync.
            if phase == .idle, cameraEligible,
               AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
                camera.requestPermissionAndPrepare(isActive: true)
            }
        }
    }

    private var cameraProtocolPill: some View {
        let key = workflow.setup.protocolKey
        var parts = [shortProtocolLabel(for: key)]
        if key == .unilateral {
            let sideKey = workflow.setup.side == "RIGHT" ? "jumps.setup.right" : "jumps.setup.left"
            parts.append(AppText.string(sideKey, language: language))
        } else if key == .dropJump {
            let drop = workflow.setup.dropHeightInput.trimmingCharacters(in: .whitespacesAndNewlines)
            if !drop.isEmpty {
                parts.append("\(drop) \(workflow.dropHeightUnit)")
            }
        }
        return Text(verbatim: parts.joined(separator: " · "))
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.black.opacity(0.55), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 0.75))
            .accessibilityIdentifier("jumps.camera.protocolPill")
    }

    var cameraOptions: some View {
        let displayedFpsSelection: Int = {
            if camera.preferredFps == 0 { return 0 }
            if camera.availableFps.isEmpty || camera.availableFps.contains(camera.preferredFps) {
                return camera.preferredFps
            }
            return camera.activeFps ?? 0
        }()
        return HStack(spacing: 8) {
            Menu {
                Picker(AppText.string("jumps.camera.fps", language: language), selection: Binding(
                    get: { displayedFpsSelection },
                    set: { fps in
                        state.preferences.jumpCameraFps = fps
                        camera.setPreferredCapture(fps: fps, resolution: camera.resolutionPreference)
                    }
                )) {
                    Text(AppText.string("jumps.camera.fpsAuto", language: language)).tag(0)
                    ForEach(camera.availableFps, id: \.self) { fps in Text(verbatim: "\(fps) fps").tag(fps) }
                    if camera.availableFps.isEmpty && camera.preferredFps != 0 {
                        Text(verbatim: "\(camera.preferredFps) fps").tag(camera.preferredFps)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(verbatim: camera.activeFps.map { "\($0) fps" } ?? AppText.string("settings.autoFps", language: language))
                        .lineLimit(1)
                        .monospacedDigit()
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                }
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(.white.opacity(0.14), in: Capsule())
            }
            .layoutPriority(2)
            .accessibilityLabel(AppText.string("jumps.camera.fps", language: language))
            .accessibilityValue(displayedFpsSelection == 0
                ? AppText.string("jumps.camera.fpsAuto", language: language)
                : "\(displayedFpsSelection) fps")
            .accessibilityIdentifier("jumps.camera.fpsPicker")
            Menu {
                // Use a Picker (like the FPS menu) rather than Button actions:
                // on iPhone XR / iOS 16.0.2 physical QA, activating the Menu
                // Button rows closed the menu without updating @State, so the
                // timer could not be enabled at all. Picker selection was
                // verified working in the adjacent FPS menu.
                Picker(AppText.string("jumps.camera.timer", language: language), selection: $stageUI.cameraTimerSeconds) {
                    ForEach([0, 3, 5, 10], id: \.self) { seconds in
                        Text(verbatim: cameraTimerLabel(seconds)).tag(seconds)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                    Text(cameraTimerLabel(stageUI.cameraTimerSeconds))
                        .lineLimit(1)
                        .monospacedDigit()
                }
                .font(.caption.weight(.semibold))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .background(.white.opacity(0.14), in: Capsule())
            }
            .layoutPriority(2)
            .accessibilityLabel(AppText.string("jumps.camera.timer", language: language))
            .accessibilityValue(cameraTimerLabel(stageUI.cameraTimerSeconds))
            .accessibilityIdentifier("jumps.camera.timerPicker")
            Button { camera.setAfAeLocked(!camera.afAeLocked) } label: {
                Image(systemName: camera.afAeLocked ? "lock.fill" : "lock.open")
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .accessibilityIdentifier("jumps.camera.afAeLock")
            .accessibilityLabel(AppText.string(camera.afAeLocked ? "jumps.camera.afAeLocked" : "jumps.camera.afAeLock", language: language))
            .accessibilityAddTraits(camera.afAeLocked ? [.isSelected] : [])
        }
        // Timer/countdown owns the capture state while active: FPS, resolution,
        // timer and AF/AE controls cannot reconfigure the session mid-countdown.
        .disabled(stageUI.cameraCountdownRemaining != nil)
    }

    func cameraTimerLabel(_ seconds: Int) -> String {
        guard seconds > 0 else {
            return AppText.string("jumps.camera.timerOff", language: language)
        }
        return String(format: AppText.string("jumps.camera.timerSeconds", language: language), seconds)
    }

    /// Starts the selected 3/5/10 s countdown; records only if the camera is
    /// still ready/eligible when the countdown finishes. Cancelling restores
    /// the ready state without starting capture.
    func startCameraCountdown() {
        cancelCameraCountdown()
        let seconds = stageUI.cameraTimerSeconds
        guard seconds > 0, camera.phase == .ready, camera.canStartRecording else { return }
        stageUI.cameraCountdownRemaining = seconds
        cameraCountdownTask = Task { @MainActor in
            for remaining in stride(from: seconds, through: 1, by: -1) {
                if Task.isCancelled { return }
                stageUI.cameraCountdownRemaining = remaining
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                UIAccessibility.post(
                    notification: .announcement,
                    argument: String(
                        format: AppText.string("jumps.camera.countdown", language: language),
                        remaining
                    )
                )
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if Task.isCancelled { return }
            stageUI.cameraCountdownRemaining = nil
            cameraCountdownTask = nil
            if camera.phase == .ready, camera.canStartRecording, cameraEligible {
                camera.startRecording()
            }
        }
    }

    func cancelCameraCountdown() {
        cameraCountdownTask?.cancel()
        cameraCountdownTask = nil
        stageUI.cameraCountdownRemaining = nil
    }

    func cameraShutter(stopping: Bool) -> some View {
        Button {
            if stopping {
                camera.stopRecording()
            } else if cameraEligible && camera.canStartRecording {
                if stageUI.cameraCountdownRemaining != nil {
                    cancelCameraCountdown()
                } else if stageUI.cameraTimerSeconds > 0 {
                    startCameraCountdown()
                } else {
                    camera.startRecording()
                }
            }
        } label: {
            ZStack {
                Circle().strokeBorder(.white, lineWidth: 4).frame(width: 74, height: 74)
                RoundedRectangle(cornerRadius: stopping ? 6 : 32)
                    .fill(.red).frame(width: stopping ? 30 : 60, height: stopping ? 30 : 60)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(stopping ? "jumps.camera.stop" : "jumps.camera.record")
        .accessibilityLabel(AppText.string(stopping ? JumpCameraControls.stopKey : JumpCameraControls.recordKey, language: language))
    }

    /// Staging activity that may hold a camera Use (copy + SAME-analyzer
    /// inspect). Files/Photos imports also set these flags; the
    /// staging-cancel control only calls the camera-scoped
    /// `cancelCapturedImport`, which no-ops when no captured staging exists,
    /// so it can never disturb another import.
    var stagingActive: Bool {
        workflow.isImporting || workflow.isIndexing
    }

    var cameraEligible: Bool {
        JumpWorkflowPresentation.isCameraEligible(isVisible: isJumpsVisible,
            isActiveScene: UIApplication.shared.applicationState == .active, visibleRoute: visibleRoute)
    }

    var cameraLifetimeVisible: Bool {
        JumpWorkflowPresentation.isCameraLifetimeVisible(isVisible: isJumpsVisible,
            isForegroundScene: scenePhase != .background, visibleRoute: visibleRoute)
    }

    /// Explicit Use tap: mints a FRESH borrower per action (never the preview
    /// borrower) and hands it to the SAME C2a analyzer entry. Ownership moves
    /// to the C2a staging task, which retains it INSIDE the copy worker until
    /// real worker exit: never `release()` the handed handle here, never
    /// dispose the candidate or the old video. Honors busy + dialog gates.
    func useRecording() {
        guard camera.phase == .recorded, camera.canUseRecorded else { return }
        guard !workflow.isBusy, !workflow.showDiscardConfirmation else { return }
        guard let fresh = camera.borrowRecorded() else { return }
        workflow.requestCapturedFile(borrower: fresh, app: state)
    }

    /// Automatic post-recording transition: once a take is finalized, import
    /// it straight into the analysis stage. No review screen, no Use/Repeat
    /// choice. One-shot so a failed import surfaces Retry/Cancel instead of
    /// looping; a successful import pushes `.analyse` via the manifest observer.
    func autoUseCapturedRecording() {
        guard camera.phase == .recorded, camera.canUseRecorded else { return }
        guard !autoUseCameraAttempted else { return }
        guard !stagingActive, !workflow.isSaving, !workflow.isBusy,
              !workflow.showDiscardConfirmation else { return }
        autoUseCameraAttempted = true
        useRecording()
    }

    /// Repeat: tear the review player down BEFORE releasing the preview
    /// borrower, then ask for a new recording (ready/recorded/failed only,
    /// never finalizing — the engine rejects the rest).
    func repeatRecording() {
        teardownReviewPlayback()
        camera.prepareForNewRecording()
    }

    /// Explicit review play/pause for the finalized candidate. Render-only:
    /// never touches capture, staging, or analysis.
    func toggleReviewPlayback() {
        guard let player = stageUI.reviewPlayer else { return }
        if player.rate == 0 {
            player.play()
            stageUI.isReviewPlaying = true
        } else {
            player.pause()
            stageUI.isReviewPlaying = false
        }
    }

    /// Only reached from an explicit tap on the catalog camera button.
    /// Opening a preview never starts a recording.
    func cameraSectionAppeared() {
        guard cameraLifetimeVisible else { return }
        camera.viewAppeared()
        if camera.phase == .recorded { autoUseCapturedRecording() }
        else if cameraEligible { camera.requestPermissionAndPrepare(isActive: true) }
    }

    /// True background, route exit, tab hide, or structural disappear:
    /// detach the review player BEFORE releasing its borrower, then park the
    /// session. A transient inactive permission alert never reaches here
    /// (lifetime stays foreground). A recording in flight auto-stops and
    /// still finalizes through the delegate; the workflow draft is preserved
    /// and nothing yanks the route.
    func cameraSectionDisappeared() {
        teardownReviewPlayback()
        camera.viewDisappeared()
    }

    /// Attach review playback from a FRESH preview borrower. Always tears
    /// down any previous player first so the old borrower is released only
    /// after its player/item detached.
    func attachReviewPlayback() {
        teardownReviewPlayback()
        guard camera.phase == .recorded else { return }
        guard let preview = camera.borrowRecorded() else { return }
        guard let url = preview.fileURL else { return }
        stageUI.reviewBorrower = preview
        stageUI.reviewPlayer = AVPlayer(url: url)
    }

    /// Detach-then-release ordering: pause, drop the item, drop the player,
    /// and only then release the borrower. Call before every borrower
    /// release, every Repeat/Cancel, and every disappear.
    func teardownReviewPlayback() {
        stageUI.reviewPlayer?.pause()
        stageUI.reviewPlayer?.replaceCurrentItem(with: nil)
        stageUI.reviewPlayer = nil
        stageUI.isReviewPlaying = false
        stageUI.reviewBorrower = nil
    }

    var unilateralSideName: String {
        if workflow.setup.side == "LEFT" {
            return AppText.string("jumps.setup.left", language: language)
        } else if workflow.setup.side == "RIGHT" {
            return AppText.string("jumps.setup.right", language: language)
        } else {
            return workflow.setup.side
        }
    }

}
#endif
