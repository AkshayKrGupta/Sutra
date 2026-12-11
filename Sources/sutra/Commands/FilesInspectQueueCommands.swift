import Foundation
import SutraCore
import SutraIPC
import SutraPersistence
import SutraProcessing

/// Queue counts and entries returned by `sutra queue --json`.
public struct QueueStatusReport: Sendable, Codable, Equatable {
    public let queuedCount: Int
    public let runningCount: Int
    public let completedCount: Int
    public let retryScheduledCount: Int
    public let failedCount: Int
    public let skippedCount: Int
    public let jobs: [ProcessingJob]

    public init(
        queuedCount: Int,
        runningCount: Int,
        completedCount: Int,
        retryScheduledCount: Int,
        failedCount: Int,
        skippedCount: Int,
        jobs: [ProcessingJob]
    ) {
        self.queuedCount = queuedCount
        self.runningCount = runningCount
        self.completedCount = completedCount
        self.retryScheduledCount = retryScheduledCount
        self.failedCount = failedCount
        self.skippedCount = skippedCount
        self.jobs = jobs
    }
}

enum FilesInspectQueueCommands {
    static func handleFiles(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        var wantsJSON = false
        var rootFilter: String?
        var statusFilter: FileStatus?
        var limit = 100

        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--json":
                wantsJSON = true
                index += 1
            case "--root":
                guard index + 1 < arguments.count else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Missing value for '--root'.\n"
                    )
                }
                rootFilter = arguments[index + 1]
                index += 2
            case "--status":
                guard index + 1 < arguments.count else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Missing value for '--status'.\n"
                    )
                }
                guard let parsed = FileStatus(rawValue: arguments[index + 1]) else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr:
                            "Invalid status '\(arguments[index + 1])'. Expected active, missing, inaccessible, or trashed.\n"
                    )
                }
                statusFilter = parsed
                index += 2
            case "--limit":
                guard let parsed = CLIFormatting.parsePositiveInt(at: index + 1, in: arguments)
                else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Invalid '--limit' value.\n"
                    )
                }
                limit = parsed
                index += 2
            default:
                return CLIRunResult(
                    exitCode: .invalidArguments,
                    stderr: "Unsupported option '\(arg)' for 'files'.\n"
                )
            }
        }

        let resolvedStatus = statusFilter
        let resolvedLimit = limit
        let resolvedRoot = rootFilter

        return await CLIFormatting.runWithDatabaseErrors(
            command: "files",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to query stored files."
        ) {
            let db = try context.openExistingReadOnlyDatabase()
            let resolvedRootID: UUID?
            if let resolvedRoot {
                guard let root = try await context.resolveRoot(identifier: resolvedRoot, in: db)
                else {
                    throw SutraError(
                        code: .invalidInput,
                        userMessage: "No registered root matched '\(resolvedRoot)'."
                    )
                }
                resolvedRootID = root.id
            } else {
                resolvedRootID = nil
            }

            let summaries = try await db.read { conn in
                try IndexedFileRepository.listSummaries(
                    rootID: resolvedRootID,
                    status: resolvedStatus,
                    limit: resolvedLimit,
                    on: conn
                )
            }

            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "files", payload: summaries)
            }
            guard !summaries.isEmpty else {
                return CLIRunResult(exitCode: .success, stdout: "No indexed files found.\n")
            }

            let lines = summaries.map { summary in
                let f = summary.file
                let kind = summary.metadata?.localizedKind ?? f.uti
                return "\(f.status.rawValue)\t\(f.sizeBytes)B\t\(kind)\t\(f.path)"
            }
            return CLIRunResult(exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        }
    }

    static func handleInspect(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        let wantsJSON = arguments.contains("--json")
        let positional = arguments.filter { $0 != "--json" }

        guard positional.count == 1, let identifier = positional.first else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Usage: sutra inspect <file-id-or-path> [--json]\n"
            )
        }

        return await CLIFormatting.runWithDatabaseErrors(
            command: "inspect",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to inspect stored file."
        ) {
            let db = try context.openExistingReadOnlyDatabase()
            guard let file = try await context.resolveIndexedFile(identifier: identifier, in: db)
            else {
                throw SutraError(
                    code: .invalidInput,
                    userMessage: "No indexed file matched '\(identifier)'."
                )
            }

            let detail = try await db.read { conn -> FileInspectionDetail in
                let summary =
                    try IndexedFileRepository.findSummary(byID: file.id, on: conn)
                    ?? IndexedFileSummary(file: file, metadata: nil)
                let content = try FileContentRepository.find(fileID: file.id, on: conn)
                let pages = try FileContentRepository.listPages(fileID: file.id, on: conn)
                let tags = try SearchIndexRepository.listTagRecords(fileID: file.id, on: conn)
                let insight = try FileInsightRepository.find(
                    fileID: file.id,
                    matchingRevision: file.identity.revisionToken,
                    on: conn
                )
                return FileInspectionDetail(
                    summary: summary,
                    content: content,
                    pages: pages,
                    tags: tags,
                    insight: insight
                )
            }

            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "inspect", payload: detail)
            }
            return CLIRunResult(exitCode: .success, stdout: formatInspectionText(detail))
        }
    }

    static func handleQueue(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        var wantsJSON = false
        var failedOnly = false
        var shouldRetry = false
        var limit = 50

        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--json":
                wantsJSON = true
                index += 1
            case "--failed":
                failedOnly = true
                index += 1
            case "--retry":
                shouldRetry = true
                index += 1
            case "--limit":
                guard let parsed = CLIFormatting.parsePositiveInt(at: index + 1, in: arguments)
                else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Invalid '--limit' value.\n"
                    )
                }
                limit = parsed
                index += 2
            default:
                return CLIRunResult(
                    exitCode: .invalidArguments,
                    stderr: "Unsupported option '\(arg)' for 'queue'.\n"
                )
            }
        }

        let resolvedFailedOnly = failedOnly
        let resolvedLimit = limit
        let resolvedRetry = shouldRetry

        return await CLIFormatting.runWithDatabaseErrors(
            command: "queue",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to inspect processing queue."
        ) {
            let db = try context.openExistingReadOnlyDatabase()
            if resolvedRetry {
                _ = try await context.sendWithOptionalHelper(.retryFailedJobs) {
                    let rwDB = try context.openReadWriteDatabase()
                    _ = try await rwDB.write { conn in
                        try ProcessingJobRepository.resetFailedJobs(on: conn)
                    }
                    let worker = ExtractionJobWorker(database: rwDB)
                    _ = try await worker.processPendingJobs()
                    return .acknowledged(contractVersion: IPCContractVersion.current)
                }
            }

            let report = try await db.read { conn -> QueueStatusReport in
                let snapshot = try IndexDiagnosticsRepository.fetchSnapshot(on: conn)
                let filterStatuses: [ProcessingJobStatus]? =
                    resolvedFailedOnly ? [.failed, .retryScheduled, .skipped] : nil
                let jobs = try ProcessingJobRepository.listJobs(
                    statuses: filterStatuses,
                    limit: resolvedLimit,
                    on: conn
                )
                return QueueStatusReport(
                    queuedCount: snapshot.queuedJobCount,
                    runningCount: snapshot.runningJobCount,
                    completedCount: snapshot.completedJobCount,
                    retryScheduledCount: snapshot.retryScheduledJobCount,
                    failedCount: snapshot.failedJobCount,
                    skippedCount: snapshot.skippedJobCount,
                    jobs: jobs
                )
            }

            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "queue", payload: report)
            }

            var lines = [
                "Queue Summary: queued=\(report.queuedCount) running=\(report.runningCount) completed=\(report.completedCount) retry=\(report.retryScheduledCount) failed=\(report.failedCount) skipped=\(report.skippedCount)"
            ]
            for job in report.jobs {
                let detail = job.lastErrorDetail.map { " — \($0)" } ?? ""
                lines.append(
                    "  \(job.jobType.rawValue)\t\(job.status.rawValue)\tattempts=\(job.attemptCount)/\(job.maxAttempts)\tfile=\(job.fileID.uuidString)\(detail)"
                )
            }
            return CLIRunResult(exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        }
    }

    private static func formatInspectionText(_ detail: FileInspectionDetail) -> String {
        var lines = [
            "File: \(detail.summary.file.filename) (\(detail.summary.file.status.rawValue))",
            "Path: \(detail.summary.file.path)",
            "Type: \(detail.summary.metadata?.localizedKind ?? detail.summary.file.uti)",
            "Size: \(detail.summary.file.sizeBytes) bytes",
        ]
        if !detail.tags.isEmpty {
            lines.append("Tags: \(detail.tags.map(\.tag).joined(separator: ", "))")
        }
        if let insight = detail.insight {
            lines.append("Insight: [\(insight.category)] \(insight.summary)")
        }
        if let content = detail.content {
            lines.append(
                "Extraction: \(content.status.rawValue) via \(content.extractorID) v\(content.extractorVersion) (\(content.pageCount) pages, \(content.characterCount) chars)"
            )
            if !content.warnings.isEmpty {
                lines.append("Warnings: \(content.warnings.joined(separator: "; "))")
            }
            for page in detail.pages {
                let header = page.label ?? "Page \(page.pageNumber)"
                let ocrInfo = page.recognitionLevel.map { " [OCR:\($0)]" } ?? ""
                let langInfo = page.detectedLanguage.map { " [lang:\($0)]" } ?? ""
                let preview = String(page.text.prefix(160))
                    .replacingOccurrences(of: "\n", with: " ")
                lines.append(
                    "  - \(header) (\(page.sourceKind.rawValue)\(ocrInfo)\(langInfo)): \(preview)"
                )
            }
        } else {
            lines.append("Extraction: not extracted yet")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
