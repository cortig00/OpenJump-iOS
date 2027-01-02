import XCTest
@testable import OpenJumpCore

final class VideoExportPostValidatorTests: XCTestCase {
    private func index(
        _ times: [Int64],
        duration: Int64,
        width: Int = 1920,
        height: Int = 1080,
        rotation: Int = 0,
        mimeType: String? = "video/avc"
    ) throws -> VideoFrameIndex {
        try VideoFrameIndex(
            frameTimesUs: times, durationUs: duration,
            width: width, height: height, rotationDegrees: rotation,
            mimeType: mimeType
        )
    }

    func testAcceptsNormalizedPTSAndEquivalentRotation() throws {
        let source = try index(
            [900_000, 904_167, 908_333, 912_500], duration: 916_667,
            width: 1920, height: 1080, rotation: 90
        )
        let output = try index(
            [0, 4_160, 8_340, 12_505], duration: 16_600,
            width: 1080, height: 1920
        )
        let result = try VideoExportPostValidator.validate(source: source, output: output)
        XCTAssertEqual(result.frameCount, 4)
        XCTAssertEqual(result.maxPtsDriftUs, 7)
        XCTAssertEqual(result.durationDriftUs, 67)
    }

    func testAccepts4KDownscale() throws {
        let source = try index([0, 33_333, 66_667], duration: 100_000, width: 3840, height: 2160)
        let output = try index([0, 33_333, 66_667], duration: 100_000, width: 1920, height: 1080)
        let result = try VideoExportPostValidator.validate(source: source, output: output)
        XCTAssertEqual(result.presentationGeometry.width, 1920)
        XCTAssertEqual(result.presentationGeometry.height, 1080)
    }

    func testRejectsLostFrameDriftAspectExcessiveResolutionAndDuration() throws {
        let source = try index([0, 4_167, 8_333], duration: 12_500)
        XCTAssertThrowsError(try VideoExportPostValidator.validate(
            source: source, output: try index([0, 4_167], duration: 12_500)
        ))
        XCTAssertThrowsError(try VideoExportPostValidator.validate(
            source: source, output: try index([0, 4_167, 9_000], duration: 12_500)
        ))
        XCTAssertThrowsError(try VideoExportPostValidator.validate(
            source: source, output: try index([0, 4_167, 8_333], duration: 12_500, width: 1280, height: 720)
        ))
        XCTAssertThrowsError(try VideoExportPostValidator.validate(
            source: source, output: try index([0, 4_167, 8_333], duration: 12_500, width: 1920, height: 900)
        ))
        XCTAssertThrowsError(try VideoExportPostValidator.validate(
            source: source, output: try index([0, 4_167, 8_333], duration: 50_000)
        ))
        // HEVC exports are accepted by default (the iOS exporter tries HEVC
        // first and falls back to H.264); H.264-only callers can restrict.
        let hevc = try index([0, 4_167, 8_333], duration: 12_500, mimeType: "video/hevc")
        XCTAssertNoThrow(try VideoExportPostValidator.validate(source: source, output: hevc))
        XCTAssertThrowsError(try VideoExportPostValidator.validate(
            source: source, output: hevc, supportedMimeTypes: ["video/avc"]
        ))
        XCTAssertThrowsError(try VideoExportPostValidator.validate(
            source: source,
            output: try index([0, 4_167, 8_333], duration: 12_500, mimeType: "video/vp9")
        ))
    }

    func testAcceptsEditListPreRollTrimAndRejectsMiddleDrop() throws {
        let stepUs: Int64 = 16_667
        let sourceTimes = (0..<60).map { Int64($0) * stepUs }
        let source = try index(sourceTimes, duration: 60 * stepUs)
        let trailing = try index((0..<58).map { Int64($0) * stepUs }, duration: 58 * stepUs)
        let trailingResult = try VideoExportPostValidator.validate(source: source, output: trailing)
        XCTAssertEqual(trailingResult.frameCount, 58)
        XCTAssertEqual(trailingResult.maxPtsDriftUs, 0)
        let leading = try index((0..<59).map { Int64($0) * stepUs }, duration: 59 * stepUs)
        XCTAssertEqual(try VideoExportPostValidator.validate(source: source, output: leading).frameCount, 59)
        let midDrop = sourceTimes.enumerated().filter { $0.offset != 30 }.map(\.element)
        XCTAssertThrowsError(try VideoExportPostValidator.validate(
            source: source, output: try index(midDrop, duration: 60 * stepUs)
        ))
        XCTAssertThrowsError(try VideoExportPostValidator.validate(
            source: source, output: try index((0..<40).map { Int64($0) * stepUs }, duration: 40 * stepUs)
        ))
    }

    func testAcceptsIPhonePreRollAndResolutionFallbackOnlyWhenDeclared() throws {
        let step60Us: Int64 = 16_667
        let preRollCount = 16
        let playableCount = 120
        let sourceTimes = (0..<(preRollCount + playableCount)).map { idx -> Int64 in
            idx < preRollCount
                ? Int64(idx) * 32_291
                : 516_667 + Int64(idx - preRollCount) * step60Us
        }
        let source = try index(
            sourceTimes, duration: 516_667 + Int64(playableCount) * step60Us,
            width: 3840, height: 2160, rotation: 270
        )
        let roundedOutTimes = (0..<playableCount).map { idx -> Int64 in
            (Int64(idx) * step60Us / 1_000) * 1_000
        }
        let output1080 = try index(
            roundedOutTimes, duration: Int64(playableCount) * step60Us,
            width: 1080, height: 1920
        )
        let result = try VideoExportPostValidator.validate(
            source: source, output: output1080,
            ptsToleranceUs: VideoExportPostValidator.studioPtsToleranceUs(source: source)
        )
        XCTAssertEqual(result.frameCount, playableCount)
        XCTAssertEqual(result.presentationGeometry.width, 1080)
        XCTAssertEqual(result.presentationGeometry.height, 1920)

        let output720 = try index(
            roundedOutTimes, duration: Int64(playableCount) * step60Us,
            width: 720, height: 1280
        )
        XCTAssertThrowsError(try VideoExportPostValidator.validate(
            source: source, output: output720,
            ptsToleranceUs: VideoExportPostValidator.studioPtsToleranceUs(source: source),
            allowEncoderResolutionFallback: false
        ))
        let fallback = try VideoExportPostValidator.validate(
            source: source, output: output720,
            ptsToleranceUs: VideoExportPostValidator.studioPtsToleranceUs(source: source),
            allowEncoderResolutionFallback: true
        )
        XCTAssertEqual(fallback.presentationGeometry.width, 720)

        let dropped = roundedOutTimes.enumerated().filter { $0.offset != 60 }.map(\.element)
        XCTAssertThrowsError(try VideoExportPostValidator.validate(
            source: source,
            output: try index(dropped, duration: Int64(playableCount) * step60Us, width: 1080, height: 1920),
            ptsToleranceUs: VideoExportPostValidator.studioPtsToleranceUs(source: source)
        ))
    }

    func testAcceptsZeroAnchorForAudioLedFirstPTS() throws {
        let step60Us: Int64 = 16_667
        let count = 60
        let sourceTimes = (0..<count).map { 150_000 + Int64($0) * step60Us }
        let source = try index(sourceTimes, duration: sourceTimes.last! + step60Us)
        let outputTimes = (0..<count).map { $0 == 0 ? 0 : sourceTimes[$0] }
        let output = try index(outputTimes, duration: sourceTimes.last! + step60Us)
        let result = try VideoExportPostValidator.validate(
            source: source, output: output,
            ptsToleranceUs: VideoExportPostValidator.studioPtsToleranceUs(source: source)
        )
        XCTAssertEqual(result.frameCount, count)
        XCTAssertEqual(result.maxPtsDriftUs, 0)
    }

    func testClipValidationRejectsLostTailAndNonZeroOrigin() throws {
        let stepUs: Int64 = 33_333
        let source = try index(
            (0..<200).map { 500_000 + Int64($0) * stepUs },
            duration: 500_000 + 200 * stepUs
        )
        let clipSource = try source.subRange(firstFrameInclusive: 40, lastFrameInclusive: 90)
        let exactTimes = (0..<clipSource.frameCount).map { Int64($0) * stepUs }
        let exactOutput = try index(exactTimes, duration: exactTimes.last! + stepUs)
        XCTAssertEqual(
            try VideoExportPostValidator.validateClip(
                source: clipSource, output: exactOutput,
                expectedFrameCount: clipSource.frameCount
            ).frameCount,
            clipSource.frameCount
        )
        let tailLost = (0..<(clipSource.frameCount - 2)).map { Int64($0) * stepUs }
        let forcedDuration = try index(tailLost, duration: clipSource.playbackDurationUs)
        XCTAssertNoThrow(try VideoExportPostValidator.validate(source: clipSource, output: forcedDuration))
        XCTAssertThrowsError(try VideoExportPostValidator.validateClip(
            source: clipSource, output: forcedDuration,
            expectedFrameCount: clipSource.frameCount
        ))
        let shiftedTimes = (0..<clipSource.frameCount).map { 3_000 + Int64($0) * stepUs }
        let shifted = try index(shiftedTimes, duration: shiftedTimes.last! + stepUs)
        XCTAssertThrowsError(try VideoExportPostValidator.validateClip(
            source: clipSource, output: shifted,
            expectedFrameCount: clipSource.frameCount
        ))
    }

    func testClipSubrangeValidation() throws {
        let stepUs: Int64 = 10_000
        let sourceTimes = (0..<100).map { 500_000 + Int64($0) * stepUs }
        let source = try index(sourceTimes, duration: sourceTimes.last! + stepUs)
        let clipSource = try source.subRange(firstFrameInclusive: 20, lastFrameInclusive: 64)
        let outputTimes = (0..<clipSource.frameCount).map { Int64($0) * stepUs }
        let output = try index(outputTimes, duration: outputTimes.last! + stepUs)
        let result = try VideoExportPostValidator.validate(
            source: clipSource, output: output,
            ptsToleranceUs: VideoExportPostValidator.studioPtsToleranceUs(source: clipSource)
        )
        XCTAssertEqual(result.frameCount, 45)
        XCTAssertEqual(result.maxPtsDriftUs, 0)
        XCTAssertEqual(result.durationDriftUs, 0)
        let fullOutput = try index((0..<100).map { Int64($0) * stepUs }, duration: 100 * stepUs)
        XCTAssertThrowsError(try VideoExportPostValidator.validate(
            source: clipSource, output: fullOutput,
            ptsToleranceUs: VideoExportPostValidator.studioPtsToleranceUs(source: clipSource)
        ))
    }

    func testClipAcceptsExpectedNonZeroOriginFromArbitrarySlider() throws {
        let stepUs: Int64 = 16_667
        let sourceTimes = (0..<60).map { 500_000 + Int64($0) * stepUs }
        let source = try index(sourceTimes, duration: sourceTimes.last! + stepUs)
        let clipSource = try source.subRange(firstFrameInclusive: 10, lastFrameInclusive: 39)
        // A slider ending mid-frame writes the first selected sample 5,000 µs
        // after the cut; the validator must accept that expected offset.
        let outputTimes = (0..<clipSource.frameCount).map { 5_000 + Int64($0) * stepUs }
        let output = try index(outputTimes, duration: outputTimes.last! + stepUs)
        let result = try VideoExportPostValidator.validateClip(
            source: clipSource, output: output,
            expectedFrameCount: clipSource.frameCount,
            ptsToleranceUs: VideoExportPostValidator.studioPtsToleranceUs(source: clipSource),
            expectedFirstPtsUs: 5_000
        )
        XCTAssertEqual(result.frameCount, clipSource.frameCount)
        XCTAssertThrowsError(try VideoExportPostValidator.validateClip(
            source: clipSource, output: output,
            expectedFrameCount: clipSource.frameCount,
            ptsToleranceUs: VideoExportPostValidator.studioPtsToleranceUs(source: clipSource),
            expectedFirstPtsUs: 0
        ))
    }

    func testSlowMotionNonClipValidationAcceptsZeroAnchoredOrigin() throws {
        // Source has an audio lead; slow-motion (0.5×) scales times so the
        // first video PTS is 300 ms. A muxer may zero-anchor sample 0 while
        // preserving the rest; non-clip slow-mo must still validate.
        let stepUs: Int64 = 33_334
        let sourceTimes = (0..<20).map { 300_000 + Int64($0) * stepUs }
        let source = try index(sourceTimes, duration: sourceTimes.last! + stepUs)
        let zeroAnchored = [Int64(0)] + Array(sourceTimes.dropFirst())
        let output = try index(zeroAnchored, duration: sourceTimes.last! + stepUs)
        let result = try VideoExportPostValidator.validate(
            source: source, output: output,
            ptsToleranceUs: VideoExportPostValidator.studioPtsToleranceUs(source: source)
        )
        XCTAssertEqual(result.frameCount, 20)
        XCTAssertEqual(result.maxPtsDriftUs, 0)
    }
}
