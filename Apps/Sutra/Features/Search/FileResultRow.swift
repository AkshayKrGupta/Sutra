import SutraCore
import SwiftUI

/// Shared formatting utilities for search hits and stored file listings across overlay and main views.
enum SearchMatchFormatting {
    static func matchBadgeText(for hit: SearchResult) -> String {
        let base =
            switch hit.matchSource {
            case .filename: "Filename"
            case .extractedText: "Text"
            case .ocrText: "OCR"
            case .metadata: "Filter"
            case .tag: "Tag"
            }
        if let pageLabel = hit.matchedPageLabel {
            return "\(base) • \(pageLabel)"
        }
        return base
    }

    static func statusSymbolName(for status: FileStatus) -> String {
        switch status {
        case .active:
            return "doc"
        case .missing:
            return "questionmark.circle"
        case .inaccessible:
            return "lock.circle"
        case .trashed:
            return "trash"
        }
    }

    static func fileSymbolName(for file: IndexedFile) -> String {
        guard file.status == .active else {
            return statusSymbolName(for: file.status)
        }
        if SutraFileTypeClassifier.isImageFile(
            fileExtension: file.fileExtension,
            uti: file.uti
        ) {
            return "photo"
        }
        switch file.fileExtension.lowercased() {
        case "pdf":
            return "doc.richtext"
        case "csv", "xlsx", "xls":
            return "tablecells"
        case "pptx", "ppt", "key":
            return "rectangle.on.rectangle"
        case "md", "txt", "rtf", "docx", "doc":
            return "doc.text"
        case "json", "swift", "py", "ts", "js":
            return "curlybraces"
        default:
            return "doc"
        }
    }
}

/// Reusable result row shared by both `FilesMetadataView` and `SearchOverlayView`.
struct FileResultRow: View {
    let file: IndexedFile
    let snippet: String?
    let matchBadge: String?
    let symbolName: String
    var showSize: Bool = true

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbolName)
                .font(.callout)
                .foregroundStyle(file.status == .active ? SutraTheme.slateInk : Color.orange)
                .frame(width: 18)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(file.filename)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if let matchBadge {
                        Text(matchBadge)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(SutraTheme.copperAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(SutraTheme.copperAccent.opacity(0.12), in: Capsule())
                    }
                }

                Text(file.path)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let snippet, !snippet.isEmpty {
                    Text(SnippetHighlightFormatting.attributedSnippet(from: snippet))
                        .font(.caption)
                        .foregroundStyle(.primary.opacity(0.85))
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 8)

            if showSize {
                Text(
                    ByteCountFormatter.string(
                        fromByteCount: file.sizeBytes,
                        countStyle: .file
                    )
                )
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
    }

    private var accessibilityDescription: String {
        var parts = [file.filename]
        if let matchBadge {
            parts.append(matchBadge)
        }
        if file.status != .active {
            parts.append(file.status.rawValue)
        }
        if showSize {
            parts.append(
                ByteCountFormatter.string(fromByteCount: file.sizeBytes, countStyle: .file))
        }
        return parts.joined(separator: ", ")
    }
}

/// Parses FTS5 `[match]` bracket markers and query terms into accessible `AttributedString` highlights.
enum SnippetHighlightFormatting {
    struct Segment: Equatable {
        let text: String
        let isHighlighted: Bool
    }

    /// Parses `[token]` highlight markers emitted by `SearchIndexRepository` without dropping literal text.
    static func parseBracketSegments(_ raw: String) -> [Segment] {
        var segments: [Segment] = []
        var cursor = raw.startIndex

        while let openIndex = raw[cursor...].firstIndex(of: "[") {
            let afterOpen = raw.index(after: openIndex)
            if let closeIndex = raw[afterOpen...].firstIndex(of: "]"),
                closeIndex > afterOpen
            {
                let token = String(raw[afterOpen..<closeIndex])
                if !token.contains("["), !token.contains("\n") {
                    if openIndex > cursor {
                        segments.append(
                            Segment(text: String(raw[cursor..<openIndex]), isHighlighted: false)
                        )
                    }
                    segments.append(Segment(text: token, isHighlighted: true))
                    cursor = raw.index(after: closeIndex)
                    continue
                }
            }
            let nextCursor = raw.index(after: openIndex)
            segments.append(Segment(text: String(raw[cursor..<nextCursor]), isHighlighted: false))
            cursor = nextCursor
        }

        if cursor < raw.endIndex {
            segments.append(Segment(text: String(raw[cursor..<raw.endIndex]), isHighlighted: false))
        }
        return segments
    }

    static func attributedSnippet(
        from rawSnippet: String,
        highlightColor: Color = SutraTheme.copperAccent
    ) -> AttributedString {
        let segments = parseBracketSegments(rawSnippet)
        var result = AttributedString()
        for segment in segments {
            var part = AttributedString(segment.text)
            if segment.isHighlighted {
                part.foregroundColor = highlightColor
                part.inlinePresentationIntent = .stronglyEmphasized
            }
            result.append(part)
        }
        return result
    }

    static func attributedPageText(
        _ text: String,
        highlightingTerms terms: [String],
        quotedSpan: String? = nil,
        highlightColor: Color = SutraTheme.copperAccent
    ) -> AttributedString {
        var attributed = AttributedString(text)
        let normalizedTerms =
            terms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }

        for term in normalizedTerms {
            var searchStart = text.startIndex
            while let range = text.range(
                of: term,
                options: [.caseInsensitive, .diacriticInsensitive],
                range: searchStart..<text.endIndex
            ) {
                if let attrRange = Range(range, in: attributed) {
                    attributed[attrRange].foregroundColor = highlightColor
                    attributed[attrRange].inlinePresentationIntent = .stronglyEmphasized
                }
                searchStart = range.upperBound
            }
        }

        for candidate in quotedSpanCandidates(from: quotedSpan) {
            var searchStart = text.startIndex
            while let range = text.range(
                of: candidate,
                options: [.caseInsensitive, .diacriticInsensitive],
                range: searchStart..<text.endIndex
            ) {
                if let attrRange = Range(range, in: attributed) {
                    attributed[attrRange].foregroundColor = highlightColor
                    attributed[attrRange].backgroundColor = highlightColor.opacity(0.18)
                    attributed[attrRange].inlinePresentationIntent = .stronglyEmphasized
                }
                searchStart = range.upperBound
            }
        }
        return attributed
    }

    static func quotedSpanCandidates(from quotedSpan: String?) -> [String] {
        guard let quotedSpan else { return [] }
        let stripped =
            quotedSpan
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "…", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard stripped.count >= 4 else { return [] }

        var candidates: [String] = []
        if stripped.count <= 220 {
            candidates.append(stripped)
        } else {
            candidates.append(String(stripped.prefix(160)).trimmingCharacters(in: .whitespaces))
        }
        let segments =
            stripped
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 6 }
        for segment in segments where !candidates.contains(segment) {
            candidates.append(segment)
        }
        return candidates
    }
}
