import XCTest
@testable import OpenJumpCore

/// Port of `VideoFrameIndexTest.kt` model cases (the Android extractor
/// fallback tiers are not part of the Foundation-only core).
final class VideoFrameIndexTests: XCTestCase {
    private func makeIndex(
        _ times: [Int64],
        durationUs: Int64? = nil,
        width: Int = 1920,
        height: Int = 1080,
        rotationDegrees: Int = 0,
        nominalFrameRate: Double? = nil,
        metadataCaptureFrameRate: Double? = nil,
        averageBitrate: Int? = nil,
        hasAudio: Bool = false,
        maxBackwardPtsSpanUs: Int64 = 0
    ) throws -> VideoFrameIndex {
        try VideoFrameIndex(
            frameTimesUs: times,
            durationUs: durationUs ?? (times.last ?? 0),
            width: width,
            height: height,
            rotationDegrees: rotationDegrees,
            mimeType: "video/avc",
            nominalFrameRate: nominalFrameRate,
            metadataCaptureFrameRate: metadataCaptureFrameRate,
            averageBitrate: averageBitrate,
            hasAudio: hasAudio,
            maxBackwardPtsSpanUs: maxBackwardPtsSpanUs
        )
    }

    func testDetects240FpsFromRealPTS() throws {
        let value = try makeIndex([0, 4_167, 8_333, 12_500, 16_667])
        XCTAssertEqual(value.detectedFps, 240)
        XCTAssertEqual(value.frameCount, 5)
    }

    func testDetectsTemporalGapsEvenWhenMedianIndicates240Fps() throws {
        // Six frames at 240 fps followed by a 104 ms gap: the median still
        // says 240 fps but the recording must be reported non-continuous.
        let value = try makeIndex([0, 4_167, 8_333, 12_500, 16_667, 20_833, 25_000, 129_122])

        XCTAssertEqual(value.detectedFps, 240)
        XCTAssertEqual(value.temporalContinuity.gapCount, 1)
        XCTAssertTrue(value.temporalContinuity.hasGaps)
        XCTAssertEqual(value.temporalContinuity.largestGapUs, 104_122)
        XCTAssertEqual(value.temporalContinuity.gapThresholdUs, 8_334)
    }

    func testSingleFrameHasNoContinuityOrFps() throws {
        let value = try makeIndex([42_000])
        XCTAssertEqual(value.temporalContinuity, TemporalContinuity(
            medianDeltaUs: 0, gapThresholdUs: 0, gapCount: 0, largestGapUs: 0
        ))
        XCTAssertEqual(value.detectedFps, 0)
    }

    func testIndexOfNearestChoosesClosestAndTiesToPrevious() throws {
        let value = try makeIndex([0, 10_000, 20_000])
        XCTAssertEqual(value.indexOfNearest(timeUs: 4_999), 0)
        XCTAssertEqual(value.indexOfNearest(timeUs: 5_000), 0)
        XCTAssertEqual(value.indexOfNearest(timeUs: 5_001), 1)
        XCTAssertEqual(value.indexOfNearest(timeUs: 99_000), 2)
        XCTAssertEqual(value.indexOfNearest(timeUs: -50_000), 0)
    }

    func testPlaybackDurationNormalizesNonZeroOrigin() throws {
        let times: [Int64] = [500_000, 533_333, 566_667]
        let absolute = try makeIndex(times, durationUs: 600_000)
        let alreadyRelative = try makeIndex(times, durationUs: 100_000)

        XCTAssertEqual(absolute.playbackDurationUs, 100_000)
        XCTAssertEqual(alreadyRelative.playbackDurationUs, 100_000)
    }

    func testSubRangeKeepsAbsolutePTSMetadataAndSpanDuration() throws {
        let source = try VideoFrameIndex(
            frameTimesUs: [900_000, 933_333, 966_666, 999_999],
            durationUs: 1_500_000,
            width: 1920,
            height: 1080,
            rotationDegrees: 0,
            mimeType: "video/avc",
            nominalFrameRate: 30.0,
            metadataCaptureFrameRate: 30.0,
            averageBitrate: 8_000_000,
            hasAudio: true,
            maxBackwardPtsSpanUs: 66_667
        )

        let clip = try source.subRange(firstFrameInclusive: 1, lastFrameInclusive: 3)

        XCTAssertEqual(clip.frameTimesUs, [933_333, 966_666, 999_999])
        XCTAssertEqual(clip.frameCount, 3)
        // Span (66_666) + one median step (33_333), PTS never normalised.
        XCTAssertEqual(clip.playbackDurationUs, 99_999)
        XCTAssertEqual(clip.nominalFrameRate, 30.0)
        XCTAssertEqual(clip.metadataCaptureFrameRate, 30.0)
        XCTAssertEqual(clip.averageBitrate, 8_000_000)
        XCTAssertTrue(clip.hasAudio)
        XCTAssertEqual(clip.width, 1920)
        XCTAssertEqual(clip.height, 1080)
        XCTAssertEqual(clip.mimeType, "video/avc")
        XCTAssertEqual(clip.maxBackwardPtsSpanUs, 66_667)
        XCTAssertEqual(source.frameCount, 4) // original untouched
    }

    func testSubRangeRejectsOutOfBoundsOrInvertedLimits() throws {
        let source = try makeIndex([0, 10_000, 20_000])
        XCTAssertThrowsError(try source.subRange(firstFrameInclusive: -1, lastFrameInclusive: 1))
        XCTAssertThrowsError(try source.subRange(firstFrameInclusive: 0, lastFrameInclusive: 3))
        XCTAssertThrowsError(try source.subRange(firstFrameInclusive: 2, lastFrameInclusive: 1))
        XCTAssertEqual(try source.subRange(firstFrameInclusive: 2, lastFrameInclusive: 2).frameCount, 1)
    }

    func testPreviousAndNextPtsUsRequireExactFrameMatch() throws {
        let value = try makeIndex([0, 10_000, 20_000])
        XCTAssertNil(try value.previousPtsUs(frameIndex: 0, ptsUs: 0))
        XCTAssertEqual(try value.previousPtsUs(frameIndex: 1, ptsUs: 10_000), 0)
        XCTAssertEqual(try value.nextPtsUs(frameIndex: 1, ptsUs: 10_000), 20_000)
        XCTAssertNil(try value.nextPtsUs(frameIndex: 2, ptsUs: 20_000))
        XCTAssertThrowsError(try value.previousPtsUs(frameIndex: 1, ptsUs: 999))
        XCTAssertThrowsError(try value.nextPtsUs(frameIndex: 3, ptsUs: 20_000))
    }

    func testNormalizesPresentationOrderForBFramesAndRejectsDuplicates() throws {
        XCTAssertEqual(
            try PresentationTimestampNormalizer.normalize([30, 10, 20]),
            [10, 20, 30]
        )
        XCTAssertThrowsError(try PresentationTimestampNormalizer.normalize([10, 20, 10]))
        XCTAssertThrowsError(try PresentationTimestampNormalizer.normalize([]))
    }

    func testNormalizerRejectsOversizedCollectionsBeforeIterating() {
        let oversized = [Int64](repeating: 1, count: VideoFrameSafety.maxFrameCount + 1)
        XCTAssertThrowsError(try PresentationTimestampNormalizer.normalize(oversized))
    }

    func testDecodeOrderTrackerMeasuresBFrameReorderSpan() throws {
        var tracker = DecodeOrderPtsTracker()
        for pts: Int64 in [0, 100_000, 33_333, 66_667, 200_000, 133_333, 166_667] {
            try tracker.accept(presentationTimeUs: pts)
        }
        XCTAssertEqual(tracker.maxBackwardSpanUs, 66_667)

        var presentationOrder = DecodeOrderPtsTracker()
        for pts: Int64 in [0, 33_333, 66_667, 100_000] {
            try presentationOrder.accept(presentationTimeUs: pts)
        }
        XCTAssertEqual(presentationOrder.maxBackwardSpanUs, 0)
        XCTAssertThrowsError(try presentationOrder.accept(presentationTimeUs: -1))
    }

    func testRejectsEmptyDuplicateOrUnorderedFrameTimes() {
        XCTAssertThrowsError(try makeIndex([])) { error in
            XCTAssertEqual(error as? VideoFrameIndexError, .emptyFrameTimes)
        }
        XCTAssertThrowsError(try makeIndex([0, 0])) { error in
            XCTAssertEqual(error as? VideoFrameIndexError, .unorderedOrDuplicateFrameTimes)
        }
        XCTAssertThrowsError(try makeIndex([10, 0]))
        XCTAssertThrowsError(try makeIndex([0, 10_000, 10_000, 20_000]))
    }

    func testRejectsInvalidRotationDimensionsRatesAndBitrate() throws {
        XCTAssertThrowsError(try makeIndex([0, 10_000], rotationDegrees: 45))
        XCTAssertThrowsError(try makeIndex([0, 10_000], rotationDegrees: -90))
        XCTAssertThrowsError(try makeIndex([0, 10_000], width: 0))
        XCTAssertThrowsError(try makeIndex([0, 10_000], height: -1))
        XCTAssertThrowsError(try makeIndex([0, 10_000], width: 16_385))
        XCTAssertThrowsError(try makeIndex([0, 10_000], width: 10_000, height: 10_000)) // area cap
        XCTAssertThrowsError(try makeIndex([0, 10_000], nominalFrameRate: 0))
        XCTAssertThrowsError(try makeIndex([0, 10_000], nominalFrameRate: .nan))
        XCTAssertThrowsError(try makeIndex([0, 10_000], metadataCaptureFrameRate: -30))
        XCTAssertThrowsError(try makeIndex([0, 10_000], averageBitrate: 0))
        XCTAssertThrowsError(try makeIndex([0, 10_000], maxBackwardPtsSpanUs: -1))
        for rotation in [0, 90, 180, 270] {
            XCTAssertNotNil(try makeIndex([0, 10_000], rotationDegrees: rotation))
        }
    }

    func testRejectsMoreThanMaxFrameCount() {
        let tooMany = (0...VideoFrameIndex.maxFrameCount).map { Int64($0) }
        XCTAssertThrowsError(try makeIndex(tooMany)) { error in
            XCTAssertEqual(error as? VideoFrameIndexError, .tooManyFrames)
        }
        XCTAssertEqual(VideoFrameIndex.maxFrameCount, 250_000)
        XCTAssertEqual(VideoFrameSafety.maxFrameCount, 250_000)
    }

    func testCheckedAreaReturnsExactAreaAndFailsClosed() throws {
        XCTAssertEqual(try VideoFrameSafety.checkedArea(width: 1920, height: 1080), 2_073_600)
        XCTAssertThrowsError(try VideoFrameSafety.checkedArea(width: 0, height: 1080))
        XCTAssertThrowsError(try VideoFrameSafety.checkedArea(width: 16_384, height: 16_384))
    }

    func testFrameTimesTicksMustMatchCountAndAscendStrictly() throws {
        XCTAssertThrowsError(try VideoFrameIndex(
            frameTimesUs: [0, 16_667, 33_333],
            durationUs: 50_000,
            width: 1920,
            height: 1080,
            rotationDegrees: 0,
            mediaTimescale: 600,
            frameTimesTicks: [0, 10]
        ))
        XCTAssertThrowsError(try VideoFrameIndex(
            frameTimesUs: [0, 16_667, 33_333],
            durationUs: 50_000,
            width: 1920,
            height: 1080,
            rotationDegrees: 0,
            mediaTimescale: 600,
            frameTimesTicks: [0, 20, 10]
        ))
        let valid = try VideoFrameIndex(
            frameTimesUs: [0, 16_667, 33_333],
            durationUs: 50_000,
            width: 1920,
            height: 1080,
            rotationDegrees: 0,
            mediaTimescale: 600,
            frameTimesTicks: [0, 10, 20]
        )
        XCTAssertEqual(valid.frameTimesTicks, [0, 10, 20])
    }
}
