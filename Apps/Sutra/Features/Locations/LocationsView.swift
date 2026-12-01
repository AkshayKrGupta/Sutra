import SutraCore
import SwiftUI

struct LocationsView: View {
    let store: SutraAppStore
    @State private var rootPendingRemoval: ScanRoot?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.roots.isEmpty {
                ContentUnavailableView {
                    Label("No Folder Locations", systemImage: "folder.badge.plus")
                } description: {
                    Text(
                        "Choose one or more folders to prepare them for local search. Sutra never scans your whole Mac by default."
                    )
                } actions: {
                    Button("Add Folder…") {
                        Task {
                            await store.chooseAndAddFolder()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                List {
                    ForEach(store.roots) { root in
                        LocationRowView(
                            root: root,
                            isScanning: store.isScanning,
                            onScanNow: {
                                Task {
                                    await store.scanRoot(id: root.id)
                                }
                            },
                            onRemove: {
                                rootPendingRemoval = root
                            }
                        )
                    }
                }
            }
        }
        .navigationTitle("Locations")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    Task {
                        await store.scanAllRoots()
                    }
                } label: {
                    Label("Scan All", systemImage: "arrow.clockwise")
                }
                .disabled(store.roots.isEmpty || store.isScanning)

                Button {
                    Task {
                        await store.chooseAndAddFolder()
                    }
                } label: {
                    Label("Add Folder…", systemImage: "plus")
                }
                .disabled(store.isScanning)
            }
        }
        .alert(
            "Remove Folder Location?",
            isPresented: Binding(
                get: { rootPendingRemoval != nil },
                set: { if !$0 { rootPendingRemoval = nil } }
            ),
            presenting: rootPendingRemoval
        ) { root in
            Button("Remove Location & Index Data", role: .destructive) {
                Task {
                    await store.removeRoot(id: root.id)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { root in
            Text(
                "Removing '\(root.displayName)' stops Sutra from indexing it and clears its stored index entries. Original files on disk are never deleted."
            )
        }
    }
}

private struct LocationRowView: View {
    let root: ScanRoot
    let isScanning: Bool
    let onScanNow: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "folder")
                .font(.title2)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text(root.displayName)
                    .font(.headline)
                Text(root.path)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                HStack(spacing: 12) {
                    Label(
                        statusLabel(for: root.accessStatus),
                        systemImage: statusSymbol(for: root.accessStatus)
                    )
                    .font(.caption)
                    .foregroundStyle(
                        root.accessStatus == .accessible ? Color.secondary : Color.orange
                    )

                    if let lastScanned = root.lastScannedAt {
                        Text(
                            "Last checked \(lastScanned.formatted(date: .abbreviated, time: .shortened))"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            Button("Scan Now", action: onScanNow)
                .disabled(isScanning)

            Button(role: .destructive, action: onRemove) {
                Image(systemName: "trash")
            }
            .help("Remove folder location from Sutra")
            .accessibilityLabel("Remove \(root.displayName)")
        }
        .padding(.vertical, 4)
    }

    private func statusLabel(for status: RootAccessStatus) -> String {
        switch status {
        case .accessible:
            return "Accessible"
        case .permissionDenied:
            return "Permission needed"
        case .missing:
            return "Folder missing"
        case .unmounted:
            return "Volume not mounted"
        }
    }

    private func statusSymbol(for status: RootAccessStatus) -> String {
        switch status {
        case .accessible:
            return "checkmark.circle"
        case .permissionDenied:
            return "exclamationmark.triangle"
        case .missing, .unmounted:
            return "questionmark.folder"
        }
    }
}
