import Foundation
import SutraCore
import UniformTypeIdentifiers

/// Extracts RFC 5322 headers (`Subject`, `From`, `To`, `Date`) and body text from `.eml` files.
public struct EmailDocumentExtractor: FileContentExtractor {
    public let identifier = "sutra.email-eml"
    public let version = "1.0.0"

    private static let emlType =
        UTType("com.apple.mail.email")
        ?? UTType(importedAs: "com.apple.mail.email", conformingTo: .emailMessage)

    public init() {}

    public func supports(_ type: UTType) -> Bool {
        if type == .emailMessage || type.conforms(to: .emailMessage) {
            return true
        }
        return type.identifier == "com.apple.mail.email" || type.conforms(to: Self.emlType)
    }

    public func extract(
        from file: IndexedFile,
        options: ExtractionOptions
    ) async throws -> ExtractedContent {
        let data = try ExtractionFileReader.readData(from: file, maxBytes: options.maxFileSizeBytes)
        let (decoded, warning) = ExtractionFileReader.decodeText(from: data)
        var warnings = warning.map { [$0] } ?? []

        let normalized = decoded.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let (headerText, bodyText) = splitHeaderAndBody(normalized)
        let headers = parseHeaders(headerText)

        var headerLines: [String] = []
        for key in ["subject", "from", "to", "date"] {
            if let value = headers[key], !value.isEmpty {
                headerLines.append("\(key.capitalized): \(value)")
            }
        }

        let extractedBody = extractReadableBody(
            from: bodyText,
            contentType: headers["content-type"] ?? ""
        )
        let combinedParts = headerLines + (extractedBody.isEmpty ? [] : ["", extractedBody])
        let fullText = combinedParts.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if fullText.isEmpty {
            warnings.append("Email contained no readable headers or body text.")
        }

        let page = ExtractedPage(
            pageNumber: 1,
            label: headers["subject"] ?? "Email",
            text: fullText,
            sourceKind: .email
        )
        return ExtractedContent(
            fullText: fullText,
            pages: [page],
            extractorID: identifier,
            extractorVersion: version,
            warnings: warnings
        )
    }

    private func splitHeaderAndBody(_ text: String) -> (String, String) {
        if let separatorRange = text.range(of: "\n\n") {
            let header = String(text[..<separatorRange.lowerBound])
            let body = String(text[separatorRange.upperBound...])
            return (header, body)
        }
        return (text, "")
    }

    private func parseHeaders(_ headerBlock: String) -> [String: String] {
        var unfoldedLines: [String] = []
        for rawLine in headerBlock.components(separatedBy: "\n") {
            if rawLine.hasPrefix(" ") || rawLine.hasPrefix("\t"), !unfoldedLines.isEmpty {
                let continuation = rawLine.trimmingCharacters(in: .whitespaces)
                unfoldedLines[unfoldedLines.count - 1] += " " + continuation
            } else {
                unfoldedLines.append(rawLine)
            }
        }

        var map: [String: String] = [:]
        for line in unfoldedLines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty && map[key] == nil {
                map[key] = value
            }
        }
        return map
    }

    private func extractReadableBody(from body: String, contentType: String) -> String {
        let lowerCT = contentType.lowercased()
        if lowerCT.contains("multipart/"), let boundary = extractBoundary(from: contentType) {
            return extractMultipartText(from: body, boundary: boundary)
        }
        if lowerCT.contains("text/html") {
            return stripHTML(body)
        }
        return body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func extractBoundary(from contentType: String) -> String? {
        for segment in contentType.split(separator: ";") {
            let trimmed = segment.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("boundary=") {
                var value = String(trimmed.dropFirst("boundary=".count))
                value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    private func extractMultipartText(from body: String, boundary: String) -> String {
        let delimiter = "--\(boundary)"
        let parts = body.components(separatedBy: delimiter)
        var plainParts: [String] = []
        var htmlParts: [String] = []

        for rawPart in parts.dropFirst() {
            if rawPart.hasPrefix("--") { break }
            let trimmedPart = rawPart.drop(while: { $0 == "\n" })
            let (partHeaderText, partBody) = splitHeaderAndBody(String(trimmedPart))
            let partHeaders = parseHeaders(partHeaderText)
            let partCT = (partHeaders["content-type"] ?? "text/plain").lowercased()

            if partCT.contains("text/plain") {
                let clean = partBody.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { plainParts.append(clean) }
            } else if partCT.contains("text/html") {
                let clean = stripHTML(partBody)
                if !clean.isEmpty { htmlParts.append(clean) }
            }
        }

        if !plainParts.isEmpty {
            return plainParts.joined(separator: "\n\n")
        }
        return htmlParts.joined(separator: "\n\n")
    }

    private func stripHTML(_ html: String) -> String {
        var stripped = ""
        var insideTag = false
        for ch in html {
            if ch == "<" {
                insideTag = true
                if !stripped.hasSuffix(" ") && !stripped.hasSuffix("\n") {
                    stripped.append(" ")
                }
            } else if ch == ">" {
                insideTag = false
            } else if !insideTag {
                stripped.append(ch)
            }
        }
        return
            stripped
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}
