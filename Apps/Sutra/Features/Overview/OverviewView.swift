import AppKit
import SutraCore
import SutraIPC
import SwiftUI

struct OverviewView: View {
    let store: SutraAppStore
    let onNavigate: (MainSidebarSection) -> Void
    let onOpenSearchOverlay: () -> Void

    private var helperBadgeLabel: String {
        switch store.helperStatus.state {
        case .running:
            return store.indexingProgress.isVisible && !store.indexingProgress.isPaused
                ? "Preparing Files"
                : "Running"
        case .enabled, .approved: return "Enabled"
        case .registered: return "Needs Approval"
        case .unavailable: return "Fallback Mode"
        case .error: return "Unavailable"
        }
    }

    private var extractedReadinessSubtitle: String? {
        guard store.activeFileCount > 0 else { return nil }
        if store.pendingJobCount > 0 {
            return "\(store.pendingJobCount) waiting for text & OCR"
        }
        let percent = Int(
            (Double(store.extractedContentCount) / Double(store.activeFileCount) * 100.0).rounded()
        )
        return "\(min(100, percent))% text & OCR ready"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center, spacing: 16) {
                    SutraWordmarkView(style: .hero)
                    Spacer()
                    if let shortcut = store.preferences.searchShortcut {
                        Button {
                            onOpenSearchOverlay()
                        } label: {
                            Label(
                                "Quick Search (\(shortcut.displayString))",
                                systemImage: "magnifyingglass")
                        }
                        .controlSize(.regular)
                    }
                }

                preparationStatusCard

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12),
                    ],
                    spacing: 12
                ) {
                    SutraMetricCard(
                        title: "Prepared Files",
                        value: "\(store.activeFileCount)",
                        symbolName: "doc.text.magnifyingglass",
                        tint: SutraTheme.copperAccent
                    )
                    SutraMetricCard(
                        title: "Folder Locations",
                        value: "\(store.roots.count)",
                        symbolName: "folder",
                        tint: .secondary
                    )
                    SutraMetricCard(
                        title: "Extracted Content",
                        value: "\(store.extractedContentCount)",
                        subtitle: extractedReadinessSubtitle,
                        symbolName: "text.viewfinder",
                        tint: store.pendingJobCount > 0 ? SutraTheme.copperAccent : .secondary
                    )
                }

                HStack(spacing: 10) {
                    Button {
                        Task {
                            await store.chooseAndAddFolder()
                        }
                    } label: {
                        Label("Add Folder…", systemImage: "folder.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isScanning)

                    Button {
                        onNavigate(.locations)
                    } label: {
                        Label("Manage Locations", systemImage: "externaldrive")
                    }

                    Button {
                        onNavigate(.search)
                    } label: {
                        Label("Search & Inspect", systemImage: "magnifyingglass")
                    }

                    if !store.roots.isEmpty {
                        Button {
                            Task {
                                await store.scanAllRoots()
                            }
                        } label: {
                            Label(
                                store.isScanning ? "Scanning…" : "Scan All",
                                systemImage: "arrow.clockwise"
                            )
                        }
                        .disabled(store.isScanning)
                    }
                }

                SutraSurfaceCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("Privacy & Local Storage", systemImage: "lock.shield")
                                .font(.headline)
                            Spacer()
                            SutraBadgePill(
                                text: "Offline-Only",
                                symbolName: "checkmark.shield",
                                tint: .green
                            )
                        }

                        Text(
                            "Sutra only reads folders you explicitly add. No cloud uploads, external AI APIs, or telemetry occur, and your original files stay in place."
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)

                        Divider()

                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Label("Background Helper", systemImage: "bolt.shield")
                                    .font(.caption.weight(.medium))
                                Text(store.helperStatus.statusSummary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if store.helperStatus.requiresSystemSettingsApproval {
                                Button("Open Login Items…") {
                                    store.openLoginItemsSettings()
                                }
                                .controlSize(.small)
                            }
                            SutraBadgePill(
                                text: helperBadgeLabel,
                                tint: store.helperStatus.state == .running
                                    ? .green
                                    : (store.helperStatus.requiresSystemSettingsApproval
                                        ? .orange : .secondary)
                            )
                        }

                        Divider()

                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Local Database")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(store.storagePaths.databaseFileURL.path(percentEncoded: false))
                                    .font(.system(.caption, design: .monospaced))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                            }
                            Spacer()
                            Button("Copy Path") {
                                store.copyPathToClipboard(
                                    store.storagePaths.databaseFileURL.path(percentEncoded: false)
                                )
                            }
                            .controlSize(.small)

                            Button("Show in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([
                                    store.storagePaths.databaseFileURL
                                ])
                            }
                            .controlSize(.small)
                        }
                    }
                }

                if let recent = store.recentSessions.first {
                    SutraSurfaceCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label("Latest Scan Activity", systemImage: "clock.arrow.circlepath")
                                    .font(.headline)
                                Spacer()
                                SutraBadgePill(
                                    text: recent.status == .running
                                        ? "In Progress" : recent.status.rawValue.capitalized,
                                    tint: recent.status == .completed
                                        ? .green : SutraTheme.copperAccent
                                )
                            }

                            Text(
                                recent.status == .running
                                    ? "Scanning folder contents and queueing new or modified files…"
                                    : "Discovered \(recent.discoveredCount) files — Added \(recent.addedCount), Updated \(recent.updatedCount), Moved \(recent.movedCount), Missing \(recent.deletedCount)"
                            )
                            .font(.callout)
                            .foregroundStyle(.secondary)

                            HStack {
                                Text(
                                    "Started \(recent.startedAt.formatted(date: .abbreviated, time: .shortened))"
                                )
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                Spacer()
                                Button("View Activity") {
                                    onNavigate(.activity)
                                }
                                .buttonStyle(.link)
                                .font(.caption)
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .dropDestination(for: URL.self) { urls, _ in
            Task {
                await store.handleDroppedFolderURLs(urls)
            }
            return true
        }
        .navigationTitle("Overview")
    }

    @ViewBuilder
    private var preparationStatusCard: some View {
        let progress = store.indexingProgress
        if progress.phase != .idle {
            SutraSurfaceCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        if progress.phase == .discovering {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: phaseSymbol(for: progress.phase))
                                .foregroundStyle(phaseTint(for: progress.phase))
                        }

                        Text(phaseTitle(for: progress))
                            .font(.headline)

                        Spacer()

                        if progress.phase == .preparing || progress.phase == .discovering {
                            Button("Pause") {
                                Task { await store.setIndexingPaused(true) }
                            }
                            .controlSize(.small)
                        } else if progress.phase == .paused {
                            Button("Resume") {
                                Task { await store.setIndexingPaused(false) }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }

                        Button("View Activity") {
                            onNavigate(.activity)
                        }
                        .controlSize(.small)
                    }

                    if progress.totalCount > 0
                        && (progress.phase == .preparing || progress.phase == .paused)
                    {
                        ProgressView(value: progress.fractionCompleted)
                            .tint(progress.phase == .paused ? .secondary : SutraTheme.copperAccent)
                    }

                    Text(progress.detailLine)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        } else if !store.roots.isEmpty {
            SutraSurfaceCard(padding: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(
                        store.activeFileCount == 0
                            ? "Folders added — click Scan All to prepare files for search."
                            : "All \(store.activeFileCount) files across \(store.roots.count) location(s) are prepared and ready."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    Spacer()
                    if let lastChecked = store.recentSessions.first?.finishedAt {
                        Text("Updated \(lastChecked.formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private func phaseSymbol(for phase: IndexingProgressState.Phase) -> String {
        switch phase {
        case .idle: "checkmark.circle.fill"
        case .discovering: "folder.badge.gearshape"
        case .preparing: "sparkles"
        case .paused: "pause.circle.fill"
        case .attention: "exclamationmark.triangle.fill"
        }
    }

    private func phaseTint(for phase: IndexingProgressState.Phase) -> Color {
        switch phase {
        case .idle: .green
        case .discovering, .preparing: SutraTheme.copperAccent
        case .paused: .secondary
        case .attention: .orange
        }
    }

    private func phaseTitle(for progress: IndexingProgressState) -> String {
        switch progress.phase {
        case .idle:
            return "Ready"
        case .discovering:
            return progress.statusLine
        case .preparing:
            let pct = Int((progress.fractionCompleted * 100.0).rounded())
            return "\(progress.statusLine) (\(pct)%)"
        case .paused:
            return progress.statusLine
        case .attention:
            return "\(progress.failedCount) file(s) need attention"
        }
    }
}
