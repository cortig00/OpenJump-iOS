import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif

extension SQLiteStore {
    private static let angleTemplateColumns =
        "id,name,base_template_key,landmark_a,landmark_b,landmark_c,setup_note,default_preset,created_at,updated_at,archived_at,template_key"

    private func angleTemplateRow(_ stmt: OpaquePointer) throws -> AngleCustomTemplate {
        guard let idRaw = string(stmt, 0), let id = UUID(uuidString: idRaw),
              let baseRaw = string(stmt, 2),
              let base = AnglePlacementTemplate(rawValue: baseRaw),
              let presetRaw = string(stmt, 7),
              let preset = AngleClinicalPreset(rawValue: presetRaw) else {
            throw StoreError.sqlite("invalid stored angle template")
        }
        guard let name = string(stmt, 1) else { throw StoreError.sqlite("invalid stored angle template name") }
        func optText(_ i: Int32) -> String? {
            sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : string(stmt, i)
        }
        let archived: Date? = sqlite3_column_type(stmt, 10) == SQLITE_NULL
            ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 10))
        do {
            let template = try AngleCustomTemplate(
                id: id, name: name, baseTemplate: base,
                landmarkA: optText(3), landmarkB: optText(4), landmarkC: optText(5),
                setupNote: optText(6), defaultPreset: preset,
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8)),
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9)),
                archivedAt: archived
            )
            guard string(stmt, 11) == template.templateKey else {
                throw StoreError.sqlite("stored angle template key mismatch")
            }
            return template
        } catch let error as StoreError {
            throw error
        } catch {
            throw StoreError.sqlite("invalid stored angle template")
        }
    }

    public func angleTemplates(includeArchived: Bool = false) throws -> [AngleCustomTemplate] {
        let sql = "SELECT \(Self.angleTemplateColumns) FROM angle_templates \(includeArchived ? "" : "WHERE archived_at IS NULL") ORDER BY archived_at IS NOT NULL, name COLLATE NOCASE, id"
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        var result: [AngleCustomTemplate] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
            result.append(try angleTemplateRow(stmt))
        }
        return result
    }

    public func angleTemplate(id: UUID) throws -> AngleCustomTemplate {
        let stmt = try prepare("SELECT \(Self.angleTemplateColumns) FROM angle_templates WHERE id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, id.uuidString)
        let code = sqlite3_step(stmt)
        if code == SQLITE_DONE { throw StoreError.notFound }
        guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
        return try angleTemplateRow(stmt)
    }

    /// Resolves a stored `custom:<uuid>` key (archived included); returns nil
    /// for built-in/free/unknown keys.
    public func angleTemplate(forKey key: String) throws -> AngleCustomTemplate? {
        guard key.hasPrefix(AngleCustomTemplate.keyPrefix) else { return nil }
        let idRaw = String(key.dropFirst(AngleCustomTemplate.keyPrefix.count))
        guard let id = UUID(uuidString: idRaw) else { return nil }
        let stmt = try prepare("SELECT \(Self.angleTemplateColumns) FROM angle_templates WHERE id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, id.uuidString)
        let code = sqlite3_step(stmt)
        if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
        return try angleTemplateRow(stmt)
    }

    @discardableResult
    public func createAngleTemplate(_ template: AngleCustomTemplate) throws -> AngleCustomTemplate {
        guard let base = template.baseTemplate else { throw StoreError.invalidMeasurement }
        let validated = try AngleCustomTemplate(
            id: template.id, name: template.name,
            baseTemplate: base,
            landmarkA: template.landmarkA, landmarkB: template.landmarkB, landmarkC: template.landmarkC,
            setupNote: template.setupNote, defaultPreset: template.defaultPreset,
            createdAt: template.createdAt, updatedAt: template.updatedAt, archivedAt: template.archivedAt
        )
        try Self.execute(connection, "BEGIN IMMEDIATE")
        var txOpen = true
        defer { if txOpen { try? Self.execute(connection, "ROLLBACK") } }
        let countStmt = try prepare("SELECT COUNT(*) FROM angle_templates")
        defer { sqlite3_finalize(countStmt) }
        guard sqlite3_step(countStmt) == SQLITE_ROW else {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
        guard sqlite3_column_int64(countStmt, 0) < Int64(AngleCustomTemplate.maxTemplates) else {
            throw StoreError.invalidMeasurement
        }
        let stmt = try prepare("INSERT INTO angle_templates(id,template_key,name,base_template_key,landmark_a,landmark_b,landmark_c,setup_note,default_preset,created_at,updated_at,archived_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, validated.id.uuidString)
        text(stmt, 2, validated.templateKey)
        text(stmt, 3, validated.name)
        text(stmt, 4, validated.baseTemplateKey)
        text(stmt, 5, validated.landmarkA)
        text(stmt, 6, validated.landmarkB)
        text(stmt, 7, validated.landmarkC)
        text(stmt, 8, validated.setupNote)
        text(stmt, 9, validated.defaultPreset.rawValue)
        sqlite3_bind_double(stmt, 10, validated.createdAt.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 11, validated.updatedAt.timeIntervalSince1970)
        if let archived = validated.archivedAt { sqlite3_bind_double(stmt, 12, archived.timeIntervalSince1970) } else { sqlite3_bind_null(stmt, 12) }
        do { try check(sqlite3_step(stmt)) } catch {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection)))
        }
        try Self.execute(connection, "COMMIT")
        txOpen = false
        return validated
    }

    @discardableResult
    public func updateAngleTemplate(_ template: AngleCustomTemplate) throws -> AngleCustomTemplate {
        guard let base = template.baseTemplate else { throw StoreError.invalidMeasurement }
        let validated = try AngleCustomTemplate(
            id: template.id, name: template.name, baseTemplate: base,
            landmarkA: template.landmarkA, landmarkB: template.landmarkB, landmarkC: template.landmarkC,
            setupNote: template.setupNote, defaultPreset: template.defaultPreset,
            createdAt: template.createdAt, updatedAt: template.updatedAt, archivedAt: template.archivedAt
        )
        let stmt = try prepare("UPDATE angle_templates SET name=?,base_template_key=?,landmark_a=?,landmark_b=?,landmark_c=?,setup_note=?,default_preset=?,updated_at=?,archived_at=? WHERE id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, validated.name)
        text(stmt, 2, validated.baseTemplateKey)
        text(stmt, 3, validated.landmarkA)
        text(stmt, 4, validated.landmarkB)
        text(stmt, 5, validated.landmarkC)
        text(stmt, 6, validated.setupNote)
        text(stmt, 7, validated.defaultPreset.rawValue)
        sqlite3_bind_double(stmt, 8, validated.updatedAt.timeIntervalSince1970)
        if let archived = validated.archivedAt { sqlite3_bind_double(stmt, 9, archived.timeIntervalSince1970) } else { sqlite3_bind_null(stmt, 9) }
        text(stmt, 10, validated.id.uuidString)
        try check(sqlite3_step(stmt))
        guard sqlite3_changes(connection) == 1 else { throw StoreError.notFound }
        return validated
    }

    @discardableResult
    public func setAngleTemplateArchived(id: UUID, archived: Bool) throws -> AngleCustomTemplate {
        try Self.execute(connection, "BEGIN IMMEDIATE")
        var txOpen = true
        defer { if txOpen { try? Self.execute(connection, "ROLLBACK") } }
        let existing = try angleTemplate(id: id)
        guard (existing.archivedAt != nil) != archived else {
            try Self.execute(connection, "COMMIT")
            txOpen = false
            return existing
        }
        let updated = try AngleCustomTemplate(
            id: existing.id, name: existing.name,
            baseTemplate: existing.baseTemplate ?? .free,
            landmarkA: existing.landmarkA, landmarkB: existing.landmarkB,
            landmarkC: existing.landmarkC, setupNote: existing.setupNote,
            defaultPreset: existing.defaultPreset, createdAt: existing.createdAt,
            updatedAt: Date(), archivedAt: archived ? Date() : nil
        )
        let saved = try updateAngleTemplate(updated)
        try Self.execute(connection, "COMMIT")
        txOpen = false
        return saved
    }

    /// Deletes only an unreferenced template. Returns false (no delete) when
    /// any saved angle analysis still references `custom:<uuid>`; archived or
    /// active saved rows both protect it so historical titles remain resolvable.
    @discardableResult
    public func deleteAngleTemplate(id: UUID) throws -> Bool {
        try Self.execute(connection, "BEGIN IMMEDIATE")
        var txOpen = true
        defer { if txOpen { try? Self.execute(connection, "ROLLBACK") } }
        let existing = try angleTemplate(id: id)
        let ref = try prepare("SELECT 1 FROM angle_analyses WHERE placement_template_key=? LIMIT 1")
        defer { sqlite3_finalize(ref) }
        text(ref, 1, existing.templateKey)
        let code = sqlite3_step(ref)
        if code == SQLITE_ROW {
            try Self.execute(connection, "COMMIT")
            txOpen = false
            return false
        }
        guard code == SQLITE_DONE else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
        let stmt = try prepare("DELETE FROM angle_templates WHERE id=?")
        defer { sqlite3_finalize(stmt) }
        text(stmt, 1, id.uuidString)
        try check(sqlite3_step(stmt))
        guard sqlite3_changes(connection) == 1 else { throw StoreError.notFound }
        try Self.execute(connection, "COMMIT")
        txOpen = false
        return true
    }
}
