import Foundation
import Testing

@testable import SutraCore
@testable import SutraExtraction
@testable import SutraFileSystem
@testable import SutraPersistence
@testable import SutraProcessing

@Suite("SutraProcessing Worker & Recovery Tests")
struct SutraProcessingTests {
    private func makeSandbox() throws -> (base: URL, storagePaths: SutraStoragePaths) {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraProcTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Corpus", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        return (base, storage)
    }

    @Test(
        "Worker extracts supported corpus, skips unsupported binary, and records failures without crashing"
    )
    func endToEndExtractionWorker() async throws {
        let (base, storage) = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let folder = base.appending(path: "Corpus", directoryHint: .isDirectory)
        try Data("Sutra architecture notes".utf8).write(to: folder.appending(path: "notes.txt"))
        try Data("# Roadmap\nM2 extraction".utf8).write(to: folder.appending(path: "roadmap.md"))
        try Data([0x00, 0xFF, 0x10]).write(to: folder.appending(path: "blob.bin"))

        let db = try SutraDatabase(databaseURL: storage.databaseFileURL, mode: .readWrite)
        let scanner = FolderScanService(database: db, storagePaths: storage)
        let root = try await scanner.addRoot(at: folder)
        _ = try await scanner.scanRoot(id: root.id)

        let worker = ExtractionJobWorker(database: db, maxConcurrentJobs: 2)
        let pass = try await worker.processPendingJobs()

        #expect(pass.processedCount == 3)
        #expect(pass.extractedCount == 2)
        #expect(pass.skippedCount == 1)
        #expect(pass.failedCount == 0)

        let files = try await db.read { conn in
            try IndexedFileRepository.listFiles(forRootID: root.id, on: conn)
        }
        let notes = try #require(files.first(where: { $0.filename == "notes.txt" }))
        let content = try await db.read { conn in
            try FileContentRepository.find(fileID: notes.id, on: conn)
        }
        #expect(content?.status == .extracted)
        #expect(content?.fullText.contains("Sutra architecture notes") == true)

        // Second pass should be a no-op since all jobs are completed/skipped.
        let secondPass = try await worker.processPendingJobs()
        #expect(secondPass.processedCount == 0)
    }

    @Test("Worker checks file revision before committing and skips stale extraction")
    func staleRevisionGuard() async throws {
        let (base, storage) = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let folder = base.appending(path: "Corpus", directoryHint: .isDirectory)
        let fileURL = folder.appending(path: "changing.txt")
        try Data("v1".utf8).write(to: fileURL)

        let db = try SutraDatabase(databaseURL: storage.databaseFileURL, mode: .readWrite)
        let scanner = FolderScanService(database: db, storagePaths: storage)
        let root = try await scanner.addRoot(at: folder)
        _ = try await scanner.scanRoot(id: root.id)

        // Simulate a file revision change in the DB after job creation.
        let files = try await db.read { conn in
            try IndexedFileRepository.listFiles(forRootID: root.id, on: conn)
        }
        let original = try #require(files.first)
        let updatedRecord = IndexedFile(
            id: original.id,
            rootID: original.rootID,
            identity: FileIdentity(
                volumeIdentifier: original.identity.volumeIdentifier,
                resourceIdentifier: original.identity.resourceIdentifier,
                revisionToken: "newer-revision-token"
            ),
            path: original.path,
            filename: original.filename,
            fileExtension: original.fileExtension,
            uti: original.uti,
            sizeBytes: original.sizeBytes,
            createdAt: original.createdAt,
            modifiedAt: original.modifiedAt,
            status: .active,
            lastSeenSessionID: original.lastSeenSessionID,
            indexedAt: original.indexedAt,
            updatedAt: Date()
        )
        try await db.write { conn in
            try IndexedFileRepository.upsert(updatedRecord, metadata: nil, on: conn)
        }

        let worker = ExtractionJobWorker(database: db)
        let pass = try await worker.processPendingJobs()
        #expect(pass.skippedCount == 1)
        #expect(pass.extractedCount == 0)
    }
}
