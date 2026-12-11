import Foundation
import SutraCore

/// Describes a single versioned SQLite schema migration.
public struct SQLiteMigration: Sendable {
    public let version: Int
    public let name: String
    public let sql: String

    public init(version: Int, name: String, sql: String) {
        self.version = version
        self.name = name
        self.sql = sql
    }
}

/// Manages ordered, transactional SQLite schema migrations (`PID/TECHNICAL_DESIGN.md` section 7).
public enum SchemaMigrations {
    public static let latestVersion = 8

    public static let all: [SQLiteMigration] = [
        SQLiteMigration(
            version: 1,
            name: "m1_persistence_and_discovery",
            sql: """
                CREATE TABLE IF NOT EXISTS scan_roots (
                    id TEXT PRIMARY KEY,
                    path TEXT NOT NULL UNIQUE,
                    display_name TEXT NOT NULL,
                    bookmark_data BLOB,
                    access_status TEXT NOT NULL,
                    is_paused INTEGER NOT NULL DEFAULT 0,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    last_scanned_at REAL,
                    last_scan_status TEXT
                );

                CREATE TABLE IF NOT EXISTS files (
                    id TEXT PRIMARY KEY,
                    root_id TEXT NOT NULL REFERENCES scan_roots(id) ON DELETE CASCADE,
                    volume_id TEXT,
                    resource_id TEXT,
                    path TEXT NOT NULL,
                    filename TEXT NOT NULL,
                    file_extension TEXT NOT NULL,
                    uti TEXT NOT NULL,
                    size_bytes INTEGER NOT NULL,
                    created_at REAL,
                    modified_at REAL,
                    revision_token TEXT NOT NULL,
                    status TEXT NOT NULL,
                    last_seen_session_id TEXT,
                    indexed_at REAL NOT NULL,
                    updated_at REAL NOT NULL
                );

                CREATE INDEX IF NOT EXISTS idx_files_root_path
                    ON files(root_id, path);
                CREATE INDEX IF NOT EXISTS idx_files_root_identity
                    ON files(root_id, volume_id, resource_id);
                CREATE INDEX IF NOT EXISTS idx_files_status
                    ON files(status);
                CREATE INDEX IF NOT EXISTS idx_files_filename
                    ON files(filename);

                CREATE TABLE IF NOT EXISTS file_metadata (
                    file_id TEXT PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE,
                    localized_kind TEXT,
                    is_directory INTEGER NOT NULL DEFAULT 0,
                    is_package INTEGER NOT NULL DEFAULT 0,
                    is_hidden INTEGER NOT NULL DEFAULT 0,
                    is_symbolic_link INTEGER NOT NULL DEFAULT 0,
                    content_type_description TEXT
                );

                CREATE TABLE IF NOT EXISTS scan_sessions (
                    id TEXT PRIMARY KEY,
                    root_id TEXT REFERENCES scan_roots(id) ON DELETE SET NULL,
                    trigger_kind TEXT NOT NULL,
                    status TEXT NOT NULL,
                    started_at REAL NOT NULL,
                    finished_at REAL,
                    discovered_count INTEGER NOT NULL DEFAULT 0,
                    added_count INTEGER NOT NULL DEFAULT 0,
                    updated_count INTEGER NOT NULL DEFAULT 0,
                    moved_count INTEGER NOT NULL DEFAULT 0,
                    deleted_count INTEGER NOT NULL DEFAULT 0,
                    inaccessible_count INTEGER NOT NULL DEFAULT 0,
                    error_summary TEXT
                );

                CREATE INDEX IF NOT EXISTS idx_scan_sessions_root_started
                    ON scan_sessions(root_id, started_at DESC);

                CREATE TABLE IF NOT EXISTS processing_jobs (
                    id TEXT PRIMARY KEY,
                    file_id TEXT NOT NULL REFERENCES files(id) ON DELETE CASCADE,
                    job_type TEXT NOT NULL,
                    priority INTEGER NOT NULL,
                    status TEXT NOT NULL,
                    attempt_count INTEGER NOT NULL DEFAULT 0,
                    max_attempts INTEGER NOT NULL DEFAULT 3,
                    next_retry_at REAL,
                    last_error_code TEXT,
                    last_error_detail TEXT,
                    file_revision_token TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    UNIQUE(file_id, job_type)
                );

                CREATE INDEX IF NOT EXISTS idx_processing_jobs_status_priority
                    ON processing_jobs(status, priority ASC, created_at ASC);

                CREATE TABLE IF NOT EXISTS app_settings (
                    key TEXT PRIMARY KEY,
                    value_json TEXT NOT NULL,
                    updated_at REAL NOT NULL
                );
                """
        ),
        SQLiteMigration(
            version: 2,
            name: "m2_extraction_and_ocr",
            sql: """
                CREATE TABLE IF NOT EXISTS file_content (
                    file_id TEXT PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE,
                    extractor_id TEXT NOT NULL,
                    extractor_version TEXT NOT NULL,
                    status TEXT NOT NULL,
                    full_text TEXT NOT NULL,
                    page_count INTEGER NOT NULL DEFAULT 0,
                    character_count INTEGER NOT NULL DEFAULT 0,
                    warnings_json TEXT,
                    file_revision_token TEXT NOT NULL,
                    extracted_at REAL NOT NULL
                );

                CREATE TABLE IF NOT EXISTS file_pages (
                    id TEXT PRIMARY KEY,
                    file_id TEXT NOT NULL REFERENCES files(id) ON DELETE CASCADE,
                    page_number INTEGER NOT NULL,
                    label TEXT,
                    source_kind TEXT NOT NULL,
                    text TEXT NOT NULL,
                    recognition_level TEXT,
                    detected_language TEXT,
                    UNIQUE(file_id, page_number, source_kind)
                );

                CREATE INDEX IF NOT EXISTS idx_file_pages_file_page
                    ON file_pages(file_id, page_number ASC);
                """
        ),
        SQLiteMigration(
            version: 3,
            name: "m3_fts5_search",
            sql: """
                CREATE TABLE IF NOT EXISTS file_tags (
                    file_id TEXT NOT NULL REFERENCES files(id) ON DELETE CASCADE,
                    tag TEXT NOT NULL,
                    source TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    PRIMARY KEY (file_id, tag)
                );

                CREATE INDEX IF NOT EXISTS idx_file_tags_tag
                    ON file_tags(tag);

                CREATE VIRTUAL TABLE IF NOT EXISTS search_index_fts USING fts5(
                    file_id UNINDEXED,
                    filename,
                    file_extension,
                    path,
                    extracted_text,
                    ocr_text,
                    tags_text,
                    tokenize = 'unicode61 remove_diacritics 2'
                );

                INSERT INTO search_index_fts (
                    file_id, filename, file_extension, path, extracted_text, ocr_text, tags_text
                )
                SELECT
                    f.id,
                    f.filename,
                    f.file_extension,
                    f.path,
                    COALESCE((
                        SELECT GROUP_CONCAT(p.text, char(10))
                        FROM file_pages p
                        WHERE p.file_id = f.id
                          AND p.source_kind NOT IN ('ocrImage', 'ocrPDFPage')
                    ), ''),
                    COALESCE((
                        SELECT GROUP_CONCAT(p.text, char(10))
                        FROM file_pages p
                        WHERE p.file_id = f.id
                          AND p.source_kind IN ('ocrImage', 'ocrPDFPage')
                    ), ''),
                    ''
                FROM files f
                WHERE f.status = 'active';
                """
        ),
        SQLiteMigration(
            version: 4,
            name: "m6_similarity_insights_and_operations",
            sql: """
                CREATE TABLE IF NOT EXISTS file_hashes (
                    file_id TEXT PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE,
                    file_revision_token TEXT NOT NULL,
                    size_bytes INTEGER NOT NULL,
                    sha256_hex TEXT NOT NULL,
                    dhash_hex TEXT,
                    feature_print_data BLOB,
                    computed_at REAL NOT NULL
                );

                CREATE INDEX IF NOT EXISTS idx_file_hashes_sha256
                    ON file_hashes(size_bytes, sha256_hex);

                CREATE TABLE IF NOT EXISTS file_insights (
                    file_id TEXT PRIMARY KEY REFERENCES files(id) ON DELETE CASCADE,
                    category TEXT NOT NULL,
                    summary TEXT NOT NULL,
                    suggested_tags_json TEXT NOT NULL,
                    provider_kind TEXT NOT NULL,
                    file_revision_token TEXT NOT NULL,
                    generated_at REAL NOT NULL
                );

                CREATE TABLE IF NOT EXISTS file_operations_journal (
                    id TEXT PRIMARY KEY,
                    batch_id TEXT NOT NULL,
                    operation_kind TEXT NOT NULL,
                    file_id TEXT REFERENCES files(id) ON DELETE SET NULL,
                    filename TEXT NOT NULL,
                    source_path TEXT NOT NULL,
                    destination_path TEXT,
                    trash_url TEXT,
                    expected_revision_token TEXT NOT NULL,
                    status TEXT NOT NULL,
                    error_detail TEXT,
                    created_at REAL NOT NULL,
                    completed_at REAL
                );

                CREATE INDEX IF NOT EXISTS idx_file_ops_journal_created
                    ON file_operations_journal(created_at DESC);
                """
        ),
        SQLiteMigration(
            version: 5,
            name: "m9_smart_collections",
            sql: """
                CREATE TABLE IF NOT EXISTS smart_collections (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL,
                    symbol_name TEXT NOT NULL,
                    raw_query TEXT NOT NULL,
                    root_id TEXT REFERENCES scan_roots(id) ON DELETE SET NULL,
                    sort_order INTEGER NOT NULL DEFAULT 0,
                    is_built_in INTEGER NOT NULL DEFAULT 0,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL
                );

                CREATE INDEX IF NOT EXISTS idx_smart_collections_order
                    ON smart_collections(sort_order ASC, created_at ASC);
                """
        ),
        SQLiteMigration(
            version: 6,
            name: "m10_scan_root_exclusions",
            sql: """
                ALTER TABLE scan_roots
                    ADD COLUMN exclusion_patterns_json TEXT NOT NULL DEFAULT '[]';
                """
        ),
        SQLiteMigration(
            version: 7,
            name: "m11_scale_query_indexes",
            sql: """
                CREATE INDEX IF NOT EXISTS idx_files_status_path
                    ON files(status, path ASC);
                CREATE INDEX IF NOT EXISTS idx_files_root_status_path
                    ON files(root_id, status, path ASC);
                CREATE INDEX IF NOT EXISTS idx_files_status_sort_modified
                    ON files(status, COALESCE(modified_at, indexed_at) DESC, path ASC);
                CREATE INDEX IF NOT EXISTS idx_files_status_sort_size
                    ON files(status, size_bytes DESC, path ASC);
                CREATE INDEX IF NOT EXISTS idx_files_status_sort_name
                    ON files(status, LOWER(filename) ASC, path ASC);
                """
        ),
        SQLiteMigration(
            version: 8,
            name: "m12_content_chunks_and_embeddings",
            sql: """
                CREATE TABLE IF NOT EXISTS content_chunks (
                    id TEXT PRIMARY KEY,
                    file_id TEXT NOT NULL REFERENCES files(id) ON DELETE CASCADE,
                    page_number INTEGER NOT NULL,
                    page_label TEXT,
                    chunk_index INTEGER NOT NULL,
                    source_kind TEXT NOT NULL,
                    text TEXT NOT NULL,
                    token_count INTEGER NOT NULL DEFAULT 0,
                    file_revision_token TEXT NOT NULL,
                    UNIQUE(file_id, page_number, chunk_index)
                );

                CREATE INDEX IF NOT EXISTS idx_content_chunks_file_rev
                    ON content_chunks(file_id, file_revision_token);

                CREATE TABLE IF NOT EXISTS chunk_embeddings (
                    chunk_id TEXT PRIMARY KEY REFERENCES content_chunks(id) ON DELETE CASCADE,
                    model_id TEXT NOT NULL,
                    dimension INTEGER NOT NULL,
                    vector_blob BLOB NOT NULL
                );

                CREATE INDEX IF NOT EXISTS idx_chunk_embeddings_model
                    ON chunk_embeddings(model_id);

                CREATE VIRTUAL TABLE IF NOT EXISTS chunks_fts USING fts5(
                    chunk_id UNINDEXED,
                    file_id UNINDEXED,
                    text,
                    tokenize = 'unicode61 remove_diacritics 2'
                );
                """
        ),
    ]

    public static func migrateIfNeeded(
        connection: SQLiteConnection,
        migrations: [SQLiteMigration] = all,
        logger: SutraLogger = SutraLogger(category: .persistence)
    ) throws {
        try connection.execute(
            """
            CREATE TABLE IF NOT EXISTS schema_migrations (
                version INTEGER PRIMARY KEY,
                name TEXT NOT NULL,
                applied_at REAL NOT NULL
            );
            """
        )

        let existing = try appliedVersions(connection: connection)
        let pending =
            migrations
            .filter { !existing.contains($0.version) }
            .sorted { $0.version < $1.version }

        for migration in pending {
            try connection.inTransaction { conn in
                try conn.execute(migration.sql)
                let stmt = try conn.prepare(
                    "INSERT INTO schema_migrations (version, name, applied_at) VALUES (?, ?, ?);"
                )
                try stmt.bind(migration.version, at: 1)
                try stmt.bind(migration.name, at: 2)
                try stmt.bind(Date().timeIntervalSince1970, at: 3)
                try stmt.step()
            }
            logger.info("Applied SQLite schema migration v\(migration.version): \(migration.name)")
        }
    }

    public static func currentVersion(connection: SQLiteConnection) throws -> Int {
        let tableExistsStmt = try connection.prepare(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name='schema_migrations';"
        )
        guard try tableExistsStmt.step() else {
            return 0
        }
        return try connection.scalarInt(
            "SELECT COALESCE(MAX(version), 0) FROM schema_migrations;"
        )
    }

    private static func appliedVersions(connection: SQLiteConnection) throws -> Set<Int> {
        let stmt = try connection.prepare("SELECT version FROM schema_migrations;")
        var versions: Set<Int> = []
        while try stmt.step() {
            if let version = stmt.columnInt(0) {
                versions.insert(version)
            }
        }
        return versions
    }
}
