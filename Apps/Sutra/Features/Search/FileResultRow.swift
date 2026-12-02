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
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbolName)
                .foregroundStyle(file.status == .active ? Color.secondary : Color.orange)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(file.filename)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if let matchBadge {
                        Text(matchBadge)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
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
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
