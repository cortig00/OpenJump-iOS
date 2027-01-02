import XCTest
@testable import OpenJumpCore

final class VideoImportAndTimingPolicyTests: XCTestCase {
    func testExactMatchIsNotRetimed() {
        XCTAssertFalse(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 21.4302, targetSeconds: 21.4302, minTimescale: 10_000))
        XCTAssertFalse(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 1.0, targetSeconds: 1.0, minTimescale: 600))
    }

    func testRealAndroidMediaMuxerTimescaleRoundingIsNotRetimed() {
        // Exact durations measured from real AirDropped OpenJump_179*.mp4 files
        // (`mdhd` timescale 90000 vs `mvhd` timescale 10000).
        let samples: [(src: Double, dst: Double)] = [
            (1988605.0 / 90000.0, 220956.0 / 10000.0),
            (2252659.0 / 90000.0, 250295.0 / 10000.0),
            (949181.0 / 90000.0, 105465.0 / 10000.0),
            (2236809.0 / 90000.0, 248534.0 / 10000.0),
            (2970411.0 / 90000.0, 330046.0 / 10000.0),
        ]
        for sample in samples {
            XCTAssertFalse(
                VideoTrackTimingPolicy.isRetimedSegment(
                    sourceSeconds: sample.src,
                    targetSeconds: sample.dst,
                    minTimescale: 10_000
                ),
                "Rounding delta between \(sample.src)s and \(sample.dst)s must not trigger retiming"
            )
        }
    }

    func testStandard1000HzTimescaleRoundingIsNotRetimed() {
        XCTAssertFalse(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 5.0005, targetSeconds: 5.0, minTimescale: 1_000))
        XCTAssertFalse(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 1.001, targetSeconds: 1.0, minTimescale: 1_000))
    }

    func testGenuineSlowMotionAndSpeedChangesAreRetimed() {
        // Classic slow-motion factors.
        XCTAssertTrue(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 2.0, targetSeconds: 4.0, minTimescale: 600))
        XCTAssertTrue(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 2.0, targetSeconds: 8.0, minTimescale: 600))
        XCTAssertTrue(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 2.0, targetSeconds: 16.0, minTimescale: 600))

        // Subtle speed changes (0.95x, 1.05x, 1.02x).
        XCTAssertTrue(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 10.0, targetSeconds: 9.5, minTimescale: 10_000))
        XCTAssertTrue(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 10.0, targetSeconds: 10.5, minTimescale: 10_000))
        XCTAssertTrue(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 10.0, targetSeconds: 10.2, minTimescale: 10_000))
    }

    func testVeryShortRetimedSegmentIsRejectedByRelativeDrift() {
        // 1 ms -> 2 ms is <= 2 ms absolute difference, but 2x speed change.
        XCTAssertTrue(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 0.001, targetSeconds: 0.002, minTimescale: 10_000))
    }

    func testInvalidInputsFailClosedAsRetimed() {
        XCTAssertTrue(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 0, targetSeconds: 1, minTimescale: 600))
        XCTAssertTrue(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 1, targetSeconds: 0, minTimescale: 600))
        XCTAssertTrue(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: -1, targetSeconds: 1, minTimescale: 600))
        XCTAssertTrue(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 1, targetSeconds: -1, minTimescale: 600))
        XCTAssertTrue(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: .nan, targetSeconds: 1, minTimescale: 600))
        XCTAssertTrue(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 1, targetSeconds: .infinity, minTimescale: 600))
        XCTAssertTrue(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 1, targetSeconds: 1, minTimescale: 0))
        XCTAssertTrue(VideoTrackTimingPolicy.isRetimedSegment(sourceSeconds: 1, targetSeconds: 1, minTimescale: -100))
    }

    func testPreferredTransferKindPicksFirstConcreteContainer() {
        XCTAssertEqual(
            VideoImportPolicy.preferredTransferKind(forContentTypeIdentifiers: ["public.mpeg-4", "com.apple.quicktime-movie"]),
            .mpeg4
        )
        XCTAssertEqual(
            VideoImportPolicy.preferredTransferKind(forContentTypeIdentifiers: ["com.apple.quicktime-movie", "public.mpeg-4"]),
            .quickTime
        )
        XCTAssertEqual(
            VideoImportPolicy.preferredTransferKind(forContentTypeIdentifiers: ["public.data", "public.mpeg-4"]),
            .mpeg4
        )
        XCTAssertEqual(
            VideoImportPolicy.preferredTransferKind(forContentTypeIdentifiers: ["public.movie"]),
            .movie
        )
        XCTAssertEqual(
            VideoImportPolicy.preferredTransferKind(forContentTypeIdentifiers: []),
            .movie
        )
        XCTAssertEqual(
            VideoImportPolicy.preferredTransferKind(forContentTypeIdentifiers: ["public.avi"]),
            .movie
        )
    }
}
