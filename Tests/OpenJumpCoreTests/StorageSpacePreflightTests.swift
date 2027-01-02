import XCTest
@testable import OpenJumpCore

final class StorageSpacePreflightTests: XCTestCase {
    func testDecisionUnknownSufficientInsufficientAndExactBoundary() {
        // Unknown capacity never blocks.
        XCTAssertEqual(
            StorageSpacePreflight.decision(requiredBytes: 1_000, availableBytes: nil, safetyMarginBytes: 100),
            .unknown(requiredBytes: 1_100)
        )
        XCTAssertEqual(
            StorageSpacePreflight.decision(requiredBytes: 1_000, availableBytes: -5, safetyMarginBytes: 100),
            .unknown(requiredBytes: 1_100)
        )
        // Exact boundary (required + margin) is sufficient; one byte less is not.
        XCTAssertEqual(
            StorageSpacePreflight.decision(requiredBytes: 1_000, availableBytes: 1_100, safetyMarginBytes: 100),
            .sufficient(requiredBytes: 1_100, availableBytes: 1_100)
        )
        XCTAssertEqual(
            StorageSpacePreflight.decision(requiredBytes: 1_000, availableBytes: 1_099, safetyMarginBytes: 100),
            .insufficient(requiredBytes: 1_100, availableBytes: 1_099)
        )
        XCTAssertTrue(StorageSpacePreflight.decision(
            requiredBytes: 1_000, availableBytes: 0, safetyMarginBytes: 100
        ).isInsufficient)
        XCTAssertFalse(StorageSpacePreflight.decision(
            requiredBytes: 0, availableBytes: 0, safetyMarginBytes: 0
        ).isInsufficient)
    }

    func testNegativeInputsClampAndSumsSaturate() {
        XCTAssertEqual(
            StorageSpacePreflight.decision(requiredBytes: -50, availableBytes: 100, safetyMarginBytes: -10),
            .sufficient(requiredBytes: 0, availableBytes: 100)
        )
        XCTAssertEqual(StorageSpacePreflight.saturatingAdd(Int64.max - 10, 50), Int64.max)
        XCTAssertEqual(StorageSpacePreflight.saturatingAdd(Int64.min + 10, -50), Int64.min)
        XCTAssertEqual(StorageSpacePreflight.saturatingMultiply(Int64.max / 2, 3), Int64.max)
        XCTAssertEqual(
            StorageSpacePreflight.decision(
                requiredBytes: Int64.max, availableBytes: Int64.max - 1, safetyMarginBytes: 1
            ),
            .insufficient(requiredBytes: Int64.max, availableBytes: Int64.max - 1)
        )
        XCTAssertEqual(
            StorageSpacePreflight.mediaArchiveEstimateBytes(
                payloadBytes: 1_000_000, manifestBytes: 5_000, entryCount: 10, entryOverheadBytes: 100
            ),
            1_006_000
        )
    }

    func testRequireSpaceThrowsOnlyWhenKnownInsufficient() {
        XCTAssertNoThrow(try StorageSpacePreflight.requireSpace(
            requiredBytes: 1_000, availableBytes: nil, safetyMarginBytes: 100
        ))
        XCTAssertNoThrow(try StorageSpacePreflight.requireSpace(
            requiredBytes: 1_000, availableBytes: 1_100, safetyMarginBytes: 100
        ))
        XCTAssertThrowsError(try StorageSpacePreflight.requireSpace(
            requiredBytes: 1_000, availableBytes: 500, safetyMarginBytes: 100
        )) { error in
            XCTAssertEqual(
                error as? StorageSpaceError,
                .insufficientSpace(requiredBytes: 1_100, availableBytes: 500)
            )
            XCTAssertTrue(StorageFailureClassifier.isOutOfSpace(error))
        }
    }

    func testClassifierRecognizesInsufficientSpaceAsStorageFull() {
        let error = StorageSpaceError.insufficientSpace(requiredBytes: 5_000, availableBytes: 10)
        XCTAssertTrue(StorageFailureClassifier.isOutOfSpace(error))
        XCTAssertFalse(StorageFailureClassifier.isOutOfSpace(CocoaError(.fileNoSuchFile)))
    }
}
