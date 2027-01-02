import Foundation

/// Display-only phase structure for one temporal jump measurement.
///
/// Mirrors the Android `TimelineUiModel`: the phases are reconstructed only
/// from already-marked event timestamps and are never persisted, recalculated
/// into metrics, or treated as physical-clock validation. Countermovement
/// protocols include the preparation phase only when a movement-start mark is
/// present; SJ has a single flight phase and therefore no timeline card.
public enum JumpPhaseKind: String, Equatable, Sendable, CaseIterable {
    case preparation
    case contact
    case flight
}

public struct JumpPhaseSegment: Equatable, Sendable {
    public let kind: JumpPhaseKind
    public let durationUs: Int64

    public init(kind: JumpPhaseKind, durationUs: Int64) {
        self.kind = kind
        self.durationUs = durationUs
    }
}

public struct JumpPhaseTimeline: Equatable, Sendable {
    public let segments: [JumpPhaseSegment]
    public let totalDurationUs: Int64

    public init(segments: [JumpPhaseSegment], totalDurationUs: Int64) {
        self.segments = segments
        self.totalDurationUs = totalDurationUs
    }

    /// Android hides the timeline when it would only repeat one phase
    /// (pure flight or missing preparation/contact).
    public var isDisplayable: Bool { segments.count >= 2 }

    /// Builds the ordered phase list from marked source timestamps.
    ///
    /// Returns nil for unsupported protocols, missing required marks,
    /// duplicate event kinds, non-numeric/negative timestamps, or
    /// non-increasing event times. No values are invented or clamped.
    public static func make(protocolKey: SavedProtocol, events: [JumpEventMark]) -> JumpPhaseTimeline? {
        var marks: [JumpEventKind: JumpEventMark] = [:]
        for event in events {
            guard event.ptsUs >= 0, marks[event.kind] == nil else { return nil }
            marks[event.kind] = event
        }

        let points: [(JumpPhaseKind?, Int64)]
        switch protocolKey {
        case .cmj, .abalakov, .unilateral:
            guard let takeoff = marks[.takeoff], let landing = marks[.landing] else { return nil }
            if let start = marks[.movementStart] {
                points = [(.preparation, start.ptsUs), (.flight, takeoff.ptsUs), (nil, landing.ptsUs)]
            } else {
                points = [(.flight, takeoff.ptsUs), (nil, landing.ptsUs)]
            }
        case .sj:
            guard let takeoff = marks[.takeoff], let landing = marks[.landing] else { return nil }
            points = [(.flight, takeoff.ptsUs), (nil, landing.ptsUs)]
        case .dropJump:
            guard let contact = marks[.initialContact], let takeoff = marks[.takeoff],
                  let landing = marks[.landing] else { return nil }
            points = [(.contact, contact.ptsUs), (.flight, takeoff.ptsUs), (nil, landing.ptsUs)]
        default:
            return nil
        }

        var segments: [JumpPhaseSegment] = []
        var total: Int64 = 0
        for index in 0..<(points.count - 1) {
            guard let kind = points[index].0, points[index + 1].1 > points[index].1 else { return nil }
            let (duration, overflow) = points[index + 1].1.subtractingReportingOverflow(points[index].1)
            guard !overflow, duration > 0 else { return nil }
            let (sum, sumOverflow) = total.addingReportingOverflow(duration)
            guard !sumOverflow else { return nil }
            total = sum
            segments.append(JumpPhaseSegment(kind: kind, durationUs: duration))
        }
        guard !segments.isEmpty, total > 0 else { return nil }
        return JumpPhaseTimeline(segments: segments, totalDurationUs: total)
    }
}
