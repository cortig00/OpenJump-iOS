import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif

/// Origin kind of a backup file offered for import.
public enum BackupSourceKind: String, Equatable, Sendable {
    case appleV1 = "APPLE_V1"
    case appleV2 = "APPLE_V2"
    case appleMediaV1 = "APPLE_MEDIA_V1"
    case androidV1 = "ANDROID_V1"
}

/// How an import treats existing rows.
public enum BackupImportMode: String, Equatable, Sendable {
    case replaceAll = "REPLACE_ALL"
    case mergeSkippingExisting = "MERGE_SKIPPING_EXISTING"
}

/// Pre-restore summary parsed without mutating local data.
public struct BackupPreviewSummary: Equatable, Sendable {
    public let sourceKind: BackupSourceKind
    public let athleteCount: Int
    public let measurementCount: Int
    public let encoderSessionCount: Int
    public let mobilityCount: Int
    public let angleAnalysisCount: Int
    public let fvpAssessmentCount: Int
    public let hasVideoSection: Bool
    public let archivedVideoCount: Int

    public init(
        sourceKind: BackupSourceKind,
        athleteCount: Int,
        measurementCount: Int,
        encoderSessionCount: Int,
        mobilityCount: Int = 0,
        angleAnalysisCount: Int = 0,
        fvpAssessmentCount: Int = 0,
        hasVideoSection: Bool = false,
        archivedVideoCount: Int = 0
    ) {
        self.sourceKind = sourceKind
        self.athleteCount = athleteCount
        self.measurementCount = measurementCount
        self.encoderSessionCount = encoderSessionCount
        self.mobilityCount = mobilityCount
        self.angleAnalysisCount = angleAnalysisCount
        self.fvpAssessmentCount = fvpAssessmentCount
        self.hasVideoSection = hasVideoSection
        self.archivedVideoCount = archivedVideoCount
    }
}

/// Outcome of a restore/import operation. Android-only domains that are
/// never imported are counted explicitly in `skipped*`, never dropped
/// silently.
public struct BackupImportReport: Equatable, Sendable {
    public let sourceKind: BackupSourceKind
    public let athletesImported: Int
    public let groupsImported: Int
    public let membershipsImported: Int
    public let measurementsImported: Int
    public let mobilityEvaluationsImported: Int
    public let angleAnalysesImported: Int
    public let angleTemplatesImported: Int
    public let testingSessionsImported: Int
    public let fvpAssessmentsImported: Int
    public let encoderSessionsImported: Int
    public let angleImagesRestored: Int
    public let angleImagesReused: Int
    public let archivedVideosRestored: Int
    public let archivedVideosSkipped: Int
    public let skippedEncoderSessions: Int
    public let skippedFvpAssessments: Int
    public let skippedTestingSessions: Int
    public let skippedLegacyAngleAnalyses: Int
    public let skippedUnsupportedAssessments: Int
    public let warnings: [String]

    public init(
        sourceKind: BackupSourceKind,
        athletesImported: Int = 0,
        groupsImported: Int = 0,
        membershipsImported: Int = 0,
        measurementsImported: Int = 0,
        mobilityEvaluationsImported: Int = 0,
        angleAnalysesImported: Int = 0,
        angleTemplatesImported: Int = 0,
        testingSessionsImported: Int = 0,
        fvpAssessmentsImported: Int = 0,
        encoderSessionsImported: Int = 0,
        angleImagesRestored: Int = 0,
        angleImagesReused: Int = 0,
        archivedVideosRestored: Int = 0,
        archivedVideosSkipped: Int = 0,
        skippedEncoderSessions: Int = 0,
        skippedFvpAssessments: Int = 0,
        skippedTestingSessions: Int = 0,
        skippedLegacyAngleAnalyses: Int = 0,
        skippedUnsupportedAssessments: Int = 0,
        warnings: [String] = []
    ) {
        self.sourceKind = sourceKind
        self.athletesImported = athletesImported
        self.groupsImported = groupsImported
        self.membershipsImported = membershipsImported
        self.measurementsImported = measurementsImported
        self.mobilityEvaluationsImported = mobilityEvaluationsImported
        self.angleAnalysesImported = angleAnalysesImported
        self.angleTemplatesImported = angleTemplatesImported
        self.testingSessionsImported = testingSessionsImported
        self.fvpAssessmentsImported = fvpAssessmentsImported
        self.encoderSessionsImported = encoderSessionsImported
        self.angleImagesRestored = angleImagesRestored
        self.angleImagesReused = angleImagesReused
        self.archivedVideosRestored = archivedVideosRestored
        self.archivedVideosSkipped = archivedVideosSkipped
        self.skippedEncoderSessions = skippedEncoderSessions
        self.skippedFvpAssessments = skippedFvpAssessments
        self.skippedTestingSessions = skippedTestingSessions
        self.skippedLegacyAngleAnalyses = skippedLegacyAngleAnalyses
        self.skippedUnsupportedAssessments = skippedUnsupportedAssessments
        self.warnings = warnings
    }
}

/// Cheap backup-kind detection from the JSON header (no state mutated).
public enum BackupDetector {
    public static func detect(data: Data) -> BackupSourceKind? {
        if data.count >= 4, Array(data.prefix(4)) == [0x50, 0x4B, 0x03, 0x04] {
            let limits = AppleExportLimits.standard
            guard let entries = try? StoredZipArchive.read(
                data,
                maxEntries: limits.angleFrames + 1,
                maxEntryBytes: PrivateAngleImageStore.maxImageBytes,
                maxTotalEntryBytes: limits.maxMediaBytes
            ), let manifest = entries.first(where: { $0.name == "manifest.json" })?.data,
               let object = try? JSONSerialization.jsonObject(with: manifest),
               let dictionary = object as? [String: Any],
               dictionary["contract"] as? String == "openjump-apple-backup",
               dictionary["formatVersion"] as? Int == 2,
               dictionary["mediaIncluded"] as? Bool == true else {
                return nil
            }
            return .appleMediaV1
        }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any],
              let contract = dictionary["contract"] as? String,
              let formatVersion = dictionary["formatVersion"] as? Int else {
            return nil
        }
        if dictionary["mediaIncluded"] as? Bool == true {
            // A media-claiming JSON manifest is not restorable on its own;
            // only the ZIP media archive (detected above) is valid.
            return nil
        }
        switch contract {
        case "openjump-apple-backup":
            switch formatVersion {
            case 1: return .appleV1
            case 2: return .appleV2
            default: return nil
            }
        case AndroidBackupImporter.contract:
            return formatVersion == AndroidBackupImporter.supportedFormatVersion ? .androidV1 : nil
        default:
            return nil
        }
    }
}

struct AppleBackupDocumentDTO: Decodable {
    let contract: String
    let formatVersion: Int
    let sourceSchemaVersion: Int?
    let mediaIncluded: Bool?
    let athletes: [AppleExportProfile]
    let measurements: [AppleExportMeasurement]
    let athleteGroups: [AppleExportGroup]?
    let athleteGroupMembers: [AppleExportGroupMember]?
    let mobilityEvaluations: [AppleExportMobilityEvaluation]?
    let angleAnalyses: [AppleExportAngleAnalysis]?
    let angleTemplates: [AppleExportAngleTemplate]?
    let testingSessions: [AppleExportTestingSession]?
    /// Optional P2-9 media-only sections; absent in metadata backups/old files.
    let videosIncluded: Bool?
    let archivedVideos: [AppleExportArchivedVideo]?
    let fvpAssessments: [AppleExportFvpAssessment]?
    let encoderSessions: [AppleExportEncoderSession]?
}

extension SQLiteStore {
    /// Deletes every backup-owned row in FK-safe child-first order.
    func deleteAllBackupRows() throws {
        for table in [
            "encoder_session_traces", "encoder_rep_metrics", "encoder_repetitions", "encoder_sessions",
            "fvp_attempts", "fvp_conditions", "fvp_assessments",
            "testing_session_measurements", "testing_participants", "testing_sessions",
            "angle_analysis_marks", "angle_analysis_frames", "angle_analyses", "angle_templates",
            "mobility_evaluations", "assessment_spatial_marks", "assessment_calibrations",
            "assessment_events", "assessment_analysis", "attempt_metrics", "assessments",
            "athlete_group_members", "athlete_groups", "athletes",
        ] {
            try Self.execute(connection, "DELETE FROM \(table)")
        }
    }

    func checkForeignKeys() throws {
        let stmt = try prepare("PRAGMA foreign_key_check")
        defer { sqlite3_finalize(stmt) }
        let step = sqlite3_step(stmt)
        guard step == SQLITE_DONE else {
            if step == SQLITE_ROW { throw StoreError.sqlite("foreign key violation after import") }
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
    }

    // MARK: - Apple backup restore (v1 + v2)

    /// Atomic restore of an Apple JSON backup. Full preflight validation
    /// (limits, UUID uniqueness, FK coverage, temporal recomputation,
    /// mobility/angle shape validation) runs before any write; the
    /// replace itself is one transaction with rollback on any failure,
    /// so the previous database stays intact on error.
    public func restoreAppleBackup(from data: Data, limits: AppleExportLimits = .standard) throws -> BackupImportReport {
        try restoreAppleBackupImpl(
            from: data,
            limits: limits,
            angleImageKeyMap: [:],
            allowMediaIncluded: false
        )
    }

    /// Internal restore used by both JSON and media-archive entry points.
    /// `angleImageKeyMap` remaps restored frame keys after images have been
    /// published without overwriting foreign content.
    func restoreAppleBackupImpl(
        from data: Data,
        limits: AppleExportLimits,
        angleImageKeyMap: [String: String],
        allowMediaIncluded: Bool,
        allowArchivedVideos: Bool = false,
        angleImagesRestored: Int = 0,
        angleImagesReused: Int = 0,
        archivedVideosRestored: Int = 0,
        archivedVideosSkipped: Int = 0
    ) throws -> BackupImportReport {
        try limits.validate()
        guard data.count <= limits.maxBytes else { throw AppleDataExportError.tooLarge }

        let document: AppleBackupDocumentDTO
        do {
            document = try JSONDecoder().decode(AppleBackupDocumentDTO.self, from: data)
        } catch {
            throw AppleDataExportError.invalidSnapshot
        }
        guard document.contract == "openjump-apple-backup",
              document.formatVersion == 1 || document.formatVersion == 2 else {
            throw AppleDataExportError.invalidSnapshot
        }
        if document.mediaIncluded == true && !allowMediaIncluded {
            throw AppleDataExportError.invalidSnapshot
        }
        // Archived videos live only in media ZIPs and are installed by the
        // media restore wrapper around the DB transaction.
        let hasArchivedVideoSection = document.videosIncluded == true
            || !(document.archivedVideos ?? []).isEmpty
        if hasArchivedVideoSection && !allowArchivedVideos {
            throw AppleDataExportError.invalidSnapshot
        }
        let isV2 = document.formatVersion == 2
        let groupsDTO = document.athleteGroups ?? []
        let membersDTO = document.athleteGroupMembers ?? []
        let mobilityDTO = document.mobilityEvaluations ?? []
        let anglesDTO = document.angleAnalyses ?? []
        let fvpDTO = document.fvpAssessments ?? []
        let encoderDTO = document.encoderSessions ?? []
        let testingDTO = document.testingSessions ?? []

        // ---- Preflight: build and validate every model before writing.
        var horizontalDrafts: [UUID: HorizontalJumpDraft] = [:]
        var builtTestingSessions: [(session: TestingSession, participants: [TestingParticipant], measurementIDs: [UUID])] = []
        let (athletes, groups, members, measurements, drafts, mobility, angles, fvp, encoderSessions, templates): (
            [Athlete], [AthleteGroup], [(UUID, UUID)], [SavedMeasurement],
            [UUID: TemporalJumpDraft], [SavedMobilityEvaluation], [SavedAngleAnalysis], [SavedFvpAssessment],
            [SavedEncoderSession], [AngleCustomTemplate]
        )
        do {
            var athleteIDs = Set<UUID>()
            var builtAthletes: [Athlete] = []
            for dto in document.athletes {
                guard let id = UUID(uuidString: dto.id), athleteIDs.insert(id).inserted else {
                    throw AppleDataExportError.invalidSnapshot
                }
                builtAthletes.append(try Athlete(
                    id: id, name: dto.name, weightKg: dto.weightKg, heightCm: dto.heightCm,
                    notes: dto.notes,
                    createdAt: Date(timeIntervalSince1970: dto.createdAt),
                    updatedAt: Date(timeIntervalSince1970: dto.updatedAt),
                    archivedAt: dto.archivedAt.map { Date(timeIntervalSince1970: $0) },
                    avatarKey: dto.avatarKey
                ))
            }

            var groupIDs = Set<UUID>()
            var builtGroups: [AthleteGroup] = []
            for dto in groupsDTO {
                guard let id = UUID(uuidString: dto.id), groupIDs.insert(id).inserted else {
                    throw AppleDataExportError.invalidSnapshot
                }
                builtGroups.append(try AthleteGroup(
                    id: id, name: dto.name, notes: dto.notes,
                    createdAt: Date(timeIntervalSince1970: dto.createdAt),
                    updatedAt: Date(timeIntervalSince1970: dto.updatedAt),
                    archivedAt: dto.archivedAt.map { Date(timeIntervalSince1970: $0) }
                ))
            }

            var memberPairs = Set<[String]>()
            var builtMembers: [(UUID, UUID)] = []
            for dto in membersDTO {
                guard let groupID = UUID(uuidString: dto.groupID),
                      let athleteID = UUID(uuidString: dto.athleteID),
                      groupIDs.contains(groupID), athleteIDs.contains(athleteID),
                      memberPairs.insert(["\(groupID.uuidString)|\(athleteID.uuidString)"]).inserted else {
                    throw AppleDataExportError.invalidSnapshot
                }
                builtMembers.append((groupID, athleteID))
            }

            var measurementIDs = Set<UUID>()
            var sessionKeys = Set<String>()
            var builtMeasurements: [SavedMeasurement] = []
            var builtDrafts: [UUID: TemporalJumpDraft] = [:]
            for dto in document.measurements {
                guard let id = UUID(uuidString: dto.id), measurementIDs.insert(id).inserted,
                      sessionKeys.insert(dto.sessionKey).inserted else {
                    throw AppleDataExportError.invalidSnapshot
                }
                let ownerID = try dto.ownerID.map { raw -> UUID in
                    guard let uuid = UUID(uuidString: raw), athleteIDs.contains(uuid) else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    return uuid
                }
                let measurement = try SavedMeasurement(
                    id: id, sessionKey: dto.sessionKey, ownerID: ownerID,
                    protocolKey: dto.protocolKey, side: dto.side,
                    dropHeightCm: dto.dropHeightCm,
                    recordedAt: Date(timeIntervalSince1970: dto.recordedAt),
                    notes: dto.notes, metrics: dto.metrics
                )
                if let analysis = dto.analysis {
                    guard let ownerID else { throw AppleDataExportError.invalidSnapshot }
                    try Self.validateTemporalMetrics(dto.metrics, protocolKey: dto.protocolKey)
                    let draft = TemporalJumpDraft(
                        sessionKey: dto.sessionKey, ownerID: ownerID,
                        protocolKey: dto.protocolKey, side: dto.side,
                        dropHeightCm: dto.dropHeightCm,
                        recordedAt: Date(timeIntervalSince1970: dto.recordedAt),
                        notes: dto.notes, source: analysis.source,
                        sourceFrameCount: analysis.sourceFrameCount,
                        sourceOriginUs: analysis.sourceOriginUs,
                        temporalState: analysis.temporalState,
                        events: analysis.events.map(\.mark)
                    )
                    try draft.validate()
                    guard try TemporalJumpEngine.calculate(draft: draft) == dto.metrics else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    builtDrafts[id] = draft
                }
                if let horizontal = dto.horizontal {
                    guard isV2, dto.protocolKey == .horizontal, dto.analysis == nil else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    horizontalDrafts[id] = try horizontal.validatedDraft(metrics: dto.metrics)
                }
                builtMeasurements.append(measurement)
            }

            var mobilityIDs = Set<UUID>()
            var builtMobility: [SavedMobilityEvaluation] = []
            for dto in mobilityDTO {
                guard let id = UUID(uuidString: dto.id), mobilityIDs.insert(id).inserted,
                      let ownerID = UUID(uuidString: dto.ownerID), athleteIDs.contains(ownerID) else {
                    throw AppleDataExportError.invalidSnapshot
                }
                builtMobility.append(try SavedMobilityEvaluation(
                    id: id, ownerID: ownerID,
                    createdAt: Date(timeIntervalSince1970: dto.createdAt),
                    readings: dto.readings, notes: dto.notes,
                    protocolVersion: dto.protocolVersion
                ).validate())
            }

            var templateIDs = Set<UUID>()
            var templateKeys = Set<String>()
            var builtTemplates: [AngleCustomTemplate] = []
            for dto in document.angleTemplates ?? [] {
                guard let id = UUID(uuidString: dto.id), templateIDs.insert(id).inserted,
                      let base = AnglePlacementTemplate(rawValue: dto.baseTemplateKey),
                      let preset = AngleClinicalPreset(rawValue: dto.defaultPreset) else {
                    throw AppleDataExportError.invalidSnapshot
                }
                let template: AngleCustomTemplate
                do {
                    template = try AngleCustomTemplate(
                        id: id, name: dto.name, baseTemplate: base,
                        landmarkA: dto.landmarkA, landmarkB: dto.landmarkB,
                        landmarkC: dto.landmarkC, setupNote: dto.setupNote,
                        defaultPreset: preset,
                        createdAt: Date(timeIntervalSince1970: dto.createdAt),
                        updatedAt: Date(timeIntervalSince1970: dto.updatedAt),
                        archivedAt: dto.archivedAt.map { Date(timeIntervalSince1970: $0) }
                    )
                } catch { throw AppleDataExportError.invalidSnapshot }
                guard dto.templateKey == template.templateKey,
                      templateKeys.insert(template.templateKey).inserted else {
                    throw AppleDataExportError.invalidSnapshot
                }
                builtTemplates.append(template)
            }

            var angleIDs = Set<UUID>()
            var angleSessions = Set<String>()
            var frameIDs = Set<UUID>()
            var markIDs = Set<UUID>()
            var imageKeys = Set<String>()
            var builtAngles: [SavedAngleAnalysis] = []
            for dto in anglesDTO {
                guard let id = UUID(uuidString: dto.id), angleIDs.insert(id).inserted,
                      angleSessions.insert(dto.sessionKey).inserted else {
                    throw AppleDataExportError.invalidSnapshot
                }
                let ownerID = try dto.ownerID.map { raw -> UUID in
                    guard let uuid = UUID(uuidString: raw), athleteIDs.contains(uuid) else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    return uuid
                }
                var frames: [SavedAngleFrame] = []
                for frameDTO in dto.frames {
                    let finalImageKey = angleImageKeyMap[frameDTO.imageKey] ?? frameDTO.imageKey
                    guard let frameID = UUID(uuidString: frameDTO.id),
                          frameIDs.insert(frameID).inserted,
                          imageKeys.insert(finalImageKey).inserted else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    let marks = try frameDTO.marks.map { markDTO -> SavedAngleMark in
                        guard let markID = UUID(uuidString: markDTO.id),
                              markIDs.insert(markID).inserted else {
                            throw AppleDataExportError.invalidSnapshot
                        }
                        return try SavedAngleMark(
                            id: markID, ordinal: markDTO.ordinal, name: markDTO.name,
                            colorArgb: markDTO.colorArgb, visible: markDTO.visible,
                            pointAX: markDTO.pointAX, pointAY: markDTO.pointAY,
                            pointBX: markDTO.pointBX, pointBY: markDTO.pointBY,
                            pointCX: markDTO.pointCX, pointCY: markDTO.pointCY
                        )
                    }
                    frames.append(try SavedAngleFrame(
                        id: frameID, ordinal: frameDTO.ordinal,
                        assignedFrameIndex: frameDTO.assignedFrameIndex,
                        reportedFrameIndex: frameDTO.reportedFrameIndex,
                        assignedPtsUs: frameDTO.assignedPtsUs,
                        reportedPtsUs: frameDTO.reportedPtsUs,
                        encodedWidth: frameDTO.encodedWidth, encodedHeight: frameDTO.encodedHeight,
                        presentationWidth: frameDTO.presentationWidth,
                        presentationHeight: frameDTO.presentationHeight,
                        rotationDegrees: frameDTO.rotationDegrees,
                        geometryVersion: frameDTO.geometryVersion,
                        imageKey: finalImageKey,
                        imageWidth: frameDTO.imageWidth, imageHeight: frameDTO.imageHeight,
                        imageByteCount: frameDTO.imageByteCount,
                        imageSha256: frameDTO.imageSha256,
                        imageMimeType: frameDTO.imageMimeType,
                        marks: marks
                    ))
                }
                let readingPreset: AngleClinicalPreset?
                if let raw = dto.readingPreset {
                    guard let parsed = AngleClinicalPreset(rawValue: raw) else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    readingPreset = parsed
                } else {
                    readingPreset = nil
                }
                let readingFormula: AngleReadingFormula?
                if let raw = dto.readingFormula {
                    guard let parsed = AngleReadingFormula(rawValue: raw) else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    readingFormula = parsed
                } else {
                    readingFormula = nil
                }
                builtAngles.append(try SavedAngleAnalysis(
                    id: id, analysisFormat: dto.analysisFormat, sessionKey: dto.sessionKey,
                    ownerID: ownerID,
                    createdAt: Date(timeIntervalSince1970: dto.createdAt),
                    updatedAt: Date(timeIntervalSince1970: dto.updatedAt),
                    revision: dto.revision, frames: frames,
                    readingPreset: readingPreset,
                    readingFormula: readingFormula,
                    placementTemplateKey: dto.placementTemplateKey,
                    side: try dto.side.map { raw -> AngleBodySide in
                        guard let parsed = AngleBodySide(rawValue: raw) else {
                            throw AppleDataExportError.invalidSnapshot
                        }
                        return parsed
                    },
                    originSessionKey: dto.originSessionKey
                ))
            }

            var fvpIDs = Set<UUID>()
            var fvpSessions = Set<String>()
            var fvpConditionIDs = Set<UUID>()
            var fvpAttemptIDs = Set<UUID>()
            var builtFvp: [SavedFvpAssessment] = []
            for dto in fvpDTO {
                guard let id = UUID(uuidString: dto.id), fvpIDs.insert(id).inserted,
                      fvpSessions.insert(dto.sessionKey).inserted,
                      let ownerID = dto.ownerID.flatMap({ UUID(uuidString: $0) }),
                      athleteIDs.contains(ownerID),
                      let fvpProtocol = FvpProtocol(rawValue: dto.protocolKey),
                      let bodyMassSource = FvpBodyMassSource(rawValue: dto.bodyMassSource),
                      let pushOffMode = FvpPushOffMode(rawValue: dto.pushOffMode),
                      let pushOffSource = FvpPushOffSource(rawValue: dto.pushOffSource) else {
                    throw AppleDataExportError.invalidSnapshot
                }
                var conditions: [SavedFvpCondition] = []
                for cDTO in dto.conditions {
                    guard let conditionID = UUID(uuidString: cDTO.id), fvpConditionIDs.insert(conditionID).inserted else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    var attempts: [SavedFvpAttempt] = []
                    for aDTO in cDTO.attempts {
                        guard let attemptID = UUID(uuidString: aDTO.id), fvpAttemptIDs.insert(attemptID).inserted,
                              let method = FvpMeasureMethod(rawValue: aDTO.method) else {
                            throw AppleDataExportError.invalidSnapshot
                        }
                        let sourceMeasurementID = try aDTO.sourceMeasurementID.map { raw -> UUID in
                            guard let uuid = UUID(uuidString: raw), measurementIDs.contains(uuid) else {
                                throw AppleDataExportError.invalidSnapshot
                            }
                            return uuid
                        }
                        attempts.append(SavedFvpAttempt(
                            id: attemptID, ordinal: aDTO.ordinal, heightM: aDTO.heightM, method: method,
                            flightTimeS: aDTO.flightTimeS, sourceFps: aDTO.sourceFps,
                            sourceMeasurementID: sourceMeasurementID, valid: aDTO.valid,
                            exclusionReason: aDTO.exclusionReason, notes: aDTO.notes
                        ))
                    }
                    conditions.append(SavedFvpCondition(
                        id: conditionID, ordinal: cDTO.ordinal, conditionKey: cDTO.conditionKey,
                        addedLoadKg: cDTO.addedLoadKg, totalMassKg: cDTO.totalMassKg,
                        pushOffM: cDTO.pushOffM, selectedHeightM: cDTO.selectedHeightM,
                        selectedAttemptOrdinal: cDTO.selectedAttemptOrdinal,
                        addedLoadSource: cDTO.addedLoadSource,
                        addedLoadMeasuredAt: cDTO.addedLoadMeasuredAt.map { Date(timeIntervalSince1970: $0) },
                        attempts: attempts
                    ))
                }
                var warnings: [FvpWarning] = []
                if !dto.warningsCsv.isEmpty {
                    warnings = try dto.warningsCsv.split(separator: ",").map { raw -> FvpWarning in
                        guard let warning = FvpWarning(rawValue: String(raw)) else {
                            throw AppleDataExportError.invalidSnapshot
                        }
                        return warning
                    }
                }
                let assessment = SavedFvpAssessment(
                    id: id, sessionKey: dto.sessionKey, ownerID: ownerID, fvpProtocol: fvpProtocol,
                    recordedAt: Date(timeIntervalSince1970: dto.recordedAt),
                    bodyMassKg: dto.bodyMassKg, bodyMassSource: bodyMassSource,
                    pushOffMode: pushOffMode, pushOffM: dto.pushOffM, pushOffSource: pushOffSource,
                    pushOffLandmark: dto.pushOffLandmark,
                    pushOffLandmarkHeightCm: dto.pushOffLandmarkHeightCm,
                    pushOffProtocol: dto.pushOffProtocol,
                    pushOffMeasuredAt: dto.pushOffMeasuredAt.map { Date(timeIntervalSince1970: $0) },
                    pushOffCrouchCm: dto.pushOffCrouchCm, pushOffExtendedCm: dto.pushOffExtendedCm,
                    sourceFps: dto.sourceFps, algorithmVersion: dto.algorithmVersion,
                    methodVersion: dto.methodVersion, notes: dto.notes,
                    f0N: dto.f0N, slopeFv: dto.slopeFv, sfvNsPerM: dto.sfvNsPerM,
                    v0Mps: dto.v0Mps, pmaxW: dto.pmaxW, r2: dto.r2,
                    conditionCount: dto.conditionCount, vMinMps: dto.vMinMps, vMaxMps: dto.vMaxMps,
                    fMinN: dto.fMinN, fMaxN: dto.fMaxN, f0RelNPerKg: dto.f0RelNPerKg,
                    pmaxRelWPerKg: dto.pmaxRelWPerKg, warnings: warnings,
                    acquiredAt: dto.acquiredAt.map { Date(timeIntervalSince1970: $0) },
                    acquisitionContextKind: dto.acquisitionContextKind,
                    acquisitionContextKey: dto.acquisitionContextKey,
                    bodyMassMeasurement: dto.bodyMassMeasurement,
                    bodyMassMeasuredAt: dto.bodyMassMeasuredAt.map { Date(timeIntervalSince1970: $0) },
                    conditions: conditions
                )
                try fvpValidateForSave(assessment)
                builtFvp.append(assessment)
            }

            var encoderIDs = Set<UUID>()
            var encoderSessionsSet = Set<String>()
            var encoderRepIDs = Set<UUID>()
            var builtEncoder: [SavedEncoderSession] = []
            for dto in encoderDTO {
                guard let id = UUID(uuidString: dto.id), encoderIDs.insert(id).inserted,
                      encoderSessionsSet.insert(dto.sessionKey).inserted,
                      let ownerID = dto.ownerID.flatMap({ UUID(uuidString: $0) }),
                      athleteIDs.contains(ownerID),
                      let exercise = EncoderExercise(rawValue: dto.exercise),
                      let timingMode = VideoTimingMode(rawValue: dto.timingMode) else {
                    throw AppleDataExportError.invalidSnapshot
                }
                var repetitions: [SavedEncoderRepetition] = []
                for rDTO in dto.repetitions {
                    guard let repID = UUID(uuidString: rDTO.id), encoderRepIDs.insert(repID).inserted,
                          let quality = RepetitionQuality(rawValue: rDTO.quality) else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    var reasons = Set<QualityReason>()
                    for raw in rDTO.reasons {
                        guard let reason = QualityReason(rawValue: raw) else {
                            throw AppleDataExportError.invalidSnapshot
                        }
                        reasons.insert(reason)
                    }
                    var metrics: [SavedEncoderMetric] = []
                    for mDTO in rDTO.metrics {
                        guard let key = EncoderMetricKey(rawValue: mDTO.key),
                              let unit = EncoderMetricUnit(rawValue: mDTO.unit),
                              let validity = MetricValidity(rawValue: mDTO.validity) else {
                            throw AppleDataExportError.invalidSnapshot
                        }
                        let metricReason: QualityReason?
                        if let rawReason = mDTO.reason {
                            guard let parsed = QualityReason(rawValue: rawReason) else {
                                throw AppleDataExportError.invalidSnapshot
                            }
                            metricReason = parsed
                        } else {
                            metricReason = nil
                        }
                        guard (mDTO.value == nil || mDTO.value!.isFinite),
                              (validity == .invalid || mDTO.value != nil) else {
                            throw AppleDataExportError.invalidSnapshot
                        }
                        metrics.append(SavedEncoderMetric(
                            key: key, value: mDTO.value, unit: unit, validity: validity,
                            reason: metricReason
                        ))
                    }
                    guard rDTO.eccentricStartSample >= 0, rDTO.eccentricEndSample >= rDTO.eccentricStartSample,
                          rDTO.concentricStartSample >= 0, rDTO.concentricEndSample >= rDTO.concentricStartSample else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    repetitions.append(SavedEncoderRepetition(
                        id: repID, ordinal: rDTO.ordinal, startSample: rDTO.startSample, endSample: rDTO.endSample,
                        eccentricPhase: MovementPhase(direction: .down, startSample: rDTO.eccentricStartSample, endSample: rDTO.eccentricEndSample),
                        concentricPhase: MovementPhase(direction: .up, startSample: rDTO.concentricStartSample, endSample: rDTO.concentricEndSample),
                        quality: quality, reasons: reasons, metrics: metrics
                    ))
                }
                let calibA: TrackingPoint?
                if let ax = dto.calibrationPointAX, let ay = dto.calibrationPointAY {
                    guard ax.isFinite, ay.isFinite else { throw AppleDataExportError.invalidSnapshot }
                    calibA = TrackingPoint(x: ax, y: ay)
                } else {
                    calibA = nil
                }
                let calibB: TrackingPoint?
                if let bx = dto.calibrationPointBX, let by = dto.calibrationPointBY {
                    guard bx.isFinite, by.isFinite else { throw AppleDataExportError.invalidSnapshot }
                    calibB = TrackingPoint(x: bx, y: by)
                } else {
                    calibB = nil
                }
                let session = SavedEncoderSession(
                    id: id, sessionKey: dto.sessionKey, ownerID: ownerID, exercise: exercise,
                    loadKg: dto.loadKg, recordedAt: Date(timeIntervalSince1970: dto.recordedAt),
                    sourceKind: dto.sourceKind, observedFps: dto.observedFps,
                    nominalFps: dto.nominalFps, captureFps: dto.captureFps,
                    timingMode: timingMode, slowMotionFactor: dto.slowMotionFactor,
                    calibrationFrameIndex: dto.calibrationFrameIndex,
                    calibrationPointA: calibA, calibrationPointB: calibB,
                    referenceLengthM: dto.referenceLengthM, metersPerPixel: dto.metersPerPixel,
                    analysisVersion: dto.analysisVersion, repetitions: repetitions,
                    bestMcv: dto.bestMcv, setVelocityLoss: dto.setVelocityLoss, notes: dto.notes,
                    config: dto.config, trace: dto.trace
                )
                try encoderValidateForSave(session)
                builtEncoder.append(session)
            }

            // Admission counts.
            let totalMetrics = builtMeasurements.reduce(0) { $0 + $1.metrics.count }
            let totalEvents = document.measurements.reduce(0) { $0 + ($1.analysis?.events.count ?? 0) }
            let totalAnalyses = document.measurements.filter { $0.analysis != nil }.count
            let totalFrames = builtAngles.reduce(0) { $0 + $1.frames.count }
            let totalMarks = builtAngles.reduce(0) { sum, analysis in
                sum + analysis.frames.reduce(0) { $0 + $1.marks.count }
            }
            guard builtAthletes.count <= limits.profiles,
                  builtMeasurements.count <= limits.measurements,
                  totalMetrics <= limits.metrics,
                  totalEvents <= limits.events,
                  totalAnalyses <= limits.analyses,
                  builtGroups.count <= limits.groups,
                  builtMembers.count <= limits.groupMembers,
                  builtMobility.count <= limits.mobilityEvaluations,
                  builtAngles.count <= limits.angleAnalyses,
                  builtTemplates.count <= limits.angleTemplates,
                  totalFrames <= limits.angleFrames,
                  totalMarks <= limits.angleMarks,
                  builtFvp.count <= limits.fvpAssessments,
                  builtFvp.reduce(0, { $0 + $1.conditions.count }) <= limits.fvpConditions,
                  builtFvp.reduce(0, { sum, a in sum + a.conditions.reduce(0, { $0 + $1.attempts.count }) }) <= limits.fvpAttempts,
                  builtEncoder.count <= limits.encoderSessions,
                  builtEncoder.reduce(0, { $0 + $1.repetitions.count }) <= limits.encoderRepetitions,
                  builtEncoder.reduce(0, { sum, s in sum + s.repetitions.reduce(0, { $0 + $1.metrics.count }) }) <= limits.encoderRepMetrics else {
                throw AppleDataExportError.tooLarge
            }

            var testingSessionIDs = Set<UUID>()
            var testingLinkedMeasurementIDs = Set<UUID>()
            var totalTestingParticipants = 0
            for dto in testingDTO {
                guard let sessionID = UUID(uuidString: dto.id),
                      testingSessionIDs.insert(sessionID).inserted else {
                    throw AppleDataExportError.invalidSnapshot
                }
                let resolvedGroupID: UUID? = dto.groupID.flatMap(UUID.init(uuidString:)).flatMap {
                    groupIDs.contains($0) ? $0 : nil
                }
                let session = try TestingSession(
                    id: sessionID,
                    groupID: resolvedGroupID,
                    groupNameSnapshot: dto.groupNameSnapshot,
                    family: dto.family,
                    protocolKey: dto.protocolKey,
                    side: dto.side,
                    dropHeightCm: dto.dropHeightCm,
                    targetAttempts: dto.targetAttempts,
                    status: dto.status,
                    currentOrdinal: dto.currentOrdinal,
                    createdAt: Date(timeIntervalSince1970: dto.createdAt),
                    updatedAt: Date(timeIntervalSince1970: dto.updatedAt),
                    completedAt: dto.completedAt.map { Date(timeIntervalSince1970: $0) }
                )
                var partAthletes = Set<UUID>()
                var partOrdinals = Set<Int>()
                var participants: [TestingParticipant] = []
                for p in dto.participants {
                    guard let athleteID = UUID(uuidString: p.athleteID),
                          athleteIDs.contains(athleteID),
                          partAthletes.insert(athleteID).inserted,
                          partOrdinals.insert(p.ordinal).inserted else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    participants.append(try TestingParticipant(
                        sessionID: sessionID,
                        athleteID: athleteID,
                        ordinal: p.ordinal,
                        skippedAt: p.skippedAt.map { Date(timeIntervalSince1970: $0) }
                    ))
                }
                var mIDs: [UUID] = []
                for rawMID in dto.measurementIDs {
                    guard let mID = UUID(uuidString: rawMID),
                          measurementIDs.contains(mID),
                          testingLinkedMeasurementIDs.insert(mID).inserted else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    mIDs.append(mID)
                }
                totalTestingParticipants += participants.count
                builtTestingSessions.append((session, participants, mIDs))
            }
            guard builtTestingSessions.count <= limits.testingSessions,
                  totalTestingParticipants <= limits.testingParticipants,
                  testingLinkedMeasurementIDs.count <= limits.testingSessionMeasurements else {
                throw AppleDataExportError.tooLarge
            }
            (athletes, groups, members, measurements, drafts, mobility, angles, fvp, encoderSessions, templates) =
                (builtAthletes, builtGroups, builtMembers, builtMeasurements, builtDrafts, builtMobility, builtAngles, builtFvp, builtEncoder, builtTemplates)
        } catch let error as AppleDataExportError {
            throw error
        } catch {
            throw AppleDataExportError.invalidSnapshot
        }

        // ---- Atomic replace.
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            try deleteAllBackupRows()
            for athlete in athletes {
                let stmt = try prepare("INSERT INTO athletes(id,name,weight_kg,height_cm,notes,created_at,updated_at,archived_at,avatar_key) VALUES(?,?,?,?,?,?,?,?,?)")
                defer { sqlite3_finalize(stmt) }
                text(stmt, 1, athlete.id.uuidString); text(stmt, 2, athlete.name)
                optionalDouble(stmt, 3, athlete.weightKg); optionalDouble(stmt, 4, athlete.heightCm)
                text(stmt, 5, athlete.notes)
                sqlite3_bind_double(stmt, 6, athlete.createdAt.timeIntervalSince1970)
                sqlite3_bind_double(stmt, 7, athlete.updatedAt.timeIntervalSince1970)
                optionalDouble(stmt, 8, athlete.archivedAt?.timeIntervalSince1970)
                text(stmt, 9, athlete.avatarKey)
                try check(sqlite3_step(stmt))
            }
            for group in groups {
                let stmt = try prepare("INSERT INTO athlete_groups(id,name,notes,created_at,updated_at,archived_at) VALUES(?,?,?,?,?,?)")
                defer { sqlite3_finalize(stmt) }
                text(stmt, 1, group.id.uuidString); text(stmt, 2, group.name); text(stmt, 3, group.notes)
                sqlite3_bind_double(stmt, 4, group.createdAt.timeIntervalSince1970)
                sqlite3_bind_double(stmt, 5, group.updatedAt.timeIntervalSince1970)
                optionalDouble(stmt, 6, group.archivedAt?.timeIntervalSince1970)
                try check(sqlite3_step(stmt))
            }
            if !members.isEmpty {
                let stmt = try prepare("INSERT INTO athlete_group_members(group_id,athlete_id) VALUES(?,?)")
                defer { sqlite3_finalize(stmt) }
                for (groupID, athleteID) in members {
                    sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
                    text(stmt, 1, groupID.uuidString); text(stmt, 2, athleteID.uuidString)
                    try check(sqlite3_step(stmt))
                }
            }
            for measurement in measurements {
                try insertMeasurementRows(measurement)
                if let draft = drafts[measurement.id] {
                    try insertTemporalAnalysisRows(draft, measurementID: measurement.id)
                } else if let horizontal = horizontalDrafts[measurement.id] {
                    try insertHorizontalRows(horizontal, measurementID: measurement.id)
                }
            }
            for evaluation in mobility {
                let readingsJSON = String(decoding: try JSONEncoder().encode(evaluation.readings), as: UTF8.self)
                let stmt = try prepare("INSERT INTO mobility_evaluations(id,owner_id,created_at,protocol_version,notes,readings_json) VALUES(?,?,?,?,?,?)")
                defer { sqlite3_finalize(stmt) }
                text(stmt, 1, evaluation.id.uuidString); text(stmt, 2, evaluation.ownerID.uuidString)
                sqlite3_bind_double(stmt, 3, evaluation.createdAt.timeIntervalSince1970)
                sqlite3_bind_int(stmt, 4, Int32(evaluation.protocolVersion))
                text(stmt, 5, evaluation.notes); text(stmt, 6, readingsJSON)
                try check(sqlite3_step(stmt))
            }
            for analysis in angles {
                try insertAngleAnalysisRows(analysis)
            }
            for template in templates {
                let stmt = try prepare("INSERT INTO angle_templates(id,template_key,name,base_template_key,landmark_a,landmark_b,landmark_c,setup_note,default_preset,created_at,updated_at,archived_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)")
                defer { sqlite3_finalize(stmt) }
                text(stmt, 1, template.id.uuidString)
                text(stmt, 2, template.templateKey)
                text(stmt, 3, template.name)
                text(stmt, 4, template.baseTemplateKey)
                text(stmt, 5, template.landmarkA)
                text(stmt, 6, template.landmarkB)
                text(stmt, 7, template.landmarkC)
                text(stmt, 8, template.setupNote)
                text(stmt, 9, template.defaultPreset.rawValue)
                sqlite3_bind_double(stmt, 10, template.createdAt.timeIntervalSince1970)
                sqlite3_bind_double(stmt, 11, template.updatedAt.timeIntervalSince1970)
                if let archived = template.archivedAt { sqlite3_bind_double(stmt, 12, archived.timeIntervalSince1970) } else { sqlite3_bind_null(stmt, 12) }
                try check(sqlite3_step(stmt))
            }
            for assessment in fvp {
                try insertFvpAssessmentRows(assessment)
            }
            for session in encoderSessions {
                try insertEncoderSessionRows(session, ownerID: session.ownerID!)
            }
            for item in builtTestingSessions {
                let s = item.session
                let stmt = try prepare("""
                    INSERT INTO testing_sessions(id,group_id,group_name_snapshot,family,protocol_key,side,drop_height_cm, \
                    target_attempts,status,current_ordinal,created_at,updated_at,completed_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
                    """)
                defer { sqlite3_finalize(stmt) }
                text(stmt, 1, s.id.uuidString)
                text(stmt, 2, s.groupID?.uuidString)
                text(stmt, 3, s.groupNameSnapshot)
                text(stmt, 4, s.family)
                text(stmt, 5, s.protocolKey.rawValue)
                text(stmt, 6, s.side)
                optionalDouble(stmt, 7, s.dropHeightCm)
                sqlite3_bind_int(stmt, 8, Int32(s.targetAttempts))
                text(stmt, 9, s.status.rawValue)
                sqlite3_bind_int(stmt, 10, Int32(s.currentOrdinal))
                sqlite3_bind_double(stmt, 11, s.createdAt.timeIntervalSince1970)
                sqlite3_bind_double(stmt, 12, s.updatedAt.timeIntervalSince1970)
                optionalDouble(stmt, 13, s.completedAt?.timeIntervalSince1970)
                try check(sqlite3_step(stmt))

                let pStmt = try prepare("INSERT INTO testing_participants(session_id,athlete_id,ordinal,skipped_at) VALUES(?,?,?,?)")
                defer { sqlite3_finalize(pStmt) }
                for p in item.participants {
                    sqlite3_reset(pStmt); sqlite3_clear_bindings(pStmt)
                    text(pStmt, 1, s.id.uuidString)
                    text(pStmt, 2, p.athleteID.uuidString)
                    sqlite3_bind_int(pStmt, 3, Int32(p.ordinal))
                    optionalDouble(pStmt, 4, p.skippedAt?.timeIntervalSince1970)
                    try check(sqlite3_step(pStmt))
                }
                let lStmt = try prepare("INSERT INTO testing_session_measurements(session_id,measurement_id) VALUES(?,?)")
                defer { sqlite3_finalize(lStmt) }
                for mID in item.measurementIDs {
                    sqlite3_reset(lStmt); sqlite3_clear_bindings(lStmt)
                    text(lStmt, 1, s.id.uuidString)
                    text(lStmt, 2, mID.uuidString)
                    try check(sqlite3_step(lStmt))
                }
            }
            try checkForeignKeys()
            try Self.execute(connection, "COMMIT")
        } catch {
            try? Self.execute(connection, "ROLLBACK")
            throw error
        }

        var restoreWarnings: [String] = []
        if !allowMediaIncluded, angles.contains(where: { !$0.frames.isEmpty }) {
            restoreWarnings.append(
                "Angle images are not carried by this metadata-only backup; verify saved frames or restore a media backup if needed."
            )
        }
        return BackupImportReport(
            sourceKind: allowMediaIncluded ? .appleMediaV1 : (isV2 ? .appleV2 : .appleV1),
            athletesImported: athletes.count,
            groupsImported: groups.count,
            membershipsImported: members.count,
            measurementsImported: measurements.count,
            mobilityEvaluationsImported: mobility.count,
            angleAnalysesImported: angles.count,
            angleTemplatesImported: templates.count,
            testingSessionsImported: builtTestingSessions.count,
            fvpAssessmentsImported: fvp.count,
            encoderSessionsImported: encoderSessions.count,
            angleImagesRestored: angleImagesRestored,
            angleImagesReused: angleImagesReused,
            archivedVideosRestored: archivedVideosRestored,
            archivedVideosSkipped: archivedVideosSkipped,
            warnings: restoreWarnings
        )
    }

    // MARK: - Android manual backup import

    /// Imports an Android `openjump-manual-backup` document in one
    /// transaction. `mergeSkippingExisting` (default) is idempotent via
    /// deterministic UUID mapping + session-key existence checks;
    /// `replaceAll` wipes backup-owned rows first. Android-only domains
    /// (encoder, FVP, testing sessions, legacy single-frame angles) are
    /// counted in `skipped*`, never invented.
    public func importAndroidBackup(
        from data: Data,
        mode: BackupImportMode = .mergeSkippingExisting
    ) throws -> BackupImportReport {
        let importer = try AndroidBackupImporter.decode(data: data)
        let tables = importer.document.tables
        var warnings: [String] = []

        // Reject duplicate Android IDs fail-closed before touching the DB.
        var athletesByID: [Int64: AndroidBackupAthlete] = [:]
        for row in tables.athletes {
            guard athletesByID.updateValue(row, forKey: row.id) == nil else {
                throw AppleDataExportError.invalidSnapshot
            }
        }
        var seenGroupIDs = Set<Int64>()
        for row in tables.athleteGroups {
            guard seenGroupIDs.insert(row.id).inserted else {
                throw AppleDataExportError.invalidSnapshot
            }
        }
        var seenAssessmentIDs = Set<Int64>()
        for row in tables.assessments {
            guard seenAssessmentIDs.insert(row.id).inserted else {
                throw AppleDataExportError.invalidSnapshot
            }
        }
        var seenAttemptIDs = Set<Int64>()
        for row in tables.attempts {
            guard seenAttemptIDs.insert(row.id).inserted else {
                throw AppleDataExportError.invalidSnapshot
            }
        }
        var seenFvpAssessmentIDs = Set<Int64>()
        var seenFvpSessionKeys = Set<String>()
        var seenFvpConditionIDs = Set<Int64>()
        var seenFvpAttemptIDs = Set<Int64>()
        for row in tables.fvpAssessments {
            guard seenFvpAssessmentIDs.insert(row.id).inserted,
                  seenFvpSessionKeys.insert(row.sessionKey).inserted else {
                throw AppleDataExportError.invalidSnapshot
            }
        }
        for row in tables.fvpConditions {
            guard seenFvpConditionIDs.insert(row.id).inserted else {
                throw AppleDataExportError.invalidSnapshot
            }
        }
        for row in tables.fvpAttempts {
            guard seenFvpAttemptIDs.insert(row.id).inserted else {
                throw AppleDataExportError.invalidSnapshot
            }
        }
        var seenEncoderSessionIDs = Set<Int64>()
        var seenEncoderSessionKeys = Set<String>()
        var seenEncoderRepIDs = Set<Int64>()
        for row in tables.encoderSessions {
            guard seenEncoderSessionIDs.insert(row.id).inserted,
                  seenEncoderSessionKeys.insert(row.sessionKey).inserted else {
                throw AppleDataExportError.invalidSnapshot
            }
        }
        for row in tables.encoderRepetitions {
            guard seenEncoderRepIDs.insert(row.id).inserted else {
                throw AppleDataExportError.invalidSnapshot
            }
        }
        var calibrationByAttempt: [Int64: AndroidBackupAttemptCalibration] = [:]
        for row in tables.attemptCalibrations {
            guard calibrationByAttempt.updateValue(row, forKey: row.attemptId) == nil else {
                throw AppleDataExportError.invalidSnapshot
            }
        }

        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            if mode == .replaceAll { try deleteAllBackupRows() }
            var athletesImported = 0
            var groupsImported = 0
            var membershipsImported = 0
            var measurementsImported = 0
            var mobilityImported = 0
            var skippedUnsupported = 0

            // Athletes (deterministic UUIDs make re-imports idempotent).
            var athleteUUIDByAndroidID: [Int64: UUID] = [:]
            for row in tables.athletes.sorted(by: { $0.id < $1.id }) {
                let mapped = AndroidBackupImporter.deterministicUUID(entity: "athlete", id: row.id)
                if try rowExists("SELECT 1 FROM athletes WHERE id=?", mapped.uuidString) {
                    athleteUUIDByAndroidID[row.id] = mapped
                    continue
                }
                do {
                    let athlete = try Athlete(
                        id: mapped, name: row.displayName,
                        weightKg: row.weightKg, heightCm: row.heightCm,
                        notes: row.notes.map { String($0.prefix(500)) },
                        createdAt: Date(timeIntervalSince1970: Double(row.createdAt) / 1000.0),
                        updatedAt: Date(timeIntervalSince1970: Double(row.updatedAt) / 1000.0),
                        archivedAt: row.archivedAt.map { Date(timeIntervalSince1970: Double($0) / 1000.0) },
                        avatarKey: row.avatarKey
                    )
                    let stmt = try prepare("INSERT INTO athletes(id,name,weight_kg,height_cm,notes,created_at,updated_at,archived_at,avatar_key) VALUES(?,?,?,?,?,?,?,?,?)")
                    defer { sqlite3_finalize(stmt) }
                    text(stmt, 1, athlete.id.uuidString); text(stmt, 2, athlete.name)
                    optionalDouble(stmt, 3, athlete.weightKg); optionalDouble(stmt, 4, athlete.heightCm)
                    text(stmt, 5, athlete.notes)
                    sqlite3_bind_double(stmt, 6, athlete.createdAt.timeIntervalSince1970)
                    sqlite3_bind_double(stmt, 7, athlete.updatedAt.timeIntervalSince1970)
                    optionalDouble(stmt, 8, athlete.archivedAt?.timeIntervalSince1970)
                    text(stmt, 9, athlete.avatarKey)
                    try check(sqlite3_step(stmt))
                    athleteUUIDByAndroidID[row.id] = mapped
                    athletesImported += 1
                } catch {
                    warnings.append("Skipped athlete \(row.id): invalid athlete data")
                }
            }

            // Groups + memberships.
            var groupUUIDByAndroidID: [Int64: UUID] = [:]
            for row in tables.athleteGroups.sorted(by: { $0.id < $1.id }) {
                let mapped = AndroidBackupImporter.deterministicUUID(entity: "group", id: row.id)
                if try rowExists("SELECT 1 FROM athlete_groups WHERE id=?", mapped.uuidString) {
                    groupUUIDByAndroidID[row.id] = mapped
                    continue
                }
                do {
                    let group = try AthleteGroup(
                        id: mapped, name: row.name, notes: row.notes,
                        createdAt: Date(timeIntervalSince1970: Double(row.createdAt) / 1000.0),
                        updatedAt: Date(timeIntervalSince1970: Double(row.updatedAt) / 1000.0),
                        archivedAt: row.archivedAt.map { Date(timeIntervalSince1970: Double($0) / 1000.0) }
                    )
                    let stmt = try prepare("INSERT INTO athlete_groups(id,name,notes,created_at,updated_at,archived_at) VALUES(?,?,?,?,?,?)")
                    defer { sqlite3_finalize(stmt) }
                    text(stmt, 1, group.id.uuidString); text(stmt, 2, group.name); text(stmt, 3, group.notes)
                    sqlite3_bind_double(stmt, 4, group.createdAt.timeIntervalSince1970)
                    sqlite3_bind_double(stmt, 5, group.updatedAt.timeIntervalSince1970)
                    optionalDouble(stmt, 6, group.archivedAt?.timeIntervalSince1970)
                    try check(sqlite3_step(stmt))
                    groupUUIDByAndroidID[row.id] = mapped
                    groupsImported += 1
                } catch {
                    warnings.append("Skipped group \(row.id): invalid group data")
                }
            }
            for membership in tables.athleteGroupCrossRef {
                guard let groupUUID = groupUUIDByAndroidID[membership.groupId],
                      let athleteUUID = athleteUUIDByAndroidID[membership.athleteId],
                      try rowExists("SELECT 1 FROM athlete_groups WHERE id=?", groupUUID.uuidString),
                      try rowExists("SELECT 1 FROM athletes WHERE id=?", athleteUUID.uuidString) else {
                    warnings.append("Skipped membership for missing group/athlete")
                    continue
                }
                let stmt = try prepare("INSERT OR IGNORE INTO athlete_group_members(group_id,athlete_id) VALUES(?,?)")
                defer { sqlite3_finalize(stmt) }
                text(stmt, 1, groupUUID.uuidString); text(stmt, 2, athleteUUID.uuidString)
                try check(sqlite3_step(stmt))
                if sqlite3_changes(connection) == 1 { membershipsImported += 1 }
            }

            // Assessments + attempts → SavedMeasurements (+ temporal/spatial when they validate).
            let attemptsByAssessment = Dictionary(grouping: tables.attempts, by: \.assessmentId)
            let metricsByAttempt = Dictionary(grouping: tables.attemptMetrics, by: \.attemptId)
            let eventsByAttempt = Dictionary(grouping: tables.attemptEvents, by: \.attemptId)
            let spatialByAttempt = Dictionary(grouping: tables.attemptSpatialMarks, by: \.attemptId)
            var measurementIDByAndroidAttempt: [Int64: [Int: UUID]] = [:]

            for assessment in tables.assessments.sorted(by: { ($0.dateTime, $0.id) < ($1.dateTime, $1.id) }) {
                guard let protocolKey = SavedProtocol(rawValue: assessment.protocolId) else {
                    skippedUnsupported += 1
                    continue
                }
                let attempts = (attemptsByAssessment[assessment.id] ?? []).sorted { $0.ordinal < $1.ordinal }
                let ownerMapped = assessment.athleteId.flatMap { athleteUUIDByAndroidID[$0] }
                for attempt in attempts {
                    let sessionKey = attempts.count == 1
                        ? assessment.sessionKey
                        : "\(assessment.sessionKey)#attempt-\(attempt.ordinal)"
                    let measurementID = AndroidBackupImporter.deterministicUUID(
                        entity: "assessment", id: attempt.id
                    )
                    if let existingID = try existingRowID(
                        "SELECT id FROM assessments WHERE id=? OR session_key=? LIMIT 1",
                        measurementID.uuidString, sessionKey
                    ) {
                        measurementIDByAndroidAttempt[assessment.id, default: [:]][attempt.ordinal] = existingID
                        continue
                    }
                    let metricRows = (metricsByAttempt[attempt.id] ?? []).sorted { $0.ordinal < $1.ordinal }
                    let metrics: [SavedMetric]
                    do {
                        metrics = try metricRows.map {
                            try SavedMetric(key: $0.key, unit: $0.unit, value: $0.value, ordinal: $0.ordinal)
                        }
                    } catch {
                        warnings.append("Skipped attempt \(attempt.id): invalid metrics")
                        continue
                    }
                    let measurement: SavedMeasurement
                    do {
                        measurement = try SavedMeasurement(
                            id: measurementID,
                            sessionKey: sessionKey,
                            ownerID: ownerMapped,
                            protocolKey: protocolKey,
                            side: attempt.side,
                            dropHeightCm: attempt.dropHeightCm,
                            recordedAt: Date(timeIntervalSince1970: Double(assessment.dateTime) / 1000.0),
                            notes: assessment.notes,
                            metrics: metrics
                        )
                    } catch {
                        warnings.append("Skipped attempt \(attempt.id): invalid measurement")
                        continue
                    }
                    try insertMeasurementRows(measurement)
                    measurementIDByAndroidAttempt[assessment.id, default: [:]][attempt.ordinal] = measurementID
                    measurementsImported += 1

                    // Temporal graph only when the Android events rebuild a
                    // valid draft whose recomputed metrics match exactly.
                    if let ownerUUID = ownerMapped,
                       let draft = Self.androidTemporalDraft(
                           attempt: attempt, measurement: measurement, ownerID: ownerUUID,
                           events: eventsByAttempt[attempt.id] ?? []
                       ),
                       (try? draft.validate()) != nil,
                       (try? TemporalJumpEngine.calculate(draft: draft)) == metrics {
                        try insertTemporalAnalysisRows(draft, measurementID: measurementID)
                    }

                    // Spatial calibration/marks (horizontal jumps). Android
                    // exports START_POINT/LANDING_HEEL while iOS stores
                    // TAKEOFF_POINT/LANDING_POINT; accept both spellings.
                    var marksByType: [String: AndroidBackupAttemptSpatialMark] = [:]
                    for spatial in spatialByAttempt[attempt.id] ?? [] {
                        let mappedType: String?
                        switch spatial.type {
                        case "TAKEOFF_POINT", "START_POINT": mappedType = "TAKEOFF_POINT"
                        case "LANDING_POINT", "LANDING_HEEL": mappedType = "LANDING_POINT"
                        default: mappedType = nil
                        }
                        guard let mappedType,
                              marksByType[mappedType] == nil,
                              spatial.frameIndex >= 0,
                              spatial.ptsUs >= 0,
                              Int32(exactly: spatial.frameIndex) != nil,
                              spatial.pointX.isFinite, spatial.pointY.isFinite else { continue }
                        marksByType[mappedType] = spatial
                    }
                    let takeoff = marksByType["TAKEOFF_POINT"]
                    let landing = marksByType["LANDING_POINT"]
                    let validCalibration = calibrationByAttempt[attempt.id].flatMap { calibration -> AndroidBackupAttemptCalibration? in
                        guard calibration.referenceLengthM > 0, calibration.metersPerPixel > 0,
                              calibration.frameIndex >= 0,
                              Int32(exactly: calibration.frameIndex) != nil,
                              [calibration.pointAX, calibration.pointAY, calibration.pointBX, calibration.pointBY,
                               calibration.referenceLengthM, calibration.metersPerPixel].allSatisfy(\.isFinite) else {
                            return nil
                        }
                        return calibration
                    }
                    if let calibration = validCalibration, let takeoff, let landing {
                        guard protocolKey == .horizontal else {
                            warnings.append("Skipped spatial data for non-horizontal attempt \(attempt.id)")
                            continue
                        }
                        guard let horizontalCal = try? SavedHorizontalCalibration(
                                frameIndex: calibration.frameIndex,
                                pointA: ImagePoint(x: calibration.pointAX, y: calibration.pointAY),
                                pointB: ImagePoint(x: calibration.pointBX, y: calibration.pointBY),
                                referenceLengthM: calibration.referenceLengthM,
                                metersPerPixel: calibration.metersPerPixel
                              ),
                              let startMark = try? SavedSpatialMark(
                                type: .startPoint,
                                frameIndex: takeoff.frameIndex,
                                ptsUs: takeoff.ptsUs,
                                point: ImagePoint(x: takeoff.pointX, y: takeoff.pointY)
                              ),
                              let landingMark = try? SavedSpatialMark(
                                type: .landingHeel,
                                frameIndex: landing.frameIndex,
                                ptsUs: landing.ptsUs,
                                point: ImagePoint(x: landing.pointX, y: landing.pointY)
                              ) else {
                            warnings.append("Skipped invalid horizontal spatial data for attempt \(attempt.id)")
                            continue
                        }
                        let exportHorizontal = AppleExportHorizontal(
                            SavedHorizontalSpatialData(
                                measurementID: measurementID,
                                calibration: horizontalCal,
                                marks: [startMark, landingMark]
                            )
                        )
                        guard (try? exportHorizontal.validatedDraft(metrics: metrics)) != nil else {
                            warnings.append("Skipped invalid horizontal spatial data for attempt \(attempt.id)")
                            continue
                        }
                        let stmt = try prepare("INSERT INTO assessment_calibrations(assessment_id,frame_index,point_a_x,point_a_y,point_b_x,point_b_y,reference_length_m,meters_per_pixel) VALUES(?,?,?,?,?,?,?,?)")
                        defer { sqlite3_finalize(stmt) }
                        text(stmt, 1, measurementID.uuidString)
                        sqlite3_bind_int(stmt, 2, Int32(calibration.frameIndex))
                        sqlite3_bind_double(stmt, 3, calibration.pointAX)
                        sqlite3_bind_double(stmt, 4, calibration.pointAY)
                        sqlite3_bind_double(stmt, 5, calibration.pointBX)
                        sqlite3_bind_double(stmt, 6, calibration.pointBY)
                        sqlite3_bind_double(stmt, 7, calibration.referenceLengthM)
                        sqlite3_bind_double(stmt, 8, calibration.metersPerPixel)
                        try check(sqlite3_step(stmt))
                        for (type, spatial) in [("TAKEOFF_POINT", takeoff), ("LANDING_POINT", landing)] {
                            let markStmt = try prepare("INSERT OR IGNORE INTO assessment_spatial_marks(assessment_id,mark_type,frame_index,pts_us,point_x,point_y) VALUES(?,?,?,?,?,?)")
                            defer { sqlite3_finalize(markStmt) }
                            text(markStmt, 1, measurementID.uuidString); text(markStmt, 2, type)
                            sqlite3_bind_int(markStmt, 3, Int32(spatial.frameIndex))
                            sqlite3_bind_int64(markStmt, 4, spatial.ptsUs)
                            sqlite3_bind_double(markStmt, 5, spatial.pointX)
                            sqlite3_bind_double(markStmt, 6, spatial.pointY)
                            try check(sqlite3_step(markStmt))
                        }
                    } else if calibrationByAttempt[attempt.id] != nil || !(spatialByAttempt[attempt.id] ?? []).isEmpty {
                        warnings.append("Skipped incomplete horizontal spatial data: calibration and both takeoff/landing marks are required")
                    }
                }
            }

            // Mobility evaluations (owner matched by exact Android pair).
            for evaluation in tables.mobilityEvaluations {
                guard let androidAthlete = athletesByID[evaluation.owner.athleteId],
                      androidAthlete.createdAt == evaluation.owner.athleteCreatedAt,
                      let ownerUUID = athleteUUIDByAndroidID[evaluation.owner.athleteId] else {
                    warnings.append("Skipped mobility evaluation: owner not found in backup")
                    continue
                }
                let evaluationID = UUID(uuidString: evaluation.id)
                    ?? AndroidBackupImporter.deterministicUUID(entity: "mobility-evaluation", key: evaluation.id)
                if try rowExists("SELECT 1 FROM mobility_evaluations WHERE id=?", evaluationID.uuidString) { continue }
                let saved = SavedMobilityEvaluation(
                    id: evaluationID, ownerID: ownerUUID,
                    createdAt: Date(timeIntervalSince1970: Double(evaluation.createdAt) / 1000.0),
                    readings: evaluation.readings, notes: evaluation.notes,
                    protocolVersion: evaluation.protocolVersion
                )
                do {
                    _ = try saved.validate()
                } catch {
                    warnings.append("Skipped mobility evaluation: invalid data")
                    continue
                }
                let readingsJSON = String(decoding: try JSONEncoder().encode(saved.readings), as: UTF8.self)
                let stmt = try prepare("INSERT INTO mobility_evaluations(id,owner_id,created_at,protocol_version,notes,readings_json) VALUES(?,?,?,?,?,?)")
                defer { sqlite3_finalize(stmt) }
                text(stmt, 1, saved.id.uuidString); text(stmt, 2, saved.ownerID.uuidString)
                sqlite3_bind_double(stmt, 3, saved.createdAt.timeIntervalSince1970)
                sqlite3_bind_int(stmt, 4, Int32(saved.protocolVersion))
                text(stmt, 5, saved.notes); text(stmt, 6, readingsJSON)
                try check(sqlite3_step(stmt))
                mobilityImported += 1
            }

            // FVP assessments (real import, deterministic UUIDs; invalid
            // rows are counted in skippedFvpAssessments, never invented).
            var fvpImported = 0
            var skippedFvp = 0
            let fvpConditionsByAssessment = Dictionary(grouping: tables.fvpConditions, by: \.assessmentId)
            let fvpAttemptsByCondition = Dictionary(grouping: tables.fvpAttempts, by: \.conditionId)
            for row in tables.fvpAssessments.sorted(by: { ($0.dateTime, $0.id) < ($1.dateTime, $1.id) }) {
                let mappedID = AndroidBackupImporter.deterministicUUID(entity: "fvp-assessment", id: row.id)
                if (try existingRowID("SELECT id FROM fvp_assessments WHERE id=? OR session_key=? LIMIT 1", mappedID.uuidString, row.sessionKey)) != nil { continue }
                guard let ownerUUID = row.athleteId.flatMap({ athleteUUIDByAndroidID[$0] }),
                      try rowExists("SELECT 1 FROM athletes WHERE id=?", ownerUUID.uuidString),
                      let fvpProtocol = FvpProtocol(rawValue: row.protocolId),
                      let bodyMassSource = FvpBodyMassSource(rawValue: row.bodyMassSource),
                      let pushOffMode = FvpPushOffMode(rawValue: row.pushOffMode),
                      let pushOffSource = FvpPushOffSource(rawValue: row.pushOffSource) else {
                    skippedFvp += 1
                    warnings.append("Skipped FVP assessment \(row.id): unmapped owner or unknown enum")
                    continue
                }
                do {
                    var conditions: [SavedFvpCondition] = []
                    for cRow in (fvpConditionsByAssessment[row.id] ?? []).sorted(by: { $0.ordinal < $1.ordinal }) {
                        var attempts: [SavedFvpAttempt] = []
                        for aRow in (fvpAttemptsByCondition[cRow.id] ?? []).sorted(by: { $0.ordinal < $1.ordinal }) {
                            guard let method = FvpMeasureMethod(rawValue: aRow.method) else {
                                throw FvpInputError("unknown FVP attempt method")
                            }
                            let sourceMeasurementID: UUID?
                            if let sourceAssessmentID = aRow.sourceAssessmentId,
                               let byOrdinal = measurementIDByAndroidAttempt[sourceAssessmentID] {
                                let candidate: UUID?
                                if let ord = aRow.sourceAttemptOrdinal {
                                    candidate = byOrdinal[ord]
                                } else if byOrdinal.count == 1 {
                                    candidate = byOrdinal.values.first
                                } else {
                                    candidate = nil
                                }
                                if let candidate,
                                   try rowExists("SELECT 1 FROM assessments WHERE id=?", candidate.uuidString) {
                                    sourceMeasurementID = candidate
                                } else {
                                    sourceMeasurementID = nil
                                }
                            } else {
                                sourceMeasurementID = nil
                            }
                            attempts.append(SavedFvpAttempt(
                                id: AndroidBackupImporter.deterministicUUID(entity: "fvp-attempt", id: aRow.id),
                                ordinal: aRow.ordinal, heightM: aRow.heightM, method: method,
                                flightTimeS: aRow.flightTimeS, sourceFps: aRow.sourceFps,
                                sourceMeasurementID: sourceMeasurementID, valid: aRow.valid,
                                exclusionReason: aRow.exclusionReason, notes: aRow.notes
                            ))
                        }
                        conditions.append(SavedFvpCondition(
                            id: AndroidBackupImporter.deterministicUUID(entity: "fvp-condition", id: cRow.id),
                            ordinal: cRow.ordinal, conditionKey: cRow.conditionKey,
                            addedLoadKg: cRow.addedLoadKg, totalMassKg: cRow.totalMassKg,
                            pushOffM: cRow.pushOffM, selectedHeightM: cRow.selectedHeightM,
                            selectedAttemptOrdinal: cRow.selectedAttemptOrdinal,
                            addedLoadSource: cRow.addedLoadSource ?? "UNKNOWN",
                            addedLoadMeasuredAt: cRow.addedLoadMeasuredAt.map { Date(timeIntervalSince1970: Double($0) / 1000.0) },
                            attempts: attempts
                        ))
                    }
                    var warnings: [FvpWarning] = []
                    if !row.warningsCsv.isEmpty {
                        for raw in row.warningsCsv.split(separator: ",") {
                            guard let warning = FvpWarning(rawValue: String(raw)) else {
                                throw FvpInputError("unknown FVP warning \(raw)")
                            }
                            warnings.append(warning)
                        }
                    }
                    let saved = SavedFvpAssessment(
                        id: mappedID, sessionKey: row.sessionKey, ownerID: ownerUUID,
                        fvpProtocol: fvpProtocol,
                        recordedAt: Date(timeIntervalSince1970: Double(row.dateTime) / 1000.0),
                        bodyMassKg: row.bodyMassKg, bodyMassSource: bodyMassSource,
                        pushOffMode: pushOffMode, pushOffM: row.pushOffM, pushOffSource: pushOffSource,
                        pushOffLandmark: row.pushOffLandmark,
                        pushOffLandmarkHeightCm: row.pushOffLandmarkHeightCm,
                        pushOffProtocol: row.pushOffProtocol,
                        pushOffMeasuredAt: row.pushOffMeasuredAt.map { Date(timeIntervalSince1970: Double($0) / 1000.0) },
                        pushOffCrouchCm: row.pushOffCrouchCm, pushOffExtendedCm: row.pushOffExtendedCm,
                        sourceFps: row.sourceFps, algorithmVersion: row.algorithmVersion,
                        methodVersion: row.methodVersion, notes: row.notes,
                        f0N: row.f0N, slopeFv: row.slopeFv, sfvNsPerM: row.sfvNsPerM,
                        v0Mps: row.v0Mps, pmaxW: row.pmaxW, r2: row.r2,
                        conditionCount: row.conditionCount, vMinMps: row.vMinMps, vMaxMps: row.vMaxMps,
                        fMinN: row.fMinN, fMaxN: row.fMaxN, f0RelNPerKg: row.f0RelNPerKg,
                        pmaxRelWPerKg: row.pmaxRelWPerKg, warnings: warnings,
                        acquiredAt: row.acquiredAt.map { Date(timeIntervalSince1970: Double($0) / 1000.0) },
                        acquisitionContextKind: row.acquisitionContextKind ?? "UNKNOWN",
                        acquisitionContextKey: row.acquisitionContextKey,
                        bodyMassMeasurement: row.bodyMassMeasurement ?? "UNKNOWN",
                        bodyMassMeasuredAt: row.bodyMassMeasuredAt.map { Date(timeIntervalSince1970: Double($0) / 1000.0) },
                        conditions: conditions
                    )
                    try fvpValidateForSave(saved)
                    try insertFvpAssessmentRows(saved)
                    fvpImported += 1
                } catch {
                    skippedFvp += 1
                    warnings.append("Skipped FVP assessment \(row.id): invalid FVP data")
                }
            }

            // Encoder sessions (real import, deterministic UUIDs; samples
            // become the stored trace, invalid rows are counted skipped).
            var encoderImported = 0
            var skippedEncoder = 0
            let encoderRepsBySession = Dictionary(grouping: tables.encoderRepetitions, by: \.sessionId)
            let encoderMetricsByRep = Dictionary(grouping: tables.encoderRepMetrics, by: \.repetitionId)
            let encoderSamplesBySession = Dictionary(grouping: tables.encoderSamples, by: \.sessionId)
            for row in tables.encoderSessions.sorted(by: { ($0.dateTime, $0.id) < ($1.dateTime, $1.id) }) {
                let mappedID = AndroidBackupImporter.deterministicUUID(entity: "encoder-session", id: row.id)
                if (try existingRowID("SELECT id FROM encoder_sessions WHERE id=? OR session_key=? LIMIT 1", mappedID.uuidString, row.sessionKey)) != nil { continue }
                guard let ownerUUID = row.athleteId.flatMap({ athleteUUIDByAndroidID[$0] }),
                      try rowExists("SELECT 1 FROM athletes WHERE id=?", ownerUUID.uuidString),
                      let exercise = EncoderExercise(rawValue: row.exercise),
                      let timingMode = VideoTimingMode(rawValue: row.timingMode) else {
                    skippedEncoder += 1
                    warnings.append("Skipped encoder session \(row.id): unmapped owner or unknown enum")
                    continue
                }
                do {
                    var repetitions: [SavedEncoderRepetition] = []
                    for rRow in (encoderRepsBySession[row.id] ?? []).sorted(by: { $0.ordinal < $1.ordinal }) {
                        guard let quality = RepetitionQuality(rawValue: rRow.quality) else {
                            throw EncoderInputError("unknown repetition quality")
                        }
                        var reasons = Set<QualityReason>()
                        if !rRow.reasons.isEmpty {
                            for raw in rRow.reasons.split(separator: ",") {
                                guard let reason = QualityReason(rawValue: String(raw)) else {
                                    throw EncoderInputError("unknown quality reason \(raw)")
                                }
                                reasons.insert(reason)
                            }
                        }
                        var metrics: [SavedEncoderMetric] = []
                        for mRow in encoderMetricsByRep[rRow.id] ?? [] {
                            guard let key = EncoderMetricKey(rawValue: mRow.key),
                                  let unit = EncoderMetricUnit(rawValue: mRow.unit),
                                  let validity = MetricValidity(rawValue: mRow.validity) else {
                                throw EncoderInputError("unknown encoder metric")
                            }
                            let metricReason: QualityReason?
                            if let rawReason = mRow.reason {
                                guard let parsed = QualityReason(rawValue: rawReason) else {
                                    throw EncoderInputError("unknown quality reason \(rawReason)")
                                }
                                metricReason = parsed
                            } else {
                                metricReason = nil
                            }
                            guard (mRow.value == nil || mRow.value!.isFinite),
                                  (validity == .invalid || mRow.value != nil) else {
                                throw EncoderInputError("invalid encoder metric value/validity")
                            }
                            metrics.append(SavedEncoderMetric(
                                key: key, value: mRow.value, unit: unit, validity: validity,
                                reason: metricReason
                            ))
                        }
                        guard rRow.eccentricStartSample >= 0, rRow.eccentricEndSample >= rRow.eccentricStartSample,
                              rRow.concentricStartSample >= 0, rRow.concentricEndSample >= rRow.concentricStartSample else {
                            throw EncoderInputError("invalid phase bounds")
                        }
                        repetitions.append(SavedEncoderRepetition(
                            id: AndroidBackupImporter.deterministicUUID(entity: "encoder-repetition", id: rRow.id),
                            ordinal: rRow.ordinal, startSample: rRow.startSample, endSample: rRow.endSample,
                            eccentricPhase: MovementPhase(direction: .down, startSample: rRow.eccentricStartSample, endSample: rRow.eccentricEndSample),
                            concentricPhase: MovementPhase(direction: .up, startSample: rRow.concentricStartSample, endSample: rRow.concentricEndSample),
                            quality: quality, reasons: reasons, metrics: metrics
                        ))
                    }
                    let sampleRows: [AndroidBackupEncoderSample] = encoderSamplesBySession[row.id] ?? []
                    let trace = sampleRows
                        .sorted(by: { $0.ordinal < $1.ordinal })
                        .map { sRow in
                            SavedEncoderSample(
                                ordinal: sRow.ordinal, frameIndex: sRow.frameIndex,
                                sourcePtsUs: sRow.sourcePtsUs, physicalTimeUs: sRow.physicalTimeUs,
                                rawPixelX: sRow.rawPixelX, rawPixelY: sRow.rawPixelY,
                                rawMetricX: sRow.rawMetricX, rawMetricY: sRow.rawMetricY,
                                smoothedMetricX: sRow.smoothedMetricX, smoothedMetricY: sRow.smoothedMetricY,
                                velocityXMps: sRow.velocityXMps, velocityYMps: sRow.velocityYMps,
                                confidence: sRow.confidence, trackingStatus: sRow.trackingStatus,
                                observationKind: sRow.observationKind, fitResidualM: sRow.fitResidualM,
                                gapBeforeUs: sRow.gapBeforeUs
                            )
                        }
                    var config = EncoderAnalysisConfig()
                    config.version = row.analysisVersion
                    config.minimumVelocityMps = row.minimumVelocityMps
                    config.noiseMultiplier = row.noiseMultiplier
                    config.exitRatio = row.exitRatio
                    config.minimumDirectionHoldUs = row.minimumDirectionHoldUs
                    config.stationaryDurationUs = row.stationaryDurationUs
                    config.pauseDurationUs = row.pauseDurationUs
                    config.minimumPhaseDurationUs = row.minimumPhaseDurationUs
                    config.minimumPhaseDisplacementM = row.minimumPhaseDisplacementM
                    config.romOutlierFraction = row.romOutlierFraction
                    config.minimumMedianConfidence = row.minimumMedianConfidence
                    config.maximumUncertainFraction = row.maximumUncertainFraction
                    guard row.calibrationAX.isFinite, row.calibrationAY.isFinite,
                          row.calibrationBX.isFinite, row.calibrationBY.isFinite else {
                        throw EncoderInputError("calibration coordinates must be finite")
                    }
                    let saved = SavedEncoderSession(
                        id: mappedID, sessionKey: row.sessionKey, ownerID: ownerUUID, exercise: exercise,
                        loadKg: row.loadKg,
                        recordedAt: Date(timeIntervalSince1970: Double(row.dateTime) / 1000.0),
                        sourceKind: row.source, observedFps: row.observedFps,
                        nominalFps: row.nominalFps, captureFps: row.captureFps,
                        timingMode: timingMode, slowMotionFactor: row.slowMotionFactor,
                        calibrationFrameIndex: row.calibrationFrameIndex,
                        calibrationPointA: TrackingPoint(x: row.calibrationAX, y: row.calibrationAY),
                        calibrationPointB: TrackingPoint(x: row.calibrationBX, y: row.calibrationBY),
                        referenceLengthM: row.referenceLengthM, metersPerPixel: row.metersPerPixel,
                        analysisVersion: row.analysisVersion, repetitions: repetitions,
                        bestMcv: row.bestMcv, setVelocityLoss: row.setVelocityLoss, notes: row.notes,
                        config: config, trace: trace
                    )
                    try encoderValidateForSave(saved)
                    try insertEncoderSessionRows(saved, ownerID: ownerUUID)
                    encoderImported += 1
                } catch {
                    skippedEncoder += 1
                    warnings.append("Skipped encoder session \(row.id): invalid encoder data")
                }
            }

            try checkForeignKeys()
            try Self.execute(connection, "COMMIT")
            return BackupImportReport(
                sourceKind: .androidV1,
                athletesImported: athletesImported,
                groupsImported: groupsImported,
                membershipsImported: membershipsImported,
                measurementsImported: measurementsImported,
                mobilityEvaluationsImported: mobilityImported,
                angleAnalysesImported: 0,
                fvpAssessmentsImported: fvpImported,
                encoderSessionsImported: encoderImported,
                skippedEncoderSessions: skippedEncoder,
                skippedFvpAssessments: skippedFvp,
                skippedTestingSessions: tables.testingSessions.count,
                skippedLegacyAngleAnalyses: tables.angleAnalyses.count,
                skippedUnsupportedAssessments: skippedUnsupported,
                warnings: warnings
            )
        } catch {
            try? Self.execute(connection, "ROLLBACK")
            throw error
        }
    }

    private func existingRowID(_ sql: String, _ idValue: String, _ keyValue: String) throws -> UUID? {
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, idValue)
        text(stmt, 2, keyValue)
        let step = sqlite3_step(stmt)
        guard step == SQLITE_ROW || step == SQLITE_DONE else {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
        guard step == SQLITE_ROW else { return nil }
        guard let idText = string(stmt, 0), let uuid = UUID(uuidString: idText) else {
            throw StoreError.sqlite("invalid stored row identity")
        }
        return uuid
    }

    private func rowExists(_ sql: String, _ value: String) throws -> Bool {
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, value)
        let step = sqlite3_step(stmt)
        guard step == SQLITE_ROW || step == SQLITE_DONE else {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
        return step == SQLITE_ROW
    }

    /// Rebuilds a temporal draft from Android attempt events when every
    /// event carries a frame index and a known kind; nil otherwise
    /// (legacy measurement only). Realtime is assumed declared — the
    /// caller still requires `validate()` + exact metric recomputation.
    private static func androidTemporalDraft(
        attempt: AndroidBackupAttempt,
        measurement: SavedMeasurement,
        ownerID: UUID,
        events: [AndroidBackupAttemptEvent]
    ) -> TemporalJumpDraft? {
        guard !events.isEmpty else { return nil }
        var marks: [JumpEventMark] = []
        for event in events.sorted(by: { $0.ordinal < $1.ordinal }) {
            guard let kind = JumpEventKind(rawValue: event.type), let frameIndex = event.frameIndex else {
                return nil
            }
            marks.append(JumpEventMark(
                kind: kind, frameIndex: frameIndex, ptsUs: event.ptsUs,
                previousPtsUs: event.previousPtsUs, nextPtsUs: event.nextPtsUs
            ))
        }
        let origin = min(
            marks.map(\.ptsUs).min() ?? 0,
            marks.compactMap(\.previousPtsUs).min() ?? 0
        )
        guard marks.allSatisfy({ (0..<250_000).contains($0.frameIndex) }) else {
            return nil
        }
        let maxFrame = marks.map(\.frameIndex).max() ?? 0
        var frameCount = maxFrame + 1
        if marks.contains(where: { $0.frameIndex == maxFrame && $0.nextPtsUs != nil }) {
            guard frameCount < 250_000 else { return nil }
            frameCount += 1
        }
        return TemporalJumpDraft(
            sessionKey: measurement.sessionKey,
            ownerID: ownerID,
            protocolKey: measurement.protocolKey,
            side: measurement.side,
            dropHeightCm: measurement.dropHeightCm,
            recordedAt: measurement.recordedAt,
            notes: measurement.notes,
            source: JumpVideoSource(rawValue: attempt.source) ?? .files,
            sourceFrameCount: frameCount,
            sourceOriginUs: origin,
            temporalState: .realtimeDeclared,
            events: marks
        )
    }
}
