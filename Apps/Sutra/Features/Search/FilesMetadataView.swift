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
                            "Add and scan a folder location to inspect discovered file metadata here. Full-text search arrives in M3."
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
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(selected.file.filename)
                                    .font(.title3.weight(.semibold))
                                Text(selected.metadata?.localizedKind ?? selected.file.uti)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Reveal in Finder") {
                                store.revealInFinder(path: selected.file.path)
                            }
                        }

                        Divider()

                        metadataRow("Status", selected.file.status.rawValue)
                        metadataRow("Path", selected.file.path, monospaced: true)
                        metadataRow(
                            "Size",
                            ByteCountFormatter.string(
                                fromByteCount: selected.file.sizeBytes,
                                countStyle: .file
                            )
                        )
                        metadataRow("UTI", selected.file.uti, monospaced: true)
                        if let modified = selected.file.modifiedAt {
                            metadataRow(
                                "Modified",
                                modified.formatted(date: .abbreviated, time: .shortened)
                            )
                        }
                        if let created = selected.file.createdAt {
                            metadataRow(
                                "Created",
                                created.formatted(date: .abbreviated, time: .shortened)
                            )
                        }
                        metadataRow(
                            "Revision Token",
                            selected.file.identity.revisionToken,
                            monospaced: true
                        )
                        metadataRow(
                            "System Identity",
                            selected.file.identity.hasPersistentSystemIdentity
                                ? "Volume + Resource ID stored"
                                : "Path-based fallback"
                        )
                        metadataRow("Internal ID", selected.file.id.uuidString, monospaced: true)
                    }
                    .padding(16)
                }
                .frame(minWidth: 260, idealWidth: 320)
            } else {
                ContentUnavailableView(
                    "Select a File",
                    systemImage: "sidebar.right",
                    description: Text("Choose a file to inspect its stored metadata and identity.")
                )
                .frame(minWidth: 260, idealWidth: 320)
            }
        }
        .onChange(of: store.selectedRootFilterID) {
            Task { await store.reloadFiles() }
        }
        .onChange(of: store.selectedStatusFilter) {
            Task { await store.reloadFiles() }
        }
        .navigationTitle("Stored Files")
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
