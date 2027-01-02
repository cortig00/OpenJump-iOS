import XCTest
@testable import OpenJumpCore

final class JumpPhaseTimelineTests: XCTestCase {
    private func mark(_ kind: JumpEventKind, _ ptsUs: Int64, frame: Int = 0) -> JumpEventMark {
        JumpEventMark(kind: kind, frameIndex: frame, ptsUs: ptsUs, previousPtsUs: nil, nextPtsUs: nil)
    }

    func testCountermovementWithMovementStartShowsPreparationAndFlight() throws {
        let timeline = try XCTUnwrap(JumpPhaseTimeline.make(
            protocolKey: .cmj,
            events: [
                mark(.movementStart, 100_000, frame: 10),
                mark(.takeoff, 380_000, frame: 48),
                mark(.landing, 980_000, frame: 84),
            ]
        ))
        XCTAssertTrue(timeline.isDisplayable)
        XCTAssertEqual(timeline.segments.map(\.kind), [.preparation, .flight])
        XCTAssertEqual(timeline.segments.map(\.durationUs), [280_000, 600_000])
        XCTAssertEqual(timeline.totalDurationUs, 880_000)
    }

    func testCountermovementWithoutMovementStartIsSingleFlightPhase() throws {
        let timeline = try XCTUnwrap(JumpPhaseTimeline.make(
            protocolKey: .cmj,
            events: [
                mark(.takeoff, 200_000, frame: 20),
                mark(.landing, 800_000, frame: 60),
            ]
        ))
        XCTAssertFalse(timeline.isDisplayable)
        XCTAssertEqual(timeline.segments.map(\.kind), [.flight])
        XCTAssertEqual(timeline.segments.map(\.durationUs), [600_000])
        XCTAssertEqual(timeline.totalDurationUs, 600_000)
    }

    func testCountermovementWithoutMovementStartIgnoresUnrelatedOptionalMarkRules() throws {
        let timeline = try XCTUnwrap(JumpPhaseTimeline.make(
            protocolKey: .cmj,
            events: [
                mark(.takeoff, 0, frame: 0),
                mark(.landing, 1, frame: 1),
            ]
        ))
        XCTAssertEqual(timeline.segments.map(\.kind), [.flight])
        XCTAssertEqual(timeline.totalDurationUs, 1)
        XCTAssertFalse(timeline.isDisplayable)
    }

    func testAbalakovAndUnilateralWithMovementStartIncludePreparation() throws {
        for protocolKey in [SavedProtocol.abalakov, .unilateral] {
            let timeline = try XCTUnwrap(JumpPhaseTimeline.make(
                protocolKey: protocolKey,
                events: [
                    mark(.movementStart, 50_000),
                    mark(.takeoff, 250_000),
                    mark(.landing, 650_000),
                ]
            ))
            XCTAssertEqual(timeline.segments.map(\.kind), [.preparation, .flight], "\(protocolKey)")
            XCTAssertEqual(timeline.segments.map(\.durationUs), [200_000, 400_000], "\(protocolKey)")
            XCTAssertEqual(timeline.totalDurationUs, 600_000, "\(protocolKey)")
        }
    }

    func testSquatJumpIsSingleFlightPhaseAndHidden() throws {
        let timeline = try XCTUnwrap(JumpPhaseTimeline.make(
            protocolKey: .sj,
            events: [
                mark(.takeoff, 120_000),
                mark(.landing, 620_000),
            ]
        ))
        XCTAssertFalse(timeline.isDisplayable)
        XCTAssertEqual(timeline.segments.map(\.kind), [.flight])
        XCTAssertEqual(timeline.segments.map(\.durationUs), [500_000])
        XCTAssertEqual(timeline.totalDurationUs, 500_000)
    }

    func testDropJumpShowsContactAndFlight() throws {
        let timeline = try XCTUnwrap(JumpPhaseTimeline.make(
            protocolKey: .dropJump,
            events: [
                mark(.initialContact, 100_000, frame: 12),
                mark(.takeoff, 250_000, frame: 18),
                mark(.landing, 650_000, frame: 42),
            ]
        ))
        XCTAssertTrue(timeline.isDisplayable)
        XCTAssertEqual(timeline.segments.map(\.kind), [.contact, .flight])
        XCTAssertEqual(timeline.segments.map(\.durationUs), [150_000, 400_000])
        XCTAssertEqual(timeline.totalDurationUs, 550_000)
    }

    func testUnsupportedProtocolsReturnNil() {
        XCTAssertNil(JumpPhaseTimeline.make(protocolKey: .horizontal, events: []))
        XCTAssertNil(JumpPhaseTimeline.make(protocolKey: .asymmetry, events: []))
    }

    func testMissingRequiredMarksReturnNil() {
        XCTAssertNil(JumpPhaseTimeline.make(protocolKey: .cmj, events: [mark(.takeoff, 100_000)]))
        XCTAssertNil(JumpPhaseTimeline.make(protocolKey: .cmj, events: [mark(.landing, 100_000)]))
        XCTAssertNil(JumpPhaseTimeline.make(protocolKey: .sj, events: [mark(.takeoff, 100_000)]))
        XCTAssertNil(JumpPhaseTimeline.make(protocolKey: .dropJump, events: [
            mark(.takeoff, 100_000), mark(.landing, 500_000),
        ]))
        XCTAssertNil(JumpPhaseTimeline.make(protocolKey: .dropJump, events: [
            mark(.initialContact, 50_000), mark(.takeoff, 100_000),
        ]))
    }

    func testInvalidTimestampOrderAndDuplicatesReturnNil() {
        XCTAssertNil(JumpPhaseTimeline.make(protocolKey: .cmj, events: [
            mark(.takeoff, 300_000), mark(.landing, 300_000),
        ]))
        XCTAssertNil(JumpPhaseTimeline.make(protocolKey: .cmj, events: [
            mark(.takeoff, 400_000), mark(.landing, 300_000),
        ]))
        XCTAssertNil(JumpPhaseTimeline.make(protocolKey: .cmj, events: [
            mark(.movementStart, 350_000), mark(.takeoff, 300_000), mark(.landing, 500_000),
        ]))
        XCTAssertNil(JumpPhaseTimeline.make(protocolKey: .cmj, events: [
            mark(.takeoff, 100_000), mark(.takeoff, 200_000), mark(.landing, 500_000),
        ]))
        XCTAssertNil(JumpPhaseTimeline.make(protocolKey: .cmj, events: [
            mark(.takeoff, -1), mark(.landing, 500_000),
        ]))
    }

    func testMaximumOrderedRangeIsAcceptedWithoutOverflow() throws {
        let timeline = try XCTUnwrap(JumpPhaseTimeline.make(protocolKey: .dropJump, events: [
            mark(.initialContact, 0), mark(.takeoff, Int64.max - 1), mark(.landing, Int64.max),
        ]))
        XCTAssertEqual(timeline.segments.map(\.durationUs), [Int64.max - 1, 1])
        XCTAssertEqual(timeline.totalDurationUs, Int64.max)
    }

    func testTimelineDoesNotRequireFrameIndicesToBeMonotonicWhenPtsAreOrdered() throws {
        // Saved marks validate frame ordering earlier; this pure display helper
        // only relies on PTS ordering and never fabricates durations from frames.
        let timeline = try XCTUnwrap(JumpPhaseTimeline.make(
            protocolKey: .dropJump,
            events: [
                mark(.initialContact, 0, frame: 5),
                mark(.takeoff, 100_000, frame: 5),
                mark(.landing, 500_000, frame: 5),
            ]
        ))
        XCTAssertEqual(timeline.segments.map(\.durationUs), [100_000, 400_000])
    }
}
