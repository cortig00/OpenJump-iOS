import Foundation

/// Calibrated barbell plate ellipse geometry in tracking-frame pixel coordinates
/// (ported from Android 1.6 `EllipticalPlateReanchor.kt` / `CircularPlateReanchor.kt`).
public struct PlateEllipseTarget: Equatable, Codable, Sendable {
    public let semiMajorPx: Double
    public let semiMinorPx: Double
    public let angleRadians: Double

    public init(semiMajorPx: Double, semiMinorPx: Double, angleRadians: Double = 0.0) {
        let safeMajor = (semiMajorPx.isFinite && semiMajorPx > 0) ? semiMajorPx : 1.0
        let safeMinor = (semiMinorPx.isFinite && semiMinorPx > 0) ? min(semiMinorPx, safeMajor) : safeMajor
        self.semiMajorPx = safeMajor
        self.semiMinorPx = safeMinor
        self.angleRadians = angleRadians.isFinite ? angleRadians : 0.0
    }

    public var majorDiameterPx: Double { semiMajorPx * 2.0 }
    public var minorDiameterPx: Double { semiMinorPx * 2.0 }
    public var perspectiveRatio: Double { min(max(semiMinorPx / semiMajorPx, 0.0), 1.0) }

    public func normalizedDistance(point: TrackingPoint, center: TrackingPoint) -> Double {
        let c = cos(angleRadians)
        let s = sin(angleRadians)
        let dx = point.x - center.x
        let dy = point.y - center.y
        let u = dx * c + dy * s
        let v = -dx * s + dy * c
        return ((u * u) / (semiMajorPx * semiMajorPx) + (v * v) / (semiMinorPx * semiMinorPx)).squareRoot()
    }

    public static func circular(diameterPx: Double) -> PlateEllipseTarget {
        PlateEllipseTarget(semiMajorPx: diameterPx * 0.5, semiMinorPx: diameterPx * 0.5, angleRadians: 0.0)
    }

    /// Maps the ellipse target across anisotropic pixel coordinate scales.
    public func scaled(scaleX: Double, scaleY: Double) -> PlateEllipseTarget {
        guard scaleX.isFinite, scaleX > 0.0, scaleY.isFinite, scaleY > 0.0 else { return self }
        if scaleX == 1.0 && scaleY == 1.0 { return self }
        if let model = try? PlanePerspectiveModel(
            majorAxisPx: max(semiMajorPx, semiMinorPx) * 2.0,
            minorAxisPx: min(semiMajorPx, semiMinorPx) * 2.0,
            angleRadians: angleRadians
        ).scaled(scaleX: scaleX, scaleY: scaleY) {
            return PlateEllipseTarget(
                semiMajorPx: model.semiMajorPx,
                semiMinorPx: model.semiMinorPx,
                angleRadians: model.angleRadians
            )
        }
        let avg = 0.5 * (scaleX + scaleY)
        return PlateEllipseTarget(
            semiMajorPx: semiMajorPx * avg,
            semiMinorPx: semiMinorPx * avg,
            angleRadians: angleRadians
        )
    }
}

/// Learned elliptical rim signature of a barbell plate at initialization time.
public struct EllipticalRimSignature: Equatable, Sendable {
    public let semiMajorPx: Double
    public let semiMinorPx: Double
    public let angleRadians: Double
    /// `+1` when dark-inside -> bright-outside; `-1` when bright-inside -> dark-outside.
    public let expectedPolarity: Double
    public let baselineGradient: Double
    public let minGradientThreshold: Double
    public let sectorPolarities: [Double]?
    let offsetsX: [Double]
    let offsetsY: [Double]
    let normalsX: [Double]
    let normalsY: [Double]

    public var meanRadiusPx: Double { 0.5 * (semiMajorPx + semiMinorPx) }
}

public struct EllipticalReanchorEstimate: Equatable, Sendable {
    public let center: TrackingPoint
    public let correctionPx: Double
    public let supportFraction: Double
    public let coveredSectors: Int
    public let medianResidualPx: Double
    /// 2x2 symmetric Gauss-Newton information matrix H from the final
    /// inlier IRLS pass around the predicted center.
    public let infoXX: Double
    public let infoXY: Double
    public let infoYY: Double
    /// Right-hand side b = H * (center_rim - predictedCenter).
    public let rhsX: Double
    public let rhsY: Double
    /// Eigenvalue ratio λ_min/λ_max of H in [0, 1]; measures 2D conditioning.
    public let conditioningRatio: Double

    public init(
        center: TrackingPoint,
        correctionPx: Double,
        supportFraction: Double,
        coveredSectors: Int,
        medianResidualPx: Double,
        infoXX: Double = 0,
        infoXY: Double = 0,
        infoYY: Double = 0,
        rhsX: Double = 0,
        rhsY: Double = 0,
        conditioningRatio: Double = 0
    ) {
        self.center = center
        self.correctionPx = correctionPx
        self.supportFraction = supportFraction
        self.coveredSectors = coveredSectors
        self.medianResidualPx = medianResidualPx
        self.infoXX = infoXX
        self.infoXY = infoXY
        self.infoYY = infoYY
        self.rhsX = rhsX
        self.rhsY = rhsY
        self.conditioningRatio = conditioningRatio
    }

    /// Anisotropic MAP fusion of the KLT prediction (isotropic precision
    /// `kltPrecision`) with the rim observation (H, b):
    ///     (kltPrecision * I + H) * Δ = b
    /// Directions strongly constrained by visible rim arcs snap onto the
    /// sub-pixel rim while occluded directions rely on KLT (Android v1.6
    /// `EllipticalReanchorEstimate.fuseWithPrediction`).
    public func fuseWithPrediction(
        predictedCenter: TrackingPoint,
        kltPrecision: Double,
        maxStepPx: Double,
        frameWidth: Int,
        frameHeight: Int
    ) -> TrackingPoint {
        let mXX = infoXX + kltPrecision
        let mXY = infoXY
        let mYY = infoYY + kltPrecision
        let det = mXX * mYY - mXY * mXY
        guard det.isFinite, det >= 1e-9 else { return predictedCenter }
        var dx = (mYY * rhsX - mXY * rhsY) / det
        var dy = (-mXY * rhsX + mXX * rhsY) / det
        guard dx.isFinite, dy.isFinite else { return predictedCenter }
        let step = hypot(dx, dy)
        if step > maxStepPx && step > 1e-9 {
            let scale = maxStepPx / step
            dx *= scale
            dy *= scale
        }
        return TrackingPoint(
            x: min(max(predictedCenter.x + dx, 0.0), Double(max(frameWidth - 1, 0))),
            y: min(max(predictedCenter.y + dy, 0.0), Double(max(frameHeight - 1, 0)))
        )
    }
}

public struct CircularRimSignature: Equatable, Sendable {
    public let radiusPx: Double
    public let expectedPolarity: Double
    public let baselineGradient: Double
}

public struct CircularReanchorEstimate: Equatable, Sendable {
    public let center: TrackingPoint
    public let correctionPx: Double
    public let supportFraction: Double
    public let coveredSectors: Int
    public let medianResidualPx: Double
}

/// Sub-pixel 48-ray elliptical rim signature learner and IRLS center refiner.
public enum EllipticalPlateReanchor {
    static let rayCount = 48
    static let sectorCount = 12
    private static let minSemiMinorPx = 10.0
    private static let minGradientStrength = 12.0
    private static let lowLightMinGradient = 5.0
    private static let minRimLumaSpan = 10.0
    private static let minNormalAlignment = 0.68
    private static let minSeedSupport = 0.36
    private static let minSeedSectors = 5

    static let cosTable: [Double] = (0..<rayCount).map { cos(Double($0) * 2.0 * .pi / Double(rayCount)) }
    static let sinTable: [Double] = (0..<rayCount).map { sin(Double($0) * 2.0 * .pi / Double(rayCount)) }

    private static func rimGeometry(target: PlateEllipseTarget) -> ([Double], [Double], [Double], [Double]) {
        var ox = [Double](repeating: 0, count: rayCount)
        var oy = [Double](repeating: 0, count: rayCount)
        var nx = [Double](repeating: 0, count: rayCount)
        var ny = [Double](repeating: 0, count: rayCount)
        let cosPhi = cos(target.angleRadians)
        let sinPhi = sin(target.angleRadians)
        for i in 0..<rayCount {
            let ct = cosTable[i]
            let st = sinTable[i]
            ox[i] = (target.semiMajorPx * ct) * cosPhi - (target.semiMinorPx * st) * sinPhi
            oy[i] = (target.semiMajorPx * ct) * sinPhi + (target.semiMinorPx * st) * cosPhi
            let nlx = target.semiMinorPx * ct
            let nly = target.semiMajorPx * st
            let nLen = max(hypot(nlx, nly), 1e-9)
            nx[i] = (nlx * cosPhi - nly * sinPhi) / nLen
            ny[i] = (nlx * sinPhi + nly * cosPhi) / nLen
        }
        return (ox, oy, nx, ny)
    }

    static func makeSignature(
        target: PlateEllipseTarget,
        expectedPolarity: Double,
        baselineGradient: Double,
        minGradientThreshold: Double = minGradientStrength,
        sectorPolarities: [Double]? = nil
    ) -> EllipticalRimSignature {
        let (ox, oy, nx, ny) = rimGeometry(target: target)
        return EllipticalRimSignature(
            semiMajorPx: target.semiMajorPx,
            semiMinorPx: target.semiMinorPx,
            angleRadians: target.angleRadians,
            expectedPolarity: expectedPolarity,
            baselineGradient: baselineGradient,
            minGradientThreshold: minGradientThreshold,
            sectorPolarities: sectorPolarities,
            offsetsX: ox, offsetsY: oy, normalsX: nx, normalsY: ny
        )
    }

    public static func learnSignature(
        frame: GrayscaleFrame,
        seedCenter: TrackingPoint,
        target: PlateEllipseTarget
    ) -> EllipticalRimSignature? {
        let a = target.semiMajorPx
        let b = target.semiMinorPx
        guard a.isFinite, b.isFinite, b >= minSemiMinorPx, a >= b else { return nil }
        let (ox, oy, nx, ny) = rimGeometry(target: target)
        let band = max(2.5, min(5.5, b * 0.10))

        // Estimate the local rim luminance span first so dim plates lower the
        // gradient floor safely while flat/blank frames are rejected immediately.
        var minRimLuma = Double.infinity
        var maxRimLuma = -Double.infinity
        let probeOffset = max(2.5, min(5.0, b * 0.08))
        for i in 0..<rayCount {
            let px = seedCenter.x + ox[i]
            let py = seedCenter.y + oy[i]
            if let vIn = sampleBilinear(
                frame: frame, x: px - probeOffset * nx[i], y: py - probeOffset * ny[i]
            ) {
                minRimLuma = min(minRimLuma, vIn)
                maxRimLuma = max(maxRimLuma, vIn)
            }
            if let vOut = sampleBilinear(
                frame: frame, x: px + probeOffset * nx[i], y: py + probeOffset * ny[i]
            ) {
                minRimLuma = min(minRimLuma, vOut)
                maxRimLuma = max(maxRimLuma, vOut)
            }
        }
        let rimSpan = (minRimLuma.isFinite && maxRimLuma.isFinite) ? maxRimLuma - minRimLuma : 0.0
        guard rimSpan >= minRimLumaSpan else { return nil }
        let effectiveMinGrad: Double
        if rimSpan >= 80.0 {
            effectiveMinGrad = minGradientStrength
        } else {
            effectiveMinGrad = min(max(rimSpan * 0.14, lowLightMinGradient), minGradientStrength)
        }

        var posSum = 0.0
        var negSum = 0.0
        var sectorPosCount = [Int](repeating: 0, count: sectorCount)
        var sectorNegCount = [Int](repeating: 0, count: sectorCount)
        var sectorPosSum = [Double](repeating: 0, count: sectorCount)
        var sectorNegSum = [Double](repeating: 0, count: sectorCount)

        for i in 0..<rayCount {
            let px = seedCenter.x + ox[i]
            let py = seedCenter.y + oy[i]
            guard let peak = findBestGradientPeak(
                frame: frame, baseX: px, baseY: py,
                nx: nx[i], ny: ny[i], searchBand: band,
                requiredPolarity: 0.0, minGrad: effectiveMinGrad
            ) else { continue }
            let signedGrad = peak.signedGradient
            let sector = (i * sectorCount) / rayCount
            if signedGrad > 0 {
                posSum += abs(signedGrad)
                sectorPosCount[sector] += 1
                sectorPosSum[sector] += abs(signedGrad)
            } else {
                negSum += abs(signedGrad)
                sectorNegCount[sector] += 1
                sectorNegSum[sector] += abs(signedGrad)
            }
        }

        let globalPolarity = posSum >= negSum ? 1.0 : -1.0
        var learnedSectorPolarities = [Double](repeating: globalPolarity, count: sectorCount)
        var hasMixedPolarity = false
        var coherentCount = 0
        var coherentGradSum = 0.0
        var coherentSectors = 0

        for sector in 0..<sectorCount {
            let pCount = sectorPosCount[sector]
            let nCount = sectorNegCount[sector]
            let pSum = sectorPosSum[sector]
            let nSum = sectorNegSum[sector]
            let polarity: Double
            if pCount >= 2 && pSum >= nSum * 1.5 {
                polarity = 1.0
            } else if nCount >= 2 && nSum >= pSum * 1.5 {
                polarity = -1.0
            } else {
                polarity = globalPolarity
            }
            learnedSectorPolarities[sector] = polarity
            if polarity != globalPolarity { hasMixedPolarity = true }
            let matchedCount = polarity > 0 ? pCount : nCount
            let matchedSum = polarity > 0 ? pSum : nSum
            if matchedCount > 0 {
                coherentCount += matchedCount
                coherentGradSum += matchedSum
                coherentSectors += 1
            }
        }

        let coherentMeanGrad = coherentCount > 0 ? coherentGradSum / Double(coherentCount) : 0.0
        let support = Double(coherentCount) / Double(rayCount)
        guard support >= minSeedSupport,
              coherentSectors >= minSeedSectors,
              coherentMeanGrad >= effectiveMinGrad else { return nil }

        let candidateSignature = EllipticalRimSignature(
            semiMajorPx: a, semiMinorPx: b, angleRadians: target.angleRadians,
            expectedPolarity: globalPolarity,
            baselineGradient: coherentMeanGrad,
            minGradientThreshold: effectiveMinGrad,
            sectorPolarities: hasMixedPolarity ? learnedSectorPolarities : nil,
            offsetsX: ox, offsetsY: oy, normalsX: nx, normalsY: ny
        )
        guard let verify = refineCenter(
            frame: frame, predictedCenter: seedCenter,
            signature: candidateSignature,
            maxCorrectionPx: max(4.5, b * 0.16),
            requireWellConditioned: false
        ) else { return nil }
        guard verify.correctionPx <= max(4.0, b * 0.14) else { return nil }
        return candidateSignature
    }

    /// Refines `predictedCenter` against the elliptical rim with fixed axes
    /// and angle. Returns nil when the rim is occluded beyond minimum support,
    /// weak, or geometrically incoherent.
    public static func refineCenter(
        frame: GrayscaleFrame,
        predictedCenter: TrackingPoint,
        signature: EllipticalRimSignature,
        maxCorrectionPx: Double? = nil,
        searchBandOverride: Double? = nil,
        minSupportOverride: Double = 0.28,
        minSectorsOverride: Int = 4,
        requireWellConditioned: Bool = false
    ) -> EllipticalReanchorEstimate? {
        let a = signature.semiMajorPx
        let b = signature.semiMinorPx
        let correctionLimit = maxCorrectionPx ?? max(6.5, a * 0.26)
        let searchBand = searchBandOverride ?? max(4.0, min(15.0, a * 0.24))
        let minGrad = max(signature.minGradientThreshold, signature.baselineGradient * 0.14)

        var rayIndices: [Int] = []
        var normalXs: [Double] = []
        var normalYs: [Double] = []
        var normalOffsets: [Double] = []
        var rayWeights: [Double] = []
        var validCount = 0
        rayIndices.reserveCapacity(rayCount)
        normalXs.reserveCapacity(rayCount)
        normalYs.reserveCapacity(rayCount)
        normalOffsets.reserveCapacity(rayCount)
        rayWeights.reserveCapacity(rayCount)

        for i in 0..<rayCount {
            let px = predictedCenter.x + signature.offsetsX[i]
            let py = predictedCenter.y + signature.offsetsY[i]
            let nx = signature.normalsX[i]
            let ny = signature.normalsY[i]
            let sector = (i * sectorCount) / rayCount
            let requiredPolarity = signature.sectorPolarities?[sector] ?? signature.expectedPolarity
            guard let peak = findBestGradientPeak(
                frame: frame, baseX: px, baseY: py,
                nx: nx, ny: ny, searchBand: searchBand,
                requiredPolarity: requiredPolarity, minGrad: minGrad
            ) else { continue }
            let mag = abs(peak.signedGradient)
            if mag < minGrad { continue }
            rayIndices.append(i)
            normalXs.append(nx)
            normalYs.append(ny)
            normalOffsets.append(peak.offsetPx)
            rayWeights.append(min(max(mag / max(signature.baselineGradient, 1e-9), 0.25), 2.0))
            validCount += 1
        }

        let minimumValid = max(Int(Double(rayCount) * minSupportOverride), 6)
        guard validCount >= minimumValid else { return nil }

        // 3-pass Huber/Tukey IRLS with tiny ridge regularization so unilateral
        // occlusions never blow up the occluded axis.
        var dx = 0.0
        var dy = 0.0
        let inlierTol = max(1.75, b * 0.055)
        var workingWeights = rayWeights
        let ridge = 1e-3

        for pass in 0..<3 {
            var sxx = ridge, sxy = 0.0, syy = ridge
            var bx = 0.0, by = 0.0
            for k in 0..<validCount {
                let w = workingWeights[k]
                if w <= 0.0 { continue }
                let nx = normalXs[k]
                let ny = normalYs[k]
                let o = normalOffsets[k]
                sxx += w * nx * nx
                sxy += w * nx * ny
                syy += w * ny * ny
                bx += w * nx * o
                by += w * ny * o
            }
            let det = sxx * syy - sxy * sxy
            guard det >= 1e-6 else { return nil }
            dx = (syy * bx - sxy * by) / det
            dy = (-sxy * bx + sxx * by) / det
            guard dx.isFinite, dy.isFinite else { return nil }

            if pass < 2 {
                for k in 0..<validCount {
                    let residual = abs(dx * normalXs[k] + dy * normalYs[k] - normalOffsets[k])
                    if residual <= inlierTol {
                        workingWeights[k] = rayWeights[k]
                    } else if residual <= inlierTol * 2.0 {
                        workingWeights[k] = rayWeights[k] * (inlierTol / residual) * 0.5
                    } else {
                        workingWeights[k] = 0.0
                    }
                }
            }
        }

        let correction = hypot(dx, dy)
        guard correction <= correctionLimit else { return nil }

        var inlierResiduals: [Double] = []
        inlierResiduals.reserveCapacity(validCount)
        var sectorMask = 0
        var infoXX = 0.0, infoXY = 0.0, infoYY = 0.0
        var rhsX = 0.0, rhsY = 0.0
        for k in 0..<validCount {
            let nx = normalXs[k]
            let ny = normalYs[k]
            let o = normalOffsets[k]
            let residual = abs(dx * nx + dy * ny - o)
            if residual <= inlierTol {
                inlierResiduals.append(residual)
                sectorMask |= 1 << ((rayIndices[k] * sectorCount) / rayCount)
                let w = rayWeights[k]
                infoXX += w * nx * nx
                infoXY += w * nx * ny
                infoYY += w * ny * ny
                rhsX += w * nx * o
                rhsY += w * ny * o
            }
        }
        let inlierCount = inlierResiduals.count
        let supportFraction = Double(inlierCount) / Double(rayCount)
        let coveredSectors = sectorMask.nonzeroBitCount
        guard supportFraction >= minSupportOverride,
              coveredSectors >= minSectorsOverride else { return nil }

        inlierResiduals.sort()
        let medianResidual = inlierResiduals[inlierCount / 2]
        guard medianResidual <= max(1.6, b * 0.05) else { return nil }

        let traceHalf = 0.5 * (infoXX + infoYY)
        let disc = hypot(0.5 * (infoXX - infoYY), infoXY)
        let lamMax = max(traceHalf + disc, 1e-9)
        let lamMin = max(traceHalf - disc, 0.0)
        let conditioningRatio = lamMin / lamMax
        if requireWellConditioned && conditioningRatio < 0.10 { return nil }

        let refinedX = min(max(predictedCenter.x + dx, 0.0), Double(max(frame.width - 1, 0)))
        let refinedY = min(max(predictedCenter.y + dy, 0.0), Double(max(frame.height - 1, 0)))
        return EllipticalReanchorEstimate(
            center: TrackingPoint(x: refinedX, y: refinedY),
            correctionPx: correction,
            supportFraction: supportFraction,
            coveredSectors: coveredSectors,
            medianResidualPx: medianResidual,
            infoXX: infoXX,
            infoXY: infoXY,
            infoYY: infoYY,
            rhsX: rhsX,
            rhsY: rhsY,
            conditioningRatio: conditioningRatio
        )
    }

    private struct PeakResult {
        let offsetPx: Double
        let signedGradient: Double
    }

    private static func findBestGradientPeak(
        frame: GrayscaleFrame,
        baseX: Double, baseY: Double,
        nx: Double, ny: Double,
        searchBand: Double,
        requiredPolarity: Double, minGrad: Double
    ) -> PeakResult? {
        let steps = max(Int((2.0 * searchBand).rounded()), 2)
        let stepSize = (2.0 * searchBand) / Double(steps)
        let w = frame.width
        let h = frame.height
        let sStride = frame.stride
        let pixels = frame.luma
        let minGradSq = minGrad * minGrad
        let invBand = 1.0 / max(searchBand, 1e-6)
        let maxX = Double(w) - 2.001
        let maxY = Double(h) - 2.001

        var grads = [Double](repeating: 0, count: steps + 1)
        var offsets = [Double](repeating: 0, count: steps + 1)
        var bestIdx = -1
        var bestScore = 0.0
        var bestSigned = 0.0
        var bestOff = 0.0

        for s in 0...steps {
            let off = -searchBand + Double(s) * stepSize
            offsets[s] = off
            let sx = baseX + nx * off
            let sy = baseY + ny * off
            if sx < 1.0 || sy < 1.0 || sx > maxX || sy > maxY { continue }
            let x0 = Int(sx)
            let y0 = Int(sy)
            let fx = sx - Double(x0)
            let fy = sy - Double(y0)
            let omx = 1.0 - fx
            let omy = 1.0 - fy
            let base = y0 * sStride + x0
            let above = base - sStride
            let below = base + sStride
            let below2 = below + sStride

            let l00 = Double(pixels[base - 1]), c00 = Double(pixels[base])
            let r00 = Double(pixels[base + 1]), r20 = Double(pixels[base + 2])
            let l01 = Double(pixels[below - 1]), c01 = Double(pixels[below])
            let r01 = Double(pixels[below + 1]), r21 = Double(pixels[below + 2])
            let left = (l00 * omx + c00 * fx) * omy + (l01 * omx + c01 * fx) * fy
            let right = (r00 * omx + r20 * fx) * omy + (r01 * omx + r21 * fx) * fy
            let gx = right - left

            let u00 = Double(pixels[above]), u10 = Double(pixels[above + 1])
            let d01 = Double(pixels[below2]), d11 = Double(pixels[below2 + 1])
            let up = (u00 * omx + u10 * fx) * omy + (c00 * omx + r00 * fx) * fy
            let down = (c01 * omx + r01 * fx) * omy + (d01 * omx + d11 * fx) * fy
            let gy = down - up

            let magSq = gx * gx + gy * gy
            if magSq < minGradSq { continue }
            let mag = magSq.squareRoot()
            let g = gx * nx + gy * ny
            let absG = abs(g)
            let alignment = absG / mag
            if alignment < minNormalAlignment { continue }
            grads[s] = g
            if requiredPolarity != 0.0 && g * requiredPolarity <= 0.0 { continue }
            let normDist = off * invBand
            let score = absG * alignment * (1.0 - 0.15 * normDist * normDist)
            if score > bestScore {
                bestScore = score
                bestSigned = g
                bestOff = off
                bestIdx = s
            }
        }
        guard bestIdx >= 0, abs(bestSigned) >= minGrad else { return nil }

        var refined = bestOff
        if bestIdx > 0 && bestIdx < steps {
            let g0 = abs(grads[bestIdx - 1])
            let g1 = abs(grads[bestIdx])
            let g2 = abs(grads[bestIdx + 1])
            let denom = g0 - 2.0 * g1 + g2
            if denom < -1e-6 {
                let shift = min(max(0.5 * (g0 - g2) / denom, -0.5), 0.5) * stepSize
                refined = offsets[bestIdx] + shift
            }
        }
        return PeakResult(offsetPx: refined, signedGradient: bestSigned)
    }

    /// Primitive bilinear sample returning nil when out of bounds.
    private static func sampleBilinear(frame: GrayscaleFrame, x: Double, y: Double) -> Double? {
        guard x >= 0.0, y >= 0.0,
              x <= Double(frame.width) - 1.001, y <= Double(frame.height) - 1.001 else {
            return nil
        }
        let x0 = Int(x)
        let y0 = Int(y)
        let fx = x - Double(x0)
        let fy = y - Double(y0)
        let omx = 1.0 - fx
        let omy = 1.0 - fy
        let stride = frame.stride
        let base = y0 * stride + x0
        let p00 = Double(frame.luma[base])
        let p10 = Double(frame.luma[base + 1])
        let p01 = Double(frame.luma[base + stride])
        let p11 = Double(frame.luma[base + stride + 1])
        return (p00 * omx + p10 * fx) * omy + (p01 * omx + p11 * fx) * fy
    }
}

/// Circular compatibility facade over `EllipticalPlateReanchor`.
public enum CircularPlateReanchor {
    public static func learnSignature(
        frame: GrayscaleFrame,
        seedCenter: TrackingPoint,
        radiusPx: Double
    ) -> CircularRimSignature? {
        guard radiusPx.isFinite, radiusPx >= 12.0 else { return nil }
        guard let sig = EllipticalPlateReanchor.learnSignature(
            frame: frame, seedCenter: seedCenter,
            target: PlateEllipseTarget(semiMajorPx: radiusPx, semiMinorPx: radiusPx, angleRadians: 0)
        ) else { return nil }
        return CircularRimSignature(
            radiusPx: sig.semiMajorPx,
            expectedPolarity: sig.expectedPolarity,
            baselineGradient: sig.baselineGradient
        )
    }

    public static func refineCenter(
        frame: GrayscaleFrame,
        predictedCenter: TrackingPoint,
        signature: CircularRimSignature,
        maxCorrectionPx: Double? = nil
    ) -> CircularReanchorEstimate? {
        let target = PlateEllipseTarget.circular(diameterPx: signature.radiusPx * 2.0)
        let sig = EllipticalPlateReanchor.makeSignature(
            target: target,
            expectedPolarity: signature.expectedPolarity,
            baselineGradient: signature.baselineGradient
        )
        guard let est = EllipticalPlateReanchor.refineCenter(
            frame: frame, predictedCenter: predictedCenter,
            signature: sig,
            maxCorrectionPx: maxCorrectionPx ?? max(6.0, signature.radiusPx * 0.24),
            minSupportOverride: 0.38,
            minSectorsOverride: 5,
            requireWellConditioned: true
        ) else { return nil }
        return CircularReanchorEstimate(
            center: est.center,
            correctionPx: est.correctionPx,
            supportFraction: est.supportFraction,
            coveredSectors: est.coveredSectors,
            medianResidualPx: est.medianResidualPx
        )
    }
}
