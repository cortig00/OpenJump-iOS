#if os(iOS)
import Foundation
import OpenJumpCore

/// Lightweight atomic JSON persistence for saved dual-video comparison presets.
enum DualVideoSessionStore {
    private static let maxEntries = 20

    private static var fileURL: URL {
        let support = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory
        let dir = support.appendingPathComponent("OpenJump", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("DualVideoSessions.json")
    }

    static func loadAll() -> [DualVideoComparisonPreset] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([DualVideoComparisonPreset].self, from: data) else {
            return []
        }
        return decoded.sorted { $0.savedAt > $1.savedAt }
    }

    static func save(_ preset: DualVideoComparisonPreset) {
        var list = loadAll().filter { $0.id != preset.id }
        list.insert(preset, at: 0)
        if list.count > maxEntries { list = Array(list.prefix(maxEntries)) }
        persist(list)
    }

    static func delete(id: UUID) {
        let list = loadAll().filter { $0.id != id }
        persist(list)
    }

    private static func persist(_ list: [DualVideoComparisonPreset]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        var url = fileURL
        try? data.write(to: url, options: [.atomic])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    static func resolveURL(
        for source: DualVideoSavedSource,
        jumpDir: URL,
        encoderDir: URL
    ) -> URL? {
        switch source {
        case .archivedJump(let id):
            return SavedJumpVideoStore.videoURL(for: id, baseDirectory: jumpDir)
        case .archivedEncoder(let id):
            return SavedEncoderVideoStore.videoURL(for: id, baseDirectory: encoderDir)
        case .demo:
            return AppResources.rawURL(named: "demo_cmj_sample", extension: "mp4")
        }
    }
}
#endif
