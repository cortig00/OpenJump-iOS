#if os(iOS)
import SwiftUI
import OpenJumpCore

/// Native playback is only a preview. Editing always uses the exact indexed image.
/// Unified layout keeps the viewport height stable across browsing, scrubbing,
/// direct angle marking, and point tracking without abrupt mode jumps.
struct AngleFrameViewer<Editor: View, Dock: View>: View {
    let manifest: JumpVideoManifest
    let language: AppLanguage
    let index: Int
    let presented: PresentedJumpFrame?
    let select: (Int) -> Void
    let editing: Bool
    let marks: [Int]
    let overlayAngles: [OpenJumpCore.Angle]
    let overlayLabelFor: (OpenJumpCore.Angle) -> String?
    let referenceOverlay: AngleReferenceOverlay
    let tracks: [AnglePointTrack]
    let trailMode: AngleTrailMode
    let selectedTrackId: UUID?
    let trackPointMode: Bool
    let onDirectTap: (AnglePoint) -> Void
    let onSeedTrack: (AnglePoint) -> Void
    let onDragTrack: (UUID, AnglePoint) -> Void
    let onSelectTrack: (UUID) -> Void
    let onDragPlumb: (Double, Double) -> Void
    @Binding var zoom: Double
    @Binding var panX: Double
    @Binding var panY: Double
    let analyze: () -> Void
    @ViewBuilder let editor: () -> Editor
    @ViewBuilder let dock: () -> Dock
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openJumpAccent) private var accent
    @State private var rate = 1.0
    @StateObject private var playback = JumpVideoPlaybackController()
    @State private var liveIndex = 0
    @State private var previewDragKind: PreviewDragKind?
    @State private var previewFocusNorm: AnglePoint?
    @State private var pinchBaseZoom: Double = 0
    @State private var pinchBasePanX: Double = 0
    @State private var pinchBasePanY: Double = 0
    @State private var pinching = false
    @State private var didPinchInGesture = false
    @State private var previewDragActive = false
    @State private var panStartX: Double = 0
    @State private var panStartY: Double = 0
    @State private var playbackPanActive = false

    private enum PreviewDragKind: Equatable {
        case track(UUID)
        case plumb
        case seed
        case pan
    }

    private var playing: Bool { playback.wantsPlayback }
    private var current: Int { playing ? liveIndex : index }
    private var last: Int { max(0, manifest.frames.count - 1) }
    private var currentPtsUs: Int64 {
        manifest.frames.indices.contains(current) ? manifest.frames[current].ptsUs : 0
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Color.black
                if playing {
                    GeometryReader { proxy in
                        let playbackGeometry = (try? VideoPresentationGeometry(
                            width: max(1, manifest.presentationWidth),
                            height: max(1, manifest.presentationHeight)
                        )) ?? (try! VideoPresentationGeometry(width: 1, height: 1))
                        let transform = AngleViewportTransform(
                            geometry: playbackGeometry,
                            canvasWidth: Double(proxy.size.width),
                            canvasHeight: Double(proxy.size.height),
                            zoom: zoom, panX: panX, panY: panY
                        )
                        let dispRect = CGRect(
                            x: transform.displayedRect.x,
                            y: transform.displayedRect.y,
                            width: transform.displayedRect.width,
                            height: transform.displayedRect.height
                        )
                        ZStack {
                            Color.black
                            NativePlayerLayer(player: playback.nativePlayer)
                                .frame(width: dispRect.width, height: dispRect.height)
                                .position(x: dispRect.midX, y: dispRect.midY)
                                .allowsHitTesting(false)
                            if referenceOverlay.isActive || !tracks.isEmpty {
                                Canvas { context, _ in
                                    if referenceOverlay.isActive {
                                        AngleReferenceOverlayDrawing.draw(
                                            context: context,
                                            displayedRect: dispRect,
                                            overlay: referenceOverlay,
                                            accent: accent
                                        )
                                    }
                                    if !tracks.isEmpty {
                                        AngleTrackDrawing.draw(
                                            context: context,
                                            displayedRect: dispRect,
                                            tracks: tracks,
                                            currentPtsUs: currentPtsUs,
                                            mode: trailMode,
                                            selectedTrackId: selectedTrackId
                                        )
                                    }
                                }
                                .allowsHitTesting(false)
                            }
                        }
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 6)
                                .onChanged { value in
                                    guard !pinching, !didPinchInGesture, zoom > 1.05 else { return }
                                    if !playbackPanActive {
                                        playbackPanActive = true
                                        panStartX = panX
                                        panStartY = panY
                                    }
                                    let clamped = AngleViewportTransform.clampedPan(
                                        panX: panStartX + Double(value.translation.width),
                                        panY: panStartY + Double(value.translation.height),
                                        fitted: transform.fittedRect,
                                        zoom: zoom
                                    )
                                    panX = clamped.x
                                    panY = clamped.y
                                }
                                .onEnded { _ in
                                    playbackPanActive = false
                                    if !pinching {
                                        didPinchInGesture = false
                                    }
                                }
                        )
                        .focalPinch(
                            onBegan: { _ in
                                pinching = true
                                didPinchInGesture = true
                                pinchBaseZoom = zoom
                                pinchBasePanX = panX
                                pinchBasePanY = panY
                            },
                            onChanged: { pinch in
                                let result = AngleViewportTransform.anchoredPinch(
                                    startZoom: pinchBaseZoom > 0 ? pinchBaseZoom : zoom,
                                    proposedZoom: (pinchBaseZoom > 0 ? pinchBaseZoom : zoom) * Double(pinch.scale),
                                    startPanX: pinchBasePanX,
                                    startPanY: pinchBasePanY,
                                    startFocalX: Double(pinch.startLocation.x),
                                    startFocalY: Double(pinch.startLocation.y),
                                    currentFocalX: Double(pinch.currentLocation.x),
                                    currentFocalY: Double(pinch.currentLocation.y),
                                    fitted: transform.fittedRect,
                                    maxZoom: 6.0
                                )
                                zoom = result.zoom
                                panX = result.panX
                                panY = result.panY
                            },
                            onEnded: { _ in
                                pinchBaseZoom = 0
                                pinching = false
                                if !playbackPanActive {
                                    didPinchInGesture = false
                                }
                            }
                        )
                    }
                } else if editing {
                    editor()
                } else if let presented {
                    pausedPreview(presented: presented)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .overlay(alignment: .topLeading) {
                if zoom > 1.05 && previewFocusNorm == nil {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            zoom = 1
                            panX = 0
                            panY = 0
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(verbatim: zoom.formatted(.number.precision(.fractionLength(1)).locale(locale)) + "×")
                                .monospacedDigit()
                            Image(systemName: "arrow.counterclockwise")
                                .font(.caption2.weight(.bold))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.65), in: Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                    .accessibilityIdentifier("angles.zoom.reset")
                }
            }

            HStack(spacing: 8) {
                Text(verbatim: "#\(current + 1) / \(last + 1)")
                if manifest.frames.indices.contains(current) {
                    let seconds = Double(manifest.frames[current].ptsUs - manifest.originUs) / 1e6
                    Text(verbatim: seconds.formatted(.number.precision(.fractionLength(3)).locale(locale)) + " s")
                }
                Spacer(minLength: 0)
                if let fps = manifest.detectedFps {
                    Text(verbatim: "\(fps) fps").foregroundStyle(.white.opacity(0.7))
                }
                Menu {
                    ForEach(PlaybackSpeed.supportedRates, id: \.self) { speed in
                        Button(PlaybackSpeed.label(speed, locale: locale)) {
                            rate = speed
                            playback.setPlaybackRate(Float(speed))
                        }
                    }
                } label: {
                    Text(PlaybackSpeed.label(rate, locale: locale))
                        .padding(.horizontal, 8)
                        .frame(minWidth: 44, minHeight: 32)
                        .background(Color.white.opacity(0.12), in: Capsule())
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white)

            AngleTimeline(manifest: manifest, index: current, marks: marks, language: language, select: seek)

            dock()

            HStack(spacing: 8) {
                FrameTransport(language: language, prefix: "angles",
                               canGoBack: current > 0, canGoForward: current < last,
                               canPlay: playback.readiness == .ready && last > 0, playing: playing,
                               step: { delta in seek(pausedIndex() + delta) }, toggle: toggle)
                if !editing {
                    Button(action: analyze) {
                        HStack(spacing: 4) {
                            Image(systemName: "angle")
                                .font(.subheadline.bold())
                            Text(AppText.string("videoAnalysis.dock.angle", language: language))
                                .font(.caption.bold())
                                .lineLimit(1)
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 50)
                        .background(
                            (playing || presented?.index != index) ? Color.white.opacity(0.35) : Color.mint,
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(playing || presented?.index != index)
                    .accessibilityLabel(AppText.string("angles.measure", language: language))
                    .accessibilityIdentifier("angles.freeze")
                }
            }
        }
        .onChange(of: editing) { if $0 { _ = playback.pause() } }
        .onChange(of: scenePhase) { phase in
            if phase != .active && playing {
                select(pausedIndex())
            }
        }
        .onAppear {
            let live = $liveIndex
            playback.onChange = { [weak playback = playback, manifest] in
                guard let playback, playback.wantsPlayback, let time = playback.currentNativeTime,
                      let frame = playback.navigationIndex(for: time, in: manifest) else { return }
                live.wrappedValue = frame
            }
            playback.onEnd = { [select, last] in select(last) }
            playback.attach(video: manifest.video)
        }
        .onDisappear {
            playback.onChange = nil
            playback.onEnd = nil
            playback.teardown()
        }
    }

    private func playbackDisplayedRect(in size: CGSize) -> CGRect {
        let w = CGFloat(max(1, manifest.presentationWidth))
        let h = CGFloat(max(1, manifest.presentationHeight))
        let scale = min(size.width / w, size.height / h)
        let dw = w * scale
        let dh = h * scale
        return CGRect(x: (size.width - dw) / 2, y: (size.height - dh) / 2, width: dw, height: dh)
    }

    @ViewBuilder
    private func pausedPreview(presented: PresentedJumpFrame) -> some View {
        let geomW = presented.isPreview && manifest.presentationWidth > 0 ? manifest.presentationWidth : presented.image.width
        let geomH = presented.isPreview && manifest.presentationHeight > 0 ? manifest.presentationHeight : presented.image.height
        let geometry = (try? VideoPresentationGeometry(
            width: geomW,
            height: geomH
        )) ?? (try! VideoPresentationGeometry(width: 1, height: 1))
        GeometryReader { proxy in
            let transform = AngleViewportTransform(
                geometry: geometry,
                canvasWidth: Double(proxy.size.width),
                canvasHeight: Double(proxy.size.height),
                zoom: zoom, panX: panX, panY: panY
            )
            let rect = transform.displayedRect
            let cgRect = CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
            let previewUIImage = UIImage(cgImage: presented.image)
            ZStack {
                Color.black
                Image(uiImage: previewUIImage)
                    .resizable()
                    .frame(width: CGFloat(rect.width), height: CGFloat(rect.height))
                    .position(x: CGFloat(rect.x + rect.width / 2), y: CGFloat(rect.y + rect.height / 2))
                    .accessibilityLabel(AppText.string("angles.frames", language: language))
                    .accessibilityIdentifier("angles.preview")
                Canvas { context, size in
                    if referenceOverlay.isActive {
                        AngleReferenceOverlayDrawing.draw(
                            context: context,
                            displayedRect: cgRect,
                            overlay: referenceOverlay,
                            accent: accent
                        )
                    }
                    if !tracks.isEmpty {
                        AngleTrackDrawing.draw(
                            context: context,
                            displayedRect: cgRect,
                            tracks: tracks,
                            currentPtsUs: presented.ptsUs,
                            mode: trailMode,
                            selectedTrackId: selectedTrackId
                        )
                    }
                    if !overlayAngles.isEmpty {
                        AngleCanvasDrawing.draw(
                            context: context,
                            size: size,
                            angles: overlayAngles,
                            selectedAngleId: nil,
                            transform: transform,
                            labelFor: overlayLabelFor
                        )
                    }
                }
                .allowsHitTesting(false)

                if let focus = previewFocusNorm {
                    let fx = cgRect.minX + cgRect.width * focus.x
                    let fy = cgRect.minY + cgRect.height * focus.y
                    AnglePrecisionReticle(color: trackPointMode ? .orange : .mint, diameter: 28)
                        .position(x: fx, y: fy)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: loupeAlignment(for: previewFocusNorm)) {
                if let focus = previewFocusNorm {
                    let fx = cgRect.minX + cgRect.width * focus.x
                    let fy = cgRect.minY + cgRect.height * focus.y
                    SmartPreviewLoupe(
                        image: previewUIImage,
                        displayedRect: cgRect,
                        focusCanvas: CGPoint(x: fx, y: fy),
                        accent: trackPointMode ? .orange : accent
                    )
                    .padding(8)
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard !pinching, !didPinchInGesture, presented.index == index, cgRect.width > 0, cgRect.height > 0 else { return }
                        previewDragActive = true
                        if previewDragKind == nil {
                            if let trackId = AngleTrackDrawing.hitTestTrack(
                                atCanvasPoint: value.startLocation,
                                displayedRect: cgRect,
                                tracks: tracks,
                                currentPtsUs: presented.ptsUs
                            ) {
                                previewDragKind = .track(trackId)
                                onSelectTrack(trackId)
                            } else if referenceOverlay.hasPlumb,
                                      AngleReferenceOverlayDrawing.hitTestPlumbHandle(
                                          value.startLocation,
                                          displayedRect: cgRect,
                                          overlay: referenceOverlay
                                      ) {
                                previewDragKind = .plumb
                            } else if zoom <= 1.05, cgRect.contains(value.startLocation) {
                                previewDragKind = .seed
                            } else if zoom > 1.05, hypot(value.translation.width, value.translation.height) >= 8 {
                                previewDragKind = .pan
                                panStartX = panX
                                panStartY = panY
                            }
                        }
                        let normX = min(1, max(0, (Double(value.location.x) - rect.x) / rect.width))
                        let normY = min(1, max(0, (Double(value.location.y) - rect.y) / rect.height))
                        switch previewDragKind {
                        case .track(let trackId):
                            let pt = AnglePoint(x: normX, y: normY)
                            previewFocusNorm = pt
                            onDragTrack(trackId, pt)
                        case .plumb:
                            onDragPlumb(normX, normY)
                        case .seed:
                            previewFocusNorm = AnglePoint(x: normX, y: normY)
                        case .pan:
                            let clamped = AngleViewportTransform.clampedPan(
                                panX: panStartX + Double(value.translation.width),
                                panY: panStartY + Double(value.translation.height),
                                fitted: transform.fittedRect,
                                zoom: zoom
                            )
                            panX = clamped.x
                            panY = clamped.y
                        case nil:
                            break
                        }
                    }
                    .onEnded { value in
                        defer {
                            previewDragKind = nil
                            previewFocusNorm = nil
                            previewDragActive = false
                            if !pinching {
                                didPinchInGesture = false
                            }
                        }
                        guard !pinching, !didPinchInGesture,
                              presented.index == index, cgRect.width > 0, cgRect.height > 0 else { return }
                        let moved = hypot(value.translation.width, value.translation.height)
                        let shouldPlace: Bool
                        if case .seed = previewDragKind {
                            shouldPlace = cgRect.contains(value.location)
                        } else if previewDragKind == nil && moved < 8 {
                            shouldPlace = cgRect.contains(value.location)
                        } else {
                            shouldPlace = false
                        }
                        if shouldPlace {
                            let normX = min(1, max(0, (Double(value.location.x) - rect.x) / rect.width))
                            let normY = min(1, max(0, (Double(value.location.y) - rect.y) / rect.height))
                            let pt = AnglePoint(x: normX, y: normY)
                            if trackPointMode {
                                onSeedTrack(pt)
                            } else {
                                onDirectTap(pt)
                            }
                        }
                    }
            )
            .focalPinch(
                onBegan: { _ in
                    pinching = true
                    didPinchInGesture = true
                    previewFocusNorm = nil
                    if case .seed = previewDragKind { previewDragKind = nil }
                    if case .pan = previewDragKind { previewDragKind = nil }
                    pinchBaseZoom = zoom
                    pinchBasePanX = panX
                    pinchBasePanY = panY
                },
                onChanged: { pinch in
                    let result = AngleViewportTransform.anchoredPinch(
                        startZoom: pinchBaseZoom > 0 ? pinchBaseZoom : zoom,
                        proposedZoom: (pinchBaseZoom > 0 ? pinchBaseZoom : zoom) * Double(pinch.scale),
                        startPanX: pinchBasePanX,
                        startPanY: pinchBasePanY,
                        startFocalX: Double(pinch.startLocation.x),
                        startFocalY: Double(pinch.startLocation.y),
                        currentFocalX: Double(pinch.currentLocation.x),
                        currentFocalY: Double(pinch.currentLocation.y),
                        fitted: transform.fittedRect,
                        maxZoom: 6.0
                    )
                    zoom = result.zoom
                    panX = result.panX
                    panY = result.panY
                },
                onEnded: { _ in
                    pinchBaseZoom = 0
                    pinching = false
                    if !previewDragActive {
                        didPinchInGesture = false
                    }
                }
            )
        }
    }

    private func loupeAlignment(for focus: AnglePoint?) -> Alignment {
        guard let focus else { return .topTrailing }
        return (focus.x > 0.62 && focus.y < 0.42) ? .topLeading : .topTrailing
    }

    private func pausedIndex() -> Int {
        guard playing, let time = playback.pause() else { return index }
        return playback.navigationIndex(for: time, in: manifest) ?? liveIndex
    }

    private func seek(_ target: Int) {
        if playing { _ = playback.pause() }
        select(min(last, max(0, target)))
    }

    private func toggle() {
        if playing {
            select(pausedIndex())
        } else {
            liveIndex = index == last ? 0 : index
            guard manifest.frames.indices.contains(liveIndex) else { return }
            playback.play(from: manifest.frames[liveIndex].time)
        }
    }
}

private struct SmartPreviewLoupe: View {
    let image: UIImage
    let displayedRect: CGRect
    let focusCanvas: CGPoint
    let accent: Color
    var diameter: CGFloat = 112
    var factor: CGFloat = 2.6

    var body: some View {
        let rectWidth = displayedRect.width * factor
        let rectHeight = displayedRect.height * factor
        let originX = diameter / 2 - (focusCanvas.x - displayedRect.minX) * factor
        let originY = diameter / 2 - (focusCanvas.y - displayedRect.minY) * factor
        ZStack {
            Color.black
            Image(uiImage: image)
                .resizable()
                .frame(width: rectWidth, height: rectHeight)
                .position(x: originX + rectWidth / 2, y: originY + rectHeight / 2)
            Rectangle().fill(accent.opacity(0.75)).frame(width: 1, height: diameter)
            Rectangle().fill(accent.opacity(0.75)).frame(width: diameter, height: 1)
            Circle().stroke(accent, lineWidth: 1.5).frame(width: 14, height: 14)
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
        .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 2))
        .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
        .accessibilityHidden(true)
    }
}
#endif
