import Foundation

/// Conservative classification of out-of-space failures across Core/Foundation
/// layers so UI can show a storage-specific message instead of a generic save
/// error. Only clearly space-related codes/messages match; everything else is
/// left to existing error mapping. This is message classification, not a
/// preflight free-space guarantee.
public enum StorageFailureClassifier {
    public static func isOutOfSpace(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError {
            return true
        }
        if ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC) {
            return true
        }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error,
           isOutOfSpace(underlying) {
            return true
        }
        if let space = error as? StorageSpaceError, case .insufficientSpace = space {
            return true
        }
        // The app-private angle image store's total-byte cap is a
        // storage-quota failure too; show the storage-full guidance so users
        // know to free space (in this case within app data).
        if let imageStore = error as? PrivateAngleImageStoreError,
           imageStore == .totalQuotaExceeded {
            return true
        }
        if let store = error as? StoreError, case .sqlite(let message) = store {
            let lower = message.lowercased()
            if lower.contains("database or disk is full")
                || lower.contains("sqlite_full")
                || lower.contains("disk is full")
                || lower.contains("no space left on device") {
                return true
            }
        }
        // Some OS-owned subsystems wrap ENOSPC only in the localized
        // description; use a narrow text fallback for those cases.
        let description = String(describing: error).lowercased()
        return description.contains("no space left on device")
            || description.contains("database or disk is full")
    }
}
