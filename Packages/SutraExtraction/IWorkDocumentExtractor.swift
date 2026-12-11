import Foundation
import SutraCore
import UniformTypeIdentifiers

/// Extracts readable text from Apple iWork documents (`.pages`, `.numbers`, `.key`)
/// without invoking `AppKit` or third-party dependencies.
public struct IWorkDocumentExtractor: FileContentExtractor {
    public let identifier = "sutra.apple-iwork"
    public let version = "1.0.0"

    private static let supportedIdentifiers: Set<String> = [
        "com.apple.iwork.pages.pages",
        "com.apple.iwork.pages.sffpages",
        "com.apple.iwork.numbers.numbers",
        "com.apple.iwork.numbers.sffnumbers",
        "com.apple.iwork.keynote.key",
        "com.apple.iwork.keynote.sffkey",
    ]

    public init() {}

    public func supports(_ type: UTType) -> Bool {
        if Self.supportedIdentifiers.contains(type.identifier) {
            return true
        }
        return Self.supportedIdentifiers.contains { id in
            guard let target = UTType(id) else { return false }
            return type.conforms(to: target)
        }
    }

    public func extract(
        from file: IndexedFile,
        options: ExtractionOptions
    ) async throws -> ExtractedContent {
        let url = URL(fileURLWithPath: file.path)
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
        if values?.isDirectory == true {
            return try extractFromDirectoryPackage(
                at: url, filename: file.filename, options: options)
        }
        return try extractFromZipPackage(from: file, options: options)
    }

    private func extractFromZipPackage(
        from file: IndexedFile,
        options: ExtractionOptions
    ) throws -> ExtractedContent {
        let archiveData = try ExtractionFileReader.readData(
            from: file,
            maxBytes: options.maxFileSizeBytes
        )
        let limits = BoundedZipArchiveReader.Limits(
            maxEntries: options.maxArchiveEntries,
            maxSingleEntryBytes: min(16 * 1024 * 1024, Int(options.maxArchiveExpandedBytes)),
            maxTotalExpandedBytes: Int(options.maxArchiveExpandedBytes)
        )
        let entries = try BoundedZipArchiveReader.readEntries(
            fromArchiveData: archiveData,
            matching: { name in
                let lower = name.lowercased()
                return lower == "index.xml"
                    || lower == "index.apxl"
                    || lower.hasSuffix(".iwa")
                    || lower == "metadata/properties.plist"
                    || lower.hasPrefix("quicklook/") && lower.hasSuffix(".xml")
            },
            limits: limits
        )
        return try buildContent(fromEntries: entries, filename: file.filename)
    }

    private func extractFromDirectoryPackage(
        at url: URL,
        filename: String,
        options: ExtractionOptions
    ) throws -> ExtractedContent {
        let fm = FileManager.default
        guard
            let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey])
        else {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Unable to read iWork package directory '\(filename)'."
            )
        }
        var entries: [String: Data] = [:]
        var totalBytes = 0
        while let itemURL = enumerator.nextObject() as? URL {
            guard (try? itemURL.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            else { continue }
            let lower = itemURL.lastPathComponent.lowercased()
            guard
                lower == "index.xml" || lower == "index.apxl" || lower.hasSuffix(".iwa")
                    || lower == "properties.plist"
            else { continue }
            let data = try Data(contentsOf: itemURL, options: [.mappedIfSafe])
            totalBytes += data.count
            guard Int64(totalBytes) <= options.maxArchiveExpandedBytes else {
                throw SutraError(
                    code: .archiveLimitExceeded,
                    userMessage: "iWork package exceeds safe size bounds."
                )
            }
            entries[itemURL.path(percentEncoded: false)] = data
        }
        return try buildContent(fromEntries: entries, filename: filename)
    }

    private func buildContent(
        fromEntries entries: [String: Data],
        filename: String
    ) throws -> ExtractedContent {
        var snippets: [String] = []
        var warnings: [String] = []

        for name in entries.keys.sorted() {
            guard let data = entries[name], !data.isEmpty else { continue }
            let lower = name.lowercased()
            if lower.hasSuffix(".xml") || lower.hasSuffix(".apxl") || lower.hasSuffix(".plist") {
                let text = extractXMLText(from: data)
                if !text.isEmpty {
                    snippets.append(text)
                }
            } else if lower.hasSuffix(".iwa") {
                let text = extractReadableRuns(from: data)
                if !text.isEmpty {
                    snippets.append(text)
                }
            }
        }

        let combined = snippets.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if combined.isEmpty {
            warnings.append("No readable text segments were found inside '\(filename)'.")
        }

        let page = ExtractedPage(
            pageNumber: 1,
            label: "Document",
            text: combined,
            sourceKind: .iwork
        )
        return ExtractedContent(
            fullText: combined,
            pages: [page],
            extractorID: identifier,
            extractorVersion: version,
            warnings: warnings
        )
    }

    private func extractXMLText(from data: Data) -> String {
        let raw = String(decoding: data, as: UTF8.self)
        var result = ""
        result.reserveCapacity(min(raw.count, 32_768))
        var insideTag = false
        for ch in raw {
            if ch == "<" {
                insideTag = true
                if !result.hasSuffix(" ") && !result.hasSuffix("\n") {
                    result.append(" ")
                }
            } else if ch == ">" {
                insideTag = false
            } else if !insideTag {
                result.append(ch)
            }
        }
        return result.split(whereSeparator: { $0.isNewline || $0 == "\r" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// Scans `.iwa` binary payloads cleanly for readable UTF-8 word/phrase spans (min 4 chars).
    private func extractReadableRuns(from data: Data) -> String {
        let bytes = Array(data)
        var runs: [String] = []
        var current: [UInt8] = []

        func flushCurrent() {
            guard current.count >= 4 else {
                current.removeAll(keepingCapacity: true)
                return
            }
            if let decoded = String(bytes: current, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                decoded.contains(where: \.isLetter),
                decoded.count >= 4
            {
                runs.append(decoded)
            }
            current.removeAll(keepingCapacity: true)
        }

        for byte in bytes {
            if (byte >= 0x20 && byte <= 0x7E) || byte >= 0x80 {
                current.append(byte)
            } else {
                flushCurrent()
            }
        }
        flushCurrent()
        return runs.joined(separator: "\n")
    }
}
