import Foundation
import SutraCore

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
