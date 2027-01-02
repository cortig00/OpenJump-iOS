import XCTest
@testable import OpenJumpCore

final class VideoFrameCacheTests: XCTestCase {
    func testCountLimitEvictsOldestAndTouchPromotesLRU() {
        var cache = VideoFrameCache<String>(maxFrames: 2, maxBytes: 10_000)
        cache.insert(index: 0, value: "a", byteCount: 100)
        cache.insert(index: 1, value: "b", byteCount: 100)
        XCTAssertEqual(cache.indices, [0, 1])
        XCTAssertEqual(cache.totalBytes, 200)

        cache.insert(index: 2, value: "c", byteCount: 100)
        XCTAssertEqual(cache.indices, [1, 2])
        XCTAssertEqual(cache.totalBytes, 200)

        // Hit promotes index 1 to newest.
        XCTAssertEqual(cache.value(for: 1), "b")
        XCTAssertEqual(cache.indices, [2, 1])
        cache.insert(index: 3, value: "d", byteCount: 100)
        XCTAssertEqual(cache.indices, [1, 3])
        XCTAssertNil(cache.value(for: 2))
    }

    func testByteBudgetBoundsRetainedFrames() {
        var cache = VideoFrameCache<String>(maxFrames: 24, maxBytes: 700_000)
        // 320x240 BGRA frames ≈ 307_200 bytes: at most two fit.
        cache.insert(index: 0, value: "f0", byteCount: 307_200)
        cache.insert(index: 1, value: "f1", byteCount: 307_200)
        XCTAssertEqual(cache.count, 2)
        XCTAssertEqual(cache.totalBytes, 614_400)
        cache.insert(index: 2, value: "f2", byteCount: 307_200)
        XCTAssertEqual(cache.indices, [1, 2])
        XCTAssertLessThanOrEqual(cache.totalBytes, 700_000)
        // Empty/zero-byte values are charged only by the count cap.
        cache.insert(index: 3, value: "empty", byteCount: 0)
        XCTAssertEqual(cache.indices, [1, 2, 3])
        XCTAssertEqual(cache.totalBytes, 614_400)
    }

    func testOversizedValueNotCachedAndReplacesExistingEntry() {
        var cache = VideoFrameCache<String>(maxFrames: 4, maxBytes: 1_000)
        cache.insert(index: 0, value: "old", byteCount: 400)
        cache.insert(index: 1, value: "keep", byteCount: 400)
        cache.insert(index: 0, value: "huge", byteCount: 5_000)
        XCTAssertNil(cache.value(for: 0))
        XCTAssertEqual(cache.indices, [1])
        XCTAssertEqual(cache.totalBytes, 400)
    }

    func testDuplicateIndexUpdatesValueAndRecency() {
        var cache = VideoFrameCache<String>(maxFrames: 3, maxBytes: 1_000)
        cache.insert(index: 0, value: "a", byteCount: 100)
        cache.insert(index: 1, value: "b", byteCount: 100)
        cache.insert(index: 0, value: "a2", byteCount: 150)
        XCTAssertEqual(cache.indices, [1, 0])
        XCTAssertEqual(cache.value(for: 0), "a2")
        XCTAssertEqual(cache.totalBytes, 250)
    }

    func testZeroCapsAndRemoveAll() {
        var noCount = VideoFrameCache<String>(maxFrames: 0, maxBytes: 10_000)
        noCount.insert(index: 0, value: "a", byteCount: 10)
        XCTAssertEqual(noCount.count, 0)
        var noBytes = VideoFrameCache<String>(maxFrames: 10, maxBytes: 0)
        noBytes.insert(index: 0, value: "a", byteCount: 0)
        XCTAssertEqual(noBytes.count, 0)

        var cache = VideoFrameCache<String>(maxFrames: 2, maxBytes: 1_000)
        cache.insert(index: 0, value: "a", byteCount: 100)
        cache.insert(index: 1, value: "b", byteCount: 100)
        cache.removeAll()
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(cache.totalBytes, 0)
        XCTAssertTrue(cache.indices.isEmpty)
    }
}
