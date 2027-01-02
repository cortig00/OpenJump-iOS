#if os(iOS)
import SwiftUI
import OpenJumpCore

// MARK: - Math helpers (ported from Android AthleteIllustration.kt)

private let guideRad: CGFloat = .pi / 180

extension CGPoint {
    func along(_ length: CGFloat, degrees: CGFloat) -> CGPoint {
        CGPoint(x: x + cos(degrees * guideRad) * length, y: y + sin(degrees * guideRad) * length)
    }

    func directionTo(_ other: CGPoint) -> CGFloat {
        atan2(other.y - y, other.x - x) / guideRad
    }

    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func * (p: CGPoint, s: CGFloat) -> CGPoint { CGPoint(x: p.x * s, y: p.y * s) }
}

/// Intersection of two equal-length segments with ends fixed at a/b.
func guideJoint(_ a: CGPoint, _ b: CGPoint, length: CGFloat, bend: CGFloat = -90) -> CGPoint {
    let dx = a.x - b.x, dy = a.y - b.y
    let height = sqrt(max(length * length - (dx * dx + dy * dy) / 4, 0))
    return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        .along(height, degrees: a.directionTo(b) + bend)
}

extension CGFloat {
    /// Smoothstep phase (Android `Float.guidePhase`).
    func guidePhase(_ start: Int, _ duration: Int) -> CGFloat {
        let t = Swift.min(Swift.max((self - CGFloat(start)) / CGFloat(duration), 0), 1)
        return t * t * (3 - 2 * t)
    }
}

func guideColor(_ hex: Int) -> Color {
    Color(
        red: Double((hex >> 16) & 0xFF) / 255.0,
        green: Double((hex >> 8) & 0xFF) / 255.0,
        blue: Double(hex & 0xFF) / 255.0)
}

// MARK: - Palette (Android JumpGuidePalette + AthleteIllustration colors)

enum JumpGuidePalette {
    static func startColor(dark: Bool) -> Color { dark ? guideColor(0xFF7CC8FF) : guideColor(0xFF0B5D8C) }
    static func takeoffColor(dark: Bool) -> Color { dark ? guideColor(0xFF71ECCC) : guideColor(0xFF006B5A) }
    static func landingColor(dark: Bool) -> Color { dark ? guideColor(0xFFFFD277) : guideColor(0xFF935900) }
}

// MARK: - Poses (ported from Android JumpMotion.kt)

private let cmjStartMs: CGFloat = 540
let cmjTakeoffMs: CGFloat = 2280
let cmjApexMs: CGFloat = 2900
let cmjContactMs: CGFloat = 3520
private let dropContactMs: CGFloat = 2240
private let reboundMs: CGFloat = 2730
private let dropLandingMs: CGFloat = 3850
private let boxHeight: CGFloat = 102
private let dropX: CGFloat = 142
private let longJumpMs: CGFloat = 2080
private let longLandingMs: CGFloat = 3650
private let longDistance: CGFloat = 655

private struct GuideLeg {
    var hip: CGPoint
    var ankle: CGPoint
    var footPitch: CGFloat
    var knee: CGPoint

    init(_ hip: CGPoint, _ ankle: CGPoint, _ footPitch: CGFloat, knee: CGPoint? = nil) {
        self.hip = hip
        self.ankle = ankle
        self.footPitch = footPitch
        self.knee = knee ?? guideJoint(hip, ankle, length: 94)
    }
}

private struct JumpPose {
    var hip: CGPoint
    var ankle: CGPoint
    var toeClearance: CGFloat
    var footPitch: CGFloat
    var lean: CGFloat
    var farLeg: GuideLeg?

    var knee: CGPoint { guideJoint(hip, ankle, length: 94) }
    var shoulder: CGPoint { hip.along(111, degrees: -90 + lean) }
}

private extension CGFloat {
    func ramp(_ start: CGFloat, _ end: CGFloat) -> CGFloat {
        Swift.min(Swift.max((self - start) / (end - start), 0), 1)
    }
}

private func parabola(_ fraction: CGFloat) -> CGFloat { 4 * fraction * (1 - fraction) }
private func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { a + (b - a) * t }

// Keep the appropriate end of the sole planted as the ankle rotates.
private func ankleAt(x: CGFloat, lift: CGFloat, pitch: CGFloat) -> CGPoint {
    let pivot: CGFloat = pitch < 0 ? -12 : 41
    return CGPoint(x: x + pivot, y: -lift) - CGPoint.zero.along(pivot, degrees: pitch)
        - CGPoint.zero.along(13.5, degrees: pitch + 90)
}

private func verticalPose(bend: CGFloat, pitch: CGFloat, lift: CGFloat, x: CGFloat = 0) -> JumpPose {
    let ankle = ankleAt(x: x, lift: lift, pitch: pitch)
    return JumpPose(
        hip: ankle + CGPoint(x: -5 - 42 * bend, y: -187 + 68 * bend),
        ankle: ankle, toeClearance: lift, footPitch: pitch, lean: 2 + 35 * bend)
}

private func absorption(_ t: CGFloat) -> CGFloat {
    let remaining = 1 - t.ramp(0, 690)
    return 0.77 * (1 - remaining * remaining) * (1 - t.guidePhase(690, 1150))
}

private func cmjPose(_ time: CGFloat, squatStart: Bool = false, unilateral: Bool = false) -> JumpPose {
    let flight = time.ramp(cmjTakeoffMs, cmjContactMs)
    let rise = time.ramp(1550, cmjTakeoffMs)
    let descent: CGFloat = squatStart ? 1 : time.guidePhase(Int(cmjStartMs), 1010)
    let bend = descent * (1 - rise * rise) + absorption(time - cmjContactMs)
    let pitch = 26 * time.guidePhase(2050, 230) * (1 - time.guidePhase(3520, 215))
    let pose = verticalPose(bend: bend, pitch: pitch, lift: parabola(flight) * (unilateral ? 54 : 72))
    if !unilateral { return pose }
    let freeKnee = pose.hip.along(94, degrees: 99)
    let freeFoot = freeKnee.along(94, degrees: 193)
    var copy = pose
    copy.farLeg = GuideLeg(pose.hip, freeFoot, 56, knee: freeKnee)
    return copy
}

private func swingAngle(_ t: CGFloat, horizontal: Bool) -> CGFloat {
    if horizontal {
        return 86 + 68 * t.guidePhase(370, 990) - 198 * t.guidePhase(1370, 850)
            + 76 * t.guidePhase(2290, 1150) - 31 * t.guidePhase(3440, 680) + 85 * t.guidePhase(4210, 1280)
    }
    return 86 + 68 * t.guidePhase(420, 1080) - 223 * t.guidePhase(1510, 890)
        + 161 * t.guidePhase(2660, 1500) - 6 * t.guidePhase(4160, 1080)
}

private func dropJumpPose(_ t: CGFloat) -> JumpPose {
    if t < dropContactMs {
        let step = t.guidePhase(490, 1060)
        let fall = t.ramp(1550, dropContactMs)
        let down = fall * fall
        let catchUp = t.guidePhase(1550, 690)
        let contactPose = verticalPose(bend: 0, pitch: 26, lift: 0, x: dropX)
        let hip = mix(
            CGPoint(x: -5 + 77 * step, y: -boxHeight - 200.5 + 20 * step),
            contactPose.hip, down)
        let reach = t.guidePhase(490, 970)
        let pitch = 26 * step
        let lift = boxHeight * (1 - down) + 16 * parabola(reach) + 9 * step * (1 - down)
        let ankle = ankleAt(x: 12 + (dropX - 12) * reach, lift: lift, pitch: pitch)
        let trailingPitch = 26 * t.guidePhase(1200, 350)
        let trailingLift = boxHeight * (1 - down) + 25 * parabola(catchUp)
        let trailingAnkle = ankleAt(x: (dropX + 14) * catchUp, lift: trailingLift, pitch: trailingPitch)
        let trailingHip = hip + CGPoint(x: 14 * catchUp, y: 0)
        return JumpPose(
            hip: hip, ankle: ankle, toeClearance: lift, footPitch: pitch,
            lean: 2 + 10 * step * (1 - catchUp),
            farLeg: GuideLeg(trailingHip, trailingAnkle, trailingPitch))
    }
    let contact = t.ramp(dropContactMs, reboundMs)
    let flex = parabola(contact)
    let flight = t.ramp(reboundMs, dropLandingMs)
    let pitch = (26 - 23 * flex) * (1 - t.guidePhase(3850, 220))
    return verticalPose(
        bend: 0.42 * flex + absorption(t - dropLandingMs), pitch: pitch,
        lift: 66 * parabola(flight), x: dropX)
}

private func horizontalPose(_ t: CGFloat) -> JumpPose {
    let load = t.guidePhase(350, 1050)
    let push = t.guidePhase(1400, 680)
    let flight = t.ramp(longJumpMs, longLandingMs)
    let reach = t.guidePhase(2080, 1570)
    let absorb = t.guidePhase(3650, 540)
    let stand = t.guidePhase(4190, 1340)
    let pitch = 32 * t.guidePhase(1800, 280) - 42 * reach + 10 * t.guidePhase(3650, 200)
    let lift = parabola(flight) * 70
    let takeoff = ankleAt(x: 0, lift: 0, pitch: 32) + CGPoint(x: 67, y: -174)
    let landing = ankleAt(x: longDistance, lift: 0, pitch: -10) + CGPoint(x: -96, y: -146)
    let ankle: CGPoint
    let hip: CGPoint
    if t < longJumpMs {
        ankle = ankleAt(x: 0, lift: 0, pitch: pitch)
        hip = ankle + CGPoint(x: -5 - 42 * load + 114 * push, y: -187 + 68 * load - 55 * push)
    } else if t < longLandingMs {
        hip = mix(takeoff, landing, flight) - CGPoint(x: 0, y: lift)
        ankle = hip - mix(CGPoint(x: 67, y: -174), CGPoint(x: -96, y: -146), reach)
    } else {
        ankle = ankleAt(x: longDistance, lift: 0, pitch: pitch)
        hip = ankle + CGPoint(x: -96 + 37 * absorb + 54 * stand, y: -146 + 38 * absorb - 79 * stand)
    }
    let lean = 2 + 38 * load - 12 * push + 5 * reach + 11 * absorb - 42 * stand
    return JumpPose(hip: hip, ankle: ankle, toeClearance: lift, footPitch: pitch, lean: lean)
}

// MARK: - Canvas renderer (ported from Android AthleteIllustration)

class GuideCanvasRenderer {
    var ctx: GraphicsContext
    let dark: Bool
    let female: Bool

    private var stack: [GraphicsContext] = []

    init(ctx: GraphicsContext, dark: Bool, female: Bool) {
        self.ctx = ctx
        self.dark = dark
        self.female = female
    }

    var mint: Color { dark ? guideColor(0xFF71ECCC) : guideColor(0xFF006B5A) }
    var gold: Color { dark ? guideColor(0xFFFFD277) : guideColor(0xFF935900) }
    var ground: Color { dark ? guideColor(0xFF8DB6A9) : guideColor(0xFF4A7068) }

    func save() { stack.append(ctx) }
    func restore() { if let last = stack.popLast() { ctx = last } }

    func at(_ origin: CGPoint, _ degrees: CGFloat, _ block: () -> Void) {
        save()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.rotate(by: .degrees(Double(degrees)))
        block()
        restore()
    }

    func fill(_ path: Path, _ color: Color, opacity: CGFloat = 1) {
        ctx.fill(path, with: .color(color.opacity(opacity)))
    }

    func stroke(_ path: Path, _ color: Color, width: CGFloat, opacity: CGFloat = 1, dashed: Bool = false) {
        ctx.stroke(path, with: .color(color.opacity(opacity)),
                   style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dashed ? [5, 6] : []))
    }

    func line(_ a: CGPoint, _ b: CGPoint, _ color: Color, _ width: CGFloat, opacity: CGFloat = 1, dashed: Bool = false) {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        stroke(p, color, width: width, opacity: opacity, dashed: dashed)
    }

    func circle(_ center: CGPoint, _ r: CGFloat, _ color: Color, opacity: CGFloat = 1, strokeWidth: CGFloat = 0) {
        let rect = CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)
        if strokeWidth > 0 {
            stroke(Path(ellipseIn: rect), color, width: strokeWidth, opacity: opacity)
        } else {
            fill(Path(ellipseIn: rect), color, opacity: opacity)
        }
    }

    func oval(x: CGFloat, y: CGFloat, _ right: CGFloat, _ bottom: CGFloat, _ color: Color, opacity: CGFloat = 1) {
        fill(Path(ellipseIn: CGRect(x: x, y: y, width: right - x, height: bottom - y)), color, opacity: opacity)
    }

    func drawBackdrop() {
        let center = guideColor(dark ? 0xFF204341 : 0xFFF6FCF9)
        let edge = guideColor(dark ? 0xFF142828 : 0xFFDCECE6)
        let rect = CGRect(x: 0, y: 0, width: 600, height: 330)
        ctx.fill(Path(rect), with: .radialGradient(
            Gradient(colors: [center, edge]), center: CGPoint(x: 288, y: 165), startRadius: 0, endRadius: 365))
    }

    // Android limb(): tapered segment with semicircular caps, drawn in the rotated frame.
    func limb(_ a: CGPoint, _ b: CGPoint, r: CGFloat, end: CGFloat, _ color: Color) {
        at(a, a.directionTo(b)) {
            let d = hypot(b.x - a.x, b.y - a.y)
            var p = Path()
            p.move(to: CGPoint(x: 0, y: -r))
            p.addQuadCurve(to: CGPoint(x: d, y: -end), control: CGPoint(x: d * 0.4, y: -r - 1))
            p.addArc(center: CGPoint(x: d, y: 0), radius: end, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            p.addQuadCurve(to: CGPoint(x: 0, y: r), control: CGPoint(x: d * 0.5, y: r + 1))
            p.addArc(center: .zero, radius: r, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
            p.closeSubpath()
            fill(p, color)
        }
    }

    // SVG path-data translations of the Android PathParser paths.
    static var facePath: Path {
        var p = Path()
        p.move(to: CGPoint(x: -16, y: -5))
        p.addQuadCurve(to: CGPoint(x: 2, y: -23), control: CGPoint(x: -16, y: -24))
        p.addQuadCurve(to: CGPoint(x: 18, y: -5), control: CGPoint(x: 17, y: -23))
        p.addLine(to: CGPoint(x: 22, y: 2))
        p.addLine(to: CGPoint(x: 18, y: 3))
        p.addQuadCurve(to: CGPoint(x: 11, y: 18), control: CGPoint(x: 18, y: 18))
        p.addLine(to: CGPoint(x: -1, y: 16))
        p.addLine(to: CGPoint(x: -12, y: 9))
        p.closeSubpath()
        return p
    }

    static func hairPath(female: Bool) -> Path {
        var p = Path()
        if female {
            p.move(to: CGPoint(x: -10, y: 14))
            p.addQuadCurve(to: CGPoint(x: -19, y: -15), control: CGPoint(x: -27, y: 4))
            p.addQuadCurve(to: CGPoint(x: 4, y: -26), control: CGPoint(x: -16, y: -29))
            p.addQuadCurve(to: CGPoint(x: 18, y: -10), control: CGPoint(x: 19, y: -23))
            p.addQuadCurve(to: CGPoint(x: 9, y: -16), control: CGPoint(x: 13, y: -11))
            p.addQuadCurve(to: CGPoint(x: -4, y: -4), control: CGPoint(x: 6, y: -8))
            p.addLine(to: CGPoint(x: -5, y: 5))
        } else {
            p.move(to: CGPoint(x: -11, y: 13))
            p.addQuadCurve(to: CGPoint(x: -19, y: -15), control: CGPoint(x: -27, y: 4))
            p.addQuadCurve(to: CGPoint(x: 4, y: -27), control: CGPoint(x: -16, y: -27))
            p.addLine(to: CGPoint(x: 19, y: -28))
            p.addQuadCurve(to: CGPoint(x: 17, y: -14), control: CGPoint(x: 24, y: -19))
            p.addQuadCurve(to: CGPoint(x: 4, y: -10), control: CGPoint(x: 17, y: -14))
            p.addLine(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: -7, y: 1))
        }
        p.closeSubpath()
        return p
    }

    static var footPath: Path {
        var p = Path()
        p.move(to: CGPoint(x: -8, y: -5))
        p.addQuadCurve(to: CGPoint(x: -10, y: 13), control: CGPoint(x: -16, y: 7))
        p.addQuadCurve(to: CGPoint(x: 0, y: 14), control: CGPoint(x: -7, y: 15))
        p.addQuadCurve(to: CGPoint(x: 18, y: 13), control: CGPoint(x: 9, y: 11))
        p.addLine(to: CGPoint(x: 37, y: 14))
        p.addQuadCurve(to: CGPoint(x: 42, y: 10), control: CGPoint(x: 43, y: 14))
        p.addQuadCurve(to: CGPoint(x: 36, y: 6), control: CGPoint(x: 42, y: 6))
        p.addLine(to: CGPoint(x: 28, y: 5))
        p.addQuadCurve(to: CGPoint(x: 6, y: -6), control: CGPoint(x: 15, y: 3))
        p.closeSubpath()
        return p
    }

    static var shoePath: Path {
        var p = Path()
        p.move(to: CGPoint(x: -11, y: -7))
        p.addLine(to: CGPoint(x: 6, y: -9))
        p.addQuadCurve(to: CGPoint(x: 21, y: 0), control: CGPoint(x: 10, y: -1))
        p.addLine(to: CGPoint(x: 36, y: 3))
        p.addQuadCurve(to: CGPoint(x: 42, y: 13), control: CGPoint(x: 43, y: 3))
        p.addLine(to: CGPoint(x: -13, y: 13))
        p.addQuadCurve(to: CGPoint(x: -11, y: -7), control: CGPoint(x: -16, y: 5))
        p.closeSubpath()
        return p
    }

    static func jerseyPath(female: Bool) -> Path {
        var p = Path()
        if female {
            p.move(to: CGPoint(x: 3, y: -22))
            p.addQuadCurve(to: CGPoint(x: 86, y: -23), control: CGPoint(x: 38, y: -13))
            p.addQuadCurve(to: CGPoint(x: 129, y: 1), control: CGPoint(x: 132, y: -28))
            p.addQuadCurve(to: CGPoint(x: 91, y: 25), control: CGPoint(x: 126, y: 27))
            p.addQuadCurve(to: CGPoint(x: 3, y: 22), control: CGPoint(x: 55, y: 13))
        } else {
            p.move(to: CGPoint(x: 4, y: -23))
            p.addQuadCurve(to: CGPoint(x: 83, y: -27), control: CGPoint(x: 36, y: -18))
            p.addQuadCurve(to: CGPoint(x: 130, y: 1), control: CGPoint(x: 133, y: -29))
            p.addQuadCurve(to: CGPoint(x: 111, y: 25), control: CGPoint(x: 129, y: 21))
            p.addQuadCurve(to: CGPoint(x: 2, y: 23), control: CGPoint(x: 40, y: 17))
        }
        p.closeSubpath()
        return p
    }

    static func stripePath(female: Bool) -> Path {
        var p = Path()
        if female {
            p.move(to: CGPoint(x: 6, y: 9))
            p.addQuadCurve(to: CGPoint(x: 116, y: 11), control: CGPoint(x: 58, y: 4))
            p.addQuadCurve(to: CGPoint(x: 90, y: 25), control: CGPoint(x: 107, y: 23))
            p.addQuadCurve(to: CGPoint(x: 3, y: 22), control: CGPoint(x: 56, y: 13))
        } else {
            p.move(to: CGPoint(x: 5, y: 8))
            p.addQuadCurve(to: CGPoint(x: 111, y: 8), control: CGPoint(x: 57, y: 16))
            p.addLine(to: CGPoint(x: 120, y: 21))
            p.addQuadCurve(to: CGPoint(x: 4, y: 22), control: CGPoint(x: 75, y: 20))
        }
        p.closeSubpath()
        return p
    }

    func torso(hip: CGPoint, shoulder: CGPoint, head: CGPoint, tilt: CGFloat) {
        headAndNeck(head, tilt)
        shirt(hip: hip, shoulder: shoulder)
    }

    func headAndNeck(_ head: CGPoint, _ tilt: CGFloat) {
        at(head, tilt) {
            line(CGPoint(x: -3, y: 4), CGPoint(x: -3, y: 27), guideColor(0xFFBA795B), female ? 14 : 16)
            if female {
                let x: CGFloat = tilt == -90 ? -10 : -23
                circle(CGPoint(x: x, y: -21), 12, guideColor(0xFF203446))
                if dark { circle(CGPoint(x: x, y: -21), 12, guideColor(0xFF81A5AD), strokeWidth: 1.4) }
                line(CGPoint(x: x - 2, y: -11), CGPoint(x: x + 9, y: -25), guideColor(0xFF64D6BC), 4)
            }
            fill(Self.facePath, guideColor(0xFFEFAE81))
            fill(Self.hairPath(female: female), guideColor(0xFF203446))
            if dark { stroke(Self.hairPath(female: female), guideColor(0xFF71939F), width: 1.4) }
            circle(CGPoint(x: -4, y: 2), 4, guideColor(0xFFE09971))
            if female { circle(CGPoint(x: -4, y: 5), 1.7, guideColor(0xFFFFF2B0)) }
            circle(CGPoint(x: 13, y: -4), 1.5, guideColor(0xFF543A32))
        }
    }

    func shirt(hip: CGPoint, shoulder: CGPoint) {
        at(hip, hip.directionTo(shoulder)) {
            let d = hypot(shoulder.x - hip.x, shoulder.y - hip.y)
            ctx.scaleBy(x: d / 111, y: 1)
            fill(Self.jerseyPath(female: female), guideColor(0xFF18A38A))
            fill(Self.stripePath(female: female), guideColor(0xFF087568))
            if female {
                line(CGPoint(x: 12, y: -15), CGPoint(x: 39, y: -13), guideColor(0xFFA4F3D9), 3)
                line(CGPoint(x: 5, y: -20), CGPoint(x: 5, y: 20), guideColor(0xFF243D5C), 8)
            } else {
                line(CGPoint(x: 12, y: -16), CGPoint(x: 42, y: -17), guideColor(0xFF5ED8B2), 3)
                line(CGPoint(x: 2, y: -20), CGPoint(x: 2, y: 21), guideColor(0xFF23465C), 6)
            }
        }
    }

    func leggings(hip: CGPoint, knee: CGPoint, ankle: CGPoint, back: Bool = false) {
        let fabric = guideColor(back ? 0xFF324861 : 0xFF435F87)
        limb(hip, knee, r: 20, end: 10, fabric)
        limb(knee, ankle, r: 10, end: 6.6, fabric)
        line(hip.along(7, degrees: hip.directionTo(knee) - 55), hip + (knee - hip) * 0.71,
             guideColor(back ? 0xFF4B6986 : 0xFF7998B8), 3)
        at(ankle, ankle.directionTo(knee)) {
            line(CGPoint(x: 11, y: -6), CGPoint(x: 11, y: 6), guideColor(back ? 0xFF539989 : 0xFF70DABC), 3)
        }
    }

    func leg(hip: CGPoint, knee: CGPoint, ankle: CGPoint, tilt: CGFloat, back: Bool = false, bare: Bool = false) {
        let skin = guideColor(back ? 0xFFBA795B : 0xFFEFAE81)
        if female {
            leggings(hip: hip, knee: knee, ankle: ankle, back: back)
        } else {
            limb(hip, knee, r: 17, end: 11, skin)
            limb(knee, ankle, r: 11, end: 7, skin)
            let thigh = knee - hip
            limb(hip, hip + thigh * 0.62, r: 21, end: 16, guideColor(back ? 0xFF324861 : 0xFF435F87))
            line(hip.along(4, degrees: hip.directionTo(knee) - 55), hip + thigh * 0.52, guideColor(0xFF6889AC), 3)
        }
        at(ankle, tilt) {
            if bare {
                fill(Self.footPath, skin)
                line(CGPoint(x: 31, y: 8), CGPoint(x: 33, y: 8), guideColor(0xFFCE885D), 1.7)
            } else {
                fill(Self.shoePath, guideColor(back ? 0xFF829D9D : 0xFFF2F6EC))
                if !dark { stroke(Self.shoePath, guideColor(0xFF3F6461), width: 2) }
                line(CGPoint(x: -12, y: 12), CGPoint(x: 41, y: 12), dark ? guideColor(0xFF92BAA8) : ground, 3)
                line(CGPoint(x: -7, y: 3), CGPoint(x: 14, y: 2), guideColor(0xFF388478), 3)
            }
        }
    }

    func arm(shoulder: CGPoint, elbow: CGPoint, wrist: CGPoint, tilt: CGFloat, back: Bool = false) {
        let skin = guideColor(back ? 0xFFBA795B : 0xFFEFAE81)
        limb(shoulder, elbow, r: female ? 9.5 : 11, end: female ? 7 : 8, skin)
        limb(elbow, wrist, r: female ? 7 : 8, end: female ? 4.5 : 5, skin)
        limb(wrist, wrist.along(23, degrees: tilt), r: 6, end: 4, skin)
        let sleeve: CGFloat = female ? 0.23 : 0.34
        let radius: CGFloat = female ? 13 : 15
        limb(shoulder, shoulder + (elbow - shoulder) * sleeve, r: radius, end: radius - 2,
             guideColor(back ? 0xFF13665C : 0xFF138574))
        at(shoulder, shoulder.directionTo(elbow)) {
            let x: CGFloat = female ? 14 : 21
            line(CGPoint(x: x, y: -11), CGPoint(x: x, y: 11), guideColor(female ? 0xFF6CDEBB : 0xFF40B8A0), 3)
        }
    }

    func arrowTip(_ tip: CGPoint, direction: CGFloat, opacity: CGFloat) {
        at(tip, direction) {
            var p = Path()
            p.move(to: CGPoint(x: 6, y: 0))
            p.addLine(to: CGPoint(x: -7, y: 6))
            p.addLine(to: CGPoint(x: -7, y: -6))
            p.closeSubpath()
            fill(p, mint, opacity: opacity)
        }
    }

    func swing(shoulder: CGPoint, direction: CGFloat, back: Bool) {
        let elbow = shoulder.along(62, degrees: direction)
        let wrist = elbow.along(56, degrees: direction - 14)
        arm(shoulder: shoulder, elbow: elbow, wrist: wrist, tilt: direction - 16, back: back)
    }

    /// Android `JumpIllustration.athlete`: articulated side-view athlete at `origin`.
    fileprivate func athlete(pose: JumpPose, origin: CGPoint, scale: CGFloat, time: CGFloat, mirror: Bool = false, protocolKey: SavedProtocol) {
        at(origin, 0) {
            ctx.scaleBy(x: mirror ? -scale : scale, y: scale)
            let freeArms = protocolKey == .abalakov || protocolKey == .horizontal
            let armAngle = swingAngle(time, horizontal: protocolKey == .horizontal)
            let shadow = 66 - pose.toeClearance * 0.31
            let center = pose.ankle.x + 10
            if protocolKey != .dropJump || time >= dropContactMs {
                oval(x: center - shadow, y: -4, center + shadow, 6, ground, opacity: 0.4)
            }
            let far = CGPoint(x: 14, y: 0)
            if let other = pose.farLeg {
                leg(hip: other.hip, knee: other.knee, ankle: other.ankle, tilt: other.footPitch, back: true)
            } else {
                leg(hip: pose.hip + far, knee: pose.knee, ankle: pose.ankle, tilt: pose.footPitch, back: true)
            }
            leg(hip: pose.hip, knee: pose.knee, ankle: pose.ankle, tilt: pose.footPitch)
            let head = pose.shoulder.along(35, degrees: -80 + pose.lean * 0.45)
            torso(hip: pose.hip, shoulder: pose.shoulder, head: head, tilt: pose.lean * 0.4)
            if freeArms {
                swing(shoulder: pose.shoulder + far, direction: armAngle + 4, back: true)
                swing(shoulder: pose.shoulder, direction: armAngle, back: false)
            } else {
                let wrist = pose.hip.along(17, degrees: -90 + pose.lean)
                arm(shoulder: pose.shoulder,
                    elbow: guideJoint(pose.shoulder, wrist, length: 61, bend: 90),
                    wrist: wrist, tilt: 61 + pose.lean)
            }
        }
    }
}

// MARK: - Scenes (ported from Android JumpGuideIllustration)

final class JumpGuideSceneRenderer: GuideCanvasRenderer {
    let protocolKey: SavedProtocol
    let sideIsLeft: Bool
    let markMovementStart: Bool

    private var startAccentInt: Int { dark ? 0xFF7CC8FF : 0xFF0B5D8C }
    private let lens = CGPoint(x: 465, y: 187)

    init(ctx: GraphicsContext, dark: Bool, female: Bool, protocolKey: SavedProtocol, sideIsLeft: Bool, markMovementStart: Bool) {
        self.protocolKey = protocolKey
        self.sideIsLeft = sideIsLeft
        self.markMovementStart = markMovementStart
        super.init(ctx: ctx, dark: dark, female: female)
    }

    func draw(time: CGFloat, width: CGFloat, height: CGFloat) {
        save()
        ctx.scaleBy(x: width / 600, y: height / 330)
        drawBackdrop()
        switch protocolKey {
        case .horizontal:
            horizontal(time)
        case .dropJump:
            drop(time)
        case .asymmetry:
            comparison(time)
        case .sj:
            vertical(time, cmjPose(time, squatStart: true))
        case .unilateral:
            vertical(time, cmjPose(time, unilateral: true))
        case .abalakov, .cmj:
            vertical(time, cmjPose(time))
        }
        restore()
    }

    /// Keep the full body and the magnified shoe on the same pose.
    func drawCMJ(time: CGFloat, floor: CGPoint, scale: CGFloat, lensCenter: CGPoint? = nil) {
        let pose = cmjPose(time)
        athlete(pose: pose, origin: floor, scale: scale, time: time, protocolKey: .cmj)
        if let lensCenter {
            save()
            ctx.clip(to: Path(ellipseIn: CGRect(x: lensCenter.x - 85, y: lensCenter.y - 85, width: 170, height: 170)))
            ctx.translateBy(x: lensCenter.x - lens.x, y: lensCenter.y - lens.y)
            lensInterior(pose: pose, time: time)
            restore()
        }
    }

    /// Single-pose thumbnail matching Android 1.6 `JumpAnimationGuide.drawPreview`.
    func drawPreview(time: CGFloat, width: CGFloat, height: CGFloat) {
        save()
        ctx.translateBy(x: width * 0.5, y: height * 0.95)
        let factor = min(width / 218, height / 506)
        ctx.scaleBy(x: factor, y: factor)
        line(CGPoint(x: -95, y: 0), CGPoint(x: 95, y: 0), ground, 4)
        athlete(pose: cmjPose(time), origin: .zero, scale: 1, time: time, mirror: false, protocolKey: .cmj)
        restore()
    }

    private func pulseProgress(_ time: CGFloat, _ centerMs: CGFloat, durationMs: CGFloat = 440) -> CGFloat? {
        let p = (time - (centerMs - 40)) / durationMs
        return (0...1).contains(p) ? p : nil
    }

    private func drawPulseRipple(center: CGPoint, pulse: CGFloat, color: Color, baseRadius: CGFloat = 6, radiusSpan: CGFloat = 28, strokeWidth: CGFloat = 2.8) {
        circle(center, baseRadius + radiusSpan * pulse, color, opacity: (1 - pulse) * 0.92, strokeWidth: strokeWidth)
    }

    private func vertical(_ t: CGFloat, _ pose: JumpPose) {
        let floorY: CGFloat = 294
        let floor = CGPoint(x: 215, y: floorY)
        let size: CGFloat = protocolKey == .abalakov ? 0.51 : 0.6
        let mirror = protocolKey == .unilateral && sideIsLeft
        line(CGPoint(x: 76, y: floorY), CGPoint(x: 354, y: floorY), ground, 3)
        lensBackground(pose: pose, time: t, mirror: mirror)
        athlete(pose: pose, origin: floor, scale: size, time: t, mirror: mirror, protocolKey: protocolKey)
        if markMovementStart && protocolKey != .sj && protocolKey != .dropJump && protocolKey != .horizontal && protocolKey != .asymmetry {
            if let p = pulseProgress(t, cmjStartMs) {
                let hipOffsetX = mirror ? -pose.hip.x : pose.hip.x
                let hipPoint = CGPoint(x: floor.x + hipOffsetX * size, y: floor.y + pose.hip.y * size)
                drawPulseRipple(center: hipPoint, pulse: p, color: guideColor(startAccentInt), baseRadius: 10, radiusSpan: 26, strokeWidth: 3)
                circle(hipPoint, 5, guideColor(startAccentInt), opacity: 1 - p * 0.4)
            }
        }
        if protocolKey == .sj && t <= 1550 {
            let remaining = max(0, 1 - t / 1550)
            let center = CGPoint(x: 101, y: 171)
            if remaining >= 0.999 {
                circle(center, 23, mint, strokeWidth: 3)
            } else if remaining > 0.001 {
                var arc = Path()
                arc.addArc(center: center, radius: 23, startAngle: .degrees(-90),
                           endAngle: .degrees(-90 + 360 * remaining), clockwise: false)
                stroke(arc, mint, width: 3)
            }
            line(CGPoint(x: 96, y: 164), CGPoint(x: 96, y: 178), mint, 4)
            line(CGPoint(x: 106, y: 164), CGPoint(x: 106, y: 178), mint, 4)
        } else {
            let down = t < 1550 || (cmjApexMs...4210).contains(t)
            let cue = t.guidePhase(400, 180) * (1 - t.guidePhase(4180, 240))
            let tip = CGPoint(x: 94, y: floor.y + pose.hip.y * size)
            line(tip + CGPoint(x: 0, y: down ? -55 : 55), tip, mint, 4, opacity: cue)
            arrowTip(tip, direction: down ? 90 : -90, opacity: cue)
        }
    }

    private func comparison(_ t: CGFloat) {
        let pose = cmjPose(t, unilateral: true)
        line(CGPoint(x: 300, y: 22), CGPoint(x: 300, y: 310), ground, 1.5, opacity: 0.55, dashed: true)
        let startPulse = markMovementStart ? pulseProgress(t, cmjStartMs) : nil
        let takeoffPulse = pulseProgress(t, cmjTakeoffMs)
        let landingPulse = pulseProgress(t, cmjContactMs)
        for x in [CGFloat(150), 450] {
            let left = x < 300
            let floor = CGPoint(x: x, y: 294)
            line(floor - CGPoint(x: 112, y: 0), floor + CGPoint(x: 112, y: 0), ground, 3)
            athlete(pose: pose, origin: floor, scale: 0.6, time: t, mirror: left, protocolKey: protocolKey)
            if let p = startPulse {
                let hipOffsetX = left ? -pose.hip.x : pose.hip.x
                let hipPoint = CGPoint(x: floor.x + hipOffsetX * 0.6, y: floor.y + pose.hip.y * 0.6)
                drawPulseRipple(center: hipPoint, pulse: p, color: guideColor(startAccentInt), baseRadius: 9, radiusSpan: 24, strokeWidth: 2.8)
                circle(hipPoint, 4.5, guideColor(startAccentInt), opacity: 1 - p * 0.4)
            }
            let point = floor + CGPoint(x: left ? -24.6 : 24.6, y: 0)
            if pose.toeClearance > 0 {
                line(point, point - CGPoint(x: 0, y: pose.toeClearance * 0.6), mint, 3, dashed: true)
            } else {
                line(floor - CGPoint(x: 25, y: 0), floor + CGPoint(x: 25, y: 0), gold, 4)
            }
            if let p = takeoffPulse {
                drawPulseRipple(center: point, pulse: p, color: mint, baseRadius: 6, radiusSpan: 24, strokeWidth: 2.6)
            }
            if let p = landingPulse {
                drawPulseRipple(center: point, pulse: p, color: gold, baseRadius: 6, radiusSpan: 24, strokeWidth: 2.6)
            }
        }
    }

    private func drop(_ t: CGFloat) {
        let pose = dropJumpPose(t)
        let x: CGFloat = 132, y: CGFloat = 294, size: CGFloat = 0.56
        let top = y - boxHeight * size
        let edge = x + 57 * size
        var box = Path()
        box.addRoundedRect(in: CGRect(x: 52, y: top, width: edge - 52, height: y - top), cornerSize: CGSize(width: 4, height: 4))
        fill(box, ground, opacity: 0.36)
        line(CGPoint(x: 52, y: top), CGPoint(x: edge, y: top), ground, 4)
        line(CGPoint(x: 42, y: y), CGPoint(x: 355, y: y), ground, 3)
        let lift = t.guidePhase(490, 1060)
        let opacity = 1 - t.guidePhase(1540, 280)
        let tip = CGPoint(x: edge + 137, y: top - 54 + 35 * lift)
        line(tip - CGPoint(x: 28, y: 28), tip, mint, 3.5, opacity: opacity)
        arrowTip(tip, direction: 45, opacity: opacity)
        let insetX = 12 + (dropX - 12) * t.guidePhase(490, 970)
        let insetY = boxHeight * (1 - t.guidePhase(1010, 1100))
        lensBackground(pose: pose, originX: insetX, elevation: insetY, time: t)
        athlete(pose: pose, origin: CGPoint(x: x, y: y), scale: size, time: t, protocolKey: protocolKey)
    }

    private func horizontal(_ t: CGFloat) {
        let pose = horizontalPose(t)
        let size: CGFloat = 0.56
        let start = CGPoint(x: 90, y: 266)
        let takeoff = start + CGPoint(x: 55 * size, y: 0)
        let heel = start + CGPoint(x: (longDistance - 12) * size, y: 0)
        line(CGPoint(x: 30, y: start.y), CGPoint(x: 565, y: start.y), ground, 3)
        line(takeoff, takeoff - CGPoint(x: 0, y: 15), mint, 4)
        athlete(pose: pose, origin: start, scale: size, time: t, protocolKey: protocolKey)
        let cue = 1 - t.guidePhase(1710, 450)
        line(CGPoint(x: 200, y: 160), CGPoint(x: 275, y: 124), mint, 4, opacity: cue)
        arrowTip(CGPoint(x: 275, y: 124), direction: -26, opacity: cue)
        if t >= longLandingMs {
            let measurement = t.guidePhase(3650, 440)
            let tick = CGPoint(x: 0, y: 34)
            line(takeoff, takeoff + tick, gold, 2.5, opacity: measurement)
            line(heel, heel + tick, gold, 2.5, opacity: measurement)
            line(takeoff + tick, heel + tick, gold, 3, opacity: measurement)
            circle(heel, 5, gold)
        }
        if let p = pulseProgress(t, longJumpMs) {
            drawPulseRipple(center: takeoff, pulse: p, color: mint, baseRadius: 6, radiusSpan: 24, strokeWidth: 2.8)
        }
        if let p = pulseProgress(t, longLandingMs) {
            drawPulseRipple(center: heel, pulse: p, color: gold, baseRadius: 6, radiusSpan: 24, strokeWidth: 2.8)
        }
    }

    private func lensRingColor(time: CGFloat) -> Color? {
        let usesVerticalEvents = protocolKey == .cmj || protocolKey == .sj
            || protocolKey == .abalakov || protocolKey == .unilateral
        let drop = protocolKey == .dropJump
        if usesVerticalEvents && (2160...2820).contains(time) { return mint }
        if usesVerticalEvents && (3420...4200).contains(time) { return gold }
        if drop && (2100...2670).contains(time) { return guideColor(startAccentInt) }
        if drop && (2680...3320).contains(time) { return mint }
        if drop && (3740...4500).contains(time) { return gold }
        return nil
    }

    /// Link line, lens backdrop circle and event ring (main pass, under the athlete).
    private func lensBackground(pose: JumpPose, originX: CGFloat = 0, elevation: CGFloat = 0, time: CGFloat = 0, mirror: Bool = false) {
        let link: CGPoint
        if mirror {
            link = CGPoint(x: 241, y: 300)
        } else if protocolKey == .dropJump {
            link = CGPoint(x: 185 + originX * 0.56, y: 271 - elevation * 0.56)
        } else {
            link = CGPoint(x: 266, y: 271)
        }
        line(link, CGPoint(x: 389, y: 221), ground, 2, opacity: 0.8, dashed: true)
        circle(lens, 85, guideColor(dark ? 0xFF0F211F : 0xFFFBFDFB))
        let ring = lensRingColor(time: time)
        circle(lens, 85, ring ?? ground, strokeWidth: ring != nil ? 3.5 : 2.5)
    }

    /// Magnified foot-contact interior (overlay pass, masked to the lens circle by the view).
    private func lensInterior(pose: JumpPose, originX: CGFloat = 0, elevation: CGFloat = 0, time: CGFloat = 0, mirror: Bool = false) {
        let usesVerticalEvents = protocolKey == .cmj || protocolKey == .sj
            || protocolKey == .abalakov || protocolKey == .unilateral
        let drop = protocolKey == .dropJump
        save()
        ctx.translateBy(x: lens.x + (mirror ? 17 : -17), y: lens.y + 56)
        ctx.scaleBy(x: mirror ? -1.08 : 1.08, y: 1.08)
        ctx.translateBy(x: -originX, y: elevation)
        line(CGPoint(x: -72, y: 0), CGPoint(x: originX + 106, y: 0), ground, 2)
        if drop {
            var box = Path()
            box.addRoundedRect(in: CGRect(x: -72, y: -boxHeight, width: 129, height: boxHeight), cornerSize: CGSize(width: 4, height: 4))
            fill(box, ground, opacity: 0.36)
            line(CGPoint(x: -72, y: -boxHeight), CGPoint(x: 57, y: -boxHeight), ground, 3)
            let trailing = pose.farLeg
            if let trailing {
                leg(hip: trailing.hip, knee: trailing.knee, ankle: trailing.ankle, tilt: trailing.footPitch, back: true)
            } else {
                let far = CGPoint(x: 14, y: 0)
                leg(hip: pose.hip + far, knee: pose.knee, ankle: pose.ankle, tilt: pose.footPitch, back: true)
            }
        }
        leg(hip: pose.hip, knee: pose.knee, ankle: pose.ankle, tilt: pose.footPitch)
        let toe = CGPoint(x: originX + 41, y: -pose.toeClearance)
        if pose.toeClearance == 0 || (drop && originX == 12) {
            line(toe - CGPoint(x: 13, y: 0), toe + CGPoint(x: 2, y: 0), gold, 4)
        } else if elevation == 0 {
            line(CGPoint(x: toe.x, y: 0), toe, mint, 2.6, dashed: true)
            circle(toe, 3, mint)
        }
        if usesVerticalEvents {
            if let p = pulseProgress(time, cmjTakeoffMs) {
                drawPulseRipple(center: CGPoint(x: toe.x, y: 0), pulse: p, color: mint)
            }
            if let p = pulseProgress(time, cmjContactMs) {
                drawPulseRipple(center: CGPoint(x: toe.x, y: 0), pulse: p, color: gold)
            }
        } else if drop {
            if let p = pulseProgress(time, dropContactMs) {
                drawPulseRipple(center: CGPoint(x: toe.x, y: 0), pulse: p, color: guideColor(startAccentInt))
            }
            if let p = pulseProgress(time, reboundMs) {
                drawPulseRipple(center: CGPoint(x: toe.x, y: 0), pulse: p, color: mint)
            }
            if let p = pulseProgress(time, dropLandingMs) {
                drawPulseRipple(center: CGPoint(x: toe.x, y: 0), pulse: p, color: gold)
            }
        }
        restore()
    }

    /// Lens interior pass for the view-level masked overlay canvas.
    func drawLens(time: CGFloat, width: CGFloat, height: CGFloat) {
        let usesVertical = protocolKey == .cmj || protocolKey == .sj
            || protocolKey == .abalakov || protocolKey == .unilateral
        guard usesVertical || protocolKey == .dropJump else { return }
        save()
        ctx.scaleBy(x: width / 600, y: height / 330)
        if protocolKey == .dropJump {
            let insetX = 12 + (dropX - 12) * time.guidePhase(490, 970)
            let insetY = boxHeight * (1 - time.guidePhase(1010, 1100))
            lensInterior(pose: dropJumpPose(time), originX: insetX, elevation: insetY, time: time)
        } else {
            let pose: JumpPose
            switch protocolKey {
            case .sj:
                pose = cmjPose(time, squatStart: true)
            case .unilateral:
                pose = cmjPose(time, unilateral: true)
            default:
                pose = cmjPose(time)
            }
            lensInterior(pose: pose, time: time, mirror: protocolKey == .unilateral && sideIsLeft)
        }
        restore()
    }
}

// MARK: - Markers (Android GuideMarker windows)

struct GuideMarkerData: Identifiable {
    let id: String
    let timeMs: CGFloat
    let shortLabel: String
    let calloutLabel: String
    let hint: String
    let accent: Color
    let windowStartMs: CGFloat
    let windowEndMs: CGFloat
}

private func activeGuideMarker(_ markers: [GuideMarkerData], _ timeMs: CGFloat) -> GuideMarkerData? {
    markers.last { timeMs >= $0.windowStartMs && timeMs <= $0.windowEndMs }
}

// MARK: - Player (ported from Android GuidePlayer)

/// Render the athlete in the animation player and compact previews.
struct JumpGuideFrame: View {
    let protocolKey: SavedProtocol
    var sideIsLeft = true
    var markMovementStart = false
    var time: CGFloat?
    @Environment(\.guideModel) private var model
    @Environment(\.colorScheme) private var scheme

    private var previewTime: CGFloat {
        switch protocolKey {
        case .horizontal: return 4400
        case .dropJump: return dropContactMs
        case .sj: return 900
        case .unilateral: return 1450
        case .abalakov: return cmjApexMs
        default: return 1750
        }
    }

    var body: some View {
        let position = time ?? previewTime
        let female = model.resolved(for: protocolKey.rawValue) == .female
        Canvas { context, size in
            let scene = JumpGuideSceneRenderer(
                ctx: context, dark: scheme == .dark, female: female,
                protocolKey: protocolKey, sideIsLeft: sideIsLeft,
                markMovementStart: markMovementStart)
            scene.draw(time: position, width: size.width, height: size.height)
            let scale = size.width / 600
            scene.ctx.clip(to: Path(ellipseIn: CGRect(x: 380 * scale, y: 102 * scale,
                                                      width: 170 * scale, height: 170 * scale)))
            scene.drawLens(time: position, width: size.width, height: size.height)
        }
        .aspectRatio(600.0 / 330.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Athlete-pose preview strip matching Android 1.6 `JumpMarkingSheet`.
struct JumpMarkingPreviewCanvas: View {
    let advanced: Bool
    @Environment(\.guideModel) private var model
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let female = model.resolved(for: SavedProtocol.cmj.rawValue) == .female
        let all: [(CGFloat, Color)] = [
            (cmjStartMs, JumpGuidePalette.startColor(dark: dark)),
            (cmjTakeoffMs + 135, JumpGuidePalette.takeoffColor(dark: dark)),
            (cmjContactMs + 110, JumpGuidePalette.landingColor(dark: dark)),
        ]
        let markers = advanced ? all : Array(all.dropFirst())
        Canvas { context, size in
            guard !markers.isEmpty else { return }
            let slotWidth = size.width / CGFloat(markers.count)
            let poseWidth = min(slotWidth, size.height * 0.50)
            let poseHeight = size.height * 0.88
            let renderer = JumpGuideSceneRenderer(
                ctx: context,
                dark: dark,
                female: female,
                protocolKey: .cmj,
                sideIsLeft: true,
                markMovementStart: advanced
            )
            for (index, marker) in markers.enumerated() {
                let xCenter = slotWidth * (CGFloat(index) + 0.5)
                renderer.save()
                renderer.ctx.translateBy(x: xCenter - poseWidth / 2, y: 0)
                renderer.drawPreview(time: marker.0, width: poseWidth, height: poseHeight)
                renderer.restore()
                let dotRect = CGRect(x: xCenter - 2.5, y: size.height - 6, width: 5, height: 5)
                context.fill(Path(ellipseIn: dotRect), with: .color(marker.1))
            }
        }
        .accessibilityHidden(true)
    }
}

struct JumpAnimationGuideView: View {
    let protocolKey: SavedProtocol
    @Binding var side: String
    let markMovementStart: Bool
    let language: AppLanguage
    let description: String

    @Environment(\.openJumpTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var positionMs: CGFloat = 0
    @State private var playing = false
    @State private var showingPreview = false
    @State private var restartTick = 0
    @State private var didStart = false

    private let durationMs: CGFloat = 6000

    private var dark: Bool { colorScheme == .dark }

    private var reducedMotionFrameMs: CGFloat {
        switch protocolKey {
        case .sj: return 900
        case .dropJump: return dropContactMs
        case .horizontal: return 4800
        default: return cmjApexMs
        }
    }

    private var markers: [GuideMarkerData] {
        let startColor = JumpGuidePalette.startColor(dark: dark)
        let takeoffColor = JumpGuidePalette.takeoffColor(dark: dark)
        let landingColor = JumpGuidePalette.landingColor(dark: dark)
        func callout(_ titleKey: String) -> String {
            AppText.string("jumps.selector.markEvent", language: language)
                .replacingOccurrences(of: "%@", with: AppText.string(titleKey, language: language))
        }
        func hint(_ event: String) -> String {
            AppText.string("jumps.selector.hint.\(event)", language: language)
        }
        switch protocolKey {
        case .cmj, .abalakov, .unilateral, .asymmetry:
            var list: [GuideMarkerData] = []
            if markMovementStart {
                list.append(GuideMarkerData(
                    id: "start", timeMs: cmjStartMs,
                    shortLabel: AppText.string("guidance.event.shortMovementStart", language: language),
                    calloutLabel: callout("jumps.event.movementStart"),
                    hint: hint("MOVEMENT_START"), accent: startColor,
                    windowStartMs: 460, windowEndMs: 1150))
            }
            list.append(GuideMarkerData(
                id: "takeoff", timeMs: cmjTakeoffMs,
                shortLabel: AppText.string("jumps.event.takeoff", language: language),
                calloutLabel: callout("jumps.event.takeoff"),
                hint: hint("TAKEOFF"), accent: takeoffColor,
                windowStartMs: 2160, windowEndMs: 2820))
            list.append(GuideMarkerData(
                id: "landing", timeMs: cmjContactMs,
                shortLabel: AppText.string("jumps.event.landing", language: language),
                calloutLabel: callout("jumps.event.landing"),
                hint: hint("LANDING"), accent: landingColor,
                windowStartMs: 3420, windowEndMs: 4200))
            return list
        case .sj:
            return [
                GuideMarkerData(
                    id: "takeoff", timeMs: cmjTakeoffMs,
                    shortLabel: AppText.string("jumps.event.takeoff", language: language),
                    calloutLabel: callout("jumps.event.takeoff"),
                    hint: hint("TAKEOFF"), accent: takeoffColor,
                    windowStartMs: 2160, windowEndMs: 2820),
                GuideMarkerData(
                    id: "landing", timeMs: cmjContactMs,
                    shortLabel: AppText.string("jumps.event.landing", language: language),
                    calloutLabel: callout("jumps.event.landing"),
                    hint: hint("LANDING"), accent: landingColor,
                    windowStartMs: 3420, windowEndMs: 4200),
            ]
        case .dropJump:
            return [
                GuideMarkerData(
                    id: "initial_contact", timeMs: dropContactMs,
                    shortLabel: AppText.string("jumps.event.initialContact", language: language),
                    calloutLabel: callout("jumps.event.initialContact"),
                    hint: hint("INITIAL_CONTACT"), accent: startColor,
                    windowStartMs: 2100, windowEndMs: 2670),
                GuideMarkerData(
                    id: "takeoff", timeMs: reboundMs,
                    shortLabel: AppText.string("jumps.event.takeoff", language: language),
                    calloutLabel: callout("jumps.event.takeoff"),
                    hint: hint("TAKEOFF"), accent: takeoffColor,
                    windowStartMs: 2680, windowEndMs: 3320),
                GuideMarkerData(
                    id: "landing", timeMs: dropLandingMs,
                    shortLabel: AppText.string("jumps.event.landing", language: language),
                    calloutLabel: callout("jumps.event.landing"),
                    hint: hint("LANDING"), accent: landingColor,
                    windowStartMs: 3740, windowEndMs: 4500),
            ]
        case .horizontal:
            return [
                GuideMarkerData(
                    id: "takeoff", timeMs: longJumpMs,
                    shortLabel: AppText.string("jumps.event.takeoff", language: language),
                    calloutLabel: callout("jumps.event.takeoff"),
                    hint: AppText.string("guidance.instruction.horizontalStart", language: language),
                    accent: takeoffColor, windowStartMs: 1940, windowEndMs: 2640),
                GuideMarkerData(
                    id: "landing", timeMs: longLandingMs,
                    shortLabel: AppText.string("jumps.event.landing", language: language),
                    calloutLabel: callout("jumps.event.landing"),
                    hint: AppText.string("guidance.instruction.horizontalHeel", language: language),
                    accent: landingColor, windowStartMs: 3540, windowEndMs: 4400),
            ]
        }
    }

    private var activeMarker: GuideMarkerData? {
        markers.isEmpty ? nil : activeGuideMarker(markers, positionMs)
    }

    private func passed(_ index: Int) -> Bool {
        positionMs > markers[index].windowEndMs
    }

    private func replay() {
        showingPreview = false
        positionMs = 0
        restartTick += 1
        playing = true
    }

    private func jumpTo(_ targetMs: CGFloat) {
        showingPreview = false
        playing = false
        positionMs = min(max(targetMs, 0), durationMs)
    }

    private func resetPlayback() {
        if reduceMotion {
            showingPreview = true
            positionMs = reducedMotionFrameMs
            playing = false
        } else {
            showingPreview = false
            positionMs = 0
            restartTick += 1
            playing = true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OpenJumpSpacing.xs) {
            if protocolKey == .asymmetry || protocolKey == .unilateral {
                sideSelector
            }
            playerCard
                .id("\(protocolKey.rawValue)-\(side)-\(markMovementStart)")
        }
        .onAppear {
            if !didStart {
                didStart = true
                resetPlayback()
            }
        }
        .onChange(of: protocolKey) { _ in resetPlayback() }
        .onChange(of: side) { _ in resetPlayback() }
        .onChange(of: markMovementStart) { _ in resetPlayback() }
    }

    private var sideSelector: some View {
        HStack(spacing: OpenJumpSpacing.sm) {
            ForEach(["LEFT", "RIGHT"], id: \.self) { leg in
                let label = AppText.string(leg == "LEFT" ? "jumps.setup.left" : "jumps.setup.right", language: language)
                if protocolKey == .unilateral {
                    let selected = leg == side
                    Button { side = leg } label: {
                        Text(label)
                            .font(.subheadline.weight(selected ? .semibold : .regular))
                            .padding(.horizontal, OpenJumpSpacing.md)
                            .frame(minHeight: 36)
                            .foregroundStyle(selected ? theme.onPrimary : theme.onSurfaceVariant)
                            .background(selected ? theme.primary : theme.surfaceContainerHigh,
                                        in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
                    .accessibilityIdentifier("jumps.guide.side." + leg.lowercased())
                } else {
                    Text(label)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(theme.onSurfaceVariant)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var playerCard: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                JumpGuideFrame(protocolKey: protocolKey, sideIsLeft: side != "RIGHT",
                               markMovementStart: markMovementStart, time: positionMs)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(description)

                if let marker = activeMarker {
                    callout(marker)
                        .padding(10)
                        .transition(.opacity.combined(with: .offset(y: -8)))
                }
            }
            .animation(.easeInOut(duration: 0.25), value: activeMarker?.id)

            HStack(spacing: 4) {
                Button {
                    if showingPreview || positionMs >= durationMs { replay() } else { playing.toggle() }
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
                .foregroundStyle(theme.primary)
                .accessibilityLabel(AppText.string(playing ? "jumps.playback.pause" : "jumps.playback.play", language: language))
                .accessibilityIdentifier("jumps.guide.playPause")

                ZStack {
                    if !markers.isEmpty {
                        Canvas { context, size in
                            let centerY = size.height / 2
                            for marker in markers {
                                let fraction = min(max(CGFloat(marker.timeMs / durationMs), 0), 1)
                                let x = fraction * size.width
                                let isActive = marker.id == activeMarker?.id
                                var tick = Path()
                                tick.move(to: CGPoint(x: x, y: centerY - 7))
                                tick.addLine(to: CGPoint(x: x, y: centerY + 7))
                                context.stroke(tick, with: .color(marker.accent.opacity(isActive ? 0.95 : 0.55)),
                                               style: StrokeStyle(lineWidth: isActive ? 3 : 2, lineCap: .round))
                            }
                        }
                        .frame(height: 28)
                        .padding(.horizontal, 10)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(positionMs) },
                            set: { value in
                                showingPreview = false
                                playing = false
                                positionMs = CGFloat(min(max(value, 0), Double(durationMs)))
                            }),
                        in: 0...Double(durationMs))
                        .accessibilityLabel(AppText.string("guidance.player.position", language: language))
                        .accessibilityIdentifier("jumps.guide.seek")
                }
                .frame(maxWidth: .infinity)

                Button { replay() } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
                .foregroundStyle(theme.primary)
                .accessibilityLabel(AppText.string("guidance.player.replay", language: language))
                .accessibilityIdentifier("jumps.guide.replay")
            }
            .padding(.horizontal, 4)

            if !markers.isEmpty {
                Divider().overlay(theme.outlineVariant.opacity(0.45))
                HStack(spacing: 6) {
                    ForEach(Array(markers.enumerated()), id: \.element.id) { index, marker in
                        let isActive = marker.id == activeMarker?.id
                        let isPassed = passed(index)
                        Button { jumpTo(marker.timeMs) } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(marker.accent.opacity(isActive || isPassed ? 1 : 0.55))
                                    .frame(width: 7, height: 7)
                                Text(marker.shortLabel)
                                    .font(.caption.weight(isActive ? .bold : .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .foregroundStyle(isActive ? theme.onSurface : theme.onSurfaceVariant)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                isActive ? marker.accent.opacity(0.16) : (isPassed ? marker.accent.opacity(0.06) : theme.surfaceContainer),
                                in: Capsule())
                            .overlay(Capsule().stroke(
                                isActive ? marker.accent : (isPassed ? marker.accent.opacity(0.35) : theme.outlineVariant.opacity(0.5)),
                                lineWidth: isActive ? 1.2 : 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isActive ? [.isSelected, .isButton] : [.isButton])
                        .accessibilityIdentifier("jumps.guide.marker." + marker.id)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
        }
        .frame(maxWidth: 440)
        .background(theme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 18))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .frame(maxWidth: .infinity, alignment: .center)
        .task(id: "\(playing)-\(scenePhase == .active)-\(restartTick)-\(protocolKey.rawValue)-\(side)-\(markMovementStart)") {
            guard playing, scenePhase == .active, !Task.isCancelled else { return }
            let clock = ContinuousClock()
            var lastTick = clock.now
            while !Task.isCancelled && playing && positionMs < durationMs {
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                let now = clock.now
                let elapsed = lastTick.duration(to: now)
                lastTick = now
                let deltaMs = CGFloat(elapsed.components.seconds) * 1000
                    + CGFloat(elapsed.components.attoseconds) / 1e15
                let clampedDelta = min(max(deltaMs, 0), 100)
                positionMs = min(durationMs, positionMs + clampedDelta)
            }
            if !Task.isCancelled && positionMs >= durationMs { playing = false }
        }
    }

    private func callout(_ marker: GuideMarkerData) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Circle().fill(marker.accent).frame(width: 8, height: 8)
                Text(marker.calloutLabel)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(.white)
            }
            Text(marker.hint)
                .font(.caption2)
                .lineLimit(2)
                .foregroundStyle(Color(red: 0xE0 / 255.0, green: 0xEC / 255.0, blue: 0xE8 / 255.0))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: 225, alignment: .leading)
        .background(Color(red: 16 / 255.0, green: 30 / 255.0, blue: 29 / 255.0).opacity(0.85),
                    in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(marker.accent.opacity(0.55), lineWidth: 1))
        .id(marker.id)
        .transition(.opacity.combined(with: .offset(y: -8)))
    }
}
#endif
