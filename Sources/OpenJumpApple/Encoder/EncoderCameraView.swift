#if os(iOS)
import AVFoundation
import OpenJumpCore
import SwiftUI
import UIKit

/// Full-bleed sports camera HUD for recording a lift directly into the Encoder flow,
/// visually aligned with `JumpCameraViews`. Includes floating controls, horizon level,
/// and optional self-timer countdown before auto-importing the finalized clip.
@MainActor
struct EncoderCameraView: View {
    @ObservedObject var flow: EncoderFlowModel
    @ObservedObject var camera: JumpVideoCaptureFacade
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    @State private var importingRecording = false
    @State private var autoImportAttempted = false
    @State private var importError: String?
    @State private var timerSeconds: Int = 0
    @State private var countdownRemaining: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var importTask: Task<Void, Never>?

    private var language: AppLanguage { flow.language }
    private var locale: Locale { flow.locale }
    private var isPounds: Bool { flow.state.preferences.units.mass == .pounds }

    private var exerciseLoadLabel: String {
        let factor = isPounds ? 2.20462262 : 1.0
        let unit = isPounds ? "lb" : "kg"
        let load = EncoderParse.format(flow.displayLoadKg() * factor, locale: locale, decimals: 1)
        return "\(encoderExerciseName(flow.exercise, language: language)) · \(load) \(unit)"
    }

    var body: some View {
        let controls = JumpWorkflowPresentation.cameraControls(for: camera.phase)
        ZStack {
            Color.black.ignoresSafeArea()
            if camera.phase == .recorded || importingRecording {
                recordedOverlay
            } else if controls.showsRetry {
                VStack(spacing: 16) {
                    Image(systemName: "video.slash").font(.largeTitle)
                    Text(AppText.string(camera.errorKey ?? camera.statusKey, language: language))
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("encoder.camera.status")
                    if camera.phase == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                        Link(AppText.string("tab.settings", language: language), destination: url)
                            .buttonStyle(.bordered)
                    } else if camera.phase == .failed {
                        Button(AppText.string("common.retry", language: language)) {
                            camera.requestPermissionAndPrepare(isActive: scenePhase == .active)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("encoder.camera.retry")
                    }
                }
                .foregroundStyle(.white)
                .padding(24)
            } else if controls.showsLivePreview, let session = camera.previewSessionForFutureHost {
                CameraPreviewHost(session: session, onOrientationChange: { camera.updateVideoOrientation($0) })
                    .ignoresSafeArea()
                if camera.phase == .ready || camera.phase == .recording {
                    JumpCameraHorizonOverlay(
                        language: language,
                        locale: locale
                    )
                }
            } else if camera.phase == .idle || camera.phase == .preparing || camera.phase == .requestingPermission {
                ProgressView(AppText.string("jumps.camera.preparing", language: language))
                    .tint(.white)
                    .foregroundStyle(.white)
            }

            if let remaining = countdownRemaining, camera.phase == .ready {
                countdownOverlay(remaining: remaining)
            }

            VStack {
                topBar(stopping: controls.showsStop)
                Spacer()
                if !controls.showsRetry && camera.phase != .recorded && !importingRecording {
                    shutterControls(
                        stopping: controls.showsStop,
                        canStart: camera.canStartRecording,
                        canStop: controls.stopEnabled
                    )
                }
            }
            .padding(.horizontal, OpenJumpSpacing.md)
            .padding(.top, OpenJumpSpacing.sm)
            .padding(.bottom, OpenJumpSpacing.lg)
        }
        .statusBarHidden()
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            camera.viewAppeared()
            let fps = flow.state.preferences.encoderCameraFps
            camera.setPreferredCapture(fps: fps, resolution: .auto)
            if camera.phase == .idle {
                camera.requestPermissionAndPrepare(isActive: scenePhase == .active)
            } else if camera.phase == .recorded {
                beginAutomaticImport()
            }
        }
        .onDisappear {
            cancelCountdown()
            importTask?.cancel()
            importTask = nil
            camera.viewDisappeared()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
            camera.viewAppeared()
            camera.requestPermissionAndPrepare(isActive: true)
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                cancelCountdown()
            }
        }
        .onChange(of: camera.phase) { phase in
            if phase != .ready {
                cancelCountdown()
            }
            if phase == .recorded {
                beginAutomaticImport()
            } else {
                autoImportAttempted = false
                importError = nil
                if phase == .idle, scenePhase == .active,
                   AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
                    camera.requestPermissionAndPrepare(isActive: true)
                }
            }
        }
    }

    private func topBar(stopping: Bool) -> some View {
        HStack(spacing: OpenJumpSpacing.sm) {
            Button {
                cancelCountdown()
                camera.cancel()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .background(.black.opacity(0.62), in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
            }
            .disabled(stopping || importingRecording)
            .accessibilityLabel(AppText.string("common.cancel", language: language))

            Text(verbatim: exerciseLoadLabel)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .truncationMode(.tail)
                .padding(.horizontal, OpenJumpSpacing.md)
                .frame(minHeight: 40)
                .background(.black.opacity(0.62), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))

            Spacer(minLength: 4)

            if camera.phase == .ready {
                timerMenu
            }

            if let fps = camera.activeFps {
                Text(verbatim: "\(fps) fps")
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 40)
                    .background(.black.opacity(0.62), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
                    .layoutPriority(2)
            }
        }
    }

    private var timerMenu: some View {
        Menu {
            Picker(AppText.string("jumps.camera.timer", language: language), selection: $timerSeconds) {
                Text(AppText.string("jumps.camera.timerOff", language: language)).tag(0)
                ForEach([3, 5, 10], id: \.self) { seconds in
                    Text(String(format: AppText.string("jumps.camera.timerSeconds", language: language), seconds))
                        .tag(seconds)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "timer")
                    .font(.callout.weight(.semibold))
                if timerSeconds > 0 {
                    Text(verbatim: "\(timerSeconds)s")
                        .font(.caption.bold().monospacedDigit())
                }
            }
            .foregroundStyle(timerSeconds > 0 ? theme.onPrimary : .white)
            .padding(.horizontal, timerSeconds > 0 ? 12 : 0)
            .frame(minWidth: 44, minHeight: 44)
            .background(
                timerSeconds > 0 ? theme.primary : Color.black.opacity(0.62),
                in: Capsule()
            )
            .overlay(Capsule().stroke(.white.opacity(timerSeconds > 0 ? 0.0 : 0.18), lineWidth: 1))
        }
        .accessibilityLabel(AppText.string("jumps.camera.timer", language: language))
    }

    private func countdownOverlay(remaining: Int) -> some View {
        VStack(spacing: 12) {
            Text(verbatim: "\(remaining)")
                .font(.system(size: 76, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 8, y: 2)
                .accessibilityLabel(String(
                    format: AppText.string("jumps.camera.countdown", language: language),
                    remaining
                ))
            Button {
                cancelCountdown()
            } label: {
                Text(AppText.string("jumps.camera.countdownCancel", language: language))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(.white.opacity(0.18), in: Capsule())
            }
        }
        .padding(24)
        .background(.black.opacity(0.50), in: RoundedRectangle(cornerRadius: 24))
    }

    private var recordedOverlay: some View {
        VStack(spacing: 14) {
            if let importError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.largeTitle)
                Text(verbatim: importError)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("encoder.camera.autoImport.error")
                HStack(spacing: OpenJumpSpacing.md) {
                    Button(AppText.string("common.retry", language: language)) {
                        retryAutomaticImport()
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("encoder.camera.autoImport.retry")
                    Button(AppText.string("common.cancel", language: language)) {
                        camera.cancel()
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                ProgressView().tint(.white)
                Text(AppText.string("jumps.import.busy", language: language))
                    .font(.subheadline)
                    .foregroundStyle(.white)
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .accessibilityIdentifier("encoder.camera.autoImport")
    }

    private func shutterControls(stopping: Bool, canStart: Bool, canStop: Bool) -> some View {
        VStack(spacing: OpenJumpSpacing.sm) {
            if let key = camera.errorKey {
                Text(AppText.string(key, language: language))
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.65), in: Capsule())
            }
            Button {
                if stopping {
                    cancelCountdown()
                    camera.stopRecording()
                } else if countdownRemaining != nil {
                    cancelCountdown()
                } else if timerSeconds > 0 {
                    startCountdown(seconds: timerSeconds)
                } else {
                    camera.startRecording()
                }
            } label: {
                ZStack {
                    Circle()
                        .stroke(.white, lineWidth: 4)
                        .frame(width: 76, height: 76)
                    if stopping {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.red)
                            .frame(width: 30, height: 30)
                    } else if countdownRemaining != nil {
                        Image(systemName: "xmark")
                            .font(.title2.bold())
                            .foregroundStyle(.white)
                    } else {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 60, height: 60)
                    }
                }
            }
            .disabled(stopping ? !canStop : (countdownRemaining == nil && !canStart))
            .accessibilityIdentifier("encoder.camera.shutter")
        }
    }

    private func startCountdown(seconds: Int) {
        cancelCountdown()
        countdownRemaining = seconds
        countdownTask = Task {
            var remaining = seconds
            while remaining > 0 {
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
                remaining -= 1
                if remaining > 0 {
                    await MainActor.run { countdownRemaining = remaining }
                }
            }
            await MainActor.run {
                countdownRemaining = nil
                countdownTask = nil
                guard camera.phase == .ready, camera.canStartRecording else { return }
                camera.startRecording()
            }
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdownRemaining = nil
    }

    private func beginAutomaticImport() {
        guard camera.phase == .recorded, !autoImportAttempted, !importingRecording else { return }
        autoImportAttempted = true
        importError = nil
        guard let borrower = camera.borrowRecorded(), borrower.fileURL != nil else {
            importError = AppText.string("encoder.errorGeneric", language: language)
            return
        }
        importingRecording = true
        importTask?.cancel()
        importTask = Task {
            do {
                let imported = try await JumpVideoImporter.importCapturedFile(borrower)
                guard !Task.isCancelled else {
                    imported.dispose()
                    await MainActor.run {
                        importingRecording = false
                        importTask = nil
                    }
                    return
                }
                await flow.adoptVideo(imported, source: "CAMERA")
                await MainActor.run {
                    importingRecording = false
                    importTask = nil
                }
            } catch is CancellationError {
                await MainActor.run {
                    importingRecording = false
                    importTask = nil
                }
            } catch {
                await MainActor.run {
                    importingRecording = false
                    importTask = nil
                    importError = AppText.string("encoder.errorGeneric", language: language)
                }
            }
        }
    }

    private func retryAutomaticImport() {
        guard camera.phase == .recorded, !importingRecording else { return }
        autoImportAttempted = false
        importError = nil
        beginAutomaticImport()
    }
}
#endif
