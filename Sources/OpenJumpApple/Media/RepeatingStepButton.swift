import Foundation

/// Timing schedule shared by press-and-hold frame-stepping buttons.
enum RepeatingStepCadence {
    static let initialDelayMs: Int = 280
    static let accelerationThreshold: Int = 6

    static func intervalMs(stepCount: Int, isCoarse: Bool) -> Int {
        if isCoarse {
            return stepCount >= accelerationThreshold ? 95 : 135
        }
        return stepCount >= accelerationThreshold ? 60 : 95
    }
}

#if os(iOS)
import SwiftUI

@MainActor
private final class StepRepeater: ObservableObject {
    var isCoarse = false
    var isEnabled = true
    var onStep: (() -> Void)?

    private var isPressed = false
    private var didRepeat = false
    private var suppressTapUntil: CFAbsoluteTime?
    private var task: Task<Void, Never>?

    func setPressed(_ pressed: Bool) {
        if pressed {
            suppressTapUntil = nil
            guard isEnabled, !isPressed else { return }
            isPressed = true
            didRepeat = false
            task?.cancel()
            task = Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(for: .milliseconds(RepeatingStepCadence.initialDelayMs))
                } catch {
                    return
                }
                var steps = 0
                while !Task.isCancelled {
                    guard let self, self.isPressed, self.isEnabled else { return }
                    self.didRepeat = true
                    self.onStep?()
                    steps += 1
                    let delayMs = RepeatingStepCadence.intervalMs(
                        stepCount: steps,
                        isCoarse: self.isCoarse
                    )
                    do {
                        try await Task.sleep(for: .milliseconds(delayMs))
                    } catch {
                        return
                    }
                }
            }
        } else {
            stopInternal(recordSuppressWindow: didRepeat)
        }
    }

    func handleTap() {
        if let until = suppressTapUntil {
            suppressTapUntil = nil
            if CFAbsoluteTimeGetCurrent() < until {
                return
            }
        }
        guard isEnabled else { return }
        onStep?()
    }

    func stop() {
        stopInternal(recordSuppressWindow: false)
    }

    private func stopInternal(recordSuppressWindow: Bool) {
        isPressed = false
        didRepeat = false
        task?.cancel()
        task = nil
        suppressTapUntil = recordSuppressWindow ? (CFAbsoluteTimeGetCurrent() + 0.25) : nil
    }

    deinit {
        task?.cancel()
    }
}

private struct PressTrackingButtonStyle: ButtonStyle {
    let onPressedChanged: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { pressed in
                onPressedChanged(pressed)
            }
    }
}

/// Button that fires once on tap and repeats continuously while held down.
@MainActor
struct RepeatingStepButton<Label: View>: View {
    let isCoarse: Bool
    let isEnabled: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var repeater = StepRepeater()

    var body: some View {
        repeater.isCoarse = isCoarse
        repeater.isEnabled = isEnabled
        repeater.onStep = action
        return Button(action: repeater.handleTap, label: label)
            .buttonStyle(PressTrackingButtonStyle { repeater.setPressed($0) })
            .disabled(!isEnabled)
            .onChange(of: isEnabled) { enabled in
                if !enabled { repeater.stop() }
            }
            .onChange(of: scenePhase) { phase in
                if phase != .active { repeater.stop() }
            }
            .onDisappear {
                repeater.stop()
            }
    }
}
#endif
