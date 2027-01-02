import Foundation

/// Training side for an angle analysis (P2-8). `nil` means not specified and
/// is distinct from an explicit left/right; side is never inferred from the
/// image, template, mobility link or Vision suggestions.
public enum AngleBodySide: String, Codable, CaseIterable, Equatable, Sendable {
    case left = "LEFT"
    case right = "RIGHT"

    public var titleKey: String {
        switch self {
        case .left: return "history.left"
        case .right: return "history.right"
        }
    }
}

/// User-defined angle placement template (P2-8). Stored globally (like
/// groups), referenced by saved analyses through `templateKey`
/// (`custom:<lowercase-uuid>`). The base template supplies guide structure,
/// auto-axis and Vision joint semantics; optional landmark/setup strings
/// override the base localized guide text. Preset is required for new saves
/// (formula-only legacy analyses remain readable).
public struct AngleCustomTemplate: Codable, Identifiable, Equatable, Sendable {
    public static let keyPrefix = "custom:"
    public static let maxNameCodeUnits = 120
    public static let maxLandmarkCodeUnits = 200
    public static let maxSetupNoteCodeUnits = 300
    public static let maxTemplates = 200

    public let id: UUID
    public let name: String
    public let baseTemplateKey: String
    public let landmarkA: String?
    public let landmarkB: String?
    public let landmarkC: String?
    public let setupNote: String?
    public let defaultPreset: AngleClinicalPreset
    public let createdAt: Date
    public let updatedAt: Date
    public let archivedAt: Date?

    public var templateKey: String { Self.keyPrefix + id.uuidString.lowercased() }
    public var baseTemplate: AnglePlacementTemplate? {
        AnglePlacementTemplate(rawValue: baseTemplateKey)
    }

    public init(
        id: UUID = UUID(),
        name: String,
        baseTemplate: AnglePlacementTemplate,
        landmarkA: String? = nil,
        landmarkB: String? = nil,
        landmarkC: String? = nil,
        setupNote: String? = nil,
        defaultPreset: AngleClinicalPreset,
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        archivedAt: Date? = nil
    ) throws {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let archivedFinite = archivedAt.map { $0.timeIntervalSince1970.isFinite } ?? true
        guard !cleanName.isEmpty,
              cleanName.utf16.count <= Self.maxNameCodeUnits,
              !cleanName.contains("\0"),
              !cleanName.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              createdAt.timeIntervalSince1970.isFinite,
              (updatedAt ?? createdAt).timeIntervalSince1970.isFinite,
              archivedFinite else {
            throw StoreError.invalidMeasurement
        }
        func cleanOptional(_ value: String?, limit: Int) throws -> String? {
            guard let value else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            guard trimmed.utf16.count <= limit,
                  !trimmed.contains("\0"),
                  !trimmed.unicodeScalars.contains(where: {
                      CharacterSet.controlCharacters.contains($0) && $0 != "\n"
                  }) else {
                throw StoreError.invalidMeasurement
            }
            return trimmed
        }
        self.id = id
        self.name = cleanName
        self.baseTemplateKey = baseTemplate.rawValue
        self.landmarkA = try cleanOptional(landmarkA, limit: Self.maxLandmarkCodeUnits)
        self.landmarkB = try cleanOptional(landmarkB, limit: Self.maxLandmarkCodeUnits)
        self.landmarkC = try cleanOptional(landmarkC, limit: Self.maxLandmarkCodeUnits)
        self.setupNote = try cleanOptional(setupNote, limit: Self.maxSetupNoteCodeUnits)
        self.defaultPreset = defaultPreset
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.archivedAt = archivedAt
    }

    /// Returns a copy with edited fields (id/key/createdAt preserved).
    public func edited(
        name: String,
        baseTemplate: AnglePlacementTemplate,
        landmarkA: String?,
        landmarkB: String?,
        landmarkC: String?,
        setupNote: String?,
        defaultPreset: AngleClinicalPreset,
        updatedAt: Date = Date()
    ) throws -> AngleCustomTemplate {
        try AngleCustomTemplate(
            id: id, name: name, baseTemplate: baseTemplate,
            landmarkA: landmarkA, landmarkB: landmarkB, landmarkC: landmarkC,
            setupNote: setupNote, defaultPreset: defaultPreset,
            createdAt: createdAt, updatedAt: updatedAt, archivedAt: archivedAt
        )
    }
}
