import Foundation

/// Lifecycle state of a group testing session.
public enum TestingStatus: String, Codable, Equatable, Sendable {
    case active = "ACTIVE"
    case completed = "COMPLETED"
    case cancelled = "CANCELLED"
}

/// One group testing session: a protocol run over a snapshot roster of a
/// group's active members. `groupNameSnapshot` freezes the group name at
/// creation so later renames do not rewrite history.
public struct TestingSession: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let groupID: UUID?
    public let groupNameSnapshot: String
    public let family: String
    public let protocolKey: SavedProtocol
    public let side: String?
    public let dropHeightCm: Double?
    public let targetAttempts: Int
    public let status: TestingStatus
    public let currentOrdinal: Int
    public let createdAt: Date
    public let updatedAt: Date
    public let completedAt: Date?

    public init(
        id: UUID = UUID(),
        groupID: UUID? = nil,
        groupNameSnapshot: String,
        family: String = "JUMP",
        protocolKey: SavedProtocol,
        side: String? = nil,
        dropHeightCm: Double? = nil,
        targetAttempts: Int,
        status: TestingStatus,
        currentOrdinal: Int,
        createdAt: Date,
        updatedAt: Date,
        completedAt: Date? = nil
    ) throws {
        guard !groupNameSnapshot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              groupNameSnapshot.count <= 120,
              family == "JUMP",
              protocolKey != .asymmetry,
              targetAttempts >= 1,
              currentOrdinal >= 0,
              createdAt.timeIntervalSince1970.isFinite,
              updatedAt.timeIntervalSince1970.isFinite,
              completedAt.map({ $0.timeIntervalSince1970.isFinite }) ?? true else {
            throw StoreError.invalidMeasurement
        }
        if protocolKey == .unilateral {
            guard side == "LEFT" || side == "RIGHT" else { throw StoreError.invalidMeasurement }
        } else {
            guard side == nil else { throw StoreError.invalidMeasurement }
        }
        if protocolKey == .dropJump {
            guard let dropHeightCm, dropHeightCm.isFinite, dropHeightCm > 0 else {
                throw StoreError.invalidMeasurement
            }
        } else {
            guard dropHeightCm == nil else { throw StoreError.invalidMeasurement }
        }
        self.id = id
        self.groupID = groupID
        self.groupNameSnapshot = groupNameSnapshot
        self.family = family
        self.protocolKey = protocolKey
        self.side = side
        self.dropHeightCm = dropHeightCm
        self.targetAttempts = targetAttempts
        self.status = status
        self.currentOrdinal = currentOrdinal
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.completedAt = completedAt
    }
}

/// One roster slot of a testing session.
public struct TestingParticipant: Codable, Equatable, Sendable {
    public let sessionID: UUID
    public let athleteID: UUID
    public let ordinal: Int
    public let skippedAt: Date?

    public init(sessionID: UUID, athleteID: UUID, ordinal: Int, skippedAt: Date? = nil) throws {
        guard ordinal >= 0,
              skippedAt.map({ $0.timeIntervalSince1970.isFinite }) ?? true else {
            throw StoreError.invalidMeasurement
        }
        self.sessionID = sessionID
        self.athleteID = athleteID
        self.ordinal = ordinal
        self.skippedAt = skippedAt
    }
}

/// Live progress of one participant within a session.
public struct TestingParticipantProgress: Identifiable, Equatable, Sendable {
    /// Athlete identity doubles as the row id.
    public var id: UUID { participant.athleteID }

    public let participant: TestingParticipant
    public let athleteName: String
    public let completedAttempts: Int
    public let targetAttempts: Int

    public var isComplete: Bool { completedAttempts >= targetAttempts }
    public var isOmitted: Bool { participant.skippedAt != nil }

    public init(
        participant: TestingParticipant,
        athleteName: String,
        completedAttempts: Int,
        targetAttempts: Int
    ) {
        self.participant = participant
        self.athleteName = athleteName
        self.completedAttempts = completedAttempts
        self.targetAttempts = targetAttempts
    }
}

/// Summary counts for listing testing sessions without loading full measurements.
public struct TestingSessionSummary: Identifiable, Equatable, Sendable {
    public var id: UUID { session.id }
    public let session: TestingSession
    public let participantCount: Int
    public let completedParticipantCount: Int
    public let omittedParticipantCount: Int
    public let recordedMeasurementCount: Int

    public var pendingParticipantCount: Int {
        max(0, participantCount - completedParticipantCount - omittedParticipantCount)
    }

    public var finishedParticipantCount: Int {
        completedParticipantCount + omittedParticipantCount
    }

    public var completionFraction: Double {
        guard participantCount > 0 else { return 0 }
        return min(1.0, Double(finishedParticipantCount) / Double(participantCount))
    }

    public init(
        session: TestingSession,
        participantCount: Int,
        completedParticipantCount: Int,
        omittedParticipantCount: Int,
        recordedMeasurementCount: Int
    ) {
        self.session = session
        self.participantCount = participantCount
        self.completedParticipantCount = completedParticipantCount
        self.omittedParticipantCount = omittedParticipantCount
        self.recordedMeasurementCount = recordedMeasurementCount
    }
}

/// Result of advancing a testing session immediately after recording a measurement.
public struct TestingPostRecordOutcome: Equatable, Sendable {
    public let session: TestingSession
    public let recordedAthleteProgress: TestingParticipantProgress?
    public let nextParticipant: TestingParticipantProgress?
    public let allFinished: Bool
    public let advancedToNextAthlete: Bool

    public init(
        session: TestingSession,
        recordedAthleteProgress: TestingParticipantProgress?,
        nextParticipant: TestingParticipantProgress?,
        allFinished: Bool,
        advancedToNextAthlete: Bool
    ) {
        self.session = session
        self.recordedAthleteProgress = recordedAthleteProgress
        self.nextParticipant = nextParticipant
        self.allFinished = allFinished
        self.advancedToNextAthlete = advancedToNextAthlete
    }
}

/// Per-athlete attempt breakdown and best/mean stats within a single testing session.
public struct TestingSessionAthleteSummary: Identifiable, Equatable, Sendable {
    public var id: UUID { progress.id }
    public let progress: TestingParticipantProgress
    public let measurements: [SavedMeasurement]
    public let primaryValues: [Double]
    public let bestValue: Double?
    public let meanValue: Double?
    public let metricKey: String?
    public let metricUnit: String?

    public init(
        progress: TestingParticipantProgress,
        measurements: [SavedMeasurement],
        primaryValues: [Double],
        bestValue: Double?,
        meanValue: Double?,
        metricKey: String?,
        metricUnit: String?
    ) {
        self.progress = progress
        self.measurements = measurements
        self.primaryValues = primaryValues
        self.bestValue = bestValue
        self.meanValue = meanValue
        self.metricKey = metricKey
        self.metricUnit = metricUnit
    }
}

/// Pure analytics projection for one testing session.
public struct TestingSessionAnalytics: Equatable, Sendable {
    public let athleteSummaries: [TestingSessionAthleteSummary]
    public let rankedSummaries: [TestingSessionAthleteSummary]
    public let groupBest: Double?
    public let groupMean: Double?
    public let groupCVPercent: Double?
    public let metricKey: String?
    public let metricUnit: String?
    public let totalAttemptsRecorded: Int
    public let completedCount: Int
    public let omittedCount: Int
    public let pendingCount: Int

    public static func build(
        session: TestingSession,
        progress: [TestingParticipantProgress],
        measurements: [SavedMeasurement]
    ) -> TestingSessionAnalytics {
        let expectedMetric = PersonalRecords.expectedPrimaryMetric(for: session.protocolKey)
        let byOwner = Dictionary(grouping: measurements) { $0.ownerID }
        var resolvedKey = expectedMetric?.key
        var resolvedUnit: String?

        let summaries: [TestingSessionAthleteSummary] = progress
            .sorted { $0.participant.ordinal < $1.participant.ordinal }
            .map { entry in
                let owned = (byOwner[entry.participant.athleteID] ?? []).sorted {
                    if $0.recordedAt != $1.recordedAt { return $0.recordedAt < $1.recordedAt }
                    return $0.id.uuidString < $1.id.uuidString
                }
                var values: [Double] = []
                var athleteKey = expectedMetric?.key
                var athleteUnit: String?
                for m in owned {
                    if let primary = ProtocolPresentation.primaryMetric(in: m.metrics, protocolKey: m.protocolKey),
                       primary.value.isFinite {
                        values.append(primary.value)
                        if athleteKey == nil { athleteKey = primary.key }
                        if athleteUnit == nil { athleteUnit = primary.unit }
                        if resolvedKey == nil { resolvedKey = primary.key }
                        if resolvedUnit == nil { resolvedUnit = primary.unit }
                    }
                }
                let best = values.max()
                let mean = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
                return TestingSessionAthleteSummary(
                    progress: entry,
                    measurements: owned,
                    primaryValues: values,
                    bestValue: best,
                    meanValue: mean,
                    metricKey: athleteKey,
                    metricUnit: athleteUnit
                )
            }

        let ranked = summaries.sorted { lhs, rhs in
            let lHas = lhs.bestValue != nil
            let rHas = rhs.bestValue != nil
            if lHas != rHas { return lHas }
            if let lb = lhs.bestValue, let rb = rhs.bestValue, lb != rb {
                return lb > rb
            }
            if lhs.progress.athleteName != rhs.progress.athleteName {
                return lhs.progress.athleteName.localizedCaseInsensitiveCompare(rhs.progress.athleteName) == .orderedAscending
            }
            return lhs.progress.participant.athleteID.uuidString < rhs.progress.participant.athleteID.uuidString
        }

        let athleteBests = summaries.compactMap(\.bestValue)
        let groupBest = athleteBests.max()
        let groupMean = athleteBests.isEmpty ? nil : athleteBests.reduce(0, +) / Double(athleteBests.count)
        let groupCV = SeriesVariabilityCalculator.compute(values: athleteBests)?.coefficientOfVariationPercent

        let completed = progress.filter { $0.isComplete && !$0.isOmitted }.count
        let omitted = progress.filter(\.isOmitted).count
        let pending = max(0, progress.count - completed - omitted)

        return TestingSessionAnalytics(
            athleteSummaries: summaries,
            rankedSummaries: ranked,
            groupBest: groupBest,
            groupMean: groupMean,
            groupCVPercent: groupCV,
            metricKey: resolvedKey,
            metricUnit: resolvedUnit,
            totalAttemptsRecorded: measurements.count,
            completedCount: completed,
            omittedCount: omitted,
            pendingCount: pending
        )
    }
}
