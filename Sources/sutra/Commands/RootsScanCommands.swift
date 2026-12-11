import Foundation
import SutraCore
import SutraFileSystem
import SutraIPC
import SutraPersistence
import SutraProcessing

/// Combined scan and extraction report returned by `sutra scan --json`.
public struct ScanCommandReport: Sendable, Codable, Equatable {
    public let sessions: [ScanSession]
    public let extraction: ExtractionBatchSummary?

    public init(sessions: [ScanSession], extraction: ExtractionBatchSummary?) {
        self.sessions = sessions
        self.extraction = extraction
    }
}

enum RootsScanCommands {
    static func handleRoots(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        guard let subcommand = arguments.first else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Usage: sutra roots <list|add|remove|exclude> ...\n"
            )
        }
        let rest = Array(arguments.dropFirst())
        let wantsJSON = rest.contains("--json")
        let positional = rest.filter { $0 != "--json" }

        switch subcommand {
        case "list":
            return await handleRootsList(
                positional: positional, wantsJSON: wantsJSON, context: context)
        case "add":
            return await handleRootsAdd(
                positional: positional, wantsJSON: wantsJSON, context: context)
        case "remove":
            return await handleRootsRemove(
                positional: positional, wantsJSON: wantsJSON, context: context)
        case "exclude":
            return await RootExclusionsCommands.handleRootsExclude(
                arguments: rest, wantsJSON: wantsJSON, context: context)
        default:
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Unknown 'roots' subcommand '\(subcommand)'.\n"
            )
        }
    }

    private static func handleRootsList(
        positional: [String],
        wantsJSON: Bool,
        context: CLICommandContext
    ) async -> CLIRunResult {
        guard positional.isEmpty else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Unexpected arguments for 'roots list'.\n"
            )
        }
        guard context.databaseExists else {
            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "roots.list", payload: [ScanRoot]())
            }
            return CLIRunResult(exitCode: .success, stdout: "No folders registered.\n")
        }

        return await CLIFormatting.runWithDatabaseErrors(
            command: "roots.list",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to list scan roots."
        ) {
            let db = try context.openExistingReadOnlyDatabase()
            let roots = try await db.read { conn in
                try ScanRootRepository.listAll(on: conn)
            }
            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "roots.list", payload: roots)
            }
            if roots.isEmpty {
                return CLIRunResult(exitCode: .success, stdout: "No folders registered.\n")
            }
            let lines = roots.map { root in
                "\(root.id.uuidString)\t\(root.accessStatus.rawValue)\t\(root.path)"
            }
            return CLIRunResult(exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        }
    }

    private static func handleRootsAdd(
        positional: [String],
        wantsJSON: Bool,
        context: CLICommandContext
    ) async -> CLIRunResult {
        guard positional.count == 1, let rawPath = positional.first else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Usage: sutra roots add <folder-path> [--json]\n"
            )
        }
        let expanded = NSString(string: rawPath).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, isDirectory: true)
        let pathString = url.path(percentEncoded: false)

        return await CLIFormatting.runWithDatabaseErrors(
            command: "roots.add",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to add scan root."
        ) {
            let root = try await addRootWithHelper(
                url: url, pathString: pathString, context: context)
            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "roots.add", payload: root)
            }
            return CLIRunResult(
                exitCode: .success,
                stdout: "Added root \(root.id.uuidString): \(root.path)\n"
            )
        }
    }

    private static func handleRootsRemove(
        positional: [String],
        wantsJSON: Bool,
        context: CLICommandContext
    ) async -> CLIRunResult {
        guard positional.count == 1, let identifier = positional.first else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Usage: sutra roots remove <root-id-or-path> [--json]\n"
            )
        }
        return await CLIFormatting.runWithDatabaseErrors(
            command: "roots.remove",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to remove scan root."
        ) {
            guard context.databaseExists else {
                throw SutraError(
                    code: .invalidInput,
                    userMessage: "No registered root matched '\(identifier)'."
                )
            }
            let readOnlyDB = try context.openExistingReadOnlyDatabase()
            guard
                let targetRoot = try await context.resolveRoot(
                    identifier: identifier, in: readOnlyDB)
            else {
                throw SutraError(
                    code: .invalidInput,
                    userMessage: "No registered root matched '\(identifier)'."
                )
            }
            _ = try await context.sendWithOptionalHelper(.removeScanRoot(rootID: targetRoot.id)) {
                let db = try context.openReadWriteDatabase()
                let scanner = FolderScanService(database: db, storagePaths: context.storagePaths)
                try await scanner.removeRoot(id: targetRoot.id)
                return .acknowledged(contractVersion: IPCContractVersion.current)
            }
            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "roots.remove", payload: targetRoot)
            }
            return CLIRunResult(
                exitCode: .success,
                stdout: "Removed root \(targetRoot.id.uuidString): \(targetRoot.path)\n"
            )
        }
    }

    static func handleScan(
        arguments: [String],
        context: CLICommandContext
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

        return await CLIFormatting.runWithDatabaseErrors(
            command: "scan",
            asJSON: wantsJSON,
            fallbackMessage: "Folder scan failed."
        ) {
            if skipExtraction {
                return try await runScanWithoutExtraction(
                    target: positional.first,
                    wantsJSON: wantsJSON,
                    context: context
                )
            }

            let targetRoot = try await resolveOrAddTargetRoot(
                target: positional.first,
                context: context
            )
            var extractionSummary: ExtractionBatchSummary?
            let scanResp = try await context.sendWithOptionalHelper(
                .startScan(rootID: targetRoot?.id)
            ) {
                let db = try context.openReadWriteDatabase()
                let scanner = FolderScanService(database: db, storagePaths: context.storagePaths)
                let worker = ExtractionJobWorker(database: db)
                let sessions = try await runScanSessions(
                    scanner: scanner,
                    rootID: targetRoot?.id
                )
                extractionSummary = try await worker.processPendingJobs()
                return .activity(sessions)
            }

            guard case .activity(let sessions) = scanResp, !sessions.isEmpty else {
                throw SutraError(
                    code: .indexUnavailable,
                    userMessage:
                        "No folders are selected for indexing. Add one with 'sutra roots add <folder>' or pass a folder to 'sutra scan <folder>'."
                )
            }

            if wantsJSON {
                return CLIFormatting.encodeJSON(
                    command: "scan",
                    payload: ScanCommandReport(sessions: sessions, extraction: extractionSummary)
                )
            }

            var output = sessions.map { formatSessionSummary($0, rootPath: targetRoot?.path) }
                .joined()
            if let extractionSummary {
                output += formatExtractionSummary(extractionSummary)
            }
            return CLIRunResult(exitCode: .success, stdout: output)
        }
    }

    private static func runScanWithoutExtraction(
        target: String?,
        wantsJSON: Bool,
        context: CLICommandContext
    ) async throws -> CLIRunResult {
        let db = try context.openReadWriteDatabase()
        let scanner = FolderScanService(database: db, storagePaths: context.storagePaths)
        let sessions: [ScanSession]
        let rootPathLabel: String?

        if let target {
            let root: ScanRoot
            if let existing = try await context.resolveRoot(identifier: target, in: db) {
                root = existing
            } else {
                let expanded = NSString(string: target).expandingTildeInPath
                let url = URL(fileURLWithPath: expanded, isDirectory: true)
                root = try await scanner.addRoot(at: url)
            }
            sessions = [try await scanner.scanRoot(id: root.id, triggerKind: .manual)]
            rootPathLabel = root.path
        } else {
            sessions = try await runScanSessions(scanner: scanner, rootID: nil)
            rootPathLabel = nil
        }

        if wantsJSON {
            return CLIFormatting.encodeJSON(
                command: "scan",
                payload: ScanCommandReport(sessions: sessions, extraction: nil)
            )
        }
        let output = sessions.map { formatSessionSummary($0, rootPath: rootPathLabel) }.joined()
        return CLIRunResult(exitCode: .success, stdout: output)
    }

    private static func resolveOrAddTargetRoot(
        target: String?,
        context: CLICommandContext
    ) async throws -> ScanRoot? {
        guard let target else { return nil }
        if context.databaseExists {
            let readOnlyDB = try context.openExistingReadOnlyDatabase()
            if let existing = try await context.resolveRoot(identifier: target, in: readOnlyDB) {
                return existing
            }
        }
        let expanded = NSString(string: target).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, isDirectory: true)
        return try await addRootWithHelper(
            url: url,
            pathString: url.path(percentEncoded: false),
            context: context
        )
    }

    private static func addRootWithHelper(
        url: URL,
        pathString: String,
        context: CLICommandContext
    ) async throws -> ScanRoot {
        let response = try await context.sendWithOptionalHelper(.addScanRoot(path: pathString)) {
            let db = try context.openReadWriteDatabase()
            let scanner = FolderScanService(database: db, storagePaths: context.storagePaths)
            let root = try await scanner.addRoot(at: url)
            return .scanRoots([root])
        }
        guard case .scanRoots(let roots) = response, let root = roots.first else {
            throw SutraError(
                code: .internalFailure,
                userMessage: "Unexpected helper response while adding scan root."
            )
        }
        return root
    }

    private static func runScanSessions(
        scanner: FolderScanService,
        rootID: UUID?
    ) async throws -> [ScanSession] {
        let sessions: [ScanSession] =
            if let rootID {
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
        return sessions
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
        """
        Extraction: processed=\(summary.processedCount) extracted=\(summary.extractedCount) skipped=\(summary.skippedCount) retry=\(summary.retryScheduledCount) failed=\(summary.failedCount)
        """ + "\n"
    }
}
