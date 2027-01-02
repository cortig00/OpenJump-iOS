import Foundation

/// Deterministic presentation catalog for Encoder `QualityReason` values.
/// A reason explains why a repetition is uncertain or invalid (or still valid
/// with caveats); the app maps `localizationKey` to its localized label.
public extension QualityReason {
    /// Stable display order (declaration order in the domain enum).
    var displayOrder: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }

    /// Localization key for the reason label.
    var localizationKey: String {
        switch self {
        case .unreliableTime: return "encoder.reason.unreliableTime"
        case .incompletePhase: return "encoder.reason.incompletePhase"
        case .trackingLost: return "encoder.reason.trackingLost"
        case .uncertainTracking: return "encoder.reason.uncertainTracking"
        case .lowConfidence: return "encoder.reason.lowConfidence"
        case .ptsGap: return "encoder.reason.ptsGap"
        case .turnaroundGap: return "encoder.reason.turnaroundGap"
        case .insufficientSamplingRate: return "encoder.reason.insufficientSamplingRate"
        case .discontinuity: return "encoder.reason.discontinuity"
        case .romOutlier: return "encoder.reason.romOutlier"
        }
    }

    /// Whether this reason points at a structural failure (tracking, timing or
    /// phase data) versus a confidence/pose caveat. The UI uses it to pick the
    /// warning-triangle vs info icon; the repetition's own `quality` remains
    /// authoritative. `.unreliableTime` and `.incompletePhase` are classified
    /// structurally even though Core currently does not synthesize them for
    /// saved repetitions (imported/future data may carry them).
    var isStructuralFailure: Bool {
        switch self {
        case .unreliableTime, .incompletePhase, .trackingLost, .ptsGap,
             .turnaroundGap, .insufficientSamplingRate, .discontinuity:
            return true
        case .uncertainTracking, .lowConfidence, .romOutlier:
            return false
        }
    }
}

public enum EncoderQualityReasonCatalog {
    /// Sorted, duplicate-free reasons for a stored repetition.
    public static func sortedReasons(for repetition: SavedEncoderRepetition) -> [QualityReason] {
        repetition.reasons.sorted { $0.displayOrder < $1.displayOrder }
    }

    /// Sorted, duplicate-free reasons for a live repetition.
    public static func sortedReasons(for repetition: EncoderRepetition) -> [QualityReason] {
        repetition.reasons.sorted { $0.displayOrder < $1.displayOrder }
    }

    /// Sorted localization keys for a stored repetition.
    public static func localizationKeys(for repetition: SavedEncoderRepetition) -> [String] {
        sortedReasons(for: repetition).map(\.localizationKey)
    }

    /// Count of stored repetitions carrying each reason, ordered by the
    /// catalog. Only non-zero entries are returned.
    public static func reasonCounts(for repetitions: [SavedEncoderRepetition]) -> [(reason: QualityReason, count: Int)] {
        var counts: [QualityReason: Int] = [:]
        for rep in repetitions {
            for reason in rep.reasons {
                counts[reason, default: 0] += 1
            }
        }
        return QualityReason.allCases.compactMap { reason in
            guard let count = counts[reason], count > 0 else { return nil }
            return (reason, count)
        }
    }

    /// All reasons present across repetitions grouped by quality class in
    /// valid → uncertain → invalid order, preserving catalog order inside each.
    public static func reasonsByQuality(
        for repetitions: [SavedEncoderRepetition]
    ) -> [(quality: RepetitionQuality, reasons: [QualityReason])] {
        let order: [RepetitionQuality] = [.valid, .uncertain, .invalid]
        return order.compactMap { quality in
            var seen = Set<QualityReason>()
            for rep in repetitions where rep.quality == quality {
                for reason in rep.reasons { seen.insert(reason) }
            }
            let sorted = seen.sorted { $0.displayOrder < $1.displayOrder }
            return sorted.isEmpty ? nil : (quality, sorted)
        }
    }
}
