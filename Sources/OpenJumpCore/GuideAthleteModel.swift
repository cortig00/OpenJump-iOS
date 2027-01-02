/// Matches Android 1.6 DisplayPreferences. The guide never depends on profile data.
public enum GuideAthleteModel: String, CaseIterable, Sendable {
    case mixed, male, female

    public func resolved(for scene: String) -> Self {
        guard self == .mixed else { return self }
        switch scene {
        case "CMJ", "ABALAKOV", "UNILATERAL", "REPEATED_10_5", "PLATE", "angle-squat",
             "ANKLE_PLANTARFLEXION", "KNEE_FLEXION", "KNEE_AKE_90_90", "HIP_FLEXION",
             "HIP_EXTERNAL_ROTATION", "MODIFIED_THOMAS", "SHOULDER_ABDUCTION",
             "SHOULDER_EXTERNAL_ROTATION", "ELBOW_FLEXION":
            return .female
        default:
            return .male
        }
    }

    public func jumpArtworkName(for jump: SavedProtocol, sideIsLeft: Bool = true) -> String {
        let name: String
        switch jump {
        case .cmj: name = "cmj"
        case .sj: name = "squat_jump"
        case .abalakov: name = "abalakov_jump"
        case .dropJump: name = "drop_jump"
        case .horizontal: name = "horizontal_jump"
        case .unilateral, .asymmetry:
            name = sideIsLeft ? "unilateral_left" : "unilateral_right"
        }
        return "\(name)_\(resolved(for: jump.rawValue).rawValue)"
    }

    public func artworkName(for scene: String, dark: Bool) -> String {
        let name = scene == "angle-squat" ? "angles" : scene.lowercased()
        return "guide_\(name)_\(resolved(for: scene).rawValue)_\(dark ? "dark" : "light")"
    }
}
