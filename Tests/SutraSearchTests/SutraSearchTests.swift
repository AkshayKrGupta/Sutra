import Foundation
import SutraCore
import SutraPersistence
import Testing

@testable import SutraSearch

@Suite("SutraSearch Parser, Ranking, and Filter Tests")
struct SutraSearchTests {
    private func makeTempDatabaseURL() throws -> (dir: URL, dbURL: URL) {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "SutraSearchTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (dir, dir.appending(path: "sutra.sqlite", directoryHint: .notDirectory))
    }

    @Test("Parser extracts terms, quoted phrases, operators, and CLI overrides")
    func queryParsingAndOverrides() throws {
        let parsed = try SearchQueryParser.parse(
            #"quarterly "exact match" type:pdf in:Finance after:2026-01-15 before:2026-03-01 size:>2MB tag:Tax scope:content"#,
            scopeOverride: .ocr,
            limit: 25
        )

        #expect(parsed.terms == ["quarterly"])
        #expect(parsed.phraseTerms == ["exact match"])
        #expect(parsed.typeFilter == "pdf")
        #expect(parsed.folderFilter == "Finance")
        #expect(parsed.afterDate != nil)
        #expect(parsed.beforeDate != nil)
        #expect(parsed.sizeFilter == SearchSizeFilter(comparison: .greaterThan, bytes: 2_000_000))
        #expect(parsed.tagFilter == "tax")
        #expect(parsed.sourceScope == .ocr)
        #expect(parsed.limit == 25)

        let fts = SearchQueryParser.buildFTSMatchExpression(for: parsed)
        #expect(fts == #"ocr_text : "exact match" AND ocr_text : "quarterly"*"#)
    }

    @Test("Parser rejects malformed quotes, dates, ranges, sizes, and scopes")
    func queryValidationErrors() throws {
        #expect(throws: SutraError.self) {
            _ = try SearchQueryParser.parse(#""unclosed quote"#)
        }
        #expect(throws: SutraError.self) {
            _ = try SearchQueryParser.parse("after:2026-13-45")
        }
        #expect(throws: SutraError.self) {
            _ = try SearchQueryParser.parse("after:2026-05-01 before:2026-04-01")
        }
        #expect(throws: SutraError.self) {
            _ = try SearchQueryParser.parse("size:>abcMB")
        }
        #expect(throws: SutraError.self) {
            _ = try SearchQueryParser.parse("scope:invalid")
        }
    }

    @Test(
        "FTS5 search ranks filename above body, highlights snippets, and respects OCR/tag/size filters"
    )
    func searchRankingFiltersAndProvenance() async throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        let root = ScanRoot(path: "/tmp/Workspace", displayName: "Workspace")

        let calendar = Calendar(identifier: .gregorian)
        let janDate = try #require(
            calendar.date(
                from: DateComponents(
                    timeZone: TimeZone(secondsFromGMT: 0), year: 2026, month: 2, day: 10))
        )
        let oldDate = try #require(
            calendar.date(
                from: DateComponents(
                    timeZone: TimeZone(secondsFromGMT: 0), year: 2024, month: 1, day: 5))
        )

        let filenameHit = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "5000:1"),
            path: "/tmp/Workspace/Finance/invoice-2026.pdf",
            filename: "invoice-2026.pdf",
            fileExtension: "pdf",
            uti: "com.adobe.pdf",
            sizeBytes: 5_000,
            createdAt: nil,
            modifiedAt: janDate
        )
        let bodyHit = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "2000:1"),
            path: "/tmp/Workspace/Finance/summary.pdf",
            filename: "summary.pdf",
            fileExtension: "pdf",
            uti: "com.adobe.pdf",
            sizeBytes: 2_000,
            createdAt: nil,
            modifiedAt: janDate
        )
        let ocrOnlyHit = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "8000:1"),
            path: "/tmp/Workspace/Receipts/scan.png",
            filename: "scan.png",
            fileExtension: "png",
            uti: "public.png",
            sizeBytes: 8_000,
            createdAt: nil,
            modifiedAt: oldDate
        )

        try await db.write { conn in
            try ScanRootRepository.upsert(root, on: conn)
            try IndexedFileRepository.upsert(filenameHit, metadata: nil, on: conn)
            try IndexedFileRepository.upsert(bodyHit, metadata: nil, on: conn)
            try IndexedFileRepository.upsert(ocrOnlyHit, metadata: nil, on: conn)

            try SearchIndexRepository.upsertTag(fileID: filenameHit.id, tag: "tax", on: conn)

            try FileContentRepository.upsert(
                FileContentRecord(
                    fileID: filenameHit.id,
                    extractorID: "pdfkit",
                    extractorVersion: "1.0",
                    status: .extracted,
                    fullText: "Acme cloud hosting statement",
                    pageCount: 1,
                    characterCount: 28,
                    fileRevisionToken: "5000:1"
                ),
                pages: [
                    FilePageRecord(
                        fileID: filenameHit.id,
                        pageNumber: 1,
                        label: "Page 1",
                        sourceKind: .pdfText,
                        text: "Acme cloud hosting statement"
                    )
                ],
                on: conn
            )

            try FileContentRepository.upsert(
                FileContentRecord(
                    fileID: bodyHit.id,
                    extractorID: "pdfkit",
                    extractorVersion: "1.0",
                    status: .extracted,
                    fullText: "Monthly invoice reimbursement approved on 2026-02-10",
                    pageCount: 1,
                    characterCount: 52,
                    fileRevisionToken: "2000:1"
                ),
                pages: [
                    FilePageRecord(
                        fileID: bodyHit.id,
                        pageNumber: 1,
                        label: "Page 1",
                        sourceKind: .pdfText,
                        text: "Monthly invoice reimbursement approved on 2026-02-10"
                    )
                ],
                on: conn
            )

            try FileContentRepository.upsert(
                FileContentRecord(
                    fileID: ocrOnlyHit.id,
                    extractorID: "vision-ocr",
                    extractorVersion: "1.0",
                    status: .extracted,
                    fullText: "Security invoice OTP 913244",
                    pageCount: 1,
                    characterCount: 27,
                    fileRevisionToken: "8000:1"
                ),
                pages: [
                    FilePageRecord(
                        fileID: ocrOnlyHit.id,
                        pageNumber: 2,
                        label: "Page 2",
                        sourceKind: .ocrImage,
                        text: "Security invoice OTP 913244"
                    )
                ],
                on: conn
            )

            try SearchIndexRepository.syncFile(fileID: filenameHit.id, on: conn)
            try SearchIndexRepository.syncFile(fileID: bodyHit.id, on: conn)
            try SearchIndexRepository.syncFile(fileID: ocrOnlyHit.id, on: conn)
        }

        let service = SearchService()

        // 1. Filename match ranks ahead of body-only & OCR-only matches.
        let general = try await service.search(rawQuery: "invoice", in: db)
        #expect(general.totalMatchedCount == 3)
        #expect(general.results.first?.file.filename == "invoice-2026.pdf")

        // 2. Scope `.ocr` only returns the OCR-backed scan.png result with Page 2 provenance.
        let ocrScoped = try await service.search(
            rawQuery: "invoice",
            scopeOverride: .ocr,
            in: db
        )
        #expect(ocrScoped.totalMatchedCount == 1)
        #expect(ocrScoped.results.first?.file.filename == "scan.png")
        #expect(ocrScoped.results.first?.matchSource == .ocrText)
        #expect(ocrScoped.results.first?.matchedPageLabel == "Page 2")
        #expect(ocrScoped.results.first?.snippet?.contains("[invoice]") == true)

        // 3. Combined structured filter (`type:pdf in:Finance after:2026-01-01 size:>3KB tag:tax`)
        let filtered = try await service.search(
            rawQuery: "type:pdf in:Finance after:2026-01-01 size:>3KB tag:tax",
            in: db
        )
        #expect(filtered.totalMatchedCount == 1)
        #expect(filtered.results.first?.file.id == filenameHit.id)

        // 4. Quoted phrase and punctuation-heavy queries do not fail FTS5 syntax.
        let phrase = try await service.search(rawQuery: #""reimbursement approved""#, in: db)
        #expect(phrase.totalMatchedCount == 1)
        #expect(phrase.results.first?.file.filename == "summary.pdf")

        let specialChars = try await service.search(rawQuery: "invoice-2026 C++/test:ok", in: db)
        #expect(specialChars.totalMatchedCount >= 0)
    }

    @Test("Scale benchmark indexes and searches 1,200 documents cleanly with low latency")
    func largeFolderScaleAndSearchLatency() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "SutraScaleTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appending(path: "scale.sqlite")
        let db = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        let root = ScanRoot(path: "/tmp/ScaleArchive", displayName: "ScaleArchive")

        try await db.write { conn in
            try ScanRootRepository.upsert(root, on: conn)
            for idx in 1...1200 {
                let padded = String(format: "%04d", idx)
                let isNeedle = idx == 777
                let filename = "document-\(padded).txt"
                let file = IndexedFile(
                    rootID: root.id,
                    identity: FileIdentity(revisionToken: "\(idx):1"),
                    path: "/tmp/ScaleArchive/\(filename)",
                    filename: filename,
                    fileExtension: "txt",
                    uti: "public.plain-text",
                    sizeBytes: Int64(1024 + idx),
                    createdAt: Date(),
                    modifiedAt: Date()
                )
                try IndexedFileRepository.upsert(file, metadata: nil, on: conn)

                let body =
                    isNeedle
                    ? "Quarterly consolidated ledger target marker sutra_scale_needle_9481"
                    : "Routine archive memorandum number \(padded) stored locally for indexing."
                try FileContentRepository.upsert(
                    FileContentRecord(
                        fileID: file.id,
                        extractorID: "plain-text",
                        extractorVersion: "1.0",
                        status: .extracted,
                        fullText: body,
                        pageCount: 1,
                        characterCount: body.count,
                        fileRevisionToken: file.identity.revisionToken
                    ),
                    pages: [
                        FilePageRecord(
                            fileID: file.id,
                            pageNumber: 1,
                            label: "Line 1",
                            sourceKind: .plainText,
                            text: body
                        )
                    ],
                    on: conn
                )
                try SearchIndexRepository.syncFile(fileID: file.id, on: conn)
            }
        }

        let service = SearchService()
        let response = try await service.search(
            rawQuery: "sutra_scale_needle_9481",
            limit: 50,
            in: db
        )
        #expect(response.totalMatchedCount == 1)
        #expect(response.results.first?.file.filename == "document-0777.txt")
        #expect(response.durationMilliseconds < 2000)
    }

    @Test("SearchService supports sort orders, tag add/remove sync, and Smart Collections")
    func sortOrdersTagsAndSmartCollections() async throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        let root = ScanRoot(path: "/tmp/ColTests", displayName: "ColTests")
        let older = Date(timeIntervalSince1970: 1_700_000_000)
        let newer = Date(timeIntervalSince1970: 1_750_000_000)

        let alpha = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "1:1"),
            path: "/tmp/ColTests/alpha.pdf",
            filename: "alpha.pdf",
            fileExtension: "pdf",
            uti: "com.adobe.pdf",
            sizeBytes: 100,
            createdAt: nil,
            modifiedAt: older
        )
        let zebra = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "2:1"),
            path: "/tmp/ColTests/zebra.pdf",
            filename: "zebra.pdf",
            fileExtension: "pdf",
            uti: "com.adobe.pdf",
            sizeBytes: 5_000,
            createdAt: nil,
            modifiedAt: newer
        )
        let scanned = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "3:1"),
            path: "/tmp/ColTests/receipt.png",
            filename: "receipt.png",
            fileExtension: "png",
            uti: "public.png",
            sizeBytes: 2_000,
            createdAt: nil,
            modifiedAt: newer
        )

        try await db.write { conn in
            try ScanRootRepository.upsert(root, on: conn)
            try IndexedFileRepository.upsert(alpha, metadata: nil, on: conn)
            try IndexedFileRepository.upsert(zebra, metadata: nil, on: conn)
            try IndexedFileRepository.upsert(scanned, metadata: nil, on: conn)
            try FileContentRepository.upsert(
                FileContentRecord(
                    fileID: scanned.id,
                    extractorID: "vision-ocr",
                    extractorVersion: "1.0",
                    status: .extracted,
                    fullText: "Receipt total 42.00",
                    pageCount: 1,
                    characterCount: 19,
                    fileRevisionToken: scanned.identity.revisionToken
                ),
                pages: [
                    FilePageRecord(
                        fileID: scanned.id,
                        pageNumber: 1,
                        label: "Page 1",
                        sourceKind: .ocrImage,
                        text: "Receipt total 42.00"
                    )
                ],
                on: conn
            )
            try SearchIndexRepository.syncFile(fileID: alpha.id, on: conn)
            try SearchIndexRepository.syncFile(fileID: zebra.id, on: conn)
            try SearchIndexRepository.syncFile(fileID: scanned.id, on: conn)
        }

        let service = SearchService()

        // Sort orders
        let bySize = try await service.search(
            rawQuery: "type:pdf",
            sortOrder: .sizeDescending,
            in: db
        )
        #expect(bySize.results.map(\.file.filename) == ["zebra.pdf", "alpha.pdf"])

        let byName = try await service.search(
            rawQuery: "type:pdf",
            sortOrder: .nameAscending,
            in: db
        )
        #expect(byName.results.map(\.file.filename) == ["alpha.pdf", "zebra.pdf"])

        let byModified = try await service.search(
            rawQuery: "type:pdf",
            sortOrder: .modifiedDescending,
            in: db
        )
        #expect(byModified.results.map(\.file.filename) == ["zebra.pdf", "alpha.pdf"])

        // Tag add, full-text + tag: filter lookup, counts, and removal
        let addedTags = try await service.addTag(
            "Quarterly",
            toFileID: alpha.id,
            source: "manual",
            in: db
        )
        #expect(addedTags.map(\.tag) == ["quarterly"])

        let tagSummary = try await service.listAllTags(in: db)
        #expect(tagSummary == [TagCountSummary(tag: "quarterly", fileCount: 1)])

        let ftsTagHit = try await service.search(rawQuery: "quarterly", in: db)
        #expect(ftsTagHit.results.first?.file.id == alpha.id)
        #expect(ftsTagHit.results.first?.matchSource == .tag)

        let remainingTags = try await service.removeTag("quarterly", fromFileID: alpha.id, in: db)
        #expect(remainingTags.isEmpty)
        let afterRemoveHit = try await service.search(rawQuery: "tag:quarterly", in: db)
        #expect(afterRemoveHit.totalMatchedCount == 0)

        // Starter Smart Collections including standalone `scope:ocr`
        let collections = try await service.listSmartCollections(seedDefaultsIfNeeded: true, in: db)
        #expect(collections.count == 3)
        let ocrCollection = try #require(collections.first { $0.rawQuery == "scope:ocr" })
        let ocrRun = try await service.runSmartCollection(ocrCollection, in: db)
        #expect(ocrRun.totalMatchedCount == 1)
        #expect(ocrRun.results.first?.file.filename == "receipt.png")
    }

    @Test(
        "PageTextChunker, LocalEmbeddingService, and HybridRetrievalService retrieve scoped page passages via RRF"
    )
    func chunkingEmbeddingsAndHybridRetrieval() async throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
        let root = ScanRoot(path: "/tmp/Docs", displayName: "Docs")

        let policyFile = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "pol-1"),
            path: "/tmp/Docs/Legal/governance-handbook.pdf",
            filename: "governance-handbook.pdf",
            fileExtension: "pdf",
            uti: "com.adobe.pdf",
            sizeBytes: 4096,
            createdAt: nil,
            modifiedAt: nil
        )
        let trashedFile = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "old-1"),
            path: "/tmp/Docs/Legal/obsolete-retention.pdf",
            filename: "obsolete-retention.pdf",
            fileExtension: "pdf",
            uti: "com.adobe.pdf",
            sizeBytes: 1024,
            createdAt: nil,
            modifiedAt: nil,
            status: .trashed
        )

        let pages = [
            FilePageRecord(
                fileID: policyFile.id,
                pageNumber: 1,
                label: "Page 1",
                sourceKind: .pdfText,
                text: "Overview of company handbook and onboarding expectations."
            ),
            FilePageRecord(
                fileID: policyFile.id,
                pageNumber: 2,
                label: "Page 2",
                sourceKind: .pdfText,
                text:
                    "Data retention schedule mandates archiving financial audit logs for seven years."
            ),
        ]
        let trashedPages = [
            FilePageRecord(
                fileID: trashedFile.id,
                pageNumber: 1,
                label: "Page 1",
                sourceKind: .pdfText,
                text: "Data retention schedule obsolete draft five years audit logs."
            )
        ]

        // Chunking splits long text into overlapping bounded chunks
        let longWords = (1...320).map { "clause\($0)" }.joined(separator: " ")
        let splitChunks = PageTextChunker.chunkPages(
            fileID: policyFile.id,
            pages: [
                FilePageRecord(
                    fileID: policyFile.id,
                    pageNumber: 9,
                    sourceKind: .pdfText,
                    text: longWords
                )
            ],
            revisionToken: "rev-long",
            maxWords: 150,
            overlapWords: 30
        )
        #expect(splitChunks.count >= 2)
        #expect(splitChunks.allSatisfy { $0.pageNumber == 9 && $0.tokenCount <= 150 })

        let embedder = LocalEmbeddingService()
        let vA = embedder.embed("financial audit retention schedule seven years")
        let vB = embedder.embed("financial audit retention schedule")
        let vC = embedder.embed("chocolate cake baking recipe temperature")
        #expect(!vA.isEmpty)
        #expect(
            LocalEmbeddingService.cosineSimilarity(vA, vB)
                > LocalEmbeddingService.cosineSimilarity(vA, vC))

        let hybrid = HybridRetrievalService(embedder: embedder)
        try await db.write { conn in
            try ScanRootRepository.upsert(root, on: conn)
            try IndexedFileRepository.upsert(policyFile, metadata: nil, on: conn)
            try IndexedFileRepository.upsert(trashedFile, metadata: nil, on: conn)
            try hybrid.indexFileChunks(file: policyFile, pages: pages, on: conn)
            try hybrid.indexFileChunks(file: trashedFile, pages: trashedPages, on: conn)
        }

        let hits = try await hybrid.retrieve(
            question: "How long must audit logs be retained?",
            folderFilter: "Legal",
            typeFilter: "pdf",
            limit: 5,
            in: db
        )
        #expect(!hits.isEmpty)
        #expect(hits.first?.fileID == policyFile.id)
        #expect(hits.first?.pageNumber == 2)
        #expect(!hits.contains { $0.fileID == trashedFile.id })
    }

    @Test(
        "HybridRetrievalService falls back to file_pages on read-only legacy database without content_chunks"
    )
    func readOnlyLegacyPageRetrievalFallback() async throws {
        let (dir, dbURL) = try makeTempDatabaseURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let root = ScanRoot(path: "/tmp/LegacyDocs", displayName: "LegacyDocs")
        let legacyFile = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "legacy:1"),
            path: "/tmp/LegacyDocs/handbook.pdf",
            filename: "handbook.pdf",
            fileExtension: "pdf",
            uti: "com.adobe.pdf",
            sizeBytes: 2048,
            createdAt: nil,
            modifiedAt: nil
        )
        let page1 = FilePageRecord(
            fileID: legacyFile.id,
            pageNumber: 1,
            label: "Page 1",
            sourceKind: .pdfText,
            text: "Table of contents and general welcome notes."
        )
        let page2 = FilePageRecord(
            fileID: legacyFile.id,
            pageNumber: 2,
            label: "Page 2",
            sourceKind: .pdfText,
            text: "Emergency evacuation warden roster is managed by building facilities."
        )
        let content = FileContentRecord(
            fileID: legacyFile.id,
            extractorID: "pdfkit",
            extractorVersion: "1.0",
            status: .extracted,
            fullText: "\(page1.text)\n\(page2.text)",
            pageCount: 2,
            characterCount: page1.text.count + page2.text.count + 1,
            fileRevisionToken: legacyFile.identity.revisionToken
        )

        // Seed only indexed file + file_content + file_pages; intentionally skip content_chunks.
        do {
            let rwDB = try SutraDatabase(databaseURL: dbURL, mode: .readWrite)
            try await rwDB.write { conn in
                try ScanRootRepository.upsert(root, on: conn)
                try IndexedFileRepository.upsert(legacyFile, metadata: nil, on: conn)
                try FileContentRepository.upsert(content, pages: [page1, page2], on: conn)
                try SearchIndexRepository.syncFile(fileID: legacyFile.id, on: conn)
            }
        }

        // Query over strict read-only database handle to exercise lazy file_pages fallback.
        let roDB = try SutraDatabase(databaseURL: dbURL, mode: .readOnly)
        let hits = try await HybridRetrievalService().retrieve(
            question: "Who manages the emergency evacuation warden roster?",
            limit: 4,
            in: roDB
        )
        #expect(!hits.isEmpty)
        #expect(hits.first?.fileID == legacyFile.id)
        #expect(hits.first?.pageNumber == 2)
    }
}
