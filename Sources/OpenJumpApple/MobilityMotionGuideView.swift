#if os(iOS)
import OpenJumpCore
import SwiftUI
import UIKit

/// Per-test animated mobility guide: the existing static key-pose
/// `GuideArtwork` plus a looping native Canvas animation of that test's A/B/C
/// landmarks and measured-angle sweep, driven by
/// `MobilityMotionGuidePolicy` (ported per-test peak coordinates in the
/// 600 × 330 artwork space). This is visual instruction only — never a
/// measurement, never a mobility reading. Reduce Motion shows the final peak
/// pose statically; the loop pauses when the view is off-screen.
struct MobilityMotionGuide: View {
    let test: MobilityTest
    let language: AppLanguage
    var showBadge: Bool = true
    @Environment(\.openJumpTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isForeground = UIApplication.shared.applicationState != .background

    private var guideLabelKey: String {
        reduceMotion ? "mobility.guide.static" : "mobility.guide.animated"
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let fit = min(size.width / MobilityMotionGuidePolicy.artworkWidth,
                          size.height / MobilityMotionGuidePolicy.artworkHeight)
            let drawnWidth = MobilityMotionGuidePolicy.artworkWidth * fit
            let drawnHeight = MobilityMotionGuidePolicy.artworkHeight * fit
            let originX = (size.width - drawnWidth) / 2
            let originY = (size.height - drawnHeight) / 2
            let landmarks = MobilityMotionGuidePolicy.landmarks(for: test)
            ZStack {
                GuideArtwork(scene: test.rawValue)
                    .frame(width: size.width, height: size.height)
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion || !isForeground)) { timeline in
                    let elapsedMs = timeline.date.timeIntervalSinceReferenceDate * 1000.0
                    let progress = MobilityMotionGuidePolicy.progress(
                        elapsedMs: elapsedMs, reduceMotion: reduceMotion
                    )
                    Canvas { context, _ in
                        guard let sweep = MobilityMotionGuidePolicy.sweep(
                            for: test, progress: progress
                        ) else { return }
                        func map(_ point: AnglePoint) -> CGPoint {
                            CGPoint(x: originX + point.x * fit, y: originY + point.y * fit)
                        }
                        let a = map(landmarks.a)
                        let b = map(landmarks.b)
                        let c = map(landmarks.c)
                        let accent = theme.primary
                        let halo = Color.black.opacity(0.55)

                        // Static reference rays B→A and B→C (halo + accent dashes).
                        var rays = Path()
                        rays.move(to: b); rays.addLine(to: a)
                        rays.move(to: b); rays.addLine(to: c)
                        context.stroke(
                            rays, with: .color(halo),
                            style: StrokeStyle(lineWidth: 4.5, lineCap: .round, dash: [7, 4])
                        )
                        context.stroke(
                            rays, with: .color(accent),
                            style: StrokeStyle(lineWidth: 2.2, lineCap: .round, dash: [7, 4])
                        )

                        // Animated arc from ray BA toward ray BC (smaller sweep).
                        let currentAngle = sweep.startRadians
                            + (sweep.endRadians - sweep.startRadians) * progress
                        let delta = currentAngle - sweep.startRadians
                        let arcRadius = sweep.radius * fit
                        let steps = max(10, Int(abs(delta) * 18.0) + 2)
                        var arc = Path()
                        for index in 0...steps {
                            let angle = sweep.startRadians
                                + (abs(delta) > 1e-9 ? delta * Double(index) / Double(steps) : 0)
                            let point = CGPoint(
                                x: b.x + CGFloat(cos(angle) * arcRadius),
                                y: b.y + CGFloat(sin(angle) * arcRadius)
                            )
                            if index == 0 { arc.move(to: point) } else { arc.addLine(to: point) }
                        }
                        context.stroke(arc, with: .color(halo), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        context.stroke(arc, with: .color(accent), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))

                        // Moving angle point at the current sweep end.
                        let moving = map(sweep.movingPoint)
                        context.fill(
                            Path(ellipseIn: CGRect(x: moving.x - 8, y: moving.y - 8, width: 16, height: 16)),
                            with: .color(Color.white)
                        )
                        context.fill(
                            Path(ellipseIn: CGRect(x: moving.x - 5.5, y: moving.y - 5.5, width: 11, height: 11)),
                            with: .color(accent)
                        )

                        // Anatomical A/B/C landmark tags.
                        for (label, point) in [("A", a), ("B", b), ("C", c)] {
                            let radius: CGFloat = 10
                            context.fill(
                                Path(ellipseIn: CGRect(
                                    x: point.x - radius - 1.5, y: point.y - radius - 1.5,
                                    width: (radius + 1.5) * 2, height: (radius + 1.5) * 2
                                )),
                                with: .color(Color.white.opacity(0.95))
                            )
                            context.fill(
                                Path(ellipseIn: CGRect(
                                    x: point.x - radius, y: point.y - radius,
                                    width: radius * 2, height: radius * 2
                                )),
                                with: .color(Color.black.opacity(0.72))
                            )
                            context.draw(
                                Text(verbatim: label)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(.white),
                                at: point,
                                anchor: .center
                            )
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                "\(AppText.string("mobility.test.\(test.rawValue)", language: language)), "
                    + AppText.string(guideLabelKey, language: language)
            )
            .accessibilityIdentifier("mobility.motionGuide.\(test.rawValue)")
            .accessibilityHidden(false)
            .overlay(alignment: .bottomTrailing) {
                if showBadge {
                    Text(verbatim: AppText.string(guideLabelKey, language: language))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.58), in: Capsule())
                        .padding(6)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .aspectRatio(
            MobilityMotionGuidePolicy.artworkWidth / MobilityMotionGuidePolicy.artworkHeight,
            contentMode: .fit
        )
        .onAppear {
            isForeground = UIApplication.shared.applicationState != .background
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            isForeground = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            isForeground = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            isForeground = false
        }
    }
}
#endif
