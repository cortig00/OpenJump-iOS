import XCTest
@testable import OpenJumpCore

final class EncoderLoadDraftsTests: XCTestCase {
    private let metric = UnitProfile.metric
    private let imperial = UnitProfile(mass: .pounds)
    private let english = Locale(identifier: "en_US")
    private let spanish = Locale(identifier: "es_ES")

    func testDraftsAreIndependentPerExerciseAndRestoreOnSwitch() {
        var drafts = EncoderLoadDrafts(
            defaultsKg: [.squat: 100, .benchPress: 60],
            units: metric,
            locale: english
        )
        XCTAssertEqual(drafts.text(.squat), "100")
        XCTAssertEqual(drafts.text(.benchPress), "60")
        XCTAssertEqual(drafts.text(.deadlift), "0")

        drafts.edit(.squat, text: "42.5", units: metric)
        drafts.commit(.squat, units: metric, locale: english)
        drafts.edit(.benchPress, text: "72,5", units: metric)
        drafts.commit(.benchPress, units: metric, locale: spanish)

        XCTAssertEqual(drafts.text(.squat), "42.5")
        XCTAssertEqual(drafts.text(.benchPress), "72,5")
        XCTAssertEqual(drafts.canonicalKg(.squat, units: metric, locale: english), 42.5)
        XCTAssertEqual(drafts.canonicalKg(.benchPress, units: metric, locale: spanish), 72.5)
        XCTAssertEqual(drafts.text(.deadlift), "0")
    }

    func testDefaultsCoerceInvalidValuesAndShowZeroInsteadOfBlank() {
        let drafts = EncoderLoadDrafts(
            defaultsKg: [.squat: -.infinity, .benchPress: .nan, .deadlift: -5],
            units: metric,
            locale: spanish
        )
        for exercise in EncoderExercise.allCases {
            XCTAssertFalse(drafts.text(exercise).isEmpty)
        }
        XCTAssertEqual(drafts.text(.squat), "0")
        XCTAssertEqual(drafts.text(.benchPress), "0")
        XCTAssertEqual(drafts.text(.deadlift), "0")
    }

    func testBlankCommitRevertsToLastValidValue() {
        var drafts = EncoderLoadDrafts(defaultsKg: [.squat: 87.5], units: metric, locale: english)
        drafts.edit(.squat, text: "", units: metric)
        XCTAssertTrue(drafts.hasInvalidCurrentValue(.squat, units: metric, locale: english) == false)
        drafts.commit(.squat, units: metric, locale: english)
        XCTAssertEqual(drafts.text(.squat), "87.5")
        XCTAssertEqual(drafts.canonicalKg(.squat, units: metric, locale: english), 87.5)
    }

    func testInvalidCommitIsRetainedButBlocksCanonicalValue() {
        var drafts = EncoderLoadDrafts(defaultsKg: [.squat: 80], units: metric, locale: english)
        drafts.edit(.squat, text: "12,5.0", units: metric)
        drafts.commit(.squat, units: metric, locale: english)
        XCTAssertEqual(drafts.text(.squat), "12,5.0")
        XCTAssertTrue(drafts.input(.squat).requiresReview)
        XCTAssertNil(drafts.canonicalKg(.squat, units: metric, locale: english))
        XCTAssertTrue(drafts.hasInvalidCurrentValue(.squat, units: metric, locale: english))
        XCTAssertEqual(drafts.lastValidKg(.squat), 80)

        drafts.edit(.squat, text: "0", units: metric)
        XCTAssertFalse(drafts.input(.squat).requiresReview)
        drafts.commit(.squat, units: metric, locale: english)
        XCTAssertEqual(drafts.canonicalKg(.squat, units: metric, locale: english), 0)
        XCTAssertFalse(drafts.hasInvalidCurrentValue(.squat, units: metric, locale: english))
    }

    func testLocaleSeparatorsAndRejectedInputs() {
        XCTAssertEqual(EncoderLoadInput.parseKilograms("12,5", massUnit: .kilograms, locale: spanish), 12.5)
        XCTAssertEqual(EncoderLoadInput.parseKilograms("12.5", massUnit: .kilograms, locale: spanish), 12.5)
        XCTAssertEqual(EncoderLoadInput.parseKilograms("12,5", massUnit: .kilograms, locale: english), 12.5)
        XCTAssertEqual(EncoderLoadInput.parseKilograms("0", massUnit: .kilograms, locale: english), 0)
        XCTAssertEqual(EncoderLoadInput.parseKilograms(".5", massUnit: .kilograms, locale: english), 0.5)
        XCTAssertEqual(EncoderLoadInput.parseKilograms("1000", massUnit: .kilograms, locale: english), 1000)
        XCTAssertNil(EncoderLoadInput.parseKilograms("1,000", massUnit: .kilograms, locale: english))
        XCTAssertNil(EncoderLoadInput.parseKilograms("1.000", massUnit: .kilograms, locale: spanish))
        XCTAssertNil(EncoderLoadInput.parseKilograms("1000.01", massUnit: .kilograms, locale: english))
        for invalid in ["", "  ", "12,5.0", "1.2.3", "abc", "-1", "+1", "1e3", "1 2", "12.", "12,", ".", "1,000.0"] {
            XCTAssertNil(
                EncoderLoadInput.parseKilograms(invalid, massUnit: .kilograms, locale: english),
                "Expected invalid load for \(invalid)"
            )
        }
    }

    func testUnitRebaseUsesAnchorAndDoesNotAccumulateRoundingDrift() {
        var drafts = EncoderLoadDrafts(defaultsKg: [.squat: 100], units: metric, locale: english)
        for _ in 0..<50 {
            drafts.rebase(to: imperial, locale: english)
            XCTAssertEqual(drafts.canonicalKg(.squat, units: imperial, locale: english) ?? -1, 100, accuracy: 1e-12)
            drafts.rebase(to: metric, locale: english)
            XCTAssertEqual(drafts.canonicalKg(.squat, units: metric, locale: english) ?? -1, 100, accuracy: 1e-12)
        }
        XCTAssertEqual(drafts.text(.squat), "100")
        XCTAssertEqual(drafts.text(.squat), EncoderLoadInput.formatKilograms(100, massUnit: .kilograms, locale: english))
    }

    func testLocaleChangeKeepsCanonicalAnchorWithoutRoundingDrift() {
        var drafts = EncoderLoadDrafts(defaultsKg: [.squat: 60], units: imperial, locale: english)
        XCTAssertEqual(drafts.text(.squat), "132.28")
        drafts.rebase(to: imperial, locale: spanish)
        XCTAssertEqual(drafts.text(.squat), "132,28")
        XCTAssertEqual(drafts.canonicalKg(.squat, units: imperial, locale: spanish) ?? -1, 60, accuracy: 1e-12)

        var drafts60 = EncoderLoadDrafts(defaultsKg: [.squat: 100], units: imperial, locale: english)
        XCTAssertEqual(drafts60.text(.squat), "220.46")
        drafts60.rebase(to: metric, locale: english)
        drafts60.rebase(to: imperial, locale: spanish)
        XCTAssertEqual(drafts60.canonicalKg(.squat, units: imperial, locale: spanish) ?? -1, 100, accuracy: 1e-12)
        XCTAssertEqual(drafts60.text(.squat), "220,46")
    }

    func testUnchangedResultLoadPreservesCanonicalValueForNotesOnlyEdit() {
        let original = 45.359237 // 100 lb in kg
        let text = EncoderLoadInput.formatKilograms(original, massUnit: .kilograms, locale: english)
        XCTAssertEqual(text, "45.36")
        XCTAssertEqual(
            EncoderLoadInput.parseKilograms(text, massUnit: .kilograms, locale: english, unchangedCanonicalKg: original) ?? -1,
            original,
            accuracy: 1e-12
        )
        XCTAssertEqual(
            EncoderLoadInput.parseKilograms("50", massUnit: .kilograms, locale: english, unchangedCanonicalKg: original) ?? -1,
            50,
            accuracy: 1e-12
        )
    }

    func testInvalidTextOnUnitChangeIsLatchedForReview() {
        var drafts = EncoderLoadDrafts(defaultsKg: [.squat: 100], units: metric, locale: english)
        drafts.edit(.squat, text: "12,5.0", units: metric)
        drafts.rebase(to: imperial, locale: english)
        XCTAssertEqual(drafts.text(.squat), "12,5.0")
        XCTAssertTrue(drafts.input(.squat).requiresReview)
        XCTAssertEqual(drafts.input(.squat).massUnit, .pounds)
        XCTAssertNil(drafts.canonicalKg(.squat, units: imperial, locale: english))
    }

    func testStepUsesCurrentUnitAndCanonicalAnchor() {
        var drafts = EncoderLoadDrafts(defaultsKg: [.squat: 100], units: metric, locale: english)
        drafts.adjust(.squat, displayDelta: 2.5, units: metric, locale: english)
        XCTAssertEqual(drafts.text(.squat), "102.5")
        XCTAssertEqual(drafts.canonicalKg(.squat, units: metric, locale: english), 102.5)

        var inPounds = EncoderLoadDrafts(defaultsKg: [.squat: 100], units: imperial, locale: english)
        inPounds.adjust(.squat, displayDelta: 5, units: imperial, locale: english)
        let expected = 100 + 5 * 0.45359237
        XCTAssertEqual(inPounds.canonicalKg(.squat, units: imperial, locale: english) ?? -1, expected, accuracy: 1e-12)
        inPounds.adjust(.squat, displayDelta: -5, units: imperial, locale: english)
        XCTAssertEqual(inPounds.canonicalKg(.squat, units: imperial, locale: english) ?? -1, 100, accuracy: 1e-12)
    }

    func testStepDoesNotGoNegativeOrPastUpperBound() {
        var draft = EncoderLoadDrafts(defaultsKg: [.squat: 0], units: metric, locale: english)
        draft.adjust(.squat, displayDelta: -5, units: metric, locale: english)
        XCTAssertEqual(draft.canonicalKg(.squat, units: metric, locale: english), 0)

        var high = EncoderLoadDrafts(defaultsKg: [.squat: 500], units: metric, locale: english)
        high.adjust(.squat, displayDelta: 2.5, units: metric, locale: english)
        XCTAssertEqual(high.canonicalKg(.squat, units: metric, locale: english), 502.5)

        var ceiling = EncoderLoadDrafts(defaultsKg: [.squat: 1000], units: metric, locale: english)
        ceiling.adjust(.squat, displayDelta: 2.5, units: metric, locale: english)
        XCTAssertEqual(ceiling.canonicalKg(.squat, units: metric, locale: english), 1000)
        ceiling.adjust(.squat, displayDelta: -2.5, units: metric, locale: english)
        XCTAssertEqual(ceiling.canonicalKg(.squat, units: metric, locale: english), 997.5)

        let overLimit = EncoderLoadDrafts(defaultsKg: [.squat: 1500], units: metric, locale: english)
        XCTAssertEqual(overLimit.text(.squat), "1000")
    }

    func testSetCanonicalReformatsForUnitAndLocale() {
        var drafts = EncoderLoadDrafts(defaultsKg: [:], units: metric, locale: english)
        drafts.setCanonicalKg(12.5, for: .squat, units: metric, locale: spanish)
        XCTAssertEqual(drafts.text(.squat), "12,5")
        drafts.rebase(to: imperial, locale: english)
        XCTAssertEqual(drafts.text(.squat), "27.56")
        XCTAssertEqual(drafts.canonicalKg(.squat, units: imperial, locale: english) ?? -1, 12.5, accuracy: 1e-12)
    }
}
