#if os(iOS)
import AVFoundation
import SwiftUI
import UIKit
import OpenJumpCore

struct VideoImportOverlay: View {
    let title: String
    var progress: Double? = nil
    let language: AppLanguage
    var accessibilityIdentifier: String? = nil
    var onCancel: (() -> Void)? = nil
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
            VStack(spacing: OpenJumpSpacing.sm) {
                if let progress, progress > 0.01 && progress < 0.99 {
                    ProgressView(value: progress)
                        .tint(theme.primary)
                        .frame(width: 196)
                    Text(verbatim: "\(title) · \(Int((progress * 100).rounded()))%")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(theme.onSurface)
                } else {
                    ProgressView()
                        .tint(theme.primary)
                    Text(verbatim: title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.onSurface)
                }
                if let onCancel {
                    Button(AppText.string("common.cancel", language: language), role: .cancel, action: onCancel)
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 100, minHeight: 40)
                        .accessibilityIdentifier("videoImport.cancel")
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(minWidth: 220)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(theme.outlineVariant.opacity(0.35), lineWidth: 1)
            )
            .accessibilityIdentifier(accessibilityIdentifier ?? "videoImport.progress")
        }
    }
}

/// Reusable full-screen camera recorder reusing `JumpVideoCaptureFacade` +
/// `CameraPreviewHost` + `NativePlayerLayer` (same pattern as `EncoderCameraView`).
@MainActor
struct VideoCameraRecorderSheet: View {
    let title: String
    let preferredFps: Int
    let language: AppLanguage
    let onCapture: @MainActor (ImportedJumpVideo) async -> Void

    @StateObject private var camera = JumpVideoCaptureFacade()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openJumpTheme) private var theme

    @State private var autoImportAttempted = false
    @State private var importingRecording = false
    @State private var importError: String?
    @State private var importTask: Task<Void, Never>?

    var body: some View {
        let controls = JumpWorkflowPresentation.cameraControls(for: camera.phase)
        ZStack {
            Color.black.ignoresSafeArea()
            if controls.showsLivePreview {
                CameraPreviewHost(session: camera.previewSessionForFutureHost, onOrientationChange: { camera.updateVideoOrientation($0) })
                    .ignoresSafeArea()
            } else if controls.showsRetry {
                VStack(spacing: 16) {
                    Image(systemName: "video.slash").font(.largeTitle)
                    Text(AppText.string(camera.errorKey ?? camera.statusKey, language: language))
                        .multilineTextAlignment(.center)
                    if camera.phase == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                        Link(AppText.string("tab.settings", language: language), destination: url)
                            .buttonStyle(.bordered)
                    } else if camera.phase == .failed {
                        Button(AppText.string("common.retry", language: language)) {
                            camera.requestPermissionAndPrepare(isActive: scenePhase == .active)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .foregroundStyle(.white)
                .padding(24)
            } else if camera.phase == .recorded || importingRecording {
                VStack(spacing: 14) {
                    if let importError {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.largeTitle)
                        Text(verbatim: importError)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("camera.autoImport.error")
                        HStack(spacing: 12) {
                            Button(AppText.string("common.retry", language: language)) {
                                retryAutomaticImport()
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("camera.autoImport.retry")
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
            } else if camera.phase == .idle || camera.phase == .preparing || camera.phase == .requestingPermission {
                ProgressView(AppText.string("jumps.camera.preparing", language: language))
                    .tint(.white)
                    .foregroundStyle(.white)
            }

            VStack {
                HStack(spacing: 12) {
                    Button {
                        camera.cancel()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.bold())
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.black.opacity(0.55), in: Circle())
                    }
                    .disabled(controls.showsStop || importingRecording)
                    .accessibilityLabel(AppText.string("common.cancel", language: language))

                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.55), in: Capsule())

                    Spacer()

                    if let fps = camera.activeFps {
                        Text(verbatim: "\(fps) fps")
                            .font(.caption.bold().monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.55), in: Capsule())
                    }
                }
                .padding(.horizontal, OpenJumpSpacing.lg)
                .padding(.top, OpenJumpSpacing.sm)

                Spacer()

                if !controls.showsRetry && camera.phase != .recorded && !importingRecording {
                    shutterControls(
                        stopping: controls.showsStop,
                        canStart: camera.canStartRecording,
                        canStop: controls.stopEnabled
                    )
                }
            }
            .padding(.bottom, OpenJumpSpacing.lg)
        }
        .statusBarHidden()
        .onAppear {
            camera.viewAppeared()
            camera.setPreferredCapture(fps: preferredFps, resolution: .auto)
            if camera.phase == .idle {
                camera.requestPermissionAndPrepare(isActive: scenePhase == .active)
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                camera.viewDisappeared()
            } else if phase == .active {
                camera.viewAppeared()
                camera.requestPermissionAndPrepare(isActive: true)
            }
        }
        .onDisappear {
            importTask?.cancel()
            importTask = nil
            camera.viewDisappeared()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
            camera.viewAppeared()
            camera.requestPermissionAndPrepare(isActive: true)
        }
        .onChange(of: camera.phase) { phase in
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
                    camera.stopRecording()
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
                    } else {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 60, height: 60)
                    }
                }
            }
            .disabled(stopping ? !canStop : !canStart)
            .accessibilityLabel(AppText.string(stopping ? "jumps.camera.stop" : "jumps.camera.record", language: language))
        }
    }

    /// Recording a clip now goes straight to analysis: once the engine
    /// finalizes a take, the clip is imported automatically with no
    /// "Use recording" / "Re-record" review step.
    private func beginAutomaticImport() {
        guard camera.phase == .recorded, !autoImportAttempted, !importingRecording else { return }
        autoImportAttempted = true
        importError = nil
        guard let borrower = camera.borrowRecorded(), borrower.fileURL != nil else {
            importError = AppText.string("jumps.camera.recordingFailed", language: language)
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
                await onCapture(imported)
                await MainActor.run {
                    importingRecording = false
                    importTask = nil
                    dismiss()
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
                    importError = AppText.string("jumps.camera.recordingFailed", language: language)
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
