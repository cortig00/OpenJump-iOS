#if os(iOS)
import SwiftUI
import OpenJumpCore

/// Shared title/guide resolution for angle templates across editor, details,
/// history, sharing and reports. Built-in guides use localized keys; custom
/// overrides and custom names are literal user text (never looked up as keys).
extension AngleTemplateText {
    func resolved(language: AppLanguage) -> String {
        switch self {
        case .localizedKey(let key): return AppText.string(key, language: language)
        case .literal(let value): return value
        }
    }
}

extension AngleResolvedTemplate {
    /// Title for a template-key-only context (e.g. the trend template picker).
    /// Built-ins resolve to their localized template title; custom templates to
    /// their literal name; a missing custom key to “Custom template” (never a
    /// raw UUID); unknown non-custom keys fall back to the supplied key text.
    func keyDisplayTitle(fallbackKey: String, language: AppLanguage) -> String {
        switch self {
        case .builtIn(let builtIn):
            return AppText.string(builtIn.titleKey, language: language)
        case .custom(let custom):
            return custom.name
        case .missingCustom:
            return AppText.string("angles.template.customMissing", language: language)
        case .none:
            // Unknown forward-compat non-custom key: keep the opaque key text
            // rather than letting a localization lookup substitute a generic
            // metric label.
            return fallbackKey
        }
    }
}

func angleQualifierText(_ qualifier: AngleClinicalQualifier, language: AppLanguage) -> String? {
    switch qualifier {
    case .hyperextension: return AppText.string("angles.qualifier.hyperextension", language: language)
    case .aboveHorizontal: return AppText.string("angles.qualifier.aboveHorizontal", language: language)
    case .belowHorizontal: return AppText.string("angles.qualifier.belowHorizontal", language: language)
    case .none: return nil
    }
}

/// Canonical saved-analysis title shared by detail, history, share,
/// quick-share, reports and mobility links:
/// - resolved custom template → literal custom name (renames update history);
/// - missing custom template → “Custom template · <preset/formula fallback>”;
/// - built-in/free/unknown keys → legacy `displayTitleKey`, which preserves
///   the clinical preset/formula semantics (free + preset, formula-only,
///   frozen formula mismatch) instead of mislabelling them “Free measurement”.
func resolvedAngleTitle(
    for analysis: SavedAngleAnalysis,
    templates: [AngleCustomTemplate],
    language: AppLanguage
) -> String {
    let resolved = AngleTemplateCatalog(templates: templates).resolve(analysis: analysis)
    let fallback = AppText.string(analysis.displayTitleKey, language: language)
    switch resolved {
    case .custom(let custom):
        return custom.name
    case .missingCustom:
        let missing = AppText.string("angles.template.customMissing", language: language)
        return fallback.isEmpty || fallback == missing ? missing : "\(missing) · \(fallback)"
    case .builtIn, .none:
        return fallback
    }
}

/// Template-key-only resolution for pickers/summaries (no analysis preset).
func resolvedAngleTitle(
    forKey key: String?,
    fallbackKey: String,
    templates: [AngleCustomTemplate],
    language: AppLanguage
) -> String {
    AngleTemplateCatalog(templates: templates)
        .resolve(key)
        .keyDisplayTitle(fallbackKey: fallbackKey, language: language)
}

#endif
