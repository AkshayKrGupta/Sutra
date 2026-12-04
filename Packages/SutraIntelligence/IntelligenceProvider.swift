import Foundation
import SutraConfiguration
import SutraCore

#if canImport(FoundationModels)
    import FoundationModels
#endif

/// Optional on-device Apple Foundation Models classification & tagging provider (`ADR-007`, `ADR-008`)
/// with guaranteed deterministic offline categorization when AFM is disabled or unavailable.
public struct IntelligenceProvider: Sendable {
    private let logger = SutraLogger(category: .intelligence)

    public init() {}

    /// Classifies and summarizes a file, invoking Apple Foundation Models only when explicitly
    /// enabled in preferences and `.available` at runtime.
    public func analyzeFile(
        _ file: IndexedFile,
        extractedExcerpt: String?,
        preferences: SutraPreferences
    ) async -> FileInsightRecord {
        if preferences.isOnDeviceAIEnabled,
            RuntimeCapabilityChecker.appleFoundationModelsStatus() == .available
        {
            if let aiRecord = await tryFoundationModelsClassification(
                file: file,
                excerpt: extractedExcerpt
            ) {
                return aiRecord
            }
        }

        return deterministicClassification(file, excerpt: extractedExcerpt)
    }

    /// Deterministic offline fallback used whenever AFM is off, unavailable, or fails gracefully.
    public func deterministicClassification(
        _ file: IndexedFile,
        excerpt: String?
    ) -> FileInsightRecord {
        let lowerName = file.filename.lowercased()
        let lowerExt = file.fileExtension.lowercased()
        let lowerExcerpt = (excerpt ?? "").lowercased()

        let category: String
        var tags: [String] = []

        if lowerName.contains("invoice") || lowerName.contains("receipt")
            || lowerName.contains("tax") || lowerExcerpt.contains("invoice")
            || lowerExcerpt.contains("total due")
        {
            category = "Finance & Receipts"
            tags.append("finance")
        } else if ["png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "webp"]
            .contains(lowerExt)
        {
            if lowerName.contains("screenshot") || lowerName.contains("screen shot") {
                category = "Screenshots"
                tags.append("screenshot")
            } else {
                category = "Images"
                tags.append("image")
            }
        } else if ["csv", "xlsx", "xls", "numbers", "json"].contains(lowerExt) {
            category = "Spreadsheets & Data"
            tags.append("data")
        } else if ["pptx", "ppt", "key"].contains(lowerExt) {
            category = "Presentations"
            tags.append("deck")
        } else if [
            "swift", "py", "ts", "js", "rs", "go", "java", "c", "cpp", "h", "sh", "yaml", "yml",
            "toml",
        ].contains(lowerExt) {
            category = "Code & Config"
            tags.append("code")
        } else if ["zip", "tar", "gz", "dmg", "pkg", "iso"].contains(lowerExt) {
            category = "Archives & Installers"
            tags.append("archive")
        } else if ["pdf", "docx", "doc", "rtf", "txt", "md", "markdown"].contains(lowerExt) {
            category = "Documents & Notes"
            tags.append("document")
        } else if ["mp4", "mov", "mp3", "m4a", "wav"].contains(lowerExt) {
            category = "Media"
            tags.append("media")
        } else {
            category = "Other Files"
        }

        if !lowerExt.isEmpty && !tags.contains(lowerExt) {
            tags.append(lowerExt)
        }

        let summary =
            if let excerpt, !excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                "\(category) — \(excerpt.prefix(120).replacingOccurrences(of: "\n", with: " "))"
            } else {
                "\(category) (\(ByteCountFormatter.string(fromByteCount: file.sizeBytes, countStyle: .file)))"
            }

        return FileInsightRecord(
            fileID: file.id,
            category: category,
            summary: summary,
            suggestedTags: tags,
            providerKind: "deterministic",
            fileRevisionToken: file.identity.revisionToken
        )
    }

    private func tryFoundationModelsClassification(
        file: IndexedFile,
        excerpt: String?
    ) async -> FileInsightRecord? {
        #if canImport(FoundationModels)
            guard #available(macOS 26.0, *) else { return nil }
            do {
                let session = LanguageModelSession(
                    instructions:
                        "Classify local macOS files into one concise folder category name (2-3 words max, no slashes), a 1-sentence summary, and up to 3 lowercase single-word tags."
                )
                let snippet = String((excerpt ?? "").prefix(600))
                let prompt = """
                    Filename: \(file.filename)
                    Extension: \(file.fileExtension)
                    Size bytes: \(file.sizeBytes)
                    Excerpt: \(snippet)
                    """
                let response = try await session.respond(
                    to: prompt,
                    generating: FoundationModelsFileClassification.self
                )
                let sanitizedCategory = response.content.category
                    .replacingOccurrences(of: "/", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !sanitizedCategory.isEmpty else { return nil }
                let tags = Array(
                    Set(
                        response.content.tags
                            .map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                    )
                ).prefix(4)

                return FileInsightRecord(
                    fileID: file.id,
                    category: sanitizedCategory,
                    summary: response.content.summary,
                    suggestedTags: Array(tags),
                    providerKind: "apple-foundation-models",
                    fileRevisionToken: file.identity.revisionToken
                )
            } catch {
                logger.warning(
                    "Apple Foundation Models classification unavailable; falling back deterministically: \(error.localizedDescription)"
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
    private struct FoundationModelsFileClassification {
        @Guide(
            description:
                "Concise folder category such as Finance & Receipts, Documents & Notes, Screenshots, or Code"
        )
        var category: String

        @Guide(description: "One concise factual sentence describing the file")
        var summary: String

        @Guide(description: "One to three lowercase single-word keyword tags")
        var tags: [String]
    }
#endif
