import OpenJumpCore

/// Review always stays on the video time axis, including pre-roll before the first mark.
struct JumpReviewTimeline {
    struct Interval: Equatable {
        let kind: JumpEventKind
        let start: Int64
        let end: Int64

        var durationUs: Int64 { end - start }
    }

    let marks: [JumpEventMark]
    var intervals: [Interval] {
        zip(marks, marks.dropFirst()).compactMap { start, end in
            guard start.ptsUs < end.ptsUs else { return nil }
            switch (start.kind, end.kind) {
            case (.movementStart, .takeoff), (.initialContact, .takeoff), (.takeoff, .landing):
                return Interval(kind: start.kind, start: start.ptsUs, end: end.ptsUs)
            default: return nil
            }
        }
    }

    init(events: [JumpEventMark]) {
        marks = events.sorted { $0.ptsUs < $1.ptsUs }
    }

    static func snap(_ ptsUs: Int64, times: [Int64]) -> Int64 {
        guard let index = FrameNavigation.nearestIndex(ptsUs: ptsUs, frameTimesUs: times) else { return ptsUs }
        return times[index]
    }

    static func fallbackSeekPtsUs(for ptsUs: Int64) -> Int64 {
        ptsUs > 0 ? ptsUs + 1 : 0
    }

    static func startPtsUs(times: [Int64]) -> Int64 {
        times.first ?? 0
    }

    static func isAtEnd(ptsUs: Int64, durationUs: Int64, times: [Int64]) -> Bool {
        guard durationUs > 0 else { return false }
        let endPts = times.last ?? durationUs
        guard endPts > 0 else { return false }
        let endToleranceUs: Int64 = {
            guard times.count >= 2 else { return 50_000 }
            let lastStep = max(times[times.count - 1] - times[times.count - 2], 15_000)
            return max(lastStep + 5_000, 50_000)
        }()
        if endPts <= endToleranceUs {
            return ptsUs >= endPts
        }
        return ptsUs >= endPts - endToleranceUs
    }

    func activeMark(at ptsUs: Int64, times: [Int64]) -> JumpEventMark? {
        if let exact = marks.first(where: { $0.ptsUs == ptsUs }) {
            return exact
        }
        guard !times.isEmpty,
              let currentIndex = FrameNavigation.nearestIndex(ptsUs: ptsUs, frameTimesUs: times) else {
            return nil
        }
        return marks
            .filter { FrameNavigation.nearestIndex(ptsUs: $0.ptsUs, frameTimesUs: times) == currentIndex }
            .min { abs(Double($0.ptsUs) - Double(ptsUs)) < abs(Double($1.ptsUs) - Double(ptsUs)) }
    }

    func activeInterval(at ptsUs: Int64) -> Interval? {
        intervals.first { ptsUs > $0.start && ptsUs < $0.end }
    }
}
