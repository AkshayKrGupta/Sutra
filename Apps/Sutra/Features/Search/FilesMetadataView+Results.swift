import SutraCore
import SwiftUI

extension FilesMetadataView {
    var resultSummaryLabel: String {
        if let response = store.searchResponse, isShowingSearchResults {
            return "\(response.totalMatchedCount) match(es) • \(response.durationMilliseconds) ms"
        }
        if store.hasMoreFiles {
            if store.selectedRootFilterID == nil,
                store.selectedStatusFilter == nil,
                store.activeFileCount > store.files.count
            {
                return "\(store.files.count) of \(store.activeFileCount) loaded"
            }
            return "\(store.files.count)+ loaded"
        }
        return "\(store.files.count) shown"
    }

    @ViewBuilder
    var resultsContent: some View {
        if let response = store.searchResponse, isShowingSearchResults {
            if response.results.isEmpty {
                ContentUnavailableView {
                    Label("No Matching Files", systemImage: "magnifyingglass")
                } description: {
                    Text(
                        "Try broader keywords or adjust type:, tag:, in:, after:, or scope filters."
                    )
                }
            } else {
                List(response.results, selection: $selectedFileIDs) { hit in
                    FileResultRow(
                        file: hit.file,
                        snippet: hit.snippet,
                        matchBadge: SearchMatchFormatting.matchBadgeText(for: hit),
                        symbolName: SearchMatchFormatting.fileSymbolName(for: hit.file)
                    )
                    .tag(hit.file.id)
                    .contextMenu {
                        contextMenu(for: hit.file)
                    }
                }
                .focused($isResultsListFocused)
                .onKeyPress(.space) { handleListQuickLook() }
                .onKeyPress(.return) { handleListOpen() }
                .onKeyPress(.escape) { handleListEscape() }
            }
        } else if store.roots.isEmpty && store.files.isEmpty {
            ContentUnavailableView {
                Label("No Stored File Metadata", systemImage: "doc.text.magnifyingglass")
            } description: {
                Text(
                    "Add and scan a folder location to search filenames, extracted text, OCR pages, and tags here."
                )
            } actions: {
                Button("Go to Locations") {
                    onNavigate(.locations)
                }
                .buttonStyle(.borderedProminent)
            }
        } else if trimmedQuery.isEmpty && !isBrowsingAllFiles && !isExplicitFilterActive {
            SearchLandingView(
                operatorChips: store.operatorChips,
                smartCollections: store.smartCollections,
                recentFiles: Array(store.files.prefix(8)),
                totalActiveCount: store.activeFileCount,
                isPreparingFiles: store.indexingProgress.isVisible,
                onInsertOperator: { insertion in
                    store.searchQueryText = insertion
                    isSearchFieldFocused = true
                },
                onOpenCollection: { collection in
                    Task { await store.openSmartCollection(collection) }
                },
                onSelectFile: { fileID in
                    selectedFileIDs = [fileID]
                    primarySelectedID = fileID
                },
                onBrowseAll: {
                    isBrowsingAllFiles = true
                }
            )
        } else if store.files.isEmpty {
            ContentUnavailableView(
                "No Files Match Current Filters",
                systemImage: "line.3.horizontal.decrease.circle",
                description: Text("Try clearing the Location or Status filter.")
            )
        } else {
            VStack(spacing: 0) {
                List(store.files, selection: $selectedFileIDs) { summary in
                    FileResultRow(
                        file: summary.file,
                        snippet: nil,
                        matchBadge: nil,
                        symbolName: SearchMatchFormatting.fileSymbolName(for: summary.file)
                    )
                    .tag(summary.id)
                    .contextMenu {
                        contextMenu(for: summary.file)
                    }
                }
                .focused($isResultsListFocused)
                .onKeyPress(.space) { handleListQuickLook() }
                .onKeyPress(.return) { handleListOpen() }
                .onKeyPress(.escape) { handleListEscape() }

                if store.hasMoreFiles {
                    Divider()
                    SearchLoadMoreBar(
                        shownCount: store.files.count,
                        totalActiveCount: store.activeFileCount,
                        showsPreparedRatio: store.selectedRootFilterID == nil
                            && store.selectedStatusFilter == nil,
                        isLoadingMore: store.isLoadingMoreFiles,
                        onLoadMore: { Task { await store.loadMoreFiles() } }
                    )
                }
            }
        }
    }

    private func contextMenu(for file: IndexedFile) -> some View {
        SearchFileContextMenu(
            file: file,
            onOpen: { _ = store.openFile(path: file.path) },
            onQuickLook: {
                if let error = quickLookService.togglePreview(forPath: file.path) {
                    store.errorMessage = error.userMessage
                }
            },
            onRevealInFinder: { _ = store.revealInFinder(path: file.path) },
            onCopyPath: { store.copyPathToClipboard(file.path) }
        )
    }

    private func handleListQuickLook() -> KeyPress.Result {
        guard isResultsListFocused, let selected = selectedSummary else { return .ignored }
        if let error = quickLookService.togglePreview(forPath: selected.file.path) {
            store.errorMessage = error.userMessage
        }
        return .handled
    }

    private func handleListOpen() -> KeyPress.Result {
        guard isResultsListFocused, let selected = selectedSummary else { return .ignored }
        _ = store.openFile(path: selected.file.path)
        return .handled
    }

    private func handleListEscape() -> KeyPress.Result {
        guard !selectedFileIDs.isEmpty else { return .ignored }
        selectedFileIDs.removeAll()
        return .handled
    }
}
