import Foundation
import OpenJumpCore

/// Source frames are zero-based, matching demo_cmj_sample.mp4 at 60 fps.
/// Pauses and slow motion affect presentation only, never the measured flight.
struct OnboardingJumpFrame {
    enum Phase { case record, mark, takeoff, flight, landing, results }

    static let fps: CGFloat = 60
    static let takeoff: CGFloat = 50
    static let landing: CGFloat = 79
    static let duration: CGFloat = 11_000
    static let result = try? JumpMath.computeFlight(
        takeoffUs: Int64(takeoff * 1_000_000 / fps),
        landingUs: Int64(landing * 1_000_000 / fps)
    )

    let time: CGFloat
    let phase: Phase
    let frame: CGFloat

    init(milliseconds: CGFloat) {
        time = milliseconds.truncatingRemainder(dividingBy: Self.duration)
        switch time {
        case ..<2200:
            phase = .record
            frame = min(119, time * Self.fps / 1000)
        case ..<3200:
            phase = .mark
            frame = Self.takeoff - 18 * (3200 - time) / 1000
        case ..<4400:
            phase = .takeoff
            frame = Self.takeoff
        case ..<6200:
            phase = .flight
            frame = Self.takeoff + (Self.landing - Self.takeoff) * (time - 4400) / 1800
        case ..<7500:
            phase = .landing
            frame = Self.landing
        default:
            phase = .results
            frame = (Self.takeoff + Self.landing) / 2
        }
    }
}

#if os(iOS)
import SwiftUI
import UIKit

struct OnboardingJumpPreview: View {
    let language: AppLanguage
    let units: UnitProfile
    let locale: Locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.guideModel) private var model
    @State private var isForeground = UIApplication.shared.applicationState != .background
    @State private var anchor: Date? = (UIApplication.shared.applicationState != .background && !UIAccessibility.isReduceMotionEnabled) ? Date() : nil
    @State private var offset: CGFloat = 0

    private func position(_ date: Date) -> CGFloat {
        guard let anchor else { return offset }
        return offset + max(0, date.timeIntervalSince(anchor)) * 1000
    }

    private func updatePlayback() {
        let now = Date()
        offset = position(now).truncatingRemainder(dividingBy: OnboardingJumpFrame.duration)
        anchor = !reduceMotion && isForeground ? now : nil
    }

    var body: some View {
        let labels = JumpPreviewLabels(language: language, units: units, locale: locale)
        let female = model.resolved(for: SavedProtocol.cmj.rawValue) == .female
        let dark = scheme == .dark
        let paused = reduceMotion || !isForeground || anchor == nil
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { tick in
            let sample = OnboardingJumpFrame(milliseconds: reduceMotion ? 9500 : position(tick.date))
            Canvas { context, size in
                let renderer = JumpGuideSceneRenderer(ctx: context, dark: dark, female: female,
                                                      protocolKey: .cmj, sideIsLeft: true, markMovementStart: false)
                renderer.ctx.scaleBy(x: size.width / 600, y: size.height / 330)
                renderer.drawPreview(sample, labels: labels)
            }
        }
        .aspectRatio(600.0 / 330, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: labels.summary))
        .onAppear {
            isForeground = UIApplication.shared.applicationState != .background
            updatePlayback()
        }
        .onDisappear { anchor = nil }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            isForeground = true
            updatePlayback()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            isForeground = true
            updatePlayback()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            isForeground = false
            updatePlayback()
        }
        .onChange(of: reduceMotion) { _ in updatePlayback() }
    }
}

private struct JumpPreviewLabels {
    let record, mark, takeoff, flight, landing, results: String
    let heightTitle, height, timeTitle, time: String
    var summary: String { [record, mark, takeoff, landing, heightTitle, height, timeTitle, time].joined(separator: ", ") }

    init(language: AppLanguage, units: UnitProfile, locale: Locale) {
        func label(_ key: String) -> String { AppText.string(key, language: language) }
        record = label("jumps.camera.record")
        mark = label("jumps.flow.mark")
        takeoff = label("jumps.event.takeoff")
        flight = label("report.phase.flight")
        landing = label("jumps.event.landing")
        results = label("jumps.flow.results")
        heightTitle = label("guidance.metric.height")
        timeTitle = label("metric.flight")
        guard let result = OnboardingJumpFrame.result else {
            height = "—"
            time = "—"
            return
        }
        height = formattedShortLength(result.heightCm, unit: units.shortLength, locale: locale).combined
        let value = MeasurementPresentation.timing(result.flightTimeMs, as: units.timing)
        time = formattedMetricParts(value: value, unit: units.timing.rawValue, locale: locale).combined
    }
}

private extension OnboardingJumpFrame {
    // The toe is still planted on frame 49. Frame 50 must show daylight under it.
    var poseTime: CGFloat {
        let lastContact = Self.takeoff - 1
        if frame <= lastContact { return cmjTakeoffMs * frame / lastContact }
        if frame >= Self.landing {
            return cmjContactMs + (frame - Self.landing) * (5500 - cmjContactMs) / (119 - Self.landing)
        }
        let fraction = (frame - lastContact) / (Self.landing - lastContact)
        return cmjTakeoffMs + fraction * (cmjContactMs - cmjTakeoffMs)
    }
}

private extension JumpGuideSceneRenderer {
    var ink: Color { guideColor(dark ? 0xEDF9F5 : 0x162E38) }
    var screen: Color { guideColor(dark ? 0x102422 : 0xFAFEFC) }
    var blue: Color { JumpGuidePalette.startColor(dark: dark) }

    func caption(_ string: String, x: CGFloat, y: CGFloat, size: CGFloat, color: Color, width: CGFloat = 240) {
        let text = Text(verbatim: string)
            .font(.system(size: size, weight: .bold, design: .rounded)).monospacedDigit()
            .foregroundColor(color)
        let resolved = ctx.resolve(text)
        let measured = resolved.measure(in: CGSize(width: 2000, height: 100))
        let scale = min(1, width / max(1, measured.width))
        save()
        ctx.translateBy(x: x, y: y)
        ctx.scaleBy(x: scale, y: scale)
        ctx.draw(resolved, at: .zero)
        restore()
    }

    func drawPreview(_ sample: OnboardingJumpFrame, labels: JumpPreviewLabels) {
        drawBackdrop()
        let zoom = sample.time.guidePhase(1700, 650) * (1 - sample.time.guidePhase(10400, 600))
        let scale = 0.64 + 0.35 * zoom
        ctx.translateBy(x: 300 * (1 - scale), y: 20 - 18 * zoom)
        ctx.scaleBy(x: scale, y: scale)

        // Tripod, bezel and the phone's landscape viewport.
        let bezel = guideColor(dark ? 0x071216 : 0x152D3A)
        let joint = CGPoint(x: 300, y: 339)
        for x: CGFloat in [205, 300, 395] {
            let foot = CGPoint(x: x, y: x == 300 ? 455 : 442)
            line(joint, foot, guideColor(0x456372), 13)
            line(joint, (joint + foot) * 0.5, bezel, 17)
            circle(foot, 9, ground)
        }
        fill(Path(roundedRect: CGRect(x: 254, y: 312, width: 92, height: 34), cornerRadius: 12), bezel)
        let body = Path(roundedRect: CGRect(x: 0, y: 0, width: 600, height: 330), cornerRadius: 31)
        fill(body, bezel)
        stroke(body, ground, width: 2, opacity: 0.65)
        let display = Path(roundedRect: CGRect(x: 12, y: 12, width: 576, height: 306), cornerRadius: 21)
        ctx.clip(to: display)
        drawBackdrop()
        fill(Path(roundedRect: CGRect(x: 19, y: 134, width: 13, height: 62), cornerRadius: 7), bezel)

        // Fade through the screen background when switching from capture to replay and results.
        let t = sample.time
        switch sample.phase {
        case .record:
            ctx.opacity = 1 - t.guidePhase(1950, 250)
            camera(time: sample.poseTime, title: labels.record)
        case .results:
            ctx.opacity = t.guidePhase(7500, 250) * (1 - t.guidePhase(10400, 350))
            results(labels, progress: t.guidePhase(7650, 1100))
        default:
            ctx.opacity = t.guidePhase(2200, 220) * (1 - t.guidePhase(7280, 220))
            analysis(sample, labels: labels)
        }
        if t >= 10750 {
            ctx.opacity = t.guidePhase(10750, 250)
            camera(time: 0, title: labels.record)
        }
    }

    func camera(time: CGFloat, title: String) {
        for x: CGFloat in [52, 548] {
            for y: CGFloat in [41, 287] {
                let corner = CGPoint(x: x, y: y)
                line(corner, CGPoint(x: x < 300 ? x + 31 : x - 31, y: y), ground, 4)
                line(corner, CGPoint(x: x, y: y < 165 ? y + 31 : y - 31), ground, 4)
            }
        }
        let red = guideColor(0xEC504A)
        circle(CGPoint(x: 86, y: 74), 10, red)
        circle(CGPoint(x: 86, y: 74), 16, red, strokeWidth: 2)
        caption(title, x: 175, y: 74, size: 30, color: ink, width: 126)
        line(CGPoint(x: 88, y: 287), CGPoint(x: 512, y: 287), ground, 2, opacity: 0.5)
        drawCMJ(time: time, floor: CGPoint(x: 300, y: 287), scale: 0.55)
    }

    func analysis(_ sample: OnboardingJumpFrame, labels: JumpPreviewLabels) {
        let (title, color): (String, Color)
        switch sample.phase {
        case .takeoff: (title, color) = (labels.takeoff, mint)
        case .flight: (title, color) = (labels.flight, blue)
        case .landing: (title, color) = (labels.landing, gold)
        default: (title, color) = (labels.mark, ink)
        }
        let lens = CGPoint(x: 421, y: 157)
        caption(title, x: lens.x, y: 44, size: 29, color: color, width: 284)
        line(CGPoint(x: 66, y: 252), CGPoint(x: 282, y: 252), ground, 3)
        line(CGPoint(x: 207, y: 244), CGPoint(x: 360, y: 206), ground, 2, dashed: true)
        circle(lens, 85, screen)
        drawCMJ(time: sample.poseTime, floor: CGPoint(x: 162, y: 252), scale: 0.5, lensCenter: lens)
        circle(lens, 85, color, strokeWidth: 4)
        if sample.phase == .takeoff || sample.phase == .landing {
            let dy: CGFloat = sample.phase == .takeoff ? -24 : 24
            let tip = CGPoint(x: 82, y: 151 + dy)
            line(CGPoint(x: 82, y: 151 - dy), tip, color, 6)
            for dx: CGFloat in [-13, 13] {
                line(tip, tip + CGPoint(x: dx, y: -dy * 0.55), color, 6)
            }
        }

        // The scrubber spans the frames around the jump, with two persistent pins.
        func x(_ frame: CGFloat) -> CGFloat { 62 + (frame - 32) * 8 }
        let start = CGPoint(x: x(OnboardingJumpFrame.takeoff), y: 284)
        let end = CGPoint(x: x(OnboardingJumpFrame.landing), y: 284)
        let cursor = CGPoint(x: x(sample.frame), y: 284)
        line(CGPoint(x: 62, y: 284), CGPoint(x: 538, y: 284), ground, 5, opacity: 0.35)
        if sample.phase == .mark || sample.phase == .flight {
            line(cursor - CGPoint(x: 0, y: 16), cursor + CGPoint(x: 0, y: 16), color, 5)
            circle(cursor, 8, color)
        }
        if sample.frame >= OnboardingJumpFrame.takeoff {
            line(start, cursor, blue, 6)
            pin(start, color: mint, pulse: sample.time.guidePhase(3200, 500))
        }
        if sample.phase == .landing {
            pin(end, color: gold, pulse: sample.time.guidePhase(6200, 500))
        }
    }

    func pin(_ point: CGPoint, color: Color, pulse: CGFloat) {
        circle(point, 16 + 12 * pulse, color, opacity: 1 - pulse, strokeWidth: 3)
        circle(point, 15, color)
        let bend = point + CGPoint(x: -2, y: 5)
        line(point + CGPoint(x: -7, y: 0), bend, screen, 4)
        line(bend, point + CGPoint(x: 7, y: -5), screen, 4)
    }

    func results(_ labels: JumpPreviewLabels, progress: CGFloat) {
        line(CGPoint(x: 63, y: 283), CGPoint(x: 255, y: 283), ground, 3)
        drawCMJ(time: cmjApexMs, floor: CGPoint(x: 154, y: 283), scale: 0.55)
        let top = CGPoint(x: 104, y: 243.4)
        line(top, CGPoint(x: 104, y: 283), mint, 4)
        line(CGPoint(x: 95, y: top.y), CGPoint(x: 114, y: top.y), mint, 4)
        line(top, CGPoint(x: 174, y: top.y), mint, 2, dashed: true)

        fill(Path(roundedRect: CGRect(x: 276, y: 29, width: 287, height: 272), cornerRadius: 22), screen, opacity: 0.82)
        caption(labels.results, x: 420, y: 56, size: 24, color: ink)
        let start = CGPoint(x: 318, y: 136)
        let end = CGPoint(x: 522, y: 136)
        line(start, end, ground, 2, opacity: 0.6, dashed: true)
        var arc = Path()
        arc.move(to: start)
        arc.addQuadCurve(to: end, control: CGPoint(x: 420, y: 24))
        stroke(arc.trimmedPath(from: 0, to: progress), blue, width: 5)
        circle(start, 7, mint)
        if progress == 1 { circle(end, 7, gold) }
        caption(labels.heightTitle, x: 420, y: 166, size: 23, color: ground)
        caption(labels.height, x: 420, y: 201, size: 42, color: mint)
        caption(labels.timeTitle, x: 420, y: 243, size: 23, color: ground)
        caption(labels.time, x: 420, y: 273, size: 31, color: ink)
    }
}
#endif
