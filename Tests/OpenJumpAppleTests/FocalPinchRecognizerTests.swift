#if os(iOS)
import SwiftUI
import UIKit
import XCTest
@testable import OpenJumpApple

@MainActor
final class FocalPinchRecognizerTests: XCTestCase {
    func testResolveHostViewFindsEnclosingViewControllerViewAcrossPlatformWrappers() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let controller = UIViewController()
        let rootView = controller.view!
        rootView.frame = window.bounds
        window.rootViewController = controller
        window.makeKeyAndVisible()

        // Simulate SwiftUI's sibling PlatformViewHost layout where
        // FocalPinchOverlay's AnchorView sits inside a wrapper next to a
        // NativePlayerLayer.PlayerBackedView sibling.
        let stageContainer = UIView(frame: rootView.bounds)
        let backgroundHost = UIView(frame: stageContainer.bounds)
        let anchor = FocalPinchOverlay.AnchorView(frame: backgroundHost.bounds)
        backgroundHost.addSubview(anchor)

        let playerSibling = NativePlayerLayer.PlayerBackedView(frame: stageContainer.bounds)
        stageContainer.addSubview(backgroundHost)
        stageContainer.addSubview(playerSibling)
        rootView.addSubview(stageContainer)

        let resolved = FocalPinchOverlay.AnchorView.resolveHostView(for: anchor)
        XCTAssertTrue(resolved === rootView, "Expected recognizer host to be the enclosing UIViewController.view")
        XCTAssertNotEqual(resolved, backgroundHost, "Must not attach to the leaf wrapper that does not contain siblings")
    }

    func testShouldAcceptPointHonorsBoundsVisibilityAlphaAndClippingAncestors() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let controller = UIViewController()
        let rootView = controller.view!
        rootView.frame = window.bounds
        window.rootViewController = controller
        window.makeKeyAndVisible()

        let clippingAncestor = UIView(frame: CGRect(x: 0, y: 100, width: 390, height: 300))
        clippingAncestor.clipsToBounds = true
        let zeroBoundsUnclipped = UIView(frame: .zero)
        zeroBoundsUnclipped.clipsToBounds = false
        let anchor = FocalPinchOverlay.AnchorView(frame: CGRect(x: 0, y: 0, width: 390, height: 500))

        zeroBoundsUnclipped.addSubview(anchor)
        clippingAncestor.addSubview(zeroBoundsUnclipped)
        rootView.addSubview(clippingAncestor)

        // Inside anchor and inside clippingAncestor (even though intermediate
        // unclipped wrapper has zero bounds).
        XCTAssertTrue(
            FocalPinchOverlay.Coordinator.shouldAcceptPoint(inView: anchor, upTo: rootView) { view in
                view.convert(CGPoint(x: 100, y: 200), from: rootView)
            }
        )

        // Inside anchor bounds (y=400 relative to anchor -> y=500 in root),
        // but clipped by clippingAncestor (maxY=400 in root).
        XCTAssertFalse(
            FocalPinchOverlay.Coordinator.shouldAcceptPoint(inView: anchor, upTo: rootView) { view in
                view.convert(CGPoint(x: 100, y: 500), from: rootView)
            }
        )

        // Outside anchor bounds.
        XCTAssertFalse(
            FocalPinchOverlay.Coordinator.shouldAcceptPoint(inView: anchor, upTo: rootView) { view in
                view.convert(CGPoint(x: 100, y: 50), from: rootView)
            }
        )

        // Hidden ancestor rejects.
        clippingAncestor.isHidden = true
        XCTAssertFalse(
            FocalPinchOverlay.Coordinator.shouldAcceptPoint(inView: anchor, upTo: rootView) { view in
                view.convert(CGPoint(x: 100, y: 200), from: rootView)
            }
        )
        clippingAncestor.isHidden = false

        // Transparent ancestor rejects.
        clippingAncestor.alpha = 0.0
        XCTAssertFalse(
            FocalPinchOverlay.Coordinator.shouldAcceptPoint(inView: anchor, upTo: rootView) { view in
                view.convert(CGPoint(x: 100, y: 200), from: rootView)
            }
        )
    }

    func testAttachIfNeededEnablesMultiTouchOnHostAndDetachesCleanly() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let controller = UIViewController()
        let rootView = controller.view!
        rootView.frame = window.bounds
        rootView.isMultipleTouchEnabled = false
        window.rootViewController = controller
        window.makeKeyAndVisible()

        let wrapper = UIView(frame: rootView.bounds)
        let anchor = FocalPinchOverlay.AnchorView(frame: wrapper.bounds)
        let coordinator = FocalPinchOverlay.Coordinator(
            parent: FocalPinchOverlay(onBegan: { _ in }, onChanged: { _ in }, onEnded: { _ in })
        )
        anchor.coordinator = coordinator
        coordinator.anchorView = anchor

        wrapper.addSubview(anchor)
        rootView.addSubview(wrapper)
        anchor.attachIfNeeded()

        XCTAssertTrue(rootView.isMultipleTouchEnabled)
        XCTAssertEqual(rootView.gestureRecognizers?.filter { $0 is UIPinchGestureRecognizer }.count, 1)

        anchor.detach()
        XCTAssertEqual(rootView.gestureRecognizers?.filter { $0 is UIPinchGestureRecognizer }.count ?? 0, 0)
    }

    func testNativePlayerLayerDisablesUserInteraction() {
        let view = NativePlayerLayer.PlayerBackedView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        XCTAssertFalse(view.isUserInteractionEnabled)
        XCTAssertTrue(view.isMultipleTouchEnabled)
    }
}
#endif
