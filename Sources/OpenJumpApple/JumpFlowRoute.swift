/// The catalog owns setup and presents system pickers in place. A camera
/// session is transient and must never be recreated by Back or Resume.
enum JumpFlowRoute: Hashable {
    case camera
    case analyse
    case result

    static func resumePath(hasManifest: Bool, hasResult: Bool) -> [Self] {
        guard hasManifest else { return [] }
        return hasResult ? [.analyse, .result] : [.analyse]
    }

    /// A newly indexed source opens its analysis whenever the Jumps root is
    /// actually appeared and the scene is active, from any visible route:
    /// catalog (import/sample), camera (recorded take), or analyse/result
    /// (source replaced under an open editor). Hidden or backgrounded
    /// completions never yank the user forward; Resume offers them instead.
    static func shouldOpenAnalysis(isVisible: Bool, isActiveScene: Bool, from route: Self?) -> Bool {
        isVisible && isActiveScene
    }
}

enum JumpLandingHint {
    static func key(playing: Bool, frame: Int, takeoff: Int) -> String {
        if playing { return "jumps.action.pauseForLanding" }
        if frame <= takeoff { return "jumps.action.advanceToLanding" }
        return "jumps.selector.hint.LANDING"
    }
}
