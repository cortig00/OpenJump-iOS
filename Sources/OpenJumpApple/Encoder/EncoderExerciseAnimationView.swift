#if os(iOS)
import SwiftUI
import OpenJumpCore

struct EncoderExercisePreviewCanvas: View {
    let exercise: EncoderExercise

    var body: some View {
        ExerciseTimeline(exercise: exercise)
            .id(exercise)
            .accessibilityHidden(true)
    }
}

private struct ExerciseTimeline: View {
    let exercise: EncoderExercise
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.guideModel) private var model
    @State private var anchor: Date?
    @State private var offset: CGFloat = 0
    @State private var isVisible = false

    private var duration: CGFloat {
        switch exercise {
        case .clean, .snatch: return 4000
        case .squat, .deadlift: return 3600
        default: return 3200
        }
    }

    private func position(_ date: Date) -> CGFloat {
        guard let anchor else { return offset }
        let elapsed = max(0, date.timeIntervalSince(anchor)) * 1000
        return (offset + CGFloat(elapsed)).truncatingRemainder(dividingBy: duration)
    }

    private func pause() {
        offset = position(Date())
        anchor = nil
    }

    private func reset() {
        let preview = !reduceMotion
        offset = preview ? 0 : (exercise.movementPattern == .olympicPull ? 2050 : 1550)
        anchor = preview && scene == .active ? Date() : nil
    }

    var body: some View {
        let dark = scheme == .dark
        let female = model.resolved(for: exercise == .pullUp ? "DISTANCE" : "PLATE") == .female
        let playing = anchor != nil
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !playing || !isVisible || scene != .active)) { tick in
            let time = position(tick.date)
            let pose = ExercisePose.sample(exercise, time)
            Canvas { context, size in
                let renderer = GuideCanvasRenderer(ctx: context, dark: dark, female: female)
                renderer.drawExercise(exercise, pose, time, size)
            }
            .aspectRatio(600.0 / 330, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: OpenJumpRadius.md, style: .continuous))
        }
        .onAppear {
            isVisible = true
            reset()
        }
        .onDisappear {
            isVisible = false
            pause()
        }
        .onChange(of: reduceMotion) { _ in reset() }
        .onChange(of: scene) { phase in
            if phase != .active { pause() }
            else if isVisible && !reduceMotion { anchor = Date() }
        }
    }
}

private enum ExercisePhase {
    case eccentric, concentric, pull

    func color(_ dark: Bool) -> Color {
        self == .eccentric ? JumpGuidePalette.startColor(dark: dark) : JumpGuidePalette.takeoffColor(dark: dark)
    }
}

// Local coordinates use the jump guide's limb lengths, with the floor at y = 0.
private struct ExercisePose {
    var hip: CGPoint
    var lean: CGFloat
    var grip: CGPoint
    var phase: ExercisePhase
    var ankle = CGPoint(x: 0, y: -13)
    var pitch: CGFloat = 0
    var peak: CGFloat = 0
    var turnover: CGFloat = 0

    var shoulder: CGPoint { hip.along(111, degrees: lean - 90) }

    static func sample(_ exercise: EncoderExercise, _ t: CGFloat) -> Self {
        switch exercise {
        case .benchPress:
            let down = t.guidePhase(240, 1260) - t.guidePhase(1620, 850)
            // The bar travels towards the sternum late in the descent.
            return Self(hip: CGPoint(x: 0, y: -112), lean: -90,
                        grip: CGPoint(x: -111 + 36 * down * down, y: -238 + 99 * down),
                        phase: t < 1560 ? .eccentric : .concentric,
                        ankle: CGPoint(x: 83, y: -13), peak: pulse(t, 1560))
        case .squat:
            let depth = t.guidePhase(250, 1350) - t.guidePhase(1740, 1030)
            let lean = 10 + 31 * depth
            let hipY = -200 + 110 * depth
            let hip = CGPoint(x: 20 - 111 * sin(lean * .pi / 180), y: hipY)
            return Self(hip: hip, lean: lean, grip: hip.along(111, degrees: lean - 90) + CGPoint(x: -9, y: -6),
                        phase: t < 1670 ? .eccentric : .concentric, peak: pulse(t, 1670))
        case .pullUp:
            let up = t.guidePhase(240, 1090) - t.guidePhase(1580, 1320)
            // Front view with the origin on the bar. The belt is the tracking target.
            return Self(hip: CGPoint(x: 0, y: 224 - 115 * up), lean: 0,
                        grip: CGPoint(x: 83, y: 0), phase: t < 1460 ? .concentric : .eccentric,
                        peak: pulse(t, 1460))
        case .deadlift:
            let lift = t.guidePhase(180, 1220) - t.guidePhase(1830, 1450)
            let hinge = t.guidePhase(530, 870) - t.guidePhase(1830, 1070)
            return pull(lift, hinge, wide: false, phase: t < 1610 ? .concentric : .eccentric,
                        peak: pulse(t, 1610))
        case .clean, .snatch:
            return olympic(t, wide: exercise == .snatch)
        }
    }

    private static func pulse(_ t: CGFloat, _ center: Int) -> CGFloat {
        t.guidePhase(center - 170, 140) - t.guidePhase(center + 30, 140)
    }

    // Knees clear first. The shoulder determines bar height while the arms stay straight.
    private static func pull(_ lift: CGFloat, _ hinge: CGFloat, wide: Bool,
                             phase: ExercisePhase, peak: CGFloat) -> Self {
        let reach: CGFloat = wide ? 104 : 130
        let lean = 59 - 55 * hinge
        let hipX = -77 + 77 * hinge
        let startY = -46 - reach + 111 * cos(59 * CGFloat.pi / 180)
        let hipY = startY + (-200 - startY) * lift
        let hip = CGPoint(x: hipX, y: hipY)
        let shoulder = hip.along(111, degrees: lean - 90)
        let x = 20 + 10 * hinge
        let dx = x - shoulder.x
        let y = shoulder.y + sqrt(max(0, reach * reach - dx * dx))
        return Self(hip: hip, lean: lean, grip: CGPoint(x: x, y: y), phase: phase, peak: peak)
    }

    private static func olympic(_ t: CGFloat, wide: Bool) -> Self {
        let lift = t.guidePhase(180, 1160)
        let hinge = t.guidePhase(680, 660)
        var pose = pull(lift, hinge, wide: wide, phase: .pull, peak: pulse(t, 1290))
        let extend = t.guidePhase(1060, 290)
        let drop = t.guidePhase(1350, 660)
        let stand = t.guidePhase(2150, 990)
        let depth = drop - stand
        let rise = extend * (1 - t.guidePhase(1350, 340))
        pose.pitch = 21 * rise
        pose.ankle = CGPoint(x: 41, y: 0).along(hypot(41, 13), degrees: 197.59 + pose.pitch)
        pose.hip.y += 123 * depth - 14 * rise
        pose.lean += (wide ? 30 : 23) * depth - 11 * rise
        let rackOffset: CGFloat = wide ? 0 : 20
        let targetX = 12 - rackOffset - 111 * sin(pose.lean * .pi / 180)
        pose.hip.x += (targetX - pose.hip.x) * t.guidePhase(1350, 410) + 9 * rise
        // The bar keeps rising as the lifter dives under it, then settles with the squat.
        let turn = t.guidePhase(1250, 510)
        let catchHeight: CGFloat = wide ? -104 : -12
        let rack = CGPoint(x: 12, y: pose.shoulder.y + catchHeight)
        pose.grip.y -= 37 * extend
        pose.grip = pose.grip + (rack - pose.grip) * turn
        pose.grip.x += (wide ? 33 : 12) * 4 * turn * (1 - turn)
        pose.turnover = turn
        if t >= 1760 { pose.phase = t < 2080 ? .eccentric : .concentric }
        return pose
    }
}

private extension GuideCanvasRenderer {
    func drawExercise(_ exercise: EncoderExercise, _ pose: ExercisePose, _ time: CGFloat, _ size: CGSize) {
        ctx.scaleBy(x: size.width / 600, y: size.height / 330)
        drawBackdrop()
        let scale: CGFloat
        switch exercise {
        case .benchPress: scale = 0.96
        case .pullUp:
            ctx.translateBy(x: 300, y: 52)
            ctx.scaleBy(x: 0.60, y: 0.60)
            drawFrontPullUp(pose)
            return
        case .snatch: scale = 0.62
        case .clean: scale = 0.72
        default: scale = 0.76
        }
        let floor: CGFloat = 303
        line(CGPoint(x: 58, y: floor), CGPoint(x: 542, y: floor), ground, 2, opacity: 0.55)
        ctx.translateBy(x: exercise == .benchPress ? 324 : 300, y: floor)
        ctx.scaleBy(x: scale, y: scale)
        if exercise == .benchPress {
            for x: CGFloat in [-135, 9] {
                line(CGPoint(x: x, y: -82), CGPoint(x: x, y: -5), ground, 11)
                line(CGPoint(x: x - 18, y: -5), CGPoint(x: x + 18, y: -5), ground, 9)
            }
            line(CGPoint(x: -164, y: -82), CGPoint(x: 28, y: -82), ground, 18)
        }
        // Dissolve to the floor setup instead of teaching a reversed Olympic lift.
        if exercise.movementPattern == .olympicPull {
            let reset = time.guidePhase(3460, 480)
            if reset > 0 {
                save()
                ctx.opacity = Double(reset)
                drawLifter(exercise, ExercisePose.sample(exercise, 0), 0)
                restore()
            }
            ctx.opacity = Double(1 - reset)
        }
        drawLifter(exercise, pose, time)
    }

    func drawLifter(_ exercise: EncoderExercise, _ pose: ExercisePose, _ time: CGFloat) {
        let color = pose.phase.color(dark)
        let hip = pose.hip
        let shoulder = pose.shoulder
        let knee = guideJoint(hip, pose.ankle, length: 94)
        let far = CGPoint(x: 12, y: 0)
        let x = pose.ankle.x + 14
        oval(x: x - 63, y: -4, x + 63, 5, ground, opacity: 0.32)

        // Project the wide snatch grip into the sagittal plane.
        let reach: CGFloat = exercise == .snatch ? 104 : (exercise == .benchPress ? 126 : 130)
        let bend: CGFloat = exercise == .squat ? -90 : 90
        var elbow = guideJoint(shoulder, pose.grip, length: reach / 2, bend: bend)
        if exercise == .clean && pose.turnover > 0 {
            // Forearm projection shortens as the elbows rotate out into front rack.
            let delta = pose.grip - shoulder
            let distance = max(hypot(delta.x, delta.y), 1e-3)
            let forearm = 65 - 18 * pose.turnover
            let cosine = (65 * 65 + distance * distance - forearm * forearm) / (130 * distance)
            let angle = acos(min(1, max(-1, cosine))) * 180 / CGFloat.pi
            elbow = shoulder.along(65, degrees: shoulder.directionTo(pose.grip) + angle)
        }
        let direction = elbow.directionTo(pose.grip)
        let wrist = pose.grip.along(-11, degrees: direction)
        arm(shoulder: shoulder + far, elbow: elbow + far, wrist: wrist + far, tilt: direction, back: true)
        leg(hip: hip + far, knee: knee + far, ankle: pose.ankle + far, tilt: pose.pitch, back: true)
        leg(hip: hip, knee: knee, ankle: pose.ankle, tilt: pose.pitch)
        let bench = exercise == .benchPress
        let head = shoulder.along(35, degrees: bench ? -180 : -80 + pose.lean * 0.45)
        torso(hip: hip, shoulder: shoulder, head: head, tilt: bench ? -90 : pose.lean * 0.4)
        arm(shoulder: shoulder, elbow: elbow, wrist: wrist, tilt: direction)

        let center = pose.grip
        // A translucent plate keeps the elbow and rack visible through the rim.
        let r: CGFloat = 46
        circle(center, r, dark ? .black : .white, opacity: 0.68)
        circle(center, r, color, opacity: 0.18)
        circle(center, r - 2, color, strokeWidth: 4)
        circle(center, r * 0.77, color, opacity: 0.46, strokeWidth: 2)

        if time > 0 {
            var last = center
            for index in 1...12 {
                let previous = ExercisePose.sample(exercise, max(0, time - CGFloat(index * 38))).grip
                if last != previous {
                    let intensity = 1 - CGFloat(index) / 13
                    line(last, previous, color, 9, opacity: intensity * 0.22)
                    line(last, previous, color, 3.5, opacity: intensity)
                }
                last = previous
            }
        }
        circle(center, 13, dark ? .black : .white)
        circle(center, 11, color, strokeWidth: 4)
        circle(center, 5, color)
        if pose.peak > 0 {
            circle(center, 17, gold, opacity: pose.peak, strokeWidth: 4)
        }
    }
}

// Front view adapted from OpenJump Android's PullUpIllustration (06215b92).
private extension GuideCanvasRenderer {
    func drawFrontPullUp(_ pose: ExercisePose) {
        let skin = guideColor(0xEFAE81)
        let shade = guideColor(0xBA795B)
        let ink = guideColor(0x1A2C3C)
        let steel = guideColor(0x536C83)
        let metal = guideColor(0xBFCED9)
        let seam = guideColor(0x087568)
        let fabric = guideColor(0x435F87)
        let accent = pose.phase.color(dark)

        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func panel(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat, _ color: Color) {
            fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: radius), color)
        }

        // Vertical excursion aligned with the two calibration marks on the belt.
        let track = point(-132, pose.hip.y)
        let bottom = point(-132, 224)
        line(point(-132, 109), bottom, ground, 3, opacity: 0.4)
        for y: CGFloat in [109, 224] {
            line(point(-141, y), point(-123, y), ground, 4)
        }
        line(bottom, track, accent, 5)
        line(track, point(-42, track.y), accent, 2.5, opacity: 0.65, dashed: true)
        circle(track, 8, accent)
        circle(track, 12, gold, opacity: pose.peak, strokeWidth: 3)

        at(pose.hip, 0) {
            for side: CGFloat in [-1, 1] {
                save()
                ctx.scaleBy(x: side, y: 1)
                let hip = point(18, 17), knee = point(30, 107), ankle = point(19, 196)
                if female {
                    leggings(hip: hip, knee: knee, ankle: ankle)
                } else {
                    limb(hip, knee, r: 17, end: 11, skin)
                    limb(knee, ankle, r: 11, end: 7, skin)
                    limb(hip, point(25, 71), r: 19, end: 16, fabric)
                    line(point(31, 24), point(37, 70), guideColor(0x7799BA), 3)
                }
                at(ankle, -12) {
                    panel(-11, -6, 22, 28, 9, steel)
                    panel(-9, -4, 18, 24, 7, guideColor(0xF2F6EC))
                    line(point(-6, 5), point(6, 5), seam, 3)
                }

                let shoulder = point(38, -98)
                let wrist = pose.grip + point(0, 14 - pose.hip.y)
                let elbow = guideJoint(shoulder, wrist, length: 60.4, bend: 90)
                arm(shoulder: shoulder, elbow: elbow, wrist: wrist, tilt: -90)
                restore()
            }

            panel(-32, 0, 64, 39, 9, fabric)
            line(point(0, -127), point(0, -105), shade, 22)
            var shirt = Path()
            shirt.move(to: point(-39, -110))
            shirt.addQuadCurve(to: point(-39, -74), control: point(-45, -96))
            shirt.addLine(to: point(-30, -29))
            shirt.addLine(to: point(-33, 2))
            shirt.addLine(to: point(33, 2))
            shirt.addLine(to: point(30, -29))
            shirt.addLine(to: point(39, -74))
            shirt.addQuadCurve(to: point(39, -110), control: point(45, -96))
            shirt.addLine(to: point(13, -116))
            shirt.addQuadCurve(to: point(-13, -116), control: point(0, -99))
            shirt.closeSubpath()
            fill(shirt, guideColor(0x18A38A))
            for side: CGFloat in [-1, 1] {
                line(point(33 * side, -83), point(24 * side, -15), seam, 6)
                line(point(19 * side, -110), point(35 * side, -105), guideColor(0x5ED8B2), 3)
                circle(point(18 * side, -135), 4, skin)
            }
            panel(-18, -155, 36, 36, 15, skin)
            var hair = Path()
            hair.move(to: point(-19, -136))
            if female {
                circle(point(0, -168), 12, ink)
                if dark { circle(point(0, -168), 12, steel, strokeWidth: 1.5) }
                line(point(-9, -162), point(9, -162), guideColor(0x64D6BC), 4)
                hair.addQuadCurve(to: point(0, -162), control: point(-26, -166))
                hair.addQuadCurve(to: point(19, -136), control: point(26, -166))
                hair.addLine(to: point(13, -149))
                hair.addQuadCurve(to: point(0, -153), control: point(5, -148))
                hair.addQuadCurve(to: point(-14, -149), control: point(-6, -148))
            } else {
                hair.addQuadCurve(to: point(-4, -161), control: point(-25, -166))
                hair.addQuadCurve(to: point(19, -164), control: point(8, -160))
                hair.addQuadCurve(to: point(18, -151), control: point(24, -155))
                hair.addLine(to: point(19, -137))
                hair.addLine(to: point(14, -149))
                hair.addQuadCurve(to: point(-14, -150), control: point(-4, -145))
            }
            hair.closeSubpath()
            fill(hair, ink)
            if dark { stroke(hair, steel, width: 1.5) }
            circle(point(-7, -137), 1.8, ink)
            circle(point(7, -137), 1.8, ink)
            line(point(-3, -126), point(3, -126), shade, 1.5)

            panel(-36, -13, 72, 26, 4, ink)
            panel(-33, -10, 66, 20, 3, steel)
            for x: CGFloat in [-25, 25] {
                panel(x - 4, -10, 8, 20, 1, ink)
                circle(point(x, 0), 3, .white)
            }
            circle(.zero, 10, ink)
            circle(.zero, 9, metal, strokeWidth: 2)
            circle(.zero, 5, JumpGuidePalette.takeoffColor(dark: true))
        }

        line(point(-144, 0), point(144, 0), ink, 13)
        line(point(-144, -2), point(144, -2), steel, 8)
        line(point(-144, -4), point(144, -4), metal, 2)
        for side: CGFloat in [-1, 1] {
            let x = side * pose.grip.x
            panel(x - 10, -10, 20, 15, 5, skin)
            for dx: CGFloat in [-5, 0, 5] {
                line(point(x + dx, -8), point(x + dx, 0), shade, 1.4)
            }
            panel(side * 140 - 4, -9, 8, 18, 2, ground)
        }
    }
}
#endif
