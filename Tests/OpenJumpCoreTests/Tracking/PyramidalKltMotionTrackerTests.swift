import XCTest
@testable import OpenJumpCore

/// Slice 9A/9E: synthetic disc tracking. A bright disc translates over a
/// flat background; the tracker must follow it with sub-pixel mean error,
/// report high confidence, and honestly report LOST under occlusion.
final class PyramidalKltMotionTrackerTests: XCTestCase {
    private let width = 180
    private let height = 140

    private func frame(discCenter: TrackingPoint?, radius: Double = 12) throws -> GrayscaleFrame {
        var luma = [UInt8](repeating: 40, count: width * height)
        if let discCenter {
            for y in 0..<height {
                for x in 0..<width {
                    let dx = Double(x) - discCenter.x
                    let dy = Double(y) - discCenter.y
                    let d = (dx * dx + dy * dy).squareRoot()
                    let coverage = min(max((radius - d) / 1.5 + 0.5, 0.0), 1.0)
                    luma[y * width + x] = UInt8((40.0 + 180.0 * coverage).rounded())
                }
            }
        }
        return try GrayscaleFrame(width: width, height: height, luma: luma)
    }

    func testTracksTranslatingDiscWithSubPixelError() throws {
        let tracker = PyramidalKltMotionTracker()
        var center = TrackingPoint(x: 60, y: 70)
        _ = tracker.initialize(frame: try frame(discCenter: center), timestampUs: 0, seed: center)
        XCTAssertFalse(tracker.activeFeaturePoints.isEmpty)
        var errors: [Double] = []
        var last: TrackingObservation?
        for step in 1...24 {
            center = TrackingPoint(x: 60 + 1.5 * Double(step), y: 70 + 0.4 * Double(step))
            let obs = tracker.track(frame: try frame(discCenter: center), timestampUs: Int64(step) * 8333)
            last = obs
            if let point = obs.point {
                errors.append(((point.x - center.x) * (point.x - center.x)
                    + (point.y - center.y) * (point.y - center.y)).squareRoot())
            }
        }
        let meanError = errors.reduce(0, +) / Double(max(errors.count, 1))
        XCTAssertLessThan(meanError, 1.5, "mean error \(meanError) over \(errors.count) frames")
        XCTAssertEqual(last?.status, .tracked)
        XCTAssertGreaterThan(last?.confidence ?? 0, 0.6)
    }

    func testOcclusionBecomesLostWithNilPoint() throws {
        let tracker = PyramidalKltMotionTracker()
        let center = TrackingPoint(x: 80, y: 70)
        _ = tracker.initialize(frame: try frame(discCenter: center), timestampUs: 0, seed: center)
        var sawLost = false
        for step in 1...10 {
            let moving = TrackingPoint(x: 80 + Double(step), y: 70)
            let obs = tracker.track(
                frame: try frame(discCenter: step <= 2 ? moving : nil),
                timestampUs: Int64(step) * 8333
            )
            if obs.status == .lost {
                XCTAssertNil(obs.point)
                sawLost = true
                break
            }
        }
        XCTAssertTrue(sawLost, "tracker must honestly report LOST under full occlusion")
    }

    func testDeterministicSameInputSameOutput() throws {
        func run() throws -> [TrackingObservation] {
            let tracker = PyramidalKltMotionTracker()
            var center = TrackingPoint(x: 60, y: 70)
            _ = tracker.initialize(frame: try frame(discCenter: center), timestampUs: 0, seed: center)
            var out: [TrackingObservation] = []
            for step in 1...6 {
                center = TrackingPoint(x: 60 + Double(step), y: 70)
                out.append(tracker.track(frame: try frame(discCenter: center), timestampUs: Int64(step) * 8333))
            }
            return out
        }
        XCTAssertEqual(try run(), try run())
    }

    func testRobustEstimatorRejectsOutliers() throws {
        let motions = (0..<8).map { i in
            RobustMotionEstimator.FeatureMotion(
                from: TrackingPoint(x: Double(i * 10), y: 50),
                to: TrackingPoint(x: Double(i * 10) + 2.0, y: 51.0)
            )
        } + [
            RobustMotionEstimator.FeatureMotion(from: TrackingPoint(x: 0, y: 0), to: TrackingPoint(x: 40, y: -30)),
            RobustMotionEstimator.FeatureMotion(from: TrackingPoint(x: 5, y: 5), to: TrackingPoint(x: -25, y: 20)),
        ]
        let estimate = RobustMotionEstimator.estimate(
            attemptedFeatures: 10, motions: motions, regionWidth: 110, regionHeight: 110, minimumSupport: 8)
        let unwrapped = try XCTUnwrap(estimate)
        XCTAssertEqual(unwrapped.dx, 2.0, accuracy: 1e-9)
        XCTAssertEqual(unwrapped.dy, 1.0, accuracy: 1e-9)
        XCTAssertEqual(unwrapped.inliers.count, 8)
        XCTAssertGreaterThan(unwrapped.confidence, 0.5)
        XCTAssertNil(RobustMotionEstimator.estimate(
            attemptedFeatures: 0, motions: [], regionWidth: 100, regionHeight: 100, minimumSupport: 8))
    }

    // MARK: - Buffer-reuse / geometry regressions (optimized pyramid path)

    /// Disc frame at arbitrary geometry; `stridePadding` fills rows beyond
    /// `width` with garbage that must never be read as pixels.
    private func sizedFrame(width: Int, height: Int, discCenter: TrackingPoint?, radius: Double = 12, stridePadding: Int = 0) throws -> GrayscaleFrame {
        let stride = width + stridePadding
        var luma = [UInt8](repeating: 255, count: stride * height)
        for y in 0..<height {
            for x in 0..<width {
                var value: UInt8 = 40
                if let discCenter {
                    let dx = Double(x) - discCenter.x
                    let dy = Double(y) - discCenter.y
                    let d = (dx * dx + dy * dy).squareRoot()
                    let coverage = min(max((radius - d) / 1.5 + 0.5, 0.0), 1.0)
                    value = UInt8((40.0 + 180.0 * coverage).rounded())
                }
                luma[y * stride + x] = value
            }
        }
        return try GrayscaleFrame(width: width, height: height, luma: luma, stride: stride)
    }

    func testTracksOnOddDimensionsWithStridedRows() throws {
        // 181x139 exercises the pyramid's odd-size downsampling; stride >
        // width with 255 padding catches any dense-row assumption in the
        // pointer-based paths.
        let w = 181, h = 139
        let tracker = PyramidalKltMotionTracker()
        var center = TrackingPoint(x: 60, y: 70)
        _ = tracker.initialize(
            frame: try sizedFrame(width: w, height: h, discCenter: center, stridePadding: 13),
            timestampUs: 0, seed: center)
        var errors: [Double] = []
        var last: TrackingObservation?
        for step in 1...12 {
            center = TrackingPoint(x: 60 + Double(step), y: 70 + 0.5 * Double(step))
            let obs = tracker.track(
                frame: try sizedFrame(width: w, height: h, discCenter: center, stridePadding: 13),
                timestampUs: Int64(step) * 8333)
            last = obs
            if let point = obs.point {
                errors.append(((point.x - center.x) * (point.x - center.x)
                    + (point.y - center.y) * (point.y - center.y)).squareRoot())
            }
        }
        let meanError = errors.reduce(0, +) / Double(max(errors.count, 1))
        XCTAssertEqual(errors.count, 12, "every strided odd-size frame must track")
        XCTAssertLessThan(meanError, 1.5, "mean error \(meanError)")
        XCTAssertEqual(last?.status, .tracked)
    }

    func testFrameSizeChangeDoesNotTrapAndReinitializeTracks() throws {
        let tracker = PyramidalKltMotionTracker()
        var center = TrackingPoint(x: 60, y: 70)
        _ = tracker.initialize(frame: try frame(discCenter: center), timestampUs: 0, seed: center)
        _ = tracker.track(frame: try frame(discCenter: TrackingPoint(x: 61, y: 70)), timestampUs: 8333)
        // A differently-sized frame reuses neither pyramid level nor scratch
        // shapes; it must fail honestly (or track), never trap.
        let resized = tracker.track(
            frame: try sizedFrame(width: 121, height: 99, discCenter: TrackingPoint(x: 50, y: 50)),
            timestampUs: 16666)
        if resized.point == nil {
            XCTAssertNotEqual(resized.status, .tracked)
        }
        // Re-seeding on the new geometry restores tracking.
        center = TrackingPoint(x: 50, y: 50)
        _ = tracker.initialize(
            frame: try sizedFrame(width: 121, height: 99, discCenter: center),
            timestampUs: 24999, seed: center)
        let obs = tracker.track(
            frame: try sizedFrame(width: 121, height: 99, discCenter: TrackingPoint(x: 51.5, y: 50.5)),
            timestampUs: 33332)
        XCTAssertEqual(obs.status, .tracked)
        let point = try XCTUnwrap(obs.point)
        XCTAssertLessThan(abs(point.x - 51.5), 2.0)
        XCTAssertLessThan(abs(point.y - 50.5), 2.0)
    }

    func testSeedNearBorderNeverTraps() throws {
        // Features seeded close to the corner exercise the non-interior
        // fallback path; the tracker may track approximately or report
        // lost/uncertain honestly, but must not trap.
        let tracker = PyramidalKltMotionTracker()
        let center = TrackingPoint(x: 16, y: 16)
        _ = tracker.initialize(frame: try frame(discCenter: center), timestampUs: 0, seed: center)
        for step in 1...6 {
            let moved = TrackingPoint(x: 16 + Double(step), y: 16)
            let obs = tracker.track(frame: try frame(discCenter: moved), timestampUs: Int64(step) * 8333)
            if let point = obs.point {
                XCTAssertLessThan(abs(point.x - moved.x), 4.0)
                XCTAssertLessThan(abs(point.y - moved.y), 4.0)
            } else {
                XCTAssertNotEqual(obs.status, .tracked)
            }
        }
    }

    func testResetThenReinitializeTracksAgain() throws {
        let tracker = PyramidalKltMotionTracker()
        var center = TrackingPoint(x: 60, y: 70)
        _ = tracker.initialize(frame: try frame(discCenter: center), timestampUs: 0, seed: center)
        _ = tracker.track(frame: try frame(discCenter: TrackingPoint(x: 62, y: 70)), timestampUs: 8333)
        tracker.reset()
        XCTAssertTrue(tracker.activeFeaturePoints.isEmpty)
        center = TrackingPoint(x: 40, y: 60)
        _ = tracker.initialize(frame: try frame(discCenter: center), timestampUs: 16666, seed: center)
        XCTAssertFalse(tracker.activeFeaturePoints.isEmpty)
        let obs = tracker.track(frame: try frame(discCenter: TrackingPoint(x: 41.5, y: 60.5)), timestampUs: 24999)
        XCTAssertEqual(obs.status, .tracked)
        let point = try XCTUnwrap(obs.point)
        XCTAssertLessThan(abs(point.x - 41.5), 2.0)
        XCTAssertLessThan(abs(point.y - 60.5), 2.0)
    }

    func testTemplateCaptureFailsOnFlatPatch() throws {
        let flat = try GrayscaleFrame(width: 60, height: 60, luma: [UInt8](repeating: 128, count: 3600))
        XCTAssertNil(FreePointTemplate.capture(frame: flat, seed: TrackingPoint(x: 30, y: 30)))
        let textured = try frame(discCenter: TrackingPoint(x: 30, y: 30))
        let template = FreePointTemplate.capture(frame: textured, seed: TrackingPoint(x: 30, y: 30))
        XCTAssertNotNil(template)
        let match = template?.refineCenter(
            frame: textured, predictedCenter: TrackingPoint(x: 32, y: 30))
        XCTAssertNotNil(match)
        XCTAssertGreaterThan(match?.score ?? -1, 0.8)
    }

    func testTracksDimLowContrastFreePointWithoutLosingLock() throws {
        func dimFrame(cx: Int, cy: Int) throws -> GrayscaleFrame {
            var pixels = [UInt8](repeating: 18, count: width * height)
            for y in -20...20 {
                for x in -20...20 {
                    let px = cx + x
                    let py = cy + y
                    guard px >= 0, px < width, py >= 0, py < height else { continue }
                    let checker = (((x + 20) / 4 + (y + 20) / 4) % 2 == 0) ? 44 : 22
                    let detail = (x * 13 + y * 7) & 7
                    pixels[py * width + px] = UInt8(max(checker - detail, 0))
                }
            }
            return try GrayscaleFrame(width: width, height: height, luma: pixels)
        }
        let tracker = PyramidalKltMotionTracker()
        let seed = TrackingPoint(x: 80, y: 90)
        let initial = tracker.initialize(frame: try dimFrame(cx: 80, cy: 90), timestampUs: 0, seed: seed)
        XCTAssertNotEqual(initial.status, .lost)
        XCTAssertNotNil(tracker.lumaGainLut, "dim ROI should lock a contrast-gain LUT")
        var last = initial
        for step in 1...8 {
            last = tracker.track(
                frame: try dimFrame(cx: 80 + step, cy: 90 - step * 2),
                timestampUs: Int64(step) * 16_667
            )
            XCTAssertNotEqual(last.status, .lost, "frame \(step) lost on dim free point")
        }
        let point = try XCTUnwrap(last.point)
        XCTAssertEqual(point.x, 88, accuracy: 2.5)
        XCTAssertEqual(point.y, 74, accuracy: 2.5)
    }

    func testBrightSceneKeepsLumaUnchanged() throws {
        let tracker = PyramidalKltMotionTracker()
        let center = TrackingPoint(x: 60, y: 70)
        _ = tracker.initialize(frame: try frame(discCenter: center), timestampUs: 0, seed: center)
        XCTAssertNil(tracker.lumaGainLut)
    }

    func testPlateModeSeedsAndKeepsFeaturesInsideCalibratedEllipse() throws {
        let target = PlateEllipseTarget.circular(diameterPx: 28)
        let tracker = PyramidalKltMotionTracker()
        var center = TrackingPoint(x: 60, y: 70)
        let initial = tracker.initialize(
            frame: try frame(discCenter: center, radius: 14),
            timestampUs: 0, seed: center, plateTarget: target
        )
        XCTAssertNotEqual(initial.status, .lost)
        XCTAssertFalse(tracker.activeFeaturePoints.isEmpty)
        for point in tracker.activeFeaturePoints {
            XCTAssertLessThanOrEqual(
                target.normalizedDistance(point: point, center: center), 1.04,
                "initial plate features must be seeded inside the calibrated ellipse"
            )
        }
        for step in 1...8 {
            center = TrackingPoint(x: 60 + Double(step), y: 70 - 0.5 * Double(step))
            let obs = tracker.track(
                frame: try frame(discCenter: center, radius: 14),
                timestampUs: Int64(step) * 8333
            )
            XCTAssertNotEqual(obs.status, .lost)
            XCTAssertFalse(tracker.activeFeaturePoints.isEmpty)
            for point in tracker.activeFeaturePoints {
                XCTAssertLessThanOrEqual(
                    target.normalizedDistance(point: point, center: center), 1.08,
                    "tracked features must be pruned outside the calibrated ellipse"
                )
            }
        }
    }

    func testReanchorIntervalConfigDefaultsToOneAndSkipsIntermediateFrames() throws {
        var config = TrackingConfig()
        XCTAssertEqual(config.reanchorIntervalFrames, 1)
        config.reanchorIntervalFrames = 2
        let tracker = PyramidalKltMotionTracker(config: config)
        let center = TrackingPoint(x: 60, y: 70)
        _ = tracker.initialize(
            frame: try frame(discCenter: center),
            timestampUs: 0, seed: center,
            plateTarget: PlateEllipseTarget.circular(diameterPx: 24)
        )
        let obs = tracker.track(
            frame: try frame(discCenter: TrackingPoint(x: 61, y: 70)),
            timestampUs: 8333
        )
        XCTAssertEqual(obs.status, .tracked)
    }

    func testTracksFastMotionAcrossAdaptivePyramidLevels() throws {
        let w = 640
        let h = 360
        func texturedFrame(cx: Double, cy: Double) throws -> GrayscaleFrame {
            var pixels = [UInt8](repeating: 30, count: w * h)
            let radius = 32
            let icx = Int(cx.rounded())
            let icy = Int(cy.rounded())
            for y in max(0, icy - radius)...min(h - 1, icy + radius) {
                for x in max(0, icx - radius)...min(w - 1, icx + radius) {
                    let dx = x - icx
                    let dy = y - icy
                    guard dx * dx + dy * dy <= radius * radius else { continue }
                    let block = ((dx + radius) / 6 + (dy + radius) / 6) % 2 == 0
                    pixels[y * w + x] = block ? 210 : 60
                }
            }
            return try GrayscaleFrame(width: w, height: h, luma: pixels)
        }
        let tracker = PyramidalKltMotionTracker()
        let start = TrackingPoint(x: 200, y: 260)
        let initial = tracker.initialize(frame: try texturedFrame(cx: start.x, cy: start.y), timestampUs: 0, seed: start)
        XCTAssertNotEqual(initial.status, .lost)

        var last = initial
        var cur = start
        for step in 1...6 {
            cur = TrackingPoint(x: cur.x + 8.0, y: cur.y - 24.0)
            last = tracker.track(
                frame: try texturedFrame(cx: cur.x, cy: cur.y),
                timestampUs: Int64(step) * 16_667
            )
            XCTAssertNotEqual(last.status, .lost, "fast frame \(step) lost lock")
        }
        let pt = try XCTUnwrap(last.point)
        XCTAssertEqual(pt.x, cur.x, accuracy: 2.0)
        XCTAssertEqual(pt.y, cur.y, accuracy: 2.0)
    }

    func testPersistentTemplatesResistDriftOverLongSet() throws {
        let w = 240
        let h = 240
        func texturedFrame(cx: Double, cy: Double) throws -> GrayscaleFrame {
            var pixels = [UInt8](repeating: 40, count: w * h)
            let half = 24
            let icx = Int(cx.rounded())
            let icy = Int(cy.rounded())
            for y in max(0, icy - half)...min(h - 1, icy + half) {
                for x in max(0, icx - half)...min(w - 1, icx + half) {
                    let dx = x - icx
                    let dy = y - icy
                    let cell = ((dx + half) / 6 + (dy + half) / 6) % 2 == 0
                    let ring = abs(dx) > 18 || abs(dy) > 18
                    pixels[y * w + x] = ring ? 160 : (cell ? 225 : 45)
                }
            }
            return try GrayscaleFrame(width: w, height: h, luma: pixels)
        }
        let tracker = PyramidalKltMotionTracker()
        let origin = TrackingPoint(x: 120, y: 120)
        let initObs = tracker.initialize(frame: try texturedFrame(cx: origin.x, cy: origin.y), timestampUs: 0, seed: origin)
        XCTAssertNotEqual(initObs.status, .lost)

        var last = initObs
        for step in 1...36 {
            let phase = Double(step) / 18.0 * .pi * 2.0
            let cy = origin.y + sin(phase) * 28.0
            last = tracker.track(
                frame: try texturedFrame(cx: origin.x, cy: cy),
                timestampUs: Int64(step) * 16_667
            )
            XCTAssertNotEqual(last.status, .lost, "drift frame \(step) lost lock")
        }
        let finalPt = try XCTUnwrap(last.point)
        XCTAssertEqual(finalPt.x, origin.x, accuracy: 1.5)
        XCTAssertEqual(finalPt.y, origin.y, accuracy: 1.5)
    }

    func testSobelNmsRejectsNoisyFlatRegionAndLocksTrueCorners() throws {
        let w = 200
        let h = 200
        var pixels = [UInt8](repeating: 40, count: w * h)
        // Low-amplitude deterministic sensor noise across entire image
        for y in 0..<h {
            for x in 0..<w {
                let n = ((x * 37 + y * 17) % 5) - 2
                pixels[y * w + x] = UInt8(40 + n)
            }
        }
        // Distinct bright textured squares (real corners) away from flat center (100,100)
        let centers = [(86, 86), (114, 86), (86, 114), (114, 114)]
        for (cx, cy) in centers {
            for y in (cy - 5)...(cy + 5) {
                for x in (cx - 5)...(cx + 5) {
                    pixels[y * w + x] = 220
                }
            }
        }
        let f = try GrayscaleFrame(width: w, height: h, luma: pixels)
        let tracker = PyramidalKltMotionTracker()
        let obs = tracker.initialize(frame: f, timestampUs: 0, seed: TrackingPoint(x: 100, y: 100))
        XCTAssertNotEqual(obs.status, .lost)
        XCTAssertFalse(tracker.activeFeaturePoints.isEmpty)
        for pt in tracker.activeFeaturePoints {
            let nearCorner = centers.contains { hypot(pt.x - Double($0.0), pt.y - Double($0.1)) <= 12.0 }
            XCTAssertTrue(nearCorner, "feature at (\(pt.x), \(pt.y)) locked on noise instead of real corner")
        }
    }

    func testFreePointExpandsRoiWhenInnerWindowIsSparse() throws {
        let w = 240
        let h = 240
        var pixels = [UInt8](repeating: 120, count: w * h)
        // On a 240×240 frame, initial side = 48 (usable ±18 px after 6 px margin).
        // Expanded side = 48 * 1.45 = 69.6 (usable ±28.8 px). Place textured patches
        // at ±24 px so ONLY the expanded ROI reaches them.
        let patches = [(96, 120), (144, 120), (120, 96), (120, 144)]
        for (cx, cy) in patches {
            for y in (cy - 6)...(cy + 6) {
                for x in (cx - 6)...(cx + 6) {
                    let cell = ((x - cx + 6) / 3 + (y - cy + 6) / 3) % 2 == 0
                    pixels[y * w + x] = cell ? 235 : 25
                }
            }
        }
        let f = try GrayscaleFrame(width: w, height: h, luma: pixels)
        let tracker = PyramidalKltMotionTracker()
        let obs = tracker.initialize(frame: f, timestampUs: 0, seed: TrackingPoint(x: 120, y: 120))
        XCTAssertNotEqual(obs.status, .lost)
        XCTAssertGreaterThanOrEqual(tracker.activeFeaturePoints.count, 4)
    }

    // MARK: - Free-point hardening tests

    private func texturedBarbellFrame(
        width w: Int = 640,
        height h: Int = 360,
        cx: Double?,
        cy: Double?,
        gain: Double = 1.0,
        bias: Double = 0.0,
        occluderRect: (x0: Int, y0: Int, x1: Int, y1: Int)? = nil,
        distractorAt: (x: Double, y: Double)? = nil
    ) throws -> GrayscaleFrame {
        var pixels = [UInt8](repeating: 36, count: w * h)

        func paintMarker(mx: Double, my: Double, variant: Int) {
            let radius = 26
            let icx = Int(mx.rounded())
            let icy = Int(my.rounded())
            for y in max(0, icy - radius)...min(h - 1, icy + radius) {
                for x in max(0, icx - radius)...min(w - 1, icx + radius) {
                    let dx = x - icx
                    let dy = y - icy
                    guard dx * dx + dy * dy <= radius * radius else { continue }
                    let v: Double
                    if variant == 0 {
                        let ring = abs(dx) > 19 || abs(dy) > 19
                        let block = ((dx + radius) / 5 + (dy + radius) / 5) % 2 == 0
                        v = ring ? 175 : (block ? 225 : 48)
                    } else {
                        // Distinct distractor pattern (vertical stripes)
                        v = ((dx + radius) / 4) % 2 == 0 ? 185 : 70
                    }
                    let adjusted = min(max((v * gain + bias).rounded(), 0.0), 255.0)
                    pixels[y * w + x] = UInt8(adjusted)
                }
            }
        }

        if let distractorAt {
            paintMarker(mx: distractorAt.x, my: distractorAt.y, variant: 1)
        }
        if let cx, let cy {
            paintMarker(mx: cx, my: cy, variant: 0)
        }
        if let occ = occluderRect {
            for y in max(0, occ.y0)...min(h - 1, occ.y1) {
                for x in max(0, occ.x0)...min(w - 1, occ.x1) {
                    pixels[y * w + x] = 110
                }
            }
        }
        return try GrayscaleFrame(width: w, height: h, luma: pixels)
    }

    func testFreePointTracksFast32PxPerFrameMotionWithoutLoss() throws {
        let tracker = PyramidalKltMotionTracker()
        var cur = TrackingPoint(x: 200, y: 290)
        let initObs = tracker.initialize(
            frame: try texturedBarbellFrame(cx: cur.x, cy: cur.y),
            timestampUs: 0,
            seed: cur
        )
        XCTAssertNotEqual(initObs.status, .lost)

        var last = initObs
        for step in 1...6 {
            cur = TrackingPoint(x: cur.x + 6.0, y: cur.y - 32.0)
            last = tracker.track(
                frame: try texturedBarbellFrame(cx: cur.x, cy: cur.y),
                timestampUs: Int64(step) * 33_333
            )
            XCTAssertNotEqual(last.status, .lost, "fast 32 px/frame step \(step) lost lock")
        }
        let pt = try XCTUnwrap(last.point)
        XCTAssertEqual(pt.x, cur.x, accuracy: 2.5)
        XCTAssertEqual(pt.y, cur.y, accuracy: 2.5)
    }

    func testFreePointRecoversOnSuddenDirectionReversal() throws {
        let tracker = PyramidalKltMotionTracker()
        var cur = TrackingPoint(x: 260, y: 240)
        _ = tracker.initialize(
            frame: try texturedBarbellFrame(cx: cur.x, cy: cur.y),
            timestampUs: 0,
            seed: cur
        )
        var step = 0
        // Fast upward travel (20 px/frame)
        for _ in 1...4 {
            step += 1
            cur = TrackingPoint(x: cur.x, y: cur.y - 20.0)
            let obs = tracker.track(
                frame: try texturedBarbellFrame(cx: cur.x, cy: cur.y),
                timestampUs: Int64(step) * 33_333
            )
            XCTAssertNotEqual(obs.status, .lost)
        }
        // Sudden reversal downward (20 px/frame) — predictedCenter overshoots by 40 px
        for _ in 1...4 {
            step += 1
            cur = TrackingPoint(x: cur.x, y: cur.y + 20.0)
            let obs = tracker.track(
                frame: try texturedBarbellFrame(cx: cur.x, cy: cur.y),
                timestampUs: Int64(step) * 33_333
            )
            XCTAssertNotEqual(obs.status, .lost, "reversal step \(step) lost lock")
        }
        let pt = try XCTUnwrap(tracker.activeFeaturePoints.first.map { _ in cur })
        // Check final frame accuracy
        step += 1
        cur = TrackingPoint(x: cur.x, y: cur.y + 10.0)
        let finalObs = tracker.track(
            frame: try texturedBarbellFrame(cx: cur.x, cy: cur.y),
            timestampUs: Int64(step) * 33_333
        )
        XCTAssertNotEqual(finalObs.status, .lost)
        let finalPt = try XCTUnwrap(finalObs.point)
        XCTAssertEqual(finalPt.x, cur.x, accuracy: 3.0)
        XCTAssertEqual(finalPt.y, cur.y, accuracy: 3.0)
        _ = pt
    }

    func testFreePointMultiPeakCoarseSearchIgnoresDistractor() throws {
        let seedPt = TrackingPoint(x: 160, y: 180)
        let seedFrame = try texturedBarbellFrame(cx: seedPt.x, cy: seedPt.y)
        let template = try XCTUnwrap(FreePointTemplate.capture(frame: seedFrame, seed: seedPt))

        // True marker moved +28 px right, distractor sits near old position
        let movedFrame = try texturedBarbellFrame(
            cx: 188, cy: 180,
            distractorAt: (x: 158, y: 180)
        )
        let match = template.reacquire(
            frame: movedFrame,
            around: [TrackingPoint(x: 160, y: 180)],
            searchRadiusPx: 36,
            minScore: 0.80,
            minAxisSharpnessWeight: 0.35
        )
        let unwrapped = try XCTUnwrap(match)
        XCTAssertEqual(unwrapped.refinedCenter.x, 188.0, accuracy: 1.5)
        XCTAssertEqual(unwrapped.refinedCenter.y, 180.0, accuracy: 1.5)
        XCTAssertGreaterThan(unwrapped.score, 0.90)
    }

    func testFreePointReacquireSnapshotBridgesBriefOcclusionPreservingSeedTemplate() throws {
        let tracker = PyramidalKltMotionTracker()
        let start = TrackingPoint(x: 200, y: 180)
        _ = tracker.initialize(
            frame: try texturedBarbellFrame(cx: start.x, cy: start.y),
            timestampUs: 0,
            seed: start
        )
        _ = tracker.track(
            frame: try texturedBarbellFrame(cx: 204, cy: 178),
            timestampUs: 33_333
        )
        let snapshot = try XCTUnwrap(tracker.freePointReacquireSnapshot())

        // Reappear shifted by 36 px after a brief occlusion
        let reappearedCenter = TrackingPoint(x: 240, y: 170)
        let reappearedFrame = try texturedBarbellFrame(cx: reappearedCenter.x, cy: reappearedCenter.y)
        let found = try XCTUnwrap(snapshot.search(
            in: reappearedFrame,
            around: TrackingPoint(x: 204, y: 178),
            searchRadiusPx: 48,
            minScore: 0.84
        ))
        XCTAssertEqual(found.center.x, reappearedCenter.x, accuracy: 1.5)
        XCTAssertEqual(found.center.y, reappearedCenter.y, accuracy: 1.5)

        let reanchored = tracker.reanchorFreePoint(
            frame: reappearedFrame,
            timestampUs: 166_667,
            center: found.center,
            preserveSeedTemplate: true
        )
        XCTAssertEqual(reanchored.status, .reanchored)
        XCTAssertNotNil(tracker.freePointReacquireSnapshot())

        // Subsequent tracking continues cleanly
        let next = tracker.track(
            frame: try texturedBarbellFrame(cx: 243, cy: 168),
            timestampUs: 200_000
        )
        XCTAssertNotEqual(next.status, .lost)
        let nextPt = try XCTUnwrap(next.point)
        XCTAssertEqual(nextPt.x, 243, accuracy: 2.0)
        XCTAssertEqual(nextPt.y, 168, accuracy: 2.0)
    }

    func testFreePointRecentTemplateBridgesGradualAppearanceShift() throws {
        let tracker = PyramidalKltMotionTracker()
        var cur = TrackingPoint(x: 200, y: 180)
        _ = tracker.initialize(
            frame: try texturedBarbellFrame(cx: cur.x, cy: cur.y, gain: 1.0, bias: 0),
            timestampUs: 0,
            seed: cur
        )
        // Run >= 12 clean frames while slowly drifting brightness/contrast so
        // `recentTemplate` refreshes during healthy tracking.
        for step in 1...12 {
            cur = TrackingPoint(x: cur.x + 1.5, y: cur.y)
            let gain = 1.0 - Double(step) * 0.02
            let obs = tracker.track(
                frame: try texturedBarbellFrame(cx: cur.x, cy: cur.y, gain: gain, bias: 10),
                timestampUs: Int64(step) * 16_667
            )
            XCTAssertNotEqual(obs.status, .lost)
        }
        let snapshot = try XCTUnwrap(tracker.freePointReacquireSnapshot())
        XCTAssertNotNil(snapshot.recentTemplate, "recentTemplate should be refreshed after >= 10 clean frames")
    }

    func testFreePointTemplateBackedInitHandlesSparseCornersWhileRejectingFlatPatch() throws {
        // Flat frame must still fail to .lost
        let flat = try GrayscaleFrame(width: 180, height: 140, luma: [UInt8](repeating: 120, count: 180 * 140))
        let flatTracker = PyramidalKltMotionTracker()
        let flatObs = flatTracker.initialize(frame: flat, timestampUs: 0, seed: TrackingPoint(x: 90, y: 70))
        XCTAssertEqual(flatObs.status, .lost)
        XCTAssertNil(flatObs.point)

        // Smooth radial gradient blob has strong template stdDev/sharpness but
        // very few Shi-Tomasi corners — template-backed init should accept as
        // uncertain rather than immediately failing.
        let w = 180, h = 140
        var luma = [UInt8](repeating: 50, count: w * h)
        let cx = 90.0, cy = 70.0
        for y in 0..<h {
            for x in 0..<w {
                let d = hypot(Double(x) - cx, Double(y) - cy)
                let val = 50.0 + 160.0 * exp(-(d * d) / (2.0 * 9.0 * 9.0))
                luma[y * w + x] = UInt8(min(max(val.rounded(), 0), 255))
            }
        }
        let blobFrame = try GrayscaleFrame(width: w, height: h, luma: luma)
        let blobTracker = PyramidalKltMotionTracker()
        let blobObs = blobTracker.initialize(frame: blobFrame, timestampUs: 0, seed: TrackingPoint(x: cx, y: cy))
        XCTAssertNotEqual(blobObs.status, .lost)
        XCTAssertNotNil(blobObs.point)
    }

    func testEvaluateSeedQualityDistinguishesTexturedFlatAndBorderSeeds() throws {
        let textured = try texturedBarbellFrame(cx: 200, cy: 180)
        let good = PyramidalKltMotionTracker.evaluateSeedQuality(
            frame: textured,
            seed: TrackingPoint(x: 200, y: 180)
        )
        XCTAssertEqual(good.level, .good)
        XCTAssertNil(good.issue)
        XCTAssertGreaterThanOrEqual(good.cornerCount, 8)

        let flat = try GrayscaleFrame(width: 240, height: 240, luma: [UInt8](repeating: 120, count: 240 * 240))
        let weakFlat = PyramidalKltMotionTracker.evaluateSeedQuality(
            frame: flat,
            seed: TrackingPoint(x: 120, y: 120)
        )
        XCTAssertEqual(weakFlat.level, .weak)
        XCTAssertEqual(weakFlat.issue, .lowContrast)

        let border = PyramidalKltMotionTracker.evaluateSeedQuality(
            frame: textured,
            seed: TrackingPoint(x: 8, y: 180)
        )
        XCTAssertEqual(border.level, .weak)
        XCTAssertEqual(border.issue, .tooCloseToBorder)
    }
}
