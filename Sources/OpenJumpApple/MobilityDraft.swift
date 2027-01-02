import Foundation
import OpenJumpCore

/// A new draft clears trial data while leaving the selected routine in the view.
struct MobilityDraft {
    let id = UUID()
    var inputs: [MobilityTest: (left: String, right: String)] = [:]
    var omitted: Set<MobilitySideKey> = []
    var notes = ""
    private(set) var busy = false
    private(set) var saved: SavedMobilityEvaluation?

    var isEditable: Bool { !busy && saved == nil }

    var hasUnsavedInput: Bool {
        guard saved == nil else { return false }
        let hasText = inputs.values.contains {
            !$0.left.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !$0.right.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return hasText || !omitted.isEmpty || !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    mutating func beginSave() -> Bool {
        guard isEditable else { return false }
        busy = true
        return true
    }

    mutating func finishSave(_ evaluation: SavedMobilityEvaluation?) {
        saved = evaluation
        busy = false
    }
}

/// Pins an unsaved form draft (Mobility, F-V) to the athlete active when the
/// user entered the first value, preventing silent reassignment on picker changes.
struct DraftAthleteBinding: Equatable {
    enum SwitchDecision: Equatable {
        case allowDirectly
        case requiresConfirmation(currentOwnerID: UUID, incomingOwnerID: UUID?)
    }

    private(set) var pinnedOwnerID: UUID?

    mutating func bindIfNeeded(ownerID: UUID?, hasUnsavedData: Bool) {
        if hasUnsavedData {
            if pinnedOwnerID == nil {
                pinnedOwnerID = ownerID
            }
        } else {
            pinnedOwnerID = ownerID
        }
    }

    func switchDecision(incomingOwnerID: UUID?, hasUnsavedData: Bool) -> SwitchDecision {
        guard hasUnsavedData, let pinnedOwnerID, pinnedOwnerID != incomingOwnerID else {
            return .allowDirectly
        }
        return .requiresConfirmation(currentOwnerID: pinnedOwnerID, incomingOwnerID: incomingOwnerID)
    }

    mutating func clearBinding(newOwnerID: UUID?) {
        pinnedOwnerID = newOwnerID
    }
}
