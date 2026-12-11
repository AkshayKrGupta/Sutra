import Foundation
import SutraCore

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
