import Foundation
import OpenJumpCore

enum EncoderDemo: String, CaseIterable {
    case squat = "demo_encoder_squat_sample"
    case pullUp = "demo_encoder_pullup_sample"

    var exercise: EncoderExercise { self == .squat ? .squat : .pullUp }
    var titleKey: String { self == .squat ? "encoder.demoSquat" : "encoder.demoPullUp" }
}

/// Staged navigation routes for the Encoder/VBT flow (portable, testable on Linux).
enum EncoderFlowRoute: Hashable, Sendable {
    case camera
    case live
    case reference
    case result
    case lvp
}

/// The four views of an Encoder result (ported from Android 1.6 `EncoderResultView`).
enum EncoderResultTab: Int, CaseIterable, Hashable, Sendable {
    case summary = 0
    case repetitions = 1
    case analysis = 2
    case video = 3
}

/// Shared ephemeral selection state across the four tabs of an Encoder result.
struct EncoderResultSelectionState: Equatable, Sendable {
    var tab: EncoderResultTab = .summary
    var selectedOrdinal: Int?

    init(tab: EncoderResultTab = .summary, selectedOrdinal: Int? = nil) {
        self.tab = tab
        self.selectedOrdinal = selectedOrdinal
    }

    private static func defaultOrdinal(in repetitions: [EncoderRepetition]) -> Int? {
        repetitions.first(where: { $0.quality == .valid })?.ordinal ?? repetitions.first?.ordinal
    }

    static func initial(repetitions: [EncoderRepetition]) -> EncoderResultSelectionState {
        EncoderResultSelectionState(tab: .summary, selectedOrdinal: defaultOrdinal(in: repetitions))
    }

    mutating func show(_ target: EncoderResultTab) {
        tab = target
    }

    /// Selecting a repetition row navigates directly into its Analysis tab.
    mutating func selectFromList(repetitions: [EncoderRepetition], ordinal: Int) {
        guard repetitions.contains(where: { $0.ordinal == ordinal }) else { return }
        tab = .analysis
        selectedOrdinal = ordinal
    }

    /// Selecting inside Analysis or Video updates selection without switching tabs.
    mutating func selectInPlace(repetitions: [EncoderRepetition], ordinal: Int) {
        guard repetitions.contains(where: { $0.ordinal == ordinal }) else { return }
        selectedOrdinal = ordinal
    }

    /// Jumping to a repetition in the synchronized video player.
    mutating func showInVideo(repetitions: [EncoderRepetition], ordinal: Int) {
        guard repetitions.contains(where: { $0.ordinal == ordinal }) else { return }
        tab = .video
        selectedOrdinal = ordinal
    }

    /// Keeps `selectedOrdinal` valid after repetition removal or re-indexing.
    mutating func reconcile(repetitions: [EncoderRepetition]) {
        if repetitions.isEmpty {
            selectedOrdinal = nil
        } else if let current = selectedOrdinal, repetitions.contains(where: { $0.ordinal == current }) {
            return
        } else {
            selectedOrdinal = Self.defaultOrdinal(in: repetitions)
        }
    }
}
