import Foundation
import SutraConfiguration
import SutraCore
import SutraPersistence
import SutraSearch

#if canImport(FoundationModels)
    import FoundationModels
#endif

/// Proposed citation parsed from a model output before provenance validation against retrieved chunks.
public struct ProposedModelCitation: Sendable, Equatable {
    public let excerptIndex: Int
    public let pageNumber: Int
    public let quotedSpan: String
    public let fileID: UUID?

    public init(
        excerptIndex: Int,
        pageNumber: Int,
        quotedSpan: String,
        fileID: UUID? = nil
    ) {
        self.excerptIndex = excerptIndex
        self.pageNumber = pageNumber
        self.quotedSpan = quotedSpan
        self.fileID = fileID
    }
}

/// Hybrid retrieval + strictly grounded local Q&A service (`ADR-020`, `M12`).
///
/// Works 100% offline with deterministic passage retrieval when Apple Foundation Models is
/// disabled or unavailable, and validates every AI citation against retrieved chunk provenance.
public struct AskMyFilesService: Sendable {
    private let retrieval: HybridRetrievalService
    private let logger = SutraLogger(category: .intelligence)

    public init(retrieval: HybridRetrievalService = HybridRetrievalService()) {
        self.retrieval = retrieval
    }

    public func ask(
        question: String,
        preferences: SutraPreferences,
        rootID: UUID? = nil,
        folderFilter: String? = nil,
        typeFilter: String? = nil,
        tagFilter: String? = nil,
        topK: Int = 8,
        in database: SutraDatabase
    ) async throws -> AskAnswerResponse {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SutraError(
                code: .invalidInput,
                userMessage: "Ask a question about your indexed files first."
            )
        }

        let startedAt = ContinuousClock.now
        let passages = try await retrieval.retrieve(
            question: trimmed,
            rootID: rootID,
            folderFilter: folderFilter,
            typeFilter: typeFilter,
            tagFilter: tagFilter,
            limit: max(1, min(topK, 10)),
            in: database
        )

        let filterSummary = buildFilterSummary(
            folderFilter: folderFilter,
            typeFilter: typeFilter,
            tagFilter: tagFilter
        )

        guard !passages.isEmpty else {
            return AskAnswerResponse(
                question: trimmed,
                answerText:
                    "I couldn't find matching passages in your indexed files for that question. Try broadening your scope or scanning additional folders.",
                citations: [],
                passages: [],
                usedAppleFoundationModels: false,
                insufficientEvidence: true,
                durationMilliseconds: elapsedMilliseconds(since: startedAt),
                filterSummary: filterSummary
            )
        }

        if preferences.isOnDeviceAIEnabled,
            RuntimeCapabilityChecker.appleFoundationModelsStatus() == .available,
            let groundedAI = await tryFoundationModelsAnswer(
                question: trimmed,
                passages: passages,
                filterSummary: filterSummary,
                startedAt: startedAt
            )
        {
            return groundedAI
        }

        let deterministicCitations = Self.deterministicCitations(from: passages)
        let answer = Self.buildDeterministicSummary(question: trimmed, passages: passages)

        return AskAnswerResponse(
            question: trimmed,
            answerText: answer,
            citations: deterministicCitations,
            passages: passages,
            usedAppleFoundationModels: false,
            insufficientEvidence: false,
            durationMilliseconds: elapsedMilliseconds(since: startedAt),
            filterSummary: filterSummary
        )
    }

    /// Validates model-returned citations strictly against retrieved passages, discarding any
    /// hallucinated file ID, out-of-range excerpt index, or mismatched page number (`ADR-020`).
    public static func validateModelCitations(
        _ proposed: [ProposedModelCitation],
        against passages: [RetrievedPassageChunk]
    ) -> [GroundedCitation] {
        var verified: [GroundedCitation] = []
        var seenKeys: Set<String> = []

        for item in proposed {
            guard passages.indices.contains(item.excerptIndex) else { continue }
            let passage = passages[item.excerptIndex]

            if let proposedFileID = item.fileID, proposedFileID != passage.fileID {
                continue
            }
            guard item.pageNumber == passage.pageNumber else { continue }

            let key = "\(passage.fileID.uuidString)|\(passage.pageNumber)"
            guard !seenKeys.contains(key) else { continue }
            seenKeys.insert(key)

            let cleanedQuote = item.quotedSpan.trimmingCharacters(in: .whitespacesAndNewlines)
            let isVerbatimGrounded =
                !cleanedQuote.isEmpty
                && passage.excerpt.localizedCaseInsensitiveContains(String(cleanedQuote.prefix(40)))
            let safeQuote =
                isVerbatimGrounded
                ? String(cleanedQuote.prefix(200))
                : conciseExcerpt(from: passage.excerpt)

            verified.append(
                GroundedCitation(
                    fileID: passage.fileID,
                    filename: passage.filename,
                    filePath: passage.filePath,
                    pageNumber: passage.pageNumber,
                    pageLabel: passage.pageLabel,
                    quotedSpan: safeQuote,
                    isVerified: true
                )
            )
        }
        return verified
    }

    // MARK: - Deterministic Fallback Formatting

    private static func deterministicCitations(
        from passages: [RetrievedPassageChunk]
    ) -> [GroundedCitation] {
        var citations: [GroundedCitation] = []
        var seen: Set<String> = []
        for passage in passages {
            let key = "\(passage.fileID.uuidString)|\(passage.pageNumber)"
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            citations.append(
                GroundedCitation(
                    fileID: passage.fileID,
                    filename: passage.filename,
                    filePath: passage.filePath,
                    pageNumber: passage.pageNumber,
                    pageLabel: passage.pageLabel,
                    quotedSpan: conciseExcerpt(from: passage.excerpt),
                    isVerified: true
                )
            )
            if citations.count >= 5 { break }
        }
        return citations
    }

    private static func buildDeterministicSummary(
        question: String,
        passages: [RetrievedPassageChunk]
    ) -> String {
        let topFiles = Array(Set(passages.prefix(5).map(\.filename))).sorted()
        let lead = passages[0]
        let pageText = lead.pageLabel ?? "Page \(lead.pageNumber)"
        let snippet = conciseExcerpt(from: lead.excerpt, maxLength: 240)
        return """
            Matched \(passages.count) local excerpt(s) across \(topFiles.count) file(s) (\(topFiles.joined(separator: ", "))). \
            Top grounded excerpt from \(lead.filename) (\(pageText)): "\(snippet)"
            """
    }

    private static func conciseExcerpt(from text: String, maxLength: Int = 180) -> String {
        let collapsed =
            text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if collapsed.count <= maxLength {
            return collapsed
        }
        return String(collapsed.prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines)
            + "…"
    }

    private func buildFilterSummary(
        folderFilter: String?,
        typeFilter: String?,
        tagFilter: String?
    ) -> String? {
        var parts: [String] = []
        if let folderFilter, !folderFilter.isEmpty { parts.append("in:\(folderFilter)") }
        if let typeFilter, !typeFilter.isEmpty { parts.append("type:\(typeFilter)") }
        if let tagFilter, !tagFilter.isEmpty { parts.append("tag:\(tagFilter)") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private func elapsedMilliseconds(since startedAt: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - startedAt
        let ms =
            Double(elapsed.components.seconds) * 1_000.0
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
        return (ms * 100).rounded() / 100
    }

    // MARK: - Optional On-Device Foundation Models Synthesis

    private func tryFoundationModelsAnswer(
        question: String,
        passages: [RetrievedPassageChunk],
        filterSummary: String?,
        startedAt: ContinuousClock.Instant
    ) async -> AskAnswerResponse? {
        #if canImport(FoundationModels)
            guard #available(macOS 26.0, *) else { return nil }
            do {
                let boundedPassages = Array(passages.prefix(5))
                let contextBlocks = boundedPassages.enumerated().map { idx, passage in
                    let page = passage.pageLabel ?? "Page \(passage.pageNumber)"
                    let excerpt = String(passage.excerpt.prefix(700))
                    return
                        "[\(idx)] File: \(passage.filename) | \(page) (pageNumber=\(passage.pageNumber))\n\(excerpt)"
                }.joined(separator: "\n\n")

                let session = LanguageModelSession(
                    instructions: """
                        You answer questions strictly using ONLY the numbered local file excerpts provided. \
                        Never use outside knowledge, invent filenames, or guess numbers not present in the excerpts. \
                        If the excerpts do not contain enough evidence, set hasSufficientEvidence = false and say so clearly. \
                        Every citation must use the exact excerptIndex and pageNumber from the header and quote an actual span.
                        """
                )
                let prompt = """
                    Question: \(question)

                    Provided Local File Excerpts:
                    \(contextBlocks)
                    """

                let response = try await session.respond(
                    to: prompt,
                    generating: FoundationModelsGroundedAnswer.self
                )
                let content = response.content
                let proposed = content.citations.map {
                    ProposedModelCitation(
                        excerptIndex: $0.excerptIndex,
                        pageNumber: $0.pageNumber,
                        quotedSpan: $0.quotedSpan
                    )
                }
                let validated = Self.validateModelCitations(proposed, against: boundedPassages)
                let finalCitations =
                    validated.isEmpty && content.hasSufficientEvidence
                    ? Self.deterministicCitations(from: boundedPassages)
                    : validated

                return AskAnswerResponse(
                    question: question,
                    answerText: content.answerText.trimmingCharacters(in: .whitespacesAndNewlines),
                    citations: finalCitations,
                    passages: passages,
                    usedAppleFoundationModels: true,
                    insufficientEvidence: !content.hasSufficientEvidence,
                    durationMilliseconds: elapsedMilliseconds(since: startedAt),
                    filterSummary: filterSummary
                )
            } catch {
                logger.warning(
                    "AFM grounded synthesis unavailable; falling back deterministically: \(error.localizedDescription)"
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
    private struct FoundationModelsCitation {
        @Guide(description: "Zero-based index [N] of the cited excerpt above")
        var excerptIndex: Int

        @Guide(description: "Exact integer pageNumber matching the cited excerpt")
        var pageNumber: Int

        @Guide(description: "Short verbatim quote copied from the cited excerpt")
        var quotedSpan: String
    }

    @available(macOS 26.0, *)
    @Generable
    private struct FoundationModelsGroundedAnswer {
        @Guide(description: "Concise answer grounded strictly in the provided excerpts")
        var answerText: String

        @Guide(description: "False if the provided excerpts do not answer the question")
        var hasSufficientEvidence: Bool

        @Guide(description: "Provenance citations referencing only the provided excerpt headers")
        var citations: [FoundationModelsCitation]
    }
#endif
