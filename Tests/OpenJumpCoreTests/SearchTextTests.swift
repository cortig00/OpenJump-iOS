import XCTest
@testable import OpenJumpCore

/// SearchText: diacritic/case folding and SQL LIKE escaping (Kotlin
/// `SearchText.kt` parity, including the escape helpers).
final class SearchTextTests: XCTestCase {
    func testNormalizeFoldsDiacriticsAndCase() {
        XCTAssertEqual(SearchText.normalizeForSearch("José"), "jose")
        XCTAssertEqual(SearchText.normalizeForSearch("Crème brûlée"), "creme brulee")
        XCTAssertEqual(SearchText.normalizeForSearch("ÀÉÎÕÜ"), "aeiou")
        XCTAssertEqual(SearchText.normalizeForSearch("Straße"), "strasse")
        XCTAssertEqual(SearchText.normalizeForSearch("  ANA  "), "  ana  ")
    }

    func testNormalizeForSqlLikeSearchEscapesWildcardsAfterFolding() {
        XCTAssertEqual(SearchText.escapeSqlLike("50%_off\\"), "50\\%\\_off\\\\")
        XCTAssertEqual(SearchText.normalizeForSqlLikeSearch("José%"), "jose\\%")
        XCTAssertEqual(SearchText.normalizeForSqlLikeSearch("A_B"), "a\\_b")
        XCTAssertEqual(SearchText.normalizeForSqlLikeSearch("plain"), "plain")
    }
}
