import Foundation
import SutraCore
import UniformTypeIdentifiers

/// Shared file reading and size-limit helpers for extractors.
enum ExtractionFileReader {
    static func readData(from file: IndexedFile, maxBytes: Int64) throws -> Data {
        let url = URL(fileURLWithPath: file.path)
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        let actualSize = Int64(values?.fileSize ?? Int(file.sizeBytes))
        if actualSize > maxBytes {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "File exceeds extraction size limit (\(maxBytes) bytes).",
                diagnosticDetail: "size=\(actualSize)"
            )
        }

        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Failed to read file contents.",
                diagnosticDetail: String(describing: error)
            )
        }

        if Int64(data.count) > maxBytes {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "File exceeds extraction size limit (\(maxBytes) bytes).",
                diagnosticDetail: "bytes=\(data.count)"
            )
        }
        return data
    }

    static func decodeText(from data: Data) -> (text: String, warning: String?) {
        if let utf8 = String(data: data, encoding: .utf8) {
            return (utf8, nil)
        }
        if let utf16 = String(data: data, encoding: .utf16) {
            return (utf16, nil)
        }
        if let latin1 = String(data: data, encoding: .isoLatin1) {
            return (latin1, "Decoded using ISO-Latin-1 fallback.")
        }
        return (
            String(decoding: data, as: UTF8.self),
            "Text contained invalid UTF-8 sequences; lossy decoding applied."
        )
    }
}

/// Extracts UTF-8 / UTF-16 plain text and Markdown documents.
public struct PlainTextExtractor: FileContentExtractor {
    public let identifier = "sutra.plain-text"
    public let version = "1.0.0"

    private static let markdownType =
        UTType("net.daringfireball.markdown")
        ?? UTType(importedAs: "net.daringfireball.markdown", conformingTo: .plainText)
    private static let excludedExtensions: Set<String> = ["rtf", "csv", "tsv", "json"]

    public init() {}

    public func supports(_ type: UTType) -> Bool {
        if type.conforms(to: .rtf) || type.conforms(to: .commaSeparatedText)
            || type.conforms(to: .tabSeparatedText) || type.conforms(to: .json)
        {
            return false
        }
        if let preferredExt = type.preferredFilenameExtension?.lowercased(),
            Self.excludedExtensions.contains(preferredExt)
        {
            return false
        }
        if type.identifier == "net.daringfireball.markdown"
            || type.conforms(to: Self.markdownType)
        {
            return true
        }
        return type.conforms(to: .plainText)
            || type.conforms(to: .text)
            || type.conforms(to: .sourceCode)
            || type.conforms(to: .xml)
    }

    public func extract(
        from file: IndexedFile,
        options: ExtractionOptions
    ) async throws -> ExtractedContent {
        let data = try ExtractionFileReader.readData(from: file, maxBytes: options.maxFileSizeBytes)
        let decoded = ExtractionFileReader.decodeText(from: data)
        let normalized = decoded.text.replacingOccurrences(of: "\r\n", with: "\n")

        let ext = file.fileExtension.lowercased()
        let sourceKind: ExtractedSourceKind =
            (ext == "md" || ext == "markdown") ? .markdown : .plainText
        let warnings = decoded.warning.map { [$0] } ?? []

        let page = ExtractedPage(
            pageNumber: 1,
            label: "Document",
            text: normalized,
            sourceKind: sourceKind
        )

        return ExtractedContent(
            fullText: normalized,
            pages: [page],
            extractorID: identifier,
            extractorVersion: version,
            warnings: warnings
        )
    }
}
