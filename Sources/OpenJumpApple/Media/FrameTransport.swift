#if os(iOS)
import SwiftUI
import OpenJumpCore

struct FrameTransport: View {
    let language: AppLanguage
    let prefix: String
    let canGoBack: Bool
    let canGoForward: Bool
    let canPlay: Bool
    let playing: Bool
    let step: (Int) -> Void
    let toggle: () -> Void
    @Environment(\.openJumpTheme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            skip(-10, "previousCoarse", "frame.step.back10")
            skip(-1, "previous", "jumps.video.previous")
            Button(action: toggle) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.title3.bold())
                    .foregroundStyle(theme.onPrimary)
                    .frame(width: 50, height: 50)
                    .background(theme.primary, in: Circle())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canPlay)
            .accessibilityLabel(AppText.string(playing ? "jumps.playback.pause" : "jumps.playback.play", language: language))
            .accessibilityIdentifier("\(prefix).playback.toggle")
            skip(1, "next", "jumps.video.next")
            skip(10, "nextCoarse", "frame.step.forward10")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.black.opacity(0.68), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1).allowsHitTesting(false))
    }

    private func skip(_ delta: Int, _ id: String, _ key: String) -> some View {
        let enabled = delta < 0 ? canGoBack : canGoForward
        return RepeatingStepButton(isCoarse: abs(delta) >= 10, isEnabled: enabled) {
            step(delta)
        } label: {
            Text(verbatim: delta < 0 ? "−\(-delta)" : "+\(delta)")
                .font(.callout.bold().monospacedDigit())
                .foregroundStyle(.white.opacity(enabled ? 1 : 0.4))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(AppText.string(key, language: language))
        .accessibilityIdentifier("\(prefix).frame.\(id)")
    }
}

#endif
