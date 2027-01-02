import Foundation

struct PlateRoi: Equatable, Sendable {
    let left: Int
    let top: Int
    let width: Int
    let height: Int
}

struct RoiGradients: Sendable {
    let gradientX: [Int32]
    let gradientY: [Int32]
    let magnitude: [Int32]
    let edgeThreshold: Int32
    let lumaRange: Int
    let rimMinGrad: Double

    static func compute(frame: GrayscaleFrame, roi: PlateRoi) -> RoiGradients {
        let size = roi.width * roi.height
        var gxOut = [Int32](repeating: 0, count: size)
        var gyOut = [Int32](repeating: 0, count: size)
        var magOut = [Int32](repeating: 0, count: size)
        var hist = [Int](repeating: 0, count: 1445)
        var lumaHist = [Int](repeating: 0, count: 256)
        let p = frame.luma
        let stride = frame.stride
        let roiW = roi.width

        if roi.width >= 3 && roi.height >= 3 {
            for ly in 1..<(roi.height - 1) {
                let y = roi.top + ly
                let rowAbove = (y - 1) * stride
                let rowMid = y * stride
                let rowBelow = (y + 1) * stride
                let roiRow = ly * roiW
                for lx in 1..<(roiW - 1) {
                    let x = roi.left + lx
                    let tl = Int32(p[rowAbove + x - 1])
                    let tc = Int32(p[rowAbove + x])
                    let tr = Int32(p[rowAbove + x + 1])
                    let ml = Int32(p[rowMid + x - 1])
                    let mc = Int(p[rowMid + x])
                    let mr = Int32(p[rowMid + x + 1])
                    let bl = Int32(p[rowBelow + x - 1])
                    let bc = Int32(p[rowBelow + x])
                    let br = Int32(p[rowBelow + x + 1])
                    lumaHist[mc] += 1
                    let gx = -tl + tr - (ml << 1) + (mr << 1) - bl + br
                    let gy = -tl - (tc << 1) - tr + bl + (bc << 1) + br
                    let idx = roiRow + lx
                    let val = min(Int32(Double(gx * gx + gy * gy).squareRoot().rounded()), 1444)
                    gxOut[idx] = gx
                    gyOut[idx] = gy
                    magOut[idx] = val
                    hist[Int(val)] += 1
                }
            }
        }

        let lumaP2 = histogramQuantile(lumaHist, quantile: 0.02)
        let lumaP98 = histogramQuantile(lumaHist, quantile: 0.98)
        let lumaRange = max(lumaP98 - lumaP2, 0)
        let minSobelFloor = lumaRange >= 90 ? 38 : min(max(Int((Double(lumaRange) * 0.42).rounded()), 16), 38)
        let edgeThreshold = Int32(max(histogramQuantile(hist, quantile: 0.86), minSobelFloor))
        let rimMinGrad = lumaRange >= 90 ? 12.0 : min(max(Double(lumaRange) * 0.13, 5.5), 12.0)
        return RoiGradients(
            gradientX: gxOut, gradientY: gyOut, magnitude: magOut,
            edgeThreshold: edgeThreshold, lumaRange: lumaRange, rimMinGrad: rimMinGrad
        )
    }

    static func histogramQuantile(_ histogram: [Int], quantile: Double) -> Int {
        let total = histogram.reduce(0, +)
        guard total > 0 else { return 0 }
        let target = Int(Double(total) * quantile)
        var acc = 0
        for (value, count) in histogram.enumerated() {
            acc += count
            if acc >= target { return value }
        }
        return histogram.count - 1
    }
}

/// Tile-blended local CLAHE (Contrast-Limited Adaptive Histogram Equalization)
/// ported 1:1 from Android v1.6 `LowLightContrastEnhancer`.
public enum LowLightContrastEnhancer {
    private static let histBins = 64
    private static let binShift = 2
    private static let clipFactor = 10.0

    static func shouldEnhance(frame: GrayscaleFrame, roi: PlateRoi) -> Bool {
        let total = roi.width * roi.height
        guard total >= 64 else { return false }
        var hist = [Int](repeating: 0, count: 256)
        let p = frame.luma
        let s = frame.stride
        for ly in 0..<roi.height {
            let row = (roi.top + ly) * s + roi.left
            for lx in 0..<roi.width {
                hist[Int(p[row + lx])] += 1
            }
        }
        let p2 = quantile(hist, total: total, q: 0.02)
        let p50 = quantile(hist, total: total, q: 0.50)
        let p95 = quantile(hist, total: total, q: 0.95)
        let p98 = quantile(hist, total: total, q: 0.98)
        let dynamicRange = p98 - p2
        if dynamicRange < 10 { return false }
        return p98 < 165 || dynamicRange < 110 || (p50 < 75 && (p95 - p2) < 95)
    }

    static func hasDarkShadowRegion(frame: GrayscaleFrame, roi: PlateRoi) -> Bool {
        let total = roi.width * roi.height
        guard total >= 64 else { return false }
        var hist = [Int](repeating: 0, count: 256)
        let p = frame.luma
        let s = frame.stride
        for ly in 0..<roi.height {
            let row = (roi.top + ly) * s + roi.left
            for lx in 0..<roi.width {
                hist[Int(p[row + lx])] += 1
            }
        }
        let p2 = quantile(hist, total: total, q: 0.02)
        let p25 = quantile(hist, total: total, q: 0.25)
        let p50 = quantile(hist, total: total, q: 0.50)
        let p98 = quantile(hist, total: total, q: 0.98)
        let dynamicRange = p98 - p2
        guard dynamicRange >= 10 else { return false }
        return p50 < 95 || p25 < 55
    }

    static func hasUsableContrast(frame: GrayscaleFrame, roi: PlateRoi) -> Bool {
        let total = roi.width * roi.height
        guard total >= 64 else { return false }
        var hist = [Int](repeating: 0, count: 256)
        let p = frame.luma
        let s = frame.stride
        for ly in 0..<roi.height {
            let row = (roi.top + ly) * s + roi.left
            for lx in 0..<roi.width {
                hist[Int(p[row + lx])] += 1
            }
        }
        let p2 = quantile(hist, total: total, q: 0.02)
        let p98 = quantile(hist, total: total, q: 0.98)
        return (p98 - p2) >= 10
    }

    public static func enhanceIfNeeded(_ frame: GrayscaleFrame) -> GrayscaleFrame {
        let roi = PlateRoi(left: 0, top: 0, width: frame.width, height: frame.height)
        guard shouldEnhance(frame: frame, roi: roi) else { return frame }
        return enhanceFrame(frame: frame, roi: roi)
    }

    static func enhanceFrame(frame: GrayscaleFrame, roi: PlateRoi) -> GrayscaleFrame {
        var out = frame.luma
        let left = min(max(roi.left, 0), frame.width - 1)
        let top = min(max(roi.top, 0), frame.height - 1)
        let width = min(max(roi.width, 1), frame.width - left)
        let height = min(max(roi.height, 1), frame.height - top)
        guard width >= 16, height >= 16 else { return frame }

        let tilesX = min(max(width / 64, 2), 4)
        let tilesY = min(max(height / 64, 2), 4)
        var luts = Array(repeating: Array(repeating: [Int](repeating: 0, count: 256), count: tilesX), count: tilesY)
        var tileCenterX = [Double](repeating: 0, count: tilesX)
        var tileCenterY = [Double](repeating: 0, count: tilesY)

        for ty in 0..<tilesY {
            let y0 = top + (ty * height) / tilesY
            let y1 = top + ((ty + 1) * height) / tilesY
            tileCenterY[ty] = 0.5 * Double(y0 + y1 - 1)
            for tx in 0..<tilesX {
                let x0 = left + (tx * width) / tilesX
                let x1 = left + ((tx + 1) * width) / tilesX
                tileCenterX[tx] = 0.5 * Double(x0 + x1 - 1)
                luts[ty][tx] = buildTileLut(frame: frame, x0: x0, y0: y0, x1: x1, y1: y1)
            }
        }

        var tx0Arr = [Int](repeating: 0, count: width)
        var tx1Arr = [Int](repeating: 0, count: width)
        var wxArr = [Double](repeating: 0, count: width)
        for i in 0..<width {
            let (tx0, tx1, wx) = tileWeights(Double(left + i), centers: tileCenterX)
            tx0Arr[i] = tx0
            tx1Arr[i] = tx1
            wxArr[i] = wx
        }

        let src = frame.luma
        let stride = frame.stride
        for y in top..<(top + height) {
            let (ty0, ty1, wy) = tileWeights(Double(y), centers: tileCenterY)
            let oneMinusWy = 1.0 - wy
            let topLuts = luts[ty0]
            let botLuts = luts[ty1]
            let row = y * stride
            for i in 0..<width {
                let tx0 = tx0Arr[i]
                let tx1 = tx1Arr[i]
                let wx = wxArr[i]
                let oneMinusWx = 1.0 - wx
                let px = row + left + i
                let v = Int(src[px])
                let topVal = Double(topLuts[tx0][v]) * oneMinusWx + Double(topLuts[tx1][v]) * wx
                let botVal = Double(botLuts[tx0][v]) * oneMinusWx + Double(botLuts[tx1][v]) * wx
                let mapped = Int((topVal * oneMinusWy + botVal * wy).rounded())
                out[px] = UInt8(min(max(mapped, 0), 255))
            }
        }
        return (try? GrayscaleFrame(width: frame.width, height: frame.height, luma: out, stride: stride)) ?? frame
    }

    private static func buildTileLut(frame: GrayscaleFrame, x0: Int, y0: Int, x1: Int, y1: Int) -> [Int] {
        var bins = [Int](repeating: 0, count: histBins)
        var minV = 255
        var maxV = 0
        var count = 0
        let p = frame.luma
        let s = frame.stride
        for y in y0..<y1 {
            let row = y * s
            for x in x0..<x1 {
                let v = Int(p[row + x])
                if v < minV { minV = v }
                if v > maxV { maxV = v }
                bins[v >> binShift] += 1
                count += 1
            }
        }
        let range = maxV - minV
        if count == 0 || range < 6 {
            return Array(0..<256)
        }

        let clipLimit = max(2, Int(((Double(count) / Double(histBins)) * clipFactor).rounded()))
        var excess = 0
        for b in 0..<histBins where bins[b] > clipLimit {
            excess += bins[b] - clipLimit
            bins[b] = clipLimit
        }
        let baseAdd = excess / histBins
        let rem = excess % histBins
        for b in 0..<histBins {
            bins[b] += baseAdd + (b < rem ? 1 : 0)
        }

        var cdf = [Double](repeating: 0, count: histBins + 1)
        var running = 0
        for b in 0..<histBins {
            running += bins[b]
            cdf[b + 1] = Double(running) / Double(count)
        }

        let blend = min(max((Double(range) - 6.0) / 6.0, 0.0), 1.0)
        let binWidth = 1 << binShift
        let mask = binWidth - 1
        return (0..<256).map { v in
            let b = min(max(v >> binShift, 0), histBins - 1)
            let frac = Double(v & mask) / Double(binWidth)
            let equalized = (cdf[b] + (cdf[b + 1] - cdf[b]) * frac) * 255.0
            let val = Int((Double(v) * (1.0 - blend) + equalized * blend).rounded())
            return min(max(val, 0), 255)
        }
    }

    private static func tileWeights(_ coord: Double, centers: [Double]) -> (Int, Int, Double) {
        let last = centers.count - 1
        if last <= 0 || coord <= centers[0] { return (0, 0, 0.0) }
        if coord >= centers[last] { return (last, last, 0.0) }
        for i in 0..<last where coord <= centers[i + 1] {
            let span = max(centers[i + 1] - centers[i], 1e-6)
            return (i, i + 1, min(max((coord - centers[i]) / span, 0.0), 1.0))
        }
        return (last, last, 0.0)
    }

    private static func quantile(_ hist: [Int], total: Int, q: Double) -> Int {
        let target = Int(Double(total) * q)
        var acc = 0
        for v in 0..<256 {
            acc += hist[v]
            if acc >= target { return v }
        }
        return 255
    }
}

/// Pure-Swift Canny edge detector with separable Gaussian smoothing, 4-direction NMS,
/// quantile hysteresis thresholding, and ordered 8-connected edge-chain tracing.
enum CannyEdgeDetector {
    private static let dirs8: [(Int, Int)] = [
        (1, 0), (1, 1), (0, 1), (-1, 1),
        (-1, 0), (-1, -1), (0, -1), (1, -1),
    ]

    static func detectSegments(
        frame: GrayscaleFrame,
        roi: PlateRoi,
        lowFraction: Double = 0.06,
        highFraction: Double = 0.18
    ) -> [[(Int, Int)]] {
        let w = roi.width
        let h = roi.height
        guard w >= 12, h >= 12 else { return [] }
        let count = w * h

        // Separable 5-tap Gaussian blur [1, 4, 6, 4, 1] / 16
        var tmp = [Float](repeating: 0, count: count)
        var blur = [Float](repeating: 0, count: count)
        let p = frame.luma
        let s = frame.stride
        for y in 0..<h {
            let srcRow = (roi.top + y) * s + roi.left
            let dstRow = y * w
            for x in 0..<w {
                let x0 = max(x - 2, 0), x1 = max(x - 1, 0), x3 = min(x + 1, w - 1), x4 = min(x + 2, w - 1)
                tmp[dstRow + x] = (
                    Float(p[srcRow + x0]) + 4 * Float(p[srcRow + x1]) + 6 * Float(p[srcRow + x])
                    + 4 * Float(p[srcRow + x3]) + Float(p[srcRow + x4])
                ) * (1.0 / 16.0)
            }
        }
        for y in 0..<h {
            let y0 = max(y - 2, 0) * w, y1 = max(y - 1, 0) * w, y2 = y * w
            let y3 = min(y + 1, h - 1) * w, y4 = min(y + 2, h - 1) * w
            for x in 0..<w {
                blur[y2 + x] = (
                    tmp[y0 + x] + 4 * tmp[y1 + x] + 6 * tmp[y2 + x] + 4 * tmp[y3 + x] + tmp[y4 + x]
                ) * (1.0 / 16.0)
            }
        }

        // Sobel gradients
        var gx = [Float](repeating: 0, count: count)
        var gy = [Float](repeating: 0, count: count)
        var mag = [Float](repeating: 0, count: count)
        var maxMag: Float = 0
        for y in 1..<(h - 1) {
            let r0 = (y - 1) * w, r1 = y * w, r2 = (y + 1) * w
            for x in 1..<(w - 1) {
                let idx = r1 + x
                let dx = -blur[r0 + x - 1] + blur[r0 + x + 1]
                    - 2 * blur[r1 + x - 1] + 2 * blur[r1 + x + 1]
                    - blur[r2 + x - 1] + blur[r2 + x + 1]
                let dy = -blur[r0 + x - 1] - 2 * blur[r0 + x] - blur[r0 + x + 1]
                    + blur[r2 + x - 1] + 2 * blur[r2 + x] + blur[r2 + x + 1]
                let m = (dx * dx + dy * dy).squareRoot()
                gx[idx] = dx
                gy[idx] = dy
                mag[idx] = m
                if m > maxMag { maxMag = m }
            }
        }
        guard maxMag > 6.0 else { return [] }

        // 4-direction non-maximum suppression
        var nms = [Float](repeating: 0, count: count)
        for y in 1..<(h - 1) {
            let r = y * w
            for x in 1..<(w - 1) {
                let idx = r + x
                let m = mag[idx]
                if m <= 0 { continue }
                let ax = abs(gx[idx])
                let ay = abs(gy[idx])
                let m1: Float
                let m2: Float
                if ax > ay * 2.4142 {
                    m1 = mag[idx - 1]; m2 = mag[idx + 1]
                } else if ay > ax * 2.4142 {
                    m1 = mag[idx - w]; m2 = mag[idx + w]
                } else if (gx[idx] > 0) == (gy[idx] > 0) {
                    m1 = mag[idx - w - 1]; m2 = mag[idx + w + 1]
                } else {
                    m1 = mag[idx - w + 1]; m2 = mag[idx + w - 1]
                }
                if m >= m1 && m >= m2 {
                    nms[idx] = m
                }
            }
        }

        // Glare-resistant hysteresis thresholding derived from non-zero NMS p92.
        var nmsHist = [Int](repeating: 0, count: 256)
        var nonZeroCount = 0
        for idx in 0..<count {
            let v = nms[idx]
            if v > 0 {
                let bin = min(max(Int(v * 0.25), 0), 255)
                nmsHist[bin] += 1
                nonZeroCount += 1
            }
        }
        guard nonZeroCount > 0 else { return [] }
        let p92Mag = Float(RoiGradients.histogramQuantile(nmsHist, quantile: 0.92)) * 4.0
        let refMag = min(maxMag, max(p92Mag * 2.2, 60.0))
        let highT = max(refMag * Float(highFraction), 14.0)
        let lowT = max(refMag * Float(lowFraction), 5.0)
        var state = [UInt8](repeating: 0, count: count) // 0=none, 1=weak, 2=strong
        var queue: [Int] = []
        queue.reserveCapacity(count / 8)
        for idx in 0..<count {
            let v = nms[idx]
            if v >= highT {
                state[idx] = 2
                queue.append(idx)
            } else if v >= lowT {
                state[idx] = 1
            }
        }
        var head = 0
        while head < queue.count {
            let idx = queue[head]
            head += 1
            let x = idx % w
            let y = idx / w
            for (dx, dy) in dirs8 {
                let nx = x + dx
                let ny = y + dy
                if nx >= 1 && nx < w - 1 && ny >= 1 && ny < h - 1 {
                    let nIdx = ny * w + nx
                    if state[nIdx] == 1 {
                        state[nIdx] = 2
                        queue.append(nIdx)
                    }
                }
            }
        }

        // Trace ordered 8-connected segments (endpoints first, then closed loops).
        var visited = [Bool](repeating: false, count: count)
        var segments: [[(Int, Int)]] = []

        func neighborCount(_ idx: Int) -> Int {
            let x = idx % w
            let y = idx / w
            var c = 0
            for (dx, dy) in dirs8 {
                let nx = x + dx, ny = y + dy
                if nx >= 0 && nx < w && ny >= 0 && ny < h {
                    let nIdx = ny * w + nx
                    if state[nIdx] == 2 && !visited[nIdx] { c += 1 }
                }
            }
            return c
        }

        func traceChain(from start: Int) -> [(Int, Int)] {
            var chain: [(Int, Int)] = []
            var cur = start
            var prevDx = 0
            var prevDy = 0
            while true {
                visited[cur] = true
                let x = cur % w
                let y = cur / w
                chain.append((x, y))
                var bestNext = -1
                var bestScore = -1000
                for (dx, dy) in dirs8 {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0 && nx < w && ny >= 0 && ny < h else { continue }
                    let nIdx = ny * w + nx
                    guard state[nIdx] == 2 && !visited[nIdx] else { continue }
                    let align = (prevDx == 0 && prevDy == 0) ? 0 : (dx * prevDx + dy * prevDy)
                    let cardinalBonus = (dx == 0 || dy == 0) ? 1 : 0
                    let score = align * 4 + cardinalBonus
                    if score > bestScore {
                        bestScore = score
                        bestNext = nIdx
                    }
                }
                if bestNext < 0 { break }
                prevDx = (bestNext % w) - x
                prevDy = (bestNext / w) - y
                cur = bestNext
            }
            return chain
        }

        // Pass 1: start from endpoints (degree == 1)
        for idx in queue where !visited[idx] && neighborCount(idx) == 1 {
            let chain = traceChain(from: idx)
            if chain.count >= 10 { segments.append(chain) }
        }
        // Pass 2: closed loops or remaining junctions
        for idx in queue where !visited[idx] {
            let chain = traceChain(from: idx)
            if chain.count >= 10 { segments.append(chain) }
        }
        return segments
    }
}

/// Binary external contour tracer (Moore-neighbor) returning ordered external boundary loops.
enum ExternalContourTracer {
    // Clockwise 8-neighborhood starting at West (-1, 0)
    private static let mooreX = [-1, -1, 0, 1, 1, 1, 0, -1]
    private static let mooreY = [0, -1, -1, -1, 0, 1, 1, 1]

    static func trace(
        frame: GrayscaleFrame,
        roi: PlateRoi,
        threshold: Int,
        belowThreshold: Bool,
        minimumPoints: Int
    ) -> [[(Int, Int)]] {
        let w = roi.width
        let h = roi.height
        guard w >= 4, h >= 4 else { return [] }
        var mask = [UInt8](repeating: 0, count: w * h)
        let p = frame.luma
        let s = frame.stride
        let thr = UInt8(min(max(threshold, 0), 255))
        if belowThreshold {
            for ly in 0..<h {
                let srcRow = (roi.top + ly) * s + roi.left
                let dstRow = ly * w
                for lx in 0..<w {
                    if p[srcRow + lx] <= thr { mask[dstRow + lx] = 1 }
                }
            }
        } else {
            for ly in 0..<h {
                let srcRow = (roi.top + ly) * s + roi.left
                let dstRow = ly * w
                for lx in 0..<w {
                    if p[srcRow + lx] >= thr { mask[dstRow + lx] = 1 }
                }
            }
        }

        // Labels: 0 = unvisited, 1 = visited foreground external contour
        var labels = [UInt8](repeating: 0, count: w * h)
        var contours: [[(Int, Int)]] = []
        let maxPoints = max(w * h, 4096)

        for y in 0..<h {
            let row = y * w
            var inside = false
            for x in 0..<w {
                let fg = mask[row + x] == 1
                if fg && !inside {
                    if labels[row + x] == 0 {
                        // Entered a foreground run from background on the left -> trace external contour
                        let contour = traceMoore(mask: mask, width: w, height: h, startX: x, startY: y, maxSteps: maxPoints)
                        for (cx, cy) in contour { labels[cy * w + cx] = 1 }
                        if contour.count >= minimumPoints && signedPolygonArea(contour) > 0 {
                            contours.append(contour)
                        }
                    }
                    inside = true
                } else if !fg {
                    inside = false
                }
            }
        }
        return contours
    }

    private static func traceMoore(
        mask: [UInt8], width w: Int, height h: Int,
        startX: Int, startY: Int, maxSteps: Int
    ) -> [(Int, Int)] {
        var points: [(Int, Int)] = [(startX, startY)]
        var cx = startX
        var cy = startY
        // Came from West (background) -> direction index 0
        var backDir = 0
        var firstNextX = -1
        var firstNextY = -1

        for step in 0..<maxSteps {
            var found = false
            var nextDir = 0
            var nx = cx
            var ny = cy
            for offset in 1...8 {
                let d = (backDir + offset) & 7
                let tx = cx + mooreX[d]
                let ty = cy + mooreY[d]
                if tx >= 0 && tx < w && ty >= 0 && ty < h && mask[ty * w + tx] == 1 {
                    nx = tx
                    ny = ty
                    nextDir = (d + 4) & 7
                    found = true
                    break
                }
            }
            if !found { break }
            if step == 0 {
                firstNextX = nx
                firstNextY = ny
            } else if cx == startX && cy == startY && nx == firstNextX && ny == firstNextY {
                points.removeLast()
                break
            }
            points.append((nx, ny))
            cx = nx
            cy = ny
            backDir = nextDir
        }
        return points
    }

    static func touchesBorder(_ points: [(Int, Int)], width: Int, height: Int) -> Bool {
        for (x, y) in points {
            if x <= 0 || y <= 0 || x >= width - 1 || y >= height - 1 { return true }
        }
        return false
    }

    static func signedPolygonArea(_ points: [(Int, Int)]) -> Double {
        guard points.count >= 3 else { return 0 }
        var sum = 0.0
        for i in 0..<points.count {
            let a = points[i]
            let b = points[(i + 1) % points.count]
            sum += Double(a.0) * Double(b.1) - Double(b.0) * Double(a.1)
        }
        return sum * 0.5
    }

    static func polygonArea(_ points: [(Int, Int)]) -> Double {
        abs(signedPolygonArea(points))
    }

    static func polygonPerimeter(_ points: [(Int, Int)]) -> Double {
        guard points.count >= 2 else { return 0 }
        var sum = 0.0
        for i in 0..<points.count {
            let a = points[i]
            let b = points[(i + 1) % points.count]
            sum += hypot(Double(b.0 - a.0), Double(b.1 - a.1))
        }
        return sum
    }
}
