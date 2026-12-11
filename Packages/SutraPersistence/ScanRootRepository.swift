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
