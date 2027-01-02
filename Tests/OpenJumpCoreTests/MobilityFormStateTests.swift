import XCTest
@testable import OpenJumpCore

/// Slice 5B mobility form semantics: field states per locale separator,
/// omitted-side handling, readings without imputation, save guard,
/// deltas and display formatting.
final class MobilityFormStateTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private let de = Locale(identifier: "de_DE")
    private let es = Locale(identifier: "es_ES")

    func testFieldStatesBlankValidInvalidPerLocaleSeparator() {
        XCTAssertEqual(MobilityFormState.fieldState(text: "", test: .ankleLunge, locale: us), .blank)
        XCTAssertEqual(MobilityFormState.fieldState(text: "   ", test: .ankleLunge, locale: us), .blank)
        XCTAssertEqual(MobilityFormState.fieldState(text: "12.5", test: .ankleLunge, locale: us), .valid(12.5))
        XCTAssertEqual(MobilityFormState.fieldState(text: "12,5", test: .ankleLunge, locale: de), .valid(12.5))
        XCTAssertEqual(MobilityFormState.fieldState(text: "12,5", test: .ankleLunge, locale: es), .valid(12.5))
        XCTAssertEqual(MobilityFormState.fieldState(text: "12,5", test: .ankleLunge, locale: us), .invalid)
        XCTAssertEqual(MobilityFormState.fieldState(text: "12.5", test: .ankleLunge, locale: de), .invalid)
        XCTAssertEqual(MobilityFormState.fieldState(text: "abc", test: .ankleLunge, locale: us), .invalid)
        // Out of scale is invalid, not clamped.
        XCTAssertEqual(MobilityFormState.fieldState(text: "51", test: .ankleLunge, locale: us), .invalid)
        XCTAssertEqual(MobilityFormState.fieldState(text: "181", test: .hipFlexion, locale: us), .invalid)
    }

    func testZeroIsValidMeasurementDistinctFromBlank() {
        XCTAssertEqual(MobilityFormState.fieldState(text: "0", test: .ankleLunge, locale: us), .valid(0.0))
        XCTAssertNotEqual(
            MobilityFormState.fieldState(text: "0", test: .ankleLunge, locale: us),
            MobilityFieldState.blank
        )
        XCTAssertEqual(MobilityFormState.fieldState(text: "", test: .ankleLunge, locale: us), .blank)
    }

    func testSideTagsRoundTripInProtocolOrderIgnoringUnknowns() {
        let omitted: Set<MobilitySideKey> = [
            MobilitySideKey(test: .hipFlexion, side: .right),
            MobilitySideKey(test: .ankleLunge, side: .left),
            MobilitySideKey(test: .ankleLunge, side: .right),
        ]
        XCTAssertEqual(
            MobilityFormState.encodeSideTags(omitted),
            "ANKLE_LUNGE:LEFT,ANKLE_LUNGE:RIGHT,HIP_FLEXION:RIGHT"
        )
        XCTAssertEqual(MobilityFormState.parseSideTags("ANKLE_LUNGE:LEFT,HIP_FLEXION:RIGHT"), [
            MobilitySideKey(test: .ankleLunge, side: .left),
            MobilitySideKey(test: .hipFlexion, side: .right),
        ])
        XCTAssertEqual(MobilityFormState.parseSideTags(""), [])
        XCTAssertEqual(
            MobilityFormState.parseSideTags("FOO:LEFT,ANKLE_LUNGE:BAR,:,,ANKLE_LUNGE:LEFT,"),
            [MobilitySideKey(test: .ankleLunge, side: .left)]
        )
        XCTAssertEqual(
            MobilityFormState.parseSideTags(MobilityFormState.encodeSideTags(omitted)),
            omitted
        )
    }

    func testReadingNeverImputesAndKeepsProtocolOrder() {
        let inputs: [MobilityTest: (left: String, right: String)] = [
            .hipFlexion: (left: "90", right: ""),
            .ankleLunge: (left: "", right: "10.5"),
        ]
        let readings = MobilityFormState.readings(
            included: [.hipFlexion, .ankleLunge], inputs: inputs, locale: us
        )
        // Protocol order regardless of the included-list order.
        XCTAssertEqual(readings.map(\.test), [.ankleLunge, .hipFlexion])
        XCTAssertNil(readings[0].left)
        XCTAssertEqual(readings[0].right, 10.5)
        XCTAssertEqual(readings[1].left, 90.0)
        XCTAssertNil(readings[1].right)
    }

    func testOmittedSideDoesNotBlockSaveEvenWithInvalidText() {
        let inputs: [MobilityTest: (left: String, right: String)] = [
            .ankleLunge: (left: "garbage", right: "10"),
        ]
        let omitted: Set<MobilitySideKey> = [MobilitySideKey(test: .ankleLunge, side: .left)]
        XCTAssertTrue(MobilityFormState.invalidFields(
            included: [.ankleLunge], inputs: inputs, locale: us, omitted: omitted
        ).isEmpty)
        XCTAssertTrue(MobilityFormState.canSave(
            included: [.ankleLunge], inputs: inputs, locale: us, omitted: omitted
        ))
        let readings = MobilityFormState.readings(
            included: [.ankleLunge], inputs: inputs, locale: us, omitted: omitted
        )
        XCTAssertNil(readings.first?.left)
        XCTAssertEqual(readings.first?.right, 10.0)

        // Without omission the same text blocks saving.
        XCTAssertFalse(MobilityFormState.canSave(
            included: [.ankleLunge], inputs: inputs, locale: us
        ))
        // All blank cannot save; empty routine cannot save.
        XCTAssertFalse(MobilityFormState.canSave(
            included: [.ankleLunge], inputs: [.ankleLunge: (left: "", right: "")], locale: us
        ))
        XCTAssertFalse(MobilityFormState.canSave(included: [], inputs: [:], locale: us))
    }

    func testDeltaRequiresBothSidesMeasured() {
        let current = [MobilityReading(test: .ankleLunge, left: 12.5, right: nil)]
        let previous = [MobilityReading(test: .ankleLunge, left: 11.0, right: 9.0)]
        XCTAssertEqual(
            MobilityFormState.delta(current: current, previous: previous, test: .ankleLunge, side: .left),
            1.5
        )
        XCTAssertNil(MobilityFormState.delta(current: current, previous: previous, test: .ankleLunge, side: .right))
        XCTAssertNil(MobilityFormState.delta(current: nil, previous: 3.0))
        XCTAssertNil(MobilityFormState.delta(current: 3.0, previous: nil))
        XCTAssertEqual(MobilityFormState.delta(current: 3.0, previous: 1.5), 1.5)
    }

    func testDisplayFormattingDecimalsSignAndNegativeZero() {
        XCTAssertEqual(MobilityFormState.displayDecimals(for: .ankleLunge), 2)
        XCTAssertEqual(MobilityFormState.displayDecimals(for: .hipFlexion), 0)
        XCTAssertEqual(MobilityFormState.formatValue(12.5, locale: us, decimals: 1), "12.5")
        XCTAssertEqual(MobilityFormState.formatValue(12.5, locale: de, decimals: 1), "12,5")
        XCTAssertEqual(MobilityFormState.formatValue(90.4, locale: us, decimals: 0), "90")
        XCTAssertEqual(MobilityFormState.formatValue(90.5, locale: us, decimals: 0), "91")
        XCTAssertEqual(MobilityFormState.formatValue(-0.04, locale: us, decimals: 1), "0.0")
        XCTAssertEqual(
            MobilityFormState.formatDifference(current: 12.5, previous: 11.0, locale: us, decimals: 1),
            "+1.5"
        )
        XCTAssertEqual(
            MobilityFormState.formatDifference(current: 11.0, previous: 12.5, locale: us, decimals: 1),
            "-1.5"
        )
        XCTAssertEqual(
            MobilityFormState.formatDifference(current: 12.5, previous: 12.5, locale: us, decimals: 1),
            "0.0"
        )
        XCTAssertEqual(MobilityFormState.unitSuffix(test: .ankleLunge, unit: "cm"), " cm")
        XCTAssertEqual(MobilityFormState.unitSuffix(test: .hipFlexion, unit: "°"), "°")
    }

    func testPreviousSideValueAndComparisons() {
        let owner = MobilityOwner(athleteId: 7, athleteCreatedAt: 100)
        func evaluation(id: String, createdAt: Int64, readings: [MobilityReading]) -> MobilityEvaluation {
            MobilityEvaluation(id: id, owner: owner, createdAt: createdAt, readings: readings)
        }
        let current = evaluation(id: "00000000-0000-4000-8000-000000000010", createdAt: 2000, readings: [
            MobilityReading(test: .ankleLunge, left: 12.0, right: nil),
        ])
        let olderMeasured = evaluation(id: "00000000-0000-4000-8000-000000000011", createdAt: 1000, readings: [
            MobilityReading(test: .ankleLunge, left: 10.0, right: 9.0),
        ])
        let newerUnmeasured = evaluation(id: "00000000-0000-4000-8000-000000000012", createdAt: 1500, readings: [
            MobilityReading(test: .ankleLunge, left: nil, right: 8.0),
        ])

        let leftPoint = MobilityFormState.previousSideValue(
            current: current, history: [olderMeasured, newerUnmeasured],
            test: .ankleLunge, side: .left
        )
        XCTAssertEqual(leftPoint?.value, 10.0)
        XCTAssertEqual(leftPoint?.evaluationId, olderMeasured.id)

        let rightPoint = MobilityFormState.previousSideValue(
            current: current, history: [olderMeasured, newerUnmeasured],
            test: .ankleLunge, side: .right
        )
        XCTAssertEqual(rightPoint?.value, 8.0)

        let comparisons = MobilityFormState.sideComparisons(
            current: current, history: [olderMeasured, newerUnmeasured]
        )
        XCTAssertEqual(comparisons.count, 2)
        XCTAssertEqual(comparisons.first { $0.side == .left }?.current, 12.0)
        XCTAssertEqual(comparisons.first { $0.side == .left }?.previous?.value, 10.0)
        XCTAssertNil(comparisons.first { $0.side == .right }?.current)
        XCTAssertEqual(comparisons.first { $0.side == .right }?.previous?.value, 8.0)
    }
}
