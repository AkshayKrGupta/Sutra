import SutraCore
import SwiftUI

struct OverviewView: View {
    let store: SutraAppStore
    let onNavigate: (MainSidebarSection) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(SutraIdentity.productName)
                        .font(.largeTitle.weight(.semibold))
                    Text(SutraIdentity.tagline)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                GroupBox("Local Index Summary") {
                    Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
                        GridRow {
                            Text("Folder locations")
                                .foregroundStyle(.secondary)
                            Text("\(store.roots.count)")
                                .fontWeight(.medium)
                        }
                        GridRow {
                            Text("Prepared files")
                                .foregroundStyle(.secondary)
                            Text("\(store.activeFileCount)")
                                .fontWeight(.medium)
                        }
                        GridRow {
                            Text("Database location")
                                .foregroundStyle(.secondary)
                            Text(store.storagePaths.databaseFileURL.path(percentEncoded: false))
                                .font(.system(.callout, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }

                GroupBox("Privacy Scope") {
                    Label(
                        "Sutra only reads folders you explicitly add. No full-disk scan occurs, and your original files remain in place.",
                        systemImage: "lock.shield"
                    )
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }

                HStack(spacing: 12) {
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
                        Label("Inspect Metadata", systemImage: "doc.text.magnifyingglass")
                    }
                }

                if let recent = store.recentSessions.first {
                    GroupBox("Latest Activity") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(
                                "Status: \(recent.status.rawValue.capitalized) — Discovered \(recent.discoveredCount) files"
                            )
                            Text(
                                "Added \(recent.addedCount), Updated \(recent.updatedCount), Moved \(recent.movedCount), Missing \(recent.deletedCount)"
                            )
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle("Overview")
    }
}
