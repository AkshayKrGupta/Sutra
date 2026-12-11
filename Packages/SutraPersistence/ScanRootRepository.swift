import Foundation
import SutraCore

/// Persistence operations for `scan_roots`.
public enum ScanRootRepository {
    private static let baseColumns = """
        id, path, display_name, bookmark_data, access_status, is_paused,
        created_at, updated_at, last_scanned_at, last_scan_status
        """

    public static func upsert(_ root: ScanRoot, on conn: SQLiteConnection) throws {
        let hasExclusions = try hasExclusionPatternsColumn(on: conn)
        let exclusionsJSON = encodePatterns(root.exclusionPatterns)

        let sql: String
        if hasExclusions {
            sql = """
                INSERT INTO scan_roots (
                    id, path, display_name, bookmark_data, access_status, is_paused,
                    created_at, updated_at, last_scanned_at, last_scan_status,
                    exclusion_patterns_json
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    path = excluded.path,
                    display_name = excluded.display_name,
                    bookmark_data = COALESCE(excluded.bookmark_data, scan_roots.bookmark_data),
                    access_status = excluded.access_status,
                    is_paused = excluded.is_paused,
                    updated_at = excluded.updated_at,
                    last_scanned_at = COALESCE(excluded.last_scanned_at, scan_roots.last_scanned_at),
                    last_scan_status = COALESCE(excluded.last_scan_status, scan_roots.last_scan_status),
                    exclusion_patterns_json = excluded.exclusion_patterns_json;
                """
        } else {
            sql = """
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
        }

        let stmt = try conn.prepare(sql)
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
        if hasExclusions {
            try stmt.bind(exclusionsJSON, at: 11)
        }
        try stmt.step()
    }

    public static func listAll(on conn: SQLiteConnection) throws -> [ScanRoot] {
        let hasExclusions = try hasExclusionPatternsColumn(on: conn)
        let columns = hasExclusions ? "\(baseColumns), exclusion_patterns_json" : baseColumns
        let stmt = try conn.prepare(
            "SELECT \(columns) FROM scan_roots ORDER BY created_at ASC, path ASC;"
        )
        var roots: [ScanRoot] = []
        while try stmt.step() {
            if let root = decodeRoot(from: stmt, includesExclusions: hasExclusions) {
                roots.append(root)
            }
        }
        return roots
    }

    public static func find(byID id: UUID, on conn: SQLiteConnection) throws -> ScanRoot? {
        let hasExclusions = try hasExclusionPatternsColumn(on: conn)
        let columns = hasExclusions ? "\(baseColumns), exclusion_patterns_json" : baseColumns
        let stmt = try conn.prepare("SELECT \(columns) FROM scan_roots WHERE id = ?;")
        try stmt.bind(id.uuidString, at: 1)
        guard try stmt.step() else { return nil }
        return decodeRoot(from: stmt, includesExclusions: hasExclusions)
    }

    public static func find(byPath path: String, on conn: SQLiteConnection) throws -> ScanRoot? {
        let hasExclusions = try hasExclusionPatternsColumn(on: conn)
        let columns = hasExclusions ? "\(baseColumns), exclusion_patterns_json" : baseColumns
        let stmt = try conn.prepare("SELECT \(columns) FROM scan_roots WHERE path = ?;")
        try stmt.bind(path, at: 1)
        guard try stmt.step() else { return nil }
        return decodeRoot(from: stmt, includesExclusions: hasExclusions)
    }

    public static func updateExclusionPatterns(
        rootID: UUID,
        patterns: [String],
        updatedAt: Date = Date(),
        on conn: SQLiteConnection
    ) throws {
        guard try hasExclusionPatternsColumn(on: conn) else { return }
        let normalized = ScanRootExclusionMatcher.normalizePatterns(patterns)
        let stmt = try conn.prepare(
            """
            UPDATE scan_roots
            SET exclusion_patterns_json = ?, updated_at = ?
            WHERE id = ?;
            """
        )
        try stmt.bind(encodePatterns(normalized), at: 1)
        try stmt.bind(updatedAt, at: 2)
        try stmt.bind(rootID.uuidString, at: 3)
        try stmt.step()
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

    private static func hasExclusionPatternsColumn(on conn: SQLiteConnection) throws -> Bool {
        let stmt = try conn.prepare("PRAGMA table_info(scan_roots);")
        while try stmt.step() {
            if stmt.columnText(1) == "exclusion_patterns_json" {
                return true
            }
        }
        return false
    }

    private static func encodePatterns(_ patterns: [String]) -> String {
        let normalized = ScanRootExclusionMatcher.normalizePatterns(patterns)
        guard let data = try? JSONEncoder().encode(normalized),
            let text = String(data: data, encoding: .utf8)
        else {
            return "[]"
        }
        return text
    }

    private static func decodePatterns(_ raw: String?) -> [String] {
        guard let raw, let data = raw.data(using: .utf8),
            let decoded = try? JSONDecoder().decode([String].self, from: data)
        else {
            return []
        }
        return ScanRootExclusionMatcher.normalizePatterns(decoded)
    }

    private static func decodeRoot(
        from stmt: SQLiteStatement,
        includesExclusions: Bool
    ) -> ScanRoot? {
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

        let patterns = includesExclusions ? decodePatterns(stmt.columnText(10)) : []
        return ScanRoot(
            id: id,
            path: path,
            displayName: displayName,
            bookmarkData: stmt.columnData(3),
            accessStatus: accessStatus,
            isPaused: stmt.columnBool(5),
            exclusionPatterns: patterns,
            createdAt: createdAt,
            updatedAt: updatedAt,
            lastScannedAt: stmt.columnDate(8),
            lastScanStatus: stmt.columnText(9)
        )
    }
}
