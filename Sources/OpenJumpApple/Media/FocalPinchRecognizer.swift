#if os(iOS)
import SwiftUI
import UIKit

/// Snapshot of an active two-finger pinch gesture expressed in the host view's
/// untransformed coordinate space.
struct FocalPinchState: Equatable {
    let scale: CGFloat
    let startLocation: CGPoint
    let currentLocation: CGPoint
}

/// iOS 16-compatible `UIPinchGestureRecognizer` bridge that reports the real
/// two-finger centroid alongside scale, staying transparent to single-finger
/// taps, drags, and button presses.
struct FocalPinchOverlay: UIViewRepresentable {
    var onBegan: (CGPoint) -> Void
    var onChanged: (FocalPinchState) -> Void
    var onEnded: (FocalPinchState) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.coordinator = context.coordinator
        context.coordinator.anchorView = view
        return view
    }

    func updateUIView(_ uiView: AnchorView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.anchorView = uiView
        uiView.attachIfNeeded()
    }

    static func dismantleUIView(_ uiView: AnchorView, coordinator: Coordinator) {
        uiView.detach()
    }

    final class AnchorView: UIView {
        weak var coordinator: Coordinator?
        private var recognizer: UIPinchGestureRecognizer?
        private weak var attachedHost: UIView?

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func willMove(toSuperview newSuperview: UIView?) {
            if newSuperview == nil {
                detach()
            }
            super.willMove(toSuperview: newSuperview)
        }

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            attachIfNeeded()
        }

        override func willMove(toWindow newWindow: UIWindow?) {
            if newWindow == nil {
                detach()
            }
            super.willMove(toWindow: newWindow)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                attachIfNeeded()
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            attachIfNeeded()
        }

        static func resolveHostView(for anchor: UIView) -> UIView? {
            var current = anchor.superview
            while let view = current {
                if view.next is UIViewController {
                    return view
                }
                current = view.superview
            }
            return anchor.window ?? anchor.superview
        }

        func attachIfNeeded() {
            guard window != nil,
                  let host = Self.resolveHostView(for: self),
                  let coordinator else { return }
            if attachedHost === host, recognizer != nil { return }
            detach()
            if !host.isMultipleTouchEnabled {
                host.isMultipleTouchEnabled = true
            }
            let pinch = UIPinchGestureRecognizer(
                target: coordinator,
                action: #selector(Coordinator.handlePinch(_:))
            )
            pinch.cancelsTouchesInView = false
            pinch.delaysTouchesBegan = false
            pinch.delaysTouchesEnded = false
            pinch.delegate = coordinator
            host.addGestureRecognizer(pinch)
            recognizer = pinch
            attachedHost = host
        }

        func detach() {
            if let recognizer, let attachedHost {
                attachedHost.removeGestureRecognizer(recognizer)
            }
            recognizer = nil
            attachedHost = nil
            coordinator?.resetActiveState()
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: FocalPinchOverlay
        weak var anchorView: AnchorView?
        private var startLocation: CGPoint = .zero
        private var lastValidLocation: CGPoint = .zero
        private var isActive = false

        init(parent: FocalPinchOverlay) {
            self.parent = parent
        }

        func resetActiveState() {
            isActive = false
        }

        static func shouldAcceptPoint(
            inView anchor: UIView,
            upTo host: UIView,
            locationIn: (UIView) -> CGPoint
        ) -> Bool {
            guard anchor.window != nil,
                  anchor.bounds.width > 0,
                  anchor.bounds.height > 0 else { return false }
            var current: UIView? = anchor
            while let view = current {
                if view.isHidden || view.alpha <= 0.01 {
                    return false
                }
                if view === anchor || view.clipsToBounds {
                    if !view.bounds.contains(locationIn(view)) {
                        return false
                    }
                }
                if view === host {
                    break
                }
                current = view.superview
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let anchor = anchorView,
                  let host = gestureRecognizer.view else { return false }
            return Self.shouldAcceptPoint(inView: anchor, upTo: host) { view in
                touch.location(in: view)
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        @objc func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            guard let anchor = anchorView else { return }
            let location = recognizer.location(in: anchor)
            switch recognizer.state {
            case .began:
                isActive = true
                startLocation = location
                lastValidLocation = location
                parent.onBegan(location)
            case .changed:
                guard isActive else { return }
                // Only refresh the focal point while both fingers are down so
                // lifting one finger slightly early never snaps the viewport.
                if recognizer.numberOfTouches >= 2 {
                    lastValidLocation = location
                }
                parent.onChanged(
                    FocalPinchState(
                        scale: recognizer.scale,
                        startLocation: startLocation,
                        currentLocation: lastValidLocation
                    )
                )
            case .ended, .cancelled, .failed:
                guard isActive else { return }
                isActive = false
                parent.onEnded(
                    FocalPinchState(
                        scale: recognizer.scale,
                        startLocation: startLocation,
                        currentLocation: lastValidLocation
                    )
                )
            default:
                break
            }
        }
    }
}

extension View {
    /// Attaches an iOS 16-compatible focal-point pinch recognizer in this
    /// view's coordinate space without intercepting single-finger gestures.
    /// Apply to an untransformed stage container (not inside `.scaleEffect`).
    func focalPinch(
        onBegan: @escaping (CGPoint) -> Void = { _ in },
        onChanged: @escaping (FocalPinchState) -> Void,
        onEnded: @escaping (FocalPinchState) -> Void
    ) -> some View {
        background(
            FocalPinchOverlay(
                onBegan: onBegan,
                onChanged: onChanged,
                onEnded: onEnded
            )
        )
    }
}
#endif
