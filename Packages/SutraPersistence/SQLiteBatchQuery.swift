import Foundation

/// Shared chunked `IN (...)` query helper so batch lookups stay well within SQLite's bind-parameter limit.
enum SQLiteBatchQuery {
    static let maxParametersPerChunk = 450

    static func forEachUniqueUUIDChunk(
        _ ids: [UUID],
        chunkSize: Int = maxParametersPerChunk,
        body: (_ chunk: ArraySlice<UUID>, _ placeholders: String) throws -> Void
    ) throws {
        guard !ids.isEmpty else { return }

        var unique: [UUID] = []
        unique.reserveCapacity(ids.count)
        var seen: Set<UUID> = []
        seen.reserveCapacity(ids.count)
        for id in ids where seen.insert(id).inserted {
            unique.append(id)
        }

        let boundedChunkSize = max(1, min(chunkSize, maxParametersPerChunk))
        var start = 0
        while start < unique.count {
            let end = min(start + boundedChunkSize, unique.count)
            let slice = unique[start..<end]
            let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ", ")
            try body(slice, placeholders)
            start = end
        }
    }

    static func bindUUIDs(
        _ chunk: ArraySlice<UUID>,
        startingAt startIndex: Int32 = 1,
        to statement: SQLiteStatement
    ) throws {
        var index = startIndex
        for id in chunk {
            try statement.bind(id.uuidString, at: index)
            index += 1
        }
    }
}
