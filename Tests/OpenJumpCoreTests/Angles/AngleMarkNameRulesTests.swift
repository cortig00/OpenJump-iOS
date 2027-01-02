import XCTest
@testable import OpenJumpCore

/// Port of the contract-level cases of `AngleMarkNameRulesTest.kt`.
/// Divergence: the Kotlin file also exercises `AngleAggregateRules`
/// (Room persistence boundary in `data/`), which has no Swift counterpart
/// in Slice 3D; those cases are covered here at the shared contract and
/// editor levels that this slice ports.
final class AngleMarkNameRulesTests: XCTestCase {
    private let maxUnits = AngleMarkNameContract.maxCodeUnits

    func testContractLimitIs4096UTF16CodeUnits() {
        XCTAssertEqual(maxUnits, 4_096)
        XCTAssertTrue(AngleMarkNameContract.fits(String(repeating: "a", count: maxUnits)))
        XCTAssertFalse(AngleMarkNameContract.fits(String(repeating: "a", count: maxUnits + 1)))
        XCTAssertEqual(AngleMarkNameContract.codeUnits(String(repeating: "a", count: maxUnits)), maxUnits)
        XCTAssertEqual(AngleMarkNameContract.codeUnits(String(repeating: "a", count: maxUnits + 1)), maxUnits + 1)
    }

    func testNonASCIILettersCountOneUnitEach() {
        for letter in ["ñ", "á", "ü", "Ω", "文", "ı", "ß"] {
            XCTAssertEqual(AngleMarkNameContract.codeUnits(letter), 1, "\(letter) must count 1 UTF-16 unit")
            XCTAssertTrue(AngleMarkNameContract.fits(String(repeating: letter, count: maxUnits)))
            XCTAssertFalse(AngleMarkNameContract.fits(String(repeating: letter, count: maxUnits + 1)))
        }
    }

    func testEmojiCountsTwoUTF16Units() {
        XCTAssertEqual(AngleMarkNameContract.codeUnits("😀"), 2)
        XCTAssertTrue(AngleMarkNameContract.fits(String(repeating: "😀", count: maxUnits / 2)))
        XCTAssertFalse(AngleMarkNameContract.fits(String(repeating: "😀", count: maxUnits / 2) + "😀"))
        XCTAssertFalse(AngleMarkNameContract.fits(String(repeating: "😀", count: maxUnits / 2) + "a"))
    }

    func testMixedNameAtExactLimit() {
        let base = "Rodilla ñ 😀 Ω "
        let baseUnits = AngleMarkNameContract.codeUnits(base)
        let mixed = String(repeating: base, count: maxUnits / baseUnits)
            + String(repeating: "ñ", count: maxUnits % baseUnits)
        XCTAssertEqual(AngleMarkNameContract.codeUnits(mixed), maxUnits)
        XCTAssertTrue(AngleMarkNameContract.fits(mixed))
        XCTAssertFalse(AngleMarkNameContract.fits(mixed + "x"))
    }

    func testValidNonASCIINamePreservedWithoutTruncationInAngle() throws {
        let name = "Rodilla ñ 😀 Ω 文"
        let angle = try Angle(
            id: AngleId(uncheckedValue: 11),
            name: name,
            colorArgb: 0,
            visible: true,
            markers: AngleMarkers(
                a: AnglePoint(x: 100, y: 100),
                b: AnglePoint(x: 200, y: 200),
                c: AnglePoint(x: 300, y: 100)
            )
        )
        XCTAssertEqual(angle.name, name)
        XCTAssertEqual(AngleMarkNameContract.codeUnits(angle.name), name.utf16.count)
    }
}
