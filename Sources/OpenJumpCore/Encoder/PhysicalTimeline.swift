import Foundation

/// Physical timeline resolution (Slice 9B), ported from Kotlin
/// `PhysicalTimeline`. PTS are authoritative; slow-motion factor only
/// rescales. Unreliable timing yields all-nil times (never synthesized).
public enum PhysicalTimeline {
    public struct Resolved: Equatable, Sendable {
        public let timesUs: [Int64?]
        public let effectiveFps: Double?
        public let medianDeltaUs: Int64?
        public let gapsBeforeUs: [Int64?]
    }

    public static func resolve(sourcePtsUs: [Int64], decision: VideoTimingDecision) throws -> Resolved {
        for i in 1..<sourcePtsUs.count where !(sourcePtsUs[i] > sourcePtsUs[i - 1]) {
            throw EncoderInputError("Source PTS must increase strictly.")
        }
        if !decision.isReliable {
            return Resolved(
                timesUs: [Int64?](repeating: nil, count: sourcePtsUs.count),
                effectiveFps: nil, medianDeltaUs: nil,
                gapsBeforeUs: [Int64?](repeating: nil, count: sourcePtsUs.count)
            )
        }
        if sourcePtsUs.isEmpty { return Resolved(timesUs: [], effectiveFps: nil, medianDeltaUs: nil, gapsBeforeUs: []) }
        let factor = decision.slowMotionFactor
        let first = sourcePtsUs[0]
        var times: [Int64] = []
        times.reserveCapacity(sourcePtsUs.count)
        for i in sourcePtsUs.indices {
            let raw = Int64((Double(sourcePtsUs[i] - first) / factor).rounded())
            let monotonic = i == 0 ? raw : max(times[i - 1] + 1, raw)
            times.append(monotonic)
        }
        var deltas: [Int64] = []
        if times.count > 1 {
            for i in 1..<times.count { deltas.append(times[i] - times[i - 1]) }
        }
        let median = medianLong(deltas)
        let gaps: [Int64?] = times.indices.map { i in i == 0 ? nil : times[i] - times[i - 1] }
        return Resolved(
            timesUs: times.map { Optional($0) },
            effectiveFps: (median != nil && median! > 0) ? 1_000_000.0 / Double(median!) : nil,
            medianDeltaUs: median,
            gapsBeforeUs: gaps
        )
    }

    /// Standard slow-motion factor (2/4/8 within 12%) for an observed fps
    /// against the declared capture/nominal rate, or nil (Kotlin parity).
    public static func suggestedSlowMotionFactor(observedFps: Double, declaredFps: Double?) -> Double? {
        guard observedFps > 0, let declaredFps, declaredFps > 0 else { return nil }
        let ratio = declaredFps / observedFps
        if ratio < 1.5 { return nil }
        let best = [2.0, 4.0, 8.0].min(by: { abs($0 - ratio) < abs($1 - ratio) })!
        return abs(best - ratio) / best <= 0.12 ? best : nil
    }

    public static func medianLong(_ values: [Int64]) -> Int64? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }
}
