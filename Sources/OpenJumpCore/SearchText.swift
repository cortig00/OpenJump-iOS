import Foundation

/// Case- and diacritic-insensitive search normalization. Pure Swift port of
/// the Android `SearchText.kt` helpers: Foundation's `folding` with
/// `.diacriticInsensitive` + `.caseInsensitive` replaces the Kotlin
/// NFD + Mn-strip + ROOT-lowercase pipeline for the Latin/Greek/Cyrillic
/// scripts this app ships (behavior is identical for those).
public enum SearchText {
    /// Normalizes free text for case- and accent-insensitive matching.
    public static func normalizeForSearch(
        _ text: String,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: locale)
    }

    /// Escapes SQL LIKE wildcards (`\`, `%`, `_`) so user search input is
    /// matched literally with `ESCAPE '\'`.
    public static func escapeSqlLike(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    /// Normalizes and escapes a user search term for SQLite
    /// `LIKE '%' || ? || '%' ESCAPE '\'`.
    public static func normalizeForSqlLikeSearch(
        _ text: String,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> String {
        escapeSqlLike(normalizeForSearch(text, locale: locale))
    }
}
