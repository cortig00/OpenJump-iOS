#if os(iOS)
import AVFoundation
import SwiftUI
import UIKit
import OpenJumpCore

private struct GuideModelKey: EnvironmentKey {
    static let defaultValue = GuideAthleteModel.mixed
}

extension EnvironmentValues {
    var guideModel: GuideAthleteModel {
        get { self[GuideModelKey.self] }
        set { self[GuideModelKey.self] = newValue }
    }
}

/// Key poses from Android 1.6's AngleGuideIllustration, EncoderIllustration
/// and MobilityIllustration. The original 600 × 330 viewport is preserved.
struct GuideArtwork: View {
    let scene: String
    @Environment(\.guideModel) private var model
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        AppResources.swiftUIImage(named: model.artworkName(for: scene, dark: scheme == .dark))
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Static execution sequence. The marking player keeps its animated frames.
struct JumpSequenceArtwork: View {
    let protocolKey: SavedProtocol
    var sideIsLeft = true
    @Environment(\.guideModel) private var model

    var body: some View {
        let name = model.jumpArtworkName(for: protocolKey, sideIsLeft: sideIsLeft)
        AppResources.swiftUIImage(named: name)
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Looping offline-rendered guide video with a static `GuideArtwork` poster underneath
/// so there is no blank flash while the first frame decodes.
struct GuideVideoLoopView: View {
    let scene: String
    @Environment(\.guideModel) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var isForeground = UIApplication.shared.applicationState != .background
    @State private var player: AVPlayer?

    private var assetName: String {
        model.artworkName(for: scene, dark: scheme == .dark)
    }

    var body: some View {
        ZStack {
            GuideArtwork(scene: scene)
            if let player, !reduced {
                NativePlayerLayer(player: player, backgroundColor: .clear)
            }
        }
        .aspectRatio(600.0 / 330.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: "\(assetName)-\(reduced)") {
            teardown()
            guard !reduced,
                  let url = Bundle.module.url(forResource: assetName, withExtension: "mp4")
                      ?? Bundle.main.url(forResource: assetName, withExtension: "mp4") else { return }
            let item = AVPlayerItem(url: url)
            let avPlayer = AVPlayer(playerItem: item)
            avPlayer.isMuted = true
            avPlayer.actionAtItemEnd = .none
            avPlayer.preventsDisplaySleepDuringVideoPlayback = false
            player = avPlayer
            if UIApplication.shared.applicationState != .background {
                isForeground = true
                avPlayer.play()
            } else {
                isForeground = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { note in
            guard let player, (note.object as? AVPlayerItem) === player.currentItem else { return }
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                if !reduced && isForeground {
                    player.play()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            isForeground = true
            if !reduced { player?.play() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            isForeground = true
            if !reduced { player?.play() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            isForeground = false
            player?.pause()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            isForeground = false
            player?.pause()
        }
        .onDisappear {
            teardown()
        }
    }

    private func teardown() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }
}
#endif
