import XCTest
@testable import OpenJumpCore

/// Port of `MobilityEvaluationTest.kt` (domain contract only; the Room
/// store test has no counterpart in this pure slice).
final class MobilityEvaluationTests: XCTestCase {
    private let owner = MobilityOwner(athleteId: 7, athleteCreatedAt: 1_700_000_000_000)

    private func canonicalId(_ seed: Int) -> String {
        String(format: "00000000-0000-4000-8000-%012x", seed)
    }

    private func evaluation(
        seed: Int = 1,
        createdAt: Int64 = 2_000,
        readings: [MobilityReading]? = nil,
        notes: String = "",
        protocolVersion: Int = mobilityProtocolVersion,
        owner: MobilityOwner? = nil
    ) -> MobilityEvaluation {
        MobilityEvaluation(
            id: canonicalId(seed),
            owner: owner ?? self.owner,
            createdAt: createdAt,
            readings: readings ?? [
                MobilityReading(test: .ankleLunge, left: 12.5, right: 11.0),
                MobilityReading(test: .hipFlexion, left: 95.0, right: nil),
            ],
            notes: notes,
            protocolVersion: protocolVersion
        )
    }

    private func withId(_ evaluation: MobilityEvaluation, _ id: String) -> MobilityEvaluation {
        MobilityEvaluation(
            id: id, owner: evaluation.owner, createdAt: evaluation.createdAt,
            readings: evaluation.readings, notes: evaluation.notes,
            protocolVersion: evaluation.protocolVersion
        )
    }

    private func withOwner(_ evaluation: MobilityEvaluation, _ owner: MobilityOwner) -> MobilityEvaluation {
        MobilityEvaluation(
            id: evaluation.id, owner: owner, createdAt: evaluation.createdAt,
            readings: evaluation.readings, notes: evaluation.notes,
            protocolVersion: evaluation.protocolVersion
        )
    }

    // MARK: - Scales

    func testAnkleLungeScaleIsZeroToFiftyCentimetres() {
        XCTAssertEqual(MobilityTest.ankleLunge.maxValue, 50.0, accuracy: 0.0)
        XCTAssertFalse(MobilityTest.ankleLunge.isAngular)
        XCTAssertTrue(MobilityTest.ankleLunge.accepts(0.0))
        XCTAssertTrue(MobilityTest.ankleLunge.accepts(12.5))
        XCTAssertTrue(MobilityTest.ankleLunge.accepts(50.0))
        XCTAssertFalse(MobilityTest.ankleLunge.accepts(50.1))
        XCTAssertFalse(MobilityTest.ankleLunge.accepts(-0.1))
        XCTAssertFalse(MobilityTest.ankleLunge.accepts(.nan))
        XCTAssertFalse(MobilityTest.ankleLunge.accepts(.infinity))
        XCTAssertFalse(MobilityTest.ankleLunge.accepts(-Double.infinity))
    }

    func testAngularScalesAreZeroTo180AndRegionsPartitionTheCatalog() {
        let angular = MobilityTest.allCases.filter(\.isAngular)
        XCTAssertEqual(angular.count, 16)
        XCTAssertEqual(defaultMobilityRoutine, [.ankleLunge, .hipFlexion, .shoulderFlexion])
        let expectedRegions: [MobilityRegion: Int] = [.ankle: 2, .knee: 4, .hip: 5, .shoulder: 4, .elbow: 2]
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: MobilityRegion.allCases.map { ($0, $0.tests().count) }),
            expectedRegions
        )
        XCTAssertEqual(Set(MobilityRegion.allCases.flatMap { $0.tests() }), Set(MobilityTest.allCases))
        for test in angular {
            XCTAssertEqual(test.maxValue, 180.0, accuracy: 0.0)
            XCTAssertTrue(test.accepts(0.0))
            XCTAssertTrue(test.accepts(180.0))
            XCTAssertFalse(test.accepts(180.5))
            XCTAssertFalse(test.accepts(-1.0))
            XCTAssertFalse(test.accepts(.nan))
        }
    }

    // MARK: - Validation

    func testValidEvaluationReturnedUnchangedKeepingRoutineOrder() throws {
        let readings = [
            MobilityReading(test: .shoulderFlexion, left: 165.0, right: 160.0),
            MobilityReading(test: .ankleLunge, left: 9.0, right: 8.5),
            MobilityReading(test: .hipFlexion, left: 120.0, right: 118.0),
        ]
        let evaluation = evaluation(readings: readings)
        XCTAssertEqual(try evaluation.validate(), evaluation)
        XCTAssertEqual(try evaluation.validate().readings, readings)
    }

    func testExplicitZeroIsAMeasurementDistinctFromMissingSide() throws {
        let evaluation = evaluation(readings: [
            MobilityReading(test: .shoulderFlexion, left: 0.0, right: nil),
            MobilityReading(test: .hipFlexion, left: nil, right: 0.0),
        ])
        let validated = try evaluation.validate()
        XCTAssertEqual(validated.readings[0].left, 0.0)
        XCTAssertNil(validated.readings[0].right)
        XCTAssertNil(validated.readings[1].left)
        XCTAssertEqual(validated.readings[1].right, 0.0)
    }

    func testPlanRowAllowedBesideMeasuredRowAndUnmeasuredRejected() {
        XCTAssertNoThrow(try evaluation(readings: [
            MobilityReading(test: .ankleLunge),
            MobilityReading(test: .hipFlexion, left: 95.0),
        ]).validate())
        XCTAssertThrowsError(try evaluation(readings: [
            MobilityReading(test: .ankleLunge),
            MobilityReading(test: .hipFlexion),
        ]).validate())
        XCTAssertThrowsError(try evaluation(readings: []).validate())
    }

    func testDuplicatedTestAndOutOfRangeValuesRejectedOnBothSides() {
        XCTAssertThrowsError(try evaluation(readings: [
            MobilityReading(test: .ankleLunge, left: 10.0),
            MobilityReading(test: .ankleLunge, right: 10.0),
        ]).validate()) { XCTAssertEqual($0 as? MobilityValidationError, .duplicatedTest(.ankleLunge)) }
        XCTAssertThrowsError(try evaluation(readings: [
            MobilityReading(test: .ankleLunge, left: 50.5),
        ]).validate()) { XCTAssertEqual($0 as? MobilityValidationError, .leftValueOutOfRange(test: .ankleLunge, value: 50.5)) }
        XCTAssertThrowsError(try evaluation(readings: [
            MobilityReading(test: .shoulderFlexion, right: 181.0),
        ]).validate()) { XCTAssertEqual($0 as? MobilityValidationError, .rightValueOutOfRange(test: .shoulderFlexion, value: 181.0)) }
        XCTAssertThrowsError(try evaluation(readings: [
            MobilityReading(test: .hipFlexion, left: -1.0),
        ]).validate())
        XCTAssertThrowsError(try evaluation(readings: [
            MobilityReading(test: .hipFlexion, left: .nan),
        ]).validate())
    }

    func testIdMustBeCanonicalStableUUID() {
        XCTAssertThrowsError(try withId(evaluation(seed: 0xAB), canonicalId(0xAB).uppercased()).validate()) {
            XCTAssertEqual($0 as? MobilityValidationError, .nonCanonicalId)
        }
        XCTAssertThrowsError(try withId(evaluation(seed: 1), "not-a-uuid").validate())
        XCTAssertThrowsError(try withId(evaluation(seed: 1), "").validate())
        XCTAssertNoThrow(try evaluation(seed: 1).validate())
    }

    func testOwnerPairAndTimestampsMustBePositive() {
        XCTAssertThrowsError(try withOwner(
            evaluation(), MobilityOwner(athleteId: 0, athleteCreatedAt: 1)
        ).validate()) { XCTAssertEqual($0 as? MobilityValidationError, .invalidOwnerAthleteId) }
        XCTAssertThrowsError(try withOwner(
            evaluation(), MobilityOwner(athleteId: -3, athleteCreatedAt: 1)
        ).validate())
        XCTAssertThrowsError(try withOwner(
            evaluation(), MobilityOwner(athleteId: 1, athleteCreatedAt: 0)
        ).validate()) { XCTAssertEqual($0 as? MobilityValidationError, .invalidOwnerCreatedAt) }
        let zeroCreated = MobilityEvaluation(
            id: canonicalId(1), owner: owner, createdAt: 0,
            readings: evaluation().readings
        )
        XCTAssertThrowsError(try zeroCreated.validate()) {
            XCTAssertEqual($0 as? MobilityValidationError, .invalidCreatedAt)
        }
    }

    func testNotesBoundedAndProtocolVersionFixed() {
        XCTAssertEqual(mobilityProtocolVersion, 1)
        XCTAssertEqual(maxMobilityNotes, 400)
        XCTAssertNoThrow(try evaluation(notes: String(repeating: "x", count: maxMobilityNotes)).validate())
        XCTAssertThrowsError(try evaluation(notes: String(repeating: "x", count: maxMobilityNotes + 1)).validate()) {
            XCTAssertEqual($0 as? MobilityValidationError, .notesTooLong(count: maxMobilityNotes + 1))
        }
        XCTAssertThrowsError(try evaluation(protocolVersion: mobilityProtocolVersion + 1).validate()) {
            XCTAssertEqual($0 as? MobilityValidationError, .unsupportedProtocolVersion(mobilityProtocolVersion + 1))
        }
    }

    func testCodableRoundTripPreservesZeroVersusNilAndV1DefaultVersion() throws {
        let original = evaluation(readings: [
            MobilityReading(test: .shoulderFlexion, left: 0.0, right: nil),
        ])
        let decoded = try JSONDecoder().decode(
            MobilityEvaluation.self, from: JSONEncoder().encode(original)
        )
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.readings.first?.left, 0.0)
        XCTAssertNil(decoded.readings.first?.right)

        // v1 documents could omit protocolVersion.
        var json = String(decoding: try JSONEncoder().encode(original), as: UTF8.self)
        if let range = json.range(of: ",\"protocolVersion\":1") {
            json.removeSubrange(range)
        }
        let legacy = try JSONDecoder().decode(MobilityEvaluation.self, from: Data(json.utf8))
        XCTAssertEqual(legacy.protocolVersion, mobilityProtocolVersion)
    }

    // MARK: - Previous comparable evaluation

    func testPreviousIsNewestStrictlyEarlierSameRoutine() {
        let current = evaluation(seed: 10, createdAt: 2_000)
        let older = evaluation(seed: 11, createdAt: 1_000)
        let newestEarlier = evaluation(seed: 12, createdAt: 1_500)
        let later = evaluation(seed: 13, createdAt: 2_500)
        let sameInstant = evaluation(seed: 14, createdAt: 2_000)

        let previous = previousMobilityEvaluation(
            current: current, history: [older, later, newestEarlier, sameInstant]
        )
        XCTAssertEqual(previous?.id, newestEarlier.id)
        XCTAssertEqual(previous?.createdAt, 1_500)
    }

    func testPreviousRequiresExactOwnerPairProtocolAndTestSet() {
        let current = evaluation(seed: 10, createdAt: 2_000)
        let otherAthlete = withOwner(evaluation(seed: 20, createdAt: 1_900), MobilityOwner(athleteId: 8, athleteCreatedAt: owner.athleteCreatedAt))
        let sameIdNewerProfile = withOwner(evaluation(seed: 21, createdAt: 1_800), MobilityOwner(athleteId: owner.athleteId, athleteCreatedAt: 1))
        let otherProtocol = evaluation(seed: 22, createdAt: 1_900, protocolVersion: mobilityProtocolVersion - 1)
        let otherRoutine = evaluation(seed: 23, createdAt: 1_800, readings: [
            MobilityReading(test: .ankleLunge, left: 10.0),
            MobilityReading(test: .shoulderFlexion, left: 150.0),
        ])
        let comparable = evaluation(seed: 24, createdAt: 1_700)

        let previous = previousMobilityEvaluation(
            current: current,
            history: [otherAthlete, sameIdNewerProfile, otherProtocol, otherRoutine, comparable]
        )
        XCTAssertEqual(previous?.id, comparable.id)
    }

    func testPreviousComparesSelectionWithoutImputingMissingSide() {
        let current = evaluation(seed: 10, createdAt: 2_000, readings: [
            MobilityReading(test: .ankleLunge, left: 12.0),
        ])
        let onlyRight = evaluation(seed: 11, createdAt: 1_500, readings: [
            MobilityReading(test: .ankleLunge, right: 9.0),
        ])
        let previous = previousMobilityEvaluation(current: current, history: [onlyRight])
        XCTAssertEqual(previous?.id, onlyRight.id)
        XCTAssertNil(previous?.readings.first?.left)
        XCTAssertEqual(previous?.readings.first?.right, 9.0)
    }

    func testPreviousDeterministicOnTiesIndependentOfOrder() {
        let current = evaluation(seed: 10, createdAt: 2_000)
        let tieA = evaluation(seed: 31, createdAt: 1_000)
        let tieB = evaluation(seed: 32, createdAt: 1_000)
        let firstOrder = previousMobilityEvaluation(current: current, history: [tieA, tieB])
        let secondOrder = previousMobilityEvaluation(current: current, history: [tieB, tieA])
        XCTAssertNotNil(firstOrder)
        XCTAssertEqual(firstOrder?.id, secondOrder?.id)
        XCTAssertEqual(firstOrder?.id, max(tieA.id, tieB.id))
    }

    func testPreviousReturnsNilWithoutComparableEarlier() {
        let current = evaluation(seed: 10, createdAt: 2_000)
        XCTAssertNil(previousMobilityEvaluation(current: current, history: []))
        XCTAssertNil(previousMobilityEvaluation(current: current, history: [current]))
        XCTAssertNil(previousMobilityEvaluation(
            current: current, history: [evaluation(seed: 11, createdAt: 2_001)]
        ))
    }

    // MARK: - Text input parsing

    func testDecimalInputUsesLocaleSeparatorOnly() {
        let us = Locale(identifier: "en_US")
        let de = Locale(identifier: "de_DE")
        XCTAssertEqual(parseMobilityInput(text: "12.5", test: .shoulderFlexion, locale: us), 12.5)
        XCTAssertEqual(parseMobilityInput(text: "12,5", test: .shoulderFlexion, locale: de), 12.5)
        XCTAssertNil(parseMobilityInput(text: "12,5", test: .shoulderFlexion, locale: us))
        XCTAssertNil(parseMobilityInput(text: "12.5", test: .shoulderFlexion, locale: de))
        XCTAssertNil(parseMobilityInput(text: "1.234,5", test: .shoulderFlexion, locale: de))
        XCTAssertNil(parseMobilityInput(text: "1,234.5", test: .shoulderFlexion, locale: us))
        XCTAssertEqual(parseMobilityInput(text: " 7 ", test: .ankleLunge, locale: us), 7.0)
    }

    func testInputMustBeCompletePlainDecimal() {
        let us = Locale(identifier: "en_US")
        for text in ["", "   ", "1e2", "NaN", "Infinity", "-3", "+3", "12.", ".5", "12..5", "abc", "12 cm", "٣"] {
            XCTAssertNil(parseMobilityInput(text: text, test: .ankleLunge, locale: us), text)
        }
    }

    func testInputValidatedAgainstTestScale() {
        let us = Locale(identifier: "en_US")
        XCTAssertEqual(parseMobilityInput(text: "50", test: .ankleLunge, locale: us), 50.0)
        XCTAssertNil(parseMobilityInput(text: "50.1", test: .ankleLunge, locale: us))
        XCTAssertEqual(parseMobilityInput(text: "180", test: .shoulderFlexion, locale: us), 180.0)
        XCTAssertNil(parseMobilityInput(text: "180.5", test: .shoulderFlexion, locale: us))
        XCTAssertEqual(parseMobilityInput(text: "0.5", test: .hipFlexion, locale: us), 0.5)
    }

    func testZeroParsesAsMeasurementNeverAsMissing() {
        let us = Locale(identifier: "en_US")
        let zero = parseMobilityInput(text: "0", test: .ankleLunge, locale: us)
        XCTAssertNotNil(zero)
        XCTAssertEqual(zero, 0.0)
        XCTAssertNil(parseMobilityInput(text: "", test: .ankleLunge, locale: us))
    }
}
