import XCTest
@testable import OpenJumpCore

final class AnglePlacementTemplateTests: XCTestCase {
    func testCatalogKeysAreUniqueAndRoundTripSafely() {
        let all = AnglePlacementTemplate.allCases
        XCTAssertEqual(all.count, 20)
        XCTAssertEqual(Set(all.map(\.key)).count, all.count)
        for template in all {
            XCTAssertEqual(AnglePlacementTemplate.fromKey(template.key), template)
        }
        XCTAssertEqual(AnglePlacementTemplate.fromKey(nil), .free)
        XCTAssertEqual(AnglePlacementTemplate.fromKey("unknown"), .free)
        XCTAssertEqual(AnglePlacementTemplate.fromKeyOrNil("kneeFlexion"), .kneeFlexion)
        XCTAssertEqual(AnglePlacementTemplate.fromKeyOrNil("kneeExtensionSigned"), .kneeExtension)
        XCTAssertEqual(AnglePlacementTemplate.fromKeyOrNil("modifiedThomasSigned"), .modifiedThomas)
        XCTAssertEqual(AnglePlacementTemplate.fromKeyOrNil("direct"), .free)
        XCTAssertNil(AnglePlacementTemplate.fromKeyOrNil("unknown"))
        XCTAssertTrue(all.contains(.free))
        XCTAssertNil(AnglePlacementTemplate.free.guide)
    }

    func testLandmarkAndSetupKeysMatchCatalog() {
        let knee = try! XCTUnwrap(AnglePlacementTemplate.kneeFlexion.guide)
        XCTAssertEqual(knee.landmarkAKey, "angle_template_knee_a")
        XCTAssertEqual(knee.landmarkBKey, "angle_template_knee_b")
        XCTAssertEqual(knee.landmarkCKey, "angle_template_knee_c")
        XCTAssertEqual(knee.setupKey, "angle_template_knee_flexion_setup")

        XCTAssertEqual(AnglePlacementTemplate.kneeFlexion.landmarkKey(for: .a), "angle_template_knee_a")
        XCTAssertEqual(AnglePlacementTemplate.kneeFlexion.landmarkKey(for: .b), "angle_template_knee_b")
        XCTAssertEqual(AnglePlacementTemplate.kneeFlexion.landmarkKey(for: .c), "angle_template_knee_c")
        XCTAssertNil(AnglePlacementTemplate.free.landmarkKey(for: .a))

        XCTAssertEqual(AnglePlacementTemplate.kneeAke9090.titleKey, "angle_template_knee_ake_title")
        XCTAssertEqual(AnglePlacementTemplate.kneeAke9090.guide?.setupKey, "angle_template_knee_ake_setup")
        XCTAssertEqual(AnglePlacementTemplate.ankleDorsiflexion.guide?.setupKey, "angle_template_ankle_setup")
    }

    func testClinicalSuggestionsAndAutoAxis() {
        XCTAssertEqual(AnglePlacementTemplate.free.suggestedPreset, .direct)
        XCTAssertEqual(AnglePlacementTemplate.kneeFlexion.suggestedPreset, .kneeFlexion)
        XCTAssertEqual(AnglePlacementTemplate.kneeExtension.readingFormula, .kneeExtensionSigned)
        XCTAssertEqual(AnglePlacementTemplate.ankleDorsiflexion.readingFormula, .deficitBelow90)
        XCTAssertEqual(AnglePlacementTemplate.anklePlantarflexion.readingFormula, .excessOver90)
        XCTAssertEqual(AnglePlacementTemplate.hipAbduction.readingFormula, .excessOver90)
        XCTAssertEqual(AnglePlacementTemplate.elbowFlexion.readingFormula, .supplementary180)
        XCTAssertEqual(AnglePlacementTemplate.elyTest.readingFormula, .supplementary180)
        XCTAssertEqual(AnglePlacementTemplate.modifiedThomas.autoAxis, .horizontalTowardC)
        XCTAssertEqual(AnglePlacementTemplate.hipInternalRotation.autoAxis, .verticalDown)
        XCTAssertEqual(AnglePlacementTemplate.shoulderInternalRotation.autoAxis, .verticalUp)
        XCTAssertEqual(AnglePlacementTemplate.free.autoAxis, .none)
    }
}
