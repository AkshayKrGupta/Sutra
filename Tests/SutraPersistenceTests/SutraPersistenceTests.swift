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

    @Test("File content, page provenance, and job retry/failure lifecycle persist cleanly")
    func fileContentAndJobRetryLifecycle() async throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        let root = ScanRoot(path: "/tmp/m2", displayName: "m2")
        let file = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "100:1"),
            path: "/tmp/m2/report.pdf",
            filename: "report.pdf",
            fileExtension: "pdf",
            uti: "com.adobe.pdf",
            sizeBytes: 100,
            createdAt: nil,
            modifiedAt: nil
        )
        let job = ProcessingJob(
            fileID: file.id,
            jobType: .textExtraction,
            priority: 2,
            maxAttempts: 2,
            fileRevisionToken: "100:1"
        )

        try await db.write { conn in
            try ScanRootRepository.upsert(root, on: conn)
            try IndexedFileRepository.upsert(file, metadata: nil, on: conn)
            try ProcessingJobRepository.enqueueOrRefresh(job, on: conn)
        }

        // First attempt fails -> retryScheduled
        let firstOutcome = try await db.write { conn in
            let claimable = try ProcessingJobRepository.fetchClaimableJobs(limit: 10, on: conn)
            #expect(claimable.count == 1)
            try ProcessingJobRepository.markRunning(jobID: job.id, on: conn)
            return try ProcessingJobRepository.markRetryOrFailed(
                jobID: job.id,
                errorCode: SutraErrorCode.extractionFailed.rawValue,
                errorDetail: "Transient error",
                retryDelaySeconds: 0,
                on: conn
            )
        }
        #expect(firstOutcome == .retryScheduled)

        // Second attempt fails -> permanent failed
        let secondOutcome = try await db.write { conn in
            let claimable = try ProcessingJobRepository.fetchClaimableJobs(
                limit: 10,
                now: Date().addingTimeInterval(1),
                on: conn
            )
            #expect(claimable.count == 1)
            try ProcessingJobRepository.markRunning(jobID: job.id, on: conn)
            return try ProcessingJobRepository.markRetryOrFailed(
                jobID: job.id,
                errorCode: SutraErrorCode.extractionFailed.rawValue,
                errorDetail: "Permanent error",
                retryDelaySeconds: 0,
                on: conn
            )
        }
        #expect(secondOutcome == .failed)

        // Reset failed jobs -> back to queued and complete with file_content/file_pages
        let resetCount = try await db.write { conn in
            try ProcessingJobRepository.resetFailedJobs(on: conn)
        }
        #expect(resetCount == 1)

        let content = FileContentRecord(
            fileID: file.id,
            extractorID: "pdfkit",
            extractorVersion: "1.0",
            status: .extracted,
            fullText: "Page one text\nPage two OCR",
            pageCount: 2,
            characterCount: 26,
            warnings: ["Page 2 required OCR"],
            fileRevisionToken: "100:1"
        )
        let pages = [
            FilePageRecord(
                fileID: file.id,
                pageNumber: 1,
                label: "Page 1",
                sourceKind: .pdfText,
                text: "Page one text"
            ),
            FilePageRecord(
                fileID: file.id,
                pageNumber: 2,
                label: "Page 2",
                sourceKind: .ocrPDFPage,
                text: "Page two OCR",
                recognitionLevel: "accurate",
                detectedLanguage: "en"
            ),
        ]

        try await db.write { conn in
            try FileContentRepository.upsert(content, pages: pages, on: conn)
            try ProcessingJobRepository.markCompleted(jobID: job.id, on: conn)
        }

        let persistedContent = try await db.read { conn in
            try FileContentRepository.find(fileID: file.id, on: conn)
        }
        let persistedPages = try await db.read { conn in
            try FileContentRepository.listPages(fileID: file.id, on: conn)
        }
        #expect(persistedContent?.pageCount == 2)
        #expect(persistedContent?.warnings == ["Page 2 required OCR"])
        #expect(persistedPages.count == 2)
        #expect(persistedPages.last?.sourceKind == .ocrPDFPage)
        #expect(persistedPages.last?.detectedLanguage == "en")
    }

    @Test("v3 FTS5 migration and SearchIndexRepository sync, tags, search, and removal")
    func fts5SearchIndexAndTags() async throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        let root = ScanRoot(path: "/tmp/SutraDocs", displayName: "SutraDocs")
        let file = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "2048:1"),
            path: "/tmp/SutraDocs/receipts/coffee.pdf",
            filename: "coffee.pdf",
            fileExtension: "pdf",
            uti: "com.adobe.pdf",
            sizeBytes: 2048,
            createdAt: nil,
            modifiedAt: Date(timeIntervalSince1970: 1_750_000_000)
        )

        try await db.write { conn in
            try ScanRootRepository.upsert(root, on: conn)
            try IndexedFileRepository.upsert(file, metadata: nil, on: conn)
            try SearchIndexRepository.upsertTag(fileID: file.id, tag: "finance", on: conn)
            try FileContentRepository.upsert(
                FileContentRecord(
                    fileID: file.id,
                    extractorID: "pdfkit",
                    extractorVersion: "1.0",
                    status: .extracted,
                    fullText: "Espresso Roast Receipt\nOTP 482910",
                    pageCount: 2,
                    characterCount: 33,
                    fileRevisionToken: "2048:1"
                ),
                pages: [
                    FilePageRecord(
                        fileID: file.id,
                        pageNumber: 1,
                        label: "Page 1",
                        sourceKind: .pdfText,
                        text: "Espresso Roast Receipt"
                    ),
                    FilePageRecord(
                        fileID: file.id,
                        pageNumber: 2,
                        label: "Page 2",
                        sourceKind: .ocrPDFPage,
                        text: "OTP 482910"
                    ),
                ],
                on: conn
            )
            try SearchIndexRepository.syncFile(fileID: file.id, on: conn)
        }

        let (ftsAvailable, docCount, tags, ocrResponse, filenameResponse) = try await db.read {
            conn in
            let fts = try SearchIndexRepository.isFTS5Available(on: conn)
            let count = try SearchIndexRepository.indexedDocumentCount(on: conn)
            let tags = try SearchIndexRepository.listTags(fileID: file.id, on: conn)
            let ocr = try SearchIndexRepository.search(
                query: SearchQuery(
                    rawQuery: "482910",
                    terms: ["482910"],
                    sourceScope: .ocr
                ),
                ftsMatchExpression: "ocr_text : \"482910\"",
                typePredicate: nil,
                on: conn
            )
            let filename = try SearchIndexRepository.search(
                query: SearchQuery(
                    rawQuery: "coffee",
                    terms: ["coffee"],
                    tagFilter: "finance",
                    sourceScope: .filename
                ),
                ftsMatchExpression: "filename : \"coffee\"",
                typePredicate: SearchFilterPredicate(extensions: ["pdf"]),
                on: conn
            )
            return (fts, count, tags, ocr, filename)
        }

        #expect(ftsAvailable)
        #expect(docCount == 1)
        #expect(tags == ["finance"])
        #expect(ocrResponse.totalMatchedCount == 1)
        #expect(ocrResponse.results.first?.matchSource == .ocrText)
        #expect(ocrResponse.results.first?.matchedPageLabel == "Page 2")
        #expect(filenameResponse.totalMatchedCount == 1)
        #expect(filenameResponse.results.first?.matchSource == .filename)

        try await db.write { conn in
            try SearchIndexRepository.removeFile(fileID: file.id, on: conn)
        }

        let (snapshot, remainingCount, singleSummary) = try await db.read { conn in
            let snap = try IndexDiagnosticsRepository.fetchSnapshot(on: conn)
            let count = try SearchIndexRepository.indexedDocumentCount(on: conn)
            let summary = try IndexedFileRepository.findSummary(byID: file.id, on: conn)
            return (snap, count, summary)
        }
        #expect(remainingCount == 0)
        #expect(singleSummary?.file.filename == "coffee.pdf")
        #expect(snapshot.scanRootCount == 1)
        #expect(snapshot.activeFileCount == 1)
        #expect(snapshot.extractedContentCount == 1)
        #expect(snapshot.fts5Available)
        #expect(snapshot.indexedSearchDocumentCount == 0)
    }

    @Test("Schema v4 stores hashes, insights, and operation journal entries with revision guards")
    func m6RepositoriesAndRevisionGuards() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "SutraM6Persist-\(UUID().uuidString)", directoryHint: .isDirectory)
        let dbURL = dir.appending(path: "sutra.sqlite")
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        let root = ScanRoot(path: "/tmp/m6", displayName: "m6")
        let file = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "200:1"),
            path: "/tmp/m6/photo.png",
            filename: "photo.png",
            fileExtension: "png",
            uti: "public.png",
            sizeBytes: 200,
            createdAt: nil,
            modifiedAt: nil
        )

        let hashRecord = FileHashRecord(
            fileID: file.id,
            fileRevisionToken: "200:1",
            sizeBytes: 200,
            sha256Hex: "abc123",
            dHashHex: "00000000000000ff",
            featurePrintData: Data([1, 2, 3])
        )
        let insight = FileInsightRecord(
            fileID: file.id,
            category: "Images & Scans",
            summary: "Receipt scan from coffee shop.",
            suggestedTags: ["receipt", "coffee"],
            providerKind: "deterministic",
            fileRevisionToken: "200:1"
        )
        let journal = FileOperationJournalEntry(
            operationKind: .moveToTrash,
            fileID: file.id,
            filename: file.filename,
            sourcePath: file.path,
            trashURLString: "file:///Users/example/.Trash/photo.png",
            expectedRevisionToken: "200:1",
            status: .completed,
            completedAt: Date()
        )

        try await db.write { conn in
            try ScanRootRepository.upsert(root, on: conn)
            try IndexedFileRepository.upsert(file, metadata: nil, on: conn)
            try FileHashRepository.upsert(hashRecord, on: conn)
            try FileInsightRepository.upsert(insight, on: conn)
            try FileOperationJournalRepository.insert(journal, on: conn)
        }

        let (matchedHash, staleHash, loadedInsight, recentOps) = try await db.read { conn in
            let mh = try FileHashRepository.find(
                fileID: file.id, matchingRevision: "200:1", on: conn)
            let sh = try FileHashRepository.find(
                fileID: file.id, matchingRevision: "200:2", on: conn)
            let ins = try FileInsightRepository.find(
                fileID: file.id, matchingRevision: "200:1", on: conn)
            let ops = try FileOperationJournalRepository.listRecent(limit: 10, on: conn)
            return (mh, sh, ins, ops)
        }

        #expect(matchedHash?.sha256Hex == "abc123")
        #expect(staleHash == nil)
        #expect(loadedInsight?.suggestedTags == ["receipt", "coffee"])
        #expect(recentOps.count == 1)
        #expect(recentOps.first?.status == .completed)

        try await db.write { conn in
            try FileOperationJournalRepository.updateStatus(
                id: journal.id, status: .restored, on: conn)
        }
        let updated = try await db.read { conn in
            try FileOperationJournalRepository.find(id: journal.id, on: conn)
        }
        #expect(updated?.status == .restored)
    }

    @Test(
        "Schema upgrade migrates v1 database cleanly to latest version preserving data and integrity"
    )
    func schemaUpgradeFromV1ToLatest() async throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let root = ScanRoot(path: "/tmp/upgrade-root", displayName: "upgrade-root")
        let legacyFile = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "42:1"),
            path: "/tmp/upgrade-root/legacy.txt",
            filename: "legacy.txt",
            fileExtension: "txt",
            uti: "public.plain-text",
            sizeBytes: 42,
            createdAt: nil,
            modifiedAt: nil
        )

        do {
            let legacyDB = try SutraDatabase(
                databaseURL: dbURL,
                mode: .readWrite,
                runMigrations: true,
                migrations: [SchemaMigrations.all[0]]
            )
            #expect(try await legacyDB.currentSchemaVersion() == 1)
            try await legacyDB.write { conn in
                try ScanRootRepository.upsert(root, on: conn)
                try IndexedFileRepository.upsert(
                    legacyFile,
                    metadata: FileMetadataRecord(
                        fileID: legacyFile.id, localizedKind: "Plain Text"),
                    on: conn
                )
            }
        }

        let upgradedDB = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        let version = try await upgradedDB.currentSchemaVersion()
        let healthy = try await upgradedDB.verifyIntegrity()
        #expect(version == SchemaMigrations.latestVersion)
        #expect(healthy)

        let (loadedRoots, loadedSummaries, ftsAvailable, opsCount) = try await upgradedDB.read {
            conn in
            let roots = try ScanRootRepository.listAll(on: conn)
            let summaries = try IndexedFileRepository.listSummaries(on: conn)
            let fts = try SearchIndexRepository.isFTS5Available(on: conn)
            let ops = try FileOperationJournalRepository.listRecent(limit: 5, on: conn)
            return (roots, summaries, fts, ops.count)
        }
        #expect(loadedRoots.count == 1)
        #expect(loadedSummaries.first?.id == legacyFile.id)
        #expect(ftsAvailable)
        #expect(opsCount == 0)
    }

    @Test("IndexedFileRepository.listSummaries paginates deterministically with limit and offset")
    func summaryPaginationWithOffset() async throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        let root = ScanRoot(path: "/tmp/paginated", displayName: "paginated")
        try await db.write { conn in
            try ScanRootRepository.upsert(root, on: conn)
            for idx in 1...15 {
                let padded = String(format: "%02d", idx)
                let file = IndexedFile(
                    rootID: root.id,
                    identity: FileIdentity(revisionToken: "\(idx):1"),
                    path: "/tmp/paginated/file-\(padded).txt",
                    filename: "file-\(padded).txt",
                    fileExtension: "txt",
                    uti: "public.plain-text",
                    sizeBytes: Int64(idx * 10),
                    createdAt: nil,
                    modifiedAt: nil
                )
                try IndexedFileRepository.upsert(file, metadata: nil, on: conn)
            }
        }

        let (page1, page2) = try await db.read { conn in
            let p1 = try IndexedFileRepository.listSummaries(limit: 10, offset: 0, on: conn)
            let p2 = try IndexedFileRepository.listSummaries(limit: 10, offset: 10, on: conn)
            return (p1, p2)
        }
        #expect(page1.count == 10)
        #expect(page2.count == 5)
        #expect(page1.first?.file.filename == "file-01.txt")
        #expect(page2.first?.file.filename == "file-11.txt")
    }

    @Test("Batch repository queries chunk across >450 IDs and honor revision tokens")
    func batchRepositoryQueries() async throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        let root = ScanRoot(path: "/tmp/batch", displayName: "batch")
        let files: [IndexedFile] = (0..<520).map { idx in
            IndexedFile(
                rootID: root.id,
                identity: FileIdentity(revisionToken: "rev-\(idx)"),
                path: "/tmp/batch/doc-\(idx).txt",
                filename: "doc-\(idx).txt",
                fileExtension: "txt",
                uti: "public.plain-text",
                sizeBytes: 100,
                createdAt: nil,
                modifiedAt: nil
            )
        }

        try await db.write { conn in
            try ScanRootRepository.upsert(root, on: conn)
            for (idx, file) in files.enumerated() {
                try IndexedFileRepository.upsert(file, metadata: nil, on: conn)
                if idx < 2 {
                    let content = FileContentRecord(
                        fileID: file.id,
                        extractorID: "plain-text",
                        extractorVersion: "1",
                        status: .extracted,
                        fullText: idx == 0 ? String(repeating: "A", count: 800) : "",
                        pageCount: 1,
                        characterCount: idx == 0 ? 800 : 0,
                        fileRevisionToken: file.identity.revisionToken
                    )
                    try FileContentRepository.upsert(content, pages: [], on: conn)

                    try FileHashRepository.upsert(
                        FileHashRecord(
                            fileID: file.id,
                            fileRevisionToken: idx == 0 ? file.identity.revisionToken : "stale",
                            sizeBytes: file.sizeBytes,
                            sha256Hex: "abc\(idx)"
                        ),
                        on: conn
                    )
                    try FileInsightRepository.upsert(
                        FileInsightRecord(
                            fileID: file.id,
                            category: "Documents",
                            summary: "Summary \(idx)",
                            suggestedTags: ["doc"],
                            providerKind: "deterministic",
                            fileRevisionToken: idx == 0 ? file.identity.revisionToken : "stale"
                        ),
                        on: conn
                    )
                }
            }
        }

        let idsWithDuplicates = files.map(\.id) + [files[0].id, UUID()]
        let revisions = Dictionary(
            uniqueKeysWithValues: files.map { ($0.id, $0.identity.revisionToken) }
        )

        let (loadedFiles, excerpts, hashes, insights) = try await db.read { conn in
            (
                try IndexedFileRepository.findByFileIDs(idsWithDuplicates, on: conn),
                try FileContentRepository.findExcerptsByFileIDs(
                    [files[0].id, files[1].id],
                    maxLength: 120,
                    on: conn
                ),
                try FileHashRepository.findByFileIDs(
                    [files[0].id, files[1].id],
                    matchingRevisions: revisions,
                    on: conn
                ),
                try FileInsightRepository.findByFileIDs(
                    [files[0].id, files[1].id],
                    matchingRevisions: revisions,
                    on: conn
                )
            )
        }

        #expect(loadedFiles.count == 520)
        #expect(excerpts.count == 1)
        #expect(excerpts[files[0].id]?.count == 120)
        #expect(hashes.count == 1)
        #expect(hashes[files[0].id]?.sha256Hex == "abc0")
        #expect(insights.count == 1)
        #expect(insights[files[0].id]?.category == "Documents")

        let emptyFiles = try await db.read { conn in
            try IndexedFileRepository.findByFileIDs([], on: conn)
        }
        #expect(emptyFiles.isEmpty)
    }

    @Test("Schema v5 SmartCollectionRepository seeds once and supports CRUD")
    func smartCollectionCRUDAndSeeding() async throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        let firstSeed = try await db.write { conn in
            try SmartCollectionRepository.seedStarterCollectionsIfNeeded(on: conn)
        }
        #expect(firstSeed)

        let seeded = try await db.read { conn in
            try SmartCollectionRepository.listAll(on: conn)
        }
        #expect(seeded.count == 3)
        #expect(seeded.first?.name == "Recent PDFs")

        // Deleting all seeded collections and re-seeding must respect user deletions.
        try await db.write { conn in
            for item in seeded {
                try SmartCollectionRepository.delete(id: item.id, on: conn)
            }
        }
        let secondSeed = try await db.write { conn in
            try SmartCollectionRepository.seedStarterCollectionsIfNeeded(on: conn)
        }
        #expect(!secondSeed)
        let afterDelete = try await db.read { conn in
            try SmartCollectionRepository.listAll(on: conn)
        }
        #expect(afterDelete.isEmpty)

        // Custom Smart Collection round-trip
        let custom = SmartCollection(
            name: "Tax PDFs",
            symbolName: "tag",
            rawQuery: "type:pdf tag:tax",
            sortOrder: 5
        )
        try await db.write { conn in
            try SmartCollectionRepository.upsert(custom, on: conn)
        }
        let fetched = try await db.read { conn in
            try SmartCollectionRepository.find(byName: "tax pdfs", on: conn)
        }
        #expect(fetched?.id == custom.id)
        #expect(fetched?.rawQuery == "type:pdf tag:tax")
    }

    @Test("Scale 100,000-file corpus queries stay sub-second and enforce 0600 DB permissions")
    func scale100kCorpusQueryAndPermissionsBenchmark() async throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        #expect(SQLiteConnection.hasOwnerOnlyPermissions(forDatabaseURL: dbURL))

        let root = ScanRoot(path: "/tmp/scale100k", displayName: "scale100k")
        let targetFileID = UUID()

        try await db.write { conn in
            try ScanRootRepository.upsert(root, on: conn)

            let insertFile = try conn.prepare(
                """
                INSERT INTO files (
                    id, root_id, path, filename, file_extension, uti, size_bytes,
                    revision_token, status, indexed_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'active', ?, ?);
                """
            )
            let now = Date().timeIntervalSince1970
            for index in 0..<100_000 {
                let idString = (index == 42_000) ? targetFileID.uuidString : UUID().uuidString
                let filename = (index == 42_000) ? "quarterly-audit-report.pdf" : "doc-\(index).txt"
                let ext = (index == 42_000) ? "pdf" : "txt"
                let uti = (index == 42_000) ? "com.adobe.pdf" : "public.plain-text"
                try insertFile.bind(idString, at: 1)
                try insertFile.bind(root.id.uuidString, at: 2)
                try insertFile.bind("/tmp/scale100k/b\(index / 1000)/\(filename)", at: 3)
                try insertFile.bind(filename, at: 4)
                try insertFile.bind(ext, at: 5)
                try insertFile.bind(uti, at: 6)
                try insertFile.bind(Int64(1024 + (index % 8192)), at: 7)
                try insertFile.bind("rev-\(index)", at: 8)
                try insertFile.bind(now + Double(index % 100), at: 9)
                try insertFile.bind(now, at: 10)
                try insertFile.step()
                insertFile.reset()
            }

            // Populate targeted FTS + page provenance row for batched page resolution verification.
            let pageText = "Detailed governance compliance matrix for 2026 release"
            try FileContentRepository.upsert(
                FileContentRecord(
                    fileID: targetFileID,
                    extractorID: "pdfkit",
                    extractorVersion: "1.0",
                    status: .extracted,
                    fullText: pageText,
                    pageCount: 1,
                    characterCount: pageText.count,
                    fileRevisionToken: "rev-42000"
                ),
                pages: [
                    FilePageRecord(
                        fileID: targetFileID,
                        pageNumber: 3,
                        label: "Page 3",
                        sourceKind: .pdfText,
                        text: pageText
                    )
                ],
                on: conn
            )
            try SearchIndexRepository.syncFile(fileID: targetFileID, on: conn)
        }

        let summaryStart = ContinuousClock.now
        let slice = try await db.read { conn in
            try IndexedFileRepository.listSummaries(
                rootID: nil,
                status: .active,
                limit: 200,
                offset: 50_000,
                on: conn
            )
        }
        let summaryElapsed = ContinuousClock.now - summaryStart
        let summarySec =
            Double(summaryElapsed.components.seconds)
            + Double(summaryElapsed.components.attoseconds) / 1_000_000_000_000_000_000.0
        #expect(slice.count == 200)
        #expect(summarySec < 0.5)

        let searchStart = ContinuousClock.now
        let searchResp = try await db.read { conn in
            try SearchIndexRepository.search(
                query: SearchQuery(rawQuery: "compliance", terms: ["compliance"]),
                ftsMatchExpression: "\"compliance\"*",
                typePredicate: nil,
                on: conn
            )
        }
        let searchElapsed = ContinuousClock.now - searchStart
        let searchSec =
            Double(searchElapsed.components.seconds)
            + Double(searchElapsed.components.attoseconds) / 1_000_000_000_000_000_000.0
        #expect(searchResp.results.first?.file.id == targetFileID)
        #expect(searchResp.results.first?.matchedPageNumber == 3)
        #expect(searchSec < 0.5)
    }

    @Test(
        "Schema v8 ContentChunkRepository persists chunks, vectors, FTS5 matches, and cascades deletes"
    )
    func contentChunksAndEmbeddingsLifecycle() async throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        let root = ScanRoot(path: "/tmp/m12-chunks", displayName: "m12")
        let file = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "rev-chunk-1"),
            path: "/tmp/m12-chunks/policy.pdf",
            filename: "policy.pdf",
            fileExtension: "pdf",
            uti: "com.adobe.pdf",
            sizeBytes: 2048,
            createdAt: nil,
            modifiedAt: nil
        )
        let chunk = ContentChunkRecord(
            fileID: file.id,
            pageNumber: 4,
            pageLabel: "Page 4",
            chunkIndex: 0,
            sourceKind: .pdfText,
            text: "Incident response tabletop exercises occur every quarter.",
            tokenCount: 7,
            fileRevisionToken: file.identity.revisionToken
        )
        let embedding = ChunkEmbeddingRecord(
            chunkID: chunk.id,
            modelID: "hashed-trigram-v1",
            vector: [0.6, 0.8]
        )

        try await db.write { conn in
            try ScanRootRepository.upsert(root, on: conn)
            try IndexedFileRepository.upsert(file, metadata: nil, on: conn)
            try ContentChunkRepository.upsertChunks(
                fileID: file.id,
                chunks: [chunk],
                embeddings: [embedding],
                on: conn
            )
        }

        let (storedChunks, bm25Hits, scopedVectors) = try await db.read { conn in
            (
                try ContentChunkRepository.listChunks(fileID: file.id, on: conn),
                try ContentChunkRepository.searchChunksBM25(
                    ftsMatchExpression: "\"tabletop\"*",
                    candidateFileIDs: nil,
                    on: conn
                ),
                try ContentChunkRepository.listScopedEmbeddings(
                    modelID: "hashed-trigram-v1",
                    candidateFileIDs: nil,
                    on: conn
                )
            )
        }
        #expect(storedChunks.count == 1)
        #expect(bm25Hits.first?.chunk.pageNumber == 4)
        #expect(scopedVectors.first?.vector.count == 2)
        #expect(abs((scopedVectors.first?.vector[0] ?? 0) - 0.6) < 0.001)

        // Updating file revision invalidates matching active chunk queries automatically
        let updatedFile = IndexedFile(
            id: file.id,
            rootID: file.rootID,
            identity: FileIdentity(revisionToken: "rev-chunk-2"),
            path: file.path,
            filename: file.filename,
            fileExtension: file.fileExtension,
            uti: file.uti,
            sizeBytes: file.sizeBytes,
            createdAt: nil,
            modifiedAt: nil
        )
        try await db.write { conn in
            try IndexedFileRepository.upsert(updatedFile, metadata: nil, on: conn)
        }
        let staleBM25 = try await db.read { conn in
            try ContentChunkRepository.searchChunksBM25(
                ftsMatchExpression: "\"tabletop\"*",
                candidateFileIDs: nil,
                on: conn
            )
        }
        #expect(staleBM25.isEmpty)

        // Removing the file cascades to content_chunks & chunk_embeddings
        try await db.write { conn in
            try IndexedFileRepository.removeFiles(ids: [file.id], on: conn)
        }
        let chunkCount = try await db.read { conn in
            try ContentChunkRepository.countChunks(on: conn)
        }
        #expect(chunkCount == 0)
    }
}
