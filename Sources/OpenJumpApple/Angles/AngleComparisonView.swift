#if os(iOS)
import SwiftUI
import OpenJumpCore

struct AngleReviewFrame: Identifiable {
    let id: String
    let frameIndex: Int
    let image: UIImage
    let size: CGSize
    let angles: [OpenJumpCore.Angle]
    let ptsUs: Int64?

    init(
        id: String,
        frameIndex: Int,
        image: UIImage,
        size: CGSize,
        angles: [OpenJumpCore.Angle],
        ptsUs: Int64? = nil
    ) {
        self.id = id
        self.frameIndex = frameIndex
        self.image = image
        self.size = size
        self.angles = angles
        self.ptsUs = ptsUs
    }
}

struct AngleComparisonView: View {
    let frames: [AngleReviewFrame]
    let formula: AngleReadingFormula
    let language: AppLanguage
    @Environment(\.locale) private var locale
    @Environment(\.openJumpAccent) private var accent
    @State private var left = 0
    @State private var right = 1
    @State private var overlay = false
    @State private var opacity = 0.5
    @State private var zoom: CGFloat = 1
    @State private var lastZoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var lastPan: CGSize = .zero
    @State private var isPinching = false
    @State private var didPinchInGesture = false
    @State private var dragActive = false
    @State private var alignmentDragStart: CGSize? = nil
    @State private var pinchPaneOrigin: CGPoint = .zero
    @State private var pinchPaneSize: CGSize = .zero
    @State private var alignment = CGSize.zero
    @State private var previewSize = CGSize(width: 360, height: 270)
    @State private var selectedName: String?
    @State private var export: UIImage?

    private var safeLeft: Int {
        guard !frames.isEmpty else { return 0 }
        return min(max(0, left), frames.count - 1)
    }

    private var safeRight: Int {
        guard frames.count >= 2 else { return safeLeft }
        let clamped = min(max(0, right), frames.count - 1)
        if clamped != safeLeft { return clamped }
        return safeLeft == 0 ? 1 : 0
    }

    private var names: [String] {
        Array(Set(frames.flatMap { $0.angles.map(\.name) })).sorted()
    }

    private var series: [AngleWorkspace.Observation] {
        guard let name = selectedName ?? names.first else { return [] }
        let rows: [(Int, String, Double)] = frames.flatMap { frame in
            frame.angles.compactMap { angle in
                guard let reading = AngleClinicalMath.evaluate(angle: angle, formula: formula) else { return nil }
                return (frame.frameIndex, angle.name, reading.displayDegrees)
            }
        }
        return AngleWorkspace.observations(rows, named: name)
    }

    private func degrees(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + "°"
    }

    private func picker(_ selection: Binding<Int>, activeIndex: Int, excluding other: Int) -> some View {
        Menu {
            ForEach(frames.indices, id: \.self) { i in
                Button("#\(frames[i].frameIndex + 1)") { selection.wrappedValue = i }
                    .disabled(i == other)
            }
        } label: {
            HStack {
                Text(verbatim: "#\(frames[activeIndex].frameIndex + 1)")
                if let observation = series.first(where: { $0.index == frames[activeIndex].frameIndex }) {
                    Text(verbatim: degrees(observation.degrees)).bold()
                }
                Image(systemName: "chevron.down").font(.caption2)
            }
            .font(.subheadline.monospacedDigit())
            .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private func paneMetrics(in container: CGSize, at point: CGPoint) -> (origin: CGPoint, size: CGSize) {
        if overlay {
            return (.zero, container)
        }
        let paneW = max(1, (container.width - 2) / 2)
        let isRight = point.x >= container.width / 2
        return (
            CGPoint(x: isRight ? paneW + 2 : 0, y: 0),
            CGSize(width: paneW, height: max(1, container.height))
        )
    }

    private func currentPaneSize(in container: CGSize) -> CGSize {
        if overlay {
            return container
        }
        return CGSize(width: max(1, (container.width - 2) / 2), height: max(1, container.height))
    }

    private func clampedPan(_ proposed: CGSize, zoom: CGFloat, paneSize: CGSize) -> CGSize {
        guard zoom > 1.02, paneSize.width > 0, paneSize.height > 0 else { return .zero }
        let clamped = AngleViewportTransform.clampedPan(
            panX: Double(proposed.width),
            panY: Double(proposed.height),
            fitted: (x: 0, y: 0, width: Double(paneSize.width), height: Double(paneSize.height)),
            zoom: Double(zoom)
        )
        return CGSize(width: clamped.x, height: clamped.y)
    }

    private func resetZoomOnly() {
        zoom = 1
        lastZoom = 1
        pan = .zero
        lastPan = .zero
    }

    private func resetViewport() {
        alignment = .zero
        resetZoomOnly()
    }

    @ViewBuilder private func annotatedLayer(_ frame: AngleReviewFrame, opaqueBackground: Bool = true) -> some View {
        if let geometry = try? VideoPresentationGeometry(width: Int(frame.size.width), height: Int(frame.size.height)) {
            GeometryReader { proxy in
                let transform = AngleViewportTransform(geometry: geometry, canvasWidth: proxy.size.width,
                    canvasHeight: proxy.size.height, zoom: 1, panX: 0, panY: 0)
                ZStack {
                    if opaqueBackground { Color.black } else { Color.clear }
                    Image(uiImage: frame.image).resizable().scaledToFit()
                    Canvas { context, size in
                        AngleCanvasDrawing.draw(context: context, size: size, angles: frame.angles,
                            selectedAngleId: nil, transform: transform) { angle in
                            AngleClinicalMath.evaluate(angle: angle, formula: formula).map { degrees($0.displayDegrees) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var previewContent: some View {
        if overlay {
            ZStack {
                annotatedLayer(frames[safeLeft], opaqueBackground: true)
                annotatedLayer(frames[safeRight], opaqueBackground: false)
                    .opacity(opacity)
                    .offset(alignment)
            }
            .scaleEffect(zoom)
            .offset(pan)
            .clipped()
        } else {
            HStack(spacing: 2) {
                annotatedLayer(frames[safeLeft], opaqueBackground: true)
                    .scaleEffect(zoom)
                    .offset(pan)
                    .clipped()
                annotatedLayer(frames[safeRight], opaqueBackground: true)
                    .scaleEffect(zoom)
                    .offset(pan)
                    .clipped()
            }
        }
    }

    private var interactivePreview: some View {
        GeometryReader { proxy in
            ZStack {
                previewContent
                    .frame(width: proxy.size.width, height: proxy.size.height)

                if overlay {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 4)
                                .onChanged { value in
                                    guard !isPinching, !didPinchInGesture else { return }
                                    dragActive = true
                                    if alignmentDragStart == nil {
                                        alignmentDragStart = alignment
                                    }
                                    let start = alignmentDragStart ?? .zero
                                    let scale = max(zoom, 1)
                                    alignment = CGSize(
                                        width: start.width + value.translation.width / scale,
                                        height: start.height + value.translation.height / scale
                                    )
                                }
                                .onEnded { _ in
                                    dragActive = false
                                    alignmentDragStart = nil
                                    if !isPinching {
                                        didPinchInGesture = false
                                    }
                                }
                        )
                } else if zoom > 1.02 {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 6)
                                .onChanged { value in
                                    guard !isPinching, !didPinchInGesture, zoom > 1.02 else { return }
                                    dragActive = true
                                    pan = clampedPan(
                                        CGSize(
                                            width: lastPan.width + value.translation.width,
                                            height: lastPan.height + value.translation.height
                                        ),
                                        zoom: zoom,
                                        paneSize: currentPaneSize(in: proxy.size)
                                    )
                                }
                                .onEnded { _ in
                                    let wasPinch = didPinchInGesture
                                    dragActive = false
                                    if !isPinching {
                                        didPinchInGesture = false
                                    }
                                    guard !wasPinch else { return }
                                    if zoom <= 1.02 {
                                        resetZoomOnly()
                                    } else {
                                        lastPan = pan
                                    }
                                }
                        )
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .focalPinch(
                onBegan: { startLocation in
                    if dragActive {
                        if let start = alignmentDragStart {
                            alignment = start
                            alignmentDragStart = nil
                        }
                        if !overlay {
                            pan = lastPan
                        }
                        didPinchInGesture = true
                    }
                    isPinching = true
                    lastZoom = zoom
                    lastPan = pan
                    let metrics = paneMetrics(in: proxy.size, at: startLocation)
                    pinchPaneOrigin = metrics.origin
                    pinchPaneSize = metrics.size
                },
                onChanged: { pinch in
                    let paneSize = pinchPaneSize.width > 0 ? pinchPaneSize : currentPaneSize(in: proxy.size)
                    let result = AngleViewportTransform.anchoredPinch(
                        startZoom: Double(lastZoom),
                        proposedZoom: Double(lastZoom * pinch.scale),
                        startPanX: Double(lastPan.width),
                        startPanY: Double(lastPan.height),
                        startFocalX: Double(pinch.startLocation.x - pinchPaneOrigin.x),
                        startFocalY: Double(pinch.startLocation.y - pinchPaneOrigin.y),
                        currentFocalX: Double(pinch.currentLocation.x - pinchPaneOrigin.x),
                        currentFocalY: Double(pinch.currentLocation.y - pinchPaneOrigin.y),
                        fitted: (x: 0, y: 0, width: Double(paneSize.width), height: Double(paneSize.height)),
                        maxZoom: 6.0
                    )
                    zoom = CGFloat(result.zoom)
                    pan = CGSize(width: result.panX, height: result.panY)
                },
                onEnded: { _ in
                    isPinching = false
                    if !dragActive {
                        didPinchInGesture = false
                    }
                    if zoom <= 1.02 {
                        resetZoomOnly()
                    } else {
                        lastZoom = zoom
                        lastPan = pan
                    }
                }
            )
            .overlay(alignment: .topTrailing) {
                if zoom > 1.05 {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            resetZoomOnly()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(verbatim: String(format: "%.1f×", locale: locale, Double(zoom)))
                            Image(systemName: "arrow.counterclockwise")
                        }
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.68), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(8)
                    .accessibilityLabel(AppText.string("angles.zoomReset", language: language))
                }
            }
            .onAppear { previewSize = proxy.size }
            .onChange(of: proxy.size) { previewSize = $0 }
        }
    }

    var body: some View {
        if frames.count >= 2 {
            VStack(spacing: 8) {
                HStack {
                    picker($left, activeIndex: safeLeft, excluding: safeRight)
                    Button {
                        let old = safeLeft
                        left = safeRight
                        right = old
                    } label: {
                        Image(systemName: "arrow.left.arrow.right").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(AppText.string("angle_ref_compare", language: language))
                    picker($right, activeIndex: safeRight, excluding: safeLeft)
                }
                if let leftPts = frames[safeLeft].ptsUs,
                   let rightPts = frames[safeRight].ptsUs,
                   (leftPts > 0 || rightPts > 0) {
                    Label(
                        String(
                            format: AppText.string("angles.stopwatch.delta", language: language),
                            locale: locale,
                            AngleStopwatch.formatDelta(fromPtsUs: leftPts, toPtsUs: rightPts, locale: locale)
                        ),
                        systemImage: "stopwatch"
                    )
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(accent.opacity(0.12), in: Capsule())
                    .accessibilityIdentifier("angles.compare.deltaTime")
                }
                interactivePreview
                    .frame(height: 270)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                HStack {
                    Button { overlay.toggle() } label: {
                        Label(AppText.string("angles.overlay", language: language),
                              systemImage: overlay ? "square.stack.3d.up.fill" : "square.stack.3d.up")
                            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                            .background(overlay ? accent.opacity(0.15) : Color.secondary.opacity(0.09),
                                        in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(overlay ? .isSelected : [])
                    .accessibilityIdentifier("angles.overlay")
                    Button {
                        resetViewport()
                    } label: { Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44) }
                    .accessibilityLabel(AppText.string("angles.zoomReset", language: language))
                    Button {
                        let width = max(previewSize.width, 1)
                        let height = max(previewSize.height, 1)
                        let renderer = ImageRenderer(content: previewContent.frame(width: width, height: height).clipped())
                        renderer.scale = 3
                        export = renderer.uiImage
                    } label: { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }
                    .accessibilityLabel(AppText.string("share.button", language: language))
                }
                if overlay {
                    Slider(value: $opacity, in: 0...1)
                        .accessibilityLabel(AppText.string("angles.overlay", language: language))
                        .accessibilityIdentifier("angles.opacity")
                }
                if names.count > 1 {
                    Picker(AppText.string("angles.defaultNamePrefix", language: language),
                           selection: Binding(get: { selectedName ?? names.first ?? "" }, set: { selectedName = $0 })) {
                        ForEach(names, id: \.self) { Text(verbatim: $0).tag($0) }
                    }
                }
                if series.count > 1 { plot(series) }
            }
            .onChange(of: frames.count) { _ in
                left = safeLeft
                right = safeRight
                alignment = .zero
            }
            .onChange(of: left) { _ in alignment = .zero }
            .onChange(of: right) { _ in alignment = .zero }
            .onChange(of: overlay) { _ in
                let clamped = clampedPan(pan, zoom: zoom, paneSize: currentPaneSize(in: previewSize))
                pan = clamped
                lastPan = clamped
            }
            .sheet(isPresented: Binding(get: { export != nil }, set: { if !$0 { export = nil } })) {
                if let export { ShareActivityView(items: [export]) }
            }
        }
    }

    private func plot(_ rows: [AngleWorkspace.Observation]) -> some View {
        let low = rows.map(\.degrees).min() ?? 0
        let high = rows.map(\.degrees).max() ?? 0
        let first = rows.first?.index ?? 0
        let span = max(1, (rows.last?.index ?? 0) - first)
        return VStack(alignment: .leading, spacing: 10) {
            Text(AppText.string("angles.observed", language: language)).font(.headline)
            HStack {
                Text(verbatim: "\(degrees(low)) – \(degrees(high))")
                Spacer()
                Text(AppText.string("angles.range", language: language) + " " + degrees(high - low))
            }.font(.subheadline.monospacedDigit())
            GeometryReader { proxy in
                ForEach(rows) { row in
                    let x = Double(row.index - first) / Double(span)
                    let y = high == low ? 0.5 : (high - row.degrees) / (high - low)
                    let active = frames[safeLeft].frameIndex == row.index || frames[safeRight].frameIndex == row.index
                    Button {
                        guard let i = frames.firstIndex(where: { $0.frameIndex == row.index }), i != safeLeft else { return }
                        right = i
                    } label: {
                        Circle().fill(active ? accent : .secondary).frame(width: 12, height: 12)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("#\(row.index + 1) · \(degrees(row.degrees))")
                    .position(x: 22 + x * (proxy.size.width - 44), y: 22 + y * (proxy.size.height - 44))
                }
            }
            .frame(height: 124).background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Text(verbatim: "#\(first + 1)")
                Spacer()
                Text(verbatim: "#\(first + span + 1)")
            }.font(.caption.monospacedDigit())
        }
    }
}
#endif
