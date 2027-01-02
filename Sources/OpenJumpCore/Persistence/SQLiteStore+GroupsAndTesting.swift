import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif

extension SQLiteStore {
    // MARK: - Athlete groups (Slice 4B)

    func groupRow(_ stmt: OpaquePointer) throws -> AthleteGroup {
        guard let id = string(stmt, 0).flatMap(UUID.init(uuidString:)), let name = string(stmt, 1) else {
            throw StoreError.sqlite("invalid stored group identity")
        }
        return try AthleteGroup(
            id: id, name: name, notes: string(stmt, 2),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3)),
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
            archivedAt: sqlite3_column_type(stmt, 5) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
        )
    }

    func requireGroupExists(_ id: UUID) throws {
        let stmt = try prepare("SELECT 1 FROM athlete_groups WHERE id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, id.uuidString)
        let step = sqlite3_step(stmt)
        guard step == SQLITE_ROW || step == SQLITE_DONE else {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
        guard step == SQLITE_ROW else { throw StoreError.notFound }
    }

    private func insertGroupMembers(groupID: UUID, memberIDs: [UUID]) throws {
        let stmt = try prepare("INSERT INTO athlete_group_members(group_id,athlete_id) VALUES(?,?)")
        defer { sqlite3_finalize(stmt) }
        for memberID in memberIDs {
            sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
            text(stmt, 1, groupID.uuidString); text(stmt, 2, memberID.uuidString)
            try check(sqlite3_step(stmt))
        }
    }

    private static func deduplicated(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    public func createGroup(name: String, notes: String? = nil, memberIDs: [UUID] = [], now: Date = Date()) throws -> AthleteGroup {
        let group = try AthleteGroup(name: name, notes: notes, createdAt: now, updatedAt: now)
        let members = Self.deduplicated(memberIDs)
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            for memberID in members { try requireAthleteExists(memberID) }
            let stmt = try prepare("INSERT INTO athlete_groups(id,name,notes,created_at,updated_at,archived_at) VALUES(?,?,?,?,?,?)")
            defer { sqlite3_finalize(stmt) }
            text(stmt, 1, group.id.uuidString); text(stmt, 2, group.name); text(stmt, 3, group.notes)
            sqlite3_bind_double(stmt, 4, group.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 5, group.updatedAt.timeIntervalSince1970)
            text(stmt, 6, nil)
            try check(sqlite3_step(stmt))
            try insertGroupMembers(groupID: group.id, memberIDs: members)
            try Self.execute(connection, "COMMIT")
            return group
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }

    public func updateGroup(_ group: AthleteGroup, memberIDs: [UUID]? = nil, now: Date = Date()) throws -> AthleteGroup {
        let validated = try AthleteGroup(
            id: group.id, name: group.name, notes: group.notes,
            createdAt: group.createdAt, updatedAt: now, archivedAt: group.archivedAt
        )
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let stmt = try prepare("UPDATE athlete_groups SET name=?,notes=?,updated_at=? WHERE id=?")
            defer { sqlite3_finalize(stmt) }
            text(stmt, 1, validated.name); text(stmt, 2, validated.notes)
            sqlite3_bind_double(stmt, 3, now.timeIntervalSince1970); text(stmt, 4, validated.id.uuidString)
            try check(sqlite3_step(stmt))
            guard sqlite3_changes(connection) == 1 else { throw StoreError.notFound }
            if let memberIDs {
                let members = Self.deduplicated(memberIDs)
                for memberID in members { try requireAthleteExists(memberID) }
                let delete = try prepare("DELETE FROM athlete_group_members WHERE group_id=?")
                defer { sqlite3_finalize(delete) }
                text(delete, 1, validated.id.uuidString)
                try check(sqlite3_step(delete))
                try insertGroupMembers(groupID: validated.id, memberIDs: members)
            }
            try Self.execute(connection, "COMMIT")
            return validated
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }

    public func groups(includeArchived: Bool = false) throws -> [AthleteGroup] {
        let stmt = try prepare("""
            SELECT id,name,notes,created_at,updated_at,archived_at FROM athlete_groups \
            \(includeArchived ? "" : "WHERE archived_at IS NULL") \
            ORDER BY archived_at IS NOT NULL,name COLLATE NOCASE,id
            """)
        defer { sqlite3_finalize(stmt) }
        var result: [AthleteGroup] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            result.append(try groupRow(stmt))
        }
        return result
    }

    public func groupsWithActiveMemberCount(includeArchived: Bool = false) throws -> [AthleteGroupSummary] {
        let stmt = try prepare("""
            SELECT g.id,g.name,g.notes,g.created_at,g.updated_at,g.archived_at, \
            (SELECT COUNT(*) FROM athlete_group_members m JOIN athletes a ON a.id=m.athlete_id \
             WHERE m.group_id=g.id AND a.archived_at IS NULL) \
            FROM athlete_groups g \
            \(includeArchived ? "" : "WHERE g.archived_at IS NULL") \
            ORDER BY g.archived_at IS NOT NULL,g.name COLLATE NOCASE,g.id
            """)
        defer { sqlite3_finalize(stmt) }
        var result: [AthleteGroupSummary] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            result.append(AthleteGroupSummary(
                group: try groupRow(stmt),
                activeMemberCount: Int(sqlite3_column_int(stmt, 6))
            ))
        }
        return result
    }

    public func groupMembers(groupID: UUID, includeArchived: Bool = true) throws -> [Athlete] {
        try requireGroupExists(groupID)
        let stmt = try prepare("""
            SELECT a.id,a.name,a.weight_kg,a.height_cm,a.notes,a.created_at,a.updated_at,a.archived_at,a.avatar_key \
            FROM athlete_group_members m JOIN athletes a ON a.id=m.athlete_id \
            WHERE m.group_id=? \(includeArchived ? "" : "AND a.archived_at IS NULL") \
            ORDER BY a.archived_at IS NOT NULL,a.name COLLATE NOCASE,a.id
            """)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, groupID.uuidString)
        var result: [Athlete] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            result.append(try athleteRow(stmt))
        }
        return result
    }

    public func replaceGroupMembers(groupID: UUID, memberIDs: [UUID]) throws {
        let members = Self.deduplicated(memberIDs)
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            try requireGroupExists(groupID)
            for memberID in members { try requireAthleteExists(memberID) }
            let stmt = try prepare("DELETE FROM athlete_group_members WHERE group_id=?")
            defer { sqlite3_finalize(stmt) }
            text(stmt, 1, groupID.uuidString)
            try check(sqlite3_step(stmt))
            try insertGroupMembers(groupID: groupID, memberIDs: members)
            try Self.execute(connection, "COMMIT")
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }

    /// Removes one membership. Only allowed while the group is active:
    /// a missing or archived group (or a non-member athlete) returns
    /// `false` without writing; a successful removal returns `true`.
    @discardableResult
    public func removeGroupMember(groupID: UUID, athleteID: UUID) throws -> Bool {
        let stmt = try prepare("""
            DELETE FROM athlete_group_members WHERE group_id=? AND athlete_id=? \
            AND group_id IN (SELECT id FROM athlete_groups WHERE archived_at IS NULL)
            """)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, groupID.uuidString); text(stmt, 2, athleteID.uuidString)
        try check(sqlite3_step(stmt))
        return sqlite3_changes(connection) == 1
    }

    public func setGroupArchived(_ id: UUID, archived: Bool, now: Date = Date()) throws {
        guard now.timeIntervalSince1970.isFinite else { throw StoreError.invalidMeasurement }
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let changed: Int
            if archived {
                let stmt = try prepare("UPDATE athlete_groups SET archived_at=?,updated_at=? WHERE id=? AND archived_at IS NULL")
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_double(stmt, 1, now.timeIntervalSince1970)
                sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
                text(stmt, 3, id.uuidString)
                try check(sqlite3_step(stmt))
                changed = Int(sqlite3_changes(connection))
            } else {
                let stmt = try prepare("UPDATE athlete_groups SET archived_at=NULL,updated_at=? WHERE id=?")
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_double(stmt, 1, now.timeIntervalSince1970)
                text(stmt, 2, id.uuidString)
                try check(sqlite3_step(stmt))
                changed = Int(sqlite3_changes(connection))
            }
            guard changed == 1 else { throw StoreError.notFound }
            try Self.execute(connection, "COMMIT")
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }


    // MARK: - Group testing sessions (Slice 6C)

    private func testingSessionRow(_ stmt: OpaquePointer) throws -> TestingSession {
        guard let id = string(stmt, 0).flatMap(UUID.init(uuidString:)),
              let snapshot = string(stmt, 2), let family = string(stmt, 3),
              let protocolRaw = string(stmt, 4), let protocolKey = SavedProtocol(rawValue: protocolRaw),
              let statusRaw = string(stmt, 8), let status = TestingStatus(rawValue: statusRaw) else {
            throw StoreError.sqlite("invalid stored testing session")
        }
        do {
            return try TestingSession(
                id: id,
                groupID: sqlite3_column_type(stmt, 1) == SQLITE_NULL ? nil : string(stmt, 1).flatMap(UUID.init(uuidString:)),
                groupNameSnapshot: snapshot,
                family: family,
                protocolKey: protocolKey,
                side: string(stmt, 5),
                dropHeightCm: sqlite3_column_type(stmt, 6) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 6),
                targetAttempts: Int(sqlite3_column_int(stmt, 7)),
                status: status,
                currentOrdinal: Int(sqlite3_column_int(stmt, 9)),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 10)),
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 11)),
                completedAt: sqlite3_column_type(stmt, 12) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 12))
            )
        } catch {
            throw StoreError.sqlite("invalid stored testing session")
        }
    }

    private func testingSessionRowByID(_ id: UUID) throws -> TestingSession {
        let stmt = try prepare("""
            SELECT id,group_id,group_name_snapshot,family,protocol_key,side,drop_height_cm, \
            target_attempts,status,current_ordinal,created_at,updated_at,completed_at \
            FROM testing_sessions WHERE id=?
            """)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, id.uuidString)
        let step = sqlite3_step(stmt)
        guard step == SQLITE_ROW else {
            if step != SQLITE_DONE { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            throw StoreError.notFound
        }
        return try testingSessionRow(stmt)
    }

    private func testingParticipantRow(_ stmt: OpaquePointer, sessionID: UUID) throws -> TestingParticipant {
        guard let athleteID = string(stmt, 0).flatMap(UUID.init(uuidString:)) else {
            throw StoreError.sqlite("invalid stored testing participant")
        }
        return try TestingParticipant(
            sessionID: sessionID,
            athleteID: athleteID,
            ordinal: Int(sqlite3_column_int(stmt, 1)),
            skippedAt: sqlite3_column_type(stmt, 2) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
        )
    }

    public func createTestingSession(
        groupID: UUID,
        protocolKey: SavedProtocol,
        side: String? = nil,
        dropHeightCm: Double? = nil,
        targetAttempts: Int,
        now: Date = Date()
    ) throws -> TestingSession {
        guard protocolKey != .asymmetry, targetAttempts >= 1,
              now.timeIntervalSince1970.isFinite else {
            throw StoreError.invalidMeasurement
        }
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let groupStmt = try prepare("SELECT name,archived_at FROM athlete_groups WHERE id=?")
            defer { sqlite3_finalize(groupStmt) }
            text(groupStmt, 1, groupID.uuidString)
            let groupStep = sqlite3_step(groupStmt)
            guard groupStep == SQLITE_ROW else {
                if groupStep != SQLITE_DONE { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
                throw StoreError.notFound
            }
            guard let groupName = string(groupStmt, 0) else {
                throw StoreError.sqlite("invalid stored group")
            }
            guard sqlite3_column_type(groupStmt, 1) == SQLITE_NULL else {
                throw StoreError.invalidMeasurement
            }

            // Snapshot of active members at creation time.
            let memberStmt = try prepare("""
                SELECT a.id FROM athlete_group_members m JOIN athletes a ON a.id=m.athlete_id \
                WHERE m.group_id=? AND a.archived_at IS NULL ORDER BY a.name COLLATE NOCASE,a.id
                """)
            defer { sqlite3_finalize(memberStmt) }
            text(memberStmt, 1, groupID.uuidString)
            var memberIDs: [UUID] = []
            while true {
                let code = sqlite3_step(memberStmt)
                if code == SQLITE_DONE { break }
                guard code == SQLITE_ROW, let memberID = string(memberStmt, 0).flatMap(UUID.init(uuidString:)) else {
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                }
                memberIDs.append(memberID)
            }
            guard !memberIDs.isEmpty else { throw StoreError.invalidMeasurement }

            let session = try TestingSession(
                groupID: groupID, groupNameSnapshot: groupName, family: "JUMP",
                protocolKey: protocolKey, side: side, dropHeightCm: dropHeightCm,
                targetAttempts: targetAttempts, status: .active, currentOrdinal: 0,
                createdAt: now, updatedAt: now, completedAt: nil
            )
            let insert = try prepare("""
                INSERT INTO testing_sessions(id,group_id,group_name_snapshot,family,protocol_key,side,drop_height_cm, \
                target_attempts,status,current_ordinal,created_at,updated_at,completed_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
                """)
            defer { sqlite3_finalize(insert) }
            text(insert, 1, session.id.uuidString); text(insert, 2, groupID.uuidString)
            text(insert, 3, session.groupNameSnapshot); text(insert, 4, session.family)
            text(insert, 5, session.protocolKey.rawValue); text(insert, 6, session.side)
            optionalDouble(insert, 7, session.dropHeightCm)
            sqlite3_bind_int(insert, 8, Int32(session.targetAttempts))
            text(insert, 9, session.status.rawValue)
            sqlite3_bind_int(insert, 10, Int32(session.currentOrdinal))
            sqlite3_bind_double(insert, 11, now.timeIntervalSince1970)
            sqlite3_bind_double(insert, 12, now.timeIntervalSince1970)
            text(insert, 13, nil)
            try check(sqlite3_step(insert))

            let participantStmt = try prepare("INSERT INTO testing_participants(session_id,athlete_id,ordinal,skipped_at) VALUES(?,?,?,?)")
            defer { sqlite3_finalize(participantStmt) }
            for (ordinal, athleteID) in memberIDs.enumerated() {
                sqlite3_reset(participantStmt); sqlite3_clear_bindings(participantStmt)
                text(participantStmt, 1, session.id.uuidString)
                text(participantStmt, 2, athleteID.uuidString)
                sqlite3_bind_int(participantStmt, 3, Int32(ordinal))
                text(participantStmt, 4, nil)
                try check(sqlite3_step(participantStmt))
            }
            try Self.execute(connection, "COMMIT")
            return session
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }

    public func testingSessions(activeOnly: Bool = false) throws -> [TestingSession] {
        let stmt = try prepare("""
            SELECT id,group_id,group_name_snapshot,family,protocol_key,side,drop_height_cm, \
            target_attempts,status,current_ordinal,created_at,updated_at,completed_at \
            FROM testing_sessions \(activeOnly ? "WHERE status='ACTIVE'" : "") \
            ORDER BY updated_at DESC,id DESC
            """)
        defer { sqlite3_finalize(stmt) }
        var result: [TestingSession] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            result.append(try testingSessionRow(stmt))
        }
        return result
    }

    public func testingSession(id: UUID) throws -> TestingSession {
        try testingSessionRowByID(id)
    }

    public func testingSessionProgress(sessionID: UUID) throws -> [TestingParticipantProgress] {
        let session = try testingSessionRowByID(sessionID)
        let stmt = try prepare("""
            SELECT p.athlete_id,p.ordinal,p.skipped_at,a.name, \
            (SELECT COUNT(*) FROM testing_session_measurements m JOIN assessments s ON s.id=m.measurement_id \
             WHERE m.session_id=p.session_id AND s.owner_id=p.athlete_id) \
            FROM testing_participants p JOIN athletes a ON a.id=p.athlete_id \
            WHERE p.session_id=? ORDER BY p.ordinal
            """)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, sessionID.uuidString)
        var result: [TestingParticipantProgress] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW, let athleteName = string(stmt, 3) else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            result.append(TestingParticipantProgress(
                participant: try testingParticipantRow(stmt, sessionID: sessionID),
                athleteName: athleteName,
                completedAttempts: Int(sqlite3_column_int(stmt, 4)),
                targetAttempts: session.targetAttempts
            ))
        }
        return result
    }

    public func recordTestingMeasurement(sessionID: UUID, measurementID: UUID) throws {
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let session = try testingSessionRowByID(sessionID)
            guard session.status == .active else { throw StoreError.invalidMeasurement }

            let ownerStmt = try prepare("SELECT owner_id, protocol_key, side, drop_height_cm FROM assessments WHERE id=?")
            defer { sqlite3_finalize(ownerStmt) }
            text(ownerStmt, 1, measurementID.uuidString)
            let ownerStep = sqlite3_step(ownerStmt)
            guard ownerStep == SQLITE_ROW else {
                if ownerStep != SQLITE_DONE { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
                throw StoreError.notFound
            }
            guard let ownerID = string(ownerStmt, 0).flatMap(UUID.init(uuidString:)),
                  let protocolRaw = string(ownerStmt, 1),
                  let protocolKey = SavedProtocol(rawValue: protocolRaw) else {
                throw StoreError.invalidMeasurement
            }
            let measurementSide = string(ownerStmt, 2)
            let measurementDropHeight: Double? = sqlite3_column_type(ownerStmt, 3) == SQLITE_NULL
                ? nil : sqlite3_column_double(ownerStmt, 3)
            guard protocolKey == session.protocolKey,
                  measurementSide == session.side else {
                throw StoreError.invalidMeasurement
            }
            if let expectedDrop = session.dropHeightCm {
                guard let actualDrop = measurementDropHeight,
                      abs(actualDrop - expectedDrop) <= 1e-6 else {
                    throw StoreError.invalidMeasurement
                }
            } else if measurementDropHeight != nil {
                throw StoreError.invalidMeasurement
            }

            let participantStmt = try prepare("SELECT skipped_at FROM testing_participants WHERE session_id=? AND athlete_id=?")
            defer { sqlite3_finalize(participantStmt) }
            text(participantStmt, 1, sessionID.uuidString); text(participantStmt, 2, ownerID.uuidString)
            let participantStep = sqlite3_step(participantStmt)
            guard participantStep == SQLITE_ROW else {
                if participantStep != SQLITE_DONE { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
                throw StoreError.invalidMeasurement
            }
            guard sqlite3_column_type(participantStmt, 0) == SQLITE_NULL else {
                throw StoreError.invalidMeasurement
            }

            let existingStmt = try prepare("SELECT 1 FROM testing_session_measurements WHERE measurement_id=?")
            defer { sqlite3_finalize(existingStmt) }
            text(existingStmt, 1, measurementID.uuidString)
            let existingStep = sqlite3_step(existingStmt)
            guard existingStep == SQLITE_ROW || existingStep == SQLITE_DONE else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            guard existingStep == SQLITE_DONE else { throw StoreError.invalidMeasurement }

            let insert = try prepare("INSERT INTO testing_session_measurements(session_id,measurement_id) VALUES(?,?)")
            defer { sqlite3_finalize(insert) }
            text(insert, 1, sessionID.uuidString); text(insert, 2, measurementID.uuidString)
            try check(sqlite3_step(insert))
            try Self.execute(connection, "COMMIT")
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }

    public func setCurrentTestingOrdinal(sessionID: UUID, ordinal: Int, now: Date = Date()) throws -> Bool {
        guard ordinal >= 0, now.timeIntervalSince1970.isFinite else { return false }
        let stmt = try prepare("""
            UPDATE testing_sessions SET current_ordinal=?,updated_at=? \
            WHERE id=? AND status='ACTIVE' \
            AND EXISTS (SELECT 1 FROM testing_participants WHERE session_id=testing_sessions.id AND ordinal=?)
            """)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(ordinal))
        sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
        text(stmt, 3, sessionID.uuidString)
        sqlite3_bind_int(stmt, 4, Int32(ordinal))
        try check(sqlite3_step(stmt))
        return sqlite3_changes(connection) == 1
    }

    public func nextTestingParticipant(sessionID: UUID, now: Date = Date()) throws -> TestingParticipant? {
        try advanceTestingParticipant(sessionID: sessionID, direction: 1, now: now)
    }

    public func previousTestingParticipant(sessionID: UUID, now: Date = Date()) throws -> TestingParticipant? {
        try advanceTestingParticipant(sessionID: sessionID, direction: -1, now: now)
    }

    private func advanceTestingParticipant(sessionID: UUID, direction: Int, now: Date) throws -> TestingParticipant? {
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let session: TestingSession
            do {
                session = try testingSessionRowByID(sessionID)
            } catch StoreError.notFound {
                try Self.execute(connection, "ROLLBACK")
                return nil
            }
            guard session.status == .active else {
                try Self.execute(connection, "ROLLBACK")
                return nil
            }
            // Ordered candidates with completion counts.
            let progress = try testingSessionProgress(sessionID: sessionID)
            let candidate: TestingParticipantProgress?
            if direction > 0 {
                candidate = progress.first {
                    $0.participant.ordinal > session.currentOrdinal && !$0.isOmitted && !$0.isComplete
                }
            } else {
                candidate = progress.last {
                    $0.participant.ordinal < session.currentOrdinal && !$0.isOmitted
                }
            }
            guard let candidate else {
                try Self.execute(connection, "COMMIT")
                return nil
            }
            let stmt = try prepare("UPDATE testing_sessions SET current_ordinal=?,updated_at=? WHERE id=? AND status='ACTIVE'")
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, Int32(candidate.participant.ordinal))
            sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
            text(stmt, 3, sessionID.uuidString)
            try check(sqlite3_step(stmt))
            try Self.execute(connection, "COMMIT")
            return candidate.participant
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }

    public func skipTestingParticipant(sessionID: UUID, athleteID: UUID, now: Date = Date()) throws -> TestingParticipant? {
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let session: TestingSession
            do {
                session = try testingSessionRowByID(sessionID)
            } catch StoreError.notFound {
                try Self.execute(connection, "ROLLBACK")
                return nil
            }
            guard session.status == .active else {
                try Self.execute(connection, "ROLLBACK")
                return nil
            }
            let stmt = try prepare("UPDATE testing_participants SET skipped_at=? WHERE session_id=? AND athlete_id=?")
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, now.timeIntervalSince1970)
            text(stmt, 2, sessionID.uuidString); text(stmt, 3, athleteID.uuidString)
            try check(sqlite3_step(stmt))
            guard sqlite3_changes(connection) == 1 else {
                try Self.execute(connection, "ROLLBACK")
                return nil
            }
            let participantStmt = try prepare("SELECT athlete_id,ordinal,skipped_at FROM testing_participants WHERE session_id=? AND athlete_id=?")
            defer { sqlite3_finalize(participantStmt) }
            text(participantStmt, 1, sessionID.uuidString); text(participantStmt, 2, athleteID.uuidString)
            guard sqlite3_step(participantStmt) == SQLITE_ROW else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            let skipped = try testingParticipantRow(participantStmt, sessionID: sessionID)

            // Advance current pointer past the skipped ordinal when the
            // skipped participant was current (same transaction). Prefer
            // later pending participants, then wrap to earlier pending ones
            // so the pointer never remains stuck on an omitted athlete.
            if session.currentOrdinal == skipped.ordinal {
                let progress = try testingSessionProgress(sessionID: sessionID)
                let next = progress.first(where: {
                    $0.participant.ordinal > skipped.ordinal && !$0.isOmitted && !$0.isComplete
                }) ?? progress.first(where: {
                    $0.participant.ordinal != skipped.ordinal && !$0.isOmitted && !$0.isComplete
                })
                if let next {
                    let advance = try prepare("UPDATE testing_sessions SET current_ordinal=?,updated_at=? WHERE id=?")
                    defer { sqlite3_finalize(advance) }
                    sqlite3_bind_int(advance, 1, Int32(next.participant.ordinal))
                    sqlite3_bind_double(advance, 2, now.timeIntervalSince1970)
                    text(advance, 3, sessionID.uuidString)
                    try check(sqlite3_step(advance))
                }
            }
            try Self.execute(connection, "COMMIT")
            return skipped
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }

    public func unskipTestingParticipant(sessionID: UUID, athleteID: UUID, now: Date = Date()) throws -> TestingParticipant? {
        guard now.timeIntervalSince1970.isFinite else { return nil }
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let session: TestingSession
            do {
                session = try testingSessionRowByID(sessionID)
            } catch StoreError.notFound {
                try Self.execute(connection, "ROLLBACK")
                return nil
            }
            guard session.status == .active else {
                try Self.execute(connection, "ROLLBACK")
                return nil
            }
            let stmt = try prepare("UPDATE testing_participants SET skipped_at=NULL WHERE session_id=? AND athlete_id=?")
            defer { sqlite3_finalize(stmt) }
            text(stmt, 1, sessionID.uuidString)
            text(stmt, 2, athleteID.uuidString)
            try check(sqlite3_step(stmt))
            guard sqlite3_changes(connection) == 1 else {
                try Self.execute(connection, "ROLLBACK")
                return nil
            }
            let touch = try prepare("UPDATE testing_sessions SET updated_at=? WHERE id=?")
            defer { sqlite3_finalize(touch) }
            sqlite3_bind_double(touch, 1, now.timeIntervalSince1970)
            text(touch, 2, sessionID.uuidString)
            try check(sqlite3_step(touch))
            let participantStmt = try prepare("SELECT athlete_id,ordinal,skipped_at FROM testing_participants WHERE session_id=? AND athlete_id=?")
            defer { sqlite3_finalize(participantStmt) }
            text(participantStmt, 1, sessionID.uuidString)
            text(participantStmt, 2, athleteID.uuidString)
            guard sqlite3_step(participantStmt) == SQLITE_ROW else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            let restored = try testingParticipantRow(participantStmt, sessionID: sessionID)
            try Self.execute(connection, "COMMIT")
            return restored
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }

    @discardableResult
    public func deleteTestingSession(sessionID: UUID) throws -> Bool {
        let stmt = try prepare("DELETE FROM testing_sessions WHERE id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, sessionID.uuidString)
        try check(sqlite3_step(stmt))
        return sqlite3_changes(connection) == 1
    }

    public func testingSessions(groupID: UUID, activeOnly: Bool = false) throws -> [TestingSession] {
        let sql = """
            SELECT id,group_id,group_name_snapshot,family,protocol_key,side,drop_height_cm, \
            target_attempts,status,current_ordinal,created_at,updated_at,completed_at \
            FROM testing_sessions WHERE group_id=? \(activeOnly ? "AND status='ACTIVE'" : "") \
            ORDER BY updated_at DESC,id DESC
            """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, groupID.uuidString)
        var result: [TestingSession] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            result.append(try testingSessionRow(stmt))
        }
        return result
    }

    public func testingSessionSummaries(activeOnly: Bool = false, groupID: UUID? = nil) throws -> [TestingSessionSummary] {
        let sessions: [TestingSession]
        if let groupID {
            sessions = try testingSessions(groupID: groupID, activeOnly: activeOnly)
        } else {
            sessions = try testingSessions(activeOnly: activeOnly)
        }
        return try sessions.map { session in
            let progress = try testingSessionProgress(sessionID: session.id)
            let completed = progress.filter { $0.isComplete && !$0.isOmitted }.count
            let omitted = progress.filter(\.isOmitted).count
            let totalRecorded = progress.reduce(0) { $0 + $1.completedAttempts }
            return TestingSessionSummary(
                session: session,
                participantCount: progress.count,
                completedParticipantCount: completed,
                omittedParticipantCount: omitted,
                recordedMeasurementCount: totalRecorded
            )
        }
    }

    public func testingSessionMeasurements(sessionID: UUID) throws -> [SavedMeasurement] {
        try _ = testingSessionRowByID(sessionID)
        let stmt = try prepare("""
            SELECT a.id FROM testing_session_measurements m \
            JOIN assessments a ON a.id=m.measurement_id \
            WHERE m.session_id=? ORDER BY a.recorded_at ASC, a.id ASC
            """)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, sessionID.uuidString)
        var ids: [UUID] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            if let raw = string(stmt, 0), let id = UUID(uuidString: raw) {
                ids.append(id)
            }
        }
        return try ids.map { try measurementByID($0) }
    }

    /// Evaluates participant completion after recording a measurement and, when
    /// the athlete has reached `targetAttempts`, advances `currentOrdinal` to the
    /// next pending athlete (wrapping around if needed).
    public func advanceTestingAfterRecording(
        sessionID: UUID,
        athleteID: UUID,
        now: Date = Date()
    ) throws -> TestingPostRecordOutcome {
        guard now.timeIntervalSince1970.isFinite else { throw StoreError.invalidMeasurement }
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            var session = try testingSessionRowByID(sessionID)
            let progress = try testingSessionProgress(sessionID: sessionID)
            let recorded = progress.first { $0.participant.athleteID == athleteID }
            let allFinished = progress.allSatisfy { $0.isComplete || $0.isOmitted }
            var nextParticipant: TestingParticipantProgress?
            var advanced = false

            if session.status == .active, let recorded {
                if recorded.isComplete {
                    nextParticipant = progress.first(where: {
                        $0.participant.ordinal > recorded.participant.ordinal && !$0.isOmitted && !$0.isComplete
                    }) ?? progress.first(where: {
                        $0.participant.ordinal != recorded.participant.ordinal && !$0.isOmitted && !$0.isComplete
                    })
                    if let nextParticipant {
                        let stmt = try prepare("UPDATE testing_sessions SET current_ordinal=?,updated_at=? WHERE id=? AND status='ACTIVE'")
                        defer { sqlite3_finalize(stmt) }
                        sqlite3_bind_int(stmt, 1, Int32(nextParticipant.participant.ordinal))
                        sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
                        text(stmt, 3, sessionID.uuidString)
                        try check(sqlite3_step(stmt))
                        session = try testingSessionRowByID(sessionID)
                        advanced = true
                    }
                } else {
                    // Keep pointer synced to the athlete still taking attempts.
                    if session.currentOrdinal != recorded.participant.ordinal && !recorded.isOmitted {
                        let stmt = try prepare("UPDATE testing_sessions SET current_ordinal=?,updated_at=? WHERE id=? AND status='ACTIVE'")
                        defer { sqlite3_finalize(stmt) }
                        sqlite3_bind_int(stmt, 1, Int32(recorded.participant.ordinal))
                        sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
                        text(stmt, 3, sessionID.uuidString)
                        try check(sqlite3_step(stmt))
                        session = try testingSessionRowByID(sessionID)
                    }
                    nextParticipant = recorded
                }
            }
            try Self.execute(connection, "COMMIT")
            return TestingPostRecordOutcome(
                session: session,
                recordedAthleteProgress: recorded,
                nextParticipant: nextParticipant,
                allFinished: allFinished,
                advancedToNextAthlete: advanced
            )
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }

    // MARK: - Athlete-to-Group helpers

    public func groupsForAthlete(athleteID: UUID, includeArchived: Bool = false) throws -> [AthleteGroup] {
        try requireAthleteExists(athleteID)
        let stmt = try prepare("""
            SELECT g.id,g.name,g.notes,g.created_at,g.updated_at,g.archived_at \
            FROM athlete_group_members m JOIN athlete_groups g ON g.id=m.group_id \
            WHERE m.athlete_id=? \(includeArchived ? "" : "AND g.archived_at IS NULL") \
            ORDER BY g.archived_at IS NOT NULL,g.name COLLATE NOCASE,g.id
            """)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, athleteID.uuidString)
        var result: [AthleteGroup] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            result.append(try groupRow(stmt))
        }
        return result
    }

    public func activeGroupsByAthleteID() throws -> [UUID: [AthleteGroup]] {
        let stmt = try prepare("""
            SELECT m.athlete_id,g.id,g.name,g.notes,g.created_at,g.updated_at,g.archived_at \
            FROM athlete_group_members m JOIN athlete_groups g ON g.id=m.group_id \
            WHERE g.archived_at IS NULL \
            ORDER BY g.name COLLATE NOCASE,g.id
            """)
        defer { sqlite3_finalize(stmt) }
        var map: [UUID: [AthleteGroup]] = [:]
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW, let athleteID = string(stmt, 0).flatMap(UUID.init(uuidString:)) else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
            }
            guard let id = string(stmt, 1).flatMap(UUID.init(uuidString:)), let name = string(stmt, 2) else {
                throw StoreError.sqlite("invalid stored group identity")
            }
            let group = try AthleteGroup(
                id: id, name: name, notes: string(stmt, 3),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
                archivedAt: sqlite3_column_type(stmt, 6) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 6))
            )
            map[athleteID, default: []].append(group)
        }
        return map
    }

    /// Replaces only memberships pointing to active (non-archived) groups so
    /// historical archived-group memberships remain untouched.
    public func setGroupsForAthlete(athleteID: UUID, groupIDs: [UUID]) throws {
        let uniqueIDs = Self.deduplicated(groupIDs)
        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            try requireAthleteExists(athleteID)
            for gid in uniqueIDs { try requireGroupExists(gid) }
            let del = try prepare("""
                DELETE FROM athlete_group_members WHERE athlete_id=? \
                AND group_id IN (SELECT id FROM athlete_groups WHERE archived_at IS NULL)
                """)
            defer { sqlite3_finalize(del) }
            text(del, 1, athleteID.uuidString)
            try check(sqlite3_step(del))
            let ins = try prepare("INSERT OR IGNORE INTO athlete_group_members(group_id,athlete_id) VALUES(?,?)")
            defer { sqlite3_finalize(ins) }
            for gid in uniqueIDs {
                sqlite3_reset(ins); sqlite3_clear_bindings(ins)
                text(ins, 1, gid.uuidString)
                text(ins, 2, athleteID.uuidString)
                try check(sqlite3_step(ins))
            }
            try Self.execute(connection, "COMMIT")
        } catch { try? Self.execute(connection, "ROLLBACK"); throw error }
    }

    public func completeTestingSession(sessionID: UUID, now: Date = Date()) throws -> Bool {
        try finishTestingSession(sessionID: sessionID, status: .completed, now: now)
    }

    public func cancelTestingSession(sessionID: UUID, now: Date = Date()) throws -> Bool {
        try finishTestingSession(sessionID: sessionID, status: .cancelled, now: now)
    }

    private func finishTestingSession(sessionID: UUID, status: TestingStatus, now: Date) throws -> Bool {
        guard now.timeIntervalSince1970.isFinite else { return false }
        let stmt = try prepare("""
            UPDATE testing_sessions SET status=?,updated_at=?,completed_at=? \
            WHERE id=? AND status='ACTIVE'
            """)
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, status.rawValue)
        sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
        if status == .completed {
            sqlite3_bind_double(stmt, 3, now.timeIntervalSince1970)
        } else {
            sqlite3_bind_null(stmt, 3)
        }
        text(stmt, 4, sessionID.uuidString)
        try check(sqlite3_step(stmt))
        return sqlite3_changes(connection) == 1
    }

}
