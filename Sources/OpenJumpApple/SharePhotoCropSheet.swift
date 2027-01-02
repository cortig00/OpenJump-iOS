#if os(iOS)
import OpenJumpCore
import SwiftUI
import UIKit

/// Single image item editable inside `SharePhotoCropSheet`.
struct SharePhotoCropItem: Identifiable {
    let id: String
    let title: String
    let image: UIImage
    var sourceSize: CGSize? = nil
    var angles: [OpenJumpCore.Angle] = []
    var angleFormula: AngleReadingFormula = .direct
    var referenceOverlay: AngleReferenceOverlay? = nil
}

/// Full-screen, non-scrolling dark framing editor inspired by iOS Photos.
/// Shows the full dimmed photo behind a bright cutout matching the exact target
/// aspect ratio on the share card so vertical/horizontal pans and focal pinches
/// never collide with a `ScrollView` or sheet pull-to-dismiss gesture.
struct SharePhotoCropSheet: View {
    let items: [SharePhotoCropItem]
    let targetAspectRatio: CGFloat
    let showFeetPreset: Bool
    let language: AppLanguage
    let locale: Locale
    let accent: Color
    let onApply: ([String: ShareCardPhotoCrop], Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String
    @State private var draftCrops: [String: ShareCardPhotoCrop]
    @State private var syncAll: Bool
    @State private var isPinching = false
    @State private var didPinchInGesture = false
    @State private var dragActive = false
    @State private var pinchStartCrop: ShareCardPhotoCrop? = nil
    @State private var dragStartCrop: ShareCardPhotoCrop? = nil

    init(
        items: [SharePhotoCropItem],
        targetAspectRatio: CGFloat,
        showFeetPreset: Bool,
        language: AppLanguage,
        locale: Locale,
        accent: Color,
        initialCrops: [String: ShareCardPhotoCrop],
        initialSyncAll: Bool,
        onApply: @escaping ([String: ShareCardPhotoCrop], Bool) -> Void
    ) {
        self.items = items
        self.targetAspectRatio = targetAspectRatio
        self.showFeetPreset = showFeetPreset
        self.language = language
        self.locale = locale
        self.accent = accent
        self.onApply = onApply
        _selectedID = State(initialValue: items.first?.id ?? "")
        // Open ready to pan/pinch immediately instead of jumping from `.fit`
        // to `.fill` on the first touch. Cancelling preserves the caller's `.fit`.
        var prepared = initialCrops
        for item in items {
            if prepared[item.id] == nil || prepared[item.id]?.mode == .fit {
                prepared[item.id] = .fillCenter
            }
        }
        _draftCrops = State(initialValue: prepared)
        _syncAll = State(initialValue: initialSyncAll)
    }

    private var activeItem: SharePhotoCropItem? {
        items.first { $0.id == selectedID } ?? items.first
    }

    private var activeCrop: ShareCardPhotoCrop {
        guard let id = activeItem?.id else { return .fillCenter }
        return draftCrops[id] ?? .fillCenter
    }

    private var zoomSliderBinding: Binding<Double> {
        Binding(
            get: { activeCrop.mode == .fill ? activeCrop.zoom : 1.0 },
            set: { newValue in
                let base = activeCrop.mode == .fill ? activeCrop : .fillCenter
                updateActiveCrop(
                    ShareCardPhotoCrop(
                        mode: .fill,
                        zoom: newValue,
                        focusX: base.focusX,
                        focusY: base.focusY
                    )
                )
            }
        )
    }

    private func updateActiveCrop(_ next: ShareCardPhotoCrop) {
        guard let activeID = activeItem?.id else { return }
        if syncAll && items.count > 1 {
            for item in items {
                draftCrops[item.id] = next
            }
        } else {
            draftCrops[activeID] = next
        }
    }

    private func cropFrame(in size: CGSize) -> CGRect {
        let insetX: CGFloat = 20
        let insetY: CGFloat = 20
        let availW = max(size.width - insetX * 2, 1)
        let availH = max(size.height - insetY * 2, 1)
        let aspect = max(targetAspectRatio, 0.2)
        let frameW: CGFloat
        let frameH: CGFloat
        if availW / availH > aspect {
            frameH = availH
            frameW = frameH * aspect
        } else {
            frameW = availW
            frameH = frameW / aspect
        }
        return CGRect(
            x: (size.width - frameW) / 2,
            y: (size.height - frameH) / 2,
            width: frameW,
            height: frameH
        )
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                if items.count > 1 {
                    Picker("", selection: $selectedID) {
                        ForEach(items) { item in
                            Text(verbatim: item.title).tag(item.id)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                    .accessibilityIdentifier("share.crop.photoPicker")
                }

                if let item = activeItem {
                    cropStage(for: item)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                bottomDock
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: syncAll) { enabled in
            if enabled, items.count > 1 {
                let current = activeCrop
                for item in items {
                    draftCrops[item.id] = current
                }
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button(AppText.string("common.cancel", language: language)) {
                dismiss()
            }
            .foregroundStyle(.white.opacity(0.9))
            .frame(minWidth: 64, minHeight: 44, alignment: .leading)
            .accessibilityIdentifier("share.crop.cancel")

            Spacer()

            Text(AppText.string("share.crop.title", language: language))
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(1)

            Spacer()

            Button {
                onApply(draftCrops, syncAll)
                dismiss()
            } label: {
                Text(AppText.string("common.done", language: language))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 34)
                    .background(accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .frame(minWidth: 64, minHeight: 44, alignment: .trailing)
            .accessibilityIdentifier("share.crop.apply")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private func cropStage(for item: SharePhotoCropItem) -> some View {
        let imgW = max(Double(item.sourceSize?.width ?? item.image.size.width), 1)
        let imgH = max(Double(item.sourceSize?.height ?? item.image.size.height), 1)
        let hasOverlay = (item.referenceOverlay?.isActive == true) || !item.angles.isEmpty

        return GeometryReader { proxy in
            let frameRect = cropFrame(in: proxy.size)
            let cell = ShareCardPhotoRect(
                x: Double(frameRect.minX),
                y: Double(frameRect.minY),
                width: Double(frameRect.width),
                height: Double(frameRect.height)
            )
            let drawRect = ShareCardPhotoLayout.drawRect(
                imageWidth: imgW,
                imageHeight: imgH,
                cell: cell,
                crop: activeCrop
            )
            let cgRect = CGRect(
                x: drawRect.x,
                y: drawRect.y,
                width: drawRect.width,
                height: drawRect.height
            )
            let localRect = cgRect.offsetBy(dx: -frameRect.minX, dy: -frameRect.minY)
            let coverScale = max(frameRect.width / imgW, frameRect.height / imgH)
            let coverW = imgW * coverScale
            let coverH = imgH * coverScale

            ZStack {
                Color.black

                if activeCrop.mode == .fit {
                    ZStack {
                        Image(uiImage: item.image)
                            .resizable()
                            .frame(width: coverW, height: coverH)
                            .position(x: frameRect.width / 2, y: frameRect.height / 2)
                        Color.black.opacity(0.58)
                        Image(uiImage: item.image)
                            .resizable()
                            .frame(width: localRect.width, height: localRect.height)
                            .position(x: localRect.midX, y: localRect.midY)
                            .overlay(
                                Rectangle()
                                    .stroke(Color.white.opacity(0.28), lineWidth: 1)
                                    .frame(width: localRect.width, height: localRect.height)
                                    .position(x: localRect.midX, y: localRect.midY)
                            )
                    }
                    .frame(width: frameRect.width, height: frameRect.height)
                    .clipped()
                    .position(x: frameRect.midX, y: frameRect.midY)
                    .allowsHitTesting(false)
                } else {
                    // Render the full photo across the whole stage so anatomy
                    // outside the crop frame remains visible while dragging.
                    Image(uiImage: item.image)
                        .resizable()
                        .frame(width: cgRect.width, height: cgRect.height)
                        .position(x: cgRect.midX, y: cgRect.midY)
                        .allowsHitTesting(false)
                }

                // Dimmed cutout mask leaving the exact card window bright.
                cutoutMask(stageSize: proxy.size, cropRect: frameRect, cornerRadius: 12)
                    .fill(Color.black.opacity(0.62), style: FillStyle(eoFill: true))
                    .allowsHitTesting(false)

                if hasOverlay {
                    Canvas { context, size in
                        if let overlay = item.referenceOverlay, overlay.isActive {
                            AngleReferenceOverlayDrawing.draw(
                                context: context,
                                displayedRect: localRect,
                                overlay: overlay,
                                accent: accent
                            )
                        }
                        if !item.angles.isEmpty {
                            AngleCanvasDrawing.draw(
                                context: context,
                                size: size,
                                angles: item.angles,
                                selectedAngleId: nil,
                                sourceSize: CGSize(width: imgW, height: imgH),
                                displayedRect: localRect
                            ) { angle in
                                AngleClinicalMath.evaluate(angle: angle, formula: item.angleFormula).map {
                                    $0.displayDegrees.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + "°"
                                }
                            }
                        }
                    }
                    .frame(width: frameRect.width, height: frameRect.height)
                    .clipped()
                    .position(x: frameRect.midX, y: frameRect.midY)
                    .allowsHitTesting(false)
                }

                // Rule-of-thirds grid, crisp crop border, and corner accents.
                ruleOfThirdsGrid(opacity: (isPinching || dragActive) ? 0.48 : 0.18)
                    .frame(width: frameRect.width, height: frameRect.height)
                    .position(x: frameRect.midX, y: frameRect.midY)
                    .allowsHitTesting(false)

                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke((isPinching || dragActive) ? accent : Color.white.opacity(0.9), lineWidth: 1.5)
                    .frame(width: frameRect.width, height: frameRect.height)
                    .position(x: frameRect.midX, y: frameRect.midY)
                    .allowsHitTesting(false)

                cornerBrackets(in: frameRect, cornerRadius: 12)
                    .allowsHitTesting(false)

                if activeCrop.mode == .fill && activeCrop.zoom > 1.02 {
                    Text(verbatim: String(format: "%.1f×", locale: locale, activeCrop.zoom))
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.72), in: Capsule())
                        .position(x: frameRect.maxX - 30, y: frameRect.minY + 18)
                        .allowsHitTesting(false)
                }

                // Unobstructed full-stage drag gesture.
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { value in
                                guard !isPinching, !didPinchInGesture else { return }
                                if !dragActive {
                                    dragActive = true
                                    dragStartCrop = activeCrop
                                }
                                let start = dragStartCrop ?? activeCrop
                                let next = ShareCardPhotoLayout.panned(
                                    crop: start,
                                    deltaX: Double(value.translation.width),
                                    deltaY: Double(value.translation.height),
                                    imageWidth: imgW,
                                    imageHeight: imgH,
                                    cell: cell
                                )
                                updateActiveCrop(next)
                            }
                            .onEnded { _ in
                                dragActive = false
                                dragStartCrop = nil
                                if !isPinching {
                                    didPinchInGesture = false
                                }
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.easeOut(duration: 0.18)) {
                            if activeCrop.mode == .fill && activeCrop.zoom > 1.2 {
                                updateActiveCrop(
                                    ShareCardPhotoCrop(
                                        mode: .fill,
                                        zoom: 1.0,
                                        focusX: activeCrop.focusX,
                                        focusY: activeCrop.focusY
                                    )
                                )
                            } else {
                                let base = activeCrop.mode == .fill ? activeCrop : .fillCenter
                                updateActiveCrop(
                                    ShareCardPhotoCrop(
                                        mode: .fill,
                                        zoom: 2.5,
                                        focusX: base.focusX,
                                        focusY: base.focusY
                                    )
                                )
                            }
                        }
                    }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .contentShape(Rectangle())
            .focalPinch(
                onBegan: { _ in
                    if dragActive {
                        if let start = dragStartCrop {
                            updateActiveCrop(start)
                        }
                        dragStartCrop = nil
                        didPinchInGesture = true
                    }
                    isPinching = true
                    pinchStartCrop = activeCrop
                },
                onChanged: { pinch in
                    let start = pinchStartCrop ?? activeCrop
                    let next = ShareCardPhotoLayout.anchoredPinch(
                        startCrop: start,
                        scale: Double(pinch.scale),
                        startFocalX: Double(pinch.startLocation.x),
                        startFocalY: Double(pinch.startLocation.y),
                        currentFocalX: Double(pinch.currentLocation.x),
                        currentFocalY: Double(pinch.currentLocation.y),
                        imageWidth: imgW,
                        imageHeight: imgH,
                        cell: cell
                    )
                    updateActiveCrop(next)
                },
                onEnded: { _ in
                    isPinching = false
                    pinchStartCrop = nil
                    if !dragActive {
                        didPinchInGesture = false
                    }
                }
            )
        }
        .accessibilityIdentifier("share.crop.stage")
    }

    private func cutoutMask(stageSize: CGSize, cropRect: CGRect, cornerRadius: CGFloat) -> Path {
        var path = Path()
        path.addRect(CGRect(origin: .zero, size: stageSize))
        path.addRoundedRect(in: cropRect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius))
        return path
    }

    private func ruleOfThirdsGrid(opacity: Double) -> some View {
        Canvas { context, size in
            var path = Path()
            for i in 1...2 {
                let x = size.width * CGFloat(i) / 3.0
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                let y = size.height * CGFloat(i) / 3.0
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(path, with: .color(.white.opacity(opacity)), lineWidth: 0.75)
        }
    }

    private func cornerBrackets(in rect: CGRect, cornerRadius: CGFloat) -> some View {
        Canvas { context, _ in
            let len: CGFloat = min(18, min(rect.width, rect.height) * 0.22)
            let r = min(cornerRadius, len * 0.65)
            var path = Path()
            // Top-left
            path.move(to: CGPoint(x: rect.minX, y: rect.minY + len))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX + len, y: rect.minY))
            // Top-right
            path.move(to: CGPoint(x: rect.maxX - len, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + len))
            // Bottom-left
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY - len))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r))
            path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.maxY), control: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + len, y: rect.maxY))
            // Bottom-right
            path.move(to: CGPoint(x: rect.maxX - len, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY - r), control: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - len))
            context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
    }

    private var bottomDock: some View {
        VStack(spacing: 10) {
            Text(AppText.string("share.crop.hint", language: language))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)

            if items.count > 1 {
                Toggle(
                    AppText.string("share.crop.syncBoth", language: language),
                    isOn: $syncAll
                )
                .font(.subheadline)
                .foregroundStyle(.white)
                .tint(accent)
                .accessibilityIdentifier("share.crop.syncBoth")
            }

            zoomControlRow

            presetRow
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.92))
    }

    private var presetRow: some View {
        HStack(spacing: 8) {
            presetButton(
                title: AppText.string("share.crop.preset.full", language: language),
                symbol: "arrow.down.right.and.arrow.up.left",
                isActive: activeCrop.mode == .fit,
                identifier: "share.crop.preset.full"
            ) {
                updateActiveCrop(.fit)
            }
            presetButton(
                title: AppText.string("share.crop.preset.fill", language: language),
                symbol: "aspectratio",
                isActive: activeCrop.mode == .fill && abs(activeCrop.zoom - 1.0) < 0.05,
                identifier: "share.crop.preset.fill"
            ) {
                updateActiveCrop(.fillCenter)
            }
            if showFeetPreset {
                presetButton(
                    title: AppText.string("share.crop.preset.feet", language: language),
                    symbol: "figure.walk",
                    isActive: activeCrop.mode == .fill
                        && abs(activeCrop.zoom - ShareCardPhotoCrop.feet.zoom) < 0.08
                        && abs(activeCrop.focusY - ShareCardPhotoCrop.feet.focusY) < 0.08,
                    identifier: "share.crop.preset.feet"
                ) {
                    updateActiveCrop(.feet)
                }
            }
        }
    }

    private func presetButton(
        title: String,
        symbol: String,
        isActive: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.16)) {
                action()
            }
        } label: {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 40)
                .foregroundStyle(isActive ? Color.black : Color.white)
                .background(
                    isActive ? accent : Color.white.opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private var zoomControlRow: some View {
        HStack(spacing: 10) {
            Button {
                let base = activeCrop.mode == .fill ? activeCrop : .fillCenter
                let nextZoom = max(ShareCardPhotoCrop.minZoom, base.zoom - 0.5)
                updateActiveCrop(
                    ShareCardPhotoCrop(mode: .fill, zoom: nextZoom, focusX: base.focusX, focusY: base.focusY)
                )
            } label: {
                Image(systemName: "minus.magnifyingglass")
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("share.crop.zoomOut")

            Slider(value: zoomSliderBinding, in: ShareCardPhotoCrop.minZoom...ShareCardPhotoCrop.maxZoom)
                .tint(accent)
                .accessibilityIdentifier("share.crop.zoomSlider")

            Button {
                let base = activeCrop.mode == .fill ? activeCrop : .fillCenter
                let nextZoom = min(ShareCardPhotoCrop.maxZoom, base.zoom + 0.5)
                updateActiveCrop(
                    ShareCardPhotoCrop(mode: .fill, zoom: nextZoom, focusX: base.focusX, focusY: base.focusY)
                )
            } label: {
                Image(systemName: "plus.magnifyingglass")
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("share.crop.zoomIn")
        }
    }
}
#endif
