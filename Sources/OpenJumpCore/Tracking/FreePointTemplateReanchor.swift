import Foundation

/// ZNCC free-point template re-anchor (Slice 9A), ported from Kotlin
/// `FreePointTemplateReanchor.kt`: zero-mean normalized cross-correlation
/// against the immutable seed template, coarse-to-fine search, anisotropic
/// sharpness axis weights, parabolic sub-pixel refinement, score-gated
/// fusion with the KLT prediction. Inactive (nil) on flat patches.
public struct FreePointTemplate: Sendable {
    public struct Match: Equatable, Sendable {
        public let refinedCenter: TrackingPoint
        public let score: Double
        public let weightX: Double
        public let weightY: Double

        /// Kotlin `fuseWithPrediction` exactly.
        public func fuseWithPrediction(
            predictedCenter: TrackingPoint,
            baseBlend: Double,
            maxStepPx: Double,
            frameWidth: Int,
            frameHeight: Int
        ) -> TrackingPoint {
            let scoreGain = min(max((score - 0.74) / 0.22, 0.0), 1.0) * baseBlend
            let stepX = min(max((refinedCenter.x - predictedCenter.x) * scoreGain * weightX, -maxStepPx), maxStepPx)
            let stepY = min(max((refinedCenter.y - predictedCenter.y) * scoreGain * weightY, -maxStepPx), maxStepPx)
            return TrackingPoint(
                x: min(max(predictedCenter.x + stepX, 0.0), Double(max(frameWidth - 1, 0))),
                y: min(max(predictedCenter.y + stepY, 0.0), Double(max(frameHeight - 1, 0)))
            )
        }
    }

    public let halfSize: Int
    public let step: Int
    public let gridSide: Int
    public let initialStdDev: Double
    private let anchorZeroMean: [Double]
    private let anchorNorm: Double

    private static let minTemplateStdDev = 8.0
    private static let minPatchStdDev = 6.0
    private static let minAxisSharpness = 0.015
    private static let fullAxisSharpness = 0.080

    private init(halfSize: Int, step: Int, gridSide: Int,
                 anchorZeroMean: [Double], anchorNorm: Double, initialStdDev: Double) {
        self.halfSize = halfSize; self.step = step; self.gridSide = gridSide
        self.anchorZeroMean = anchorZeroMean; self.anchorNorm = anchorNorm
        self.initialStdDev = initialStdDev
    }

    public static func capture(
        frame: GrayscaleFrame, seed: TrackingPoint,
        halfSize: Int = 14, step: Int = 2
    ) -> FreePointTemplate? {
        let cx = Int(seed.x.rounded())
        let cy = Int(seed.y.rounded())
        guard cx - halfSize >= 2, cx + halfSize < frame.width - 2,
              cy - halfSize >= 2, cy + halfSize < frame.height - 2,
              halfSize > 0, step > 0 else { return nil }
        let gridSide = (2 * halfSize) / step + 1
        let n = gridSide * gridSide
        var values = [Double](repeating: 0, count: n)
        var sum = 0.0
        var idx = 0
        var dy = -halfSize
        while dy <= halfSize {
            let row = (cy + dy) * frame.stride + cx
            var dx = -halfSize
            while dx <= halfSize {
                let v = Double(frame.luma[row + dx])
                values[idx] = v
                sum += v
                idx += 1
                dx += step
            }
            dy += step
        }
        let mean = sum / Double(n)
        var normSq = 0.0
        for i in 0..<n {
            let zm = values[i] - mean
            values[i] = zm
            normSq += zm * zm
        }
        let norm = normSq.squareRoot()
        let stdDev = norm / Double(n).squareRoot()
        guard stdDev.isFinite, stdDev >= minTemplateStdDev else { return nil }
        return FreePointTemplate(
            halfSize: halfSize, step: step, gridSide: gridSide,
            anchorZeroMean: values, anchorNorm: norm, initialStdDev: stdDev
        )
    }

    public func refineCenter(
        frame: GrayscaleFrame, predictedCenter: TrackingPoint,
        searchRadiusPx: Int = 8, minScore: Double = 0.82
    ) -> Match? {
        let baseX = Int(predictedCenter.x.rounded())
        let baseY = Int(predictedCenter.y.rounded())
        guard baseX - halfSize >= 1, baseX + halfSize < frame.width - 1,
              baseY - halfSize >= 1, baseY + halfSize < frame.height - 1 else { return nil }
        return search(
            frame: frame, baseX: baseX, baseY: baseY,
            searchRadiusPx: searchRadiusPx, minScore: minScore
        )
    }

    /// Searches multiple candidate anchor positions (deduplicating anchors
    /// closer than 4 px) and returns the highest-scoring match meeting both
    /// `minScore` and `minAxisSharpnessWeight`.
    public func reacquire(
        frame: GrayscaleFrame,
        around anchors: [TrackingPoint],
        searchRadiusPx: Int = 28,
        minScore: Double = 0.80,
        minAxisSharpnessWeight: Double = 0.35
    ) -> Match? {
        var searched: [TrackingPoint] = []
        var best: Match?
        for anchor in anchors {
            guard anchor.x.isFinite, anchor.y.isFinite else { continue }
            let duplicate = searched.contains { prev in
                hypot(prev.x - anchor.x, prev.y - anchor.y) < 4.0
            }
            if duplicate { continue }
            searched.append(anchor)
            guard let match = refineCenter(
                frame: frame,
                predictedCenter: anchor,
                searchRadiusPx: searchRadiusPx,
                minScore: minScore
            ) else { continue }
            guard max(match.weightX, match.weightY) >= minAxisSharpnessWeight else { continue }
            if best == nil || match.score > best!.score {
                best = match
            }
        }
        return best
    }

    private func search(
        frame: GrayscaleFrame, baseX: Int, baseY: Int,
        searchRadiusPx: Int, minScore: Double
    ) -> Match? {
        let minCx = halfSize + 2
        let maxCx = frame.width - 1 - halfSize - 2
        let minCy = halfSize + 2
        let maxCy = frame.height - 1 - halfSize - 2
        guard minCx <= maxCx, minCy <= maxCy else { return nil }

        func clamped(_ v: Int, _ lo: Int, _ hi: Int) -> Int { min(max(v, lo), hi) }

        let stride = frame.stride
        let n = anchorZeroMean.count
        return frame.luma.withUnsafeBufferPointer { lumaBuf in
            anchorZeroMean.withUnsafeBufferPointer { anchorBuf in
                guard let lumaPtr = lumaBuf.baseAddress,
                      let anchorPtr = anchorBuf.baseAddress else { return nil }

                var bestX = clamped(baseX, minCx, maxCx)
                var bestY = clamped(baseY, minCy, maxCy)
                var bestScore = scoreAt(lumaPtr: lumaPtr, stride: stride, anchorPtr: anchorPtr, n: n, cx: bestX, cy: bestY)

                let yStart = clamped(baseY - searchRadiusPx, minCy, maxCy)
                let yEnd = clamped(baseY + searchRadiusPx, minCy, maxCy)
                let xStart = clamped(baseX - searchRadiusPx, minCx, maxCx)
                let xEnd = clamped(baseX + searchRadiusPx, minCx, maxCx)

                if searchRadiusPx > 12 {
                    // Stage 1 (wide radius): coarse-to-fine multi-peak search.
                    // Retaining up to 3 spatially separated peaks prevents a
                    // repetitive gym texture/edge from trapping the search in a
                    // local maximum.
                    let coarseStep = searchRadiusPx >= 24 ? 4 : 3
                    var peaks: [(x: Int, y: Int, score: Double)] = [(bestX, bestY, bestScore)]

                    func recordPeak(x: Int, y: Int, score: Double) {
                        if let existingIdx = peaks.firstIndex(where: { hypot(Double($0.x - x), Double($0.y - y)) < 6.0 }) {
                            if score > peaks[existingIdx].score {
                                peaks[existingIdx] = (x, y, score)
                                peaks.sort { $0.score > $1.score }
                            }
                            return
                        }
                        if peaks.count < 3 {
                            peaks.append((x, y, score))
                            peaks.sort { $0.score > $1.score }
                        } else if score > peaks[2].score {
                            peaks[2] = (x, y, score)
                            peaks.sort { $0.score > $1.score }
                        }
                    }

                    var cy = yStart
                    while cy <= yEnd {
                        var cx = xStart
                        while cx <= xEnd {
                            let s = scoreAt(lumaPtr: lumaPtr, stride: stride, anchorPtr: anchorPtr, n: n, cx: cx, cy: cy)
                            recordPeak(x: cx, y: cy, score: s)
                            cx += coarseStep
                        }
                        cy += coarseStep
                    }

                    for peak in peaks {
                        var my = clamped(peak.y - coarseStep, minCy, maxCy)
                        let myEnd = clamped(peak.y + coarseStep, minCy, maxCy)
                        while my <= myEnd {
                            var mx = clamped(peak.x - coarseStep, minCx, maxCx)
                            let mxEnd = clamped(peak.x + coarseStep, minCx, maxCx)
                            while mx <= mxEnd {
                                let s = scoreAt(lumaPtr: lumaPtr, stride: stride, anchorPtr: anchorPtr, n: n, cx: mx, cy: my)
                                if s > bestScore { bestScore = s; bestX = mx; bestY = my }
                                mx += 2
                            }
                            my += 2
                        }
                    }
                } else {
                    // Stage 1 (narrow radius): fast 2-px grid.
                    var cy = yStart
                    while cy <= yEnd {
                        var cx = xStart
                        while cx <= xEnd {
                            let s = scoreAt(lumaPtr: lumaPtr, stride: stride, anchorPtr: anchorPtr, n: n, cx: cx, cy: cy)
                            if s > bestScore { bestScore = s; bestX = cx; bestY = cy }
                            cx += 2
                        }
                        cy += 2
                    }
                }

                // Stage 2: fine 1-px refinement.
                for fy in clamped(bestY - 2, minCy, maxCy)...clamped(bestY + 2, minCy, maxCy) {
                    for fx in clamped(bestX - 2, minCx, maxCx)...clamped(bestX + 2, minCx, maxCx) {
                        let s = scoreAt(lumaPtr: lumaPtr, stride: stride, anchorPtr: anchorPtr, n: n, cx: fx, cy: fy)
                        if s > bestScore { bestScore = s; bestX = fx; bestY = fy }
                    }
                }

                guard bestScore.isFinite, bestScore >= minScore else { return nil }

                // Stage 3: anisotropic sharpness + parabolic sub-pixel.
                let zL = scoreAt(lumaPtr: lumaPtr, stride: stride, anchorPtr: anchorPtr, n: n, cx: bestX - 1, cy: bestY)
                let zR = scoreAt(lumaPtr: lumaPtr, stride: stride, anchorPtr: anchorPtr, n: n, cx: bestX + 1, cy: bestY)
                let zL2 = scoreAt(lumaPtr: lumaPtr, stride: stride, anchorPtr: anchorPtr, n: n, cx: bestX - 2, cy: bestY)
                let zR2 = scoreAt(lumaPtr: lumaPtr, stride: stride, anchorPtr: anchorPtr, n: n, cx: bestX + 2, cy: bestY)
                let zU = scoreAt(lumaPtr: lumaPtr, stride: stride, anchorPtr: anchorPtr, n: n, cx: bestX, cy: bestY - 1)
                let zD = scoreAt(lumaPtr: lumaPtr, stride: stride, anchorPtr: anchorPtr, n: n, cx: bestX, cy: bestY + 1)
                let zU2 = scoreAt(lumaPtr: lumaPtr, stride: stride, anchorPtr: anchorPtr, n: n, cx: bestX, cy: bestY - 2)
                let zD2 = scoreAt(lumaPtr: lumaPtr, stride: stride, anchorPtr: anchorPtr, n: n, cx: bestX, cy: bestY + 2)

                let curvX1 = max(bestScore - 0.5 * (zL + zR), 0.0)
                let curvX2 = max(bestScore - 0.5 * (zL2 + zR2), 0.0)
                let sharpX = max(curvX1 * 3.5, curvX2)
                let curvY1 = max(bestScore - 0.5 * (zU + zD), 0.0)
                let curvY2 = max(bestScore - 0.5 * (zU2 + zD2), 0.0)
                let sharpY = max(curvY1 * 3.5, curvY2)

                let weightX = min(max((sharpX - Self.minAxisSharpness) / Self.fullAxisSharpness, 0.0), 1.0)
                let weightY = min(max((sharpY - Self.minAxisSharpness) / Self.fullAxisSharpness, 0.0), 1.0)
                guard max(weightX, weightY) >= 0.20 else { return nil }

                let subX = parabolicOffset(left: zL, center: bestScore, right: zR)
                let subY = parabolicOffset(left: zU, center: bestScore, right: zD)
                return Match(
                    refinedCenter: TrackingPoint(x: Double(bestX) + subX, y: Double(bestY) + subY),
                    score: bestScore, weightX: weightX, weightY: weightY
                )
            }
        }
    }

    @inline(__always)
    private func scoreAt(
        lumaPtr: UnsafePointer<UInt8>, stride: Int,
        anchorPtr: UnsafePointer<Double>, n: Int,
        cx: Int, cy: Int
    ) -> Double {
        var sum = 0.0
        var sumSq = 0.0
        var dot = 0.0
        var idx = 0
        var dy = -halfSize
        while dy <= halfSize {
            let row = lumaPtr + (cy + dy) * stride + cx
            var dx = -halfSize
            while dx <= halfSize {
                let p = Double(row[dx])
                sum += p
                sumSq += p * p
                dot += anchorPtr[idx] * p
                idx += 1
                dx += step
            }
            dy += step
        }
        let invN = 1.0 / Double(n)
        let variance = max(sumSq - sum * sum * invN, 0.0)
        if variance * invN < Self.minPatchStdDev * Self.minPatchStdDev { return -1.0 }
        let denom = anchorNorm * variance.squareRoot()
        if denom <= 1e-6 { return -1.0 }
        return min(max(dot / denom, -1.0), 1.0)
    }

    private func parabolicOffset(left: Double, center: Double, right: Double) -> Double {
        if center < left || center < right { return 0.0 }
        let denom = left - 2.0 * center + right
        if abs(denom) < 1e-6 { return 0.0 }
        return min(max(0.5 * (left - right) / denom, -0.5), 0.5)
    }
}
