import XCTest
@testable import OpenJumpCore

final class LiveRecordedVideoAlignerTests: XCTestCase {
    private func makeVideoIndex(
        width: Int,
        height: Int,
        rotationDegrees: Int,
        frameCount: Int,
        stepUs: Int64 = 16_667
    ) throws -> VideoFrameIndex {
        let times = (0..<frameCount).map { Int64($0) * stepUs }
        return try VideoFrameIndex(
            frameTimesUs: times,
            durationUs: times.last ?? 0,
            width: width,
            height: height,
            rotationDegrees: rotationDegrees
        )
    }

    func testAlignScalesCalibrationPerspectiveAndMapsMonotonicVideoPts() throws {
        let model = try PlanePerspectiveModel(majorAxisPx: 100, minorAxisPx: 80, angleRadians: 0.35)
        let cal = try MetricScale.createFromEllipse(
            frameIndex: 0,
            center: ImagePoint(x: 180, y: 320),
            perspective: model,
            referenceLengthM: 0.45
        )
        let obs = (0..<12).map { i in
            TrackingObservation(
                timestampUs: 1_000_000 + Int64(i) * 16_667,
                point: TrackingPoint(x: 180 + Double(i), y: 320 - Double(i) * 2.0),
                confidence: 0.95,
                status: .tracked
            )
        }
        let videoIndex = try makeVideoIndex(width: 720, height: 1280, rotationDegrees: 0, frameCount: 20)
        let aligned = try XCTUnwrap(LiveRecordedVideoAligner.align(
            calibration: cal,
            observations: obs,
            trackingWidth: 360,
            trackingHeight: 640,
            videoIndex: videoIndex
        ))
        XCTAssertEqual(aligned.observations.count, 12)
        XCTAssertEqual(aligned.observations.map(\.frameIndex), Array(0..<12))
        // Strictly ascending canonical MP4 PTS
        for i in 1..<aligned.observations.count {
            XCTAssertGreaterThan(aligned.observations[i].timestampUs, aligned.observations[i - 1].timestampUs)
        }
        XCTAssertEqual(aligned.observations[0].timestampUs, videoIndex.frameTimesUs[0])
        XCTAssertEqual(aligned.observations[0].point?.x ?? -1, 360.0, accuracy: 1e-6)
        XCTAssertEqual(aligned.observations[0].point?.y ?? -1, 640.0, accuracy: 1e-6)

        // Perspective scaled by 2× halves metersPerPixel
        let scaledPersp = try XCTUnwrap(aligned.calibration.perspective)
        XCTAssertEqual(scaledPersp.majorAxisPx, 200.0, accuracy: 1e-6)
        XCTAssertEqual(scaledPersp.minorAxisPx, 160.0, accuracy: 1e-6)
        XCTAssertEqual(aligned.calibration.metersPerPixel, cal.metersPerPixel * 0.5, accuracy: 1e-9)
    }

    func testAlignHandlesRotatedPortraitVideoAndPreStartGrace() throws {
        let cal = try MetricScale.create(
            frameIndex: 0,
            pointA: ImagePoint(x: 100, y: 200),
            pointB: ImagePoint(x: 200, y: 200),
            referenceLengthM: 0.45
        )
        let recordingStartUs: Int64 = 1_050_000
        let obs = (0..<15).map { i in
            TrackingObservation(
                timestampUs: 1_000_000 + Int64(i) * 16_667,
                point: TrackingPoint(x: 180, y: 300 - Double(i)),
                confidence: 0.9,
                status: .tracked
            )
        }
        // Encoded 1280×720 rotated 90° -> presentation 720×1280 (2× tracking 360×640)
        let videoIndex = try makeVideoIndex(width: 1280, height: 720, rotationDegrees: 90, frameCount: 30)
        let aligned = try XCTUnwrap(LiveRecordedVideoAligner.align(
            calibration: cal,
            observations: obs,
            trackingWidth: 360,
            trackingHeight: 640,
            videoIndex: videoIndex,
            recordingStartSensorTsUs: recordingStartUs
        ))
        // Pre-start frames before (1_050_000 - 8_000 = 1_042_000) are dropped (indices 0,1,2)
        XCTAssertEqual(aligned.observations.count, 12)
        XCTAssertEqual(aligned.calibration.pointA.x, 200.0, accuracy: 1e-6)
        XCTAssertEqual(aligned.calibration.pointB.x, 400.0, accuracy: 1e-6)
        XCTAssertEqual(aligned.calibration.metersPerPixel, cal.metersPerPixel * 0.5, accuracy: 1e-9)
    }

    func testAlignKeepsSparseMappedVideoFrameIndicesForLowerCadenceTracking() throws {
        let cal = try MetricScale.create(
            frameIndex: 0,
            pointA: ImagePoint(x: 100, y: 200),
            pointB: ImagePoint(x: 200, y: 200),
            referenceLengthM: 0.45
        )
        // 30 Hz tracking against a 60 fps MP4: every observation maps to an
        // even frame, never to its own ordinal.
        let obs = (0..<12).map { i in
            TrackingObservation(
                timestampUs: 1_000_000 + Int64(i) * 33_334,
                point: TrackingPoint(x: 180, y: 300 - Double(i)),
                confidence: 0.9,
                status: .tracked
            )
        }
        let videoIndex = try makeVideoIndex(width: 720, height: 1280, rotationDegrees: 0, frameCount: 30)
        let aligned = try XCTUnwrap(LiveRecordedVideoAligner.align(
            calibration: cal,
            observations: obs,
            trackingWidth: 360,
            trackingHeight: 640,
            videoIndex: videoIndex
        ))
        XCTAssertEqual(aligned.observations.map(\.frameIndex), (0..<12).map { $0 * 2 })
        for observation in aligned.observations {
            let frame = try XCTUnwrap(observation.frameIndex)
            XCTAssertEqual(observation.timestampUs, videoIndex.frameTimesUs[frame])
        }
    }

    func testAlignFailsClosedOnInvalidDimensionsOrTooFewSamples() throws {
        let cal = try MetricScale.create(
            frameIndex: 0,
            pointA: ImagePoint(x: 100, y: 200),
            pointB: ImagePoint(x: 200, y: 200),
            referenceLengthM: 0.45
        )
        let fewObs = (0..<3).map { i in
            TrackingObservation(timestampUs: Int64(i) * 16_667, point: TrackingPoint(x: 10, y: 10), confidence: 0.9, status: .tracked)
        }
        let videoIndex = try makeVideoIndex(width: 720, height: 1280, rotationDegrees: 0, frameCount: 10)
        XCTAssertNil(LiveRecordedVideoAligner.align(
            calibration: cal, observations: fewObs, trackingWidth: 360, trackingHeight: 640, videoIndex: videoIndex
        ))
        let enoughObs = (0..<8).map { i in
            TrackingObservation(timestampUs: Int64(i) * 16_667, point: TrackingPoint(x: 10, y: 10), confidence: 0.9, status: .tracked)
        }
        XCTAssertNil(LiveRecordedVideoAligner.align(
            calibration: cal, observations: enoughObs, trackingWidth: 0, trackingHeight: 640, videoIndex: videoIndex
        ))
        let allLost = (0..<8).map { i in
            TrackingObservation(timestampUs: Int64(i) * 16_667, point: nil, confidence: 0.0, status: .lost)
        }
        XCTAssertNil(LiveRecordedVideoAligner.align(
            calibration: cal, observations: allLost, trackingWidth: 360, trackingHeight: 640, videoIndex: videoIndex
        ))
    }
}
