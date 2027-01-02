import XCTest
@testable import OpenJumpCore

final class VisionLandmarkSuggestionTests: XCTestCase {
    func testSupportedTemplatesAndJointMappings() {
        XCTAssertEqual(
            Set(VisionLandmarkSuggestionPolicy.supportedTemplates),
            [.kneeFlexion, .kneeExtension, .kneeAke9090, .elyTest,
             .hipFlexion, .shoulderFlexion, .elbowFlexion, .elbowExtension]
        )
        let knee = VisionLandmarkSuggestionPolicy.mapping(for: .kneeFlexion)
        XCTAssertEqual(knee, VisionLandmarkMapping(a: .hip, b: .knee, c: .ankle))
        XCTAssertEqual(
            VisionLandmarkSuggestionPolicy.mapping(for: .kneeAke9090),
            VisionLandmarkMapping(a: .hip, b: .knee, c: .ankle)
        )
        XCTAssertEqual(
            VisionLandmarkSuggestionPolicy.mapping(for: .hipFlexion),
            VisionLandmarkMapping(a: .shoulder, b: .hip, c: .knee)
        )
        XCTAssertEqual(
            VisionLandmarkSuggestionPolicy.mapping(for: .shoulderFlexion),
            VisionLandmarkMapping(a: .hip, b: .shoulder, c: .elbow)
        )
        XCTAssertEqual(
            VisionLandmarkSuggestionPolicy.mapping(for: .elbowExtension),
            VisionLandmarkMapping(a: .shoulder, b: .elbow, c: .wrist)
        )
        // No foot/trunk/rotation landmarks: must not suggest.
        for template in [AnglePlacementTemplate.free, .ankleDorsiflexion, .anklePlantarflexion,
                         .cervicalFlexion, .cervicalExtension, .hipInternalRotation,
                         .hipExternalRotation, .shoulderInternalRotation,
                         .shoulderExternalRotation, .shoulderAbduction, .hipAbduction,
                         .modifiedThomas] {
            XCTAssertNil(VisionLandmarkSuggestionPolicy.mapping(for: template), "\(template)")
        }
    }

    func testNormalizedToImageCoordinatesFlipsYAndRejectsOutOfFrame() {
        // Normalized origin is bottom-left; image origin is top-left.
        // Border-exact (0/1) points are rejected; use an interior point near
        // the bottom-left corner.
        let lowerLeft = VisionLandmarkSuggestionPolicy.imagePoint(
            normalizedX: 0.01, normalizedY: 0.01, width: 101, height: 201
        )
        XCTAssertEqual(lowerLeft?.x ?? -1, 1.0, accuracy: 1e-9)
        XCTAssertEqual(lowerLeft?.y ?? -1, 198.0, accuracy: 1e-9)
        let nearTopRight = VisionLandmarkSuggestionPolicy.imagePoint(
            normalizedX: 0.999, normalizedY: 0.999, width: 100, height: 200
        )
        XCTAssertEqual(nearTopRight?.x ?? -1, 0.999 * 99, accuracy: 1e-9)
        XCTAssertEqual(nearTopRight?.y ?? -1, (1.0 - 0.999) * 199, accuracy: 1e-9)
        let center = VisionLandmarkSuggestionPolicy.imagePoint(
            normalizedX: 0.5, normalizedY: 0.5, width: 101, height: 201
        )
        XCTAssertEqual(center, AnglePoint(x: 50, y: 100))
        let quarter = VisionLandmarkSuggestionPolicy.imagePoint(
            normalizedX: 0.25, normalizedY: 0.75, width: 101, height: 201
        )
        XCTAssertEqual(quarter, AnglePoint(x: 25, y: 50))
        // Out-of-frame vision values are rejected, never clamped to a border
        // point (which would fabricate a joint and mislead the angle).
        XCTAssertNil(VisionLandmarkSuggestionPolicy.imagePoint(
            normalizedX: -0.2, normalizedY: 0.5, width: 101, height: 201
        ))
        XCTAssertNil(VisionLandmarkSuggestionPolicy.imagePoint(
            normalizedX: 0.5, normalizedY: 1.4, width: 101, height: 201
        ))
        XCTAssertNil(VisionLandmarkSuggestionPolicy.imagePoint(
            normalizedX: 1.000_1, normalizedY: 0.5, width: 101, height: 201
        ))
        XCTAssertNil(VisionLandmarkSuggestionPolicy.imagePoint(
            normalizedX: .nan, normalizedY: 0.5, width: 100, height: 100
        ))
        XCTAssertNil(VisionLandmarkSuggestionPolicy.imagePoint(
            normalizedX: 0.5, normalizedY: .infinity, width: 100, height: 100
        ))
        XCTAssertNil(VisionLandmarkSuggestionPolicy.imagePoint(
            normalizedX: 0.5, normalizedY: 0.5, width: 0, height: 100
        ))
        XCTAssertNil(VisionLandmarkSuggestionPolicy.imagePoint(
            normalizedX: 0.5, normalizedY: 0.5, width: 100, height: 0
        ))
        // Exact border coordinates are rejected to match the "at or outside
        // the frame edge" error/QA wording and avoid edge-extrapolated joints.
        XCTAssertNil(VisionLandmarkSuggestionPolicy.imagePoint(
            normalizedX: 0, normalizedY: 0.5, width: 101, height: 201
        ))
        XCTAssertNil(VisionLandmarkSuggestionPolicy.imagePoint(
            normalizedX: 1, normalizedY: 0.5, width: 101, height: 201
        ))
        XCTAssertNil(VisionLandmarkSuggestionPolicy.imagePoint(
            normalizedX: 0.5, normalizedY: 1, width: 101, height: 201
        ))
        XCTAssertTrue(VisionLandmarkSuggestionPolicy.isInsideNormalizedFrame(x: 0.000_1, y: 0.5))
        XCTAssertTrue(VisionLandmarkSuggestionPolicy.isInsideNormalizedFrame(x: 0.5, y: 0.999_9))
        XCTAssertFalse(VisionLandmarkSuggestionPolicy.isInsideNormalizedFrame(x: 0, y: 0))
        XCTAssertFalse(VisionLandmarkSuggestionPolicy.isInsideNormalizedFrame(x: 1, y: 1))
        XCTAssertFalse(VisionLandmarkSuggestionPolicy.isInsideNormalizedFrame(x: 0, y: 0.5))
        XCTAssertFalse(VisionLandmarkSuggestionPolicy.isInsideNormalizedFrame(x: 0.5, y: 1))
        XCTAssertFalse(VisionLandmarkSuggestionPolicy.isInsideNormalizedFrame(x: -0.001, y: 0.5))
        XCTAssertFalse(VisionLandmarkSuggestionPolicy.isInsideNormalizedFrame(x: 0.5, y: .nan))
    }

    func testConfidenceDetectionAndAdvisoryLowConfidence() {
        XCTAssertTrue(VisionLandmarkSuggestionPolicy.isDetected(confidence: 0.01))
        XCTAssertTrue(VisionLandmarkSuggestionPolicy.isDetected(confidence: 1.0))
        XCTAssertFalse(VisionLandmarkSuggestionPolicy.isDetected(confidence: 0.0))
        XCTAssertFalse(VisionLandmarkSuggestionPolicy.isDetected(confidence: -0.1))
        XCTAssertFalse(VisionLandmarkSuggestionPolicy.isDetected(confidence: .nan))
        XCTAssertFalse(VisionLandmarkSuggestionPolicy.isLowConfidence([0.9, 0.8, 0.7]))
        XCTAssertTrue(VisionLandmarkSuggestionPolicy.isLowConfidence([0.9, 0.49, 0.8]))
        XCTAssertTrue(VisionLandmarkSuggestionPolicy.isLowConfidence([0.5, 0.4]))
        // Exactly at the advisory threshold is not low.
        XCTAssertFalse(VisionLandmarkSuggestionPolicy.isLowConfidence([0.5]))
        XCTAssertTrue(VisionLandmarkSuggestionPolicy.isLowConfidence([]))
        XCTAssertTrue(VisionLandmarkSuggestionPolicy.isLowConfidence([0.9, .nan]))
        XCTAssertTrue(VisionLandmarkSuggestionPolicy.isLowConfidence([0.9, -0.1]))
    }

    func testSideSpecificJointNeverMirrorsChosenSide() {
        for joint in VisionPoseJoint.allCases {
            XCTAssertEqual(
                VisionLandmarkSuggestionPolicy.sideSpecificJoint(joint, side: .left),
                VisionSideJoint(joint: joint, side: .left)
            )
            XCTAssertEqual(
                VisionLandmarkSuggestionPolicy.sideSpecificJoint(joint, side: .right),
                VisionSideJoint(joint: joint, side: .right)
            )
        }
        XCTAssertNotEqual(
            VisionLandmarkSuggestionPolicy.sideSpecificJoint(.knee, side: .left),
            VisionLandmarkSuggestionPolicy.sideSpecificJoint(.knee, side: .right)
        )
    }

    // MARK: - Apply helper (pure draft integration)

    private func draftFixture(imageAdopted: Bool = true) throws -> (
        draft: AngleAnalysisDraftState, frameId: AngleFrameId
    ) {
        let source = "vision-fixture"
        let defaults = try AngleEditorDefaults(namePrefix: "Angle", colorArgb: Int32(bitPattern: 0xFF33_66CC))
        var state = try AngleAnalysisDraftState.initial(
            sourceIdentity: source, generation: 7, defaults: defaults
        )
        let frameId = AngleFrameId(uncheckedValue: 1)
        let anchor = try AngleFrameAnchor(sourceIdentity: source, frameIndex: 0, sourcePtsUs: 0)
        guard case .applied(let added) = state.addFrame(frameId: frameId, anchor: anchor) else {
            throw AngleContractError("fixture addFrame failed")
        }
        state = added
        if imageAdopted {
            let image = try AngleFrozenImage(token: "img-1", anchor: anchor)
            let expectation = try XCTUnwrap(state.expectationFor(frameId: frameId))
            guard case .applied(let adopted) = state.adoptFrozenImage(
                expectation: expectation, image: image
            ) else { throw AngleContractError("fixture adopt failed") }
            state = adopted
        }
        return (state, frameId)
    }

    func testApplyAddsExactlyOneAngleAndSelectsIt() throws {
        let fixture = try draftFixture()
        let points = [
            AnglePoint(x: 100, y: 100),
            AnglePoint(x: 200, y: 200),
            AnglePoint(x: 300, y: 100),
        ]
        let applied = try XCTUnwrap(VisionLandmarkSuggestionApplication.apply(
            points: points, to: fixture.draft, frameId: fixture.frameId
        ))
        let frame = try XCTUnwrap(applied.frame(frameId: fixture.frameId))
        XCTAssertEqual(frame.editor.angles.count, 1)
        XCTAssertEqual(frame.editor.angles[0].markers.a, points[0])
        XCTAssertEqual(frame.editor.angles[0].markers.b, points[1])
        XCTAssertEqual(frame.editor.angles[0].markers.c, points[2])
        XCTAssertEqual(frame.editor.selectedAngleId, frame.editor.angles[0].id)
        XCTAssertTrue(frame.editor.draft.points.isEmpty)
        // Original draft is untouched (caller pushes it as one undo snapshot).
        XCTAssertEqual(try XCTUnwrap(fixture.draft.frame(frameId: fixture.frameId)).editor.angles.count, 0)
        XCTAssertEqual(applied.generation, fixture.draft.generation)
    }

    func testApplyRollsBackCompletelyOnInvalidGeometryOrExistingDraft() throws {
        let fixture = try draftFixture()
        // Coincident A/B makes geometry invalid on the first point pair; no
        // partial angle/draft may remain.
        let coincident = [
            AnglePoint(x: 100, y: 100),
            AnglePoint(x: 100, y: 100),
            AnglePoint(x: 300, y: 100),
        ]
        XCTAssertNil(VisionLandmarkSuggestionApplication.apply(
            points: coincident, to: fixture.draft, frameId: fixture.frameId
        ))
        // Bad point count is rejected.
        XCTAssertNil(VisionLandmarkSuggestionApplication.apply(
            points: [AnglePoint(x: 1, y: 1), AnglePoint(x: 2, y: 2)],
            to: fixture.draft, frameId: fixture.frameId
        ))
        // A draft already in progress is never overwritten/appended by Vision.
        var withDraft = fixture.draft
        let frame = try XCTUnwrap(withDraft.frame(frameId: fixture.frameId))
        let expectation = try XCTUnwrap(withDraft.expectationFor(frameId: fixture.frameId))
        let confirmation = AngleFrameConfirmation(
            frame: frame.anchor, generation: withDraft.generation, paused: true
        )
        guard case .applied(let started) = withDraft.applyEditorOutcome(
            expectation: expectation,
            outcome: frame.editor.placePoint(point: AnglePoint(x: 10, y: 10), confirmation: confirmation)
        ) else { return XCTFail("could not start draft") }
        withDraft = started
        let valid = [
            AnglePoint(x: 100, y: 100),
            AnglePoint(x: 200, y: 200),
            AnglePoint(x: 300, y: 100),
        ]
        XCTAssertNil(VisionLandmarkSuggestionApplication.apply(
            points: valid, to: withDraft, frameId: fixture.frameId
        ))
        // Unknown frame is rejected.
        XCTAssertNil(VisionLandmarkSuggestionApplication.apply(
            points: valid, to: fixture.draft, frameId: AngleFrameId(uncheckedValue: 99)
        ))
    }

    func testApplyRejectsFrameWithoutAdoptedImage() throws {
        let fixture = try draftFixture(imageAdopted: false)
        let points = [
            AnglePoint(x: 100, y: 100),
            AnglePoint(x: 200, y: 200),
            AnglePoint(x: 300, y: 100),
        ]
        XCTAssertNil(VisionLandmarkSuggestionApplication.apply(
            points: points, to: fixture.draft, frameId: fixture.frameId
        ))
    }

    func testApplyWithExistingAnglesAddsOneMoreAndKeepsThem() throws {
        let fixture = try draftFixture()
        // Create one existing angle through the normal placement contract.
        let existing = try XCTUnwrap(VisionLandmarkSuggestionApplication.apply(
            points: [
                AnglePoint(x: 50, y: 50),
                AnglePoint(x: 120, y: 120),
                AnglePoint(x: 200, y: 60),
            ],
            to: fixture.draft,
            frameId: fixture.frameId
        ))
        let before = try XCTUnwrap(existing.frame(frameId: fixture.frameId)).editor.angles
        XCTAssertEqual(before.count, 1)
        let second = try XCTUnwrap(VisionLandmarkSuggestionApplication.apply(
            points: [
                AnglePoint(x: 100, y: 100),
                AnglePoint(x: 200, y: 200),
                AnglePoint(x: 300, y: 100),
            ],
            to: existing,
            frameId: fixture.frameId
        ))
        let after = try XCTUnwrap(second.frame(frameId: fixture.frameId)).editor.angles
        XCTAssertEqual(after.count, 2)
        XCTAssertEqual(after[0], before[0], "existing angle must remain untouched")
        XCTAssertEqual(
            try XCTUnwrap(second.frame(frameId: fixture.frameId)).editor.selectedAngleId,
            after[1].id
        )
        XCTAssertEqual(
            try XCTUnwrap(existing.frame(frameId: fixture.frameId)).editor.angles.count, 1,
            "input state must remain immutable"
        )
    }

    func testApplyRejectsNonFinitePointsWithoutMutation() throws {
        let fixture = try draftFixture()
        for bad in [AnglePoint(x: .nan, y: 1), AnglePoint(x: 1, y: .infinity), AnglePoint(x: -.infinity, y: 1)] {
            let points = [
                bad,
                AnglePoint(x: 200, y: 200),
                AnglePoint(x: 300, y: 100),
            ]
            XCTAssertNil(VisionLandmarkSuggestionApplication.apply(
                points: points, to: fixture.draft, frameId: fixture.frameId
            ))
        }
        XCTAssertEqual(
            try XCTUnwrap(fixture.draft.frame(frameId: fixture.frameId)).editor.angles.count, 0
        )
    }
}
