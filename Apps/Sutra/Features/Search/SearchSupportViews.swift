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

/// Calm empty-query landing canvas for the Search tab (`M14.2`).
struct SearchLandingView: View {
    let operatorChips: [OperatorChipItem]
    let smartCollections: [SmartCollection]
    let recentFiles: [IndexedFileSummary]
    let totalActiveCount: Int
    let isPreparingFiles: Bool
    let onInsertOperator: (String) -> Void
    let onOpenCollection: (SmartCollection) -> Void
    let onSelectFile: (UUID) -> Void
    let onBrowseAll: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Quick Filters")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    SutraOperatorChipRow(chips: operatorChips) { insertion in
                        onInsertOperator(insertion)
                    }
                }

                if !smartCollections.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Smart Collections")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 155), spacing: 8)],
                            spacing: 8
                        ) {
                            ForEach(smartCollections) { collection in
                                Button {
                                    onOpenCollection(collection)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: collection.symbolName)
                                            .foregroundStyle(SutraTheme.copperAccent)
                                        Text(collection.name)
                                            .font(.callout.weight(.medium))
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(SutraTheme.cardFill)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(SutraTheme.hairlineBorder, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Open collection \(collection.name)")
                                .accessibilityHint("Filters Search using saved collection query")
                            }
                        }
                    }
                }

                if !recentFiles.isEmpty {
                    SutraSurfaceCard(padding: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label("Recently Indexed", systemImage: "clock")
                                    .font(.headline)
                                Spacer()
                                Button("Browse All (\(totalActiveCount)) →", action: onBrowseAll)
                                    .buttonStyle(.link)
                                    .font(.callout)
                            }
                            Divider()
                            ForEach(recentFiles) { summary in
                                Button {
                                    onSelectFile(summary.id)
                                } label: {
                                    FileResultRow(
                                        file: summary.file,
                                        snippet: nil,
                                        matchBadge: nil,
                                        symbolName: SearchMatchFormatting.fileSymbolName(
                                            for: summary.file)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint("Inspect file details")
                                if summary.id != recentFiles.last?.id {
                                    Divider()
                                }
                            }
                        }
                    }
                } else if isPreparingFiles {
                    SutraSurfaceCard(padding: 14) {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            Text(
                                "Preparing files in your folders — results will appear here shortly."
                            )
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}

/// Secondary search filters popover housing `Scope` and `Status` controls (`M14.2`).
struct SearchFilterPopoverView: View {
    @Binding var scope: SearchSourceScope
    @Binding var statusFilter: FileStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Search Filters")
                    .font(.headline)
                Spacer()
                if scope != .all || statusFilter != nil {
                    Button("Reset") {
                        scope = .all
                        statusFilter = nil
                    }
                    .controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Search Field")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Scope", selection: $scope) {
                    Text("All Fields").tag(SearchSourceScope.all)
                    Text("Filename").tag(SearchSourceScope.filename)
                    Text("Content").tag(SearchSourceScope.content)
                    Text("OCR Text").tag(SearchSourceScope.ocr)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("File Status")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Status", selection: $statusFilter) {
                    Text("All Statuses").tag(FileStatus?.none)
                    Text("Active").tag(FileStatus?.some(.active))
                    Text("Missing").tag(FileStatus?.some(.missing))
                    Text("Inaccessible").tag(FileStatus?.some(.inaccessible))
                    Text("Trashed").tag(FileStatus?.some(.trashed))
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .frame(width: 240)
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
