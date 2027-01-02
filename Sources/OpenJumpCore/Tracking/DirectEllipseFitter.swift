import Foundation

/// Rotated ellipse hypothesis in pixel coordinates (`majorRadius >= minorRadius`).
public struct EllipseHypothesis: Equatable, Sendable {
    public let center: TrackingPoint
    public let majorRadius: Double
    public let minorRadius: Double
    public let angleRadians: Double

    public init(center: TrackingPoint, majorRadius: Double, minorRadius: Double, angleRadians: Double) {
        self.center = center
        if minorRadius > majorRadius {
            self.majorRadius = minorRadius
            self.minorRadius = majorRadius
            self.angleRadians = DirectEllipseFitter.normalizeAngle(angleRadians + .pi / 2.0)
        } else {
            self.majorRadius = majorRadius
            self.minorRadius = minorRadius
            self.angleRadians = DirectEllipseFitter.normalizeAngle(angleRadians)
        }
    }

    public var perspectiveRatio: Double {
        guard majorRadius > 0 else { return 0 }
        return min(max(minorRadius / majorRadius, 0), 1)
    }

    public func normalizedDistance(x: Double, y: Double) -> Double {
        let dx = x - center.x
        let dy = y - center.y
        let c = cos(angleRadians)
        let s = sin(angleRadians)
        let majorCoord = dx * c + dy * s
        let minorCoord = -dx * s + dy * c
        let a = max(majorRadius, 1e-6)
        let b = max(minorRadius, 1e-6)
        return ((majorCoord * majorCoord) / (a * a) + (minorCoord * minorCoord) / (b * b)).squareRoot()
    }

    public func isWithinFrame(width: Int, height: Int, edgeTolerancePx: Double = 2.0) -> Bool {
        guard width > 0, height > 0 else { return false }
        let c = cos(angleRadians)
        let s = sin(angleRadians)
        let extentX = hypot(majorRadius * c, minorRadius * s)
        let extentY = hypot(majorRadius * s, minorRadius * c)
        return center.x - extentX >= -edgeTolerancePx
            && center.x + extentX <= Double(width - 1) + edgeTolerancePx
            && center.y - extentY >= -edgeTolerancePx
            && center.y + extentY <= Double(height - 1) + edgeTolerancePx
    }
}

/// Zero-dependency direct least-squares ellipse fitting (Halir & Flusser, 1998)
/// with two-pass outlier trimming and Levenberg-Marquardt geometric refinement.
public enum DirectEllipseFitter {
    static func normalizeAngle(_ angle: Double) -> Double {
        var a = angle.truncatingRemainder(dividingBy: .pi)
        if a >= .pi / 2.0 { a -= .pi }
        if a < -.pi / 2.0 { a += .pi }
        return a
    }

    /// Weighted direct algebraic ellipse fit guaranteed to satisfy `4AC - B^2 > 0`
    /// when a valid conic exists. Returns `nil` for degenerate point sets.
    public static func fitAlgebraic(
        points: [TrackingPoint],
        weights: [Double]? = nil
    ) -> EllipseHypothesis? {
        let n = points.count
        guard n >= 5 else { return nil }
        if let weights, weights.count != n { return nil }

        // Weighted centroid and isotropic RMS scale for numerical conditioning.
        var wSum = 0.0
        var mx = 0.0
        var my = 0.0
        for i in 0..<n {
            let w = max(weights?[i] ?? 1.0, 0.0)
            guard w > 0, points[i].x.isFinite, points[i].y.isFinite else { continue }
            wSum += w
            mx += w * points[i].x
            my += w * points[i].y
        }
        guard wSum > 1e-9 else { return nil }
        mx /= wSum
        my /= wSum

        var varSum = 0.0
        for i in 0..<n {
            let w = max(weights?[i] ?? 1.0, 0.0)
            guard w > 0 else { continue }
            let dx = points[i].x - mx
            let dy = points[i].y - my
            varSum += w * (dx * dx + dy * dy)
        }
        let scale = (varSum / wSum).squareRoot()
        guard scale.isFinite, scale > 1e-3 else { return nil }
        let invScale = 1.0 / scale

        // Build 3x3 scatter blocks S1 = D1^T W D1, S2 = D1^T W D2, S3 = D2^T W D2.
        var s1 = [Double](repeating: 0, count: 9)
        var s2 = [Double](repeating: 0, count: 9)
        var s3 = [Double](repeating: 0, count: 9)
        var used = 0

        for i in 0..<n {
            let w = max(weights?[i] ?? 1.0, 0.0)
            guard w > 0 else { continue }
            let u = (points[i].x - mx) * invScale
            let v = (points[i].y - my) * invScale
            let d10 = u * u
            let d11 = u * v
            let d12 = v * v
            let d20 = u
            let d21 = v
            let d22 = 1.0

            s1[0] += w * d10 * d10; s1[1] += w * d10 * d11; s1[2] += w * d10 * d12
            s1[4] += w * d11 * d11; s1[5] += w * d11 * d12; s1[8] += w * d12 * d12

            s2[0] += w * d10 * d20; s2[1] += w * d10 * d21; s2[2] += w * d10 * d22
            s2[3] += w * d11 * d20; s2[4] += w * d11 * d21; s2[5] += w * d11 * d22
            s2[6] += w * d12 * d20; s2[7] += w * d12 * d21; s2[8] += w * d12 * d22

            s3[0] += w * d20 * d20; s3[1] += w * d20 * d21; s3[2] += w * d20 * d22
            s3[4] += w * d21 * d21; s3[5] += w * d21 * d22; s3[8] += w * d22 * d22
            used += 1
        }
        guard used >= 5 else { return nil }
        s1[3] = s1[1]; s1[6] = s1[2]; s1[7] = s1[5]
        s3[3] = s3[1]; s3[6] = s3[2]; s3[7] = s3[5]

        guard let invS3 = invert3x3(s3) else { return nil }

        // T = -S3^-1 * S2^T
        var tMat = [Double](repeating: 0, count: 9)
        for r in 0..<3 {
            for c in 0..<3 {
                var sum = 0.0
                for k in 0..<3 {
                    sum += invS3[r * 3 + k] * s2[c * 3 + k] // S2^T[k, c] = S2[c, k]
                }
                tMat[r * 3 + c] = -sum
            }
        }

        // M_raw = S1 + S2 * T
        var mRaw = s1
        for r in 0..<3 {
            for c in 0..<3 {
                var sum = 0.0
                for k in 0..<3 {
                    sum += s2[r * 3 + k] * tMat[k * 3 + c]
                }
                mRaw[r * 3 + c] += sum
            }
        }

        // M = C1^-1 * M_raw where C1^-1 = [[0,0,0.5],[0,-1,0],[0.5,0,0]]
        let m: [Double] = [
            0.5 * mRaw[6], 0.5 * mRaw[7], 0.5 * mRaw[8],
            -mRaw[3], -mRaw[4], -mRaw[5],
            0.5 * mRaw[0], 0.5 * mRaw[1], 0.5 * mRaw[2],
        ]

        let eigenvalues = realEigenvalues3x3(m)
        var bestHypothesis: EllipseHypothesis?
        var bestConstraint = -Double.infinity

        for lambda in eigenvalues {
            guard lambda.isFinite else { continue }
            guard let a1 = nullspaceVector3x3(matrix: m, lambda: lambda) else { continue }
            let constraint = 4.0 * a1.0 * a1.2 - a1.1 * a1.1
            guard constraint.isFinite, constraint > 0 else { continue }
            let a20 = tMat[0] * a1.0 + tMat[1] * a1.1 + tMat[2] * a1.2
            let a21 = tMat[3] * a1.0 + tMat[4] * a1.1 + tMat[5] * a1.2
            let a22 = tMat[6] * a1.0 + tMat[7] * a1.1 + tMat[8] * a1.2
            guard let hyp = conicToEllipse(
                a: a1.0, b: a1.1, c: a1.2, d: a20, e: a21, f: a22,
                meanX: mx, meanY: my, scale: scale
            ) else { continue }
            if constraint > bestConstraint {
                bestConstraint = constraint
                bestHypothesis = hyp
            }
        }
        return bestHypothesis
    }

    /// Two-pass outlier-trimmed ellipse fit matching Android's `fitTrimmedEllipse`.
    public static func fitTrimmed(points: [TrackingPoint]) -> EllipseHypothesis? {
        guard points.count >= 12 else { return nil }
        guard let first = fitAlgebraic(points: points) else { return nil }
        guard first.majorRadius.isFinite, first.minorRadius.isFinite,
              first.majorRadius > 2.0, first.minorRadius > 2.0 else { return nil }

        let inliers = points.filter { pt in
            abs(first.normalizedDistance(x: pt.x, y: pt.y) - 1.0) <= 0.14
        }
        if inliers.count == points.count || inliers.count < max(12, Int(Double(points.count) * 0.65)) {
            return first
        }
        guard let second = fitAlgebraic(points: inliers),
              second.majorRadius.isFinite, second.minorRadius.isFinite,
              second.majorRadius > 2.0, second.minorRadius > 2.0 else {
            return first
        }
        return second
    }

    /// Levenberg-Marquardt refinement minimizing weighted radial distance residuals
    /// `r_i = (normalizedDistance_i - 1) * sqrt(a * b)`.
    public static func refineGeometric(
        initial: EllipseHypothesis,
        points: [TrackingPoint],
        weights: [Double]? = nil,
        maxIterations: Int = 8
    ) -> EllipseHypothesis? {
        let n = points.count
        guard n >= 10 else { return nil }
        if let weights, weights.count != n { return nil }

        var params = [
            initial.center.x,
            initial.center.y,
            initial.majorRadius,
            initial.minorRadius,
            initial.angleRadians,
        ]
        var damping = 1e-2

        func cost(of p: [Double]) -> Double? {
            let cx = p[0], cy = p[1], a = p[2], b = p[3], phi = p[4]
            guard cx.isFinite, cy.isFinite, a.isFinite, b.isFinite, phi.isFinite,
                  a > 2.0, b > 2.0 else { return nil }
            let hyp = EllipseHypothesis(center: TrackingPoint(x: cx, y: cy), majorRadius: a, minorRadius: b, angleRadians: phi)
            let radScale = (hyp.majorRadius * hyp.minorRadius).squareRoot()
            var sse = 0.0
            for i in 0..<n {
                let w = max(weights?[i] ?? 1.0, 0.0)
                guard w > 0 else { continue }
                let r = (hyp.normalizedDistance(x: points[i].x, y: points[i].y) - 1.0) * radScale
                sse += w * r * r
            }
            return sse.isFinite ? sse : nil
        }

        func residual(at pt: TrackingPoint, params p: [Double]) -> Double {
            let dx = pt.x - p[0]
            let dy = pt.y - p[1]
            let c = cos(p[4])
            let s = sin(p[4])
            let u = dx * c + dy * s
            let v = -dx * s + dy * c
            let a = max(p[2], 1e-6)
            let b = max(p[3], 1e-6)
            let d = ((u * u) / (a * a) + (v * v) / (b * b)).squareRoot()
            return (d - 1.0) * (a * b).squareRoot()
        }

        guard var currentCost = cost(of: params) else { return nil }
        let eps = [1e-3, 1e-3, 1e-3, 1e-3, 1e-4]

        for _ in 0..<maxIterations {
            var jtj = [Double](repeating: 0, count: 25)
            var jtr = [Double](repeating: 0, count: 5)
            var jac = [Double](repeating: 0, count: 5)

            for i in 0..<n {
                let w = max(weights?[i] ?? 1.0, 0.0)
                guard w > 0 else { continue }
                let pt = points[i]
                let r0 = residual(at: pt, params: params)
                for k in 0..<5 {
                    let h = eps[k]
                    var pPlus = params
                    var pMinus = params
                    pPlus[k] += h
                    pMinus[k] -= h
                    jac[k] = (residual(at: pt, params: pPlus) - residual(at: pt, params: pMinus)) / (2.0 * h)
                }
                for r in 0..<5 {
                    jtr[r] += w * jac[r] * r0
                    for c in r..<5 {
                        jtj[r * 5 + c] += w * jac[r] * jac[c]
                    }
                }
            }
            for r in 0..<5 {
                for c in 0..<r {
                    jtj[r * 5 + c] = jtj[c * 5 + r]
                }
            }

            var accepted = false
            for _ in 0..<4 {
                var mat = jtj
                for k in 0..<5 {
                    let diag = max(abs(mat[k * 5 + k]), 1e-3)
                    mat[k * 5 + k] += damping * diag + 1e-6
                }
                let rhs = jtr.map { -$0 }
                guard let step = solveLinearSystem(matrix: mat, rhs: rhs, n: 5) else {
                    damping *= 10.0
                    continue
                }
                let candidate = [
                    params[0] + step[0],
                    params[1] + step[1],
                    params[2] + step[2],
                    params[3] + step[3],
                    params[4] + step[4],
                ]
                if let nextCost = cost(of: candidate), nextCost < currentCost {
                    let improvement = currentCost - nextCost
                    params = candidate
                    currentCost = nextCost
                    damping = max(damping * 0.3, 1e-6)
                    accepted = true
                    if improvement < 1e-5 {
                        return EllipseHypothesis(
                            center: TrackingPoint(x: params[0], y: params[1]),
                            majorRadius: params[2],
                            minorRadius: params[3],
                            angleRadians: params[4]
                        )
                    }
                    break
                } else {
                    damping = min(damping * 5.0, 1e6)
                }
            }
            if !accepted { break }
        }

        guard params.allSatisfy(\.isFinite), params[2] > 2.0, params[3] > 2.0 else { return nil }
        return EllipseHypothesis(
            center: TrackingPoint(x: params[0], y: params[1]),
            majorRadius: params[2],
            minorRadius: params[3],
            angleRadians: params[4]
        )
    }

    // MARK: - Linear algebra helpers

    private static func conicToEllipse(
        a inA: Double, b inB: Double, c inC: Double,
        d inD: Double, e inE: Double, f inF: Double,
        meanX: Double, meanY: Double, scale: Double
    ) -> EllipseHypothesis? {
        var a = inA, b = inB, c = inC, d = inD, e = inE, f = inF
        let det = b * b - 4.0 * a * c
        guard det.isFinite, det < -1e-12 else { return nil }
        if a + c < 0 {
            a = -a; b = -b; c = -c; d = -d; e = -e; f = -f
        }
        let uc = (2.0 * c * d - b * e) / det
        let vc = (2.0 * a * e - b * d) / det
        guard uc.isFinite, vc.isFinite else { return nil }

        let num = a * uc * uc + b * uc * vc + c * vc * vc - f
        guard num.isFinite, num > 1e-12 else { return nil }

        let phi = 0.5 * atan2(b, a - c)
        let cp = cos(phi)
        let sp = sin(phi)
        let aPrime = a * cp * cp + b * cp * sp + c * sp * sp
        let cPrime = a * sp * sp - b * cp * sp + c * cp * cp
        guard aPrime > 1e-12, cPrime > 1e-12 else { return nil }

        let rA = (num / aPrime).squareRoot() * scale
        let rB = (num / cPrime).squareRoot() * scale
        guard rA.isFinite, rB.isFinite, rA > 2.0, rB > 2.0 else { return nil }

        let cx = meanX + uc * scale
        let cy = meanY + vc * scale
        guard cx.isFinite, cy.isFinite else { return nil }

        if rA >= rB {
            return EllipseHypothesis(center: TrackingPoint(x: cx, y: cy), majorRadius: rA, minorRadius: rB, angleRadians: phi)
        } else {
            return EllipseHypothesis(center: TrackingPoint(x: cx, y: cy), majorRadius: rB, minorRadius: rA, angleRadians: phi + .pi / 2.0)
        }
    }

    private static func invert3x3(_ m: [Double]) -> [Double]? {
        let a = m[0], b = m[1], c = m[2]
        let d = m[3], e = m[4], f = m[5]
        let g = m[6], h = m[7], i = m[8]

        let c00 = e * i - f * h
        let c01 = -(d * i - f * g)
        let c02 = d * h - e * g
        let det = a * c00 + b * c01 + c * c02
        guard det.isFinite, abs(det) > 1e-12 else { return nil }
        let invDet = 1.0 / det
        return [
            c00 * invDet, -(b * i - c * h) * invDet, (b * f - c * e) * invDet,
            c01 * invDet, (a * i - c * g) * invDet, -(a * f - c * d) * invDet,
            c02 * invDet, -(a * h - b * g) * invDet, (a * e - b * d) * invDet,
        ]
    }

    private static func realEigenvalues3x3(_ m: [Double]) -> [Double] {
        // det(lambda*I - M) = lambda^3 + c2*lambda^2 + c1*lambda + c0 = 0
        let tr = m[0] + m[4] + m[8]
        let m01 = m[0] * m[4] - m[1] * m[3]
        let m02 = m[0] * m[8] - m[2] * m[6]
        let m12 = m[4] * m[8] - m[5] * m[7]
        let det = m[0] * (m[4] * m[8] - m[5] * m[7])
            - m[1] * (m[3] * m[8] - m[5] * m[6])
            + m[2] * (m[3] * m[7] - m[4] * m[6])

        let c2 = -tr
        let c1 = m01 + m02 + m12
        let c0 = -det

        // Depressed cubic: t^3 + p*t + q = 0 with lambda = t - c2/3
        let shift = -c2 / 3.0
        let p = c1 - (c2 * c2) / 3.0
        let q = (2.0 * c2 * c2 * c2) / 27.0 - (c2 * c1) / 3.0 + c0
        let disc = (q * q) / 4.0 + (p * p * p) / 27.0

        if disc > 1e-18 {
            let s = disc.squareRoot()
            let u = cbrt(-q / 2.0 + s)
            let v = cbrt(-q / 2.0 - s)
            return [u + v + shift]
        } else {
            let r = max(-p / 3.0, 0.0).squareRoot()
            guard r > 1e-15 else { return [shift] }
            let cosArg = min(max((-q / 2.0) / (r * r * r), -1.0), 1.0)
            let theta = acos(cosArg)
            return [
                2.0 * r * cos(theta / 3.0) + shift,
                2.0 * r * cos((theta + 2.0 * .pi) / 3.0) + shift,
                2.0 * r * cos((theta + 4.0 * .pi) / 3.0) + shift,
            ]
        }
    }

    private static func nullspaceVector3x3(matrix m: [Double], lambda: Double) -> (Double, Double, Double)? {
        let r0 = (m[0] - lambda, m[1], m[2])
        let r1 = (m[3], m[4] - lambda, m[5])
        let r2 = (m[6], m[7], m[8] - lambda)

        func cross(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> (Double, Double, Double) {
            (a.1 * b.2 - a.2 * b.1, a.2 * b.0 - a.0 * b.2, a.0 * b.1 - a.1 * b.0)
        }
        func normSq(_ v: (Double, Double, Double)) -> Double {
            v.0 * v.0 + v.1 * v.1 + v.2 * v.2
        }

        let candidates = [cross(r0, r1), cross(r0, r2), cross(r1, r2)]
        guard let best = candidates.max(by: { normSq($0) < normSq($1) }) else { return nil }
        let n = normSq(best).squareRoot()
        guard n.isFinite, n > 1e-12 else { return nil }
        return (best.0 / n, best.1 / n, best.2 / n)
    }

    private static func solveLinearSystem(matrix aIn: [Double], rhs bIn: [Double], n: Int) -> [Double]? {
        var a = aIn
        var b = bIn
        for col in 0..<n {
            var pivotRow = col
            var pivotVal = abs(a[col * n + col])
            for row in (col + 1)..<n {
                let v = abs(a[row * n + col])
                if v > pivotVal {
                    pivotVal = v
                    pivotRow = row
                }
            }
            guard pivotVal > 1e-12, pivotVal.isFinite else { return nil }
            if pivotRow != col {
                for k in col..<n { a.swapAt(col * n + k, pivotRow * n + k) }
                b.swapAt(col, pivotRow)
            }
            let pivot = a[col * n + col]
            for row in (col + 1)..<n {
                let factor = a[row * n + col] / pivot
                for k in col..<n {
                    a[row * n + k] -= factor * a[col * n + k]
                }
                b[row] -= factor * b[col]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for row in stride(from: n - 1, through: 0, by: -1) {
            var sum = b[row]
            for k in (row + 1)..<n {
                sum -= a[row * n + k] * x[k]
            }
            let val = sum / a[row * n + row]
            guard val.isFinite else { return nil }
            x[row] = val
        }
        return x
    }
}
