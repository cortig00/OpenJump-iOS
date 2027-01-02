import Foundation

/// Robust motion estimator for barbell plates and general regions.
/// Swift port of the Android `RobustMotionEstimator`:
/// - median + MAD translation baseline with the five-factor confidence;
/// - 3-DOF elliptical-spin rigid IRLS (dx, dy, omega) around the plate
///   center so a rotating plate with partially occluded features does not
///   bias the vertical center displacement.
/// The Kotlin static-occluder anti-capture and weighted-mask paths are not
/// yet ported; default call sites keep the original translation behavior.
public enum RobustMotionEstimator {
    public struct FeatureMotion: Equatable, Sendable {
        public let from: TrackingPoint
        public let to: TrackingPoint
        public init(from: TrackingPoint, to: TrackingPoint) {
            self.from = from; self.to = to
        }
        public var dx: Double { to.x - from.x }
        public var dy: Double { to.y - from.y }
    }

    public struct Estimate: Equatable, Sendable {
        public let dx: Double
        public let dy: Double
        public let confidence: Double
        public let inliers: [FeatureMotion]
        public let medianResidualPx: Double
        public let spatialCoverage: Double
        /// Fitted plate spin (radians/frame) when the elliptical 3-DOF path
        /// was selected; zero for translation-only estimates.
        public let spinRadians: Double
    }

    private static let maxSpinRadPerFrame = 0.35

    private struct TranslationCandidate {
        let dx: Double
        let dy: Double
        let inliers: [FeatureMotion]
        let medianResidual: Double
    }

    private struct RigidCandidate {
        let dx: Double
        let dy: Double
        let spinRadians: Double
        let inliers: [FeatureMotion]
        let medianResidual: Double
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) * 0.5
    }

    /// Weighted median (Android v1.6 `weightedMedian`); non-finite or
    /// non-positive weights are ignored, falling back to the plain median
    /// when no weight is usable.
    static func weightedMedian(_ values: [Double], weights: [Double]) -> Double {
        guard values.count == weights.count, !values.isEmpty else { return median(values) }
        let order = values.indices.sorted { values[$0] < values[$1] }
        var total = 0.0
        for weight in weights where weight.isFinite && weight > 0 {
            total += weight
        }
        guard total > 0 else { return median(values) }
        let half = total * 0.5
        var cumulative = 0.0
        for index in order {
            let weight = weights[index]
            if weight.isFinite && weight > 0 {
                cumulative += weight
                if cumulative >= half { return values[index] }
            }
        }
        return values[order.last!]
    }

    private static func norm(_ dx: Double, _ dy: Double) -> Double {
        (dx * dx + dy * dy).squareRoot()
    }

    /// - Parameters:
    ///   - attemptedFeatures: features attempted this frame (survival denominator).
    ///   - regionWidth/regionHeight: tracking region size in px.
    ///   - minimumSupport: inlier count for full support score.
    ///   - plateEllipse/plateCenter: calibrated rotating plate geometry and
    ///     center. Supplying both enables the 3-DOF elliptical-spin fit.
    public static func estimate(
        attemptedFeatures: Int,
        motions: [FeatureMotion],
        regionWidth: Double,
        regionHeight: Double,
        minimumSupport: Int,
        plateEllipse: PlateEllipseTarget? = nil,
        plateCenter: TrackingPoint? = nil,
        predictedDx: Double = 0.0,
        predictedDy: Double = 0.0,
        hasVelocityPrediction: Bool = false,
        matureMask: [Bool]? = nil,
        featureWeights: [Double]? = nil,
        coreMask: [Bool]? = nil
    ) -> Estimate? {
        guard attemptedFeatures > 0, !motions.isEmpty else { return nil }
        let maximumCoherentResidual = max(1.5, min(regionWidth, regionHeight) * 0.08)
        let validWeights = featureWeights.flatMap { $0.count == motions.count ? $0 : nil }
        let validMature = matureMask.flatMap { $0.count == motions.count ? $0 : nil }
        let validCore = coreMask.flatMap { $0.count == motions.count ? $0 : nil }

        guard let translation = translationCandidate(
            motions: motions,
            maximumCoherentResidual: maximumCoherentResidual,
            predictedDx: predictedDx,
            predictedDy: predictedDy,
            hasVelocityPrediction: hasVelocityPrediction,
            plateEllipse: plateEllipse,
            matureMask: validMature,
            featureWeights: validWeights,
            coreMask: validCore
        ) else { return nil }

        // 3-DOF elliptical-spin rigid IRLS around the plate center when tracking a plate.
        var rigid: RigidCandidate?
        if let ellipse = plateEllipse, let center = plateCenter, motions.count >= 6 {
            rigid = ellipticalRigid(
                motions: motions,
                center: center,
                ellipse: ellipse,
                seedDx: translation.dx,
                seedDy: translation.dy,
                maximumCoherentResidual: maximumCoherentResidual,
                matureMask: validMature
            )
        }

        let chosen: (dx: Double, dy: Double, spin: Double, inliers: [FeatureMotion], residual: Double)
        if let rigid,
           rigid.inliers.count >= max(4, Int(Double(translation.inliers.count) * 0.85)),
           (rigid.medianResidual < translation.medianResidual * 0.92
                || (rigid.inliers.count > translation.inliers.count
                    && rigid.medianResidual <= translation.medianResidual + 0.15)) {
            chosen = (rigid.dx, rigid.dy, rigid.spinRadians, rigid.inliers, rigid.medianResidual)
        } else {
            chosen = (translation.dx, translation.dy, 0.0, translation.inliers, translation.medianResidual)
        }

        let coverage = spatialCoverage(
            of: chosen.inliers.map(\.from), width: regionWidth, height: regionHeight
        )
        let plateMode = plateEllipse != nil
        let effectiveCoverage: Double
        if plateMode {
            effectiveCoverage = coverage
        } else {
            let spanCoverage = linearSpanCoverage(
                of: chosen.inliers.map(\.from), width: regionWidth, height: regionHeight
            )
            effectiveCoverage = max(coverage, spanCoverage * 0.22)
        }
        let supportScore = min(Double(chosen.inliers.count) / Double(max(minimumSupport, 1)), 1.0)
        let survivalScore = min(Double(motions.count) / Double(attemptedFeatures), 1.0)
        let inlierScore = min(Double(chosen.inliers.count) / Double(motions.count), 1.0)
        let coherenceScore = min(max(1.0 - chosen.residual / maximumCoherentResidual, 0.0), 1.0)
        let coverageFloor = plateMode ? 0.0 : 0.18
        let coverageScore = min(max(effectiveCoverage / 0.15, coverageFloor), 1.0)
        let product = supportScore * survivalScore * inlierScore * coherenceScore * coverageScore
        let confidence = product > 0 ? pow(product, 1.0 / 5.0) : 0.0

        return Estimate(
            dx: chosen.dx, dy: chosen.dy,
            confidence: min(max(confidence, 0.0), 1.0),
            inliers: chosen.inliers,
            medianResidualPx: chosen.residual,
            spatialCoverage: coverage,
            spinRadians: chosen.spin
        )
    }

    private static func translationCandidate(
        motions: [FeatureMotion],
        maximumCoherentResidual: Double,
        predictedDx: Double,
        predictedDy: Double,
        hasVelocityPrediction: Bool,
        plateEllipse: PlateEllipseTarget?,
        matureMask: [Bool]?,
        featureWeights: [Double]?,
        coreMask: [Bool]?
    ) -> TranslationCandidate? {
        let dxs = motions.map(\.dx)
        let dys = motions.map(\.dy)
        var seedDx = featureWeights.map { weightedMedian(dxs, weights: $0) } ?? median(dxs)
        var seedDy = featureWeights.map { weightedMedian(dys, weights: $0) } ?? median(dys)
        var antiCaptureCapPx: Double?
        // Static-occluder anti-capture: when a coherent moving target is
        // expected from the previous velocity but a majority of newly
        // spawned static features (rack upright, background) pulls the
        // global median toward (0,0), prefer the coherent cluster around
        // the prediction and cap its inlier radius below the distance to
        // the static points.
        if hasVelocityPrediction, motions.count >= 5 {
            let predictedSpeed = norm(predictedDx, predictedDy)
            let medianSpeed = norm(seedDx, seedDy)
            if predictedSpeed >= 1.5, medianSpeed < predictedSpeed * 0.35 {
                let clusterTolerance = max(2.5, predictedSpeed * 0.55)
                let candidates = motions.filter {
                    norm($0.dx - predictedDx, $0.dy - predictedDy) <= clusterTolerance
                }
                let matureMoving = matureMask.map { mask in
                    zip(motions, mask).filter { pair in
                        pair.1 && norm(pair.0.dx - predictedDx, pair.0.dy - predictedDy) <= clusterTolerance
                    }.count
                } ?? candidates.count
                if candidates.count >= 4 && matureMoving >= 3 {
                    seedDx = median(candidates.map(\.dx))
                    seedDy = median(candidates.map(\.dy))
                    antiCaptureCapPx = min(
                        maximumCoherentResidual,
                        max(2.0, predictedSpeed * 0.45)
                    )
                }
            }
        }
        // Free-point startup anti-capture (Android v1.6): when starting to
        // move from rest near a body silhouette, outer-ring static background
        // features can outvote the moving central garment. Prefer a tight
        // moving core cluster when the global median stays near zero.
        if antiCaptureCapPx == nil, plateEllipse == nil, let coreMask {
            let medianSpeed = norm(seedDx, seedDy)
            if medianSpeed < 0.40 {
                var coreDx: [Double] = []
                var coreDy: [Double] = []
                for (index, motion) in motions.enumerated() where coreMask[index] {
                    if norm(motion.dx, motion.dy) >= 0.85 {
                        coreDx.append(motion.dx)
                        coreDy.append(motion.dy)
                    }
                }
                if coreDx.count >= 4 {
                    let candidateDx = median(coreDx)
                    let candidateDy = median(coreDy)
                    let coreSpeed = norm(candidateDx, candidateDy)
                    let coreResiduals = zip(coreDx, coreDy).map { norm($0 - candidateDx, $1 - candidateDy) }
                    let coreMad = median(coreResiduals)
                    if coreSpeed >= 0.90 && coreMad <= 1.25 {
                        seedDx = candidateDx
                        seedDy = candidateDy
                        antiCaptureCapPx = min(maximumCoherentResidual, max(1.5, coreSpeed * 0.55))
                    }
                }
            }
        }
        let residuals = motions.map { norm($0.dx - seedDx, $0.dy - seedDy) }
        let threshold: Double
        if let antiCaptureCapPx {
            let clusterResiduals = residuals.filter { $0 <= antiCaptureCapPx }
            guard !clusterResiduals.isEmpty else { return nil }
            let clusterMedian = median(clusterResiduals)
            let clusterMad = median(clusterResiduals.map { abs($0 - clusterMedian) })
            threshold = min(
                antiCaptureCapPx,
                max(1.5, clusterMedian + 2.5 * max(clusterMad, 0.25))
            )
        } else {
            let medianResidual = median(residuals)
            let mad = median(residuals.map { abs($0 - medianResidual) })
            threshold = min(
                maximumCoherentResidual,
                max(1.5, medianResidual + 2.5 * max(mad, 0.25))
            )
        }
        var inlierIndices: [Int] = []
        inlierIndices.reserveCapacity(motions.count)
        for index in motions.indices where residuals[index] <= threshold {
            inlierIndices.append(index)
        }
        let inliers = inlierIndices.map { motions[$0] }
        guard !inliers.isEmpty else { return nil }

        let dx: Double
        let dy: Double
        if let featureWeights {
            let inlierWeights = inlierIndices.map { featureWeights[$0] }
            dx = weightedMedian(inliers.map(\.dx), weights: inlierWeights)
            dy = weightedMedian(inliers.map(\.dy), weights: inlierWeights)
        } else {
            dx = median(inliers.map(\.dx))
            dy = median(inliers.map(\.dy))
        }
        let inlierResidual = median(inliers.map { norm($0.dx - dx, $0.dy - dy) })
        return TranslationCandidate(
            dx: dx, dy: dy, inliers: inliers, medianResidual: inlierResidual
        )
    }

    /// Solves 3-DOF motion (dx, dy, ω) for a rotating plate projected as an
    /// ellipse (a, b, φ):
    ///   p = r_x cos φ + r_y sin φ,  q = -r_x sin φ + r_y cos φ
    ///   t_p = -(a/b) q,             t_q = +(b/a) p
    ///   u_i ≈ dx + ω t_{x,i},       v_i ≈ dy + ω t_{y,i}
    private static func ellipticalRigid(
        motions: [FeatureMotion],
        center: TrackingPoint,
        ellipse: PlateEllipseTarget,
        seedDx: Double,
        seedDy: Double,
        maximumCoherentResidual: Double,
        matureMask: [Bool]? = nil
    ) -> RigidCandidate? {
        let n = motions.count
        let cosPhi = cos(ellipse.angleRadians)
        let sinPhi = sin(ellipse.angleRadians)
        let ratioAB = ellipse.semiMajorPx / max(ellipse.semiMinorPx, 1e-6)
        let ratioBA = ellipse.semiMinorPx / max(ellipse.semiMajorPx, 1e-6)

        var tx = [Double](repeating: 0, count: n)
        var ty = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let motion = motions[i]
            let rx = motion.from.x - center.x
            let ry = motion.from.y - center.y
            let p = rx * cosPhi + ry * sinPhi
            let q = -rx * sinPhi + ry * cosPhi
            let tp = -ratioAB * q
            let tq = ratioBA * p
            tx[i] = tp * cosPhi - tq * sinPhi
            ty[i] = tp * sinPhi + tq * cosPhi
        }

        var dx = seedDx
        var dy = seedDy
        var omega = 0.0
        let tolerance = min(maximumCoherentResidual, 2.2)
        var baseWeights = [Double](repeating: 1.0, count: n)
        if let matureMask, matureMask.count == n {
            for i in 0..<n where matureMask[i] { baseWeights[i] = 1.5 }
        }
        var weights = baseWeights
        for i in 0..<n {
            let residual = norm(motions[i].dx - dx, motions[i].dy - dy)
            if residual <= tolerance * 1.5 {
                weights[i] = baseWeights[i]
            } else if residual <= tolerance * 3.0 {
                weights[i] = baseWeights[i] * (tolerance * 1.5 / residual) * 0.5
            } else {
                weights[i] = 0.0
            }
        }

        for pass in 0..<3 {
            // Symmetric 3x3 normal equations for [dx, dy, omega]:
            //   [ sW   0   sTx ] [ dx ]   [ rhsX ]
            //   [ 0    sW  sTy ] [ dy ] = [ rhsY ]
            //   [ sTx  sTy sT2 ] [ w  ]   [ rhsW ]
            var sW = 0.0
            var sTx = 0.0
            var sTy = 0.0
            var sT2 = 0.0
            var rhsX = 0.0
            var rhsY = 0.0
            var rhsW = 0.0
            for i in 0..<n {
                let weight = weights[i]
                if weight <= 0.0 { continue }
                sW += weight
                sTx += weight * tx[i]
                sTy += weight * ty[i]
                sT2 += weight * (tx[i] * tx[i] + ty[i] * ty[i])
                rhsX += weight * motions[i].dx
                rhsY += weight * motions[i].dy
                rhsW += weight * (tx[i] * motions[i].dx + ty[i] * motions[i].dy)
            }
            guard sW >= 4.0 else { return nil }
            // Schur complement eliminates dx and dy cleanly.
            let schur = sT2 - (sTx * sTx + sTy * sTy) / sW
            let minSpread = max(36.0, ellipse.semiMinorPx * ellipse.semiMinorPx * 0.04) * sW
            guard schur.isFinite, schur >= minSpread else { return nil }
            let rawOmega = (rhsW - (sTx * rhsX + sTy * rhsY) / sW) / schur
            guard rawOmega.isFinite, abs(rawOmega) <= maxSpinRadPerFrame else { return nil }
            omega = rawOmega
            dx = (rhsX - sTx * omega) / sW
            dy = (rhsY - sTy * omega) / sW
            guard dx.isFinite, dy.isFinite else { return nil }

            if pass < 2 {
                for i in 0..<n {
                    let residual = norm(
                        motions[i].dx - (dx + omega * tx[i]),
                        motions[i].dy - (dy + omega * ty[i])
                    )
                    if residual <= tolerance {
                        weights[i] = baseWeights[i]
                    } else if residual <= tolerance * 2.0 {
                        weights[i] = baseWeights[i] * (tolerance / residual) * 0.5
                    } else {
                        weights[i] = 0.0
                    }
                }
            }
        }

        let residuals = (0..<n).map { i in
            norm(
                motions[i].dx - (dx + omega * tx[i]),
                motions[i].dy - (dy + omega * ty[i])
            )
        }
        let med = median(residuals)
        let mad = median(residuals.map { abs($0 - med) })
        let inlierThreshold = min(
            maximumCoherentResidual,
            max(1.5, med + 2.5 * max(mad, 0.25))
        )
        var inliers: [FeatureMotion] = []
        var inlierResiduals: [Double] = []
        inliers.reserveCapacity(n)
        for i in 0..<n where residuals[i] <= inlierThreshold {
            inliers.append(motions[i])
            inlierResiduals.append(residuals[i])
        }
        guard inliers.count >= 4 else { return nil }
        return RigidCandidate(
            dx: dx, dy: dy, spinRadians: omega,
            inliers: inliers, medianResidual: median(inlierResiduals)
        )
    }

    static func spatialCoverage(of points: [TrackingPoint], width: Double, height: Double) -> Double {
        guard points.count >= 2, width > 0, height > 0 else { return 0 }
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        let area = max((xs.max()! - xs.min()!), 0) * max((ys.max()! - ys.min()!), 0)
        return min(max(area / (width * height), 0.0), 1.0)
    }

    static func linearSpanCoverage(of points: [TrackingPoint], width: Double, height: Double) -> Double {
        guard points.count >= 2 else { return 0 }
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        let span = max(xs.max()! - xs.min()!, ys.max()! - ys.min()!)
        let denom = max(max(width, height), 1.0)
        return min(max(span / denom, 0.0), 1.0)
    }
}
