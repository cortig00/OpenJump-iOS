import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif

extension SQLiteStore {
    /// Inspects a parsed external document against the current database without
    /// modifying any row. Computes duplicate counts and unique name matches for
    /// athletes and groups.
    public func inspectExternalImport(_ document: ExternalImportDocument) throws -> ExternalImportPreview {
        let existingKeys = try existingAssessmentSessionKeys(document.jumps.map(\.sessionKey))

        var alreadyImportedCount = 0
        var alreadyImportedLoadedCount = 0
        for jump in document.jumps {
            if existingKeys.contains(jump.sessionKey) {
                alreadyImportedCount += 1
                if jump.addedLoadKg != nil {
                    alreadyImportedLoadedCount += 1
                }
            }
        }

        let activeAthletes = try athletes(includeArchived: false)
        var athletesByNormalizedName: [String: [Athlete]] = [:]
        for athlete in activeAthletes {
            let key = SearchText.normalizeForSearch(athlete.name)
            athletesByNormalizedName[key, default: []].append(athlete)
        }
        var suggestedAthleteLinks: [String: UUID] = [:]
        for summary in document.athletes {
            if let matches = athletesByNormalizedName[summary.normalizedKey], matches.count == 1 {
                suggestedAthleteLinks[summary.normalizedKey] = matches[0].id
            }
        }

        let activeGroups = try groups(includeArchived: false)
        var groupIDByNormalizedName: [String: UUID] = [:]
        for group in activeGroups {
            let key = SearchText.normalizeForSearch(group.name)
            if groupIDByNormalizedName[key] == nil {
                groupIDByNormalizedName[key] = group.id
            }
        }
        var existingGroupMatches: [String: UUID] = [:]
        for teamName in document.teamNames {
            let key = SearchText.normalizeForSearch(teamName)
            if let id = groupIDByNormalizedName[key] {
                existingGroupMatches[teamName] = id
            }
        }

        return ExternalImportPreview(
            document: document,
            alreadyImportedCount: alreadyImportedCount,
            alreadyImportedLoadedCount: alreadyImportedLoadedCount,
            suggestedAthleteLinks: suggestedAthleteLinks,
            existingGroupMatches: existingGroupMatches
        )
    }

    /// Commits an external import document in a single atomic transaction.
    /// Existing rows are never overwritten; duplicate session keys and excluded
    /// loaded jumps are filtered out before creating any athlete or group.
    public func executeExternalImport(
        _ document: ExternalImportDocument,
        options: ExternalImportOptions = ExternalImportOptions(),
        now: Date = Date()
    ) throws -> ExternalImportReport {
        guard now.timeIntervalSince1970.isFinite else {
            throw StoreError.invalidMeasurement
        }

        try Self.execute(connection, "BEGIN IMMEDIATE")
        do {
            let existingKeys = try existingAssessmentSessionKeys(document.jumps.map(\.sessionKey))

            var jumpsToImport: [ExternalImportedJump] = []
            jumpsToImport.reserveCapacity(document.jumps.count)
            var jumpsSkippedExisting = 0
            var jumpsSkippedLoaded = 0

            for jump in document.jumps {
                if !options.includeLoadedJumps && jump.addedLoadKg != nil {
                    jumpsSkippedLoaded += 1
                    continue
                }
                if existingKeys.contains(jump.sessionKey) {
                    jumpsSkippedExisting += 1
                    continue
                }
                jumpsToImport.append(jump)
            }

            if jumpsToImport.isEmpty {
                try Self.execute(connection, "COMMIT")
                return ExternalImportReport(
                    source: document.source,
                    athletesCreated: 0,
                    athletesLinked: 0,
                    groupsCreated: 0,
                    membershipsAdded: 0,
                    jumpsImported: 0,
                    jumpsSkippedExisting: jumpsSkippedExisting,
                    jumpsSkippedLoaded: jumpsSkippedLoaded,
                    jumpsSkippedUnsupported: document.skippedUnsupportedProtocolCount,
                    jumpsSkippedInvalid: document.skippedInvalidRowCount,
                    normalizedDropHeightCount: document.normalizedDropHeightCount
                )
            }

            let summaryByKey = Dictionary(uniqueKeysWithValues: document.athletes.map { ($0.normalizedKey, $0) })
            let neededAthleteKeys = Set(jumpsToImport.map(\.normalizedAthleteKey))

            var athleteIDByKey: [String: UUID] = [:]
            var athletesCreated = 0
            var athletesLinked = 0

            for athleteSummary in document.athletes where neededAthleteKeys.contains(athleteSummary.normalizedKey) {
                let target = options.athleteTargets[athleteSummary.normalizedKey] ?? .createNew
                switch target {
                case .existing(let existingID):
                    try requireActiveOwner(existingID)
                    if options.fillMissingAthleteWeight,
                       let weightKg = athleteSummary.latestWeightKg,
                       weightKg.isFinite, weightKg > 0 {
                        let stmt = try prepare("UPDATE athletes SET weight_kg=?, updated_at=? WHERE id=? AND weight_kg IS NULL")
                        defer { sqlite3_finalize(stmt) }
                        sqlite3_bind_double(stmt, 1, weightKg)
                        sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
                        text(stmt, 3, existingID.uuidString)
                        try check(sqlite3_step(stmt))
                    }
                    athleteIDByKey[athleteSummary.normalizedKey] = existingID
                    athletesLinked += 1
                case .createNew:
                    let summary = summaryByKey[athleteSummary.normalizedKey] ?? athleteSummary
                    let athlete = try Athlete(
                        name: summary.displayName,
                        weightKg: summary.latestWeightKg,
                        createdAt: now,
                        updatedAt: now,
                        avatarKey: "avatar_frog_jump"
                    )
                    let stmt = try prepare("INSERT INTO athletes(id,name,weight_kg,height_cm,notes,created_at,updated_at,archived_at,avatar_key) VALUES(?,?,?,?,?,?,?,?,?)")
                    defer { sqlite3_finalize(stmt) }
                    text(stmt, 1, athlete.id.uuidString)
                    text(stmt, 2, athlete.name)
                    optionalDouble(stmt, 3, athlete.weightKg)
                    optionalDouble(stmt, 4, athlete.heightCm)
                    text(stmt, 5, athlete.notes)
                    sqlite3_bind_double(stmt, 6, athlete.createdAt.timeIntervalSince1970)
                    sqlite3_bind_double(stmt, 7, athlete.updatedAt.timeIntervalSince1970)
                    text(stmt, 8, nil)
                    text(stmt, 9, athlete.avatarKey)
                    try check(sqlite3_step(stmt))
                    athleteIDByKey[athleteSummary.normalizedKey] = athlete.id
                    athletesCreated += 1
                }
            }

            var groupsCreated = 0
            var membershipsAdded = 0
            if options.importTeamsAsGroups {
                let neededTeams = Set(jumpsToImport.compactMap(\.teamName))
                if !neededTeams.isEmpty {
                    let activeGroups = try groups(includeArchived: false)
                    var groupIDByNormalizedName: [String: UUID] = [:]
                    for group in activeGroups {
                        let key = SearchText.normalizeForSearch(group.name)
                        if groupIDByNormalizedName[key] == nil {
                            groupIDByNormalizedName[key] = group.id
                        }
                    }

                    var resolvedGroupIDByTeam: [String: UUID] = [:]
                    for teamName in neededTeams.sorted() {
                        let normalizedTeam = SearchText.normalizeForSearch(teamName)
                        if let existingGroupID = groupIDByNormalizedName[normalizedTeam] {
                            resolvedGroupIDByTeam[teamName] = existingGroupID
                        } else {
                            let group = try AthleteGroup(name: teamName, createdAt: now, updatedAt: now)
                            let stmt = try prepare("INSERT INTO athlete_groups(id,name,notes,created_at,updated_at,archived_at) VALUES(?,?,?,?,?,?)")
                            defer { sqlite3_finalize(stmt) }
                            text(stmt, 1, group.id.uuidString)
                            text(stmt, 2, group.name)
                            text(stmt, 3, group.notes)
                            sqlite3_bind_double(stmt, 4, group.createdAt.timeIntervalSince1970)
                            sqlite3_bind_double(stmt, 5, group.updatedAt.timeIntervalSince1970)
                            text(stmt, 6, nil)
                            try check(sqlite3_step(stmt))
                            groupIDByNormalizedName[normalizedTeam] = group.id
                            resolvedGroupIDByTeam[teamName] = group.id
                            groupsCreated += 1
                        }
                    }

                    var membershipPairs: [(UUID, UUID)] = []
                    var seenPairs = Set<String>()
                    for jump in jumpsToImport {
                        guard let teamName = jump.teamName,
                              let groupID = resolvedGroupIDByTeam[teamName],
                              let athleteID = athleteIDByKey[jump.normalizedAthleteKey] else { continue }
                        let pairKey = "\(groupID.uuidString)|\(athleteID.uuidString)"
                        if seenPairs.insert(pairKey).inserted {
                            membershipPairs.append((groupID, athleteID))
                        }
                    }
                    if !membershipPairs.isEmpty {
                        let stmt = try prepare("INSERT OR IGNORE INTO athlete_group_members(group_id,athlete_id) VALUES(?,?)")
                        defer { sqlite3_finalize(stmt) }
                        for (groupID, athleteID) in membershipPairs {
                            sqlite3_reset(stmt)
                            sqlite3_clear_bindings(stmt)
                            text(stmt, 1, groupID.uuidString)
                            text(stmt, 2, athleteID.uuidString)
                            try check(sqlite3_step(stmt))
                            if sqlite3_changes(connection) == 1 {
                                membershipsAdded += 1
                            }
                        }
                    }
                }
            }

            var jumpsImported = 0
            for jump in jumpsToImport {
                guard let ownerID = athleteIDByKey[jump.normalizedAthleteKey] else {
                    throw StoreError.invalidMeasurement
                }
                let notes = ExternalJumpImport.formattedNotes(
                    prefix: options.notePrefix,
                    addedLoadKg: jump.addedLoadKg,
                    stiffnessKNPerM: jump.stiffnessKNPerM
                )
                let measurement = try SavedMeasurement(
                    sessionKey: jump.sessionKey,
                    ownerID: ownerID,
                    protocolKey: jump.protocolKey,
                    side: jump.side,
                    dropHeightCm: jump.dropHeightCm,
                    recordedAt: jump.recordedAt,
                    notes: notes,
                    metrics: jump.metrics
                )
                try insertMeasurementRows(measurement)
                jumpsImported += 1
            }

            try checkForeignKeys()
            try Self.execute(connection, "COMMIT")

            return ExternalImportReport(
                source: document.source,
                athletesCreated: athletesCreated,
                athletesLinked: athletesLinked,
                groupsCreated: groupsCreated,
                membershipsAdded: membershipsAdded,
                jumpsImported: jumpsImported,
                jumpsSkippedExisting: jumpsSkippedExisting,
                jumpsSkippedLoaded: jumpsSkippedLoaded,
                jumpsSkippedUnsupported: document.skippedUnsupportedProtocolCount,
                jumpsSkippedInvalid: document.skippedInvalidRowCount,
                normalizedDropHeightCount: document.normalizedDropHeightCount
            )
        } catch {
            try? Self.execute(connection, "ROLLBACK")
            throw error
        }
    }

    private func existingAssessmentSessionKeys(_ keys: [String]) throws -> Set<String> {
        let unique = Array(Set(keys))
        guard !unique.isEmpty else { return [] }
        var found = Set<String>()
        var start = 0
        while start < unique.count {
            let end = min(start + Self.sqlInChunkSize, unique.count)
            let chunk = unique[start..<end]
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let stmt = try prepare("SELECT session_key FROM assessments WHERE session_key IN (\(placeholders))")
            defer { sqlite3_finalize(stmt) }
            for (offset, key) in chunk.enumerated() {
                text(stmt, Int32(offset + 1), key)
            }
            while true {
                let code = sqlite3_step(stmt)
                if code == SQLITE_DONE { break }
                guard code == SQLITE_ROW else {
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
                }
                if let key = string(stmt, 0) {
                    found.insert(key)
                }
            }
            start = end
        }
        return found
    }
}
