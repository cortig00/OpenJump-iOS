import XCTest
@testable import OpenJumpCore

/// Port of `AngleEditorStateTest.kt` + `AngleEditorNameLimitTest.kt`
/// onto the Swift value-semantics state. Helpers mirror the Kotlin ones.
final class AngleEditorStateTests: XCTestCase {
    private let source = "video:content://openjump/jump-1"
    private let generation: Int64 = 7
    private var anchor: AngleFrameAnchor {
        try! AngleFrameAnchor(sourceIdentity: source, frameIndex: 42, sourcePtsUs: 1_000_000)
    }
    private var otherFrame: AngleFrameAnchor {
        try! AngleFrameAnchor(sourceIdentity: source, frameIndex: 43, sourcePtsUs: 1_033_333)
    }
    private var defaults: AngleEditorDefaults {
        try! AngleEditorDefaults(namePrefix: "Ángulo", colorArgb: Int32(bitPattern: 0xFF33_66CC))
    }

    private func p(_ x: Double, _ y: Double) -> AnglePoint { AnglePoint(x: x, y: y) }

    private func confirm(
        frame: AngleFrameAnchor? = nil,
        generation: Int64? = nil,
        paused: Bool = true
    ) -> AngleFrameConfirmation {
        AngleFrameConfirmation(
            frame: frame ?? anchor,
            generation: generation ?? self.generation,
            paused: paused
        )
    }

    private func editor() throws -> AngleEditorState {
        try AngleEditorState.initial(sourceIdentity: source, generation: generation, defaults: defaults)
    }

    private func applied(_ outcome: AngleEditorOutcome) throws -> AngleEditorState {
        guard case .applied(let state) = outcome else {
            XCTFail("expected Applied, got \(outcome)")
            throw AngleContractError("expected Applied")
        }
        return state
    }

    private func rejected(_ outcome: AngleEditorOutcome) throws -> AngleEditorRejection {
        guard case .rejected(let reason) = outcome else {
            XCTFail("expected Rejected, got \(outcome)")
            throw AngleContractError("expected Rejected")
        }
        return reason
    }

    private func completeAngle(
        _ state: AngleEditorState,
        a: AnglePoint? = nil,
        b: AnglePoint? = nil,
        c: AnglePoint? = nil,
        selectOnComplete: Bool = true
    ) throws -> AngleEditorState {
        let afterA = try applied(state.placePoint(point: a ?? p(100, 100), confirmation: confirm()))
        let afterB = try applied(afterA.placePoint(point: b ?? p(200, 100), confirmation: confirm()))
        return try applied(afterB.placePoint(
            point: c ?? p(200, 200), confirmation: confirm(), selectOnComplete: selectOnComplete
        ))
    }

    private func persistedAngle(
        _ id: Int64,
        _ name: String,
        a: AnglePoint? = nil,
        b: AnglePoint? = nil,
        c: AnglePoint? = nil,
        visible: Bool = true
    ) throws -> Angle {
        try Angle(
            id: AngleId(uncheckedValue: id),
            name: name,
            colorArgb: defaults.colorArgb,
            visible: visible,
            markers: AngleMarkers(a: a ?? p(100, 100), b: b ?? p(200, 100), c: c ?? p(200, 200))
        )
    }

    func testFirstPointAnchorsAndThirdCreatesAngleSelected() throws {
        let initial = try editor()
        XCTAssertNil(initial.anchor)
        XCTAssertTrue(initial.angles.isEmpty)
        XCTAssertTrue(initial.draft.points.isEmpty)
        XCTAssertNil(initial.selectedAngleId)
        XCTAssertFalse(initial.showsGeometryAt(frame: anchor))

        let afterA = try applied(initial.placePoint(point: p(100, 100), confirmation: confirm()))
        XCTAssertEqual(afterA.anchor, anchor)
        XCTAssertEqual(afterA.draft.points, [p(100, 100)])
        XCTAssertTrue(afterA.angles.isEmpty)

        let afterB = try applied(afterA.placePoint(point: p(200, 100), confirmation: confirm()))
        XCTAssertEqual(afterB.draft.points, [p(100, 100), p(200, 100)])

        let afterC = try applied(afterB.placePoint(point: p(200, 200), confirmation: confirm()))
        XCTAssertEqual(afterC.anchor, anchor)
        XCTAssertTrue(afterC.draft.points.isEmpty)
        XCTAssertEqual(afterC.selectedAngleId, AngleId(uncheckedValue: 1))

        let angle = try XCTUnwrap(afterC.angles.first)
        XCTAssertEqual(angle.id, AngleId(uncheckedValue: 1))
        XCTAssertEqual(angle.name, "Ángulo 1")
        XCTAssertEqual(angle.colorArgb, defaults.colorArgb)
        XCTAssertTrue(angle.visible)
        XCTAssertEqual(angle.markers, AngleMarkers(a: p(100, 100), b: p(200, 100), c: p(200, 200)))
        guard case .measured(let degrees) = angle.measurement else {
            return XCTFail("expected measured angle")
        }
        XCTAssertEqual(degrees, 90.0, accuracy: 1e-9)
    }

    func testFirstPointCanAnchorAnyConfirmedFrame() throws {
        let other = try AngleFrameAnchor(sourceIdentity: source, frameIndex: 7, sourcePtsUs: 233_333)
        let state = try applied(editor().placePoint(point: p(10, 10), confirmation: confirm(frame: other)))
        XCTAssertEqual(state.anchor, other)
        XCTAssertTrue(state.showsGeometryAt(frame: other))
        XCTAssertFalse(state.showsGeometryAt(frame: anchor))
    }

    func testCompletionSelectsUnlessPlacementMode() throws {
        let done = try completeAngle(editor())
        XCTAssertEqual(done.selectedAngleId, AngleId(uncheckedValue: 1))

        let afterFirst = try applied(editor().placePoint(point: p(100, 100), confirmation: confirm()))
        let afterB = try applied(afterFirst.placePoint(point: p(200, 100), confirmation: confirm()))
        let placement = try applied(afterB.placePoint(
            point: p(200, 200), confirmation: confirm(), selectOnComplete: false
        ))
        XCTAssertNil(placement.selectedAngleId)
        XCTAssertEqual(placement.angles.count, 1)
    }

    func testMultipleAnglesIndependentStableIdsAndNoFunctionalLimit() throws {
        var state = try editor()
        for index in 0..<25 {
            state = try completeAngle(
                state,
                a: p(Double(index * 10), 100),
                b: p(Double(index * 10 + 100), 100),
                c: p(Double(index * 10 + 100), 200)
            )
        }
        XCTAssertEqual(state.angles.count, 25)
        XCTAssertEqual(state.angles.map(\.id.value), (1...25).map(Int64.init))
        XCTAssertEqual(state.angles.first?.name, "Ángulo 1")
        XCTAssertEqual(state.angles.last?.name, "Ángulo 25")
    }

    func testPartialDraftMoveAndUnplacedRejection() throws {
        let afterA = try applied(editor().placePoint(point: p(100, 100), confirmation: confirm()))
        let moved = try applied(afterA.moveDraftMarker(marker: .a, point: p(110, 105), confirmation: confirm()))
        XCTAssertEqual(moved.draft.points, [p(110, 105)])
        // Move B onto A in the draft: only finiteness is checked pre-C.
        let afterB = try applied(moved.placePoint(point: p(200, 100), confirmation: confirm()))
        let coincided = try applied(afterB.moveDraftMarker(marker: .b, point: p(110, 105), confirmation: confirm()))
        XCTAssertEqual(coincided.draft.points, [p(110, 105), p(110, 105)])
        XCTAssertEqual(
            try rejected(afterA.moveDraftMarker(marker: .c, point: p(0, 0), confirmation: confirm())),
            .draftMarkerNotPlaced(marker: .c)
        )
        XCTAssertEqual(
            try rejected(afterA.moveDraftMarker(marker: .b, point: p(0, 0), confirmation: confirm())),
            .draftMarkerNotPlaced(marker: .b)
        )
    }

    func testNonFinitePointRejectedEverywhere() throws {
        let state = try editor()
        XCTAssertEqual(
            try rejected(state.placePoint(point: p(.nan, 0), confirmation: confirm())),
            .nonFinitePoint
        )
        let complete = try completeAngle(state)
        let id = try XCTUnwrap(complete.angles.first?.id)
        XCTAssertEqual(
            try rejected(complete.moveMarker(angleId: id, marker: .a, point: p(.infinity, 0), confirmation: confirm())),
            .nonFinitePoint
        )
        let partial = try applied(state.placePoint(point: p(1, 1), confirmation: confirm()))
        XCTAssertEqual(
            try rejected(partial.moveDraftMarker(marker: .a, point: p(0, .nan), confirmation: confirm())),
            .nonFinitePoint
        )
    }

    func testDegenerateThirdPointRejectedStateUntouched() throws {
        let afterA = try applied(editor().placePoint(point: p(100, 100), confirmation: confirm()))
        let afterB = try applied(afterA.placePoint(point: p(200, 100), confirmation: confirm()))
        XCTAssertEqual(
            try rejected(afterB.placePoint(point: p(200, 100), confirmation: confirm())),
            .invalidGeometry(reason: .coincidentVertex)
        )
        XCTAssertEqual(afterB.draft.points, [p(100, 100), p(200, 100)])
        XCTAssertTrue(afterB.angles.isEmpty)

        // A == C is a legitimate zero; collinear opposite measures 180.
        let zero = try completeAngle(editor(), a: p(300, 100), b: p(200, 100), c: p(300, 100))
        guard case .measured(let zeroDegrees) = zero.angles.first?.measurement else {
            return XCTFail("A==C must measure")
        }
        XCTAssertEqual(zeroDegrees, 0.0, accuracy: 0.0)
        let straight = try completeAngle(editor(), a: p(300, 100), b: p(200, 100), c: p(100, 100))
        guard case .measured(let straightDegrees) = straight.angles.first?.measurement else {
            return XCTFail("collinear must measure")
        }
        XCTAssertEqual(straightDegrees, 180.0, accuracy: 1e-12)
    }

    func testMoveMarkerPreservesPresentationAndRejectsInvalidGeometry() throws {
        let renamed = try completeAngle(editor())
        let id = try XCTUnwrap(renamed.angles.first?.id)
        let renamedState = try applied(renamed.rename(angleId: id, name: "Rodilla"))
        let moved = try applied(renamedState.moveMarker(angleId: id, marker: .c, point: p(250, 200), confirmation: confirm()))
        XCTAssertEqual(moved.angles.first?.name, "Rodilla")
        XCTAssertEqual(moved.angles.first?.colorArgb, renamedState.angles.first?.colorArgb)
        XCTAssertEqual(moved.angles.first?.markers.c, p(250, 200))
        XCTAssertEqual(moved.selectedAngleId, id)

        XCTAssertEqual(
            try rejected(moved.moveMarker(angleId: id, marker: .b, point: p(250, 200), confirmation: confirm())),
            .invalidGeometry(reason: .coincidentVertex)
        )
        XCTAssertEqual(moved.angles.first?.markers.b, p(200, 100))
        XCTAssertEqual(
            try rejected(moved.moveMarker(angleId: AngleId(uncheckedValue: 99), marker: .a, point: p(0, 0), confirmation: confirm())),
            .unknownAngle(angleId: AngleId(uncheckedValue: 99))
        )
    }

    func testConfirmationGatesAndDeterministicPriority() throws {
        let foreign = try AngleFrameAnchor(sourceIdentity: "video:content://openjump/other", frameIndex: 42, sourcePtsUs: 1_000_000)
        let unmatched = try editor()
        XCTAssertEqual(
            try rejected(unmatched.placePoint(point: p(1, 1), confirmation: confirm(frame: foreign))),
            .foreignSource(expectedSourceIdentity: source, receivedSourceIdentity: foreign.sourceIdentity)
        )
        XCTAssertEqual(
            try rejected(unmatched.placePoint(point: p(1, 1), confirmation: confirm(generation: generation + 1))),
            .staleGeneration(expectedGeneration: generation, receivedGeneration: generation + 1)
        )
        XCTAssertEqual(
            try rejected(unmatched.placePoint(point: p(1, 1), confirmation: confirm(paused: false))),
            .frameNotPaused
        )
        // Priority: source > generation > pause > anchor (all wrong at once).
        let allWrong = AngleFrameConfirmation(frame: foreign, generation: generation + 9, paused: false)
        XCTAssertEqual(
            try rejected(unmatched.placePoint(point: p(1, 1), confirmation: allWrong)),
            .foreignSource(expectedSourceIdentity: source, receivedSourceIdentity: foreign.sourceIdentity)
        )
        let genAndPause = AngleFrameConfirmation(frame: anchor, generation: generation + 9, paused: false)
        XCTAssertEqual(
            try rejected(unmatched.placePoint(point: p(1, 1), confirmation: genAndPause)),
            .staleGeneration(expectedGeneration: generation, receivedGeneration: generation + 9)
        )
        // Anchored editor: another frame is OtherFrame, but only after pause passes.
        let anchored = try completeAngle(editor())
        XCTAssertEqual(
            try rejected(anchored.moveMarker(
                angleId: AngleId(uncheckedValue: 1), marker: .a, point: p(0, 0),
                confirmation: confirm(frame: otherFrame, paused: false)
            )),
            .frameNotPaused
        )
        XCTAssertEqual(
            try rejected(anchored.moveMarker(
                angleId: AngleId(uncheckedValue: 1), marker: .a, point: p(0, 0),
                confirmation: confirm(frame: otherFrame)
            )),
            .otherFrame(anchor: anchor, rendered: otherFrame)
        )
    }

    func testNavigationHidesGeometryWithoutInvalidating() throws {
        let anchored = try completeAngle(editor())
        XCTAssertTrue(anchored.showsGeometryAt(frame: anchor))
        XCTAssertFalse(anchored.showsGeometryAt(frame: otherFrame))
        // Back at the anchor, editing works again with a fresh confirmation.
        let moved = try applied(anchored.moveMarker(
            angleId: AngleId(uncheckedValue: 1), marker: .a, point: p(120, 100), confirmation: confirm()
        ))
        XCTAssertEqual(moved.angles.first?.markers.a, p(120, 100))
        XCTAssertEqual(moved.anchor, anchor)
    }

    func testPresentationActionsSelectionVisibilityAndDelete() throws {
        var state = try completeAngle(editor())
        let firstId = try XCTUnwrap(state.angles.first?.id)
        state = try completeAngle(state, a: p(300, 300), b: p(400, 300), c: p(400, 400))
        let secondId = try XCTUnwrap(state.angles.last?.id)
        XCTAssertEqual(state.selectedAngleId, secondId)

        let renamed = try applied(state.rename(angleId: firstId, name: "Cadera"))
        XCTAssertEqual(renamed.angles.first?.name, "Cadera")
        XCTAssertEqual(renamed.selectedAngleId, secondId) // selection preserved
        let colored = try applied(renamed.setColor(angleId: firstId, colorArgb: 42))
        XCTAssertEqual(colored.angles.first?.colorArgb, 42)
        XCTAssertEqual(colored.angles.first?.markers, state.angles.first?.markers)

        // Explicit selection by id, clear with nil.
        XCTAssertEqual(try applied(colored.select(angleId: firstId)).selectedAngleId, firstId)
        XCTAssertNil(try applied(colored.select(angleId: nil)).selectedAngleId)

        // Hiding the selected angle clears selection; selecting hidden rejects.
        let hidden = try applied(colored.setVisible(angleId: firstId, visible: false))
        XCTAssertEqual(hidden.angles.first?.visible, false)
        XCTAssertEqual(hidden.selectedAngleId, secondId) // hiding another angle keeps selection
        let reselected = try applied(state.select(angleId: firstId))
        let hiddenSelected = try applied(reselected.setVisible(angleId: firstId, visible: false))
        XCTAssertNil(hiddenSelected.selectedAngleId)
        XCTAssertEqual(
            try rejected(hiddenSelected.select(angleId: firstId)),
            .hiddenAngle(angleId: firstId)
        )
        XCTAssertEqual(
            try rejected(hiddenSelected.select(angleId: AngleId(uncheckedValue: 77))),
            .unknownAngle(angleId: AngleId(uncheckedValue: 77))
        )

        // Delete selected clears; delete other keeps selection.
        let withSecondSelected = try applied(hiddenSelected.setVisible(angleId: firstId, visible: true))
        let secondSelected = try applied(withSecondSelected.select(angleId: secondId))
        let afterDeleteFirst = try applied(secondSelected.deleteAngle(angleId: firstId))
        XCTAssertEqual(afterDeleteFirst.selectedAngleId, secondId)
        let afterDeleteSecond = try applied(afterDeleteFirst.deleteAngle(angleId: secondId))
        XCTAssertNil(afterDeleteSecond.selectedAngleId)
        XCTAssertTrue(afterDeleteSecond.angles.isEmpty)
        XCTAssertEqual(afterDeleteSecond.anchor, anchor) // anchor not released
        XCTAssertEqual(
            try rejected(afterDeleteSecond.deleteAngle(angleId: firstId)),
            .unknownAngle(angleId: firstId)
        )
    }

    func testCancelAndUndoDraft() throws {
        let afterA = try applied(editor().placePoint(point: p(100, 100), confirmation: confirm()))
        let afterB = try applied(afterA.placePoint(point: p(200, 100), confirmation: confirm()))
        let undone = try applied(afterB.undoDraftPoint())
        XCTAssertEqual(undone.draft.points, [p(100, 100)])
        XCTAssertEqual(undone.anchor, anchor)
        let cancelled = try applied(undone.cancelDraft())
        XCTAssertTrue(cancelled.draft.points.isEmpty)
        XCTAssertEqual(cancelled.anchor, anchor)
        // Idempotent on empty.
        XCTAssertEqual(try applied(cancelled.cancelDraft()), cancelled)
        XCTAssertEqual(try applied(cancelled.undoDraftPoint()), cancelled)
    }

    func testPaletteRotationAndExternallyPersistedTracking() throws {
        let paletteDefaults = try AngleEditorDefaults(namePrefix: "Ángulo", colorArgb: 99, colorPalette: [10, 20, 30])
        var state = try AngleEditorState.initial(sourceIdentity: source, generation: generation, defaults: paletteDefaults)
        for index in 0..<4 {
            state = try completeAngle(state, a: p(Double(index * 1000), 100), b: p(Double(index * 1000 + 100), 100), c: p(Double(index * 1000 + 100), 200))
        }
        XCTAssertEqual(state.angles.map(\.colorArgb), [10, 20, 30, 10])

        let firstId = try XCTUnwrap(state.angles.first?.id)
        let marked = try applied(state.markExternallyPersisted(angleId: firstId))
        XCTAssertEqual(marked.externallyPersistedAngleIds, [firstId])
        XCTAssertEqual(try applied(marked.markExternallyPersisted(angleId: firstId)), marked) // idempotent
        XCTAssertEqual(
            try rejected(marked.markExternallyPersisted(angleId: AngleId(uncheckedValue: 55))),
            .unknownAngle(angleId: AngleId(uncheckedValue: 55))
        )
        let deleted = try applied(marked.deleteAngle(angleId: firstId))
        XCTAssertTrue(deleted.externallyPersistedAngleIds.isEmpty)
    }

    func testRehydratePreservesAndAdvancesIdsAndOrdinals() throws {
        let first = try persistedAngle(5, "Ángulo 1")
        let second = try persistedAngle(9, "Ángulo 4", a: p(300, 300), b: p(400, 300), c: p(400, 400))
        let state = try AngleEditorState.rehydrate(
            sourceIdentity: source,
            generation: generation,
            anchor: anchor,
            angles: [first, second],
            defaults: defaults,
            externallyPersistedAngleIds: [first.id, second.id]
        )
        XCTAssertEqual(state.anchor, anchor)
        XCTAssertEqual(state.angles.map(\.id.value), [5, 9])
        XCTAssertTrue(state.showsGeometryAt(frame: anchor))
        XCTAssertFalse(state.showsGeometryAt(frame: otherFrame))
        XCTAssertNil(state.selectedAngleId)
        XCTAssertEqual(state.externallyPersistedAngleIds, [first.id, second.id])

        let extended = try completeAngle(state)
        XCTAssertEqual(extended.angles.last?.id.value, 10)
        // Smallest free ordinal: Ángulo 1 and Ángulo 4 exist, so 2 is next.
        XCTAssertEqual(extended.angles.last?.name, "Ángulo 2")
        XCTAssertEqual(extended.angles.map(\.name), ["Ángulo 1", "Ángulo 4", "Ángulo 2"])
        XCTAssertEqual(extended.selectedAngleId, extended.angles.last?.id)
        XCTAssertEqual(extended.externallyPersistedAngleIds, [first.id, second.id])
    }

    func testRehydrateEmptyValidAndHiddenSelectionNormalized() throws {
        let empty = try AngleEditorState.rehydrate(
            sourceIdentity: source, generation: generation, anchor: nil, angles: [], defaults: defaults
        )
        XCTAssertNil(empty.anchor)
        let completed = try completeAngle(empty)
        XCTAssertEqual(completed.angles.first?.id.value, 1)
        // Without anchor, geometry editing still works after first point anchors it.
        XCTAssertEqual(completed.anchor, anchor)

        let hidden = try persistedAngle(1, "Ángulo 1", visible: false)
        let visible = try persistedAngle(2, "Ángulo 2", a: p(300, 300), b: p(400, 300), c: p(400, 400))
        let draft = try AngleDraft(points: [p(10, 10)])
        let state = try AngleEditorState.rehydrate(
            sourceIdentity: source, generation: generation, anchor: anchor,
            angles: [hidden, visible], defaults: defaults,
            draft: draft, selectedAngleId: hidden.id
        )
        XCTAssertNil(state.selectedAngleId)
        XCTAssertEqual(state.draft.points, [p(10, 10)])
    }

    func testRehydrateValidationRejectsIncoherentInputs() throws {
        let good = try persistedAngle(1, "Ángulo 1")
        XCTAssertThrowsError(try AngleEditorState.rehydrate(
            sourceIdentity: source, generation: generation, anchor: anchor,
            angles: [good, good], defaults: defaults
        ))
        XCTAssertThrowsError(try AngleEditorState.rehydrate(
            sourceIdentity: source, generation: generation,
            anchor: try AngleFrameAnchor(sourceIdentity: "video:content://openjump/otro", frameIndex: 1, sourcePtsUs: 1),
            angles: [], defaults: defaults
        ))
        XCTAssertThrowsError(try AngleEditorState.rehydrate(
            sourceIdentity: source, generation: generation, anchor: anchor,
            angles: [good], defaults: defaults, selectedAngleId: AngleId(uncheckedValue: 2)
        ))
        XCTAssertThrowsError(try AngleEditorState.rehydrate(
            sourceIdentity: source, generation: generation, anchor: anchor,
            angles: [good], defaults: defaults,
            externallyPersistedAngleIds: [AngleId(uncheckedValue: 99)]
        ))
        XCTAssertThrowsError(try AngleEditorState.rehydrate(
            sourceIdentity: source, generation: generation, anchor: anchor,
            angles: [try persistedAngle(Int64.max, "Ángulo 1")], defaults: defaults
        ))
        XCTAssertThrowsError(try AngleEditorState.rehydrate(
            sourceIdentity: source, generation: generation, anchor: nil,
            angles: [good], defaults: defaults
        ))
        XCTAssertThrowsError(try AngleEditorState.rehydrate(
            sourceIdentity: source, generation: generation, anchor: nil,
            angles: [], defaults: defaults, draft: try AngleDraft(points: [p(1, 1)])
        ))
    }

    func testModelTypesRejectInvalidIdentitiesAnchorsAndDrafts() throws {
        XCTAssertThrowsError(try AngleId(0))
        XCTAssertThrowsError(try AngleId(-3))
        XCTAssertThrowsError(try AngleFrameAnchor(sourceIdentity: "  ", frameIndex: 0, sourcePtsUs: 0))
        XCTAssertThrowsError(try AngleFrameAnchor(sourceIdentity: source, frameIndex: -1, sourcePtsUs: 0))
        XCTAssertThrowsError(try AngleFrameAnchor(sourceIdentity: source, frameIndex: 0, sourcePtsUs: -1))
        XCTAssertThrowsError(try AngleDraft(points: [p(0, 0), p(1, 1), p(2, 2)]))
        XCTAssertThrowsError(try AngleDraft(points: [p(.nan, 0)]))
        XCTAssertThrowsError(try AngleEditorDefaults(namePrefix: "   ", colorArgb: 0))
        XCTAssertThrowsError(try AngleEditorState.initial(sourceIdentity: " ", generation: 1, defaults: defaults))
        XCTAssertThrowsError(try Angle(
            id: AngleId(uncheckedValue: 1), name: "  ", colorArgb: 0, visible: true,
            markers: AngleMarkers(a: p(100, 100), b: p(200, 100), c: p(200, 200))
        ))
        XCTAssertThrowsError(try Angle(
            id: AngleId(uncheckedValue: 1), name: "Degenerate", colorArgb: 0, visible: true,
            markers: AngleMarkers(a: p(200, 100), b: p(200, 100), c: p(200, 200))
        ))
    }

    func testRenameNameLimitExactEmojiAndBlankPrecedence() throws {
        let max = AngleMarkNameContract.maxCodeUnits
        let state = try completeAngle(editor())
        let id = try XCTUnwrap(state.angles.first?.id)

        let atLimit = String(repeating: "ñ", count: max)
        let renamed = try applied(state.rename(angleId: id, name: atLimit))
        XCTAssertEqual(renamed.angles.first?.name, atLimit)
        XCTAssertEqual(renamed.angles.first?.name.utf16.count, max)

        let previousName = state.angles.first?.name
        XCTAssertEqual(
            try rejected(state.rename(angleId: id, name: String(repeating: "ñ", count: max + 1))),
            .nameTooLong(maxCodeUnits: max, actualCodeUnits: max + 1)
        )
        XCTAssertEqual(state.angles.first?.name, previousName)
        XCTAssertEqual(state.angles.first?.name, "Ángulo 1")

        let emojiFits = String(repeating: "😀", count: max / 2)
        XCTAssertEqual(try applied(state.rename(angleId: id, name: emojiFits)).angles.first?.name, emojiFits)
        XCTAssertEqual(
            try rejected(state.rename(angleId: id, name: String(repeating: "😀", count: max / 2 + 1))),
            .nameTooLong(maxCodeUnits: max, actualCodeUnits: max + 2)
        )

        XCTAssertEqual(try rejected(state.rename(angleId: id, name: "   ")), .blankName)
        XCTAssertEqual(
            try rejected(state.rename(angleId: id, name: String(repeating: " ", count: max + 10))),
            .blankName
        )

        let validAgain = try applied(state.rename(angleId: id, name: "Rodilla ñ 😀 Ω"))
        XCTAssertEqual(validAgain.angles.first?.name, "Rodilla ñ 😀 Ω")
        XCTAssertEqual(validAgain.angles.first?.name.utf16.count, 14)
    }
}
