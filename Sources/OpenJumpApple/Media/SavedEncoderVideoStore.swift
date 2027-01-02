#if os(iOS)
import Foundation
import OpenJumpCore

/// App-private archive of source videos for saved encoder sessions. Thin
/// wrapper over `ArchivedVideoStore`; legacy sessions without an archive
/// return nil and render the honest unavailable state.
enum SavedEncoderVideoStore {
    static func videoURL(for sessionID: UUID, baseDirectory: URL) -> URL? {
        ArchivedVideoStore.videoURL(kind: .encoder, entityID: sessionID, baseDirectory: baseDirectory)
    }

    @discardableResult
    static func archive(sourceURL: URL, sessionID: UUID, baseDirectory: URL) throws -> URL {
        try ArchivedVideoStore.archive(
            sourceURL: sourceURL, kind: .encoder, entityID: sessionID, baseDirectory: baseDirectory
        )
    }

    static func delete(sessionID: UUID, baseDirectory: URL) {
        ArchivedVideoStore.delete(kind: .encoder, entityID: sessionID, baseDirectory: baseDirectory)
    }
}
#endif
