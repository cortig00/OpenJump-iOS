import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif

extension SQLiteStore {
    // MARK: - Horizontal jump storage (Slice 5A)

    /// Saves a calibrated horizontal jump: measurement with DISTANCE_M
    /// (plus optional flight-time / mean-velocity metrics when plausible)
    /// and its calibration + spatial marks, atomically. Idempotent by
    /// sessionKey (owner conflict fails closed, like `save`).
    public func saveHorizontalJump(
        sessionKey: String,
        ownerID: UUID,
        draft: HorizontalJumpDraft,
        recordedAt: Date = Date(),
        notes: String? = nil
    ) throws -> SavedMeasurement {
        let metrics = try Self.horizontalMetrics(draft)
        let measurement = try SavedMeasurement(
            sessionKey: sessionKey, ownerID: ownerID, protocolKey: .horizontal,
            side: nil, dropHeightCm: nil, recordedAt: recordedAt, notes: notes, metrics: metrics
        )

        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let existingID: UUID? = try {
                let prior = try prepare("SELECT id,owner_id FROM assessments WHERE session_key=?")
                defer { sqlite3_finalize(prior) }
                text(prior, 1, measurement.sessionKey)
                let step = sqlite3_step(prior)
                if step == SQLITE_ROW {
                    let rowID = string(prior, 0).flatMap(UUID.init(uuidString:))
                    let existingOwner = string(prior, 1)
                    guard existingOwner == ownerID.uuidString else {
                        throw StoreError.ownerConflict
                    }
                    guard let rowID else {
                        throw StoreError.sqlite("invalid stored measurement identity")
                    }
                    return rowID
                }
                guard step == SQLITE_DONE else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
                return nil
            }()
            if let existingID {
                let stored = try measurementByID(existingID)
                guard stored.protocolKey == .horizontal, stored.metrics == metrics else {
                    throw StoreError.invalidMeasurement
                }
                // Reverse guard: an existing manual/legacy row may not be
                // silently returned as a calibrated save.
                let existingSpatial = try? horizontalSpatialData(measurementID: existingID)
                guard (existingSpatial ?? nil) != nil else {
                    throw StoreError.invalidMeasurement
                }
                try Self.execute(connection, "COMMIT")
                return stored
            }
            try requireActiveOwner(ownerID)
            try insertMeasurementRows(measurement)
            try insertHorizontalRows(draft, measurementID: measurement.id)
            try Self.execute(connection, "COMMIT")
            return measurement
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }

    /// Saves a direct manual tape/mat standing-long-jump distance. Mirrors
    /// Android's `DIRECT_MANUAL_DISTANCE`: one horizontal assessment with a
    /// single `DISTANCE_M` metric and no calibration/spatial rows. The method is
    /// inferred from the absence of spatial data, so no schema migration or
    /// export-format change is needed.
    public func saveManualHorizontalJump(
        sessionKey: String,
        ownerID: UUID,
        distanceMeters: Double,
        recordedAt: Date = Date(),
        notes: String? = nil
    ) throws -> SavedMeasurement {
        guard HorizontalManualDistance.isValid(distanceMeters) else {
            throw StoreError.invalidMeasurement
        }
        let distance = distanceMeters
        let metric = try SavedMetric(key: "DISTANCE_M", unit: "METER", value: distance, ordinal: 0)
        let measurement = try SavedMeasurement(
            sessionKey: sessionKey, ownerID: ownerID, protocolKey: .horizontal,
            side: nil, dropHeightCm: nil, recordedAt: recordedAt, notes: notes,
            metrics: [metric]
        )

        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let existingID: UUID? = try {
                let prior = try prepare("SELECT id,owner_id FROM assessments WHERE session_key=?")
                defer { sqlite3_finalize(prior) }
                text(prior, 1, measurement.sessionKey)
                let step = sqlite3_step(prior)
                if step == SQLITE_ROW {
                    let rowID = string(prior, 0).flatMap(UUID.init(uuidString:))
                    let existingOwner = string(prior, 1)
                    guard existingOwner == ownerID.uuidString else {
                        throw StoreError.ownerConflict
                    }
                    guard let rowID else {
                        throw StoreError.sqlite("invalid stored measurement identity")
                    }
                    return rowID
                }
                guard step == SQLITE_DONE else {
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                }
                return nil
            }()
            if let existingID {
                let stored = try measurementByID(existingID)
                guard stored.protocolKey == .horizontal, stored.metrics == measurement.metrics else {
                    throw StoreError.invalidMeasurement
                }
                // A calibrated row is never silently treated as a manual entry.
                let spatial = try prepare("SELECT 1 FROM assessment_calibrations WHERE assessment_id=? UNION ALL SELECT 1 FROM assessment_spatial_marks WHERE assessment_id=? LIMIT 1")
                defer { sqlite3_finalize(spatial) }
                text(spatial, 1, existingID.uuidString)
                text(spatial, 2, existingID.uuidString)
                let spatialStep = sqlite3_step(spatial)
                guard spatialStep == SQLITE_DONE else {
                    if spatialStep == SQLITE_ROW { throw StoreError.invalidMeasurement }
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                }
                try Self.execute(connection, "COMMIT")
                return stored
            }
            try requireActiveOwner(ownerID)
            try insertMeasurementRows(measurement)
            try Self.execute(connection, "COMMIT")
            return measurement
        } catch {
            try? Self.execute(connection, "ROLLBACK")
            throw error
        }
    }

    static func horizontalMetrics(_ draft: HorizontalJumpDraft) throws -> [SavedMetric] {
        guard draft.validationIssue() == nil else { throw StoreError.invalidMeasurement }
        let distanceM: Double
        do {
            distanceM = try draft.distanceMeters()
        } catch {
            throw StoreError.invalidMeasurement
        }
        var metricValues: [(String, String, Double)] = [("DISTANCE_M", "METER", distanceM)]
        if let flightMs = draft.flightTimeMsOrNull(), flightMs.isFinite {
            metricValues.append(("FLIGHT_TIME_MS", "MILLISECOND", flightMs))
        }
        if let velocity = draft.meanHorizontalVelocityMpsOrNull(), velocity.isFinite {
            metricValues.append(("MEAN_HORIZONTAL_VELOCITY_MPS", "METER_PER_SECOND", velocity))
        }
        return try metricValues.enumerated().map { ordinal, entry in
            try SavedMetric(key: entry.0, unit: entry.1, value: entry.2, ordinal: ordinal)
        }
    }

    /// Repairs spatial rows that an earlier 1.2 build could leave behind when
    /// importing real Android backups (`START_POINT`/`LANDING_HEEL` were not
    /// mapped, so calibration was inserted with zero marks). A calibration
    /// without both marks is deleted first; then marks without calibration are
    /// removed. The resulting row behaves as a metric-only/manual entry and no
    /// longer aborts Apple backup export.
    static func repairOrphanHorizontalSpatialRows(_ db: OpaquePointer) throws {
        let needsRepair = try scalarInt(db, """
            SELECT EXISTS(
                SELECT 1 FROM assessment_calibrations c
                WHERE c.assessment_id IN (
                    SELECT a.id FROM assessments a
                    LEFT JOIN assessment_spatial_marks s ON s.assessment_id = a.id
                    WHERE a.protocol_key = 'HORIZONTAL'
                    GROUP BY a.id
                    HAVING SUM(CASE WHEN s.mark_type = 'TAKEOFF_POINT' THEN 1 ELSE 0 END) = 0
                        OR SUM(CASE WHEN s.mark_type = 'LANDING_POINT' THEN 1 ELSE 0 END) = 0
                )
            ) OR EXISTS(
                SELECT 1 FROM assessment_spatial_marks
                WHERE assessment_id NOT IN (SELECT assessment_id FROM assessment_calibrations)
            )
            """)
        guard needsRepair != 0 else { return }
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, """
                DELETE FROM assessment_calibrations
                WHERE assessment_id IN (
                    SELECT a.id FROM assessments a
                    LEFT JOIN assessment_spatial_marks s ON s.assessment_id = a.id
                    WHERE a.protocol_key = 'HORIZONTAL'
                    GROUP BY a.id
                    HAVING SUM(CASE WHEN s.mark_type = 'TAKEOFF_POINT' THEN 1 ELSE 0 END) = 0
                        OR SUM(CASE WHEN s.mark_type = 'LANDING_POINT' THEN 1 ELSE 0 END) = 0
                )
                """)
            try execute(db, """
                DELETE FROM assessment_spatial_marks
                WHERE assessment_id NOT IN (SELECT assessment_id FROM assessment_calibrations)
                """)
            try execute(db, "COMMIT")
        } catch {
            try? execute(db, "ROLLBACK")
            throw error
        }
    }

    func insertHorizontalRows(_ draft: HorizontalJumpDraft, measurementID: UUID) throws {
        guard let calibration = draft.calibration,
              let pointA = draft.calibrationPointA,
              let pointB = draft.calibrationPointB,
              let startMark = draft.startPoint,
              let landingMark = draft.landingHeel,
              Int32(exactly: calibration.frameIndex) != nil,
              Int32(exactly: startMark.frameIndex) != nil,
              Int32(exactly: landingMark.frameIndex) != nil else {
            throw StoreError.invalidMeasurement
        }
        let savedCalibration = SavedHorizontalCalibration(
            calibration: calibration, pointA: pointA, pointB: pointB
        )

        let calibrationStmt = try prepare("INSERT INTO assessment_calibrations(assessment_id,frame_index,point_a_x,point_a_y,point_b_x,point_b_y,reference_length_m,meters_per_pixel) VALUES(?,?,?,?,?,?,?,?)")
        defer { sqlite3_finalize(calibrationStmt) }
        text(calibrationStmt, 1, measurementID.uuidString)
        sqlite3_bind_int(calibrationStmt, 2, Int32(savedCalibration.frameIndex))
        sqlite3_bind_double(calibrationStmt, 3, savedCalibration.pointA.x)
        sqlite3_bind_double(calibrationStmt, 4, savedCalibration.pointA.y)
        sqlite3_bind_double(calibrationStmt, 5, savedCalibration.pointB.x)
        sqlite3_bind_double(calibrationStmt, 6, savedCalibration.pointB.y)
        sqlite3_bind_double(calibrationStmt, 7, savedCalibration.referenceLengthM)
        sqlite3_bind_double(calibrationStmt, 8, savedCalibration.metersPerPixel)
        try check(sqlite3_step(calibrationStmt))

        let markStmt = try prepare("INSERT INTO assessment_spatial_marks(assessment_id,mark_type,frame_index,pts_us,point_x,point_y) VALUES(?,?,?,?,?,?)")
        defer { sqlite3_finalize(markStmt) }
        for (mark, storedType) in [(startMark, "TAKEOFF_POINT"), (landingMark, "LANDING_POINT")] {
            sqlite3_reset(markStmt); sqlite3_clear_bindings(markStmt)
            text(markStmt, 1, measurementID.uuidString); text(markStmt, 2, storedType)
            sqlite3_bind_int(markStmt, 3, Int32(mark.frameIndex))
            sqlite3_bind_int64(markStmt, 4, mark.ptsUs)
            sqlite3_bind_double(markStmt, 5, mark.point.x)
            sqlite3_bind_double(markStmt, 6, mark.point.y)
            try check(sqlite3_step(markStmt))
        }
    }

    /// Calibration + spatial marks of a horizontal measurement. Returns
    /// nil for missing, non-horizontal or legacy (uncalibrated) rows;
    /// corrupt or incomplete spatial rows fail closed.
    public func horizontalSpatialData(measurementID: UUID) throws -> SavedHorizontalSpatialData? {
        let root = try prepare("SELECT protocol_key FROM assessments WHERE id=?")
        defer { sqlite3_finalize(root) }
        text(root, 1, measurementID.uuidString)
        let rootStep = sqlite3_step(root)
        guard rootStep == SQLITE_ROW else {
            if rootStep != SQLITE_DONE { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            return nil
        }
        guard string(root, 0) == SavedProtocol.horizontal.rawValue else { return nil }

        let calibrationStmt = try prepare("SELECT frame_index,point_a_x,point_a_y,point_b_x,point_b_y,reference_length_m,meters_per_pixel FROM assessment_calibrations WHERE assessment_id=?")
        defer { sqlite3_finalize(calibrationStmt) }
        text(calibrationStmt, 1, measurementID.uuidString)
        let calibrationStep = sqlite3_step(calibrationStmt)
        guard calibrationStep == SQLITE_ROW else {
            if calibrationStep != SQLITE_DONE { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            return nil
        }
        let calibration: SavedHorizontalCalibration
        do {
            calibration = try SavedHorizontalCalibration(
                frameIndex: Int(sqlite3_column_int(calibrationStmt, 0)),
                pointA: ImagePoint(x: sqlite3_column_double(calibrationStmt, 1), y: sqlite3_column_double(calibrationStmt, 2)),
                pointB: ImagePoint(x: sqlite3_column_double(calibrationStmt, 3), y: sqlite3_column_double(calibrationStmt, 4)),
                referenceLengthM: sqlite3_column_double(calibrationStmt, 5),
                metersPerPixel: sqlite3_column_double(calibrationStmt, 6)
            )
        } catch {
            throw StoreError.sqlite("invalid stored horizontal calibration")
        }

        let markStmt = try prepare("SELECT mark_type,frame_index,pts_us,point_x,point_y FROM assessment_spatial_marks WHERE assessment_id=? ORDER BY CASE mark_type WHEN 'TAKEOFF_POINT' THEN 0 ELSE 1 END")
        defer { sqlite3_finalize(markStmt) }
        text(markStmt, 1, measurementID.uuidString)
        var marks: [SavedSpatialMark] = []
        while true {
            let code = sqlite3_step(markStmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW, let rawType = string(markStmt, 0) else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            let type: SpatialMarkType
            switch rawType {
            case "TAKEOFF_POINT": type = .startPoint
            case "LANDING_POINT": type = .landingHeel
            default: throw StoreError.sqlite("invalid stored spatial mark type")
            }
            do {
                marks.append(try SavedSpatialMark(
                    type: type,
                    frameIndex: Int(sqlite3_column_int(markStmt, 1)),
                    ptsUs: sqlite3_column_int64(markStmt, 2),
                    point: ImagePoint(x: sqlite3_column_double(markStmt, 3), y: sqlite3_column_double(markStmt, 4))
                ))
            } catch {
                throw StoreError.sqlite("invalid stored spatial mark")
            }
        }
        guard marks.contains(where: { $0.type == .startPoint }),
              marks.contains(where: { $0.type == .landingHeel }) else {
            throw StoreError.sqlite("incomplete stored horizontal spatial data")
        }
        return SavedHorizontalSpatialData(measurementID: measurementID, calibration: calibration, marks: marks)
    }


    // MARK: - FVP assessments (Slice 8B, schema v7)

    /// Idempotent by `sessionKey`: an existing row with the same owner is
    /// returned unchanged; a different owner throws `ownerConflict`.
    public func saveFvpAssessment(_ a: SavedFvpAssessment) throws -> SavedFvpAssessment {
        try fvpValidateForSave(a)
        guard let ownerID = a.ownerID else { throw FvpInputError("FVP assessment requires an owner") }
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let existing: (id: UUID, owner: UUID?)? = try {
                let existingStmt = try prepare("SELECT id, owner_id FROM fvp_assessments WHERE session_key=?")
                defer { sqlite3_finalize(existingStmt) }
                text(existingStmt, 1, a.sessionKey)
                let step = sqlite3_step(existingStmt)
                if step == SQLITE_ROW {
                    guard let existingIDText = string(existingStmt, 0),
                          let existingID = UUID(uuidString: existingIDText) else {
                        throw StoreError.sqlite("invalid stored fvp assessment id")
                    }
                    let existingOwner = try storedOwner(string(existingStmt, 1))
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
                return try fvpAssessment(id: existing.id)
            }
            try requireActiveOwner(ownerID)
            try insertFvpAssessmentRows(a)
            try Self.execute(connection, "COMMIT")
            return a
        } catch {
            try? Self.execute(connection, "ROLLBACK")
            throw error
        }
    }

    /// Inserts one validated FVP graph inside the caller's transaction.
    func insertFvpAssessmentRows(_ a: SavedFvpAssessment) throws {
        guard let ownerID = a.ownerID else { throw FvpInputError("FVP assessment requires an owner") }
            let stmt = try prepare("""
                INSERT INTO fvp_assessments(id,session_key,owner_id,protocol_key,recorded_at,
                  body_mass_kg,body_mass_source,push_off_mode,push_off_m,push_off_source,
                  push_off_landmark,push_off_landmark_height_cm,push_off_protocol,push_off_measured_at,
                  push_off_crouch_cm,push_off_extended_cm,source_fps,algorithm_version,method_version,
                  notes,f0_n,slope_fv,sfv_ns_per_m,v0_mps,pmax_w,r2,condition_count,
                  v_min_mps,v_max_mps,f_min_n,f_max_n,f0_rel_n_per_kg,pmax_rel_w_per_kg,warnings_csv,
                  acquired_at,acquisition_context_kind,acquisition_context_key,body_mass_measurement,body_mass_measured_at)
                VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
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
            func bindOptDate(_ v: Date?) { bindOptDouble(v?.timeIntervalSince1970) }
            bindText(a.id.uuidString); bindText(a.sessionKey); bindText(ownerID.uuidString)
            bindText(a.fvpProtocol.rawValue); bindDouble(a.recordedAt.timeIntervalSince1970)
            bindDouble(a.bodyMassKg); bindText(a.bodyMassSource.rawValue); bindText(a.pushOffMode.rawValue)
            bindDouble(a.pushOffM); bindText(a.pushOffSource.rawValue)
            bindOptText(a.pushOffLandmark); bindOptDouble(a.pushOffLandmarkHeightCm)
            bindOptText(a.pushOffProtocol); bindOptDate(a.pushOffMeasuredAt)
            bindOptDouble(a.pushOffCrouchCm); bindOptDouble(a.pushOffExtendedCm); bindOptDouble(a.sourceFps)
            bindText(a.algorithmVersion); bindText(a.methodVersion); bindOptText(a.notes)
            bindDouble(a.f0N); bindDouble(a.slopeFv); bindDouble(a.sfvNsPerM)
            bindOptDouble(a.v0Mps); bindOptDouble(a.pmaxW); bindOptDouble(a.r2)
            sqlite3_bind_int(stmt, i, Int32(a.conditionCount)); i += 1
            bindDouble(a.vMinMps); bindDouble(a.vMaxMps); bindDouble(a.fMinN); bindDouble(a.fMaxN)
            bindOptDouble(a.f0RelNPerKg); bindOptDouble(a.pmaxRelWPerKg)
            bindText(a.warnings.map(\.rawValue).joined(separator: ","))
            bindOptDate(a.acquiredAt); bindText(a.acquisitionContextKind); bindOptText(a.acquisitionContextKey)
            bindText(a.bodyMassMeasurement); bindOptDate(a.bodyMassMeasuredAt)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            for condition in a.conditions.sorted(by: { $0.ordinal < $1.ordinal }) {
                let cStmt = try prepare("""
                    INSERT INTO fvp_conditions(id,assessment_id,ordinal,condition_key,added_load_kg,
                      total_mass_kg,push_off_m,selected_height_m,selected_attempt_ordinal,
                      added_load_source,added_load_measured_at) VALUES(?,?,?,?,?,?,?,?,?,?,?)
                    """)
                defer { sqlite3_finalize(cStmt) }
                text(cStmt, 1, condition.id.uuidString); text(cStmt, 2, a.id.uuidString)
                sqlite3_bind_int(cStmt, 3, Int32(condition.ordinal)); text(cStmt, 4, condition.conditionKey)
                sqlite3_bind_double(cStmt, 5, condition.addedLoadKg)
                sqlite3_bind_double(cStmt, 6, condition.totalMassKg)
                sqlite3_bind_double(cStmt, 7, condition.pushOffM)
                sqlite3_bind_double(cStmt, 8, condition.selectedHeightM)
                if let o = condition.selectedAttemptOrdinal { sqlite3_bind_int(cStmt, 9, Int32(o)) } else { sqlite3_bind_null(cStmt, 9) }
                text(cStmt, 10, condition.addedLoadSource)
                if let d = condition.addedLoadMeasuredAt { sqlite3_bind_double(cStmt, 11, d.timeIntervalSince1970) } else { sqlite3_bind_null(cStmt, 11) }
                guard sqlite3_step(cStmt) == SQLITE_DONE else {
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                }
                for attempt in condition.attempts.sorted(by: { $0.ordinal < $1.ordinal }) {
                    let aStmt = try prepare("""
                        INSERT INTO fvp_attempts(id,condition_id,ordinal,height_m,method,flight_time_s,
                          source_fps,source_measurement_id,valid,exclusion_reason,notes)
                        VALUES(?,?,?,?,?,?,?,?,?,?,?)
                        """)
                    defer { sqlite3_finalize(aStmt) }
                    text(aStmt, 1, attempt.id.uuidString); text(aStmt, 2, condition.id.uuidString)
                    sqlite3_bind_int(aStmt, 3, Int32(attempt.ordinal))
                    sqlite3_bind_double(aStmt, 4, attempt.heightM); text(aStmt, 5, attempt.method.rawValue)
                    if let v = attempt.flightTimeS { sqlite3_bind_double(aStmt, 6, v) } else { sqlite3_bind_null(aStmt, 6) }
                    if let v = attempt.sourceFps { sqlite3_bind_double(aStmt, 7, v) } else { sqlite3_bind_null(aStmt, 7) }
                    if let v = attempt.sourceMeasurementID { text(aStmt, 8, v.uuidString) } else { sqlite3_bind_null(aStmt, 8) }
                    sqlite3_bind_int(aStmt, 9, attempt.valid ? 1 : 0)
                    if let v = attempt.exclusionReason { text(aStmt, 10, v) } else { sqlite3_bind_null(aStmt, 10) }
                    if let v = attempt.notes { text(aStmt, 11, v) } else { sqlite3_bind_null(aStmt, 11) }
                    guard sqlite3_step(aStmt) == SQLITE_DONE else {
                        throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                    }
                }
            }
    }

    public func fvpAssessments(
        ownerID: UUID? = nil,
        limit: Int = 100,
        from: Date? = nil,
        before: Date? = nil,
        groupID: UUID? = nil,
        beforeCursor: (date: Date, id: UUID)? = nil
    ) throws -> [SavedFvpAssessment] {
        var sql = """
            SELECT id,session_key,owner_id,protocol_key,recorded_at,body_mass_kg,body_mass_source,
              push_off_mode,push_off_m,push_off_source,push_off_landmark,push_off_landmark_height_cm,
              push_off_protocol,push_off_measured_at,push_off_crouch_cm,push_off_extended_cm,source_fps,
              algorithm_version,method_version,notes,f0_n,slope_fv,sfv_ns_per_m,v0_mps,pmax_w,r2,
              condition_count,v_min_mps,v_max_mps,f_min_n,f_max_n,f0_rel_n_per_kg,pmax_rel_w_per_kg,
              warnings_csv,acquired_at,acquisition_context_kind,acquisition_context_key,
              body_mass_measurement,body_mass_measured_at
            FROM fvp_assessments WHERE 1=1
            """
        var args: [String?] = []
        if let ownerID { sql += " AND owner_id=?"; args.append(ownerID.uuidString) }
        if let groupID {
            sql += " AND EXISTS (SELECT 1 FROM athlete_group_members m WHERE m.group_id=? AND m.athlete_id=fvp_assessments.owner_id)"
            args.append(groupID.uuidString)
        }
        if from != nil { sql += " AND recorded_at >= ?" }
        if before != nil { sql += " AND recorded_at < ?" }
        if beforeCursor != nil { sql += " AND (recorded_at < ? OR (recorded_at = ? AND id < ?))" }
        sql += " ORDER BY recorded_at DESC, id DESC LIMIT ?"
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
        sqlite3_bind_int(stmt, ix, Int32(max(0, limit)))

        var parents: [SavedFvpAssessment] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            parents.append(try parseFvpParentRow(stmt, conditions: []))
        }
        guard !parents.isEmpty else { return [] }

        let conditionsByAssessment = try fetchFvpConditionsBatch(assessmentIDs: parents.map(\.id))
        return parents.map { parent in
            SavedFvpAssessment(
                id: parent.id, sessionKey: parent.sessionKey, ownerID: parent.ownerID,
                fvpProtocol: parent.fvpProtocol, recordedAt: parent.recordedAt,
                bodyMassKg: parent.bodyMassKg, bodyMassSource: parent.bodyMassSource,
                pushOffMode: parent.pushOffMode, pushOffM: parent.pushOffM,
                pushOffSource: parent.pushOffSource, pushOffLandmark: parent.pushOffLandmark,
                pushOffLandmarkHeightCm: parent.pushOffLandmarkHeightCm,
                pushOffProtocol: parent.pushOffProtocol, pushOffMeasuredAt: parent.pushOffMeasuredAt,
                pushOffCrouchCm: parent.pushOffCrouchCm, pushOffExtendedCm: parent.pushOffExtendedCm,
                sourceFps: parent.sourceFps, algorithmVersion: parent.algorithmVersion,
                methodVersion: parent.methodVersion, notes: parent.notes,
                f0N: parent.f0N, slopeFv: parent.slopeFv, sfvNsPerM: parent.sfvNsPerM,
                v0Mps: parent.v0Mps, pmaxW: parent.pmaxW, r2: parent.r2,
                conditionCount: parent.conditionCount,
                vMinMps: parent.vMinMps, vMaxMps: parent.vMaxMps,
                fMinN: parent.fMinN, fMaxN: parent.fMaxN,
                f0RelNPerKg: parent.f0RelNPerKg, pmaxRelWPerKg: parent.pmaxRelWPerKg,
                warnings: parent.warnings, acquiredAt: parent.acquiredAt,
                acquisitionContextKind: parent.acquisitionContextKind,
                acquisitionContextKey: parent.acquisitionContextKey,
                bodyMassMeasurement: parent.bodyMassMeasurement,
                bodyMassMeasuredAt: parent.bodyMassMeasuredAt,
                conditions: conditionsByAssessment[parent.id] ?? []
            )
        }
    }

    private func parseFvpParentRow(_ stmt: OpaquePointer, conditions: [SavedFvpCondition]) throws -> SavedFvpAssessment {
        func colText(_ i: Int32) -> String { string(stmt, i) ?? "" }
        func colOptText(_ i: Int32) -> String? { string(stmt, i) }
        func colDouble(_ i: Int32) -> Double { sqlite3_column_double(stmt, i) }
        func colOptDouble(_ i: Int32) -> Double? {
            sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, i)
        }
        func colDate(_ i: Int32) -> Date { Date(timeIntervalSince1970: colDouble(i)) }
        func colOptDate(_ i: Int32) -> Date? { colOptDouble(i).map { Date(timeIntervalSince1970: $0) } }
        guard let id = string(stmt, 0).flatMap(UUID.init(uuidString:)) else {
            throw StoreError.sqlite("invalid stored fvp assessment id")
        }
        guard let protocolKey = FvpProtocol(rawValue: colText(3)),
              let bodyMassSource = FvpBodyMassSource(rawValue: colText(6)),
              let pushOffMode = FvpPushOffMode(rawValue: colText(7)),
              let pushOffSource = FvpPushOffSource(rawValue: colText(9)) else {
            throw StoreError.sqlite("invalid stored fvp assessment enum")
        }
        let ownerID = try storedOwner(colOptText(2))
        let warningsCsv = colText(33)
        var warnings: [FvpWarning] = []
        if !warningsCsv.isEmpty {
            for raw in warningsCsv.split(separator: ",") {
                guard let warning = FvpWarning(rawValue: String(raw)) else {
                    throw StoreError.sqlite("invalid stored fvp warning")
                }
                warnings.append(warning)
            }
        }
        return SavedFvpAssessment(
            id: id, sessionKey: colText(1),
            ownerID: ownerID,
            fvpProtocol: protocolKey,
            recordedAt: colDate(4), bodyMassKg: colDouble(5),
            bodyMassSource: bodyMassSource,
            pushOffMode: pushOffMode,
            pushOffM: colDouble(8),
            pushOffSource: pushOffSource,
            pushOffLandmark: colOptText(10), pushOffLandmarkHeightCm: colOptDouble(11),
            pushOffProtocol: colOptText(12), pushOffMeasuredAt: colOptDate(13),
            pushOffCrouchCm: colOptDouble(14), pushOffExtendedCm: colOptDouble(15),
            sourceFps: colOptDouble(16), algorithmVersion: colText(17), methodVersion: colText(18),
            notes: colOptText(19), f0N: colDouble(20), slopeFv: colDouble(21), sfvNsPerM: colDouble(22),
            v0Mps: colOptDouble(23), pmaxW: colOptDouble(24), r2: colOptDouble(25),
            conditionCount: Int(sqlite3_column_int(stmt, 26)),
            vMinMps: colDouble(27), vMaxMps: colDouble(28), fMinN: colDouble(29), fMaxN: colDouble(30),
            f0RelNPerKg: colOptDouble(31), pmaxRelWPerKg: colOptDouble(32), warnings: warnings,
            acquiredAt: colOptDate(34), acquisitionContextKind: colText(35),
            acquisitionContextKey: colOptText(36), bodyMassMeasurement: colText(37),
            bodyMassMeasuredAt: colOptDate(38), conditions: conditions
        )
    }

    private func fetchFvpConditionsBatch(assessmentIDs: [UUID]) throws -> [UUID: [SavedFvpCondition]] {
        struct RawCondition {
            let assessmentID: UUID
            let id: UUID
            let ordinal: Int
            let conditionKey: String
            let addedLoadKg: Double
            let totalMassKg: Double
            let pushOffM: Double
            let selectedHeightM: Double
            let selectedAttemptOrdinal: Int?
            let addedLoadSource: String
            let addedLoadMeasuredAt: Date?
        }

        var rawConditions: [RawCondition] = []
        var start = 0
        while start < assessmentIDs.count {
            let end = min(start + Self.sqlInChunkSize, assessmentIDs.count)
            let chunk = assessmentIDs[start..<end]
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let cStmt = try prepare("""
                SELECT assessment_id,id,ordinal,condition_key,added_load_kg,total_mass_kg,push_off_m,selected_height_m,
                  selected_attempt_ordinal,added_load_source,added_load_measured_at
                FROM fvp_conditions WHERE assessment_id IN (\(placeholders)) ORDER BY assessment_id, ordinal ASC
                """)
            defer { sqlite3_finalize(cStmt) }
            for (offset, id) in chunk.enumerated() {
                text(cStmt, Int32(offset + 1), id.uuidString)
            }
            while true {
                let step = sqlite3_step(cStmt)
                if step == SQLITE_DONE { break }
                guard step == SQLITE_ROW else {
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                }
                guard let assessmentID = string(cStmt, 0).flatMap(UUID.init(uuidString:)),
                      let condID = string(cStmt, 1).flatMap(UUID.init(uuidString:)) else {
                    throw StoreError.sqlite("invalid stored fvp condition id")
                }
                rawConditions.append(RawCondition(
                    assessmentID: assessmentID,
                    id: condID,
                    ordinal: Int(sqlite3_column_int(cStmt, 2)),
                    conditionKey: string(cStmt, 3) ?? "",
                    addedLoadKg: sqlite3_column_double(cStmt, 4),
                    totalMassKg: sqlite3_column_double(cStmt, 5),
                    pushOffM: sqlite3_column_double(cStmt, 6),
                    selectedHeightM: sqlite3_column_double(cStmt, 7),
                    selectedAttemptOrdinal: sqlite3_column_type(cStmt, 8) == SQLITE_NULL ? nil : Int(sqlite3_column_int(cStmt, 8)),
                    addedLoadSource: string(cStmt, 9) ?? "",
                    addedLoadMeasuredAt: sqlite3_column_type(cStmt, 10) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(cStmt, 10))
                ))
            }
            start = end
        }
        guard !rawConditions.isEmpty else { return [:] }

        let attemptsByCondition = try fetchFvpAttemptsBatch(conditionIDs: rawConditions.map(\.id))
        var grouped: [UUID: [SavedFvpCondition]] = [:]
        for row in rawConditions {
            grouped[row.assessmentID, default: []].append(SavedFvpCondition(
                id: row.id, ordinal: row.ordinal, conditionKey: row.conditionKey,
                addedLoadKg: row.addedLoadKg, totalMassKg: row.totalMassKg,
                pushOffM: row.pushOffM, selectedHeightM: row.selectedHeightM,
                selectedAttemptOrdinal: row.selectedAttemptOrdinal,
                addedLoadSource: row.addedLoadSource, addedLoadMeasuredAt: row.addedLoadMeasuredAt,
                attempts: attemptsByCondition[row.id] ?? []
            ))
        }
        return grouped
    }

    private func fetchFvpAttemptsBatch(conditionIDs: [UUID]) throws -> [UUID: [SavedFvpAttempt]] {
        var grouped: [UUID: [SavedFvpAttempt]] = [:]
        var start = 0
        while start < conditionIDs.count {
            let end = min(start + Self.sqlInChunkSize, conditionIDs.count)
            let chunk = conditionIDs[start..<end]
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let stmt = try prepare("""
                SELECT condition_id,id,ordinal,height_m,method,flight_time_s,source_fps,source_measurement_id,valid,
                  exclusion_reason,notes FROM fvp_attempts WHERE condition_id IN (\(placeholders)) ORDER BY condition_id, ordinal ASC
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
                func optDouble(_ i: Int32) -> Double? {
                    sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, i)
                }
                guard let conditionID = optText(0).flatMap(UUID.init(uuidString:)),
                      let attemptID = optText(1).flatMap(UUID.init(uuidString:)) else {
                    throw StoreError.sqlite("invalid stored fvp attempt id")
                }
                guard let method = optText(4).flatMap(FvpMeasureMethod.init(rawValue:)) else {
                    throw StoreError.sqlite("invalid stored fvp attempt method")
                }
                let sourceMeasurementID = try storedOwner(optText(7))
                grouped[conditionID, default: []].append(SavedFvpAttempt(
                    id: attemptID,
                    ordinal: Int(sqlite3_column_int(stmt, 2)),
                    heightM: sqlite3_column_double(stmt, 3),
                    method: method,
                    flightTimeS: optDouble(5), sourceFps: optDouble(6),
                    sourceMeasurementID: sourceMeasurementID,
                    valid: sqlite3_column_int(stmt, 8) != 0,
                    exclusionReason: optText(9), notes: optText(10)
                ))
            }
            start = end
        }
        return grouped
    }

    public func fvpAssessment(id: UUID) throws -> SavedFvpAssessment {
        let stmt = try prepare("""
            SELECT id,session_key,owner_id,protocol_key,recorded_at,body_mass_kg,body_mass_source,
              push_off_mode,push_off_m,push_off_source,push_off_landmark,push_off_landmark_height_cm,
              push_off_protocol,push_off_measured_at,push_off_crouch_cm,push_off_extended_cm,source_fps,
              algorithm_version,method_version,notes,f0_n,slope_fv,sfv_ns_per_m,v0_mps,pmax_w,r2,
              condition_count,v_min_mps,v_max_mps,f_min_n,f_max_n,f0_rel_n_per_kg,pmax_rel_w_per_kg,
              warnings_csv,acquired_at,acquisition_context_kind,acquisition_context_key,
              body_mass_measurement,body_mass_measured_at
            FROM fvp_assessments WHERE id=?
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
        func colDate(_ i: Int32) -> Date { Date(timeIntervalSince1970: colDouble(i)) }
        func colOptDate(_ i: Int32) -> Date? { colOptDouble(i).map { Date(timeIntervalSince1970: $0) } }
        guard let storedID = string(stmt, 0).flatMap(UUID.init(uuidString:)) else {
            throw StoreError.sqlite("invalid stored fvp assessment id")
        }
        guard let protocolKey = FvpProtocol(rawValue: colText(3)),
              let bodyMassSource = FvpBodyMassSource(rawValue: colText(6)),
              let pushOffMode = FvpPushOffMode(rawValue: colText(7)),
              let pushOffSource = FvpPushOffSource(rawValue: colText(9)) else {
            throw StoreError.sqlite("invalid stored fvp assessment enum")
        }
        let ownerID = try storedOwner(colOptText(2))
        let warningsCsv = colText(33)
        var warnings: [FvpWarning] = []
        if !warningsCsv.isEmpty {
            for raw in warningsCsv.split(separator: ",") {
                guard let warning = FvpWarning(rawValue: String(raw)) else {
                    throw StoreError.sqlite("invalid stored fvp warning")
                }
                warnings.append(warning)
            }
        }
        var conditions: [SavedFvpCondition] = []
        let cStmt = try prepare("""
            SELECT id,ordinal,condition_key,added_load_kg,total_mass_kg,push_off_m,selected_height_m,
              selected_attempt_ordinal,added_load_source,added_load_measured_at
            FROM fvp_conditions WHERE assessment_id=? ORDER BY ordinal ASC
            """)
        defer { sqlite3_finalize(cStmt) }
        text(cStmt, 1, id.uuidString)
        var conditionRows: [(UUID, Int, String, Double, Double, Double, Double, Int?, String, Date?)] = []
        while true {
            let step = sqlite3_step(cStmt)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            guard let condID = string(cStmt, 0).flatMap(UUID.init(uuidString:)) else {
                throw StoreError.sqlite("invalid stored fvp condition id")
            }
            conditionRows.append((
                condID,
                Int(sqlite3_column_int(cStmt, 1)),
                string(cStmt, 2) ?? "",
                sqlite3_column_double(cStmt, 3), sqlite3_column_double(cStmt, 4),
                sqlite3_column_double(cStmt, 5), sqlite3_column_double(cStmt, 6),
                sqlite3_column_type(cStmt, 7) == SQLITE_NULL ? nil : Int(sqlite3_column_int(cStmt, 7)),
                string(cStmt, 8) ?? "",
                sqlite3_column_type(cStmt, 9) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(cStmt, 9))
            ))
        }
        for row in conditionRows {
            conditions.append(SavedFvpCondition(
                id: row.0, ordinal: row.1, conditionKey: row.2, addedLoadKg: row.3,
                totalMassKg: row.4, pushOffM: row.5, selectedHeightM: row.6,
                selectedAttemptOrdinal: row.7, addedLoadSource: row.8, addedLoadMeasuredAt: row.9,
                attempts: try fvpAttempts(conditionID: row.0)
            ))
        }
        return SavedFvpAssessment(
            id: storedID, sessionKey: colText(1),
            ownerID: ownerID,
            fvpProtocol: protocolKey,
            recordedAt: colDate(4), bodyMassKg: colDouble(5),
            bodyMassSource: bodyMassSource,
            pushOffMode: pushOffMode,
            pushOffM: colDouble(8),
            pushOffSource: pushOffSource,
            pushOffLandmark: colOptText(10), pushOffLandmarkHeightCm: colOptDouble(11),
            pushOffProtocol: colOptText(12), pushOffMeasuredAt: colOptDate(13),
            pushOffCrouchCm: colOptDouble(14), pushOffExtendedCm: colOptDouble(15),
            sourceFps: colOptDouble(16), algorithmVersion: colText(17), methodVersion: colText(18),
            notes: colOptText(19), f0N: colDouble(20), slopeFv: colDouble(21), sfvNsPerM: colDouble(22),
            v0Mps: colOptDouble(23), pmaxW: colOptDouble(24), r2: colOptDouble(25),
            conditionCount: Int(sqlite3_column_int(stmt, 26)),
            vMinMps: colDouble(27), vMaxMps: colDouble(28), fMinN: colDouble(29), fMaxN: colDouble(30),
            f0RelNPerKg: colOptDouble(31), pmaxRelWPerKg: colOptDouble(32), warnings: warnings,
            acquiredAt: colOptDate(34), acquisitionContextKind: colText(35),
            acquisitionContextKey: colOptText(36), bodyMassMeasurement: colText(37),
            bodyMassMeasuredAt: colOptDate(38), conditions: conditions
        )
    }

    private func fvpAttempts(conditionID: UUID) throws -> [SavedFvpAttempt] {
        let stmt = try prepare("""
            SELECT id,ordinal,height_m,method,flight_time_s,source_fps,source_measurement_id,valid,
              exclusion_reason,notes FROM fvp_attempts WHERE condition_id=? ORDER BY ordinal ASC
            """)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, conditionID.uuidString)
        var attempts: [SavedFvpAttempt] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            func optText(_ i: Int32) -> String? { string(stmt, i) }
            func optDouble(_ i: Int32) -> Double? {
                sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, i)
            }
            guard let attemptID = optText(0).flatMap(UUID.init(uuidString:)) else {
                throw StoreError.sqlite("invalid stored fvp attempt id")
            }
            guard let method = optText(3).flatMap(FvpMeasureMethod.init(rawValue:)) else {
                throw StoreError.sqlite("invalid stored fvp attempt method")
            }
            let sourceMeasurementID = try storedOwner(optText(6))
            attempts.append(SavedFvpAttempt(
                id: attemptID,
                ordinal: Int(sqlite3_column_int(stmt, 1)),
                heightM: sqlite3_column_double(stmt, 2),
                method: method,
                flightTimeS: optDouble(4), sourceFps: optDouble(5),
                sourceMeasurementID: sourceMeasurementID,
                valid: sqlite3_column_int(stmt, 7) != 0,
                exclusionReason: optText(8), notes: optText(9)
            ))
        }
        return attempts
    }

    public func deleteFvpAssessment(id: UUID) throws {
        let stmt = try prepare("DELETE FROM fvp_assessments WHERE id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, id.uuidString)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
        if sqlite3_changes(connection) == 0 { throw StoreError.notFound }
    }


}
