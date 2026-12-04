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
                    Text(snippet)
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
