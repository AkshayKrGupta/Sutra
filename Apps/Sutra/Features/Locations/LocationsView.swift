import SutraCore
import SwiftUI

struct LocationsView: View {
    let store: SutraAppStore
    @State private var rootPendingRemoval: ScanRoot?
    @State private var rootEditingExclusions: ScanRoot?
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
                            metrics: store.rootMetricsByID[root.id],
                            isScanning: store.isScanning,
                            onReauthorize: {
                                Task {
                                    await store.reauthorizeRoot(root)
                                }
                            },
                            onEditExclusions: {
                                rootEditingExclusions = root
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
        .sheet(item: $rootEditingExclusions) { root in
            RootExclusionsSheet(
                root: root,
                onSave: { patterns in
                    rootEditingExclusions = nil
                    Task {
                        await store.updateExclusionPatterns(rootID: root.id, patterns: patterns)
                    }
                },
                onCancel: {
                    rootEditingExclusions = nil
                }
            )
        }
    }
}

private struct LocationRowView: View {
    let root: ScanRoot
    let metrics: RootMetricsSummary?
    let isScanning: Bool
    let onReauthorize: () -> Void
    let onEditExclusions: () -> Void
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

                    if !root.exclusionPatterns.isEmpty {
                        SutraBadgePill(
                            text: "\(root.exclusionPatterns.count) excluded",
                            symbolName: "eye.slash",
                            tint: .secondary
                        )
                    }

                    if let metrics, metrics.isPreparing {
                        SutraBadgePill(
                            text: "Preparing \(metrics.pendingJobCount)…",
                            symbolName: "arrow.trianglehead.2.clockwise",
                            tint: SutraTheme.copperAccent
                        )
                    }
                }

                Text(root.path)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                HStack(spacing: 10) {
                    if let metrics {
                        Text(
                            "\(metrics.activeFileCount) files • \(ByteCountFormatter.string(fromByteCount: metrics.totalBytes, countStyle: .file)) • \(metrics.coveragePercent)% extracted"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    if let lastScanned = root.lastScannedAt {
                        Text(
                            "Last checked \(lastScanned.formatted(date: .abbreviated, time: .shortened))"
                        )
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    }
                }
            }

            Spacer()

            if root.accessStatus != .accessible {
                Button("Re-grant Access…", action: onReauthorize)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isScanning)
            }

            Button("Exclusions…", action: onEditExclusions)
                .controlSize(.small)
                .disabled(isScanning)

            Button("Scan Now", action: onScanNow)
                .controlSize(.small)
                .disabled(isScanning)

            Menu {
                Button("Reveal in Finder", action: onRevealInFinder)
                Divider()
                Button("Remove Location…", role: .destructive, action: onRemove)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("More location actions")
            .accessibilityLabel("More actions for \(root.displayName)")
        }
        .padding(.vertical, 5)
        .contextMenu {
            Button("Scan Now", action: onScanNow)
                .disabled(isScanning)
            Button("Exclusions…", action: onEditExclusions)
                .disabled(isScanning)
            Button("Reveal in Finder", action: onRevealInFinder)
            Divider()
            Button("Remove Location…", role: .destructive, action: onRemove)
        }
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
