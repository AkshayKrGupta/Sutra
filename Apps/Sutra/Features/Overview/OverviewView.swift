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
        case .running: "Running"
        case .enabled, .approved: "Enabled"
        case .registered: "Needs Approval"
        case .unavailable: "Fallback Mode"
        case .error: "Unavailable"
        }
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

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12),
                    ],
                    spacing: 12
                ) {
                    summaryMetricCard(
                        title: "Prepared Files",
                        value: "\(store.activeFileCount)",
                        symbol: "doc.text.magnifyingglass",
                        accent: SutraTheme.copperAccent
                    )
                    summaryMetricCard(
                        title: "Folder Locations",
                        value: "\(store.roots.count)",
                        symbol: "folder",
                        accent: .secondary
                    )
                    summaryMetricCard(
                        title: "Extracted Content",
                        value: "\(store.extractedContentCount)",
                        symbol: "text.viewfinder",
                        accent: .secondary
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
                                    text: recent.status.rawValue.capitalized,
                                    tint: recent.status == .completed
                                        ? .green : SutraTheme.copperAccent
                                )
                            }

                            Text(
                                "Discovered \(recent.discoveredCount) files — Added \(recent.addedCount), Updated \(recent.updatedCount), Moved \(recent.movedCount), Missing \(recent.deletedCount)"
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
        .navigationTitle("Overview")
    }

    private func summaryMetricCard(
        title: String,
        value: String,
        symbol: String,
        accent: Color
    ) -> some View {
        SutraSurfaceCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: symbol)
                        .font(.callout)
                        .foregroundStyle(accent)
                    Spacer()
                }
                Text(value)
                    .font(.title.weight(.semibold))
                    .monospacedDigit()
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
