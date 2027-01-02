import Foundation

/// Advisory free-space preflight (R3). Classifies before-failure space headroom
/// for user-initiated media export/import and video export. It is deliberately
/// conservative and never required: when the volume's available capacity is
/// unknown (`nil`/negative) callers proceed and rely on post-failure
/// `StorageFailureClassifier`/ENOSPC mapping. Available capacity can change
/// after the check (other processes, Files copy, caches), so ENOSPC handling
/// remains authoritative.
public enum StorageSpaceError: Error, Equatable, Sendable {
    case insufficientSpace(requiredBytes: Int64, availableBytes: Int64)
}

public enum StorageSpaceDecision: Equatable, Sendable {
    /// Free space (including the safety margin) covers the estimate.
    case sufficient(requiredBytes: Int64, availableBytes: Int64)
    /// Known free space is below the estimate plus safety margin.
    case insufficient(requiredBytes: Int64, availableBytes: Int64)
    /// Capacity could not be determined; caller should attempt the operation.
    case unknown(requiredBytes: Int64)

    public var isInsufficient: Bool {
        if case .insufficient = self { return true }
        return false
    }
}

public enum StorageSpacePreflight {
    /// Reserve headroom for archive/container overhead, APFS metadata and
    /// concurrent app writes. 32 MiB is a fixed, documented safety band, not a
    /// model of the operation's exact size.
    public static let defaultSafetyMarginBytes: Int64 = 32 * 1024 * 1024
    /// Per-entry ZIP/header slack used by the media archive estimate.
    public static let defaultEntryOverheadBytes: Int64 = 1_024

    /// Evaluates `requiredBytes + safetyMarginBytes` against known free space.
    /// Negative inputs clamp to 0; sums saturate at `Int64.max`. A `nil` or
    /// negative `availableBytes` means unknown and returns `.unknown`.
    public static func decision(
        requiredBytes: Int64,
        availableBytes: Int64?,
        safetyMarginBytes: Int64 = defaultSafetyMarginBytes
    ) -> StorageSpaceDecision {
        let total = saturatingAdd(max(requiredBytes, 0), max(safetyMarginBytes, 0))
        guard let availableBytes, availableBytes >= 0 else {
            return .unknown(requiredBytes: total)
        }
        return availableBytes >= total
            ? .sufficient(requiredBytes: total, availableBytes: availableBytes)
            : .insufficient(requiredBytes: total, availableBytes: availableBytes)
    }

    /// Throws `StorageSpaceError.insufficientSpace` only when capacity is known
    /// and below the estimate + margin. Unknown capacity proceeds.
    public static func requireSpace(
        requiredBytes: Int64,
        availableBytes: Int64?,
        safetyMarginBytes: Int64 = defaultSafetyMarginBytes
    ) throws {
        if case .insufficient(let required, let available) = decision(
            requiredBytes: requiredBytes,
            availableBytes: availableBytes,
            safetyMarginBytes: safetyMarginBytes
        ) {
            throw StorageSpaceError.insufficientSpace(
                requiredBytes: required, availableBytes: available
            )
        }
    }

    /// Estimate for a media backup ZIP: payload bytes + manifest bytes +
    /// per-entry header slack.
    public static func mediaArchiveEstimateBytes(
        payloadBytes: Int64,
        manifestBytes: Int64,
        entryCount: Int,
        entryOverheadBytes: Int64 = defaultEntryOverheadBytes
    ) -> Int64 {
        var total = saturatingAdd(max(payloadBytes, 0), max(manifestBytes, 0))
        total = saturatingAdd(total, saturatingMultiply(max(entryOverheadBytes, 0), Int64(max(entryCount, 0))))
        return total
    }

    public static func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        if overflow { return rhs >= 0 ? Int64.max : Int64.min }
        return sum
    }

    public static func saturatingMultiply(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (product, overflow) = lhs.multipliedReportingOverflow(by: rhs)
        return overflow ? Int64.max : product
    }
}
