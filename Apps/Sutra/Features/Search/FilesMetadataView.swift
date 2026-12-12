import SutraConfiguration
import SutraCore
import SutraIntelligence
import SwiftUI

struct FilesMetadataView: View {
    @Bindable var store: SutraAppStore
    var onNavigate: (MainSidebarSection) -> Void = { _ in }
    @State var selectedFileIDs: Set<UUID> = []
    @State var primarySelectedID: UUID?
    @State var quickLookService = QuickLookService()
    @State private var isSaveCollectionPresented = false
    @State private var newCollectionName = ""
    @State private var newCollectionSymbol = "folder.badge.magnifyingglass"
    @State private var batchTagText = ""
    @State var isBrowsingAllFiles = false
    @State private var isFilterPopoverPresented = false
    @FocusState var isResultsListFocused: Bool
    @FocusState var isSearchFieldFocused: Bool

    var trimmedQuery: String {
        store.searchQueryText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isShowingSearchResults: Bool {
        !trimmedQuery.isEmpty && store.searchResponse != nil
    }

    var isExplicitFilterActive: Bool {
        store.selectedRootFilterID != nil
            || store.selectedStatusFilter != nil
            || store.selectedSearchScope != .all
            || store.activeSmartCollectionID != nil
    }

    private var activeSecondaryFilterCount: Int {
        (store.selectedSearchScope == .all ? 0 : 1)
            + (store.selectedStatusFilter == nil ? 0 : 1)
    }

    var selectedSummary: IndexedFileSummary? {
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
            .accessibilityHint("Filter by search field or file status")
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
}
