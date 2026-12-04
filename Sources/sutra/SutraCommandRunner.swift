import Foundation
import SutraConfiguration
import SutraCore
import SutraExtraction
import SutraFileOperations
import SutraFileSystem
import SutraIPC
import SutraIntelligence
import SutraPersistence
import SutraProcessing
import SutraSearch
import SutraSimilarity
import SutraVision

/// Preview or applied report returned by `sutra trash`.
public struct TrashCommandReport: Sendable, Codable, Equatable {
    public let applied: Bool
    public let targetFileCount: Int
    public let targetPaths: [String]
    public let entries: [FileOperationJournalEntry]

    public init(
        applied: Bool,
        targetFileCount: Int,
        targetPaths: [String],
        entries: [FileOperationJournalEntry]
    ) {
        self.applied = applied
        self.targetFileCount = targetFileCount
        self.targetPaths = targetPaths
        self.entries = entries
    }
}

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

/// Versioned CLI JSON error payload emitted on `stderr` when `--json` fails.
public struct CLIErrorPayload: Codable, Equatable, Sendable {
    public let code: String
    public let exitCode: Int32
    public let userMessage: String
    public let diagnosticDetail: String?

    public init(error: SutraError) {
        self.code = error.code.rawValue
        self.exitCode = error.exitCode.rawValue
        self.userMessage = error.userMessage
        self.diagnosticDetail = error.diagnosticDetail
    }
}

/// Versioned CLI JSON error envelope matching `CLIJSONEnvelope` (`schemaVersion = 1`).
public struct CLIJSONErrorEnvelope: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let command: String
    public let error: CLIErrorPayload

    public init(schemaVersion: Int = 1, command: String, error: SutraError) {
        self.schemaVersion = schemaVersion
        self.command = command
        self.error = CLIErrorPayload(error: error)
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
    public let accessibleRootCount: Int
    public let inaccessibleRootPaths: [String]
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
        accessibleRootCount: Int = 0,
        inaccessibleRootPaths: [String] = [],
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
        self.accessibleRootCount = accessibleRootCount
        self.inaccessibleRootPaths = inaccessibleRootPaths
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
        fileManager: FileManager = .default,
        helperController: BackgroundHelperController? = nil
    ) async -> CLIRunResult {
        let resolvedHelper = resolveHelperController(
            provided: helperController,
            storagePaths: storagePaths
        )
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
                fileManager: fileManager,
                helperController: resolvedHelper
            )
        case "doctor":
            return await handleDoctor(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager,
                helperController: resolvedHelper
            )
        case "roots":
            return await handleRoots(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager,
                helperController: resolvedHelper
            )
        case "scan":
            return await handleScan(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager,
                helperController: resolvedHelper
            )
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
                fileManager: fileManager,
                helperController: resolvedHelper
            )
        case "search":
            return await handleSearch(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager
            )
        case "duplicates":
            return await handleDuplicates(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager,
                helperController: resolvedHelper
            )
        case "organize":
            return await handleOrganize(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager,
                helperController: resolvedHelper
            )
        case "trash":
            return await handleTrash(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager,
                helperController: resolvedHelper
            )
        case "restore":
            return await handleRestore(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager,
                helperController: resolvedHelper
            )
        case "history":
            return await handleHistory(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager
            )
        case "pause":
            return await handlePauseResume(
                paused: true,
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager,
                helperController: resolvedHelper
            )
        case "resume":
            return await handlePauseResume(
                paused: false,
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager,
                helperController: resolvedHelper
            )
        case "config":
            return await handleConfig(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager
            )
        case "reset":
            return await handleReset(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager,
                helperController: resolvedHelper
            )
        default:
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Unknown or unimplemented command '\(command)'. Run 'sutra --help' for available commands.\n"
            )
        }
    }

    private static func resolveHelperController(
        provided: BackgroundHelperController?,
        storagePaths: SutraStoragePaths
    ) -> BackgroundHelperController? {
        if let provided {
            return provided
        }
        if storagePaths.databaseFileURL == SutraStoragePaths.standard().databaseFileURL {
            return BackgroundHelperController()
        }
        return nil
    }

    private static func sendWithOptionalHelper(
        _ request: IPCRequest,
        controller: BackgroundHelperController?,
        localFallback: () async throws -> IPCResponse
    ) async throws -> IPCResponse {
        if let controller {
            return try await controller.client.sendWithFallback(
                request, localFallback: localFallback)
        }
        let response = try await localFallback()
        if case .failure(let code, let message) = response {
            throw SutraError(code: code, userMessage: message)
        }
        return response
    }

    // MARK: - status

    private static func handleStatus(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager,
        helperController: BackgroundHelperController?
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

        let helperDetail = await helperController?.currentStatus()
        if helperDetail?.state == .running,
            let liveSnapshot = await helperController?.client.probeStatus()
        {
            let snapshot = RuntimeStatusSnapshot(
                buildInfo: .current,
                helperState: .running,
                databasePath: liveSnapshot.databasePath,
                isIndexingPaused: liveSnapshot.isIndexingPaused,
                scanRootCount: liveSnapshot.scanRootCount,
                indexedFileCount: liveSnapshot.indexedFileCount
            )
            if wantsJSON {
                return encodeJSON(command: "status", payload: snapshot)
            }
            let output = """
                \(SutraIdentity.productName) \(snapshot.buildInfo.version) [\(snapshot.buildInfo.milestone)]
                Helper: \(snapshot.helperState.rawValue)
                Database: \(snapshot.databasePath)
                Indexing paused: \(snapshot.isIndexingPaused ? "yes" : "no")
                Scan roots: \(snapshot.scanRootCount)
                Indexed files: \(snapshot.indexedFileCount)
                """
            return CLIRunResult(exitCode: .success, stdout: output + "\n")
        }

        let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
        var rootCount = 0
        var fileCount = 0
        let prefs =
            (try? SutraPreferencesStore(storagePaths: storagePaths).load(fileManager: fileManager))
            ?? .default

        if fileManager.fileExists(atPath: dbPath) {
            let outcome = await withErrorHandling(
                command: "status",
                asJSON: wantsJSON,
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
            helperState: helperDetail?.state ?? .unavailable,
            databasePath: dbPath,
            isIndexingPaused: prefs.isIndexingPaused,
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
        fileManager: FileManager,
        helperController: BackgroundHelperController?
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

        let helperDetail = await helperController?.currentStatus()
        let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
        let dbExists = fileManager.fileExists(atPath: dbPath)
        var schemaVersion = 0
        var integrityOK: Bool?
        var snapshot: IndexHealthSnapshot?
        var accessibleRootCount = 0
        var inaccessibleRootPaths: [String] = []
        let visionAvailable = VisionOCRService.isAvailable()
        let afmStatus = RuntimeCapabilityChecker.appleFoundationModelsStatus()

        if dbExists {
            let outcome = await withErrorHandling(
                command: "doctor",
                asJSON: wantsJSON,
                fallbackMessage: "Failed to run database diagnostics."
            ) {
                let db = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
                schemaVersion = try await db.currentSchemaVersion()
                integrityOK = try await db.verifyIntegrity()
                let diagnostics = try await db.read { conn in
                    let snap = try IndexDiagnosticsRepository.fetchSnapshot(on: conn)
                    let roots = try ScanRootRepository.listAll(on: conn)
                    return (snap, roots)
                }
                snapshot = diagnostics.0
                for root in diagnostics.1 {
                    let rootURL = URL(fileURLWithPath: root.path, isDirectory: true)
                    let access = ScanRootValidator.assessAccess(
                        at: rootURL,
                        fileManager: fileManager
                    )
                    if access == .accessible {
                        accessibleRootCount += 1
                    } else {
                        inaccessibleRootPaths.append("\(root.path) (\(access.rawValue))")
                    }
                }
                return nil
            }
            if let outcome {
                return outcome
            }
        }

        let statusText =
            if !dbExists {
                "ready-uninitialized"
            } else if integrityOK != true {
                "integrity-warning"
            } else if !inaccessibleRootPaths.isEmpty {
                "root-permissions-warning"
            } else {
                "healthy"
            }

        let report = DoctorReport(
            helperState: helperDetail?.state ?? .unavailable,
            databasePath: dbPath,
            databaseExists: dbExists,
            schemaVersion: schemaVersion,
            databaseIntegrityOK: integrityOK,
            scanRootCount: snapshot?.scanRootCount ?? 0,
            accessibleRootCount: accessibleRootCount,
            inaccessibleRootPaths: inaccessibleRootPaths,
            activeFileCount: snapshot?.activeFileCount ?? 0,
            extractedContentCount: snapshot?.extractedContentCount ?? 0,
            queuedJobCount: snapshot?.queuedJobCount ?? 0,
            failedJobCount: snapshot?.failedJobCount ?? 0,
            skippedJobCount: snapshot?.skippedJobCount ?? 0,
            visionOCRAvailable: visionAvailable,
            fts5Available: snapshot?.fts5Available ?? false,
            indexedSearchDocumentCount: snapshot?.indexedSearchDocumentCount ?? 0,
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
            } else if report.fts5Available {
                "available (indexed documents: \(report.indexedSearchDocumentCount))"
            } else {
                "missing"
            }
        let rootSummary =
            "\(report.scanRootCount) (accessible: \(report.accessibleRootCount), inaccessible: \(report.inaccessibleRootPaths.count))"
        let helperSuffix = helperDetail.map { " (\($0.statusSummary))" } ?? ""

        var output = """
            Sutra Doctor (\(report.buildInfo.milestone))
            - Version: \(report.buildInfo.version) (\(report.buildInfo.architecture))
            - IPC Schema: v\(report.ipcContractVersion)
            - Helper State: \(report.helperState.rawValue)\(helperSuffix)
            - Vision OCR: \(report.visionOCRAvailable ? "available" : "unavailable")
            - FTS5 Search: \(fts5Label)
            - Apple Foundation Models: \(afmStatus.displayDescription)
            - Database Path: \(report.databasePath) (exists: \(report.databaseExists ? "yes" : "no"))
            - Schema Version: v\(report.schemaVersion) (integrity: \(integrityLabel))
            - Scan Roots: \(rootSummary)
            - Active Files: \(report.activeFileCount) (extracted records: \(report.extractedContentCount))
            - Jobs: queued=\(report.queuedJobCount), failed=\(report.failedJobCount), skipped=\(report.skippedJobCount)
            - Logs Directory: \(report.logsDirectoryPath)
            - Status: \(report.status)
            """
        if !report.inaccessibleRootPaths.isEmpty {
            output +=
                "\n- Inaccessible Roots:\n  "
                + report.inaccessibleRootPaths.joined(separator: "\n  ")
        }
        return CLIRunResult(exitCode: .success, stdout: output + "\n")
    }

    // MARK: - roots

    private static func handleRoots(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager,
        helperController: BackgroundHelperController?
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
            guard fileManager.fileExists(atPath: dbPath) else {
                if wantsJSON {
                    return encodeJSON(command: "roots.list", payload: [ScanRoot]())
                }
                return CLIRunResult(exitCode: .success, stdout: "No folders registered.\n")
            }

            return await runWithDatabaseErrors(
                command: "roots.list",
                asJSON: wantsJSON,
                fallbackMessage: "Failed to list scan roots."
            ) {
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
            let pathString = url.path(percentEncoded: false)
            return await runWithDatabaseErrors(
                command: "roots.add",
                asJSON: wantsJSON,
                fallbackMessage: "Failed to add scan root."
            ) {
                let response = try await sendWithOptionalHelper(
                    .addScanRoot(path: pathString),
                    controller: helperController
                ) {
                    let db = try SutraDatabase(
                        databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
                    let scanner = FolderScanService(database: db, storagePaths: storagePaths)
                    let root = try await scanner.addRoot(at: url)
                    return .scanRoots([root])
                }
                guard case .scanRoots(let roots) = response, let root = roots.first else {
                    throw SutraError(
                        code: .internalFailure,
                        userMessage: "Unexpected helper response while adding scan root."
                    )
                }
                if wantsJSON {
                    return encodeJSON(command: "roots.add", payload: root)
                }
                return CLIRunResult(
                    exitCode: .success,
                    stdout: "Added root \(root.id.uuidString): \(root.path)\n"
                )
            }

        case "remove":
            guard positional.count == 1, let identifier = positional.first else {
                return CLIRunResult(
                    exitCode: .invalidArguments,
                    stderr: "Usage: sutra roots remove <root-id-or-path> [--json]\n"
                )
            }
            return await runWithDatabaseErrors(
                command: "roots.remove",
                asJSON: wantsJSON,
                fallbackMessage: "Failed to remove scan root."
            ) {
                let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
                guard fileManager.fileExists(atPath: dbPath) else {
                    throw SutraError(
                        code: .invalidInput,
                        userMessage: "No registered root matched '\(identifier)'."
                    )
                }
                let readOnlyDB = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
                let targetRoot = try await resolveRoot(identifier: identifier, in: readOnlyDB)
                guard let targetRoot else {
                    throw SutraError(
                        code: .invalidInput,
                        userMessage: "No registered root matched '\(identifier)'."
                    )
                }
                _ = try await sendWithOptionalHelper(
                    .removeScanRoot(rootID: targetRoot.id),
                    controller: helperController
                ) {
                    let db = try SutraDatabase(
                        databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
                    let scanner = FolderScanService(database: db, storagePaths: storagePaths)
                    try await scanner.removeRoot(id: targetRoot.id)
                    return .acknowledged(contractVersion: IPCContractVersion.current)
                }
                if wantsJSON {
                    return encodeJSON(command: "roots.remove", payload: targetRoot)
                }
                return CLIRunResult(
                    exitCode: .success,
                    stdout: "Removed root \(targetRoot.id.uuidString): \(targetRoot.path)\n"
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
        storagePaths: SutraStoragePaths,
        fileManager: FileManager,
        helperController: BackgroundHelperController?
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

        return await runWithDatabaseErrors(
            command: "scan",
            asJSON: wantsJSON,
            fallbackMessage: "Folder scan failed."
        ) {
            if skipExtraction {
                let db = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
                let scanner = FolderScanService(database: db, storagePaths: storagePaths)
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
                        throw SutraError(
                            code: .indexUnavailable,
                            userMessage:
                                "No folders are selected for indexing. Add one with 'sutra roots add <folder>' or pass a folder to 'sutra scan <folder>'."
                        )
                    }
                }

                if wantsJSON {
                    return encodeJSON(
                        command: "scan",
                        payload: ScanCommandReport(sessions: sessions, extraction: nil)
                    )
                }
                let output = sessions.map { formatSessionSummary($0, rootPath: rootPathLabel) }
                    .joined()
                return CLIRunResult(exitCode: .success, stdout: output)
            }

            var targetRoot: ScanRoot?
            let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
            if let target = positional.first {
                if fileManager.fileExists(atPath: dbPath) {
                    let readOnlyDB = try SutraDatabase(
                        databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
                    targetRoot = try await resolveRoot(identifier: target, in: readOnlyDB)
                }
                if targetRoot == nil {
                    let expanded = NSString(string: target).expandingTildeInPath
                    let url = URL(fileURLWithPath: expanded, isDirectory: true)
                    let addResp = try await sendWithOptionalHelper(
                        .addScanRoot(path: url.path(percentEncoded: false)),
                        controller: helperController
                    ) {
                        let db = try SutraDatabase(
                            databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
                        let scanner = FolderScanService(database: db, storagePaths: storagePaths)
                        let added = try await scanner.addRoot(at: url)
                        return .scanRoots([added])
                    }
                    guard case .scanRoots(let roots) = addResp, let added = roots.first else {
                        throw SutraError(
                            code: .internalFailure,
                            userMessage: "Unexpected helper response while adding folder location."
                        )
                    }
                    targetRoot = added
                }
            }

            var extractionSummary: ExtractionBatchSummary?
            let scanResp = try await sendWithOptionalHelper(
                .startScan(rootID: targetRoot?.id),
                controller: helperController
            ) {
                let db = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
                let scanner = FolderScanService(database: db, storagePaths: storagePaths)
                let worker = ExtractionJobWorker(database: db)

                let sessions: [ScanSession] =
                    if let rootID = targetRoot?.id {
                        [try await scanner.scanRoot(id: rootID, triggerKind: .manual)]
                    } else {
                        try await scanner.scanAllActiveRoots(triggerKind: .manual)
                    }
                guard !sessions.isEmpty else {
                    throw SutraError(
                        code: .indexUnavailable,
                        userMessage:
                            "No folders are selected for indexing. Add one with 'sutra roots add <folder>' or pass a folder to 'sutra scan <folder>'."
                    )
                }
                extractionSummary = try await worker.processPendingJobs()
                return .activity(sessions)
            }

            guard case .activity(let sessions) = scanResp else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response while running scan."
                )
            }
            guard !sessions.isEmpty else {
                throw SutraError(
                    code: .indexUnavailable,
                    userMessage:
                        "No folders are selected for indexing. Add one with 'sutra roots add <folder>' or pass a folder to 'sutra scan <folder>'."
                )
            }

            if wantsJSON {
                let report = ScanCommandReport(sessions: sessions, extraction: extractionSummary)
                return encodeJSON(command: "scan", payload: report)
            }

            var output = sessions.map { formatSessionSummary($0, rootPath: targetRoot?.path) }
                .joined()
            if let extractionSummary {
                output += formatExtractionSummary(extractionSummary)
            }
            return CLIRunResult(exitCode: .success, stdout: output)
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
                            "Invalid status '\(arguments[index + 1])'. Expected active, missing, inaccessible, or trashed.\n"
                    )
                }
                statusFilter = parsed
                index += 2
            case "--limit":
                guard let parsedLimit = parsePositiveInt(at: index + 1, in: arguments) else {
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

        let resolvedStatusFilter = statusFilter
        let resolvedLimit = limit
        let resolvedRootFilter = rootFilter

        return await runWithDatabaseErrors(
            command: "files",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to query stored files."
        ) {
            let db = try openExistingReadOnlyDatabase(
                storagePaths: storagePaths,
                fileManager: fileManager
            )
            let resolvedRootID: UUID?
            if let resolvedRootFilter {
                guard let root = try await resolveRoot(identifier: resolvedRootFilter, in: db)
                else {
                    throw SutraError(
                        code: .invalidInput,
                        userMessage: "No registered root matched '\(resolvedRootFilter)'."
                    )
                }
                resolvedRootID = root.id
            } else {
                resolvedRootID = nil
            }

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

        return await runWithDatabaseErrors(
            command: "inspect",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to inspect stored file."
        ) {
            let db = try openExistingReadOnlyDatabase(
                storagePaths: storagePaths,
                fileManager: fileManager
            )
            guard let file = try await resolveIndexedFile(identifier: identifier, in: db) else {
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
        }
    }

    // MARK: - queue

    private static func handleQueue(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager,
        helperController: BackgroundHelperController?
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
                guard let parsed = parsePositiveInt(at: index + 1, in: arguments) else {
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

        return await runWithDatabaseErrors(
            command: "queue",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to inspect processing queue."
        ) {
            let db = try openExistingReadOnlyDatabase(
                storagePaths: storagePaths,
                fileManager: fileManager
            )
            if resolvedRetry {
                _ = try await sendWithOptionalHelper(.retryFailedJobs, controller: helperController)
                {
                    let rwDB = try SutraDatabase(
                        databaseURL: storagePaths.databaseFileURL,
                        mode: .readWrite
                    )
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
                guard let parsed = parsePositiveInt(at: index + 1, in: arguments) else {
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
            command: "search",
            asJSON: wantsJSON,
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

    // MARK: - pause / resume / config

    private static func handlePauseResume(
        paused: Bool,
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager,
        helperController: BackgroundHelperController?
    ) async -> CLIRunResult {
        let commandName = paused ? "pause" : "resume"
        let wantsJSON = arguments.contains("--json")
        let unsupported = arguments.filter { $0 != "--json" }
        guard unsupported.isEmpty else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Unsupported option(s) for '\(commandName)': \(unsupported.joined(separator: ", "))\n"
            )
        }

        return await runWithDatabaseErrors(
            command: commandName,
            asJSON: wantsJSON,
            fallbackCode: .configurationFailure,
            fallbackMessage: "Failed to update indexing preference."
        ) {
            let store = SutraPreferencesStore(storagePaths: storagePaths)
            let request: IPCRequest = paused ? .pauseProcessing : .resumeProcessing
            _ = try await sendWithOptionalHelper(request, controller: helperController) {
                var prefs = try store.load(fileManager: fileManager)
                prefs.isIndexingPaused = paused
                try store.save(prefs, fileManager: fileManager)
                return .acknowledged(contractVersion: IPCContractVersion.current)
            }

            var updated = try store.load(fileManager: fileManager)
            if updated.isIndexingPaused != paused {
                updated.isIndexingPaused = paused
                try store.save(updated, fileManager: fileManager)
            }

            if wantsJSON {
                return encodeJSON(command: commandName, payload: updated)
            }
            return CLIRunResult(
                exitCode: .success,
                stdout: paused ? "Automatic indexing paused.\n" : "Automatic indexing resumed.\n"
            )
        }
    }

    private static func handleConfig(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager
    ) async -> CLIRunResult {
        var wantsJSON = false
        var resetShortcut = false

        for arg in arguments {
            switch arg {
            case "--json":
                wantsJSON = true
            case "--reset-shortcut":
                resetShortcut = true
            default:
                return CLIRunResult(
                    exitCode: .invalidArguments,
                    stderr: "Unsupported option '\(arg)' for 'config'.\n"
                )
            }
        }

        return await runWithDatabaseErrors(
            command: "config",
            asJSON: wantsJSON,
            fallbackCode: .configurationFailure,
            fallbackMessage: "Failed to read or update Sutra configuration."
        ) {
            let store = SutraPreferencesStore(storagePaths: storagePaths)
            var prefs = try store.load(fileManager: fileManager)
            if resetShortcut {
                prefs.searchShortcut = nil
                prefs.searchShortcutDescription = nil
                try store.save(prefs, fileManager: fileManager)
            }

            if wantsJSON {
                return encodeJSON(command: "config", payload: prefs)
            }

            let shortcutLabel =
                prefs.searchShortcut?.displayString
                ?? prefs.searchShortcutDescription
                ?? "none"
            let output = """
                Sutra Preferences (\(store.fileURL.path(percentEncoded: false)))
                - Indexing paused: \(prefs.isIndexingPaused ? "yes" : "no")
                - Search shortcut: \(shortcutLabel)
                - On-device AI enabled: \(prefs.isOnDeviceAIEnabled ? "yes" : "no")
                - Background helper enabled: \(prefs.isBackgroundHelperEnabled ? "yes" : "no")
                - App lock enabled: \(prefs.isAppLockEnabled ? "yes" : "no")
                """
            return CLIRunResult(exitCode: .success, stdout: output + "\n")
        }
    }

    // MARK: - duplicates / organize / trash / restore / history

    private static func handleDuplicates(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager,
        helperController: BackgroundHelperController?
    ) async -> CLIRunResult {
        var wantsJSON = false
        var exactOnly = false
        var similarOnly = false
        var forceRecompute = false

        for arg in arguments {
            switch arg {
            case "--json":
                wantsJSON = true
            case "--exact":
                exactOnly = true
            case "--similar-images":
                similarOnly = true
            case "--rescan":
                forceRecompute = true
            default:
                return CLIRunResult(
                    exitCode: .invalidArguments,
                    stderr: "Unknown option '\(arg)' for 'duplicates'.\n"
                )
            }
        }

        return await runWithDatabaseErrors(
            command: "duplicates",
            asJSON: wantsJSON,
            fallbackMessage: "Duplicate analysis failed."
        ) {
            let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
            guard fileManager.fileExists(atPath: dbPath) else {
                throw SutraError(
                    code: .indexUnavailable,
                    userMessage:
                        "Sutra database has not been initialized yet. Run 'sutra scan <folder>' first."
                )
            }
            let recompute = forceRecompute
            let response = try await sendWithOptionalHelper(
                .analyzeDuplicates(rootID: nil, forceRecompute: recompute),
                controller: helperController
            ) {
                let db = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
                let report = try await DuplicateDetectionService().analyze(
                    forceRecompute: recompute,
                    in: db
                )
                return .duplicateReport(report)
            }
            guard case .duplicateReport(let fullReport) = response else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response during duplicate analysis."
                )
            }

            let filteredReport = DuplicateAnalysisReport(
                exactGroups: (!similarOnly || exactOnly) ? fullReport.exactGroups : [],
                nearDuplicateGroups: (!exactOnly || similarOnly)
                    ? fullReport.nearDuplicateGroups : [],
                visuallySimilarGroups: (!exactOnly || similarOnly)
                    ? fullReport.visuallySimilarGroups : [],
                hashedCandidateCount: fullReport.hashedCandidateCount,
                imageCandidateCount: fullReport.imageCandidateCount
            )

            if wantsJSON {
                return encodeJSON(command: "duplicates", payload: filteredReport)
            }

            var lines: [String] = []
            if !similarOnly || exactOnly {
                lines.append("Exact Duplicate Groups: \(filteredReport.exactGroups.count)")
                for (idx, group) in filteredReport.exactGroups.enumerated() {
                    let savings = ByteCountFormatter.string(
                        fromByteCount: group.potentialSavingsBytes, countStyle: .file)
                    lines.append(
                        "  [\(idx + 1)] \(group.items.count) identical files (reclaimable \(savings)):"
                    )
                    for item in group.items {
                        let tag = item.isSuggestedKeep ? "KEEP" : "DUP "
                        lines.append("      \(tag) \(item.file.path)")
                    }
                }
            }
            if !exactOnly || similarOnly {
                lines.append(
                    "Near-Duplicate Image Groups: \(filteredReport.nearDuplicateGroups.count)")
                for (idx, group) in filteredReport.nearDuplicateGroups.enumerated() {
                    lines.append("  [\(idx + 1)] \(group.items.count) near-duplicate images:")
                    for item in group.items {
                        lines.append("      \(item.file.path)")
                    }
                }
                lines.append(
                    "Visually Similar Image Groups (review manually, never preselected): \(filteredReport.visuallySimilarGroups.count)"
                )
                for (idx, group) in filteredReport.visuallySimilarGroups.enumerated() {
                    lines.append("  [\(idx + 1)] \(group.items.count) visually similar images:")
                    for item in group.items {
                        lines.append("      \(item.file.path)")
                    }
                }
            }
            return CLIRunResult(exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        }
    }

    private static func handleOrganize(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager,
        helperController: BackgroundHelperController?
    ) async -> CLIRunResult {
        guard let subcommand = arguments.first,
            subcommand == "analyse" || subcommand == "analyze"
        else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Usage: sutra organize analyse [<folder-path-or-root-id>] [--json]\n"
            )
        }
        let rest = Array(arguments.dropFirst())
        let wantsJSON = rest.contains("--json")
        let positional = rest.filter { $0 != "--json" }
        guard positional.count <= 1 else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Usage: sutra organize analyse [<folder-path-or-root-id>] [--json]\n"
            )
        }

        return await runWithDatabaseErrors(
            command: "organize.analyse",
            asJSON: wantsJSON,
            fallbackMessage: "Folder organization analysis failed."
        ) {
            let readOnlyDB = try openExistingReadOnlyDatabase(
                storagePaths: storagePaths, fileManager: fileManager)

            var rootID: UUID?
            if let identifier = positional.first {
                guard let root = try await resolveRoot(identifier: identifier, in: readOnlyDB)
                else {
                    throw SutraError(
                        code: .invalidInput,
                        userMessage:
                            "No registered root matched '\(identifier)'. Register it with 'sutra roots add' first."
                    )
                }
                rootID = root.id
            }

            let targetRootID = rootID
            let prefs =
                (try? SutraPreferencesStore(storagePaths: storagePaths).load(
                    fileManager: fileManager))
                ?? .default
            let response = try await sendWithOptionalHelper(
                .analyzeOrganizer(rootID: targetRootID),
                controller: helperController
            ) {
                let rwDB = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
                let proposal = try await FolderOrganizerService().analyzeFolder(
                    rootID: targetRootID,
                    preferences: prefs,
                    in: rwDB
                )
                return .organizerProposal(proposal)
            }
            guard case .organizerProposal(let proposal) = response else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response during Organizer analysis."
                )
            }

            if wantsJSON {
                return encodeJSON(command: "organize.analyse", payload: proposal)
            }

            let totalSize = ByteCountFormatter.string(
                fromByteCount: proposal.totalBytes, countStyle: .file)
            let dupSavings = ByteCountFormatter.string(
                fromByteCount: proposal.duplicateReclaimableBytes, countStyle: .file)
            var lines = [
                "Organizer Proposal (Read-only analysis — no files moved): \(proposal.rootPath)",
                "- Total files: \(proposal.totalFiles) (\(totalSize))",
                "- Duplicates: \(proposal.duplicateFileCount) exact duplicate file(s) (\(dupSavings) reclaimable)",
                "- Classification provider: \(proposal.providerDescription)",
                "- Suggested categories:",
            ]
            for bucket in proposal.suggestedCategories {
                lines.append("  • \(bucket.category): \(bucket.fileCount) file(s)")
            }
            lines.append("- Proposed moves: \(proposal.proposedMoves.count)")
            for move in proposal.proposedMoves.prefix(20) {
                lines.append("  • \(move.filename) -> \(move.proposedCategory)/")
            }
            return CLIRunResult(exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        }
    }

    private static func handleTrash(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager,
        helperController: BackgroundHelperController?
    ) async -> CLIRunResult {
        var wantsJSON = false
        var apply = false
        var identifiers: [String] = []

        for arg in arguments {
            switch arg {
            case "--json":
                wantsJSON = true
            case "--apply":
                apply = true
            default:
                if arg.hasPrefix("--") {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Unknown option '\(arg)' for 'trash'.\n"
                    )
                }
                identifiers.append(arg)
            }
        }

        guard !identifiers.isEmpty else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Usage: sutra trash <file-path-or-id>... --apply [--json]\n"
            )
        }

        return await runWithDatabaseErrors(
            command: "trash",
            asJSON: wantsJSON,
            fallbackMessage: "Move to Trash operation failed."
        ) {
            let readOnlyDB = try openExistingReadOnlyDatabase(
                storagePaths: storagePaths, fileManager: fileManager)

            var resolvedFiles: [IndexedFile] = []
            for identifier in identifiers {
                guard
                    let file = try await resolveIndexedFile(identifier: identifier, in: readOnlyDB)
                else {
                    throw SutraError(
                        code: .invalidInput,
                        userMessage: "No indexed file matched '\(identifier)'."
                    )
                }
                resolvedFiles.append(file)
            }

            guard apply else {
                let report = TrashCommandReport(
                    applied: false,
                    targetFileCount: resolvedFiles.count,
                    targetPaths: resolvedFiles.map(\.path),
                    entries: []
                )
                if wantsJSON {
                    return encodeJSON(command: "trash", payload: report)
                }
                let lines =
                    [
                        "Dry-run review (pass '--apply' to move \(resolvedFiles.count) file(s) to macOS Trash):"
                    ]
                    + resolvedFiles.map { "  - \($0.path)" }
                return CLIRunResult(
                    exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
            }

            let targetIDs = resolvedFiles.map(\.id)
            let response = try await sendWithOptionalHelper(
                .moveToTrash(fileIDs: targetIDs),
                controller: helperController
            ) {
                let rwDB = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
                let entries = try await SafeFileOperationService().moveToTrash(
                    fileIDs: targetIDs, in: rwDB)
                return .fileOperations(entries)
            }
            guard case .fileOperations(let entries) = response else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response while moving files to Trash."
                )
            }

            let report = TrashCommandReport(
                applied: true,
                targetFileCount: entries.count,
                targetPaths: entries.map(\.sourcePath),
                entries: entries
            )
            if wantsJSON {
                return encodeJSON(command: "trash", payload: report)
            }
            let lines =
                ["Moved \(entries.count) file(s) to macOS Trash:"]
                + entries.map {
                    "  • \($0.filename) (operation id: \($0.id.uuidString))"
                }
            return CLIRunResult(exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        }
    }

    private static func handleRestore(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager,
        helperController: BackgroundHelperController?
    ) async -> CLIRunResult {
        let wantsJSON = arguments.contains("--json")
        let allowCollisionRename = arguments.contains("--rename-on-conflict")
        let positional = arguments.filter {
            $0 != "--json" && $0 != "--rename-on-conflict"
        }

        guard positional.count == 1, let rawID = positional.first,
            let opID = UUID(uuidString: rawID)
        else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Usage: sutra restore <operation-id> [--rename-on-conflict] [--json]\n"
            )
        }

        return await runWithDatabaseErrors(
            command: "restore",
            asJSON: wantsJSON,
            fallbackMessage: "Restore operation failed."
        ) {
            let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
            guard fileManager.fileExists(atPath: dbPath) else {
                throw SutraError(
                    code: .indexUnavailable,
                    userMessage: "Sutra database has not been initialized yet."
                )
            }

            let response = try await sendWithOptionalHelper(
                .restoreOperation(operationID: opID, allowCollisionRename: allowCollisionRename),
                controller: helperController
            ) {
                let rwDB = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
                let entry = try await SafeFileOperationService().restore(
                    operationID: opID,
                    allowCollisionRename: allowCollisionRename,
                    in: rwDB
                )
                return .fileOperations([entry])
            }
            guard case .fileOperations(let entries) = response, let entry = entries.first else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response while restoring file."
                )
            }

            if wantsJSON {
                return encodeJSON(command: "restore", payload: entry)
            }
            let restoredPath = entry.destinationPath ?? entry.sourcePath
            return CLIRunResult(
                exitCode: .success,
                stdout: "Restored '\(entry.filename)' -> \(restoredPath)\n"
            )
        }
    }

    private static func handleHistory(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager
    ) async -> CLIRunResult {
        var wantsJSON = false
        var limit = 25
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--json":
                wantsJSON = true
                index += 1
            case "--limit":
                guard let parsed = parsePositiveInt(at: index + 1, in: arguments) else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Expected a positive integer after '--limit'.\n"
                    )
                }
                limit = parsed
                index += 2
            default:
                return CLIRunResult(
                    exitCode: .invalidArguments,
                    stderr: "Unknown option '\(arg)' for 'history'.\n"
                )
            }
        }

        let targetLimit = limit
        return await runWithDatabaseErrors(
            command: "history",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to read file operation journal."
        ) {
            let db = try openExistingReadOnlyDatabase(
                storagePaths: storagePaths, fileManager: fileManager)
            let entries = try await db.read { conn in
                try FileOperationJournalRepository.listRecent(limit: targetLimit, on: conn)
            }
            if wantsJSON {
                return encodeJSON(command: "history", payload: entries)
            }
            guard !entries.isEmpty else {
                return CLIRunResult(
                    exitCode: .success, stdout: "No file operations recorded yet.\n")
            }
            let lines = entries.map { entry in
                "\(entry.id.uuidString)\t\(entry.operationKind.rawValue)\t\(entry.status.rawValue)\t\(entry.filename)\t\(entry.sourcePath)"
            }
            return CLIRunResult(
                exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        }
    }

    // MARK: - reset

    private static func handleReset(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager,
        helperController: BackgroundHelperController?
    ) async -> CLIRunResult {
        let wantsJSON = arguments.contains("--json")
        let apply = arguments.contains("--apply")
        let includePreferences = arguments.contains("--include-preferences")
        let unsupported = arguments.filter {
            $0 != "--json" && $0 != "--apply" && $0 != "--include-preferences"
        }
        guard unsupported.isEmpty else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Unsupported option(s) for 'reset': \(unsupported.joined(separator: ", "))\n"
            )
        }

        return await runWithDatabaseErrors(
            command: "reset",
            asJSON: wantsJSON,
            fallbackCode: .configurationFailure,
            fallbackMessage: "Failed to reset local Sutra index data."
        ) {
            if apply, let helperController {
                let status = await helperController.currentStatus()
                if status.state == .running || status.state == .enabled || status.state == .approved
                {
                    _ = try? await helperController.setEnabled(false)
                }
            }

            let report = try SutraLocalDataMaintenance.resetLocalData(
                storagePaths: storagePaths,
                includePreferences: includePreferences,
                apply: apply,
                fileManager: fileManager
            )
            if wantsJSON {
                return encodeJSON(command: "reset", payload: report)
            }
            if !apply {
                if report.targetPaths.isEmpty {
                    return CLIRunResult(
                        exitCode: .success,
                        stdout: "No local Sutra index or cache data found to remove.\n"
                    )
                }
                let lines =
                    [
                        "Dry run — pass '--apply' to remove Sutra-owned local data (user files untouched):"
                    ]
                    + report.targetPaths.map { "  - \($0)" }
                return CLIRunResult(
                    exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
            }

            let lines =
                report.removedPaths.isEmpty
                ? ["No local Sutra data existed to remove."]
                : ["Removed Sutra local data (user files untouched):"]
                    + report.removedPaths.map { "  - \($0)" }
            return CLIRunResult(exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        }
    }

    // MARK: - Helpers

    private static func withErrorHandling(
        command: String? = nil,
        asJSON: Bool = false,
        fallbackCode: SutraErrorCode = .databaseFailure,
        fallbackMessage: String,
        operation: () async throws -> CLIRunResult?
    ) async -> CLIRunResult? {
        do {
            return try await operation()
        } catch let error as SutraError {
            return failureResult(for: error, command: command, asJSON: asJSON)
        } catch {
            return failureResult(
                for: SutraError(
                    code: fallbackCode,
                    userMessage: fallbackMessage,
                    diagnosticDetail: error.localizedDescription
                ),
                command: command,
                asJSON: asJSON
            )
        }
    }

    private static func runWithDatabaseErrors(
        command: String? = nil,
        asJSON: Bool = false,
        fallbackCode: SutraErrorCode = .databaseFailure,
        fallbackMessage: String,
        operation: () async throws -> CLIRunResult
    ) async -> CLIRunResult {
        await withErrorHandling(
            command: command,
            asJSON: asJSON,
            fallbackCode: fallbackCode,
            fallbackMessage: fallbackMessage
        ) {
            try await operation()
        }
            ?? failureResult(
                for: SutraError(
                    code: fallbackCode,
                    userMessage: fallbackMessage
                ),
                command: command,
                asJSON: asJSON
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

    private static func parsePositiveInt(at valueIndex: Int, in arguments: [String]) -> Int? {
        guard valueIndex < arguments.count, let parsed = Int(arguments[valueIndex]), parsed > 0
        else {
            return nil
        }
        return parsed
    }

    private static func resolveByIDOrPath<Record: Sendable>(
        identifier: String,
        isDirectory: Bool,
        in database: SutraDatabase,
        byID: @Sendable (UUID, SQLiteConnection) throws -> Record?,
        byPath: @Sendable (String, SQLiteConnection) throws -> Record?
    ) async throws -> Record? {
        if let uuid = UUID(uuidString: identifier) {
            return try await database.read { conn in
                try byID(uuid, conn)
            }
        }
        let expanded = NSString(string: identifier).expandingTildeInPath
        let canonical = SutraStoragePaths.normalizedPath(
            for: URL(fileURLWithPath: expanded, isDirectory: isDirectory),
            resolvingSymlinks: true
        )
        return try await database.read { conn in
            if let exact = try byPath(canonical, conn) {
                return exact
            }
            return try byPath(expanded, conn)
        }
    }

    private static func resolveRoot(
        identifier: String,
        in database: SutraDatabase
    ) async throws -> ScanRoot? {
        try await resolveByIDOrPath(
            identifier: identifier,
            isDirectory: true,
            in: database,
            byID: { id, conn in try ScanRootRepository.find(byID: id, on: conn) },
            byPath: { path, conn in try ScanRootRepository.find(byPath: path, on: conn) }
        )
    }

    private static func resolveIndexedFile(
        identifier: String,
        in database: SutraDatabase
    ) async throws -> IndexedFile? {
        try await resolveByIDOrPath(
            identifier: identifier,
            isDirectory: false,
            in: database,
            byID: { id, conn in try IndexedFileRepository.find(byID: id, on: conn) },
            byPath: { path, conn in try IndexedFileRepository.find(byPath: path, on: conn) }
        )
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

    private static func failureResult(
        for error: SutraError,
        command: String? = nil,
        asJSON: Bool = false
    ) -> CLIRunResult {
        if asJSON, let command {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let envelope = CLIJSONErrorEnvelope(command: command, error: error)
            if let data = try? encoder.encode(envelope) {
                return CLIRunResult(
                    exitCode: error.exitCode,
                    stderr: String(decoding: data, as: UTF8.self) + "\n"
                )
            }
        }
        return CLIRunResult(exitCode: error.exitCode, stderr: error.description + "\n")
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
              duplicates [--exact] [--similar-images] [--rescan] [--json]
                                                Detect exact SHA-256 duplicates and visually similar images
              organize analyse [<path|id>] [--json]
                                                Analyze folder composition and propose non-autonomous organization
              trash <file|id>... --apply [--json]
                                                Preview (--apply to execute) recoverable moves to macOS Trash
              restore <operation-id> [--rename-on-conflict] [--json]
                                                Restore a journaled Trash operation cleanly
              history [--limit <n>] [--json]    List journaled Trash and Restore operations
              files [--root <id|path>] [--status <state>] [--limit <n>] [--json]
                                                Inspect stored file metadata
              inspect <file-id|path> [--json]   Inspect extracted content and page/OCR provenance
              queue [--failed] [--retry] [--limit <n>] [--json]
                                                Inspect or retry extraction/OCR jobs
              pause [--json]                    Pause automatic indexing in saved preferences
              resume [--json]                   Resume automatic indexing in saved preferences
              config [--reset-shortcut] [--json]
                                                Inspect or update local configuration preferences
              reset [--include-preferences] [--apply] [--json]
                                                Preview (--apply to remove) local Sutra index and caches
              doctor [--json]                   Run local database and diagnostic checks
              version                           Print version information
              help                              Show this help message
            """ + "\n"
    }
}
