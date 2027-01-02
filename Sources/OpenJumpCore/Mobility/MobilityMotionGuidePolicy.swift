import Foundation

/// A/B/C peak-pose landmark coordinates for one mobility test in the shared
/// 600 × 330 virtual artwork viewport. Ported from Android's
/// `MobilityIllustration.peakLandmarks` (same per-test anatomical positions),
/// so the iOS motion guide overlays the same guide assets at the same spots.
public struct MobilityLandmarkTriple: Equatable, Sendable {
    public let a: AnglePoint
    public let b: AnglePoint
    public let c: AnglePoint

    public init(a: AnglePoint, b: AnglePoint, c: AnglePoint) {
        self.a = a
        self.b = b
        self.c = c
    }
}

/// One instant of the animated angle sweep: start/end ray angles around B and
/// the moving point along the arc. Angles use the artwork coordinate system
/// (+x right, +y down) in radians.
public struct MobilityMotionSweep: Equatable, Sendable {
    public let startRadians: Double
    public let endRadians: Double
    public let radius: Double
    public let movingPoint: AnglePoint

    public init(
        startRadians: Double,
        endRadians: Double,
        radius: Double,
        movingPoint: AnglePoint
    ) {
        self.startRadians = startRadians
        self.endRadians = endRadians
        self.radius = radius
        self.movingPoint = movingPoint
    }
}

/// Pure geometry/timing for the per-test mobility motion guide. The guide
/// draws the static key-pose artwork and animates a test-specific A/B/C angle
/// sweep over the artwork's anatomical landmarks; it is a visual guide only
/// and never creates or changes a mobility reading.
public enum MobilityMotionGuidePolicy {
    public static let artworkWidth: Double = 600.0
    public static let artworkHeight: Double = 330.0
    /// One animation loop: 2.2 s smooth sweep to the peak pose, then a 1.0 s
    /// hold so the final landmark/angle can be read before restarting.
    public static let sweepDurationMs: Double = 2_200.0
    public static let cycleDurationMs: Double = 3_200.0

    /// Smoothstep easing (0...1); non-finite elapsed falls back to the final
    /// static pose. With Reduce Motion enabled the final pose is shown
    /// immediately and never animates.
    public static func progress(elapsedMs: Double, reduceMotion: Bool = false) -> Double {
        guard !reduceMotion else { return 1.0 }
        guard elapsedMs.isFinite else { return 1.0 }
        let cycle = cycleDurationMs
        var t = elapsedMs.truncatingRemainder(dividingBy: cycle)
        if t < 0 { t += cycle }
        guard t < sweepDurationMs else { return 1.0 }
        let u = min(max(t / sweepDurationMs, 0.0), 1.0)
        return u * u * (3.0 - 2.0 * u)
    }

    /// Per-test peak landmark coordinates in the 600 × 330 artwork viewport.
    public static func landmarks(for test: MobilityTest) -> MobilityLandmarkTriple {
        func p(_ x: Double, _ y: Double) -> AnglePoint { AnglePoint(x: x, y: y) }
        func along(_ origin: AnglePoint, _ length: Double, _ degrees: Double) -> AnglePoint {
            let radians = degrees * .pi / 180.0
            return p(origin.x + cos(radians) * length, origin.y + sin(radians) * length)
        }
        switch test {
        case .ankleLunge:
            let ankle = p(351, 260)
            return MobilityLandmarkTriple(a: p(386, 271), b: ankle, c: along(ankle, 82, -49))
        case .hipFlexion:
            let hip = p(304, 230)
            return MobilityLandmarkTriple(a: p(193, 230), b: hip, c: along(hip, 107, -111))
        case .shoulderFlexion:
            let shoulder = p(241, 230)
            return MobilityLandmarkTriple(a: p(352, 230), b: shoulder, c: along(shoulder, 87, -160))
        case .kneeFlexion:
            let hip = p(297, 230)
            let thigh = 107.0, shin = 105.0, ankleY = 243.5, flex = 132.0
            let dy = ankleY - hip.y
            let dx = sqrt(max(thigh * thigh + shin * shin
                + 2 * thigh * shin * cos(flex * .pi / 180.0) - dy * dy, 0.0))
            let ankle = p(hip.x + dx, ankleY)
            let direction = atan2(ankle.y - hip.y, ankle.x - hip.x) * 180.0 / .pi
            let femur = direction - atan2(
                shin * sin(flex * .pi / 180.0),
                thigh + shin * cos(flex * .pi / 180.0)
            ) * 180.0 / .pi
            return MobilityLandmarkTriple(a: hip, b: along(hip, thigh, femur), c: ankle)
        case .kneeExtension:
            let hip = p(297, 230)
            let thigh = 107.0, shin = 105.0, dy = -6.5
            let dx = sqrt(max((thigh + shin) * (thigh + shin) - dy * dy, 0.0))
            let start = atan2(dy, dx) * 180.0 / .pi
            let knee = along(hip, thigh, start)
            return MobilityLandmarkTriple(a: hip, b: knee, c: along(knee, shin, start))
        case .kneeAke9090:
            let hip = p(297, 262)
            let knee = along(hip, 107, -90)
            return MobilityLandmarkTriple(a: hip, b: knee, c: along(knee, 105, -70))
        case .shoulderAbduction:
            let shoulder = p(258, 169)
            return MobilityLandmarkTriple(
                a: along(shoulder, 86, 90), b: shoulder, c: along(shoulder, 65, -80)
            )
        case .elbowFlexion:
            let shoulder = p(242, 85), elbow = p(242, 150)
            return MobilityLandmarkTriple(a: shoulder, b: elbow, c: along(elbow, 56, -52))
        case .elbowExtension:
            let shoulder = p(242, 85), elbow = p(242, 150)
            return MobilityLandmarkTriple(a: shoulder, b: elbow, c: along(elbow, 56, 90))
        case .hipInternalRotation:
            let knee = p(338, 177)
            return MobilityLandmarkTriple(
                a: along(knee, 84, 90), b: knee, c: along(knee, 96, 53)
            )
        case .hipExternalRotation:
            let knee = p(338, 177)
            return MobilityLandmarkTriple(
                a: along(knee, 84, 90), b: knee, c: along(knee, 96, 124)
            )
        case .anklePlantarflexion:
            let ankle = p(430, 199)
            return MobilityLandmarkTriple(
                a: along(ankle, 47, -44), b: ankle, c: p(325, 199)
            )
        case .hipAbduction:
            let hip = p(297, 159)
            return MobilityLandmarkTriple(
                a: p(297, 117), b: hip, c: along(hip, 107, 34)
            )
        case .shoulderExternalRotation:
            let elbow = p(371, 203)
            return MobilityLandmarkTriple(
                a: along(elbow, 93, -90), b: elbow, c: along(elbow, 78, -157)
            )
        case .shoulderInternalRotation:
            let elbow = p(371, 203)
            return MobilityLandmarkTriple(
                a: along(elbow, 93, -90), b: elbow, c: along(elbow, 78, -30)
            )
        case .modifiedThomas:
            let hip = p(286, 164)
            return MobilityLandmarkTriple(
                a: along(hip, 118, 0), b: hip, c: along(hip, 107, 10)
            )
        case .elyTest:
            let hip = p(277, 213), knee = p(384, 213)
            return MobilityLandmarkTriple(a: hip, b: knee, c: along(knee, 105, -127))
        }
    }

    public static func isWithinArtwork(_ point: AnglePoint) -> Bool {
        point.x.isFinite && point.y.isFinite
            && point.x >= 0 && point.x <= artworkWidth
            && point.y >= 0 && point.y <= artworkHeight
    }

    /// Sweep from ray B→A toward ray B→C over the smaller interior angle.
    /// Returns nil for degenerate/non-finite geometry; `progress` is clamped.
    public static func sweep(
        for test: MobilityTest,
        progress rawProgress: Double
    ) -> MobilityMotionSweep? {
        let l = landmarks(for: test)
        guard l.a.isFinite, l.b.isFinite, l.c.isFinite else { return nil }
        let baX = l.a.x - l.b.x, baY = l.a.y - l.b.y
        let bcX = l.c.x - l.b.x, bcY = l.c.y - l.b.y
        let lenA = hypot(baX, baY), lenC = hypot(bcX, bcY)
        guard lenA > 1e-6, lenC > 1e-6 else { return nil }
        let start = atan2(baY, baX)
        let endBase = atan2(bcY, bcX)
        var delta = endBase - start
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        let progress = rawProgress.isFinite ? min(max(rawProgress, 0.0), 1.0) : 1.0
        let radius = max(14.0, min(96.0, min(lenA, lenC) * 0.42))
        let angle = start + delta * progress
        let moving = AnglePoint(
            x: l.b.x + cos(angle) * radius,
            y: l.b.y + sin(angle) * radius
        )
        guard moving.isFinite, radius.isFinite else { return nil }
        return MobilityMotionSweep(
            startRadians: start,
            endRadians: start + delta,
            radius: radius,
            movingPoint: moving
        )
    }
}
