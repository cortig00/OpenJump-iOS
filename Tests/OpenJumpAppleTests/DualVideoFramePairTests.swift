#if os(iOS)
import AVFoundation
import XCTest
@testable import OpenJumpApple
@testable import OpenJumpCore

final class DualVideoFramePairTests: XCTestCase {
    @MainActor
    func testNativePreviewStartsBothPlayersChangesRateAndStops() async throws {
        let url = try await MediaFixtureFactory.make(cadence: .temporalReference)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let video = try await JumpVideoImporter.importFile(url)
        defer { video.dispose() }
        let manifest = try await JumpVideoService().inspect(video)
        var nav = DualVideoNavigation()
        nav.setTimes(manifest.frames.map(\.ptsUs), for: .a)
        nav.setTimes(manifest.frames.map(\.ptsUs), for: .b)
        let session = try XCTUnwrap(DualVideoPlayback(a: manifest, b: manifest, navigation: nav, rate: 0.25))
        defer { session.stop() }
        let a = try XCTUnwrap(session.a)
        let b = try XCTUnwrap(session.b)
        XCTAssertFalse(a.automaticallyWaitsToMinimizeStalling)
        XCTAssertFalse(b.automaticallyWaitsToMinimizeStalling)
        try await session.start()
        XCTAssertNotNil(session.currentIndex)
        session.changeRate(0.5)
        XCTAssertEqual(a.rate, 0.5)
        XCTAssertEqual(b.rate, 0.5)
        session.stop()
        XCTAssertEqual(a.rate, 0)
        XCTAssertEqual(b.rate, 0)
        XCTAssertNil(session.currentIndex)
        nav.select(.adjustB)
        let adjusting = try XCTUnwrap(DualVideoPlayback(a: manifest, b: manifest, navigation: nav, rate: 1))
        XCTAssertNil(adjusting.a)
        XCTAssertNotNil(adjusting.b)
    }

    @MainActor
    func testNativeLoopRestartsAtInPointWithoutRecreatingPlayers() async throws {
        let url = try await MediaFixtureFactory.make(cadence: .temporalReference)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let video = try await JumpVideoImporter.importFile(url)
        defer { video.dispose() }
        let manifest = try await JumpVideoService().inspect(video)
        var nav = DualVideoNavigation()
        nav.setTimes(manifest.frames.map(\.ptsUs), for: .a)
        nav.setTimes(manifest.frames.map(\.ptsUs), for: .b)
        nav.seek(1)
        nav.markStart()
        nav.seek(3)
        nav.markEnd()
        nav.repeating = true
        let session = try XCTUnwrap(DualVideoPlayback(a: manifest, b: manifest, navigation: nav, rate: 1))
        defer { session.stop() }
        let a = try XCTUnwrap(session.a)
        let b = try XCTUnwrap(session.b)
        try await session.start()
        let lap = expectation(description: "Out point followed by in point")
        var observed: [Int] = []
        let task = Task { @MainActor in
            try await session.monitor { index in
                observed.append(index)
                if observed.suffix(2).elementsEqual([3, 1]) { lap.fulfill() }
            }
        }
        await fulfillment(of: [lap], timeout: 5)
        task.cancel()
        _ = await task.result
        XCTAssertTrue(observed.allSatisfy { (1...3).contains($0) })
        XCTAssertTrue(a === session.a)
        XCTAssertTrue(b === session.b)
    }

    func testPairRequiresBothExactFramesFromCurrentSources() async throws {
        let url = try await MediaFixtureFactory.make(cadence: .variable)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let videoA = try await JumpVideoImporter.importFile(url)
        defer { videoA.dispose() }
        let videoB = try await JumpVideoImporter.importFile(url)
        defer { videoB.dispose() }
        let serviceA = JumpVideoService()
        let serviceB = JumpVideoService()
        let a = try await serviceA.inspect(videoA)
        let b = try await serviceB.inspect(videoB)
        var nav = DualVideoNavigation()
        nav.setTimes(a.frames.map(\.ptsUs), for: .a)
        nav.setTimes(b.frames.map(\.ptsUs), for: .b)
        nav.seek(2)
        let frames = try await DualVideoFramePair().loading(
            nav, a: a, b: b, serviceA: serviceA, serviceB: serviceB, preview: false
        )
        XCTAssertTrue(frames.isExact(nav, a: a, b: b))
        XCTAssertFalse(frames.isExact(nav, a: b, b: a))
        XCTAssertFalse(DualVideoFramePair(a: frames.a).isExact(nav, a: a, b: b))
        let exact = try XCTUnwrap(frames.b)
        let preview = PresentedJumpFrame(sourceID: exact.sourceID, index: exact.index,
                                         ptsUs: exact.ptsUs, image: exact.image, isPreview: true)
        XCTAssertFalse(DualVideoFramePair(a: frames.a, b: preview).isExact(nav, a: a, b: b))
        nav.select(.adjustB)
        nav.seek(3)
        XCTAssertFalse(frames.isExact(nav, a: a, b: b))
        let adjusted = try await frames.loading(
            nav, a: a, b: b, serviceA: serviceA, serviceB: serviceB, preview: false
        )
        XCTAssertTrue(adjusted.a?.image === frames.a?.image)
        XCTAssertEqual(adjusted.b?.index, 3)
        await serviceB.releaseFrameCache()
        let cache = await serviceB.cachedFrameState()
        XCTAssertEqual(cache.bytes, 0)
    }
}
#endif
