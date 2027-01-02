import XCTest
@testable import OpenJumpCore

/// Port of `CameraProfilePolicyTest.kt` + `CameraProfilePolicyResolutionTest.kt`
/// adapted to the iOS policy (Android-matching auto order 120→60→240→30, real
/// iPhone rates only) plus `CaptureFormatDescriptor` selection tests.
final class CameraProfilePolicyTests: XCTestCase {
    private func profile(
        _ fps: Int,
        width: Int = 1920,
        height: Int = 1080,
        quality: String = "FHD",
        cameraId: String = "rear"
    ) -> CameraProductProfile {
        CameraProductProfile(
            cameraId: cameraId,
            quality: quality,
            width: width,
            height: height,
            fps: fps,
            sessionKind: fps >= 120 ? .highSpeed : .normal
        )
    }

    private func mixed() -> [CameraProductProfile] {
        [
            profile(30),
            profile(240),
            profile(240, width: 1280, height: 720, quality: "HD"),
            profile(60),
            profile(60, width: 1280, height: 720, quality: "HD"),
            profile(120),
            profile(120, width: 1280, height: 720, quality: "HD"),
        ]
    }

    // MARK: - Profile basics

    func testProfileLabelAndDegradedTier() {
        XCTAssertEqual(profile(60, width: 1280, height: 720, quality: "HD").label(), "720p · 60 fps")
        XCTAssertEqual(profile(240).label(), "1080p · 240 fps")
        XCTAssertTrue(profile(30).isDegraded)
        XCTAssertFalse(profile(60).isDegraded)
        XCTAssertEqual(profile(240).sessionKind, .highSpeed)
        XCTAssertEqual(profile(60).sessionKind, .normal)
    }

    // MARK: - Auto / manual candidates (Kotlin parity, iOS auto order)

    func testInstallationDefaultsTryPreferredThenAutoWithoutChangingManualRequests() {
        let all = [30, 60, 120, 240, 480].map { profile($0) }
        func defaults(_ fps: Int, _ available: [CameraProductProfile]) -> [Int] {
            CameraProfilePolicy.candidates(
                profiles: available, preferredFps: fps, allowAutoFallback: true
            ).map(\.fps)
        }
        XCTAssertEqual(defaults(240, all), [240, 120, 60, 30])
        XCTAssertEqual(defaults(60, all), [60, 120, 240, 30])
        XCTAssertEqual(defaults(240, all.filter { $0.fps != 240 }), [120, 60, 30])
        XCTAssertEqual(defaults(60, [profile(30)]), [30])
        XCTAssertEqual(
            CameraProfilePolicy.candidates(profiles: all, preferredFps: 60).map(\.fps),
            [60]
        )
        XCTAssertNil(CameraProfilePolicy.choose(profiles: [profile(120)], preferredFps: 240))
    }

    func testAutoOrderIs120Then60Then240ThenDegraded30() {
        XCTAssertEqual(CameraProfilePolicy.autoOrder, [120, 60, 240, 30])
        XCTAssertEqual(CameraProfilePolicy.chooseAuto(profiles: [profile(30), profile(120), profile(240)])?.fps, 120)
        XCTAssertEqual(CameraProfilePolicy.chooseAuto(profiles: [profile(30), profile(60), profile(120)])?.fps, 120)
        XCTAssertEqual(CameraProfilePolicy.chooseAuto(profiles: [profile(30), profile(60)])?.fps, 60)
        XCTAssertEqual(CameraProfilePolicy.chooseAuto(profiles: [profile(30)])?.fps, 30)
        XCTAssertNil(CameraProfilePolicy.chooseAuto(profiles: []))
    }

    func testAutoCandidatesKeepAllQualitiesWithinEachFpsInProductOrder() {
        let candidates = CameraProfilePolicy.candidates(
            profiles: [
                profile(30),
                profile(240),
                profile(60),
                profile(60, width: 1280, height: 720, quality: "HD"),
                profile(120),
                profile(120, width: 1280, height: 720, quality: "HD"),
            ],
            preferredFps: 0
        )
        XCTAssertEqual(
            candidates.map { "\($0.width)x\($0.height)@\($0.fps)" },
            [
                "1280x720@120", "1920x1080@120",
                "1280x720@60", "1920x1080@60",
                "1920x1080@240",
                "1920x1080@30",
            ]
        )
        XCTAssertEqual(CameraProfilePolicy.chooseAuto(profiles: candidates)?.fps, 120)
        XCTAssertEqual(CameraProfilePolicy.choose(profiles: candidates, preferredFps: 0)?.fps, 120)
    }

    func testSameFpsPrefers720pBefore1080p() {
        let chosen = CameraProfilePolicy.chooseAuto(
            profiles: [profile(240), profile(240, width: 1280, height: 720, quality: "HD")]
        )
        XCTAssertEqual(chosen?.width, 1280)
    }

    func testManualSelectionOnlyBindsExactFpsAndAllowsSameFpsQualityFallback() {
        XCTAssertEqual(
            CameraProfilePolicy.candidates(
                profiles: [profile(240), profile(240, width: 1280, height: 720, quality: "HD"), profile(60)],
                preferredFps: 240
            ).map(\.width),
            [1280, 1920]
        )
        XCTAssertTrue(CameraProfilePolicy.candidates(profiles: [profile(60)], preferredFps: 240).isEmpty)
        XCTAssertTrue(CameraProfilePolicy.candidates(profiles: [profile(240)], preferredFps: 120).isEmpty)
        XCTAssertEqual(
            CameraProfilePolicy.candidates(
                profiles: [profile(240), profile(120)], preferredFps: 120
            ).map(\.fps),
            [120]
        )
        XCTAssertNil(CameraProfilePolicy.choose(profiles: [profile(240)], preferredFps: 120))
    }

    func testManualResolutionBindsExactDimensionsNeverSilentlyChanges() {
        for fps in [240, 120, 60] {
            let hd = CameraProfilePolicy.candidates(
                profiles: mixed(), preferredFps: fps, resolution: .hd720p
            )
            XCTAssertEqual(hd.map { "\($0.width)x\($0.height)@\($0.fps)" }, ["1280x720@\(fps)"])
            let fhd = CameraProfilePolicy.candidates(
                profiles: mixed(), preferredFps: fps, resolution: .fhd1080p
            )
            XCTAssertEqual(fhd.map { "\($0.width)x\($0.height)@\($0.fps)" }, ["1920x1080@\(fps)"])
        }

        // Auto FPS inside a manual resolution keeps the iOS auto order.
        XCTAssertEqual(
            CameraProfilePolicy.candidates(profiles: mixed(), preferredFps: 0, resolution: .hd720p)
                .map { "\($0.width)x\($0.height)@\($0.fps)" },
            ["1280x720@120", "1280x720@60", "1280x720@240"]
        )
        XCTAssertEqual(
            CameraProfilePolicy.candidates(profiles: mixed(), preferredFps: 0, resolution: .fhd1080p)
                .map { "\($0.width)x\($0.height)@\($0.fps)" },
            ["1920x1080@120", "1920x1080@60", "1920x1080@240", "1920x1080@30"]
        )

        // Full mismatch never records the other resolution.
        XCTAssertTrue(CameraProfilePolicy.candidates(
            profiles: [profile(240)], preferredFps: 240, resolution: .hd720p
        ).isEmpty)
        XCTAssertNil(CameraProfilePolicy.choose(
            profiles: [profile(240)], preferredFps: 240, resolution: .hd720p
        ))
        XCTAssertTrue(CameraProfilePolicy.candidates(
            profiles: [], preferredFps: 120, resolution: .hd720p
        ).isEmpty)
    }

    func testUnknownDimensionsAreNeverTreatedAs720p() {
        let unknown = profile(120, width: 640, height: 480, quality: "HD")
        XCTAssertTrue(CameraProfilePolicy.candidates(
            profiles: [unknown], preferredFps: 120, resolution: .hd720p
        ).isEmpty)
        XCTAssertTrue(CameraProfilePolicy.candidates(
            profiles: [unknown], preferredFps: 120, resolution: .fhd1080p
        ).isEmpty)
        XCTAssertNil(CameraProfilePolicy.chooseAuto(profiles: [unknown], resolution: .hd720p))
        // Auto still sees the profile; only manual resolution scopes exclude it.
        XCTAssertEqual(CameraProfilePolicy.chooseAuto(profiles: [unknown]), unknown)
    }

    func testIsCompatibleGuardsExactManualRequests() {
        let hd240 = profile(240, width: 1280, height: 720, quality: "HD")
        XCTAssertTrue(CameraProfilePolicy.isCompatible(
            active: hd240, preferredFps: 240, resolution: .hd720p))
        XCTAssertFalse(CameraProfilePolicy.isCompatible(
            active: hd240, preferredFps: 240, resolution: .fhd1080p))
        XCTAssertFalse(CameraProfilePolicy.isCompatible(
            active: hd240, preferredFps: 120, resolution: .hd720p))
        XCTAssertTrue(CameraProfilePolicy.isCompatible(
            active: hd240, preferredFps: 0, resolution: .hd720p))
        XCTAssertFalse(CameraProfilePolicy.isCompatible(
            active: nil, preferredFps: 240, resolution: .hd720p))
    }

    func testManualRatesAndVisibleKeepSavedRatesWithoutPromising480() {
        XCTAssertEqual(CameraProfilePolicy.manualRates(), [60, 120, 240])
        XCTAssertEqual(CameraProfilePolicy.manualRates(known: [60, 120, 240]), [60, 120, 240])
        // A previously saved exotic rate stays visible for recovery even
        // though iPhone capture never promises it.
        XCTAssertEqual(CameraProfilePolicy.manualRates(known: [30, 960, 1920]), [60, 120, 240, 960, 1920])
        XCTAssertEqual(CameraProfilePolicy.manualRates(known: nil, selected: 960), [60, 120, 240, 960])
        XCTAssertEqual(
            CameraProfilePolicy.visible(profiles: [
                profile(480), profile(60), profile(960), profile(1920), profile(30),
            ]).map(\.fps),
            [60, 480, 960, 1920]
        )
        XCTAssertTrue(CameraProfilePolicy.isManualRate(60))
        XCTAssertTrue(CameraProfilePolicy.isManualRate(120))
        XCTAssertFalse(CameraProfilePolicy.isManualRate(30))
    }

    // MARK: - RecordingFpsPolicy

    func testRecordingFpsPolicyDefaultsAndNormalization() {
        XCTAssertEqual(RecordingFpsPolicy.defaultPreferredFpsForJumps, 240)
        XCTAssertEqual(RecordingFpsPolicy.defaultPreferredFpsForEncoder, 60)
        XCTAssertEqual(RecordingFpsPolicy.autoFps, 0)
        XCTAssertEqual(RecordingFpsPolicy.normalizePreferredFps(-5), 0)
        XCTAssertEqual(RecordingFpsPolicy.normalizePreferredFps(0), 0)
        XCTAssertEqual(RecordingFpsPolicy.normalizePreferredFps(30), 30)
        XCTAssertEqual(RecordingFpsPolicy.normalizePreferredFps(120), 120)
        XCTAssertEqual(RecordingFpsPolicy.normalizePreferredFps(240), 240)
        XCTAssertEqual(RecordingFpsPolicy.normalizeStoredFps(0), 0)
        XCTAssertEqual(RecordingFpsPolicy.normalizeStoredFps(30), 0)
        XCTAssertEqual(RecordingFpsPolicy.normalizeStoredFps(-5), 0)
        XCTAssertEqual(RecordingFpsPolicy.normalizeStoredFps(60), 60)
        XCTAssertEqual(RecordingFpsPolicy.normalizeStoredFps(120), 120)
        XCTAssertEqual(RecordingFpsPolicy.normalizeStoredFps(480), 480)
        XCTAssertEqual(
            RecordingFpsPolicy.effectiveCandidates(known: [480], selected: 0),
            [60, 120, 240, 480]
        )
        XCTAssertEqual(RecordingFpsPolicy.effectiveCandidates(), [60, 120, 240])
    }

    func testRecordingFpsStoredResolutionHandlesFreshLegacyAndSplit() {
        let fresh = RecordingFpsPolicy.resolveStored(jumpRaw: nil, encoderRaw: nil, splitDone: false)
        XCTAssertEqual(fresh.jumpFps, 240)
        XCTAssertEqual(fresh.encoderFps, 60)
        XCTAssertTrue(fresh.persistJump)
        XCTAssertTrue(fresh.persistEncoder)
        XCTAssertTrue(fresh.markSplitDone)

        let legacy = RecordingFpsPolicy.resolveStored(jumpRaw: 120, encoderRaw: nil, splitDone: false)
        XCTAssertEqual(legacy.jumpFps, 120)
        XCTAssertEqual(legacy.encoderFps, 120)
        XCTAssertTrue(legacy.persistJump)
        XCTAssertTrue(legacy.persistEncoder)

        let split = RecordingFpsPolicy.resolveStored(jumpRaw: 120, encoderRaw: nil, splitDone: true)
        XCTAssertEqual(split.jumpFps, 120)
        XCTAssertEqual(split.encoderFps, 60)
        XCTAssertFalse(split.persistJump)
        XCTAssertTrue(split.persistEncoder)
        XCTAssertFalse(split.markSplitDone)

        let auto = RecordingFpsPolicy.resolveStored(jumpRaw: 0, encoderRaw: 0, splitDone: true)
        XCTAssertEqual(auto.jumpFps, 0)
        XCTAssertEqual(auto.encoderFps, 0)

        let invalid = RecordingFpsPolicy.resolveStored(jumpRaw: 999, encoderRaw: 45, splitDone: false)
        XCTAssertEqual(invalid.jumpFps, 0)
        XCTAssertEqual(invalid.encoderFps, 0)
    }

    // MARK: - CaptureFormatDescriptor selection

    private func format(
        _ id: Int,
        width: Int = 1920,
        height: Int = 1080,
        minFPS: Double,
        maxFPS: Double,
        hdr: Bool = false,
        binned: Bool = false
    ) -> CaptureFormatDescriptor {
        CaptureFormatDescriptor(
            formatID: id,
            width: width,
            height: height,
            minFPS: minFPS,
            maxFPS: maxFPS,
            isVideoHDRSupported: hdr,
            isBinned: binned,
            mediaSubType: 0x61766331 // 'avc1'
        )
    }

    func testSelectBestFormatAutoTiersAndRangeContainment() {
        let formats = [
            format(1, minFPS: 30, maxFPS: 30),
            format(2, minFPS: 30, maxFPS: 240),
            format(3, width: 1280, height: 720, minFPS: 30, maxFPS: 120),
        ]
        XCTAssertEqual(
            CameraProfilePolicy.selectBestFormat(
                from: formats, preferredFps: 0, resolution: .auto, allowAutoFallback: false
            )?.formatID,
            3 // Auto prefers the 120 tier; 720p wins the same-fps quality order
        )
        // Outside the NTSC/IEEE-754 tolerance (0.5 fps): a 59.0-capped format
        // cannot satisfy a 60 request.
        XCTAssertNil(CameraProfilePolicy.selectBestFormat(
            from: [format(9, minFPS: 30, maxFPS: 59.0)],
            preferredFps: 60, resolution: .auto, allowAutoFallback: false
        ))
        XCTAssertEqual(
            CameraProfilePolicy.selectBestFormat(
                from: [format(9, minFPS: 60, maxFPS: 120)],
                preferredFps: 60, resolution: .auto, allowAutoFallback: false
            )?.formatID,
            9
        )
    }

    func testSelectBestFormatManualResolutionNeverSilentlyChanges() {
        let formats = [
            format(1, minFPS: 30, maxFPS: 240),
            format(2, width: 1280, height: 720, minFPS: 30, maxFPS: 60),
        ]
        XCTAssertEqual(
            CameraProfilePolicy.selectBestFormat(
                from: formats, preferredFps: 120, resolution: .fhd1080p, allowAutoFallback: false
            )?.formatID,
            1
        )
        XCTAssertNil(CameraProfilePolicy.selectBestFormat(
            from: formats, preferredFps: 120, resolution: .hd720p, allowAutoFallback: false
        ))
        // With auto fallback the FPS may drop (240→60) but the resolution
        // scope still binds: the 720p format wins, never the 1080p one.
        XCTAssertEqual(
            CameraProfilePolicy.selectBestFormat(
                from: formats, preferredFps: 240, resolution: .hd720p, allowAutoFallback: true
            )?.formatID,
            2
        )
    }

    func testSelectBestFormatAllowAutoFallbackOnlyChangesFps() {
        let formats = [
            format(1, width: 1280, height: 720, minFPS: 30, maxFPS: 120),
            format(2, width: 1280, height: 720, minFPS: 30, maxFPS: 60),
        ]
        XCTAssertNil(CameraProfilePolicy.selectBestFormat(
            from: formats, preferredFps: 240, resolution: .hd720p, allowAutoFallback: false
        ))
        XCTAssertEqual(
            CameraProfilePolicy.selectBestFormat(
                from: formats, preferredFps: 240, resolution: .hd720p, allowAutoFallback: true
            )?.formatID,
            1 // falls back to the 120 tier, same resolution
        )
    }

    func testSelectBestFormatPrefersSdrThenNonBinnedThenFormatID() {
        let hdr = format(1, minFPS: 60, maxFPS: 120, hdr: true)
        let sdr = format(2, minFPS: 60, maxFPS: 120, hdr: false)
        XCTAssertEqual(
            CameraProfilePolicy.selectBestFormat(
                from: [hdr, sdr], preferredFps: 120, resolution: .fhd1080p, allowAutoFallback: false
            )?.formatID,
            2 // SDR beats HDR regardless of id order
        )

        let binned = format(1, minFPS: 60, maxFPS: 120, binned: true)
        let unbinned = format(2, minFPS: 60, maxFPS: 120, binned: false)
        XCTAssertEqual(
            CameraProfilePolicy.selectBestFormat(
                from: [binned, unbinned], preferredFps: 120, resolution: .fhd1080p, allowAutoFallback: false
            )?.formatID,
            2 // non-binned wins the tie
        )

        let higherID = format(7, minFPS: 60, maxFPS: 120)
        let lowerID = format(3, minFPS: 60, maxFPS: 120)
        XCTAssertEqual(
            CameraProfilePolicy.selectBestFormat(
                from: [higherID, lowerID], preferredFps: 120, resolution: .fhd1080p, allowAutoFallback: false
            )?.formatID,
            3 // deterministic id tie-break
        )
    }

    func testSelectBestFormatRejectsInvalidRangesAndUnknownSizes() {
        // Inverted / non-finite ranges never qualify.
        XCTAssertNil(CameraProfilePolicy.selectBestFormat(
            from: [format(1, minFPS: 120, maxFPS: 60)],
            preferredFps: 120, resolution: .auto, allowAutoFallback: false
        ))
        XCTAssertNil(CameraProfilePolicy.selectBestFormat(
            from: [format(1, minFPS: .nan, maxFPS: 120)],
            preferredFps: 120, resolution: .auto, allowAutoFallback: false
        ))
        // Unknown size: visible in auto scope, excluded from manual scopes.
        let unknown = format(1, width: 640, height: 480, minFPS: 60, maxFPS: 120)
        XCTAssertEqual(
            CameraProfilePolicy.selectBestFormat(
                from: [unknown], preferredFps: 120, resolution: .auto, allowAutoFallback: false
            )?.formatID,
            1
        )
        XCTAssertNil(CameraProfilePolicy.selectBestFormat(
            from: [unknown], preferredFps: 120, resolution: .hd720p, allowAutoFallback: false
        ))
        XCTAssertNil(CameraProfilePolicy.selectBestFormat(
            from: [], preferredFps: 120, resolution: .auto, allowAutoFallback: true
        ))
    }

    func testSelectBestFormatMatchesNtscRatesWithinToleranceAndRejectsLowerTier() {
        let ntsc240 = format(10, width: 1280, height: 720, minFPS: 24, maxFPS: 239.976)
        let ntsc60 = format(11, width: 1920, height: 1080, minFPS: 24, maxFPS: 59.94)
        let only238 = format(12, width: 1280, height: 720, minFPS: 24, maxFPS: 238.0)

        XCTAssertEqual(
            CameraProfilePolicy.selectBestFormat(
                from: [ntsc240], preferredFps: 240, resolution: .hd720p, allowAutoFallback: false
            )?.formatID,
            10
        )
        XCTAssertEqual(
            CameraProfilePolicy.selectBestFormat(
                from: [ntsc60], preferredFps: 60, resolution: .fhd1080p, allowAutoFallback: false
            )?.formatID,
            11
        )
        XCTAssertNil(
            CameraProfilePolicy.selectBestFormat(
                from: [only238], preferredFps: 240, resolution: .hd720p, allowAutoFallback: false
            )
        )
    }
}
