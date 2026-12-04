import Foundation
import SutraCore

/// Persistence operations for `scan_roots`.
public enum ScanRootRepository {
    public static func upsert(_ root: ScanRoot, on conn: SQLiteConnection) throws {
        let stmt = try conn.prepare(
            """
            INSERT INTO scan_roots (
                id, path, display_name, bookmark_data, access_status, is_paused,
                created_at, updated_at, last_scanned_at, last_scan_status
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                path = excluded.path,
                display_name = excluded.display_name,
                bookmark_data = COALESCE(excluded.bookmark_data, scan_roots.bookmark_data),
                access_status = excluded.access_status,
                is_paused = excluded.is_paused,
                updated_at = excluded.updated_at,
                last_scanned_at = COALESCE(excluded.last_scanned_at, scan_roots.last_scanned_at),
                last_scan_status = COALESCE(excluded.last_scan_status, scan_roots.last_scan_status);
            """
        )
        try stmt.bind(root.id.uuidString, at: 1)
        try stmt.bind(root.path, at: 2)
        try stmt.bind(root.displayName, at: 3)
        try stmt.bind(root.bookmarkData, at: 4)
        try stmt.bind(root.accessStatus.rawValue, at: 5)
        try stmt.bind(root.isPaused, at: 6)
        try stmt.bind(root.createdAt, at: 7)
        try stmt.bind(root.updatedAt, at: 8)
        try stmt.bind(root.lastScannedAt, at: 9)
        try stmt.bind(root.lastScanStatus, at: 10)
        try stmt.step()
    }

    public static func listAll(on conn: SQLiteConnection) throws -> [ScanRoot] {
        let stmt = try conn.prepare(
            """
            SELECT id, path, display_name, bookmark_data, access_status, is_paused,
                   created_at, updated_at, last_scanned_at, last_scan_status
            FROM scan_roots
            ORDER BY created_at ASC, path ASC;
            """
        )
        var roots: [ScanRoot] = []
        while try stmt.step() {
            if let root = decodeRoot(from: stmt) {
                roots.append(root)
            }
        }
        return roots
    }

    public static func find(byID id: UUID, on conn: SQLiteConnection) throws -> ScanRoot? {
        let stmt = try conn.prepare(
            """
            SELECT id, path, display_name, bookmark_data, access_status, is_paused,
                   created_at, updated_at, last_scanned_at, last_scan_status
            FROM scan_roots
            WHERE id = ?;
            """
        )
        try stmt.bind(id.uuidString, at: 1)
        guard try stmt.step() else { return nil }
        return decodeRoot(from: stmt)
    }

    public static func find(byPath path: String, on conn: SQLiteConnection) throws -> ScanRoot? {
        let stmt = try conn.prepare(
            """
            SELECT id, path, display_name, bookmark_data, access_status, is_paused,
                   created_at, updated_at, last_scanned_at, last_scan_status
            FROM scan_roots
            WHERE path = ?;
            """
        )
        try stmt.bind(path, at: 1)
        guard try stmt.step() else { return nil }
        return decodeRoot(from: stmt)
    }

    public static func updateScanCompletion(
        rootID: UUID,
        accessStatus: RootAccessStatus,
        scannedAt: Date,
        scanStatus: String,
        on conn: SQLiteConnection
    ) throws {
        let stmt = try conn.prepare(
            """
            UPDATE scan_roots
            SET access_status = ?, updated_at = ?, last_scanned_at = ?, last_scan_status = ?
            WHERE id = ?;
            """
        )
        try stmt.bind(accessStatus.rawValue, at: 1)
        try stmt.bind(scannedAt, at: 2)
        try stmt.bind(scannedAt, at: 3)
        try stmt.bind(scanStatus, at: 4)
        try stmt.bind(rootID.uuidString, at: 5)
        try stmt.step()
    }

    public static func remove(id: UUID, on conn: SQLiteConnection) throws {
        let stmt = try conn.prepare("DELETE FROM scan_roots WHERE id = ?;")
        try stmt.bind(id.uuidString, at: 1)
        try stmt.step()
    }

    public static func count(on conn: SQLiteConnection) throws -> Int {
        try conn.scalarInt("SELECT COUNT(*) FROM scan_roots;")
    }

    private static func decodeRoot(from stmt: SQLiteStatement) -> ScanRoot? {
        guard
            let idText = stmt.columnText(0),
            let id = UUID(uuidString: idText),
            let path = stmt.columnText(1),
            let displayName = stmt.columnText(2),
            let statusRaw = stmt.columnText(4),
            let accessStatus = RootAccessStatus(rawValue: statusRaw),
            let createdAt = stmt.columnDate(6),
            let updatedAt = stmt.columnDate(7)
        else {
            return nil
        }

        return ScanRoot(
            id: id,
            path: path,
            displayName: displayName,
            bookmarkData: stmt.columnData(3),
            accessStatus: accessStatus,
            isPaused: stmt.columnBool(5),
            createdAt: createdAt,
            updatedAt: updatedAt,
            lastScannedAt: stmt.columnDate(8),
            lastScanStatus: stmt.columnText(9)
        )
    }
}

/// Persistence operations for `files` and `file_metadata`.
public enum IndexedFileRepository {
    public static func upsert(
        _ file: IndexedFile,
        metadata: FileMetadataRecord?,
        on conn: SQLiteConnection
    ) throws {
        let fileStmt = try conn.prepare(
            """
            INSERT INTO files (
                id, root_id, volume_id, resource_id, path, filename, file_extension,
                uti, size_bytes, created_at, modified_at, revision_token, status,
                last_seen_session_id, indexed_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                root_id = excluded.root_id,
                volume_id = excluded.volume_id,
                resource_id = excluded.resource_id,
                path = excluded.path,
                filename = excluded.filename,
                file_extension = excluded.file_extension,
                uti = excluded.uti,
                size_bytes = excluded.size_bytes,
                created_at = excluded.created_at,
                modified_at = excluded.modified_at,
                revision_token = excluded.revision_token,
                status = excluded.status,
                last_seen_session_id = excluded.last_seen_session_id,
                updated_at = excluded.updated_at;
            """
        )
        try fileStmt.bind(file.id.uuidString, at: 1)
        try fileStmt.bind(file.rootID.uuidString, at: 2)
        try fileStmt.bind(file.identity.volumeIdentifier, at: 3)
        try fileStmt.bind(file.identity.resourceIdentifier, at: 4)
        try fileStmt.bind(file.path, at: 5)
        try fileStmt.bind(file.filename, at: 6)
        try fileStmt.bind(file.fileExtension, at: 7)
        try fileStmt.bind(file.uti, at: 8)
        try fileStmt.bind(file.sizeBytes, at: 9)
        try fileStmt.bind(file.createdAt, at: 10)
        try fileStmt.bind(file.modifiedAt, at: 11)
        try fileStmt.bind(file.identity.revisionToken, at: 12)
        try fileStmt.bind(file.status.rawValue, at: 13)
        try fileStmt.bind(file.lastSeenSessionID?.uuidString, at: 14)
        try fileStmt.bind(file.indexedAt, at: 15)
        try fileStmt.bind(file.updatedAt, at: 16)
        try fileStmt.step()

        if let metadata {
            let metaStmt = try conn.prepare(
                """
                INSERT INTO file_metadata (
                    file_id, localized_kind, is_directory, is_package,
                    is_hidden, is_symbolic_link, content_type_description
                ) VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(file_id) DO UPDATE SET
                    localized_kind = excluded.localized_kind,
                    is_directory = excluded.is_directory,
                    is_package = excluded.is_package,
                    is_hidden = excluded.is_hidden,
                    is_symbolic_link = excluded.is_symbolic_link,
                    content_type_description = excluded.content_type_description;
                """
            )
            try metaStmt.bind(metadata.fileID.uuidString, at: 1)
            try metaStmt.bind(metadata.localizedKind, at: 2)
            try metaStmt.bind(metadata.isDirectory, at: 3)
            try metaStmt.bind(metadata.isPackage, at: 4)
            try metaStmt.bind(metadata.isHidden, at: 5)
            try metaStmt.bind(metadata.isSymbolicLink, at: 6)
            try metaStmt.bind(metadata.contentTypeDescription, at: 7)
            try metaStmt.step()
        }
    }

    public static func markSeen(
        fileID: UUID,
        sessionID: UUID,
        updatedAt: Date,
        on conn: SQLiteConnection
    ) throws {
        let stmt = try conn.prepare(
            """
            UPDATE files
            SET status = ?, last_seen_session_id = ?, updated_at = ?
            WHERE id = ?;
            """
        )
        try stmt.bind(FileStatus.active.rawValue, at: 1)
        try stmt.bind(sessionID.uuidString, at: 2)
        try stmt.bind(updatedAt, at: 3)
        try stmt.bind(fileID.uuidString, at: 4)
        try stmt.step()
    }

    public static func updateStatus(
        fileID: UUID,
        status: FileStatus,
        updatedAt: Date,
        on conn: SQLiteConnection
    ) throws {
        let stmt = try conn.prepare(
            """
            UPDATE files
            SET status = ?, updated_at = ?
            WHERE id = ?;
            """
        )
        try stmt.bind(status.rawValue, at: 1)
        try stmt.bind(updatedAt, at: 2)
        try stmt.bind(fileID.uuidString, at: 3)
        try stmt.step()
    }

    public static func listFiles(
        forRootID rootID: UUID,
        on conn: SQLiteConnection
    ) throws -> [IndexedFile] {
        let stmt = try conn.prepare(
            """
            SELECT id, root_id, volume_id, resource_id, path, filename, file_extension,
                   uti, size_bytes, created_at, modified_at, revision_token, status,
                   last_seen_session_id, indexed_at, updated_at
            FROM files
            WHERE root_id = ?
            ORDER BY path ASC;
            """
        )
        try stmt.bind(rootID.uuidString, at: 1)
        var results: [IndexedFile] = []
        while try stmt.step() {
            if let file = decodeFile(from: stmt) {
                results.append(file)
            }
        }
        return results
    }

    public static func listSummaries(
        rootID: UUID? = nil,
        status: FileStatus? = nil,
        limit: Int = 200,
        offset: Int = 0,
        on conn: SQLiteConnection
    ) throws -> [IndexedFileSummary] {
        var clauses: [String] = []
        if rootID != nil {
            clauses.append("f.root_id = ?")
        }
        if status != nil {
            clauses.append("f.status = ?")
        }
        let whereClause = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")

        let sql = """
            SELECT \(summarySelectColumnsSQL)
            FROM files f
            LEFT JOIN file_metadata m ON m.file_id = f.id
            \(whereClause)
            ORDER BY f.path ASC
            LIMIT ? OFFSET ?;
            """
        let stmt = try conn.prepare(sql)
        var index: Int32 = 1
        if let rootID {
            try stmt.bind(rootID.uuidString, at: index)
            index += 1
        }
        if let status {
            try stmt.bind(status.rawValue, at: index)
            index += 1
        }
        try stmt.bind(max(1, limit), at: index)
        try stmt.bind(max(0, offset), at: index + 1)

        var summaries: [IndexedFileSummary] = []
        while try stmt.step() {
            if let summary = decodeSummary(from: stmt) {
                summaries.append(summary)
            }
        }
        return summaries
    }

    /// Fetches a single `IndexedFileSummary` by file UUID without loading sibling rows.
    public static func findSummary(
        byID fileID: UUID,
        on conn: SQLiteConnection
    ) throws -> IndexedFileSummary? {
        let sql = """
            SELECT \(summarySelectColumnsSQL)
            FROM files f
            LEFT JOIN file_metadata m ON m.file_id = f.id
            WHERE f.id = ?
            LIMIT 1;
            """
        let stmt = try conn.prepare(sql)
        try stmt.bind(fileID.uuidString, at: 1)
        guard try stmt.step() else { return nil }
        return decodeSummary(from: stmt)
    }

    static let summarySelectColumnsSQL = """
        f.id, f.root_id, f.volume_id, f.resource_id, f.path, f.filename,
        f.file_extension, f.uti, f.size_bytes, f.created_at, f.modified_at,
        f.revision_token, f.status, f.last_seen_session_id, f.indexed_at,
        f.updated_at, m.localized_kind, m.is_directory, m.is_package,
        m.is_hidden, m.is_symbolic_link, m.content_type_description
        """

    static func decodeSummary(from stmt: SQLiteStatement) -> IndexedFileSummary? {
        guard let file = decodeFile(from: stmt) else { return nil }
        let metadata: FileMetadataRecord? =
            if stmt.columnIsNull(16) && stmt.columnIsNull(17) && stmt.columnIsNull(21) {
                nil
            } else {
                FileMetadataRecord(
                    fileID: file.id,
                    localizedKind: stmt.columnText(16),
                    isDirectory: stmt.columnBool(17),
                    isPackage: stmt.columnBool(18),
                    isHidden: stmt.columnBool(19),
                    isSymbolicLink: stmt.columnBool(20),
                    contentTypeDescription: stmt.columnText(21)
                )
            }
        return IndexedFileSummary(file: file, metadata: metadata)
    }

    public static func find(
        byID id: UUID,
        on conn: SQLiteConnection
    ) throws -> IndexedFile? {
        let stmt = try conn.prepare(
            """
            SELECT id, root_id, volume_id, resource_id, path, filename, file_extension,
                   uti, size_bytes, created_at, modified_at, revision_token, status,
                   last_seen_session_id, indexed_at, updated_at
            FROM files
            WHERE id = ?;
            """
        )
        try stmt.bind(id.uuidString, at: 1)
        guard try stmt.step() else { return nil }
        return decodeFile(from: stmt)
    }

    public static func find(
        byPath path: String,
        on conn: SQLiteConnection
    ) throws -> IndexedFile? {
        let stmt = try conn.prepare(
            """
            SELECT id, root_id, volume_id, resource_id, path, filename, file_extension,
                   uti, size_bytes, created_at, modified_at, revision_token, status,
                   last_seen_session_id, indexed_at, updated_at
            FROM files
            WHERE path = ?
            ORDER BY updated_at DESC
            LIMIT 1;
            """
        )
        try stmt.bind(path, at: 1)
        guard try stmt.step() else { return nil }
        return decodeFile(from: stmt)
    }

    public static func count(
        rootID: UUID? = nil,
        status: FileStatus? = .active,
        on conn: SQLiteConnection
    ) throws -> Int {
        var clauses: [String] = []
        if rootID != nil { clauses.append("root_id = ?") }
        if status != nil { clauses.append("status = ?") }
        let whereClause = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let stmt = try conn.prepare("SELECT COUNT(*) FROM files \(whereClause);")
        var index: Int32 = 1
        if let rootID {
            try stmt.bind(rootID.uuidString, at: index)
            index += 1
        }
        if let status {
            try stmt.bind(status.rawValue, at: index)
        }
        guard try stmt.step(), let value = stmt.columnInt(0) else { return 0 }
        return value
    }

    private static func decodeFile(from stmt: SQLiteStatement) -> IndexedFile? {
        guard
            let idText = stmt.columnText(0),
            let id = UUID(uuidString: idText),
            let rootIDText = stmt.columnText(1),
            let rootID = UUID(uuidString: rootIDText),
            let path = stmt.columnText(4),
            let filename = stmt.columnText(5),
            let fileExtension = stmt.columnText(6),
            let uti = stmt.columnText(7),
            let sizeBytes = stmt.columnInt64(8),
            let revisionToken = stmt.columnText(11),
            let statusRaw = stmt.columnText(12),
            let status = FileStatus(rawValue: statusRaw),
            let indexedAt = stmt.columnDate(14),
            let updatedAt = stmt.columnDate(15)
        else {
            return nil
        }

        let sessionID = stmt.columnText(13).flatMap(UUID.init(uuidString:))
        let identity = FileIdentity(
            volumeIdentifier: stmt.columnText(2),
            resourceIdentifier: stmt.columnText(3),
            revisionToken: revisionToken
        )

        return IndexedFile(
            id: id,
            rootID: rootID,
            identity: identity,
            path: path,
            filename: filename,
            fileExtension: fileExtension,
            uti: uti,
            sizeBytes: sizeBytes,
            createdAt: stmt.columnDate(9),
            modifiedAt: stmt.columnDate(10),
            status: status,
            lastSeenSessionID: sessionID,
            indexedAt: indexedAt,
            updatedAt: updatedAt
        )
    }
}

/// Persistence operations for `scan_sessions`.
public enum ScanSessionRepository {
    public static func insert(_ session: ScanSession, on conn: SQLiteConnection) throws {
        let stmt = try conn.prepare(
            """
            INSERT INTO scan_sessions (
                id, root_id, trigger_kind, status, started_at, finished_at,
                discovered_count, added_count, updated_count, moved_count,
                deleted_count, inaccessible_count, error_summary
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
        )
        try stmt.bind(session.id.uuidString, at: 1)
        try stmt.bind(session.rootID?.uuidString, at: 2)
        try stmt.bind(session.triggerKind.rawValue, at: 3)
        try stmt.bind(session.status.rawValue, at: 4)
        try stmt.bind(session.startedAt, at: 5)
        try stmt.bind(session.finishedAt, at: 6)
        try stmt.bind(session.discoveredCount, at: 7)
        try stmt.bind(session.addedCount, at: 8)
        try stmt.bind(session.updatedCount, at: 9)
        try stmt.bind(session.movedCount, at: 10)
        try stmt.bind(session.deletedCount, at: 11)
        try stmt.bind(session.inaccessibleCount, at: 12)
        try stmt.bind(session.errorSummary, at: 13)
        try stmt.step()
    }

    public static func complete(_ session: ScanSession, on conn: SQLiteConnection) throws {
        let stmt = try conn.prepare(
            """
            UPDATE scan_sessions
            SET status = ?, finished_at = ?, discovered_count = ?, added_count = ?,
                updated_count = ?, moved_count = ?, deleted_count = ?,
                inaccessible_count = ?, error_summary = ?
            WHERE id = ?;
            """
        )
        try stmt.bind(session.status.rawValue, at: 1)
        try stmt.bind(session.finishedAt, at: 2)
        try stmt.bind(session.discoveredCount, at: 3)
        try stmt.bind(session.addedCount, at: 4)
        try stmt.bind(session.updatedCount, at: 5)
        try stmt.bind(session.movedCount, at: 6)
        try stmt.bind(session.deletedCount, at: 7)
        try stmt.bind(session.inaccessibleCount, at: 8)
        try stmt.bind(session.errorSummary, at: 9)
        try stmt.bind(session.id.uuidString, at: 10)
        try stmt.step()
    }

    public static func listRecent(
        limit: Int = 20,
        on conn: SQLiteConnection
    ) throws -> [ScanSession] {
        let stmt = try conn.prepare(
            """
            SELECT id, root_id, trigger_kind, status, started_at, finished_at,
                   discovered_count, added_count, updated_count, moved_count,
                   deleted_count, inaccessible_count, error_summary
            FROM scan_sessions
            ORDER BY started_at DESC
            LIMIT ?;
            """
        )
        try stmt.bind(max(1, limit), at: 1)
        var sessions: [ScanSession] = []
        while try stmt.step() {
            guard
                let idText = stmt.columnText(0),
                let id = UUID(uuidString: idText),
                let triggerRaw = stmt.columnText(2),
                let triggerKind = ScanTriggerKind(rawValue: triggerRaw),
                let statusRaw = stmt.columnText(3),
                let status = ScanSessionStatus(rawValue: statusRaw),
                let startedAt = stmt.columnDate(4)
            else {
                continue
            }
            sessions.append(
                ScanSession(
                    id: id,
                    rootID: stmt.columnText(1).flatMap(UUID.init(uuidString:)),
                    triggerKind: triggerKind,
                    status: status,
                    startedAt: startedAt,
                    finishedAt: stmt.columnDate(5),
                    discoveredCount: stmt.columnInt(6) ?? 0,
                    addedCount: stmt.columnInt(7) ?? 0,
                    updatedCount: stmt.columnInt(8) ?? 0,
                    movedCount: stmt.columnInt(9) ?? 0,
                    deletedCount: stmt.columnInt(10) ?? 0,
                    inaccessibleCount: stmt.columnInt(11) ?? 0,
                    errorSummary: stmt.columnText(12)
                )
            )
        }
        return sessions
    }

    /// Marks any scan sessions left in `running` state after an unexpected crash as `interrupted`.
    @discardableResult
    public static func markInterruptedSessions(
        finishedAt: Date = Date(),
        on conn: SQLiteConnection
    ) throws -> Int {
        let count = try conn.scalarInt(
            "SELECT COUNT(*) FROM scan_sessions WHERE status = 'running';"
        )
        guard count > 0 else { return 0 }
        let stmt = try conn.prepare(
            """
            UPDATE scan_sessions
            SET status = ?, finished_at = ?, error_summary = COALESCE(error_summary, ?)
            WHERE status = 'running';
            """
        )
        try stmt.bind(ScanSessionStatus.interrupted.rawValue, at: 1)
        try stmt.bind(finishedAt, at: 2)
        try stmt.bind("Previous scan did not finish cleanly.", at: 3)
        try stmt.step()
        return count
    }
}

/// Persistence operations for `processing_jobs`.
public enum ProcessingJobRepository {
    public static func enqueueOrRefresh(
        _ job: ProcessingJob,
        on conn: SQLiteConnection
    ) throws {
        let stmt = try conn.prepare(
            """
            INSERT INTO processing_jobs (
                id, file_id, job_type, priority, status, attempt_count, max_attempts,
                next_retry_at, last_error_code, last_error_detail, file_revision_token,
                created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(file_id, job_type) DO UPDATE SET
                priority = excluded.priority,
                status = CASE
                    WHEN processing_jobs.file_revision_token != excluded.file_revision_token
                        THEN 'queued'
                    ELSE processing_jobs.status
                END,
                attempt_count = CASE
                    WHEN processing_jobs.file_revision_token != excluded.file_revision_token
                        THEN 0
                    ELSE processing_jobs.attempt_count
                END,
                file_revision_token = excluded.file_revision_token,
                updated_at = excluded.updated_at;
            """
        )
        try stmt.bind(job.id.uuidString, at: 1)
        try stmt.bind(job.fileID.uuidString, at: 2)
        try stmt.bind(job.jobType.rawValue, at: 3)
        try stmt.bind(job.priority, at: 4)
        try stmt.bind(job.status.rawValue, at: 5)
        try stmt.bind(job.attemptCount, at: 6)
        try stmt.bind(job.maxAttempts, at: 7)
        try stmt.bind(job.nextRetryAt, at: 8)
        try stmt.bind(job.lastErrorCode, at: 9)
        try stmt.bind(job.lastErrorDetail, at: 10)
        try stmt.bind(job.fileRevisionToken, at: 11)
        try stmt.bind(job.createdAt, at: 12)
        try stmt.bind(job.updatedAt, at: 13)
        try stmt.step()
    }

    public static func count(
        status: ProcessingJobStatus? = nil,
        on conn: SQLiteConnection
    ) throws -> Int {
        if let status {
            let stmt = try conn.prepare("SELECT COUNT(*) FROM processing_jobs WHERE status = ?;")
            try stmt.bind(status.rawValue, at: 1)
            guard try stmt.step(), let value = stmt.columnInt(0) else { return 0 }
            return value
        }
        return try conn.scalarInt("SELECT COUNT(*) FROM processing_jobs;")
    }

    /// Re-queues any jobs left in `running` state after an interruption.
    @discardableResult
    public static func recoverRunningJobs(
        updatedAt: Date = Date(),
        on conn: SQLiteConnection
    ) throws -> Int {
        let count = try conn.scalarInt(
            "SELECT COUNT(*) FROM processing_jobs WHERE status = 'running';"
        )
        guard count > 0 else { return 0 }
        let stmt = try conn.prepare(
            """
            UPDATE processing_jobs
            SET status = ?, updated_at = ?
            WHERE status = 'running';
            """
        )
        try stmt.bind(ProcessingJobStatus.queued.rawValue, at: 1)
        try stmt.bind(updatedAt, at: 2)
        try stmt.step()
        return count
    }

    public static func fetchClaimableJobs(
        limit: Int = 32,
        now: Date = Date(),
        on conn: SQLiteConnection
    ) throws -> [ProcessingJob] {
        let stmt = try conn.prepare(
            """
            SELECT id, file_id, job_type, priority, status, attempt_count, max_attempts,
                   next_retry_at, last_error_code, last_error_detail, file_revision_token,
                   created_at, updated_at
            FROM processing_jobs
            WHERE status = 'queued'
               OR (status = 'retryScheduled' AND (next_retry_at IS NULL OR next_retry_at <= ?))
            ORDER BY priority ASC, created_at ASC
            LIMIT ?;
            """
        )
        try stmt.bind(now, at: 1)
        try stmt.bind(max(1, limit), at: 2)
        var jobs: [ProcessingJob] = []
        while try stmt.step() {
            if let job = decodeJob(from: stmt) {
                jobs.append(job)
            }
        }
        return jobs
    }

    public static func markRunning(
        jobID: UUID,
        now: Date = Date(),
        on conn: SQLiteConnection
    ) throws {
        let stmt = try conn.prepare(
            """
            UPDATE processing_jobs
            SET status = ?, attempt_count = attempt_count + 1, updated_at = ?
            WHERE id = ?;
            """
        )
        try stmt.bind(ProcessingJobStatus.running.rawValue, at: 1)
        try stmt.bind(now, at: 2)
        try stmt.bind(jobID.uuidString, at: 3)
        try stmt.step()
    }

    public static func markCompleted(
        jobID: UUID,
        status: ProcessingJobStatus = .completed,
        errorDetail: String? = nil,
        now: Date = Date(),
        on conn: SQLiteConnection
    ) throws {
        let stmt = try conn.prepare(
            """
            UPDATE processing_jobs
            SET status = ?, next_retry_at = NULL, last_error_code = NULL,
                last_error_detail = ?, updated_at = ?
            WHERE id = ?;
            """
        )
        try stmt.bind(status.rawValue, at: 1)
        try stmt.bind(errorDetail, at: 2)
        try stmt.bind(now, at: 3)
        try stmt.bind(jobID.uuidString, at: 4)
        try stmt.step()
    }

    public static func markRetryOrFailed(
        jobID: UUID,
        errorCode: String,
        errorDetail: String,
        retryDelaySeconds: TimeInterval = 5,
        now: Date = Date(),
        on conn: SQLiteConnection
    ) throws -> ProcessingJobStatus {
        let fetchStmt = try conn.prepare(
            "SELECT attempt_count, max_attempts FROM processing_jobs WHERE id = ?;"
        )
        try fetchStmt.bind(jobID.uuidString, at: 1)
        guard try fetchStmt.step() else {
            return .failed
        }
        let attempts = fetchStmt.columnInt(0) ?? 1
        let maxAttempts = fetchStmt.columnInt(1) ?? 3
        let nextStatus: ProcessingJobStatus = attempts < maxAttempts ? .retryScheduled : .failed
        let nextRetryAt: Date? =
            nextStatus == .retryScheduled
            ? now.addingTimeInterval(retryDelaySeconds * Double(max(1, attempts)))
            : nil

        let updateStmt = try conn.prepare(
            """
            UPDATE processing_jobs
            SET status = ?, next_retry_at = ?, last_error_code = ?,
                last_error_detail = ?, updated_at = ?
            WHERE id = ?;
            """
        )
        try updateStmt.bind(nextStatus.rawValue, at: 1)
        try updateStmt.bind(nextRetryAt, at: 2)
        try updateStmt.bind(errorCode, at: 3)
        try updateStmt.bind(errorDetail, at: 4)
        try updateStmt.bind(now, at: 5)
        try updateStmt.bind(jobID.uuidString, at: 6)
        try updateStmt.step()
        return nextStatus
    }

    public static func listJobs(
        statuses: [ProcessingJobStatus]? = nil,
        limit: Int = 100,
        on conn: SQLiteConnection
    ) throws -> [ProcessingJob] {
        let whereClause: String
        if let statuses, !statuses.isEmpty {
            let placeholders = statuses.map { _ in "?" }.joined(separator: ", ")
            whereClause = "WHERE status IN (\(placeholders))"
        } else {
            whereClause = ""
        }
        let stmt = try conn.prepare(
            """
            SELECT id, file_id, job_type, priority, status, attempt_count, max_attempts,
                   next_retry_at, last_error_code, last_error_detail, file_revision_token,
                   created_at, updated_at
            FROM processing_jobs
            \(whereClause)
            ORDER BY updated_at DESC
            LIMIT ?;
            """
        )
        var index: Int32 = 1
        if let statuses, !statuses.isEmpty {
            for status in statuses {
                try stmt.bind(status.rawValue, at: index)
                index += 1
            }
        }
        try stmt.bind(max(1, limit), at: index)

        var jobs: [ProcessingJob] = []
        while try stmt.step() {
            if let job = decodeJob(from: stmt) {
                jobs.append(job)
            }
        }
        return jobs
    }

    @discardableResult
    public static func resetFailedJobs(
        now: Date = Date(),
        on conn: SQLiteConnection
    ) throws -> Int {
        let count = try conn.scalarInt(
            "SELECT COUNT(*) FROM processing_jobs WHERE status IN ('failed', 'retryScheduled');"
        )
        guard count > 0 else { return 0 }
        let stmt = try conn.prepare(
            """
            UPDATE processing_jobs
            SET status = ?, attempt_count = 0, next_retry_at = NULL,
                last_error_code = NULL, last_error_detail = NULL, updated_at = ?
            WHERE status IN ('failed', 'retryScheduled');
            """
        )
        try stmt.bind(ProcessingJobStatus.queued.rawValue, at: 1)
        try stmt.bind(now, at: 2)
        try stmt.step()
        return count
    }

    private static func decodeJob(from stmt: SQLiteStatement) -> ProcessingJob? {
        guard
            let idText = stmt.columnText(0),
            let id = UUID(uuidString: idText),
            let fileIDText = stmt.columnText(1),
            let fileID = UUID(uuidString: fileIDText),
            let jobTypeRaw = stmt.columnText(2),
            let jobType = ProcessingJobType(rawValue: jobTypeRaw),
            let priority = stmt.columnInt(3),
            let statusRaw = stmt.columnText(4),
            let status = ProcessingJobStatus(rawValue: statusRaw),
            let attemptCount = stmt.columnInt(5),
            let maxAttempts = stmt.columnInt(6),
            let revisionToken = stmt.columnText(10),
            let createdAt = stmt.columnDate(11),
            let updatedAt = stmt.columnDate(12)
        else {
            return nil
        }

        return ProcessingJob(
            id: id,
            fileID: fileID,
            jobType: jobType,
            priority: priority,
            status: status,
            attemptCount: attemptCount,
            maxAttempts: maxAttempts,
            nextRetryAt: stmt.columnDate(7),
            lastErrorCode: stmt.columnText(8),
            lastErrorDetail: stmt.columnText(9),
            fileRevisionToken: revisionToken,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

/// Persistence operations for `file_content` and `file_pages`.
public enum FileContentRepository {
    public static func upsert(
        _ content: FileContentRecord,
        pages: [FilePageRecord],
        on conn: SQLiteConnection
    ) throws {
        let warningsJSON: String?
        if content.warnings.isEmpty {
            warningsJSON = nil
        } else if let data = try? JSONEncoder().encode(content.warnings) {
            warningsJSON = String(decoding: data, as: UTF8.self)
        } else {
            warningsJSON = nil
        }

        let contentStmt = try conn.prepare(
            """
            INSERT INTO file_content (
                file_id, extractor_id, extractor_version, status, full_text,
                page_count, character_count, warnings_json, file_revision_token, extracted_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(file_id) DO UPDATE SET
                extractor_id = excluded.extractor_id,
                extractor_version = excluded.extractor_version,
                status = excluded.status,
                full_text = excluded.full_text,
                page_count = excluded.page_count,
                character_count = excluded.character_count,
                warnings_json = excluded.warnings_json,
                file_revision_token = excluded.file_revision_token,
                extracted_at = excluded.extracted_at;
            """
        )
        try contentStmt.bind(content.fileID.uuidString, at: 1)
        try contentStmt.bind(content.extractorID, at: 2)
        try contentStmt.bind(content.extractorVersion, at: 3)
        try contentStmt.bind(content.status.rawValue, at: 4)
        try contentStmt.bind(content.fullText, at: 5)
        try contentStmt.bind(content.pageCount, at: 6)
        try contentStmt.bind(content.characterCount, at: 7)
        try contentStmt.bind(warningsJSON, at: 8)
        try contentStmt.bind(content.fileRevisionToken, at: 9)
        try contentStmt.bind(content.extractedAt, at: 10)
        try contentStmt.step()

        let deletePagesStmt = try conn.prepare("DELETE FROM file_pages WHERE file_id = ?;")
        try deletePagesStmt.bind(content.fileID.uuidString, at: 1)
        try deletePagesStmt.step()

        for page in pages {
            let pageStmt = try conn.prepare(
                """
                INSERT INTO file_pages (
                    id, file_id, page_number, label, source_kind, text,
                    recognition_level, detected_language
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
                """
            )
            try pageStmt.bind(page.id.uuidString, at: 1)
            try pageStmt.bind(page.fileID.uuidString, at: 2)
            try pageStmt.bind(page.pageNumber, at: 3)
            try pageStmt.bind(page.label, at: 4)
            try pageStmt.bind(page.sourceKind.rawValue, at: 5)
            try pageStmt.bind(page.text, at: 6)
            try pageStmt.bind(page.recognitionLevel, at: 7)
            try pageStmt.bind(page.detectedLanguage, at: 8)
            try pageStmt.step()
        }
    }

    public static func find(
        fileID: UUID,
        on conn: SQLiteConnection
    ) throws -> FileContentRecord? {
        let stmt = try conn.prepare(
            """
            SELECT file_id, extractor_id, extractor_version, status, full_text,
                   page_count, character_count, warnings_json, file_revision_token, extracted_at
            FROM file_content
            WHERE file_id = ?;
            """
        )
        try stmt.bind(fileID.uuidString, at: 1)
        guard try stmt.step() else { return nil }
        guard
            let fileIDText = stmt.columnText(0),
            let parsedFileID = UUID(uuidString: fileIDText),
            let extractorID = stmt.columnText(1),
            let extractorVersion = stmt.columnText(2),
            let statusRaw = stmt.columnText(3),
            let status = ContentExtractionStatus(rawValue: statusRaw),
            let fullText = stmt.columnText(4),
            let pageCount = stmt.columnInt(5),
            let characterCount = stmt.columnInt(6),
            let revisionToken = stmt.columnText(8),
            let extractedAt = stmt.columnDate(9)
        else {
            return nil
        }

        var warnings: [String] = []
        if let warningsJSON = stmt.columnText(7),
            let decoded = try? JSONDecoder().decode([String].self, from: Data(warningsJSON.utf8))
        {
            warnings = decoded
        }

        return FileContentRecord(
            fileID: parsedFileID,
            extractorID: extractorID,
            extractorVersion: extractorVersion,
            status: status,
            fullText: fullText,
            pageCount: pageCount,
            characterCount: characterCount,
            warnings: warnings,
            fileRevisionToken: revisionToken,
            extractedAt: extractedAt
        )
    }

    public static func listPages(
        fileID: UUID,
        on conn: SQLiteConnection
    ) throws -> [FilePageRecord] {
        let stmt = try conn.prepare(
            """
            SELECT id, file_id, page_number, label, source_kind, text,
                   recognition_level, detected_language
            FROM file_pages
            WHERE file_id = ?
            ORDER BY page_number ASC;
            """
        )
        try stmt.bind(fileID.uuidString, at: 1)
        var pages: [FilePageRecord] = []
        while try stmt.step() {
            guard
                let idText = stmt.columnText(0),
                let id = UUID(uuidString: idText),
                let fileIDText = stmt.columnText(1),
                let parsedFileID = UUID(uuidString: fileIDText),
                let pageNumber = stmt.columnInt(2),
                let sourceKindRaw = stmt.columnText(4),
                let sourceKind = ExtractedSourceKind(rawValue: sourceKindRaw),
                let text = stmt.columnText(5)
            else {
                continue
            }
            pages.append(
                FilePageRecord(
                    id: id,
                    fileID: parsedFileID,
                    pageNumber: pageNumber,
                    label: stmt.columnText(3),
                    sourceKind: sourceKind,
                    text: text,
                    recognitionLevel: stmt.columnText(6),
                    detectedLanguage: stmt.columnText(7)
                )
            )
        }
        return pages
    }

    public static func count(
        status: ContentExtractionStatus? = nil,
        on conn: SQLiteConnection
    ) throws -> Int {
        if let status {
            let stmt = try conn.prepare("SELECT COUNT(*) FROM file_content WHERE status = ?;")
            try stmt.bind(status.rawValue, at: 1)
            guard try stmt.step(), let value = stmt.columnInt(0) else { return 0 }
            return value
        }
        return try conn.scalarInt("SELECT COUNT(*) FROM file_content;")
    }
}
