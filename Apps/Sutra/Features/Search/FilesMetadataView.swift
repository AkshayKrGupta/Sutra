import SutraCore
import SwiftUI

struct FilesMetadataView: View {
    @Bindable var store: SutraAppStore
    @State private var selectedFileID: UUID?

    private var selectedSummary: IndexedFileSummary? {
        store.files.first(where: { $0.id == selectedFileID })
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Picker("Location", selection: $store.selectedRootFilterID) {
                        Text("All Locations").tag(UUID?.none)
                        ForEach(store.roots) { root in
                            Text(root.displayName).tag(UUID?.some(root.id))
                        }
                    }
                    .frame(maxWidth: 220)

                    Picker("Status", selection: $store.selectedStatusFilter) {
                        Text("All Statuses").tag(FileStatus?.none)
                        Text("Active").tag(FileStatus?.some(.active))
                        Text("Missing").tag(FileStatus?.some(.missing))
                        Text("Inaccessible").tag(FileStatus?.some(.inaccessible))
                    }
                    .frame(maxWidth: 160)

                    Spacer()

                    Text("\(store.files.count) shown")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                Divider()

                if store.files.isEmpty {
                    ContentUnavailableView {
                        Label("No Stored File Metadata", systemImage: "doc.text.magnifyingglass")
                    } description: {
                        Text(
                            "Add and scan a folder location to inspect discovered file metadata and extracted text here. Full-text search arrives in M3."
                        )
                    }
                } else {
                    List(store.files, selection: $selectedFileID) { summary in
                        HStack {
                            Image(systemName: symbolName(for: summary.file.status))
                                .foregroundStyle(
                                    summary.file.status == .active
                                        ? Color.secondary : Color.orange
                                )
                            VStack(alignment: .leading, spacing: 2) {
                                Text(summary.file.filename)
                                    .fontWeight(.medium)
                                Text(summary.file.path)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            Text(
                                ByteCountFormatter.string(
                                    fromByteCount: summary.file.sizeBytes,
                                    countStyle: .file
                                )
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        .tag(summary.id)
                    }
                }
            }
            .frame(minWidth: 320)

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
        .onChange(of: store.selectedRootFilterID) {
            Task { await store.reloadFiles() }
        }
        .onChange(of: store.selectedStatusFilter) {
            Task { await store.reloadFiles() }
        }
        .onChange(of: selectedFileID) {
            Task { await store.loadInspection(for: selectedFileID) }
        }
        .navigationTitle("Stored Files")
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
