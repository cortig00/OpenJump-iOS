#if os(iOS)
import CoreGraphics
import ImageIO
import OpenJumpCore
import UIKit
import Vision

/// Result of one experimental Vision landmark suggestion. Points are in
/// frozen-frame source pixels (A/B/C marker order); the selected body side is
/// carried with the result so a stale side can never be applied. Nothing is
/// applied or saved by the service itself.
struct VisionLandmarkSuggestion: Equatable, Sendable {
    let a: AnglePoint
    let b: AnglePoint
    let c: AnglePoint
    let side: VisionLandmarkSide
    let minimumConfidence: Double
    let isLowConfidence: Bool
}

enum VisionSuggestionFailure: Error, Equatable, Sendable {
    case unsupportedTemplate
    case noPersonDetected
    case multiplePeople
    case missingLandmarks
    case landmarksOutOfFrame
    case requestFailed
}

/// Runs Apple Vision `VNDetectHumanBodyPoseRequest` on one already-frozen
/// angle frame, off the main actor, and maps joint centres to A/B/C pixel
/// points. Deliberately small: no automatic measurement, no persistence, no
/// synthetic landmarks and no "pick one of several people" heuristic. The UI
/// requires an explicit body side, a separate "Apply to canvas" action and the
/// normal save confirmation before anything is stored.
struct VisionLandmarkSuggestionService: Sendable {
    func suggest(
        cgImage: CGImage,
        orientation: CGImagePropertyOrientation,
        template: AnglePlacementTemplate,
        side: VisionLandmarkSide
    ) async -> Result<VisionLandmarkSuggestion, VisionSuggestionFailure> {
        guard let mapping = VisionLandmarkSuggestionPolicy.mapping(for: template) else {
            return .failure(.unsupportedTemplate)
        }
        // All angle editor frames are frozen upright normalized images. A
        // non-upright orientation would put Vision points in oriented space
        // while the editor/save geometry uses raw CGImage pixels; refuse it
        // instead of returning mismatched coordinates.
        guard orientation == .up else {
            return .failure(.requestFailed)
        }
        return await Task.detached(priority: .userInitiated) {
            let request = VNDetectHumanBodyPoseRequest()
            let handler = VNImageRequestHandler(
                cgImage: cgImage,
                orientation: orientation,
                options: [:]
            )
            do {
                try handler.perform([request])
            } catch {
                return .failure(.requestFailed)
            }
            let observations = request.results ?? []
            guard !observations.isEmpty else {
                return .failure(.noPersonDetected)
            }
            // Body pose can return one observation per person. The assist
            // must never guess which person the athlete is: a bystander's
            // high-confidence joints would be indistinguishable in the UI.
            guard observations.count == 1 else {
                return .failure(.multiplePeople)
            }
            let observation = observations[0]
            let recognized: [VNHumanBodyPoseObservation.JointName: VNRecognizedPoint]
            do {
                recognized = try observation.recognizedPoints(.all)
            } catch {
                return .failure(.requestFailed)
            }

            let pixelWidth = cgImage.width
            let pixelHeight = cgImage.height

            var sawOutOfFrame = false
            func point(for joint: VisionPoseJoint) -> (point: AnglePoint, confidence: Double)? {
                let resolved = VisionLandmarkSuggestionPolicy.sideSpecificJoint(joint, side: side)
                let name = Self.jointName(resolved)
                guard let recognizedPoint = recognized[name] else { return nil }
                let confidence = Double(recognizedPoint.confidence)
                guard VisionLandmarkSuggestionPolicy.isDetected(confidence: confidence) else {
                    return nil
                }
                let normalizedX = Double(recognizedPoint.location.x)
                let normalizedY = Double(recognizedPoint.location.y)
                guard VisionLandmarkSuggestionPolicy.isInsideNormalizedFrame(
                    x: normalizedX, y: normalizedY
                ) else {
                    sawOutOfFrame = true
                    return nil
                }
                guard let imagePoint = VisionLandmarkSuggestionPolicy.imagePoint(
                    normalizedX: normalizedX,
                    normalizedY: normalizedY,
                    width: pixelWidth,
                    height: pixelHeight
                ) else {
                    sawOutOfFrame = true
                    return nil
                }
                return (imagePoint, confidence)
            }

            let a = point(for: mapping.a)
            let b = point(for: mapping.b)
            let c = point(for: mapping.c)
            if sawOutOfFrame {
                return .failure(.landmarksOutOfFrame)
            }
            guard let a, let b, let c else {
                return .failure(.missingLandmarks)
            }
            let confidences = [a.confidence, b.confidence, c.confidence]
            return .success(VisionLandmarkSuggestion(
                a: a.point,
                b: b.point,
                c: c.point,
                side: side,
                minimumConfidence: confidences.min() ?? 0,
                isLowConfidence: VisionLandmarkSuggestionPolicy.isLowConfidence(confidences)
            ))
        }.value
    }

    /// Maps a Core side-specific joint to Vision's body-pose joint name.
    /// The side is the person's own left/right, matching Vision's naming.
    static func jointName(
        _ resolved: VisionSideJoint
    ) -> VNHumanBodyPoseObservation.JointName {
        switch (resolved.joint, resolved.side) {
        case (.shoulder, .left): return .leftShoulder
        case (.shoulder, .right): return .rightShoulder
        case (.elbow, .left): return .leftElbow
        case (.elbow, .right): return .rightElbow
        case (.wrist, .left): return .leftWrist
        case (.wrist, .right): return .rightWrist
        case (.hip, .left): return .leftHip
        case (.hip, .right): return .rightHip
        case (.knee, .left): return .leftKnee
        case (.knee, .right): return .rightKnee
        case (.ankle, .left): return .leftAnkle
        case (.ankle, .right): return .rightAnkle
        }
    }
}

extension CGImagePropertyOrientation {
    /// Maps UIKit's image orientation to ImageIO/Vision orientation. Frozen
    /// editor frames are already normalized upright (`.up`); the service
    /// currently accepts only `.up` so marker pixels always match raw frame
    /// dimensions.
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
#endif
