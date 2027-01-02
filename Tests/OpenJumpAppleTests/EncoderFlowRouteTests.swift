import XCTest
@testable import OpenJumpApple
@testable import OpenJumpCore

final class EncoderFlowRouteTests: XCTestCase {
    func testDemoLaunchUsesMatchingExerciseAndBundledMovie() {
        let raw = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/OpenJumpApple/Resources/Raw")
        XCTAssertEqual(EncoderDemo.squat.exercise, .squat)
        XCTAssertEqual(EncoderDemo.pullUp.exercise, .pullUp)
        for demo in EncoderDemo.allCases {
            let file = raw.appendingPathComponent(demo.rawValue + ".mp4")
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        }
    }

    private func makeReps(count: Int) -> [EncoderRepetition] {
        (0..<count).map { i in
            EncoderRepetition(
                ordinal: i, startSample: i * 10, endSample: i * 10 + 9,
                eccentricPhase: MovementPhase(direction: .down, startSample: i * 10, endSample: i * 10 + 4),
                concentricPhase: MovementPhase(direction: .up, startSample: i * 10 + 5, endSample: i * 10 + 9),
                quality: .valid, reasons: [], metrics: []
            )
        }
    }

    func testSelectionStateTransitionsAndReconcile() {
        let reps = makeReps(count: 3)
        var selection = EncoderResultSelectionState.initial(repetitions: reps)
        XCTAssertEqual(selection.tab, .summary)
        XCTAssertEqual(selection.selectedOrdinal, 0)

        selection.selectFromList(repetitions: reps, ordinal: 2)
        XCTAssertEqual(selection.tab, .analysis)
        XCTAssertEqual(selection.selectedOrdinal, 2)

        selection.showInVideo(repetitions: reps, ordinal: 1)
        XCTAssertEqual(selection.tab, .video)
        XCTAssertEqual(selection.selectedOrdinal, 1)

        selection.selectInPlace(repetitions: reps, ordinal: 99)
        XCTAssertEqual(selection.selectedOrdinal, 1)

        let shortened = makeReps(count: 1)
        selection.reconcile(repetitions: shortened)
        XCTAssertEqual(selection.selectedOrdinal, 0)

        selection.reconcile(repetitions: [])
        XCTAssertNil(selection.selectedOrdinal)
    }

    func testDefaultSelectionSkipsUncertainLeadingRep() {
        let rep0 = EncoderRepetition(
            ordinal: 0, startSample: 0, endSample: 9,
            eccentricPhase: MovementPhase(direction: .down, startSample: 0, endSample: 4),
            concentricPhase: MovementPhase(direction: .up, startSample: 5, endSample: 9),
            quality: .uncertain, reasons: [], metrics: []
        )
        let rep1 = EncoderRepetition(
            ordinal: 1, startSample: 10, endSample: 19,
            eccentricPhase: MovementPhase(direction: .down, startSample: 10, endSample: 14),
            concentricPhase: MovementPhase(direction: .up, startSample: 15, endSample: 19),
            quality: .valid, reasons: [], metrics: []
        )
        let mixed = [rep0, rep1]
        XCTAssertEqual(EncoderResultSelectionState.initial(repetitions: mixed).selectedOrdinal, 1)

        var reconciled = EncoderResultSelectionState(tab: .analysis, selectedOrdinal: 99)
        reconciled.reconcile(repetitions: mixed)
        XCTAssertEqual(reconciled.selectedOrdinal, 1)

        let rep1Uncertain = EncoderRepetition(
            ordinal: 1, startSample: 10, endSample: 19,
            eccentricPhase: MovementPhase(direction: .down, startSample: 10, endSample: 14),
            concentricPhase: MovementPhase(direction: .up, startSample: 15, endSample: 19),
            quality: .uncertain, reasons: [], metrics: []
        )
        let allUncertain = [rep0, rep1Uncertain]
        XCTAssertEqual(EncoderResultSelectionState.initial(repetitions: allUncertain).selectedOrdinal, 0)
    }
}
