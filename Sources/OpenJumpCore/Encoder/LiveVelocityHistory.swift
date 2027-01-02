import Foundation

public struct LiveVelocityChartScale: Equatable, Sendable {
    public let lower: Double
    public let upper: Double

    public init(lower: Double, upper: Double) {
        self.lower = lower
        self.upper = upper
    }

    /// Normalized Y (0 = top, 1 = baseline) for a chart value; clamps outside
    /// the scale and handles a zero/tiny span without dividing by zero.
    public func yFraction(value: Double) -> Double {
        let span = upper - lower
        guard span.isFinite, span > 1e-12 else { return 1 }
        let clamped = min(max(value.isFinite ? value : lower, lower), upper)
        return 1.0 - (clamped - lower) / span
    }
}

/// Pure gating for the live start countdown: recording may begin only while
/// the view is still ready, the load/calibration remains valid and the app is
/// active (background/Control Center race protection).
public enum LiveStartCountdownPolicy {
    public static func canBegin(
        isReady: Bool,
        loadValid: Bool,
        calibrationAccepted: Bool,
        appActive: Bool
    ) -> Bool {
        isReady && loadValid && calibrationAccepted && appActive
    }
}

/// Rolling magnitude-history for the live encoder velocity chart. Pure math:
/// bounded ring buffer, non-finite values ignored, absolute velocity (m/s)
/// stored so eccentric/concentric movement both display as effort magnitude.
public struct LiveVelocityHistory: Equatable, Sendable {
    public let capacity: Int
    public private(set) var samples: [Double]

    public init(capacity: Int = 180) {
        self.capacity = max(capacity, 2)
        self.samples = []
    }

    public mutating func append(_ velocityMps: Double?) {
        guard let velocityMps, velocityMps.isFinite else { return }
        samples.append(abs(velocityMps))
        if samples.count > capacity {
            // Bounded array buffer; O(n) eviction is negligible at ~30 Hz and
            // capacity 180 (unlike a frame-rate ring).
            samples.removeFirst(samples.count - capacity)
        }
    }

    /// Appends only for tracked/uncertain samples. Lost tracking frames echo
    /// the last smoothed velocity in HUD updates, so appending them would
    /// fabricate a sustained plateau while the bar is actually missing.
    public mutating func append(_ velocityMps: Double?, trackingStatus: TrackingStatus) {
        guard trackingStatus != .lost else { return }
        append(velocityMps)
    }

    public mutating func reset() {
        samples.removeAll(keepingCapacity: false)
    }

    public var latest: Double? { samples.last }
    public var peak: Double? { samples.max() }
    public var isEmpty: Bool { samples.isEmpty }

    /// Horizontal position (0...1) of a sample in the capacity-wide chart so
    /// the live trace grows from the left and never jumps when capacity fills.
    public func xFraction(at index: Int) -> Double? {
        guard samples.indices.contains(index), capacity > 1 else { return nil }
        return Double(index) / Double(capacity - 1)
    }

    /// Chart Y bounds: baseline 0, top covers peak samples plus the configured
    /// minimum/target bands with 10% headroom and a 0.5 m/s floor.
    public func chartScale(
        minCutoffMps: Double?,
        targetMaxMps: Double?
    ) -> LiveVelocityChartScale {
        // 10% headroom over finite samples and configured bands. If a huge
        // value makes `raw * 1.1` overflow, fall back to the finite raw maximum
        // instead of collapsing the chart to its 0.5 m/s floor.
        var rawMax = 0.5 / 1.1
        for sample in samples where sample.isFinite {
            rawMax = max(rawMax, sample)
        }
        if let minCutoffMps, minCutoffMps.isFinite, minCutoffMps > 0 {
            rawMax = max(rawMax, minCutoffMps)
        }
        if let targetMaxMps, targetMaxMps.isFinite, targetMaxMps > 0 {
            rawMax = max(rawMax, targetMaxMps)
        }
        let padded = rawMax * 1.1
        let upper = padded.isFinite ? max(padded, 0.5) : rawMax
        return LiveVelocityChartScale(lower: 0, upper: upper.isFinite ? upper : 0.5)
    }
}
