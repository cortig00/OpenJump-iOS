#if os(iOS)
import Foundation
import OpenJumpCore

/// Persistent app-private archive of the original video behind a saved jump
/// result. Thin wrapper over the shared `ArchivedVideoStore` layout so the
/// same safe read/archive/delete logic is used by media backup (P2-9). Legacy
/// measurements saved before this archive legitimately return nil.
enum SavedJumpVideoStore {
    static func videoURL(for measurementID: UUID, baseDirectory: URL) -> URL? {
        ArchivedVideoStore.videoURL(kind: .jump, entityID: measurementID, baseDirectory: baseDirectory)
    }

    @discardableResult
    static func archive(sourceURL: URL, measurementID: UUID, baseDirectory: URL) throws -> URL {
        try ArchivedVideoStore.archive(
            sourceURL: sourceURL, kind: .jump, entityID: measurementID, baseDirectory: baseDirectory
        )
    }

    static func delete(measurementID: UUID, baseDirectory: URL) {
        ArchivedVideoStore.delete(kind: .jump, entityID: measurementID, baseDirectory: baseDirectory)
    }
}
#endif
