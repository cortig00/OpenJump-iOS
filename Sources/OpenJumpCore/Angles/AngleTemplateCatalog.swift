import Foundation

/// User text for a guide field: either a localization key (built-in guides)
/// or a literal user-entered override. UI layers resolve keys with the current
/// language and never treat user text as a localization key.
public enum AngleTemplateText: Equatable, Sendable {
    case localizedKey(String)
    case literal(String)
}

/// Resolved guide for a built-in or custom template. Missing fields mean the
/// template has no guidance for that landmark/setup (for example a custom
/// template based on `.free` with only some labels filled in).
public struct AngleResolvedGuide: Equatable, Sendable {
    public let landmarkA: AngleTemplateText?
    public let landmarkB: AngleTemplateText?
    public let landmarkC: AngleTemplateText?
    public let setup: AngleTemplateText?

    public init(
        landmarkA: AngleTemplateText?,
        landmarkB: AngleTemplateText?,
        landmarkC: AngleTemplateText?,
        setup: AngleTemplateText?
    ) {
        self.landmarkA = landmarkA
        self.landmarkB = landmarkB
        self.landmarkC = landmarkC
        self.setup = setup
    }

    public var hasAnyText: Bool {
        landmarkA != nil || landmarkB != nil || landmarkC != nil || setup != nil
    }
}

/// Resolved placement template for a saved analysis' `placementTemplateKey`.
/// Custom templates resolve from the live catalogue (archived included), so a
/// rename updates historical titles; a missing custom key falls back to
/// `.missingCustom` while built-in/unknown keys keep legacy behavior.
public enum AngleResolvedTemplate: Equatable, Sendable {
    case builtIn(AnglePlacementTemplate)
    case custom(AngleCustomTemplate)
    case missingCustom
    /// `nil` key or a non-custom key not present in the built-in catalogue.
    case none

    /// Base built-in template that drives auto-axis/guide inheritance and (for
    /// built-ins only) Vision mapping.
    public var baseTemplate: AnglePlacementTemplate {
        switch self {
        case .builtIn(let template): return template
        case .custom(let custom): return custom.baseTemplate ?? .free
        case .missingCustom, .none: return .free
        }
    }

    public var autoAxis: AngleAutoAxis { baseTemplate.autoAxis }

    public var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }

    public var hasGuide: Bool { guide?.hasAnyText == true }

    public var guide: AngleResolvedGuide? {
        switch self {
        case .builtIn(let template):
            guard let guide = template.guide else { return nil }
            return AngleResolvedGuide(
                landmarkA: .localizedKey(guide.landmarkAKey),
                landmarkB: .localizedKey(guide.landmarkBKey),
                landmarkC: .localizedKey(guide.landmarkCKey),
                setup: .localizedKey(guide.setupKey)
            )
        case .custom(let custom):
            let baseGuide = custom.baseTemplate?.guide
            func text(_ override: String?, key: String?) -> AngleTemplateText? {
                if let override { return .literal(override) }
                return key.map { .localizedKey($0) }
            }
            let guide = AngleResolvedGuide(
                landmarkA: text(custom.landmarkA, key: baseGuide?.landmarkAKey),
                landmarkB: text(custom.landmarkB, key: baseGuide?.landmarkBKey),
                landmarkC: text(custom.landmarkC, key: baseGuide?.landmarkCKey),
                setup: text(custom.setupNote, key: baseGuide?.setupKey)
            )
            return guide.hasAnyText ? guide : nil
        case .missingCustom, .none:
            return nil
        }
    }

    public var title: AngleTemplateText? {
        switch self {
        case .builtIn(let template): return .localizedKey(template.titleKey)
        case .custom(let custom): return .literal(custom.name)
        case .missingCustom: return .localizedKey("angles.template.customMissing")
        case .none: return nil
        }
    }
}

/// Resolves saved `placementTemplateKey` strings against built-ins and the
/// live custom-template catalogue. Pure/Sendable; no I/O.
public struct AngleTemplateCatalog: Equatable, Sendable {
    public let templates: [AngleCustomTemplate]
    private let byKey: [String: AngleCustomTemplate]

    public init(templates: [AngleCustomTemplate] = []) {
        self.templates = templates
        self.byKey = Dictionary(templates.map { ($0.templateKey, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public func template(forKey key: String) -> AngleCustomTemplate? {
        byKey[key]
    }

    public func resolve(_ key: String?) -> AngleResolvedTemplate {
        guard let key, !key.isEmpty else { return .none }
        if key.hasPrefix(AngleCustomTemplate.keyPrefix) {
            if let custom = byKey[key] { return .custom(custom) }
            return .missingCustom
        }
        // Canonicalize early camelCase/direct aliases written by 1.2 builds so
        // legacy keys resolve to the same built-in identity as current keys.
        if let builtIn = AnglePlacementTemplate.fromKeyOrNil(key) { return .builtIn(builtIn) }
        return .none
    }

    public func resolve(analysis: SavedAngleAnalysis) -> AngleResolvedTemplate {
        resolve(analysis.placementTemplateKey)
    }

    /// Active custom templates (archived excluded), preserving catalogue order.
    public var activeTemplates: [AngleCustomTemplate] {
        templates.filter { $0.archivedAt == nil }
    }
}
