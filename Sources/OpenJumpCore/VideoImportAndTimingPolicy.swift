import Foundation

/// Pure track-timing policy for distinguishing genuine slow-motion / speed
/// edits from container timescale rounding (e.g. Android `MediaMuxer` writing
/// `mvhd` at 10000 Hz while `mdhd` runs at 90000 Hz).
public enum VideoTrackTimingPolicy {
    public static let baseRoundingToleranceSeconds = 0.002
    public static let maxRoundingToleranceSeconds = 0.005
    public static let maxRelativeRateDrift = 0.01

    /// Returns `true` when the segment's source and target durations indicate
    /// genuine retiming (or invalid input — fail closed). Returns `false` when
    /// the durations match exactly or differ only within container timescale
    /// quantization tolerance and relative rate drift bounds.
    public static func isRetimedSegment(
        sourceSeconds: Double,
        targetSeconds: Double,
        minTimescale: Int32
    ) -> Bool {
        guard sourceSeconds.isFinite, targetSeconds.isFinite,
              sourceSeconds > 0, targetSeconds > 0,
              minTimescale > 0 else {
            return true
        }
        let diff = abs(targetSeconds - sourceSeconds)
        if diff == 0 {
            return false
        }
        let tickTolerance = min(
            maxRoundingToleranceSeconds,
            max(baseRoundingToleranceSeconds, 1.5 / Double(minTimescale))
        )
        let ratio = targetSeconds / sourceSeconds
        return !(diff <= tickTolerance && abs(ratio - 1.0) <= maxRelativeRateDrift)
    }
}

/// Pure transfer-representation selection policy for `PhotosPickerItem`.
public enum VideoImportPolicy {
    public enum PreferredMovieTransferKind: Equatable, Sendable {
        case mpeg4
        case quickTime
        case movie
    }

    /// Selects the first concrete native movie container advertised by the
    /// picker item to avoid unnecessary system transcoding.
    public static func preferredTransferKind(
        forContentTypeIdentifiers identifiers: [String]
    ) -> PreferredMovieTransferKind {
        for identifier in identifiers {
            switch identifier {
            case "public.mpeg-4":
                return .mpeg4
            case "com.apple.quicktime-movie":
                return .quickTime
            default:
                continue
            }
        }
        return .movie
    }
}
