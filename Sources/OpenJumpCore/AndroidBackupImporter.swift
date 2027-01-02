import Foundation

/// Decoded subset of the Android manual backup (`openjump-manual-backup`,
/// format v1, Room 9...17) that the Apple importer consumes. Encoder,
/// FVP, testing-session and legacy angle tables are decoded only for
/// exact skip accounting; their payloads are never imported.
struct AndroidBackupDocument: Decodable {
    let contract: String
    let formatVersion: Int
    let sourceRoomSchemaVersion: Int
    let createdAtEpochMillis: Int64
    let tables: AndroidBackupTables
}

struct AndroidBackupTables: Decodable {
    let athletes: [AndroidBackupAthlete]
    let athleteGroups: [AndroidBackupGroup]
    let athleteGroupCrossRef: [AndroidBackupMembership]
    let testingSessions: [AndroidCountedRow]
    let assessments: [AndroidBackupAssessment]
    let attempts: [AndroidBackupAttempt]
    let attemptEvents: [AndroidBackupAttemptEvent]
    let attemptMetrics: [AndroidBackupAttemptMetric]
    let attemptCalibrations: [AndroidBackupAttemptCalibration]
    let attemptSpatialMarks: [AndroidBackupAttemptSpatialMark]
    let encoderSessions: [AndroidBackupEncoderSession]
    let encoderSamples: [AndroidBackupEncoderSample]
    let encoderRepetitions: [AndroidBackupEncoderRepetition]
    let encoderRepMetrics: [AndroidBackupEncoderRepMetric]
    let fvpAssessments: [AndroidBackupFvpAssessment]
    let fvpConditions: [AndroidBackupFvpCondition]
    let fvpAttempts: [AndroidBackupFvpAttempt]
    let angleAnalyses: [AndroidCountedRow]
    let mobilityEvaluations: [MobilityEvaluation]

    private enum CodingKeys: String, CodingKey {
        case athletes, athleteGroups, athleteGroupCrossRef, testingSessions
        case assessments, attempts, attemptEvents, attemptMetrics
        case attemptCalibrations, attemptSpatialMarks
        case encoderSessions, encoderSamples, encoderRepetitions, encoderRepMetrics, fvpAssessments, fvpConditions, fvpAttempts, angleAnalyses, mobilityEvaluations
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        athletes = try container.decode([AndroidBackupAthlete].self, forKey: .athletes)
        athleteGroups = try container.decode([AndroidBackupGroup].self, forKey: .athleteGroups)
        athleteGroupCrossRef = try container.decode([AndroidBackupMembership].self, forKey: .athleteGroupCrossRef)
        testingSessions = try container.decode([AndroidCountedRow].self, forKey: .testingSessions)
        assessments = try container.decode([AndroidBackupAssessment].self, forKey: .assessments)
        attempts = try container.decode([AndroidBackupAttempt].self, forKey: .attempts)
        attemptEvents = try container.decode([AndroidBackupAttemptEvent].self, forKey: .attemptEvents)
        attemptMetrics = try container.decode([AndroidBackupAttemptMetric].self, forKey: .attemptMetrics)
        attemptCalibrations = try container.decode([AndroidBackupAttemptCalibration].self, forKey: .attemptCalibrations)
        attemptSpatialMarks = try container.decode([AndroidBackupAttemptSpatialMark].self, forKey: .attemptSpatialMarks)
        encoderSessions = try container.decode([AndroidBackupEncoderSession].self, forKey: .encoderSessions)
        encoderSamples = try container.decodeIfPresent([AndroidBackupEncoderSample].self, forKey: .encoderSamples) ?? []
        encoderRepetitions = try container.decodeIfPresent([AndroidBackupEncoderRepetition].self, forKey: .encoderRepetitions) ?? []
        encoderRepMetrics = try container.decodeIfPresent([AndroidBackupEncoderRepMetric].self, forKey: .encoderRepMetrics) ?? []
        // FVP / legacy-angle / mobility tables arrive in later Room
        // versions; older documents omit them entirely.
        fvpAssessments = try container.decodeIfPresent([AndroidBackupFvpAssessment].self, forKey: .fvpAssessments) ?? []
        fvpConditions = try container.decodeIfPresent([AndroidBackupFvpCondition].self, forKey: .fvpConditions) ?? []
        fvpAttempts = try container.decodeIfPresent([AndroidBackupFvpAttempt].self, forKey: .fvpAttempts) ?? []
        angleAnalyses = try container.decodeIfPresent([AndroidCountedRow].self, forKey: .angleAnalyses) ?? []
        mobilityEvaluations = try container.decodeIfPresent([MobilityEvaluation].self, forKey: .mobilityEvaluations) ?? []
    }
}


struct AndroidBackupFvpAssessment: Decodable {
    let id: Int64
    let sessionKey: String
    let athleteId: Int64?
    let testingSessionId: Int64?
    let protocolId: String
    let dateTime: Int64
    let bodyMassKg: Double
    let bodyMassSource: String
    let pushOffMode: String
    let pushOffM: Double
    let pushOffSource: String
    let pushOffLandmark: String?
    let pushOffLandmarkHeightCm: Double?
    let pushOffProtocol: String?
    let pushOffMeasuredAt: Int64?
    let pushOffCrouchCm: Double?
    let pushOffExtendedCm: Double?
    let sourceFps: Double?
    let algorithmVersion: String
    let methodVersion: String
    let notes: String?
    let f0N: Double
    let slopeFv: Double
    let sfvNsPerM: Double
    let v0Mps: Double?
    let pmaxW: Double?
    let r2: Double?
    let conditionCount: Int
    let vMinMps: Double
    let vMaxMps: Double
    let fMinN: Double
    let fMaxN: Double
    let f0RelNPerKg: Double?
    let pmaxRelWPerKg: Double?
    let warningsCsv: String
    let acquiredAt: Int64?
    let acquisitionContextKind: String?
    let acquisitionContextKey: String?
    let bodyMassMeasurement: String?
    let bodyMassMeasuredAt: Int64?
}

struct AndroidBackupFvpCondition: Decodable {
    let id: Int64
    let assessmentId: Int64
    let ordinal: Int
    let conditionKey: String
    let addedLoadKg: Double
    let totalMassKg: Double
    let pushOffM: Double
    let selectedHeightM: Double
    let selectedAttemptOrdinal: Int?
    let addedLoadSource: String?
    let addedLoadMeasuredAt: Int64?
}

struct AndroidBackupFvpAttempt: Decodable {
    let id: Int64
    let conditionId: Int64
    let ordinal: Int
    let heightM: Double
    let method: String
    let flightTimeS: Double?
    let sourceFps: Double?
    let sourceAssessmentId: Int64?
    let sourceAttemptOrdinal: Int?
    let sourceProtocolId: String?
    let valid: Bool
    let exclusionReason: String?
    let notes: String?
}


struct AndroidBackupEncoderSession: Decodable {
    let id: Int64
    let sessionKey: String
    let athleteId: Int64?
    let testingSessionId: Int64?
    let exercise: String
    let loadKg: Double
    let dateTime: Int64
    let source: String
    let observedFps: Double?
    let nominalFps: Double?
    let captureFps: Double?
    let timingMode: String
    let slowMotionFactor: Double
    let calibrationFrameIndex: Int
    let calibrationAX: Double
    let calibrationAY: Double
    let calibrationBX: Double
    let calibrationBY: Double
    let referenceLengthM: Double
    let metersPerPixel: Double
    let analysisVersion: Int
    let minimumVelocityMps: Double
    let noiseMultiplier: Double
    let exitRatio: Double
    let minimumDirectionHoldUs: Int64
    let stationaryDurationUs: Int64
    let pauseDurationUs: Int64
    let minimumPhaseDurationUs: Int64
    let minimumPhaseDisplacementM: Double
    let romOutlierFraction: Double
    let minimumMedianConfidence: Double
    let maximumUncertainFraction: Double
    let smoothingWindowSamples: Int
    let velocityEnterMps: Double?
    let velocityExitMps: Double?
    let totalRepetitions: Int
    let validRepetitions: Int
    let bestMcv: Double?
    let setVelocityLoss: Double?
    let notes: String?
}

struct AndroidBackupEncoderSample: Decodable {
    let sessionId: Int64
    let ordinal: Int
    let frameIndex: Int
    let sourcePtsUs: Int64
    let physicalTimeUs: Int64?
    let rawPixelX: Double?
    let rawPixelY: Double?
    let rawMetricX: Double?
    let rawMetricY: Double?
    let smoothedMetricX: Double?
    let smoothedMetricY: Double?
    let velocityXMps: Double?
    let velocityYMps: Double?
    let confidence: Double
    let trackingStatus: String
    let observationKind: String
    let fitResidualM: Double?
    let gapBeforeUs: Int64?
}

struct AndroidBackupEncoderRepetition: Decodable {
    let id: Int64
    let sessionId: Int64
    let ordinal: Int
    let startSample: Int
    let endSample: Int
    let eccentricStartSample: Int
    let eccentricEndSample: Int
    let concentricStartSample: Int
    let concentricEndSample: Int
    let quality: String
    let reasons: String
}

struct AndroidBackupEncoderRepMetric: Decodable {
    let repetitionId: Int64
    let key: String
    let value: Double?
    let unit: String
    let validity: String
    let reason: String?
}

/// Minimal row for count-only Android domains (extra keys ignored).
struct AndroidCountedRow: Decodable {
    let id: Int64
}

struct AndroidBackupAthlete: Decodable {
    let id: Int64
    let displayName: String
    let notes: String?
    let createdAt: Int64
    let updatedAt: Int64
    let archivedAt: Int64?
    let avatarKey: String?
    let weightKg: Double?
    let heightCm: Double?
}

struct AndroidBackupGroup: Decodable {
    let id: Int64
    let name: String
    let notes: String?
    let createdAt: Int64
    let updatedAt: Int64
    let archivedAt: Int64?
}

struct AndroidBackupMembership: Decodable {
    let groupId: Int64
    let athleteId: Int64
}

struct AndroidBackupAssessment: Decodable {
    let id: Int64
    let sessionKey: String
    let athleteId: Int64?
    let protocolId: String
    let dateTime: Int64
    let notes: String?
}

struct AndroidBackupAttempt: Decodable {
    let id: Int64
    let assessmentId: Int64
    let ordinal: Int
    let side: String?
    let source: String
    let detectedFps: Int
    let dropHeightCm: Double?
}

struct AndroidBackupAttemptEvent: Decodable {
    let attemptId: Int64
    let type: String
    let ordinal: Int
    let ptsUs: Int64
    let frameIndex: Int?
    let previousPtsUs: Int64?
    let nextPtsUs: Int64?
}

struct AndroidBackupAttemptMetric: Decodable {
    let attemptId: Int64
    let key: String
    let ordinal: Int
    let value: Double
    let unit: String
}

struct AndroidBackupAttemptCalibration: Decodable {
    let attemptId: Int64
    let frameIndex: Int
    let pointAX: Double
    let pointAY: Double
    let pointBX: Double
    let pointBY: Double
    let referenceLengthM: Double
    let metersPerPixel: Double
}

struct AndroidBackupAttemptSpatialMark: Decodable {
    let attemptId: Int64
    let type: String
    let frameIndex: Int
    let ptsUs: Int64
    let pointX: Double
    let pointY: Double
}

/// Strict decoder + deterministic ID mapping for Android manual backups.
public struct AndroidBackupImporter {
    public static let contract = "openjump-manual-backup"
    public static let supportedFormatVersion = 1
    public static let supportedRoomVersions = 9...17
    public static let maxInputBytes = 8 * 1024 * 1024

    let document: AndroidBackupDocument

    init(document: AndroidBackupDocument) {
        self.document = document
    }

    public static func decode(data: Data) throws -> AndroidBackupImporter {
        guard data.count <= maxInputBytes else {
            throw AppleDataExportError.tooLarge
        }
        let document: AndroidBackupDocument
        do {
            document = try JSONDecoder().decode(AndroidBackupDocument.self, from: data)
        } catch {
            throw AppleDataExportError.invalidSnapshot
        }
        guard document.contract == contract,
              document.formatVersion == supportedFormatVersion,
              supportedRoomVersions.contains(document.sourceRoomSchemaVersion) else {
            throw AppleDataExportError.invalidSnapshot
        }
        return AndroidBackupImporter(document: document)
    }

    /// Deterministic UUIDv5-style mapping: SHA-256 of
    /// `"openjump-android:<entity>:<id>"`, first 16 bytes with version /
    /// variant bits set. The same backup imported twice yields the same
    /// UUIDs (merge mode therefore never duplicates), on every platform.
    public static func deterministicUUID(entity: String, id: Int64) -> UUID {
        deterministicUUID(entity: entity, key: String(id))
    }

    public static func deterministicUUID(entity: String, key: String) -> UUID {
        var digest = PureSHA256.digest(of: Array("openjump-android:\(entity):\(key)".utf8))
        digest[6] = (digest[6] & 0x0F) | 0x50
        digest[8] = (digest[8] & 0x3F) | 0x80
        let hex = digest[0..<16].map { String(format: "%02x", $0) }.joined()
        let p1 = String(hex.prefix(8))
        let p2 = String(hex.dropFirst(8).prefix(4))
        let p3 = String(hex.dropFirst(12).prefix(4))
        let p4 = String(hex.dropFirst(16).prefix(4))
        let p5 = String(hex.dropFirst(20).prefix(12))
        let formatted = "\(p1)-\(p2)-\(p3)-\(p4)-\(p5)"
        return UUID(uuidString: formatted)!
    }
}
