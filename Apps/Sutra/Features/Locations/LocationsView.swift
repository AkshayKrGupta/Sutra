import SutraCore
import SwiftUI

struct LocationsView: View {
    let store: SutraAppStore
    @State private var rootPendingRemoval: ScanRoot?
    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.roots.isEmpty {
                ContentUnavailableView {
                    Label("No Folder Locations", systemImage: "folder.badge.plus")
                } description: {
                    Text(
                        "Choose or drop one or more folders here to prepare them for local search. Sutra never scans your whole Mac by default."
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
                            onReauthorize: {
                                Task {
                                    await store.reauthorizeRoot(root)
                                }
                            },
                            onScanNow: {
                                Task {
                                    await store.scanRoot(id: root.id)
                                }
                            },
                            onRevealInFinder: {
                                store.revealInFinder(path: root.path)
                            },
                            onRemove: {
                                rootPendingRemoval = root
                            }
                        )
                    }
                }
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        SutraTheme.copperAccent,
                        style: StrokeStyle(lineWidth: 2, dash: [6])
                    )
                    .background(
                        SutraTheme.copperAccent.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .padding(12)
                    .overlay(alignment: .bottom) {
                        SutraBadgePill(
                            text: "Drop folder to add and scan",
                            symbolName: "folder.badge.plus",
                            tint: SutraTheme.copperAccent
                        )
                        .padding(.bottom, 24)
                    }
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            Task {
                await store.handleDroppedFolderURLs(urls)
            }
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .navigationTitle("Locations")
        .toolbar {
            ToolbarItemGroup {
                if store.isScanning {
                    ProgressView()
                        .controlSize(.small)
                        .help("Scanning folders…")
                }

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
    let onReauthorize: () -> Void
    let onScanNow: () -> Void
    let onRevealInFinder: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "folder.fill")
                .font(.title2)
                .foregroundStyle(
                    root.accessStatus == .accessible ? SutraTheme.copperAccent : Color.orange
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(root.displayName)
                        .font(.headline)

                    SutraBadgePill(
                        text: statusLabel(for: root.accessStatus),
                        symbolName: statusSymbol(for: root.accessStatus),
                        tint: root.accessStatus == .accessible ? .secondary : .orange
                    )
                }

                Text(root.path)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                if let lastScanned = root.lastScannedAt {
                    Text(
                        "Last checked \(lastScanned.formatted(date: .abbreviated, time: .shortened))"
                    )
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                }
            }

            Spacer()

            if root.accessStatus != .accessible {
                Button("Re-grant Access…", action: onReauthorize)
                    .buttonStyle(.borderedProminent)
                    .disabled(isScanning)
            }

            Button(action: onRevealInFinder) {
                Image(systemName: "arrow.up.forward.square")
            }
            .help("Reveal folder in Finder")
            .accessibilityLabel("Reveal \(root.displayName) in Finder")

            Button("Scan Now", action: onScanNow)
                .disabled(isScanning)

            Button(role: .destructive, action: onRemove) {
                Image(systemName: "trash")
            }
            .help("Remove folder location from Sutra")
            .accessibilityLabel("Remove \(root.displayName)")
        }
        .padding(.vertical, 5)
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
