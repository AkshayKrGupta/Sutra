import SutraCore
import SwiftUI

struct FilesMetadataView: View {
    @Bindable var store: SutraAppStore
    @State private var selectedFileID: UUID?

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
                Divider()
                resultsContent
            }
            .frame(minWidth: 340)

            if let selected = selectedSummary {
                FileDetailPane(
                    summary: selected,
                    inspection: store.selectedInspection,
                    onRevealInFinder: {
                        store.revealInFinder(path: selected.file.path)
                    }
                )
                .frame(minWidth: 280, idealWidth: 360)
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
        .navigationTitle("Search")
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
                        matchBadge: matchBadgeText(for: hit),
                        symbolName: symbolName(for: hit.file.status)
                    )
                    .tag(hit.file.id)
                }
            }
        } else if store.files.isEmpty {
            ContentUnavailableView {
                Label("No Stored File Metadata", systemImage: "doc.text.magnifyingglass")
            } description: {
                Text(
                    "Add and scan a folder location to search filenames, extracted text, OCR pages, and tags here."
                )
            }
        } else {
            List(store.files, selection: $selectedFileID) { summary in
                FileResultRow(
                    file: summary.file,
                    snippet: nil,
                    matchBadge: nil,
                    symbolName: symbolName(for: summary.file.status)
                )
                .tag(summary.id)
            }
        }
    }

    private func matchBadgeText(for hit: SearchResult) -> String {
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

    private func symbolName(for status: FileStatus) -> String {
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

private struct FileResultRow: View {
    let file: IndexedFile
    let snippet: String?
    let matchBadge: String?
    let symbolName: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbolName)
                .foregroundStyle(file.status == .active ? Color.secondary : Color.orange)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(file.filename)
                        .fontWeight(.medium)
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

            Spacer()

            Text(
                ByteCountFormatter.string(
                    fromByteCount: file.sizeBytes,
                    countStyle: .file
                )
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

private struct FileDetailPane: View {
    let summary: IndexedFileSummary
    let inspection: FileInspectionDetail?
    let onRevealInFinder: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(summary.file.filename)
                            .font(.title3.weight(.semibold))
                        Text(summary.metadata?.localizedKind ?? summary.file.uti)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Reveal in Finder", action: onRevealInFinder)
                }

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
