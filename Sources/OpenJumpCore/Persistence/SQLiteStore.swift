import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif

let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public actor SQLiteStore {
    private var db: OpaquePointer?
    public let databaseURL: URL
    static let schemaVersion = 10

    public init(databaseURL: URL? = nil) throws {
        let url: URL
        if let databaseURL { url = databaseURL }
        else {
            let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: true)
            let directory = root.appendingPathComponent("OpenJump", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            #if canImport(Darwin)
            var backupExcludedDirectory = directory
            var resourceValues = URLResourceValues()
            resourceValues.isExcludedFromBackup = true
            try backupExcludedDirectory.setResourceValues(resourceValues)
            #endif
            url = directory.appendingPathComponent("openjump.sqlite")
        }
        self.databaseURL = url
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard result == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unable to open database"
            if let handle { sqlite3_close(handle) }
            throw StoreError.sqlite(message)
        }
        db = handle
        do {
            try Self.execute(handle, "PRAGMA busy_timeout = 2500")
            try Self.execute(handle, "PRAGMA foreign_keys = ON")
            _ = try? Self.execute(handle, "PRAGMA journal_mode = WAL")
            try Self.execute(handle, "PRAGMA synchronous = NORMAL")
            try Self.execute(handle, "PRAGMA temp_store = MEMORY")
            try Self.execute(handle, "PRAGMA cache_size = -8000")
            try registerOpenJumpSQLiteFunctions(handle)
            let version = try Self.scalarInt(handle, "PRAGMA user_version")
            guard (0...Self.schemaVersion).contains(version) else { throw StoreError.unsupportedSchema(version) }
            if version == 0 {
                try Self.migrate(handle)
                try Self.migrateTemporalSchema(handle)
                try Self.migrateCameraSource(handle)
                try Self.migrateV5(handle)
                try Self.migrateV6(handle)
                try Self.migrateV7(handle)
                try Self.migrateV8(handle)
                try Self.migrateV9(handle)
                try Self.migrateV10(handle)
            } else if version == 1 {
                try Self.migrateAvatarKey(handle)
                try Self.migrateTemporalSchema(handle)
                try Self.migrateCameraSource(handle)
                try Self.migrateV5(handle)
                try Self.migrateV6(handle)
                try Self.migrateV7(handle)
                try Self.migrateV8(handle)
                try Self.migrateV9(handle)
                try Self.migrateV10(handle)
            } else if version == 2 {
                try Self.migrateTemporalSchema(handle)
                try Self.migrateCameraSource(handle)
                try Self.migrateV5(handle)
                try Self.migrateV6(handle)
                try Self.migrateV7(handle)
                try Self.migrateV8(handle)
                try Self.migrateV9(handle)
                try Self.migrateV10(handle)
            } else if version == 3 {
                try Self.migrateCameraSource(handle)
                try Self.migrateV5(handle)
                try Self.migrateV6(handle)
                try Self.migrateV7(handle)
                try Self.migrateV8(handle)
                try Self.migrateV9(handle)
                try Self.migrateV10(handle)
            } else if version == 4 {
                try Self.migrateV5(handle)
                try Self.migrateV6(handle)
                try Self.migrateV7(handle)
                try Self.migrateV8(handle)
                try Self.migrateV9(handle)
                try Self.migrateV10(handle)
            } else if version == 5 {
                try Self.migrateV6(handle)
                try Self.migrateV7(handle)
                try Self.migrateV8(handle)
                try Self.migrateV9(handle)
                try Self.migrateV10(handle)
            } else if version == 6 {
                try Self.migrateV7(handle)
                try Self.migrateV8(handle)
                try Self.migrateV9(handle)
                try Self.migrateV10(handle)
            } else if version == 7 {
                try Self.migrateV8(handle)
                try Self.migrateV9(handle)
                try Self.migrateV10(handle)
            } else if version == 8 {
                try Self.migrateV9(handle)
                try Self.migrateV10(handle)
            } else if version == 9 {
                try Self.migrateV10(handle)
            }
            try Self.ensurePerformanceIndexes(handle)
            // Idempotent repair for rows written by earlier 1.2 builds that
            // imported Android horizontal calibration without mapped marks.
            try Self.repairOrphanHorizontalSpatialRows(handle)
        } catch { sqlite3_close(handle); db = nil; throw error }
    }

    deinit {
        if let db {
            _ = sqlite3_exec(db, "PRAGMA optimize", nil, nil, nil)
            sqlite3_close(db)
        }
    }
    var connection: OpaquePointer { guard let db else { fatalError("Closed SQLiteStore") }; return db }
    static let sqlInChunkSize = 400


    static func execute(_ db: OpaquePointer, _ sql: String) throws {
        var message: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &message) == SQLITE_OK else {
            let text = message.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(message); throw StoreError.sqlite(text)
        }
    }
    static func scalarInt(_ db: OpaquePointer, _ sql: String) throws -> Int {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(db))) }
        return Int(sqlite3_column_int(stmt, 0))
    }
    func check(_ code: Int32) throws {
        guard code == SQLITE_OK || code == SQLITE_DONE || code == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
    }
    func prepare(_ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(connection))) }
        return stmt
    }
    func text(_ stmt: OpaquePointer, _ index: Int32, _ value: String?) {
        guard let value else { sqlite3_bind_null(stmt, index); return }
        value.withCString { _ = sqlite3_bind_text(stmt, index, $0, -1, sqliteTransient) }
    }
    func optionalDouble(_ stmt: OpaquePointer, _ index: Int32, _ value: Double?) {
        if let value { sqlite3_bind_double(stmt, index, value) } else { sqlite3_bind_null(stmt, index) }
    }
    func string(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard let c = sqlite3_column_text(stmt, index) else { return nil }; return String(cString: c)
    }


    func storedInteger(_ stmt: OpaquePointer, _ index: Int32) throws -> Int64 {
        guard sqlite3_column_type(stmt, index) == SQLITE_INTEGER else {
            throw StoreError.sqlite("invalid stored temporal analysis")
        }
        return sqlite3_column_int64(stmt, index)
    }

    func storedOptionalInteger(_ stmt: OpaquePointer, _ index: Int32) throws -> Int64? {
        switch sqlite3_column_type(stmt, index) {
        case SQLITE_NULL: return nil
        case SQLITE_INTEGER: return sqlite3_column_int64(stmt, index)
        default: throw StoreError.sqlite("invalid stored temporal analysis")
        }
    }

    func storedOwner(_ value: String?) throws -> UUID? {
        guard let value else { return nil }
        guard let id = UUID(uuidString: value) else { throw StoreError.sqlite("invalid stored owner identity") }
        return id
    }

}
