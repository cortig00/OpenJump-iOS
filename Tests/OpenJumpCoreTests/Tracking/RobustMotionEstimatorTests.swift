import XCTest
@testable import OpenJumpCore

/// Port of the Android `RobustMotionEstimatorTest` spin case plus
/// translation-path regression checks for the iOS estimator.
final class RobustMotionEstimatorTests: XCTestCase {
    private func motion(
        _ x: Double, _ y: Double, _ dx: Double, _ dy: Double
    ) -> RobustMotionEstimator.FeatureMotion {
        RobustMotionEstimator.FeatureMotion(
            from: TrackingPoint(x: x, y: y),
            to: TrackingPoint(x: x + dx, y: y + dy)
        )
    }

    func testTranslationRejectsExtremeOutlierAndKeepsConfidence() {
        let coherent = [
            motion(10, 10, 4.0, -2.0),
            motion(30, 10, 4.2, -2.1),
            motion(10, 30, 3.9, -1.8),
            motion(30, 30, 4.1, -2.0),
            motion(20, 20, 4.0, -2.2),
            motion(25, 35, 3.8, -1.9),
        ]
        let outlier = motion(40, 40, -25.0, 30.0)
        let estimate = RobustMotionEstimator.estimate(
            attemptedFeatures: 7,
            motions: coherent + [outlier],
            regionWidth: 50,
            regionHeight: 50,
            minimumSupport: 4
        )
        let value = try? XCTUnwrap(estimate)
        XCTAssertNotNil(value)
        XCTAssertEqual(value?.dx ?? .nan, 4.0, accuracy: 0.15)
        XCTAssertEqual(value?.dy ?? .nan, -2.0, accuracy: 0.15)
        XCTAssertEqual(value?.inliers.count, 6)
        XCTAssertEqual(value?.spinRadians, 0.0)
        XCTAssertGreaterThan(value?.confidence ?? 0, 0.5)
    }

    func testEllipticalRigid3DOFRemovesSpinBiasOnHalfOccludedPlate() throws {
        // Android `RobustMotionEstimatorTest` mirror: plate centered at
        // (100,100), oblique yaw (a=40, b=32), translating (0.5,-5.0) while
        // spinning +0.10 rad/frame. All visible features are on the left half.
        let center = TrackingPoint(x: 100, y: 100)
        let ellipse = PlateEllipseTarget(
            semiMajorPx: 40, semiMinorPx: 32, angleRadians: Double.pi / 2.0
        )
        let trueDx = 0.5
        let trueDy = -5.0
        let omega = 0.10
        let c = cos(ellipse.angleRadians)
        let s = sin(ellipse.angleRadians)
        let a = ellipse.semiMajorPx
        let b = ellipse.semiMinorPx

        var motions: [RobustMotionEstimator.FeatureMotion] = []
        for i in 0..<14 {
            let angle = Double.pi * 0.58 + (Double(i) / 13.0) * (Double.pi * 0.84)
            let rad = 0.35 + Double(i % 3) * 0.20
            let p1 = rad * cos(angle)
            let p2 = rad * sin(angle)
            let localU = p1 * a
            let localV = -abs(p2) * b
            let rx = localU * c - localV * s
            let ry = localU * s + localV * c
            // Exact elliptical spin model: du = -omega*(a/b)*v, dv = omega*(b/a)*u.
            let du = -omega * (a / b) * localV
            let dv = omega * (b / a) * localU
            let spinDx = du * c - dv * s
            let spinDy = du * s + dv * c
            motions.append(
                motion(center.x + rx, center.y + ry, trueDx + spinDx, trueDy + spinDy)
            )
        }

        let translationOnly = try XCTUnwrap(RobustMotionEstimator.estimate(
            attemptedFeatures: motions.count,
            motions: motions,
            regionWidth: 64,
            regionHeight: 80,
            minimumSupport: 4
        ))
        let rigid = try XCTUnwrap(RobustMotionEstimator.estimate(
            attemptedFeatures: motions.count,
            motions: motions,
            regionWidth: 64,
            regionHeight: 80,
            minimumSupport: 4,
            plateEllipse: ellipse,
            plateCenter: center
        ))

        XCTAssertGreaterThan(abs(translationOnly.dy - trueDy), 0.8,
                             "translation-only should be biased by the spinning left hemisphere")
        XCTAssertEqual(rigid.dx, trueDx, accuracy: 0.25)
        XCTAssertEqual(rigid.dy, trueDy, accuracy: 0.25)
        XCTAssertEqual(rigid.spinRadians, omega, accuracy: 0.02)
        XCTAssertGreaterThanOrEqual(rigid.inliers.count, 4)
    }

    func testPlateModeDoesNotInflateTinyClusterCoverage() {
        let center = TrackingPoint(x: 100, y: 100)
        let ellipse = PlateEllipseTarget(semiMajorPx: 36, semiMinorPx: 30)
        let clustered = (0..<8).map { i in
            motion(99 + Double(i % 2), 99 + Double(i / 2), 0.0, -2.0)
        }
        let free = RobustMotionEstimator.estimate(
            attemptedFeatures: 8,
            motions: clustered,
            regionWidth: 80,
            regionHeight: 80,
            minimumSupport: 4
        )
        let plate = RobustMotionEstimator.estimate(
            attemptedFeatures: 8,
            motions: clustered,
            regionWidth: 80,
            regionHeight: 80,
            minimumSupport: 4,
            plateEllipse: ellipse,
            plateCenter: center
        )
        XCTAssertNotNil(free)
        XCTAssertNotNil(plate)
        XCTAssertGreaterThan(free?.confidence ?? 0, plate?.confidence ?? 0)
    }

    func testVelocityPredictionIgnoresNewlySpawnedStaticRackFeatures() {
        // Android `static occluder anti-capture` mirror without the mature
        // mask (the Swift tracker does not yet track feature ages): seven
        // static rack features compete with five coherent moving features.
        let staticRack = (0..<7).map { i in
            motion(95 + Double(i % 3) * 4, 75 + Double(i) * 7, 0.0, 0.0)
        }
        let movingPlate = [
            motion(75, 82, 0.3, -6.1),
            motion(80, 115, 0.2, -6.3),
            motion(122, 86, 0.4, -6.2),
            motion(124, 118, 0.3, -6.0),
            motion(112, 128, 0.3, -6.2),
        ]
        let estimate = RobustMotionEstimator.estimate(
            attemptedFeatures: 12,
            motions: staticRack + movingPlate,
            regionWidth: 80,
            regionHeight: 80,
            minimumSupport: 4,
            predictedDx: 0.2,
            predictedDy: -6.0,
            hasVelocityPrediction: true
        )
        XCTAssertNotNil(estimate)
        XCTAssertEqual(estimate?.dx ?? .nan, 0.3, accuracy: 0.3)
        XCTAssertEqual(estimate?.dy ?? .nan, -6.2, accuracy: 0.3)
        XCTAssertGreaterThanOrEqual(estimate?.inliers.count ?? 0, 4)
    }

    func testWeightedMedianUsesFeatureWeights() {
        let values = [0.0, 0.0, 0.0, 0.0, 0.0, 5.0, 5.0, 5.0, 5.0]
        let weights = [0.1, 0.1, 0.1, 0.1, 0.1, 1.0, 1.0, 1.0, 1.0]
        XCTAssertEqual(RobustMotionEstimator.weightedMedian(values, weights: weights), 5.0)
        // No usable weight falls back to the plain median.
        XCTAssertEqual(
            RobustMotionEstimator.weightedMedian(values, weights: [Double](repeating: 0, count: values.count)),
            0.0
        )
    }

    func testFeatureWeightsPreferMovingTargetOverHeavyStaticBackground() {
        // Five static background features with low confidence weights compete
        // with four coherent moving target features with high weights. The
        // weighted median seed must follow the target instead of the static
        // majority (Android v1.6 featureWeights path).
        let staticBackground = (0..<5).map { i in
            motion(85 + Double(i) * 2, 80 + Double(i) * 4, 0.0, 0.0)
        }
        let movingTarget = (0..<4).map { i in
            motion(95 + Double(i) * 5, 95 + Double(i) * 3, 5.0, -6.0)
        }
        let weights = [0.1, 0.1, 0.1, 0.1, 0.1, 1.0, 1.0, 1.0, 1.0]
        let estimate = RobustMotionEstimator.estimate(
            attemptedFeatures: 9,
            motions: staticBackground + movingTarget,
            regionWidth: 80,
            regionHeight: 80,
            minimumSupport: 4,
            featureWeights: weights
        )
        XCTAssertNotNil(estimate)
        XCTAssertEqual(estimate?.dx ?? .nan, 5.0, accuracy: 0.2)
        XCTAssertEqual(estimate?.dy ?? .nan, -6.0, accuracy: 0.2)
        XCTAssertEqual(estimate?.inliers.count, 4)
    }

    func testCoreMaskStartupAntiCaptureIgnoresOuterStaticFeatures() {
        // Free-point startup: six static outer-ring features outvote four
        // moving core features in an unweighted median. The core mask must
        // prefer the tight moving cluster when the global median is ~0.
        let outerStatic = (0..<6).map { i in
            motion(40 + Double(i) * 8, 40 + Double(i) * 5, 0.0, 0.0)
        }
        let innerMoving = (0..<4).map { i in
            motion(88 + Double(i) * 3, 92 + Double(i) * 2, 2.0, 0.0)
        }
        let coreMask = [Bool](repeating: false, count: 6) + [Bool](repeating: true, count: 4)
        let estimate = RobustMotionEstimator.estimate(
            attemptedFeatures: 10,
            motions: outerStatic + innerMoving,
            regionWidth: 110,
            regionHeight: 110,
            minimumSupport: 4,
            coreMask: coreMask
        )
        XCTAssertNotNil(estimate)
        XCTAssertEqual(estimate?.dx ?? .nan, 2.0, accuracy: 0.1)
        XCTAssertEqual(estimate?.dy ?? .nan, 0.0, accuracy: 0.1)
        XCTAssertEqual(estimate?.inliers.count, 4)
    }
}
