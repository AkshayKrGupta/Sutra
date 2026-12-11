import Foundation
import SutraCore

/// Persistence operations for `smart_collections` (M9).
public enum SmartCollectionRepository {
    private static let seededAppSettingKey = "smart_collections_seeded_v1"

    public static func upsert(_ collection: SmartCollection, on conn: SQLiteConnection) throws {
        let stmt = try conn.prepare(
            """
            INSERT INTO smart_collections (
                id, name, symbol_name, raw_query, root_id, sort_order, is_built_in, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                name = excluded.name,
                symbol_name = excluded.symbol_name,
                raw_query = excluded.raw_query,
                root_id = excluded.root_id,
                sort_order = excluded.sort_order,
                is_built_in = excluded.is_built_in,
                updated_at = excluded.updated_at;
            """
        )
        try stmt.bind(collection.id.uuidString, at: 1)
        try stmt.bind(collection.name, at: 2)
        try stmt.bind(collection.symbolName, at: 3)
        try stmt.bind(collection.rawQuery, at: 4)
        try stmt.bind(collection.rootID?.uuidString, at: 5)
        try stmt.bind(collection.sortOrder, at: 6)
        try stmt.bind(collection.isBuiltIn, at: 7)
        try stmt.bind(collection.createdAt, at: 8)
        try stmt.bind(collection.updatedAt, at: 9)
        try stmt.step()
    }

    public static func listAll(on conn: SQLiteConnection) throws -> [SmartCollection] {
        let stmt = try conn.prepare(
            """
            SELECT id, name, symbol_name, raw_query, root_id, sort_order, is_built_in, created_at, updated_at
            FROM smart_collections
            ORDER BY sort_order ASC, created_at ASC, name ASC;
            """
        )
        var collections: [SmartCollection] = []
        while try stmt.step() {
            if let item = decode(from: stmt) {
                collections.append(item)
            }
        }
        return collections
    }

    public static func find(byID id: UUID, on conn: SQLiteConnection) throws -> SmartCollection? {
        let stmt = try conn.prepare(
            """
            SELECT id, name, symbol_name, raw_query, root_id, sort_order, is_built_in, created_at, updated_at
            FROM smart_collections
            WHERE id = ?
            LIMIT 1;
            """
        )
        try stmt.bind(id.uuidString, at: 1)
        guard try stmt.step() else { return nil }
        return decode(from: stmt)
    }

    public static func find(
        byName name: String, on conn: SQLiteConnection
    ) throws -> SmartCollection? {
        let stmt = try conn.prepare(
            """
            SELECT id, name, symbol_name, raw_query, root_id, sort_order, is_built_in, created_at, updated_at
            FROM smart_collections
            WHERE LOWER(name) = LOWER(?)
            LIMIT 1;
            """
        )
        try stmt.bind(name.trimmingCharacters(in: .whitespacesAndNewlines), at: 1)
        guard try stmt.step() else { return nil }
        return decode(from: stmt)
    }

    public static func delete(id: UUID, on conn: SQLiteConnection) throws {
        let stmt = try conn.prepare("DELETE FROM smart_collections WHERE id = ?;")
        try stmt.bind(id.uuidString, at: 1)
        try stmt.step()
    }

    public static func count(on conn: SQLiteConnection) throws -> Int {
        try conn.scalarInt("SELECT COUNT(*) FROM smart_collections;")
    }

    /// Seeds default Smart Collections once so deleting them later respects user intent.
    @discardableResult
    public static func seedStarterCollectionsIfNeeded(
        now: Date = Date(),
        on conn: SQLiteConnection
    ) throws -> Bool {
        let checkStmt = try conn.prepare(
            "SELECT 1 FROM app_settings WHERE key = ? LIMIT 1;"
        )
        try checkStmt.bind(seededAppSettingKey, at: 1)
        if try checkStmt.step() {
            return false
        }

        if try count(on: conn) == 0 {
            let starters = [
                SmartCollection(
                    name: "Recent PDFs",
                    symbolName: "doc.richtext",
                    rawQuery: "type:pdf",
                    sortOrder: 0,
                    isBuiltIn: true,
                    createdAt: now,
                    updatedAt: now
                ),
                SmartCollection(
                    name: "Large Files (>100 MB)",
                    symbolName: "externaldrive.badge.timemachine",
                    rawQuery: "size:>100MB",
                    sortOrder: 1,
                    isBuiltIn: true,
                    createdAt: now,
                    updatedAt: now
                ),
                SmartCollection(
                    name: "Scanned & OCR Text",
                    symbolName: "text.viewfinder",
                    rawQuery: "scope:ocr",
                    sortOrder: 2,
                    isBuiltIn: true,
                    createdAt: now,
                    updatedAt: now
                ),
            ]
            for starter in starters {
                try upsert(starter, on: conn)
            }
        }

        let markStmt = try conn.prepare(
            """
            INSERT INTO app_settings (key, value_json, updated_at)
            VALUES (?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json, updated_at = excluded.updated_at;
            """
        )
        try markStmt.bind(seededAppSettingKey, at: 1)
        try markStmt.bind("true", at: 2)
        try markStmt.bind(now, at: 3)
        try markStmt.step()
        return true
    }

    private static func decode(from stmt: SQLiteStatement) -> SmartCollection? {
        guard
            let idText = stmt.columnText(0),
            let id = UUID(uuidString: idText),
            let name = stmt.columnText(1),
            let symbolName = stmt.columnText(2),
            let rawQuery = stmt.columnText(3),
            let sortOrder = stmt.columnInt(5),
            let createdAt = stmt.columnDate(7),
            let updatedAt = stmt.columnDate(8)
        else {
            return nil
        }
        return SmartCollection(
            id: id,
            name: name,
            symbolName: symbolName,
            rawQuery: rawQuery,
            rootID: stmt.columnText(4).flatMap(UUID.init(uuidString:)),
            sortOrder: sortOrder,
            isBuiltIn: stmt.columnBool(6),
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}
