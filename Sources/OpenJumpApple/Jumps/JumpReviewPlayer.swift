#if os(iOS)
import AVFoundation
import SwiftUI
import UIKit
import OpenJumpCore

/// Thread-safe lease holding AVPlayer and all observers so `deinit` and
/// `teardown()` always detach cleanly without touching MainActor state.
private final class ReviewPlayerResourceStore: @unchecked Sendable {
    private let lock = NSLock()
    private var player: AVPlayer?
    private var item: AVPlayerItem?
    private var statusObservation: NSKeyValueObservation?
    private var endToken: NSObjectProtocol?
    private var failureToken: NSObjectProtocol?
    private var timeToken: Any?
    private var timeOwner: AVPlayer?

    func currentPlayer() -> AVPlayer? {
        lock.lock()
        defer { lock.unlock() }
        return player
    }

    func currentItem() -> AVPlayerItem? {
        lock.lock()
        defer { lock.unlock() }
        return item
    }

    func install(player: AVPlayer, item: AVPlayerItem) {
        lock.lock()
        self.player = player
        self.item = item
        lock.unlock()
    }

    func setStatusObservation(_ observation: NSKeyValueObservation) {
        lock.lock()
        statusObservation = observation
        lock.unlock()
    }

    func setEndToken(_ token: NSObjectProtocol) {
        lock.lock()
        endToken = token
        lock.unlock()
    }

    func setFailureToken(_ token: NSObjectProtocol) {
        lock.lock()
        failureToken = token
        lock.unlock()
    }

    func setTimeToken(_ token: Any, owner: AVPlayer) {
        lock.lock()
        timeToken = token
        timeOwner = owner
        lock.unlock()
    }

    func detachAll() {
        lock.lock()
        let player = self.player
        let item = self.item
        let statusObservation = self.statusObservation
        let endToken = self.endToken
        let failureToken = self.failureToken
        let timeToken = self.timeToken
        let timeOwner = self.timeOwner
        self.player = nil
        self.item = nil
        self.statusObservation = nil
        self.endToken = nil
        self.failureToken = nil
        self.timeToken = nil
        self.timeOwner = nil
        lock.unlock()

        player?.pause()
        item?.cancelPendingSeeks()
        if let timeToken, let timeOwner {
            timeOwner.removeTimeObserver(timeToken)
        }
        statusObservation?.invalidate()
        if let endToken { NotificationCenter.default.removeObserver(endToken) }
        if let failureToken { NotificationCenter.default.removeObserver(failureToken) }
        player?.replaceCurrentItem(with: nil)
    }

    deinit {
        detachAll()
    }
}

/// MainActor-isolated playback model for `JumpReviewPlayer`. Owns AVPlayer,
/// KVO status, end/failure notifications, and a 60 Hz periodic observer on
/// `.main` so playback state stays valid across inline and fullscreen views.
@MainActor
final class JumpReviewPlayerModel: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var status: AVPlayerItem.Status = .unknown
    @Published private(set) var times: [Int64] = []
    @Published private(set) var duration: Int64 = 0
    @Published private(set) var position: Int64 = 0
    @Published private(set) var playing = false
    @Published var rate: Float = 1 {
        didSet { applyRate() }
    }
    @Published private(set) var fallbackSize: (width: Int, height: Int)?

    private let store = ReviewPlayerResourceStore()
    private let selectionFeedback = UISelectionFeedbackGenerator()
    private var attachmentEpoch: UInt64 = 0
    private var currentURL: URL?
    private var manifest: JumpVideoManifest?
    private var inspection: EncoderVideoTracker.VideoInspection?
    private var durationLoadTask: Task<Void, Never>?
    private var seekInFlight = false
    private var queuedSeekTarget: Int64?
    private var lastDispatchedSeekPts: Int64?
    private var playAfterSeek = false
    private var seekGeneration: UInt64 = 0
    private var observedPlaying = false
    private var pendingInitialSeekPtsUs: Int64?

    func configure(
        url: URL,
        manifest: JumpVideoManifest?,
        inspection: EncoderVideoTracker.VideoInspection?,
        initialSeekPtsUs: Int64? = nil
    ) {
        self.manifest = manifest
        self.inspection = inspection
        if currentURL == url, store.currentPlayer() != nil {
            syncMetadata()
            if let initialSeekPtsUs {
                if status == .readyToPlay {
                    pause()
                    seek(initialSeekPtsUs)
                } else {
                    pendingInitialSeekPtsUs = initialSeekPtsUs
                }
            }
            return
        }
        pendingInitialSeekPtsUs = initialSeekPtsUs
        attach(url: url)
    }

    func retry() {
        guard let currentURL else { return }
        attach(url: currentURL)
    }

    func teardown() {
        attachmentEpoch &+= 1
        seekGeneration &+= 1
        durationLoadTask?.cancel()
        durationLoadTask = nil
        seekInFlight = false
        queuedSeekTarget = nil
        lastDispatchedSeekPts = nil
        playAfterSeek = false
        observedPlaying = false
        playing = false
        store.detachAll()
        player = nil
        currentURL = nil
        status = .unknown
    }

    func pause() {
        store.currentPlayer()?.pause()
        playing = false
        playAfterSeek = false
        observedPlaying = false
    }

    func togglePlayback() {
        guard let player = store.currentPlayer(), status == .readyToPlay else { return }
        if playing {
            pause()
            if !seekInFlight { position = livePosition(player) }
        } else {
            player.isMuted = !PlaybackSpeed.supportsAudio(rate: Double(rate))
            lastDispatchedSeekPts = nil
            observedPlaying = false
            if JumpReviewTimeline.isAtEnd(ptsUs: position, durationUs: duration, times: times) {
                playing = true
                seek(JumpReviewTimeline.startPtsUs(times: times), playWhenDone: true)
            } else {
                player.playImmediately(atRate: rate)
                playing = true
            }
        }
    }

    func step(_ delta: Int) {
        guard let player = store.currentPlayer() else { return }
        let current = playing && !seekInFlight ? livePosition(player) : position
        pause()
        if let target = FrameNavigation.steppedPtsUs(currentPtsUs: current, frameTimesUs: times, by: delta) {
            selectionFeedback.selectionChanged()
            seek(target)
        }
    }

    func seek(_ target: Int64, playWhenDone: Bool = false) {
        guard let player = store.currentPlayer() else { return }
        position = target
        if seekInFlight {
            queuedSeekTarget = target
            playAfterSeek = playWhenDone
            return
        }
        if !playWhenDone && !playing && lastDispatchedSeekPts == target {
            return
        }
        dispatchSeek(target, playWhenDone: playWhenDone, player: player)
    }

    // MARK: - Attachment & observers

    private func attach(url: URL) {
        durationLoadTask?.cancel()
        durationLoadTask = nil
        store.detachAll()

        attachmentEpoch &+= 1
        seekGeneration &+= 1
        let epoch = attachmentEpoch

        seekInFlight = false
        queuedSeekTarget = nil
        lastDispatchedSeekPts = nil
        playAfterSeek = false
        observedPlaying = false
        playing = false
        fallbackSize = nil
        status = .unknown
        position = 0
        currentURL = url

        syncMetadata()
        position = JumpReviewTimeline.startPtsUs(times: times)

        let item = AVPlayerItem(url: url)
        let created = AVPlayer(playerItem: item)
        created.actionAtItemEnd = .pause
        created.defaultRate = rate
        created.isMuted = !PlaybackSpeed.supportsAudio(rate: Double(rate))
        store.install(player: created, item: item)
        player = created

        let statusObs = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            let nextStatus = observed.status
            Task { @MainActor [weak self] in
                self?.handleStatus(nextStatus, item: observed, epoch: epoch)
            }
        }
        store.setStatusObservation(statusObs)

        let endToken = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] note in
            let endedItem = note.object as? AVPlayerItem
            Task { @MainActor [weak self] in
                self?.handleDidPlayToEnd(item: endedItem, epoch: epoch)
            }
        }
        store.setEndToken(endToken)

        let failureToken = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] note in
            let failedItem = note.object as? AVPlayerItem
            Task { @MainActor [weak self] in
                guard let self, epoch == self.attachmentEpoch, failedItem === self.store.currentItem() else { return }
                self.pause()
                self.status = .failed
            }
        }
        store.setFailureToken(failureToken)

        let periodicToken = created.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 60),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handlePeriodic(player: created, epoch: epoch)
            }
        }
        store.setTimeToken(periodicToken, owner: created)

        // Apply current status immediately without waiting for an async KVO hop.
        handleStatus(item.status, item: item, epoch: epoch)
    }

    private func applyRate() {
        guard let player = store.currentPlayer() else { return }
        player.defaultRate = rate
        player.isMuted = !PlaybackSpeed.supportsAudio(rate: Double(rate))
        if playing {
            player.rate = rate
        }
    }

    private func syncMetadata() {
        var resolvedTimes = manifest?.frames.map(\.ptsUs) ?? inspection?.frameTimesUs ?? []
        if resolvedTimes.count < 2 { resolvedTimes = [] }
        times = resolvedTimes

        var resolvedDuration = max(inspection?.durationUs ?? 0, resolvedTimes.last ?? 0)
        if let item = store.currentItem(),
           item.status == .readyToPlay,
           let us = try? MediaProbe.microseconds(for: item.duration), us > 0 {
            resolvedDuration = max(resolvedDuration, us)
        }
        duration = resolvedDuration

        if position == 0, let firstPts = resolvedTimes.first, firstPts > 0 {
            position = firstPts
        }
    }

    private func handleStatus(_ nextStatus: AVPlayerItem.Status, item: AVPlayerItem, epoch: UInt64) {
        guard epoch == attachmentEpoch, item === store.currentItem() else { return }
        status = nextStatus
        if nextStatus == .failed {
            pause()
            return
        }
        if nextStatus == .readyToPlay {
            syncMetadata()
            if manifest == nil && inspection == nil {
                let size = item.presentationSize
                if size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 {
                    fallbackSize = (Int(size.width.rounded()), Int(size.height.rounded()))
                }
            }
            if duration == 0 {
                durationLoadTask?.cancel()
                let asset = item.asset
                durationLoadTask = Task { @MainActor [weak self] in
                    guard let loaded = try? await asset.load(.duration),
                          let us = try? MediaProbe.microseconds(for: loaded), us > 0 else { return }
                    guard let self, epoch == self.attachmentEpoch, item === self.store.currentItem() else { return }
                    self.duration = max(self.duration, us)
                }
            }
            if let target = pendingInitialSeekPtsUs {
                pendingInitialSeekPtsUs = nil
                pause()
                seek(target)
            }
        }
    }

    private func handlePeriodic(player: AVPlayer, epoch: UInt64) {
        guard epoch == attachmentEpoch, player === store.currentPlayer(), playing else { return }
        if player.rate != 0 || player.timeControlStatus == .playing {
            observedPlaying = true
        }
        if !seekInFlight {
            let live = livePosition(player)
            if live != position { lastDispatchedSeekPts = nil }
            position = live
            if observedPlaying && player.rate == 0 && player.timeControlStatus == .paused {
                playing = false
                observedPlaying = false
            }
        }
    }

    private func handleDidPlayToEnd(item: AVPlayerItem?, epoch: UInt64) {
        guard epoch == attachmentEpoch, item === store.currentItem() else { return }
        playing = false
        playAfterSeek = false
        observedPlaying = false
        if let last = times.last {
            position = last
        } else if let player = store.currentPlayer() {
            position = livePosition(player)
        }
    }

    private func livePosition(_ player: AVPlayer) -> Int64 {
        (try? MediaProbe.microseconds(for: player.currentTime())) ?? position
    }

    private func dispatchSeek(_ target: Int64, playWhenDone: Bool, player: AVPlayer) {
        let time: CMTime
        if let manifest, let index = FrameNavigation.nearestIndex(ptsUs: target, frameTimesUs: times),
           times.indices.contains(index), manifest.frames.indices.contains(index),
           Self.matchesWithinOneMicrosecond(times[index], target) {
            time = manifest.frames[index].time
        } else if let inspection {
            time = inspection.seekTime(forPtsUs: target)
        } else {
            time = CMTime(value: JumpReviewTimeline.fallbackSeekPtsUs(for: target), timescale: 1_000_000)
        }
        seekInFlight = true
        lastDispatchedSeekPts = target
        playAfterSeek = playWhenDone
        let epoch = attachmentEpoch
        let gen = seekGeneration
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self,
                      epoch == self.attachmentEpoch,
                      gen == self.seekGeneration,
                      player === self.store.currentPlayer() else { return }
                self.seekInFlight = false
                if let next = self.queuedSeekTarget {
                    self.queuedSeekTarget = nil
                    let shouldPlay = self.playAfterSeek
                    self.dispatchSeek(next, playWhenDone: shouldPlay, player: player)
                    return
                }
                let shouldPlay = self.playAfterSeek
                self.playAfterSeek = false
                if shouldPlay && self.playing {
                    player.playImmediately(atRate: self.rate)
                } else if !finished && !self.playing {
                    self.position = self.livePosition(player)
                }
            }
        }
    }

    private static func matchesWithinOneMicrosecond(_ lhs: Int64, _ rhs: Int64) -> Bool {
        let (diff, overflow) = lhs.subtractingReportingOverflow(rhs)
        return !overflow && diff >= -1 && diff <= 1
    }
}

/// The review player owns its own playhead. No editor or measurement state is bound here.
@MainActor
struct JumpReviewPlayer<DockFooter: View>: View {
    let url: URL
    var manifest: JumpVideoManifest? = nil
    var inspection: EncoderVideoTracker.VideoInspection? = nil
    let events: [JumpEventMark]
    let language: AppLanguage
    let locale: Locale
    var initialSeekPtsUs: Int64? = nil
    @ViewBuilder var dockFooter: () -> DockFooter

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @StateObject private var model = JumpReviewPlayerModel()
    @State private var expanded = false
    @State private var isScrubbing = false
    @State private var zoom: CGFloat = 1
    @State private var lastZoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var lastPan: CGSize = .zero
    @State private var isPinching = false
    @State private var didPinchInGesture = false
    @State private var isDragging = false
    @State private var fineWindowPts: (start: Int64, end: Int64)? = nil

    private var prefix: String { manifest == nil ? "measurement.video" : "jumps.review" }

    private var sourceSize: (width: Int, height: Int)? {
        let width = manifest?.presentationWidth ?? inspection?.width ?? model.fallbackSize?.width ?? 0
        let height = manifest?.presentationHeight ?? inspection?.height ?? model.fallbackSize?.height ?? 0
        guard width > 0, height > 0 else { return nil }
        return (width, height)
    }

    var body: some View {
        let timeline = JumpReviewTimeline(events: events)
        let readout = VideoReviewReadout(ptsUs: model.position, times: model.times)
        Group {
            if model.status == .failed {
                VStack(spacing: OpenJumpSpacing.sm) {
                    Text(AppText.string("jumps.error.video", language: language))
                        .foregroundStyle(theme.error)
                        .multilineTextAlignment(.center)
                    Button(AppText.string("common.retry", language: language)) { model.retry() }
                        .buttonStyle(.bordered)
                }
                .padding(OpenJumpSpacing.lg)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.background)
            } else if !expanded {
                playerLayout(timeline: timeline, readout: readout)
            } else {
                Color.black
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .fullScreenCover(isPresented: $expanded) {
            playerLayout(timeline: timeline, readout: readout)
                .background(Color.black.ignoresSafeArea())
        }
        .onAppear {
            model.configure(
                url: url,
                manifest: manifest,
                inspection: inspection,
                initialSeekPtsUs: initialSeekPtsUs
            )
        }
        .onChange(of: inspection) { next in
            model.configure(url: url, manifest: manifest, inspection: next)
        }
        .onChange(of: initialSeekPtsUs) { next in
            guard let next else { return }
            model.configure(url: url, manifest: manifest, inspection: inspection, initialSeekPtsUs: next)
        }
        .onChange(of: model.status) { next in
            if next == .failed { expanded = false }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active { model.pause() }
        }
        .onChange(of: expanded) { _ in
            resetZoom()
        }
        .onChange(of: model.playing) { playing in
            if playing { fineWindowPts = nil }
        }
        .onChange(of: url) { _ in
            fineWindowPts = nil
        }
        .onDisappear {
            guard !expanded else { return }
            model.teardown()
        }
    }

    private func playerLayout(timeline: JumpReviewTimeline, readout: VideoReviewReadout) -> some View {
        VStack(spacing: 0) {
            stage(timeline, readout: readout)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: 220)
            cinemaDock(timeline, readout: readout)
        }
        .background(Color.black)
    }

    private func stage(_ timeline: JumpReviewTimeline, readout: VideoReviewReadout) -> some View {
        GeometryReader { proxy in
            let fitted = stageFittedRect(in: proxy.size)
            ZStack {
                // Interactive video canvas layer separated from HUD overlays
                // so tapping HUD buttons never toggles playback.
                ZStack {
                    Color.black
                    NativePlayerLayer(player: model.player)
                        .allowsHitTesting(false)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .scaleEffect(zoom)
                        .offset(pan)
                        .clipped()
                    if model.status == .unknown {
                        ProgressView().tint(.white)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !isPinching, !didPinchInGesture else { return }
                    model.togglePlayback()
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            guard !isPinching, !didPinchInGesture, zoom > 1.02 else { return }
                            isDragging = true
                            let clamped = AngleViewportTransform.clampedPan(
                                panX: Double(lastPan.width + value.translation.width),
                                panY: Double(lastPan.height + value.translation.height),
                                fitted: fitted,
                                zoom: Double(zoom)
                            )
                            pan = CGSize(width: clamped.x, height: clamped.y)
                        }
                        .onEnded { _ in
                            let wasPinch = didPinchInGesture
                            isDragging = false
                            if !isPinching {
                                didPinchInGesture = false
                            }
                            guard !wasPinch else { return }
                            if zoom <= 1.02 {
                                resetZoom()
                            } else {
                                lastPan = pan
                            }
                        }
                )
                .focalPinch(
                    onBegan: { _ in
                        if isDragging {
                            pan = lastPan
                        }
                        isPinching = true
                        didPinchInGesture = true
                        lastZoom = zoom
                        lastPan = pan
                    },
                    onChanged: { pinch in
                        let res = AngleViewportTransform.anchoredPinch(
                            startZoom: Double(lastZoom),
                            proposedZoom: Double(lastZoom * pinch.scale),
                            startPanX: Double(lastPan.width),
                            startPanY: Double(lastPan.height),
                            startFocalX: Double(pinch.startLocation.x),
                            startFocalY: Double(pinch.startLocation.y),
                            currentFocalX: Double(pinch.currentLocation.x),
                            currentFocalY: Double(pinch.currentLocation.y),
                            fitted: fitted,
                            maxZoom: 6.0
                        )
                        zoom = CGFloat(res.zoom)
                        pan = CGSize(width: res.panX, height: res.panY)
                    },
                    onEnded: { _ in
                        isPinching = false
                        if !isDragging {
                            didPinchInGesture = false
                        }
                        if zoom <= 1.02 {
                            resetZoom()
                        } else {
                            lastZoom = zoom
                            lastPan = pan
                        }
                    }
                )

                // Subtle bottom gradient scrim for floating transport legibility.
                LinearGradient(
                    colors: [.clear, .black.opacity(0.58)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 96)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .allowsHitTesting(false)
                .opacity(model.playing ? 0 : 1)
                .animation(.easeInOut(duration: 0.2), value: model.playing)

                // Top HUD bar: phase badge on the left; zoom reset, speed, fullscreen on the right.
                VStack {
                    HStack(alignment: .center, spacing: 6) {
                        phaseBadge(timeline)
                        Spacer(minLength: 4)
                        HStack(spacing: 6) {
                            if zoom > 1.02 {
                                Button {
                                    withAnimation(.easeOut(duration: 0.18)) {
                                        resetZoom()
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(verbatim: String(format: "%.1f×", locale: locale, Double(zoom)))
                                        Image(systemName: "arrow.counterclockwise")
                                    }
                                    .font(.caption2.bold().monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 9)
                                    .frame(minHeight: 34)
                                    .background(.black.opacity(0.66), in: Capsule())
                                    .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            speedMenuPill
                            Button {
                                expanded.toggle()
                            } label: {
                                Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 36, height: 36)
                                    .background(.black.opacity(0.66), in: Circle())
                                    .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(model.status == .unknown)
                            .accessibilityLabel(AppText.string(expanded ? "common.close" : "videoReview.fullScreen", language: language))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 10)

                    Spacer(minLength: 0)
                }

                // Bottom-center floating transport pill (auto-hides while playing).
                floatingTransport(readout)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .opacity(model.playing ? 0 : 1)
                    .allowsHitTesting(!model.playing)
                    .animation(.easeInOut(duration: 0.2), value: model.playing)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .accessibilityIdentifier(prefix + ".player")
    }

    private var speedMenuPill: some View {
        let label = PlaybackSpeed.label(Double(model.rate), locale: locale)
        return Menu {
            ForEach(PlaybackSpeed.supportedRates, id: \.self) { rate in
                let title = PlaybackSpeed.label(rate, locale: locale)
                Button {
                    model.rate = Float(rate)
                } label: {
                    if Float(rate) == model.rate {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(verbatim: title)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "speedometer")
                Text(verbatim: label)
            }
            .font(.caption.bold().monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(minWidth: 62, minHeight: 34)
            .background(.black.opacity(0.66), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .fixedSize()
        .disabled(model.status != .readyToPlay)
        .accessibilityLabel(AppText.string("playback.speed", language: language))
        .accessibilityValue(label)
        .accessibilityIdentifier(prefix + ".playbackRate")
    }

    private func floatingTransport(_ readout: VideoReviewReadout) -> some View {
        HStack(spacing: 2) {
            if readout.frameLabel != nil {
                floatingStepButton(-10, readout: readout)
                floatingStepButton(-1, readout: readout)
            }
            Button(action: model.togglePlayback) {
                Image(systemName: model.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .offset(x: model.playing ? 0 : 1)
                    .foregroundStyle(theme.onPrimary)
                    .frame(width: 46, height: 46)
                    .background(theme.primary, in: Circle())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.player == nil)
            .accessibilityLabel(AppText.string(model.playing ? "jumps.playback.pause" : "jumps.playback.play", language: language))
            .accessibilityIdentifier(prefix + ".playPause")
            if readout.frameLabel != nil {
                floatingStepButton(1, readout: readout)
                floatingStepButton(10, readout: readout)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.black.opacity(0.68), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1).allowsHitTesting(false))
        .disabled(model.status != .readyToPlay)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(prefix + ".frameTransport")
    }

    private func floatingStepButton(_ delta: Int, readout: VideoReviewReadout) -> some View {
        let back = delta < 0
        let coarse = abs(delta) == 10
        let key = coarse ? (back ? "frame.step.back10" : "frame.step.forward10")
                         : (back ? "jumps.video.previous" : "jumps.video.next")
        let enabled = readout.canStep(delta)
        return RepeatingStepButton(isCoarse: coarse, isEnabled: enabled) {
            model.step(delta)
        } label: {
            Text(verbatim: back ? "−\(-delta)" : "+\(delta)")
                .font(.callout.bold().monospacedDigit())
                .foregroundStyle(.white.opacity(enabled ? 1 : 0.35))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(AppText.string(key, language: language))
        .accessibilityIdentifier(prefix + "." + (back ? "previous" : "next") + String(abs(delta)))
    }

    private func cinemaDock(_ timeline: JumpReviewTimeline, readout: VideoReviewReadout) -> some View {
        let showFineToggle = TimelineFineWindow.isUseful(durationUs: model.duration) && !model.playing
        let activeRange: (start: Int64, end: Int64)? = {
            guard !model.playing, let window = fineWindowPts else { return nil }
            if model.position >= window.start && model.position <= window.end {
                return window
            }
            if let centered = TimelineFineWindow.centered(durationUs: model.duration, aroundPtsUs: model.position) {
                return (centered.startPtsUs, centered.endPtsUs)
            }
            return window
        }()
        return VStack(spacing: 6) {
            HStack(spacing: OpenJumpSpacing.sm) {
                HStack(spacing: 3) {
                    Text(verbatim: VideoReviewReadout.clock(model.position, locale: locale))
                        .fontWeight(.bold)
                        .foregroundStyle(.white)
                    Text(verbatim: "/ " + VideoReviewReadout.clock(model.duration, locale: locale))
                        .foregroundStyle(.white.opacity(0.62))
                }
                Spacer(minLength: 4)
                if showFineToggle {
                    Button {
                        if fineWindowPts != nil {
                            fineWindowPts = nil
                        } else if let centered = TimelineFineWindow.centered(durationUs: model.duration, aroundPtsUs: model.position) {
                            fineWindowPts = (centered.startPtsUs, centered.endPtsUs)
                        }
                    } label: {
                        Label(
                            AppText.string(
                                fineWindowPts == nil ? "jumps.timeline.fineScrub" : "jumps.timeline.fullVideo",
                                language: language
                            ),
                            systemImage: fineWindowPts == nil ? "plus.magnifyingglass" : "minus.magnifyingglass"
                        )
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(fineWindowPts == nil ? .white.opacity(0.8) : theme.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.white.opacity(fineWindowPts == nil ? 0.12 : 0.2), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(prefix + ".fineToggle")
                }
                if let frameLabel = readout.frameLabel {
                    Text(verbatim: frameLabel)
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            .font(.caption.monospacedDigit())
            .lineLimit(1)

            if model.duration > 0 {
                cinemaTimeline(timeline, window: activeRange)
                    .disabled(model.status != .readyToPlay)
            }

            if !timeline.marks.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        ForEach(timeline.marks, id: \.kind) { mark in
                            milestone(mark, timeline: timeline, compact: false)
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(timeline.marks, id: \.kind) { mark in
                                milestone(mark, timeline: timeline, compact: true)
                            }
                        }
                    }
                }
                .accessibilityIdentifier(prefix + ".milestones")
            }

            if DockFooter.self != EmptyView.self {
                dockFooter()
            }
        }
        .padding(.horizontal, OpenJumpSpacing.md)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: horizontalSizeClass == .regular ? 880 : 680)
        .frame(maxWidth: .infinity)
        .background(Color(white: 0.08).ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(.white.opacity(0.12))
                .frame(height: 0.5)
        }
    }

    private func cinemaTimeline(_ timeline: JumpReviewTimeline, window: (start: Int64, end: Int64)? = nil) -> some View {
        let dockBackground = Color(white: 0.08)
        let rangeStart = Double(window?.start ?? 0)
        let rangeEnd = Double(window?.end ?? max(model.duration, 1))
        let rangeSpan = max(rangeEnd - rangeStart, 1.0)
        return GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let progress = CGFloat(min(max((Double(model.position) - rangeStart) / rangeSpan, 0), 1))
            let playheadX = progress * w
            let trackMidY: CGFloat = 18

            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(.white.opacity(0.18))
                    .overlay(
                        Capsule().stroke(window != nil ? theme.primary.opacity(0.7) : .clear, lineWidth: 1)
                    )
                    .frame(width: w, height: 7)
                    .position(x: w * 0.5, y: trackMidY)

                if playheadX > 0 {
                    Capsule()
                        .fill(.white.opacity(0.35))
                        .frame(width: playheadX, height: 7)
                        .position(x: playheadX * 0.5, y: trackMidY)
                }

                ForEach(timeline.intervals.indices, id: \.self) { i in
                    let interval = timeline.intervals[i]
                    if Double(interval.end) >= rangeStart && Double(interval.start) <= rangeEnd {
                        let left = CGFloat(min(max((Double(interval.start) - rangeStart) / rangeSpan, 0), 1)) * w
                        let right = CGFloat(min(max((Double(interval.end) - rangeStart) / rangeSpan, 0), 1)) * w
                        let width = min(max(right - left, 6), w)
                        Capsule()
                            .fill(jumpEventMarkerColor(interval.kind, theme: theme))
                            .frame(width: width, height: 7)
                            .position(x: min(left + width / 2, w - width / 2), y: trackMidY)
                    }
                }

                ForEach(timeline.marks.indices, id: \.self) { i in
                    let mark = timeline.marks[i]
                    if Double(mark.ptsUs) >= rangeStart && Double(mark.ptsUs) <= rangeEnd {
                        let x = CGFloat(min(max((Double(mark.ptsUs) - rangeStart) / rangeSpan, 0), 1)) * w
                        Circle()
                            .fill(jumpEventMarkerColor(mark.kind, theme: theme))
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(dockBackground, lineWidth: 1.5))
                            .position(x: min(max(x, 5), w - 5), y: trackMidY)
                    }
                }

                Capsule()
                    .fill(Color.white)
                    .frame(width: isScrubbing ? 6 : 4, height: isScrubbing ? 28 : 22)
                    .overlay(Capsule().stroke(Color.black, lineWidth: 1))
                    .position(x: min(max(playheadX, 3), w - 3), y: trackMidY)
                    .animation(.easeOut(duration: 0.12), value: isScrubbing)
            }
            .frame(width: w, height: 36)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !isScrubbing {
                            isScrubbing = true
                            model.pause()
                        }
                        let frac = min(max(Double(value.location.x / w), 0), 1)
                        let targetPts = Int64((rangeStart + frac * rangeSpan).rounded())
                        model.seek(JumpReviewTimeline.snap(targetPts, times: model.times))
                    }
                    .onEnded { value in
                        let frac = min(max(Double(value.location.x / w), 0), 1)
                        let targetPts = Int64((rangeStart + frac * rangeSpan).rounded())
                        model.seek(JumpReviewTimeline.snap(targetPts, times: model.times))
                        isScrubbing = false
                    }
            )
        }
        .frame(height: 36)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppText.string("jumps.playback.scrub", language: language))
        .accessibilityValue(VideoReviewReadout.clock(model.position, locale: locale))
        .accessibilityAdjustableAction { direction in
            let delta = direction == .increment ? 1 : -1
            if model.times.isEmpty {
                model.pause()
                model.seek(min(max(model.position + Int64(delta) * 1_000_000, 0), model.duration))
            } else {
                model.step(delta)
            }
        }
        .accessibilityIdentifier(prefix + "Timeline")
    }

    private func stageFittedRect(in size: CGSize) -> (x: Double, y: Double, width: Double, height: Double) {
        if let sourceSize,
           let geometry = try? VideoPresentationGeometry(width: sourceSize.width, height: sourceSize.height) {
            return AngleViewportTransform.fittedRect(
                image: geometry,
                canvasWidth: Double(size.width),
                canvasHeight: Double(size.height)
            )
        }
        return (x: 0.0, y: 0.0, width: Double(size.width), height: Double(size.height))
    }

    @ViewBuilder
    private func phaseBadge(_ timeline: JumpReviewTimeline) -> some View {
        let content: (color: Color, text: String)? = {
            if let mark = timeline.activeMark(at: model.position, times: model.times) {
                return (
                    jumpEventMarkerColor(mark.kind, theme: theme),
                    jumpEventTitle(mark.kind, language: language)
                )
            }
            if let interval = timeline.activeInterval(at: model.position) {
                let phaseKey: String
                switch interval.kind {
                case .movementStart: phaseKey = "jumps.timeline.preparation"
                case .initialContact: phaseKey = "metric.CONTACT_TIME_MS"
                case .takeoff: phaseKey = "metric.FLIGHT_TIME_MS"
                case .landing: phaseKey = "metric.FLIGHT_TIME_MS"
                }
                let elapsedMs = max((model.position - interval.start) / 1_000, 0)
                return (
                    jumpEventMarkerColor(interval.kind, theme: theme),
                    "\(AppText.string(phaseKey, language: language)) · \(elapsedMs) ms"
                )
            }
            return nil
        }()
        if let item = content {
            HStack(spacing: 6) {
                Circle().fill(item.color).frame(width: 7, height: 7)
                Text(verbatim: item.text)
                    .font(.caption2.bold().monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.black.opacity(0.66), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
            .allowsHitTesting(false)
        }
    }

    private func milestone(_ mark: JumpEventMark, timeline: JumpReviewTimeline, compact: Bool = false) -> some View {
        let selected = timeline.activeMark(at: model.position, times: model.times)?.kind == mark.kind
        let color = jumpEventMarkerColor(mark.kind, theme: theme)
        let title = jumpEventTitle(mark.kind, language: language)
        let seconds = JumpMath.usToSeconds(mark.ptsUs).formatted(.number.precision(.fractionLength(3)).locale(locale))
        let identifier = manifest == nil ? "measurement.video.event." : "jumps.video.review."
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            model.pause()
            model.seek(mark.ptsUs)
        } label: {
            VStack(spacing: 2) {
                HStack(spacing: 4) {
                    Circle().fill(selected ? theme.onPrimary : color).frame(width: 6, height: 6)
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                Text(verbatim: "F\(mark.frameIndex + 1) · \(seconds) s")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(selected ? theme.onPrimary.opacity(0.88) : .white.opacity(0.7))
                    .lineLimit(1)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(selected ? theme.onPrimary : .white)
            .padding(.horizontal, compact ? 12 : 8)
            .padding(.vertical, 6)
            .frame(maxWidth: compact ? nil : .infinity, minHeight: 40)
            .background(selected ? theme.primary : .white.opacity(0.11), in: RoundedRectangle(cornerRadius: 11))
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .stroke(selected ? Color.clear : color.opacity(0.45), lineWidth: 1)
            )
            .fixedSize(horizontal: compact, vertical: false)
        }
        .buttonStyle(.plain)
        .disabled(model.status != .readyToPlay)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel("\(title), F\(mark.frameIndex + 1), \(seconds) s")
        .accessibilityIdentifier(identifier + mark.kind.rawValue)
    }

    private func resetZoom() {
        zoom = 1
        lastZoom = 1
        pan = .zero
        lastPan = .zero
        isPinching = false
        didPinchInGesture = false
        isDragging = false
    }
}

extension JumpReviewPlayer where DockFooter == EmptyView {
    init(
        url: URL,
        manifest: JumpVideoManifest? = nil,
        inspection: EncoderVideoTracker.VideoInspection? = nil,
        events: [JumpEventMark],
        language: AppLanguage,
        locale: Locale,
        initialSeekPtsUs: Int64? = nil
    ) {
        self.init(
            url: url,
            manifest: manifest,
            inspection: inspection,
            events: events,
            language: language,
            locale: locale,
            initialSeekPtsUs: initialSeekPtsUs
        ) {
            EmptyView()
        }
    }
}
#endif
