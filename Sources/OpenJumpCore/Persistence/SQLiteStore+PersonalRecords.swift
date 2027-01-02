import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif

extension SQLiteStore {
    /// Maximum eligible primary metric value recorded strictly before the
    /// candidate in `PersonalRecords.calculate` order (date, then UUID string)
    /// for the same athlete and eligible series (protocol, unilateral side,
    /// drop-jump height), or nil when no earlier eligible row exists.
    ///
    /// Single SQL aggregate over `assessments`/`attempt_metrics`: no history
    /// pagination, no truncation, and no N+1 metric decoding. Eligibility
    /// mirrors `PersonalRecords.eligiblePrimary` (expected primary key/unit,
    /// positive finite value, side/drop rules); metric values are never
    /// recomputed. `side`/`dropHeightCm` are the candidate's normalized series
    /// fields. Throws only on database errors.
    public func previousEligiblePrimaryBest(
        ownerID: UUID,
        protocolKey: SavedProtocol,
        side: String?,
        dropHeightCm: Double?,
        beforeDate: Date,
        beforeID: UUID? = nil
    ) throws -> Double? {
        guard beforeDate.timeIntervalSince1970.isFinite,
              let expected = PersonalRecords.expectedPrimaryMetric(for: protocolKey) else {
            return nil
        }
        enum Bind {
            case text(String)
            case double(Double)
        }
        // Mirror ProtocolPresentation.primaryMetric + eligiblePrimary exactly:
        // - HEIGHT_CM / RSI: the expected key (case-insensitive) is preferred
        //   over all others; among duplicate spellings the lowest ordinal wins.
        // - DISTANCE_M (horizontal): HEIGHT_CM/JUMP_HEIGHT are preferred first,
        //   so any row carrying them is ineligible; otherwise the lowest-ordinal
        //   metric must be DISTANCE_M.
        let primaryPredicate: String
        var primaryKeyBinds: [String]
        switch expected.key {
        case "HEIGHT_CM", "RSI":
            primaryPredicate = """
                UPPER(m.metric_key) = ? AND m.ordinal = (
                    SELECT MIN(m2.ordinal) FROM attempt_metrics m2
                    WHERE m2.assessment_id = a.id AND UPPER(m2.metric_key) = ?
                )
                """
            primaryKeyBinds = [expected.key, expected.key]
        case "DISTANCE_M":
            primaryPredicate = """
                UPPER(m.metric_key) = ? AND m.ordinal = (
                    SELECT MIN(m2.ordinal) FROM attempt_metrics m2
                    WHERE m2.assessment_id = a.id
                ) AND NOT EXISTS (
                    SELECT 1 FROM attempt_metrics h
                    WHERE h.assessment_id = a.id
                      AND UPPER(h.metric_key) IN ('HEIGHT_CM', 'JUMP_HEIGHT')
                )
                """
            primaryKeyBinds = [expected.key]
        default:
            primaryPredicate = "UPPER(m.metric_key) = ?"
            primaryKeyBinds = [expected.key]
        }
        var clauses = [
            "a.owner_id = ?",
            "a.protocol_key = ?"
        ]
        var binds: [Bind] = [
            .text(ownerID.uuidString),
            .text(protocolKey.rawValue)
        ]
        if let beforeID {
            clauses.append("a.id <> ?")
            clauses.append("(a.recorded_at < ? OR (a.recorded_at = ? AND a.id < ?))")
            binds.append(.text(beforeID.uuidString))
            binds.append(.double(beforeDate.timeIntervalSince1970))
            binds.append(.double(beforeDate.timeIntervalSince1970))
            binds.append(.text(beforeID.uuidString))
        } else {
            // Unsaved preview: compare against every saved row at or before the candidate date.
            clauses.append("a.recorded_at <= ?")
            binds.append(.double(beforeDate.timeIntervalSince1970))
        }
        clauses.append(primaryPredicate)
        clauses.append("m.unit = ?")
        clauses.append("m.value > 0")
        clauses.append("m.value <= 1e308")
        binds.append(contentsOf: primaryKeyBinds.map(Bind.text))
        binds.append(.text(expected.unit))
        switch protocolKey {
        case .unilateral:
            guard let side, side == "LEFT" || side == "RIGHT" else { return nil }
            clauses.append("a.side = ?")
            binds.append(.text(side))
        case .dropJump:
            guard let dropHeightCm, dropHeightCm.isFinite, dropHeightCm > 0 else { return nil }
            clauses.append("a.side IS NULL")
            clauses.append("a.drop_height_cm = ?")
            binds.append(.double(dropHeightCm))
        default:
            clauses.append("a.side IS NULL")
        }
        let sql = """
            SELECT MAX(m.value) FROM assessments a
            JOIN attempt_metrics m ON m.assessment_id = a.id
            WHERE \(clauses.joined(separator: " AND "))
            """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        for (offset, bind) in binds.enumerated() {
            let index = Int32(offset + 1)
            switch bind {
            case .text(let value):
                sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
            case .double(let value):
                sqlite3_bind_double(stmt, index, value)
            }
        }
        switch sqlite3_step(stmt) {
        case SQLITE_ROW:
            guard sqlite3_column_type(stmt, 0) != SQLITE_NULL else { return nil }
            let best = sqlite3_column_double(stmt, 0)
            guard best.isFinite, best > 0 else { return nil }
            return best
        case SQLITE_DONE:
            return nil
        default:
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
    }
}
