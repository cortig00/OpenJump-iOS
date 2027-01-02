import XCTest
@testable import OpenJumpCore

final class AngleVoiceOverTests: XCTestCase {
    private let en = Locale(identifier: "en_US")

    private func triangleWithInterior(degrees: Double) -> AngleMarkers {
        let b = AnglePoint(x: 200, y: 200)
        let a = AnglePoint(x: 300, y: 200)
        let rad = degrees * Double.pi / 180.0
        let c = AnglePoint(x: 200.0 + 100.0 * cos(rad), y: 200.0 - 100.0 * sin(rad))
        return AngleMarkers(a: a, b: b, c: c)
    }

    func testDegreeTextRoundsAndHandlesNonFinite() {
        XCTAssertEqual(AngleVoiceOver.degreeText(90, locale: en), "90°")
        XCTAssertEqual(AngleVoiceOver.degreeText(90.04, locale: en), "90°")
        XCTAssertEqual(AngleVoiceOver.degreeText(90.06, locale: en), "90.1°")
        XCTAssertEqual(AngleVoiceOver.degreeText(.nan, locale: en), "—")
        XCTAssertEqual(AngleVoiceOver.degreeText(.infinity, locale: en), "—")
    }

    func testAngleLabelIncludesNameReadingAndQualifier() {
        XCTAssertEqual(
            AngleVoiceOver.angleLabel(name: "Knee flexion", degrees: 118.4, locale: en),
            "Knee flexion, 118.4°"
        )
        XCTAssertEqual(
            AngleVoiceOver.angleLabel(name: "Knee extension", degrees: -5, qualifier: "Hyperextension", locale: en),
            "Knee extension, Hyperextension, -5°"
        )
        XCTAssertEqual(
            AngleVoiceOver.angleLabel(name: "  Knee flexion  ", degrees: nil, locale: en),
            "Knee flexion"
        )
        XCTAssertEqual(
            AngleVoiceOver.angleLabel(name: "   ", degrees: 90, locale: en),
            "—, 90°"
        )
        XCTAssertEqual(
            AngleVoiceOver.angleLabel(name: "Elbow", degrees: .nan, locale: en),
            "Elbow"
        )
        XCTAssertEqual(AngleVoiceOver.angleName(name: "Knee extension", qualifier: "  "), "Knee extension")
    }

    func testSnapAnnouncementUsesClinicalReadingAndNamesOnce() {
        // Supplementary preset: raw interior 120° displays as 60° (knee
        // flexion); the announcement must use the clinical reading and must
        // not repeat the degree inside the subject label.
        let markers = triangleWithInterior(degrees: 120)
        let raw = { () -> Double in
            if case .measured(let degrees) = AngleGeometry.measure(markers: markers) { return degrees }
            return .nan
        }()
        XCTAssertEqual(raw, 120, accuracy: 1e-6)
        let reading = AngleClinicalMath.evaluate(
            markers: markers, rawInteriorDegrees: raw, formula: .supplementary180
        )
        XCTAssertEqual(reading.displayDegrees, 60, accuracy: 1e-6)
        let text = AngleVoiceOver.snapAnnouncement(
            template: "%@ snapped: %@",
            angleName: "Knee flexion",
            displayDegrees: reading.displayDegrees,
            locale: en
        )
        XCTAssertEqual(text, "Knee flexion snapped: 60°")
        XCTAssertFalse(text.contains("120°"))
        XCTAssertFalse(text.contains("60° snapped"))

        // Signed knee extension with hyperextension qualifier.
        let hyper = AngleMarkers(
            a: AnglePoint(x: 100, y: 200), b: AnglePoint(x: 200, y: 215), c: AnglePoint(x: 300, y: 200)
        )
        let rawHyper: Double = {
            if case .measured(let degrees) = AngleGeometry.measure(markers: hyper) { return degrees }
            return .nan
        }()
        let hyperReading = AngleClinicalMath.evaluate(
            markers: hyper, rawInteriorDegrees: rawHyper, formula: .kneeExtensionSigned
        )
        XCTAssertEqual(hyperReading.qualifier, .hyperextension)
        let qualified = AngleVoiceOver.snapAnnouncement(
            template: "%@ — %@",
            angleName: "Knee extension",
            displayDegrees: hyperReading.displayDegrees,
            qualifierText: "Hyperextension",
            locale: en
        )
        XCTAssertTrue(qualified.hasPrefix("Knee extension, Hyperextension — "))
        XCTAssertTrue(qualified.hasSuffix("°"))
    }

    func testSnapAnnouncementEdgeTriggerAndToggleText() {
        XCTAssertTrue(AngleVoiceOver.shouldAnnounceSnap(isSnapped: true, alreadyAnnounced: false))
        XCTAssertFalse(AngleVoiceOver.shouldAnnounceSnap(isSnapped: true, alreadyAnnounced: true))
        XCTAssertFalse(AngleVoiceOver.shouldAnnounceSnap(isSnapped: false, alreadyAnnounced: false))
        XCTAssertFalse(AngleVoiceOver.shouldAnnounceSnap(isSnapped: false, alreadyAnnounced: true))
        XCTAssertEqual(
            AngleVoiceOver.snapToggleText(enabled: true, onTemplate: "Edge snap on", offTemplate: "Edge snap off"),
            "Edge snap on"
        )
        XCTAssertEqual(
            AngleVoiceOver.snapToggleText(enabled: false, onTemplate: "Edge snap on", offTemplate: "Edge snap off"),
            "Edge snap off"
        )
    }
}
