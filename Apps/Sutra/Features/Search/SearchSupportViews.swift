import SutraCore
import SwiftUI

/// Banner explaining how natural-language input was translated into structured search filters.
struct SearchInterpretedQueryBanner: View {
    let interpreted: InterpretedSearchQuery

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.caption)
                .foregroundStyle(SutraTheme.copperAccent)
            Text(interpreted.explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(interpreted.translatedQueryString)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(SutraTheme.copperAccent.opacity(0.08))
    }
}

/// Modal sheet for naming and pinning the current search query as a Smart Collection.
struct SaveSmartCollectionSheet: View {
    @Binding var name: String
    @Binding var symbolName: String
    let queryPreview: String
    let onSave: () -> Void
    let onCancel: () -> Void

    private static let symbols = [
        "folder.badge.magnifyingglass",
        "doc.text.magnifyingglass",
        "clock",
        "sparkles",
        "tag",
        "archivebox",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save Smart Collection")
                .font(.headline)

            TextField("Collection name", text: $name)
                .textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: 4) {
                Text("Query")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(queryPreview)
                    .font(.system(.caption, design: .monospaced))
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            }

            HStack(spacing: 8) {
                Text("Icon")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(Self.symbols, id: \.self) { symbol in
                    Button {
                        symbolName = symbol
                    } label: {
                        Image(systemName: symbol)
                            .frame(width: 28, height: 28)
                            .background(
                                symbolName == symbol
                                    ? SutraTheme.copperAccent.opacity(0.2) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                Button("Save", action: onSave)
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}

/// Bottom action strip for applying a batch tag or copying paths across multi-selected files.
struct SearchBatchSelectionBar: View {
    let selectedCount: Int
    @Binding var batchTagText: String
    let onApplyTag: () -> Void
    let onCopyPaths: () -> Void
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text("\(selectedCount) selected")
                .font(.caption.weight(.semibold))
            TextField("Batch tag…", text: $batchTagText)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 160)
                .controlSize(.small)
            Button("Apply Tag", action: onApplyTag)
                .controlSize(.small)
                .disabled(batchTagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Copy Paths", action: onCopyPaths)
                .controlSize(.small)
            Spacer()
            Button("Clear", action: onClear)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

/// Reusable context menu actions for indexed file rows and search hits.
struct SearchFileContextMenu: View {
    let file: IndexedFile
    let onOpen: () -> Void
    let onQuickLook: () -> Void
    let onRevealInFinder: () -> Void
    let onCopyPath: () -> Void

    var body: some View {
        Button("Open", action: onOpen)
        Button("Quick Look", action: onQuickLook)
        Button("Reveal in Finder", action: onRevealInFinder)
        Divider()
        Button("Copy Path", action: onCopyPath)
    }
}

/// Pagination bar rendered when more stored file summaries are available.
struct SearchLoadMoreBar: View {
    let shownCount: Int
    let totalActiveCount: Int
    let showsPreparedRatio: Bool
    let isLoadingMore: Bool
    let onLoadMore: () -> Void

    var body: some View {
        HStack {
            Text(
                showsPreparedRatio
                    ? "Showing \(shownCount) of \(totalActiveCount) prepared files"
                    : "Showing \(shownCount) files"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            Spacer()
            Button(isLoadingMore ? "Loading…" : "Load More", action: onLoadMore)
                .controlSize(.small)
                .disabled(isLoadingMore)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
