import XCTest
@testable import OpenJumpCore

final class VideoExportCodecPolicyTests: XCTestCase {
    func testCandidateOrderDependsOnHEVCAvailability() {
        XCTAssertEqual(VideoExportCodecPolicy.candidates(hevcSupported: true), [.hevc, .h264])
        XCTAssertEqual(VideoExportCodecPolicy.candidates(hevcSupported: nil), [.hevc, .h264])
        XCTAssertEqual(VideoExportCodecPolicy.candidates(hevcSupported: false), [.h264])
    }

    func testFallbackChainEndsAtH264() {
        XCTAssertEqual(VideoExportCodecPolicy.fallback(after: .hevc), .h264)
        XCTAssertNil(VideoExportCodecPolicy.fallback(after: .h264))
        // Every candidate order must end with h264 when HEVC is attempted so a
        // rejected HEVC writer still has a compatibility path.
        for supported in [true, false, nil] as [Bool?] {
            let candidates = VideoExportCodecPolicy.candidates(hevcSupported: supported)
            XCTAssertEqual(candidates.last, .h264)
            XCTAssertEqual(Set(candidates).count, candidates.count)
        }
    }

    func testTargetBitrateUsesLowerHEVCTargetAndNeverZero() {
        XCTAssertEqual(VideoExportCodecPolicy.targetBitrate(baseBitrateBps: 10_000_000, codec: .h264), 10_000_000)
        XCTAssertEqual(VideoExportCodecPolicy.targetBitrate(baseBitrateBps: 10_000_000, codec: .hevc), 8_000_000)
        XCTAssertEqual(VideoExportCodecPolicy.targetBitrate(baseBitrateBps: 1, codec: .hevc), 1)
        XCTAssertEqual(VideoExportCodecPolicy.targetBitrate(baseBitrateBps: 0, codec: .h264), 1)
        XCTAssertEqual(VideoExportCodecPolicy.targetBitrate(baseBitrateBps: -50, codec: .hevc), 1)
        XCTAssertEqual(VideoExportCodecPolicy.hevcBitrateFraction, 0.80, accuracy: 1e-12)
    }
}
