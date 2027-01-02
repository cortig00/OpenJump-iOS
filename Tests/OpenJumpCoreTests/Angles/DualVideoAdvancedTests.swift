import XCTest
@testable import OpenJumpCore

final class DualVideoAdvancedTests: XCTestCase {
    func testMasterSlotBSymmetricallyDrivesA() {
        var nav = DualVideoNavigation()
        // A at 30 fps (~33.3 ms), B at 240 fps (~4.167 ms)
        let timesA: [Int64] = (0..<10).map { Int64($0) * 33_333 }
        let timesB: [Int64] = (0..<80).map { Int64($0) * 4_167 }
        nav.setTimes(timesA, for: .a)
        nav.setTimes(timesB, for: .b)
        nav.setMaster(.b)
        XCTAssertTrue(nav.controlsB)
        XCTAssertEqual(nav.effectiveMasterSlot, .b)
        nav.seek(8)
        XCTAssertEqual(nav.indexB, 8)
        XCTAssertEqual(nav.indexA, 1)
        // Next frame on B is fine-grained (+1 B frame, still A #1)
        nav.seek(9)
        XCTAssertEqual(nav.indexB, 9)
        XCTAssertEqual(nav.indexA, 1)
        XCTAssertEqual(nav.residualOffsetUs, timesA[1] - timesB[9])
        // Clamped end reports nil residual
        nav.setTimes([0, 10_000], for: .a)
        nav.setMaster(.b)
        nav.seek(70)
        XCTAssertEqual(nav.secondaryLimit, .after)
        XCTAssertNil(nav.residualOffsetUs)
    }

    func testSwapSlotsPreservesSyncAnchorsAndPhases() {
        var nav = DualVideoNavigation()
        nav.setTimes([0, 100, 200, 300], for: .a)
        nav.setTimes([500, 550, 600, 650, 700], for: .b)
        nav.seek(1)
        nav.select(.adjustB)
        nav.seek(2)
        nav.syncHere()
        nav.setPhaseEnd(for: .a, index: 3)
        nav.setPhaseEnd(for: .b, index: 4)
        nav.swapSlots()
        XCTAssertEqual(nav.syncIndexA, 2)
        XCTAssertEqual(nav.syncIndexB, 1)
        XCTAssertEqual(nav.phaseEndIndexA, 4)
        XCTAssertEqual(nav.phaseEndIndexB, 3)
        XCTAssertEqual(nav.phaseDurationAUs, 100)
        XCTAssertEqual(nav.phaseDurationBUs, 200)
        XCTAssertEqual(nav.phaseDeltaUs, 100)
    }

    func testPhaseNormalizationAlignsProgressAcrossDifferentTempos() {
        var nav = DualVideoNavigation()
        // A phase = 100_000 µs (sync at 0, end at 2); B phase = 200_000 µs (sync at 0, end at 4)
        nav.setTimes([0, 50_000, 100_000, 150_000], for: .a)
        nav.setTimes([0, 50_000, 100_000, 150_000, 200_000, 250_000], for: .b)
        nav.setPhaseEnd(for: .a, index: 2)
        nav.setPhaseEnd(for: .b, index: 4)
        XCTAssertTrue(nav.canNormalizePhase)
        XCTAssertEqual(nav.phaseDeltaUs, 100_000)

        nav.phaseNormalized = true
        XCTAssertEqual(nav.activePhaseRatio, 2.0, accuracy: 1e-9)
        nav.seek(1) // 50% of A
        XCTAssertEqual(nav.indexB, 2) // 50% of B
        XCTAssertEqual(nav.phaseProgress ?? -1, 0.5, accuracy: 1e-9)
        nav.seek(2) // 100% of A
        XCTAssertEqual(nav.indexB, 4) // 100% of B
        XCTAssertEqual(nav.phaseProgress ?? -1, 1.0, accuracy: 1e-9)

        // Track phase end markers line up at 100% when normalized
        let trackA = nav.track(.a, zoom: 1)
        let trackB = nav.track(.b, zoom: 1)
        XCTAssertEqual(trackA?.phaseEnd ?? -1, trackB?.phaseEnd ?? -2, accuracy: 1e-9)

        // Re-syncing clears phases
        nav.syncHere()
        XCTAssertFalse(nav.canNormalizePhase)
        XCTAssertFalse(nav.phaseNormalized)
    }

    func testViewportMirrorAndTwoPointAlignment() {
        var viewports = DualVideoViewports()
        viewports[.a].toggleMirror()
        XCTAssertTrue(viewports[.a].mirrored)
        XCTAssertTrue(viewports[.a].isIdentity)
        XCTAssertTrue(viewports[.a].hasAnyTransform)

        let size = CGSize(width: 300, height: 400)
        XCTAssertFalse(viewports.alignByTwoPoints(
            a1: CGPoint(x: 100, y: 100), a2: CGPoint(x: 101, y: 101),
            b1: CGPoint(x: 100, y: 100), b2: CGPoint(x: 200, y: 200),
            in: size
        ))

        // B is half the size of A -> B zooms to 2x
        XCTAssertTrue(viewports.alignByTwoPoints(
            a1: CGPoint(x: 150, y: 100), a2: CGPoint(x: 150, y: 300),
            b1: CGPoint(x: 150, y: 150), b2: CGPoint(x: 150, y: 250),
            in: size
        ))
        XCTAssertEqual(viewports[.b].zoom, 2.0, accuracy: 1e-6)
        XCTAssertEqual(viewports[.a].zoom, 1.0, accuracy: 1e-6)
        XCTAssertTrue(viewports[.a].mirrored) // Mirror preserved

        // A is half the size of B -> A zooms to 2x
        XCTAssertTrue(viewports.alignByTwoPoints(
            a1: CGPoint(x: 150, y: 150), a2: CGPoint(x: 150, y: 250),
            b1: CGPoint(x: 150, y: 100), b2: CGPoint(x: 150, y: 300),
            in: size
        ))
        XCTAssertEqual(viewports[.a].zoom, 2.0, accuracy: 1e-6)
        viewports[.a].resetZoomAndPan()
        XCTAssertTrue(viewports[.a].isIdentity)
        XCTAssertTrue(viewports[.a].mirrored)

        viewports.swapSlots()
        XCTAssertTrue(viewports[.b].mirrored)
        XCTAssertFalse(viewports[.a].mirrored)
    }

    func testQuickAngleComparisonAndPresetRoundTrip() throws {
        let angleA = DualVideoQuickAngle(
            slot: .a, frameIndex: 0,
            a: AnglePoint(x: 0, y: 100), b: AnglePoint(x: 0, y: 0), c: AnglePoint(x: 100, y: 0),
            colorArgb: Int32(bitPattern: 0xFF2DD4BF)
        )
        let angleB = DualVideoQuickAngle(
            slot: .b, frameIndex: 0,
            a: AnglePoint(x: 0, y: 100), b: AnglePoint(x: 0, y: 0), c: AnglePoint(x: 100, y: 100),
            colorArgb: Int32(bitPattern: 0xFF22D3EE)
        )
        let summary = try XCTUnwrap(DualVideoAngleComparison.summarize(anglesA: [angleA], anglesB: [angleB]))
        XCTAssertEqual(summary.degreesA, 90.0, accuracy: 1e-6)
        XCTAssertEqual(summary.degreesB, 45.0, accuracy: 1e-6)
        XCTAssertEqual(summary.deltaDegrees, -45.0, accuracy: 1e-6)
        XCTAssertNotNil(angleA.toCoreAngle(localID: 1))

        let preset = DualVideoComparisonPreset(
            title: "CMJ Test",
            sourceA: .archivedJump(UUID()),
            sourceB: .archivedEncoder(UUID()),
            labelA: "Jump 1",
            labelB: "Squat 1",
            syncIndexA: 10, syncIndexB: 20,
            phaseEndIndexA: 30, phaseEndIndexB: 50,
            phaseNormalized: true, masterIsB: true,
            mirroredA: true, mirroredB: false,
            startMark: 5, endMark: 40, commonOnly: true,
            layoutRaw: "overlay", overlayBlendRaw: "wipeVertical",
            opacity: 0.6, wipeFraction: 0.5
        )
        let encoded = try JSONEncoder().encode(preset)
        let decoded = try JSONDecoder().decode(DualVideoComparisonPreset.self, from: encoded)
        XCTAssertEqual(decoded, preset)
    }

    func testExportScheduleSubsamples240fpsAt1xAndKeepsSmoothAt025x() {
        var nav = DualVideoNavigation()
        let times240: [Int64] = (0...240).map { Int64($0) * 4_167 }
        nav.setTimes(times240, for: .a)
        let plan1x = DualVideoExportSchedule.build(
            navigation: nav, timesA: times240, timesB: [], playbackRate: 1.0, maxOutputFps: 60.0
        )
        XCTAssertLessThanOrEqual(plan1x.effectiveFps, 60.1)
        XCTAssertLessThan(plan1x.frames.count, 75)
        XCTAssertEqual(plan1x.frames.first?.indexA, 0)
        XCTAssertEqual(plan1x.frames.last?.indexA, 240)

        let planSlow = DualVideoExportSchedule.build(
            navigation: nav, timesA: times240, timesB: [], playbackRate: 0.25, maxOutputFps: 60.0
        )
        XCTAssertGreaterThan(planSlow.frames.count, 200)
        XCTAssertLessThanOrEqual(planSlow.effectiveFps, 60.1)
    }

    func testExportSizingScalesPointsUpAndCapsLargeDimensionsEvenly() {
        let phone = DualVideoExportSizing.outputDimensions(for: CGSize(width: 374, height: 320), maxSide: 1280)
        XCTAssertEqual(phone.width, 1280)
        XCTAssertEqual(phone.height, 1094)
        XCTAssertEqual(Int(phone.width) % 2, 0)
        XCTAssertEqual(Int(phone.height) % 2, 0)

        let uhd = DualVideoExportSizing.outputDimensions(for: CGSize(width: 3840, height: 2160), maxSide: 1280)
        XCTAssertEqual(uhd.width, 1280)
        XCTAssertEqual(uhd.height, 720)

        let bad = DualVideoExportSizing.outputDimensions(for: CGSize(width: CGFloat.nan, height: -10), maxSide: 1280)
        XCTAssertEqual(bad.width, 1280)
        XCTAssertGreaterThanOrEqual(bad.height, 2)
        XCTAssertEqual(Int(bad.height) % 2, 0)
    }

    func testCIRectConversionFromUIKitTopDown() {
        let topPane = DualVideoExportSizing.ciRect(fromUIRect: CGRect(x: 0, y: 0, width: 640, height: 300), canvasHeight: 720)
        XCTAssertEqual(topPane, CGRect(x: 0, y: 420, width: 640, height: 300))

        let bottomPane = DualVideoExportSizing.ciRect(fromUIRect: CGRect(x: 0, y: 302, width: 640, height: 300), canvasHeight: 720)
        XCTAssertEqual(bottomPane, CGRect(x: 0, y: 118, width: 640, height: 300))

        let topWipe = DualVideoExportSizing.ciRect(fromUIRect: CGRect(x: 0, y: 0, width: 1280, height: 200), canvasHeight: 720)
        XCTAssertEqual(topWipe, CGRect(x: 0, y: 520, width: 1280, height: 200))
    }
}
