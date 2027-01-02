import XCTest
import OpenJumpCore
@testable import OpenJumpApple

final class MobilityDraftTests: XCTestCase {
    func testSaveRejectsDoubleTapAndRequiresFreshDraftAfterSuccess() {
        var draft = MobilityDraft()
        draft.inputs[.ankleLunge] = ("12", "")
        draft.omitted.insert(MobilitySideKey(test: .ankleLunge, side: .right))
        draft.notes = "Trial"
        XCTAssertTrue(draft.beginSave())
        XCTAssertFalse(draft.beginSave())
        let saved = SavedMobilityEvaluation(ownerID: UUID(), readings: [.init(test: .ankleLunge, left: 12)])
        draft.finishSave(saved)
        XCTAssertFalse(draft.beginSave())
        XCTAssertEqual(draft.saved, saved)
        let previousID = draft.id
        draft = MobilityDraft()
        XCTAssertNotEqual(previousID, draft.id)
        XCTAssertTrue(draft.inputs.isEmpty)
        XCTAssertTrue(draft.omitted.isEmpty)
        XCTAssertTrue(draft.notes.isEmpty)
        XCTAssertNil(draft.saved)
        XCTAssertTrue(draft.isEditable)
    }

    func testFailedSavePreservesInputAndAllowsRetry() {
        var draft = MobilityDraft()
        draft.inputs[.ankleLunge] = ("12", "")
        XCTAssertTrue(draft.beginSave())
        draft.finishSave(nil)
        XCTAssertEqual(draft.inputs[.ankleLunge]?.left, "12")
        XCTAssertTrue(draft.beginSave())
    }

    func testHasUnsavedInputTracksFieldsOmittedAndNotes() {
        var draft = MobilityDraft()
        XCTAssertFalse(draft.hasUnsavedInput)
        draft.inputs[.ankleLunge] = ("  ", "")
        XCTAssertFalse(draft.hasUnsavedInput)
        draft.inputs[.ankleLunge] = ("10.5", "")
        XCTAssertTrue(draft.hasUnsavedInput)
        draft.inputs[.ankleLunge] = ("", "")
        draft.omitted.insert(MobilitySideKey(test: .ankleLunge, side: .left))
        XCTAssertTrue(draft.hasUnsavedInput)
        draft.omitted.removeAll()
        draft.notes = "Tight ankle"
        XCTAssertTrue(draft.hasUnsavedInput)
        XCTAssertTrue(draft.beginSave())
        draft.finishSave(SavedMobilityEvaluation(ownerID: UUID(), readings: [.init(test: .ankleLunge, left: 10.5)]))
        XCTAssertFalse(draft.hasUnsavedInput)
    }

    func testDraftAthleteBindingPinsOnUnsavedDataAndConfirmsSwitch() {
        let ana = UUID()
        let luis = UUID()
        var binding = DraftAthleteBinding()

        // Empty draft follows active athlete freely.
        binding.bindIfNeeded(ownerID: ana, hasUnsavedData: false)
        XCTAssertEqual(binding.pinnedOwnerID, ana)
        XCTAssertEqual(binding.switchDecision(incomingOwnerID: luis, hasUnsavedData: false), .allowDirectly)

        // Entering data pins Ana; switching to Luis requires confirmation.
        binding.bindIfNeeded(ownerID: ana, hasUnsavedData: true)
        binding.bindIfNeeded(ownerID: luis, hasUnsavedData: true)
        XCTAssertEqual(binding.pinnedOwnerID, ana)
        XCTAssertEqual(
            binding.switchDecision(incomingOwnerID: luis, hasUnsavedData: true),
            .requiresConfirmation(currentOwnerID: ana, incomingOwnerID: luis)
        )
        XCTAssertEqual(binding.switchDecision(incomingOwnerID: ana, hasUnsavedData: true), .allowDirectly)

        // Clearing binding after "Start fresh" switches cleanly to Luis.
        binding.clearBinding(newOwnerID: luis)
        XCTAssertEqual(binding.pinnedOwnerID, luis)
    }
}
