import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif

extension SQLiteStore {
    // MARK: - Encoder sessions (Slice 9C, schema v8)

    /// Idempotent by `sessionKey`: an existing row with the same owner is
    /// returned unchanged; a different owner throws `ownerConflict`.
    public func saveEncoderSession(_ s: SavedEncoderSession) throws -> SavedEncoderSession {
        try encoderValidateForSave(s)
        guard let ownerID = s.ownerID else { throw EncoderInputError("Encoder session requires an owner") }
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let existing: (id: UUID, owner: UUID?)? = try {
                let existingStmt = try prepare("SELECT id, owner_id FROM encoder_sessions WHERE session_key=?")
                defer { sqlite3_finalize(existingStmt) }
                text(existingStmt, 1, s.sessionKey)
                let step = sqlite3_step(existingStmt)
                if step == SQLITE_ROW {
                    guard let existingIDText = string(existingStmt, 0),
                          let existingID = UUID(uuidString: existingIDText) else {
                        throw StoreError.sqlite("invalid stored encoder session id")
                    }
                    let existingOwner = string(existingStmt, 1).flatMap(UUID.init(uuidString:))
                    return (existingID, existingOwner)
                }
                if step != SQLITE_DONE {
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                }
                return nil
            }()
            if let existing {
                guard existing.owner == ownerID else {
                    try Self.execute(connection, "ROLLBACK")
                    throw StoreError.ownerConflict
                }
                try Self.execute(connection, "COMMIT")
                return try encoderSession(id: existing.id)
            }
            try requireActiveOwner(ownerID)
            try insertEncoderSessionRows(s, ownerID: ownerID)
            try Self.execute(connection, "COMMIT")
            return s
        } catch {
            try? Self.execute(connection, "ROLLBACK")
            throw error
        }
    }

    /// Inserts one validated encoder graph inside the caller's transaction.
    func insertEncoderSessionRows(_ s: SavedEncoderSession, ownerID: UUID) throws {
        let configJSON = String(decoding: try JSONEncoder().encode(s.config), as: UTF8.self)
        let stmt = try prepare("""
            INSERT INTO encoder_sessions(id,session_key,owner_id,exercise,load_kg,recorded_at,
              source_kind,observed_fps,nominal_fps,capture_fps,timing_mode,slow_motion_factor,
              calibration_frame_index,calibration_point_a_x,calibration_point_a_y,
              calibration_point_b_x,calibration_point_b_y,reference_length_m,meters_per_pixel,
              analysis_version,total_repetitions,valid_repetitions,best_mcv,set_velocity_loss,notes,config_json)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """)
        defer { sqlite3_finalize(stmt) }
        var i: Int32 = 1
        func bindText(_ v: String) { text(stmt, i, v); i += 1 }
        func bindOptText(_ v: String?) {
            if let v { text(stmt, i, v) } else { sqlite3_bind_null(stmt, i) }; i += 1
        }
        func bindDouble(_ v: Double) { sqlite3_bind_double(stmt, i, v); i += 1 }
        func bindOptDouble(_ v: Double?) {
            if let v { sqlite3_bind_double(stmt, i, v) } else { sqlite3_bind_null(stmt, i) }; i += 1
        }
        func bindOptInt(_ v: Int?) {
            if let v { sqlite3_bind_int(stmt, i, Int32(v)) } else { sqlite3_bind_null(stmt, i) }; i += 1
        }
        bindText(s.id.uuidString); bindText(s.sessionKey); bindText(ownerID.uuidString)
        bindText(s.exercise.rawValue); bindDouble(s.loadKg); bindDouble(s.recordedAt.timeIntervalSince1970)
        bindOptText(s.sourceKind); bindOptDouble(s.observedFps); bindOptDouble(s.nominalFps); bindOptDouble(s.captureFps)
        bindText(s.timingMode.rawValue); bindDouble(s.slowMotionFactor)
        bindOptInt(s.calibrationFrameIndex)
        bindOptDouble(s.calibrationPointA?.x); bindOptDouble(s.calibrationPointA?.y)
        bindOptDouble(s.calibrationPointB?.x); bindOptDouble(s.calibrationPointB?.y)
        bindOptDouble(s.referenceLengthM); bindOptDouble(s.metersPerPixel)
        sqlite3_bind_int(stmt, i, Int32(s.analysisVersion)); i += 1
        sqlite3_bind_int(stmt, i, Int32(s.totalRepetitions)); i += 1
        sqlite3_bind_int(stmt, i, Int32(s.validRepetitions)); i += 1
        bindOptDouble(s.bestMcv); bindOptDouble(s.setVelocityLoss); bindOptText(s.notes); bindText(configJSON)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
        for rep in s.repetitions.sorted(by: { $0.ordinal < $1.ordinal }) {
            let rStmt = try prepare("""
                INSERT INTO encoder_repetitions(id,session_id,ordinal,start_sample,end_sample,
                  eccentric_start_sample,eccentric_end_sample,concentric_start_sample,concentric_end_sample,
                  quality,reasons) VALUES(?,?,?,?,?,?,?,?,?,?,?)
                """)
            defer { sqlite3_finalize(rStmt) }
            text(rStmt, 1, rep.id.uuidString); text(rStmt, 2, s.id.uuidString)
            sqlite3_bind_int(rStmt, 3, Int32(rep.ordinal))
            sqlite3_bind_int(rStmt, 4, Int32(rep.startSample)); sqlite3_bind_int(rStmt, 5, Int32(rep.endSample))
            sqlite3_bind_int(rStmt, 6, Int32(rep.eccentricPhase.startSample)); sqlite3_bind_int(rStmt, 7, Int32(rep.eccentricPhase.endSample))
            sqlite3_bind_int(rStmt, 8, Int32(rep.concentricPhase.startSample)); sqlite3_bind_int(rStmt, 9, Int32(rep.concentricPhase.endSample))
            text(rStmt, 10, rep.quality.rawValue)
            text(rStmt, 11, rep.reasons.map(\.rawValue).sorted().joined(separator: ","))
            guard sqlite3_step(rStmt) == SQLITE_DONE else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            for metric in rep.metrics {
                let mStmt = try prepare("""
                    INSERT INTO encoder_rep_metrics(repetition_id,metric_key,value,unit,validity,reason)
                    VALUES(?,?,?,?,?,?)
                    """)
                defer { sqlite3_finalize(mStmt) }
                text(mStmt, 1, rep.id.uuidString); text(mStmt, 2, metric.key.rawValue)
                if let v = metric.value { sqlite3_bind_double(mStmt, 3, v) } else { sqlite3_bind_null(mStmt, 3) }
                text(mStmt, 4, metric.unit.rawValue); text(mStmt, 5, metric.validity.rawValue)
                if let r = metric.reason { text(mStmt, 6, r.rawValue) } else { sqlite3_bind_null(mStmt, 6) }
                guard sqlite3_step(mStmt) == SQLITE_DONE else {
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                }
            }
        }
        let traceData = try s.traceJSONData()
        let tStmt = try prepare("INSERT INTO encoder_session_traces(session_id,trace_json) VALUES(?,?)")
        defer { sqlite3_finalize(tStmt) }
        text(tStmt, 1, s.id.uuidString)
        let transientDestructor = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = traceData.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            sqlite3_bind_blob(tStmt, 2, buffer.baseAddress, Int32(buffer.count), transientDestructor)
        }
        guard sqlite3_step(tStmt) == SQLITE_DONE else {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
    }

    public func encoderSessions(
        ownerID: UUID? = nil,
        exercise: EncoderExercise? = nil,
        limit: Int = 100,
        groupID: UUID? = nil,
        from: Date? = nil,
        before: Date? = nil,
        includeTraces: Bool = true,
        beforeCursor: (date: Date, id: UUID)? = nil
    ) throws -> [SavedEncoderSession] {
        // Dynamic WHERE lets SQLite pick the narrowest covering index instead
        // of defeating the planner with `(? IS NULL OR col = ?)`.
        var sql = """
            SELECT id,session_key,owner_id,exercise,load_kg,recorded_at,source_kind,
              observed_fps,nominal_fps,capture_fps,timing_mode,slow_motion_factor,
              calibration_frame_index,calibration_point_a_x,calibration_point_a_y,
              calibration_point_b_x,calibration_point_b_y,reference_length_m,meters_per_pixel,
              analysis_version,best_mcv,set_velocity_loss,notes,config_json
            FROM encoder_sessions WHERE 1=1
            """
        enum Bind {
            case text(String)
            case double(Double)
        }
        var binds: [Bind] = []
        if let ownerID {
            sql += " AND owner_id=?"
            binds.append(.text(ownerID.uuidString))
        }
        if let exercise {
            sql += " AND exercise=?"
            binds.append(.text(exercise.rawValue))
        }
        if let groupID {
            sql += " AND EXISTS (SELECT 1 FROM athlete_group_members m WHERE m.group_id=? AND m.athlete_id=encoder_sessions.owner_id)"
            binds.append(.text(groupID.uuidString))
        }
        if let from {
            sql += " AND recorded_at >= ?"
            binds.append(.double(from.timeIntervalSince1970))
        }
        if let before {
            sql += " AND recorded_at < ?"
            binds.append(.double(before.timeIntervalSince1970))
        }
        if let beforeCursor {
            sql += " AND (recorded_at < ? OR (recorded_at = ? AND id < ?))"
            binds.append(.double(beforeCursor.date.timeIntervalSince1970))
            binds.append(.double(beforeCursor.date.timeIntervalSince1970))
            binds.append(.text(beforeCursor.id.uuidString))
        }
        sql += " ORDER BY recorded_at DESC, id DESC LIMIT ?"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        for (offset, bind) in binds.enumerated() {
            let ix = Int32(offset + 1)
            switch bind {
            case .text(let value): text(stmt, ix, value)
            case .double(let value): sqlite3_bind_double(stmt, ix, value)
            }
        }
        sqlite3_bind_int(stmt, Int32(binds.count + 1), Int32(max(0, limit)))

        struct ParentRow {
            let id: UUID
            let sessionKey: String
            let ownerID: UUID?
            let exercise: EncoderExercise
            let loadKg: Double
            let recordedAt: Date
            let sourceKind: String?
            let observedFps: Double?
            let nominalFps: Double?
            let captureFps: Double?
            let timingMode: VideoTimingMode
            let slowMotionFactor: Double
            let calibrationFrameIndex: Int?
            let calibrationPointA: TrackingPoint?
            let calibrationPointB: TrackingPoint?
            let referenceLengthM: Double?
            let metersPerPixel: Double?
            let analysisVersion: Int
            let bestMcv: Double?
            let setVelocityLoss: Double?
            let notes: String?
            let config: EncoderAnalysisConfig
        }

        var parents: [ParentRow] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            func colText(_ i: Int32) -> String { string(stmt, i) ?? "" }
            func colOptText(_ i: Int32) -> String? { string(stmt, i) }
            func colDouble(_ i: Int32) -> Double { sqlite3_column_double(stmt, i) }
            func colOptDouble(_ i: Int32) -> Double? {
                sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, i)
            }
            guard let idText = string(stmt, 0), let id = UUID(uuidString: idText) else {
                throw StoreError.sqlite("invalid stored encoder session id")
            }
            guard let configText = colOptText(23),
                  let config = try? JSONDecoder().decode(EncoderAnalysisConfig.self, from: Data(configText.utf8)) else {
                throw StoreError.sqlite("invalid stored encoder config")
            }
            let ownerID = try storedOwner(colOptText(2))
            guard let exercise = EncoderExercise(rawValue: colText(3)),
                  let timingMode = VideoTimingMode(rawValue: colText(10)) else {
                throw StoreError.sqlite("invalid stored encoder session enum")
            }
            let pointA: TrackingPoint? = (colOptDouble(13) != nil && colOptDouble(14) != nil)
                ? TrackingPoint(x: colDouble(13), y: colDouble(14)) : nil
            let pointB: TrackingPoint? = (colOptDouble(15) != nil && colOptDouble(16) != nil)
                ? TrackingPoint(x: colDouble(15), y: colDouble(16)) : nil
            parents.append(ParentRow(
                id: id,
                sessionKey: colText(1),
                ownerID: ownerID,
                exercise: exercise,
                loadKg: colDouble(4),
                recordedAt: Date(timeIntervalSince1970: colDouble(5)),
                sourceKind: colOptText(6),
                observedFps: colOptDouble(7),
                nominalFps: colOptDouble(8),
                captureFps: colOptDouble(9),
                timingMode: timingMode,
                slowMotionFactor: colDouble(11),
                calibrationFrameIndex: sqlite3_column_type(stmt, 12) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 12)),
                calibrationPointA: pointA,
                calibrationPointB: pointB,
                referenceLengthM: colOptDouble(17),
                metersPerPixel: colOptDouble(18),
                analysisVersion: Int(sqlite3_column_int(stmt, 19)),
                bestMcv: colOptDouble(20),
                setVelocityLoss: colOptDouble(21),
                notes: colOptText(22),
                config: config
            ))
        }
        guard !parents.isEmpty else { return [] }

        let sessionIDs = parents.map(\.id)
        let repRowsBySession = try fetchEncoderRepetitionsBatch(sessionIDs: sessionIDs)
        let allRepIDs = repRowsBySession.values.flatMap { $0.map(\.id) }
        let metricsByRep = allRepIDs.isEmpty ? [:] : try fetchEncoderRepMetricsBatch(repetitionIDs: allRepIDs)
        let tracesBySession = includeTraces ? try fetchEncoderTracesBatch(sessionIDs: sessionIDs) : [:]

        return parents.map { parent in
            let reps = (repRowsBySession[parent.id] ?? []).map { row in
                SavedEncoderRepetition(
                    id: row.id, ordinal: row.ordinal, startSample: row.startSample, endSample: row.endSample,
                    eccentricPhase: MovementPhase(direction: .down, startSample: row.eccStart, endSample: row.eccEnd),
                    concentricPhase: MovementPhase(direction: .up, startSample: row.concStart, endSample: row.concEnd),
                    quality: row.quality, reasons: row.reasons,
                    metrics: metricsByRep[row.id] ?? []
                )
            }
            return SavedEncoderSession(
                id: parent.id, sessionKey: parent.sessionKey, ownerID: parent.ownerID,
                exercise: parent.exercise, loadKg: parent.loadKg, recordedAt: parent.recordedAt,
                sourceKind: parent.sourceKind, observedFps: parent.observedFps,
                nominalFps: parent.nominalFps, captureFps: parent.captureFps,
                timingMode: parent.timingMode, slowMotionFactor: parent.slowMotionFactor,
                calibrationFrameIndex: parent.calibrationFrameIndex,
                calibrationPointA: parent.calibrationPointA, calibrationPointB: parent.calibrationPointB,
                referenceLengthM: parent.referenceLengthM, metersPerPixel: parent.metersPerPixel,
                analysisVersion: parent.analysisVersion,
                repetitions: reps, bestMcv: parent.bestMcv, setVelocityLoss: parent.setVelocityLoss,
                notes: parent.notes, config: parent.config, trace: tracesBySession[parent.id] ?? []
            )
        }
    }

    private struct EncoderRepRow {
        let id: UUID
        let sessionID: UUID
        let ordinal: Int
        let startSample: Int
        let endSample: Int
        let eccStart: Int
        let eccEnd: Int
        let concStart: Int
        let concEnd: Int
        let quality: RepetitionQuality
        let reasons: Set<QualityReason>
    }

    private func fetchEncoderRepetitionsBatch(sessionIDs: [UUID]) throws -> [UUID: [EncoderRepRow]] {
        var grouped: [UUID: [EncoderRepRow]] = [:]
        var start = 0
        while start < sessionIDs.count {
            let end = min(start + Self.sqlInChunkSize, sessionIDs.count)
            let chunk = sessionIDs[start..<end]
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let rStmt = try prepare("""
                SELECT id,session_id,ordinal,start_sample,end_sample,eccentric_start_sample,eccentric_end_sample,
                  concentric_start_sample,concentric_end_sample,quality,reasons
                FROM encoder_repetitions
                WHERE session_id IN (\(placeholders))
                ORDER BY session_id, ordinal ASC
                """)
            defer { sqlite3_finalize(rStmt) }
            for (offset, id) in chunk.enumerated() {
                text(rStmt, Int32(offset + 1), id.uuidString)
            }
            while true {
                let step = sqlite3_step(rStmt)
                if step == SQLITE_DONE { break }
                guard step == SQLITE_ROW else {
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                }
                func rText(_ i: Int32) -> String { string(rStmt, i) ?? "" }
                guard let repID = string(rStmt, 0).flatMap(UUID.init(uuidString:)),
                      let sessionID = string(rStmt, 1).flatMap(UUID.init(uuidString:)) else {
                    throw StoreError.sqlite("invalid stored encoder repetition id")
                }
                let reasonsCsv = rText(10)
                var reasons = Set<QualityReason>()
                if !reasonsCsv.isEmpty {
                    for raw in reasonsCsv.split(separator: ",") {
                        guard let reason = QualityReason(rawValue: String(raw)) else {
                            throw StoreError.sqlite("invalid stored encoder repetition reason")
                        }
                        reasons.insert(reason)
                    }
                }
                guard let quality = RepetitionQuality(rawValue: rText(9)) else {
                    throw StoreError.sqlite("invalid stored encoder repetition quality")
                }
                let row = EncoderRepRow(
                    id: repID,
                    sessionID: sessionID,
                    ordinal: Int(sqlite3_column_int(rStmt, 2)),
                    startSample: Int(sqlite3_column_int(rStmt, 3)),
                    endSample: Int(sqlite3_column_int(rStmt, 4)),
                    eccStart: Int(sqlite3_column_int(rStmt, 5)),
                    eccEnd: Int(sqlite3_column_int(rStmt, 6)),
                    concStart: Int(sqlite3_column_int(rStmt, 7)),
                    concEnd: Int(sqlite3_column_int(rStmt, 8)),
                    quality: quality,
                    reasons: reasons
                )
                grouped[sessionID, default: []].append(row)
            }
            start = end
        }
        return grouped
    }

    private func fetchEncoderRepMetricsBatch(repetitionIDs: [UUID]) throws -> [UUID: [SavedEncoderMetric]] {
        var grouped: [UUID: [SavedEncoderMetric]] = [:]
        var start = 0
        while start < repetitionIDs.count {
            let end = min(start + Self.sqlInChunkSize, repetitionIDs.count)
            let chunk = repetitionIDs[start..<end]
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let stmt = try prepare("""
                SELECT repetition_id,metric_key,value,unit,validity,reason
                FROM encoder_rep_metrics
                WHERE repetition_id IN (\(placeholders))
                """)
            defer { sqlite3_finalize(stmt) }
            for (offset, id) in chunk.enumerated() {
                text(stmt, Int32(offset + 1), id.uuidString)
            }
            while true {
                let step = sqlite3_step(stmt)
                if step == SQLITE_DONE { break }
                guard step == SQLITE_ROW else {
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                }
                func optText(_ i: Int32) -> String? { string(stmt, i) }
                guard let repID = optText(0).flatMap(UUID.init(uuidString:)),
                      let key = optText(1).flatMap({ EncoderMetricKey(rawValue: $0) }),
                      let unitText = optText(3), let unit = EncoderMetricUnit(rawValue: unitText),
                      let validityText = optText(4), let validity = MetricValidity(rawValue: validityText) else {
                    throw StoreError.sqlite("invalid stored encoder rep metric")
                }
                let reason: QualityReason?
                if let rawReason = optText(5) {
                    guard let parsed = QualityReason(rawValue: rawReason) else {
                        throw StoreError.sqlite("invalid stored encoder rep metric reason")
                    }
                    reason = parsed
                } else {
                    reason = nil
                }
                grouped[repID, default: []].append(SavedEncoderMetric(
                    key: key,
                    value: sqlite3_column_type(stmt, 2) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 2),
                    unit: unit, validity: validity,
                    reason: reason
                ))
            }
            start = end
        }
        return grouped
    }

    private func fetchEncoderTracesBatch(sessionIDs: [UUID]) throws -> [UUID: [SavedEncoderSample]] {
        var grouped: [UUID: [SavedEncoderSample]] = [:]
        var start = 0
        while start < sessionIDs.count {
            let end = min(start + Self.sqlInChunkSize, sessionIDs.count)
            let chunk = sessionIDs[start..<end]
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let stmt = try prepare("SELECT session_id,trace_json FROM encoder_session_traces WHERE session_id IN (\(placeholders))")
            defer { sqlite3_finalize(stmt) }
            for (offset, id) in chunk.enumerated() {
                text(stmt, Int32(offset + 1), id.uuidString)
            }
            while true {
                let step = sqlite3_step(stmt)
                if step == SQLITE_DONE { break }
                guard step == SQLITE_ROW else {
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                }
                guard let sessionID = string(stmt, 0).flatMap(UUID.init(uuidString:)) else {
                    throw StoreError.sqlite("invalid stored encoder trace session id")
                }
                let blob = sqlite3_column_blob(stmt, 1)
                let count = sqlite3_column_bytes(stmt, 1)
                if let blob, count > 0 {
                    let data = Data(bytes: blob, count: Int(count))
                    do {
                        grouped[sessionID] = try SavedEncoderSession.decodeTrace(data)
                    } catch {
                        throw StoreError.sqlite("invalid stored encoder trace")
                    }
                }
            }
            start = end
        }
        return grouped
    }

    /// Lightweight projection of valid encoder sessions for athlete
    /// comparison. Mirrors Android `athleteEncoderRecordCandidates`: only
    /// sessions with a persisted best MCV are eligible, and the trace is never
    /// loaded. Prefer this over `encoderSessions` when only comparison stats
    /// are needed.
    public func encoderComparisonRecords(ownerID: UUID? = nil) throws -> [EncoderComparisonRecord] {
        var sql = """
            SELECT id, exercise, load_kg, best_mcv, recorded_at
            FROM encoder_sessions
            WHERE best_mcv IS NOT NULL
            """
        if ownerID != nil {
            sql += " AND owner_id=?"
        }
        sql += " ORDER BY exercise, load_kg, recorded_at, id"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        if let ownerID {
            text(stmt, 1, ownerID.uuidString)
        }
        var records: [EncoderComparisonRecord] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            guard let id = string(stmt, 0).flatMap(UUID.init(uuidString:)),
                  let exercise = string(stmt, 1).flatMap(EncoderExercise.init(rawValue:)) else {
                throw StoreError.sqlite("invalid stored encoder comparison identity")
            }
            records.append(
                EncoderComparisonRecord(
                    sessionID: id,
                    exercise: exercise,
                    loadKg: sqlite3_column_double(stmt, 2),
                    bestMcvMps: sqlite3_column_double(stmt, 3),
                    date: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
                )
            )
        }
        return records
    }

    public func encoderSession(id: UUID) throws -> SavedEncoderSession {
        let stmt = try prepare("""
            SELECT id,session_key,owner_id,exercise,load_kg,recorded_at,source_kind,
              observed_fps,nominal_fps,capture_fps,timing_mode,slow_motion_factor,
              calibration_frame_index,calibration_point_a_x,calibration_point_a_y,
              calibration_point_b_x,calibration_point_b_y,reference_length_m,meters_per_pixel,
              analysis_version,best_mcv,set_velocity_loss,notes,config_json
            FROM encoder_sessions WHERE id=?
            """)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, id.uuidString)
        let step = sqlite3_step(stmt)
        guard step == SQLITE_ROW else {
            if step != SQLITE_DONE {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            throw StoreError.notFound
        }
        func colText(_ i: Int32) -> String { string(stmt, i) ?? "" }
        func colOptText(_ i: Int32) -> String? { string(stmt, i) }
        func colDouble(_ i: Int32) -> Double { sqlite3_column_double(stmt, i) }
        func colOptDouble(_ i: Int32) -> Double? {
            sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, i)
        }
        guard let configText = colOptText(23),
              let config = try? JSONDecoder().decode(EncoderAnalysisConfig.self, from: Data(configText.utf8)) else {
            throw StoreError.sqlite("invalid stored encoder config")
        }
        guard let storedID = string(stmt, 0).flatMap(UUID.init(uuidString:)) else {
            throw StoreError.sqlite("invalid stored encoder session id")
        }
        let ownerID = try storedOwner(colOptText(2))
        guard let exercise = EncoderExercise(rawValue: colText(3)),
              let timingMode = VideoTimingMode(rawValue: colText(10)) else {
            throw StoreError.sqlite("invalid stored encoder session enum")
        }
        let pointA: TrackingPoint? = (colOptDouble(13) != nil && colOptDouble(14) != nil)
            ? TrackingPoint(x: colDouble(13), y: colDouble(14)) : nil
        let pointB: TrackingPoint? = (colOptDouble(15) != nil && colOptDouble(16) != nil)
            ? TrackingPoint(x: colDouble(15), y: colDouble(16)) : nil

        var repetitions: [SavedEncoderRepetition] = []
        let rStmt = try prepare("""
            SELECT id,ordinal,start_sample,end_sample,eccentric_start_sample,eccentric_end_sample,
              concentric_start_sample,concentric_end_sample,quality,reasons
            FROM encoder_repetitions WHERE session_id=? ORDER BY ordinal ASC
            """)
        defer { sqlite3_finalize(rStmt) }
        text(rStmt, 1, id.uuidString)
        var repRows: [(UUID, Int, Int, Int, Int, Int, Int, Int, RepetitionQuality, Set<QualityReason>)] = []
        while true {
            let step = sqlite3_step(rStmt)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            func rText(_ i: Int32) -> String { string(rStmt, i) ?? "" }
            guard let repID = string(rStmt, 0).flatMap(UUID.init(uuidString:)) else {
                throw StoreError.sqlite("invalid stored encoder repetition id")
            }
            let reasonsCsv = rText(9)
            var reasons = Set<QualityReason>()
            if !reasonsCsv.isEmpty {
                for raw in reasonsCsv.split(separator: ",") {
                    guard let reason = QualityReason(rawValue: String(raw)) else {
                        throw StoreError.sqlite("invalid stored encoder repetition reason")
                    }
                    reasons.insert(reason)
                }
            }
            guard let quality = RepetitionQuality(rawValue: rText(8)) else {
                throw StoreError.sqlite("invalid stored encoder repetition quality")
            }
            repRows.append((
                repID,
                Int(sqlite3_column_int(rStmt, 1)), Int(sqlite3_column_int(rStmt, 2)),
                Int(sqlite3_column_int(rStmt, 3)), Int(sqlite3_column_int(rStmt, 4)),
                Int(sqlite3_column_int(rStmt, 5)), Int(sqlite3_column_int(rStmt, 6)),
                Int(sqlite3_column_int(rStmt, 7)),
                quality,
                reasons
            ))
        }
        for row in repRows {
            repetitions.append(SavedEncoderRepetition(
                id: row.0, ordinal: row.1, startSample: row.2, endSample: row.3,
                eccentricPhase: MovementPhase(direction: .down, startSample: row.4, endSample: row.5),
                concentricPhase: MovementPhase(direction: .up, startSample: row.6, endSample: row.7),
                quality: row.8, reasons: row.9,
                metrics: try encoderRepMetrics(repetitionID: row.0)
            ))
        }

        let traceStmt = try prepare("SELECT trace_json FROM encoder_session_traces WHERE session_id=?")
        defer { sqlite3_finalize(traceStmt) }
        text(traceStmt, 1, id.uuidString)
        var trace: [SavedEncoderSample] = []
        let traceStep = sqlite3_step(traceStmt)
        guard traceStep == SQLITE_ROW || traceStep == SQLITE_DONE else {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
        if traceStep == SQLITE_ROW {
            let blob = sqlite3_column_blob(traceStmt, 0)
            let count = sqlite3_column_bytes(traceStmt, 0)
            if let blob, count > 0 {
                let data = Data(bytes: blob, count: Int(count))
                do {
                    trace = try SavedEncoderSession.decodeTrace(data)
                } catch {
                    throw StoreError.sqlite("invalid stored encoder trace")
                }
            }
        }

        return SavedEncoderSession(
            id: storedID, sessionKey: colText(1),
            ownerID: ownerID,
            exercise: exercise,
            loadKg: colDouble(4), recordedAt: Date(timeIntervalSince1970: colDouble(5)),
            sourceKind: colOptText(6), observedFps: colOptDouble(7),
            nominalFps: colOptDouble(8), captureFps: colOptDouble(9),
            timingMode: timingMode,
            slowMotionFactor: colDouble(11),
            calibrationFrameIndex: sqlite3_column_type(stmt, 12) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 12)),
            calibrationPointA: pointA, calibrationPointB: pointB,
            referenceLengthM: colOptDouble(17), metersPerPixel: colOptDouble(18),
            analysisVersion: Int(sqlite3_column_int(stmt, 19)),
            repetitions: repetitions, bestMcv: colOptDouble(20), setVelocityLoss: colOptDouble(21),
            notes: colOptText(22), config: config, trace: trace
        )
    }

    private func encoderRepMetrics(repetitionID: UUID) throws -> [SavedEncoderMetric] {
        let stmt = try prepare("""
            SELECT metric_key,value,unit,validity,reason FROM encoder_rep_metrics WHERE repetition_id=?
            """)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, repetitionID.uuidString)
        var metrics: [SavedEncoderMetric] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            func optText(_ i: Int32) -> String? { string(stmt, i) }
            guard let key = optText(0).flatMap({ EncoderMetricKey(rawValue: $0) }),
                  let unitText = optText(2), let unit = EncoderMetricUnit(rawValue: unitText),
                  let validityText = optText(3), let validity = MetricValidity(rawValue: validityText) else {
                throw StoreError.sqlite("invalid stored encoder rep metric")
            }
            let reason: QualityReason?
            if let rawReason = optText(4) {
                guard let parsed = QualityReason(rawValue: rawReason) else {
                    throw StoreError.sqlite("invalid stored encoder rep metric reason")
                }
                reason = parsed
            } else {
                reason = nil
            }
            metrics.append(SavedEncoderMetric(
                key: key,
                value: sqlite3_column_type(stmt, 1) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 1),
                unit: unit, validity: validity,
                reason: reason
            ))
        }
        return metrics
    }

    public func deleteEncoderSession(id: UUID) throws {
        let stmt = try prepare("DELETE FROM encoder_sessions WHERE id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, id.uuidString)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
        if sqlite3_changes(connection) == 0 { throw StoreError.notFound }
    }

    /// Updates load (kg) and optional notes for a saved encoder session.
    public func updateEncoderSessionLoadAndNotes(id: UUID, loadKg: Double, notes: String?) throws {
        // UI input is bounded to `EncoderLoadInput.validRangeKg`, but this
        // update also preserves legacy saved sessions created before that bound.
        guard loadKg.isFinite, loadKg >= 0 else {
            throw StoreError.invalidMeasurement
        }
        let cleanNotes = Athlete.normalizedNote(notes)
        guard cleanNotes.map({ $0.count <= 500 && !$0.contains("\0") }) ?? true else {
            throw StoreError.invalidMeasurement
        }
        let stmt = try prepare("UPDATE encoder_sessions SET load_kg=?, notes=? WHERE id=?")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, loadKg)
        text(stmt, 2, cleanNotes)
        text(stmt, 3, id.uuidString)
        try check(sqlite3_step(stmt))
        guard sqlite3_changes(connection) == 1 else { throw StoreError.notFound }
    }

    /// Replaces the repetition rows and derived summary metrics for a saved
    /// encoder session inside a single transaction (used after removing a rep).
    public func replaceEncoderSessionRepetitions(
        id: UUID,
        repetitions: [SavedEncoderRepetition],
        bestMcv: Double?,
        setVelocityLoss: Double?
    ) throws {
        if let bestMcv, !bestMcv.isFinite { throw EncoderInputError("bestMcv must be finite") }
        if let setVelocityLoss, !setVelocityLoss.isFinite { throw EncoderInputError("setVelocityLoss must be finite") }
        guard Int32(exactly: repetitions.count) != nil else {
            throw EncoderInputError("repetition count out of Int32 range")
        }
        guard repetitions.map(\.ordinal).sorted() == Array(repetitions.indices) else {
            throw EncoderInputError("repetition ordinals must be contiguous from 0")
        }
        for rep in repetitions {
            guard Int32(exactly: rep.ordinal) != nil,
                  rep.startSample >= 0, rep.endSample >= rep.startSample,
                  Int32(exactly: rep.startSample) != nil, Int32(exactly: rep.endSample) != nil,
                  rep.eccentricPhase.startSample >= 0, rep.eccentricPhase.endSample >= rep.eccentricPhase.startSample,
                  Int32(exactly: rep.eccentricPhase.startSample) != nil, Int32(exactly: rep.eccentricPhase.endSample) != nil,
                  rep.concentricPhase.startSample >= 0, rep.concentricPhase.endSample >= rep.concentricPhase.startSample,
                  Int32(exactly: rep.concentricPhase.startSample) != nil, Int32(exactly: rep.concentricPhase.endSample) != nil else {
                throw EncoderInputError("invalid repetition bounds")
            }
            var seenKeys = Set<EncoderMetricKey>()
            for metric in rep.metrics {
                guard seenKeys.insert(metric.key).inserted else {
                    throw EncoderInputError("duplicate metric key \(metric.key.rawValue)")
                }
                if let v = metric.value, !v.isFinite {
                    throw EncoderInputError("metric value must be finite")
                }
            }
        }
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let existsStmt = try prepare("SELECT 1 FROM encoder_sessions WHERE id=?")
            defer { sqlite3_finalize(existsStmt) }
            text(existsStmt, 1, id.uuidString)
            let existsStep = sqlite3_step(existsStmt)
            guard existsStep == SQLITE_ROW || existsStep == SQLITE_DONE else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            guard existsStep == SQLITE_ROW else {
                try Self.execute(connection, "ROLLBACK")
                throw StoreError.notFound
            }

            let delStmt = try prepare("DELETE FROM encoder_repetitions WHERE session_id=?")
            defer { sqlite3_finalize(delStmt) }
            text(delStmt, 1, id.uuidString)
            try check(sqlite3_step(delStmt))

            for rep in repetitions.sorted(by: { $0.ordinal < $1.ordinal }) {
                let rStmt = try prepare("""
                    INSERT INTO encoder_repetitions(id,session_id,ordinal,start_sample,end_sample,
                      eccentric_start_sample,eccentric_end_sample,concentric_start_sample,concentric_end_sample,
                      quality,reasons) VALUES(?,?,?,?,?,?,?,?,?,?,?)
                    """)
                defer { sqlite3_finalize(rStmt) }
                text(rStmt, 1, rep.id.uuidString)
                text(rStmt, 2, id.uuidString)
                sqlite3_bind_int(rStmt, 3, Int32(rep.ordinal))
                sqlite3_bind_int(rStmt, 4, Int32(rep.startSample))
                sqlite3_bind_int(rStmt, 5, Int32(rep.endSample))
                sqlite3_bind_int(rStmt, 6, Int32(rep.eccentricPhase.startSample))
                sqlite3_bind_int(rStmt, 7, Int32(rep.eccentricPhase.endSample))
                sqlite3_bind_int(rStmt, 8, Int32(rep.concentricPhase.startSample))
                sqlite3_bind_int(rStmt, 9, Int32(rep.concentricPhase.endSample))
                text(rStmt, 10, rep.quality.rawValue)
                text(rStmt, 11, rep.reasons.map(\.rawValue).sorted().joined(separator: ","))
                guard sqlite3_step(rStmt) == SQLITE_DONE else {
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                }
                for metric in rep.metrics {
                    let mStmt = try prepare("""
                        INSERT INTO encoder_rep_metrics(repetition_id,metric_key,value,unit,validity,reason)
                        VALUES(?,?,?,?,?,?)
                        """)
                    defer { sqlite3_finalize(mStmt) }
                    text(mStmt, 1, rep.id.uuidString)
                    text(mStmt, 2, metric.key.rawValue)
                    if let v = metric.value { sqlite3_bind_double(mStmt, 3, v) } else { sqlite3_bind_null(mStmt, 3) }
                    text(mStmt, 4, metric.unit.rawValue)
                    text(mStmt, 5, metric.validity.rawValue)
                    if let r = metric.reason { text(mStmt, 6, r.rawValue) } else { sqlite3_bind_null(mStmt, 6) }
                    guard sqlite3_step(mStmt) == SQLITE_DONE else {
                        throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                    }
                }
            }

            let validCount = repetitions.filter { $0.quality == .valid }.count
            let updStmt = try prepare("""
                UPDATE encoder_sessions
                SET total_repetitions=?, valid_repetitions=?, best_mcv=?, set_velocity_loss=?
                WHERE id=?
                """)
            defer { sqlite3_finalize(updStmt) }
            sqlite3_bind_int(updStmt, 1, Int32(repetitions.count))
            sqlite3_bind_int(updStmt, 2, Int32(validCount))
            optionalDouble(updStmt, 3, bestMcv)
            optionalDouble(updStmt, 4, setVelocityLoss)
            text(updStmt, 5, id.uuidString)
            try check(sqlite3_step(updStmt))
            try Self.execute(connection, "COMMIT")
        } catch {
            try? Self.execute(connection, "ROLLBACK")
            throw error
        }
    }

}
