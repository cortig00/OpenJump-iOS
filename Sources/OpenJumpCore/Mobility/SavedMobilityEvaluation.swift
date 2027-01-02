import Foundation

/// Persistable mobility evaluation owned by a native (UUID) athlete.
/// Separate from the Android-shaped `MobilityEvaluation` of Slice 3E
/// (which stays untouched for the Android backup importer): same
/// readings/validation semantics, native owner identity.
public struct SavedMobilityEvaluation: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let ownerID: UUID
    public let createdAt: Date
    public let readings: [MobilityReading]
    public let notes: String
    public let protocolVersion: Int

    public init(
        id: UUID = UUID(),
        ownerID: UUID,
        createdAt: Date = Date(),
        readings: [MobilityReading],
        notes: String = "",
        protocolVersion: Int = mobilityProtocolVersion
    ) {
        self.id = id
        self.ownerID = ownerID
        self.createdAt = createdAt
        self.readings = readings
        self.notes = notes
        self.protocolVersion = protocolVersion
    }

    /// Tests selected in this evaluation's routine (set, order-free).
    public var selectedTests: Set<MobilityTest> {
        Set(readings.map(\.test))
    }

    /// Validates the shape contract without repairing anything: finite
    /// date, current protocol version, no duplicated tests, every
    /// measured side finite and inside its test scale, at least one
    /// measured side, bounded NUL-free notes. Returns self unchanged.
    @discardableResult
    public func validate() throws -> SavedMobilityEvaluation {
        guard createdAt.timeIntervalSince1970.isFinite else {
            throw StoreError.invalidMeasurement
        }
        guard protocolVersion == mobilityProtocolVersion else {
            throw MobilityValidationError.unsupportedProtocolVersion(protocolVersion)
        }
        var seen = Set<MobilityTest>()
        var measuredSides = 0
        for reading in readings {
            guard seen.insert(reading.test).inserted else {
                throw MobilityValidationError.duplicatedTest(reading.test)
            }
            if let left = reading.left {
                guard reading.test.accepts(left) else {
                    throw MobilityValidationError.leftValueOutOfRange(test: reading.test, value: left)
                }
                measuredSides += 1
            }
            if let right = reading.right {
                guard reading.test.accepts(right) else {
                    throw MobilityValidationError.rightValueOutOfRange(test: reading.test, value: right)
                }
                measuredSides += 1
            }
        }
        guard measuredSides > 0 else {
            throw MobilityValidationError.noMeasuredSide
        }
        guard notes.count <= maxMobilityNotes else {
            throw MobilityValidationError.notesTooLong(count: notes.count)
        }
        guard !notes.contains("\0") else {
            throw StoreError.invalidMeasurement
        }
        return self
    }

    /// The comparable previous evaluation in `history`: same owner, same
    /// protocol version, same selected test set, strictly earlier.
    /// Ties on `createdAt` resolve to the greater `id.uuidString`, so the
    /// result is deterministic regardless of history order.
    public func previousComparable(in history: [SavedMobilityEvaluation]) -> SavedMobilityEvaluation? {
        var best: SavedMobilityEvaluation?
        for candidate in history {
            guard candidate.ownerID == ownerID,
                  candidate.protocolVersion == protocolVersion,
                  candidate.createdAt < createdAt,
                  candidate.selectedTests == selectedTests else { continue }
            if let incumbent = best {
                let candidateWins: Bool
                if candidate.createdAt != incumbent.createdAt {
                    candidateWins = candidate.createdAt > incumbent.createdAt
                } else {
                    candidateWins = candidate.id.uuidString > incumbent.id.uuidString
                }
                if candidateWins { best = candidate }
            } else {
                best = candidate
            }
        }
        return best
    }
}
