import Foundation

/// Exact frame-index navigation over canonical source frame timestamps.
/// Used by encoder and saved-jump review transports so coarse steps move by a
/// real number of source frames (±10) rather than an estimated time span.
public enum FrameNavigation {
    /// Index of the frame whose timestamp is closest to `ptsUs`. Ties resolve
    /// to the earlier frame. Returns nil for an empty timestamp list.
    public static func nearestIndex(ptsUs: Int64, frameTimesUs: [Int64]) -> Int? {
        guard !frameTimesUs.isEmpty else { return nil }
        var low = 0
        var high = frameTimesUs.count - 1
        while low < high {
            let mid = (low + high) / 2
            if frameTimesUs[mid] < ptsUs {
                low = mid + 1
            } else {
                high = mid
            }
        }
        var resolved: Int
        if low == 0 {
            resolved = 0
        } else {
            let before = frameTimesUs[low - 1]
            let after = frameTimesUs[low]
            let beforeDistance = ptsUs - before
            let afterDistance = after - ptsUs
            // Ties choose the earlier frame (beforeDistance <= afterDistance).
            resolved = beforeDistance <= afterDistance ? low - 1 : low
        }
        // Duplicate timestamps represent the same instant: resolve to the
        // first frame index carrying that timestamp.
        while resolved > 0, frameTimesUs[resolved - 1] == frameTimesUs[resolved] {
            resolved -= 1
        }
        return resolved
    }

    /// Frame index `delta` frames away from the nearest frame to `ptsUs`,
    /// clamped to the available range. Positive moves forward, negative back.
    public static func steppedIndex(
        currentPtsUs: Int64,
        frameTimesUs: [Int64],
        by delta: Int
    ) -> Int? {
        guard let current = nearestIndex(ptsUs: currentPtsUs, frameTimesUs: frameTimesUs) else {
            return nil
        }
        let (rawTarget, overflow) = current.addingReportingOverflow(delta)
        let target = overflow ? (delta >= 0 ? Int.max : Int.min) : rawTarget
        return min(max(target, 0), frameTimesUs.count - 1)
    }

    /// Target timestamp for a ±`delta` frame step, clamped at the ends.
    public static func steppedPtsUs(
        currentPtsUs: Int64,
        frameTimesUs: [Int64],
        by delta: Int
    ) -> Int64? {
        guard let index = steppedIndex(
            currentPtsUs: currentPtsUs, frameTimesUs: frameTimesUs, by: delta
        ) else { return nil }
        return frameTimesUs[index]
    }

    /// Whether a step in this direction would move at least one frame.
    public static func canStep(
        currentPtsUs: Int64,
        frameTimesUs: [Int64],
        by delta: Int
    ) -> Bool {
        guard delta != 0,
              let current = nearestIndex(ptsUs: currentPtsUs, frameTimesUs: frameTimesUs) else {
            return false
        }
        guard let stepped = steppedIndex(
            currentPtsUs: currentPtsUs, frameTimesUs: frameTimesUs, by: delta
        ) else { return false }
        return stepped != current
    }
}
