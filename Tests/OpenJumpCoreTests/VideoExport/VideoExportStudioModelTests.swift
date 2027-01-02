import XCTest
@testable import OpenJumpCore

final class VideoExportStudioModelTests: XCTestCase {
    private let locale = Locale(identifier: "en_US_POSIX")

    private func jumpSpec(takeoff: Int64?, landing: Int64?, heightM: Double? = 0.44) -> VideoHudSpec {
        VideoHudSpec(
            title: "CMJ",
            subtitle: "Flight time",
            primaryLabel: "Jump height",
            primaryValue: "44.00 cm",
            secondaryMetrics: [VideoHudMetricText(label: "Flight time", value: "600 ms")],
            estimatedPowerMetrics: [VideoHudMetricText(label: "Est. peak power", value: "3,500 W")],
            estimatedPowerNote: "Est. Sayers (1999)",
            athleteName: "Cesar",
            dateLabel: "23 Dec 2026",
            jumpTimeline: VideoHudJumpTimeline(
                takeoffPtsUs: takeoff,
                landingPtsUs: landing,
                readyLabel: "READY",
                inFlightLabel: "IN FLIGHT",
                landedLabel: "LANDED",
                heightM: heightM,
                heightUnit: .cm,
                locale: locale
            )
        )
    }

    func testJumpFrameStateReadyFlightAndLanded() {
        let spec = jumpSpec(takeoff: 1_000_000, landing: 1_600_000)
        let ready = VideoHudResolver.frameState(spec: spec, atSourcePtsUs: 800_000)
        XCTAssertEqual(ready.statusBadge, "READY")
        XCTAssertEqual(ready.statusTone, .neutral)
        XCTAssertNil(ready.liveDetail)
        XCTAssertNil(ready.instantaneousHeightText)

        let flight = VideoHudResolver.frameState(spec: spec, atSourcePtsUs: 1_300_000)
        XCTAssertEqual(flight.statusBadge, "IN FLIGHT")
        XCTAssertEqual(flight.statusTone, .active)
        XCTAssertEqual(flight.liveDetail, "0.30 s")
        XCTAssertNotNil(flight.instantaneousHeightText)
        XCTAssertEqual(flight.flightElapsedS ?? 0, 0.30, accuracy: 1e-9)
        // Parabola peaks at 0.44 m mid-flight (0.6 s span -> 0.3 s).
        XCTAssertEqual(flight.instantaneousHeightText, "44.00 cm")

        let landed = VideoHudResolver.frameState(spec: spec, atSourcePtsUs: 1_650_000)
        XCTAssertEqual(landed.statusBadge, "LANDED")
        XCTAssertEqual(landed.statusTone, .complete)
        XCTAssertNil(landed.instantaneousHeightText)
    }

    func testJumpFrameStateWithoutTakeoffIsNeutral() {
        let spec = jumpSpec(takeoff: nil, landing: nil)
        let state = VideoHudResolver.frameState(spec: spec, atSourcePtsUs: 500_000)
        XCTAssertNil(state.statusBadge)
        XCTAssertEqual(state.statusTone, .neutral)
        XCTAssertEqual(state.primaryValue, "44.00 cm")
    }

    private func encoderSpec() -> VideoHudSpec {
        let rep1 = VideoHudEncoderRepSegment(
            repNumber: 1, startPtsUs: 100_000, endPtsUs: 500_000,
            mcvLabel: "0.80 m/s", mcvMps: 0.80,
            secondaryMetrics: [
                VideoHudMetricText(label: "PV", value: "1.20 m/s"),
                VideoHudMetricText(label: "ROM", value: "52 cm"),
            ],
            telemetryPoints: [
                VideoHudRepTelemetryPoint(progress: 0.0, velocityMps: 0.1, normalizedPosition: 0.0),
                VideoHudRepTelemetryPoint(progress: 0.5, velocityMps: 0.9, normalizedPosition: 0.5),
                VideoHudRepTelemetryPoint(progress: 1.0, velocityMps: 0.2, normalizedPosition: 1.0),
            ]
        )
        let rep2 = VideoHudEncoderRepSegment(
            repNumber: 2, startPtsUs: 700_000, endPtsUs: 1_100_000,
            mcvLabel: "0.72 m/s", mcvMps: 0.72,
            velocityLossLabel: "-10.0%",
            secondaryMetrics: [VideoHudMetricText(label: "PV", value: "1.05 m/s")],
            telemetryPoints: [
                VideoHudRepTelemetryPoint(progress: 0.0, velocityMps: 0.1, normalizedPosition: 0.0),
                VideoHudRepTelemetryPoint(progress: 0.5, velocityMps: 0.8, normalizedPosition: 0.5),
                VideoHudRepTelemetryPoint(progress: 1.0, velocityMps: 0.1, normalizedPosition: 1.0),
            ]
        )
        return VideoHudSpec(
            title: "Squat",
            subtitle: "80 kg · 2 Reps",
            primaryLabel: "Best MCV",
            primaryValue: "0.80 m/s",
            secondaryMetrics: [VideoHudMetricText(label: "PV", value: "1.20 m/s")],
            athleteName: "Cesar",
            encoderReps: [rep1, rep2],
            encoderVelocitySamples: [
                VideoHudEncoderVelocitySample(ptsUs: 100_000, speedLabel: "0.10 m/s", verticalVelocityMps: 0.10),
                VideoHudEncoderVelocitySample(ptsUs: 300_000, speedLabel: "1.10 m/s", verticalVelocityMps: 1.10),
                VideoHudEncoderVelocitySample(ptsUs: 800_000, speedLabel: "0.80 m/s", verticalVelocityMps: 0.80),
            ],
            repPrefix: "REP",
            totalReps: 2,
            chartMaxVelMps: 1.4,
            chartMinVelMps: -0.4,
            chartBestPeakVelMps: 1.20,
            chartVelUnit: "m/s",
            chartPosUnit: "cm",
            chartPosRangeLabel: "52 cm",
            chartMaxVelLabel: "1.36",
            chartBestPeakVelLabel: "1.20"
        )
    }

    func testEncoderFrameStateActiveRepAndLiveSpeed() {
        let spec = encoderSpec()
        let state = VideoHudResolver.frameState(spec: spec, atSourcePtsUs: 300_000)
        XCTAssertEqual(state.statusBadge, "REP 1/2")
        XCTAssertEqual(state.statusTone, .active)
        XCTAssertEqual(state.primaryValue, "0.80 m/s")
        XCTAssertEqual(state.liveDetail, "1.10 m/s")
        XCTAssertEqual(state.activeRepNumber, 1)
        XCTAssertEqual(state.secondaryMetrics.map(\.label), ["PV", "ROM"])
        XCTAssertEqual(state.chartRepNumber, 1)
        XCTAssertEqual(state.chartPoints.count, 3)
        // 200 ms / 400 ms = 0.5 -> bucket 30.
        XCTAssertEqual(state.chartProgressBucket, 30)
    }

    func testEncoderFrameStateCompletedRepUsesLossAndFullChart() {
        let spec = encoderSpec()
        let state = VideoHudResolver.frameState(spec: spec, atSourcePtsUs: 1_200_000)
        XCTAssertEqual(state.statusBadge, "REP 2/2")
        XCTAssertEqual(state.statusTone, .complete)
        XCTAssertEqual(state.primaryValue, "0.72 m/s")
        XCTAssertEqual(state.liveDetail, "-10.0%")
        XCTAssertEqual(state.activeRepNumber, 2)
        XCTAssertEqual(state.chartProgressBucket, VideoHudResolver.chartProgressBuckets)
        XCTAssertEqual(state.secondaryMetrics.map(\.label), ["PV"])
    }

    func testEncoderFrameStateBeforeFirstSample() {
        let spec = encoderSpec()
        let state = VideoHudResolver.frameState(spec: spec, atSourcePtsUs: 10_000)
        XCTAssertEqual(state.statusBadge, "REP 0/2")
        XCTAssertEqual(state.statusTone, .neutral)
        XCTAssertEqual(state.primaryValue, "0.80 m/s")
        XCTAssertEqual(state.chartProgressBucket, -1)
    }

    func testHudSpecCapabilities() {
        XCTAssertTrue(encoderSpec().hasLiveTelemetryChart)
        XCTAssertFalse(encoderSpec().hasEstimatedPower)
        XCTAssertFalse(jumpSpec(takeoff: 0, landing: 1).hasLiveTelemetryChart)
        XCTAssertTrue(jumpSpec(takeoff: 0, landing: 1).hasEstimatedPower)
    }

    func testExportProfileDownscalesAndSelectsBitrate() {
        let uhd60 = VideoExportProfile.make(presentationWidth: 3840, presentationHeight: 2160, fps: 60)
        XCTAssertEqual(uhd60.targetWidth, 1920)
        XCTAssertEqual(uhd60.targetHeight, 1080)
        XCTAssertEqual(uhd60.effectiveFrameRate, 60)
        XCTAssertEqual(uhd60.targetVideoBitrate, 10_000_000)
        XCTAssertTrue(uhd60.requiresDownscale)

        let uhd30 = VideoExportProfile.make(presentationWidth: 3840, presentationHeight: 2160, fps: 30)
        XCTAssertEqual(uhd30.targetVideoBitrate, 6_000_000)

        let uhd120 = VideoExportProfile.make(presentationWidth: 3840, presentationHeight: 2160, fps: 120)
        XCTAssertEqual(uhd120.targetVideoBitrate, 10_000_000)
        XCTAssertEqual(uhd120.effectiveFrameRate, 120)

        let portrait = VideoExportProfile.make(presentationWidth: 1080, presentationHeight: 1920, fps: 30)
        XCTAssertEqual(portrait.targetWidth, 1080)
        XCTAssertEqual(portrait.targetHeight, 1920)
        XCTAssertEqual(portrait.targetVideoBitrate, 6_000_000)
        XCTAssertFalse(portrait.requiresDownscale)

        let hd60 = VideoExportProfile.make(presentationWidth: 1280, presentationHeight: 720, fps: 60)
        XCTAssertEqual(hd60.targetVideoBitrate, 6_000_000)

        let sd30 = VideoExportProfile.make(presentationWidth: 640, presentationHeight: 360, fps: 30)
        XCTAssertEqual(sd30.targetVideoBitrate, 2_500_000)

        let landscape4K = VideoExportProfile.make(presentationWidth: 2880, presentationHeight: 2160, fps: 30)
        XCTAssertEqual(landscape4K.targetWidth, 1440)
        XCTAssertEqual(landscape4K.targetHeight, 1080)
        XCTAssertEqual(landscape4K.targetVideoBitrate, 6_000_000)

        let portrait4K = VideoExportProfile.make(presentationWidth: 2160, presentationHeight: 2880, fps: 30)
        XCTAssertEqual(portrait4K.targetWidth, 1080)
        XCTAssertEqual(portrait4K.targetHeight, 1440)
    }

    func testExportProfileDefaultsFpsAndKeepsEvenDimensions() {
        let unknown = VideoExportProfile.make(presentationWidth: 1001, presentationHeight: 901, fps: nil)
        XCTAssertEqual(unknown.effectiveFrameRate, 30)
        XCTAssertEqual(unknown.targetWidth % 2, 0)
        XCTAssertEqual(unknown.targetHeight % 2, 0)
    }

    func testAudioSelectionKeepsCompatibleDefault() {
        let candidates = [
            VideoExportAudioCandidate(mimeType: "audio/mp4a-latm", rendererSupported: true),
            VideoExportAudioCandidate(mimeType: "audio/aac", rendererSupported: true),
        ]
        let selected = VideoExportAudioSelection.select(
            defaultIndex: 1,
            candidates: candidates,
            muxerSupportedMimeTypes: ["audio/mp4a-latm"]
        )
        XCTAssertEqual(selected, 0)
    }

    func testAudioSelectionFallsBackToFirstCompatibleTrack() {
        let candidates = [
            VideoExportAudioCandidate(mimeType: "audio/apac", rendererSupported: true),
            VideoExportAudioCandidate(mimeType: "audio/mp4a-latm", rendererSupported: true),
        ]
        let selected = VideoExportAudioSelection.select(
            defaultIndex: 0,
            candidates: candidates,
            muxerSupportedMimeTypes: ["audio/mp4a-latm"]
        )
        XCTAssertEqual(selected, 1)
    }

    func testAudioSelectionReturnsNilWhenNothingCompatible() {
        let candidates = [
            VideoExportAudioCandidate(mimeType: "audio/apac", rendererSupported: true),
            VideoExportAudioCandidate(mimeType: "audio/mp4a-latm", rendererSupported: false),
            VideoExportAudioCandidate(mimeType: nil, rendererSupported: true),
        ]
        XCTAssertNil(VideoExportAudioSelection.select(
            defaultIndex: 0,
            candidates: candidates,
            muxerSupportedMimeTypes: ["audio/mp4a-latm"]
        ))
    }

    func testOptionsDefaultsMatchAndroidStudio() {
        let options = VideoExportOptions()
        XCTAssertTrue(options.showHud)
        XCTAssertTrue(options.showLogo)
        XCTAssertTrue(options.showTrajectory)
        XCTAssertTrue(options.showLiveChart)
        XCTAssertTrue(options.includeEstimatedPower)
        XCTAssertFalse(options.includeAthleteName)
        XCTAssertFalse(options.lightTheme)
        XCTAssertEqual(options.trajectoryMode, .perRep)
        XCTAssertEqual(options.logoCorner, .topLeft)
        XCTAssertEqual(options.hudCorner, .bottomLeft)
    }

    func testHudLayoutStacksSameCornerAndPlacesLightThemeIdentically() {
        var dark = VideoExportOptions()
        dark.logoCorner = .bottomRight
        dark.hudCorner = .bottomRight
        var light = dark
        light.lightTheme = true
        light.hudCorner = .topRight
        let layoutDark = VideoExportHudLayout.compute(
            videoWidth: 1920, videoHeight: 1080, options: dark,
            hasSecondaryMetrics: true, hasAthleteRow: true, hasRepDots: true,
            hasLiveChart: true, hasEstimatedPowerRow: true
        )
        let layoutLight = VideoExportHudLayout.compute(
            videoWidth: 1920, videoHeight: 1080, options: light,
            hasSecondaryMetrics: true, hasAthleteRow: true, hasRepDots: true,
            hasLiveChart: true, hasEstimatedPowerRow: true
        )
        XCTAssertNotNil(layoutDark.logoRect)
        XCTAssertNotNil(layoutDark.hudRect)
        XCTAssertFalse(layoutDark.logoRect!.overlaps(layoutDark.hudRect!))
        XCTAssertNotNil(layoutLight.hudRect)
        XCTAssertFalse(layoutLight.logoRect!.overlaps(layoutLight.hudRect!))
    }
}
