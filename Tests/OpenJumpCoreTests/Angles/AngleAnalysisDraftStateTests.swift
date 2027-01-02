import XCTest
@testable import OpenJumpCore

/// Port of `AngleAnalysisDraftStateTest.kt` (session-level contract):
/// one source, N frames with stable ids, opaque frozen images adopted
/// before marking, revision-bounded late outcomes, explicit discard
/// confirmations and the pure finalization query.
final class AngleAnalysisDraftStateTests: XCTestCase {
    private let source = "video:content://openjump/jump-7"
    private let otherSource = "video:content://openjump/jump-8"
    private let generation: Int64 = 900
    private var defaults: AngleEditorDefaults {
        try! AngleEditorDefaults(namePrefix: "Ángulo", colorArgb: Int32(bitPattern: 0xFF33_66CC))
    }

    private func frameId(_ value: Int64) -> AngleFrameId {
        AngleFrameId(uncheckedValue: value)
    }

    private func anchor(_ index: Int, pts: Int64? = nil, source: String? = nil) throws -> AngleFrameAnchor {
        try AngleFrameAnchor(
            sourceIdentity: source ?? self.source,
            frameIndex: index,
            sourcePtsUs: pts ?? Int64(index) * 33_333
        )
    }

    private func image(_ anchor: AngleFrameAnchor, token: String? = nil) throws -> AngleFrozenImage {
        try AngleFrozenImage(token: token ?? "img-\(anchor.frameIndex)", anchor: anchor)
    }

    private func p(_ x: Double, _ y: Double) -> AnglePoint { AnglePoint(x: x, y: y) }

    private func confirmation(_ frame: AngleFrameAnchor) -> AngleFrameConfirmation {
        AngleFrameConfirmation(frame: frame, generation: generation, paused: true)
    }

    private func emptyState() throws -> AngleAnalysisDraftState {
        try AngleAnalysisDraftState.initial(sourceIdentity: source, generation: generation, defaults: defaults)
    }

    private func applied(_ outcome: AngleAnalysisDraftOutcome) throws -> AngleAnalysisDraftState {
        guard case .applied(let state) = outcome else {
            XCTFail("expected Applied, got \(outcome)")
            throw AngleContractError("expected Applied")
        }
        return state
    }

    private func rejected(_ outcome: AngleAnalysisDraftOutcome) throws -> AngleAnalysisDraftRejection {
        guard case .rejected(let reason) = outcome else {
            XCTFail("expected Rejected, got \(outcome)")
            throw AngleContractError("expected Rejected")
        }
        return reason
    }

    private func withFrame(
        _ state: AngleAnalysisDraftState,
        frameId: AngleFrameId,
        anchor: AngleFrameAnchor
    ) throws -> AngleAnalysisDraftState {
        try applied(state.addFrame(frameId: frameId, anchor: anchor))
    }

    private func withImage(
        _ state: AngleAnalysisDraftState,
        frameId: AngleFrameId,
        image: AngleFrozenImage
    ) throws -> AngleAnalysisDraftState {
        let expectation = try XCTUnwrap(state.expectationFor(frameId: frameId))
        return try applied(state.adoptFrozenImage(expectation: expectation, image: image))
    }

    private func place(
        _ state: AngleAnalysisDraftState,
        frameId: AngleFrameId,
        points: [AnglePoint]
    ) throws -> AngleAnalysisDraftState {
        var current = state
        for point in points {
            let frame = try XCTUnwrap(current.frame(frameId: frameId))
            let editorOutcome = frame.editor.placePoint(point: point, confirmation: confirmation(frame.anchor))
            let expectation = try XCTUnwrap(current.expectationFor(frameId: frameId))
            current = try applied(current.applyEditorOutcome(expectation: expectation, outcome: editorOutcome))
        }
        return current
    }

    private func completeAngle(_ state: AngleAnalysisDraftState, frameId: AngleFrameId) throws -> AngleAnalysisDraftState {
        try place(state, frameId: frameId, points: [p(100, 100), p(200, 100), p(200, 200)])
    }

    // MARK: - Initial / ready

    func testStartsEmptyAndBlocksFinalization() throws {
        let state = try emptyState()
        XCTAssertEqual(state.frameCount, 0)
        XCTAssertFalse(state.hasUnsavedData)
        XCTAssertNil(state.activeFrame())
        XCTAssertEqual(state.finalization(), .blocked(blockers: [.noFrames]))
        XCTAssertFalse(state.requiresDiscardConfirmation(frameId: frameId(1)))
    }

    func testSingleFrameWithImageAndAngleIsReady() throws {
        var state = try emptyState()
        let anchor = try self.anchor(1)
        state = try withFrame(state, frameId: frameId(1), anchor: anchor)
        state = try withImage(state, frameId: frameId(1), image: try image(anchor))
        state = try completeAngle(state, frameId: frameId(1))

        guard case .ready(let sourceIdentity, let generation, let frames) = state.finalization() else {
            return XCTFail("expected Ready, got \(state.finalization())")
        }
        XCTAssertEqual(sourceIdentity, source)
        XCTAssertEqual(generation, generation)
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames.first?.id, frameId(1))
        XCTAssertEqual(frames.first?.image.token, "img-1")
        XCTAssertEqual(frames.first?.angles.count, 1)
        XCTAssertTrue(state.hasUnsavedData)
    }

    func testBatchSelectionReorderAndDeleteKeepMeasuredFramesInTrayOrder() throws {
        var state = try emptyState()
        for id: Int64 in [1, 2, 3] {
            let frame = try anchor(Int(id) * 10)
            state = try withFrame(state, frameId: frameId(id), anchor: frame)
            state = try withImage(state, frameId: frameId(id), image: image(frame))
        }
        state = try applied(state.selectFrame(frameId: frameId(1)))
        state = try completeAngle(state, frameId: frameId(1))
        state = try applied(state.moveFrame(frameId: frameId(3), toIndex: 0))
        XCTAssertEqual(state.activeFrameId, frameId(1))
        let discarded = try XCTUnwrap(state.expectationFor(frameId: frameId(2)))
        state = try applied(state.removeFrame(expectation: discarded, confirmation: .confirmed))
        XCTAssertEqual(state.activeFrameId, frameId(1))
        guard case .blocked = state.finalization() else { return XCTFail("Missing measurement") }
        state = try applied(state.selectFrame(frameId: frameId(3)))
        state = try completeAngle(state, frameId: frameId(3))
        guard case .ready(_, _, let frames) = state.finalization() else { return XCTFail("Expected ready") }
        XCTAssertEqual(frames.map(\.image.token), ["img-30", "img-10"])
    }

    func testSwitchingFramesPreservesDraftsAnglesAndSelection() throws {
        var state = try emptyState()
        let anchor1 = try anchor(1)
        let anchor2 = try anchor(2)
        state = try withFrame(state, frameId: frameId(1), anchor: anchor1)
        state = try withFrame(state, frameId: frameId(2), anchor: anchor2)
        state = try withImage(state, frameId: frameId(1), image: try image(anchor1))
        state = try withImage(state, frameId: frameId(2), image: try image(anchor2))
        state = try place(state, frameId: frameId(1), points: [p(100, 100), p(200, 100)])
        state = try applied(state.selectFrame(frameId: frameId(2)))
        state = try completeAngle(state, frameId: frameId(2))
        state = try applied(state.selectFrame(frameId: frameId(1)))

        let frame1 = try XCTUnwrap(state.frame(frameId: frameId(1)))
        XCTAssertEqual(frame1.editor.draft.points, [p(100, 100), p(200, 100)])
        XCTAssertTrue(frame1.editor.angles.isEmpty)
        let frame2 = try XCTUnwrap(state.frame(frameId: frameId(2)))
        XCTAssertEqual(frame2.editor.angles.count, 1)
        XCTAssertEqual(state.activeFrameId, frameId(1))
        XCTAssertEqual(
            try rejected(state.selectFrame(frameId: frameId(99))),
            .unknownFrame(frameId: frameId(99))
        )
    }

    func testReorderPreservesIdentitiesDraftsSelectionAndExpectations() throws {
        var state = try emptyState()
        for index in 1...3 {
            let frameAnchor = try anchor(index)
            state = try withFrame(state, frameId: frameId(Int64(index)), anchor: frameAnchor)
            state = try withImage(state, frameId: frameId(Int64(index)), image: try image(frameAnchor))
        }
        state = try place(state, frameId: frameId(1), points: [p(100, 100)])
        let expectationBefore = try XCTUnwrap(state.expectationFor(frameId: frameId(1)))
        state = try applied(state.selectFrame(frameId: frameId(2)))
        state = try applied(state.moveFrame(frameId: frameId(3), toIndex: 0))

        XCTAssertEqual(state.frames.map(\.id), [frameId(3), frameId(1), frameId(2)])
        XCTAssertEqual(state.activeFrameId, frameId(2))
        XCTAssertEqual(state.frame(frameId: frameId(1))?.editor.draft.points, [p(100, 100)])
        XCTAssertEqual(state.expectationFor(frameId: frameId(1)), expectationBefore)
        // The pre-reorder expectation still applies (revision unchanged).
        let frame1 = try XCTUnwrap(state.frame(frameId: frameId(1)))
        let outcome = frame1.editor.placePoint(point: p(200, 100), confirmation: confirmation(frame1.anchor))
        let moved = try applied(state.applyEditorOutcome(expectation: expectationBefore, outcome: outcome))
        XCTAssertEqual(moved.frame(frameId: frameId(1))?.editor.draft.points.count, 2)
        XCTAssertEqual(
            try rejected(state.moveFrame(frameId: frameId(1), toIndex: 5)),
            .invalidFramePosition(requested: 5, frameCount: 3)
        )
    }

    // MARK: - addFrame rejections

    func testAddFrameRejectionsForeignDuplicateAndRetired() throws {
        var state = try emptyState()
        let anchor1 = try anchor(1)
        XCTAssertEqual(
            try rejected(state.addFrame(frameId: frameId(1), anchor: try anchor(1, source: otherSource))),
            .foreignSource(expectedSourceIdentity: source, receivedSourceIdentity: otherSource)
        )
        state = try withFrame(state, frameId: frameId(1), anchor: anchor1)
        XCTAssertEqual(
            try rejected(state.addFrame(frameId: frameId(1), anchor: try anchor(2))),
            .duplicateFrameId(frameId: frameId(1))
        )
        XCTAssertEqual(
            try rejected(state.addFrame(frameId: frameId(2), anchor: anchor1)),
            .duplicateFrameAnchor(existingFrameId: frameId(1), anchor: anchor1)
        )
    }

    // MARK: - Image adoption

    func testGeometryRequiresAdoptedImage() throws {
        var state = try emptyState()
        let frameAnchor = try anchor(1)
        state = try withFrame(state, frameId: frameId(1), anchor: frameAnchor)
        let frame = try XCTUnwrap(state.frame(frameId: frameId(1)))
        let editorOutcome = frame.editor.placePoint(point: p(100, 100), confirmation: confirmation(frameAnchor))
        let expectation = try XCTUnwrap(state.expectationFor(frameId: frameId(1)))
        XCTAssertEqual(
            try rejected(state.applyEditorOutcome(expectation: expectation, outcome: editorOutcome)),
            .imageNotAdopted(frameId: frameId(1))
        )
        // State untouched: editor still has no draft points.
        XCTAssertTrue(state.frame(frameId: frameId(1))?.editor.draft.points.isEmpty ?? false)
    }

    func testImageAdoptsOnlyInOwnFrameOnceWithUniqueToken() throws {
        var state = try emptyState()
        let anchor1 = try anchor(1)
        let anchor2 = try anchor(2)
        state = try withFrame(state, frameId: frameId(1), anchor: anchor1)
        state = try withFrame(state, frameId: frameId(2), anchor: anchor2)

        let expectation1 = try XCTUnwrap(state.expectationFor(frameId: frameId(1)))
        XCTAssertEqual(
            try rejected(state.adoptFrozenImage(expectation: expectation1, image: try image(anchor2))),
            .imageBoundToOtherFrame(expected: anchor1, received: anchor2)
        )
        let shared = try image(anchor1, token: "shared-token")
        state = try applied(state.adoptFrozenImage(expectation: expectation1, image: shared))
        XCTAssertEqual(state.frame(frameId: frameId(1))?.revision, 1)

        let expectation1Again = try XCTUnwrap(state.expectationFor(frameId: frameId(1)))
        XCTAssertEqual(
            try rejected(state.adoptFrozenImage(expectation: expectation1Again, image: try image(anchor1, token: "other"))),
            .imageAlreadyAdopted(frameId: frameId(1))
        )
        // Same token on another frame (with that frame's anchor) is already used.
        let expectation2 = try XCTUnwrap(state.expectationFor(frameId: frameId(2)))
        let sameTokenOtherAnchor = try image(anchor2, token: "shared-token")
        XCTAssertEqual(
            try rejected(state.adoptFrozenImage(expectation: expectation2, image: sameTokenOtherAnchor)),
            .frozenImageAlreadyUsed(token: "shared-token", frameId: frameId(1))
        )
    }

    func testReplaceImageRequiresConfirmationAndChecksAnchorFirst() throws {
        var state = try emptyState()
        let anchor1 = try anchor(1)
        let anchor2 = try anchor(2)
        state = try withFrame(state, frameId: frameId(1), anchor: anchor1)
        state = try withImage(state, frameId: frameId(1), image: try image(anchor1, token: "old"))
        let expectation = try XCTUnwrap(state.expectationFor(frameId: frameId(1)))

        XCTAssertEqual(
            try rejected(state.replaceFrozenImage(
                expectation: expectation, image: try image(anchor1, token: "new"), confirmation: .notConfirmed
            )),
            .discardConfirmationRequired(reason: .imageReplacement)
        )
        // Wrong anchor is reported before the confirmation check.
        XCTAssertEqual(
            try rejected(state.replaceFrozenImage(
                expectation: expectation, image: try image(anchor2, token: "new"), confirmation: .notConfirmed
            )),
            .imageBoundToOtherFrame(expected: anchor1, received: anchor2)
        )
        let replaced = try applied(state.replaceFrozenImage(
            expectation: expectation, image: try image(anchor1, token: "new"), confirmation: .confirmed
        ))
        XCTAssertEqual(replaced.frame(frameId: frameId(1))?.image?.token, "new")
        XCTAssertEqual(replaced.frame(frameId: frameId(1))?.revision, 2)
    }

    func testReplaceImageBlockedByGeometryKeepsFrameIntact() throws {
        var state = try emptyState()
        let frameAnchor = try anchor(1)
        state = try withFrame(state, frameId: frameId(1), anchor: frameAnchor)
        state = try withImage(state, frameId: frameId(1), image: try image(frameAnchor, token: "old"))
        state = try completeAngle(state, frameId: frameId(1))
        let before = try XCTUnwrap(state.frame(frameId: frameId(1)))
        let expectation = try XCTUnwrap(state.expectationFor(frameId: frameId(1)))

        XCTAssertEqual(
            try rejected(state.replaceFrozenImage(
                expectation: expectation, image: try image(frameAnchor, token: "new"), confirmation: .confirmed
            )),
            .imageReplacementBlockedByGeometry(frameId: frameId(1), completeAngles: 1, draftPoints: 0)
        )
        let after = try XCTUnwrap(state.frame(frameId: frameId(1)))
        XCTAssertEqual(after.image?.token, "old")
        XCTAssertEqual(after.editor.angles.count, 1)
        XCTAssertEqual(after.revision, before.revision)

        // Pending draft points block replacement too.
        var draftState = try emptyState()
        let anchor2 = try anchor(2)
        draftState = try withFrame(draftState, frameId: frameId(2), anchor: anchor2)
        draftState = try withImage(draftState, frameId: frameId(2), image: try image(anchor2, token: "img2"))
        draftState = try place(draftState, frameId: frameId(2), points: [p(100, 100), p(200, 100)])
        let draftExpectation = try XCTUnwrap(draftState.expectationFor(frameId: frameId(2)))
        XCTAssertEqual(
            try rejected(draftState.replaceFrozenImage(
                expectation: draftExpectation, image: try image(anchor2, token: "img2b"), confirmation: .confirmed
            )),
            .imageReplacementBlockedByGeometry(frameId: frameId(2), completeAngles: 0, draftPoints: 2)
        )
        XCTAssertEqual(draftState.frame(frameId: frameId(2))?.editor.draft.points.count, 2)
    }

    func testReplaceImageWithoutGeometryRetiresOldTokenAndSameImageIsNoOp() throws {
        var state = try emptyState()
        let anchor1 = try anchor(1)
        let anchor2 = try anchor(2)
        state = try withFrame(state, frameId: frameId(1), anchor: anchor1)
        state = try withFrame(state, frameId: frameId(2), anchor: anchor2)
        let oldImage = try image(anchor1, token: "old")
        state = try withImage(state, frameId: frameId(1), image: oldImage)

        // Same image: still requires confirmation, then a true no-op.
        let expectation = try XCTUnwrap(state.expectationFor(frameId: frameId(1)))
        XCTAssertEqual(
            try rejected(state.replaceFrozenImage(
                expectation: expectation, image: oldImage, confirmation: .notConfirmed
            )),
            .discardConfirmationRequired(reason: .imageReplacement)
        )
        let sameState = try applied(state.replaceFrozenImage(
            expectation: expectation, image: oldImage, confirmation: .confirmed
        ))
        XCTAssertEqual(sameState, state)

        // Real replacement retires the old token everywhere.
        state = try applied(state.replaceFrozenImage(
            expectation: expectation, image: try image(anchor1, token: "new"), confirmation: .confirmed
        ))
        let expectation2 = try XCTUnwrap(state.expectationFor(frameId: frameId(2)))
        XCTAssertEqual(
            try rejected(state.adoptFrozenImage(
                expectation: expectation2, image: try image(anchor2, token: "old")
            )),
            .frozenImageRetired(token: "old")
        )
    }

    func testStaleExpectationsRejectedInSourceGenerationRevisionOrder() throws {
        var state = try emptyState()
        let frameAnchor = try anchor(1)
        state = try withFrame(state, frameId: frameId(1), anchor: frameAnchor)
        let staleExpectation = try XCTUnwrap(state.expectationFor(frameId: frameId(1)))
        state = try withImage(state, frameId: frameId(1), image: try image(frameAnchor))

        // Old revision no longer applies (image adoption bumped it).
        XCTAssertEqual(
            try rejected(state.adoptFrozenImage(
                expectation: staleExpectation, image: try image(frameAnchor, token: "late")
            )),
            .staleFrameRevision(frameId: frameId(1), expectedRevision: 0, actualRevision: 1)
        )
        // Wrong source beats revision.
        let foreignExpectation = try AngleDraftExpectation(
            sourceIdentity: otherSource, generation: generation, frameId: frameId(1), revision: 0
        )
        XCTAssertEqual(
            try rejected(state.adoptFrozenImage(
                expectation: foreignExpectation, image: try image(frameAnchor, token: "late")
            )),
            .foreignSource(expectedSourceIdentity: source, receivedSourceIdentity: otherSource)
        )
        // Wrong generation beats revision.
        let staleGeneration = try AngleDraftExpectation(
            sourceIdentity: source, generation: generation + 1, frameId: frameId(1), revision: 0
        )
        XCTAssertEqual(
            try rejected(state.adoptFrozenImage(
                expectation: staleGeneration, image: try image(frameAnchor, token: "late")
            )),
            .staleGeneration(expectedGeneration: generation, receivedGeneration: generation + 1)
        )
        // Unknown frame beats revision too.
        let unknownExpectation = try AngleDraftExpectation(
            sourceIdentity: source, generation: generation, frameId: frameId(99), revision: 0
        )
        XCTAssertEqual(
            try rejected(state.adoptFrozenImage(
                expectation: unknownExpectation, image: try image(frameAnchor, token: "late")
            )),
            .unknownFrame(frameId: frameId(99))
        )
    }

    func testApplyEditorOutcomeRejectsForeignStaleAndMismatchedEditors() throws {
        var state = try emptyState()
        let frameAnchor = try anchor(1)
        state = try withFrame(state, frameId: frameId(1), anchor: frameAnchor)
        state = try withImage(state, frameId: frameId(1), image: try image(frameAnchor))
        let expectation = try XCTUnwrap(state.expectationFor(frameId: frameId(1)))

        // Foreign-source editor.
        let foreignEditor = try AngleEditorState.initial(
            sourceIdentity: otherSource, generation: generation, defaults: defaults
        )
        let foreignOutcome = foreignEditor.placePoint(
            point: p(100, 100),
            confirmation: AngleFrameConfirmation(
                frame: try anchor(1, source: otherSource), generation: generation, paused: true
            )
        )
        XCTAssertEqual(
            try rejected(state.applyEditorOutcome(expectation: expectation, outcome: foreignOutcome)),
            .foreignSource(expectedSourceIdentity: source, receivedSourceIdentity: otherSource)
        )

        // Stale-generation editor.
        let staleEditor = try AngleEditorState.initial(
            sourceIdentity: source, generation: generation + 1, defaults: defaults
        )
        let staleOutcome = staleEditor.placePoint(
            point: p(100, 100),
            confirmation: AngleFrameConfirmation(frame: frameAnchor, generation: generation + 1, paused: true)
        )
        XCTAssertEqual(
            try rejected(state.applyEditorOutcome(expectation: expectation, outcome: staleOutcome)),
            .staleGeneration(expectedGeneration: generation, receivedGeneration: generation + 1)
        )

        // Anchor-mismatched editor (same source/generation, other frame).
        let otherAnchor = try anchor(9)
        let mismatchedEditor = try AngleEditorState.initial(
            sourceIdentity: source, generation: generation, defaults: defaults
        )
        let mismatchedOutcome = mismatchedEditor.placePoint(
            point: p(100, 100), confirmation: confirmation(otherAnchor)
        )
        XCTAssertEqual(
            try rejected(state.applyEditorOutcome(expectation: expectation, outcome: mismatchedOutcome)),
            .frameAnchorMismatch(frameId: frameId(1), expected: frameAnchor, received: otherAnchor)
        )

        // Editor rejections propagate typed, state untouched.
        let frame = try XCTUnwrap(state.frame(frameId: frameId(1)))
        let rejectedOutcome = frame.editor.placePoint(
            point: p(100, 100), confirmation: AngleFrameConfirmation(frame: frameAnchor, generation: generation + 1, paused: true)
        )
        XCTAssertEqual(
            try rejected(state.applyEditorOutcome(expectation: expectation, outcome: rejectedOutcome)),
            .editorRejected(editorRejection: .staleGeneration(
                expectedGeneration: generation, receivedGeneration: generation + 1
            ))
        )
        XCTAssertEqual(state.frame(frameId: frameId(1))?.revision, expectation.revision)
    }

    // MARK: - Removal / discard

    func testRemoveFrameWithDataRequiresConfirmationAndRetiresIds() throws {
        var state = try emptyState()
        let anchor1 = try anchor(1)
        let anchor2 = try anchor(2)
        state = try withFrame(state, frameId: frameId(1), anchor: anchor1)
        state = try withFrame(state, frameId: frameId(2), anchor: anchor2)
        state = try withImage(state, frameId: frameId(1), image: try image(anchor1, token: "gone"))
        state = try applied(state.selectFrame(frameId: frameId(1)))
        XCTAssertTrue(state.requiresDiscardConfirmation(frameId: frameId(1)))

        let expectation = try XCTUnwrap(state.expectationFor(frameId: frameId(1)))
        XCTAssertEqual(
            try rejected(state.removeFrame(expectation: expectation, confirmation: .notConfirmed)),
            .discardConfirmationRequired(reason: .frameRemoval)
        )
        state = try applied(state.removeFrame(expectation: expectation, confirmation: .confirmed))
        XCTAssertNil(state.frame(frameId: frameId(1)))
        XCTAssertNil(state.activeFrameId)
        XCTAssertEqual(
            try rejected(state.addFrame(frameId: frameId(1), anchor: try anchor(3))),
            .retiredFrameId(frameId: frameId(1))
        )
        let expectation2 = try XCTUnwrap(state.expectationFor(frameId: frameId(2)))
        XCTAssertEqual(
            try rejected(state.adoptFrozenImage(
                expectation: expectation2, image: try image(anchor2, token: "gone")
            )),
            .frozenImageRetired(token: "gone")
        )
    }

    func testEmptyFrameRemovableWithoutConfirmation() throws {
        var state = try emptyState()
        let frameAnchor = try anchor(1)
        state = try withFrame(state, frameId: frameId(1), anchor: frameAnchor)
        XCTAssertFalse(state.requiresDiscardConfirmation(frameId: frameId(1)))
        let expectation = try XCTUnwrap(state.expectationFor(frameId: frameId(1)))
        let removed = try applied(state.removeFrame(expectation: expectation, confirmation: .notConfirmed))
        XCTAssertTrue(removed.frames.isEmpty)
    }

    func testDiscardFrameDraftRequiresConfirmationWithPoints() throws {
        var state = try emptyState()
        let frameAnchor = try anchor(1)
        state = try withFrame(state, frameId: frameId(1), anchor: frameAnchor)
        state = try withImage(state, frameId: frameId(1), image: try image(frameAnchor))
        state = try place(state, frameId: frameId(1), points: [p(100, 100), p(200, 100)])
        let expectation = try XCTUnwrap(state.expectationFor(frameId: frameId(1)))

        XCTAssertEqual(
            try rejected(state.discardFrameDraft(expectation: expectation, confirmation: .notConfirmed)),
            .discardConfirmationRequired(reason: .draftWithPoints)
        )
        let discarded = try applied(state.discardFrameDraft(expectation: expectation, confirmation: .confirmed))
        XCTAssertTrue(discarded.frame(frameId: frameId(1))?.editor.draft.points.isEmpty ?? false)
        XCTAssertEqual(discarded.frame(frameId: frameId(1))?.anchor, frameAnchor)
        XCTAssertEqual(discarded.frame(frameId: frameId(1))?.revision, (expectation.revision + 1))

        // Empty draft discard is a no-op without confirmation.
        let emptyExpectation = try XCTUnwrap(discarded.expectationFor(frameId: frameId(1)))
        XCTAssertEqual(
            try applied(discarded.discardFrameDraft(expectation: emptyExpectation, confirmation: .notConfirmed)),
            discarded
        )
    }

    func testFinalizationEnumeratesBlockersInFrameOrder() throws {
        var state = try emptyState()
        let anchor1 = try anchor(1)
        let anchor2 = try anchor(2)
        state = try withFrame(state, frameId: frameId(1), anchor: anchor1)
        state = try withFrame(state, frameId: frameId(2), anchor: anchor2)
        state = try withImage(state, frameId: frameId(2), image: try image(anchor2))
        // Frame 1: no image yet, but place() needs an image — emulate a
        // pending draft by adopting then placing, then use frame 2 rules:
        // instead verify with image-less frame 1 + imaged frame 2.
        state = try place(state, frameId: frameId(2), points: [p(100, 100)])

        guard case .blocked(let blockers) = state.finalization() else {
            return XCTFail("expected Blocked, got \(state.finalization())")
        }
        XCTAssertEqual(blockers, [
            .missingImage(frameId: frameId(1)),
            .noCompleteAngle(frameId: frameId(1)),
            .pendingDraft(frameId: frameId(2), placedPoints: 1),
            .noCompleteAngle(frameId: frameId(2)),
        ])
    }

    func testLateCaptureAfterReplacementDoesNotResurrectOldImage() throws {
        var state = try emptyState()
        let frameAnchor = try anchor(1)
        state = try withFrame(state, frameId: frameId(1), anchor: frameAnchor)
        let firstExpectation = try XCTUnwrap(state.expectationFor(frameId: frameId(1)))
        state = try applied(state.adoptFrozenImage(
            expectation: firstExpectation, image: try image(frameAnchor, token: "capture-1")
        ))
        let replaceExpectation = try XCTUnwrap(state.expectationFor(frameId: frameId(1)))
        state = try applied(state.replaceFrozenImage(
            expectation: replaceExpectation,
            image: try image(frameAnchor, token: "capture-2"),
            confirmation: .confirmed
        ))
        // A late adopt carrying the pre-replacement expectation is stale.
        XCTAssertEqual(
            try rejected(state.adoptFrozenImage(
                expectation: replaceExpectation, image: try image(frameAnchor, token: "capture-1")
            )),
            .staleFrameRevision(frameId: frameId(1), expectedRevision: 1, actualRevision: 2)
        )
        XCTAssertEqual(state.frame(frameId: frameId(1))?.image?.token, "capture-2")
    }
}
