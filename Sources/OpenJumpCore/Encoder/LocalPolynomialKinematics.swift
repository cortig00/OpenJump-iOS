import Foundation

/// Local cubic polynomial kinematics (Slice 9B), ported from Kotlin
/// `LocalPolynomialKinematics`: confidence-weighted (conf²) cubic fit over
/// the nearest `windowSize` same-block observations, scaled time, Gaussian
/// elimination with partial pivoting. Deterministic accumulation order.
public enum LocalPolynomialKinematics {
    public struct Observation: Equatable, Sendable {
        public let timeUs: Int64
        public let point: MetricPoint
        public let confidence: Double
        public let block: Int
        public init(timeUs: Int64, point: MetricPoint, confidence: Double, block: Int) {
            self.timeUs = timeUs; self.point = point; self.confidence = confidence; self.block = block
        }
    }

    public struct Estimate: Equatable, Sendable {
        public let point: MetricPoint
        public let velocityX: Double
        public let velocityY: Double
        public let residualM: Double
        public let accelerationX: Double
        public let accelerationY: Double

        public init(
            point: MetricPoint,
            velocityX: Double,
            velocityY: Double,
            residualM: Double,
            accelerationX: Double = 0.0,
            accelerationY: Double = 0.0
        ) {
            self.point = point
            self.velocityX = velocityX
            self.velocityY = velocityY
            self.residualM = residualM
            self.accelerationX = accelerationX
            self.accelerationY = accelerationY
        }
    }

    public static func windowForFps(effectiveFps: Double?) -> Int {
        guard let effectiveFps else { return 0 }
        if effectiveFps >= 180.0 { return 19 }
        if effectiveFps >= 90.0 { return 11 }
        if effectiveFps >= 45.0 { return 7 }
        return 5
    }

    public static func estimateAll(observations: [Observation], windowSize: Int) -> [Estimate?] {
        if windowSize < 5 || windowSize % 2 == 0 {
            return [Estimate?](repeating: nil, count: observations.count)
        }
        // Group indices by block, preserving ascending order.
        var indicesByBlock: [Int: [Int]] = [:]
        var positionInBlock = [Int](repeating: 0, count: observations.count)
        for (index, observation) in observations.enumerated() {
            var list = indicesByBlock[observation.block] ?? []
            positionInBlock[index] = list.count
            list.append(index)
            indicesByBlock[observation.block] = list
        }
        var out: [Estimate?] = []
        out.reserveCapacity(observations.count)
        for center in observations.indices {
            let sameBlock = indicesByBlock[observations[center].block] ?? []
            let position = positionInBlock[center]
            var left = position - 1
            var right = position + 1
            let count = min(windowSize, sameBlock.count)
            for _ in 0..<(count - 1) {
                if left >= 0 && (right == sameBlock.count
                    || center - sameBlock[left] <= sameBlock[right] - center) {
                    left -= 1
                } else {
                    right += 1
                }
            }
            out.append(estimate(
                observations: observations, center: center, sameBlock: sameBlock,
                fromInclusive: left + 1, toExclusive: right
            ))
        }
        return out
    }

    private static func estimate(
        observations: [Observation], center: Int, sameBlock: [Int],
        fromInclusive: Int, toExclusive: Int
    ) -> Estimate? {
        let count = toExclusive - fromInclusive
        guard count >= 4 else { return nil }
        let centerTime = observations[center].timeUs
        var timeSeconds = [Double](repeating: 0, count: count)
        var scale = 0.0
        for i in 0..<count {
            let dt = Double(observations[sameBlock[fromInclusive + i]].timeUs - centerTime) / 1_000_000.0
            timeSeconds[i] = dt
            scale = max(scale, abs(dt))
        }
        guard scale.isFinite, scale > 0 else { return nil }

        var normal = [[Double]](repeating: [Double](repeating: 0, count: 4), count: 4)
        var rhsX = [Double](repeating: 0, count: 4)
        var rhsY = [Double](repeating: 0, count: 4)
        for localIndex in 0..<count {
            let observation = observations[sameBlock[fromInclusive + localIndex]]
            let z = timeSeconds[localIndex] / scale
            let powers = [1.0, z, z * z, z * z * z]
            let conf = min(max(observation.confidence, 0.01), 1.0)
            let weight = conf * conf
            for row in 0..<(4) {
                let wp = weight * powers[row]
                rhsX[row] += wp * observation.point.x
                rhsY[row] += wp * observation.point.y
                for col in 0..<4 {
                    normal[row][col] += wp * powers[col]
                }
            }
        }
        guard let (coeffX, coeffY) = solvePair(normal: normal, rhsX: rhsX, rhsY: rhsY),
              coeffX.allSatisfy(\.isFinite),
              coeffY.allSatisfy(\.isFinite) else { return nil }
        let point = MetricPoint(x: coeffX[0], y: coeffY[0])
        let raw = observations[center].point
        let residual = ((point.x - raw.x) * (point.x - raw.x)
            + (point.y - raw.y) * (point.y - raw.y)).squareRoot()
        let vx = coeffX[1] / scale
        let vy = coeffY[1] / scale
        let ax = 2.0 * coeffX[2] / (scale * scale)
        let ay = 2.0 * coeffY[2] / (scale * scale)
        guard vx.isFinite, vy.isFinite, residual.isFinite else { return nil }
        return Estimate(
            point: point,
            velocityX: vx,
            velocityY: vy,
            residualM: residual,
            accelerationX: ax.isFinite ? ax : 0.0,
            accelerationY: ay.isFinite ? ay : 0.0
        )
    }

    private static func solvePair(normal: [[Double]], rhsX: [Double], rhsY: [Double]) -> ([Double], [Double])? {
        var augmented = [[Double]](repeating: [Double](repeating: 0, count: 6), count: 4)
        for row in 0..<4 {
            for col in 0..<4 { augmented[row][col] = normal[row][col] }
            augmented[row][4] = rhsX[row]
            augmented[row][5] = rhsY[row]
        }
        for pivot in 0..<4 {
            var best = pivot
            for row in (pivot + 1)..<4 where abs(augmented[row][pivot]) > abs(augmented[best][pivot]) {
                best = row
            }
            guard abs(augmented[best][pivot]) >= 1e-10 else { return nil }
            if best != pivot { augmented.swapAt(pivot, best) }
            let divisor = augmented[pivot][pivot]
            for col in pivot..<6 { augmented[pivot][col] /= divisor }
            for row in 0..<4 where row != pivot {
                let factor = augmented[row][pivot]
                for col in pivot..<6 {
                    augmented[row][col] -= factor * augmented[pivot][col]
                }
            }
        }
        return ((0..<4).map { augmented[$0][4] }, (0..<4).map { augmented[$0][5] })
    }
}
