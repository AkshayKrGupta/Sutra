import Foundation
import SutraCore
import SwiftUI

/// Folder Intelligence / Organizer analysis and non-autonomous proposal surface
/// (`PID/PRODUCT_SPEC.md` section 6.3).
struct OrganizerView: View {
    @Bindable var store: SutraAppStore
    let onNavigate: (MainSidebarSection) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerCard

                if let proposal = store.organizerProposal {
                    overviewMetrics(proposal)
                    categoriesAndTypesSection(proposal)
                    proposedMovesSection(proposal)
                    largeFilesSection(proposal)
                } else {
                    emptyPrompt
                }
            }
            .padding(24)
        }
        .navigationTitle("Organizer")
    }

    private var headerCard: some View {
        SutraSurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Label("Folder Organizer", systemImage: "folder.badge.gearshape")
                                .font(.title3.weight(.semibold))
                            SutraBadgePill(
                                text: "Proposal Only — No Files Moved",
                                symbolName: "eye",
                                tint: SutraTheme.copperAccent
                            )
                        }
                        Text(
                            "Analyze folder composition, large files, duplicates, and suggested categories before deciding any cleanup."
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button {
                        Task {
                            await store.analyzeOrganizerFolder(
                                rootID: store.selectedOrganizerRootID)
                        }
                    } label: {
                        Label(
                            store.isAnalyzingOrganizer ? "Analyzing…" : "Analyze Folder",
                            systemImage: "sparkles.rectangle.stack"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isAnalyzingOrganizer || store.roots.isEmpty)
                }

                if !store.roots.isEmpty {
                    Picker("Target Folder", selection: $store.selectedOrganizerRootID) {
                        Text("All Indexed Folders").tag(UUID?.none)
                        ForEach(store.roots) { root in
                            Text(root.displayName).tag(UUID?.some(root.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: 360)
                }
            }
        }
    }

    private func overviewMetrics(_ proposal: FolderOrganizationProposal) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 180), spacing: 12)],
            spacing: 12
        ) {
            metricCard(
                title: "Analyzed Files",
                value: "\(proposal.totalFiles)",
                detail: ByteCountFormatter.string(
                    fromByteCount: proposal.totalBytes, countStyle: .file)
            )
            metricCard(
                title: "Proposed Categories",
                value: "\(proposal.suggestedCategories.count)",
                detail: proposal.providerDescription
            )
            metricCard(
                title: "Exact Duplicates Found",
                value: "\(proposal.duplicateFileCount)",
                detail: ByteCountFormatter.string(
                    fromByteCount: proposal.duplicateReclaimableBytes, countStyle: .file)
                    + " reclaimable"
            )
        }
    }

    private func metricCard(title: String, value: String, detail: String) -> some View {
        SutraSurfaceCard(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(value)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                Text(title)
                    .font(.caption.weight(.medium))
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func categoriesAndTypesSection(_ proposal: FolderOrganizationProposal) -> some View {
        HStack(alignment: .top, spacing: 14) {
            SutraSurfaceCard {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Suggested Categories", systemImage: "folder")
                        .font(.headline)
                    Divider()
                    ForEach(proposal.suggestedCategories) { bucket in
                        HStack {
                            Text(bucket.category)
                            Spacer()
                            Text("\(bucket.fileCount) files")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .font(.callout)
                    }
                }
            }

            SutraSurfaceCard {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Type Distribution", systemImage: "doc.text.magnifyingglass")
                        .font(.headline)
                    Divider()
                    ForEach(proposal.typeDistribution.prefix(8)) { bucket in
                        HStack {
                            Text(".\(bucket.extensionName)")
                                .font(.system(.callout, design: .monospaced))
                            Spacer()
                            Text(
                                "\(bucket.fileCount) • \(ByteCountFormatter.string(fromByteCount: bucket.totalBytes, countStyle: .file))"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        }
                    }
                }
            }
        }
    }

    private func proposedMovesSection(_ proposal: FolderOrganizationProposal) -> some View {
        SutraSurfaceCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Proposed Structure Plan (Read-Only)", systemImage: "list.bullet.indent")
                        .font(.headline)
                    Spacer()
                    if proposal.duplicateFileCount > 0 {
                        Button("Review Duplicates →") {
                            onNavigate(.duplicates)
                        }
                        .controlSize(.small)
                    }
                }

                Text(
                    "These suggested destinations distinguish proposals from applied filesystem changes. Original files remain untouched."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Divider()

                if proposal.proposedMoves.isEmpty {
                    Text("No organization changes suggested.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(proposal.proposedMoves.prefix(40)) { move in
                        HStack(spacing: 10) {
                            Text(move.filename)
                                .fontWeight(.medium)
                            Image(systemName: "arrow.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                            SutraBadgePill(
                                text: move.proposedCategory,
                                tint: SutraTheme.copperAccent
                            )
                            Spacer()
                            Text(move.proposedDestinationPath)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            }
        }
    }

    private func largeFilesSection(_ proposal: FolderOrganizationProposal) -> some View {
        SutraSurfaceCard {
            VStack(alignment: .leading, spacing: 8) {
                Label("Largest Files", systemImage: "externaldrive.badge.timemachine")
                    .font(.headline)
                Divider()
                ForEach(proposal.largeFiles) { file in
                    HStack {
                        Text(file.filename)
                            .fontWeight(.medium)
                        Text(file.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text(
                            ByteCountFormatter.string(
                                fromByteCount: file.sizeBytes, countStyle: .file)
                        )
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        Button("Finder") {
                            _ = store.revealInFinder(path: file.path)
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private var emptyPrompt: some View {
        ContentUnavailableView {
            Label("Analyze a Folder", systemImage: "folder.badge.gearshape")
        } description: {
            Text(
                store.roots.isEmpty
                    ? "Select a folder in Locations first, then analyze its files and organization options here."
                    : "Choose a folder above and click Analyze Folder to preview category distribution, large files, and duplicate savings."
            )
        } actions: {
            if store.roots.isEmpty {
                Button("Go to Locations") {
                    onNavigate(.locations)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("Analyze Folder") {
                    Task {
                        await store.analyzeOrganizerFolder(rootID: store.selectedOrganizerRootID)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}
