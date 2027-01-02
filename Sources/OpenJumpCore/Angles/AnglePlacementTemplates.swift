import Foundation

/// Localized A/B/C landmark guidance for a placement template. Values are
/// localization keys in the app bundle; the core only owns the stable mapping.
public struct AnglePlacementGuide: Equatable, Sendable {
    public let landmarkAKey: String
    public let landmarkBKey: String
    public let landmarkCKey: String
    public let setupKey: String

    public init(
        landmarkAKey: String,
        landmarkBKey: String,
        landmarkCKey: String,
        setupKey: String
    ) {
        self.landmarkAKey = landmarkAKey
        self.landmarkBKey = landmarkBKey
        self.landmarkCKey = landmarkCKey
        self.setupKey = setupKey
    }
}

/// Native port of the Android placement-template catalog. It is guidance only:
/// selecting a template never moves marks or commits a measurement.
public enum AnglePlacementTemplate: String, CaseIterable, Identifiable, Codable, Equatable, Sendable {
    case free
    case ankleDorsiflexion = "ankle_dorsiflexion"
    case cervicalFlexion = "cervical_flexion"
    case cervicalExtension = "cervical_extension"
    case hipFlexion = "hip_flexion"
    case hipInternalRotation = "hip_internal_rotation"
    case shoulderFlexion = "shoulder_flexion"
    case shoulderInternalRotation = "shoulder_internal_rotation"
    case kneeFlexion = "knee_flexion"
    case kneeExtension = "knee_extension"
    case kneeAke9090 = "knee_ake_90_90"
    case shoulderAbduction = "shoulder_abduction"
    case elbowFlexion = "elbow_flexion"
    case elbowExtension = "elbow_extension"
    case hipExternalRotation = "hip_external_rotation"
    case anklePlantarflexion = "ankle_plantarflexion"
    case hipAbduction = "hip_abduction"
    case shoulderExternalRotation = "shoulder_external_rotation"
    case modifiedThomas = "modified_thomas"
    case elyTest = "ely_test"

    public var id: String { rawValue }
    public var key: String { rawValue }
    public var titleKey: String {
        if self == .kneeAke9090 { return "angle_template_knee_ake_title" }
        return "angle_template_\(rawValue)_title"
    }

    public var guide: AnglePlacementGuide? {
        func guide(_ landmark: String, _ setup: String) -> AnglePlacementGuide {
            AnglePlacementGuide(
                landmarkAKey: "angle_template_\(landmark)_a",
                landmarkBKey: "angle_template_\(landmark)_b",
                landmarkCKey: "angle_template_\(landmark)_c",
                setupKey: "angle_template_\(setup)_setup"
            )
        }
        switch self {
        case .free:
            return nil
        case .ankleDorsiflexion:
            return guide("ankle", "ankle")
        case .anklePlantarflexion:
            return guide("ankle", "ankle_plantarflexion")
        case .cervicalFlexion, .cervicalExtension:
            return guide("cervical", "cervical")
        case .hipFlexion:
            return guide("hip_flexion", "hip_flexion")
        case .hipInternalRotation, .hipExternalRotation:
            return guide("hip_internal_rotation", rawValue)
        case .shoulderFlexion:
            return guide("shoulder_flexion", "shoulder_flexion")
        case .shoulderInternalRotation, .shoulderExternalRotation:
            return guide("shoulder_internal_rotation", rawValue)
        case .kneeFlexion, .kneeExtension, .elyTest:
            return guide("knee", rawValue)
        case .kneeAke9090:
            return guide("knee", "knee_ake")
        case .shoulderAbduction:
            return guide("shoulder_abduction", "shoulder_abduction")
        case .elbowFlexion, .elbowExtension:
            return guide("elbow", rawValue)
        case .hipAbduction:
            return guide("hip_abduction", "hip_abduction")
        case .modifiedThomas:
            return guide("modified_thomas", "modified_thomas")
        }
    }

    public func landmarkKey(for marker: AngleMarker) -> String? {
        guard let guide else { return nil }
        switch marker {
        case .a: return guide.landmarkAKey
        case .b: return guide.landmarkBKey
        case .c: return guide.landmarkCKey
        }
    }

    /// Clinical preset applied when this template is chosen. Templates that
    /// produce a direct interior reading intentionally map to `.direct`.
    public var suggestedPreset: AngleClinicalPreset {
        switch self {
        case .free, .cervicalFlexion, .cervicalExtension,
             .hipInternalRotation, .shoulderInternalRotation, .shoulderAbduction,
             .hipExternalRotation, .shoulderExternalRotation:
            return .direct
        case .shoulderFlexion:
            return .shoulderFlexion
        case .ankleDorsiflexion:
            return .ankleDorsiflexion
        case .anklePlantarflexion:
            return .anklePlantarflexion
        case .hipFlexion:
            return .hipFlexion
        case .kneeFlexion, .kneeAke9090:
            return .kneeFlexion
        case .kneeExtension:
            return .kneeExtensionSigned
        case .modifiedThomas:
            return .modifiedThomasSigned
        case .elbowFlexion:
            return .elbowFlexion
        case .elbowExtension:
            return .elbowExtension
        case .hipAbduction:
            return .hipAbduction
        case .elyTest:
            return .elyTest
        }
    }

    public var readingFormula: AngleReadingFormula { suggestedPreset.formula }

    /// Android template auto-axis. Where a template has no explicit axis but
    /// the clinical preset does (shoulder flexion, hip flexion), callers fall
    /// back to `preset.autoAxis`.
    public var autoAxis: AngleAutoAxis {
        switch self {
        case .shoulderInternalRotation:
            return .verticalUp
        case .shoulderExternalRotation:
            return .verticalUp
        case .hipInternalRotation:
            return .verticalDown
        case .hipExternalRotation:
            return .verticalDown
        case .shoulderAbduction:
            return .verticalDown
        case .modifiedThomas:
            return .horizontalTowardC
        default:
            return .none
        }
    }

    public var guided: Bool { guide != nil }

    /// Resolves persisted keys. Besides current snake_case keys, accepts the
    /// camelCase clinical-preset keys written by early 1.2 builds; unknown
    /// keys return nil so callers can keep them as opaque future data.
    public static func fromKeyOrNil(_ key: String?) -> AnglePlacementTemplate? {
        guard let key, !key.isEmpty else { return nil }
        if let template = AnglePlacementTemplate(rawValue: key) { return template }
        switch key {
        case "direct": return .free
        case "kneeFlexion": return .kneeFlexion
        case "kneeExtensionSigned": return .kneeExtension
        case "modifiedThomasSigned": return .modifiedThomas
        case "hipFlexion": return .hipFlexion
        case "shoulderFlexion": return .shoulderFlexion
        case "shoulderAbduction": return .shoulderAbduction
        case "anklePlantarflexion": return .anklePlantarflexion
        case "ankleDorsiflexion": return .ankleDorsiflexion
        default: return nil
        }
    }

    public static func fromKey(_ key: String?) -> AnglePlacementTemplate {
        guard let key else { return .free }
        return fromKeyOrNil(key) ?? .free
    }
}
