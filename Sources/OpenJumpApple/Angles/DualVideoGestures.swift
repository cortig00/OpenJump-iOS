#if os(iOS)
import SwiftUI
import OpenJumpCore

/// Each pane gets an unscaled gesture surface. A pinch must start with
/// both touches in that pane and cannot move to its neighbor mid-gesture.
struct DualVideoGestures: View {
    typealias Viewport = DualVideoViewports.Viewport
    @Binding var viewport: Viewport
    let allowsAlignment: Bool
    let label: String
    let resetLabel: String
    var interactive: Bool = true
    var onViewportChanged: ((Viewport) -> Void)? = nil
    @Environment(\.locale) private var locale
    @State private var pinchStart: Viewport?
    @State private var dragStart: Viewport?
    @State private var suppressDrag = false
    @GestureState private var dragging = false

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 5)
                    .updating($dragging) { _, active, _ in active = true }
                    .onChanged { value in
                        guard interactive, pinchStart == nil, !suppressDrag, allowsAlignment || viewport.zoom > 1 else { return }
                        if dragStart == nil { dragStart = viewport }
                        guard var next = dragStart else { return }
                        next.move(by: value.translation, in: proxy.size)
                        viewport = next
                        onViewportChanged?(next)
                    }
                    .onEnded { _ in finishDrag() })
                .onChange(of: dragging) { active in
                    if !active { finishDrag() }
                }
                .onTapGesture(count: 2) {
                    guard interactive else { return }
                    var next = viewport
                    if next.isIdentity {
                        let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
                        next.pinch(scale: 2.0, start: center, current: center, in: proxy.size)
                    } else {
                        next.resetZoomAndPan()
                    }
                    withAnimation(.easeOut(duration: 0.18)) {
                        viewport = next
                    }
                    onViewportChanged?(next)
                }
                .focalPinch(
                    onBegan: { _ in
                        guard interactive else { return }
                        if let dragStart { viewport = dragStart }
                        suppressDrag = true
                        pinchStart = viewport
                    },
                    onChanged: { pinch in
                        guard interactive, var next = pinchStart else { return }
                        next.pinch(scale: pinch.scale, start: pinch.startLocation,
                                   current: pinch.currentLocation, in: proxy.size)
                        viewport = next
                        onViewportChanged?(next)
                    },
                    onEnded: { _ in
                        pinchStart = nil
                        if !dragging { finishDrag() }
                    }
                )
                .overlay(alignment: .bottomTrailing) {
                    if interactive && !viewport.isIdentity {
                        Button {
                            var next = viewport
                            next.resetZoomAndPan()
                            withAnimation(.easeOut(duration: 0.18)) { viewport = next }
                            onViewportChanged?(next)
                        } label: {
                            HStack(spacing: 4) {
                                Text(verbatim: label + " " + String(format: "%.1f×", locale: locale, Double(viewport.zoom)))
                                Image(systemName: "arrow.counterclockwise")
                            }
                            .font(.caption2.bold().monospacedDigit())
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(.black.opacity(0.75), in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 6)
                        .accessibilityLabel(resetLabel + " " + label)
                    }
                }
                .allowsHitTesting(interactive)
        }
    }

    private func finishDrag() {
        dragStart = nil
        if pinchStart == nil { suppressDrag = false }
    }
}
#endif
