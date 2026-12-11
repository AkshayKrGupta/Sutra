import Foundation
import SutraCore
import SutraFileOperations
import SutraPersistence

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

enum TrashRestoreHistoryCommands {
    static func handleTrash(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        var wantsJSON = false
        var apply = false
        var identifiers: [String] = []

        for arg in arguments {
            switch arg {
            case "--json": wantsJSON = true
            case "--apply": apply = true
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

        return await CLIFormatting.runWithDatabaseErrors(
            command: "trash",
            asJSON: wantsJSON,
            fallbackMessage: "Move to Trash operation failed."
        ) {
            let readOnlyDB = try context.openExistingReadOnlyDatabase()
            var resolvedFiles: [IndexedFile] = []
            for identifier in identifiers {
                guard
                    let file = try await context.resolveIndexedFile(
                        identifier: identifier, in: readOnlyDB)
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
                    return CLIFormatting.encodeJSON(command: "trash", payload: report)
                }
                let lines =
                    [
                        "Dry-run review (pass '--apply' to move \(resolvedFiles.count) file(s) to macOS Trash):"
                    ]
                    + resolvedFiles.map { "  - \($0.path)" }
                return CLIRunResult(
                    exitCode: .success,
                    stdout: lines.joined(separator: "\n") + "\n"
                )
            }

            let targetIDs = resolvedFiles.map(\.id)
            let response = try await context.sendWithOptionalHelper(
                .moveToTrash(fileIDs: targetIDs)
            ) {
                let rwDB = try context.openReadWriteDatabase()
                let entries = try await SafeFileOperationService().moveToTrash(
                    fileIDs: targetIDs,
                    in: rwDB
                )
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
                return CLIFormatting.encodeJSON(command: "trash", payload: report)
            }
            let lines =
                ["Moved \(entries.count) file(s) to macOS Trash:"]
                + entries.map { "  • \($0.filename) (operation id: \($0.id.uuidString))" }
            return CLIRunResult(exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        }
    }

    static func handleRestore(
        arguments: [String],
        context: CLICommandContext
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

        return await CLIFormatting.runWithDatabaseErrors(
            command: "restore",
            asJSON: wantsJSON,
            fallbackMessage: "Restore operation failed."
        ) {
            guard context.databaseExists else {
                throw SutraError(
                    code: .indexUnavailable,
                    userMessage: "Sutra database has not been initialized yet."
                )
            }

            let response = try await context.sendWithOptionalHelper(
                .restoreOperation(operationID: opID, allowCollisionRename: allowCollisionRename)
            ) {
                let rwDB = try context.openReadWriteDatabase()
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
                return CLIFormatting.encodeJSON(command: "restore", payload: entry)
            }
            let restoredPath = entry.destinationPath ?? entry.sourcePath
            return CLIRunResult(
                exitCode: .success,
                stdout: "Restored '\(entry.filename)' -> \(restoredPath)\n"
            )
        }
    }

    static func handleHistory(
        arguments: [String],
        context: CLICommandContext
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
                guard let parsed = CLIFormatting.parsePositiveInt(at: index + 1, in: arguments)
                else {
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
        return await CLIFormatting.runWithDatabaseErrors(
            command: "history",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to read file operation journal."
        ) {
            let db = try context.openExistingReadOnlyDatabase()
            let entries = try await db.read { conn in
                try FileOperationJournalRepository.listRecent(limit: targetLimit, on: conn)
            }
            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "history", payload: entries)
            }
            guard !entries.isEmpty else {
                return CLIRunResult(
                    exitCode: .success,
                    stdout: "No file operations recorded yet.\n"
                )
            }
            let lines = entries.map { entry in
                "\(entry.id.uuidString)\t\(entry.operationKind.rawValue)\t\(entry.status.rawValue)\t\(entry.filename)\t\(entry.sourcePath)"
            }
            return CLIRunResult(exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        }
    }
}
