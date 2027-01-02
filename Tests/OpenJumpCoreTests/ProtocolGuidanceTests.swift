import Foundation
import XCTest
@testable import OpenJumpCore

/// Ported Android `ProtocolGuidance` contract: every protocol has exactly
/// three execution cues plus camera/marking/limits/illustration keys, and
/// the marking summary drops the optional movement start when the session
/// preference snapshot does not mark it.
final class ProtocolGuidanceTests: XCTestCase {
    private let allProtocols: [SavedProtocol] = [.cmj, .sj, .abalakov, .unilateral, .dropJump, .horizontal, .asymmetry]

    func testEveryProtocolHasThreeCuesAndAllKeys() {
        for protocolKey in allProtocols {
            let guidance = ProtocolGuidanceCatalog.guidance(for: protocolKey, markMovementStart: true)
            XCTAssertNotNil(guidance, "\(protocolKey) must have a guide")
            XCTAssertEqual(guidance?.executionCueKeys.count, 3, "\(protocolKey) keeps exactly three cues")
            XCTAssertFalse(guidance?.cameraCueKey.isEmpty ?? true)
            XCTAssertFalse(guidance?.markingSummaryKey.isEmpty ?? true)
            XCTAssertFalse(guidance?.limitsKey.isEmpty ?? true)
            XCTAssertFalse(guidance?.illustrationDescriptionKey.isEmpty ?? true)
        }
    }

    func testMarkingSummaryIncludesMovementStartOnlyWhenMarked() {
        // Protocols with an optional movement start.
        for protocolKey in [SavedProtocol.cmj, .abalakov, .unilateral] {
            XCTAssertEqual(
                ProtocolGuidanceCatalog.guidance(for: protocolKey, markMovementStart: true)?.markingSummaryKey,
                "guidance.mark.vertical", "\(protocolKey) with start marked")
            XCTAssertEqual(
                ProtocolGuidanceCatalog.guidance(for: protocolKey, markMovementStart: false)?.markingSummaryKey,
                "guidance.mark.sj", "\(protocolKey) without start marked")
        }
        // Asymmetry is a shell over unilateral drafts: same preference rule.
        XCTAssertEqual(
            ProtocolGuidanceCatalog.guidance(for: .asymmetry, markMovementStart: true)?.markingSummaryKey,
            "guidance.mark.bilateral")
        XCTAssertEqual(
            ProtocolGuidanceCatalog.guidance(for: .asymmetry, markMovementStart: false)?.markingSummaryKey,
            "guidance.mark.bilateralNoStart")
    }

    func testMarkingSummaryUnchangedWithoutOptionalStart() {
        for protocolKey in [SavedProtocol.sj, .dropJump, .horizontal] {
            let withStart = ProtocolGuidanceCatalog.guidance(for: protocolKey, markMovementStart: true)
            let withoutStart = ProtocolGuidanceCatalog.guidance(for: protocolKey, markMovementStart: false)
            XCTAssertEqual(withStart, withoutStart, "\(protocolKey) has no optional start to drop")
        }
        XCTAssertEqual(
            ProtocolGuidanceCatalog.guidance(for: .dropJump, markMovementStart: false)?.markingSummaryKey,
            "guidance.mark.dropJump")
        XCTAssertEqual(
            ProtocolGuidanceCatalog.guidance(for: .horizontal, markMovementStart: false)?.cameraCueKey,
            "guidance.camera.horizontal")
    }

    func testGuidanceKeysExistInEnglishBundle() throws {
        // The English strings file is the canonical key inventory; every key
        // the catalog can return must be present there.
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/OpenJumpApple/Resources/en.lproj/Localizable.strings")
        let text = try String(contentsOf: url, encoding: .utf8)
        var keys = Set<String>()
        for protocolKey in allProtocols {
            for marked in [true, false] {
                let g = ProtocolGuidanceCatalog.guidance(for: protocolKey, markMovementStart: marked)!
                keys.formUnion(g.executionCueKeys)
                keys.insert(g.cameraCueKey)
                keys.insert(g.markingSummaryKey)
                keys.insert(g.limitsKey)
                keys.insert(g.illustrationDescriptionKey)
            }
        }
        for key in keys.sorted() {
            XCTAssertTrue(text.contains("\"\(key)\""), "missing English string for \(key)")
        }
    }
}
