import Foundation
import XCTest
@testable import OpenJumpCore

final class AnglePointTrackTests: XCTestCase {
    private func sample(_ index: Int, pts: Int64, x: Double, y: Double, manual: Bool = false) -> AngleTrackedSample {
        AngleTrackedSample(
            frameIndex: index,
            ptsUs: pts,
            normalizedX: x,
            normalizedY: y,
            confidence: manual ? 1.0 : 0.85,
            isManual: manual
        )
    }

    func testInitSortsAndDeduplicatesKeepingLatestAndClamps() {
        let clamped = AngleTrackedSample(
            frameIndex: -2,
            ptsUs: -10,
            normalizedX: 1.5,
            normalizedY: -0.4,
            confidence: .nan,
            isManual: false
        )
        XCTAssertEqual(clamped.frameIndex, 0)
        XCTAssertEqual(clamped.ptsUs, 0)
        XCTAssertEqual(clamped.normalizedX, 1.0, accuracy: 1e-9)
        XCTAssertEqual(clamped.normalizedY, 0.0, accuracy: 1e-9)
        XCTAssertEqual(clamped.confidence, 0.0, accuracy: 1e-9)

        let track = AnglePointTrack(
            name: "Knee",
            colorArgb: 0x00FF00,
            samples: [
                sample(5, pts: 500_000, x: 0.5, y: 0.5),
                sample(2, pts: 200_000, x: 0.2, y: 0.3),
                sample(2, pts: 200_000, x: 0.25, y: 0.35, manual: true),
            ]
        )
        XCTAssertEqual(track.samples.map(\.frameIndex), [2, 5])
        XCTAssertEqual(track.sample(atFrameIndex: 2)?.normalizedX ?? 0, 0.25, accuracy: 1e-9)
        XCTAssertEqual(track.sample(atFrameIndex: 2)?.isManual, true)
        XCTAssertNil(track.sample(atFrameIndex: 3))
    }

    func testInterpolatedNormalizedPoint() {
        let track = AnglePointTrack(
            name: "Bar",
            colorArgb: 1,
            samples: [
                sample(0, pts: 0, x: 0.2, y: 0.8),
                sample(10, pts: 1_000_000, x: 0.6, y: 0.4),
            ]
        )
        XCTAssertNil(track.interpolatedNormalizedPoint(atPtsUs: -1))
        XCTAssertNil(track.interpolatedNormalizedPoint(atPtsUs: 1_000_001))
        let mid = track.interpolatedNormalizedPoint(atPtsUs: 500_000)
        XCTAssertEqual(mid?.x ?? -1, 0.4, accuracy: 1e-9)
        XCTAssertEqual(mid?.y ?? -1, 0.6, accuracy: 1e-9)
        let exact = track.interpolatedNormalizedPoint(atPtsUs: 1_000_000)
        XCTAssertEqual(exact?.x ?? -1, 0.6, accuracy: 1e-9)
    }

    func testTrailModesSliceProperly() {
        let track = AnglePointTrack(
            name: "Hip",
            colorArgb: 2,
            samples: [
                sample(0, pts: 0, x: 0.1, y: 0.1),
                sample(1, pts: 500_000, x: 0.2, y: 0.2),
                sample(2, pts: 1_000_000, x: 0.3, y: 0.3),
                sample(3, pts: 1_500_000, x: 0.4, y: 0.4),
            ]
        )
        XCTAssertEqual(track.trailSamples(atPtsUs: 1_000_000, mode: .all).count, 4)
        XCTAssertEqual(track.trailSamples(atPtsUs: 1_000_000, mode: .full).map(\.frameIndex), [0, 1, 2])
        XCTAssertEqual(
            track.trailSamples(atPtsUs: 1_000_000, mode: .tail, tailDurationUs: 600_000).map(\.frameIndex),
            [1, 2]
        )
    }

    func testSetManualPointAndMergeTrackedTailPreservePrefix() {
        var track = AnglePointTrack(
            name: "Ankle",
            colorArgb: 3,
            samples: [
                sample(0, pts: 0, x: 0.1, y: 0.1),
                sample(1, pts: 100_000, x: 0.2, y: 0.2),
                sample(2, pts: 200_000, x: 0.3, y: 0.3),
            ]
        )
        track.setManualPoint(frameIndex: 1, ptsUs: 100_000, normalizedX: 0.22, normalizedY: 0.28)
        XCTAssertEqual(track.sample(atFrameIndex: 1)?.isManual, true)
        XCTAssertEqual(track.sample(atFrameIndex: 1)?.normalizedX ?? 0, 0.22, accuracy: 1e-9)

        track.mergeTrackedTail(
            [
                sample(1, pts: 100_000, x: 0.22, y: 0.28, manual: true),
                sample(2, pts: 200_000, x: 0.35, y: 0.36),
                sample(3, pts: 300_000, x: 0.45, y: 0.46),
            ],
            fromFrameIndex: 1
        )
        XCTAssertEqual(track.samples.map(\.frameIndex), [0, 1, 2, 3])
        XCTAssertEqual(track.sample(atFrameIndex: 0)?.normalizedX ?? 0, 0.1, accuracy: 1e-9)
        XCTAssertEqual(track.sample(atFrameIndex: 2)?.normalizedX ?? 0, 0.35, accuracy: 1e-9)
    }

    func testVisionMappingRoundTripsAndExactCornersForAllRotations() {
        let testPoints = [
            AnglePoint(x: 0.0, y: 0.0),
            AnglePoint(x: 1.0, y: 0.0),
            AnglePoint(x: 0.0, y: 1.0),
            AnglePoint(x: 0.23, y: 0.71),
        ]
        for rotation in [0, 90, 180, 270, -90, 450] {
            for pt in testPoints {
                let raw = AngleTrackVisionMapping.presentationToVisionRaw(pt, rotationDegrees: rotation)
                let back = AngleTrackVisionMapping.visionRawToPresentation(raw, rotationDegrees: rotation)
                XCTAssertEqual(back.x, pt.x, accuracy: 1e-9, "x round-trip failed for rotation \(rotation)")
                XCTAssertEqual(back.y, pt.y, accuracy: 1e-9, "y round-trip failed for rotation \(rotation)")
            }
        }

        let topLeft = AnglePoint(x: 0.0, y: 0.0)
        let r0 = AngleTrackVisionMapping.presentationToVisionRaw(topLeft, rotationDegrees: 0)
        XCTAssertEqual(r0.x, 0.0, accuracy: 1e-9)
        XCTAssertEqual(r0.y, 1.0, accuracy: 1e-9)

        let r90 = AngleTrackVisionMapping.presentationToVisionRaw(AnglePoint(x: 0.2, y: 0.8), rotationDegrees: 90)
        XCTAssertEqual(r90.x, 0.8, accuracy: 1e-9)
        XCTAssertEqual(r90.y, 0.2, accuracy: 1e-9)

        let r180 = AngleTrackVisionMapping.presentationToVisionRaw(AnglePoint(x: 0.2, y: 0.8), rotationDegrees: 180)
        XCTAssertEqual(r180.x, 0.8, accuracy: 1e-9)
        XCTAssertEqual(r180.y, 0.8, accuracy: 1e-9)

        let r270 = AngleTrackVisionMapping.presentationToVisionRaw(AnglePoint(x: 0.2, y: 0.8), rotationDegrees: 270)
        XCTAssertEqual(r270.x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(r270.y, 0.8, accuracy: 1e-9)
    }

    func testInitialVisionBoxAspectRatioAndEdgeClamping() {
        let center = AnglePoint(x: 0.5, y: 0.5)
        let box = AngleTrackVisionMapping.initialVisionBox(center: center, rawWidth: 1920, rawHeight: 1080)
        let pixelW = box.width * 1920.0
        let pixelH = box.height * 1080.0
        XCTAssertEqual(pixelW, pixelH, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(pixelW, 44.0)
        XCTAssertLessThanOrEqual(pixelW, 84.0)
        XCTAssertEqual(box.centerOffsetX, 0.0, accuracy: 1e-9)
        XCTAssertEqual(box.centerOffsetY, 0.0, accuracy: 1e-9)

        let edgeCenter = AnglePoint(x: 0.01, y: 0.99)
        let edgeBox = AngleTrackVisionMapping.initialVisionBox(center: edgeCenter, rawWidth: 1920, rawHeight: 1080)
        XCTAssertGreaterThanOrEqual(edgeBox.x, 0.0)
        XCTAssertLessThanOrEqual(edgeBox.x + edgeBox.width, 1.0 + 1e-9)
        XCTAssertGreaterThanOrEqual(edgeBox.y, 0.0)
        XCTAssertLessThanOrEqual(edgeBox.y + edgeBox.height, 1.0 + 1e-9)
        XCTAssertEqual(edgeBox.x + edgeBox.width * 0.5 + edgeBox.centerOffsetX, edgeCenter.x, accuracy: 1e-9)
        XCTAssertEqual(edgeBox.y + edgeBox.height * 0.5 + edgeBox.centerOffsetY, edgeCenter.y, accuracy: 1e-9)
    }

    func testShouldSampleFrameDecimationAndFinalFrameCapture() {
        // Seed frame always sampled
        XCTAssertTrue(AngleTrackVisionMapping.shouldSampleFrame(
            timestampUs: 0, lastSampledPtsUs: nil, lastVideoPtsUs: 1_000_000
        ))
        // 30 fps (33.3 ms step) keeps every frame
        XCTAssertTrue(AngleTrackVisionMapping.shouldSampleFrame(
            timestampUs: 33_333, lastSampledPtsUs: 0, lastVideoPtsUs: 1_000_000
        ))
        // 60 fps (16.7 ms step) keeps every frame with 15 ms cap
        XCTAssertTrue(AngleTrackVisionMapping.shouldSampleFrame(
            timestampUs: 16_667, lastSampledPtsUs: 0, lastVideoPtsUs: 1_000_000
        ))
        // 120 fps (8.33 ms step) skips first intermediate frame and samples 16.7 ms
        XCTAssertFalse(AngleTrackVisionMapping.shouldSampleFrame(
            timestampUs: 8_333, lastSampledPtsUs: 0, lastVideoPtsUs: 1_000_000
        ))
        XCTAssertTrue(AngleTrackVisionMapping.shouldSampleFrame(
            timestampUs: 16_667, lastSampledPtsUs: 0, lastVideoPtsUs: 1_000_000
        ))
        // Final frame is always captured even if within minStepUs
        XCTAssertTrue(AngleTrackVisionMapping.shouldSampleFrame(
            timestampUs: 999_000, lastSampledPtsUs: 990_000, lastVideoPtsUs: 1_000_000
        ))
        XCTAssertFalse(AngleTrackVisionMapping.shouldSampleFrame(
            timestampUs: 990_000, lastSampledPtsUs: 990_000, lastVideoPtsUs: 1_000_000
        ))
    }

    func testAffineMappingHandlesRotationsAndMirroredTransforms() {
        let testPoints = [
            AnglePoint(x: 0.0, y: 0.0),
            AnglePoint(x: 1.0, y: 0.0),
            AnglePoint(x: 0.0, y: 1.0),
            AnglePoint(x: 0.2, y: 0.8),
        ]
        let cases: [(name: String, mapping: AngleVideoAffineMapping)] = [
            ("identity", AngleVideoAffineMapping(naturalWidth: 1920, naturalHeight: 1080, a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)),
            ("rot90CW", AngleVideoAffineMapping(naturalWidth: 1920, naturalHeight: 1080, a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)),
            ("rot180", AngleVideoAffineMapping(naturalWidth: 1920, naturalHeight: 1080, a: -1, b: 0, c: 0, d: -1, tx: 1920, ty: 1080)),
            ("rot270CW", AngleVideoAffineMapping(naturalWidth: 1920, naturalHeight: 1080, a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 1920)),
            ("mirrorH", AngleVideoAffineMapping(naturalWidth: 1920, naturalHeight: 1080, a: -1, b: 0, c: 0, d: 1, tx: 1920, ty: 0)),
            ("frontPortraitMirror", AngleVideoAffineMapping(naturalWidth: 1920, naturalHeight: 1080, a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)),
        ]
        for (name, mapping) in cases {
            for pt in testPoints {
                let raw = mapping.presentationToVisionRaw(pt)
                let back = mapping.visionRawToPresentation(raw)
                XCTAssertEqual(back.x, pt.x, accuracy: 1e-9, "\(name) x round-trip failed")
                XCTAssertEqual(back.y, pt.y, accuracy: 1e-9, "\(name) y round-trip failed")
            }
        }

        // Exact corner checks
        let mirrorH = cases[4].mapping
        let mPt = mirrorH.presentationToVisionRaw(AnglePoint(x: 0.2, y: 0.8))
        XCTAssertEqual(mPt.x, 0.8, accuracy: 1e-9)
        XCTAssertEqual(mPt.y, 0.2, accuracy: 1e-9)

        let frontMirror = cases[5].mapping
        let fPt = frontMirror.presentationToVisionRaw(AnglePoint(x: 0.2, y: 0.8))
        XCTAssertEqual(fPt.x, 0.8, accuracy: 1e-9)
        XCTAssertEqual(fPt.y, 0.8, accuracy: 1e-9)
    }

    func testSmoothTrajectoryPreservesManualAndEndpointsAndReducesJitter() {
        let samples: [AngleTrackedSample] = [
            sample(0, pts: 0, x: 0.10, y: 0.50, manual: true),
            sample(1, pts: 33_333, x: 0.25, y: 0.50),
            sample(2, pts: 66_666, x: 0.30, y: 0.50, manual: true),
            sample(3, pts: 100_000, x: 0.48, y: 0.50),
            sample(4, pts: 133_333, x: 0.50, y: 0.50),
            // Large gap (> 120 ms) should skip smoothing
            sample(5, pts: 300_000, x: 0.90, y: 0.50),
            sample(6, pts: 333_333, x: 0.92, y: 0.50),
        ]
        let smoothed = AngleTrackVisionMapping.smoothTrajectory(samples)
        XCTAssertEqual(smoothed[0].normalizedX, 0.10, accuracy: 1e-9)
        // Manual interior sample untouched
        XCTAssertEqual(smoothed[2].normalizedX, 0.30, accuracy: 1e-9)
        // Interior auto-tracked sample smoothed: 0.2*0.10 + 0.6*0.25 + 0.2*0.30 = 0.23
        XCTAssertEqual(smoothed[1].normalizedX, 0.23, accuracy: 1e-9)
        // Interior auto-tracked sample smoothed: 0.2*0.30 + 0.6*0.48 + 0.2*0.50 = 0.448
        XCTAssertEqual(smoothed[3].normalizedX, 0.448, accuracy: 1e-9)
        // Sample adjacent to >120 ms gap untouched
        XCTAssertEqual(smoothed[4].normalizedX, 0.50, accuracy: 1e-9)
        XCTAssertEqual(smoothed[5].normalizedX, 0.90, accuracy: 1e-9)
        // Endpoint untouched
        XCTAssertEqual(smoothed[6].normalizedX, 0.92, accuracy: 1e-9)
    }

    func testTrailSamplesBinarySearchHandlesEdgesAndDuplicates() {
        let track = AnglePointTrack(
            name: "Elbow",
            colorArgb: 4,
            samples: (0..<10).map { i in
                sample(i, pts: Int64(i) * 100_000, x: Double(i) * 0.1, y: 0.5)
            }
        )
        XCTAssertTrue(track.trailSamples(atPtsUs: -50_000, mode: .full).isEmpty)
        XCTAssertTrue(track.trailSamples(atPtsUs: -50_000, mode: .tail, tailDurationUs: 200_000).isEmpty)
        XCTAssertEqual(
            track.trailSamples(atPtsUs: 150_000, mode: .tail, tailDurationUs: 800_000).map(\.frameIndex),
            [0, 1]
        )
        XCTAssertEqual(
            track.trailSamples(atPtsUs: 900_000, mode: .tail, tailDurationUs: 200_000).map(\.frameIndex),
            [7, 8, 9]
        )
        XCTAssertEqual(
            track.trailSamples(atPtsUs: 2_000_000, mode: .full).count,
            10
        )
        XCTAssertTrue(
            track.trailSamples(atPtsUs: 2_000_000, mode: .tail, tailDurationUs: 200_000).isEmpty
        )
    }
}
