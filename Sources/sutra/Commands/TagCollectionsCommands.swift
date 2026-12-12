import Foundation
import SutraCore
import SutraIPC
import SutraPersistence
import SutraSearch

enum TagCollectionsCommands {
    // MARK: - sutra tag

    static func handleTag(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        guard let subcommand = arguments.first else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Usage: sutra tag <list|add|remove> ...\n"
            )
        }
        let rest = Array(arguments.dropFirst())
        let wantsJSON = rest.contains("--json")
        let positional = rest.filter { $0 != "--json" }

        switch subcommand {
        case "list":
            return await handleTagList(
                positional: positional, wantsJSON: wantsJSON, context: context)
        case "add":
            return await handleTagMutation(
                add: true,
                positional: positional,
                wantsJSON: wantsJSON,
                context: context
            )
        case "remove":
            return await handleTagMutation(
                add: false,
                positional: positional,
                wantsJSON: wantsJSON,
                context: context
            )
        default:
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Unknown 'tag' subcommand '\(subcommand)'.\n"
            )
        }
    }

    private static func handleTagList(
        positional: [String],
        wantsJSON: Bool,
        context: CLICommandContext
    ) async -> CLIRunResult {
        guard positional.count <= 1 else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr: "Usage: sutra tag list [<file-id-or-path>] [--json]\n"
            )
        }

        return await CLIFormatting.runWithDatabaseErrors(
            command: "tag.list",
            asJSON: wantsJSON,
            fallbackMessage: "Failed to list tags."
        ) {
            let db = try context.openExistingReadOnlyDatabase()
            let service = SearchService()

            if let identifier = positional.first {
                guard
                    let file = try await context.resolveIndexedFile(
                        identifier: identifier, in: db)
                else {
                    throw SutraError(
                        code: .invalidInput,
                        userMessage: "No indexed file matched '\(identifier)'."
                    )
                }
                let records = try await service.listTagRecords(forFileID: file.id, in: db)
                if wantsJSON {
                    return CLIFormatting.encodeJSON(command: "tag.list", payload: records)
                }
                guard !records.isEmpty else {
                    return CLIRunResult(
                        exitCode: .success,
                        stdout: "No tags on '\(file.filename)'.\n"
                    )
                }
                let lines = records.map { "\($0.tag)\t(\($0.source))" }
                return CLIRunResult(
                    exitCode: .success,
                    stdout: lines.joined(separator: "\n") + "\n"
                )
            }

            let counts = try await service.listAllTags(limit: 100, in: db)
            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "tag.list", payload: counts)
            }
            guard !counts.isEmpty else {
                return CLIRunResult(exitCode: .success, stdout: "No tags recorded yet.\n")
            }
            let lines = counts.map { "\($0.tag)\t(\($0.fileCount) file(s))" }
            return CLIRunResult(exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        }
    }

    private static func handleTagMutation(
        add: Bool,
        positional: [String],
        wantsJSON: Bool,
        context: CLICommandContext
    ) async -> CLIRunResult {
        let opName = add ? "tag.add" : "tag.remove"
        guard positional.count >= 2 else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Usage: sutra tag \(add ? "add" : "remove") <file-id-or-path> <tag>... [--json]\n"
            )
        }
        let identifier = positional[0]
        let tags = Array(positional.dropFirst())

        return await CLIFormatting.runWithDatabaseErrors(
            command: opName,
            asJSON: wantsJSON,
            fallbackMessage: "Failed to update file tags."
        ) {
            let db = try context.openExistingReadOnlyDatabase()
            guard let file = try await context.resolveIndexedFile(identifier: identifier, in: db)
            else {
                throw SutraError(
                    code: .invalidInput,
                    userMessage: "No indexed file matched '\(identifier)'."
                )
            }

            var latestTags: [FileTagRecord] = []
            for rawTag in tags {
                let request: IPCRequest =
                    add
                    ? .addTag(fileID: file.id, tag: rawTag, source: "manual")
                    : .removeTag(fileID: file.id, tag: rawTag)
                let response = try await context.sendWithOptionalHelper(request) {
                    let rwDB = try context.openReadWriteDatabase()
                    let records =
                        add
                        ? try await SearchService().addTag(
                            rawTag, toFileID: file.id, source: "manual", in: rwDB)
                        : try await SearchService().removeTag(
                            rawTag, fromFileID: file.id, in: rwDB)
                    return .tags(records)
                }
                if case .tags(let records) = response {
                    latestTags = records
                }
            }

            if wantsJSON {
                return CLIFormatting.encodeJSON(command: opName, payload: latestTags)
            }
            let rendered = latestTags.map(\.tag).joined(separator: ", ")
            let summary = rendered.isEmpty ? "(none)" : rendered
            return CLIRunResult(
                exitCode: .success,
                stdout: "Tags for \(file.filename): \(summary)\n"
            )
        }
    }
}
