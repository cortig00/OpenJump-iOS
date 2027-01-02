import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif

/// Consistent read-only snapshot for an athlete PDF report. All queries run
/// synchronously on the store actor so one generation sees one database state.
public struct AthleteReportSnapshot: Sendable {
    public let athlete: Athlete
    public let generatedAt: Date
    public let from: Date?
    public let before: Date?
    public let totalMeasurementCount: Int
    public let totalMobilityCount: Int
    public let totalAngleCount: Int
    public let totalFVPCount: Int
    public let totalEncoderCount: Int
    public let bestMcvEncoderCount: Int
    public let measurements: [SavedMeasurement]
    public let mobility: [SavedMobilityEvaluation]
    public let angles: [SavedAngleAnalysis]
    public let fvp: [SavedFvpAssessment]
    public let encoderRecords: [EncoderComparisonRecord]

    public init(
        athlete: Athlete,
        generatedAt: Date,
        from: Date?,
        before: Date?,
        totalMeasurementCount: Int,
        totalMobilityCount: Int,
        totalAngleCount: Int,
        totalFVPCount: Int,
        totalEncoderCount: Int,
        bestMcvEncoderCount: Int,
        measurements: [SavedMeasurement],
        mobility: [SavedMobilityEvaluation],
        angles: [SavedAngleAnalysis],
        fvp: [SavedFvpAssessment],
        encoderRecords: [EncoderComparisonRecord]
    ) {
        self.athlete = athlete
        self.generatedAt = generatedAt
        self.from = from
        self.before = before
        self.totalMeasurementCount = totalMeasurementCount
        self.totalMobilityCount = totalMobilityCount
        self.totalAngleCount = totalAngleCount
        self.totalFVPCount = totalFVPCount
        self.totalEncoderCount = totalEncoderCount
        self.bestMcvEncoderCount = bestMcvEncoderCount
        self.measurements = measurements
        self.mobility = mobility
        self.angles = angles
        self.fvp = fvp
        self.encoderRecords = encoderRecords
    }
}

extension SQLiteStore {
    /// Read-only snapshot for an athlete report. `from`/`before` form the same
    /// half-open `[from, before)` interval used by history. Lists are capped by
    /// `limits`; totals are full counts within the period so the report can say
    /// honestly when it shows only the latest N of M.
    public func athleteReportSnapshot(
        ownerID: UUID,
        from: Date? = nil,
        before: Date? = nil,
        generatedAt: Date = Date(),
        limits: ReportLimits = .standard
    ) throws -> AthleteReportSnapshot {
        if let from { guard from.timeIntervalSince1970.isFinite else { throw StoreError.invalidPageToken } }
        if let before { guard before.timeIntervalSince1970.isFinite else { throw StoreError.invalidPageToken } }
        if let from, let before, from >= before { throw StoreError.invalidPageToken }
        guard generatedAt.timeIntervalSince1970.isFinite else { throw StoreError.invalidMeasurement }

        try Self.execute(connection, "BEGIN DEFERRED")
        var txOpen = true
        defer { if txOpen { try? Self.execute(connection, "ROLLBACK") } }

        let roster = try athletes(includeArchived: true)
        guard let athlete = roster.first(where: { $0.id == ownerID }) else {
            throw StoreError.notFound
        }

        let measurementLimit = min(max(limits.maxMeasurements, 1), 200)
        let page = try history(
            ownerID: ownerID,
            limit: measurementLimit,
            recordedFrom: from,
            recordedBefore: before
        )
        let totalMeasurements = try reportCount(
            table: "assessments", dateColumn: "recorded_at",
            ownerID: ownerID, from: from, before: before
        )

        let maxMobility = max(1, limits.maxMobility)
        let maxAngles = max(1, limits.maxAngles)
        let maxFVP = max(1, limits.maxFVP)
        let maxEncoder = max(1, limits.maxEncoder)
        let fetchLimit = min(max(maxMobility, maxAngles, maxFVP) * 8, 400)
        // Date bounds are applied in SQL so rows at/after `before` cannot crowd
        // out in-period rows under the fetch cap.
        let mobilityAll = try mobilityEvaluations(
            ownerID: ownerID, limit: fetchLimit, from: from, before: before
        )
        let totalMobility = try reportCount(
            table: "mobility_evaluations", dateColumn: "created_at",
            ownerID: ownerID, from: from, before: before
        )
        let anglesAll = try angleAnalyses(
            ownerID: ownerID, limit: fetchLimit, from: from, before: before
        )
        let totalAngles = try reportCount(
            table: "angle_analyses", dateColumn: "created_at",
            ownerID: ownerID, from: from, before: before
        )
        let fvpAll = try fvpAssessments(
            ownerID: ownerID, limit: fetchLimit, from: from, before: before
        )
        let totalFVP = try reportCount(
            table: "fvp_assessments", dateColumn: "recorded_at",
            ownerID: ownerID, from: from, before: before
        )
        let totalEncoderSessions = try reportCount(
            table: "encoder_sessions", dateColumn: "recorded_at",
            ownerID: ownerID, from: from, before: before
        )
        let bestMcvEncoderSessions = try reportCount(
            table: "encoder_sessions", dateColumn: "recorded_at",
            ownerID: ownerID, from: from, before: before,
            extraWhere: "best_mcv IS NOT NULL"
        )
        let encoderAll = try reportEncoderRecords(
            ownerID: ownerID, from: from, before: before, limit: maxEncoder
        )

        try Self.execute(connection, "COMMIT")
        txOpen = false
        return AthleteReportSnapshot(
            athlete: athlete,
            generatedAt: generatedAt,
            from: from,
            before: before,
            totalMeasurementCount: totalMeasurements,
            totalMobilityCount: totalMobility,
            totalAngleCount: totalAngles,
            totalFVPCount: totalFVP,
            totalEncoderCount: totalEncoderSessions,
            bestMcvEncoderCount: bestMcvEncoderSessions,
            measurements: page.items,
            mobility: Array(mobilityAll.prefix(maxMobility)),
            angles: Array(anglesAll.prefix(maxAngles)),
            fvp: Array(fvpAll.prefix(maxFVP)),
            encoderRecords: encoderAll
        )
    }

    /// Bounded projection of saved encoder sessions that have a best MCV,
    /// newest first. Used by the athlete report; the full comparison projection
    /// stays `encoderComparisonRecords` for the existing comparison UI.
    private func reportEncoderRecords(
        ownerID: UUID,
        from: Date?,
        before: Date?,
        limit: Int
    ) throws -> [EncoderComparisonRecord] {
        var sql = """
            SELECT id, exercise, load_kg, best_mcv, recorded_at
            FROM encoder_sessions
            WHERE owner_id=? AND best_mcv IS NOT NULL
            """
        if from != nil { sql += " AND recorded_at >= ?" }
        if before != nil { sql += " AND recorded_at < ?" }
        sql += " ORDER BY recorded_at DESC, id DESC LIMIT ?"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        var ix: Int32 = 1
        text(stmt, ix, ownerID.uuidString); ix += 1
        if let from { sqlite3_bind_double(stmt, ix, from.timeIntervalSince1970); ix += 1 }
        if let before { sqlite3_bind_double(stmt, ix, before.timeIntervalSince1970); ix += 1 }
        sqlite3_bind_int(stmt, ix, Int32(max(1, limit)))
        var records: [EncoderComparisonRecord] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            guard let id = string(stmt, 0).flatMap(UUID.init(uuidString:)),
                  let exercise = string(stmt, 1).flatMap(EncoderExercise.init(rawValue:)) else {
                throw StoreError.sqlite("invalid stored encoder report identity")
            }
            records.append(EncoderComparisonRecord(
                sessionID: id,
                exercise: exercise,
                loadKg: sqlite3_column_double(stmt, 2),
                bestMcvMps: sqlite3_column_double(stmt, 3),
                date: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
            ))
        }
        return records
    }

    private func reportCount(
        table: String,
        dateColumn: String,
        ownerID: UUID,
        from: Date?,
        before: Date?,
        extraWhere: String? = nil
    ) throws -> Int {
        // Table/column names are fixed literals from this file, never user input.
        let sql = "SELECT COUNT(*) FROM \(table) WHERE owner_id=?"
            + (extraWhere.map { " AND \($0)" } ?? "")
            + (from != nil ? " AND \(dateColumn) >= ?" : "")
            + (before != nil ? " AND \(dateColumn) < ?" : "")
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, ownerID.uuidString)
        var index: Int32 = 2
        if let from { sqlite3_bind_double(stmt, index, from.timeIntervalSince1970); index += 1 }
        if let before { sqlite3_bind_double(stmt, index, before.timeIntervalSince1970) }
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
        return Int(sqlite3_column_int64(stmt, 0))
    }
}
