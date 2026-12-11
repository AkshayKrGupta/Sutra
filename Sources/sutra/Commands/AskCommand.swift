import Foundation
import SutraConfiguration
import SutraCore
import SutraIntelligence

/// Implements `sutra ask "<question>" [--folder ...] [--type ...] [--tag ...] [--limit <n>] [--json]` (`M12`).
enum AskCommand {
    private struct ParsedAskArguments {
        var wantsJSON = false
        var folderFilter: String?
        var typeFilter: String?
        var tagFilter: String?
        var limit = 8
        var questionTokens: [String] = []

        var question: String {
            questionTokens.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static func handleAsk(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        let parsed: ParsedAskArguments
        switch parseArguments(arguments) {
        case .success(let value):
            parsed = value
        case .failure(let errorResult):
            return errorResult.result
        }

        guard !parsed.question.isEmpty else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Usage: sutra ask \"<question>\" [--folder <name>] [--type <t>] [--tag <tag>] [--limit <n>] [--json]\n"
            )
        }

        return await CLIFormatting.runWithDatabaseErrors(
            command: "ask",
            asJSON: parsed.wantsJSON,
            fallbackMessage: "Ask My Files failed."
        ) {
            let db = try context.openExistingReadOnlyDatabase()
            let prefs =
                (try? SutraPreferencesStore(storagePaths: context.storagePaths)
                    .load(fileManager: context.fileManager)) ?? .default
            let response = try await AskMyFilesService().ask(
                question: parsed.question,
                preferences: prefs,
                folderFilter: parsed.folderFilter,
                typeFilter: parsed.typeFilter,
                tagFilter: parsed.tagFilter,
                topK: parsed.limit,
                in: db
            )

            if parsed.wantsJSON {
                return CLIFormatting.encodeJSON(command: "ask", payload: response)
            }
            return CLIRunResult(exitCode: .success, stdout: formatAskText(response))
        }
    }

    private static func formatAskText(_ response: AskAnswerResponse) -> String {
        var lines: [String] = []
        let modeLabel =
            response.usedAppleFoundationModels
            ? "On-Device AI (Grounded)"
            : "Local Passage Retrieval"
        lines.append("Ask My Files [\(modeLabel), \(response.durationMilliseconds) ms]")
        if let scope = response.filterSummary {
            lines.append("Scope: \(scope)")
        }
        lines.append("")
        lines.append(response.answerText)

        if !response.citations.isEmpty {
            lines.append("")
            lines.append("Citations:")
            for (idx, citation) in response.citations.enumerated() {
                let page = citation.pageLabel ?? "Page \(citation.pageNumber)"
                lines.append("  [\(idx + 1)] \(citation.filename) (\(page))")
                lines.append("      \(citation.filePath)")
                lines.append("      \"\(citation.quotedSpan)\"")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private struct ParseFailure: Error {
        let result: CLIRunResult
    }

    private static func parseArguments(
        _ arguments: [String]
    ) -> Result<ParsedAskArguments, ParseFailure> {
        var parsed = ParsedAskArguments()
        var index = 0

        func requireValue(for flag: String) -> Result<String, ParseFailure> {
            guard index + 1 < arguments.count else {
                return .failure(
                    ParseFailure(
                        result: CLIRunResult(
                            exitCode: .invalidArguments,
                            stderr: "Missing value after '\(flag)'.\n"
                        )
                    )
                )
            }
            return .success(arguments[index + 1])
        }

        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--json":
                parsed.wantsJSON = true
                index += 1
            case "--folder", "--in-folder":
                switch requireValue(for: arg) {
                case .success(let val):
                    parsed.folderFilter = val
                    index += 2
                case .failure(let err):
                    return .failure(err)
                }
            case "--type":
                switch requireValue(for: "--type") {
                case .success(let val):
                    parsed.typeFilter = val
                    index += 2
                case .failure(let err):
                    return .failure(err)
                }
            case "--tag":
                switch requireValue(for: "--tag") {
                case .success(let val):
                    parsed.tagFilter = val
                    index += 2
                case .failure(let err):
                    return .failure(err)
                }
            case "--limit":
                guard let limit = CLIFormatting.parsePositiveInt(at: index + 1, in: arguments)
                else {
                    return .failure(
                        ParseFailure(
                            result: CLIRunResult(
                                exitCode: .invalidArguments,
                                stderr: "Expected positive integer after '--limit'.\n"
                            )
                        )
                    )
                }
                parsed.limit = limit
                index += 2
            default:
                if arg.hasPrefix("-") {
                    return .failure(
                        ParseFailure(
                            result: CLIRunResult(
                                exitCode: .invalidArguments,
                                stderr: "Unknown option '\(arg)' for 'ask'.\n"
                            )
                        )
                    )
                }
                parsed.questionTokens.append(arg)
                index += 1
            }
        }
        return .success(parsed)
    }
}
