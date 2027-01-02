#if os(iOS)
import SwiftUI
import OpenJumpCore

/// Both strips use the same time axis until the user isolates a take.
struct DualVideoTimeline: View {
    typealias Slot = DualVideoNavigation.Slot
    typealias Track = DualVideoNavigation.Track

    let a: JumpVideoManifest?
    let b: JumpVideoManifest?
    let navigation: DualVideoNavigation
    let language: AppLanguage
    @Binding var zoom: Double
    let settled: Bool
    let adjust: (Slot) -> Void
    let scrub: (Slot, Int) -> Void
    let endScrub: () -> Void
    @State private var dragOrigin: DualVideoNavigation?
    @Environment(\.locale) private var locale

    private let labelWidth: CGFloat = 56
    private var linked: Bool { navigation.mode == .locked }

    var body: some View {
        let first = navigation.track(.a, zoom: zoom, centeredOn: dragOrigin)
        let second = navigation.track(.b, zoom: zoom, centeredOn: dragOrigin)
        let masterTrack = navigation.effectiveMasterSlot == .b ? (second ?? first) : (first ?? second)
        VStack(spacing: 4) {
            if linked, let master = masterTrack {
                HStack(spacing: 6) {
                    Image(systemName: a != nil && b != nil ? "link" : "clock")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                        .frame(width: labelWidth)
                        .accessibilityHidden(true)
                    TimelineRuler(anchor: master.anchor, spanUs: master.spanUs, locale: locale)
                        .equatable()
                }
                .frame(height: 16)
            }
            HStack(spacing: 6) {
                VStack(spacing: 4) {
                    if first != nil { label(.a) }
                    if second != nil { label(.b) }
                }
                VStack(spacing: 4) {
                    if let first, let a { strip(.a, manifest: a, track: first) }
                    if let second, let b { strip(.b, manifest: b, track: second) }
                }
                .overlay {
                    if linked, let master = masterTrack { cursor(master.cursor) }
                }
                .overlay {
                    TimelineInput(zoom: $zoom, move: { fraction, lower in
                        let slot: Slot = first == nil || (lower && second != nil) ? .b : .a
                        guard let track = slot == .a ? first : second else { return }
                        if dragOrigin == nil { dragOrigin = navigation }
                        scrub(slot, track.index(at: fraction))
                    }, finish: {
                        dragOrigin = nil
                        endScrub()
                    })
                    .accessibilityHidden(true)
                }
            }
        }
        .onChange(of: a?.sourceID) { _ in zoom = 1 }
        .onChange(of: b?.sourceID) { _ in zoom = 1 }
    }

    private func label(_ slot: Slot) -> some View {
        let selected = !linked && (slot == .b) == navigation.controlsB
        let isMaster = linked && a != nil && b != nil && navigation.effectiveMasterSlot == slot
        let color: Color = slot == .a ? .mint : .cyan
        let index = slot == .a ? navigation.indexA : navigation.indexB
        let key = slot == .a ? "angles.dual.mode.adjustA" : "angles.dual.mode.adjustB"
        return Button { adjust(slot) } label: {
            VStack(spacing: 1) {
                HStack(spacing: 3) {
                    if isMaster {
                        Circle()
                            .fill(color)
                            .frame(width: 5, height: 5)
                    }
                    Text(verbatim: slot == .a ? "A" : "B").font(.subheadline.bold())
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 8, weight: .semibold))
                        .opacity(0.8)
                }
                Text(verbatim: "#\(index + 1)").font(.caption2.monospacedDigit())
            }
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .frame(width: labelWidth, height: 44)
            .foregroundStyle(selected ? .black : color)
            .background(selected ? color : color.opacity(0.16), in: RoundedRectangle(cornerRadius: 7))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(color.opacity(selected ? 0 : 0.45), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!settled || a == nil || b == nil)
        .accessibilityLabel(AppText.string(key, language: language))
        .accessibilityValue("#\(index + 1)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(slot == .a ? "angles.dual.adjustA" : "angles.dual.adjustB")
    }

    private func strip(_ slot: Slot, manifest: JumpVideoManifest, track: Track) -> some View {
        let index = slot == .a ? navigation.indexA : navigation.indexB
        let active = linked || (slot == .b) == navigation.controlsB
        let name = AppText.string(slot == .a ? "angles.dual.videoA" : "angles.dual.videoB", language: language)
        return Filmstrip(manifest: manifest, clip: track.clip, color: slot == .a ? .mint : .cyan)
            .id(manifest.sourceID)
            .background(.white.opacity(0.065))
            .overlay {
                if settled, manifest.frames.count > 24, let range = track.detailRange {
                    let visible = max(0, track.clip.lowerBound)...min(1, track.clip.upperBound)
                    Filmstrip(manifest: manifest, clip: visible, color: .clear, timeRange: range)
                        .id(range)
                        .padding(.vertical, 1)
                }
            }
            .overlay {
                Canvas { context, size in
                    if let range = track.selection {
                        let x = max(0, range.lowerBound * size.width)
                        let end = min(size.width, range.upperBound * size.width)
                        if end >= x {
                            let rect = CGRect(x: x, y: 1, width: max(2, end - x), height: size.height - 2)
                            context.fill(Path(rect), with: .color(.mint.opacity(0.25)))
                            context.stroke(Path(rect), with: .color(.mint), lineWidth: 2)
                        }
                    }
                    if (0...1).contains(track.anchor) {
                        let x = track.anchor * size.width
                        context.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(.orange))
                        context.fill(Path(CGRect(x: x - 5, y: 0, width: 10, height: 6)), with: .color(.orange))
                    }
                    if let phaseEnd = track.phaseEnd, (0...1).contains(phaseEnd) {
                        let x = phaseEnd * size.width
                        context.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(.yellow))
                        context.fill(Path(CGRect(x: x - 4, y: size.height - 6, width: 8, height: 6)), with: .color(.yellow))
                    }
                }
            }
            .frame(height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .opacity(active ? 1 : 0.65)
            .overlay { if !linked { cursor(track.cursor) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name + " · " + AppText.string("jumps.playback.scrub", language: language))
            .accessibilityValue("\(index + 1) / \(manifest.frames.count)")
            .accessibilityIdentifier(slot == .a ? "angles.dual.timelineA" : "angles.dual.timelineB")
            .accessibilityAdjustableAction { direction in
                let current = linked ? navigation.activeIndex : index
                scrub(slot, current + (direction == .increment ? 1 : -1))
                endScrub()
            }
    }

    private func cursor(_ fraction: Double) -> some View {
        GeometryReader { proxy in
            Capsule()
                .fill(.white)
                .frame(width: 3)
                .shadow(color: .black, radius: 2)
                .offset(x: max(0, min(proxy.size.width - 3, proxy.size.width * fraction - 1.5)))
        }
        .allowsHitTesting(false)
    }
}

/// Label elapsed seconds relative to the same event as the 0 s button.
private struct TimelineRuler: View, Equatable {
    let anchor: Double
    let spanUs: Double
    let locale: Locale

    var body: some View {
        Canvas { context, size in
            let seconds = spanUs / 1_000_000
            let spacing = max(0.001, seconds * 64 / max(1, size.width))
            let unit = pow(10.0, floor(log10(spacing)))
            let step = ([1.0, 2, 5, 10].first { $0 * unit >= spacing } ?? 10) * unit
            let precision = max(0, -Int(floor(log10(step))))
            let interval = step / seconds / 4
            let first = ceil(-anchor / interval)
            for i in 0...Int(ceil(1 / interval)) {
                let tick = first + Double(i)
                let x = (anchor + tick * interval) * size.width
                guard x <= size.width else { break }
                let major = tick.truncatingRemainder(dividingBy: 4) == 0
                let height: CGFloat = major ? 6 : 3
                let mark = CGRect(x: x, y: size.height - height, width: 1, height: height)
                context.fill(Path(mark), with: .color(.white.opacity(0.5)))
                guard major else { continue }
                let time = tick == 0 ? 0.0 : tick * step / 4
                let label = Text(verbatim: String(format: "%.*f s", locale: locale, precision, time))
                    .font(.system(size: 10).monospacedDigit()).foregroundColor(.white.opacity(0.8))
                let alignment: UnitPoint = x < 27 ? .topLeading : (x > size.width - 27 ? .topTrailing : .top)
                context.draw(label, at: CGPoint(x: x, y: 0), anchor: alignment)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Keep static thumbnail drawing independent of playhead updates. The visible
/// region is bounded by the view even for a very long secondary recording.
private struct Filmstrip: View {
    let manifest: JumpVideoManifest
    let clip: ClosedRange<Double>
    let color: Color
    var timeRange: ClosedRange<Double> = 0...1
    @State private var thumbnails: [Int: UIImage] = [:]

    var body: some View {
        FilmstripCanvas(
            sampleCount: TimelineThumbnails.count(for: manifest),
            clip: clip,
            color: color,
            thumbnails: thumbnails
        )
        .equatable()
        .modifier(TimelineThumbnails(manifest: manifest, timeRange: timeRange, thumbnails: $thumbnails))
    }
}

private struct FilmstripCanvas: View, Equatable {
    let sampleCount: Int
    let clip: ClosedRange<Double>
    let color: Color
    let thumbnails: [Int: UIImage]

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.sampleCount == rhs.sampleCount
            && lhs.clip == rhs.clip
            && lhs.color == rhs.color
            && lhs.thumbnails.count == rhs.thumbnails.count
            && lhs.thumbnails.allSatisfy { key, image in rhs.thumbnails[key] === image }
    }

    var body: some View {
        Canvas { context, size in
            let left = clip.lowerBound * size.width
            let width = max(2, (clip.upperBound - clip.lowerBound) * size.width)
            let start = max(0, left)
            let end = min(size.width, left + width)
            guard end > start else { return }
            let bounds = CGRect(x: start, y: 0, width: end - start, height: size.height)
            context.fill(Path(bounds), with: .color(color.opacity(0.16)))
            if sampleCount > 0 {
                let count = max(1, (width / 48).rounded())
                let step = width / count
                let last = sampleCount - 1
                let first = max(0, floor((start - left) / step))
                for offset in 0...Int(ceil(size.width / step)) {
                    let tile = first + Double(offset)
                    let x = left + tile * step
                    guard tile < count && x < end else { break }
                    let sample = min(last, max(0, Int(((tile + 0.5) / count * Double(last)).rounded())))
                    if let image = thumbnails[sample], image.size.width > 0, image.size.height > 0 {
                        var cell = context
                        let rect = CGRect(x: x, y: 0, width: step, height: size.height)
                        cell.clip(to: Path(rect))
                        let scale = max(step / image.size.width, size.height / image.size.height)
                        let w = image.size.width * scale
                        let h = image.size.height * scale
                        let destination = CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
                        cell.draw(Image(uiImage: image), in: destination)
                    }
                }
            }
            context.stroke(Path(bounds.insetBy(dx: 0.5, dy: 0.5)), with: .color(color), lineWidth: 1)
        }
    }
}

/// One surface lets a pinch span both rows. A drag stays with the row where
/// the finger landed even when it travels vertically into the other strip.
private struct TimelineInput: UIViewRepresentable {
    @Binding var zoom: Double
    let move: (Double, Bool) -> Void
    let finish: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let input = context.coordinator
        let pan = UIPanGestureRecognizer(target: input, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(UITapGestureRecognizer(target: input, action: #selector(Coordinator.tap(_:))))
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: input, action: #selector(Coordinator.pinch(_:))))
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        view.isUserInteractionEnabled = isEnabled
        context.coordinator.input = self
    }

    final class Coordinator: NSObject {
        var input: TimelineInput
        private var lower = false
        private var initialZoom = 1.0

        init(_ input: TimelineInput) { self.input = input }

        @objc func tap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view, view.bounds.width > 0 else { return }
            let point = gesture.location(in: view)
            input.move(point.x / view.bounds.width, point.y > view.bounds.midY)
            input.finish()
        }

        @objc func pan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view, view.bounds.width > 0 else { return }
            let point = gesture.location(in: view)
            switch gesture.state {
            case .began:
                lower = point.y - gesture.translation(in: view).y > view.bounds.midY
                fallthrough
            case .changed:
                input.move(point.x / view.bounds.width, lower)
            case .ended:
                input.move(point.x / view.bounds.width, lower)
                input.finish()
            case .cancelled, .failed:
                input.finish()
            default: break
            }
        }

        @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
            if gesture.state == .began { initialZoom = input.zoom }
            input.zoom = min(12, max(1, initialZoom * gesture.scale))
        }
    }
}
#endif
