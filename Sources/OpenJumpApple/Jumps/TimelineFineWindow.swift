import Foundation

/// Pure geometry helper for the 1-second zoomed timeline ("fine scrub") window.
/// Keeps scrubbing precise on long 240 fps recordings without altering frame
/// timestamps or playback stepping semantics.
struct TimelineFineWindow: Equatable, Sendable {
    static let defaultDurationUs: Int64 = 1_000_000
    static let minimumVideoDurationUs: Int64 = 2_000_000

    let startIndex: Int
    let endIndex: Int
    let startPtsUs: Int64
    let endPtsUs: Int64

    static func isUseful(durationUs: Int64) -> Bool {
        durationUs >= minimumVideoDurationUs
    }

    static func isUseful(frameTimesUs: [Int64]) -> Bool {
        guard let first = frameTimesUs.first, let last = frameTimesUs.last, last > first else {
            return false
        }
        return isUseful(durationUs: last - first)
    }

    static func centered(
        durationUs totalDurationUs: Int64,
        aroundPtsUs anchorPtsUs: Int64,
        windowDurationUs: Int64 = defaultDurationUs
    ) -> (startPtsUs: Int64, endPtsUs: Int64)? {
        guard totalDurationUs > 0, windowDurationUs > 0 else { return nil }
        if totalDurationUs <= windowDurationUs {
            return (0, totalDurationUs)
        }
        let half = windowDurationUs / 2
        let clampedAnchor = min(max(anchorPtsUs, 0), totalDurationUs)
        var start = clampedAnchor - half
        var end = start + windowDurationUs
        if start < 0 {
            start = 0
            end = windowDurationUs
        } else if end > totalDurationUs {
            end = totalDurationUs
            start = totalDurationUs - windowDurationUs
        }
        return (start, end)
    }

    static func centered(
        frameTimesUs: [Int64],
        aroundIndex anchorIndex: Int,
        durationUs: Int64 = defaultDurationUs
    ) -> TimelineFineWindow? {
        guard frameTimesUs.count >= 2,
              let firstPts = frameTimesUs.first,
              let lastPts = frameTimesUs.last,
              lastPts > firstPts,
              durationUs > 0 else {
            return nil
        }
        let clampedAnchorIndex = min(max(anchorIndex, 0), frameTimesUs.count - 1)
        let totalDuration = lastPts - firstPts
        guard let bounds = centered(
            durationUs: totalDuration,
            aroundPtsUs: frameTimesUs[clampedAnchorIndex] - firstPts,
            windowDurationUs: durationUs
        ) else {
            return nil
        }
        let targetStartPts = firstPts + bounds.startPtsUs
        let targetEndPts = firstPts + bounds.endPtsUs

        // Binary search for first index >= targetStartPts.
        var lo = 0
        var hi = frameTimesUs.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if frameTimesUs[mid] < targetStartPts {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let startIndex = lo

        // Binary search for last index <= targetEndPts.
        lo = startIndex
        hi = frameTimesUs.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if frameTimesUs[mid] <= targetEndPts {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        let endIndex = max(startIndex, lo)

        return TimelineFineWindow(
            startIndex: startIndex,
            endIndex: endIndex,
            startPtsUs: frameTimesUs[startIndex],
            endPtsUs: frameTimesUs[endIndex]
        )
    }

    func contains(index: Int) -> Bool {
        index >= startIndex && index <= endIndex
    }

    func contains(ptsUs: Int64) -> Bool {
        ptsUs >= startPtsUs && ptsUs <= endPtsUs
    }

    func fraction(forIndex index: Int) -> Double {
        guard endIndex > startIndex else { return 0.5 }
        let raw = Double(index - startIndex) / Double(endIndex - startIndex)
        return min(max(raw, 0), 1)
    }

    func index(forFraction fraction: Double) -> Int {
        guard endIndex > startIndex else { return startIndex }
        let clamped = min(max(fraction, 0), 1)
        let offset = Int((clamped * Double(endIndex - startIndex)).rounded())
        return min(max(startIndex + offset, startIndex), endIndex)
    }

    func fraction(forPtsUs ptsUs: Int64) -> Double {
        guard endPtsUs > startPtsUs else { return 0.5 }
        let raw = Double(ptsUs - startPtsUs) / Double(endPtsUs - startPtsUs)
        return min(max(raw, 0), 1)
    }

    func ptsUs(forFraction fraction: Double) -> Int64 {
        guard endPtsUs > startPtsUs else { return startPtsUs }
        let clamped = min(max(fraction, 0), 1)
        return startPtsUs + Int64((clamped * Double(endPtsUs - startPtsUs)).rounded())
    }
}
