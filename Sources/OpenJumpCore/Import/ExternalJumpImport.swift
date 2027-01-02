import Foundation

/// External third-party app formats supported by the history importer.
public enum ExternalAppSource: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case myJump2 = "MYJUMP_2"

    /// Session-key prefix reserved for measurements imported from this app.
    public var sessionKeyPrefix: String {
        switch self {
        case .myJump2: return "import-myjump2:"
        }
    }

    /// Identifies the external origin from a stored measurement's session key.
    public static func from(sessionKey: String) -> ExternalAppSource? {
        allCases.first { sessionKey.hasPrefix($0.sessionKeyPrefix) }
    }
}

/// Errors thrown while validating or parsing an external app export file.
public enum ExternalImportError: Error, Equatable, Sendable {
    case tooLarge
    case invalidFormat
    case emptyFile
    case noSupportedRows
}

/// Single parsed jump ready to be inspected or imported into `SQLiteStore`.
public struct ExternalImportedJump: Equatable, Sendable {
    public let rowIndex: Int
    public let sessionKey: String
    public let athleteName: String
    public let normalizedAthleteKey: String
    public let teamName: String?
    public let bodyWeightKg: Double?
    public let protocolKey: SavedProtocol
    public let side: String?
    public let dropHeightCm: Double?
    public let addedLoadKg: Double?
    public let stiffnessKNPerM: Double?
    public let recordedAt: Date
    public let metrics: [SavedMetric]
    public let dropHeightAutoNormalizedFromCm: Bool

    public init(
        rowIndex: Int,
        sessionKey: String,
        athleteName: String,
        normalizedAthleteKey: String,
        teamName: String? = nil,
        bodyWeightKg: Double? = nil,
        protocolKey: SavedProtocol,
        side: String? = nil,
        dropHeightCm: Double? = nil,
        addedLoadKg: Double? = nil,
        stiffnessKNPerM: Double? = nil,
        recordedAt: Date,
        metrics: [SavedMetric],
        dropHeightAutoNormalizedFromCm: Bool = false
    ) {
        self.rowIndex = rowIndex
        self.sessionKey = sessionKey
        self.athleteName = athleteName
        self.normalizedAthleteKey = normalizedAthleteKey
        self.teamName = teamName
        self.bodyWeightKg = bodyWeightKg
        self.protocolKey = protocolKey
        self.side = side
        self.dropHeightCm = dropHeightCm
        self.addedLoadKg = addedLoadKg
        self.stiffnessKNPerM = stiffnessKNPerM
        self.recordedAt = recordedAt
        self.metrics = metrics
        self.dropHeightAutoNormalizedFromCm = dropHeightAutoNormalizedFromCm
    }
}

/// Aggregated athlete entry extracted from an external export.
public struct ExternalImportAthleteSummary: Identifiable, Equatable, Sendable {
    public let normalizedKey: String
    public let displayName: String
    public let latestWeightKg: Double?
    public let teamNames: [String]
    public let jumpCount: Int

    public var id: String { normalizedKey }

    public init(
        normalizedKey: String,
        displayName: String,
        latestWeightKg: Double? = nil,
        teamNames: [String] = [],
        jumpCount: Int
    ) {
        self.normalizedKey = normalizedKey
        self.displayName = displayName
        self.latestWeightKg = latestWeightKg
        self.teamNames = teamNames
        self.jumpCount = jumpCount
    }
}

/// Parsed, validated external export before matching against local SQLite rows.
public struct ExternalImportDocument: Equatable, Sendable {
    public let source: ExternalAppSource
    public let jumps: [ExternalImportedJump]
    public let athletes: [ExternalImportAthleteSummary]
    public let teamNames: [String]
    public let skippedUnsupportedProtocolCount: Int
    public let skippedInvalidRowCount: Int
    public let loadedJumpCount: Int
    public let normalizedDropHeightCount: Int
    public let protocolCounts: [SavedProtocol: Int]
    public let dateRange: ClosedRange<Date>?
    public let unsupportedProtocolNames: [String]

    public init(
        source: ExternalAppSource,
        jumps: [ExternalImportedJump],
        athletes: [ExternalImportAthleteSummary],
        teamNames: [String],
        skippedUnsupportedProtocolCount: Int,
        skippedInvalidRowCount: Int,
        loadedJumpCount: Int,
        normalizedDropHeightCount: Int,
        protocolCounts: [SavedProtocol: Int],
        dateRange: ClosedRange<Date>?,
        unsupportedProtocolNames: [String]
    ) {
        self.source = source
        self.jumps = jumps
        self.athletes = athletes
        self.teamNames = teamNames
        self.skippedUnsupportedProtocolCount = skippedUnsupportedProtocolCount
        self.skippedInvalidRowCount = skippedInvalidRowCount
        self.loadedJumpCount = loadedJumpCount
        self.normalizedDropHeightCount = normalizedDropHeightCount
        self.protocolCounts = protocolCounts
        self.dateRange = dateRange
        self.unsupportedProtocolNames = unsupportedProtocolNames
    }
}

/// Destination profile chosen by the user for an athlete in the external file.
public enum ExternalAthleteTarget: Equatable, Hashable, Sendable {
    case existing(UUID)
    case createNew
}

/// Read-only preview computed by matching a parsed document against SQLite.
public struct ExternalImportPreview: Equatable, Sendable {
    public let document: ExternalImportDocument
    public let alreadyImportedCount: Int
    public let alreadyImportedLoadedCount: Int
    public let suggestedAthleteLinks: [String: UUID]
    public let existingGroupMatches: [String: UUID]

    public init(
        document: ExternalImportDocument,
        alreadyImportedCount: Int,
        alreadyImportedLoadedCount: Int,
        suggestedAthleteLinks: [String: UUID],
        existingGroupMatches: [String: UUID]
    ) {
        self.document = document
        self.alreadyImportedCount = alreadyImportedCount
        self.alreadyImportedLoadedCount = alreadyImportedLoadedCount
        self.suggestedAthleteLinks = suggestedAthleteLinks
        self.existingGroupMatches = existingGroupMatches
    }

    /// Number of new jumps that will be written under the given loaded-jump toggle.
    public func newJumpCount(includeLoaded: Bool) -> Int {
        let eligible = includeLoaded
            ? document.jumps.count
            : (document.jumps.count - document.loadedJumpCount)
        let skippedExisting = includeLoaded
            ? alreadyImportedCount
            : (alreadyImportedCount - alreadyImportedLoadedCount)
        return max(0, eligible - skippedExisting)
    }
}

/// User options controlling how an external document is committed.
public struct ExternalImportOptions: Equatable, Sendable {
    public var athleteTargets: [String: ExternalAthleteTarget]
    public var includeLoadedJumps: Bool
    public var importTeamsAsGroups: Bool
    public var fillMissingAthleteWeight: Bool
    public var notePrefix: String

    public init(
        athleteTargets: [String: ExternalAthleteTarget] = [:],
        includeLoadedJumps: Bool = true,
        importTeamsAsGroups: Bool = true,
        fillMissingAthleteWeight: Bool = true,
        notePrefix: String = "Imported from MyJump 2"
    ) {
        self.athleteTargets = athleteTargets
        self.includeLoadedJumps = includeLoadedJumps
        self.importTeamsAsGroups = importTeamsAsGroups
        self.fillMissingAthleteWeight = fillMissingAthleteWeight
        self.notePrefix = notePrefix
    }
}

/// Summary report returned after committing an external import transaction.
public struct ExternalImportReport: Equatable, Sendable {
    public let source: ExternalAppSource
    public let athletesCreated: Int
    public let athletesLinked: Int
    public let groupsCreated: Int
    public let membershipsAdded: Int
    public let jumpsImported: Int
    public let jumpsSkippedExisting: Int
    public let jumpsSkippedLoaded: Int
    public let jumpsSkippedUnsupported: Int
    public let jumpsSkippedInvalid: Int
    public let normalizedDropHeightCount: Int

    public init(
        source: ExternalAppSource,
        athletesCreated: Int,
        athletesLinked: Int,
        groupsCreated: Int,
        membershipsAdded: Int,
        jumpsImported: Int,
        jumpsSkippedExisting: Int,
        jumpsSkippedLoaded: Int,
        jumpsSkippedUnsupported: Int,
        jumpsSkippedInvalid: Int,
        normalizedDropHeightCount: Int
    ) {
        self.source = source
        self.athletesCreated = athletesCreated
        self.athletesLinked = athletesLinked
        self.groupsCreated = groupsCreated
        self.membershipsAdded = membershipsAdded
        self.jumpsImported = jumpsImported
        self.jumpsSkippedExisting = jumpsSkippedExisting
        self.jumpsSkippedLoaded = jumpsSkippedLoaded
        self.jumpsSkippedUnsupported = jumpsSkippedUnsupported
        self.jumpsSkippedInvalid = jumpsSkippedInvalid
        self.normalizedDropHeightCount = normalizedDropHeightCount
    }
}

public enum ExternalJumpImport {
    /// Builds a clean, <= 500-character note for an imported measurement.
    /// Notes are intentionally excluded from the idempotency fingerprint so
    /// switching app language never creates duplicate rows.
    public static func formattedNotes(
        prefix: String,
        addedLoadKg: Double?,
        stiffnessKNPerM: Double?
    ) -> String? {
        let cleanPrefix = prefix
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var extras: [String] = []
        if let load = addedLoadKg, load.isFinite, load > 0 {
            extras.append("+\(formatNumber(load)) kg")
        }
        if let stiffness = stiffnessKNPerM, stiffness.isFinite, stiffness > 0 {
            extras.append("Stiffness \(formatNumber(stiffness)) kN/m")
        }

        let combined: String
        if cleanPrefix.isEmpty {
            combined = extras.joined(separator: " · ")
        } else if extras.isEmpty {
            combined = cleanPrefix
        } else {
            combined = "\(cleanPrefix): \(extras.joined(separator: " · "))"
        }

        let trimmed = combined.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(500))
    }

    private static func formatNumber(_ value: Double) -> String {
        let rounded = (value * 100.0).rounded() / 100.0
        if rounded.rounded() == rounded {
            return String(format: "%.0f", locale: Locale(identifier: "en_US_POSIX"), rounded)
        }
        let formatted = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), rounded)
        return formatted.replacingOccurrences(of: "0$", with: "", options: .regularExpression)
    }
}
