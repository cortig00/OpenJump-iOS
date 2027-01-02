import XCTest
@testable import OpenJumpCore

final class PlaybackSpeedTests: XCTestCase {
    func testSupportedRatesNormalizationAndLabels() {
        XCTAssertEqual(PlaybackSpeed.supportedRates, [1.0, 0.5, 0.25])
        XCTAssertEqual(PlaybackSpeed.normalized(1.0), 1.0)
        XCTAssertEqual(PlaybackSpeed.normalized(0.5), 0.5)
        XCTAssertEqual(PlaybackSpeed.normalized(0.25), 0.25)
        XCTAssertEqual(PlaybackSpeed.normalized(0.6), 0.5)
        XCTAssertEqual(PlaybackSpeed.normalized(0.2), 0.25)
        XCTAssertEqual(PlaybackSpeed.normalized(0), 1.0)
        XCTAssertEqual(PlaybackSpeed.normalized(-1), 1.0)
        XCTAssertEqual(PlaybackSpeed.normalized(.nan), 1.0)
        XCTAssertEqual(PlaybackSpeed.normalized(.infinity), 1.0)
        XCTAssertTrue(PlaybackSpeed.isSupported(0.5))
        XCTAssertFalse(PlaybackSpeed.isSupported(0.6))
        XCTAssertFalse(PlaybackSpeed.isSupported(.nan))
        XCTAssertEqual(PlaybackSpeed.label(1.0), "1×")
        XCTAssertEqual(PlaybackSpeed.label(0.5), "0.5×")
        XCTAssertEqual(PlaybackSpeed.label(0.25), "0.25×")
        XCTAssertEqual(PlaybackSpeed.label(0.6), "0.5×")
        XCTAssertEqual(PlaybackSpeed.label(1.0, locale: Locale(identifier: "en_US")), "1×")
        XCTAssertEqual(PlaybackSpeed.label(0.5, locale: Locale(identifier: "en_US")), "0.5×")
        XCTAssertEqual(PlaybackSpeed.label(0.25, locale: Locale(identifier: "fr_FR")), "0,25×")
    }

    func testOutputTimeMappingStretchesSlowMotion() {
        XCTAssertEqual(PlaybackSpeed.outputUs(sourceRelativeUs: 1_000_000, rate: 1.0), 1_000_000)
        XCTAssertEqual(PlaybackSpeed.outputUs(sourceRelativeUs: 1_000_000, rate: 0.5), 2_000_000)
        XCTAssertEqual(PlaybackSpeed.outputUs(sourceRelativeUs: 1_000_000, rate: 0.25), 4_000_000)
        XCTAssertEqual(PlaybackSpeed.outputUs(sourceRelativeUs: 16_667, rate: 0.5), 33_334)
        XCTAssertEqual(PlaybackSpeed.outputUs(sourceRelativeUs: 16_667, rate: 0.25), 66_668)
        XCTAssertEqual(PlaybackSpeed.outputDurationUs(sourceDurationUs: 3_000_000, rate: 0.5), 6_000_000)
        // Negative/zero source clamps to zero; huge values saturate.
        XCTAssertEqual(PlaybackSpeed.outputUs(sourceRelativeUs: -5, rate: 0.5), 0)
        XCTAssertEqual(PlaybackSpeed.outputUs(sourceRelativeUs: 0, rate: 0.25), 0)
        XCTAssertEqual(PlaybackSpeed.outputUs(sourceRelativeUs: Int64.max, rate: 0.25), Int64.max)
        // Invalid rate falls back to identity.
        XCTAssertEqual(PlaybackSpeed.outputUs(sourceRelativeUs: 500, rate: 0), 500)
    }

    func testAudioOnlyForNormalSpeed() {
        XCTAssertTrue(PlaybackSpeed.supportsAudio(rate: 1.0))
        XCTAssertFalse(PlaybackSpeed.supportsAudio(rate: 0.5))
        XCTAssertFalse(PlaybackSpeed.supportsAudio(rate: 0.25))
        XCTAssertFalse(PlaybackSpeed.supportsAudio(rate: 0.6))
    }

    func testExportOptionsDefaultAndSlowRatePreserved() {
        let defaults = VideoExportOptions()
        XCTAssertEqual(defaults.playbackRate, 1.0)
        let slow = VideoExportOptions(playbackRate: 0.5)
        XCTAssertEqual(slow.playbackRate, 0.5)
        XCTAssertEqual(slow.trajectoryMode, defaults.trajectoryMode)
        XCTAssertEqual(slow.trajectoryWindowUs, defaults.trajectoryWindowUs)
    }
}
