import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif

/// SQLite scalar function `oj_normalize(text)` used by history search.
/// It applies the same case/diacritic folding as `SearchText` to stored
/// session keys, notes and athlete names, so a normalized query can match
/// "José" with "jose" without changing the schema.
private let openJumpSearchNormalizeFunction:
    @convention(c) (OpaquePointer?, Int32, UnsafeMutablePointer<OpaquePointer?>?) -> Void = { context, argc, argv in
        guard let context else { return }
        guard argc == 1, let argv else {
            sqlite3_result_null(context)
            return
        }
        if sqlite3_value_type(argv[0]) == SQLITE_NULL {
            sqlite3_result_null(context)
            return
        }
        guard let cString = sqlite3_value_text(argv[0]) else {
            sqlite3_result_null(context)
            return
        }
        let normalized = SearchText.normalizeForSearch(String(cString: cString))
        normalized.withCString { pointer in
            sqlite3_result_text(context, pointer, -1, sqliteTransient)
        }
    }

/// Registers the deterministic OpenJump search folding function on a
/// connection. Throws instead of silently running with the unregistered
/// function (which would make every search fail).
func registerOpenJumpSQLiteFunctions(_ db: OpaquePointer) throws {
    let result = sqlite3_create_function_v2(
        db,
        "oj_normalize",
        1,
        SQLITE_UTF8 | SQLITE_DETERMINISTIC,
        nil,
        openJumpSearchNormalizeFunction,
        nil,
        nil,
        nil
    )
    guard result == SQLITE_OK else {
        throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
    }
}
