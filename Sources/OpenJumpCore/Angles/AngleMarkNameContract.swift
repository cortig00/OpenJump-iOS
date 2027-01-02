import Foundation

/// Shared contract for manual angle mark names: the SAME limit and unit
/// in the editor, at the persistence boundary and in manual backup.
/// The budget is measured in UTF-16 code units (Swift `utf16.count`,
/// exactly Kotlin `String.length`): ASCII = 1, precomposed non-ASCII
/// BMP = 1, astral characters (emoji) = 2 (surrogate pair), control
/// characters = 1. Names are never truncated by this contract.
public enum AngleMarkNameContract {
    public static let maxCodeUnits = 4_096

    public static func codeUnits(_ name: String) -> Int {
        name.utf16.count
    }

    /// Whether the name fits the contract (emptiness is a separate rule).
    public static func fits(_ name: String) -> Bool {
        codeUnits(name) <= maxCodeUnits
    }
}
