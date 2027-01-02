import XCTest
@testable import OpenJumpCore

/// Port of `JumpTemporalSensitivityTest.kt` adapted to the closed-spec Swift
/// API: perturbations come from the draft's own event neighbors (there is no
/// separate neighborhood collection), and `TemporalJumpDraft.validate()`
/// additionally enforces strict frame ordering at the source boundaries.
final class JumpTemporalSensitivityTests: XCTestCase {
    private struct EventSpec {
        let kind: JumpEventKind
        let frameIndex: Int
        let ptsUs: Int64
        let previousPtsUs: Int64?
        let nextPtsUs: Int64?
    }

    private func draft(
        _ protocolKey: SavedProtocol,
        originUs: Int64 = 0,
        frameCount: Int = 100,
        side: String? = nil,
        dropHeightCm: Double? = nil,
        temporalState: JumpTemporalState = .realtimeDeclared,
        specs: [EventSpec]
    ) -> TemporalJumpDraft {
        TemporalJumpDraft(
            sessionKey: "sensitivity-test",
            ownerID: UUID(),
            protocolKey: protocolKey,
            side: side,
            dropHeightCm: dropHeightCm,
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000),
            notes: nil,
            source: .files,
            sourceFrameCount: frameCount,
            sourceOriginUs: originUs,
            temporalState: temporalState,
            events: specs.map {
                JumpEventMark(
                    kind: $0.kind,
                    frameIndex: $0.frameIndex,
                    ptsUs: $0.ptsUs,
                    previousPtsUs: $0.previousPtsUs,
                    nextPtsUs: $0.nextPtsUs
                )
            }
        )
    }

    private func perturbationKeys(_ result: TemporalSensitivityResult) -> Set<String> {
        Set(result.validVariants.map { "\($0.eventKind.rawValue)/\($0.shift.rawValue)/\($0.toPtsUs)" })
    }

    private func range(_ result: TemporalSensitivityResult, _ key: String) -> TemporalMetricRange? {
        result.ranges.first { $0.key == key }
    }

    private func contributorKinds(_ range: TemporalMetricRange) -> Set<JumpEventKind> {
        Set(range.contributingVariants.map(\.eventKind))
    }

    func testVFRNeighborsProduceAsymmetricRangeWithoutCombiningPerturbations() throws {
        // Kotlin `vfr neighbors produce an asymmetric range...`: takeoff
        // neighbors 350k/570k and landing neighbors 1050k/1430k around a
        // 500k→1200k flight. Frames are spaced so strict frame ordering in
        // the Swift draft contract also holds.
        let optionalResult = JumpTemporalSensitivity.compute(draft: draft(.sj, specs: [
            EventSpec(kind: .takeoff, frameIndex: 10, ptsUs: 500_000, previousPtsUs: 350_000, nextPtsUs: 570_000),
            EventSpec(kind: .landing, frameIndex: 20, ptsUs: 1_200_000, previousPtsUs: 1_050_000, nextPtsUs: 1_430_000),
        ]))

        let result = try XCTUnwrap(optionalResult)
        XCTAssertEqual(result.protocolKey, .sj)
        XCTAssertEqual(result.validVariants.count, 4)
        XCTAssertEqual(perturbationKeys(result), [
            "TAKEOFF/previous/350000", "TAKEOFF/next/570000",
            "LANDING/previous/1050000", "LANDING/next/1430000",
        ])
        let flight = try XCTUnwrap(range(result, "FLIGHT_TIME_MS"))
        XCTAssertEqual(flight.base, 700, accuracy: 1e-9)
        XCTAssertEqual(flight.minimum, 550, accuracy: 1e-9)
        XCTAssertEqual(flight.maximum, 930, accuracy: 1e-9)
        XCTAssertTrue(flight.minimum < flight.base && flight.base < flight.maximum)
        XCTAssertEqual(flight.contributingVariants.map(\.toPtsUs), [1_050_000, 1_430_000])
    }

    func testInvalidOrderAndSubFiftyMillisecondFlightAreDiscarded() throws {
        let optionalResult = JumpTemporalSensitivity.compute(draft: draft(.sj, specs: [
            EventSpec(kind: .takeoff, frameIndex: 10, ptsUs: 500_000, previousPtsUs: 100_000, nextPtsUs: 560_000),
            EventSpec(kind: .landing, frameIndex: 20, ptsUs: 600_000, previousPtsUs: 400_000, nextPtsUs: 650_000),
        ]))

        let result = try XCTUnwrap(optionalResult)
        XCTAssertEqual(perturbationKeys(result), ["TAKEOFF/previous/100000", "LANDING/next/650000"])
        XCTAssertFalse(perturbationKeys(result).contains("TAKEOFF/next/560000")) // flight 40 ms
        XCTAssertFalse(perturbationKeys(result).contains("LANDING/previous/400000")) // before takeoff
        let flight = try XCTUnwrap(range(result, "FLIGHT_TIME_MS"))
        XCTAssertEqual(flight.minimum, 100, accuracy: 1e-9)
        XCTAssertEqual(flight.maximum, 500, accuracy: 1e-9)
    }

    func testCMJMetricDependenciesFollowEventSemantics() throws {
        let optionalResult = JumpTemporalSensitivity.compute(draft: draft(.cmj, originUs: 50_000, specs: [
            EventSpec(kind: .movementStart, frameIndex: 1, ptsUs: 100_000, previousPtsUs: 50_000, nextPtsUs: 150_000),
            EventSpec(kind: .takeoff, frameIndex: 10, ptsUs: 700_000, previousPtsUs: 650_000, nextPtsUs: 750_000),
            EventSpec(kind: .landing, frameIndex: 20, ptsUs: 1_300_000, previousPtsUs: 1_250_000, nextPtsUs: 1_350_000),
        ]))

        let result = try XCTUnwrap(optionalResult)
        XCTAssertEqual(result.validVariants.count, 6)
        XCTAssertEqual(Set(result.ranges.map(\.key)), [
            "HEIGHT_CM", "FLIGHT_TIME_MS", "TAKEOFF_VELOCITY_MPS", "TIME_TO_TAKEOFF_MS", "RSI_MOD",
        ])
        // Height/flight only move with takeoff+landing; time-to-takeoff only
        // with movement start+takeoff. No estimate/distance/asymmetry keys.
        XCTAssertEqual(contributorKinds(try XCTUnwrap(range(result, "HEIGHT_CM"))), [.takeoff, .landing])
        XCTAssertEqual(contributorKinds(try XCTUnwrap(range(result, "TIME_TO_TAKEOFF_MS"))), [.movementStart, .takeoff])
        let rsiMod = try XCTUnwrap(range(result, "RSI_MOD"))
        XCTAssertTrue(rsiMod.minimum < rsiMod.base && rsiMod.base < rsiMod.maximum)
        XCTAssertTrue(result.ranges.allSatisfy { !$0.key.hasPrefix("ESTIMATED_") && !$0.key.hasPrefix("DISTANCE") })
    }

    func testDropJumpContactOnlyPerturbationsPublishOnlyContactDependentMetrics() throws {
        // Takeoff/landing neighbors are crafted so every takeoff/landing
        // variant is invalid (ordering or <50 ms flight), leaving only the
        // initial-contact variants — the Swift analogue of the Kotlin
        // contact-only neighborhood case.
        let optionalResult = JumpTemporalSensitivity.compute(
            draft: draft(.dropJump,
            originUs: 50_000,
            dropHeightCm: 40.0,
            specs: [
                EventSpec(kind: .initialContact, frameIndex: 1, ptsUs: 100_000, previousPtsUs: 50_000, nextPtsUs: 150_000),
                EventSpec(kind: .takeoff, frameIndex: 10, ptsUs: 300_000, previousPtsUs: 50_000, nextPtsUs: 880_000),
                EventSpec(kind: .landing, frameIndex: 99, ptsUs: 900_000, previousPtsUs: 250_000, nextPtsUs: nil),
            ]
        ))

        let result = try XCTUnwrap(optionalResult)
        XCTAssertEqual(Set(result.ranges.map(\.key)), ["RSI", "CONTACT_TIME_MS"])
        XCTAssertEqual(
            Set(result.validVariants.map(\.eventKind)), [.initialContact]
        )
        XCTAssertEqual(
            contributorKinds(try XCTUnwrap(range(result, "CONTACT_TIME_MS"))), [.initialContact]
        )
    }

    func testBorderEventsHaveNoPreviousOrNextVariant() throws {
        // Both source borders must be covered: an event at frame 0 has no
        // previous variant, and an event at the last frame has no next
        // variant, while the inward variants still produce ranges.
        let optionalResult = JumpTemporalSensitivity.compute(draft: draft(.cmj, originUs: 100_000, specs: [
            EventSpec(kind: .movementStart, frameIndex: 0, ptsUs: 100_000, previousPtsUs: nil, nextPtsUs: 150_000),
            EventSpec(kind: .takeoff, frameIndex: 10, ptsUs: 700_000, previousPtsUs: 650_000, nextPtsUs: 750_000),
            EventSpec(kind: .landing, frameIndex: 99, ptsUs: 1_300_000, previousPtsUs: 1_250_000, nextPtsUs: nil),
        ]))

        let result = try XCTUnwrap(optionalResult)
        let keys = perturbationKeys(result)
        XCTAssertFalse(keys.contains { $0.hasPrefix("MOVEMENT_START/previous") })
        XCTAssertFalse(keys.contains { $0.hasPrefix("LANDING/next") })
        XCTAssertTrue(keys.contains("MOVEMENT_START/next/150000"))
        XCTAssertTrue(keys.contains("LANDING/previous/1250000"))
        XCTAssertFalse(result.ranges.isEmpty)
    }

    func testEverySupportedProtocolPublishesRangesWithoutEstimates() throws {
        let countermovementSpecs = [
            EventSpec(kind: .movementStart, frameIndex: 10, ptsUs: 100_000, previousPtsUs: 0, nextPtsUs: 200_000),
            EventSpec(kind: .takeoff, frameIndex: 20, ptsUs: 600_000, previousPtsUs: 500_000, nextPtsUs: 700_000),
            EventSpec(kind: .landing, frameIndex: 30, ptsUs: 1_100_000, previousPtsUs: 1_000_000, nextPtsUs: 1_200_000),
        ]
        for (protocolKey, side) in [
            (SavedProtocol.cmj, nil as String?), (.abalakov, nil), (.unilateral, "RIGHT"),
        ] {
            let optionalResult = JumpTemporalSensitivity.compute(
                draft: draft(protocolKey, side: side, specs: countermovementSpecs
            ))
            let result = try XCTUnwrap(optionalResult)
            XCTAssertEqual(result.protocolKey, protocolKey)
            XCTAssertTrue(result.ranges.allSatisfy { !$0.key.hasPrefix("ESTIMATED_") && !$0.key.hasPrefix("RELATIVE_") })
        }

        let sj = try XCTUnwrap(JumpTemporalSensitivity.compute(draft: draft(.sj, specs: [
            EventSpec(kind: .takeoff, frameIndex: 10, ptsUs: 500_000, previousPtsUs: 400_000, nextPtsUs: 600_000),
            EventSpec(kind: .landing, frameIndex: 20, ptsUs: 1_200_000, previousPtsUs: 1_100_000, nextPtsUs: 1_300_000),
        ])))
        XCTAssertEqual(contributorKinds(try XCTUnwrap(range(sj, "HEIGHT_CM"))), [.takeoff, .landing])

        let drop = try XCTUnwrap(JumpTemporalSensitivity.compute(
            draft: draft(.dropJump,
            dropHeightCm: 40.0,
            specs: [
                EventSpec(kind: .initialContact, frameIndex: 10, ptsUs: 100_000, previousPtsUs: 0, nextPtsUs: 200_000),
                EventSpec(kind: .takeoff, frameIndex: 20, ptsUs: 300_000, previousPtsUs: 200_000, nextPtsUs: 400_000),
                EventSpec(kind: .landing, frameIndex: 30, ptsUs: 900_000, previousPtsUs: 800_000, nextPtsUs: 1_000_000),
            ]
        )))
        XCTAssertEqual(
            contributorKinds(try XCTUnwrap(range(drop, "CONTACT_TIME_MS"))),
            [.initialContact, .takeoff]
        )
    }

    func testInvalidOrUnsupportedDraftsReturnNil() {
        // Realtime not declared → draft.validate() fails closed.
        XCTAssertNil(JumpTemporalSensitivity.compute(draft: draft(.sj, temporalState: .unknown, specs: [
            EventSpec(kind: .takeoff, frameIndex: 10, ptsUs: 500_000, previousPtsUs: 400_000, nextPtsUs: 600_000),
            EventSpec(kind: .landing, frameIndex: 20, ptsUs: 1_200_000, previousPtsUs: 1_100_000, nextPtsUs: 1_300_000),
        ])))
        // Unsupported temporal protocol.
        XCTAssertNil(JumpTemporalSensitivity.compute(draft: draft(.horizontal, frameCount: 10, specs: [
            EventSpec(kind: .takeoff, frameIndex: 1, ptsUs: 500_000, previousPtsUs: 400_000, nextPtsUs: 600_000),
        ])))
        // (The two-event CMJ case is valid since Slice 2A; see
        // testTwoEventCountermovementSensitivityUsesOnlyFlightMetrics.)
    }

    func testTwoEventCountermovementSensitivityUsesOnlyFlightMetrics() throws {
        // Slice 2A: a CMJ draft without movement start is a first-class
        // two-event draft. Sensitivity publishes flight ranges only.
        for protocolKey in [SavedProtocol.cmj, .abalakov, .unilateral] {
            let result = try XCTUnwrap(JumpTemporalSensitivity.compute(draft: draft(
                protocolKey,
                side: protocolKey == .unilateral ? "RIGHT" : nil,
                specs: [
                    EventSpec(kind: .takeoff, frameIndex: 10, ptsUs: 700_000, previousPtsUs: 650_000, nextPtsUs: 750_000),
                    EventSpec(kind: .landing, frameIndex: 20, ptsUs: 1_300_000, previousPtsUs: 1_250_000, nextPtsUs: 1_350_000),
                ]
            )))
            XCTAssertEqual(Set(result.ranges.map(\.key)), ["HEIGHT_CM", "FLIGHT_TIME_MS", "TAKEOFF_VELOCITY_MPS"])
            XCTAssertNil(range(result, "TIME_TO_TAKEOFF_MS"))
            XCTAssertNil(range(result, "RSI_MOD"))
            XCTAssertTrue(result.validVariants.allSatisfy { $0.eventKind == .takeoff || $0.eventKind == .landing })
        }
    }

    func testNoValidVariantReturnsNil() {
        // Takeoff-next leaves a 10 ms flight; landing-previous lands before
        // takeoff. Nothing valid remains.
        XCTAssertNil(JumpTemporalSensitivity.compute(
            draft: draft(.sj,
            originUs: 500_000,
            frameCount: 6,
            specs: [
                EventSpec(kind: .takeoff, frameIndex: 0, ptsUs: 500_000, previousPtsUs: nil, nextPtsUs: 590_000),
                EventSpec(kind: .landing, frameIndex: 5, ptsUs: 600_000, previousPtsUs: 400_000, nextPtsUs: nil),
            ]
        )))
    }

    func testResultIsNumericallyStableAcrossRepeatedComputation() {
        let draft = draft(.cmj, originUs: 50_000, specs: [
            EventSpec(kind: .movementStart, frameIndex: 1, ptsUs: 100_000, previousPtsUs: 50_000, nextPtsUs: 150_000),
            EventSpec(kind: .takeoff, frameIndex: 10, ptsUs: 700_000, previousPtsUs: 650_000, nextPtsUs: 750_000),
            EventSpec(kind: .landing, frameIndex: 20, ptsUs: 1_300_000, previousPtsUs: 1_250_000, nextPtsUs: 1_350_000),
        ])
        let first = JumpTemporalSensitivity.compute(draft: draft)
        let second = JumpTemporalSensitivity.compute(draft: draft)
        XCTAssertNotNil(first)
        XCTAssertEqual(first, second)
        XCTAssertTrue(first?.ranges.allSatisfy {
            $0.base.isFinite && $0.minimum.isFinite && $0.maximum.isFinite && $0.minimum < $0.maximum
        } ?? false)
    }
}

