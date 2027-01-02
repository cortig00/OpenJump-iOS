import Foundation

/// One visual chart sample. Downsampling only chooses which original samples
/// are drawn; it never recomputes or smooths values, and the full series
/// remains the source of truth for summaries, accessibility and exports.
public struct ChartSamplePoint: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Peak-preserving chart decimation for smooth rendering on older devices
/// (iPhone XR reference). Buckets retain their minimum/maximum y samples in
/// chronological order plus the first and last sample, so global and local
/// extrema are never hidden while marker count stays bounded. Input order and
/// original sample values are preserved; no interpolation or averaging occurs.
public enum ChartDownsampler {
    /// Default visual budget for line charts.
    public static let defaultMaxPoints = 240

    /// Indices of `ys` to draw, in strictly increasing order. Returns all
    /// indices when `maxPoints < 4` or the series already fits; returns [] for
    /// mismatched/empty input. Non-finite y values are never chosen as bucket
    /// extrema (a bucket with only non-finite ys keeps its first sample).
    public static func selectedIndices(
        xs: [Double],
        ys: [Double],
        maxPoints: Int = defaultMaxPoints
    ) -> [Int] {
        guard xs.count == ys.count else { return [] }
        let count = ys.count
        guard count > 0 else { return [] }
        guard maxPoints >= 4, count > maxPoints else { return Array(0..<count) }
        let interior = count - 2
        let bucketBudget = max((maxPoints - 2) / 2, 1)
        let bucketSize = max(1, Int(ceil(Double(interior) / Double(bucketBudget))))
        var indices: [Int] = [0]
        indices.reserveCapacity(maxPoints)
        var start = 1
        while start < count - 1 {
            let end = min(start + bucketSize, count - 1)
            var minIndex = -1
            var maxIndex = -1
            for index in start..<end {
                let y = ys[index]
                guard y.isFinite else { continue }
                if minIndex < 0 || y < ys[minIndex] { minIndex = index }
                if maxIndex < 0 || y > ys[maxIndex] { maxIndex = index }
            }
            if minIndex < 0 {
                indices.append(start)
            } else if minIndex == maxIndex {
                indices.append(minIndex)
            } else if minIndex < maxIndex {
                indices.append(minIndex)
                indices.append(maxIndex)
            } else {
                indices.append(maxIndex)
                indices.append(minIndex)
            }
            start = end
        }
        if indices.last != count - 1 { indices.append(count - 1) }
        return indices
    }

    /// Union of peak-preserving selections for multiple y-series sharing the
    /// same x/index space (e.g. velocity and normalized position drawn on one
    /// HUD mini-chart). Each series gets its own visual budget; the returned
    /// indices are sorted and unique, so the union is at most the sum of the
    /// budgets. Mismatched/empty inputs return [].
    public static func selectedIndices(
        xs: [Double],
        series: [[Double]],
        budgets: [Int]
    ) -> [Int] {
        guard !series.isEmpty, series.count == budgets.count else { return [] }
        let count = xs.count
        guard count > 0, series.allSatisfy({ $0.count == count }) else { return [] }
        var selected = Set<Int>()
        for (ys, budget) in zip(series, budgets) {
            selected.formUnion(selectedIndices(xs: xs, ys: ys, maxPoints: budget))
        }
        return selected.sorted()
    }

    /// Downsampled visual points. When `xs` is omitted, the original index is
    /// used as x (handy for evenly spaced marker plots).
    public static func downsample(
        ys: [Double],
        xs: [Double]? = nil,
        maxPoints: Int = defaultMaxPoints
    ) -> [ChartSamplePoint] {
        let xValues = xs ?? ys.indices.map { Double($0) }
        let indices = selectedIndices(xs: xValues, ys: ys, maxPoints: maxPoints)
        return indices.map { ChartSamplePoint(x: xValues[$0], y: ys[$0]) }
    }

    public static func downsample(
        _ points: [ChartSamplePoint],
        maxPoints: Int = defaultMaxPoints
    ) -> [ChartSamplePoint] {
        let indices = selectedIndices(
            xs: points.map(\.x),
            ys: points.map(\.y),
            maxPoints: maxPoints
        )
        return indices.map { points[$0] }
    }
}
