import XCTest
@testable import OpenJumpCore

final class ChartDownsamplerTests: XCTestCase {
    func testSmallOrDegenerateSeriesAreReturnedUnchanged() {
        XCTAssertEqual(ChartDownsampler.selectedIndices(xs: [], ys: [], maxPoints: 240), [])
        XCTAssertEqual(ChartDownsampler.selectedIndices(xs: [1, 2], ys: [1], maxPoints: 240), [])
        let xs = (0..<5).map(Double.init)
        let ys = [1.0, 2, 3, 4, 5]
        XCTAssertEqual(ChartDownsampler.selectedIndices(xs: xs, ys: ys, maxPoints: 240), [0, 1, 2, 3, 4])
        XCTAssertEqual(ChartDownsampler.selectedIndices(xs: xs, ys: ys, maxPoints: 5), [0, 1, 2, 3, 4])
        // maxPoints < 4 disables decimation rather than dropping data.
        XCTAssertEqual(ChartDownsampler.selectedIndices(xs: xs, ys: ys, maxPoints: 3), [0, 1, 2, 3, 4])
        XCTAssertEqual(ChartDownsampler.downsample(ys: [1, 2, 3], maxPoints: 2).map(\.y), [1, 2, 3])
    }

    func testEndpointsBoundedCountAndOrder() {
        let count = 1_000
        let xs = (0..<count).map { Double($0) * 0.001 }
        let ys = (0..<count).map { sin(Double($0) / 17.0) * 10 + Double($0 % 13) }
        let indices = ChartDownsampler.selectedIndices(xs: xs, ys: ys, maxPoints: 120)
        XCTAssertEqual(indices.first, 0)
        XCTAssertEqual(indices.last, count - 1)
        XCTAssertLessThanOrEqual(indices.count, 120)
        XCTAssertGreaterThan(indices.count, 2)
        for (previous, next) in zip(indices, indices.dropFirst()) {
            XCTAssertLessThan(previous, next)
        }
        let points = ChartDownsampler.downsample(ys: ys, xs: xs, maxPoints: 120)
        XCTAssertEqual(points.count, indices.count)
        XCTAssertEqual(points.first, ChartSamplePoint(x: 0, y: ys[0]))
        XCTAssertEqual(points.last, ChartSamplePoint(x: xs[count - 1], y: ys[count - 1]))
        // Original values are never altered/averaged.
        for point in points {
            XCTAssertTrue(ys.contains(point.y))
        }
    }

    func testGlobalExtremaAndSpikesArePreserved() {
        var ys = [Double](repeating: 5, count: 999)
        ys[0] = 5
        ys[413] = 100 // global max spike
        ys[777] = -250 // global min spike
        ys[998] = 5
        let xs = (0..<ys.count).map(Double.init)
        let indices = ChartDownsampler.selectedIndices(xs: xs, ys: ys, maxPoints: 60)
        XCTAssertTrue(indices.contains(413), "global max must survive decimation")
        XCTAssertTrue(indices.contains(777), "global min must survive decimation")
        XCTAssertLessThanOrEqual(indices.count, 60)
        // Both extremes keep chronological order.
        XCTAssertLessThan(indices.firstIndex(of: 413)!, indices.firstIndex(of: 777)!)
    }

    func testAllNonFiniteBucketKeepsOneSampleAndArraySizeStaysBounded() {
        let ys = [Double](repeating: .nan, count: 100)
        let xs = (0..<100).map(Double.init)
        let indices = ChartDownsampler.selectedIndices(xs: xs, ys: ys, maxPoints: 20)
        XCTAssertEqual(indices.first, 0)
        XCTAssertEqual(indices.last, 99)
        XCTAssertLessThanOrEqual(indices.count, 20)
        for (a, b) in zip(indices, indices.dropFirst()) { XCTAssertLessThan(a, b) }
        // A bucket containing one finite value picks it as min/max.
        var mixed = [Double](repeating: .nan, count: 100)
        mixed[50] = 42
        let mixedIndices = ChartDownsampler.selectedIndices(xs: xs, ys: mixed, maxPoints: 20)
        XCTAssertTrue(mixedIndices.contains(50))
        // Default x values are sample indices when xs is omitted.
        let points = ChartDownsampler.downsample(ys: [3, 9, 1, 4], maxPoints: 240)
        XCTAssertEqual(points.map(\.x), [0, 1, 2, 3])
    }

    func testEvenBudgetAndMinimalBudget() {
        // maxPoints 4 → budget 1 bucket → at most first + min + max + last.
        let ys = [0.0, 5, -3, 8, 2, 0]
        let xs = (0..<ys.count).map(Double.init)
        let indices = ChartDownsampler.selectedIndices(xs: xs, ys: ys, maxPoints: 4)
        XCTAssertLessThanOrEqual(indices.count, 4)
        XCTAssertEqual(indices.first, 0)
        XCTAssertEqual(indices.last, 5)
        XCTAssertTrue(indices.contains(2))
        XCTAssertTrue(indices.contains(3))
        // Constant series keeps one representative per bucket in addition to
        // endpoints (never more than the visual budget).
        let constant = ChartDownsampler.selectedIndices(
            xs: xs, ys: [4, 4, 4, 4, 4, 4], maxPoints: 4
        )
        XCTAssertEqual(constant.first, 0)
        XCTAssertEqual(constant.last, 5)
        XCTAssertLessThanOrEqual(constant.count, 4)
        XCTAssertTrue(constant.allSatisfy { xs.indices.contains($0) && $0 % 4 == 0 || $0 == 1 || $0 == 5 })
    }

    /// Reproducible Linux micro-benchmark (no Instruments available): a
    /// 50k-sample chart must decimate to <=240 points with its global spike
    /// preserved, within a deliberately loose sanity bound for slow CI hosts.
    func testDecimationOfLargeSeriesIsBoundedAndKeepsSpike() {
        let count = 50_000
        var xs = [Double](repeating: 0, count: count)
        var ys = [Double](repeating: 0, count: count)
        for index in 0..<count {
            xs[index] = Double(index)
            ys[index] = sin(Double(index) / 113.0) * 100.0
        }
        let spikeIndex = 31_337
        ys[spikeIndex] = 9_999.0
        let started = DispatchTime.now().uptimeNanoseconds
        let indices = ChartDownsampler.selectedIndices(xs: xs, ys: ys, maxPoints: 240)
        let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000.0
        XCTAssertLessThanOrEqual(indices.count, 240)
        XCTAssertTrue(indices.contains(spikeIndex))
        XCTAssertEqual(indices.first, 0)
        XCTAssertEqual(indices.last, count - 1)
        XCTAssertLessThan(elapsedMs, 500.0, "unexpectedly slow decimation: \(elapsedMs) ms")
        print("R4 benchmark: ChartDownsampler 50k points -> \(indices.count) points in \(String(format: "%.2f", elapsedMs)) ms")
    }

    func testMultiSeriesUnionPreservesBothSeriesExtremaWithinBudget() {
        let count = 1_000
        let xs = (0..<count).map(Double.init)
        var velocity = (0..<count).map { sin(Double($0) / 23.0) * 2.0 }
        var position = (0..<count).map { Double($0 % 100) / 100.0 }
        velocity[313] = 8.5
        position[777] = 1.0
        let indices = ChartDownsampler.selectedIndices(
            xs: xs, series: [velocity, position], budgets: [48, 24]
        )
        XCTAssertLessThanOrEqual(indices.count, 72)
        XCTAssertTrue(indices.contains(313), "velocity spike must be preserved")
        XCTAssertTrue(indices.contains(777), "position apex must be preserved")
        XCTAssertEqual(indices.first, 0)
        XCTAssertEqual(indices.last, count - 1)
        for (a, b) in zip(indices, indices.dropFirst()) { XCTAssertLessThan(a, b) }
        // Mismatched shapes/budgets are rejected rather than silently partial.
        XCTAssertEqual(
            ChartDownsampler.selectedIndices(xs: xs, series: [velocity, position], budgets: [48]), []
        )
        XCTAssertEqual(
            ChartDownsampler.selectedIndices(xs: xs, series: [velocity], budgets: [48]),
            ChartDownsampler.selectedIndices(xs: xs, ys: velocity, maxPoints: 48)
        )
        XCTAssertEqual(
            ChartDownsampler.selectedIndices(xs: [0, 1], series: [[1, 2, 3]], budgets: [4]), []
        )
        XCTAssertEqual(ChartDownsampler.selectedIndices(xs: [], series: [[]], budgets: [4]), [])
    }
}
