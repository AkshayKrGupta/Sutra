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
}
