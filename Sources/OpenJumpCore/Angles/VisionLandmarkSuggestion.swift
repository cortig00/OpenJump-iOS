import Foundation

/// Skeletal joint families exposed by a 2D human body-pose estimator. These
/// are semantic joints, independent of any vendor framework, so the mapping
/// policy stays pure and testable in Core.
public enum VisionPoseJoint: String, CaseIterable, Equatable, Sendable {
    case shoulder
    case elbow
    case wrist
    case hip
    case knee
    case ankle
}

/// Body side selected by the user for the person in the frozen frame.
public enum VisionLandmarkSide: String, CaseIterable, Equatable, Sendable {
    case left
    case right
}

/// A semantic joint resolved to one body side. Kept in Core so tests pin
/// that the user's chosen side is never mirrored by the app layer.
public struct VisionSideJoint: Equatable, Sendable {
    public let joint: VisionPoseJoint
    public let side: VisionLandmarkSide

    public init(joint: VisionPoseJoint, side: VisionLandmarkSide) {
        self.joint = joint
        self.side = side
    }
}

/// Which semantic joints correspond to the angle markers A (proximal),
/// B (vertex) and C (distal) of a placement template.
public struct VisionLandmarkMapping: Equatable, Sendable {
    public let a: VisionPoseJoint
    public let b: VisionPoseJoint
    public let c: VisionPoseJoint

    public init(a: VisionPoseJoint, b: VisionPoseJoint, c: VisionPoseJoint) {
        self.a = a
        self.b = b
        self.c = c
    }
}

/// Conservative policy for the P2-7 experimental landmark suggestion assist.
///
/// Only templates whose three guide landmarks are direct joint centres
/// available from a 2D body-pose model are mapped. Templates that need foot
/// landmarks, a trunk/plinth axis, rotation reference points or non-joint
/// landmarks (ankle, cervical, abduction, rotation, modified Thomas) are not
/// suggested; the manual workflow remains the only path for them.
public enum VisionLandmarkSuggestionPolicy {
    /// Advisory confidence threshold for the UI warning only. It never blocks
    /// applying suggestions (the user must still review and confirm) and is
    /// not a clinical accuracy claim; calibrate on device before changing.
    public static let lowConfidenceThreshold: Double = 0.5

    /// Templates with a direct sagittal joint-triple mapping.
    public static var supportedTemplates: [AnglePlacementTemplate] {
        AnglePlacementTemplate.allCases.filter { mapping(for: $0) != nil }
    }

    /// A/B/C joint mapping for `template`, or nil when Vision body pose does
    /// not expose the required landmarks (manual placement only).
    public static func mapping(for template: AnglePlacementTemplate) -> VisionLandmarkMapping? {
        switch template {
        case .kneeFlexion, .kneeExtension, .kneeAke9090, .elyTest:
            // A: greater trochanter (hip), B: lateral femoral epicondyle
            // (knee), C: lateral malleolus (ankle).
            return VisionLandmarkMapping(a: .hip, b: .knee, c: .ankle)
        case .hipFlexion:
            // A: shoulder line, B: greater trochanter (hip), C: knee side.
            return VisionLandmarkMapping(a: .shoulder, b: .hip, c: .knee)
        case .shoulderFlexion:
            // A: side of the hip, B: shoulder, C: lateral elbow.
            return VisionLandmarkMapping(a: .hip, b: .shoulder, c: .elbow)
        case .elbowFlexion, .elbowExtension:
            // A: acromion (shoulder), B: lateral epicondyle (elbow),
            // C: ulnar wrist.
            return VisionLandmarkMapping(a: .shoulder, b: .elbow, c: .wrist)
        case .free, .ankleDorsiflexion, .cervicalFlexion, .cervicalExtension,
             .hipInternalRotation, .hipExternalRotation,
             .shoulderInternalRotation, .shoulderExternalRotation,
             .shoulderAbduction, .hipAbduction, .anklePlantarflexion,
             .modifiedThomas:
            return nil
        }
    }

    /// Resolves a semantic joint to the explicitly chosen body side. The side
    /// is the person's own left/right (Vision's left/right joint naming), never
    /// the image's left/right.
    public static func sideSpecificJoint(
        _ joint: VisionPoseJoint,
        side: VisionLandmarkSide
    ) -> VisionSideJoint {
        VisionSideJoint(joint: joint, side: side)
    }

    /// Whether a joint confidence denotes a detected landmark. Vision returns
    /// 0 / omits undetected joints; any positive finite confidence is treated
    /// as detected and surfaced to the user for review.
    public static func isDetected(confidence: Double) -> Bool {
        confidence.isFinite && confidence > 0.0
    }

    /// Advisory low-confidence flag for a suggestion triple.
    public static func isLowConfidence(_ confidences: [Double]) -> Bool {
        guard !confidences.isEmpty else { return true }
        var minimum = Double.greatestFiniteMagnitude
        for value in confidences {
            guard value.isFinite, value >= 0 else { return true }
            minimum = min(minimum, value)
        }
        return minimum < lowConfidenceThreshold
    }

    /// True only when a Vision-normalized point lies strictly inside the
    /// visible frame. Coordinates at the exact border (`0`/`1`), outside it or
    /// non-finite are rejected (never clamped): a joint sitting on the frame
    /// edge is cut off/extrapolated and would silently produce a wrong
    /// baseline/angle.
    public static func isInsideNormalizedFrame(x: Double, y: Double) -> Bool {
        x.isFinite && y.isFinite && x > 0.0 && x < 1.0 && y > 0.0 && y < 1.0
    }

    /// Converts a Vision-normalized point (origin bottom-left, 0...1) into
    /// source-image pixel coordinates. Returns nil for out-of-frame,
    /// non-finite input or invalid dimensions; no clamping is performed.
    public static func imagePoint(
        normalizedX: Double,
        normalizedY: Double,
        width: Int,
        height: Int
    ) -> AnglePoint? {
        guard width > 0, height > 0,
              isInsideNormalizedFrame(x: normalizedX, y: normalizedY) else {
            return nil
        }
        let x = normalizedX * Double(width - 1)
        let y = (1.0 - normalizedY) * Double(height - 1)
        let point = AnglePoint(x: x, y: y)
        return point.isFinite ? point : nil
    }
}

/// Applies three Vision-suggested points to an empty frame draft through the
/// normal `placePoint` contract: all three points are validated against the
/// real `AngleGeometry` (so collinear/coincident suggestions roll back
/// completely), exactly one angle is added using the editor's normal id/name/
/// color rules, and the new angle becomes selected. Pure and testable; the app
/// pushes a single undo snapshot around the returned state. No persistence or
/// save occurs here.
public enum VisionLandmarkSuggestionApplication {
    public static func apply(
        points: [AnglePoint],
        to draft: AngleAnalysisDraftState,
        frameId: AngleFrameId
    ) -> AngleAnalysisDraftState? {
        guard points.count == 3,
              let initialFrame = draft.frame(frameId: frameId),
              initialFrame.editor.draft.points.isEmpty else { return nil }
        let initialAngleCount = initialFrame.editor.angles.count
        var state = draft
        for point in points {
            guard let frame = state.frame(frameId: frameId),
                  let expectation = state.expectationFor(frameId: frameId) else {
                return nil
            }
            let confirmation = AngleFrameConfirmation(
                frame: frame.anchor,
                generation: state.generation,
                paused: true
            )
            let outcome = frame.editor.placePoint(point: point, confirmation: confirmation)
            guard case .applied(let next) = state.applyEditorOutcome(
                expectation: expectation,
                outcome: outcome
            ) else { return nil }
            state = next
        }
        guard let applied = state.frame(frameId: frameId),
              applied.editor.angles.count == initialAngleCount + 1,
              let newAngle = applied.editor.angles.last,
              applied.editor.selectedAngleId == newAngle.id,
              applied.editor.draft.points.isEmpty else { return nil }
        return state
    }
}
