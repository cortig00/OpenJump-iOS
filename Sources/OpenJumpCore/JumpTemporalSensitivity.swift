import Foundation

/// Direction in which one marker is displaced by exactly one indexed frame.
/// Pure Swift port of the Android `TemporalShift` enum.
public enum TemporalShift: String, Equatable, Sendable {
    case previous
    case next
}

/// One attempted single-marker displacement (whether or not it ends up
/// contributing to a range).
public struct TemporalPerturbation: Equatable, Sendable {
    public let eventKind: JumpEventKind
    public let shift: TemporalShift
    public let fromPtsUs: Int64
    public let toPtsUs: Int64

    public init(eventKind: JumpEventKind, shift: TemporalShift, fromPtsUs: Int64, toPtsUs: Int64) {
        self.eventKind = eventKind
        self.shift = shift
        self.fromPtsUs = fromPtsUs
        self.toPtsUs = toPtsUs
    }
}

/// Observed range of one direct metric across the valid one-frame
/// perturbations of the base draft (base value included).
public struct TemporalMetricRange: Equatable, Sendable {
    public let key: String
    public let unit: String
    public let base: Double
    public let minimum: Double
    public let maximum: Double
    public let contributingVariants: [TemporalPerturbation]

    public init(
        key: String,
        unit: String,
        base: Double,
        minimum: Double,
        maximum: Double,
        contributingVariants: [TemporalPerturbation]
    ) {
        self.key = key
        self.unit = unit
        self.base = base
        self.minimum = minimum
        self.maximum = maximum
        self.contributingVariants = contributingVariants
    }
}

public struct TemporalSensitivityResult: Equatable, Sendable {
    public let protocolKey: SavedProtocol
    public let validVariants: [TemporalPerturbation]
    public let ranges: [TemporalMetricRange]

    public init(
        protocolKey: SavedProtocol,
        validVariants: [TemporalPerturbation],
        ranges: [TemporalMetricRange]
    ) {
        self.protocolKey = protocolKey
        self.validVariants = validVariants
        self.ranges = ranges
    }
}

/// Recalculates direct jump metrics after moving exactly one marker by one
/// indexed frame. Pure Swift port of
/// `com.openjump.app.math.JumpTemporalSensitivity`: perturbations are never
/// combined, estimates are never published, and `DISTANCE*` /
/// `ASYMMETRY_PERCENT` metrics are excluded.
///
/// Neighbor handling (documented choice): the candidate draft's perturbed
/// `JumpEventMark` gets its `previousPtsUs`/`nextPtsUs` rebuilt coherently
/// (nearest sequence event's PTS, the original PTS at a sequence edge, or
/// nil at frame 0 / the last frame) because `TemporalJumpDraft.validate()`
/// checks those fields against the moved frame and would otherwise discard
/// valid border perturbations. The engine only consumes `ptsUs`, so the
/// rebuilt far-side neighbor never changes a metric; any candidate that
/// still fails strict validation (frame/PTS ordering included) is discarded
/// whole without affecting the remaining variants.
public enum JumpTemporalSensitivity {

    private static let estimateKeys: Set<String> = [
        "ESTIMATED_PEAK_POWER_SAYERS_W",
        "ESTIMATED_RELATIVE_PEAK_POWER_SAYERS_W_PER_KG",
        "ESTIMATED_POTENTIAL_ENERGY_J",
        "ESTIMATED_TAKEOFF_KINETIC_ENERGY_J",
        "ESTIMATED_TAKEOFF_MOMENTUM_KG_MPS",
        "RELATIVE_JUMP_HEIGHT_PERCENT",
        "RELATIVE_HORIZONTAL_DISTANCE_PERCENT",
    ]

    public static func compute(draft: TemporalJumpDraft) -> TemporalSensitivityResult? {
        guard TemporalJumpDraft.supportedProtocols.contains(draft.protocolKey) else { return nil }
        do {
            try draft.validate()
        } catch {
            return nil
        }

        guard let base = try? TemporalJumpEngine.calculate(draft: draft) else { return nil }
        let baseDirect = base.filter { !isExcluded($0) }
        guard !baseDirect.isEmpty else { return nil }

        var valid: [(perturbation: TemporalPerturbation, metrics: [SavedMetric])] = []

        for (index, event) in draft.events.enumerated() {
            var attempts: [(shift: TemporalShift, newFrameIndex: Int, newPtsUs: Int64)] = []
            if event.frameIndex > 0,
               let previousPtsUs = event.previousPtsUs,
               previousPtsUs >= draft.sourceOriginUs,
               previousPtsUs < event.ptsUs {
                attempts.append((.previous, event.frameIndex - 1, previousPtsUs))
            }
            if event.frameIndex + 1 < draft.sourceFrameCount,
               let nextPtsUs = event.nextPtsUs,
               nextPtsUs > event.ptsUs {
                attempts.append((.next, event.frameIndex + 1, nextPtsUs))
            }

            for attempt in attempts {
                guard let mark = perturbedMark(
                    draft: draft,
                    index: index,
                    newFrameIndex: attempt.newFrameIndex,
                    newPtsUs: attempt.newPtsUs,
                    shift: attempt.shift
                ) else { continue }

                var variantDraft = draft
                variantDraft.events[index] = mark
                guard let variantMetrics = try? TemporalJumpEngine.calculate(draft: variantDraft),
                      sameDirectMetricSet(baseDirect, variantMetrics) else {
                    continue
                }
                valid.append((
                    perturbation: TemporalPerturbation(
                        eventKind: event.kind,
                        shift: attempt.shift,
                        fromPtsUs: event.ptsUs,
                        toPtsUs: attempt.newPtsUs
                    ),
                    metrics: variantMetrics
                ))
            }
        }
        guard !valid.isEmpty else { return nil }

        var ranges: [TemporalMetricRange] = []
        for baseMetric in baseDirect {
            var values: [Double] = []
            var complete = true
            for variant in valid {
                guard let metric = variant.metrics.first(where: {
                    $0.key == baseMetric.key && $0.ordinal == baseMetric.ordinal && $0.unit == baseMetric.unit
                }) else {
                    complete = false
                    break
                }
                values.append(metric.value)
            }
            guard complete else { continue }

            let allValues = values + [baseMetric.value]
            guard let minimum = allValues.min(), let maximum = allValues.max(),
                  minimum < maximum else { continue }

            ranges.append(TemporalMetricRange(
                key: baseMetric.key,
                unit: baseMetric.unit,
                base: baseMetric.value,
                minimum: minimum,
                maximum: maximum,
                contributingVariants: valid.enumerated().compactMap { offset, variant in
                    values[offset] == minimum || values[offset] == maximum
                        ? variant.perturbation
                        : nil
                }
            ))
        }
        guard !ranges.isEmpty else { return nil }

        return TemporalSensitivityResult(
            protocolKey: draft.protocolKey,
            validVariants: valid.map(\.perturbation),
            ranges: ranges
        )
    }

    private static func isExcluded(_ metric: SavedMetric) -> Bool {
        estimateKeys.contains(metric.key)
            || metric.key.hasPrefix("DISTANCE")
            || metric.key == "ASYMMETRY_PERCENT"
    }

    private static func sameDirectMetricSet(_ expected: [SavedMetric], _ actual: [SavedMetric]) -> Bool {
        let values = actual.filter { !isExcluded($0) }
        guard values.count == expected.count else { return false }
        return expected.allSatisfy { expectedMetric in
            let matches = values.filter {
                $0.key == expectedMetric.key && $0.ordinal == expectedMetric.ordinal
            }
            guard matches.count == 1, let match = matches.first else { return false }
            return match.unit == expectedMetric.unit && match.value.isFinite
        }
    }

    /// Builds the perturbed mark with coherently rebuilt neighbors; returns
    /// nil only when an extrapolated far-side neighbor would overflow.
    private static func perturbedMark(
        draft: TemporalJumpDraft,
        index: Int,
        newFrameIndex: Int,
        newPtsUs: Int64,
        shift: TemporalShift
    ) -> JumpEventMark? {
        let event = draft.events[index]
        let lastFrameIndex = draft.sourceFrameCount - 1

        let previousPtsUs: Int64?
        if newFrameIndex == 0 {
            previousPtsUs = nil
        } else if index > 0 {
            previousPtsUs = draft.events[index - 1].ptsUs
        } else if shift == .next {
            // The frame before the new one is the event's original frame.
            previousPtsUs = event.ptsUs
        } else {
            // First sequence event moving away from frame 0: the true
            // previous frame is not recorded in the draft; the origin is
            // the only known lower-bound PTS.
            previousPtsUs = draft.sourceOriginUs
        }

        let nextPtsUs: Int64?
        if newFrameIndex == lastFrameIndex {
            nextPtsUs = nil
        } else if index + 1 < draft.events.count {
            nextPtsUs = draft.events[index + 1].ptsUs
        } else if shift == .previous {
            // The frame after the new one is the event's original frame.
            nextPtsUs = event.ptsUs
        } else {
            // Last sequence event moving towards the end of the source: no
            // recorded frame follows, so extrapolate the same one-frame
            // step. Validation only requires a greater PTS, and the engine
            // never reads this field.
            let (step, stepOverflow) = newPtsUs.subtractingReportingOverflow(event.ptsUs)
            let (candidate, addOverflow) = newPtsUs.addingReportingOverflow(step)
            guard !stepOverflow, !addOverflow else { return nil }
            nextPtsUs = candidate
        }

        return JumpEventMark(
            kind: event.kind,
            frameIndex: newFrameIndex,
            ptsUs: newPtsUs,
            previousPtsUs: previousPtsUs,
            nextPtsUs: nextPtsUs
        )
    }
}
