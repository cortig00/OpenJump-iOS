import XCTest
@testable import OpenJumpCore

final class EncoderTrackingRangeTests: XCTestCase {
    func testPreCalibrationTrimRangeDefaultsAndBounds() {
        let times: [Int64] = (0..<10).map { Int64($0) * 16_667 }
        let full = EncoderTrackingRangePolicy.resolvePreCalibration(draft: EncoderTrimDraft(), frameTimesUs: times)
        XCTAssertNotNil(full)
        XCTAssertFalse(full!.isTrimmed)
        XCTAssertEqual(full!.startFrameIndex, 0)
        XCTAssertEqual(full!.endFrameIndex, 9)

        let trimmed = EncoderTrackingRangePolicy.resolvePreCalibration(
            draft: EncoderTrimDraft(startFrameIndex: 2, endFrameIndex: 7),
            frameTimesUs: times
        )
        XCTAssertNotNil(trimmed)
        XCTAssertTrue(trimmed!.isTrimmed)
        XCTAssertTrue(trimmed!.customStart)
        XCTAssertTrue(trimmed!.customEnd)
        XCTAssertEqual(trimmed!.startPtsUs, times[2])
        XCTAssertEqual(trimmed!.endPtsUs, times[7])
        XCTAssertEqual(trimmed!.durationUs, times[7] - times[2])
    }

    func testAutoRelockPlateConsistency() {
        XCTAssertTrue(EncoderTrackingRangePolicy.isAutoRelockPlateConsistent(
            detectedDiameterPx: 100, referenceDiameterPx: 100, confidence: 0.70))
        XCTAssertFalse(EncoderTrackingRangePolicy.isAutoRelockPlateConsistent(
            detectedDiameterPx: 100, referenceDiameterPx: 100, confidence: 0.25))
        XCTAssertFalse(EncoderTrackingRangePolicy.isAutoRelockPlateConsistent(
            detectedDiameterPx: 150, referenceDiameterPx: 100, confidence: 0.80))
        XCTAssertTrue(EncoderTrackingRangePolicy.isAutoRelockPlateConsistent(
            detectedDiameterPx: 120, referenceDiameterPx: nil, confidence: 0.50))
    }

    func testRejectsEmptyOrSingleFrame() {
        XCTAssertNil(EncoderTrackingRangePolicy.resolvePreCalibration(draft: EncoderTrimDraft(), frameTimesUs: nil))
        XCTAssertNil(EncoderTrackingRangePolicy.resolvePreCalibration(draft: EncoderTrimDraft(), frameTimesUs: [0]))
    }
}
