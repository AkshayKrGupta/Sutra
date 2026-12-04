import SutraCore
import SwiftUI

struct FilesMetadataView: View {
    @Bindable var store: SutraAppStore
    var onNavigate: (MainSidebarSection) -> Void = { _ in }
    @State private var selectedFileID: UUID?
    @State private var quickLookService = QuickLookService()
    @FocusState private var isResultsListFocused: Bool

    private var isShowingSearchResults: Bool {
        !store.searchQueryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && store.searchResponse != nil
    }

    private var selectedSummary: IndexedFileSummary? {
        store.summaryForFile(id: selectedFileID)
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                searchHeaderBar
                Divider()
                filterBar
                if store.searchQueryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    SutraOperatorChipRow { insertion in
                        store.searchQueryText = insertion
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.bar.opacity(0.6))
                }
                Divider()
                resultsContent
            }
            .frame(minWidth: 340)

            if let selected = selectedSummary {
                FileDetailPane(
                    summary: selected,
                    inspection: store.selectedInspection,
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
                    }
                )
                .frame(minWidth: 300, idealWidth: 380)
            } else {
                ContentUnavailableView(
                    "Select a File",
                    systemImage: "sidebar.right",
                    description: Text(
                        "Choose a file to inspect its stored metadata, extracted text, and OCR provenance."
                    )
                )
                .frame(minWidth: 280, idealWidth: 360)
            }
        }
        .task(id: searchTaskKey) {
            let trimmed = store.searchQueryText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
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
        .onChange(of: selectedFileID) {
            Task { await store.loadInspection(for: selectedFileID) }
        }
        .onAppear {
            applyRequestedSelectionIfNeeded()
        }
        .onChange(of: store.requestedSearchSelectionID) {
            applyRequestedSelectionIfNeeded()
        }
        .navigationTitle("Search")
    }

    private func applyRequestedSelectionIfNeeded() {
        guard let requestedID = store.requestedSearchSelectionID else { return }
        selectedFileID = requestedID
        store.requestedSearchSelectionID = nil
    }

    private var searchTaskKey: String {
        "\(store.searchQueryText)|\(store.selectedSearchScope.rawValue)|\(store.selectedRootFilterID?.uuidString ?? "all")"
    }

    private var searchHeaderBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField(
                "Search filenames, text, OCR, type:pdf, in:Downloads, after:2026-01-01…",
                text: $store.searchQueryText
            )
            .textFieldStyle(.plain)
            .onSubmit {
                Task { await store.runSearch() }
            }

            if store.isSearching {
                ProgressView()
                    .controlSize(.small)
            } else if !store.searchQueryText.isEmpty {
                Button {
                    store.searchQueryText = ""
                    store.searchResponse = nil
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
        HStack(spacing: 10) {
            Picker("Scope", selection: $store.selectedSearchScope) {
                Text("All Fields").tag(SearchSourceScope.all)
                Text("Filename").tag(SearchSourceScope.filename)
                Text("Content").tag(SearchSourceScope.content)
                Text("OCR Text").tag(SearchSourceScope.ocr)
            }
            .frame(maxWidth: 140)

            Picker("Location", selection: $store.selectedRootFilterID) {
                Text("All Locations").tag(UUID?.none)
                ForEach(store.roots) { root in
                    Text(root.displayName).tag(UUID?.some(root.id))
                }
            }
            .frame(maxWidth: 180)

            if !isShowingSearchResults {
                Picker("Status", selection: $store.selectedStatusFilter) {
                    Text("All Statuses").tag(FileStatus?.none)
                    Text("Active").tag(FileStatus?.some(.active))
                    Text("Missing").tag(FileStatus?.some(.missing))
                    Text("Inaccessible").tag(FileStatus?.some(.inaccessible))
                    Text("Trashed").tag(FileStatus?.some(.trashed))
                }
                .frame(maxWidth: 140)
            }

            Spacer()

            Text(resultSummaryLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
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
                    Text("Try broader keywords or adjust type:, in:, after:, or scope filters.")
                }
            } else {
                List(response.results, selection: $selectedFileID) { hit in
                    FileResultRow(
                        file: hit.file,
                        snippet: hit.snippet,
                        matchBadge: SearchMatchFormatting.matchBadgeText(for: hit),
                        symbolName: SearchMatchFormatting.fileSymbolName(for: hit.file)
                    )
                    .tag(hit.file.id)
                    .contextMenu {
                        fileContextMenu(for: hit.file)
                    }
                }
                .focused($isResultsListFocused)
                .onKeyPress(.space) {
                    handleListQuickLook()
                }
                .onKeyPress(.return) {
                    handleListOpen()
                }
            }
        } else if store.files.isEmpty {
            ContentUnavailableView {
                Label("No Stored File Metadata", systemImage: "doc.text.magnifyingglass")
            } description: {
                Text(
                    "Add and scan a folder location to search filenames, extracted text, OCR pages, and tags here."
                )
            } actions: {
                if store.roots.isEmpty {
                    Button("Go to Locations") {
                        onNavigate(.locations)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        } else {
            VStack(spacing: 0) {
                List(store.files, selection: $selectedFileID) { summary in
                    FileResultRow(
                        file: summary.file,
                        snippet: nil,
                        matchBadge: nil,
                        symbolName: SearchMatchFormatting.fileSymbolName(for: summary.file)
                    )
                    .tag(summary.id)
                    .contextMenu {
                        fileContextMenu(for: summary.file)
                    }
                }
                .focused($isResultsListFocused)
                .onKeyPress(.space) {
                    handleListQuickLook()
                }
                .onKeyPress(.return) {
                    handleListOpen()
                }

                if store.hasMoreFiles {
                    Divider()
                    HStack {
                        Text(
                            store.selectedRootFilterID == nil && store.selectedStatusFilter == nil
                                ? "Showing \(store.files.count) of \(store.activeFileCount) prepared files"
                                : "Showing \(store.files.count) files"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        Spacer()
                        Button(store.isLoadingMoreFiles ? "Loading…" : "Load More") {
                            Task { await store.loadMoreFiles() }
                        }
                        .controlSize(.small)
                        .disabled(store.isLoadingMoreFiles)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.bar)
                }
            }
        }
    }

    @ViewBuilder
    private func fileContextMenu(for file: IndexedFile) -> some View {
        Button("Open") {
            _ = store.openFile(path: file.path)
        }
        Button("Quick Look") {
            if let error = quickLookService.togglePreview(forPath: file.path) {
                store.errorMessage = error.userMessage
            }
        }
        Button("Reveal in Finder") {
            _ = store.revealInFinder(path: file.path)
        }
        Divider()
        Button("Copy Path") {
            store.copyPathToClipboard(file.path)
        }
    }

    private func handleListQuickLook() -> KeyPress.Result {
        guard isResultsListFocused, let selected = selectedSummary else {
            return .ignored
        }
        if let error = quickLookService.togglePreview(forPath: selected.file.path) {
            store.errorMessage = error.userMessage
        }
        return .handled
    }

    private func handleListOpen() -> KeyPress.Result {
        guard isResultsListFocused, let selected = selectedSummary else {
            return .ignored
        }
        _ = store.openFile(path: selected.file.path)
        return .handled
    }
}

private struct FileDetailPane: View {
    let summary: IndexedFileSummary
    let inspection: FileInspectionDetail?
    let onOpenFile: () -> Void
    let onQuickLook: () -> Void
    let onRevealInFinder: () -> Void
    let onCopyPath: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: SearchMatchFormatting.fileSymbolName(for: summary.file))
                        .font(.title2)
                        .foregroundStyle(SutraTheme.copperAccent)
                        .frame(width: 28)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(summary.file.filename)
                            .font(.title3.weight(.semibold))
                        Text(summary.metadata?.localizedKind ?? summary.file.uti)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    Button("Open", action: onOpenFile)
                        .buttonStyle(.borderedProminent)
                    Button("Quick Look", action: onQuickLook)
                    Button("Reveal in Finder", action: onRevealInFinder)
                    Button("Copy Path", action: onCopyPath)
                }
                .controlSize(.small)

                Divider()

                metadataRow("Status", summary.file.status.rawValue)
                metadataRow("Path", summary.file.path, monospaced: true)
                metadataRow(
                    "Size",
                    ByteCountFormatter.string(
                        fromByteCount: summary.file.sizeBytes,
                        countStyle: .file
                    )
                )
                metadataRow("UTI", summary.file.uti, monospaced: true)
                if let modified = summary.file.modifiedAt {
                    metadataRow(
                        "Modified",
                        modified.formatted(date: .abbreviated, time: .shortened)
                    )
                }
                if let created = summary.file.createdAt {
                    metadataRow(
                        "Created",
                        created.formatted(date: .abbreviated, time: .shortened)
                    )
                }
                metadataRow(
                    "Revision Token",
                    summary.file.identity.revisionToken,
                    monospaced: true
                )
                metadataRow(
                    "System Identity",
                    summary.file.identity.hasPersistentSystemIdentity
                        ? "Volume + Resource ID stored"
                        : "Path-based fallback"
                )
                metadataRow("Internal ID", summary.file.id.uuidString, monospaced: true)

                if let content = inspection?.content {
                    Divider()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Extracted Content")
                            .font(.headline)
                        Text(
                            "\(content.status.rawValue.capitalized) • \(content.pageCount) page(s) • \(content.characterCount) characters (\(content.extractorID))"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        if !content.warnings.isEmpty {
                            ForEach(content.warnings, id: \.self) { warning in
                                Label(warning, systemImage: "exclamationmark.triangle")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }

                        if let pages = inspection?.pages, !pages.isEmpty {
                            ForEach(pages.prefix(8)) { page in
                                GroupBox {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(page.label ?? "Page \(page.pageNumber)")
                                                .font(.caption.weight(.semibold))
                                            Spacer()
                                            Text(pageProvenanceLabel(page))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(
                                            page.text.isEmpty
                                                ? "(No readable text on this page)"
                                                : String(page.text.prefix(600))
                                        )
                                        .font(.callout)
                                        .textSelection(.enabled)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private func pageProvenanceLabel(_ page: FilePageRecord) -> String {
        var parts = [page.sourceKind.rawValue]
        if let level = page.recognitionLevel {
            parts.append("OCR:\(level)")
        }
        if let lang = page.detectedLanguage {
            parts.append(lang)
        }
        return parts.joined(separator: " • ")
    }

    @ViewBuilder
    private func metadataRow(
        _ label: String, _ value: String, monospaced: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(monospaced ? .system(.caption, design: .monospaced) : .callout)
                .textSelection(.enabled)
        }
    }
}
