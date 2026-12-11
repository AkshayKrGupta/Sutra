import Foundation
import SutraCore
import SutraSearch

enum SearchCommand {
    private struct ParsedSearchArguments {
        var wantsJSON = false
        var typeOverride: String?
        var folderOverride: String?
        var afterOverride: String?
        var beforeOverride: String?
        var scopeOverride: SearchSourceScope?
        var sortOrder: SearchSortOrder = .relevance
        var limit = 50
        var queryTokens: [String] = []

        var rawQuery: String {
            queryTokens.joined(separator: " ")
        }
    }

    static func handleSearch(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        let parsed: ParsedSearchArguments
        switch parseArguments(arguments) {
        case .success(let value):
            parsed = value
        case .failure(let errorResult):
            return errorResult.result
        }

        return await CLIFormatting.runWithDatabaseErrors(
            command: "search",
            asJSON: parsed.wantsJSON,
            fallbackMessage: "Search query failed."
        ) {
            let db = try context.openExistingReadOnlyDatabase()
            let response = try await SearchService().search(
                rawQuery: parsed.rawQuery,
                typeOverride: parsed.typeOverride,
                folderOverride: parsed.folderOverride,
                afterOverride: parsed.afterOverride,
                beforeOverride: parsed.beforeOverride,
                scopeOverride: parsed.scopeOverride,
                sortOrder: parsed.sortOrder,
                limit: parsed.limit,
                in: db
            )

            if parsed.wantsJSON {
                return CLIFormatting.encodeJSON(command: "search", payload: response)
            }
            return CLIRunResult(
                exitCode: .success,
                stdout: formatSearchResponseText(response)
            )
        }
    }

    static func formatSearchResponseText(_ response: SearchResponse) -> String {
        guard !response.results.isEmpty else {
            return "No matching files found.\n"
        }

        var lines = [
            "Search results (\(response.results.count) of \(response.totalMatchedCount), \(response.durationMilliseconds) ms):"
        ]
        for (offset, hit) in response.results.enumerated() {
            let pageSuffix = hit.matchedPageLabel.map { " | \($0)" } ?? ""
            let scoreText = String(format: "%.2f", hit.score)
            lines.append(
                "\(offset + 1). \(hit.file.filename) [\(hit.matchSource.rawValue)\(pageSuffix)] (score \(scoreText))"
            )
            lines.append("   \(hit.file.path)")
            if let snippet = hit.snippet, !snippet.isEmpty {
                lines.append("   \(snippet)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func parseSortOption(_ raw: String) -> SearchSortOrder? {
        switch raw.lowercased() {
        case "relevance": return .relevance
        case "modified", "newest", "date": return .modifiedDescending
        case "size", "largest": return .sizeDescending
        case "name", "filename": return .nameAscending
        default: return nil
        }
    }

    private struct ParseFailure: Error {
        let result: CLIRunResult
    }

    private static func parseArguments(
        _ arguments: [String]
    ) -> Result<ParsedSearchArguments, ParseFailure> {
        var parsed = ParsedSearchArguments()
        var index = 0

        func requireValue(for flag: String, hint: String? = nil) -> Result<String, ParseFailure> {
            guard index + 1 < arguments.count else {
                let suffix = hint.map { " (\($0))" } ?? ""
                return .failure(
                    ParseFailure(
                        result: CLIRunResult(
                            exitCode: .invalidArguments,
                            stderr: "Missing value after '\(flag)'\(suffix).\n"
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
            case "--type":
                switch requireValue(for: "--type") {
                case .success(let val):
                    parsed.typeOverride = val
                    index += 2
                case .failure(let err):
                    return .failure(err)
                }
            case "--folder", "--in-folder":
                switch requireValue(for: arg) {
                case .success(let val):
                    parsed.folderOverride = val
                    index += 2
                case .failure(let err):
                    return .failure(err)
                }
            case "--after":
                switch requireValue(for: "--after", hint: "expected YYYY-MM-DD") {
                case .success(let val):
                    parsed.afterOverride = val
                    index += 2
                case .failure(let err):
                    return .failure(err)
                }
            case "--before":
                switch requireValue(for: "--before", hint: "expected YYYY-MM-DD") {
                case .success(let val):
                    parsed.beforeOverride = val
                    index += 2
                case .failure(let err):
                    return .failure(err)
                }
            case "--in":
                switch requireValue(for: "--in", hint: "expected all, filename, content, or ocr") {
                case .success(let raw):
                    guard let scope = SearchSourceScope(rawValue: raw.lowercased()) else {
                        return .failure(
                            ParseFailure(
                                result: CLIRunResult(
                                    exitCode: .invalidArguments,
                                    stderr:
                                        "Invalid '--in' scope '\(raw)'. Expected all, filename, content, or ocr.\n"
                                )
                            )
                        )
                    }
                    parsed.scopeOverride = scope
                    index += 2
                case .failure(let err):
                    return .failure(err)
                }
            case "--sort":
                switch requireValue(
                    for: "--sort",
                    hint: "expected relevance, modified, size, or name"
                ) {
                case .success(let raw):
                    guard let sort = parseSortOption(raw) else {
                        return .failure(
                            ParseFailure(
                                result: CLIRunResult(
                                    exitCode: .invalidArguments,
                                    stderr:
                                        "Invalid '--sort' value '\(raw)'. Expected relevance, modified, size, or name.\n"
                                )
                            )
                        )
                    }
                    parsed.sortOrder = sort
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
                                stderr: "Expected a positive integer after '--limit'.\n"
                            )
                        )
                    )
                }
                parsed.limit = limit
                index += 2
            default:
                if arg.hasPrefix("--") {
                    return .failure(
                        ParseFailure(
                            result: CLIRunResult(
                                exitCode: .invalidArguments,
                                stderr: "Unknown option '\(arg)' for 'search'.\n"
                            )
                        )
                    )
                }
                parsed.queryTokens.append(arg)
                index += 1
            }
        }
        return .success(parsed)
    }
}
