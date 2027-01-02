import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite3
#endif

extension SQLiteStore {
    static func migrate(_ db: OpaquePointer) throws {
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, """
                CREATE TABLE athletes (
                  id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL CHECK(length(trim(name)) BETWEEN 1 AND 120),
                  weight_kg REAL CHECK(weight_kg IS NULL OR weight_kg > 0),
                  height_cm REAL CHECK(height_cm IS NULL OR height_cm > 0),
                  notes TEXT, created_at REAL NOT NULL, updated_at REAL NOT NULL, archived_at REAL, avatar_key TEXT
                );
                CREATE INDEX athletes_active_name ON athletes(archived_at, name COLLATE NOCASE);
                CREATE TABLE assessments (
                  id TEXT PRIMARY KEY NOT NULL, session_key TEXT NOT NULL UNIQUE,
                  owner_id TEXT REFERENCES athletes(id) ON DELETE RESTRICT,
                  protocol_key TEXT NOT NULL CHECK(protocol_key IN ('CMJ','SJ','ABALAKOV','UNILATERAL','DROP_JUMP','HORIZONTAL','ASYMMETRY')),
                  side TEXT, drop_height_cm REAL CHECK(drop_height_cm IS NULL OR drop_height_cm > 0),
                  recorded_at REAL NOT NULL, notes TEXT
                );
                CREATE INDEX assessments_history ON assessments(recorded_at DESC, id DESC);
                CREATE INDEX assessments_owner_history ON assessments(owner_id, recorded_at DESC, id DESC);
                CREATE TABLE attempt_metrics (
                  assessment_id TEXT NOT NULL REFERENCES assessments(id) ON DELETE CASCADE,
                  metric_key TEXT NOT NULL, unit TEXT NOT NULL, value REAL NOT NULL,
                  ordinal INTEGER NOT NULL CHECK(ordinal >= 0),
                  PRIMARY KEY(assessment_id, ordinal), UNIQUE(assessment_id, metric_key)
                );
                PRAGMA user_version = 2;
                """)
            try execute(db, "COMMIT")
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }

    static func migrateAvatarKey(_ db: OpaquePointer) throws {
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, "ALTER TABLE athletes ADD COLUMN avatar_key TEXT; PRAGMA user_version = 2;")
            try execute(db, "COMMIT")
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }

    static func migrateTemporalSchema(_ db: OpaquePointer) throws {
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, """
                CREATE TABLE assessment_events (
                  assessment_id TEXT NOT NULL REFERENCES assessments(id) ON DELETE CASCADE,
                  event_key TEXT NOT NULL, ordinal INTEGER NOT NULL CHECK(ordinal >= 0),
                  frame_index INTEGER NOT NULL CHECK(frame_index >= 0), pts_us INTEGER NOT NULL CHECK(pts_us >= 0),
                  previous_pts_us INTEGER CHECK(previous_pts_us IS NULL OR previous_pts_us >= 0),
                  next_pts_us INTEGER CHECK(next_pts_us IS NULL OR next_pts_us >= 0),
                  PRIMARY KEY(assessment_id, ordinal), UNIQUE(assessment_id, event_key)
                );
                CREATE TABLE assessment_analysis (
                  assessment_id TEXT PRIMARY KEY NOT NULL REFERENCES assessments(id) ON DELETE CASCADE,
                  source_kind TEXT NOT NULL CHECK(source_kind IN ('PHOTOS','FILES')),
                  source_frame_count INTEGER NOT NULL CHECK(source_frame_count BETWEEN 2 AND 250000),
                  source_origin_us INTEGER NOT NULL CHECK(source_origin_us >= 0),
                  temporal_state TEXT NOT NULL CHECK(temporal_state IN ('UNKNOWN','REALTIME_DECLARED')),
                  analysis_version INTEGER NOT NULL CHECK(analysis_version = 1)
                );
                PRAGMA user_version = 3;
                """)
            try execute(db, "COMMIT")
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }

    /// Narrow 3→4 preservation migration: admit truthful CAMERA provenance.
    /// Rebuilds ONLY assessment_analysis to widen the source_kind CHECK to
    /// PHOTOS,FILES,CAMERA. All six explicit columns, every existing
    /// constraint, all rows/raw values/IDs, sibling tables, indexes, session
    /// uniqueness, owners, notes and avatar/archive fields are preserved.
    /// Foreign keys stay ON throughout; unknown or corrupt schemas fail
    /// closed with a full ROLLBACK, never a repair, reset or rescue copy.
    static func migrateCameraSource(_ db: OpaquePointer) throws {
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, """
                CREATE TABLE assessment_analysis_new (
                  assessment_id TEXT PRIMARY KEY NOT NULL REFERENCES assessments(id) ON DELETE CASCADE,
                  source_kind TEXT NOT NULL CHECK(source_kind IN ('PHOTOS','FILES','CAMERA')),
                  source_frame_count INTEGER NOT NULL CHECK(source_frame_count BETWEEN 2 AND 250000),
                  source_origin_us INTEGER NOT NULL CHECK(source_origin_us >= 0),
                  temporal_state TEXT NOT NULL CHECK(temporal_state IN ('UNKNOWN','REALTIME_DECLARED')),
                  analysis_version INTEGER NOT NULL CHECK(analysis_version = 1)
                );
                INSERT INTO assessment_analysis_new(assessment_id,source_kind,source_frame_count,source_origin_us,temporal_state,analysis_version) SELECT assessment_id,source_kind,source_frame_count,source_origin_us,temporal_state,analysis_version FROM assessment_analysis;
                DROP TABLE assessment_analysis;
                ALTER TABLE assessment_analysis_new RENAME TO assessment_analysis;
                """)
            var violations: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA foreign_key_check", -1, &violations, nil) == SQLITE_OK, let violations else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(violations) }
            switch sqlite3_step(violations) {
            case SQLITE_DONE: break
            case SQLITE_ROW: throw StoreError.sqlite("foreign key violation during camera source migration")
            default: throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            try execute(db, "PRAGMA user_version = 4;")
            try execute(db, "COMMIT")
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }

    /// Additive v4 → v5 migration (Slice 4A): athlete groups (N:M),
    /// mobility evaluations, multi-frame angle analyses and the spatial
    /// calibration/mark tables for horizontal jumps. No existing table,
    /// column or row is altered; everything runs in one transaction with
    /// a foreign-key check before stamping `user_version = 5`.
    static func migrateV5(_ db: OpaquePointer) throws {
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, """
                CREATE TABLE athlete_groups (
                  id TEXT PRIMARY KEY NOT NULL,
                  name TEXT NOT NULL CHECK(length(trim(name)) BETWEEN 1 AND 120),
                  notes TEXT,
                  created_at REAL NOT NULL,
                  updated_at REAL NOT NULL,
                  archived_at REAL
                );
                CREATE INDEX athlete_groups_active_name ON athlete_groups(archived_at, name COLLATE NOCASE);
                CREATE INDEX athlete_groups_name ON athlete_groups(name COLLATE NOCASE);
                CREATE TABLE athlete_group_members (
                  group_id TEXT NOT NULL REFERENCES athlete_groups(id) ON DELETE CASCADE,
                  athlete_id TEXT NOT NULL REFERENCES athletes(id) ON DELETE CASCADE,
                  PRIMARY KEY(group_id, athlete_id)
                );
                CREATE INDEX athlete_group_members_athlete ON athlete_group_members(athlete_id);
                CREATE TABLE mobility_evaluations (
                  id TEXT PRIMARY KEY NOT NULL,
                  owner_id TEXT NOT NULL REFERENCES athletes(id) ON DELETE RESTRICT,
                  created_at REAL NOT NULL,
                  protocol_version INTEGER NOT NULL CHECK(protocol_version = 1),
                  notes TEXT NOT NULL DEFAULT '',
                  readings_json TEXT NOT NULL
                );
                CREATE INDEX mobility_evaluations_owner_history ON mobility_evaluations(owner_id, created_at DESC, id ASC);
                CREATE TABLE angle_analyses (
                  id TEXT PRIMARY KEY NOT NULL,
                  analysis_format TEXT NOT NULL CHECK(analysis_format = 'ANGLE_MULTI_FRAME_V1'),
                  session_key TEXT NOT NULL UNIQUE,
                  owner_id TEXT REFERENCES athletes(id) ON DELETE RESTRICT,
                  created_at REAL NOT NULL,
                  updated_at REAL NOT NULL,
                  revision INTEGER NOT NULL DEFAULT 0 CHECK(revision >= 0)
                );
                CREATE INDEX angle_analyses_owner_history ON angle_analyses(owner_id, created_at DESC, id DESC);
                CREATE INDEX angle_analyses_history ON angle_analyses(created_at DESC, id DESC);
                CREATE TABLE angle_analysis_frames (
                  id TEXT PRIMARY KEY NOT NULL,
                  analysis_id TEXT NOT NULL REFERENCES angle_analyses(id) ON DELETE CASCADE,
                  ordinal INTEGER NOT NULL CHECK(ordinal >= 0),
                  assigned_frame_index INTEGER NOT NULL CHECK(assigned_frame_index >= 0),
                  reported_frame_index INTEGER CHECK(reported_frame_index IS NULL OR reported_frame_index >= 0),
                  assigned_pts_us INTEGER NOT NULL CHECK(assigned_pts_us >= 0),
                  reported_pts_us INTEGER CHECK(reported_pts_us IS NULL OR reported_pts_us >= 0),
                  encoded_width INTEGER NOT NULL CHECK(encoded_width > 0),
                  encoded_height INTEGER NOT NULL CHECK(encoded_height > 0),
                  presentation_width INTEGER NOT NULL CHECK(presentation_width > 0),
                  presentation_height INTEGER NOT NULL CHECK(presentation_height > 0),
                  rotation_degrees INTEGER NOT NULL CHECK(rotation_degrees IN (0,90,180,270)),
                  geometry_version INTEGER NOT NULL CHECK(geometry_version >= 1),
                  image_key TEXT NOT NULL UNIQUE,
                  image_width INTEGER NOT NULL CHECK(image_width > 0),
                  image_height INTEGER NOT NULL CHECK(image_height > 0),
                  image_byte_count INTEGER NOT NULL CHECK(image_byte_count > 0),
                  image_sha256 TEXT NOT NULL CHECK(length(image_sha256) = 64),
                  image_mime_type TEXT NOT NULL CHECK(image_mime_type = 'image/png'),
                  UNIQUE(analysis_id, ordinal)
                );
                CREATE TABLE angle_analysis_marks (
                  id TEXT PRIMARY KEY NOT NULL,
                  frame_id TEXT NOT NULL REFERENCES angle_analysis_frames(id) ON DELETE CASCADE,
                  ordinal INTEGER NOT NULL CHECK(ordinal >= 0),
                  name TEXT NOT NULL CHECK(length(trim(name)) > 0),
                  color_argb INTEGER NOT NULL,
                  visible INTEGER NOT NULL CHECK(visible IN (0,1)),
                  point_a_x REAL NOT NULL, point_a_y REAL NOT NULL,
                  point_b_x REAL NOT NULL, point_b_y REAL NOT NULL,
                  point_c_x REAL NOT NULL, point_c_y REAL NOT NULL,
                  UNIQUE(frame_id, ordinal)
                );
                CREATE TABLE assessment_calibrations (
                  assessment_id TEXT PRIMARY KEY NOT NULL REFERENCES assessments(id) ON DELETE CASCADE,
                  frame_index INTEGER NOT NULL CHECK(frame_index >= 0),
                  point_a_x REAL NOT NULL, point_a_y REAL NOT NULL,
                  point_b_x REAL NOT NULL, point_b_y REAL NOT NULL,
                  reference_length_m REAL NOT NULL CHECK(reference_length_m > 0),
                  meters_per_pixel REAL NOT NULL CHECK(meters_per_pixel > 0)
                );
                CREATE TABLE assessment_spatial_marks (
                  assessment_id TEXT NOT NULL REFERENCES assessments(id) ON DELETE CASCADE,
                  mark_type TEXT NOT NULL CHECK(mark_type IN ('TAKEOFF_POINT','LANDING_POINT')),
                  frame_index INTEGER NOT NULL CHECK(frame_index >= 0),
                  pts_us INTEGER NOT NULL CHECK(pts_us >= 0),
                  point_x REAL NOT NULL, point_y REAL NOT NULL,
                  PRIMARY KEY(assessment_id, mark_type)
                );
                """)
            var violations: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA foreign_key_check", -1, &violations, nil) == SQLITE_OK, let violations else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(violations) }
            switch sqlite3_step(violations) {
            case SQLITE_DONE: break
            case SQLITE_ROW: throw StoreError.sqlite("foreign key violation during v5 migration")
            default: throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            try execute(db, "PRAGMA user_version = 5;")
            try execute(db, "COMMIT")
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }

    /// Additive v5 → v6 migration (Slice 6C): group testing sessions.
    /// One transaction, foreign-key check before stamping
    /// `user_version = 6`. Testing data is deliberately excluded from
    /// Apple backup v2 until a future format v3; restore replaces it
    /// away with everything else (documented in AppleBackupRestore).
    static func migrateV6(_ db: OpaquePointer) throws {
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, """
                CREATE TABLE testing_sessions (
                  id TEXT PRIMARY KEY NOT NULL,
                  group_id TEXT REFERENCES athlete_groups(id) ON DELETE SET NULL,
                  group_name_snapshot TEXT NOT NULL CHECK(length(trim(group_name_snapshot)) BETWEEN 1 AND 120),
                  family TEXT NOT NULL CHECK(family IN ('JUMP')),
                  protocol_key TEXT NOT NULL CHECK(protocol_key IN ('CMJ','SJ','ABALAKOV','UNILATERAL','DROP_JUMP','HORIZONTAL')),
                  side TEXT CHECK(side IS NULL OR side IN ('LEFT','RIGHT')),
                  drop_height_cm REAL CHECK(drop_height_cm IS NULL OR drop_height_cm > 0),
                  target_attempts INTEGER NOT NULL CHECK(target_attempts >= 1),
                  status TEXT NOT NULL CHECK(status IN ('ACTIVE','COMPLETED','CANCELLED')),
                  current_ordinal INTEGER NOT NULL CHECK(current_ordinal >= 0),
                  created_at REAL NOT NULL,
                  updated_at REAL NOT NULL,
                  completed_at REAL
                );
                CREATE INDEX testing_sessions_status_updated ON testing_sessions(status, updated_at DESC, id DESC);
                CREATE INDEX testing_sessions_group ON testing_sessions(group_id);
                CREATE TABLE testing_participants (
                  session_id TEXT NOT NULL REFERENCES testing_sessions(id) ON DELETE CASCADE,
                  athlete_id TEXT NOT NULL REFERENCES athletes(id) ON DELETE RESTRICT,
                  ordinal INTEGER NOT NULL CHECK(ordinal >= 0),
                  skipped_at REAL,
                  PRIMARY KEY(session_id, athlete_id),
                  UNIQUE(session_id, ordinal)
                );
                CREATE INDEX testing_participants_athlete ON testing_participants(athlete_id);
                CREATE TABLE testing_session_measurements (
                  session_id TEXT NOT NULL REFERENCES testing_sessions(id) ON DELETE CASCADE,
                  measurement_id TEXT NOT NULL UNIQUE REFERENCES assessments(id) ON DELETE CASCADE,
                  PRIMARY KEY(session_id, measurement_id)
                );
                """)
            var violations: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA foreign_key_check", -1, &violations, nil) == SQLITE_OK, let violations else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(violations) }
            switch sqlite3_step(violations) {
            case SQLITE_DONE: break
            case SQLITE_ROW: throw StoreError.sqlite("foreign key violation during v6 migration")
            default: throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            try execute(db, "PRAGMA user_version = 6;")
            try execute(db, "COMMIT")
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }

    /// Additive v6 -> v7 (Slice 8B): FVP/Samozino assessments, conditions
    /// and attempts. One transaction with a foreign-key check before
    /// stamping `user_version = 7`.
    static func migrateV7(_ db: OpaquePointer) throws {
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, """
                CREATE TABLE fvp_assessments (
                  id TEXT PRIMARY KEY NOT NULL,
                  session_key TEXT NOT NULL UNIQUE,
                  owner_id TEXT REFERENCES athletes(id) ON DELETE RESTRICT,
                  protocol_key TEXT NOT NULL CHECK(protocol_key IN ('SJ','CMJ')),
                  recorded_at REAL NOT NULL,
                  body_mass_kg REAL NOT NULL CHECK(body_mass_kg > 0),
                  body_mass_source TEXT NOT NULL CHECK(body_mass_source IN ('PROFILE','MANUAL')),
                  push_off_mode TEXT NOT NULL CHECK(push_off_mode IN ('COMMON','PER_CONDITION')),
                  push_off_m REAL NOT NULL CHECK(push_off_m > 0),
                  push_off_source TEXT NOT NULL CHECK(push_off_source IN ('MEASURED','MANUAL')),
                  push_off_landmark TEXT,
                  push_off_landmark_height_cm REAL,
                  push_off_protocol TEXT,
                  push_off_measured_at REAL,
                  push_off_crouch_cm REAL,
                  push_off_extended_cm REAL,
                  source_fps REAL CHECK(source_fps IS NULL OR source_fps > 0),
                  algorithm_version TEXT NOT NULL,
                  method_version TEXT NOT NULL,
                  notes TEXT,
                  f0_n REAL NOT NULL,
                  slope_fv REAL NOT NULL,
                  sfv_ns_per_m REAL NOT NULL,
                  v0_mps REAL,
                  pmax_w REAL,
                  r2 REAL,
                  condition_count INTEGER NOT NULL CHECK(condition_count >= 2),
                  v_min_mps REAL NOT NULL,
                  v_max_mps REAL NOT NULL,
                  f_min_n REAL NOT NULL,
                  f_max_n REAL NOT NULL,
                  f0_rel_n_per_kg REAL,
                  pmax_rel_w_per_kg REAL,
                  warnings_csv TEXT NOT NULL,
                  acquired_at REAL,
                  acquisition_context_kind TEXT NOT NULL DEFAULT 'UNKNOWN',
                  acquisition_context_key TEXT,
                  body_mass_measurement TEXT NOT NULL DEFAULT 'UNKNOWN',
                  body_mass_measured_at REAL
                );
                CREATE TABLE fvp_conditions (
                  id TEXT PRIMARY KEY NOT NULL,
                  assessment_id TEXT NOT NULL REFERENCES fvp_assessments(id) ON DELETE CASCADE,
                  ordinal INTEGER NOT NULL CHECK(ordinal >= 0),
                  condition_key TEXT NOT NULL,
                  added_load_kg REAL NOT NULL CHECK(added_load_kg >= 0),
                  total_mass_kg REAL NOT NULL CHECK(total_mass_kg > 0),
                  push_off_m REAL NOT NULL CHECK(push_off_m > 0),
                  selected_height_m REAL NOT NULL CHECK(selected_height_m > 0),
                  selected_attempt_ordinal INTEGER,
                  added_load_source TEXT NOT NULL DEFAULT 'UNKNOWN',
                  added_load_measured_at REAL,
                  UNIQUE(assessment_id, ordinal)
                );
                CREATE TABLE fvp_attempts (
                  id TEXT PRIMARY KEY NOT NULL,
                  condition_id TEXT NOT NULL REFERENCES fvp_conditions(id) ON DELETE CASCADE,
                  ordinal INTEGER NOT NULL CHECK(ordinal >= 0),
                  height_m REAL NOT NULL CHECK(height_m > 0),
                  method TEXT NOT NULL CHECK(method IN ('FLIGHT_TIME_VIDEO','MANUAL','IMPORTED')),
                  flight_time_s REAL CHECK(flight_time_s IS NULL OR flight_time_s > 0),
                  source_fps REAL CHECK(source_fps IS NULL OR source_fps > 0),
                  source_measurement_id TEXT REFERENCES assessments(id) ON DELETE SET NULL,
                  valid INTEGER NOT NULL CHECK(valid IN (0,1)),
                  exclusion_reason TEXT,
                  notes TEXT,
                  UNIQUE(condition_id, ordinal)
                );
                CREATE INDEX fvp_assessments_owner_history ON fvp_assessments(owner_id, recorded_at DESC, id DESC);
                """)
            var violations: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA foreign_key_check", -1, &violations, nil) == SQLITE_OK, let violations else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(violations) }
            switch sqlite3_step(violations) {
            case SQLITE_DONE: break
            case SQLITE_ROW: throw StoreError.sqlite("foreign key violation during v7 migration")
            default: throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            try execute(db, "PRAGMA user_version = 7;")
            try execute(db, "COMMIT")
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }

    /// Additive v7 -> v8 (Slice 9C): encoder sessions, repetitions,
    /// repetition metrics and serialized sample traces. One transaction
    /// with a foreign-key check before stamping `user_version = 8`.
    static func migrateV8(_ db: OpaquePointer) throws {
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, """
                CREATE TABLE encoder_sessions (
                  id TEXT PRIMARY KEY NOT NULL,
                  session_key TEXT NOT NULL UNIQUE,
                  owner_id TEXT REFERENCES athletes(id) ON DELETE RESTRICT,
                  exercise TEXT NOT NULL,
                  load_kg REAL NOT NULL CHECK(load_kg >= 0),
                  recorded_at REAL NOT NULL,
                  source_kind TEXT,
                  observed_fps REAL CHECK(observed_fps IS NULL OR observed_fps > 0),
                  nominal_fps REAL CHECK(nominal_fps IS NULL OR nominal_fps > 0),
                  capture_fps REAL CHECK(capture_fps IS NULL OR capture_fps > 0),
                  timing_mode TEXT NOT NULL,
                  slow_motion_factor REAL NOT NULL CHECK(slow_motion_factor > 0),
                  calibration_frame_index INTEGER,
                  calibration_point_a_x REAL,
                  calibration_point_a_y REAL,
                  calibration_point_b_x REAL,
                  calibration_point_b_y REAL,
                  reference_length_m REAL,
                  meters_per_pixel REAL,
                  analysis_version INTEGER NOT NULL,
                  total_repetitions INTEGER NOT NULL CHECK(total_repetitions >= 0),
                  valid_repetitions INTEGER NOT NULL CHECK(valid_repetitions >= 0),
                  best_mcv REAL,
                  set_velocity_loss REAL,
                  notes TEXT,
                  config_json TEXT NOT NULL
                );
                CREATE TABLE encoder_repetitions (
                  id TEXT PRIMARY KEY NOT NULL,
                  session_id TEXT NOT NULL REFERENCES encoder_sessions(id) ON DELETE CASCADE,
                  ordinal INTEGER NOT NULL CHECK(ordinal >= 0),
                  start_sample INTEGER NOT NULL,
                  end_sample INTEGER NOT NULL,
                  eccentric_start_sample INTEGER NOT NULL,
                  eccentric_end_sample INTEGER NOT NULL,
                  concentric_start_sample INTEGER NOT NULL,
                  concentric_end_sample INTEGER NOT NULL,
                  quality TEXT NOT NULL,
                  reasons TEXT NOT NULL,
                  UNIQUE(session_id, ordinal)
                );
                CREATE TABLE encoder_rep_metrics (
                  repetition_id TEXT NOT NULL REFERENCES encoder_repetitions(id) ON DELETE CASCADE,
                  metric_key TEXT NOT NULL,
                  value REAL,
                  unit TEXT NOT NULL,
                  validity TEXT NOT NULL,
                  reason TEXT,
                  PRIMARY KEY(repetition_id, metric_key)
                );
                CREATE TABLE encoder_session_traces (
                  session_id TEXT PRIMARY KEY NOT NULL REFERENCES encoder_sessions(id) ON DELETE CASCADE,
                  trace_json BLOB NOT NULL
                );
                CREATE INDEX encoder_sessions_owner_history ON encoder_sessions(owner_id, recorded_at DESC, id DESC);
                CREATE INDEX encoder_sessions_exercise_history ON encoder_sessions(exercise, recorded_at DESC, id DESC);
                """)
            var violations: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA foreign_key_check", -1, &violations, nil) == SQLITE_OK, let violations else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(violations) }
            switch sqlite3_step(violations) {
            case SQLITE_DONE: break
            case SQLITE_ROW: throw StoreError.sqlite("foreign key violation during v8 migration")
            default: throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            try execute(db, "PRAGMA user_version = 8;")
            try execute(db, "COMMIT")
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }

    /// Additive v8 → v9 migration: persist the clinical reading configuration
    /// with each angle analysis. Existing rows keep NULLs (legacy → direct).
    /// The analysis format string is unchanged because frame/mark layout is
    /// unchanged; only optional clinical columns are added.
    static func migrateV9(_ db: OpaquePointer) throws {
        try execute(db, "BEGIN IMMEDIATE")
        do {
            func hasColumn(_ name: String) throws -> Bool {
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, "PRAGMA table_info(angle_analyses)", -1, &stmt, nil) == SQLITE_OK,
                      let stmt else {
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
                }
                defer { sqlite3_finalize(stmt) }
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let text = sqlite3_column_text(stmt, 1), String(cString: text) == name {
                        return true
                    }
                }
                return false
            }
            // Idempotent column additions also keep fixture databases that were
            // rolled back to an older stamp safe to migrate.
            for (column, ddl) in [
                ("reading_preset", "ALTER TABLE angle_analyses ADD COLUMN reading_preset TEXT;"),
                ("reading_formula", "ALTER TABLE angle_analyses ADD COLUMN reading_formula TEXT;"),
                ("placement_template_key", "ALTER TABLE angle_analyses ADD COLUMN placement_template_key TEXT;"),
            ] where try !hasColumn(column) {
                try execute(db, ddl)
            }
            var violations: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA foreign_key_check", -1, &violations, nil) == SQLITE_OK, let violations else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(violations) }
            switch sqlite3_step(violations) {
            case SQLITE_DONE: break
            case SQLITE_ROW: throw StoreError.sqlite("foreign key violation during v9 migration")
            default: throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            try execute(db, "PRAGMA user_version = 9;")
            try execute(db, "COMMIT")
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }


    /// Additive v9 → v10 migration (P2-8): optional angle side and revision
    /// origin key, plus user-defined angle templates. Side/origin are nullable
    /// so legacy rows stay unspecified; template rows have no FK so saved
    /// analyses remain readable if a template is removed/rebuilt.
    static func migrateV10(_ db: OpaquePointer) throws {
        try execute(db, "BEGIN IMMEDIATE")
        do {
            func tableInfo(_ table: String, column: String) throws -> Bool {
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table))", -1, &stmt, nil) == SQLITE_OK,
                      let stmt else {
                    throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
                }
                defer { sqlite3_finalize(stmt) }
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let text = sqlite3_column_text(stmt, 1), String(cString: text) == column {
                        return true
                    }
                }
                return false
            }
            for (column, ddl) in [
                ("side", "ALTER TABLE angle_analyses ADD COLUMN side TEXT;"),
                ("origin_session_key", "ALTER TABLE angle_analyses ADD COLUMN origin_session_key TEXT;"),
            ] where try !tableInfo("angle_analyses", column: column) {
                try execute(db, ddl)
            }
            try execute(db, """
                CREATE TABLE IF NOT EXISTS angle_templates (
                  id TEXT PRIMARY KEY NOT NULL,
                  template_key TEXT NOT NULL UNIQUE,
                  name TEXT NOT NULL,
                  base_template_key TEXT NOT NULL,
                  landmark_a TEXT,
                  landmark_b TEXT,
                  landmark_c TEXT,
                  setup_note TEXT,
                  default_preset TEXT NOT NULL,
                  created_at REAL NOT NULL,
                  updated_at REAL NOT NULL,
                  archived_at REAL
                );
                CREATE INDEX IF NOT EXISTS angle_templates_active_name ON angle_templates(archived_at, name COLLATE NOCASE);
                """)
            var violations: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA foreign_key_check", -1, &violations, nil) == SQLITE_OK, let violations else {
                throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(violations) }
            switch sqlite3_step(violations) {
            case SQLITE_DONE: break
            case SQLITE_ROW: throw StoreError.sqlite("foreign key violation during v10 migration")
            default: throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            try execute(db, "PRAGMA user_version = 10;")
            try execute(db, "COMMIT")
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }

    /// Additive, idempotent query indexes created on open without bumping
    /// `user_version` so existing backup/migration contracts remain at v10.
    static func ensurePerformanceIndexes(_ db: OpaquePointer) throws {
        try execute(db, """
            CREATE INDEX IF NOT EXISTS assessments_owner_protocol_history
              ON assessments(owner_id, protocol_key, recorded_at DESC, id DESC);
            CREATE INDEX IF NOT EXISTS encoder_sessions_history
              ON encoder_sessions(recorded_at DESC, id DESC);
            CREATE INDEX IF NOT EXISTS encoder_sessions_owner_exercise_history
              ON encoder_sessions(owner_id, exercise, recorded_at DESC, id DESC);
            CREATE INDEX IF NOT EXISTS encoder_sessions_best_mcv
              ON encoder_sessions(owner_id, exercise, load_kg, recorded_at, id)
              WHERE best_mcv IS NOT NULL;
            CREATE INDEX IF NOT EXISTS mobility_evaluations_history
              ON mobility_evaluations(created_at DESC, id ASC);
            CREATE INDEX IF NOT EXISTS fvp_assessments_history
              ON fvp_assessments(recorded_at DESC, id DESC);
            CREATE INDEX IF NOT EXISTS fvp_attempts_source_measurement
              ON fvp_attempts(source_measurement_id)
              WHERE source_measurement_id IS NOT NULL;
            """)
    }

}
