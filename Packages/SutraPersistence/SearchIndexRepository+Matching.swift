import Foundation
import SutraCore

extension SearchIndexRepository {
    struct RawSearchRow {
        let summary: IndexedFileSummary
        let rawScore: Double
        let fnameSnippet: String?
        let bodySnippet: String?
        let ocrSnippet: String?
        let tagsSnippet: String?
    }

    struct MatchContext {
        let source: SearchMatchSource
        let snippet: String?
        let pageNumber: Int?
        let pageLabel: String?
    }

    static func needsPageMatchLookup(row: RawSearchRow, query: SearchQuery) -> Bool {
        guard query.hasTextQuery else { return false }
        let hasOCR = row.ocrSnippet?.contains("[") == true
        let hasBody = row.bodySnippet?.contains("[") == true
        return query.sourceScope == .ocr || hasOCR || hasBody
    }

    static func resolveMatchContext(
        file: IndexedFile,
        query: SearchQuery,
        filenameSnippet: String?,
        extractedSnippet: String?,
        ocrSnippet: String?,
        tagsSnippet: String?,
        pagesByFileID: [UUID: [FilePageRecord]]
    ) -> MatchContext {
        guard query.hasTextQuery else {
            let fallbackSource: SearchMatchSource =
                if query.tagFilter != nil {
                    .tag
                } else if query.sourceScope == .ocr {
                    .ocrText
                } else {
                    .metadata
                }
            return MatchContext(
                source: fallbackSource, snippet: nil, pageNumber: nil, pageLabel: nil)
        }

        let lowerTerms = (query.terms + query.phraseTerms).map { $0.lowercased() }
        let filenameMatches =
            (filenameSnippet?.contains("[") == true)
            || lowerTerms.contains(where: { file.filename.lowercased().contains($0) })

        let hasOCRSnippet = ocrSnippet?.contains("[") == true
        let hasBodySnippet = extractedSnippet?.contains("[") == true
        let hasTagsSnippet = tagsSnippet?.contains("[") == true
        let cachedPages = pagesByFileID[file.id] ?? []

        if query.sourceScope == .ocr || (hasOCRSnippet && !hasBodySnippet && !filenameMatches) {
            let pageInfo = findMatchingPage(in: cachedPages, terms: lowerTerms, ocrOnly: true)
            return MatchContext(
                source: .ocrText,
                snippet: cleanSnippet(ocrSnippet) ?? pageInfo?.preview,
                pageNumber: pageInfo?.pageNumber,
                pageLabel: pageInfo?.label
            )
        }

        if query.sourceScope == .filename || (filenameMatches && !hasBodySnippet && !hasOCRSnippet)
        {
            return MatchContext(
                source: .filename,
                snippet: cleanSnippet(filenameSnippet) ?? file.filename,
                pageNumber: nil,
                pageLabel: nil
            )
        }

        if hasBodySnippet {
            let pageInfo = findMatchingPage(in: cachedPages, terms: lowerTerms, ocrOnly: false)
            return MatchContext(
                source: .extractedText,
                snippet: cleanSnippet(extractedSnippet) ?? pageInfo?.preview,
                pageNumber: pageInfo?.pageNumber,
                pageLabel: pageInfo?.label
            )
        }

        if hasOCRSnippet {
            let pageInfo = findMatchingPage(in: cachedPages, terms: lowerTerms, ocrOnly: true)
            return MatchContext(
                source: .ocrText,
                snippet: cleanSnippet(ocrSnippet) ?? pageInfo?.preview,
                pageNumber: pageInfo?.pageNumber,
                pageLabel: pageInfo?.label
            )
        }

        if hasTagsSnippet {
            return MatchContext(
                source: .tag,
                snippet: cleanSnippet(tagsSnippet),
                pageNumber: nil,
                pageLabel: nil
            )
        }

        if filenameMatches {
            return MatchContext(
                source: .filename,
                snippet: cleanSnippet(filenameSnippet) ?? file.filename,
                pageNumber: nil,
                pageLabel: nil
            )
        }

        return MatchContext(
            source: query.tagFilter != nil ? .tag : .metadata,
            snippet: nil,
            pageNumber: nil,
            pageLabel: nil
        )
    }

    static func computeAdjustedScore(
        baseScore: Double,
        file: IndexedFile,
        query: SearchQuery,
        matchSource: SearchMatchSource
    ) -> Double {
        var score = baseScore
        if matchSource == .filename {
            score += 2.0
        }
        let lowerFilename = file.filename.lowercased()
        let stem = URL(fileURLWithPath: file.filename).deletingPathExtension().lastPathComponent
            .lowercased()
        for term in query.terms {
            let lowerTerm = term.lowercased()
            if lowerFilename == lowerTerm || stem == lowerTerm {
                score += 10.0
            } else if lowerFilename.hasPrefix(lowerTerm) {
                score += 3.0
            }
        }
        return (score * 10_000).rounded() / 10_000
    }

    private static func cleanSnippet(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let collapsed =
            raw
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? nil : collapsed
    }

    private static func findMatchingPage(
        in pages: [FilePageRecord],
        terms: [String],
        ocrOnly: Bool
    ) -> (pageNumber: Int, label: String?, preview: String)? {
        let filtered = pages.filter { page in
            let isOCR = page.sourceKind == .ocrImage || page.sourceKind == .ocrPDFPage
            return ocrOnly ? isOCR : !isOCR
        }
        for page in filtered {
            let lowerText = page.text.lowercased()
            if terms.contains(where: { lowerText.contains($0) }) {
                let preview = String(page.text.prefix(160))
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return (page.pageNumber, page.label, preview)
            }
        }
        return nil
    }
}
