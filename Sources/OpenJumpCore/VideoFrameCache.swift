import Foundation

/// Small bounded LRU cache for decoded frame images, limited by both entry
/// count and an estimated byte budget. `JumpVideoService` previously retained
/// up to 24 full-resolution CGImages (a 1920×1080 BGRA frame is ~8.3 MB, so
/// ~200 MB at the cap); this caps retained pixels while preserving recent
/// scrub frames. Pure value type so eviction is unit-testable on Linux.
public struct VideoFrameCache<Value> {
    private struct Entry {
        let index: Int
        let value: Value
        let bytes: Int
    }

    public let maxFrames: Int
    public let maxBytes: Int
    private var entries: [Entry] = []
    /// Sum of retained `bytes` (oldest→newest order in `entries`).
    public private(set) var totalBytes: Int = 0

    public init(maxFrames: Int, maxBytes: Int) {
        self.maxFrames = max(0, maxFrames)
        self.maxBytes = max(0, maxBytes)
    }

    public var count: Int { entries.count }

    /// Retained frame indices ordered oldest→newest (LRU order).
    public var indices: [Int] { entries.map(\.index) }

    /// Returns the cached value for `index` and marks it most-recently used.
    public mutating func value(for index: Int) -> Value? {
        guard let position = entries.firstIndex(where: { $0.index == index }) else { return nil }
        let entry = entries.remove(at: position)
        entries.append(entry)
        return entry.value
    }

    /// Inserts/replaces `index` as most-recently used, then evicts oldest
    /// entries until both the count and byte caps hold. Oversized values are
    /// not cached (a previous entry for the same index is dropped); callers
    /// still return the newly decoded frame.
    public mutating func insert(index: Int, value: Value, byteCount: Int) {
        if let existing = entries.firstIndex(where: { $0.index == index }) {
            totalBytes -= entries.remove(at: existing).bytes
        }
        let bytes = max(0, byteCount)
        guard maxFrames > 0, maxBytes > 0, bytes <= maxBytes else { return }
        entries.append(Entry(index: index, value: value, bytes: bytes))
        totalBytes += bytes
        while entries.count > maxFrames || totalBytes > maxBytes {
            let removed = entries.removeFirst()
            totalBytes -= removed.bytes
        }
    }

    public mutating func removeAll() {
        entries.removeAll()
        totalBytes = 0
    }
}

extension VideoFrameCache: Sendable where Value: Sendable {}
