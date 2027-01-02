import XCTest
@testable import OpenJumpCore

final class PersonalRecordFeedbackTests: XCTestCase {
    private let owner = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let other = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func jump(
        _ id: Int,
        owner: UUID? = nil,
        protocolKey: SavedProtocol = .cmj,
        side: String? = nil,
        drop: Double? = nil,
        at offset: TimeInterval,
        height: Double,
        metricKey: String = "HEIGHT_CM",
        unit: String = "CENTIMETER"
    ) throws -> SavedMeasurement {
        let id = UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", id))!
        let metrics = [
            try SavedMetric(key: metricKey, unit: unit, value: height, ordinal: 0),
            try SavedMetric(key: "FLIGHT_TIME_MS", unit: "MILLISECOND", value: 400 + Double(id.hashValue % 10), ordinal: 1),
        ]
        return try SavedMeasurement(
            id: id, sessionKey: "s-\(id)", ownerID: owner ?? self.owner,
            protocolKey: protocolKey, side: side, dropHeightCm: drop,
            recordedAt: base.addingTimeInterval(offset), metrics: metrics
        )
    }

    func testFirstRecordThenStrictImprovementAndTie() throws {
        let first = try jump(1, at: 0, height: 40)
        let none = try PersonalRecordEvaluator.feedback(for: first, among: [first])
        let firstFeedback = try XCTUnwrap(none)
        XCTAssertTrue(firstFeedback.isFirstRecord)
        XCTAssertNil(firstFeedback.previousBest)
        XCTAssertNil(firstFeedback.improvement)
        XCTAssertEqual(firstFeedback.value, 40)
        XCTAssertEqual(firstFeedback.metricKey, "HEIGHT_CM")
        XCTAssertEqual(firstFeedback.unit, "CENTIMETER")

        let second = try jump(2, at: 60, height: 40) // tie: not a new record
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: second, among: [first, second]))

        let third = try jump(3, at: 120, height: 41.5)
        let thirdFeedback = try XCTUnwrap(PersonalRecordEvaluator.feedback(
            for: third, among: [first, second, third]
        ))
        XCTAssertFalse(thirdFeedback.isFirstRecord)
        XCTAssertEqual(thirdFeedback.previousBest, 40)
        XCTAssertEqual(thirdFeedback.improvement ?? .nan, 1.5, accuracy: 1e-9)

        let lower = try jump(4, at: 180, height: 41.5) // equals current best, not >
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: lower, among: [first, second, third, lower]))
        let lower2 = try jump(5, at: 240, height: 39)
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: lower2, among: [first, second, third, lower2]))
    }

    func testPreviousBestIsMaximumOfEarlierEligibleRowsOnly() throws {
        let a = try jump(1, at: 0, height: 50)
        let b = try jump(2, at: 10, height: 42)
        let c = try jump(3, at: 20, height: 51)
        let feedback = try XCTUnwrap(PersonalRecordEvaluator.feedback(for: c, among: [a, b, c]))
        XCTAssertEqual(feedback.previousBest, 50)
        // Later rows never affect the historical record decision for c.
        let later = try jump(4, at: 30, height: 80)
        let cAgain = try XCTUnwrap(PersonalRecordEvaluator.feedback(for: c, among: [a, b, c, later]))
        XCTAssertEqual(cAgain.previousBest, 50)
        XCTAssertEqual(cAgain.value, 51)
    }

    func testSeriesSeparatesOwnerSideDropHeightAndHorizontalDistance() throws {
        let cmj = try jump(1, at: 0, height: 40)
        // Other owner's 100 cm best is ignored.
        let otherBest = try jump(2, owner: other, at: 1, height: 100)
        let candidate = try jump(3, at: 2, height: 45)
        let feedback = try XCTUnwrap(PersonalRecordEvaluator.feedback(
            for: candidate, among: [cmj, otherBest, candidate]
        ))
        XCTAssertEqual(feedback.previousBest, 40)
        XCTAssertEqual(feedback.ownerID, owner)

        // Unilateral left/right are independent series.
        let left = try jump(10, protocolKey: .unilateral, side: "LEFT", at: 10, height: 200)
        let right = try jump(11, protocolKey: .unilateral, side: "RIGHT", at: 11, height: 210)
        let leftFeedback = try XCTUnwrap(PersonalRecordEvaluator.feedback(
            for: left, among: [left, right]
        ))
        XCTAssertTrue(leftFeedback.isFirstRecord)
        let rightFeedback = try XCTUnwrap(PersonalRecordEvaluator.feedback(
            for: right, among: [left, right]
        ))
        XCTAssertTrue(rightFeedback.isFirstRecord)
        XCTAssertEqual(rightFeedback.side, "RIGHT")

        // Drop jump series includes the box height.
        let dj30a = try jump(20, protocolKey: .dropJump, drop: 30, at: 20, height: 2.2, metricKey: "RSI", unit: "METER_PER_SECOND")
        let dj30b = try jump(21, protocolKey: .dropJump, drop: 30, at: 21, height: 2.3, metricKey: "RSI", unit: "METER_PER_SECOND")
        let dj40 = try jump(22, protocolKey: .dropJump, drop: 40, at: 22, height: 1.5, metricKey: "RSI", unit: "METER_PER_SECOND")
        let dj30Feedback = try XCTUnwrap(PersonalRecordEvaluator.feedback(
            for: dj30b, among: [dj30a, dj30b, dj40]
        ))
        XCTAssertEqual(dj30Feedback.previousBest, 2.2)
        XCTAssertEqual(dj30Feedback.dropHeightCm, 30)
        let dj40Feedback = try XCTUnwrap(PersonalRecordEvaluator.feedback(
            for: dj40, among: [dj30a, dj30b, dj40]
        ))
        XCTAssertTrue(dj40Feedback.isFirstRecord, "RSI at 40 cm is a distinct series")

        // Horizontal jump uses DISTANCE_M/METER and its own distance series.
        let horizontal = try jump(
            30, protocolKey: .horizontal, at: 30, height: 5.2,
            metricKey: "DISTANCE_M", unit: "METER"
        )
        let horizontalFeedback = try XCTUnwrap(PersonalRecordEvaluator.feedback(
            for: horizontal, among: [horizontal]
        ))
        XCTAssertEqual(horizontalFeedback.metricKey, "DISTANCE_M")
        XCTAssertEqual(horizontalFeedback.unit, "METER")
        XCTAssertEqual(horizontalFeedback.value, 5.2)
        XCTAssertTrue(horizontalFeedback.isFirstRecord)
        // A CMJ height row never competes with the horizontal distance series.
        let horizontalAgain = try jump(
            31, protocolKey: .horizontal, at: 31, height: 5.3,
            metricKey: "DISTANCE_M", unit: "METER"
        )
        let horizontalImproved = try XCTUnwrap(PersonalRecordEvaluator.feedback(
            for: horizontalAgain, among: [horizontal, horizontalAgain]
        ))
        XCTAssertEqual(horizontalImproved.previousBest, 5.2)

        // Wrong primary key/unit is ineligible, even on a valid protocol.
        let wrongUnit = try jump(32, at: 32, height: 60, metricKey: "HEIGHT_CM", unit: "METER")
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: wrongUnit, among: [wrongUnit]))
        let wrongKey = try jump(33, at: 33, height: 60, metricKey: "JUMP_HEIGHT", unit: "CENTIMETER")
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: wrongKey, among: [wrongKey]))
    }

    func testNormalizedSeriesFieldsDoNotLeakStraySideOrDropHeight() throws {
        // CMJ rows ignore drop height; a stray drop field must not appear as
        // part of the feedback series description.
        let metric = [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 44, ordinal: 0)]
        let strayDrop = try SavedMeasurement(
            id: UUID(uuidString: "00000000-0000-4000-8000-0000000000B1")!,
            sessionKey: "stray-drop", ownerID: owner, protocolKey: .cmj,
            side: nil, dropHeightCm: 30, recordedAt: base, metrics: metric
        )
        let feedback = try XCTUnwrap(PersonalRecordEvaluator.feedback(for: strayDrop, previousBest: nil))
        XCTAssertNil(feedback.dropHeightCm, "CMJ series has no drop height")
        XCTAssertNil(feedback.side)
        XCTAssertEqual(feedback.metricKey, "HEIGHT_CM")

        // Horizontal distance similarly drops stray drop height.
        let horiz = try SavedMeasurement(
            id: UUID(uuidString: "00000000-0000-4000-8000-0000000000B2")!,
            sessionKey: "stray-horiz", ownerID: owner, protocolKey: .horizontal,
            side: nil, dropHeightCm: 20, recordedAt: base,
            metrics: [try SavedMetric(key: "DISTANCE_M", unit: "METER", value: 4.5, ordinal: 0)]
        )
        let horizFeedback = try XCTUnwrap(PersonalRecordEvaluator.feedback(for: horiz, previousBest: nil))
        XCTAssertNil(horizFeedback.dropHeightCm)
    }

    func testPreviousBestOverloadEnforcesStrictImprovementAndFinitePrevious() throws {
        let measure = try jump(1, at: 0, height: 45)
        let first = try XCTUnwrap(PersonalRecordEvaluator.feedback(for: measure, previousBest: nil))
        XCTAssertTrue(first.isFirstRecord)
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: measure, previousBest: 45), "tie is not a record")
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: measure, previousBest: 46))
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: measure, previousBest: .nan))
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: measure, previousBest: .infinity))
        let improved = try XCTUnwrap(PersonalRecordEvaluator.feedback(for: measure, previousBest: 44.5))
        XCTAssertEqual(improved.previousBest, 44.5)
        XCTAssertEqual(improved.improvement ?? .nan, 0.5, accuracy: 1e-9)
        // Ineligible rows still return nil regardless of previousBest.
        let asymmetry = try jump(2, protocolKey: .asymmetry, at: 1, height: 10)
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: asymmetry, previousBest: nil))
        let unowned = try SavedMeasurement(
            id: UUID(uuidString: "00000000-0000-4000-8000-0000000000B3")!,
            sessionKey: "u", ownerID: nil, protocolKey: .cmj, recordedAt: base,
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 60, ordinal: 0)]
        )
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: unowned, previousBest: nil))
    }

    func testUnownedIneligibleAndInvalidValuesNeverProduceFeedback() throws {
        // Unassigned measurements never produce athlete-scoped PR feedback.
        let unowned = try SavedMeasurement(
            id: UUID(uuidString: "00000000-0000-4000-8000-0000000000A1")!,
            sessionKey: "u", ownerID: nil, protocolKey: .cmj,
            recordedAt: base,
            metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: 60, ordinal: 0)]
        )
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: unowned, among: [unowned]))
        // Even alongside an owned row, unowned rows neither compete nor gain feedback.
        let owned = try jump(2, at: 1, height: 20)
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: unowned, among: [unowned, owned]))
        let ownedFeedback = try XCTUnwrap(PersonalRecordEvaluator.feedback(for: owned, among: [unowned, owned]))
        XCTAssertTrue(ownedFeedback.isFirstRecord, "unowned 60 cm must not set the athlete's bar")

        // Asymmetry has no eligible primary series.
        let asymmetry = try jump(3, protocolKey: .asymmetry, at: 2, height: 12)
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: asymmetry, among: [asymmetry]))

        // Non-positive values are not eligible records (SavedMeasurement itself
        // rejects non-finite metric values, so only zero/negative are testable).
        let zero = try jump(4, at: 3, height: 0)
        let negative = try jump(5, at: 4, height: -3)
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: zero, among: [zero]))
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: negative, among: [negative]))
        // A valid candidate is not displaced by invalid rows in its series.
        let valid = try jump(6, at: 5, height: 2)
        let feedback = try XCTUnwrap(PersonalRecordEvaluator.feedback(
            for: valid, among: [zero, negative, valid]
        ))
        XCTAssertTrue(feedback.isFirstRecord)
    }

    func testOrderingTieUsesUUIDAndDoesNotDependOnInputOrder() throws {
        let sameDate = base
        func row(_ uuid: String, value: Double) throws -> SavedMeasurement {
            try SavedMeasurement(
                id: UUID(uuidString: uuid)!, sessionKey: "s-\(uuid)", ownerID: owner,
                protocolKey: .cmj, recordedAt: sameDate,
                metrics: [try SavedMetric(key: "HEIGHT_CM", unit: "CENTIMETER", value: value, ordinal: 0)]
            )
        }
        // Same timestamp => UUID string order is the tie-breaker:
        // ...0001 (25) -> ...AAAA (30) -> ...BBBB (31) -> ...CCCC (28).
        let first = try row("00000000-0000-4000-8000-000000000001", value: 25)
        let second = try row("AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA", value: 30)
        let third = try row("BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB", value: 31)
        let fourth = try row("CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC", value: 28)
        let all = [first, second, third, fourth]
        let secondFeedback = try XCTUnwrap(PersonalRecordEvaluator.feedback(for: second, among: all))
        XCTAssertEqual(secondFeedback.previousBest, 25)
        let thirdFeedback = try XCTUnwrap(PersonalRecordEvaluator.feedback(for: third, among: all))
        XCTAssertEqual(thirdFeedback.previousBest, 30)
        // 28 is ordered last: it must beat the prior best 31, so it is not a record.
        XCTAssertNil(PersonalRecordEvaluator.feedback(for: fourth, among: all))
        // Reordered input must yield the same result.
        XCTAssertEqual(
            PersonalRecordEvaluator.feedback(for: third, among: [fourth, second, first, third]),
            thirdFeedback
        )
    }
}
