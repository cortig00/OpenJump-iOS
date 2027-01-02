import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif

extension SQLiteStore {
    /// A single, synchronous actor read transaction. No awaited page calls,
    /// normalized roster/history models, DB copying, or restore/write seam.
    public func exportData(format: AppleExportFormat, createdAt: Date = Date(),
                    limits: AppleExportLimits = .standard) throws -> AppleExportResult {
        try exportData(format: format, createdAt: createdAt, limits: limits, includeMedia: false)
    }

    /// Internal media-aware variant. Public callers cannot produce JSON that
    /// claims `mediaIncluded=true` without actually wrapping images in a media
    /// archive (see `exportMediaBackup`).
    func exportData(format: AppleExportFormat, createdAt: Date, limits: AppleExportLimits,
                    includeMedia: Bool) throws -> AppleExportResult {
        try limits.validate()
        guard format != .mediaBackup else { throw AppleDataExportError.invalidSnapshot }
        guard !includeMedia || format == .jsonBackup else { throw AppleDataExportError.invalidSnapshot }
        guard createdAt.timeIntervalSince1970.isFinite else { throw AppleDataExportError.invalidSnapshot }
        try Task.checkCancellation()
        try Self.execute(connection, "BEGIN DEFERRED")
        do {
            let counts = try exportAdmissionCounts(limits)
            var remainingTextBytes = limits.maxBytes
            var output = AppleBoundedExportBytes(limit: limits.maxBytes)
            let encoder = AppleDataExport.encoder()
            if format == .jsonBackup {
                try output.append(AppleDataExport.jsonPrefix(createdAt: createdAt, includeMedia: includeMedia))
            } else {
                try output.append(AppleDataExport.csvColumns.joined(separator: ",") + "\r\n")
            }
            var names: [String: String] = [:]
            var profileIDs = Set<UUID>()
            let profiles = try prepare("SELECT id,name,weight_kg,height_cm,notes,created_at,updated_at,archived_at,avatar_key FROM athletes ORDER BY id")
            defer { sqlite3_finalize(profiles) }
            while try exportStep(profiles) {
                let id = try exportRequiredText(profiles, 0, maximum: 36, budget: &remainingTextBytes)
                guard let uuid = UUID(uuidString: id), profileIDs.insert(uuid).inserted else { throw AppleDataExportError.invalidSnapshot }
                let profile = AppleExportProfile(id: id,
                    name: try exportRequiredText(profiles, 1, maximum: 120, budget: &remainingTextBytes),
                    weightKg: try exportOptionalNumber(profiles, 2), heightCm: try exportOptionalNumber(profiles, 3),
                    notes: try exportOptionalText(profiles, 4, maximum: 500, budget: &remainingTextBytes),
                    createdAt: try exportNumber(profiles, 5), updatedAt: try exportNumber(profiles, 6),
                    archivedAt: try exportOptionalNumber(profiles, 7),
                    avatarKey: try exportOptionalText(profiles, 8, maximum: 120, budget: &remainingTextBytes))
                do {
                    _ = try Athlete(id: uuid, name: profile.name, weightKg: profile.weightKg, heightCm: profile.heightCm,
                        notes: profile.notes, createdAt: Date(timeIntervalSince1970: profile.createdAt),
                        updatedAt: Date(timeIntervalSince1970: profile.updatedAt),
                        archivedAt: profile.archivedAt.map { Date(timeIntervalSince1970: $0) }, avatarKey: profile.avatarKey)
                } catch { throw AppleDataExportError.invalidSnapshot }
                if format == .jsonBackup {
                    if !names.isEmpty { try output.append(",") }
                    try output.append(encoder.encode(profile))
                }
                names[id] = profile.name
            }
            guard names.count == counts[0] else { throw AppleDataExportError.invalidSnapshot }
            if format == .jsonBackup { try output.append("],\"measurements\":[") }
            // A streaming SQL cursor retains only one raw root and its children.
            // Unlike history(limit:), no model normalization or UUID case change
            // can invalidate a keyset cursor; ties use the stored raw id.
            let roots = try prepare("SELECT id,session_key,owner_id,protocol_key,side,drop_height_cm,recorded_at,notes FROM assessments ORDER BY recorded_at DESC,id DESC")
            defer { sqlite3_finalize(roots) }
            var rootIDs = Set<UUID>()
            var metricCount = 0, eventCount = 0, analysisCount = 0, horizontalCount = 0
            while try exportStep(roots) {
                let id = try exportRequiredText(roots, 0, maximum: 36, budget: &remainingTextBytes)
                guard let uuid = UUID(uuidString: id), rootIDs.insert(uuid).inserted else { throw AppleDataExportError.invalidSnapshot }
                let session = try exportRequiredText(roots, 1, maximum: 240, budget: &remainingTextBytes)
                let owner = try exportOptionalText(roots, 2, maximum: 36, budget: &remainingTextBytes)
                if let owner {
                    guard UUID(uuidString: owner) != nil, names[owner] != nil else { throw AppleDataExportError.invalidSnapshot }
                }
                let protocolRaw = try exportRequiredText(roots, 3, maximum: 120, budget: &remainingTextBytes)
                guard let protocolKey = SavedProtocol(rawValue: protocolRaw) else { throw AppleDataExportError.invalidSnapshot }
                let side = try exportOptionalText(roots, 4, maximum: 80, budget: &remainingTextBytes)
                let drop = try exportOptionalNumber(roots, 5)
                let date = try exportNumber(roots, 6)
                let notes = try exportOptionalText(roots, 7, maximum: 500, budget: &remainingTextBytes)
                let metrics = try exportMetrics(id, budget: &remainingTextBytes)
                let graph = try exportAnalysis(id, budget: &remainingTextBytes)
                var horizontal: AppleExportHorizontal?
                do {
                    if protocolKey == .horizontal, let data = try horizontalSpatialData(measurementID: uuid) {
                        let spatial = AppleExportHorizontal(data)
                        _ = try spatial.validatedDraft(metrics: metrics)
                        horizontal = spatial
                        horizontalCount += 1
                    }
                    _ = try SavedMeasurement(id: uuid, sessionKey: session, ownerID: owner.flatMap(UUID.init(uuidString:)),
                        protocolKey: protocolKey, side: side, dropHeightCm: drop,
                        recordedAt: Date(timeIntervalSince1970: date), notes: notes, metrics: metrics)
                    if let graph {
                        guard let ownerID = owner.flatMap(UUID.init(uuidString:)) else { throw AppleDataExportError.invalidSnapshot }
                        try Self.validateTemporalMetrics(metrics, protocolKey: protocolKey)
                        let draft = TemporalJumpDraft(sessionKey: session, ownerID: ownerID, protocolKey: protocolKey,
                            side: side, dropHeightCm: drop, recordedAt: Date(timeIntervalSince1970: date), notes: notes,
                            source: graph.source, sourceFrameCount: graph.sourceFrameCount, sourceOriginUs: graph.sourceOriginUs,
                            temporalState: graph.temporalState, events: graph.events.map(\.mark))
                        try draft.validate()
                        guard try TemporalJumpEngine.calculate(draft: draft) == metrics else { throw AppleDataExportError.invalidSnapshot }
                    }
                } catch { throw AppleDataExportError.invalidSnapshot }
                let item = AppleExportMeasurement(id: id, sessionKey: session, ownerID: owner, protocolKey: protocolKey,
                    side: side, dropHeightCm: drop, recordedAt: date, notes: notes, metrics: metrics, analysis: graph, horizontal: horizontal)
                metricCount += metrics.count
                eventCount += graph?.events.count ?? 0
                analysisCount += graph == nil ? 0 : 1
                if format == .jsonBackup {
                    if rootIDs.count > 1 { try output.append(",") }
                    try output.append(encoder.encode(item))
                } else {
                    for metric in metrics {
                        try output.append(AppleDataExport.csvRow(item, metric: metric, ownerName: owner.flatMap { names[$0] }))
                    }
                }
            }
            // v2 sections (Slice 4C): groups, memberships, mobility and
            // angle analyses. CSV output is unchanged; these rows are
            // still walked and counted so admission limits apply equally.
            var groupCount = 0, memberCount = 0, mobilityCount = 0
            var angleAnalysisCount = 0, angleFrameCount = 0, angleMarkCount = 0
            if format == .jsonBackup { try output.append("],\"athleteGroups\":[") }
            do {
                let groupStmt = try prepare("SELECT id,name,notes,created_at,updated_at,archived_at FROM athlete_groups ORDER BY created_at,id")
                defer { sqlite3_finalize(groupStmt) }
                while try exportStep(groupStmt) {
                    guard let group = try? groupRow(groupStmt) else { throw AppleDataExportError.invalidSnapshot }
                    if format == .jsonBackup {
                        if groupCount > 0 { try output.append(",") }
                        try output.append(encoder.encode(AppleExportGroup(
                            id: group.id.uuidString, name: group.name, notes: group.notes,
                            createdAt: group.createdAt.timeIntervalSince1970,
                            updatedAt: group.updatedAt.timeIntervalSince1970,
                            archivedAt: group.archivedAt?.timeIntervalSince1970
                        )))
                    }
                    groupCount += 1
                }
            }
            if format == .jsonBackup { try output.append("],\"athleteGroupMembers\":[") }
            do {
                let memberStmt = try prepare("SELECT group_id,athlete_id FROM athlete_group_members ORDER BY group_id,athlete_id")
                defer { sqlite3_finalize(memberStmt) }
                while try exportStep(memberStmt) {
                    guard let groupID = string(memberStmt, 0), let athleteID = string(memberStmt, 1),
                          UUID(uuidString: groupID) != nil, UUID(uuidString: athleteID) != nil else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    if format == .jsonBackup {
                        if memberCount > 0 { try output.append(",") }
                        try output.append(encoder.encode(AppleExportGroupMember(groupID: groupID, athleteID: athleteID)))
                    }
                    memberCount += 1
                }
            }
            if format == .jsonBackup { try output.append("],\"mobilityEvaluations\":[") }
            do {
                let mobilityStmt = try prepare("SELECT id,owner_id,created_at,protocol_version,readings_json,notes FROM mobility_evaluations ORDER BY created_at DESC,id ASC")
                defer { sqlite3_finalize(mobilityStmt) }
                while try exportStep(mobilityStmt) {
                    let evaluation: SavedMobilityEvaluation
                    do { evaluation = try mobilityRow(mobilityStmt) } catch { throw AppleDataExportError.invalidSnapshot }
                    if format == .jsonBackup {
                        if mobilityCount > 0 { try output.append(",") }
                        try output.append(encoder.encode(AppleExportMobilityEvaluation(
                            id: evaluation.id.uuidString, ownerID: evaluation.ownerID.uuidString,
                            createdAt: evaluation.createdAt.timeIntervalSince1970,
                            readings: evaluation.readings, notes: evaluation.notes,
                            protocolVersion: evaluation.protocolVersion
                        )))
                    }
                    mobilityCount += 1
                }
            }
            if format == .jsonBackup { try output.append("],\"angleAnalyses\":[") }
            do {
                var angleIDs: [UUID] = []
                let rootStmt = try prepare("SELECT id FROM angle_analyses ORDER BY created_at DESC,id DESC")
                defer { sqlite3_finalize(rootStmt) }
                while try exportStep(rootStmt) {
                    guard let id = string(rootStmt, 0).flatMap(UUID.init(uuidString:)) else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    angleIDs.append(id)
                }
                for angleID in angleIDs {
                    let analysis: SavedAngleAnalysis
                    do { analysis = try angleAnalysis(id: angleID) } catch { throw AppleDataExportError.invalidSnapshot }
                    if format == .jsonBackup {
                        if angleAnalysisCount > 0 { try output.append(",") }
                        try output.append(encoder.encode(Self.exportAngleAnalysis(analysis)))
                    }
                    angleAnalysisCount += 1
                    angleFrameCount += analysis.frames.count
                    angleMarkCount += analysis.frames.reduce(0) { $0 + $1.marks.count }
                }
            }
            var fvpAssessmentCount = 0, fvpConditionCount = 0, fvpAttemptCount = 0
            if format == .jsonBackup { try output.append("],\"fvpAssessments\":[") }
            do {
                var fvpIDs: [UUID] = []
                let rootStmt = try prepare("SELECT id FROM fvp_assessments ORDER BY recorded_at DESC,id DESC")
                defer { sqlite3_finalize(rootStmt) }
                while try exportStep(rootStmt) {
                    guard let id = string(rootStmt, 0).flatMap(UUID.init(uuidString:)) else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    fvpIDs.append(id)
                }
                for fvpID in fvpIDs {
                    let assessment: SavedFvpAssessment
                    do {
                        assessment = try fvpAssessment(id: fvpID)
                        try fvpValidateForSave(assessment)
                    } catch { throw AppleDataExportError.invalidSnapshot }
                    if assessment.ownerID.map({ names[$0.uuidString] == nil }) ?? false {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    if format == .jsonBackup {
                        if fvpAssessmentCount > 0 { try output.append(",") }
                        try output.append(encoder.encode(Self.exportFvpAssessment(assessment)))
                    }
                    fvpAssessmentCount += 1
                    fvpConditionCount += assessment.conditions.count
                    fvpAttemptCount += assessment.conditions.reduce(0) { $0 + $1.attempts.count }
                }
            }
            var encoderSessionCount = 0, encoderRepetitionCount = 0, encoderMetricCount = 0
            if format == .jsonBackup { try output.append("],\"encoderSessions\":[") }
            do {
                var encoderIDs: [UUID] = []
                let rootStmt = try prepare("SELECT id FROM encoder_sessions ORDER BY recorded_at DESC,id DESC")
                defer { sqlite3_finalize(rootStmt) }
                while try exportStep(rootStmt) {
                    guard let id = string(rootStmt, 0).flatMap(UUID.init(uuidString:)) else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    encoderIDs.append(id)
                }
                for encoderID in encoderIDs {
                    let session: SavedEncoderSession
                    do {
                        session = try encoderSession(id: encoderID)
                        try encoderValidateForSave(session)
                    } catch { throw AppleDataExportError.invalidSnapshot }
                    if session.ownerID.map({ names[$0.uuidString] == nil }) ?? false {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    if format == .jsonBackup {
                        if encoderSessionCount > 0 { try output.append(",") }
                        try output.append(encoder.encode(Self.exportEncoderSession(session)))
                    }
                    encoderSessionCount += 1
                    encoderRepetitionCount += session.repetitions.count
                    encoderMetricCount += session.repetitions.reduce(0) { $0 + $1.metrics.count }
                }
            }
            // Also catches orphan children in older schemas without declared FKs.
            guard rootIDs.count == counts[1], metricCount == counts[2],
                  eventCount == counts[3], analysisCount == counts[4],
                  groupCount == counts[5], memberCount == counts[6], mobilityCount == counts[7],
                  angleAnalysisCount == counts[8], angleFrameCount == counts[9],
                  angleMarkCount == counts[10], fvpAssessmentCount == counts[12],
                  fvpConditionCount == counts[13], fvpAttemptCount == counts[14],
                  encoderSessionCount == counts[15], encoderRepetitionCount == counts[16],
                  encoderMetricCount == counts[17], horizontalCount == counts[18],
                  horizontalCount * 2 == counts[19]
                  else { throw AppleDataExportError.invalidSnapshot }
            if format == .jsonBackup {
                // Additive v10 section: custom angle templates travel with the
                // manifest (no extra media entries). Old backups omit it.
                try output.append("],\"angleTemplates\":[")
                var templateCount = 0
                let templateStmt = try prepare("SELECT id,name,base_template_key,landmark_a,landmark_b,landmark_c,setup_note,default_preset,created_at,updated_at,archived_at,template_key FROM angle_templates ORDER BY created_at,id")
                defer { sqlite3_finalize(templateStmt) }
                while try exportStep(templateStmt) {
                    let rawID = try exportRequiredText(templateStmt, 0, maximum: 36, budget: &remainingTextBytes)
                    guard let uuid = UUID(uuidString: rawID),
                          let baseRaw = try exportOptionalText(templateStmt, 2, maximum: 120, budget: &remainingTextBytes),
                          let base = AnglePlacementTemplate(rawValue: baseRaw),
                          let presetRaw = try exportOptionalText(templateStmt, 7, maximum: 120, budget: &remainingTextBytes),
                          let preset = AngleClinicalPreset(rawValue: presetRaw) else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    let createdAt = try exportNumber(templateStmt, 8)
                    let updatedAt = try exportNumber(templateStmt, 9)
                    let archivedAt = try exportOptionalNumber(templateStmt, 10)
                    let storedKey = try exportOptionalText(templateStmt, 11, maximum: 120, budget: &remainingTextBytes)
                    let template: AngleCustomTemplate
                    do {
                        template = try AngleCustomTemplate(
                            id: uuid,
                            name: try exportRequiredText(templateStmt, 1, maximum: 500, budget: &remainingTextBytes),
                            baseTemplate: base,
                            landmarkA: try exportOptionalText(templateStmt, 3, maximum: 2_000, budget: &remainingTextBytes),
                            landmarkB: try exportOptionalText(templateStmt, 4, maximum: 2_000, budget: &remainingTextBytes),
                            landmarkC: try exportOptionalText(templateStmt, 5, maximum: 2_000, budget: &remainingTextBytes),
                            setupNote: try exportOptionalText(templateStmt, 6, maximum: 2_000, budget: &remainingTextBytes),
                            defaultPreset: preset,
                            createdAt: Date(timeIntervalSince1970: createdAt),
                            updatedAt: Date(timeIntervalSince1970: updatedAt),
                            archivedAt: archivedAt.map { Date(timeIntervalSince1970: $0) }
                        )
                    } catch { throw AppleDataExportError.invalidSnapshot }
                    guard storedKey == template.templateKey else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    if templateCount > 0 { try output.append(",") }
                    try output.append(encoder.encode(AppleExportAngleTemplate(
                        id: template.id.uuidString, templateKey: template.templateKey,
                        name: template.name, baseTemplateKey: template.baseTemplateKey,
                        landmarkA: template.landmarkA, landmarkB: template.landmarkB,
                        landmarkC: template.landmarkC, setupNote: template.setupNote,
                        defaultPreset: template.defaultPreset.rawValue,
                        createdAt: template.createdAt.timeIntervalSince1970,
                        updatedAt: template.updatedAt.timeIntervalSince1970,
                        archivedAt: template.archivedAt?.timeIntervalSince1970
                    )))
                    templateCount += 1
                }
                guard templateCount == counts[11] else { throw AppleDataExportError.invalidSnapshot }
                // Additive section: group testing sessions travel inside JSON/ZIP backups.
                // Old backups omit this key and continue to restore cleanly.
                try output.append("],\"testingSessions\":[")
                var testingSessionCount = 0
                var testingParticipantCount = 0
                var testingMeasurementLinkCount = 0
                let testingStmt = try prepare("""
                    SELECT id,group_id,group_name_snapshot,family,protocol_key,side,drop_height_cm, \
                    target_attempts,status,current_ordinal,created_at,updated_at,completed_at \
                    FROM testing_sessions ORDER BY created_at,id
                    """)
                defer { sqlite3_finalize(testingStmt) }
                while try exportStep(testingStmt) {
                    let rawID = try exportRequiredText(testingStmt, 0, maximum: 36, budget: &remainingTextBytes)
                    let groupID = try exportOptionalText(testingStmt, 1, maximum: 36, budget: &remainingTextBytes)
                    let snapshot = try exportRequiredText(testingStmt, 2, maximum: 120, budget: &remainingTextBytes)
                    let family = try exportRequiredText(testingStmt, 3, maximum: 20, budget: &remainingTextBytes)
                    let protoRaw = try exportRequiredText(testingStmt, 4, maximum: 40, budget: &remainingTextBytes)
                    let side = try exportOptionalText(testingStmt, 5, maximum: 20, budget: &remainingTextBytes)
                    let dropHeight = try exportOptionalNumber(testingStmt, 6)
                    let targetAttemptsRaw = try exportInteger(testingStmt, 7)
                    let statusRaw = try exportRequiredText(testingStmt, 8, maximum: 20, budget: &remainingTextBytes)
                    let currentOrdinalRaw = try exportInteger(testingStmt, 9)
                    let createdAtSec = try exportNumber(testingStmt, 10)
                    let updatedAtSec = try exportNumber(testingStmt, 11)
                    let completedAtSec = try exportOptionalNumber(testingStmt, 12)
                    guard let sessionUUID = UUID(uuidString: rawID),
                          let proto = SavedProtocol(rawValue: protoRaw),
                          let status = TestingStatus(rawValue: statusRaw),
                          let targetAttempts = Int(exactly: targetAttemptsRaw),
                          let currentOrdinal = Int(exactly: currentOrdinalRaw) else {
                        throw AppleDataExportError.invalidSnapshot
                    }
                    do {
                        _ = try TestingSession(
                            id: sessionUUID,
                            groupID: groupID.flatMap(UUID.init(uuidString:)),
                            groupNameSnapshot: snapshot,
                            family: family,
                            protocolKey: proto,
                            side: side,
                            dropHeightCm: dropHeight,
                            targetAttempts: targetAttempts,
                            status: status,
                            currentOrdinal: currentOrdinal,
                            createdAt: Date(timeIntervalSince1970: createdAtSec),
                            updatedAt: Date(timeIntervalSince1970: updatedAtSec),
                            completedAt: completedAtSec.map { Date(timeIntervalSince1970: $0) }
                        )
                    } catch { throw AppleDataExportError.invalidSnapshot }

                    let partStmt = try prepare("SELECT athlete_id,ordinal,skipped_at FROM testing_participants WHERE session_id=? ORDER BY ordinal")
                    defer { sqlite3_finalize(partStmt) }
                    text(partStmt, 1, rawID)
                    var participants: [AppleExportTestingParticipant] = []
                    while try exportStep(partStmt) {
                        let aID = try exportRequiredText(partStmt, 0, maximum: 36, budget: &remainingTextBytes)
                        guard UUID(uuidString: aID) != nil,
                              let ordinal = Int(exactly: try exportInteger(partStmt, 1)) else {
                            throw AppleDataExportError.invalidSnapshot
                        }
                        let skippedAt = try exportOptionalNumber(partStmt, 2)
                        participants.append(AppleExportTestingParticipant(athleteID: aID, ordinal: ordinal, skippedAt: skippedAt))
                    }
                    let linkStmt = try prepare("SELECT measurement_id FROM testing_session_measurements WHERE session_id=? ORDER BY measurement_id")
                    defer { sqlite3_finalize(linkStmt) }
                    text(linkStmt, 1, rawID)
                    var linkedIDs: [String] = []
                    while try exportStep(linkStmt) {
                        let mID = try exportRequiredText(linkStmt, 0, maximum: 36, budget: &remainingTextBytes)
                        guard UUID(uuidString: mID) != nil else { throw AppleDataExportError.invalidSnapshot }
                        linkedIDs.append(mID)
                    }
                    if testingSessionCount > 0 { try output.append(",") }
                    try output.append(encoder.encode(AppleExportTestingSession(
                        id: rawID, groupID: groupID, groupNameSnapshot: snapshot, family: family,
                        protocolKey: proto, side: side, dropHeightCm: dropHeight,
                        targetAttempts: targetAttempts, status: status, currentOrdinal: currentOrdinal,
                        createdAt: createdAtSec, updatedAt: updatedAtSec, completedAt: completedAtSec,
                        participants: participants, measurementIDs: linkedIDs
                    )))
                    testingSessionCount += 1
                    testingParticipantCount += participants.count
                    testingMeasurementLinkCount += linkedIDs.count
                }
                guard testingSessionCount == counts[20],
                      testingParticipantCount == counts[21],
                      testingMeasurementLinkCount == counts[22] else {
                    throw AppleDataExportError.invalidSnapshot
                }
                try output.append("]}")
            }
            try Task.checkCancellation()
            try Self.execute(connection, "COMMIT")
            return AppleExportResult(format: format, data: output.data, profileCount: names.count,
                measurementCount: rootIDs.count, metricCount: metricCount, groupCount: groupCount,
                mobilityCount: mobilityCount, angleAnalysisCount: angleAnalysisCount,
                fvpAssessmentCount: fvpAssessmentCount, encoderSessionCount: encoderSessionCount,
                mediaIncluded: includeMedia,
                angleImageCount: 0,
                angleImageByteCount: 0,
                createdAt: createdAt)
        } catch {
            try? Self.execute(connection, "ROLLBACK")
            throw error
        }
    }

    static func exportAngleAnalysis(_ analysis: SavedAngleAnalysis) -> AppleExportAngleAnalysis {
        AppleExportAngleAnalysis(
            id: analysis.id.uuidString,
            analysisFormat: analysis.analysisFormat,
            sessionKey: analysis.sessionKey,
            ownerID: analysis.ownerID?.uuidString,
            createdAt: analysis.createdAt.timeIntervalSince1970,
            updatedAt: analysis.updatedAt.timeIntervalSince1970,
            revision: analysis.revision,
            frames: analysis.frames.map { frame in
                AppleExportAngleFrame(
                    id: frame.id.uuidString,
                    ordinal: frame.ordinal,
                    assignedFrameIndex: frame.assignedFrameIndex,
                    reportedFrameIndex: frame.reportedFrameIndex,
                    assignedPtsUs: frame.assignedPtsUs,
                    reportedPtsUs: frame.reportedPtsUs,
                    encodedWidth: frame.encodedWidth,
                    encodedHeight: frame.encodedHeight,
                    presentationWidth: frame.presentationWidth,
                    presentationHeight: frame.presentationHeight,
                    rotationDegrees: frame.rotationDegrees,
                    geometryVersion: frame.geometryVersion,
                    imageKey: frame.imageKey,
                    imageWidth: frame.imageWidth,
                    imageHeight: frame.imageHeight,
                    imageByteCount: frame.imageByteCount,
                    imageSha256: frame.imageSha256,
                    imageMimeType: frame.imageMimeType,
                    marks: frame.marks.map { mark in
                        AppleExportAngleMark(
                            id: mark.id.uuidString, ordinal: mark.ordinal, name: mark.name,
                            colorArgb: mark.colorArgb, visible: mark.visible,
                            pointAX: mark.pointAX, pointAY: mark.pointAY,
                            pointBX: mark.pointBX, pointBY: mark.pointBY,
                            pointCX: mark.pointCX, pointCY: mark.pointCY
                        )
                    }
                )
            },
            readingPreset: analysis.readingPreset?.rawValue,
            readingFormula: analysis.readingFormula?.rawValue,
            placementTemplateKey: analysis.placementTemplateKey,
            side: analysis.side?.rawValue,
            originSessionKey: analysis.originSessionKey
        )
    }


    static func exportFvpAssessment(_ a: SavedFvpAssessment) -> AppleExportFvpAssessment {
        AppleExportFvpAssessment(
            id: a.id.uuidString, sessionKey: a.sessionKey, ownerID: a.ownerID?.uuidString,
            protocolKey: a.fvpProtocol.rawValue, recordedAt: a.recordedAt.timeIntervalSince1970,
            bodyMassKg: a.bodyMassKg, bodyMassSource: a.bodyMassSource.rawValue,
            pushOffMode: a.pushOffMode.rawValue, pushOffM: a.pushOffM,
            pushOffSource: a.pushOffSource.rawValue, pushOffLandmark: a.pushOffLandmark,
            pushOffLandmarkHeightCm: a.pushOffLandmarkHeightCm, pushOffProtocol: a.pushOffProtocol,
            pushOffMeasuredAt: a.pushOffMeasuredAt?.timeIntervalSince1970,
            pushOffCrouchCm: a.pushOffCrouchCm, pushOffExtendedCm: a.pushOffExtendedCm,
            sourceFps: a.sourceFps, algorithmVersion: a.algorithmVersion,
            methodVersion: a.methodVersion, notes: a.notes,
            f0N: a.f0N, slopeFv: a.slopeFv, sfvNsPerM: a.sfvNsPerM,
            v0Mps: a.v0Mps, pmaxW: a.pmaxW, r2: a.r2, conditionCount: a.conditionCount,
            vMinMps: a.vMinMps, vMaxMps: a.vMaxMps, fMinN: a.fMinN, fMaxN: a.fMaxN,
            f0RelNPerKg: a.f0RelNPerKg, pmaxRelWPerKg: a.pmaxRelWPerKg,
            warningsCsv: a.warnings.map(\.rawValue).joined(separator: ","),
            acquiredAt: a.acquiredAt?.timeIntervalSince1970,
            acquisitionContextKind: a.acquisitionContextKind,
            acquisitionContextKey: a.acquisitionContextKey,
            bodyMassMeasurement: a.bodyMassMeasurement,
            bodyMassMeasuredAt: a.bodyMassMeasuredAt?.timeIntervalSince1970,
            conditions: a.conditions.map { condition in
                AppleExportFvpCondition(
                    id: condition.id.uuidString, ordinal: condition.ordinal,
                    conditionKey: condition.conditionKey, addedLoadKg: condition.addedLoadKg,
                    totalMassKg: condition.totalMassKg, pushOffM: condition.pushOffM,
                    selectedHeightM: condition.selectedHeightM,
                    selectedAttemptOrdinal: condition.selectedAttemptOrdinal,
                    addedLoadSource: condition.addedLoadSource,
                    addedLoadMeasuredAt: condition.addedLoadMeasuredAt?.timeIntervalSince1970,
                    attempts: condition.attempts.map { attempt in
                        AppleExportFvpAttempt(
                            id: attempt.id.uuidString, ordinal: attempt.ordinal,
                            heightM: attempt.heightM, method: attempt.method.rawValue,
                            flightTimeS: attempt.flightTimeS, sourceFps: attempt.sourceFps,
                            sourceMeasurementID: attempt.sourceMeasurementID?.uuidString,
                            valid: attempt.valid, exclusionReason: attempt.exclusionReason,
                            notes: attempt.notes
                        )
                    }
                )
            }
        )
    }


    static func exportEncoderSession(_ session: SavedEncoderSession) -> AppleExportEncoderSession {
        AppleExportEncoderSession(
            id: session.id.uuidString, sessionKey: session.sessionKey,
            ownerID: session.ownerID?.uuidString, exercise: session.exercise.rawValue,
            loadKg: session.loadKg, recordedAt: session.recordedAt.timeIntervalSince1970,
            sourceKind: session.sourceKind, observedFps: session.observedFps,
            nominalFps: session.nominalFps, captureFps: session.captureFps,
            timingMode: session.timingMode.rawValue, slowMotionFactor: session.slowMotionFactor,
            calibrationFrameIndex: session.calibrationFrameIndex,
            calibrationPointAX: session.calibrationPointA?.x, calibrationPointAY: session.calibrationPointA?.y,
            calibrationPointBX: session.calibrationPointB?.x, calibrationPointBY: session.calibrationPointB?.y,
            referenceLengthM: session.referenceLengthM, metersPerPixel: session.metersPerPixel,
            analysisVersion: session.analysisVersion, bestMcv: session.bestMcv,
            setVelocityLoss: session.setVelocityLoss, notes: session.notes,
            config: session.config,
            repetitions: session.repetitions.map { rep in
                AppleExportEncoderRepetition(
                    id: rep.id.uuidString, ordinal: rep.ordinal,
                    startSample: rep.startSample, endSample: rep.endSample,
                    eccentricStartSample: rep.eccentricPhase.startSample,
                    eccentricEndSample: rep.eccentricPhase.endSample,
                    concentricStartSample: rep.concentricPhase.startSample,
                    concentricEndSample: rep.concentricPhase.endSample,
                    quality: rep.quality.rawValue,
                    reasons: rep.reasons.map(\.rawValue).sorted(),
                    metrics: rep.metrics.map { metric in
                        AppleExportEncoderMetric(
                            key: metric.key.rawValue, value: metric.value,
                            unit: metric.unit.rawValue, validity: metric.validity.rawValue,
                            reason: metric.reason?.rawValue
                        )
                    }
                )
            },
            trace: session.trace
        )
    }

    private func exportAdmissionCounts(_ limits: AppleExportLimits) throws -> [Int] {
        guard try Self.scalarInt(connection, "PRAGMA user_version") == Self.schemaVersion else { throw AppleDataExportError.invalidSnapshot }
        let queries = [
            ("SELECT COUNT(*) FROM athletes", limits.profiles),
            ("SELECT COUNT(*) FROM assessments", limits.measurements),
            ("SELECT COUNT(*) FROM attempt_metrics", limits.metrics),
            ("SELECT COUNT(*) FROM assessment_events", limits.events),
            ("SELECT COUNT(*) FROM assessment_analysis", limits.analyses),
            ("SELECT COUNT(*) FROM athlete_groups", limits.groups),
            ("SELECT COUNT(*) FROM athlete_group_members", limits.groupMembers),
            ("SELECT COUNT(*) FROM mobility_evaluations", limits.mobilityEvaluations),
            ("SELECT COUNT(*) FROM angle_analyses", limits.angleAnalyses),
            ("SELECT COUNT(*) FROM angle_analysis_frames", limits.angleFrames),
            ("SELECT COUNT(*) FROM angle_analysis_marks", limits.angleMarks),
            ("SELECT COUNT(*) FROM angle_templates", limits.angleTemplates),
            ("SELECT COUNT(*) FROM fvp_assessments", limits.fvpAssessments),
            ("SELECT COUNT(*) FROM fvp_conditions", limits.fvpConditions),
            ("SELECT COUNT(*) FROM fvp_attempts", limits.fvpAttempts),
            ("SELECT COUNT(*) FROM encoder_sessions", limits.encoderSessions),
            ("SELECT COUNT(*) FROM encoder_repetitions", limits.encoderRepetitions),
            ("SELECT COUNT(*) FROM encoder_rep_metrics", limits.encoderRepMetrics),
            ("SELECT COUNT(*) FROM assessment_calibrations", limits.measurements),
            ("SELECT COUNT(*) FROM assessment_spatial_marks", limits.measurements * 2),
            ("SELECT COUNT(*) FROM testing_sessions", limits.testingSessions),
            ("SELECT COUNT(*) FROM testing_participants", limits.testingParticipants),
            ("SELECT COUNT(*) FROM testing_session_measurements", limits.testingSessionMeasurements)
        ]
        var counts: [Int] = []
        for (sql, limit) in queries {
            let stmt = try prepare(sql)
            defer { sqlite3_finalize(stmt) }
            guard try exportStep(stmt) else { throw AppleDataExportError.invalidSnapshot }
            let count = try exportInteger(stmt, 0)
            guard count >= 0, count <= Int64(limit), let exact = Int(exactly: count) else { throw AppleDataExportError.tooLarge }
            counts.append(exact)
        }
        let foreignKeys = try prepare("PRAGMA foreign_key_check")
        defer { sqlite3_finalize(foreignKeys) }
        guard try !exportStep(foreignKeys) else { throw AppleDataExportError.invalidSnapshot }
        return counts
    }

    private func exportStep(_ stmt: OpaquePointer) throws -> Bool {
        try Task.checkCancellation()
        let code = sqlite3_step(stmt)
        try check(code)
        return code == SQLITE_ROW
    }

    private func exportOptionalText(_ stmt: OpaquePointer, _ index: Int32, maximum: Int,
                                    budget: inout Int) throws -> String? {
        if sqlite3_column_type(stmt, index) == SQLITE_NULL { return nil }
        guard sqlite3_column_type(stmt, index) == SQLITE_TEXT else { throw AppleDataExportError.invalidSnapshot }
        let count = Int(sqlite3_column_bytes(stmt, index))
        // Admission bounds total raw UTF-8 too, before allocating models. This
        // and a 64KiB per-field safety cap prevent pathological grapheme strings
        // from exhausting memory despite small String.count values.
        guard count >= 0, count <= 65_536, count <= budget else { throw AppleDataExportError.tooLarge }
        guard let bytes = sqlite3_column_text(stmt, index),
              let value = String(data: Data(bytes: bytes, count: count), encoding: .utf8),
              value.count <= maximum, !value.contains("\0") else { throw AppleDataExportError.invalidSnapshot }
        budget -= count
        return value
    }

    private func exportRequiredText(_ stmt: OpaquePointer, _ index: Int32, maximum: Int,
                                    budget: inout Int) throws -> String {
        guard let value = try exportOptionalText(stmt, index, maximum: maximum, budget: &budget) else {
            throw AppleDataExportError.invalidSnapshot
        }
        return value
    }

    private func exportNumber(_ stmt: OpaquePointer, _ index: Int32) throws -> Double {
        guard sqlite3_column_type(stmt, index) == SQLITE_FLOAT || sqlite3_column_type(stmt, index) == SQLITE_INTEGER else {
            throw AppleDataExportError.invalidSnapshot
        }
        let number = sqlite3_column_double(stmt, index)
        guard number.isFinite else { throw AppleDataExportError.invalidSnapshot }
        return number
    }

    private func exportOptionalNumber(_ stmt: OpaquePointer, _ index: Int32) throws -> Double? {
        if sqlite3_column_type(stmt, index) == SQLITE_NULL { return nil }
        return try exportNumber(stmt, index)
    }

    private func exportInteger(_ stmt: OpaquePointer, _ index: Int32) throws -> Int64 {
        guard sqlite3_column_type(stmt, index) == SQLITE_INTEGER else { throw AppleDataExportError.invalidSnapshot }
        return sqlite3_column_int64(stmt, index)
    }

    private func exportOptionalInteger(_ stmt: OpaquePointer, _ index: Int32) throws -> Int64? {
        if sqlite3_column_type(stmt, index) == SQLITE_NULL { return nil }
        return try exportInteger(stmt, index)
    }

    private func exportMetrics(_ id: String, budget: inout Int) throws -> [SavedMetric] {
        let stmt = try prepare("SELECT metric_key,unit,value,ordinal FROM attempt_metrics WHERE assessment_id=? ORDER BY ordinal")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, id)
        var metrics: [SavedMetric] = []
        var keys = Set<String>(), ordinals = Set<Int>()
        while try exportStep(stmt) {
            let key = try exportRequiredText(stmt, 0, maximum: 120, budget: &budget)
            let unit = try exportRequiredText(stmt, 1, maximum: 80, budget: &budget)
            let value = try exportNumber(stmt, 2)
            guard let ordinal = Int(exactly: try exportInteger(stmt, 3)),
                  keys.insert(key).inserted, ordinals.insert(ordinal).inserted else { throw AppleDataExportError.invalidSnapshot }
            do { metrics.append(try SavedMetric(key: key, unit: unit, value: value, ordinal: ordinal)) }
            catch { throw AppleDataExportError.invalidSnapshot }
        }
        return metrics
    }

    private func exportAnalysis(_ id: String, budget: inout Int) throws -> AppleExportAnalysis? {
        let stmt = try prepare("SELECT source_kind,source_frame_count,source_origin_us,temporal_state,analysis_version FROM assessment_analysis WHERE assessment_id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, id)
        let present = try exportStep(stmt)
        var source: JumpVideoSource?, state: JumpTemporalState?
        var frameCount = 0, origin: Int64 = 0, version: Int64 = 0
        if present {
            let sourceRaw = try exportRequiredText(stmt, 0, maximum: 120, budget: &budget)
            let stateRaw = try exportRequiredText(stmt, 3, maximum: 120, budget: &budget)
            source = JumpVideoSource(rawValue: sourceRaw)
            state = JumpTemporalState(rawValue: stateRaw)
            guard source != nil, state != nil, let exactFrames = Int(exactly: try exportInteger(stmt, 1)) else {
                throw AppleDataExportError.invalidSnapshot
            }
            frameCount = exactFrames
            origin = try exportInteger(stmt, 2)
            version = try exportInteger(stmt, 4)
            guard version == 1, try !exportStep(stmt) else { throw AppleDataExportError.invalidSnapshot }
        }
        let eventStmt = try prepare("SELECT event_key,ordinal,frame_index,pts_us,previous_pts_us,next_pts_us FROM assessment_events WHERE assessment_id=? ORDER BY ordinal")
        defer { sqlite3_finalize(eventStmt) }
        text(eventStmt, 1, id)
        var events: [AppleExportEvent] = []
        while try exportStep(eventStmt) {
            let kindRaw = try exportRequiredText(eventStmt, 0, maximum: 120, budget: &budget)
            guard let kind = JumpEventKind(rawValue: kindRaw),
                  let ordinal = Int(exactly: try exportInteger(eventStmt, 1)), ordinal == events.count,
                  let frame = Int(exactly: try exportInteger(eventStmt, 2)) else { throw AppleDataExportError.invalidSnapshot }
            events.append(AppleExportEvent(kind: kind, ordinal: ordinal, frameIndex: frame,
                ptsUs: try exportInteger(eventStmt, 3), previousPtsUs: try exportOptionalInteger(eventStmt, 4),
                nextPtsUs: try exportOptionalInteger(eventStmt, 5)))
        }
        if !present {
            guard events.isEmpty else { throw AppleDataExportError.invalidSnapshot }
            return nil
        }
        guard let source, let state else { throw AppleDataExportError.invalidSnapshot }
        return AppleExportAnalysis(source: source, sourceFrameCount: frameCount, sourceOriginUs: origin,
            temporalState: state, analysisVersion: Int(version), events: events)
    }

    /// Returns UUID sets for every stored measurement and encoder session so
    /// callers can reclaim orphaned archived source video folders after a
    /// full restore/replace. Fails closed on SQLite errors.
    public func allReferencedVideoEntityIDs() throws -> (measurements: Set<UUID>, encoderSessions: Set<UUID>) {
        func fetchIDs(_ sql: String) throws -> Set<UUID> {
            let stmt = try prepare(sql)
            defer { sqlite3_finalize(stmt) }
            var ids = Set<UUID>()
            while true {
                let code = sqlite3_step(stmt)
                if code == SQLITE_DONE { break }
                guard code == SQLITE_ROW else {
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                }
                if let raw = string(stmt, 0), let id = UUID(uuidString: raw) {
                    ids.insert(id)
                }
            }
            return ids
        }
        return (
            measurements: try fetchIDs("SELECT id FROM assessments"),
            encoderSessions: try fetchIDs("SELECT id FROM encoder_sessions")
        )
    }

}
