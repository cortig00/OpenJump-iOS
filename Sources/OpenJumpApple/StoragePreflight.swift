#if os(iOS)
import Foundation
import OpenJumpCore

/// iOS bridge for the Core `StorageSpacePreflight` policy. Reports the volume's
/// available capacity for important usage (iOS 11+), which accounts for purgeable
/// space the system can reclaim; `nil` means unknown and callers proceed.
enum DeviceStorage {
    static func availableCapacityBytes(at url: URL? = nil) -> Int64? {
        let target = url ?? FileManager.default.temporaryDirectory
        guard let values = try? target.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]
        ), let available = values.volumeAvailableCapacityForImportantUsage, available >= 0 else {
            return nil
        }
        return available
    }
}
#endif
