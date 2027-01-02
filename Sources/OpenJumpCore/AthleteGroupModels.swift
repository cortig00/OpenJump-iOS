import Foundation

/// An athlete group (Slice 4B): a named, optionally archived collection
/// of athletes with N:M membership. Name is stored trimmed (1...120
/// characters, no NUL); notes follow the athlete-note rule (≤500, no NUL,
/// empty collapses to nil).
public struct AthleteGroup: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var notes: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var archivedAt: Date?

    public init(
        id: UUID = UUID(),
        name: String,
        notes: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        archivedAt: Date? = nil
    ) throws {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, cleanName.count <= 120, !cleanName.contains("\0"),
              createdAt.timeIntervalSince1970.isFinite,
              (updatedAt ?? createdAt).timeIntervalSince1970.isFinite,
              archivedAt.map({ $0.timeIntervalSince1970.isFinite }) ?? true else {
            throw StoreError.invalidMeasurement
        }
        let cleanNote = Athlete.normalizedNote(notes)
        guard cleanNote.map({ $0.count <= 500 && !$0.contains("\0") }) ?? true else {
            throw StoreError.invalidMeasurement
        }
        self.id = id
        self.name = cleanName
        self.notes = cleanNote
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.archivedAt = archivedAt
    }

    /// Copy with a new updatedAt timestamp (store-owned refresh).
    func refreshed(updatedAt: Date) -> AthleteGroup {
        try! AthleteGroup(
            id: id, name: name, notes: notes, createdAt: createdAt,
            updatedAt: updatedAt, archivedAt: archivedAt
        )
    }
}

/// A group plus its active (non-archived) member count.
public struct AthleteGroupSummary: Identifiable, Equatable, Sendable {
    public let group: AthleteGroup
    public let activeMemberCount: Int

    public var id: UUID { group.id }

    public init(group: AthleteGroup, activeMemberCount: Int) {
        self.group = group
        self.activeMemberCount = activeMemberCount
    }
}
