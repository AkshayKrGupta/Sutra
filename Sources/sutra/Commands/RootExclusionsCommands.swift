import Foundation
import SutraCore
import SutraFileSystem
import SutraIPC

enum RootExclusionsCommands {
    static func handleRootsExclude(
        arguments: [String],
        wantsJSON: Bool,
        context: CLICommandContext
    ) async -> CLIRunResult {
        var identifier: String?
        var addPatterns: [String] = []
        var removePatterns: [String] = []
        var clearAll = false

        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--json", "--list":
                index += 1
            case "--clear":
                clearAll = true
                index += 1
            case "--add":
                guard index + 1 < arguments.count else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Missing pattern after '--add'.\n"
                    )
                }
                addPatterns.append(arguments[index + 1])
                index += 2
            case "--remove":
                guard index + 1 < arguments.count else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Missing pattern after '--remove'.\n"
                    )
                }
                removePatterns.append(arguments[index + 1])
                index += 2
            default:
                if arg.hasPrefix("-") || identifier != nil {
                    return usageErrorResult()
                }
                identifier = arg
                index += 1
            }
        }

        guard let targetIdentifier = identifier else {
            return usageErrorResult()
        }

        return await CLIFormatting.runWithDatabaseErrors(
            command: "roots.exclude",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to inspect or update root exclusions."
        ) {
            let db = try context.openExistingReadOnlyDatabase()
            guard let root = try await context.resolveRoot(identifier: targetIdentifier, in: db)
            else {
                throw SutraError(
                    code: .invalidInput,
                    userMessage: "No registered root matched '\(targetIdentifier)'."
                )
            }

            let isMutating = clearAll || !addPatterns.isEmpty || !removePatterns.isEmpty
            let finalRoot =
                if isMutating {
                    try await applyPatternMutation(
                        root: root,
                        clearAll: clearAll,
                        addPatterns: addPatterns,
                        removePatterns: removePatterns,
                        context: context
                    )
                } else {
                    root
                }

            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "roots.exclude", payload: finalRoot)
            }
            if finalRoot.exclusionPatterns.isEmpty {
                return CLIRunResult(
                    exitCode: .success,
                    stdout: "Exclusions for \(finalRoot.displayName): (none)\n"
                )
            }
            let list = finalRoot.exclusionPatterns.joined(separator: ", ")
            return CLIRunResult(
                exitCode: .success,
                stdout: "Exclusions for \(finalRoot.displayName): \(list)\n"
            )
        }
    }

    private static func applyPatternMutation(
        root: ScanRoot,
        clearAll: Bool,
        addPatterns: [String],
        removePatterns: [String],
        context: CLICommandContext
    ) async throws -> ScanRoot {
        var nextPatterns = clearAll ? [] : root.exclusionPatterns
        let removalSet = Set(removePatterns.map { $0.trimmingCharacters(in: .whitespaces) })
        nextPatterns.removeAll { removalSet.contains($0) }
        nextPatterns.append(contentsOf: addPatterns)
        let normalized = ScanRootExclusionMatcher.normalizePatterns(nextPatterns)
        let resp = try await context.sendWithOptionalHelper(
            .updateRootExclusions(rootID: root.id, patterns: normalized)
        ) {
            let rwDB = try context.openReadWriteDatabase()
            let scanner = FolderScanService(database: rwDB, storagePaths: context.storagePaths)
            let updated = try await scanner.updateExclusionPatterns(
                rootID: root.id,
                patterns: normalized
            )
            return .scanRoots([updated.root])
        }
        if case .scanRoots(let roots) = resp, let updatedRoot = roots.first {
            return updatedRoot
        }
        return root
    }

    private static func usageErrorResult() -> CLIRunResult {
        CLIRunResult(
            exitCode: .invalidArguments,
            stderr:
                "Usage: sutra roots exclude <root-id-or-path> [--add <pattern>] [--remove <pattern>] [--clear] [--json]\n"
        )
    }
}
