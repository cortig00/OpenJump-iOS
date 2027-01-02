import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif

extension SQLiteStore {
    public func createAthlete(name: String, weightKg: Double? = nil, heightCm: Double? = nil, notes: String? = nil,
                              avatarKey: String? = "avatar_frog_jump", now: Date = Date()) throws -> Athlete {
        let athlete = try Athlete(name: name, weightKg: weightKg, heightCm: heightCm, notes: notes, createdAt: now, avatarKey: avatarKey)
        let stmt = try prepare("INSERT INTO athletes(id,name,weight_kg,height_cm,notes,created_at,updated_at,avatar_key) VALUES(?,?,?,?,?,?,?,?)")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, athlete.id.uuidString); text(stmt, 2, athlete.name); optionalDouble(stmt, 3, athlete.weightKg)
        optionalDouble(stmt, 4, athlete.heightCm); text(stmt, 5, athlete.notes)
        sqlite3_bind_double(stmt, 6, now.timeIntervalSince1970); sqlite3_bind_double(stmt, 7, now.timeIntervalSince1970); text(stmt, 8, athlete.avatarKey)
        try check(sqlite3_step(stmt)); return athlete
    }

    public func updateAthlete(_ athlete: Athlete, now: Date = Date()) throws -> Athlete {
        let validated = try Athlete(id: athlete.id, name: athlete.name, weightKg: athlete.weightKg, heightCm: athlete.heightCm,
                                    notes: athlete.notes, createdAt: athlete.createdAt, updatedAt: now, archivedAt: athlete.archivedAt,
                                    avatarKey: athlete.avatarKey)
        let stmt = try prepare("UPDATE athletes SET name=?,weight_kg=?,height_cm=?,notes=?,updated_at=?,avatar_key=? WHERE id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, validated.name); optionalDouble(stmt, 2, validated.weightKg); optionalDouble(stmt, 3, validated.heightCm)
        text(stmt, 4, validated.notes); sqlite3_bind_double(stmt, 5, now.timeIntervalSince1970); text(stmt, 6, validated.avatarKey); text(stmt, 7, validated.id.uuidString)
        try check(sqlite3_step(stmt)); guard sqlite3_changes(connection) == 1 else { throw StoreError.notFound }; return validated
    }

    public func athletes(includeArchived: Bool = false) throws -> [Athlete] {
        let stmt = try prepare("SELECT id,name,weight_kg,height_cm,notes,created_at,updated_at,archived_at,avatar_key FROM athletes \(includeArchived ? "" : "WHERE archived_at IS NULL") ORDER BY archived_at IS NOT NULL,name COLLATE NOCASE,id")
        defer { sqlite3_finalize(stmt) }
        var result: [Athlete] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            result.append(try athleteRow(stmt))
        }
        return result
    }

    public func setArchived(_ id: UUID, archived: Bool, now: Date = Date()) throws {
        guard now.timeIntervalSince1970.isFinite else { throw StoreError.invalidMeasurement }
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            if archived {
                let exists = try prepare("SELECT 1 FROM athletes WHERE id=? AND archived_at IS NULL")
                text(exists,1,id.uuidString); let existsStep = sqlite3_step(exists); sqlite3_finalize(exists)
                guard existsStep == SQLITE_ROW || existsStep == SQLITE_DONE else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
                guard existsStep == SQLITE_ROW else { throw StoreError.notFound }
                let count = try Self.scalarInt(connection, "SELECT count(*) FROM athletes WHERE archived_at IS NULL")
                guard count > 1 else { throw StoreError.lastActiveAthlete }
                let stmt = try prepare("UPDATE athletes SET archived_at=?,updated_at=? WHERE id=? AND archived_at IS NULL")
                defer { sqlite3_finalize(stmt) }; sqlite3_bind_double(stmt,1,now.timeIntervalSince1970); sqlite3_bind_double(stmt,2,now.timeIntervalSince1970); text(stmt,3,id.uuidString)
                try check(sqlite3_step(stmt)); guard sqlite3_changes(connection) == 1 else { throw StoreError.notFound }
            } else {
                let stmt = try prepare("UPDATE athletes SET archived_at=NULL,updated_at=? WHERE id=?")
                defer { sqlite3_finalize(stmt) }; sqlite3_bind_double(stmt,1,now.timeIntervalSince1970); text(stmt,2,id.uuidString)
                try check(sqlite3_step(stmt)); guard sqlite3_changes(connection) == 1 else { throw StoreError.notFound }
            }
            try Self.execute(connection, "COMMIT")
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }

    public func save(_ measurement: SavedMeasurement) throws -> SavedMeasurement {
        // Codable and mutable notes can bypass initializer checks; validate at the write boundary.
        let measurement = try SavedMeasurement(id: measurement.id, sessionKey: measurement.sessionKey,
            ownerID: measurement.ownerID, protocolKey: measurement.protocolKey, side: measurement.side,
            dropHeightCm: measurement.dropHeightCm, recordedAt: measurement.recordedAt,
            notes: measurement.notes, metrics: measurement.metrics)
        try Self.execute(connection,"BEGIN IMMEDIATE")
        do {
            let prior = try prepare("SELECT id,owner_id FROM assessments WHERE session_key=?")
            text(prior,1,measurement.sessionKey); let step = sqlite3_step(prior)
            if step == SQLITE_ROW {
                let existingID = string(prior,0).flatMap(UUID.init(uuidString:))
                let existingOwner = string(prior,1); sqlite3_finalize(prior)
                if let existingOwner, UUID(uuidString: existingOwner) == nil {
                    throw StoreError.sqlite("invalid stored owner identity")
                }
                guard existingOwner == measurement.ownerID?.uuidString else { throw StoreError.ownerConflict }
                guard let existingID else { throw StoreError.sqlite("invalid stored measurement identity") }
                let stored = try measurementByID(existingID)
                try Self.execute(connection,"COMMIT")
                return stored
            }
            sqlite3_finalize(prior)
            guard step == SQLITE_DONE else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            if let owner = measurement.ownerID { try requireActiveOwner(owner) }
            try insertMeasurementRows(measurement)
            try Self.execute(connection,"COMMIT"); return measurement
        } catch { try? Self.execute(connection,"ROLLBACK"); throw error }
    }

    public func saveTemporalJump(_ draft: TemporalJumpDraft) throws -> SavedMeasurement {
        try draft.validate()
        let metrics = try TemporalJumpEngine.calculate(draft: draft)
        try Self.validateTemporalMetrics(metrics, protocolKey: draft.protocolKey)
        let measurement = try SavedMeasurement(sessionKey: draft.sessionKey, ownerID: draft.ownerID,
            protocolKey: draft.protocolKey, side: draft.side, dropHeightCm: draft.dropHeightCm,
            recordedAt: draft.recordedAt, notes: draft.notes, metrics: metrics)

        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let prior = try prepare("SELECT id,owner_id FROM assessments WHERE session_key=?")
            text(prior, 1, measurement.sessionKey)
            let step = sqlite3_step(prior)
            if step == SQLITE_ROW {
                let existingID = string(prior, 0).flatMap(UUID.init(uuidString:))
                let existingOwner = string(prior, 1)
                sqlite3_finalize(prior)
                if let existingOwner, UUID(uuidString: existingOwner) == nil {
                    throw StoreError.sqlite("invalid stored owner identity")
                }
                guard existingOwner == draft.ownerID.uuidString else { throw StoreError.ownerConflict }
                guard let existingID else { throw StoreError.sqlite("invalid stored measurement identity") }
                let stored = try measurementByID(existingID)
                guard try temporalAnalysis(measurementID: existingID) != nil else {
                    throw StoreError.sqlite("session already exists without a confirmed temporal analysis")
                }
                try Self.execute(connection, "COMMIT")
                return stored
            }
            sqlite3_finalize(prior)
            guard step == SQLITE_DONE else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            try requireActiveOwner(draft.ownerID)
            try insertMeasurementRows(measurement)
            try insertTemporalAnalysisRows(draft, measurementID: measurement.id)
            try Self.execute(connection, "COMMIT")
            return measurement
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }

    static func validateTemporalMetrics(_ metrics: [SavedMetric], protocolKey: SavedProtocol) throws {
        // Admitted canonical sets per protocol. Countermovement protocols
        // admit both the 3-metric flight set (no optional movement-start
        // event) and the historical 5-metric set (with it). Event<->metric
        // parity (2 events must carry exactly 3 metrics, 3 events exactly
        // 5) is enforced by callers recomputing metrics from the stored
        // draft and requiring exact equality (`temporalAnalysis` and
        // `exportData`), never by trusting the stored rows alone.
        let flightOnly: [(String, String)] = [("HEIGHT_CM", "CENTIMETER"), ("FLIGHT_TIME_MS", "MILLISECOND"),
                                             ("TAKEOFF_VELOCITY_MPS", "METER_PER_SECOND")]
        let admitted: [[(String, String)]]
        switch protocolKey {
        case .cmj, .abalakov, .unilateral:
            admitted = [
                flightOnly,
                [("HEIGHT_CM", "CENTIMETER"), ("FLIGHT_TIME_MS", "MILLISECOND"),
                 ("TAKEOFF_VELOCITY_MPS", "METER_PER_SECOND"), ("TIME_TO_TAKEOFF_MS", "MILLISECOND"),
                 ("RSI_MOD", "METER_PER_SECOND")],
            ]
        case .sj:
            admitted = [flightOnly]
        case .dropJump:
            admitted = [[("RSI", "METER_PER_SECOND"), ("CONTACT_TIME_MS", "MILLISECOND"),
                         ("HEIGHT_CM", "CENTIMETER"), ("FLIGHT_TIME_MS", "MILLISECOND")]]
        default: throw StoreError.invalidMeasurement
        }
        guard admitted.contains(where: { matchesTemporalMetrics(metrics, expected: $0) }) else {
            throw StoreError.invalidMeasurement
        }
    }

    private static func matchesTemporalMetrics(
        _ metrics: [SavedMetric], expected: [(String, String)]
    ) -> Bool {
        guard metrics.count == expected.count else { return false }
        for (ordinal, signature) in expected.enumerated() {
            let metric = metrics[ordinal]
            guard metric.key == signature.0, metric.unit == signature.1,
                  metric.ordinal == ordinal, metric.value.isFinite else { return false }
        }
        return true
    }

    func requireActiveOwner(_ ownerID: UUID) throws {
        let ownerStmt = try prepare("SELECT 1 FROM athletes WHERE id=? AND archived_at IS NULL")
        text(ownerStmt, 1, ownerID.uuidString)
        let ownerStep = sqlite3_step(ownerStmt)
        sqlite3_finalize(ownerStmt)
        if ownerStep != SQLITE_ROW && ownerStep != SQLITE_DONE {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
        guard ownerStep == SQLITE_ROW else { throw StoreError.inactiveOwner }
    }

    func insertMeasurementRows(_ measurement: SavedMeasurement) throws {
        let stmt = try prepare("INSERT INTO assessments(id,session_key,owner_id,protocol_key,side,drop_height_cm,recorded_at,notes) VALUES(?,?,?,?,?,?,?,?)")
        defer { sqlite3_finalize(stmt) }
        text(stmt,1,measurement.id.uuidString); text(stmt,2,measurement.sessionKey); text(stmt,3,measurement.ownerID?.uuidString)
        text(stmt,4,measurement.protocolKey.rawValue); text(stmt,5,measurement.side); optionalDouble(stmt,6,measurement.dropHeightCm)
        sqlite3_bind_double(stmt,7,measurement.recordedAt.timeIntervalSince1970); text(stmt,8,measurement.notes)
        try check(sqlite3_step(stmt))

        let metricStmt = try prepare("INSERT INTO attempt_metrics(assessment_id,metric_key,unit,value,ordinal) VALUES(?,?,?,?,?)")
        defer { sqlite3_finalize(metricStmt) }
        for metric in measurement.metrics {
            sqlite3_reset(metricStmt); sqlite3_clear_bindings(metricStmt); text(metricStmt,1,measurement.id.uuidString)
            text(metricStmt,2,metric.key); text(metricStmt,3,metric.unit); sqlite3_bind_double(metricStmt,4,metric.value)
            sqlite3_bind_int(metricStmt,5,Int32(metric.ordinal)); try check(sqlite3_step(metricStmt))
        }
    }

    func insertTemporalAnalysisRows(_ draft: TemporalJumpDraft, measurementID: UUID) throws {
        let eventStmt = try prepare("INSERT INTO assessment_events(assessment_id,event_key,ordinal,frame_index,pts_us,previous_pts_us,next_pts_us) VALUES(?,?,?,?,?,?,?)")
        defer { sqlite3_finalize(eventStmt) }
        for (ordinal, event) in draft.events.enumerated() {
            sqlite3_reset(eventStmt); sqlite3_clear_bindings(eventStmt)
            text(eventStmt, 1, measurementID.uuidString); text(eventStmt, 2, event.kind.rawValue)
            sqlite3_bind_int(eventStmt, 3, Int32(ordinal)); sqlite3_bind_int(eventStmt, 4, Int32(event.frameIndex))
            sqlite3_bind_int64(eventStmt, 5, event.ptsUs)
            if let previous = event.previousPtsUs { sqlite3_bind_int64(eventStmt, 6, previous) } else { sqlite3_bind_null(eventStmt, 6) }
            if let next = event.nextPtsUs { sqlite3_bind_int64(eventStmt, 7, next) } else { sqlite3_bind_null(eventStmt, 7) }
            try check(sqlite3_step(eventStmt))
        }
        let analysisStmt = try prepare("INSERT INTO assessment_analysis(assessment_id,source_kind,source_frame_count,source_origin_us,temporal_state,analysis_version) VALUES(?,?,?,?,?,1)")
        defer { sqlite3_finalize(analysisStmt) }
        text(analysisStmt, 1, measurementID.uuidString); text(analysisStmt, 2, draft.source.rawValue)
        sqlite3_bind_int(analysisStmt, 3, Int32(draft.sourceFrameCount)); sqlite3_bind_int64(analysisStmt, 4, draft.sourceOriginUs)
        text(analysisStmt, 5, draft.temporalState.rawValue)
        try check(sqlite3_step(analysisStmt))
    }

    public func temporalAnalysis(measurementID: UUID) throws -> SavedTemporalAnalysis? {
        let measurement = try measurementByID(measurementID)
        let invalidGraph = StoreError.sqlite("invalid stored temporal analysis")
        let analysisStmt = try prepare("SELECT source_kind,source_frame_count,source_origin_us,temporal_state,analysis_version FROM assessment_analysis WHERE assessment_id=?")
        text(analysisStmt, 1, measurementID.uuidString)
        let analysisStep = sqlite3_step(analysisStmt)
        guard analysisStep == SQLITE_ROW || analysisStep == SQLITE_DONE else {
            sqlite3_finalize(analysisStmt)
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
        guard analysisStep == SQLITE_ROW else {
            sqlite3_finalize(analysisStmt)
            let eventCount = try prepare("SELECT COUNT(*) FROM assessment_events WHERE assessment_id=?")
            defer { sqlite3_finalize(eventCount) }
            text(eventCount, 1, measurementID.uuidString)
            guard sqlite3_step(eventCount) == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            guard sqlite3_column_int64(eventCount, 0) == 0 else { throw invalidGraph }
            return nil
        }

        let sourceRaw = string(analysisStmt, 0)
        let frameCountRaw = sqlite3_column_int64(analysisStmt, 1)
        let originUs = sqlite3_column_int64(analysisStmt, 2)
        let stateRaw = string(analysisStmt, 3)
        let version = sqlite3_column_int64(analysisStmt, 4)
        let metadataTypesValid = sqlite3_column_type(analysisStmt, 0) == SQLITE_TEXT &&
            sqlite3_column_type(analysisStmt, 1) == SQLITE_INTEGER &&
            sqlite3_column_type(analysisStmt, 2) == SQLITE_INTEGER &&
            sqlite3_column_type(analysisStmt, 3) == SQLITE_TEXT &&
            sqlite3_column_type(analysisStmt, 4) == SQLITE_INTEGER
        let trailingStep = sqlite3_step(analysisStmt)
        sqlite3_finalize(analysisStmt)
        guard metadataTypesValid, trailingStep == SQLITE_DONE,
              let sourceRaw, let source = JumpVideoSource(rawValue: sourceRaw),
              let stateRaw, let state = JumpTemporalState(rawValue: stateRaw),
              let frameCount = Int(exactly: frameCountRaw), version == 1 else { throw invalidGraph }

        let eventsStmt = try prepare("SELECT event_key,ordinal,frame_index,pts_us,previous_pts_us,next_pts_us FROM assessment_events WHERE assessment_id=? ORDER BY ordinal")
        defer { sqlite3_finalize(eventsStmt) }
        text(eventsStmt, 1, measurementID.uuidString)
        var events: [JumpEventMark] = []
        while true {
            let step = sqlite3_step(eventsStmt)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW, sqlite3_column_type(eventsStmt, 0) == SQLITE_TEXT,
                  let key = string(eventsStmt, 0), let kind = JumpEventKind(rawValue: key),
                  let ordinal = Int(exactly: try storedInteger(eventsStmt, 1)), ordinal == events.count,
                  let frameIndex = Int(exactly: try storedInteger(eventsStmt, 2)) else { throw invalidGraph }
            let ptsUs = try storedInteger(eventsStmt, 3)
            let previous = try storedOptionalInteger(eventsStmt, 4)
            let next = try storedOptionalInteger(eventsStmt, 5)
            events.append(JumpEventMark(kind: kind, frameIndex: frameIndex, ptsUs: ptsUs,
                                        previousPtsUs: previous, nextPtsUs: next))
        }

        guard let ownerID = measurement.ownerID else { throw invalidGraph }
        do {
            try Self.validateTemporalMetrics(measurement.metrics, protocolKey: measurement.protocolKey)
            let draft = TemporalJumpDraft(sessionKey: measurement.sessionKey, ownerID: ownerID,
                protocolKey: measurement.protocolKey, side: measurement.side, dropHeightCm: measurement.dropHeightCm,
                recordedAt: measurement.recordedAt, notes: measurement.notes, source: source,
                sourceFrameCount: frameCount, sourceOriginUs: originUs, temporalState: state, events: events)
            try draft.validate()
            let recomputedMetrics = try TemporalJumpEngine.calculate(draft: draft)
            guard recomputedMetrics == measurement.metrics else { throw invalidGraph }
        } catch { throw invalidGraph }
        return SavedTemporalAnalysis(measurementID: measurementID, source: source,
            sourceFrameCount: frameCount, sourceOriginUs: originUs, temporalState: state,
            analysisVersion: Int(version), events: events)
    }


    public func measurementCount(ownerID: UUID) throws -> Int {
        let stmt = try prepare("SELECT COUNT(*) FROM assessments WHERE owner_id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, ownerID.uuidString)
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    public struct AthleteActivityCounts: Equatable, Sendable {
        public let jumps: Int
        public let encoder: Int
        public let angles: Int
        public let mobility: Int
        public let fvp: Int

        public init(jumps: Int, encoder: Int, angles: Int, mobility: Int, fvp: Int) {
            self.jumps = jumps
            self.encoder = encoder
            self.angles = angles
            self.mobility = mobility
            self.fvp = fvp
        }
    }

    private func ownerRowCount(table: String, ownerID: UUID) throws -> Int {
        let stmt = try prepare("SELECT COUNT(*) FROM \(table) WHERE owner_id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, ownerID.uuidString)
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    public func athleteActivityCounts(ownerID: UUID) throws -> AthleteActivityCounts {
        AthleteActivityCounts(
            jumps: try ownerRowCount(table: "assessments", ownerID: ownerID),
            encoder: try ownerRowCount(table: "encoder_sessions", ownerID: ownerID),
            angles: try ownerRowCount(table: "angle_analyses", ownerID: ownerID),
            mobility: try ownerRowCount(table: "mobility_evaluations", ownerID: ownerID),
            fvp: try ownerRowCount(table: "fvp_assessments", ownerID: ownerID)
        )
    }

    public func history(ownerID: UUID? = nil, protocolKey: SavedProtocol? = nil, search: String? = nil,
                        limit: Int = 50, before: (date: Date, id: UUID)? = nil,
                        recordedFrom: Date? = nil, recordedBefore: Date? = nil,
                        groupID: UUID? = nil) throws -> MeasurementPage {
        guard (1...200).contains(limit), before.map({ $0.date.timeIntervalSince1970.isFinite }) ?? true else { throw StoreError.invalidPageToken }
        // Half-open recorded-at interval [recordedFrom, recordedBefore): each
        // set bound must be finite, and a fully bounded interval must ascend.
        // Invalid intervals fail closed; they never fall back to all history.
        if let recordedFrom { guard recordedFrom.timeIntervalSince1970.isFinite else { throw StoreError.invalidPageToken } }
        if let recordedBefore { guard recordedBefore.timeIntervalSince1970.isFinite else { throw StoreError.invalidPageToken } }
        if let recordedFrom, let recordedBefore { guard recordedFrom < recordedBefore else { throw StoreError.invalidPageToken } }
        var sql = "SELECT id,session_key,owner_id,protocol_key,side,drop_height_cm,recorded_at,notes FROM assessments WHERE 1=1"
        var args: [String?] = []
        if let ownerID { sql += " AND owner_id=?"; args.append(ownerID.uuidString) }
        if let groupID { sql += " AND EXISTS (SELECT 1 FROM athlete_group_members m WHERE m.group_id = ? AND m.athlete_id = assessments.owner_id)"; args.append(groupID.uuidString) }
        if let protocolKey { sql += " AND protocol_key=?"; args.append(protocolKey.rawValue) }
        // Name search stays a correlated EXISTS over the current roster (no
        // JOIN, so no ambiguous root id and no duplicate rows). LIKE keeps
        // the existing ASCII case-folding/wildcard semantics; historical-name
        // snapshots are not fabricated, and NULL owners keep matching on
        // session/notes. Archived owners are never excluded here.
        if let search, !search.isEmpty {
            sql += " AND (oj_normalize(session_key) LIKE ? ESCAPE '\\' OR oj_normalize(COALESCE(notes,'')) LIKE ? ESCAPE '\\' OR EXISTS (SELECT 1 FROM athletes WHERE athletes.id = assessments.owner_id AND oj_normalize(athletes.name) LIKE ? ESCAPE '\\'))"
            let pattern = "%\(SearchText.normalizeForSqlLikeSearch(search))%"
            args += [pattern, pattern, pattern]
        }
        if recordedFrom != nil { sql += " AND recorded_at >= ?" }
        if recordedBefore != nil { sql += " AND recorded_at < ?" }
        if before != nil { sql += " AND (recorded_at < ? OR (recorded_at = ? AND id < ?))" }
        sql += " ORDER BY recorded_at DESC,id DESC LIMIT ?"
        let stmt = try prepare(sql); defer { sqlite3_finalize(stmt) }
        var ix: Int32 = 1
        for arg in args { text(stmt,ix,arg); ix += 1 }
        if let recordedFrom { sqlite3_bind_double(stmt,ix,recordedFrom.timeIntervalSince1970); ix += 1 }
        if let recordedBefore { sqlite3_bind_double(stmt,ix,recordedBefore.timeIntervalSince1970); ix += 1 }
        if let before { sqlite3_bind_double(stmt,ix,before.date.timeIntervalSince1970); sqlite3_bind_double(stmt,ix+1,before.date.timeIntervalSince1970); text(stmt,ix+2,before.id.uuidString); ix += 3 }
        sqlite3_bind_int(stmt,ix,Int32(limit + 1))
        var rows: [(UUID,String,UUID?,SavedProtocol,String?,Double?,Date,String?)] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            guard let id = string(stmt,0).flatMap(UUID.init(uuidString:)), let key = string(stmt,1),
                  let p = string(stmt,3).flatMap(SavedProtocol.init(rawValue:)) else {
                throw StoreError.sqlite("invalid stored measurement identity or protocol")
            }
            rows.append((id,key,try storedOwner(string(stmt,2)),p,string(stmt,4),
                         sqlite3_column_type(stmt,5) == SQLITE_NULL ? nil : sqlite3_column_double(stmt,5),
                         Date(timeIntervalSince1970:sqlite3_column_double(stmt,6)),string(stmt,7)))
        }
        let hasMore = rows.count > limit; if hasMore { rows.removeLast() }
        let metricsByID = try fetchMetricsBatch(assessmentIDs: rows.map(\.0))
        let items = try rows.map { row in
            try SavedMeasurement(
                id: row.0, sessionKey: row.1, ownerID: row.2, protocolKey: row.3,
                side: row.4, dropHeightCm: row.5, recordedAt: row.6, notes: row.7,
                metrics: metricsByID[row.0] ?? []
            )
        }
        let last = items.last
        return MeasurementPage(items:items,nextBefore:hasMore ? last.map { ($0.recordedAt,$0.id) } : nil)
    }

    private func fetchMetricsBatch(assessmentIDs: [UUID]) throws -> [UUID: [SavedMetric]] {
        guard !assessmentIDs.isEmpty else { return [:] }
        var grouped: [UUID: [SavedMetric]] = [:]
        var start = 0
        while start < assessmentIDs.count {
            let end = min(start + Self.sqlInChunkSize, assessmentIDs.count)
            let chunk = assessmentIDs[start..<end]
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let stmt = try prepare("SELECT assessment_id,metric_key,unit,value,ordinal FROM attempt_metrics WHERE assessment_id IN (\(placeholders)) ORDER BY assessment_id,ordinal")
            defer { sqlite3_finalize(stmt) }
            for (offset, id) in chunk.enumerated() {
                text(stmt, Int32(offset + 1), id.uuidString)
            }
            while true {
                let code = sqlite3_step(stmt)
                if code == SQLITE_DONE { break }
                guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
                guard let assessmentID = string(stmt, 0).flatMap(UUID.init(uuidString:)),
                      let key = string(stmt, 1), let unit = string(stmt, 2) else {
                    throw StoreError.sqlite("invalid stored metric")
                }
                grouped[assessmentID, default: []].append(try SavedMetric(
                    key: key, unit: unit,
                    value: sqlite3_column_double(stmt, 3),
                    ordinal: Int(sqlite3_column_int(stmt, 4))
                ))
            }
            start = end
        }
        return grouped
    }

    func measurementByID(_ id: UUID) throws -> SavedMeasurement {
        let stmt = try prepare("SELECT id,session_key,owner_id,protocol_key,side,drop_height_cm,recorded_at,notes FROM assessments WHERE id=?")
        defer { sqlite3_finalize(stmt) }; text(stmt,1,id.uuidString)
        let step = sqlite3_step(stmt)
        guard step == SQLITE_ROW else {
            if step != SQLITE_DONE { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            throw StoreError.notFound
        }
        guard let rowID = string(stmt,0).flatMap(UUID.init(uuidString:)), let key = string(stmt,1),
              let protocolKey = string(stmt,3).flatMap(SavedProtocol.init(rawValue:)) else {
            throw StoreError.sqlite("invalid stored measurement identity or protocol")
        }
        let row = (rowID,key,try storedOwner(string(stmt,2)),protocolKey,string(stmt,4),
                   sqlite3_column_type(stmt,5) == SQLITE_NULL ? nil : sqlite3_column_double(stmt,5),
                   Date(timeIntervalSince1970:sqlite3_column_double(stmt,6)),string(stmt,7))
        return try fetchMeasurement(id, fallback: row)
    }

    private func fetchMeasurement(_ id: UUID, fallback row: (UUID,String,UUID?,SavedProtocol,String?,Double?,Date,String?)) throws -> SavedMeasurement {
        let stmt = try prepare("SELECT metric_key,unit,value,ordinal FROM attempt_metrics WHERE assessment_id=? ORDER BY ordinal")
        defer { sqlite3_finalize(stmt) }; text(stmt,1,id.uuidString)
        var metrics: [SavedMetric] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            guard let key = string(stmt,0), let unit = string(stmt,1) else { throw StoreError.sqlite("invalid stored metric") }
            metrics.append(try SavedMetric(key:key,unit:unit,value:sqlite3_column_double(stmt,2),ordinal:Int(sqlite3_column_int(stmt,3))))
        }
        return try SavedMeasurement(id:row.0,sessionKey:row.1,ownerID:row.2,protocolKey:row.3,side:row.4,dropHeightCm:row.5,recordedAt:row.6,notes:row.7,metrics:metrics)
    }


    func athleteRow(_ stmt: OpaquePointer) throws -> Athlete {
        guard let id = string(stmt, 0).flatMap(UUID.init(uuidString:)), let name = string(stmt, 1) else {
            throw StoreError.sqlite("invalid stored athlete identity")
        }
        return try Athlete(
            id: id, name: name,
            weightKg: sqlite3_column_type(stmt, 2) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 2),
            heightCm: sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 3),
            notes: string(stmt, 4),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 6)),
            archivedAt: sqlite3_column_type(stmt, 7) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7)),
            avatarKey: string(stmt, 8)
        )
    }


    func requireAthleteExists(_ id: UUID) throws {
        let stmt = try prepare("SELECT 1 FROM athletes WHERE id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, id.uuidString)
        let step = sqlite3_step(stmt)
        guard step == SQLITE_ROW || step == SQLITE_DONE else {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
        guard step == SQLITE_ROW else { throw StoreError.notFound }
    }


    public func updateNotes(id: UUID, notes: String?) throws {
        let clean = Athlete.normalizedNote(notes); guard clean.map({ $0.count <= 500 && !$0.contains("\0") }) ?? true else { throw StoreError.invalidMeasurement }
        let stmt = try prepare("UPDATE assessments SET notes=? WHERE id=?"); defer { sqlite3_finalize(stmt) }
        text(stmt,1,clean); text(stmt,2,id.uuidString); try check(sqlite3_step(stmt)); guard sqlite3_changes(connection) == 1 else { throw StoreError.notFound }
    }
    public func deleteMeasurement(id: UUID) throws {
        let stmt = try prepare("DELETE FROM assessments WHERE id=?"); defer { sqlite3_finalize(stmt) }
        text(stmt,1,id.uuidString); try check(sqlite3_step(stmt)); guard sqlite3_changes(connection) == 1 else { throw StoreError.notFound }
    }
}
