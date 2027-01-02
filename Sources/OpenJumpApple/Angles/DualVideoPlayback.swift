#if os(iOS)
import AVFoundation
import OpenJumpCore

/// Native preview for a single play interval. The active master item owns the
/// timeline (A by default, or B when chosen or when A is absent). The view
/// samples it for navigation only, never to certify an exact image.
@MainActor
final class DualVideoPlayback {
    enum Failure: Error { case unavailable }

    let a: AVPlayer?
    let b: AVPlayer?
    private let master: AVPlayer
    private let manifest: JumpVideoManifest
    private let navigation: DualVideoNavigation
    private let range: ClosedRange<Int>
    private var reachedEnd = false
    private var running = false
    private var stopped = false
    private var rate: Double

    init?(a: JumpVideoManifest?, b: JumpVideoManifest?, navigation: DualVideoNavigation, rate: Double) {
        let masterIsB = navigation.controlsB
        guard let source = masterIsB ? b : a,
              source.frames.indices.contains(navigation.activeIndex),
              source.frames.indices.contains(navigation.playbackRange.upperBound) else { return nil }
        let otherSource = masterIsB ? a : b
        let primary = Self.makePlayer(source)
        let followerPlayer = navigation.mode == .locked ? otherSource.map(Self.makePlayer) : nil
        self.master = primary
        self.manifest = source
        self.navigation = navigation
        self.range = navigation.playbackRange
        self.rate = rate
        self.a = masterIsB ? followerPlayer : primary
        self.b = masterIsB ? primary : followerPlayer
        // Let AVFoundation enforce the out point independently of the UI poll.
        if range.upperBound < source.frames.count - 1 {
            let end = source.frames[range.upperBound]
            primary.currentItem?.forwardPlaybackEndTime = end.time
            if let target = navigation.secondaryPosition(atPrimaryUs: end.ptsUs), target.limit == .inside,
               let first = otherSource?.frames.first, target.timeUs > first.ptsUs {
                followerPlayer?.currentItem?.forwardPlaybackEndTime = CMTime(value: target.timeUs, timescale: 1_000_000)
            }
        }
    }

    private static func makePlayer(_ source: JumpVideoManifest) -> AVPlayer {
        let player = AVPlayer(url: source.video.url)
        player.isMuted = true
        player.actionAtItemEnd = .pause
        player.automaticallyWaitsToMinimizeStalling = false
        return player
    }

    private var follower: AVPlayer? { navigation.controlsB ? a : b }

    private var followerRate: Double {
        let ratio = navigation.activePhaseRatio
        guard ratio != 1.0 else { return rate }
        return min(4.0, max(0.05, rate * ratio))
    }

    private static func scaledDelayUs(_ delay: Int64, rate: Double) -> Int64 {
        let safeDelay = max(0, delay)
        guard safeDelay > 0 else { return 0 }
        if rate == 0.1 || rate == 0.25 || rate == 0.5 || rate == 1.0 || rate == 1.5 || rate == 2.0 {
            return DualVideoNavigation.hostDelayUs(safeDelay, rate: rate)
        }
        return Int64((Double(safeDelay) / max(0.05, rate)).rounded())
    }

    var currentIndex: Int? {
        guard running else { return nil }
        if reachedEnd { return range.upperBound }
        return JumpVideoPlaybackController.navigationIndex(for: master.currentTime(), in: manifest.frames)
            .map { min(range.upperBound, max(range.lowerBound, $0)) }
    }

    private func prime(_ player: AVPlayer?, at time: CMTime, atRate targetRate: Double) async throws {
        guard let player else { return }
        while player.status != .readyToPlay || player.currentItem?.status != .readyToPlay {
            guard !stopped, player.status != .failed, player.currentItem?.status != .failed else {
                throw Failure.unavailable
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        try Task.checkCancellation()
        guard !stopped, await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) else {
            throw Failure.unavailable
        }
        try Task.checkCancellation()
        guard !stopped, player.status == .readyToPlay, await player.preroll(atRate: Float(targetRate)) else {
            throw Failure.unavailable
        }
    }

    func start() async throws {
        try await start(at: navigation.playbackStart)
    }

    private func start(at index: Int) async throws {
        // Bound readiness, the exact seeks and both prerolls together.
        let timeout = Task {
            try await Task.sleep(for: .seconds(10))
            stop()
        }
        defer { timeout.cancel() }
        let frame = manifest.frames[index]
        let secondary = navigation.secondaryPosition(atPrimaryUs: frame.ptsUs)
        let fRate = followerRate
        async let first: Void = prime(master, at: frame.time, atRate: rate)
        async let second: Void = prime(follower, at: CMTime(value: secondary?.timeUs ?? 0, timescale: 1_000_000), atRate: fRate)
        _ = try await (first, second)
        try Task.checkCancellation()
        guard !stopped else { throw Failure.unavailable }
        schedule(from: frame.time)
        reachedEnd = false
        running = true
    }

    func changeRate(_ value: Double) {
        rate = value
        guard running else { return }
        let time = master.currentTime()
        if time.isNumeric { schedule(from: time) }
    }

    private func schedule(from time: CMTime) {
        let hostTime = CMClockGetTime(CMClockGetHostTimeClock())
        master.setRate(Float(rate), time: time, atHostTime: hostTime)
        guard let follower, let us = try? MediaProbe.microseconds(for: time),
              let secondary = navigation.secondaryPosition(atPrimaryUs: us) else { return }
        if secondary.limit == .after {
            follower.pause()
            return
        }
        let fRate = followerRate
        // If follower starts later, its first frame holds until its offset elapses.
        let delay = Self.scaledDelayUs(secondary.delayUs, rate: fRate)
        follower.setRate(Float(fRate), time: CMTime(value: secondary.timeUs, timescale: 1_000_000),
                         atHostTime: CMTimeAdd(hostTime, CMTime(value: delay, timescale: 1_000_000)))
    }

    /// The display refresh and the source frame rate can differ. Polling only
    /// updates the scrubber, so a busy main thread never queues stale decodes.
    func monitor(_ update: (Int) -> Void) async throws {
        var mismatchSince: ContinuousClock.Instant?
        while !Task.isCancelled {
            try await Task.sleep(for: .milliseconds(33))
            let time = master.currentTime()
            guard master.currentItem?.status == .readyToPlay, follower?.currentItem?.status != .failed,
                  let index = JumpVideoPlaybackController.navigationIndex(for: time, in: manifest.frames)
            else { throw Failure.unavailable }
            let roundedEnd = master.timeControlStatus == .paused &&
                abs(CMTimeSubtract(manifest.frames[range.upperBound].time, time).seconds) < 0.001
            if index >= range.upperBound || roundedEnd {
                reachedEnd = true
                update(range.upperBound)
                guard navigation.shouldRepeat else { return }
                // Reuse both players, seek and prime them together at every lap.
                running = false
                master.pause()
                follower?.pause()
                try await start(at: range.lowerBound)
                update(range.lowerBound)
                mismatchSince = nil
                continue
            }
            update(max(index, range.lowerBound))
            var stalled = master.timeControlStatus != .playing
            if let follower, let us = try? MediaProbe.microseconds(for: time),
               let target = navigation.secondaryPosition(atPrimaryUs: us), target.limit == .inside {
                let actual = try MediaProbe.microseconds(for: follower.currentTime())
                let tolerance: Int64 = navigation.isPhaseNormalizedActive ? 140_000 : 80_000
                stalled = stalled || abs(target.timeUs - actual) > tolerance
            }
            if stalled {
                let since = mismatchSince ?? .now
                mismatchSince = since
                if since.duration(to: .now) > .milliseconds(250) { throw Failure.unavailable }
            } else {
                mismatchSince = nil
            }
        }
        try Task.checkCancellation()
    }

    func stop() {
        stopped = true
        running = false
        for player in [a, b].compactMap({ $0 }) {
            player.pause()
            player.cancelPendingPrerolls()
            player.currentItem?.cancelPendingSeeks()
        }
    }
}
#endif
