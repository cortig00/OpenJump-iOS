import Foundation

/// Chart time-series builder (Slice 9B), ported from Kotlin
/// `EncoderTimeSeriesBuilder`: validated repetition slices split into
/// continuous segments at gaps (non-contiguous frames, PTS gaps beyond
/// 1.5× median cadence, tracking loss, missing observations/values), with
/// eccentric/concentric phase bands. Malformed historical data yields
/// `.unavailable`, never a crash.
public enum EncoderSeriesKind: String, CaseIterable, Codable, Sendable {
    case position = "POSITION"
    case velocity = "VELOCITY"
}

public enum GapReason: String, CaseIterable, Codable, Sendable {
    case missingObservation = "MISSING_OBSERVATION"
    case trackingLost = "TRACKING_LOST"
    case ptsGap = "PTS_GAP"
    case nonContiguousFrame = "NON_CONTIGUOUS_FRAME"
    case missingValue = "MISSING_VALUE"
}

public enum PhaseKind: String, CaseIterable, Codable, Sendable {
    case eccentric = "ECCENTRIC"
    case concentric = "CONCENTRIC"
    case none = "NONE"
}

public struct EncoderTimePoint: Equatable, Sendable {
    public let ordinal: Int
    public let frame: Int
    public let sourcePts: Int64
    public let elapsedPhysical: Int64
    public let value: Double
    public let trackingStatus: TrackingStatus
    public let phase: PhaseKind
    public init(ordinal: Int, frame: Int, sourcePts: Int64, elapsedPhysical: Int64,
                value: Double, trackingStatus: TrackingStatus, phase: PhaseKind) {
        self.ordinal = ordinal; self.frame = frame; self.sourcePts = sourcePts
        self.elapsedPhysical = elapsedPhysical; self.value = value
        self.trackingStatus = trackingStatus; self.phase = phase
    }
}

public struct EncoderTimeSegment: Equatable, Sendable {
    public let points: [EncoderTimePoint]
    public init(points: [EncoderTimePoint]) {
        precondition(!points.isEmpty)
        self.points = points
    }
}

public struct EncoderTimeGap: Equatable, Sendable {
    public let fromOrdinal: Int
    public let toOrdinal: Int
    public let reason: GapReason
    public init(fromOrdinal: Int, toOrdinal: Int, reason: GapReason) {
        self.fromOrdinal = fromOrdinal; self.toOrdinal = toOrdinal; self.reason = reason
    }
}

public struct EncoderPhaseBand: Equatable, Sendable {
    public let phase: PhaseKind
    public let startElapsedPhysical: Int64
    public let endElapsedPhysical: Int64
    public let label: String
    public let pattern: String
}

public struct RepetitionTimeSeries: Equatable, Sendable {
    public let repetitionOrdinal: Int
    public let kind: EncoderSeriesKind
    public let segments: [EncoderTimeSegment]
    public let gaps: [EncoderTimeGap]
    public let phaseBands: [EncoderPhaseBand]
    public let quality: RepetitionQuality
    public var points: [EncoderTimePoint] { segments.flatMap(\.points) }
}

public enum TimeSeriesUnavailableReason: String, CaseIterable, Codable, Sendable {
    case unknownTimebase = "UNKNOWN_TIMEBASE"
    case physicalTimeUnavailable = "PHYSICAL_TIME_UNAVAILABLE"
    case malformedData = "MALFORMED_DATA"
    case noPoints = "NO_POINTS"
}

public enum EncoderTimeSeriesResult: Equatable, Sendable {
    case available(RepetitionTimeSeries)
    case unavailable(TimeSeriesUnavailableReason, String?)
}

private struct TimeSeriesBuildError: Error {
    let reason: TimeSeriesUnavailableReason
    let detail: String
}

public enum EncoderTimeSeriesBuilder {
    public static func build(
        analysis: EncoderAnalysis,
        repetition: EncoderRepetition,
        kind: EncoderSeriesKind
    ) -> EncoderTimeSeriesResult {
        do {
            return .available(try buildChecked(analysis: analysis, repetition: repetition, kind: kind))
        } catch let error as TimeSeriesBuildError {
            return .unavailable(error.reason, error.detail)
        } catch {
            return .unavailable(.malformedData, "\(error)")
        }
    }

    private static func buildChecked(
        analysis: EncoderAnalysis,
        repetition: EncoderRepetition,
        kind: EncoderSeriesKind
    ) throws -> RepetitionTimeSeries {
        let samples = analysis.samples
        if samples.isEmpty {
            throw TimeSeriesBuildError(reason: .noPoints, detail: "No Encoder samples")
        }
        if samples.indices.contains(where: { samples[$0].ordinal != $0 }) {
            throw TimeSeriesBuildError(reason: .malformedData, detail: "Sample ordinals are not contiguous")
        }
        if samples.contains(where: { $0.frameIndex < 0 || $0.sourcePtsUs < 0 || ($0.gapBeforeUs ?? 0) < 0 })
            || zip(samples, samples.dropFirst()).contains(where: { $0.sourcePtsUs >= $1.sourcePtsUs || $0.frameIndex >= $1.frameIndex }) {
            throw TimeSeriesBuildError(reason: .malformedData, detail: "Sample PTS, gaps or frames are invalid")
        }
        if samples.contains(where: { ($0.physicalTimeUs ?? 0) < 0 && $0.physicalTimeUs != nil }) {
            throw TimeSeriesBuildError(reason: .malformedData, detail: "Physical time is invalid")
        }
        if !analysis.timingDecision.isReliable {
            throw TimeSeriesBuildError(reason: .unknownTimebase, detail: "Physical time is unavailable")
        }
        let knownPhysicalTimes = samples.compactMap(\.physicalTimeUs)
        if zip(knownPhysicalTimes, knownPhysicalTimes.dropFirst()).contains(where: { $0 >= $1 }) {
            throw TimeSeriesBuildError(reason: .physicalTimeUnavailable, detail: "Physical time is not strictly increasing")
        }
        try validateRepetition(exercise: analysis.setup.exercise, repetition: repetition, size: samples.count)
        let selected = Array(samples[repetition.startSample...repetition.endSample])
        if selected.contains(where: { $0.physicalTimeUs == nil }) {
            throw TimeSeriesBuildError(reason: .physicalTimeUnavailable, detail: "Physical time is unavailable")
        }
        if zip(selected, selected.dropFirst()).contains(where: { ($0.physicalTimeUs ?? 0) >= ($1.physicalTimeUs ?? 0) }) {
            throw TimeSeriesBuildError(reason: .physicalTimeUnavailable, detail: "Physical time is not strictly increasing")
        }

        func value(of sample: EncoderSample) -> Double? {
            kind == .position ? sample.smoothedMetricPoint?.y : sample.velocityYMps
        }
        let cadenceDeltas: [Int64] = zip(selected, selected.dropFirst()).map { prev, cur in
            cur.gapBeforeUs ?? max(cur.physicalTimeUs! - prev.physicalTimeUs!, 0)
        }
        let cadenceMedian = medianLongAsDouble(cadenceDeltas)
        let threshold = (cadenceMedian ?? Double.infinity) * 1.5
        let firstPhysical = selected[0].physicalTimeUs!
        var gaps: [EncoderTimeGap] = []
        var segments: [EncoderTimeSegment] = []
        var current: [EncoderTimePoint] = []

        func close() {
            if !current.isEmpty { segments.append(EncoderTimeSegment(points: current)) }
            current = []
        }

        for (index, sample) in selected.enumerated() {
            let phase = phaseOf(sample.ordinal, repetition: repetition)
            let sampleValue = value(of: sample)
            let previousValue = index > 0 ? value(of: selected[index - 1]) : nil
            var reason: GapReason?
            if index > 0 {
                reason = gapReason(
                    previous: selected[index - 1], current: sample,
                    previousValue: previousValue, value: sampleValue,
                    gapBeforeUs: sample.gapBeforeUs ?? (sample.physicalTimeUs! - selected[index - 1].physicalTimeUs!),
                    threshold: threshold
                )
            }
            if let reason {
                gaps.append(EncoderTimeGap(fromOrdinal: selected[index - 1].ordinal, toOrdinal: sample.ordinal, reason: reason))
                close()
            }
            if sample.trackingStatus != .lost && sample.observationKind != .missing && sampleValue != nil {
                current.append(EncoderTimePoint(
                    ordinal: sample.ordinal, frame: sample.frameIndex,
                    sourcePts: sample.sourcePtsUs,
                    elapsedPhysical: sample.physicalTimeUs! - firstPhysical,
                    value: sampleValue!, trackingStatus: sample.trackingStatus, phase: phase
                ))
            } else if reason == nil && index > 0 {
                let missingReason: GapReason = sample.trackingStatus == .lost
                    ? .trackingLost
                    : (sample.observationKind == .missing ? .missingObservation : .missingValue)
                gaps.append(EncoderTimeGap(fromOrdinal: selected[index - 1].ordinal, toOrdinal: sample.ordinal, reason: missingReason))
                close()
            }
        }
        close()
        if segments.isEmpty {
            throw TimeSeriesBuildError(reason: .noPoints, detail: "No values for Encoder time series")
        }
        var bands: [EncoderPhaseBand] = []
        if let band = phaseBand(repetition.eccentricPhase, selected: selected, firstPhysical: firstPhysical, kind: .eccentric, label: "eccentric", pattern: "////") {
            bands.append(band)
        }
        if let band = phaseBand(repetition.concentricPhase, selected: selected, firstPhysical: firstPhysical, kind: .concentric, label: "concentric", pattern: "\\\\") {
            bands.append(band)
        }
        bands.sort { $0.startElapsedPhysical < $1.startElapsedPhysical }
        return RepetitionTimeSeries(
            repetitionOrdinal: repetition.ordinal, kind: kind,
            segments: segments, gaps: gaps, phaseBands: bands, quality: repetition.quality
        )
    }

    private static func validateRepetition(exercise: EncoderExercise, repetition: EncoderRepetition, size: Int) throws {
        func malformed(_ message: String) -> TimeSeriesBuildError {
            TimeSeriesBuildError(reason: .malformedData, detail: message)
        }
        if repetition.startSample < 0 || repetition.endSample < repetition.startSample || repetition.endSample >= size {
            throw malformed("Repetition bounds are invalid")
        }
        for (phase, name) in [(repetition.eccentricPhase, "eccentric phase"), (repetition.concentricPhase, "concentric phase")] {
            if phase.startSample < 0 || phase.startSample >= size || phase.endSample < 0 || phase.endSample >= size || phase.startSample > phase.endSample {
                throw malformed("\(name) is outside the sample range")
            }
            if phase.startSample < repetition.startSample || phase.endSample > repetition.endSample {
                throw malformed("Phase is outside repetition")
            }
        }
        if repetition.eccentricPhase.direction != .down || repetition.concentricPhase.direction != .up {
            throw malformed("Phase directions are invalid")
        }
        let ordered = exercise.eccentricFirst
            ? repetition.eccentricPhase.endSample < repetition.concentricPhase.startSample
            : repetition.concentricPhase.endSample < repetition.eccentricPhase.startSample
        if !ordered { throw malformed("Phases overlap or are out of exercise order") }
    }

    private static func phaseOf(_ index: Int, repetition: EncoderRepetition) -> PhaseKind {
        if index >= repetition.eccentricPhase.startSample && index <= repetition.eccentricPhase.endSample { return .eccentric }
        if index >= repetition.concentricPhase.startSample && index <= repetition.concentricPhase.endSample { return .concentric }
        return .none
    }

    private static func phaseBand(
        _ phase: MovementPhase, selected: [EncoderSample], firstPhysical: Int64,
        kind: PhaseKind, label: String, pattern: String
    ) -> EncoderPhaseBand? {
        let base = selected[0].ordinal
        guard let startSample = selected.first(where: { $0.ordinal == phase.startSample }),
              let endSample = selected.first(where: { $0.ordinal == phase.endSample }),
              let startTime = startSample.physicalTimeUs, let endTime = endSample.physicalTimeUs else { return nil }
        _ = base
        return EncoderPhaseBand(
            phase: kind,
            startElapsedPhysical: startTime - firstPhysical,
            endElapsedPhysical: endTime - firstPhysical,
            label: label, pattern: pattern
        )
    }

    private static func gapReason(
        previous: EncoderSample, current: EncoderSample,
        previousValue: Double?, value: Double?, gapBeforeUs: Int64, threshold: Double
    ) -> GapReason? {
        if previous.frameIndex + 1 != current.frameIndex { return .nonContiguousFrame }
        if Double(gapBeforeUs) > threshold { return .ptsGap }
        if current.trackingStatus == .lost || previous.trackingStatus == .lost { return .trackingLost }
        if current.observationKind == .missing || previous.observationKind == .missing { return .missingObservation }
        if previousValue == nil || value == nil { return .missingValue }
        return nil
    }

    private static func medianLongAsDouble(_ values: [Int64]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? Double(sorted[mid]) : Double(sorted[mid - 1] + sorted[mid]) / 2.0
    }
}

/// XY trajectory segments mirroring the time-series breaks (Kotlin
/// `encoderTrajectorySegments`), available without a reliable timebase.
public func encoderTrajectorySegments(
    analysis: EncoderAnalysis,
    repetition: EncoderRepetition?
) -> [[MetricPoint]] {
    let all = analysis.samples
    let range: Range<Int>
    if let repetition {
        guard repetition.startSample >= 0, repetition.endSample < all.count,
              repetition.startSample <= repetition.endSample else { return [] }
        range = repetition.startSample..<(repetition.endSample + 1)
    } else {
        range = 0..<all.count
    }
    let selected = Array(all[range])
    let deltas: [Double] = zip(selected, selected.dropFirst()).map { prev, cur in
        Double(cur.gapBeforeUs ?? (cur.sourcePtsUs - prev.sourcePtsUs))
    }
    let sortedDeltas = deltas.sorted()
    let median: Double
    if sortedDeltas.isEmpty {
        median = .infinity
    } else if sortedDeltas.count % 2 == 1 {
        median = sortedDeltas[sortedDeltas.count / 2]
    } else {
        median = (sortedDeltas[sortedDeltas.count / 2 - 1] + sortedDeltas[sortedDeltas.count / 2]) / 2.0
    }
    let threshold = median * 1.5
    var result: [[MetricPoint]] = []
    var current: [MetricPoint] = []
    func close() {
        if !current.isEmpty { result.append(current) }
        current = []
    }
    for (index, sample) in selected.enumerated() {
        let point = sample.smoothedMetricPoint ?? sample.rawMetricPoint
        var cut = false
        if index > 0 {
            let previous = selected[index - 1]
            let gap = sample.gapBeforeUs ?? (sample.sourcePtsUs - previous.sourcePtsUs)
            cut = previous.frameIndex + 1 != sample.frameIndex
                || Double(gap) > threshold
                || previous.trackingStatus == .lost || sample.trackingStatus == .lost
                || previous.observationKind == .missing || sample.observationKind == .missing
                || point == nil
        }
        if cut { close() }
        if sample.trackingStatus != .lost && sample.observationKind != .missing && point != nil {
            current.append(point!)
        } else {
            close()
        }
    }
    close()
    return result
}

/// Nearest time point by elapsed physical time; ties resolve to the
/// earlier point (Kotlin `nearestTimePoint`).
public func nearestTimePoint(points: [EncoderTimePoint], elapsedPhysicalUs: Int64) -> EncoderTimePoint? {
    points.min {
        let da = abs($0.elapsedPhysical - elapsedPhysicalUs)
        let db = abs($1.elapsedPhysical - elapsedPhysicalUs)
        if da != db { return da < db }
        // Tie: earlier point wins (the one at-or-before the target).
        return $0.elapsedPhysical <= elapsedPhysicalUs && $1.elapsedPhysical > elapsedPhysicalUs
    }
}
