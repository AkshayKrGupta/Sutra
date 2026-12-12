import Foundation
import SutraCore
import SutraPersistence
import SutraSearch

/// CLI subcommands for Smart Collections (`sutra collections <list|create|delete|run>`).
enum CollectionsCommands {
    static func handleCollections(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        guard let subcommand = arguments.first else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Usage: sutra collections <list|create|delete|run> ...\n"
            )
        }
        let rest = Array(arguments.dropFirst())

        switch subcommand {
        case "list":
            return await handleCollectionsList(arguments: rest, context: context)
        case "create":
            return await handleCollectionsCreate(arguments: rest, context: context)
        case "delete":
            return await handleCollectionsDelete(arguments: rest, context: context)
        case "run":
            return await handleCollectionsRun(arguments: rest, context: context)
        default:
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Unknown 'collections' subcommand '\(subcommand)'.\n"
            )
        }
    }

    private static func handleCollectionsList(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        let wantsJSON = arguments.contains("--json")
        let unsupported = arguments.filter { $0 != "--json" }
        guard unsupported.isEmpty else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Unsupported option(s) for 'collections list': \(unsupported.joined(separator: ", "))\n"
            )
        }

        return await CLIFormatting.runWithDatabaseErrors(
            command: "collections.list",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to list Smart Collections."
        ) {
            let collections = try await loadCollections(context: context)
            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "collections.list", payload: collections)
            }
            guard !collections.isEmpty else {
                return CLIRunResult(exitCode: .success, stdout: "No Smart Collections found.\n")
            }
            let lines = collections.map { item in
                "\(item.id.uuidString)\t\(item.name)\t[\(item.rawQuery)]"
            }
            return CLIRunResult(exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        }
    }

    private static func handleCollectionsCreate(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        var wantsJSON = false
        var symbolName = "folder.badge.magnifyingglass"
        var positional: [String] = []
        var index = 0

        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--json":
                wantsJSON = true
                index += 1
            case "--symbol":
                guard index + 1 < arguments.count else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Missing value after '--symbol'.\n"
                    )
                }
                symbolName = arguments[index + 1]
                index += 2
            default:
                if arg.hasPrefix("--") {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Unknown option '\(arg)' for 'collections create'.\n"
                    )
                }
                positional.append(arg)
                index += 1
            }
        }

        guard positional.count == 2 else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Usage: sutra collections create <name> <query> [--symbol <name>] [--json]\n"
            )
        }

        let name = positional[0]
        let query = positional[1]
        let resolvedSymbol = symbolName

        return await CLIFormatting.runWithDatabaseErrors(
            command: "collections.create",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to create Smart Collection."
        ) {
            let newCollection = SmartCollection(
                name: name,
                symbolName: resolvedSymbol,
                rawQuery: query
            )
            let response = try await context.sendWithOptionalHelper(
                .upsertSmartCollection(newCollection)
            ) {
                let rwDB = try context.openReadWriteDatabase()
                let updated = try await SearchService().saveSmartCollection(
                    newCollection,
                    in: rwDB
                )
                return .smartCollections(updated)
            }
            guard case .smartCollections(let collections) = response else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response while saving Smart Collection."
                )
            }
            let saved =
                collections.first(where: { $0.id == newCollection.id }) ?? newCollection
            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "collections.create", payload: saved)
            }
            return CLIRunResult(
                exitCode: .success,
                stdout:
                    "Saved Smart Collection '\(saved.name)' (\(saved.id.uuidString)): \(saved.rawQuery)\n"
            )
        }
    }

    private static func handleCollectionsDelete(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        let wantsJSON = arguments.contains("--json")
        let positional = arguments.filter { $0 != "--json" }
        guard positional.count == 1, let identifier = positional.first else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Usage: sutra collections delete <id-or-name> [--json]\n"
            )
        }

        return await CLIFormatting.runWithDatabaseErrors(
            command: "collections.delete",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to delete Smart Collection."
        ) {
            let target = try await resolveCollection(identifier: identifier, context: context)
            _ = try await context.sendWithOptionalHelper(.deleteSmartCollection(id: target.id)) {
                let rwDB = try context.openReadWriteDatabase()
                let remaining = try await SearchService().deleteSmartCollection(
                    id: target.id,
                    in: rwDB
                )
                return .smartCollections(remaining)
            }
            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "collections.delete", payload: target)
            }
            return CLIRunResult(
                exitCode: .success,
                stdout: "Deleted Smart Collection '\(target.name)' (\(target.id.uuidString)).\n"
            )
        }
    }

    private static func handleCollectionsRun(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        var wantsJSON = false
        var sortOrder: SearchSortOrder = .relevance
        var limit = 50
        var positional: [String] = []
        var index = 0

        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--json":
                wantsJSON = true
                index += 1
            case "--sort":
                guard index + 1 < arguments.count else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Missing value after '--sort'.\n"
                    )
                }
                guard let parsedSort = SearchCommand.parseSortOption(arguments[index + 1]) else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr:
                            "Invalid '--sort' value '\(arguments[index + 1])'. Expected relevance, modified, size, or name.\n"
                    )
                }
                sortOrder = parsedSort
                index += 2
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
                if arg.hasPrefix("--") {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Unknown option '\(arg)' for 'collections run'.\n"
                    )
                }
                positional.append(arg)
                index += 1
            }
        }

        guard positional.count == 1, let identifier = positional.first else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Usage: sutra collections run <id-or-name> [--sort relevance|modified|size|name] [--limit <n>] [--json]\n"
            )
        }

        let resolvedSort = sortOrder
        let resolvedLimit = limit
        return await CLIFormatting.runWithDatabaseErrors(
            command: "collections.run",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to run Smart Collection."
        ) {
            let target = try await resolveCollection(identifier: identifier, context: context)
            let db = try context.openExistingReadOnlyDatabase()
            let response = try await SearchService().runSmartCollection(
                target,
                sortOrder: resolvedSort,
                limit: resolvedLimit,
                in: db
            )
            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "collections.run", payload: response)
            }
            return CLIRunResult(
                exitCode: .success,
                stdout: SearchCommand.formatSearchResponseText(response)
            )
        }
    }

    private static func loadCollections(
        context: CLICommandContext
    ) async throws -> [SmartCollection] {
        let db = try context.openExistingReadOnlyDatabase()
        return try await SearchService().listSmartCollections(seedDefaultsIfNeeded: false, in: db)
    }

    private static func resolveCollection(
        identifier: String,
        context: CLICommandContext
    ) async throws -> SmartCollection {
        let db = try context.openExistingReadOnlyDatabase()
        let found = try await db.read { conn -> SmartCollection? in
            if let uuid = UUID(uuidString: identifier) {
                return try SmartCollectionRepository.find(byID: uuid, on: conn)
            }
            return try SmartCollectionRepository.find(byName: identifier, on: conn)
        }
        guard let found else {
            throw SutraError(
                code: .invalidInput,
                userMessage: "No Smart Collection matched '\(identifier)'."
            )
        }
        return found
    }
}
