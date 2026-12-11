import Foundation
import SutraCore

/// Parses natural search terms, quoted phrases, and structured `key:value` operators into a `SearchQuery`,
/// and produces injection-safe SQLite FTS5 `MATCH` expressions.
public enum SearchQueryParser {
    // Stateless GMT ISO-8601 `YYYY-MM-DD` parser safe under Swift 6 concurrency without per-call formatter setup.
    private static let isoDateStyle = Date.ISO8601FormatStyle(timeZone: .gmt)
        .year()
        .month()
        .day()

    private enum ParsedToken {
        case word(String)
        case phrase(String)
        case keyValue(key: String, value: String)
    }

    /// Parses a raw query string plus optional CLI overrides into a validated `SearchQuery`.
    public static func parse(
        _ rawInput: String,
        typeOverride: String? = nil,
        folderOverride: String? = nil,
        afterOverride: String? = nil,
        beforeOverride: String? = nil,
        scopeOverride: SearchSourceScope? = nil,
        sortOrder: SearchSortOrder = .relevance,
        limit: Int = 50
    ) throws -> SearchQuery {
        let clampedLimit = max(1, min(limit, 500))
        let tokens = try tokenize(rawInput)

        var terms: [String] = []
        var phraseTerms: [String] = []
        var typeFilter: String?
        var folderFilter: String?
        var afterDate: Date?
        var beforeDate: Date?
        var sizeFilter: SearchSizeFilter?
        var tagFilter: String?
        var sourceScope: SearchSourceScope = .all

        for token in tokens {
            switch token {
            case .word(let word):
                terms.append(word)
            case .phrase(let phrase):
                phraseTerms.append(phrase)
            case .keyValue(let key, let value):
                switch key.lowercased() {
                case "type", "ext":
                    guard !value.isEmpty else {
                        throw SutraError(
                            code: .invalidInput, userMessage: "Missing value for operator 'type:'.")
                    }
                    typeFilter = value.lowercased()
                case "in", "folder":
                    guard !value.isEmpty else {
                        throw SutraError(
                            code: .invalidInput, userMessage: "Missing value for operator 'in:'.")
                    }
                    folderFilter = value
                case "after":
                    afterDate = try parseISODate(value, operatorName: "after")
                case "before":
                    beforeDate = try parseISODate(value, operatorName: "before")
                case "size":
                    sizeFilter = try parseSizeFilter(value)
                case "tag":
                    guard !value.isEmpty else {
                        throw SutraError(
                            code: .invalidInput, userMessage: "Missing value for operator 'tag:'.")
                    }
                    tagFilter = value.lowercased()
                case "scope":
                    guard let parsedScope = SearchSourceScope(rawValue: value.lowercased()) else {
                        throw SutraError(
                            code: .invalidInput,
                            userMessage:
                                "Invalid scope '\(value)'. Expected all, filename, content, or ocr."
                        )
                    }
                    sourceScope = parsedScope
                default:
                    // Unknown key:value token is searched as a literal term.
                    terms.append("\(key):\(value)")
                }
            }
        }

        if let typeOverride = normalizedNonEmpty(typeOverride) {
            typeFilter = typeOverride.lowercased()
        }
        if let folderOverride = normalizedNonEmpty(folderOverride) {
            folderFilter = folderOverride
        }
        if let afterOverride = normalizedNonEmpty(afterOverride) {
            afterDate = try parseISODate(afterOverride, operatorName: "--after")
        }
        if let beforeOverride = normalizedNonEmpty(beforeOverride) {
            beforeDate = try parseISODate(beforeOverride, operatorName: "--before")
        }
        if let scopeOverride {
            sourceScope = scopeOverride
        }

        if let afterDate, let beforeDate, afterDate >= beforeDate {
            throw SutraError(
                code: .invalidInput,
                userMessage: "Invalid date range: 'after' must be earlier than 'before'."
            )
        }

        return SearchQuery(
            rawQuery: rawInput,
            terms: terms,
            phraseTerms: phraseTerms,
            typeFilter: typeFilter,
            folderFilter: folderFilter,
            afterDate: afterDate,
            beforeDate: beforeDate,
            sizeFilter: sizeFilter,
            tagFilter: tagFilter,
            sourceScope: sourceScope,
            sortOrder: sortOrder,
            limit: clampedLimit
        )
    }

    /// Builds a safely escaped SQLite FTS5 `MATCH` expression, or `nil` when only structured filters are present.
    public static func buildFTSMatchExpression(for query: SearchQuery) -> String? {
        var clauses: [String] = []
        let columnPrefix = ftsColumnPrefix(for: query.sourceScope)

        for phrase in query.phraseTerms {
            let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let escaped = escapeFTSLiteral(trimmed)
            clauses.append(applyColumnPrefix(columnPrefix, expression: "\"\(escaped)\""))
        }

        for term in query.terms {
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let escaped = escapeFTSLiteral(trimmed)
            // Quote each user token to neutralize FTS5 syntax operators (-, :, /, OR, etc.),
            // and append `*` for snappy prefix matching on single tokens.
            let expression = "\"\(escaped)\"*"
            clauses.append(applyColumnPrefix(columnPrefix, expression: expression))
        }

        guard !clauses.isEmpty else { return nil }
        return clauses.joined(separator: " AND ")
    }

    // MARK: - Tokenization

    private static func tokenize(_ input: String) throws -> [ParsedToken] {
        var tokens: [ParsedToken] = []
        var index = input.startIndex

        while index < input.endIndex {
            while index < input.endIndex && input[index].isWhitespace {
                index = input.index(after: index)
            }
            guard index < input.endIndex else { break }

            if input[index] == "\"" {
                let (phrase, nextIndex) = try readQuotedString(from: input, startingAt: index)
                if !phrase.isEmpty {
                    tokens.append(.phrase(phrase))
                }
                index = nextIndex
                continue
            }

            var rawToken = ""
            while index < input.endIndex && !input[index].isWhitespace {
                if input[index] == "\"" {
                    let (quotedPart, nextIndex) = try readQuotedString(
                        from: input, startingAt: index)
                    rawToken.append(quotedPart)
                    index = nextIndex
                } else {
                    rawToken.append(input[index])
                    index = input.index(after: index)
                }
            }

            if let colonIndex = rawToken.firstIndex(of: ":"),
                colonIndex != rawToken.startIndex
            {
                let key = String(rawToken[..<colonIndex])
                let afterColon = rawToken.index(after: colonIndex)
                let value = String(rawToken[afterColon...])
                if isKnownOperator(key) {
                    tokens.append(.keyValue(key: key, value: value))
                    continue
                }
            }

            if !rawToken.isEmpty {
                tokens.append(.word(rawToken))
            }
        }

        return tokens
    }

    private static func readQuotedString(
        from input: String,
        startingAt quoteIndex: String.Index
    ) throws -> (String, String.Index) {
        var index = input.index(after: quoteIndex)
        var buffer = ""
        var closed = false

        while index < input.endIndex {
            let ch = input[index]
            if ch == "\\" {
                let nextIndex = input.index(after: index)
                if nextIndex < input.endIndex {
                    buffer.append(input[nextIndex])
                    index = input.index(after: nextIndex)
                    continue
                }
            }
            if ch == "\"" {
                closed = true
                index = input.index(after: index)
                break
            }
            buffer.append(ch)
            index = input.index(after: index)
        }

        guard closed else {
            throw SutraError(
                code: .invalidInput,
                userMessage: "Unclosed quotation mark in search query."
            )
        }
        return (buffer, index)
    }

    private static func isKnownOperator(_ key: String) -> Bool {
        switch key.lowercased() {
        case "type", "ext", "in", "folder", "after", "before", "size", "tag", "scope":
            return true
        default:
            return false
        }
    }

    // MARK: - Operator Parsing

    private static func parseISODate(_ value: String, operatorName: String) throws -> Date {
        guard value.count == 10, let date = try? isoDateStyle.parse(value) else {
            throw SutraError(
                code: .invalidInput,
                userMessage: "Invalid date '\(value)' for '\(operatorName)'. Expected YYYY-MM-DD."
            )
        }
        return date
    }

    private static func parseSizeFilter(_ raw: String) throws -> SearchSizeFilter {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SutraError(
                code: .invalidInput, userMessage: "Missing value for operator 'size:'.")
        }

        let comparison: SearchSizeOperator
        let remainder: Substring
        if trimmed.hasPrefix(">=") {
            comparison = .greaterThanOrEqual
            remainder = trimmed.dropFirst(2)
        } else if trimmed.hasPrefix("<=") {
            comparison = .lessThanOrEqual
            remainder = trimmed.dropFirst(2)
        } else if trimmed.hasPrefix(">") {
            comparison = .greaterThan
            remainder = trimmed.dropFirst(1)
        } else if trimmed.hasPrefix("<") {
            comparison = .lessThan
            remainder = trimmed.dropFirst(1)
        } else if trimmed.hasPrefix("=") {
            comparison = .equal
            remainder = trimmed.dropFirst(1)
        } else {
            comparison = .equal
            remainder = trimmed[...]
        }

        let numberAndUnit = String(remainder).trimmingCharacters(in: .whitespaces)
        var numericString = ""
        var unitString = ""
        for ch in numberAndUnit {
            if ch.isNumber || ch == "." {
                if !unitString.isEmpty {
                    throw SutraError(
                        code: .invalidInput, userMessage: "Invalid size expression '\(raw)'.")
                }
                numericString.append(ch)
            } else {
                unitString.append(ch)
            }
        }

        guard let number = Double(numericString), number >= 0 else {
            throw SutraError(
                code: .invalidInput,
                userMessage:
                    "Invalid size number in '\(raw)'. Examples: >10MB, <=500KB, 1GB."
            )
        }

        let multiplier: Double
        switch unitString.trimmingCharacters(in: .whitespaces).uppercased() {
        case "", "B":
            multiplier = 1
        case "K", "KB":
            multiplier = 1_000
        case "KIB":
            multiplier = 1_024
        case "M", "MB":
            multiplier = 1_000_000
        case "MIB":
            multiplier = 1_048_576
        case "G", "GB":
            multiplier = 1_000_000_000
        case "GIB":
            multiplier = 1_073_741_824
        case "T", "TB":
            multiplier = 1_000_000_000_000
        case "TIB":
            multiplier = 1_099_511_627_776
        default:
            throw SutraError(
                code: .invalidInput,
                userMessage:
                    "Unknown size unit '\(unitString)' in '\(raw)'. Expected B, KB, MB, GB, or TB."
            )
        }

        let bytes = Int64((number * multiplier).rounded())
        return SearchSizeFilter(comparison: comparison, bytes: bytes)
    }

    // MARK: - FTS5 Escaping

    private static func ftsColumnPrefix(for scope: SearchSourceScope) -> String? {
        switch scope {
        case .all:
            nil
        case .filename:
            "{filename file_extension}"
        case .content:
            "{extracted_text ocr_text}"
        case .ocr:
            "ocr_text"
        }
    }

    private static func applyColumnPrefix(_ prefix: String?, expression: String) -> String {
        guard let prefix else { return expression }
        return "\(prefix) : \(expression)"
    }

    private static func escapeFTSLiteral(_ token: String) -> String {
        token.replacingOccurrences(of: "\"", with: "\"\"")
    }

    private static func normalizedNonEmpty(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
