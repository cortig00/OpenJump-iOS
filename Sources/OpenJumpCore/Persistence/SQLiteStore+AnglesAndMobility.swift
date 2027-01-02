import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif

extension SQLiteStore {
    // MARK: - Mobility evaluations (Slice 4B)

    func mobilityRow(_ stmt: OpaquePointer) throws -> SavedMobilityEvaluation {
        guard let id = string(stmt, 0).flatMap(UUID.init(uuidString:)),
              let ownerID = string(stmt, 1).flatMap(UUID.init(uuidString:)),
              let readingsJSON = string(stmt, 4) else {
            throw StoreError.sqlite("invalid stored mobility evaluation identity")
        }
        let readings: [MobilityReading]
        do {
            readings = try JSONDecoder().decode([MobilityReading].self, from: Data(readingsJSON.utf8))
        } catch {
            throw StoreError.sqlite("invalid stored mobility readings")
        }
        let evaluation = SavedMobilityEvaluation(
            id: id,
            ownerID: ownerID,
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2)),
            readings: readings,
            notes: string(stmt, 5) ?? "",
            protocolVersion: Int(sqlite3_column_int(stmt, 3))
        )
        return try evaluation.validate()
    }

    public func saveMobilityEvaluation(_ evaluation: SavedMobilityEvaluation) throws -> SavedMobilityEvaluation {
        let validated = try evaluation.validate()
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let priorResult: SavedMobilityEvaluation? = try {
                let prior = try prepare("SELECT id,owner_id,created_at,protocol_version,readings_json,notes FROM mobility_evaluations WHERE id=?")
                defer { sqlite3_finalize(prior) }
                text(prior, 1, validated.id.uuidString)
                let step = sqlite3_step(prior)
                if step == SQLITE_ROW {
                    let stored = try mobilityRow(prior)
                    guard stored == validated else {
                        throw StoreError.invalidMeasurement
                    }
                    return stored
                }
                guard step == SQLITE_DONE else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
                return nil
            }()
            if let priorResult {
                try Self.execute(connection, "COMMIT")
                return priorResult
            }
            try requireActiveOwner(validated.ownerID)
            let readingsJSON = String(decoding: try JSONEncoder().encode(validated.readings), as: UTF8.self)
            let stmt = try prepare("INSERT INTO mobility_evaluations(id,owner_id,created_at,protocol_version,notes,readings_json) VALUES(?,?,?,?,?,?)")
            defer { sqlite3_finalize(stmt) }
            text(stmt, 1, validated.id.uuidString); text(stmt, 2, validated.ownerID.uuidString)
            sqlite3_bind_double(stmt, 3, validated.createdAt.timeIntervalSince1970)
            sqlite3_bind_int(stmt, 4, Int32(validated.protocolVersion))
            text(stmt, 5, validated.notes); text(stmt, 6, readingsJSON)
            try check(sqlite3_step(stmt))
            try Self.execute(connection, "COMMIT")
            return validated
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }

    public func mobilityEvaluations(
        ownerID: UUID? = nil,
        groupID: UUID? = nil,
        limit: Int = 200,
        from: Date? = nil,
        before: Date? = nil,
        beforeCursor: (date: Date, id: UUID)? = nil
    ) throws -> [SavedMobilityEvaluation] {
        guard (1...5_000).contains(limit) else { throw StoreError.invalidMeasurement }
        var sql = "SELECT id,owner_id,created_at,protocol_version,readings_json,notes FROM mobility_evaluations WHERE 1=1"
        var args: [String?] = []
        if let ownerID { sql += " AND owner_id=?"; args.append(ownerID.uuidString) }
        if let groupID {
            sql += " AND EXISTS (SELECT 1 FROM athlete_group_members m WHERE m.group_id = ? AND m.athlete_id = mobility_evaluations.owner_id)"
            args.append(groupID.uuidString)
        }
        if from != nil { sql += " AND created_at >= ?" }
        if before != nil { sql += " AND created_at < ?" }
        if beforeCursor != nil { sql += " AND (created_at < ? OR (created_at = ? AND id > ?))" }
        sql += " ORDER BY created_at DESC,id ASC LIMIT ?"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        var ix: Int32 = 1
        for arg in args { text(stmt, ix, arg); ix += 1 }
        if let from { sqlite3_bind_double(stmt, ix, from.timeIntervalSince1970); ix += 1 }
        if let before { sqlite3_bind_double(stmt, ix, before.timeIntervalSince1970); ix += 1 }
        if let beforeCursor {
            sqlite3_bind_double(stmt, ix, beforeCursor.date.timeIntervalSince1970)
            sqlite3_bind_double(stmt, ix + 1, beforeCursor.date.timeIntervalSince1970)
            text(stmt, ix + 2, beforeCursor.id.uuidString)
            ix += 3
        }
        sqlite3_bind_int(stmt, ix, Int32(limit))
        var result: [SavedMobilityEvaluation] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            result.append(try mobilityRow(stmt))
        }
        return result
    }

    public func mobilityEvaluation(id: UUID) throws -> SavedMobilityEvaluation {
        let stmt = try prepare("SELECT id,owner_id,created_at,protocol_version,readings_json,notes FROM mobility_evaluations WHERE id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, id.uuidString)
        let step = sqlite3_step(stmt)
        guard step == SQLITE_ROW else {
            if step != SQLITE_DONE { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            throw StoreError.notFound
        }
        return try mobilityRow(stmt)
    }

    public func deleteMobilityEvaluation(id: UUID) throws {
        let stmt = try prepare("DELETE FROM mobility_evaluations WHERE id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, id.uuidString)
        try check(sqlite3_step(stmt))
        guard sqlite3_changes(connection) == 1 else { throw StoreError.notFound }
    }

    // MARK: - Angle analyses (Slice 4B)

    private func angleAnalysisRow(_ stmt: OpaquePointer, frames: [SavedAngleFrame]) throws -> SavedAngleAnalysis {
        guard let id = string(stmt, 0).flatMap(UUID.init(uuidString:)),
              let sessionKey = string(stmt, 2) else {
            throw StoreError.sqlite("invalid stored angle analysis identity")
        }
        let readingPreset: AngleClinicalPreset?
        if let raw = string(stmt, 7) {
            guard let parsed = AngleClinicalPreset(rawValue: raw) else {
                throw StoreError.sqlite("invalid stored angle reading preset")
            }
            readingPreset = parsed
        } else {
            readingPreset = nil
        }
        let readingFormula: AngleReadingFormula?
        if let raw = string(stmt, 8) {
            guard let parsed = AngleReadingFormula(rawValue: raw) else {
                throw StoreError.sqlite("invalid stored angle reading formula")
            }
            readingFormula = parsed
        } else {
            readingFormula = nil
        }
        let side: AngleBodySide?
        if let rawSide = string(stmt, 10) {
            guard let parsed = AngleBodySide(rawValue: rawSide) else {
                throw StoreError.sqlite("invalid stored angle side")
            }
            side = parsed
        } else {
            side = nil
        }
        do {
            return try SavedAngleAnalysis(
                id: id,
                analysisFormat: string(stmt, 1) ?? "",
                sessionKey: sessionKey,
                ownerID: sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : string(stmt, 3).flatMap(UUID.init(uuidString:)),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
                revision: Int(sqlite3_column_int(stmt, 6)),
                frames: frames,
                readingPreset: readingPreset,
                readingFormula: readingFormula,
                placementTemplateKey: string(stmt, 9),
                side: side,
                originSessionKey: string(stmt, 11)
            )
        } catch {
            throw StoreError.sqlite("invalid stored angle analysis")
        }
    }

    private func fetchAngleFrames(analysisID: UUID) throws -> [SavedAngleFrame] {
        let stmt = try prepare("""
            SELECT id,ordinal,assigned_frame_index,reported_frame_index,assigned_pts_us,reported_pts_us, \
            encoded_width,encoded_height,presentation_width,presentation_height,rotation_degrees,geometry_version, \
            image_key,image_width,image_height,image_byte_count,image_sha256,image_mime_type \
            FROM angle_analysis_frames WHERE analysis_id=? ORDER BY ordinal
            """)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, analysisID.uuidString)
        var frames: [SavedAngleFrame] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            guard let frameID = string(stmt, 0).flatMap(UUID.init(uuidString:)),
                  let imageKey = string(stmt, 12), let sha = string(stmt, 16), let mime = string(stmt, 17) else {
                throw StoreError.sqlite("invalid stored angle frame")
            }
            let marks = try fetchAngleMarks(frameID: frameID)
            do {
                frames.append(try SavedAngleFrame(
                    id: frameID,
                    ordinal: Int(sqlite3_column_int(stmt, 1)),
                    assignedFrameIndex: Int(sqlite3_column_int(stmt, 2)),
                    reportedFrameIndex: sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 3)),
                    assignedPtsUs: sqlite3_column_int64(stmt, 4),
                    reportedPtsUs: sqlite3_column_type(stmt, 5) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 5),
                    encodedWidth: Int(sqlite3_column_int(stmt, 6)),
                    encodedHeight: Int(sqlite3_column_int(stmt, 7)),
                    presentationWidth: Int(sqlite3_column_int(stmt, 8)),
                    presentationHeight: Int(sqlite3_column_int(stmt, 9)),
                    rotationDegrees: Int(sqlite3_column_int(stmt, 10)),
                    geometryVersion: Int(sqlite3_column_int(stmt, 11)),
                    imageKey: imageKey,
                    imageWidth: Int(sqlite3_column_int(stmt, 13)),
                    imageHeight: Int(sqlite3_column_int(stmt, 14)),
                    imageByteCount: sqlite3_column_int64(stmt, 15),
                    imageSha256: sha,
                    imageMimeType: mime,
                    marks: marks
                ))
            } catch {
                throw StoreError.sqlite("invalid stored angle frame")
            }
        }
        return frames
    }

    private func fetchAngleMarks(frameID: UUID) throws -> [SavedAngleMark] {
        let stmt = try prepare("""
            SELECT id,ordinal,name,color_argb,visible,point_a_x,point_a_y,point_b_x,point_b_y,point_c_x,point_c_y \
            FROM angle_analysis_marks WHERE frame_id=? ORDER BY ordinal
            """)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, frameID.uuidString)
        var marks: [SavedAngleMark] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            guard let id = string(stmt, 0).flatMap(UUID.init(uuidString:)), let name = string(stmt, 2) else {
                throw StoreError.sqlite("invalid stored angle mark")
            }
            do {
                marks.append(try SavedAngleMark(
                    id: id,
                    ordinal: Int(sqlite3_column_int(stmt, 1)),
                    name: name,
                    colorArgb: sqlite3_column_int(stmt, 3),
                    visible: sqlite3_column_int(stmt, 4) != 0,
                    pointAX: sqlite3_column_double(stmt, 5),
                    pointAY: sqlite3_column_double(stmt, 6),
                    pointBX: sqlite3_column_double(stmt, 7),
                    pointBY: sqlite3_column_double(stmt, 8),
                    pointCX: sqlite3_column_double(stmt, 9),
                    pointCY: sqlite3_column_double(stmt, 10)
                ))
            } catch {
                throw StoreError.sqlite("invalid stored angle mark")
            }
        }
        return marks
    }

    public func saveAngleAnalysis(_ analysis: SavedAngleAnalysis) throws -> SavedAngleAnalysis {
        // Re-run the model initializer so Codable-bypassed values fail closed.
        let validated = try SavedAngleAnalysis(
            id: analysis.id, analysisFormat: analysis.analysisFormat,
            sessionKey: analysis.sessionKey, ownerID: analysis.ownerID,
            createdAt: analysis.createdAt, updatedAt: analysis.updatedAt,
            revision: analysis.revision, frames: analysis.frames,
            readingPreset: analysis.readingPreset,
            readingFormula: analysis.readingFormula,
            placementTemplateKey: analysis.placementTemplateKey,
            side: analysis.side,
            originSessionKey: analysis.originSessionKey
        )
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let existingID: UUID? = try {
                let prior = try prepare("SELECT id,owner_id FROM angle_analyses WHERE session_key=?")
                defer { sqlite3_finalize(prior) }
                text(prior, 1, validated.sessionKey)
                let step = sqlite3_step(prior)
                if step == SQLITE_ROW {
                    let rowID = string(prior, 0).flatMap(UUID.init(uuidString:))
                    let existingOwner = string(prior, 1)
                    guard existingOwner == validated.ownerID?.uuidString else {
                        throw StoreError.ownerConflict
                    }
                    guard let rowID else {
                        throw StoreError.sqlite("invalid stored angle analysis identity")
                    }
                    return rowID
                }
                guard step == SQLITE_DONE else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
                return nil
            }()
            if let existingID {
                let stored = try angleAnalysis(id: existingID)
                guard stored == validated else { throw StoreError.invalidMeasurement }
                try Self.execute(connection, "COMMIT")
                return stored
            }
            if let owner = validated.ownerID { try requireActiveOwner(owner) }
            try insertAngleAnalysisRows(validated)
            try Self.execute(connection, "COMMIT")
            return validated
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }

    func insertAngleAnalysisRows(_ analysis: SavedAngleAnalysis) throws {
        let root = try prepare("INSERT INTO angle_analyses(id,analysis_format,session_key,owner_id,created_at,updated_at,revision,reading_preset,reading_formula,placement_template_key,side,origin_session_key) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)")
        defer { sqlite3_finalize(root) }
        text(root, 1, analysis.id.uuidString); text(root, 2, analysis.analysisFormat)
        text(root, 3, analysis.sessionKey); text(root, 4, analysis.ownerID?.uuidString)
        sqlite3_bind_double(root, 5, analysis.createdAt.timeIntervalSince1970)
        sqlite3_bind_double(root, 6, analysis.updatedAt.timeIntervalSince1970)
        sqlite3_bind_int(root, 7, Int32(analysis.revision))
        text(root, 8, analysis.readingPreset?.rawValue)
        text(root, 9, analysis.readingFormula?.rawValue)
        text(root, 10, analysis.placementTemplateKey)
        text(root, 11, analysis.side?.rawValue)
        text(root, 12, analysis.originSessionKey)
        try check(sqlite3_step(root))

        let frameStmt = try prepare("""
            INSERT INTO angle_analysis_frames(id,analysis_id,ordinal,assigned_frame_index,reported_frame_index,assigned_pts_us,reported_pts_us, \
            encoded_width,encoded_height,presentation_width,presentation_height,rotation_degrees,geometry_version, \
            image_key,image_width,image_height,image_byte_count,image_sha256,image_mime_type) \
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """)
        defer { sqlite3_finalize(frameStmt) }
        let markStmt = try prepare("""
            INSERT INTO angle_analysis_marks(id,frame_id,ordinal,name,color_argb,visible, \
            point_a_x,point_a_y,point_b_x,point_b_y,point_c_x,point_c_y) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
            """)
        defer { sqlite3_finalize(markStmt) }
        for frame in analysis.frames {
            sqlite3_reset(frameStmt); sqlite3_clear_bindings(frameStmt)
            text(frameStmt, 1, frame.id.uuidString); text(frameStmt, 2, analysis.id.uuidString)
            sqlite3_bind_int(frameStmt, 3, Int32(frame.ordinal))
            sqlite3_bind_int(frameStmt, 4, Int32(frame.assignedFrameIndex))
            if let reported = frame.reportedFrameIndex { sqlite3_bind_int(frameStmt, 5, Int32(reported)) } else { sqlite3_bind_null(frameStmt, 5) }
            sqlite3_bind_int64(frameStmt, 6, frame.assignedPtsUs)
            if let reported = frame.reportedPtsUs { sqlite3_bind_int64(frameStmt, 7, reported) } else { sqlite3_bind_null(frameStmt, 7) }
            sqlite3_bind_int(frameStmt, 8, Int32(frame.encodedWidth))
            sqlite3_bind_int(frameStmt, 9, Int32(frame.encodedHeight))
            sqlite3_bind_int(frameStmt, 10, Int32(frame.presentationWidth))
            sqlite3_bind_int(frameStmt, 11, Int32(frame.presentationHeight))
            sqlite3_bind_int(frameStmt, 12, Int32(frame.rotationDegrees))
            sqlite3_bind_int(frameStmt, 13, Int32(frame.geometryVersion))
            text(frameStmt, 14, frame.imageKey)
            sqlite3_bind_int(frameStmt, 15, Int32(frame.imageWidth))
            sqlite3_bind_int(frameStmt, 16, Int32(frame.imageHeight))
            sqlite3_bind_int64(frameStmt, 17, frame.imageByteCount)
            text(frameStmt, 18, frame.imageSha256); text(frameStmt, 19, frame.imageMimeType)
            try check(sqlite3_step(frameStmt))
            for mark in frame.marks {
                sqlite3_reset(markStmt); sqlite3_clear_bindings(markStmt)
                text(markStmt, 1, mark.id.uuidString); text(markStmt, 2, frame.id.uuidString)
                sqlite3_bind_int(markStmt, 3, Int32(mark.ordinal))
                text(markStmt, 4, mark.name)
                sqlite3_bind_int(markStmt, 5, mark.colorArgb)
                sqlite3_bind_int(markStmt, 6, mark.visible ? 1 : 0)
                sqlite3_bind_double(markStmt, 7, mark.pointAX)
                sqlite3_bind_double(markStmt, 8, mark.pointAY)
                sqlite3_bind_double(markStmt, 9, mark.pointBX)
                sqlite3_bind_double(markStmt, 10, mark.pointBY)
                sqlite3_bind_double(markStmt, 11, mark.pointCX)
                sqlite3_bind_double(markStmt, 12, mark.pointCY)
                try check(sqlite3_step(markStmt))
            }
        }
    }

    public func angleAnalyses(
        ownerID: UUID? = nil,
        limit: Int = 100,
        from: Date? = nil,
        before: Date? = nil,
        groupID: UUID? = nil,
        beforeCursor: (date: Date, id: UUID)? = nil
    ) throws -> [SavedAngleAnalysis] {
        guard (1...2_000).contains(limit) else { throw StoreError.invalidMeasurement }
        var sql = """
            SELECT id,analysis_format,session_key,owner_id,created_at,updated_at,revision,reading_preset,reading_formula,placement_template_key,side,origin_session_key
            FROM angle_analyses WHERE 1=1
            """
        var args: [String?] = []
        if let ownerID { sql += " AND owner_id=?"; args.append(ownerID.uuidString) }
        if let groupID {
            sql += " AND EXISTS (SELECT 1 FROM athlete_group_members m WHERE m.group_id=? AND m.athlete_id=angle_analyses.owner_id)"
            args.append(groupID.uuidString)
        }
        if from != nil { sql += " AND created_at >= ?" }
        if before != nil { sql += " AND created_at < ?" }
        if beforeCursor != nil { sql += " AND (created_at < ? OR (created_at = ? AND id < ?))" }
        sql += " ORDER BY created_at DESC,id DESC LIMIT ?"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        var ix: Int32 = 1
        for arg in args { text(stmt, ix, arg); ix += 1 }
        if let from { sqlite3_bind_double(stmt, ix, from.timeIntervalSince1970); ix += 1 }
        if let before { sqlite3_bind_double(stmt, ix, before.timeIntervalSince1970); ix += 1 }
        if let beforeCursor {
            sqlite3_bind_double(stmt, ix, beforeCursor.date.timeIntervalSince1970)
            sqlite3_bind_double(stmt, ix + 1, beforeCursor.date.timeIntervalSince1970)
            text(stmt, ix + 2, beforeCursor.id.uuidString)
            ix += 3
        }
        sqlite3_bind_int(stmt, ix, Int32(limit))

        struct AngleParentRow {
            let id: UUID
            let analysisFormat: String
            let sessionKey: String
            let ownerID: UUID?
            let createdAt: Date
            let updatedAt: Date
            let revision: Int
            let readingPreset: AngleClinicalPreset?
            let readingFormula: AngleReadingFormula?
            let placementTemplateKey: String?
            let side: AngleBodySide?
            let originSessionKey: String?
        }

        var parents: [AngleParentRow] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW,
                  let id = string(stmt, 0).flatMap(UUID.init(uuidString:)),
                  let sessionKey = string(stmt, 2) else {
                throw StoreError.sqlite("invalid stored angle analysis identity")
            }
            let readingPreset: AngleClinicalPreset?
            if let raw = string(stmt, 7) {
                guard let parsed = AngleClinicalPreset(rawValue: raw) else {
                    throw StoreError.sqlite("invalid stored angle reading preset")
                }
                readingPreset = parsed
            } else {
                readingPreset = nil
            }
            let readingFormula: AngleReadingFormula?
            if let raw = string(stmt, 8) {
                guard let parsed = AngleReadingFormula(rawValue: raw) else {
                    throw StoreError.sqlite("invalid stored angle reading formula")
                }
                readingFormula = parsed
            } else {
                readingFormula = nil
            }
            let side: AngleBodySide?
            if let rawSide = string(stmt, 10) {
                guard let parsed = AngleBodySide(rawValue: rawSide) else {
                    throw StoreError.sqlite("invalid stored angle side")
                }
                side = parsed
            } else {
                side = nil
            }
            parents.append(AngleParentRow(
                id: id,
                analysisFormat: string(stmt, 1) ?? "",
                sessionKey: sessionKey,
                ownerID: sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : string(stmt, 3).flatMap(UUID.init(uuidString:)),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
                revision: Int(sqlite3_column_int(stmt, 6)),
                readingPreset: readingPreset,
                readingFormula: readingFormula,
                placementTemplateKey: string(stmt, 9),
                side: side,
                originSessionKey: string(stmt, 11)
            ))
        }
        guard !parents.isEmpty else { return [] }

        let framesByAnalysis = try fetchAngleFramesBatch(analysisIDs: parents.map(\.id))
        return try parents.map { parent in
            do {
                return try SavedAngleAnalysis(
                    id: parent.id,
                    analysisFormat: parent.analysisFormat,
                    sessionKey: parent.sessionKey,
                    ownerID: parent.ownerID,
                    createdAt: parent.createdAt,
                    updatedAt: parent.updatedAt,
                    revision: parent.revision,
                    frames: framesByAnalysis[parent.id] ?? [],
                    readingPreset: parent.readingPreset,
                    readingFormula: parent.readingFormula,
                    placementTemplateKey: parent.placementTemplateKey,
                    side: parent.side,
                    originSessionKey: parent.originSessionKey
                )
            } catch {
                throw StoreError.sqlite("invalid stored angle analysis")
            }
        }
    }

    private func fetchAngleFramesBatch(analysisIDs: [UUID]) throws -> [UUID: [SavedAngleFrame]] {
        struct RawFrameRow {
            let analysisID: UUID
            let id: UUID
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
        }

        var rawFrames: [RawFrameRow] = []
        var start = 0
        while start < analysisIDs.count {
            let end = min(start + Self.sqlInChunkSize, analysisIDs.count)
            let chunk = analysisIDs[start..<end]
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let stmt = try prepare("""
                SELECT analysis_id,id,ordinal,assigned_frame_index,reported_frame_index,assigned_pts_us,reported_pts_us, \
                encoded_width,encoded_height,presentation_width,presentation_height,rotation_degrees,geometry_version, \
                image_key,image_width,image_height,image_byte_count,image_sha256,image_mime_type \
                FROM angle_analysis_frames WHERE analysis_id IN (\(placeholders)) ORDER BY analysis_id, ordinal
                """)
            defer { sqlite3_finalize(stmt) }
            for (offset, id) in chunk.enumerated() {
                text(stmt, Int32(offset + 1), id.uuidString)
            }
            while true {
                let code = sqlite3_step(stmt)
                if code == SQLITE_DONE { break }
                guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
                guard let analysisID = string(stmt, 0).flatMap(UUID.init(uuidString:)),
                      let frameID = string(stmt, 1).flatMap(UUID.init(uuidString:)),
                      let imageKey = string(stmt, 13), let sha = string(stmt, 17), let mime = string(stmt, 18) else {
                    throw StoreError.sqlite("invalid stored angle frame")
                }
                rawFrames.append(RawFrameRow(
                    analysisID: analysisID,
                    id: frameID,
                    ordinal: Int(sqlite3_column_int(stmt, 2)),
                    assignedFrameIndex: Int(sqlite3_column_int(stmt, 3)),
                    reportedFrameIndex: sqlite3_column_type(stmt, 4) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 4)),
                    assignedPtsUs: sqlite3_column_int64(stmt, 5),
                    reportedPtsUs: sqlite3_column_type(stmt, 6) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 6),
                    encodedWidth: Int(sqlite3_column_int(stmt, 7)),
                    encodedHeight: Int(sqlite3_column_int(stmt, 8)),
                    presentationWidth: Int(sqlite3_column_int(stmt, 9)),
                    presentationHeight: Int(sqlite3_column_int(stmt, 10)),
                    rotationDegrees: Int(sqlite3_column_int(stmt, 11)),
                    geometryVersion: Int(sqlite3_column_int(stmt, 12)),
                    imageKey: imageKey,
                    imageWidth: Int(sqlite3_column_int(stmt, 14)),
                    imageHeight: Int(sqlite3_column_int(stmt, 15)),
                    imageByteCount: sqlite3_column_int64(stmt, 16),
                    imageSha256: sha,
                    imageMimeType: mime
                ))
            }
            start = end
        }
        guard !rawFrames.isEmpty else { return [:] }

        let marksByFrame = try fetchAngleMarksBatch(frameIDs: rawFrames.map(\.id))
        var grouped: [UUID: [SavedAngleFrame]] = [:]
        for raw in rawFrames {
            do {
                let frame = try SavedAngleFrame(
                    id: raw.id,
                    ordinal: raw.ordinal,
                    assignedFrameIndex: raw.assignedFrameIndex,
                    reportedFrameIndex: raw.reportedFrameIndex,
                    assignedPtsUs: raw.assignedPtsUs,
                    reportedPtsUs: raw.reportedPtsUs,
                    encodedWidth: raw.encodedWidth,
                    encodedHeight: raw.encodedHeight,
                    presentationWidth: raw.presentationWidth,
                    presentationHeight: raw.presentationHeight,
                    rotationDegrees: raw.rotationDegrees,
                    geometryVersion: raw.geometryVersion,
                    imageKey: raw.imageKey,
                    imageWidth: raw.imageWidth,
                    imageHeight: raw.imageHeight,
                    imageByteCount: raw.imageByteCount,
                    imageSha256: raw.imageSha256,
                    imageMimeType: raw.imageMimeType,
                    marks: marksByFrame[raw.id] ?? []
                )
                grouped[raw.analysisID, default: []].append(frame)
            } catch {
                throw StoreError.sqlite("invalid stored angle frame")
            }
        }
        return grouped
    }

    private func fetchAngleMarksBatch(frameIDs: [UUID]) throws -> [UUID: [SavedAngleMark]] {
        var grouped: [UUID: [SavedAngleMark]] = [:]
        var start = 0
        while start < frameIDs.count {
            let end = min(start + Self.sqlInChunkSize, frameIDs.count)
            let chunk = frameIDs[start..<end]
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let stmt = try prepare("""
                SELECT frame_id,id,ordinal,name,color_argb,visible,point_a_x,point_a_y,point_b_x,point_b_y,point_c_x,point_c_y \
                FROM angle_analysis_marks WHERE frame_id IN (\(placeholders)) ORDER BY frame_id, ordinal
                """)
            defer { sqlite3_finalize(stmt) }
            for (offset, id) in chunk.enumerated() {
                text(stmt, Int32(offset + 1), id.uuidString)
            }
            while true {
                let code = sqlite3_step(stmt)
                if code == SQLITE_DONE { break }
                guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
                guard let frameID = string(stmt, 0).flatMap(UUID.init(uuidString:)),
                      let id = string(stmt, 1).flatMap(UUID.init(uuidString:)),
                      let name = string(stmt, 3) else {
                    throw StoreError.sqlite("invalid stored angle mark")
                }
                do {
                    grouped[frameID, default: []].append(try SavedAngleMark(
                        id: id,
                        ordinal: Int(sqlite3_column_int(stmt, 2)),
                        name: name,
                        colorArgb: sqlite3_column_int(stmt, 4),
                        visible: sqlite3_column_int(stmt, 5) != 0,
                        pointAX: sqlite3_column_double(stmt, 6),
                        pointAY: sqlite3_column_double(stmt, 7),
                        pointBX: sqlite3_column_double(stmt, 8),
                        pointBY: sqlite3_column_double(stmt, 9),
                        pointCX: sqlite3_column_double(stmt, 10),
                        pointCY: sqlite3_column_double(stmt, 11)
                    ))
                } catch {
                    throw StoreError.sqlite("invalid stored angle mark")
                }
            }
            start = end
        }
        return grouped
    }

    /// All angle-frame image keys referenced by the current database. Used by
    /// callers to reclaim private PNGs after metadata-only or Android backups.
    public func allAngleImageKeys() throws -> [String] {
        let stmt = try prepare("SELECT image_key FROM angle_analysis_frames ORDER BY analysis_id, ordinal")
        defer { sqlite3_finalize(stmt) }
        var keys: [String] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW, let key = string(stmt, 0) else {
                throw StoreError.sqlite("invalid stored angle image key")
            }
            keys.append(key)
        }
        return keys
    }

    public func angleAnalysis(id: UUID) throws -> SavedAngleAnalysis {
        let stmt = try prepare("SELECT id,analysis_format,session_key,owner_id,created_at,updated_at,revision,reading_preset,reading_formula,placement_template_key,side,origin_session_key FROM angle_analyses WHERE id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, id.uuidString)
        let step = sqlite3_step(stmt)
        guard step == SQLITE_ROW else {
            if step != SQLITE_DONE { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            throw StoreError.notFound
        }
        let frames = try fetchAngleFrames(analysisID: id)
        return try angleAnalysisRow(stmt, frames: frames)
    }

    /// Deletes the analysis (frames/marks cascade) and returns its image
    /// keys in frame order so the caller can reclaim the stored PNGs.
    @discardableResult
    public func deleteAngleAnalysis(id: UUID) throws -> [String] {
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let keyStmt = try prepare("SELECT image_key FROM angle_analysis_frames WHERE analysis_id=? ORDER BY ordinal")
            defer { sqlite3_finalize(keyStmt) }
            text(keyStmt, 1, id.uuidString)
            var keys: [String] = []
            while true {
                let code = sqlite3_step(keyStmt)
                if code == SQLITE_DONE { break }
                guard code == SQLITE_ROW, let key = string(keyStmt, 0) else {
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                }
                keys.append(key)
            }
            let stmt = try prepare("DELETE FROM angle_analyses WHERE id=?")
            defer { sqlite3_finalize(stmt) }
            text(stmt, 1, id.uuidString)
            try check(sqlite3_step(stmt))
            guard sqlite3_changes(connection) == 1 else { throw StoreError.notFound }
            try Self.execute(connection, "COMMIT")
            return keys
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }


}
