import Foundation
import SutraCore
import SutraExtraction
import SutraPersistence
import SutraSearch

/// Summary of an extraction/OCR worker pass over `processing_jobs`.
public struct ExtractionBatchSummary: Sendable, Codable, Equatable {
    public let processedCount: Int
    public let extractedCount: Int
    public let skippedCount: Int
    public let retryScheduledCount: Int
    public let failedCount: Int
    public let staleRevisionCount: Int

    public init(
        processedCount: Int = 0,
        extractedCount: Int = 0,
        skippedCount: Int = 0,
        retryScheduledCount: Int = 0,
        failedCount: Int = 0,
        staleRevisionCount: Int = 0
    ) {
        self.processedCount = processedCount
        self.extractedCount = extractedCount
        self.skippedCount = skippedCount
        self.retryScheduledCount = retryScheduledCount
        self.failedCount = failedCount
        self.staleRevisionCount = staleRevisionCount
    }
}

private enum JobExecutionOutcome: Sendable {
    case extracted(ProcessingJob, ExtractedContent)
    case skipped(ProcessingJob, reason: String)
    case failed(ProcessingJob, code: String, detail: String, retryable: Bool)
}

/// Bounded-concurrency, resumable worker executing durable extraction and OCR jobs.
public struct ExtractionJobWorker: Sendable {
    private let database: SutraDatabase
    private let coordinator: ExtractionCoordinator
    private let hybridRetrieval = HybridRetrievalService()
    private let options: ExtractionOptions
    private let maxConcurrentJobs: Int
    private let logger = SutraLogger(category: .processing)

    public init(
        database: SutraDatabase,
        coordinator: ExtractionCoordinator = ExtractionCoordinator(),
        options: ExtractionOptions = ExtractionOptions(),
        maxConcurrentJobs: Int = 2
    ) {
        self.database = database
        self.coordinator = coordinator
        self.options = options
        self.maxConcurrentJobs = max(1, min(maxConcurrentJobs, 4))
    }

    /// Drains claimable `processing_jobs` in bounded batches until queue is empty or cancelled.
    public func processPendingJobs(batchLimit: Int = 32) async throws -> ExtractionBatchSummary {
        try await database.write { conn in
            _ = try ProcessingJobRepository.recoverRunningJobs(on: conn)
        }

        var processedCount = 0
        var extractedCount = 0
        var skippedCount = 0
        var retryScheduledCount = 0
        var failedCount = 0
        var staleRevisionCount = 0

        while !Task.isCancelled {
            let claimedWork: [(job: ProcessingJob, file: IndexedFile?)] = try await database.write {
                conn in
                let jobs = try ProcessingJobRepository.fetchClaimableJobs(
                    limit: batchLimit,
                    on: conn
                )
                var pairs: [(job: ProcessingJob, file: IndexedFile?)] = []
                for job in jobs {
                    try ProcessingJobRepository.markRunning(jobID: job.id, on: conn)
                    let file = try IndexedFileRepository.find(byID: job.fileID, on: conn)
                    pairs.append((job, file))
                }
                return pairs
            }

            if claimedWork.isEmpty {
                break
            }

            let outcomes = await executeBatch(claimedWork)

            let batchCounts = try await database.write { conn -> ExtractionBatchSummary in
                var bProcessed = 0
                var bExtracted = 0
                var bSkipped = 0
                var bRetry = 0
                var bFailed = 0
                var bStale = 0
                let now = Date()

                for outcome in outcomes {
                    bProcessed += 1
                    switch outcome {
                    case .extracted(let job, let content):
                        guard
                            let currentFile = try IndexedFileRepository.find(
                                byID: job.fileID,
                                on: conn
                            ),
                            currentFile.status == .active,
                            currentFile.identity.revisionToken == job.fileRevisionToken
                        else {
                            try ProcessingJobRepository.markCompleted(
                                jobID: job.id,
                                status: .skipped,
                                errorDetail: "File changed or removed before commit.",
                                now: now,
                                on: conn
                            )
                            bStale += 1
                            bSkipped += 1
                            continue
                        }

                        let contentStatus: ContentExtractionStatus =
                            content.warnings.isEmpty ? .extracted : .partial
                        let contentRecord = FileContentRecord(
                            fileID: currentFile.id,
                            extractorID: content.extractorID,
                            extractorVersion: content.extractorVersion,
                            status: contentStatus,
                            fullText: content.fullText,
                            pageCount: content.pages.count,
                            characterCount: content.characterCount,
                            warnings: content.warnings,
                            fileRevisionToken: currentFile.identity.revisionToken,
                            extractedAt: now
                        )
                        let pageRecords = content.pages.map { page in
                            FilePageRecord(
                                fileID: currentFile.id,
                                pageNumber: page.pageNumber,
                                label: page.label,
                                sourceKind: page.sourceKind,
                                text: page.text,
                                recognitionLevel: page.recognitionLevel,
                                detectedLanguage: page.detectedLanguage
                            )
                        }
                        try FileContentRepository.upsert(
                            contentRecord,
                            pages: pageRecords,
                            on: conn
                        )
                        try SearchIndexRepository.syncFile(fileID: currentFile.id, on: conn)
                        try hybridRetrieval.indexFileChunks(
                            file: currentFile,
                            pages: pageRecords,
                            on: conn
                        )
                        try ProcessingJobRepository.markCompleted(
                            jobID: job.id,
                            status: .completed,
                            now: now,
                            on: conn
                        )
                        bExtracted += 1

                    case .skipped(let job, let reason):
                        if let currentFile = try IndexedFileRepository.find(
                            byID: job.fileID,
                            on: conn
                        ) {
                            let skippedContent = FileContentRecord(
                                fileID: currentFile.id,
                                extractorID: "sutra.skipped",
                                extractorVersion: "1.0.0",
                                status: .skipped,
                                fullText: "",
                                pageCount: 0,
                                characterCount: 0,
                                warnings: [reason],
                                fileRevisionToken: currentFile.identity.revisionToken,
                                extractedAt: now
                            )
                            try FileContentRepository.upsert(
                                skippedContent,
                                pages: [],
                                on: conn
                            )
                        }
                        try ProcessingJobRepository.markCompleted(
                            jobID: job.id,
                            status: .skipped,
                            errorDetail: reason,
                            now: now,
                            on: conn
                        )
                        bSkipped += 1

                    case .failed(let job, let code, let detail, let retryable):
                        if !retryable {
                            // Force permanent failure without scheduling retries.
                            let _ = try ProcessingJobRepository.markRetryOrFailed(
                                jobID: job.id,
                                errorCode: code,
                                errorDetail: detail,
                                retryDelaySeconds: 0,
                                now: now,
                                on: conn
                            )
                            // Ensure terminal failed state when non-retryable.
                            let stmt = try conn.prepare(
                                """
                                UPDATE processing_jobs
                                SET status = ?, next_retry_at = NULL, updated_at = ?
                                WHERE id = ?;
                                """
                            )
                            try stmt.bind(ProcessingJobStatus.failed.rawValue, at: 1)
                            try stmt.bind(now, at: 2)
                            try stmt.bind(job.id.uuidString, at: 3)
                            try stmt.step()
                            bFailed += 1
                        } else {
                            let nextState = try ProcessingJobRepository.markRetryOrFailed(
                                jobID: job.id,
                                errorCode: code,
                                errorDetail: detail,
                                retryDelaySeconds: 5,
                                now: now,
                                on: conn
                            )
                            if nextState == .retryScheduled {
                                bRetry += 1
                            } else {
                                bFailed += 1
                            }
                        }
                    }
                }

                return ExtractionBatchSummary(
                    processedCount: bProcessed,
                    extractedCount: bExtracted,
                    skippedCount: bSkipped,
                    retryScheduledCount: bRetry,
                    failedCount: bFailed,
                    staleRevisionCount: bStale
                )
            }

            processedCount += batchCounts.processedCount
            extractedCount += batchCounts.extractedCount
            skippedCount += batchCounts.skippedCount
            retryScheduledCount += batchCounts.retryScheduledCount
            failedCount += batchCounts.failedCount
            staleRevisionCount += batchCounts.staleRevisionCount
        }

        let summary = ExtractionBatchSummary(
            processedCount: processedCount,
            extractedCount: extractedCount,
            skippedCount: skippedCount,
            retryScheduledCount: retryScheduledCount,
            failedCount: failedCount,
            staleRevisionCount: staleRevisionCount
        )
        logger.info(
            "Extraction pass finished processed=\(processedCount) extracted=\(extractedCount) skipped=\(skippedCount) retry=\(retryScheduledCount) failed=\(failedCount)"
        )
        return summary
    }

    private func executeBatch(
        _ items: [(job: ProcessingJob, file: IndexedFile?)]
    ) async -> [JobExecutionOutcome] {
        var outcomes: [JobExecutionOutcome] = []
        outcomes.reserveCapacity(items.count)

        await withTaskGroup(of: JobExecutionOutcome.self) { group in
            var index = 0

            func enqueueNext() {
                guard index < items.count, !Task.isCancelled else { return }
                let item = items[index]
                index += 1
                group.addTask {
                    await self.processSingle(job: item.job, file: item.file)
                }
            }

            for _ in 0..<min(maxConcurrentJobs, items.count) {
                enqueueNext()
            }

            while let result = await group.next() {
                outcomes.append(result)
                enqueueNext()
            }
        }

        return outcomes
    }

    private func processSingle(
        job: ProcessingJob,
        file: IndexedFile?
    ) async -> JobExecutionOutcome {
        guard let file, file.status == .active else {
            return .skipped(job, reason: "File is no longer active on disk.")
        }
        guard file.identity.revisionToken == job.fileRevisionToken else {
            return .skipped(job, reason: "File revision changed prior to extraction.")
        }

        do {
            let outcome = try await coordinator.extract(from: file, options: options)
            switch outcome {
            case .extracted(let content):
                return .extracted(job, content)
            case .unsupported:
                return .skipped(job, reason: "Unsupported format for content extraction.")
            }
        } catch let error as SutraError {
            let retryable = error.code != .archiveLimitExceeded && error.code != .permissionDenied
            return .failed(
                job,
                code: error.code.rawValue,
                detail: error.userMessage,
                retryable: retryable
            )
        } catch {
            return .failed(
                job,
                code: SutraErrorCode.extractionFailed.rawValue,
                detail: "Unexpected extraction failure: \(error.localizedDescription)",
                retryable: true
            )
        }
    }
}
