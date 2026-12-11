import Foundation
import SutraConfiguration
import SutraCore
import SutraSearch

#if canImport(FoundationModels)
    import FoundationModels
#endif

/// Converts natural-language search phrases into validated `SearchQuery` instances (`TECHNICAL_DESIGN.md` §6, `ADR-020`).
///
/// Uses Apple Foundation Models when explicitly enabled and `.available`, falling back deterministically
/// without delaying normal keyword search or ever generating executable SQL.
public struct SearchQueryInterpreter: Sendable {
    private let logger = SutraLogger(category: .intelligence)

    private static let isoDateFormatter: Date.ISO8601FormatStyle = Date.ISO8601FormatStyle(
        timeZone: .gmt
    )
    .year()
    .month()
    .day()

    private static let stopWords: Set<String> = [
        "a", "an", "the", "find", "show", "me", "all", "files", "file", "documents", "document",
        "docs", "from", "in", "on", "of", "for", "with", "that", "have", "has", "containing",
        "contains", "named", "about", "please", "search", "look", "my",
    ]

    public init() {}

    public func interpret(
        _ prompt: String,
        preferences: SutraPreferences,
        knownRoots: [String] = [],
        now: Date = Date()
    ) async throws -> InterpretedSearchQuery {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SutraError(
                code: .invalidInput,
                userMessage: "Enter a natural-language search description first."
            )
        }

        if preferences.isOnDeviceAIEnabled,
            RuntimeCapabilityChecker.appleFoundationModelsStatus() == .available,
            let aiInterpreted = await tryFoundationModelsInterpretation(
                prompt: trimmed,
                knownRoots: knownRoots,
                now: now
            )
        {
            return aiInterpreted
        }

        return try deterministicInterpret(
            trimmed,
            knownRoots: knownRoots,
            now: now
        )
    }

    public func deterministicInterpret(
        _ prompt: String,
        knownRoots: [String] = [],
        now: Date = Date()
    ) throws -> InterpretedSearchQuery {
        let lower = prompt.lowercased()
        var parts: [String] = []
        var explanations: [String] = []
        var consumedPhrases: [String] = []

        if let detectedType = detectTypeFilter(in: lower) {
            parts.append("type:\(detectedType.filterValue)")
            explanations.append("type \(detectedType.filterValue)")
            consumedPhrases.append(contentsOf: detectedType.consumedWords)
        }

        if let detectedRoot = detectFolderFilter(in: lower, knownRoots: knownRoots) {
            let formatted = detectedRoot.contains(" ") ? "\"\(detectedRoot)\"" : detectedRoot
            parts.append("in:\(formatted)")
            explanations.append("folder \(detectedRoot)")
            consumedPhrases.append(detectedRoot.lowercased())
        }

        if let detectedAfter = detectRelativeAfterDate(in: lower, now: now) {
            parts.append("after:\(detectedAfter.isoString)")
            explanations.append("after \(detectedAfter.isoString)")
            consumedPhrases.append(contentsOf: detectedAfter.consumedWords)
        }

        if let detectedSize = detectSizeFilter(in: lower) {
            parts.append("size:\(detectedSize.filterValue)")
            explanations.append("size \(detectedSize.filterValue)")
            consumedPhrases.append(contentsOf: detectedSize.consumedWords)
        }

        if lower.contains("ocr") || lower.contains("scanned") {
            parts.append("scope:ocr")
            explanations.append("OCR text")
            consumedPhrases.append(contentsOf: ["ocr", "scanned", "scan"])
        }

        let consumedSet = Set(consumedPhrases)
        let cleanedTerms = extractRemainingTerms(from: prompt, excluding: consumedSet)
        parts.append(contentsOf: cleanedTerms)

        if parts.isEmpty {
            parts = [prompt]
        }

        let translated = parts.joined(separator: " ")
        let parsed = try SearchQueryParser.parse(translated)
        let explanation =
            explanations.isEmpty
            ? "Keyword search"
            : "Interpreted filters: " + explanations.joined(separator: ", ")

        return InterpretedSearchQuery(
            originalPrompt: prompt,
            translatedQueryString: translated,
            parsedQuery: parsed,
            explanation: explanation,
            usedAppleFoundationModels: false
        )
    }

    // MARK: - Deterministic Extractors

    private func detectTypeFilter(
        in lower: String
    ) -> (filterValue: String, consumedWords: [String])? {
        let mappings: [(keywords: [String], filter: String)] = [
            (["pdf", "pdfs"], "pdf"),
            (["image", "images", "photo", "photos", "picture", "pictures"], "image"),
            (["screenshot", "screenshots"], "png"),
            (["markdown", "md"], "md"),
            (["csv"], "csv"),
            (["json"], "json"),
            (["docx", "word"], "docx"),
            (["xlsx", "spreadsheet", "spreadsheets", "excel"], "xlsx"),
            (["pptx", "slides", "presentation", "presentations", "deck"], "pptx"),
        ]
        let words = Set(lower.components(separatedBy: CharacterSet.alphanumerics.inverted))
        for entry in mappings {
            if let hit = entry.keywords.first(where: { words.contains($0) }) {
                return (entry.filter, [hit])
            }
        }
        return nil
    }

    private func detectFolderFilter(in lower: String, knownRoots: [String]) -> String? {
        for root in knownRoots where !root.isEmpty {
            if lower.contains(root.lowercased()) {
                return root
            }
        }
        for common in ["downloads", "documents", "desktop"] {
            if lower.contains("in \(common)") || lower.contains("from \(common)") {
                return common.capitalized
            }
        }
        return nil
    }

    private func detectRelativeAfterDate(
        in lower: String,
        now: Date
    ) -> (isoString: String, consumedWords: [String])? {
        let calendar = Calendar(identifier: .gregorian)
        if lower.contains("today") {
            let start = calendar.startOfDay(for: now)
            return (start.formatted(Self.isoDateFormatter), ["today"])
        }
        if lower.contains("last week") || lower.contains("past week") || lower.contains("7 days") {
            if let date = calendar.date(byAdding: .day, value: -7, to: now) {
                return (
                    date.formatted(Self.isoDateFormatter),
                    ["last", "past", "week", "7", "days"]
                )
            }
        }
        if lower.contains("last month") || lower.contains("past month") || lower.contains("30 days")
        {
            if let date = calendar.date(byAdding: .day, value: -30, to: now) {
                return (
                    date.formatted(Self.isoDateFormatter),
                    ["last", "past", "month", "30", "days"]
                )
            }
        }
        if lower.contains("this year") {
            let comps = calendar.dateComponents([.year], from: now)
            if let year = comps.year {
                return ("\(year)-01-01", ["this", "year"])
            }
        }
        return nil
    }

    private func detectSizeFilter(
        in lower: String
    ) -> (filterValue: String, consumedWords: [String])? {
        let pattern =
            #"(larger than|bigger than|greater than|over|above|smaller than|less than|under|below)\s+(\d+)\s*(kb|mb|gb|b)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return nil
        }
        let range = NSRange(lower.startIndex..<lower.endIndex, in: lower)
        guard let match = regex.firstMatch(in: lower, options: [], range: range),
            let opRange = Range(match.range(at: 1), in: lower),
            let numRange = Range(match.range(at: 2), in: lower),
            let unitRange = Range(match.range(at: 3), in: lower)
        else {
            return nil
        }

        let opPhrase = String(lower[opRange])
        let number = String(lower[numRange])
        let unit = String(lower[unitRange]).uppercased()
        let symbol =
            (opPhrase.contains("smaller") || opPhrase.contains("less") || opPhrase.contains("under")
                || opPhrase.contains("below")) ? "<" : ">"

        let consumed =
            opPhrase.components(separatedBy: .whitespaces) + [number, String(lower[unitRange])]
        return ("\(symbol)\(number)\(unit)", consumed)
    }

    private func extractRemainingTerms(from prompt: String, excluding: Set<String>) -> [String] {
        let rawTokens = prompt.components(separatedBy: .whitespacesAndNewlines)
        var kept: [String] = []
        for token in rawTokens {
            let stripped = token.trimmingCharacters(in: CharacterSet.punctuationCharacters)
            let lower = stripped.lowercased()
            guard !stripped.isEmpty,
                !Self.stopWords.contains(lower),
                !excluding.contains(lower)
            else {
                continue
            }
            kept.append(stripped)
        }
        return kept
    }

    // MARK: - Optional Apple Foundation Models

    private func tryFoundationModelsInterpretation(
        prompt: String,
        knownRoots: [String],
        now: Date
    ) async -> InterpretedSearchQuery? {
        #if canImport(FoundationModels)
            guard #available(macOS 26.0, *) else { return nil }
            do {
                let todayISO = now.formatted(Self.isoDateFormatter)
                let rootsText =
                    knownRoots.isEmpty ? "none" : knownRoots.joined(separator: ", ")
                let session = LanguageModelSession(
                    instructions: """
                        Translate a local file search request into structured filter fields. \
                        Today is \(todayISO). Known folder names: \(rootsText). \
                        Only populate filters that are explicitly implied; leave others nil. \
                        Never invent paths or SQL.
                        """
                )
                let response = try await session.respond(
                    to: prompt,
                    generating: FoundationModelsSearchIntent.self
                )
                let intent = response.content

                var candidates: [String] = []
                if let fileType = intent.fileType?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !fileType.isEmpty
                {
                    candidates.append("type:\(fileType.lowercased())")
                }
                if let folder = intent.folderName?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !folder.isEmpty
                {
                    let escaped = folder.contains(" ") ? "\"\(folder)\"" : folder
                    candidates.append("in:\(escaped)")
                }
                if let after = intent.afterDateISO?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !after.isEmpty,
                    (try? SearchQueryParser.parse("after:\(after)")) != nil
                {
                    candidates.append("after:\(after)")
                }
                if let before = intent.beforeDateISO?.trimmingCharacters(
                    in: .whitespacesAndNewlines),
                    !before.isEmpty,
                    (try? SearchQueryParser.parse("before:\(before)")) != nil
                {
                    candidates.append("before:\(before)")
                }
                if let size = intent.sizeExpression?.trimmingCharacters(
                    in: .whitespacesAndNewlines),
                    !size.isEmpty,
                    (try? SearchQueryParser.parse("size:\(size)")) != nil
                {
                    candidates.append("size:\(size)")
                }
                if let scope = intent.scope?.trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased(),
                    ["all", "filename", "content", "ocr"].contains(scope),
                    scope != "all"
                {
                    candidates.append("scope:\(scope)")
                }
                if let tag = intent.tag?.trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased(),
                    !tag.isEmpty
                {
                    candidates.append("tag:\(tag)")
                }

                for term in intent.terms {
                    let clean = term.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty {
                        candidates.append(clean.contains(" ") ? "\"\(clean)\"" : clean)
                    }
                }

                let translated = candidates.joined(separator: " ")
                let parsed = try SearchQueryParser.parse(translated)
                guard parsed.hasAnyCriteria else { return nil }

                return InterpretedSearchQuery(
                    originalPrompt: prompt,
                    translatedQueryString: translated,
                    parsedQuery: parsed,
                    explanation: intent.explanation,
                    usedAppleFoundationModels: true
                )
            } catch {
                logger.warning(
                    "AFM query interpretation unavailable; falling back deterministically: \(error.localizedDescription)"
                )
                return nil
            }
        #else
            return nil
        #endif
    }
}

#if canImport(FoundationModels)
    @available(macOS 26.0, *)
    @Generable
    private struct FoundationModelsSearchIntent {
        @Guide(description: "Core search keywords without filter words")
        var terms: [String]

        @Guide(description: "Optional file extension or type such as pdf, png, docx, image")
        var fileType: String?

        @Guide(description: "Optional folder name such as Downloads or Documents")
        var folderName: String?

        @Guide(description: "Optional start date in YYYY-MM-DD format")
        var afterDateISO: String?

        @Guide(description: "Optional end date in YYYY-MM-DD format")
        var beforeDateISO: String?

        @Guide(description: "Optional size filter such as >10MB or <500KB")
        var sizeExpression: String?

        @Guide(description: "Optional scope: all, filename, content, or ocr")
        var scope: String?

        @Guide(description: "Optional tag filter word")
        var tag: String?

        @Guide(description: "Short plain-language explanation of the interpreted filters")
        var explanation: String
    }
#endif
