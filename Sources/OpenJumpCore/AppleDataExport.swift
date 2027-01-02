import Foundation

/// Apple-specific backup formats. JSON v1/v2 backups restore atomically
/// (Slice 4C); neither format is an Android backup format.
public enum AppleExportFormat: Equatable, Sendable {
    case jsonBackup, analyticalCSV, mediaBackup
    public var fileExtension: String {
        switch self {
        case .jsonBackup: return "json"
        case .analyticalCSV: return "csv"
        case .mediaBackup: return "zip"
        }
    }
}

public enum AppleDataExportError: Error, Equatable { case tooLarge, invalidSnapshot, mediaUnavailable }

/// Admission limits bound rows and encoded bytes, NOT process RSS. Tests may
/// lower these limits, but callers cannot enlarge the production budgets.
public struct AppleExportLimits: Sendable {
    public var maxBytes = 8 * 1024 * 1024
    public var maxMediaBytes = 64 * 1024 * 1024
    public var profiles = 5_000
    public var measurements = 5_000
    public var metrics = 25_000
    public var events = 20_000
    public var analyses = 5_000
    public var groups = 500
    public var groupMembers = 20_000
    public var mobilityEvaluations = 5_000
    public var angleAnalyses = 2_000
    public var angleFrames = 10_000
    public var angleMarks = 50_000
    public var angleTemplates = 200
    public var fvpAssessments = 2_000
    public var fvpConditions = 20_000
    public var fvpAttempts = 100_000
    public var encoderSessions = 2_000
    public var encoderRepetitions = 50_000
    public var encoderRepMetrics = 350_000
    public var testingSessions = 500
    public var testingParticipants = 20_000
    public var testingSessionMeasurements = 20_000
    /// P2-9 optional archived-video envelopes. `maxArchivedVideoBytes` is kept
    /// below 4 GiB so a stored ZIP32 archive remains valid (videos are already
    /// compressed and are streamed, never held in memory).
    public var archivedVideos = 500
    public var maxArchivedVideoBytes: Int64 = 2 * 1024 * 1024 * 1024
    public static let standard = AppleExportLimits()
    public init() {}
    func validate() throws {
        let actual = [maxBytes, maxMediaBytes, profiles, measurements, metrics, events, analyses,
                      groups, groupMembers, mobilityEvaluations, angleAnalyses, angleFrames, angleMarks, angleTemplates, fvpAssessments, fvpConditions, fvpAttempts, encoderSessions, encoderRepetitions, encoderRepMetrics,
                      testingSessions, testingParticipants, testingSessionMeasurements]
        let ceilings = [8 * 1024 * 1024, 64 * 1024 * 1024, 5_000, 5_000, 25_000, 20_000, 5_000,
                        500, 20_000, 5_000, 2_000, 10_000, 50_000, 200, 2_000, 20_000, 100_000, 2_000, 50_000, 350_000,
                        500, 20_000, 20_000]
        guard zip(actual, ceilings).allSatisfy({ $0.0 >= 0 && $0.0 <= $0.1 }),
              archivedVideos >= 0, archivedVideos <= 500,
              maxArchivedVideoBytes >= 0,
              maxArchivedVideoBytes <= 2 * 1024 * 1024 * 1024 else {
            throw AppleDataExportError.tooLarge
        }
    }
}

/// Summary returned by URL/streaming media backup export (no archive bytes in
/// memory). Mirrors `AppleExportResult` counts plus archived video totals.
public struct AppleMediaBackupExportResult: Sendable {
    public let profileCount: Int
    public let measurementCount: Int
    public let metricCount: Int
    public let groupCount: Int
    public let mobilityCount: Int
    public let angleAnalysisCount: Int
    public let fvpAssessmentCount: Int
    public let encoderSessionCount: Int
    public let mediaIncluded: Bool
    public let angleImageCount: Int
    public let angleImageByteCount: Int64
    public let archivedVideoCount: Int
    public let archivedVideoByteCount: Int64
    public let createdAt: Date
}

public struct AppleExportResult: Sendable {
    public let format: AppleExportFormat
    public let data: Data
    public let profileCount: Int
    public let measurementCount: Int
    public let metricCount: Int
    public let groupCount: Int
    public let mobilityCount: Int
    public let angleAnalysisCount: Int
    public let fvpAssessmentCount: Int
    public let encoderSessionCount: Int
    public let mediaIncluded: Bool
    public let angleImageCount: Int
    public let angleImageByteCount: Int64
    public let createdAt: Date
}

// Explicit projections keep stored text (including empty versus NULL notes,
// unknown avatar keys and UUID spelling) instead of normalizing read models.
public struct AppleExportProfile: Codable, Sendable {
    let id: String
    let name: String
    let weightKg: Double?
    let heightCm: Double?
    let notes: String?
    let createdAt: Double
    let updatedAt: Double
    let archivedAt: Double?
    let avatarKey: String?
}

public struct AppleExportEvent: Codable, Sendable {
    let kind: JumpEventKind
    let ordinal: Int
    let frameIndex: Int
    let ptsUs: Int64
    let previousPtsUs: Int64?
    let nextPtsUs: Int64?
    var mark: JumpEventMark {
        JumpEventMark(kind: kind, frameIndex: frameIndex, ptsUs: ptsUs,
                      previousPtsUs: previousPtsUs, nextPtsUs: nextPtsUs)
    }
}

public struct AppleExportAnalysis: Codable, Sendable {
    let source: JumpVideoSource
    let sourceFrameCount: Int
    let sourceOriginUs: Int64
    let temporalState: JumpTemporalState
    let analysisVersion: Int
    let events: [AppleExportEvent]
}

/// Optional in v2. Earlier exports only stored the horizontal metrics.
struct AppleExportHorizontal: Codable, Sendable {
    struct Mark: Codable, Sendable {
        let type: SpatialMarkType
        let frameIndex: Int
        let ptsUs: Int64
        let point: ImagePoint
    }

    let frameIndex: Int
    let pointA: ImagePoint
    let pointB: ImagePoint
    let referenceLengthM: Double
    let metersPerPixel: Double
    let marks: [Mark]

    init(_ data: SavedHorizontalSpatialData) {
        frameIndex = data.calibration.frameIndex
        pointA = data.calibration.pointA
        pointB = data.calibration.pointB
        referenceLengthM = data.calibration.referenceLengthM
        metersPerPixel = data.calibration.metersPerPixel
        marks = data.marks.map { Mark(type: $0.type, frameIndex: $0.frameIndex, ptsUs: $0.ptsUs, point: $0.point) }
    }

    func validatedDraft(metrics: [SavedMetric]) throws -> HorizontalJumpDraft {
        guard Int32(exactly: frameIndex) != nil,
              marks.count == 2,
              marks.contains(where: { $0.type == .startPoint }),
              marks.contains(where: { $0.type == .landingHeel }),
              marks.allSatisfy({ Int32(exactly: $0.frameIndex) != nil && $0.ptsUs >= 0 }) else {
            throw AppleDataExportError.invalidSnapshot
        }
        let takeoff = marks.first(where: { $0.type == .startPoint })!
        let landing = marks.first(where: { $0.type == .landingHeel })!
        var draft = try HorizontalJumpDraft()
            .markCalibrationPoint(point: pointA, frameIndex: frameIndex)
            .markCalibrationPoint(point: pointB, frameIndex: frameIndex)
            .confirmCalibration(referenceLengthM: referenceLengthM)
        for mark in [takeoff, landing] {
            draft = try draft.markNextPoint(point: mark.point, frameIndex: mark.frameIndex, ptsUs: mark.ptsUs)
        }
        let computed = try SQLiteStore.horizontalMetrics(draft)
        guard let draftCalibration = draft.calibration,
              abs(draftCalibration.metersPerPixel - metersPerPixel)
                <= 1e-9 * max(1.0, abs(metersPerPixel)) else {
            throw AppleDataExportError.invalidSnapshot
        }
        // Recomputable metrics must agree with the spatial draft whenever they
        // are present. Non-recomputable Android extras (for example a
        // relative-distance estimate) are allowed to pass through.
        for key in ["DISTANCE_M", "FLIGHT_TIME_MS", "MEAN_HORIZONTAL_VELOCITY_MPS"] {
            let stored = metrics.filter { $0.key == key }
            guard !stored.isEmpty else { continue }
            guard stored.count == 1,
                  let expected = computed.first(where: { $0.key == key }),
                  let actual = stored.first,
                  actual.unit == expected.unit,
                  abs(actual.value - expected.value)
                    <= 1e-6 * max(1.0, abs(expected.value)) else {
                throw AppleDataExportError.invalidSnapshot
            }
        }
        return draft
    }
}

public struct AppleExportMeasurement: Codable, Sendable {
    let id: String
    let sessionKey: String
    let ownerID: String?
    let protocolKey: SavedProtocol
    let side: String?
    let dropHeightCm: Double?
    let recordedAt: Double
    let notes: String?
    let metrics: [SavedMetric]
    let analysis: AppleExportAnalysis?
    let horizontal: AppleExportHorizontal?

    private enum CodingKeys: String, CodingKey {
        case id, sessionKey, ownerID, protocolKey, side, dropHeightCm, recordedAt, notes, metrics, analysis, horizontal
    }
    init(
        id: String,
        sessionKey: String,
        ownerID: String?,
        protocolKey: SavedProtocol,
        side: String?,
        dropHeightCm: Double?,
        recordedAt: Double,
        notes: String?,
        metrics: [SavedMetric],
        analysis: AppleExportAnalysis?,
        horizontal: AppleExportHorizontal?
    ) {
        self.id = id
        self.sessionKey = sessionKey
        self.ownerID = ownerID
        self.protocolKey = protocolKey
        self.side = side
        self.dropHeightCm = dropHeightCm
        self.recordedAt = recordedAt
        self.notes = notes
        self.metrics = metrics
        self.analysis = analysis
        self.horizontal = horizontal
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        sessionKey = try container.decode(String.self, forKey: .sessionKey)
        ownerID = try container.decodeIfPresent(String.self, forKey: .ownerID)
        protocolKey = try container.decode(SavedProtocol.self, forKey: .protocolKey)
        side = try container.decodeIfPresent(String.self, forKey: .side)
        dropHeightCm = try container.decodeIfPresent(Double.self, forKey: .dropHeightCm)
        recordedAt = try container.decode(Double.self, forKey: .recordedAt)
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        metrics = try container.decode([SavedMetric].self, forKey: .metrics)
        analysis = try container.decodeIfPresent(AppleExportAnalysis.self, forKey: .analysis)
        horizontal = try container.decodeIfPresent(AppleExportHorizontal.self, forKey: .horizontal)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(sessionKey, forKey: .sessionKey)
        try container.encode(ownerID, forKey: .ownerID)
        try container.encode(protocolKey, forKey: .protocolKey)
        try container.encode(side, forKey: .side)
        try container.encode(dropHeightCm, forKey: .dropHeightCm)
        try container.encode(recordedAt, forKey: .recordedAt)
        try container.encode(notes, forKey: .notes)
        try container.encode(metrics, forKey: .metrics)
        // Explicit null means a validated legacy record, never an invented graph.
        try container.encode(analysis, forKey: .analysis)
        try container.encodeIfPresent(horizontal, forKey: .horizontal)
    }
}

public struct AppleExportGroup: Codable, Sendable {
    let id: String
    let name: String
    let notes: String?
    let createdAt: Double
    let updatedAt: Double
    let archivedAt: Double?
}

public struct AppleExportGroupMember: Codable, Sendable {
    let groupID: String
    let athleteID: String
}

public struct AppleExportMobilityEvaluation: Codable, Sendable {
    let id: String
    let ownerID: String
    let createdAt: Double
    let readings: [MobilityReading]
    let notes: String
    let protocolVersion: Int
}

public struct AppleExportAngleMark: Codable, Sendable {
    let id: String
    let ordinal: Int
    let name: String
    let colorArgb: Int32
    let visible: Bool
    let pointAX: Double
    let pointAY: Double
    let pointBX: Double
    let pointBY: Double
    let pointCX: Double
    let pointCY: Double
}

public struct AppleExportAngleFrame: Codable, Sendable {
    let id: String
    let ordinal: Int
    let assignedFrameIndex: Int
    let reportedFrameIndex: Int?
    let assignedPtsUs: Int64
    let reportedPtsUs: Int64?
    let encodedWidth: Int
    let encodedHeight: Int
    let presentationWidth: Int
    let presentationHeight: Int
    let rotationDegrees: Int
    let geometryVersion: Int
    let imageKey: String
    let imageWidth: Int
    let imageHeight: Int
    let imageByteCount: Int64
    let imageSha256: String
    let imageMimeType: String
    let marks: [AppleExportAngleMark]
}

public struct AppleExportAngleAnalysis: Codable, Sendable {
    let id: String
    let analysisFormat: String
    let sessionKey: String
    let ownerID: String?
    let createdAt: Double
    let updatedAt: Double
    let revision: Int
    let frames: [AppleExportAngleFrame]
    let readingPreset: String?
    let readingFormula: String?
    let placementTemplateKey: String?
    let side: String?
    let originSessionKey: String?
}

public struct AppleExportAngleTemplate: Codable, Sendable {
    let id: String
    let templateKey: String
    let name: String
    let baseTemplateKey: String
    let landmarkA: String?
    let landmarkB: String?
    let landmarkC: String?
    let setupNote: String?
    let defaultPreset: String
    let createdAt: Double
    let updatedAt: Double
    let archivedAt: Double?
}

/// Optional archived source video carried by a media backup (P2-9). The ZIP
/// entry name is derived: `videos/<kind>/<lowercase id>/<fileName>`; restore
/// validates the derived path, entity existence, size and streaming SHA-256.
public struct AppleExportArchivedVideo: Codable, Sendable {
    let id: String
    let kind: String
    let fileName: String
    let byteCount: Int64
    let sha256: String
}


public struct AppleExportFvpAttempt: Codable, Sendable {
    let id: String
    let ordinal: Int
    let heightM: Double
    let method: String
    let flightTimeS: Double?
    let sourceFps: Double?
    let sourceMeasurementID: String?
    let valid: Bool
    let exclusionReason: String?
    let notes: String?
}

public struct AppleExportFvpCondition: Codable, Sendable {
    let id: String
    let ordinal: Int
    let conditionKey: String
    let addedLoadKg: Double
    let totalMassKg: Double
    let pushOffM: Double
    let selectedHeightM: Double
    let selectedAttemptOrdinal: Int?
    let addedLoadSource: String
    let addedLoadMeasuredAt: Double?
    let attempts: [AppleExportFvpAttempt]
}

public struct AppleExportFvpAssessment: Codable, Sendable {
    let id: String
    let sessionKey: String
    let ownerID: String?
    let protocolKey: String
    let recordedAt: Double
    let bodyMassKg: Double
    let bodyMassSource: String
    let pushOffMode: String
    let pushOffM: Double
    let pushOffSource: String
    let pushOffLandmark: String?
    let pushOffLandmarkHeightCm: Double?
    let pushOffProtocol: String?
    let pushOffMeasuredAt: Double?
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
    let acquiredAt: Double?
    let acquisitionContextKind: String
    let acquisitionContextKey: String?
    let bodyMassMeasurement: String
    let bodyMassMeasuredAt: Double?
    let conditions: [AppleExportFvpCondition]
}


public struct AppleExportEncoderMetric: Codable, Sendable {
    let key: String
    let value: Double?
    let unit: String
    let validity: String
    let reason: String?
}

public struct AppleExportEncoderRepetition: Codable, Sendable {
    let id: String
    let ordinal: Int
    let startSample: Int
    let endSample: Int
    let eccentricStartSample: Int
    let eccentricEndSample: Int
    let concentricStartSample: Int
    let concentricEndSample: Int
    let quality: String
    let reasons: [String]
    let metrics: [AppleExportEncoderMetric]
}

public struct AppleExportEncoderSession: Codable, Sendable {
    let id: String
    let sessionKey: String
    let ownerID: String?
    let exercise: String
    let loadKg: Double
    let recordedAt: Double
    let sourceKind: String?
    let observedFps: Double?
    let nominalFps: Double?
    let captureFps: Double?
    let timingMode: String
    let slowMotionFactor: Double
    let calibrationFrameIndex: Int?
    let calibrationPointAX: Double?
    let calibrationPointAY: Double?
    let calibrationPointBX: Double?
    let calibrationPointBY: Double?
    let referenceLengthM: Double?
    let metersPerPixel: Double?
    let analysisVersion: Int
    let bestMcv: Double?
    let setVelocityLoss: Double?
    let notes: String?
    let config: EncoderAnalysisConfig
    let repetitions: [AppleExportEncoderRepetition]
    let trace: [SavedEncoderSample]
}

public struct AppleExportTestingParticipant: Codable, Sendable {
    let athleteID: String
    let ordinal: Int
    let skippedAt: Double?
}

public struct AppleExportTestingSession: Codable, Sendable {
    let id: String
    let groupID: String?
    let groupNameSnapshot: String
    let family: String
    let protocolKey: SavedProtocol
    let side: String?
    let dropHeightCm: Double?
    let targetAttempts: Int
    let status: TestingStatus
    let currentOrdinal: Int
    let createdAt: Double
    let updatedAt: Double
    let completedAt: Double?
    let participants: [AppleExportTestingParticipant]
    let measurementIDs: [String]
}

struct AppleBoundedExportBytes {
    private(set) var data = Data()
    let limit: Int
    mutating func append(_ bytes: Data) throws {
        try Task.checkCancellation()
        guard limit >= 0, data.count <= limit, bytes.count <= limit - data.count else {
            throw AppleDataExportError.tooLarge
        }
        data.append(bytes)
    }
    mutating func append(_ text: String) throws { try append(Data(text.utf8)) }
}

public enum AppleDataExport {
    static let csvColumns = [
        "schema_version", "measurement_id", "session_key", "recorded_at_epoch_seconds", "date_time_utc",
        "athlete_id", "athlete_name_current", "protocol_key", "side", "drop_height_cm", "metric_key",
        "metric_value", "metric_unit", "metric_ordinal", "analysis_source", "analysis_version",
        "source_frame_count", "source_origin_us", "temporal_state", "movement_start_frame",
        "movement_start_pts_us", "initial_contact_frame", "initial_contact_pts_us", "takeoff_frame",
        "takeoff_pts_us", "landing_frame", "landing_pts_us", "notes"
    ]
    private struct Header: Encodable {
        let contract = "openjump-apple-backup"
        let formatVersion = 2
        let sourceSchemaVersion = 10
        let dateEncoding = "unix-seconds"
        let canonicalUnits = true
        let mediaIncluded: Bool
        let preferencesIncluded = false
        let restorationSupported = true
        let androidCompatible = false
        let createdAtEpochSeconds: Double
    }
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }
    static func jsonPrefix(createdAt: Date, includeMedia: Bool = false) throws -> Data {
        guard createdAt.timeIntervalSince1970.isFinite else { throw AppleDataExportError.invalidSnapshot }
        var bytes = try encoder().encode(Header(
            mediaIncluded: includeMedia,
            createdAtEpochSeconds: createdAt.timeIntervalSince1970
        ))
        // JSONEncoder emits one object. Append arrays without holding a second
        // whole-database DTO; each profile/record is encoded independently.
        guard bytes.last == 125 else { throw AppleDataExportError.invalidSnapshot }
        bytes.removeLast()
        bytes.append(contentsOf: ",\"athletes\":[".utf8)
        return bytes
    }

    /// Harden only text cells. Canonical numeric negatives remain numbers.
    static func csvText(_ raw: String) -> String {
        let scalars = raw.unicodeScalars
        let trimmed = scalars.drop(while: { [UInt32(32), 9, 13, 10].contains($0.value) })
        let startsControl = [UInt32(9), 13, 10].contains(scalars.first?.value ?? 0)
        let startsFormula = [UInt32(61), 43, 45, 64].contains(trimmed.first?.value ?? 0)
        let value = startsControl || startsFormula ? "'" + raw : raw
        if value.unicodeScalars.contains(where: { [UInt32(44), 34, 13, 10].contains($0.value) }) {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
    static func number(_ value: Double) throws -> String {
        guard value.isFinite else { throw AppleDataExportError.invalidSnapshot }
        return String(value)
    }
    static func csvRow(_ item: AppleExportMeasurement, metric: SavedMetric, ownerName: String?) throws -> String {
        // Numeric epoch seconds preserve the exact stored timestamp. The UTC
        // companion is a readable millisecond display, not the fidelity field.
        guard (-62_135_596_800..<253_402_300_800).contains(item.recordedAt) else {
            throw AppleDataExportError.invalidSnapshot
        }
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let utc = formatter.string(from: Date(timeIntervalSince1970: item.recordedAt))
        let analysis = item.analysis
        var eventCells: [String] = []
        for kind in [JumpEventKind.movementStart, .initialContact, .takeoff, .landing] {
            let event = analysis?.events.first(where: { $0.kind == kind })
            eventCells += [event.map { String($0.frameIndex) } ?? "", event.map { String($0.ptsUs) } ?? ""]
        }
        let drop = try item.dropHeightCm.map { try number($0) } ?? ""
        var cells: [String] = ["1", csvText(item.id), csvText(item.sessionKey), try number(item.recordedAt), utc,
                     csvText(item.ownerID ?? ""), csvText(ownerName ?? ""), item.protocolKey.rawValue,
                     csvText(item.side ?? ""), drop, csvText(metric.key), try number(metric.value),
                     csvText(metric.unit), String(metric.ordinal), analysis?.source.rawValue ?? "",
                     analysis.map { String($0.analysisVersion) } ?? "",
                     analysis.map { String($0.sourceFrameCount) } ?? "", analysis.map { String($0.sourceOriginUs) } ?? "",
                     analysis?.temporalState.rawValue ?? ""]
        cells += eventCells
        cells.append(csvText(item.notes ?? ""))
        guard cells.count == csvColumns.count else { throw AppleDataExportError.invalidSnapshot }
        return cells.joined(separator: ",") + "\r\n"
    }
}
