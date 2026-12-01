import Foundation
import SutraCore
import UniformTypeIdentifiers

/// Extracts CSV, TSV, and JSON text with structural validation and safe fallbacks.
public struct StructuredTextExtractor: FileContentExtractor {
    public let identifier = "sutra.structured-text"
    public let version = "1.0.0"

    public init() {}

    public func supports(_ type: UTType) -> Bool {
        type.conforms(to: .commaSeparatedText)
            || type.conforms(to: .tabSeparatedText)
            || type.conforms(to: .json)
    }

    public func extract(
        from file: IndexedFile,
        options: ExtractionOptions
    ) async throws -> ExtractedContent {
        let data = try ExtractionFileReader.readData(from: file, maxBytes: options.maxFileSizeBytes)
        let ext = file.fileExtension.lowercased()

        if ext == "json" || UTType(file.uti)?.conforms(to: .json) == true {
            return extractJSON(from: data)
        }

        let decoded = ExtractionFileReader.decodeText(from: data)
        let normalized = decoded.text.replacingOccurrences(of: "\r\n", with: "\n")
        let warnings = decoded.warning.map { [$0] } ?? []
        let page = ExtractedPage(
            pageNumber: 1,
            label: "Table",
            text: normalized,
            sourceKind: .csv
        )
        return ExtractedContent(
            fullText: normalized,
            pages: [page],
            extractorID: identifier,
            extractorVersion: version,
            warnings: warnings
        )
    }

    private func extractJSON(from data: Data) -> ExtractedContent {
        var warnings: [String] = []
        let text: String
        do {
            let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            if let prettyData = try? JSONSerialization.data(
                withJSONObject: object,
                options: [.prettyPrinted, .sortedKeys]
            ),
                let prettyString = String(data: prettyData, encoding: .utf8)
            {
                text = prettyString
            } else {
                let decoded = ExtractionFileReader.decodeText(from: data)
                text = decoded.text
                if let w = decoded.warning { warnings.append(w) }
            }
        } catch {
            warnings.append("Malformed JSON; indexed raw text fallback.")
            let decoded = ExtractionFileReader.decodeText(from: data)
            text = decoded.text
            if let w = decoded.warning { warnings.append(w) }
        }

        let page = ExtractedPage(
            pageNumber: 1,
            label: "JSON",
            text: text,
            sourceKind: .json
        )
        return ExtractedContent(
            fullText: text,
            pages: [page],
            extractorID: identifier,
            extractorVersion: version,
            warnings: warnings
        )
    }
}
