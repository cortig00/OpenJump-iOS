import Foundation

/// Analysis context for the pre-analysis video quality check. Jump timing
/// benefits from 60 fps; Encoder tracking is usable from 30 fps.
public enum VideoPreflightProfile: String, Equatable, Sendable {
    case jump
    case encoder

    /// Frame rate at or above which no frame-rate warning is raised.
    public var recommendedFps: Double {
        switch self {
        case .jump: return 60.0
        case .encoder: return 30.0
        }
    }

    /// Below this frame rate analysis is not recommended.
    public var blockerFps: Double { 15.0 }
}

public enum VideoPreflightSeverity: Int, Equatable, Comparable, Sendable {
    case info = 0
    case warning = 1
    case blocker = 2

    public static func < (lhs: VideoPreflightSeverity, rhs: VideoPreflightSeverity) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum VideoPreflightStatus: String, Equatable, Sendable {
    case clean
    case checks
    case blocked
}

public enum VideoPreflightCode: String, CaseIterable, Equatable, Sendable {
    case invalidDimensions
    case tooFewFrames
    case nonMonotonicTimestamps
    case duplicateTimestamps
    case lowResolution
    case lowFrameRate
    case shortDuration
    case longDuration
    case irregularTimestamps
    case largeGap
}

/// Which measurement a finding refers to, so the UI can localize units and
/// choose the right wording for the measured/threshold values.
public enum VideoPreflightMetric: String, Equatable, Sendable {
    case shortSidePx
    case longSidePx
    case frameRate
    case intervalCount
    case frameCount
    case gapUs
    case durationUs
}

/// One structured finding. `measured`, `threshold` and `count` are raw values
/// (fps, microseconds, pixels, intervals) for the presenting layer to format.
public struct VideoPreflightFinding: Equatable, Sendable {
    public let code: VideoPreflightCode
    public let severity: VideoPreflightSeverity
    public let measured: Double?
    public let threshold: Double?
    public let count: Int?
    public let metric: VideoPreflightMetric?

    public init(
        code: VideoPreflightCode,
        severity: VideoPreflightSeverity,
        measured: Double? = nil,
        threshold: Double? = nil,
        count: Int? = nil,
        metric: VideoPreflightMetric? = nil
    ) {
        self.code = code
        self.severity = severity
        self.measured = measured
        self.threshold = threshold
        self.count = count
        self.metric = metric
    }
}

public struct VideoPreflightReport: Equatable, Sendable {
    public let profile: VideoPreflightProfile
    public let width: Int
    public let height: Int
    public let frameCount: Int
    /// Effective video duration: the larger of the supplied duration and the
    /// inclusive frame span (+ last interval), or the supplied duration when
    /// fewer than two frames exist.
    public let durationUs: Int64
    /// Median frame rate derived from the lower median PTS delta (1e6 / median).
    public let medianFps: Double
    public let medianIntervalUs: Int64
    public let maxGapUs: Int64
    /// Gaps above `2 × medianIntervalUs` are flagged (same rule as continuity).
    public let gapThresholdUs: Int64
    public let irregularIntervalCount: Int
    public let findings: [VideoPreflightFinding]

    public var blockers: [VideoPreflightFinding] { findings.filter { $0.severity == .blocker } }
    public var warnings: [VideoPreflightFinding] { findings.filter { $0.severity == .warning } }
    public var hasIssues: Bool { !findings.isEmpty }
    /// Tri-state for status presentation: clean, warnings only, or blockers.
    public var status: VideoPreflightStatus {
        if !blockers.isEmpty { return .blocked }
        if !warnings.isEmpty { return .checks }
        return .clean
    }
    /// Advisory recommendation only: false when blocker findings are present.
    /// Callers decide whether to gate, confirm or simply surface the report.
    public var canAnalyze: Bool { blockers.isEmpty }
    public var resolutionText: String { "\(width) × \(height)" }
}

/// Pure pre-flight evaluation from container dimensions and canonical frame
/// PTS. It measures metadata-level risks (frame rate, resolution, duration,
/// timestamp continuity); blur, lighting, occlusion and pixel sharpness are
/// explicitly out of scope because they require decoding frames.
public enum VideoPreflightEvaluator {
    public static let minimumShortSidePx = 240
    public static let recommendedShortSidePx = 360
    public static let recommendedLongSidePx = 640
    public static let shortDurationUs: Int64 = 1_000_000
    public static let longDurationUs: Int64 = 180_000_000
    public static let minimumIrregularIntervals = 2
    public static let irregularAbsoluteUs: Int64 = 2_000
    public static let irregularFraction = 0.35
    /// Rounding slack so an exact 15.0 fps CFR clip (interval 66,667 µs →
    /// 14.999925 fps) is not classified as a blocker, while 14.99 fps is.
    public static let blockerToleranceFps = 0.001
    /// Rounding slack for the recommended rates (29.99 fps at 30 fps target
    /// and 59.9 fps at 60 fps target are treated as meeting the threshold).
    public static let recommendedToleranceFps = 0.05

    /// Inclusive video span: `(last - first) + lastInterval`. When three or
    /// more frames exist and the final delta exceeds `2 × median` of the
    /// earlier deltas, the final delta is capped at `2 × median` so one corrupt
    /// final timestamp cannot wildly inflate duration. Overflow-safe; nil when
    /// fewer than two timestamps exist.
    public static func inclusiveFrameSpanUs(frameTimesUs: [Int64]) -> Int64? {
        guard frameTimesUs.count >= 2 else { return nil }
        let first = frameTimesUs[0]
        let last = frameTimesUs[frameTimesUs.count - 1]
        let secondLast = frameTimesUs[frameTimesUs.count - 2]
        guard let span = safeDifference(last, first),
              let rawLastDelta = safeDifference(last, secondLast) else {
            return nil
        }
        var lastDelta = rawLastDelta
        if frameTimesUs.count >= 3 {
            var priorDeltas: [Int64] = []
            for index in 1..<(frameTimesUs.count - 1) {
                if let delta = safeDifference(frameTimesUs[index], frameTimesUs[index - 1]), delta > 0 {
                    priorDeltas.append(delta)
                }
            }
            let sorted = priorDeltas.sorted()
            if !sorted.isEmpty {
                let median = sorted[(sorted.count - 1) / 2]
                let (limit, overflow) = median.multipliedReportingOverflow(by: 2)
                let cap = overflow ? Int64.max : limit
                if rawLastDelta > cap { lastDelta = cap }
            }
        }
        let (sum, overflow) = span.addingReportingOverflow(lastDelta)
        return overflow ? Int64.max : sum
    }

    /// Safe subtraction that returns nil on Int64 overflow instead of trapping.
    private static func safeDifference(_ lhs: Int64, _ rhs: Int64) -> Int64? {
        let (value, overflow) = lhs.subtractingReportingOverflow(rhs)
        return overflow ? nil : value
    }

    public static func evaluate(
        width: Int,
        height: Int,
        durationUs: Int64,
        frameTimesUs: [Int64],
        profile: VideoPreflightProfile = .jump
    ) -> VideoPreflightReport {
        var findings: [VideoPreflightFinding] = []
        let frameCount = frameTimesUs.count
        let safeWidth = max(width, 0)
        let safeHeight = max(height, 0)
        let safeDuration = max(durationUs, 0)

        if safeWidth <= 0 || safeHeight <= 0 {
            findings.append(VideoPreflightFinding(code: .invalidDimensions, severity: .blocker))
        } else {
            let shortSide = min(safeWidth, safeHeight)
            let longSide = max(safeWidth, safeHeight)
            if shortSide < minimumShortSidePx {
                findings.append(VideoPreflightFinding(
                    code: .lowResolution, severity: .blocker,
                    measured: Double(shortSide), threshold: Double(minimumShortSidePx),
                    metric: .shortSidePx
                ))
            } else if shortSide < recommendedShortSidePx {
                findings.append(VideoPreflightFinding(
                    code: .lowResolution, severity: .warning,
                    measured: Double(shortSide), threshold: Double(recommendedShortSidePx),
                    metric: .shortSidePx
                ))
            } else if longSide < recommendedLongSidePx {
                findings.append(VideoPreflightFinding(
                    code: .lowResolution, severity: .warning,
                    measured: Double(longSide), threshold: Double(recommendedLongSidePx),
                    metric: .longSidePx
                ))
            }
        }

        if frameCount < 2 {
            findings.append(VideoPreflightFinding(
                code: .tooFewFrames, severity: .blocker,
                count: frameCount, metric: .frameCount
            ))
        }

        // Overflow-safe deltas. A timestamp subtraction that overflows is
        // reported as a non-monotonic sequence rather than trapping.
        var deltas: [Int64] = []
        deltas.reserveCapacity(max(frameCount - 1, 0))
        var duplicateCount = 0
        var nonMonotonicCount = 0
        if frameCount >= 2 {
            for index in 1..<frameCount {
                let (delta, overflow) = frameTimesUs[index].subtractingReportingOverflow(frameTimesUs[index - 1])
                if overflow {
                    nonMonotonicCount += 1
                } else if delta < 0 {
                    nonMonotonicCount += 1
                } else if delta == 0 {
                    duplicateCount += 1
                } else {
                    deltas.append(delta)
                }
            }
        }
        if nonMonotonicCount > 0 {
            findings.append(VideoPreflightFinding(
                code: .nonMonotonicTimestamps, severity: .blocker,
                count: nonMonotonicCount, metric: .intervalCount
            ))
        }
        if duplicateCount > 0 {
            findings.append(VideoPreflightFinding(
                code: .duplicateTimestamps, severity: .blocker,
                count: duplicateCount, metric: .intervalCount
            ))
        }
        // Lower median matches `VideoFrameIndex.computeContinuity` for even counts.
        let sorted = deltas.sorted()
        let median = sorted.isEmpty ? 0 : sorted[(sorted.count - 1) / 2]
        let medianFps = median > 0 ? 1_000_000.0 / Double(median) : 0.0
        let (doubled, doubledOverflow) = median.multipliedReportingOverflow(by: 2)
        let gapThreshold = doubledOverflow ? Int64.max : doubled
        let maxGap = deltas.max() ?? 0

        if !deltas.isEmpty, median > 0 {
            let tolerance = max(Double(irregularAbsoluteUs), Double(median) * irregularFraction)
            let irregular = deltas.filter { abs(Double($0) - Double(median)) > tolerance }.count
            if irregular >= minimumIrregularIntervals
                || Double(irregular) / Double(deltas.count) >= 0.10 {
                findings.append(VideoPreflightFinding(
                    code: .irregularTimestamps, severity: .warning,
                    measured: Double(median), count: irregular, metric: .intervalCount
                ))
            }
            // Align with VideoFrameIndex continuity: any delta > 2 × median is
            // a dropped-frame gap, including an isolated one.
            if maxGap > gapThreshold {
                findings.append(VideoPreflightFinding(
                    code: .largeGap, severity: .warning,
                    measured: Double(maxGap), threshold: Double(gapThreshold), metric: .gapUs
                ))
            }
            if medianFps < profile.blockerFps - blockerToleranceFps {
                findings.append(VideoPreflightFinding(
                    code: .lowFrameRate, severity: .blocker,
                    measured: medianFps, threshold: profile.blockerFps, metric: .frameRate
                ))
            } else if medianFps < profile.recommendedFps - recommendedToleranceFps {
                findings.append(VideoPreflightFinding(
                    code: .lowFrameRate, severity: .warning,
                    measured: medianFps, threshold: profile.recommendedFps, metric: .frameRate
                ))
            }
        }

        let inclusiveSpan = inclusiveFrameSpanUs(frameTimesUs: frameTimesUs)
        let effectiveDurationUs = max(safeDuration, inclusiveSpan ?? 0)
        if effectiveDurationUs > 0, effectiveDurationUs < shortDurationUs {
            findings.append(VideoPreflightFinding(
                code: .shortDuration, severity: .warning,
                measured: Double(effectiveDurationUs), threshold: Double(shortDurationUs),
                metric: .durationUs
            ))
        }
        if effectiveDurationUs > longDurationUs {
            findings.append(VideoPreflightFinding(
                code: .longDuration, severity: .warning,
                measured: Double(effectiveDurationUs), threshold: Double(longDurationUs),
                metric: .durationUs
            ))
        }

        // Stable display order: blockers first, then warnings/info, preserving
        // evaluation order inside a severity.
        let ordered = findings.enumerated().sorted { lhs, rhs in
            if lhs.element.severity != rhs.element.severity {
                return lhs.element.severity > rhs.element.severity
            }
            return lhs.offset < rhs.offset
        }.map(\.element)

        return VideoPreflightReport(
            profile: profile,
            width: safeWidth,
            height: safeHeight,
            frameCount: frameCount,
            durationUs: effectiveDurationUs,
            medianFps: medianFps,
            medianIntervalUs: median,
            maxGapUs: maxGap,
            gapThresholdUs: gapThreshold,
            irregularIntervalCount: deltas.filter {
                median > 0 && abs(Double($0) - Double(median)) > max(Double(irregularAbsoluteUs), Double(median) * irregularFraction)
            }.count,
            findings: ordered
        )
    }
}
