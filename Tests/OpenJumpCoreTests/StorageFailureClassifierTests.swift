import XCTest
@testable import OpenJumpCore

final class StorageFailureClassifierTests: XCTestCase {
    func testClassifiesCocoaPosixSqliteAndUnderlyingOutOfSpace() {
        XCTAssertTrue(StorageFailureClassifier.isOutOfSpace(
            NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        ))
        XCTAssertTrue(StorageFailureClassifier.isOutOfSpace(
            NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        ))
        XCTAssertTrue(StorageFailureClassifier.isOutOfSpace(
            StoreError.sqlite("database or disk is full")
        ))
        XCTAssertTrue(StorageFailureClassifier.isOutOfSpace(
            StoreError.sqlite("SQLITE_FULL: database or disk is full")
        ))
        // Underlying error chain.
        let underlying = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        XCTAssertTrue(StorageFailureClassifier.isOutOfSpace(
            NSError(domain: "OpenJump.Test", code: 1, userInfo: [NSUnderlyingErrorKey: underlying])
        ))
        XCTAssertTrue(StorageFailureClassifier.isOutOfSpace(
            PrivateAngleImageStoreError.totalQuotaExceeded
        ))
        // Description fallback for opaque wrappers.
        XCTAssertTrue(StorageFailureClassifier.isOutOfSpace(
            StoreError.sqlite("No space left on device")
        ))
    }

    func testDoesNotMisclassifyOtherStoreOrFoundationErrors() {
        XCTAssertFalse(StorageFailureClassifier.isOutOfSpace(
            StoreError.sqlite("UNIQUE constraint failed: angle_analysis_frames.image_key")
        ))
        XCTAssertFalse(StorageFailureClassifier.isOutOfSpace(StoreError.inactiveOwner))
        XCTAssertFalse(StorageFailureClassifier.isOutOfSpace(StoreError.notFound))
        XCTAssertFalse(StorageFailureClassifier.isOutOfSpace(
            NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError)
        ))
        XCTAssertFalse(StorageFailureClassifier.isOutOfSpace(
            NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
        ))
        struct Opaque: Error, CustomStringConvertible { var description: String { "quota" } }
        XCTAssertFalse(StorageFailureClassifier.isOutOfSpace(Opaque()))
        XCTAssertFalse(StorageFailureClassifier.isOutOfSpace(
            PrivateAngleImageStoreError.imageTooLarge(byteCount: 1)
        ))
    }
}
