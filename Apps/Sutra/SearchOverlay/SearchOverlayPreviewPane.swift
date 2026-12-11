import SutraCore
import SwiftUI

/// Inline preview inspector split pane rendered beside overlay results when `⌘I` is toggled.
struct SearchOverlayPreviewPane: View {
    let result: SearchResult
    let inspection: FileInspectionDetail?
    let highlightTerms: [String]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    SutraAsyncThumbnailView(file: result.file, size: 40, cornerRadius: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.file.filename)
                            .font(.headline)
                            .lineLimit(2)
                        Text(
                            "\(result.metadata?.localizedKind ?? result.file.uti) • \(ByteCountFormatter.string(fromByteCount: result.file.sizeBytes, countStyle: .file))"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                Text(result.file.path)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                if let tags = inspection?.tags, !tags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(tags) { tag in
                                SutraBadgePill(
                                    text: "#\(tag.tag)",
                                    symbolName: tag.source == "ai" ? "sparkles" : nil,
                                    tint: tag.source == "ai" ? SutraTheme.copperAccent : .secondary
                                )
                            }
                        }
                    }
                }

                if let insight = inspection?.insight {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Label("Insight", systemImage: "sparkles")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(SutraTheme.copperAccent)
                            SutraBadgePill(text: insight.category, tint: SutraTheme.copperAccent)
                        }
                        Text(insight.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(4)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        SutraTheme.copperAccent.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                }

                if let snippet = result.snippet, !snippet.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(result.matchedPageLabel ?? "Match Snippet")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(SnippetHighlightFormatting.attributedSnippet(from: snippet))
                            .font(.caption)
                            .textSelection(.enabled)
                    }
                } else if let previewPage = matchedOrFirstPage {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(previewPage.label ?? "Page \(previewPage.pageNumber)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(
                            SnippetHighlightFormatting.attributedPageText(
                                String(previewPage.text.prefix(500)),
                                highlightingTerms: highlightTerms
                            )
                        )
                        .font(.caption)
                        .textSelection(.enabled)
                    }
                }
            }
            .padding(14)
        }
        .frame(width: 290)
        .frame(maxHeight: 340)
    }

    private var matchedOrFirstPage: FilePageRecord? {
        guard let pages = inspection?.pages, !pages.isEmpty else { return nil }
        if let matchedPage = result.matchedPageNumber,
            let page = pages.first(where: { $0.pageNumber == matchedPage })
        {
            return page
        }
        return pages.first
    }
}

/// Secondary action palette overlay toggled with `⌘K`.
struct SearchOverlayActionPaletteView: View {
    let result: SearchResult
    let selectedActionIndex: Int
    let onBack: () -> Void
    let onSelectAction: (OverlayFileAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Actions for \(result.file.filename)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Back (Esc)", action: onBack)
                    .buttonStyle(.link)
                    .font(.caption)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)

            ForEach(Array(OverlayFileAction.allCases.enumerated()), id: \.element.id) {
                index, action in
                let isSelected = index == selectedActionIndex
                HStack(spacing: 10) {
                    Image(systemName: action.symbolName)
                        .frame(width: 18)
                        .foregroundStyle(.secondary)
                    Text(action.title)
                    Spacer()
                    Text(action.shortcutHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    onSelectAction(action)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
        }
    }
}

/// Command palette view rendered when overlay query starts with `>`.
struct SearchOverlayCommandModeView: View {
    let commands: [OverlayCommandItem]
    @Binding var selectedCommandIndex: Int
    let onExecuteCommand: (OverlayCommandItem.Kind) -> Void

    var body: some View {
        if commands.isEmpty {
            Text("No matching commands.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        } else {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                        let isSelected = index == selectedCommandIndex
                        HStack(spacing: 10) {
                            Image(systemName: command.symbolName)
                                .frame(width: 20)
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(command.title)
                                    .fontWeight(.medium)
                                Text(command.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if isSelected {
                                Text("↩")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedCommandIndex = index
                            onExecuteCommand(command.kind)
                        }
                    }
                }
                .padding(10)
            }
            .frame(maxHeight: 300)
        }
    }
}

/// Reserved Ask-mode banner rendered when overlay query starts with `?`.
struct SearchOverlayAskModeView: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.title3)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text("Ask My Files is planned for a later milestone")
                    .fontWeight(.medium)
                Text("Remove `?` for fast local keyword search, or use `>` for commands.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(16)
    }
}
