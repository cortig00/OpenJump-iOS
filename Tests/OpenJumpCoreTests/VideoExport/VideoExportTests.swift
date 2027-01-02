import XCTest
@testable import OpenJumpCore

/// Slice 10D: clip-range clamping/rejection, trajectory interpolation and
/// trails, best-rep selection, and export validation/bitrate estimates.
final class VideoExportTests: XCTestCase {
    // MARK: ClipRange

    func testClipRangeClampsToContainer() {
        let range = VideoExportClipRange(startUs: -500_000, endUs: 99_000_000, durationUs: 10_000_000)
        XCTAssertEqual(range?.startUs, 0)
        XCTAssertEqual(range?.endUs, 10_000_000)
        XCTAssertEqual(range?.durationUs, 10_000_000)
    }

    func testClipRangeRejectsInvertedEmptyAndTooShort() {
        XCTAssertNil(VideoExportClipRange(startUs: 5_000_000, endUs: 4_000_000, durationUs: 10_000_000))
        XCTAssertNil(VideoExportClipRange(startUs: 5_000_000, endUs: 5_000_000, durationUs: 10_000_000))
        XCTAssertNil(VideoExportClipRange(startUs: 0, endUs: 400_000, durationUs: 10_000_000))
        XCTAssertNil(VideoExportClipRange(startUs: 0, endUs: 1_000_000, durationUs: 0))
        XCTAssertNil(VideoExportClipRange(startUs: 0, endUs: 1_000_000, durationUs: -5))
    }

    func testClipRangeRejectsTooLong() {
        XCTAssertNil(VideoExportClipRange(startUs: 0, endUs: 181_000_000, durationUs: 200_000_000))
        XCTAssertNotNil(VideoExportClipRange(startUs: 0, endUs: 180_000_000, durationUs: 200_000_000))
    }

    func testClipRangeRelativeTimeAndContains() {
        let range = VideoExportClipRange(startUs: 2_000_000, endUs: 5_000_000, durationUs: 10_000_000)!
        XCTAssertEqual(range.relativeTimeUs(2_000_000), 0)
        XCTAssertEqual(range.relativeTimeUs(3_500_000), 1_500_000)
        XCTAssertEqual(range.relativeTimeUs(1_000_000), 0)
        XCTAssertEqual(range.relativeTimeUs(9_000_000), 3_000_000)
        XCTAssertTrue(range.contains(2_000_000))
        XCTAssertTrue(range.contains(4_999_999))
        XCTAssertFalse(range.contains(5_000_000))
        XCTAssertFalse(range.contains(1_999_999))
    }

    // MARK: Best-rep selector

    private func syntheticIndex() throws -> VideoFrameIndex {
        // 600 frames @ 60 fps = 10 s.
        let times = (0..<600).map { Int64($0) * 16667 }
        return try VideoFrameIndex(
            frameTimesUs: times, durationUs: 10_000_000,
            width: 1920, height: 1080, rotationDegrees: 0
        )
    }

    func testBestRepSelectionAndTieBreak() {
        let reps = [
            VideoExportRepClipSelection(repNumber: 2, startPtsUs: 0, endPtsUs: 1, mcvMps: 0.8),
            VideoExportRepClipSelection(repNumber: 1, startPtsUs: 0, endPtsUs: 1, mcvMps: 0.8),
            VideoExportRepClipSelection(repNumber: 3, startPtsUs: 0, endPtsUs: 1, mcvMps: nil),
            VideoExportRepClipSelection(repNumber: 4, startPtsUs: 0, endPtsUs: 1, mcvMps: -1),
            VideoExportRepClipSelection(repNumber: 5, startPtsUs: 0, endPtsUs: 1, mcvMps: .nan),
        ]
        XCTAssertEqual(VideoExportClipSelector.bestRep(reps)?.repNumber, 1)
        XCTAssertNil(VideoExportClipSelector.bestRep([]))
        XCTAssertNil(VideoExportClipSelector.bestRep([reps[3]]))
    }

    func testResolveBestRepWithPaddingSnapsToFrames() throws {
        let index = try syntheticIndex()
        // Rep between 2.0s and 2.5s; padded by 300ms before / 250ms after.
        let selection = VideoExportRepClipSelection(repNumber: 1, startPtsUs: 2_000_000, endPtsUs: 2_500_000, mcvMps: 0.8)
        let range = try XCTUnwrap(VideoExportClipSelector.resolve(index: index, selection: selection))
        XCTAssertGreaterThan(range.firstFrameIndex, 0)
        XCTAssertLessThan(range.lastFrameIndex, index.frameTimesUs.count - 1)
        XCTAssertEqual(range.repNumber, 1)
        XCTAssertEqual(range.mcvMps, 0.8, accuracy: 0)
        let startUs = VideoExportClipSelector.clipStartPtsUs(index: index, range: range)
        XCTAssertTrue(startUs >= 1_700_000 && startUs <= 1_720_000, "start \(startUs)")
        let endUs = VideoExportClipSelector.clipEndPtsUsExclusive(index: index, range: range)
        XCTAssertGreaterThan(endUs, 2_500_000)
    }

    func testResolveRejectsWholeVideoAndTrackedFullRange() throws {
        let index = try syntheticIndex()
        let whole = VideoExportRepClipSelection(repNumber: 1, startPtsUs: 0, endPtsUs: 9_999_000, mcvMps: 1.0)
        XCTAssertNil(VideoExportClipSelector.resolve(index: index, selection: whole))
        XCTAssertNil(VideoExportClipSelector.resolveTrackedRange(index: index, firstFrameIndex: 0, lastFrameIndex: 599))
        XCTAssertNotNil(VideoExportClipSelector.resolveTrackedRange(index: index, firstFrameIndex: 60, lastFrameIndex: 240))
        XCTAssertNil(VideoExportClipSelector.resolveTrackedRange(index: index, firstFrameIndex: 60, lastFrameIndex: 60))
    }

    // MARK: Trajectory timeline

    private func timeline() throws -> TrajectoryTimeline {
        try TrajectoryTimeline(samples: [
            TrajectorySample(ptsUs: 0, point: TrackingPoint(x: 0, y: 100), velocityMps: 0.0, status: .tracked),
            TrajectorySample(ptsUs: 100_000, point: TrackingPoint(x: 10, y: 90), velocityMps: 1.0, status: .tracked),
            TrajectorySample(ptsUs: 200_000, point: TrackingPoint(x: 20, y: 80), velocityMps: 2.0, status: .tracked),
            TrajectorySample(ptsUs: 300_000, point: nil, velocityMps: nil, status: .lost),
            TrajectorySample(ptsUs: 400_000, point: TrackingPoint(x: 40, y: 60), velocityMps: 2.0, status: .tracked),
        ])
    }

    func testTrajectoryFloorSampling() throws {
        let tl = try timeline()
        XCTAssertEqual(tl.sampleAtOrBefore(0)?.ptsUs, 0)
        XCTAssertEqual(tl.sampleAtOrBefore(150_000)?.ptsUs, 100_000)
        XCTAssertEqual(tl.sampleAtOrBefore(250_000)?.ptsUs, 200_000)
        XCTAssertNil(tl.sampleAtOrBefore(-1))
    }

    func testTrajectoryInterpolationExactMidpoint() throws {
        let tl = try timeline()
        let mid = try XCTUnwrap(tl.interpolated(atSourcePtsUs: 150_000))
        XCTAssertEqual(mid.point?.x ?? -1, 15, accuracy: 1e-9)
        XCTAssertEqual(mid.point?.y ?? -1, 85, accuracy: 1e-9)
        XCTAssertEqual(mid.velocityMps ?? -1, 1.5, accuracy: 1e-9)
        XCTAssertEqual(mid.ptsUs, 150_000)
        // Across the LOST break, interpolation falls back to the floor sample.
        let across = tl.interpolated(atSourcePtsUs: 250_000)
        XCTAssertEqual(across?.ptsUs, 200_000)
        // Before the first sample: nil.
        XCTAssertNil(tl.interpolated(atSourcePtsUs: -5))
    }

    func testTrajectoryTrailWindowAndBreaks() throws {
        let tl = try timeline()
        let trail = tl.trail(atSourcePtsUs: 200_000, windowUs: 150_000)
        XCTAssertEqual(trail.map(\.ptsUs), [100_000, 200_000])
        // At the recovered sample the trail stops at its break flag.
        let recovered = tl.trail(atSourcePtsUs: 400_000, windowUs: 1_000_000)
        XCTAssertEqual(recovered.map(\.ptsUs), [400_000])
        XCTAssertEqual(tl.trail(atSourcePtsUs: 200_000, windowUs: 0).count, 0)
    }

    func testTrajectoryPathStepSemantics() throws {
        let tl = try timeline()
        let first = tl.samples[0]
        let step1 = trajectoryPathStep(previousPoint: TrackingPoint(x: -10, y: 110), sample: first)
        XCTAssertEqual(step1.lineFrom?.x, -10)
        XCTAssertEqual(step1.lineTo?.x, 0)
        let lost = tl.samples[3]
        let stepLost = trajectoryPathStep(previousPoint: first.point, sample: lost)
        XCTAssertNil(stepLost.lineFrom)
        XCTAssertNil(stepLost.lineTo)
        XCTAssertNil(stepLost.nextPreviousPoint)
        let recovered = tl.samples[4]
        // Kotlin rule: a recovered contiguous sample is not itself a break;
        // the carried previous point is nil after the LOST step instead.
        XCTAssertFalse(recovered.breaksPathBefore)
        let stepRec = trajectoryPathStep(previousPoint: stepLost.nextPreviousPoint, sample: recovered)
        XCTAssertNil(stepRec.lineFrom)
        XCTAssertNil(stepRec.lineTo)
        XCTAssertEqual(stepRec.nextPreviousPoint?.x, 40)
    }

    func testTrajectoryRejectsInvalidSeries() {
        XCTAssertThrowsError(try TrajectoryTimeline(samples: []))
        XCTAssertThrowsError(try TrajectoryTimeline(samples: [
            TrajectorySample(ptsUs: 100, point: TrackingPoint(x: 0, y: 0), status: .lost),
        ]))
        XCTAssertThrowsError(try TrajectoryTimeline(samples: [
            TrajectorySample(ptsUs: 200, point: TrackingPoint(x: 0, y: 0), status: .tracked),
            TrajectorySample(ptsUs: 100, point: TrackingPoint(x: 1, y: 0), status: .tracked),
        ]))
    }

    // MARK: Validator

    func testEvenDimensionsCapsAndFloors() {
        let capped = VideoExportValidator.evenDimensions(width: 3840, height: 2160)
        XCTAssertEqual(capped.width, 1920)
        XCTAssertEqual(capped.height, 1080)
        let odd = VideoExportValidator.evenDimensions(width: 751, height: 501)
        XCTAssertEqual(odd.width, 750)
        XCTAssertEqual(odd.height, 500)
        let tiny = VideoExportValidator.evenDimensions(width: 3, height: 3)
        XCTAssertEqual(tiny.width, 2)
        XCTAssertEqual(tiny.height, 2)
        let portrait = VideoExportValidator.evenDimensions(width: 1080, height: 3840)
        XCTAssertEqual(portrait.width, 540)
        XCTAssertEqual(portrait.height, 1920)
    }

    func testValidatorRejectsBadInputs() {
        XCTAssertThrowsError(try VideoExportValidator.validate(width: 0, height: 1080, fps: 60, durationUs: 1_000_000)) { error in
            XCTAssertEqual(error as? VideoExportValidationError, .invalidDimensions)
        }
        XCTAssertThrowsError(try VideoExportValidator.validate(width: 1920, height: 1080, fps: 0, durationUs: 1_000_000)) { error in
            XCTAssertEqual(error as? VideoExportValidationError, .invalidFps)
        }
        XCTAssertThrowsError(try VideoExportValidator.validate(width: 1920, height: 1080, fps: 60, durationUs: 181_000_000)) { error in
            XCTAssertEqual(error as? VideoExportValidationError, .durationTooLong)
        }
        XCTAssertThrowsError(try VideoExportValidator.validate(width: 1920, height: 1080, fps: 60, durationUs: 400_000)) { error in
            XCTAssertEqual(error as? VideoExportValidationError, .durationTooShort)
        }
        XCTAssertNoThrow(try VideoExportValidator.validate(width: 1920, height: 1080, fps: 240, durationUs: 60_000_000))
    }

    func testBitrateAndSizeEstimates() {
        let low = VideoExportValidator.estimatedBitrateBps(width: 640, height: 360, fps: 30)
        let high = VideoExportValidator.estimatedBitrateBps(width: 1920, height: 1080, fps: 240)
        XCTAssertGreaterThan(high, low)
        XCTAssertLessThanOrEqual(VideoExportValidator.estimatedBitrateBps(width: 7680, height: 4320, fps: 240), 40_000_000)
        let small = VideoExportValidator.estimatedMaxBytes(width: 1280, height: 720, fps: 60, durationUs: 10_000_000)
        let large = VideoExportValidator.estimatedMaxBytes(width: 1280, height: 720, fps: 60, durationUs: 60_000_000)
        XCTAssertGreaterThan(large, small)
        XCTAssertGreaterThan(small, 0)
    }

    // MARK: HUD model

    func testOverlayLayoutCollisionFreeSameCorner() {
        let layout = VideoExportHudLayout.compute(
            videoWidth: 1920, videoHeight: 1080,
            options: VideoExportOptions(), hasSecondaryMetrics: true)
        XCTAssertNotNil(layout.logoRect)
        XCTAssertNotNil(layout.hudRect)
        XCTAssertFalse(layout.logoRect!.overlaps(layout.hudRect!))
        let noOverlays = VideoExportHudLayout.compute(
            videoWidth: 1920, videoHeight: 1080,
            options: VideoExportOptions(showHud: false, showTrajectory: false, showLogo: false))
        XCTAssertNil(noOverlays.logoRect)
        XCTAssertNil(noOverlays.hudRect)
    }

    func testOverlayLayoutReservesInstantaneousHeightWithoutOverlap() {
        for (w, h) in [(1080, 1920), (1920, 1080)] {
            let base = VideoExportHudLayout.compute(
                videoWidth: w, videoHeight: h,
                options: VideoExportOptions(),
                hasSecondaryMetrics: true,
                hasAthleteRow: true,
                hasInstantaneousHeight: false
            )
            let withInst = VideoExportHudLayout.compute(
                videoWidth: w, videoHeight: h,
                options: VideoExportOptions(),
                hasSecondaryMetrics: true,
                hasAthleteRow: true,
                hasInstantaneousHeight: true
            )
            XCTAssertNotNil(base.hudRect)
            XCTAssertNotNil(withInst.hudRect)
            XCTAssertNotNil(withInst.logoRect)
            XCTAssertGreaterThan(withInst.hudRect!.height, base.hudRect!.height)
            XCTAssertFalse(withInst.logoRect!.overlaps(withInst.hudRect!))
        }
    }

    func testJumpHudSnapshots() {
        let spec = VideoHudJumpSpec(
            takeoffPtsUs: 1_000_000, landingPtsUs: 1_600_000, totalHeightM: 0.40,
            readyLabel: "READY", inFlightLabel: "IN FLIGHT", landedLabel: "LANDED",
            primaryLabel: "Height", heightUnit: .cm, locale: Locale(identifier: "en_US"))
        let before = VideoHudResolver.jumpSnapshot(spec: spec, atSourcePtsUs: 500_000)
        XCTAssertEqual(before.badge, "READY")
        XCTAssertEqual(before.tone, .neutral)
        let mid = VideoHudResolver.jumpSnapshot(spec: spec, atSourcePtsUs: 1_300_000)
        XCTAssertEqual(mid.badge, "IN FLIGHT")
        XCTAssertEqual(mid.tone, .active)
        XCTAssertEqual(mid.liveDetail, "0.30 s")
        XCTAssertEqual(mid.primaryValue, "40.00 cm")
        XCTAssertEqual(mid.instantaneousHeightText, mid.primaryValue)
        XCTAssertEqual(mid.instantaneousHeightM ?? -1, 0.40, accuracy: 1e-9)
        let after = VideoHudResolver.jumpSnapshot(spec: spec, atSourcePtsUs: 1_700_000)
        XCTAssertEqual(after.badge, "LANDED")
        XCTAssertEqual(after.tone, .complete)
        XCTAssertNil(after.instantaneousHeightM)
    }

    func testJumpHudUsesSelectedUnitsAndLocaleThroughoutFlight() {
        let spec = VideoHudJumpSpec(
            takeoffPtsUs: 0, landingPtsUs: 600_000, totalHeightM: 0.4413,
            readyLabel: "", inFlightLabel: "", landedLabel: "",
            primaryLabel: "Altura", heightUnit: .inches, locale: Locale(identifier: "es_ES"))
        let mid = VideoHudResolver.jumpSnapshot(spec: spec, atSourcePtsUs: 300_000)
        XCTAssertEqual(mid.primaryValue, "17,4 in")
        XCTAssertEqual(mid.instantaneousHeightText, mid.primaryValue)
        XCTAssertEqual(mid.liveDetail, "0,30 s")
        XCTAssertNil(VideoHudResolver.jumpSnapshot(spec: spec, atSourcePtsUs: 600_000).instantaneousHeightText)
    }

    func testEncoderHudSnapshots() {
        let reps = [
            VideoHudResolver.RepSegment(repNumber: 1, startPtsUs: 0, endPtsUs: 1_000_000, mcvLabel: "0.80 m/s"),
            VideoHudResolver.RepSegment(repNumber: 2, startPtsUs: 1_500_000, endPtsUs: 2_500_000, mcvLabel: "0.72 m/s", velocityLossLabel: "-10%"),
        ]
        let samples = [
            VideoHudResolver.VelocitySample(ptsUs: 1_800_000, velocityMps: 0.9, label: "0.90 m/s"),
        ]
        let active = VideoHudResolver.encoderSnapshot(
            reps: reps, velocitySamples: samples, totalReps: 2, repPrefix: "REP",
            primaryLabel: "MCV", primaryValue: "0.80 m/s", atSourcePtsUs: 1_800_000)
        XCTAssertEqual(active.badge, "REP 2/2")
        XCTAssertEqual(active.tone, .active)
        XCTAssertEqual(active.primaryValue, "0.72 m/s")
        XCTAssertEqual(active.liveDetail, "0.90 m/s")
        XCTAssertEqual(active.activeRepNumber, 2)
        XCTAssertTrue((0...60).contains(active.chartProgressBucket))
        let done = VideoHudResolver.encoderSnapshot(
            reps: reps, velocitySamples: samples, totalReps: 2, repPrefix: "REP",
            primaryLabel: "MCV", primaryValue: "0.80 m/s", atSourcePtsUs: 3_000_000)
        XCTAssertEqual(done.tone, .complete)
        XCTAssertEqual(done.liveDetail, "-10%")
        XCTAssertEqual(done.chartProgressBucket, 60)
    }

    func testEncoderSnapshotPopulatesSecondaryMetricsAndPower() {
        let reps = [
            VideoHudResolver.RepSegment(
                repNumber: 1, startPtsUs: 0, endPtsUs: 1_000_000,
                mcvLabel: "0.75 m/s", velocityLossLabel: "-12%",
                romLabel: "52 cm", peakVelocityLabel: "1.12 m/s",
                estimatedPowerLabel: "P 590 W"
            ),
        ]
        let snap = VideoHudResolver.encoderSnapshot(
            reps: reps, velocitySamples: [], totalReps: 1, repPrefix: "REP",
            primaryLabel: "MCV", primaryValue: "0.75 m/s", atSourcePtsUs: 500_000
        )
        XCTAssertEqual(snap.secondaryMetrics.map(\.label), ["ROM", "PV", "VL"])
        XCTAssertEqual(snap.secondaryMetrics.map(\.value), ["52 cm", "1.12 m/s", "-12%"])
        XCTAssertEqual(snap.estimatedPowerText, "P 590 W")
    }
}
