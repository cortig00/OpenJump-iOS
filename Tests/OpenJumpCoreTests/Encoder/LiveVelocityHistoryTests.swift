import XCTest
@testable import OpenJumpCore

final class LiveVelocityHistoryTests: XCTestCase {
    func testAppendStoresMagnitudeAndIgnoresNonFinite() {
        var history = LiveVelocityHistory(capacity: 4)
        history.append(0.5)
        history.append(-0.75)
        history.append(.nan)
        history.append(.infinity)
        history.append(nil)
        XCTAssertEqual(history.samples, [0.5, 0.75])
        XCTAssertEqual(history.latest, 0.75)
        XCTAssertEqual(history.peak, 0.75)
        XCTAssertFalse(history.isEmpty)
    }

    func testRingBufferDropsOldestAndTracksPeakWithinWindow() {
        var history = LiveVelocityHistory(capacity: 3)
        history.append(0.4)
        history.append(0.9)
        history.append(0.2)
        history.append(0.6)
        XCTAssertEqual(history.samples, [0.9, 0.2, 0.6])
        XCTAssertEqual(history.latest, 0.6)
        XCTAssertEqual(history.peak, 0.9)
        history.reset()
        XCTAssertTrue(history.isEmpty)
        XCTAssertNil(history.latest)
        XCTAssertNil(history.peak)
        // Capacity is clamped to at least 2 samples.
        let tiny = LiveVelocityHistory(capacity: 0)
        XCTAssertEqual(tiny.capacity, 2)
    }

    func testXFractionGrowsFromLeftAcrossCapacity() {
        var history = LiveVelocityHistory(capacity: 4)
        history.append(0.1)
        history.append(0.2)
        XCTAssertEqual(history.xFraction(at: 0), 0)
        XCTAssertEqual(history.xFraction(at: 1) ?? -1, 1.0 / 3.0, accuracy: 1e-12)
        XCTAssertNil(history.xFraction(at: 2))
        XCTAssertNil(history.xFraction(at: -1))
        history.append(0.3)
        history.append(0.4)
        history.append(0.5)
        XCTAssertEqual(history.xFraction(at: 3), 1.0)
    }

    func testChartScaleCoversSamplesAndBandsWithHeadroom() {
        var history = LiveVelocityHistory(capacity: 10)
        let empty = history.chartScale(minCutoffMps: nil, targetMaxMps: nil)
        XCTAssertEqual(empty.lower, 0)
        XCTAssertEqual(empty.upper, 0.5)

        history.append(1.2)
        let withSample = history.chartScale(minCutoffMps: nil, targetMaxMps: nil)
        XCTAssertEqual(withSample.upper, 1.32, accuracy: 1e-12)
        XCTAssertEqual(withSample.lower, 0)

        let bands = history.chartScale(minCutoffMps: 0.4, targetMaxMps: 2.0)
        XCTAssertEqual(bands.upper, 2.2, accuracy: 1e-12)

        let cutoffOnly = history.chartScale(minCutoffMps: 3.0, targetMaxMps: nil)
        XCTAssertEqual(cutoffOnly.upper, 3.3, accuracy: 1e-12)

        // Non-finite/negative configured bands are ignored.
        let ignored = history.chartScale(minCutoffMps: -5, targetMaxMps: .infinity)
        XCTAssertEqual(ignored.upper, 1.32, accuracy: 1e-12)
    }
}

extension LiveVelocityHistoryTests {
    func testLostTrackingFramesAreNotAppended() {
        var history = LiveVelocityHistory(capacity: 8)
        history.append(0.8, trackingStatus: .tracked)
        history.append(0.8, trackingStatus: .lost)
        history.append(0.8, trackingStatus: .lost)
        XCTAssertEqual(history.samples, [0.8])
        history.append(0.6, trackingStatus: .uncertain)
        XCTAssertEqual(history.samples, [0.8, 0.6])
        history.append(nil, trackingStatus: .tracked)
        history.append(.nan, trackingStatus: .tracked)
        XCTAssertEqual(history.samples, [0.8, 0.6])
    }

    func testScaleHandlesTargetOnlyNanAndHugeOverflowSafely() {
        var history = LiveVelocityHistory(capacity: 8)
        history.append(.nan)
        XCTAssertEqual(history.samples, [])
        let targetOnly = history.chartScale(minCutoffMps: nil, targetMaxMps: 2.5)
        XCTAssertEqual(targetOnly.upper, 2.75, accuracy: 1e-12)

        history.append(.nan) // ignored
        history.append(Double.greatestFiniteMagnitude)
        let huge = history.chartScale(minCutoffMps: nil, targetMaxMps: nil)
        XCTAssertTrue(huge.upper.isFinite)
        XCTAssertGreaterThanOrEqual(huge.upper, Double.greatestFiniteMagnitude)

        let bandHuge = history.chartScale(
            minCutoffMps: Double.greatestFiniteMagnitude,
            targetMaxMps: .greatestFiniteMagnitude
        )
        XCTAssertTrue(bandHuge.upper.isFinite)
    }

    func testYFractionMappingClampsAndHandlesZeroSpan() {
        let scale = LiveVelocityChartScale(lower: 0, upper: 2.2)
        XCTAssertEqual(scale.yFraction(value: 0), 1)
        XCTAssertEqual(scale.yFraction(value: 1.1), 0.5, accuracy: 1e-12)
        XCTAssertEqual(scale.yFraction(value: 2.2), 0)
        XCTAssertEqual(scale.yFraction(value: 5), 0)
        XCTAssertEqual(scale.yFraction(value: -1), 1)
        XCTAssertEqual(scale.yFraction(value: .nan), 1)
        let degenerate = LiveVelocityChartScale(lower: 0, upper: 0)
        XCTAssertEqual(degenerate.yFraction(value: 1), 1)
    }

    func testEvictionKeepsXFractionStableWithinWindow() {
        var history = LiveVelocityHistory(capacity: 2)
        history.append(0.1)
        history.append(0.2)
        XCTAssertEqual(history.xFraction(at: 1), 1.0)
        history.append(0.3)
        XCTAssertEqual(history.samples, [0.2, 0.3])
        XCTAssertEqual(history.xFraction(at: 0), 0)
        XCTAssertEqual(history.xFraction(at: 1), 1.0)
    }

    func testStartCountdownGatingRequiresReadyValidAcceptedAndActive() {
        XCTAssertTrue(LiveStartCountdownPolicy.canBegin(
            isReady: true, loadValid: true, calibrationAccepted: true, appActive: true
        ))
        XCTAssertFalse(LiveStartCountdownPolicy.canBegin(
            isReady: false, loadValid: true, calibrationAccepted: true, appActive: true
        ))
        XCTAssertFalse(LiveStartCountdownPolicy.canBegin(
            isReady: true, loadValid: false, calibrationAccepted: true, appActive: true
        ))
        XCTAssertFalse(LiveStartCountdownPolicy.canBegin(
            isReady: true, loadValid: true, calibrationAccepted: false, appActive: true
        ))
        XCTAssertFalse(LiveStartCountdownPolicy.canBegin(
            isReady: true, loadValid: true, calibrationAccepted: true, appActive: false
        ))
    }
}
