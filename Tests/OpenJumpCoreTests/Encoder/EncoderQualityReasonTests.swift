import XCTest
@testable import OpenJumpCore

final class EncoderQualityReasonTests: XCTestCase {
    private func makeRep(
        ordinal: Int,
        quality: RepetitionQuality,
        reasons: Set<QualityReason>
    ) -> SavedEncoderRepetition {
        SavedEncoderRepetition(
            ordinal: ordinal, startSample: 0, endSample: 10,
            eccentricPhase: MovementPhase(direction: .down, startSample: 0, endSample: 4),
            concentricPhase: MovementPhase(direction: .up, startSample: 5, endSample: 10),
            quality: quality, reasons: reasons,
            metrics: [
                SavedEncoderMetric(key: .mcv, value: 0.5, unit: .meterPerSecond, validity: .valid),
            ]
        )
    }

    func testEveryReasonHasDistinctLocalizationKeyAndStableOrder() {
        let keys = QualityReason.allCases.map(\.localizationKey)
        XCTAssertEqual(Set(keys).count, QualityReason.allCases.count)
        XCTAssertEqual(keys.count, 10)
        for (index, reason) in QualityReason.allCases.enumerated() {
            XCTAssertEqual(reason.displayOrder, index)
            XCTAssertTrue(reason.localizationKey.hasPrefix("encoder.reason."))
        }
        XCTAssertTrue(QualityReason.trackingLost.isStructuralFailure)
        XCTAssertTrue(QualityReason.incompletePhase.isStructuralFailure)
        XCTAssertTrue(QualityReason.unreliableTime.isStructuralFailure)
        XCTAssertFalse(QualityReason.uncertainTracking.isStructuralFailure)
        XCTAssertFalse(QualityReason.lowConfidence.isStructuralFailure)
    }

    func testSortedReasonsAndLocalizationKeys() {
        let rep = makeRep(
            ordinal: 0, quality: .uncertain,
            reasons: [.romOutlier, .lowConfidence, .ptsGap, .uncertainTracking]
        )
        let sorted = EncoderQualityReasonCatalog.sortedReasons(for: rep)
        XCTAssertEqual(
            sorted.map(\.localizationKey),
            [
                "encoder.reason.uncertainTracking",
                "encoder.reason.lowConfidence",
                "encoder.reason.ptsGap",
                "encoder.reason.romOutlier",
            ]
        )
        XCTAssertEqual(EncoderQualityReasonCatalog.localizationKeys(for: rep), sorted.map(\.localizationKey))
        XCTAssertEqual(Set(sorted), rep.reasons)
        XCTAssertTrue(EncoderQualityReasonCatalog.sortedReasons(for: makeRep(ordinal: 1, quality: .valid, reasons: [])).isEmpty)
    }

    func testReasonCountsAndGroupingByQualityClass() {
        let reps = [
            makeRep(ordinal: 0, quality: .valid, reasons: [.romOutlier]),
            makeRep(ordinal: 1, quality: .uncertain, reasons: [.lowConfidence, .uncertainTracking]),
            makeRep(ordinal: 2, quality: .uncertain, reasons: [.lowConfidence]),
            makeRep(ordinal: 3, quality: .invalid, reasons: [.trackingLost, .incompletePhase]),
            makeRep(ordinal: 4, quality: .invalid, reasons: [.trackingLost]),
        ]
        let counts = EncoderQualityReasonCatalog.reasonCounts(for: reps)
        XCTAssertEqual(counts.map(\.reason), [.incompletePhase, .trackingLost, .uncertainTracking, .lowConfidence, .romOutlier])
        XCTAssertEqual(counts.map(\.count), [1, 2, 1, 2, 1])

        let grouped = EncoderQualityReasonCatalog.reasonsByQuality(for: reps)
        XCTAssertEqual(grouped.map(\.quality), [.valid, .uncertain, .invalid])
        XCTAssertEqual(grouped[0].reasons, [.romOutlier])
        XCTAssertEqual(grouped[1].reasons, [.uncertainTracking, .lowConfidence])
        XCTAssertEqual(grouped[2].reasons, [.incompletePhase, .trackingLost])
        XCTAssertTrue(EncoderQualityReasonCatalog.reasonsByQuality(for: []).isEmpty)
    }
}
