import XCTest
@testable import OpenJumpCore

final class MobilityMotionGuidePolicyTests: XCTestCase {
    func testEveryTestHasFiniteInArtworkLandmarks() {
        XCTAssertEqual(MobilityMotionGuidePolicy.artworkWidth, 600)
        XCTAssertEqual(MobilityMotionGuidePolicy.artworkHeight, 330)
        for test in MobilityTest.allCases {
            let l = MobilityMotionGuidePolicy.landmarks(for: test)
            for point in [l.a, l.b, l.c] {
                XCTAssertTrue(MobilityMotionGuidePolicy.isWithinArtwork(point), "\(test): \(point)")
                XCTAssertTrue(point.isFinite, "\(test)")
            }
            // Distinct landmarks: no degenerate peak cue.
            XCTAssertGreaterThan(hypot(l.a.x - l.b.x, l.a.y - l.b.y), 1, "\(test) A/B")
            XCTAssertGreaterThan(hypot(l.c.x - l.b.x, l.c.y - l.b.y), 1, "\(test) C/B")
            let sweep = MobilityMotionGuidePolicy.sweep(for: test, progress: 0.5)
            XCTAssertNotNil(sweep, "\(test)")
            XCTAssertTrue(MobilityMotionGuidePolicy.isWithinArtwork(sweep?.movingPoint ?? AnglePoint(x: -1, y: -1)), "\(test) moving")
        }
    }

    /// Pin representative landmark coordinates to Android
    /// `MobilityIllustration.peakLandmarks` (600 × 330 space) so a future
    /// refactor cannot silently shift the guide overlay.
    func testRepresentativeLandmarksMatchAndroidPeakCoordinates() throws {
        let ankle = MobilityMotionGuidePolicy.landmarks(for: .ankleLunge)
        XCTAssertEqual(ankle.a.x, 386, accuracy: 1e-9)
        XCTAssertEqual(ankle.a.y, 271, accuracy: 1e-9)
        XCTAssertEqual(ankle.b.x, 351, accuracy: 1e-9)
        XCTAssertEqual(ankle.b.y, 260, accuracy: 1e-9)
        XCTAssertEqual(ankle.c.x, 351 + 82 * cos(-49.0 * .pi / 180), accuracy: 1e-9)
        XCTAssertEqual(ankle.c.y, 260 + 82 * sin(-49.0 * .pi / 180), accuracy: 1e-9)

        // knee flexion peak is computed like Android (`flex=132°`, dy=13.5).
        let flex = 132.0 * .pi / 180.0
        let thigh = 107.0, shin = 105.0, dy = 13.5
        let dx = sqrt(thigh * thigh + shin * shin + 2 * thigh * shin * cos(flex) - dy * dy)
        let femur = atan2(dy, dx) - atan2(shin * sin(flex), thigh + shin * cos(flex))
        let kneeFlex = MobilityMotionGuidePolicy.landmarks(for: .kneeFlexion)
        XCTAssertEqual(kneeFlex.a.x, 297, accuracy: 1e-9)
        XCTAssertEqual(kneeFlex.a.y, 230, accuracy: 1e-9)
        XCTAssertEqual(kneeFlex.c.x, 297 + dx, accuracy: 1e-9)
        XCTAssertEqual(kneeFlex.c.y, 243.5, accuracy: 1e-9)
        XCTAssertEqual(kneeFlex.b.x, 297 + thigh * cos(femur), accuracy: 1e-9)
        XCTAssertEqual(kneeFlex.b.y, 230 + thigh * sin(femur), accuracy: 1e-9)

        let abd = MobilityMotionGuidePolicy.landmarks(for: .shoulderAbduction)
        XCTAssertEqual(abd.b.x, 258, accuracy: 1e-9)
        XCTAssertEqual(abd.b.y, 169, accuracy: 1e-9)
        XCTAssertEqual(abd.a.x, 258, accuracy: 1e-9)
        XCTAssertEqual(abd.a.y, 255, accuracy: 1e-9)
        XCTAssertEqual(abd.c.x, 258 + 65 * cos(-80.0 * .pi / 180), accuracy: 1e-9)

        let thomas = MobilityMotionGuidePolicy.landmarks(for: .modifiedThomas)
        XCTAssertEqual(thomas.a.x, 404, accuracy: 1e-9)
        XCTAssertEqual(thomas.a.y, 164, accuracy: 1e-9)
        XCTAssertEqual(thomas.b.x, 286, accuracy: 1e-9)
        XCTAssertEqual(thomas.b.y, 164, accuracy: 1e-9)
        XCTAssertEqual(thomas.c.x, 286 + 107 * cos(10.0 * .pi / 180), accuracy: 1e-9)

        let ely = MobilityMotionGuidePolicy.landmarks(for: .elyTest)
        XCTAssertEqual(ely.a.x, 277, accuracy: 1e-9)
        XCTAssertEqual(ely.b.x, 384, accuracy: 1e-9)
        XCTAssertEqual(ely.c.x, 384 + 105 * cos(-127.0 * .pi / 180), accuracy: 1e-9)
        XCTAssertEqual(ely.c.y, 213 + 105 * sin(-127.0 * .pi / 180), accuracy: 1e-9)

        let internalRot = MobilityMotionGuidePolicy.landmarks(for: .shoulderInternalRotation)
        XCTAssertEqual(internalRot.a.x, 371, accuracy: 1e-9)
        XCTAssertEqual(internalRot.a.y, 110, accuracy: 1e-9)
        XCTAssertEqual(internalRot.c.x, 371 + 78 * cos(-30.0 * .pi / 180), accuracy: 1e-9)
    }

    func testSweepStartsOnBAEndsOnBCAndUsesSmallerArc() throws {
        for test in MobilityTest.allCases {
            let l = MobilityMotionGuidePolicy.landmarks(for: test)
            let start = try XCTUnwrap(MobilityMotionGuidePolicy.sweep(for: test, progress: 0))
            let end = try XCTUnwrap(MobilityMotionGuidePolicy.sweep(for: test, progress: 1))
            XCTAssertEqual(start.radius, end.radius, accuracy: 1e-9)
            // Endpoints lie on rays B→A / B→C at the radius.
            let distA = hypot(start.movingPoint.x - l.b.x, start.movingPoint.y - l.b.y)
            let distC = hypot(end.movingPoint.x - l.b.x, end.movingPoint.y - l.b.y)
            XCTAssertEqual(distA, start.radius, accuracy: 1e-6, "\(test) start radius")
            XCTAssertEqual(distC, start.radius, accuracy: 1e-6, "\(test) end radius")
            let crossA = (start.movingPoint.x - l.b.x) * (l.a.y - l.b.y)
                - (start.movingPoint.y - l.b.y) * (l.a.x - l.b.x)
            let crossC = (end.movingPoint.x - l.b.x) * (l.c.y - l.b.y)
                - (end.movingPoint.y - l.b.y) * (l.c.x - l.b.x)
            XCTAssertEqual(crossA, 0, accuracy: 1e-5, "\(test) start collinear with BA")
            XCTAssertEqual(crossC, 0, accuracy: 1e-5, "\(test) end collinear with BC")
            // Smaller sweep: |delta| <= pi.
            XCTAssertLessThanOrEqual(abs(end.endRadians - start.startRadians), .pi + 1e-9, "\(test)")
            // Monotonic angular progression at 25/50/75%.
            let angles = [0.25, 0.5, 0.75].map { progress -> Double in
                let s = MobilityMotionGuidePolicy.sweep(for: test, progress: progress)!
                let angle = atan2(s.movingPoint.y - l.b.y, s.movingPoint.x - l.b.x)
                return normalizedDelta(from: start.startRadians, to: angle)
            }
            let delta = normalizedDelta(from: start.startRadians, to: end.endRadians)
            XCTAssertEqual(angles[0], delta * 0.25, accuracy: 1e-5, "\(test) 25%")
            XCTAssertEqual(angles[1], delta * 0.5, accuracy: 1e-5, "\(test) 50%")
            XCTAssertEqual(angles[2], delta * 0.75, accuracy: 1e-5, "\(test) 75%")
        }
    }

    func testProgressLoopSmoothstepHoldAndReduceMotion() {
        let reduce = { MobilityMotionGuidePolicy.progress(elapsedMs: 500, reduceMotion: true) }
        XCTAssertEqual(reduce(), 1.0)
        XCTAssertEqual(MobilityMotionGuidePolicy.progress(elapsedMs: 0), 0.0)
        XCTAssertEqual(MobilityMotionGuidePolicy.progress(elapsedMs: MobilityMotionGuidePolicy.sweepDurationMs / 2), 0.5, accuracy: 1e-9)
        XCTAssertEqual(MobilityMotionGuidePolicy.progress(elapsedMs: MobilityMotionGuidePolicy.sweepDurationMs), 1.0)
        XCTAssertEqual(MobilityMotionGuidePolicy.progress(elapsedMs: 2_900), 1.0, "hold after sweep")
        // Loops at cycle boundary; negative/non-finite handled.
        XCTAssertEqual(MobilityMotionGuidePolicy.progress(elapsedMs: MobilityMotionGuidePolicy.cycleDurationMs), 0.0)
        XCTAssertEqual(
            MobilityMotionGuidePolicy.progress(elapsedMs: -MobilityMotionGuidePolicy.cycleDurationMs + 1_100),
            0.5,
            accuracy: 1e-9
        )
        XCTAssertEqual(MobilityMotionGuidePolicy.progress(elapsedMs: .nan), 1.0)
        XCTAssertEqual(MobilityMotionGuidePolicy.progress(elapsedMs: .infinity), 1.0)
        // Monotonic sweep.
        var previous = -1.0
        for ms in stride(from: 0.0, through: MobilityMotionGuidePolicy.sweepDurationMs, by: 100) {
            let p = MobilityMotionGuidePolicy.progress(elapsedMs: ms)
            XCTAssertGreaterThanOrEqual(p, previous)
            previous = p
        }
    }

    func testDegenerateGeometryAndClamping() {
        // Zero-distance input is rejected only if we construct it manually:
        // all real cues are valid, so verify clamping of progress extremes.
        for test in MobilityTest.allCases {
            let below = MobilityMotionGuidePolicy.sweep(for: test, progress: -3)
            let above = MobilityMotionGuidePolicy.sweep(for: test, progress: 9)
            let zero = MobilityMotionGuidePolicy.sweep(for: test, progress: 0)
            let one = MobilityMotionGuidePolicy.sweep(for: test, progress: 1)
            XCTAssertEqual(below, zero)
            XCTAssertEqual(above, one)
            XCTAssertEqual(MobilityMotionGuidePolicy.sweep(for: test, progress: .nan), one)
        }
    }

    private func normalizedDelta(from start: Double, to end: Double) -> Double {
        var delta = end - start
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        return delta
    }
}
