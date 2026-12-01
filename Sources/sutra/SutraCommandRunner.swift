import Foundation
import SutraCore
import SutraFileSystem
import SutraIPC
import SutraPersistence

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
    public let queuedJobCount: Int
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
        queuedJobCount: Int,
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
        self.queuedJobCount = queuedJobCount
        self.logsDirectoryPath = logsDirectoryPath
        self.status = status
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
            do {
                let db = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
                let counts = try await db.read { conn in
                    let roots = try ScanRootRepository.count(on: conn)
                    let files = try IndexedFileRepository.count(status: .active, on: conn)
                    return (roots, files)
                }
                rootCount = counts.0
                fileCount = counts.1
            } catch let error as SutraError {
                return failureResult(for: error)
            } catch {
                return failureResult(
                    for: SutraError(
                        code: .databaseFailure,
                        userMessage: "Failed to read runtime status.",
                        diagnosticDetail: String(describing: error)
                    )
                )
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
        var queuedJobCount = 0

        if dbExists {
            do {
                let db = try SutraDatabase(
                    databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
                schemaVersion = try await db.currentSchemaVersion()
                integrityOK = try await db.verifyIntegrity()
                let counts = try await db.read { conn in
                    let roots = try ScanRootRepository.count(on: conn)
                    let files = try IndexedFileRepository.count(status: .active, on: conn)
                    let jobs = try ProcessingJobRepository.count(status: .queued, on: conn)
                    return (roots, files, jobs)
                }
                rootCount = counts.0
                activeFileCount = counts.1
                queuedJobCount = counts.2
            } catch let error as SutraError {
                return failureResult(for: error)
            } catch {
                return failureResult(
                    for: SutraError(
                        code: .databaseFailure,
                        userMessage: "Failed to run database diagnostics.",
                        diagnosticDetail: String(describing: error)
                    )
                )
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
            queuedJobCount: queuedJobCount,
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

        let output = """
            Sutra Doctor (\(report.buildInfo.milestone))
            - Version: \(report.buildInfo.version) (\(report.buildInfo.architecture))
            - IPC Schema: v\(report.ipcContractVersion)
            - Helper State: \(report.helperState.rawValue) (M5 integration pending)
            - Database Path: \(report.databasePath) (exists: \(report.databaseExists ? "yes" : "no"))
            - Schema Version: v\(report.schemaVersion) (integrity: \(integrityLabel))
            - Scan Roots: \(report.scanRootCount)
            - Active Files: \(report.activeFileCount)
            - Queued Jobs: \(report.queuedJobCount)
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
        let positional = arguments.filter { $0 != "--json" }

        guard positional.count <= 1 else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Usage: sutra scan [<folder-path-or-root-id>] [--json]\n"
            )
        }

        do {
            let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
            let scanner = FolderScanService(database: db, storagePaths: storagePaths)

            guard let target = positional.first else {
                let sessions = try await scanner.scanAllActiveRoots(triggerKind: .manual)
                guard !sessions.isEmpty else {
                    return failureResult(
                        for: SutraError(
                            code: .indexUnavailable,
                            userMessage:
                                "No folders are selected for indexing. Add one with 'sutra roots add <folder>' or pass a folder to 'sutra scan <folder>'."
                        )
                    )
                }
                if wantsJSON {
                    return encodeJSON(command: "scan", payload: sessions)
                }
                let lines = sessions.map { formatSessionSummary($0, rootPath: nil) }
                return CLIRunResult(exitCode: .success, stdout: lines.joined())
            }
            let root: ScanRoot
            if let existing = try await resolveRoot(identifier: target, in: db) {
                root = existing
            } else {
                let expanded = NSString(string: target).expandingTildeInPath
                let url = URL(fileURLWithPath: expanded, isDirectory: true)
                root = try await scanner.addRoot(at: url)
            }
            let session = try await scanner.scanRoot(id: root.id, triggerKind: .manual)
            if wantsJSON {
                return encodeJSON(command: "scan", payload: session)
            }
            return CLIRunResult(
                exitCode: .success,
                stdout: formatSessionSummary(session, rootPath: root.path)
            )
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

    // MARK: - Helpers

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
              scan [<path|id>] [--json]         Discover and reconcile files in selected folder(s)
              files [--root <id|path>] [--status <state>] [--limit <n>] [--json]
                                                Inspect stored file metadata
              doctor [--json]                   Run local database and diagnostic checks
              version                           Print version information
              help                              Show this help message
            """ + "\n"
    }
}
