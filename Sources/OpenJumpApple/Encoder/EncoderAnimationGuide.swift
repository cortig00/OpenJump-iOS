#if os(iOS)
import OpenJumpCore
import SwiftUI
import AVFoundation

/// Rendered offline from Android OpenJump 06215b92, EncoderIllustration.draw,
/// AthleteIllustration and PullUpIllustration. 600×330 viewport, 12 s at 30 fps.
struct EncoderAnimationGuideView: View {
    let language: AppLanguage

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Method: String, CaseIterable, Identifiable {
        case plate
        case distance
        var id: String { rawValue }
    }

    @State private var method: Method = .plate
    @State private var positionMs: CGFloat = 0
    @State private var playing = false
    @State private var playbackToken = 0
    @State private var hasVideo = false
    @Environment(\.guideModel) private var model
    @State private var player = AVPlayer()

    private var asset: String {
        model.artworkName(for: method == .plate ? "PLATE" : "DISTANCE", dark: dark)
    }

    private let durationMs: CGFloat = 12_000
    private var dark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.md) {
            HStack(spacing: OpenJumpSpacing.xs) {
                ForEach(Method.allCases) { option in
                    let selected = option == method
                    Button {
                        method = option
                    } label: {
                        Text(AppText.string(option == .plate ? "encoder.method.plate" : "encoder.method.ab", language: language))
                            .font(.subheadline.weight(selected ? .semibold : .medium))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(selected ? theme.onPrimary : theme.onSurfaceVariant)
                            .background(selected ? theme.primary : theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
                    .accessibilityIdentifier("encoder.guide.method.\(option.rawValue)")
                }
            }

            VStack(spacing: 0) {
                Group {
                    if hasVideo {
                        NativePlayerLayer(player: player, backgroundColor: .clear)
                    } else {
                        GuideArtwork(scene: method == .plate ? "PLATE" : "DISTANCE")
                    }
                }
                .allowsHitTesting(false)
                .aspectRatio(600.0 / 330.0, contentMode: .fit)

                HStack(spacing: 4) {
                    Button {
                        if positionMs >= durationMs { replay() } else { playing.toggle() }
                    } label: {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                    }
                    .foregroundStyle(theme.primary)
                    .accessibilityLabel(AppText.string(playing ? "jumps.playback.pause" : "jumps.playback.play", language: language))

                    Slider(
                        value: Binding(
                            get: { Double(positionMs) },
                            set: { v in
                                playing = false
                                seek(to: CGFloat(v))
                            }
                        ),
                        in: 0...Double(durationMs)
                    )
                    .tint(theme.primary)
                    .accessibilityLabel(AppText.string("jumps.playback.scrub", language: language))

                    Button { replay() } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                    }
                    .foregroundStyle(theme.primary)
                    .accessibilityLabel(AppText.string("jumps.playback.retry", language: language))
                }
                .padding(.horizontal, 4)
            }
            .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 18))
            .clipShape(RoundedRectangle(cornerRadius: 18))

            VStack(alignment: .leading, spacing: OpenJumpSpacing.sm) {
                stepRow(color: dark ? Color(red: 0.49, green: 0.78, blue: 1.0) : Color(red: 0.04, green: 0.36, blue: 0.55),
                        icon: "video.fill",
                        textKey: method == .plate ? "encoder.guide.plateCamera" : "encoder.guide.abCamera")
                stepRow(color: dark ? Color(red: 1.0, green: 0.82, blue: 0.47) : Color(red: 0.58, green: 0.35, blue: 0.0),
                        icon: "ruler.fill",
                        textKey: method == .plate ? "encoder.guide.plateScale" : "encoder.guide.abScale")
                stepRow(color: dark ? Color(red: 0.44, green: 0.93, blue: 0.80) : Color(red: 0.0, green: 0.42, blue: 0.35),
                        icon: "scope",
                        textKey: method == .plate ? "encoder.guide.plateTarget" : "encoder.guide.abTarget")
            }
        }
        .task(id: asset) {
            guard let url = Bundle.module.url(forResource: asset, withExtension: "mp4") else {
                hasVideo = false
                player.pause()
                playing = false
                return
            }
            hasVideo = true
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
            resetPlayback()
            playbackToken &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { note in
            guard (note.object as? AVPlayerItem) === player.currentItem else { return }
            positionMs = durationMs
            playing = false
        }
        .onDisappear { player.pause() }
        .onChange(of: reduceMotion) { _ in resetPlayback() }
        .task(id: "\(playing)-\(scenePhase == .active)-\(playbackToken)-\(asset)") {
            guard hasVideo && playing && scenePhase == .active else { player.pause(); return }
            player.play()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                let seconds = player.currentTime().seconds
                guard seconds.isFinite else { continue }
                positionMs = min(durationMs, CGFloat(seconds * 1000))
            }
        }
    }

    private func seek(to milliseconds: CGFloat) {
        positionMs = milliseconds
        player.seek(to: CMTime(seconds: Double(milliseconds / 1000), preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func stepRow(color: Color, icon: String, textKey: String) -> some View {
        HStack(alignment: .top, spacing: OpenJumpSpacing.sm) {
            ZStack {
                Circle().fill(color.opacity(0.18)).frame(width: 28, height: 28)
                Image(systemName: icon).font(.caption.bold()).foregroundStyle(color)
            }
            Text(AppText.string(textKey, language: language))
                .font(.subheadline)
                .foregroundStyle(theme.onSurface)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func replay() {
        seek(to: 0)
        playing = true
        playbackToken &+= 1
    }

    private func resetPlayback() {
        if reduceMotion {
            seek(to: 8_500)
            playing = false
        } else {
            replay()
        }
    }
}
#endif
