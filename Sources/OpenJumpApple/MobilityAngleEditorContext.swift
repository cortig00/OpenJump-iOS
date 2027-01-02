#if os(iOS)
import Foundation
import OpenJumpCore

/// Context passed to Angle Studio when it is launched from a saved mobility
/// evaluation. It preselects the test's guide template/preset and makes the
/// saved angle analysis carry a session key linked to that evaluation.
/// Measurements remain manual and reference-only; nothing writes angles into
/// mobility readings automatically.
struct MobilityAngleEditorContext: Equatable {
    let evaluationID: UUID
    let test: MobilityTest
    let ownerID: UUID
    let athleteName: String?

    init(
        evaluationID: UUID,
        test: MobilityTest,
        ownerID: UUID,
        athleteName: String?
    ) {
        self.evaluationID = evaluationID
        self.test = test
        self.ownerID = ownerID
        self.athleteName = athleteName
    }

    var template: AnglePlacementTemplate { MobilityAngleLink.template(for: test) }
}
#endif
