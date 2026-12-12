import SutraConfiguration
import SutraCore
import SutraIntelligence
import SwiftUI

struct FilesMetadataView: View {
    @Bindable var store: SutraAppStore
    var onNavigate: (MainSidebarSection) -> Void = { _ in }
    @State private var selectedFileIDs: Set<UUID> = []
    @State private var primarySelectedID: UUID?
    @State private var quickLookService = QuickLookService()
    @State private var isSaveCollectionPresented = false
    @State private var newCollectionName = ""
    @State private var newCollectionSymbol = "folder.badge.magnifyingglass"
    @State private var batchTagText = ""
    @State private var isBrowsingAllFiles = false
    @State private var isFilterPopoverPresented = false
    @FocusState private var isResultsListFocused: Bool
    @FocusState private var isSearchFieldFocused: Bool

    private var trimmedQuery: String {
        store.searchQueryText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isShowingSearchResults: Bool {
        !trimmedQuery.isEmpty && store.searchResponse != nil
    }

    private var isExplicitFilterActive: Bool {
        store.selectedRootFilterID != nil
            || store.selectedStatusFilter != nil
            || store.selectedSearchScope != .all
            || store.activeSmartCollectionID != nil
    }

    private var activeSecondaryFilterCount: Int {
        (store.selectedSearchScope == .all ? 0 : 1)
            + (store.selectedStatusFilter == nil ? 0 : 1)
    }

    private var selectedSummary: IndexedFileSummary? {
        guard selectedFileIDs.count <= 1 else { return nil }
        return store.summaryForFile(id: primarySelectedID ?? selectedFileIDs.first)
    }

    private var highlightTerms: [String] {
        guard let query = store.searchResponse?.query else { return [] }
        return query.terms + query.phraseTerms
    }

    private var canShowInterpretButton: Bool {
        !trimmedQuery.isEmpty
            && store.preferences.isOnDeviceAIEnabled
            && RuntimeCapabilityChecker.appleFoundationModelsStatus() == .available
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                searchHeaderBar
                if let interpreted = store.interpretedQuery {
                    SearchInterpretedQueryBanner(interpreted: interpreted)
                }
                Divider()
                filterBar
                Divider()
                resultsContent
                if selectedFileIDs.count > 1 {
                    Divider()
                    SearchBatchSelectionBar(
                        selectedCount: selectedFileIDs.count,
                        batchTagText: $batchTagText,
                        onApplyTag: {
                            let tag = batchTagText.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !tag.isEmpty else { return }
                            let ids = Array(selectedFileIDs)
                            batchTagText = ""
                            Task { await store.addTag(tag, toFileIDs: ids) }
                        },
                        onCopyPaths: {
                            let paths = selectedFileIDs.compactMap {
                                store.summaryForFile(id: $0)?.file.path
                            }
                            if !paths.isEmpty {
                                store.copyPathToClipboard(paths.joined(separator: "\n"))
                            }
                        },
                        onClear: { selectedFileIDs.removeAll() }
                    )
                }
            }
            .frame(minWidth: 360)

            if !selectedFileIDs.isEmpty {
                detailPane
            }
        }
        .task(id: searchTaskKey) {
            if !trimmedQuery.isEmpty {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
            }
            await store.runSearch()
        }
        .onChange(of: store.selectedRootFilterID) {
            Task { await store.reloadFiles() }
        }
        .onChange(of: store.selectedStatusFilter) {
            Task { await store.reloadFiles() }
        }
        .onChange(of: selectedFileIDs) { _, updated in
            if updated.count == 1, let onlyID = updated.first {
                primarySelectedID = onlyID
                Task { await store.loadInspection(for: onlyID) }
            } else if updated.isEmpty {
                primarySelectedID = nil
                Task { await store.loadInspection(for: nil) }
            } else {
                primarySelectedID = nil
            }
        }
        .onAppear {
            applyRequestedSelectionIfNeeded()
            if store.searchFocusTrigger > 0 {
                isSearchFieldFocused = true
            }
        }
        .onChange(of: store.requestedSearchSelectionID) {
            applyRequestedSelectionIfNeeded()
        }
        .onChange(of: store.searchFocusTrigger) {
            isSearchFieldFocused = true
        }
        .sheet(isPresented: $isSaveCollectionPresented) {
            SaveSmartCollectionSheet(
                name: $newCollectionName,
                symbolName: $newCollectionSymbol,
                queryPreview: trimmedQuery,
                onSave: {
                    let savedName = newCollectionName
                    let savedSymbol = newCollectionSymbol
                    isSaveCollectionPresented = false
                    Task {
                        await store.saveSmartCollection(
                            name: savedName,
                            rawQuery: trimmedQuery,
                            symbolName: savedSymbol,
                            rootID: store.selectedRootFilterID
                        )
                    }
                },
                onCancel: {
                    isSaveCollectionPresented = false
                }
            )
        }
        .navigationTitle("Search")
    }

    @ViewBuilder
    private var detailPane: some View {
        if selectedFileIDs.count > 1 {
            ContentUnavailableView(
                "\(selectedFileIDs.count) Files Selected",
                systemImage: "square.stack.3d.up",
                description: Text("Use the bottom bar to apply a tag or copy all selected paths.")
            )
            .frame(minWidth: 280, idealWidth: 360)
        } else if let selected = selectedSummary {
            FileDetailPane(
                summary: selected,
                inspection: store.selectedInspection,
                matchedPageNumber: store.matchedPageForFile(id: selected.id),
                highlightTerms: highlightTerms,
                onOpenFile: {
                    store.openFile(path: selected.file.path)
                },
                onQuickLook: {
                    if let error = quickLookService.togglePreview(forPath: selected.file.path) {
                        store.errorMessage = error.userMessage
                    }
                },
                onRevealInFinder: {
                    store.revealInFinder(path: selected.file.path)
                },
                onCopyPath: {
                    store.copyPathToClipboard(selected.file.path)
                },
                onAddTag: { tag, source in
                    await store.addTag(tag, toFileIDs: [selected.id], source: source)
                },
                onRemoveTag: { tag in
                    await store.removeTag(tag, fromFileID: selected.id)
                },
                onClose: {
                    selectedFileIDs.removeAll()
                }
            )
            .frame(minWidth: 300, idealWidth: 380)
        } else {
            ContentUnavailableView(
                "Select a File",
                systemImage: "sidebar.right",
                description: Text(
                    "Choose a file to inspect its tags, cached insights, metadata, and extracted text."
                )
            )
            .frame(minWidth: 280, idealWidth: 360)
        }
    }

    private func applyRequestedSelectionIfNeeded() {
        guard let requestedID = store.requestedSearchSelectionID else { return }
        selectedFileIDs = [requestedID]
        primarySelectedID = requestedID
        store.requestedSearchSelectionID = nil
    }

    private var searchTaskKey: String {
        "\(store.searchQueryText)|\(store.selectedSearchScope.rawValue)|\(store.selectedSortOrder.rawValue)|\(store.selectedRootFilterID?.uuidString ?? "all")"
    }

    private var searchHeaderBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField(
                "Search files, text, or filters like type:pdf…",
                text: $store.searchQueryText
            )
            .textFieldStyle(.plain)
            .focused($isSearchFieldFocused)
            .onSubmit {
                Task { await store.runSearch() }
            }

            if canShowInterpretButton {
                Button {
                    Task { await store.interpretSearchQuery() }
                } label: {
                    if store.isInterpretingQuery {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Interpret", systemImage: "sparkles")
                            .font(.caption)
                    }
                }
                .controlSize(.small)
                .disabled(store.isInterpretingQuery)
                .help("Translate natural language into structured search filters")
            }

            if store.isSearching {
                ProgressView()
                    .controlSize(.small)
            } else if !store.searchQueryText.isEmpty {
                Button {
                    store.searchQueryText = ""
                    store.searchResponse = nil
                    store.activeSmartCollectionID = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear search query")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.background)
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            Picker("Location", selection: $store.selectedRootFilterID) {
                Text("All Locations").tag(UUID?.none)
                ForEach(store.roots) { root in
                    Text(root.displayName).tag(UUID?.some(root.id))
                }
            }
            .frame(maxWidth: 165)

            if isShowingSearchResults {
                Picker("Sort", selection: $store.selectedSortOrder) {
                    ForEach(SearchSortOrder.allCases) { order in
                        Text(order.displayName).tag(order)
                    }
                }
                .frame(maxWidth: 160)
            }

            Button {
                isFilterPopoverPresented.toggle()
            } label: {
                Label(
                    activeSecondaryFilterCount > 0
                        ? "Filters (\(activeSecondaryFilterCount))" : "Filters",
                    systemImage: activeSecondaryFilterCount > 0
                        ? "line.3.horizontal.decrease.circle.fill"
                        : "line.3.horizontal.decrease.circle"
                )
            }
            .controlSize(.small)
            .foregroundStyle(activeSecondaryFilterCount > 0 ? SutraTheme.copperAccent : .primary)
            .popover(isPresented: $isFilterPopoverPresented, arrowEdge: .bottom) {
                SearchFilterPopoverView(
                    scope: $store.selectedSearchScope,
                    statusFilter: $store.selectedStatusFilter
                )
            }

            if isBrowsingAllFiles && trimmedQuery.isEmpty && !isExplicitFilterActive {
                Button("Search Home") {
                    isBrowsingAllFiles = false
                    selectedFileIDs.removeAll()
                }
                .controlSize(.small)
            }

            if !trimmedQuery.isEmpty {
                Button("Save Collection…") {
                    newCollectionName = ""
                    newCollectionSymbol = "folder.badge.magnifyingglass"
                    isSaveCollectionPresented = true
                }
                .controlSize(.small)
            }

            Spacer()

            if isShowingSearchResults || isBrowsingAllFiles || isExplicitFilterActive {
                Text(resultSummaryLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private var resultSummaryLabel: String {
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
    private var resultsContent: some View {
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
}
