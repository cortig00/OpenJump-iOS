#if os(iOS)
import CoreMotion
import OpenJumpCore
import SwiftUI

/// Device-motion roll source for the jump camera horizon overlay. Updates on
/// the main queue at ~30 Hz; stops updates whenever the camera screen leaves
/// or the app backgrounds.
final class JumpCameraHorizonModel: ObservableObject {
    @Published private(set) var rollDegrees: Double?

    private let manager = CMMotionManager()
    private var isRunning = false

    func start() {
        guard !isRunning, manager.isDeviceMotionAvailable else { return }
        isRunning = true
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let g = motion.gravity
            guard abs(g.z) <= 0.92 else {
                self.rollDegrees = nil
                return
            }
            let roll = atan2(g.x, -g.y) * 180.0 / .pi
            self.rollDegrees = roll.isFinite ? roll : nil
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        manager.stopDeviceMotionUpdates()
        rollDegrees = nil
    }

    deinit {
        if isRunning {
            manager.stopDeviceMotionUpdates()
        }
    }
}

/// Lightweight level overlay: a horizontal reference mark and a colored
/// horizon line rotated opposite to device roll so it stays aligned with the
/// real horizon. Shows "Level" within ±2°, otherwise the tilt direction/degrees.
/// Owns its CoreMotion model so 30 Hz roll updates only invalidate this overlay
/// (not the whole camera screen), and starts/stops with its own visibility and
/// scene phase.
struct JumpCameraHorizonOverlay: View {
    let language: AppLanguage
    let locale: Locale

    @StateObject private var model = JumpCameraHorizonModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let rollDegrees = model.rollDegrees {
                overlayContent(rollDegrees: rollDegrees)
            }
        }
        .onAppear {
            if scenePhase == .active { model.start() }
        }
        .onDisappear { model.stop() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { model.start() } else { model.stop() }
        }
    }

    @ViewBuilder
    private func overlayContent(rollDegrees: Double) -> some View {
        let normalized = CameraHorizonLevel.normalizedRoll(rollDegrees) ?? 0
        let level = CameraHorizonLevel.isLevel(rollDegrees: normalized)
        let tint: Color = level ? .green : .yellow
        let valueText = CameraHorizonLevel.tiltText(
            rollDegrees: normalized,
            locale: locale,
            levelText: AppText.string("jumps.camera.horizonLevel", language: language),
            leftFormat: AppText.string("jumps.camera.horizonLeft", language: language),
            rightFormat: AppText.string("jumps.camera.horizonRight", language: language)
        ) ?? AppText.string("jumps.camera.horizonLevel", language: language)
        // Rotating a 141 pt line needs up to ~141 pt of height at steep roll;
        // grow the line's layout box so it is not clipped/overlapped at 90°.
        let lineBoxHeight = max(26.0, 141.0 * abs(sin(normalized * .pi / 180.0)) + 10.0)

        VStack(spacing: 8) {
            Text(verbatim: valueText)
                .font(.caption2.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.black.opacity(0.58), in: Capsule())

            ZStack {
                Rectangle()
                    .fill(.white.opacity(0.55))
                    .frame(width: 86, height: 1)
                HStack(spacing: 0) {
                    Capsule().fill(tint).frame(width: 66, height: 3)
                    Circle().fill(tint).frame(width: 9, height: 9)
                    Capsule().fill(tint).frame(width: 66, height: 3)
                }
                .rotationEffect(.degrees(-normalized))
            }
            .frame(width: 240, height: CGFloat(lineBoxHeight))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 14))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppText.string("jumps.camera.horizon", language: language))
        .accessibilityValue(valueText)
        .accessibilityIdentifier("jumps.camera.horizon")
    }
}
#endif
