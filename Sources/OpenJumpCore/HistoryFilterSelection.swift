import Foundation

/// High-level analysis family for unified history filtering (P3-4).
/// `mobility` groups manual mobility evaluations with video angle analyses
/// ("Mobility and technique"), mirroring Android's HistoryFamily.ANGLE.
public enum HistoryFamily: String, CaseIterable, Equatable, Sendable {
    case all
    case jumps
    case encoder
    case mobility
}

/// Measurement method for unified history filtering (P3-4):
/// `manual` = manually entered mobility evaluations, `video` = video angle
/// analyses. Mirrors Android's HistoryMethod.
public enum HistoryMethod: String, CaseIterable, Equatable, Sendable {
    case manual
    case video
}

/// Pure, app-independent filter semantics for unified history:
/// - Family restricts source types: jumps (+ FVP assessments), encoder
///   sessions, or mobility evaluations + angle analyses.
/// - Region restricts to mobility evaluations with at least one reading in a
///   `MobilityRegion`; it also excludes angles/jumps/encoder/FVP (Android
///   mobility-only behavior). Video method drops region (angles have no
///   region).
/// - Method manual restricts to manual mobility evaluations; video restricts
///   to angle analyses; nil allows both.
/// - Jumps/encoder never participate in region/method filtering; those
///   dimensions are normalized away for those families.
public struct HistoryFilterSelection: Equatable, Sendable {
    public var family: HistoryFamily
    public var region: MobilityRegion?
    public var method: HistoryMethod?

    public init(
        family: HistoryFamily = .all,
        region: MobilityRegion? = nil,
        method: HistoryMethod? = nil
    ) {
        self.family = family
        self.region = region
        self.method = method
    }

    /// Clears dimensions that do not apply to the chosen family/method:
    /// jumps/encoder drop region+method; video method drops region.
    public var normalized: HistoryFilterSelection {
        var result = self
        if result.family != .all && result.family != .mobility {
            result.region = nil
            result.method = nil
        }
        if result.method == .video {
            result.region = nil
        }
        return result
    }

    public var includesJumps: Bool {
        let n = normalized
        return (n.family == .all || n.family == .jumps)
            && n.region == nil && n.method == nil
    }

    /// Force-velocity assessments are grouped under the Jumps family and
    /// follow the same exclusions as jumps.
    public var includesFVP: Bool { includesJumps }

    public var includesEncoder: Bool {
        let n = normalized
        return (n.family == .all || n.family == .encoder)
            && n.region == nil && n.method == nil
    }

    /// Whether manual mobility evaluations can appear (before region matching).
    public var includesMobility: Bool {
        let n = normalized
        guard n.family == .all || n.family == .mobility else { return false }
        return n.method != .video
    }

    /// Whether video angle analyses can appear. Region never applies to
    /// angles; manual method excludes them.
    public var includesAngles: Bool {
        let n = normalized
        guard n.family == .all || n.family == .mobility else { return false }
        return n.region == nil && n.method != .manual
    }

    /// Region/method/date-agnostic acceptance for one mobility evaluation:
    /// family, method and region must all accept; readings are never changed.
    public func acceptsMobility(_ evaluation: SavedMobilityEvaluation) -> Bool {
        let n = normalized
        guard n.family == .all || n.family == .mobility, n.method != .video else {
            return false
        }
        guard let region = n.region else { return true }
        return evaluation.readings.contains { $0.test.region == region }
    }

    public func acceptsAngle(_ analysis: SavedAngleAnalysis) -> Bool {
        _ = analysis
        return includesAngles
    }
}
