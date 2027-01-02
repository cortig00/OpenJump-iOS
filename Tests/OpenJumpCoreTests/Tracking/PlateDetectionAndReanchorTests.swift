import XCTest
@testable import OpenJumpCore

final class PlateDetectionAndReanchorTests: XCTestCase {
    private func makeCircleFrame(
        width: Int = 200,
        height: Int = 200,
        cx: Double = 100,
        cy: Double = 100,
        rx: Double = 40,
        ry: Double = 40,
        inside: UInt8 = 40,
        outside: UInt8 = 210
    ) -> GrayscaleFrame {
        var pixels = [UInt8](repeating: outside, count: width * height)
        for y in 0..<height {
            let dy = (Double(y) - cy) / ry
            for x in 0..<width {
                let dx = (Double(x) - cx) / rx
                let d = (dx * dx + dy * dy).squareRoot()
                if d <= 0.96 {
                    pixels[y * width + x] = inside
                } else if d <= 1.04 {
                    let t = (d - 0.96) / 0.08
                    let v = Double(inside) * (1.0 - t) + Double(outside) * t
                    pixels[y * width + x] = UInt8(min(max(v.rounded(), 0), 255))
                }
            }
        }
        return try! GrayscaleFrame(width: width, height: height, luma: pixels)
    }

    func testAutoAndAssistedCircularPlateDetection() {
        let darkPlate = makeCircleFrame(cx: 98, cy: 102, rx: 38, ry: 38, inside: 35, outside: 215)
        let auto = GeometricPlateDetector.detectAuto(frame: darkPlate)
        XCTAssertNotNil(auto)
        XCTAssertEqual(auto!.center.x, 98, accuracy: 2.5)
        XCTAssertEqual(auto!.center.y, 102, accuracy: 2.5)
        XCTAssertEqual(auto!.diameterPx, 76, accuracy: 5.0)
        XCTAssertTrue(auto!.autoCalibrationAccepted)

        let brightPlate = makeCircleFrame(cx: 105, cy: 95, rx: 34, ry: 34, inside: 215, outside: 30)
        let assisted = GeometricPlateDetector.detectAssisted(frame: brightPlate, hintCenter: TrackingPoint(x: 103, y: 97))
        XCTAssertNotNil(assisted)
        XCTAssertEqual(assisted!.center.x, 105, accuracy: 2.5)
        XCTAssertEqual(assisted!.center.y, 95, accuracy: 2.5)
        XCTAssertEqual(assisted!.diameterPx, 68, accuracy: 5.0)
    }

    func testObliqueEllipseDetectionRequiresConfirmation() {
        let oblique = makeCircleFrame(cx: 100, cy: 100, rx: 32, ry: 48, inside: 35, outside: 215)
        let det = GeometricPlateDetector.detectAssisted(frame: oblique, hintCenter: TrackingPoint(x: 100, y: 100))
        XCTAssertNotNil(det)
        XCTAssertLessThan(det!.perspectiveRatio, 0.85)
        XCTAssertFalse(det!.autoCalibrationAccepted)
    }

    func testBlankFrameReturnsNil() {
        let blank = try! GrayscaleFrame(width: 160, height: 160, luma: [UInt8](repeating: 120, count: 160 * 160))
        XCTAssertNil(GeometricPlateDetector.detectAuto(frame: blank))
        XCTAssertNil(GeometricPlateDetector.detectAssisted(frame: blank, hintCenter: TrackingPoint(x: 80, y: 80)))
    }

    func testEllipticalReanchorRecoversPerturbedCenter() {
        let frame = makeCircleFrame(cx: 104, cy: 96, rx: 38, ry: 38, inside: 35, outside: 215)
        let target = PlateEllipseTarget.circular(diameterPx: 76)
        guard let sig = EllipticalPlateReanchor.learnSignature(
            frame: frame, seedCenter: TrackingPoint(x: 104, y: 96), target: target
        ) else {
            return XCTFail("Expected rim signature on clean synthetic plate")
        }
        guard let est = EllipticalPlateReanchor.refineCenter(
            frame: frame, predictedCenter: TrackingPoint(x: 100, y: 99), signature: sig
        ) else {
            return XCTFail("Expected refined estimate")
        }
        XCTAssertEqual(est.center.x, 104, accuracy: 1.5)
        XCTAssertEqual(est.center.y, 96, accuracy: 1.5)
        XCTAssertGreaterThanOrEqual(est.coveredSectors, 8)
    }

    func testKltTrackerWithPlateTargetTracksTranslation() {
        let target = PlateEllipseTarget.circular(diameterPx: 68)
        let tracker = PyramidalKltMotionTracker()
        let f0 = makeCircleFrame(cx: 90, cy: 100, rx: 34, ry: 34, inside: 35, outside: 215)
        let initObs = tracker.initialize(frame: f0, timestampUs: 0, seed: TrackingPoint(x: 90, y: 100), plateTarget: target)
        XCTAssertNotNil(initObs.point)

        let f1 = makeCircleFrame(cx: 90, cy: 94, rx: 34, ry: 34, inside: 35, outside: 215)
        let obs1 = tracker.track(frame: f1, timestampUs: 16_667)
        XCTAssertNotNil(obs1.point)
        XCTAssertEqual(obs1.point!.x, 90, accuracy: 2.0)
        XCTAssertEqual(obs1.point!.y, 94, accuracy: 2.5)
        XCTAssertNotEqual(obs1.status, .lost)
    }

    func testEllipticalReanchorLowLightDimPlateRecoversCenter() {
        let target = PlateEllipseTarget(
            semiMajorPx: 42, semiMinorPx: 34, angleRadians: Double.pi / 2
        )
        let frame = makeRotatedEllipseFrame(
            width: 240, height: 240, cx: 119.6, cy: 121.3, a: 42, b: 34,
            angleRad: Double.pi / 2, inside: 18, outside: 38
        )
        guard let signature = EllipticalPlateReanchor.learnSignature(
            frame: frame, seedCenter: TrackingPoint(x: 120, y: 121), target: target
        ) else {
            return XCTFail("Expected low-light rim signature to be learned")
        }
        guard let estimate = EllipticalPlateReanchor.refineCenter(
            frame: frame, predictedCenter: TrackingPoint(x: 123, y: 118.2),
            signature: signature
        ) else {
            return XCTFail("Expected low-light rim re-anchor to succeed")
        }
        XCTAssertEqual(estimate.center.x, 119.6, accuracy: 0.6)
        XCTAssertEqual(estimate.center.y, 121.3, accuracy: 0.6)
    }

    func testEllipticalReanchorSplitBackgroundLearnsSectorPolaritiesAndCoverage() {
        let target = PlateEllipseTarget(
            semiMajorPx: 42, semiMinorPx: 34, angleRadians: Double.pi / 2
        )
        let frame = makeRotatedEllipseFrame(
            width: 240, height: 240, cx: 120.5, cy: 119.4, a: 42, b: 34,
            angleRad: Double.pi / 2, inside: 115, outside: 205,
            splitBackgroundDarkBelowY: 120, splitBackgroundValue: 22
        )
        guard let signature = EllipticalPlateReanchor.learnSignature(
            frame: frame, seedCenter: TrackingPoint(x: 120, y: 120), target: target
        ) else {
            return XCTFail("Expected split-background signature to be learned")
        }
        XCTAssertNotNil(signature.sectorPolarities)
        guard let estimate = EllipticalPlateReanchor.refineCenter(
            frame: frame, predictedCenter: TrackingPoint(x: 124, y: 116),
            signature: signature
        ) else {
            return XCTFail("Expected split-background refinement to succeed")
        }
        XCTAssertGreaterThanOrEqual(estimate.coveredSectors, 10)
        XCTAssertEqual(estimate.center.x, 120.5, accuracy: 0.5)
        XCTAssertEqual(estimate.center.y, 119.4, accuracy: 0.5)
    }

    func testEllipticalReanchorRejectsBlankRim() {
        let target = PlateEllipseTarget(semiMajorPx: 42, semiMinorPx: 34, angleRadians: Double.pi / 2)
        let blank = try! GrayscaleFrame(width: 240, height: 240, luma: [UInt8](repeating: 90, count: 240 * 240))
        XCTAssertNil(EllipticalPlateReanchor.learnSignature(
            frame: blank, seedCenter: TrackingPoint(x: 120, y: 120), target: target
        ))
    }

    // MARK: - Android v1.6 elliptical plate detector parity tests

    private func makeRotatedEllipseFrame(
        width: Int = 240,
        height: Int = 240,
        cx: Double = 120,
        cy: Double = 120,
        a: Double = 48,
        b: Double = 36,
        angleRad: Double = 0.0,
        inside: UInt8 = 35,
        outside: UInt8 = 215,
        hubRadius: Double? = nil,
        hubValue: UInt8 = 190,
        splitBackgroundDarkBelowY: Int? = nil,
        splitBackgroundValue: UInt8 = 55,
        rackRect: (x0: Int, y0: Int, x1: Int, y1: Int, value: UInt8)? = nil
    ) -> GrayscaleFrame {
        var pixels = [UInt8](repeating: outside, count: width * height)
        if let splitY = splitBackgroundDarkBelowY {
            for y in max(splitY, 0)..<height {
                for x in 0..<width {
                    pixels[y * width + x] = splitBackgroundValue
                }
            }
        }
        let ca = cos(angleRad)
        let sa = sin(angleRad)
        for y in 0..<height {
            let dy = Double(y) - cy
            for x in 0..<width {
                let dx = Double(x) - cx
                let u = (dx * ca + dy * sa) / a
                let v = (-dx * sa + dy * ca) / b
                let d = (u * u + v * v).squareRoot()
                if d <= 0.96 {
                    pixels[y * width + x] = inside
                } else if d <= 1.04 {
                    let bg = Double(pixels[y * width + x])
                    let t = (d - 0.96) / 0.08
                    pixels[y * width + x] = UInt8(min(max((Double(inside) * (1 - t) + bg * t).rounded(), 0), 255))
                }
                if let hubR = hubRadius {
                    let hu = (dx * ca + dy * sa) / hubR
                    let hv = (-dx * sa + dy * ca) / (hubR * (b / a))
                    if hu * hu + hv * hv <= 1.0 {
                        pixels[y * width + x] = hubValue
                    }
                }
            }
        }
        if let r = rackRect {
            for y in max(r.y0, 0)..<min(r.y1, height) {
                for x in max(r.x0, 0)..<min(r.x1, width) {
                    pixels[y * width + x] = r.value
                }
            }
        }
        return try! GrayscaleFrame(width: width, height: height, luma: pixels)
    }

    func testDirectEllipseFitterRecoversRotatedObliqueEllipse() {
        let cx = 112.5, cy = 97.3, a = 48.0, b = 34.0
        let angle = 35.0 * .pi / 180.0
        let ca = cos(angle), sa = sin(angle)
        let points: [TrackingPoint] = (0..<64).map { i in
            let t = 2.0 * .pi * Double(i) / 64.0
            let lx = a * cos(t), ly = b * sin(t)
            return TrackingPoint(
                x: cx + lx * ca - ly * sa,
                y: cy + lx * sa + ly * ca
            )
        }
        guard let fit = DirectEllipseFitter.fitAlgebraic(points: points) else {
            return XCTFail("Expected algebraic ellipse fit")
        }
        XCTAssertEqual(fit.center.x, cx, accuracy: 0.5)
        XCTAssertEqual(fit.center.y, cy, accuracy: 0.5)
        XCTAssertEqual(fit.majorRadius, a, accuracy: 0.5)
        XCTAssertEqual(fit.minorRadius, b, accuracy: 0.5)
        let angDiff = abs(atan2(sin(2 * (fit.angleRadians - angle)), cos(2 * (fit.angleRadians - angle)))) * 0.5
        XCTAssertLessThan(angDiff, 0.05)

        // With small rack-contact/shadow protrusions, trimmed fit should stay close to true ellipse.
        var noisy = points
        noisy[0] = TrackingPoint(x: noisy[0].x + 12, y: noisy[0].y - 10)
        noisy[17] = TrackingPoint(x: noisy[17].x - 10, y: noisy[17].y + 12)
        noisy[33] = TrackingPoint(x: noisy[33].x + 11, y: noisy[33].y + 11)
        guard let trimmed = DirectEllipseFitter.fitTrimmed(points: noisy) else {
            return XCTFail("Expected trimmed ellipse fit")
        }
        XCTAssertEqual(trimmed.center.x, cx, accuracy: 2.0)
        XCTAssertEqual(trimmed.majorRadius, a, accuracy: 2.5)
    }

    func testAutoDetectsTiltedObliquePlateAndAcceptsAboveCalibrationThreshold() {
        let angle = 28.0 * .pi / 180.0
        let frame = makeRotatedEllipseFrame(
            width: 240, height: 240, cx: 122, cy: 118, a: 50, b: 38, angleRad: angle,
            inside: 30, outside: 220, hubRadius: 8, hubValue: 180
        )
        guard let det = GeometricPlateDetector.detectAuto(frame: frame) else {
            return XCTFail("Expected auto detection on tilted oblique plate (b/a = 0.76)")
        }
        XCTAssertTrue(det.source == .contourEllipse || det.source == .arcEllipse)
        XCTAssertTrue(det.autoCalibrationAccepted)
        XCTAssertEqual(det.center.x, 122, accuracy: 3.0)
        XCTAssertEqual(det.center.y, 118, accuracy: 3.0)
        XCTAssertEqual(det.ellipseMajorAxisPx, 100, accuracy: 6.0)
        XCTAssertEqual(det.ellipseMinorAxisPx, 76, accuracy: 6.0)
    }

    func testOccludedPlateWithRackUprightRecoversTrueDiameter() {
        let frame = makeRotatedEllipseFrame(
            width: 260, height: 260, cx: 130, cy: 128, a: 48, b: 48, angleRad: 0,
            inside: 32, outside: 225, hubRadius: 9, hubValue: 195,
            splitBackgroundDarkBelowY: 165, splitBackgroundValue: 65,
            rackRect: (x0: 170, y0: 0, x1: 184, y1: 260, value: 28)
        )
        guard let det = GeometricPlateDetector.detectAssisted(frame: frame, hintCenter: TrackingPoint(x: 132, y: 126)) else {
            return XCTFail("Expected assisted detection on plate with vertical rack upright")
        }
        XCTAssertEqual(det.center.x, 130, accuracy: 4.5)
        XCTAssertEqual(det.center.y, 128, accuracy: 4.5)
        XCTAssertEqual(det.diameterPx, 96, accuracy: 8.0)
    }

    func testLowLightClaheRecoversDimPlate() {
        let frame = makeRotatedEllipseFrame(
            width: 220, height: 220, cx: 110, cy: 110, a: 44, b: 44, angleRad: 0,
            inside: 14, outside: 44, hubRadius: 7, hubValue: 38
        )
        guard let det = GeometricPlateDetector.detectAssisted(frame: frame, hintCenter: TrackingPoint(x: 110, y: 110)) else {
            return XCTFail("Expected CLAHE low-light assisted detection")
        }
        XCTAssertEqual(det.center.x, 110, accuracy: 4.0)
        XCTAssertEqual(det.center.y, 110, accuracy: 4.0)
        XCTAssertEqual(det.diameterPx, 88, accuracy: 8.0)
    }

    func testConcentricStackedPlatesPrefersOuterRim() {
        let width = 240, height = 240
        var pixels = [UInt8](repeating: 220, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let d = hypot(Double(x - 120), Double(y - 120))
                if d <= 52 && d > 30 {
                    pixels[y * width + x] = 35
                } else if d <= 30 && d > 25 {
                    pixels[y * width + x] = 175
                } else if d <= 25 {
                    pixels[y * width + x] = 40
                }
            }
        }
        let frame = try! GrayscaleFrame(width: width, height: height, luma: pixels)
        guard let det = GeometricPlateDetector.detectAuto(frame: frame) else {
            return XCTFail("Expected auto detection on concentric stacked plate")
        }
        XCTAssertEqual(det.diameterPx, 104, accuracy: 8.0)
    }

    func testInnerRubberLipPrefersOuterRim() {
        let width = 240, height = 240
        var pixels = [UInt8](repeating: 220, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let d = hypot(Double(x - 120), Double(y - 120))
                if d <= 54 && d > 46 {
                    pixels[y * width + x] = 35
                } else if d <= 46 && d > 44 {
                    pixels[y * width + x] = 170
                } else if d <= 44 {
                    pixels[y * width + x] = 38
                }
            }
        }
        let frame = try! GrayscaleFrame(width: width, height: height, luma: pixels)
        guard let det = GeometricPlateDetector.detectAuto(frame: frame) else {
            return XCTFail("Expected auto detection on plate with inner rubber-lip groove")
        }
        XCTAssertEqual(det.diameterPx, 108, accuracy: 8.0)
    }

    // MARK: - Oblique perspective & anisotropic scaling

    func testPlateDetectionPerspectiveModelAndMakeCalibration() throws {
        let reference = 0.45
        for source in [PlateDetectionSource.contourEllipse, .arcEllipse] {
            let det = PlateDetection(
                center: TrackingPoint(x: 200, y: 240),
                diameterPx: 120,
                confidence: 0.92,
                perspectiveRatio: 84.0 / 120.0,
                mode: .auto,
                ellipseMajorAxisPx: 120,
                ellipseMinorAxisPx: 84,
                ellipseAngleRadians: 0.35,
                autoCalibrationAccepted: true,
                source: source
            )
            let model = try XCTUnwrap(det.perspectiveModel())
            let cal = try det.makeCalibration(frameIndex: 2, referenceLengthM: reference)
            XCTAssertNotNil(cal.perspective)
            XCTAssertEqual(cal.metersPerPixel, reference / model.effectiveVerticalDiameterPx, accuracy: 1e-12)
            XCTAssertEqual(cal.frameIndex, 2)
        }

        let circleFallback = PlateDetection(
            center: TrackingPoint(x: 180, y: 220),
            diameterPx: 100,
            confidence: 0.72,
            perspectiveRatio: 1.0,
            mode: .assisted,
            ellipseMajorAxisPx: 100,
            ellipseMinorAxisPx: 100,
            ellipseAngleRadians: 0.0,
            autoCalibrationAccepted: false,
            source: .gradientCircle
        )
        XCTAssertNil(circleFallback.perspectiveModel())
        let isoCal = try circleFallback.makeCalibration(frameIndex: 1, referenceLengthM: reference)
        XCTAssertNil(isoCal.perspective)
        XCTAssertEqual(isoCal.metersPerPixel, reference / 100.0, accuracy: 1e-12)
    }

    func testPlateDetectionScaledAnisotropicRoundTripAndStickyRejection() throws {
        let original = PlateDetection(
            center: TrackingPoint(x: 140, y: 180),
            diameterPx: 120,
            confidence: 0.9,
            perspectiveRatio: 88.0 / 120.0,
            mode: .auto,
            ellipseMajorAxisPx: 120,
            ellipseMinorAxisPx: 88,
            ellipseAngleRadians: 0.55,
            autoCalibrationAccepted: true,
            source: .contourEllipse
        )
        let scaled = original.scaled(scaleX: 1.5, scaleY: 0.75)
        let roundTrip = scaled.scaled(scaleX: 1.0 / 1.5, scaleY: 1.0 / 0.75)

        XCTAssertEqual(roundTrip.center.x, original.center.x, accuracy: 1e-9)
        XCTAssertEqual(roundTrip.center.y, original.center.y, accuracy: 1e-9)
        XCTAssertEqual(roundTrip.ellipseMajorAxisPx, original.ellipseMajorAxisPx, accuracy: 1e-9)
        XCTAssertEqual(roundTrip.ellipseMinorAxisPx, original.ellipseMinorAxisPx, accuracy: 1e-9)
        let angleDiff = abs(atan2(sin(2 * (roundTrip.ellipseAngleRadians - original.ellipseAngleRadians)),
                                  cos(2 * (roundTrip.ellipseAngleRadians - original.ellipseAngleRadians)))) * 0.5
        XCTAssertLessThan(angleDiff, 1e-9)

        // Sticky rejection: once false, scaling to a rounder ratio must not re-enable it.
        let rejected = PlateDetection(
            center: TrackingPoint(x: 100, y: 100),
            diameterPx: 120,
            confidence: 0.85,
            perspectiveRatio: 0.60,
            mode: .assisted,
            ellipseMajorAxisPx: 120,
            ellipseMinorAxisPx: 72,
            ellipseAngleRadians: 0.0,
            autoCalibrationAccepted: false,
            source: .contourEllipse
        )
        XCTAssertFalse(rejected.scaled(scaleX: 1.0, scaleY: 1.5).autoCalibrationAccepted)

        // Anisotropic squeeze dropping mapped ratio below 0.68 must flip acceptance to false.
        let squeezed = original.scaled(scaleX: 2.0, scaleY: 0.5)
        XCTAssertLessThan(squeezed.perspectiveRatio, 0.68)
        XCTAssertFalse(squeezed.autoCalibrationAccepted)
    }

    func testPlateEllipseTargetScaledRoundTrip() {
        let target = PlateEllipseTarget(semiMajorPx: 60, semiMinorPx: 44, angleRadians: 0.55)
        let scaled = target.scaled(scaleX: 1.5, scaleY: 0.75)
        let roundTrip = scaled.scaled(scaleX: 1.0 / 1.5, scaleY: 1.0 / 0.75)

        XCTAssertEqual(roundTrip.semiMajorPx, target.semiMajorPx, accuracy: 1e-9)
        XCTAssertEqual(roundTrip.semiMinorPx, target.semiMinorPx, accuracy: 1e-9)
        let angleDiff = abs(atan2(sin(2 * (roundTrip.angleRadians - target.angleRadians)),
                                  cos(2 * (roundTrip.angleRadians - target.angleRadians)))) * 0.5
        XCTAssertLessThan(angleDiff, 1e-9)
    }

    func testRimEstimateExposesInformationMatrixAndFusesAnisotropically() throws {
        let frame = makeCircleFrame(cx: 104, cy: 96, rx: 38, ry: 38, inside: 35, outside: 215)
        let target = PlateEllipseTarget.circular(diameterPx: 76)
        let signature = try XCTUnwrap(EllipticalPlateReanchor.learnSignature(
            frame: frame, seedCenter: TrackingPoint(x: 104, y: 96), target: target
        ))
        let estimate = try XCTUnwrap(EllipticalPlateReanchor.refineCenter(
            frame: frame, predictedCenter: TrackingPoint(x: 101, y: 99), signature: signature
        ))
        XCTAssertGreaterThan(estimate.infoXX + estimate.infoYY, 0)
        XCTAssertGreaterThan(estimate.conditioningRatio, 0)
        XCTAssertLessThanOrEqual(estimate.conditioningRatio, 1)

        // X is strongly observed by the synthetic rim (Hxx large), Y is weak:
        // MAP fusion must snap X to the rim while leaving Y close to KLT.
        let anisotropic = EllipticalReanchorEstimate(
            center: TrackingPoint(x: 100, y: 100),
            correctionPx: 0,
            supportFraction: 0.5,
            coveredSectors: 6,
            medianResidualPx: 0.2,
            infoXX: 20, infoXY: 0, infoYY: 0,
            rhsX: 20, rhsY: 0,
            conditioningRatio: 0
        )
        let predicted = TrackingPoint(x: 100, y: 100)
        let fused = anisotropic.fuseWithPrediction(
            predictedCenter: predicted, kltPrecision: 1.0, maxStepPx: 6.0,
            frameWidth: 200, frameHeight: 200
        )
        XCTAssertEqual(fused.x, 100.0 + 20.0 / 21.0, accuracy: 1e-9)
        XCTAssertEqual(fused.y, 100.0, accuracy: 1e-9)

        // Direction with no rim information follows KLT prediction untouched.
        let yOnly = EllipticalReanchorEstimate(
            center: predicted, correctionPx: 0, supportFraction: 0.5,
            coveredSectors: 6, medianResidualPx: 0.2,
            infoXX: 0, infoXY: 0, infoYY: 4,
            rhsX: 0, rhsY: 4, conditioningRatio: 0
        )
        let yFused = yOnly.fuseWithPrediction(
            predictedCenter: TrackingPoint(x: 102, y: 96), kltPrecision: 1.0,
            maxStepPx: 2.0, frameWidth: 200, frameHeight: 200
        )
        XCTAssertEqual(yFused.x, 102.0, accuracy: 1e-9)
        XCTAssertEqual(yFused.y, 96.8, accuracy: 1e-9)

        // Step is clamped to maxStepPx.
        let clamped = anisotropic.fuseWithPrediction(
            predictedCenter: predicted, kltPrecision: 0.01, maxStepPx: 0.25,
            frameWidth: 200, frameHeight: 200
        )
        XCTAssertLessThanOrEqual(hypot(clamped.x - predicted.x, clamped.y - predicted.y), 0.2500001)
    }

    func testAssistedTightPassReturnsNonCircleDetectionImmediately() throws {
        let frame = makeCircleFrame(width: 240, height: 240, cx: 120, cy: 120, rx: 50, ry: 50, inside: 35, outside: 215)
        let outcome = GeometricPlateDetector.detectAssistedOutcome(
            frame: frame, hintCenter: TrackingPoint(x: 120, y: 120)
        )
        guard case .found(let detection, _) = outcome else {
            return XCTFail("Expected assisted tight-pass ellipse detection")
        }
        XCTAssertNotEqual(detection.source, .gradientCircle)
        XCTAssertEqual(detection.center.x, 120, accuracy: 3)
        XCTAssertEqual(detection.center.y, 120, accuracy: 3)
    }

    // MARK: - Gym-realistic torture tests

    private func drawEllipse(
        into pixels: inout [UInt8],
        width: Int, height: Int,
        cx: Double, cy: Double,
        a: Double, b: Double,
        angleRad: Double = 0,
        inside: UInt8,
        hubRadius: Double? = nil,
        hubValue: UInt8 = 185
    ) {
        let ca = cos(angleRad), sa = sin(angleRad)
        let bound = Int(ceil(max(a, b) + 4))
        let y0 = max(0, Int(cy.rounded()) - bound)
        let y1 = min(height - 1, Int(cy.rounded()) + bound)
        let x0 = max(0, Int(cx.rounded()) - bound)
        let x1 = min(width - 1, Int(cx.rounded()) + bound)
        for y in y0...y1 {
            let dy = Double(y) - cy
            for x in x0...x1 {
                let dx = Double(x) - cx
                let u = (dx * ca + dy * sa) / a
                let v = (-dx * sa + dy * ca) / b
                let d = (u * u + v * v).squareRoot()
                if d <= 0.97 {
                    pixels[y * width + x] = inside
                } else if d <= 1.03 {
                    let bg = Double(pixels[y * width + x])
                    let t = (d - 0.97) / 0.06
                    pixels[y * width + x] = UInt8(min(max((Double(inside) * (1 - t) + bg * t).rounded(), 0), 255))
                }
                if let hubR = hubRadius {
                    let hu = (dx * ca + dy * sa) / hubR
                    let hv = (-dx * sa + dy * ca) / (hubR * (b / a))
                    if hu * hu + hv * hv <= 1.0 {
                        pixels[y * width + x] = hubValue
                    }
                }
            }
        }
    }

    private func fillRect(_ pixels: inout [UInt8], width: Int, height: Int, x0: Int, y0: Int, x1: Int, y1: Int, value: UInt8) {
        for y in max(0, y0)..<min(height, y1) {
            for x in max(0, x0)..<min(width, x1) {
                pixels[y * width + x] = value
            }
        }
    }

    func testLargeCloseUpPlateDetectionAutoAndAssisted() {
        let frame = makeRotatedEllipseFrame(
            width: 405, height: 720, cx: 202, cy: 360, a: 130, b: 130,
            inside: 34, outside: 195, hubRadius: 18, hubValue: 170
        )
        let auto = GeometricPlateDetector.detectAuto(frame: frame)
        XCTAssertNotNil(auto, "Auto should detect large R=130 px plate")
        if let auto {
            XCTAssertNotEqual(auto.source, .gradientCircle)
            XCTAssertEqual(auto.center.x, 202, accuracy: 4.0)
            XCTAssertEqual(auto.center.y, 360, accuracy: 4.0)
            XCTAssertEqual(auto.diameterPx, 260, accuracy: 8.0)
        }
        let assisted = GeometricPlateDetector.detectAssisted(frame: frame, hintCenter: TrackingPoint(x: 220, y: 345))
        XCTAssertNotNil(assisted, "Assisted should detect large R=130 px plate")
        if let assisted {
            XCTAssertEqual(assisted.diameterPx, 260, accuracy: 8.0)
        }
    }

    func testSmallDistantPlateDetectionAutoAndAssisted() {
        let frame = makeRotatedEllipseFrame(
            width: 405, height: 720, cx: 200, cy: 320, a: 17, b: 17,
            inside: 30, outside: 210
        )
        let auto = GeometricPlateDetector.detectAuto(frame: frame)
        XCTAssertNotNil(auto, "Auto should detect small 34 px distant plate")
        if let auto {
            XCTAssertEqual(auto.center.x, 200, accuracy: 3.0)
            XCTAssertEqual(auto.center.y, 320, accuracy: 3.0)
            XCTAssertEqual(auto.diameterPx, 34, accuracy: 6.0)
        }
        let assisted = GeometricPlateDetector.detectAssisted(frame: frame, hintCenter: TrackingPoint(x: 203, y: 318))
        XCTAssertNotNil(assisted, "Assisted should detect small 34 px distant plate")
        if let assisted {
            XCTAssertEqual(assisted.diameterPx, 34, accuracy: 6.0)
        }
    }

    func testBlackBumperPlateOnBlackFloorTouchingBottomBorder() {
        let w = 405, h = 720
        var pixels = [UInt8](repeating: 165, count: w * h)
        // Black rubber gym floor starting right at the bottom of the plate (touches frame border).
        fillRect(&pixels, width: w, height: h, x0: 0, y0: 540, x1: w, y1: h, value: 26)
        drawEllipse(
            into: &pixels, width: w, height: h, cx: 202, cy: 482, a: 72, b: 72,
            inside: 26, hubRadius: 12, hubValue: 160
        )
        let frame = try! GrayscaleFrame(width: w, height: h, luma: pixels)
        let auto = GeometricPlateDetector.detectAuto(frame: frame)
        XCTAssertNotNil(auto, "Auto should detect black bumper resting on black floor")
        if let auto {
            XCTAssertEqual(auto.center.x, 202, accuracy: 6.0)
            XCTAssertEqual(auto.center.y, 482, accuracy: 6.0)
            XCTAssertEqual(auto.diameterPx, 144, accuracy: 12.0)
        }
        let assisted = GeometricPlateDetector.detectAssisted(frame: frame, hintCenter: TrackingPoint(x: 200, y: 475))
        XCTAssertNotNil(assisted, "Assisted should detect black bumper resting on black floor")
        if let assisted {
            XCTAssertEqual(assisted.diameterPx, 144, accuracy: 12.0)
        }
    }

    func testBrightGlareBoxWithMatteDarkPlate() {
        let w = 405, h = 720
        var pixels = [UInt8](repeating: 82, count: w * h)
        // Overhead gym LED/window glare patch producing extreme local Sobel magnitudes.
        fillRect(&pixels, width: w, height: h, x0: 20, y0: 20, x1: 140, y1: 130, value: 255)
        drawEllipse(
            into: &pixels, width: w, height: h, cx: 210, cy: 380, a: 68, b: 68,
            inside: 28, hubRadius: 11, hubValue: 96
        )
        let frame = try! GrayscaleFrame(width: w, height: h, luma: pixels)
        let auto = GeometricPlateDetector.detectAuto(frame: frame)
        XCTAssertNotNil(auto, "Auto should detect matte dark plate despite bright glare box")
        if let auto {
            XCTAssertEqual(auto.center.x, 210, accuracy: 4.0)
            XCTAssertEqual(auto.center.y, 380, accuracy: 4.0)
            XCTAssertEqual(auto.diameterPx, 136, accuracy: 8.0)
        }
        let assisted = GeometricPlateDetector.detectAssisted(frame: frame, hintCenter: TrackingPoint(x: 214, y: 376))
        XCTAssertNotNil(assisted, "Assisted should detect matte dark plate despite bright glare box")
    }

    func testBusyTexturedGymBackgroundWithLowContrastPlate() {
        let w = 405, h = 720
        var pixels = [UInt8](repeating: 105, count: w * h)
        // Deterministic high-frequency gym wall brick/tile texture.
        for y in 0..<h {
            for x in 0..<w {
                let block = ((x / 18) + (y / 14)) % 2 == 0 ? 12 : -12
                let line = (x % 18 == 0 || y % 14 == 0) ? -22 : 0
                let v = 112 + block + line
                pixels[y * w + x] = UInt8(min(max(v, 0), 255))
            }
        }
        drawEllipse(
            into: &pixels, width: w, height: h, cx: 205, cy: 350, a: 64, b: 64,
            inside: 42, hubRadius: 10, hubValue: 110
        )
        let frame = try! GrayscaleFrame(width: w, height: h, luma: pixels)
        let auto = GeometricPlateDetector.detectAuto(frame: frame)
        XCTAssertNotNil(auto, "Auto should detect plate over busy textured background")
        if let auto {
            XCTAssertEqual(auto.center.x, 205, accuracy: 5.0)
            XCTAssertEqual(auto.center.y, 350, accuracy: 5.0)
            XCTAssertEqual(auto.diameterPx, 128, accuracy: 10.0)
        }
        let assisted = GeometricPlateDetector.detectAssisted(frame: frame, hintCenter: TrackingPoint(x: 208, y: 348))
        XCTAssertNotNil(assisted, "Assisted should detect plate over busy textured background")
    }

    func testTiltedObliquePlateOccludedByRackUpright() {
        let w = 405, h = 720
        let angle = 30.0 * .pi / 180.0
        var pixels = [UInt8](repeating: 205, count: w * h)
        drawEllipse(
            into: &pixels, width: w, height: h, cx: 202, cy: 360, a: 95, b: 72,
            angleRad: angle, inside: 30, hubRadius: 14, hubValue: 175
        )
        // Vertical rack upright occluding ~28% of the right side of the plate.
        fillRect(&pixels, width: w, height: h, x0: 252, y0: 40, x1: 278, y1: 680, value: 30)
        let frame = try! GrayscaleFrame(width: w, height: h, luma: pixels)

        let auto = GeometricPlateDetector.detectAuto(frame: frame)
        XCTAssertNotNil(auto, "Auto should detect occluded tilted oblique plate")
        if let auto {
            XCTAssertNotEqual(auto.source, .gradientCircle)
            XCTAssertEqual(auto.center.x, 202, accuracy: 6.0)
            XCTAssertEqual(auto.center.y, 360, accuracy: 6.0)
            XCTAssertEqual(auto.ellipseMajorAxisPx, 190, accuracy: 14.0)
            XCTAssertEqual(auto.ellipseMinorAxisPx, 144, accuracy: 14.0)
        }
        let assisted = GeometricPlateDetector.detectAssisted(frame: frame, hintCenter: TrackingPoint(x: 195, y: 365))
        XCTAssertNotNil(assisted, "Assisted should detect occluded tilted oblique plate")
        if let assisted {
            XCTAssertNotEqual(assisted.source, .gradientCircle)
            XCTAssertEqual(assisted.center.x, 202, accuracy: 6.0)
            XCTAssertEqual(assisted.center.y, 360, accuracy: 6.0)
        }
    }

    func testMultiPlateRackScenePicksMovingBarbellPlate() {
        let w = 405, h = 720
        var pixels = [UInt8](repeating: 210, count: w * h)
        // Two stationary storage plates on the left/right rack pins.
        drawEllipse(into: &pixels, width: w, height: h, cx: 90, cy: 200, a: 48, b: 48, inside: 32, hubRadius: 8, hubValue: 185)
        drawEllipse(into: &pixels, width: w, height: h, cx: 315, cy: 520, a: 48, b: 48, inside: 32, hubRadius: 8, hubValue: 185)
        // Moving loaded barbell plate in the middle.
        drawEllipse(into: &pixels, width: w, height: h, cx: 210, cy: 360, a: 52, b: 52, inside: 32, hubRadius: 9, hubValue: 185)
        let frame = try! GrayscaleFrame(width: w, height: h, luma: pixels)

        var motion = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                if hypot(Double(x - 210), Double(y - 360)) <= 56 {
                    motion[y * w + x] = 65
                }
            }
        }

        let outcome = GeometricPlateDetector.detectAutoOutcome(frame: frame, motionActivity: motion)
        guard case .found(let det, _) = outcome else {
            return XCTFail("Expected motion disambiguation to select moving plate, got \(outcome)")
        }
        XCTAssertEqual(det.center.x, 210, accuracy: 4.0)
        XCTAssertEqual(det.center.y, 360, accuracy: 4.0)
        XCTAssertEqual(det.diameterPx, 104, accuracy: 8.0)
    }

    func testOffCenterTapOnPartiallyOccludedObliquePlate() {
        let w = 405, h = 720
        var pixels = [UInt8](repeating: 210, count: w * h)
        drawEllipse(into: &pixels, width: w, height: h, cx: 200, cy: 350, a: 84, b: 66, angleRad: 0.25, inside: 32, hubRadius: 12, hubValue: 180)
        fillRect(&pixels, width: w, height: h, x0: 256, y0: 120, x1: 274, y1: 580, value: 30)
        let frame = try! GrayscaleFrame(width: w, height: h, luma: pixels)

        // Tap ~55% toward the rim rather than dead center.
        let offCenterTap = TrackingPoint(x: 200 - 44, y: 350 - 16)
        guard let det = GeometricPlateDetector.detectAssisted(frame: frame, hintCenter: offCenterTap) else {
            return XCTFail("Expected assisted detection for off-center tap on oblique plate")
        }
        XCTAssertNotEqual(det.source, .gradientCircle)
        XCTAssertEqual(det.center.x, 200, accuracy: 4.5)
        XCTAssertEqual(det.center.y, 350, accuracy: 4.5)
    }

    func testDarkShadowPlateWithBrightWindowCornerRescuedByClahe() {
        let w = 405, h = 720
        var pixels = [UInt8](repeating: 40, count: w * h)
        // Small bright window in the corner prevents global p98 < 165.
        fillRect(&pixels, width: w, height: h, x0: 320, y0: 10, x1: 398, y1: 110, value: 250)
        drawEllipse(into: &pixels, width: w, height: h, cx: 185, cy: 390, a: 66, b: 66, inside: 14, hubRadius: 10, hubValue: 34)
        let frame = try! GrayscaleFrame(width: w, height: h, luma: pixels)

        let auto = GeometricPlateDetector.detectAuto(frame: frame)
        XCTAssertNotNil(auto, "Shadow-aware CLAHE should rescue dark plate despite bright window corner")
        if let auto {
            XCTAssertEqual(auto.center.x, 185, accuracy: 5.0)
            XCTAssertEqual(auto.center.y, 390, accuracy: 5.0)
            XCTAssertEqual(auto.diameterPx, 132, accuracy: 10.0)
        }
    }

    func testStraightRackGridReturnsNilWithoutFalsePositives() {
        let w = 405, h = 720
        var pixels = [UInt8](repeating: 205, count: w * h)
        // Vertical & horizontal steel rack beams forming rectangular cells (no circles).
        for x in [70, 195, 320] {
            fillRect(&pixels, width: w, height: h, x0: x, y0: 20, x1: x + 18, y1: 700, value: 30)
        }
        for y in [120, 320, 520] {
            fillRect(&pixels, width: w, height: h, x0: 40, y0: y, x1: 365, y1: y + 16, value: 30)
        }
        let frame = try! GrayscaleFrame(width: w, height: h, luma: pixels)
        XCTAssertNil(GeometricPlateDetector.detectAuto(frame: frame), "Rack beams must not trigger auto plate detection")
        XCTAssertNil(GeometricPlateDetector.detectAssisted(frame: frame, hintCenter: TrackingPoint(x: 140, y: 220)), "Rack cell center must not trigger assisted plate detection")
    }
}
