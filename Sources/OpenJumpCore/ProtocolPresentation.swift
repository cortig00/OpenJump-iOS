import Foundation

/// Shared presentation contracts for saved jump protocols (S1, frozen for
/// later slices). No formulas, no unit conversion, no mutation: pure mapping
/// over already-saved values.
public enum ProtocolPresentation {
    /// Asset names in `Assets.xcassets` illustrating `protocolKey`.
    ///
    /// - cmj/sj/abalakov/dropJump: the single matching illustration.
    /// - unilateral: the LEFT/RIGHT image matching `side`; when `side` is nil
    ///   both images are returned as a side-by-side comparison, but the setup
    ///   control itself always stays LEFT/RIGHT.
    /// - horizontal/asymmetry (unsupported): empty, so callers never present
    ///   them as supported features merely because art exists.
    public static func illustrationAssets(for protocolKey: SavedProtocol, side: String?) -> [String] {
        switch protocolKey {
        case .cmj:
            return ["jump_cmj"]
        case .sj:
            return ["jump_sj"]
        case .abalakov:
            return ["jump_abalakov"]
        case .dropJump:
            return ["jump_drop_jump"]
        case .unilateral:
            if side == "LEFT" { return ["jump_unilateral_left"] }
            if side == "RIGHT" { return ["jump_unilateral_right"] }
            return ["jump_unilateral_left", "jump_unilateral_right"]
        case .horizontal:
            return ["horizontal_jump_male"]
        case .asymmetry:
            return []
        }
    }

    /// The dominant metric for a saved measurement list. Prefers RSI for
    /// drop-jump (`RSI`, then `RSI_MOD`), height (`HEIGHT_CM`, then
    /// `JUMP_HEIGHT`) for the other temporal protocols, with a deterministic
    /// lowest-ordinal fallback. Returns nil for empty lists. Never mutates.
    public static func primaryMetric(in metrics: [SavedMetric], protocolKey: SavedProtocol) -> SavedMetric? {
        guard !metrics.isEmpty else { return nil }
        let preferred: [String]
        if protocolKey == .dropJump {
            preferred = ["RSI", "RSI_MOD"]
        } else {
            preferred = ["HEIGHT_CM", "JUMP_HEIGHT"]
        }
        for key in preferred {
            if let match = metrics.filter({ $0.key.uppercased() == key }).min(by: { $0.ordinal < $1.ordinal }) {
                return match
            }
        }
        return metrics.min(by: { $0.ordinal < $1.ordinal })
    }
}

/// Localized, UI-only execution contract for a protocol guide (ported from
/// Android `ProtocolGuidance`). Values are localization keys, never text:
/// exactly three execution cues keep setup scannable.
public struct ProtocolGuidance: Equatable, Sendable {
    public let executionCueKeys: [String]
    public let cameraCueKey: String
    public let markingSummaryKey: String
    public let limitsKey: String
    public let illustrationDescriptionKey: String

    public init(
        executionCueKeys: [String],
        cameraCueKey: String,
        markingSummaryKey: String,
        limitsKey: String,
        illustrationDescriptionKey: String
    ) {
        self.executionCueKeys = executionCueKeys
        self.cameraCueKey = cameraCueKey
        self.markingSummaryKey = markingSummaryKey
        self.limitsKey = limitsKey
        self.illustrationDescriptionKey = illustrationDescriptionKey
    }
}

public enum ProtocolGuidanceCatalog {
    /// Guidance for `protocolKey`, or nil when the protocol has no guide.
    /// `markMovementStart` mirrors the preference snapshot of the session
    /// about to start, so the marking summary lists only the events the
    /// selector will actually ask for.
    public static func guidance(for protocolKey: SavedProtocol, markMovementStart: Bool = false) -> ProtocolGuidance? {
        guard let base = guidance[protocolKey] else { return nil }
        return base.withMarkingMode(protocolKey, markMovementStart: markMovementStart)
    }

    private static let guidance: [SavedProtocol: ProtocolGuidance] = [
        .cmj: ProtocolGuidance(
            executionCueKeys: ["guidance.cmj.1", "guidance.cmj.2", "guidance.cmj.3"],
            cameraCueKey: "guidance.camera.vertical",
            markingSummaryKey: "guidance.mark.vertical",
            limitsKey: "guidance.limits.manual",
            illustrationDescriptionKey: "guidance.illustration.cmj"),
        .sj: ProtocolGuidance(
            executionCueKeys: ["guidance.sj.1", "guidance.sj.2", "guidance.sj.3"],
            cameraCueKey: "guidance.camera.vertical",
            markingSummaryKey: "guidance.mark.sj",
            limitsKey: "guidance.limits.manual",
            illustrationDescriptionKey: "guidance.illustration.sj"),
        .abalakov: ProtocolGuidance(
            executionCueKeys: ["guidance.abalakov.1", "guidance.abalakov.2", "guidance.abalakov.3"],
            cameraCueKey: "guidance.camera.vertical",
            markingSummaryKey: "guidance.mark.vertical",
            limitsKey: "guidance.limits.manual",
            illustrationDescriptionKey: "guidance.illustration.abalakov"),
        .unilateral: ProtocolGuidance(
            executionCueKeys: ["guidance.unilateral.1", "guidance.unilateral.2", "guidance.unilateral.3"],
            cameraCueKey: "guidance.camera.vertical",
            markingSummaryKey: "guidance.mark.vertical",
            limitsKey: "guidance.limits.manual",
            illustrationDescriptionKey: "guidance.illustration.unilateral"),
        .asymmetry: ProtocolGuidance(
            executionCueKeys: ["guidance.bilateral.1", "guidance.bilateral.2", "guidance.bilateral.3"],
            cameraCueKey: "guidance.camera.vertical",
            markingSummaryKey: "guidance.mark.bilateral",
            limitsKey: "guidance.limits.bilateral",
            illustrationDescriptionKey: "guidance.illustration.bilateral"),
        .dropJump: ProtocolGuidance(
            executionCueKeys: ["guidance.dropJump.1", "guidance.dropJump.2", "guidance.dropJump.3"],
            cameraCueKey: "guidance.camera.dropJump",
            markingSummaryKey: "guidance.mark.dropJump",
            limitsKey: "guidance.limits.manual",
            illustrationDescriptionKey: "guidance.illustration.dropJump"),
        .horizontal: ProtocolGuidance(
            executionCueKeys: ["guidance.horizontal.1", "guidance.horizontal.2", "guidance.horizontal.3"],
            cameraCueKey: "guidance.camera.horizontal",
            markingSummaryKey: "guidance.mark.horizontal",
            limitsKey: "guidance.limits.horizontal",
            illustrationDescriptionKey: "guidance.illustration.horizontal"),
    ]
}

extension ProtocolGuidance {
    /// Only protocols whose optional start can be left unmarked change their
    /// summary. ASYMMETRY is a comparison shell over UNILATERAL drafts: those
    /// always carry the optional start, so the bilateral flow follows the
    /// same preference even though its own definition declares no events.
    fileprivate func withMarkingMode(_ protocolKey: SavedProtocol, markMovementStart: Bool) -> ProtocolGuidance {
        guard !markMovementStart else { return self }
        let hadOptionalStart = protocolKey == .asymmetry
            || TemporalJumpDraft.optionalEvents(for: protocolKey).contains(.movementStart)
        guard hadOptionalStart else { return self }
        return ProtocolGuidance(
            executionCueKeys: executionCueKeys,
            cameraCueKey: cameraCueKey,
            markingSummaryKey: protocolKey == .asymmetry ? "guidance.mark.bilateralNoStart" : "guidance.mark.sj",
            limitsKey: limitsKey,
            illustrationDescriptionKey: illustrationDescriptionKey)
    }
}
