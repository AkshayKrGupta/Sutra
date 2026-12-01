import Foundation
import Testing

@testable import SutraCore
@testable import SutraPersistence

@Suite("SutraPersistence SQLite & Migrations Tests")
struct SutraPersistenceTests {
    private func makeTempDatabaseURL() throws -> (dir: URL, dbURL: URL) {
        let dir = FileManager.default.temporaryDirectory
            .appending(
                path: "SutraPersistenceTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (dir, dir.appending(path: "sutra.sqlite", directoryHint: .notDirectory))
    }

    @Test("Read-only open fails cleanly when database does not exist")
    func readOnlyMissingDatabase() throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(throws: SutraError.self) {
            _ = try SutraDatabase(databaseURL: dbURL, mode: .readOnly)
        }
        #expect(!FileManager.default.fileExists(atPath: dbURL.path(percentEncoded: false)))
    }

    @Test("Read-write open runs migrations idempotently and passes integrity check")
    func migrationsAndIntegrity() async throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        do {
            let db = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
            let version = try await db.currentSchemaVersion()
            let healthy = try await db.verifyIntegrity()
            #expect(version == SchemaMigrations.latestVersion)
            #expect(healthy)
        }

        // Re-opening should be idempotent.
        let roDB = try SutraDatabase(databaseURL: dbURL, mode: .readOnly)
        let roVersion = try await roDB.currentSchemaVersion()
        #expect(roVersion == SchemaMigrations.latestVersion)
    }

    @Test("Exclusive writer lease blocks a second simultaneous writer")
    func exclusiveWriterLease() throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let firstWriter: SutraDatabase? = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        #expect(firstWriter != nil)

        do {
            _ = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
            Issue.record("Expected second simultaneous readWrite database to fail writer lock")
        } catch let error as SutraError {
            #expect(error.code == .writerLockUnavailable)
        }
    }

    @Test("Crash recovery marks interrupted sessions and re-queues running jobs")
    func interruptedSessionAndJobRecovery() async throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        let root = ScanRoot(path: "/tmp/example", displayName: "example")
        let file = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "10:1"),
            path: "/tmp/example/doc.txt",
            filename: "doc.txt",
            fileExtension: "txt",
            uti: "public.plain-text",
            sizeBytes: 10,
            createdAt: nil,
            modifiedAt: nil
        )
        let runningSession = ScanSession(
            rootID: root.id,
            triggerKind: .manual,
            status: .running
        )
        let runningJob = ProcessingJob(
            fileID: file.id,
            jobType: .textExtraction,
            status: .running,
            fileRevisionToken: "10:1"
        )

        try await db.write { conn in
            try ScanRootRepository.upsert(root, on: conn)
            try IndexedFileRepository.upsert(file, metadata: nil, on: conn)
            try ScanSessionRepository.insert(runningSession, on: conn)
            try ProcessingJobRepository.enqueueOrRefresh(runningJob, on: conn)
        }

        let recovered = try await db.write { conn in
            let sessions = try ScanSessionRepository.markInterruptedSessions(on: conn)
            let jobs = try ProcessingJobRepository.recoverRunningJobs(on: conn)
            return (sessions, jobs)
        }

        #expect(recovered.0 == 1)
        #expect(recovered.1 == 1)

        let recentSessions = try await db.read { conn in
            try ScanSessionRepository.listRecent(limit: 5, on: conn)
        }
        #expect(recentSessions.first?.status == .interrupted)

        let queuedJobs = try await db.read { conn in
            try ProcessingJobRepository.count(status: .queued, on: conn)
        }
        #expect(queuedJobs == 1)
    }

    @Test("Removing a scan root cascades to its indexed files and jobs")
    func rootRemovalCascades() async throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        let root = ScanRoot(path: "/tmp/cascade", displayName: "cascade")
        let file = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "5:1"),
            path: "/tmp/cascade/a.txt",
            filename: "a.txt",
            fileExtension: "txt",
            uti: "public.plain-text",
            sizeBytes: 5,
            createdAt: nil,
            modifiedAt: nil
        )
        let job = ProcessingJob(
            fileID: file.id,
            jobType: .textExtraction,
            fileRevisionToken: "5:1"
        )

        try await db.write { conn in
            try ScanRootRepository.upsert(root, on: conn)
            try IndexedFileRepository.upsert(
                file,
                metadata: FileMetadataRecord(fileID: file.id, localizedKind: "Plain Text"),
                on: conn
            )
            try ProcessingJobRepository.enqueueOrRefresh(job, on: conn)
        }

        try await db.write { conn in
            try ScanRootRepository.remove(id: root.id, on: conn)
        }

        let counts = try await db.read { conn in
            let roots = try ScanRootRepository.count(on: conn)
            let files = try IndexedFileRepository.count(status: nil, on: conn)
            let jobs = try ProcessingJobRepository.count(status: nil, on: conn)
            return (roots, files, jobs)
        }
        #expect(counts == (0, 0, 0))
    }
}
