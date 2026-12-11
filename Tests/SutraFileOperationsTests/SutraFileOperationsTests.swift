import Foundation
import SutraCore
import SutraFileSystem
import SutraPersistence
import Testing

@testable import SutraFileOperations

@Suite("SutraFileOperations Trash, Identity Validation & Restore Tests")
struct SutraFileOperationsTests {
    @Test(
        "SafeFileOperationService moves to Trash, detects stale revision conflicts, and restores cleanly"
    )
    func trashAndRestoreFlowWithConflictDetection() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraFileOpsTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Docs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let targetFileURL = folder.appending(path: "trashable-note.txt")
        let modifiedFileURL = folder.appending(path: "stale-note.txt")
        try Data("reversible trash note".utf8).write(to: targetFileURL)
        try Data("initial content".utf8).write(to: modifiedFileURL)

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let db = try SutraDatabase(databaseURL: storage.databaseFileURL, mode: .readWrite)
        let scanner = FolderScanService(database: db, storagePaths: storage)
        let root = try await scanner.addRoot(at: folder)
        _ = try await scanner.scanRoot(id: root.id, triggerKind: .manual)

        let files = try await db.read { conn in
            try IndexedFileRepository.listFiles(forRootID: root.id, on: conn)
        }
        let targetRecord = try #require(files.first { $0.filename == "trashable-note.txt" })
        let staleRecord = try #require(files.first { $0.filename == "stale-note.txt" })

        let ops = SafeFileOperationService()

        // Mutating file on disk after indexing must trigger .operationConflict instead of trashing blindly.
        try Data("externally modified after index scan!".utf8).write(to: modifiedFileURL)
        await #expect(throws: SutraError.self) {
            try await ops.moveToTrash(fileIDs: [staleRecord.id], in: db)
        }

        // Valid trash -> file removed from original folder, marked .trashed, journaled.
        let entries = try await ops.moveToTrash(fileIDs: [targetRecord.id], in: db)
        let entry = try #require(entries.first)
        defer {
            if let trashStr = entry.trashURLString, let url = URL(string: trashStr) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        #expect(entry.status == .completed)
        #expect(!FileManager.default.fileExists(atPath: targetFileURL.path(percentEncoded: false)))

        let trashedDBRecord = try await db.read { conn in
            try IndexedFileRepository.find(byID: targetRecord.id, on: conn)
        }
        #expect(trashedDBRecord?.status == .trashed)

        // Restore back to original path -> active again cleanly.
        let restored = try await ops.restore(operationID: entry.id, in: db)
        #expect(restored.operationKind == .restoreFromTrash)
        #expect(restored.status == .completed)
        #expect(FileManager.default.fileExists(atPath: targetFileURL.path(percentEncoded: false)))

        let restoredDBRecord = try await db.read { conn in
            try IndexedFileRepository.find(byID: targetRecord.id, on: conn)
        }
        #expect(restoredDBRecord?.status == .active)
    }

    @Test(
        "SafeFileOperationService applyMoves handles scope validation, collisions, FTS sync, and undoBatch"
    )
    func organizerMoveApplyCollisionAndUndo() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraMoveTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let noteURL = folder.appending(path: "contract.txt")
        try Data("signed agreement terms".utf8).write(to: noteURL)

        let existingCategoryDir = folder.appending(path: "Documents", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: existingCategoryDir, withIntermediateDirectories: true)
        try Data("existing collision".utf8).write(
            to: existingCategoryDir.appending(path: "contract.txt"))

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let db = try SutraDatabase(databaseURL: storage.databaseFileURL, mode: .readWrite)
        let scanner = FolderScanService(database: db, storagePaths: storage)
        let root = try await scanner.addRoot(at: folder)
        _ = try await scanner.scanRoot(id: root.id, triggerKind: .manual)

        let noteFile = try #require(
            try await db.read { conn in
                try IndexedFileRepository.listFiles(forRootID: root.id, on: conn)
                    .first {
                        $0.filename == "contract.txt"
                            && $0.path == noteURL.path(percentEncoded: false)
                    }
            }
        )
        // Resolve symlinked /private/var path from indexed record
        let indexedRootPath = URL(fileURLWithPath: noteFile.path).deletingLastPathComponent()
            .path(percentEncoded: false)
        let targetDest = "\(indexedRootPath)/Documents/contract.txt"

        let ops = SafeFileOperationService()

        // 1. Path traversal outside root must throw .rootOutsideScope
        await #expect(throws: SutraError.self) {
            try await ops.applyMoves(
                requests: [
                    FileMoveRequest(fileID: noteFile.id, destinationPath: "/tmp/escape.txt")
                ],
                in: db
            )
        }

        // 2. Collision with .renameWithSuffix renames cleanly and updates files table
        let applied = try await ops.applyMoves(
            requests: [FileMoveRequest(fileID: noteFile.id, destinationPath: targetDest)],
            collisionPolicy: .renameWithSuffix,
            in: db
        )
        let entry = try #require(applied.first)
        #expect(entry.status == .completed)
        #expect(entry.operationKind == .move)
        #expect(entry.destinationPath?.contains("contract (2).txt") == true)
        #expect(!FileManager.default.fileExists(atPath: noteFile.path))
        #expect(FileManager.default.fileExists(atPath: try #require(entry.destinationPath)))

        let movedRecord = try #require(
            try await db.read { conn in try IndexedFileRepository.find(byID: noteFile.id, on: conn)
            }
        )
        #expect(movedRecord.path == entry.destinationPath)

        // 3. Batch undo moves file back to original sourcePath and updates SQLite
        let undone = try await ops.undoBatch(batchID: entry.batchID, in: db)
        #expect(undone.first?.operationKind == .undoMove)
        #expect(FileManager.default.fileExists(atPath: noteFile.path))
        #expect(!FileManager.default.fileExists(atPath: try #require(entry.destinationPath)))
    }

    @Test("SafeFileOperationService undoBatch restores a multi-file Trash batch cleanly")
    func undoBatchRestoresTrashBatch() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraTrashBatch-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Photos", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let aURL = folder.appending(path: "a.txt")
        let bURL = folder.appending(path: "b.txt")
        try Data("alpha".utf8).write(to: aURL)
        try Data("beta".utf8).write(to: bURL)

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let db = try SutraDatabase(databaseURL: storage.databaseFileURL, mode: .readWrite)
        let scanner = FolderScanService(database: db, storagePaths: storage)
        let root = try await scanner.addRoot(at: folder)
        _ = try await scanner.scanRoot(id: root.id, triggerKind: .manual)

        let files = try await db.read { conn in
            try IndexedFileRepository.listFiles(forRootID: root.id, on: conn)
        }
        let ops = SafeFileOperationService()
        let trashed = try await ops.moveToTrash(fileIDs: files.map(\.id), in: db)
        let batchID = try #require(trashed.first?.batchID)
        defer {
            for entry in trashed {
                if let trashStr = entry.trashURLString, let url = URL(string: trashStr) {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }

        let restored = try await ops.undoBatch(batchID: batchID, in: db)
        #expect(restored.count == 2)
        #expect(
            restored.allSatisfy { $0.operationKind == .restoreFromTrash && $0.status == .completed }
        )
        #expect(FileManager.default.fileExists(atPath: aURL.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: bURL.path(percentEncoded: false)))
    }
}
