import Foundation
import SutraConfiguration
import SutraCore
import SutraExtraction
import SutraFileSystem
import SutraIPC
import SutraPersistence
import SutraProcessing
import SutraSearch
import SutraVision

/// Versioned CLI JSON envelope per TECHNICAL_DESIGN.md section 11.
public struct CLIJSONEnvelope<Payload: Encodable & Sendable>: Encodable, Sendable {
    public let schemaVersion: Int
    public let command: String
    public let data: Payload

    public init(schemaVersion: Int = 1, command: String, data: Payload) {
        self.schemaVersion = schemaVersion
        self.command = command
        self.data = data
    }
}

/// Versioned diagnostic summary returned by `sutra doctor --json`.
public struct DoctorReport: Sendable, Codable, Equatable {
    public let productName: String
    public let buildInfo: SutraBuildInfo
    public let ipcContractVersion: Int
    public let helperState: HelperRegistrationState
    public let databasePath: String
    public let databaseExists: Bool
    public let schemaVersion: Int
    public let databaseIntegrityOK: Bool?
    public let scanRootCount: Int
    public let activeFileCount: Int
    public let extractedContentCount: Int
    public let queuedJobCount: Int
    public let failedJobCount: Int
    public let skippedJobCount: Int
    public let visionOCRAvailable: Bool
    public let fts5Available: Bool
    public let indexedSearchDocumentCount: Int
    public let appleFoundationModelsStatus: String
    public let logsDirectoryPath: String
    public let status: String

    public init(
        productName: String = SutraIdentity.productName,
        buildInfo: SutraBuildInfo = .current,
        ipcContractVersion: Int = IPCContractVersion.current,
        helperState: HelperRegistrationState,
        databasePath: String,
        databaseExists: Bool,
        schemaVersion: Int,
        databaseIntegrityOK: Bool?,
        scanRootCount: Int,
        activeFileCount: Int,
        extractedContentCount: Int,
        queuedJobCount: Int,
        failedJobCount: Int,
        skippedJobCount: Int,
        visionOCRAvailable: Bool,
        fts5Available: Bool,
        indexedSearchDocumentCount: Int,
        appleFoundationModelsStatus: String,
        logsDirectoryPath: String,
        status: String
    ) {
        self.productName = productName
        self.buildInfo = buildInfo
        self.ipcContractVersion = ipcContractVersion
        self.helperState = helperState
        self.databasePath = databasePath
        self.databaseExists = databaseExists
        self.schemaVersion = schemaVersion
        self.databaseIntegrityOK = databaseIntegrityOK
        self.scanRootCount = scanRootCount
        self.activeFileCount = activeFileCount
        self.extractedContentCount = extractedContentCount
        self.queuedJobCount = queuedJobCount
        self.failedJobCount = failedJobCount
        self.skippedJobCount = skippedJobCount
        self.visionOCRAvailable = visionOCRAvailable
        self.fts5Available = fts5Available
        self.indexedSearchDocumentCount = indexedSearchDocumentCount
        self.appleFoundationModelsStatus = appleFoundationModelsStatus
        self.logsDirectoryPath = logsDirectoryPath
        self.status = status
    }
}

/// Combined scan and extraction report returned by `sutra scan --json`.
public struct ScanCommandReport: Sendable, Codable, Equatable {
    public let sessions: [ScanSession]
    public let extraction: ExtractionBatchSummary?

    public init(sessions: [ScanSession], extraction: ExtractionBatchSummary?) {
        self.sessions = sessions
        self.extraction = extraction
    }
}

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

/// Captures CLI command output and exit code for testable execution.
public struct CLIRunResult: Sendable, Equatable {
    public let exitCode: SutraExitCode
    public let stdout: String
    public let stderr: String

    public init(exitCode: SutraExitCode, stdout: String = "", stderr: String = "") {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Deterministic command dispatcher for the `sutra` CLI (M1 persistence and discovery).
public enum SutraCommandRunner {
    public static func run(
        arguments: [String],
        storagePaths: SutraStoragePaths = .standard(),
        fileManager: FileManager = .default
    ) async -> CLIRunResult {
        let args = Array(arguments.dropFirst())
        guard let command = args.first else {
            return CLIRunResult(exitCode: .success, stdout: helpText())
        }

        let rest = Array(args.dropFirst())
        switch command {
        case "-h", "--help", "help":
            return CLIRunResult(exitCode: .success, stdout: helpText())
        case "-v", "--version", "version":
            let info = SutraBuildInfo.current
            return CLIRunResult(
                exitCode: .success,
                stdout:
                    "\(SutraIdentity.cliCommand) \(info.version) (\(info.milestone), \(info.architecture))\n"
            )
        case "status":
            return await handleStatus(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager
            )
        case "doctor":
            return await handleDoctor(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager
            )
        case "roots":
            return await handleRoots(arguments: rest, storagePaths: storagePaths)
        case "scan":
            return await handleScan(arguments: rest, storagePaths: storagePaths)
        case "files":
            return await handleFiles(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager
            )
        case "inspect":
            return await handleInspect(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager
            )
        case "queue":
            return await handleQueue(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager
            )
        case "search":
            return await handleSearch(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager
            )
        default:
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Unknown or unimplemented command '\(command)'. Run 'sutra --help' for available commands.\n"
            )
        }
    }

    // MARK: - status

    private static func handleStatus(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager
    ) async -> CLIRunResult {
        let wantsJSON = arguments.contains("--json")
        let unsupported = arguments.filter { $0 != "--json" }
        guard unsupported.isEmpty else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Unsupported option(s) for 'status': \(unsupported.joined(separator: ", "))\n"
            )
        }

        let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
        var rootCount = 0
        var fileCount = 0

        if fileManager.fileExists(atPath: dbPath) {
            let outcome = await withErrorHandling(
                fallbackMessage: "Failed to read runtime status."
            ) {
                let db = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
                let counts = try await db.read { conn in
                    let roots = try ScanRootRepository.count(on: conn)
                    let files = try IndexedFileRepository.count(status: .active, on: conn)
                    return (roots, files)
                }
                rootCount = counts.0
                fileCount = counts.1
                return nil
            }
            if let outcome {
                return outcome
            }
        }

        let snapshot = RuntimeStatusSnapshot(
            buildInfo: .current,
            helperState: .unavailable,
            databasePath: dbPath,
            isIndexingPaused: false,
            scanRootCount: rootCount,
            indexedFileCount: fileCount
        )

        if wantsJSON {
            return encodeJSON(command: "status", payload: snapshot)
        }

        let output = """
            \(SutraIdentity.productName) \(snapshot.buildInfo.version) [\(snapshot.buildInfo.milestone)]
            Helper: \(snapshot.helperState.rawValue)
            Scan roots: \(snapshot.scanRootCount)
            Indexed files: \(snapshot.indexedFileCount)
            """
        return CLIRunResult(exitCode: .success, stdout: output + "\n")
    }

    // MARK: - doctor

    private static func handleDoctor(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager
    ) async -> CLIRunResult {
        let wantsJSON = arguments.contains("--json")
        let unsupported = arguments.filter { $0 != "--json" }
        guard unsupported.isEmpty else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Unsupported option(s) for 'doctor': \(unsupported.joined(separator: ", "))\n"
            )
        }

        let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
        let dbExists = fileManager.fileExists(atPath: dbPath)
        var schemaVersion = 0
        var integrityOK: Bool?
        var rootCount = 0
        var activeFileCount = 0
        var extractedContentCount = 0
        var queuedJobCount = 0
        var failedJobCount = 0
        var skippedJobCount = 0
        var fts5Available = false
        var indexedSearchDocumentCount = 0
        let visionAvailable = VisionOCRService.isAvailable()
        let afmStatus = RuntimeCapabilityChecker.appleFoundationModelsStatus()

        if dbExists {
            let outcome = await withErrorHandling(
                fallbackMessage: "Failed to run database diagnostics."
            ) {
                let db = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
                schemaVersion = try await db.currentSchemaVersion()
                integrityOK = try await db.verifyIntegrity()
                let counts = try await db.read { conn in
                    let roots = try ScanRootRepository.count(on: conn)
                    let files = try IndexedFileRepository.count(status: .active, on: conn)
                    let extracted = try FileContentRepository.count(on: conn)
                    let queued = try ProcessingJobRepository.count(status: .queued, on: conn)
                    let failed = try ProcessingJobRepository.count(status: .failed, on: conn)
                    let skipped = try ProcessingJobRepository.count(status: .skipped, on: conn)
                    let fts5 = try SearchIndexRepository.isFTS5Available(on: conn)
                    let indexedDocs =
                        fts5
                        ? try SearchIndexRepository.indexedDocumentCount(on: conn)
                        : 0
                    return (roots, files, extracted, queued, failed, skipped, fts5, indexedDocs)
                }
                rootCount = counts.0
                activeFileCount = counts.1
                extractedContentCount = counts.2
                queuedJobCount = counts.3
                failedJobCount = counts.4
                skippedJobCount = counts.5
                fts5Available = counts.6
                indexedSearchDocumentCount = counts.7
                return nil
            }
            if let outcome {
                return outcome
            }
        }

        let statusText =
            if !dbExists {
                "ready-uninitialized"
            } else if integrityOK == true {
                "healthy"
            } else {
                "integrity-warning"
            }

        let report = DoctorReport(
            helperState: .unavailable,
            databasePath: dbPath,
            databaseExists: dbExists,
            schemaVersion: schemaVersion,
            databaseIntegrityOK: integrityOK,
            scanRootCount: rootCount,
            activeFileCount: activeFileCount,
            extractedContentCount: extractedContentCount,
            queuedJobCount: queuedJobCount,
            failedJobCount: failedJobCount,
            skippedJobCount: skippedJobCount,
            visionOCRAvailable: visionAvailable,
            fts5Available: fts5Available,
            indexedSearchDocumentCount: indexedSearchDocumentCount,
            appleFoundationModelsStatus: afmStatus.displayDescription,
            logsDirectoryPath: storagePaths.logsDirectory.path(percentEncoded: false),
            status: statusText
        )

        if wantsJSON {
            return encodeJSON(command: "doctor", payload: report)
        }

        let integrityLabel =
            switch integrityOK {
            case .some(true): "ok"
            case .some(false): "failed"
            case .none: "not-created"
            }
        let fts5Label =
            if !dbExists {
                "not-created"
            } else if fts5Available {
                "available (indexed documents: \(indexedSearchDocumentCount))"
            } else {
                "missing"
            }

        let output = """
            Sutra Doctor (\(report.buildInfo.milestone))
            - Version: \(report.buildInfo.version) (\(report.buildInfo.architecture))
            - IPC Schema: v\(report.ipcContractVersion)
            - Helper State: \(report.helperState.rawValue) (M5 integration pending)
            - Vision OCR: \(report.visionOCRAvailable ? "available" : "unavailable")
            - FTS5 Search: \(fts5Label)
            - Apple Foundation Models: \(afmStatus.displayDescription)
            - Database Path: \(report.databasePath) (exists: \(report.databaseExists ? "yes" : "no"))
            - Schema Version: v\(report.schemaVersion) (integrity: \(integrityLabel))
            - Scan Roots: \(report.scanRootCount)
            - Active Files: \(report.activeFileCount) (extracted records: \(report.extractedContentCount))
            - Jobs: queued=\(report.queuedJobCount), failed=\(report.failedJobCount), skipped=\(report.skippedJobCount)
            - Logs Directory: \(report.logsDirectoryPath)
            - Status: \(report.status)
            """
        return CLIRunResult(exitCode: .success, stdout: output + "\n")
    }

    // MARK: - roots

    private static func handleRoots(
        arguments: [String],
        storagePaths: SutraStoragePaths
    ) async -> CLIRunResult {
        guard let subcommand = arguments.first else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Usage: sutra roots <list|add|remove> ...\n"
            )
        }
        let rest = Array(arguments.dropFirst())
        let wantsJSON = rest.contains("--json")
        let positional = rest.filter { $0 != "--json" }

        switch subcommand {
        case "list":
            guard positional.isEmpty else {
                return CLIRunResult(
                    exitCode: .invalidArguments,
                    stderr: "Unexpected arguments for 'roots list'.\n"
                )
            }
            let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
            guard FileManager.default.fileExists(atPath: dbPath) else {
                if wantsJSON {
                    return encodeJSON(command: "roots.list", payload: [ScanRoot]())
                }
                return CLIRunResult(exitCode: .success, stdout: "No folders registered.\n")
            }

            do {
                let db = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
                let roots = try await db.read { conn in
                    try ScanRootRepository.listAll(on: conn)
                }
                if wantsJSON {
                    return encodeJSON(command: "roots.list", payload: roots)
                }
                if roots.isEmpty {
                    return CLIRunResult(exitCode: .success, stdout: "No folders registered.\n")
                }
                let lines = roots.map { root in
                    "\(root.id.uuidString)\t\(root.accessStatus.rawValue)\t\(root.path)"
                }
                return CLIRunResult(
                    exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
            } catch let error as SutraError {
                return failureResult(for: error)
            } catch {
                return failureResult(
                    for: SutraError(
                        code: .databaseFailure,
                        userMessage: "Failed to list scan roots.",
                        diagnosticDetail: String(describing: error)
                    )
                )
            }

        case "add":
            guard positional.count == 1, let rawPath = positional.first else {
                return CLIRunResult(
                    exitCode: .invalidArguments,
                    stderr: "Usage: sutra roots add <folder-path> [--json]\n"
                )
            }
            let expanded = NSString(string: rawPath).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded, isDirectory: true)
            do {
                let db = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
                let scanner = FolderScanService(database: db, storagePaths: storagePaths)
                let root = try await scanner.addRoot(at: url)
                if wantsJSON {
                    return encodeJSON(command: "roots.add", payload: root)
                }
                return CLIRunResult(
                    exitCode: .success,
                    stdout: "Added root \(root.id.uuidString): \(root.path)\n"
                )
            } catch let error as SutraError {
                return failureResult(for: error)
            } catch {
                return failureResult(
                    for: SutraError(
                        code: .databaseFailure,
                        userMessage: "Failed to add scan root.",
                        diagnosticDetail: String(describing: error)
                    )
                )
            }

        case "remove":
            guard positional.count == 1, let identifier = positional.first else {
                return CLIRunResult(
                    exitCode: .invalidArguments,
                    stderr: "Usage: sutra roots remove <root-id-or-path> [--json]\n"
                )
            }
            do {
                let db = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
                let targetRoot = try await resolveRoot(identifier: identifier, in: db)
                guard let targetRoot else {
                    return failureResult(
                        for: SutraError(
                            code: .invalidInput,
                            userMessage: "No registered root matched '\(identifier)'."
                        )
                    )
                }
                let scanner = FolderScanService(database: db, storagePaths: storagePaths)
                try await scanner.removeRoot(id: targetRoot.id)
                if wantsJSON {
                    return encodeJSON(command: "roots.remove", payload: targetRoot)
                }
                return CLIRunResult(
                    exitCode: .success,
                    stdout: "Removed root \(targetRoot.id.uuidString): \(targetRoot.path)\n"
                )
            } catch let error as SutraError {
                return failureResult(for: error)
            } catch {
                return failureResult(
                    for: SutraError(
                        code: .databaseFailure,
                        userMessage: "Failed to remove scan root.",
                        diagnosticDetail: String(describing: error)
                    )
                )
            }

        default:
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Unknown 'roots' subcommand '\(subcommand)'.\n"
            )
        }
    }

    // MARK: - scan

    private static func handleScan(
        arguments: [String],
        storagePaths: SutraStoragePaths
    ) async -> CLIRunResult {
        let wantsJSON = arguments.contains("--json")
        let skipExtraction = arguments.contains("--no-extract")
        let positional = arguments.filter { $0 != "--json" && $0 != "--no-extract" }

        guard positional.count <= 1 else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Usage: sutra scan [<folder-path-or-root-id>] [--no-extract] [--json]\n"
            )
        }

        do {
            let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
            let scanner = FolderScanService(database: db, storagePaths: storagePaths)
            let worker = ExtractionJobWorker(database: db)

            let sessions: [ScanSession]
            let rootPathLabel: String?

            if let target = positional.first {
                let root: ScanRoot
                if let existing = try await resolveRoot(identifier: target, in: db) {
                    root = existing
                } else {
                    let expanded = NSString(string: target).expandingTildeInPath
                    let url = URL(fileURLWithPath: expanded, isDirectory: true)
                    root = try await scanner.addRoot(at: url)
                }
                let session = try await scanner.scanRoot(id: root.id, triggerKind: .manual)
                sessions = [session]
                rootPathLabel = root.path
            } else {
                sessions = try await scanner.scanAllActiveRoots(triggerKind: .manual)
                rootPathLabel = nil
                guard !sessions.isEmpty else {
                    return failureResult(
                        for: SutraError(
                            code: .indexUnavailable,
                            userMessage:
                                "No folders are selected for indexing. Add one with 'sutra roots add <folder>' or pass a folder to 'sutra scan <folder>'."
                        )
                    )
                }
            }

            let extractionSummary: ExtractionBatchSummary? =
                if skipExtraction {
                    nil
                } else {
                    try await worker.processPendingJobs()
                }

            if wantsJSON {
                let report = ScanCommandReport(sessions: sessions, extraction: extractionSummary)
                return encodeJSON(command: "scan", payload: report)
            }

            var output = sessions.map { formatSessionSummary($0, rootPath: rootPathLabel) }.joined()
            if let extractionSummary {
                output += formatExtractionSummary(extractionSummary)
            }
            return CLIRunResult(exitCode: .success, stdout: output)
        } catch let error as SutraError {
            return failureResult(for: error)
        } catch {
            return failureResult(
                for: SutraError(
                    code: .databaseFailure,
                    userMessage: "Folder scan failed.",
                    diagnosticDetail: String(describing: error)
                )
            )
        }
    }

    // MARK: - files

    private static func handleFiles(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager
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
                            "Invalid status '\(arguments[index + 1])'. Expected active, missing, or inaccessible.\n"
                    )
                }
                statusFilter = parsed
                index += 2
            case "--limit":
                guard index + 1 < arguments.count, let parsedLimit = Int(arguments[index + 1]),
                    parsedLimit > 0
                else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Invalid '--limit' value.\n"
                    )
                }
                limit = parsedLimit
                index += 2
            default:
                return CLIRunResult(
                    exitCode: .invalidArguments,
                    stderr: "Unsupported option '\(arg)' for 'files'.\n"
                )
            }
        }

        let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
        guard fileManager.fileExists(atPath: dbPath) else {
            return failureResult(
                for: SutraError(
                    code: .indexUnavailable,
                    userMessage: "No index database exists yet. Run 'sutra scan <folder>' first."
                )
            )
        }

        do {
            let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
            let resolvedRootID: UUID?
            if let rootFilter {
                guard let root = try await resolveRoot(identifier: rootFilter, in: db) else {
                    return failureResult(
                        for: SutraError(
                            code: .invalidInput,
                            userMessage: "No registered root matched '\(rootFilter)'."
                        )
                    )
                }
                resolvedRootID = root.id
            } else {
                resolvedRootID = nil
            }

            let resolvedStatusFilter = statusFilter
            let resolvedLimit = limit
            let summaries = try await db.read { conn in
                try IndexedFileRepository.listSummaries(
                    rootID: resolvedRootID,
                    status: resolvedStatusFilter,
                    limit: resolvedLimit,
                    on: conn
                )
            }

            if wantsJSON {
                return encodeJSON(command: "files", payload: summaries)
            }

            if summaries.isEmpty {
                return CLIRunResult(exitCode: .success, stdout: "No indexed files found.\n")
            }

            let lines = summaries.map { summary in
                let f = summary.file
                let kind = summary.metadata?.localizedKind ?? f.uti
                return
                    "\(f.status.rawValue)\t\(f.sizeBytes)B\t\(kind)\t\(f.path)"
            }
            return CLIRunResult(exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        } catch let error as SutraError {
            return failureResult(for: error)
        } catch {
            return failureResult(
                for: SutraError(
                    code: .databaseFailure,
                    userMessage: "Failed to query stored files.",
                    diagnosticDetail: String(describing: error)
                )
            )
        }
    }

    // MARK: - inspect

    private static func handleInspect(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager
    ) async -> CLIRunResult {
        let wantsJSON = arguments.contains("--json")
        let positional = arguments.filter { $0 != "--json" }

        guard positional.count == 1, let identifier = positional.first else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Usage: sutra inspect <file-id-or-path> [--json]\n"
            )
        }

        let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
        guard fileManager.fileExists(atPath: dbPath) else {
            return failureResult(
                for: SutraError(
                    code: .indexUnavailable,
                    userMessage: "No index database exists yet. Run 'sutra scan <folder>' first."
                )
            )
        }

        do {
            let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
            let maybeFile: IndexedFile?
            if let uuid = UUID(uuidString: identifier) {
                maybeFile = try await db.read { conn in
                    try IndexedFileRepository.find(byID: uuid, on: conn)
                }
            } else {
                let expanded = NSString(string: identifier).expandingTildeInPath
                let canonical = SutraStoragePaths.normalizedPath(
                    for: URL(fileURLWithPath: expanded),
                    resolvingSymlinks: true
                )
                maybeFile = try await db.read { conn in
                    if let exact = try IndexedFileRepository.find(byPath: canonical, on: conn) {
                        return exact
                    }
                    return try IndexedFileRepository.find(byPath: expanded, on: conn)
                }
            }

            guard let file = maybeFile else {
                return failureResult(
                    for: SutraError(
                        code: .invalidInput,
                        userMessage: "No indexed file matched '\(identifier)'."
                    )
                )
            }

            let detail = try await db.read { conn -> FileInspectionDetail in
                let summaries = try IndexedFileRepository.listSummaries(
                    rootID: file.rootID,
                    status: nil,
                    limit: 5_000,
                    on: conn
                )
                let summary =
                    summaries.first(where: { $0.id == file.id })
                    ?? IndexedFileSummary(file: file, metadata: nil)
                let content = try FileContentRepository.find(fileID: file.id, on: conn)
                let pages = try FileContentRepository.listPages(fileID: file.id, on: conn)
                return FileInspectionDetail(summary: summary, content: content, pages: pages)
            }

            if wantsJSON {
                return encodeJSON(command: "inspect", payload: detail)
            }

            var lines = [
                "File: \(detail.summary.file.filename) (\(detail.summary.file.status.rawValue))",
                "Path: \(detail.summary.file.path)",
                "Type: \(detail.summary.metadata?.localizedKind ?? detail.summary.file.uti)",
                "Size: \(detail.summary.file.sizeBytes) bytes",
            ]
            if let content = detail.content {
                lines.append(
                    "Extraction: \(content.status.rawValue) via \(content.extractorID) v\(content.extractorVersion) (\(content.pageCount) pages, \(content.characterCount) chars)"
                )
                if !content.warnings.isEmpty {
                    lines.append("Warnings: \(content.warnings.joined(separator: "; "))")
                }
                if !detail.pages.isEmpty {
                    for page in detail.pages {
                        let header = page.label ?? "Page \(page.pageNumber)"
                        let ocrInfo =
                            page.recognitionLevel.map { " [OCR:\($0)]" } ?? ""
                        let langInfo =
                            page.detectedLanguage.map { " [lang:\($0)]" } ?? ""
                        let preview = String(page.text.prefix(160))
                            .replacingOccurrences(of: "\n", with: " ")
                        lines.append(
                            "  - \(header) (\(page.sourceKind.rawValue)\(ocrInfo)\(langInfo)): \(preview)"
                        )
                    }
                }
            } else {
                lines.append("Extraction: not extracted yet")
            }
            return CLIRunResult(exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        } catch let error as SutraError {
            return failureResult(for: error)
        } catch {
            return failureResult(
                for: SutraError(
                    code: .databaseFailure,
                    userMessage: "Failed to inspect stored file.",
                    diagnosticDetail: String(describing: error)
                )
            )
        }
    }

    // MARK: - queue

    private static func handleQueue(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager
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
                guard index + 1 < arguments.count, let parsed = Int(arguments[index + 1]),
                    parsed > 0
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

        let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
        guard fileManager.fileExists(atPath: dbPath) else {
            return failureResult(
                for: SutraError(
                    code: .indexUnavailable,
                    userMessage: "No index database exists yet. Run 'sutra scan <folder>' first."
                )
            )
        }

        do {
            if shouldRetry {
                let rwDB = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL,
                    mode: .readWrite
                )
                _ = try await rwDB.write { conn in
                    try ProcessingJobRepository.resetFailedJobs(on: conn)
                }
                let worker = ExtractionJobWorker(database: rwDB)
                _ = try await worker.processPendingJobs()
            }

            let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
            let resolvedFailedOnly = failedOnly
            let resolvedLimit = limit
            let report = try await db.read { conn -> QueueStatusReport in
                let queued = try ProcessingJobRepository.count(status: .queued, on: conn)
                let running = try ProcessingJobRepository.count(status: .running, on: conn)
                let completed = try ProcessingJobRepository.count(status: .completed, on: conn)
                let retry = try ProcessingJobRepository.count(status: .retryScheduled, on: conn)
                let failed = try ProcessingJobRepository.count(status: .failed, on: conn)
                let skipped = try ProcessingJobRepository.count(status: .skipped, on: conn)
                let filterStatuses: [ProcessingJobStatus]? =
                    resolvedFailedOnly ? [.failed, .retryScheduled, .skipped] : nil
                let jobs = try ProcessingJobRepository.listJobs(
                    statuses: filterStatuses,
                    limit: resolvedLimit,
                    on: conn
                )
                return QueueStatusReport(
                    queuedCount: queued,
                    runningCount: running,
                    completedCount: completed,
                    retryScheduledCount: retry,
                    failedCount: failed,
                    skippedCount: skipped,
                    jobs: jobs
                )
            }

            if wantsJSON {
                return encodeJSON(command: "queue", payload: report)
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
        } catch let error as SutraError {
            return failureResult(for: error)
        } catch {
            return failureResult(
                for: SutraError(
                    code: .databaseFailure,
                    userMessage: "Failed to inspect processing queue.",
                    diagnosticDetail: String(describing: error)
                )
            )
        }
    }

    // MARK: - search

    private static func handleSearch(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager
    ) async -> CLIRunResult {
        var wantsJSON = false
        var typeOverride: String?
        var folderOverride: String?
        var afterOverride: String?
        var beforeOverride: String?
        var scopeOverride: SearchSourceScope?
        var limit = 50
        var queryTokens: [String] = []

        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--json":
                wantsJSON = true
                index += 1
            case "--type":
                guard index + 1 < arguments.count else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Missing value after '--type'.\n"
                    )
                }
                typeOverride = arguments[index + 1]
                index += 2
            case "--folder", "--in-folder":
                guard index + 1 < arguments.count else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Missing value after '\(arg)'.\n"
                    )
                }
                folderOverride = arguments[index + 1]
                index += 2
            case "--after":
                guard index + 1 < arguments.count else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Missing value after '--after' (expected YYYY-MM-DD).\n"
                    )
                }
                afterOverride = arguments[index + 1]
                index += 2
            case "--before":
                guard index + 1 < arguments.count else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Missing value after '--before' (expected YYYY-MM-DD).\n"
                    )
                }
                beforeOverride = arguments[index + 1]
                index += 2
            case "--in":
                guard index + 1 < arguments.count else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr:
                            "Missing value after '--in' (expected all, filename, content, or ocr).\n"
                    )
                }
                let rawScope = arguments[index + 1].lowercased()
                guard let parsedScope = SearchSourceScope(rawValue: rawScope) else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr:
                            "Invalid '--in' scope '\(arguments[index + 1])'. Expected all, filename, content, or ocr.\n"
                    )
                }
                scopeOverride = parsedScope
                index += 2
            case "--limit":
                guard index + 1 < arguments.count, let parsed = Int(arguments[index + 1]),
                    parsed > 0
                else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Expected a positive integer after '--limit'.\n"
                    )
                }
                limit = parsed
                index += 2
            default:
                if arg.hasPrefix("--") {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Unknown option '\(arg)' for 'search'.\n"
                    )
                }
                queryTokens.append(arg)
                index += 1
            }
        }

        let rawQuery = queryTokens.joined(separator: " ")

        return await runWithDatabaseErrors(
            fallbackMessage: "Search query failed."
        ) {
            let db = try openExistingReadOnlyDatabase(
                storagePaths: storagePaths,
                fileManager: fileManager
            )
            let service = SearchService()
            let response = try await service.search(
                rawQuery: rawQuery,
                typeOverride: typeOverride,
                folderOverride: folderOverride,
                afterOverride: afterOverride,
                beforeOverride: beforeOverride,
                scopeOverride: scopeOverride,
                limit: limit,
                in: db
            )

            if wantsJSON {
                return encodeJSON(command: "search", payload: response)
            }

            guard !response.results.isEmpty else {
                return CLIRunResult(
                    exitCode: .success,
                    stdout: "No matching files found.\n"
                )
            }

            var lines = [
                "Search results (\(response.results.count) of \(response.totalMatchedCount), \(response.durationMilliseconds) ms):"
            ]
            for (offset, hit) in response.results.enumerated() {
                let pageSuffix = hit.matchedPageLabel.map { " | \($0)" } ?? ""
                let sourceBadge = hit.matchSource.rawValue
                let scoreText = String(format: "%.2f", hit.score)
                lines.append(
                    "\(offset + 1). \(hit.file.filename) [\(sourceBadge)\(pageSuffix)] (score \(scoreText))"
                )
                lines.append("   \(hit.file.path)")
                if let snippet = hit.snippet, !snippet.isEmpty {
                    lines.append("   \(snippet)")
                }
            }
            return CLIRunResult(exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        }
    }

    // MARK: - Helpers

    private static func withErrorHandling(
        fallbackCode: SutraErrorCode = .databaseFailure,
        fallbackMessage: String,
        operation: () async throws -> CLIRunResult?
    ) async -> CLIRunResult? {
        do {
            return try await operation()
        } catch let error as SutraError {
            return failureResult(for: error)
        } catch {
            return failureResult(
                for: SutraError(
                    code: fallbackCode,
                    userMessage: fallbackMessage,
                    diagnosticDetail: String(describing: error)
                )
            )
        }
    }

    private static func runWithDatabaseErrors(
        fallbackCode: SutraErrorCode = .databaseFailure,
        fallbackMessage: String,
        operation: () async throws -> CLIRunResult
    ) async -> CLIRunResult {
        await withErrorHandling(fallbackCode: fallbackCode, fallbackMessage: fallbackMessage) {
            try await operation()
        }
            ?? failureResult(
                for: SutraError(
                    code: fallbackCode,
                    userMessage: fallbackMessage
                )
            )
    }

    private static func openExistingReadOnlyDatabase(
        storagePaths: SutraStoragePaths,
        fileManager: FileManager
    ) throws -> SutraDatabase {
        let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
        guard fileManager.fileExists(atPath: dbPath) else {
            throw SutraError(
                code: .indexUnavailable,
                userMessage:
                    "Sutra database has not been initialized yet. Run 'sutra scan <folder>' first."
            )
        }
        return try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
    }

    private static func resolveRoot(
        identifier: String,
        in database: SutraDatabase
    ) async throws -> ScanRoot? {
        if let uuid = UUID(uuidString: identifier) {
            return try await database.read { conn in
                try ScanRootRepository.find(byID: uuid, on: conn)
            }
        }
        let expanded = NSString(string: identifier).expandingTildeInPath
        let canonicalPath = SutraStoragePaths.normalizedPath(
            for: URL(fileURLWithPath: expanded, isDirectory: true),
            resolvingSymlinks: true
        )
        return try await database.read { conn in
            if let exact = try ScanRootRepository.find(byPath: canonicalPath, on: conn) {
                return exact
            }
            return try ScanRootRepository.find(byPath: expanded, on: conn)
        }
    }

    private static func formatSessionSummary(_ session: ScanSession, rootPath: String?) -> String {
        let targetLabel = rootPath ?? (session.rootID?.uuidString ?? "root")
        return """
            Scan \(session.status.rawValue): \(targetLabel)
            - Discovered: \(session.discoveredCount)
            - Added: \(session.addedCount), Updated: \(session.updatedCount), Moved: \(session.movedCount), Missing: \(session.deletedCount), Inaccessible: \(session.inaccessibleCount)
            """ + "\n"
    }

    private static func formatExtractionSummary(_ summary: ExtractionBatchSummary) -> String {
        return """
            Extraction: processed=\(summary.processedCount) extracted=\(summary.extractedCount) skipped=\(summary.skippedCount) retry=\(summary.retryScheduledCount) failed=\(summary.failedCount)
            """ + "\n"
    }

    private static func failureResult(for error: SutraError) -> CLIRunResult {
        CLIRunResult(exitCode: error.exitCode, stderr: error.description + "\n")
    }

    private static func encodeJSON<Payload: Encodable & Sendable>(
        command: String,
        payload: Payload
    ) -> CLIRunResult {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            let envelope = CLIJSONEnvelope(command: command, data: payload)
            let data = try encoder.encode(envelope)
            let json = String(decoding: data, as: UTF8.self) + "\n"
            return CLIRunResult(exitCode: .success, stdout: json)
        } catch {
            let sutraError = SutraError(
                code: .internalFailure,
                userMessage: "Failed to encode JSON output.",
                diagnosticDetail: String(describing: error)
            )
            return CLIRunResult(
                exitCode: sutraError.exitCode,
                stderr: sutraError.userMessage + "\n"
            )
        }
    }

    private static func helpText() -> String {
        return """
            \(SutraIdentity.productName) --- \(SutraIdentity.tagline)

            Usage:
              \(SutraIdentity.cliCommand) <command> [options]

            Commands:
              status [--json]                   Show Sutra runtime and index counts
              roots list [--json]               List user-selected folder locations
              roots add <path> [--json]         Register a folder location for indexing
              roots remove <id|path> [--json]   Remove a folder location and its index rows
              scan [<path|id>] [--no-extract] [--json]
                                                Discover, reconcile, and extract selected folder(s)
              search <query> [--type <t>] [--in all|filename|content|ocr] [--folder <name>] [--after YYYY-MM-DD] [--before YYYY-MM-DD] [--limit <n>] [--json]
                                                Search indexed filenames, extracted text, OCR text, and tags
              files [--root <id|path>] [--status <state>] [--limit <n>] [--json]
                                                Inspect stored file metadata
              inspect <file-id|path> [--json]   Inspect extracted content and page/OCR provenance
              queue [--failed] [--retry] [--limit <n>] [--json]
                                                Inspect or retry extraction/OCR jobs
              doctor [--json]                   Run local database and diagnostic checks
              version                           Print version information
              help                              Show this help message
            """ + "\n"
    }
}
