import Foundation

/// Pan fractions are relative to the pane, so resizing a window does not
/// transfer a translation (or a pinch) from one video to the other.
public struct DualVideoViewports: Sendable {
    public struct Viewport: Sendable {
        public private(set) var zoom: CGFloat = 1
        private var displacement = CGSize.zero
        public var mirrored: Bool = false

        public init() {}

        public func offset(in size: CGSize) -> CGSize {
            CGSize(width: displacement.width * size.width, height: displacement.height * size.height)
        }

        public var isIdentity: Bool { zoom == 1 && displacement == .zero }
        public var hasAnyTransform: Bool { !isIdentity || mirrored }

        public mutating func toggleMirror() {
            mirrored.toggle()
        }

        public mutating func resetZoomAndPan() {
            zoom = 1
            displacement = .zero
        }

        public mutating func copyZoomAndPan(from other: Viewport) {
            zoom = other.zoom
            displacement = other.displacement
        }

        public mutating func pinch(scale: CGFloat, start: CGPoint, current: CGPoint, in size: CGSize) {
            guard size.width > 0, size.height > 0 else { return }
            let pan = offset(in: size)
            let result = AngleViewportTransform.anchoredPinch(
                startZoom: zoom, proposedZoom: zoom * scale,
                startPanX: pan.width, startPanY: pan.height,
                startFocalX: start.x, startFocalY: start.y,
                currentFocalX: current.x, currentFocalY: current.y,
                fitted: (0, 0, size.width, size.height)
            )
            zoom = result.zoom
            displacement = CGSize(width: result.panX / size.width, height: result.panY / size.height)
        }

        public mutating func move(by delta: CGSize, in size: CGSize) {
            guard size.width > 0, size.height > 0 else { return }
            let pan = offset(in: size)
            let result = AngleViewportTransform.clampedPan(
                panX: pan.width + delta.width, panY: pan.height + delta.height,
                fitted: (0, 0, size.width, size.height), zoom: zoom
            )
            displacement = CGSize(width: result.x / size.width, height: result.y / size.height)
        }

        fileprivate mutating func setAlignment(zoom rawZoom: CGFloat, pan: CGSize, in size: CGSize) {
            let clamped = CGFloat(AngleViewportTransform.clampedZoom(Double(rawZoom)))
            zoom = clamped
            let clampedPan = AngleViewportTransform.clampedPan(
                panX: Double(pan.width), panY: Double(pan.height),
                fitted: (0, 0, Double(size.width), Double(size.height)),
                zoom: Double(clamped)
            )
            displacement = CGSize(width: clampedPan.x / size.width, height: clampedPan.y / size.height)
        }
    }

    private var a = Viewport()
    private var b = Viewport()

    public init() {}

    public subscript(_ slot: DualVideoNavigation.Slot) -> Viewport {
        get { slot == .a ? a : b }
        set { if slot == .a { a = newValue } else { b = newValue } }
    }

    public mutating func swapSlots() {
        swap(&a, &b)
    }

    /// Scales and translates whichever clip has the shorter reference span so
    /// `(a1, a2)` and `(b1, b2)` match in screen space while preserving mirrors.
    @discardableResult
    public mutating func alignByTwoPoints(
        a1: CGPoint, a2: CGPoint,
        b1: CGPoint, b2: CGPoint,
        in size: CGSize
    ) -> Bool {
        guard size.width > 0, size.height > 0 else { return false }
        let distA = hypot(a2.x - a1.x, a2.y - a1.y)
        let distB = hypot(b2.x - b1.x, b2.y - b1.y)
        guard distA >= 4, distB >= 4 else { return false }

        a.resetZoomAndPan()
        b.resetZoomAndPan()

        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let midA = CGPoint(x: (a1.x + a2.x) / 2, y: (a1.y + a2.y) / 2)
        let midB = CGPoint(x: (b1.x + b2.x) / 2, y: (b1.y + b2.y) / 2)
        let ratio = distA / distB

        if ratio >= 1 {
            let z = CGFloat(AngleViewportTransform.clampedZoom(Double(ratio)))
            let panX = (midA.x - center.x) - (midB.x - center.x) * z
            let panY = (midA.y - center.y) - (midB.y - center.y) * z
            b.setAlignment(zoom: z, pan: CGSize(width: panX, height: panY), in: size)
        } else {
            let z = CGFloat(AngleViewportTransform.clampedZoom(Double(1 / ratio)))
            let panX = (midB.x - center.x) - (midA.x - center.x) * z
            let panY = (midB.y - center.y) - (midA.y - center.y) * z
            a.setAlignment(zoom: z, pan: CGSize(width: panX, height: panY), in: size)
        }
        return true
    }
}
