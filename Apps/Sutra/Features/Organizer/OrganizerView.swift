import Foundation
import SutraCore
import SwiftUI

/// Folder Intelligence / Organizer analysis and non-autonomous proposal surface
/// (`PID/PRODUCT_SPEC.md` section 6.3).
struct OrganizerView: View {
    @Bindable var store: SutraAppStore
    let onNavigate: (MainSidebarSection) -> Void

    @State private var quickLookService = QuickLookService()
    @State private var moveFilterText: String = ""
    @State private var showAllMoves: Bool = false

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
            SutraMetricCard(
                title: "Analyzed Files",
                value: "\(proposal.totalFiles)",
                subtitle: ByteCountFormatter.string(
                    fromByteCount: proposal.totalBytes, countStyle: .file),
                tint: SutraTheme.copperAccent
            )
            SutraMetricCard(
                title: "Proposed Categories",
                value: "\(proposal.suggestedCategories.count)",
                subtitle: proposal.providerDescription
            )
            SutraMetricCard(
                title: "Exact Duplicates Found",
                value: "\(proposal.duplicateFileCount)",
                subtitle: ByteCountFormatter.string(
                    fromByteCount: proposal.duplicateReclaimableBytes, countStyle: .file)
                    + " reclaimable",
                tint: proposal.duplicateFileCount > 0 ? .green : .secondary
            )
        }
    }

    private func categoriesAndTypesSection(_ proposal: FolderOrganizationProposal) -> some View {
        HStack(alignment: .top, spacing: 14) {
            SutraSurfaceCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Suggested Categories", systemImage: "folder")
                            .font(.headline)
                        Spacer()
                        if !moveFilterText.isEmpty {
                            Button("Clear Filter") {
                                moveFilterText = ""
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                        }
                    }
                    Divider()
                    ForEach(proposal.suggestedCategories) { bucket in
                        let isActive =
                            moveFilterText.caseInsensitiveCompare(bucket.category) == .orderedSame
                        Button {
                            moveFilterText = isActive ? "" : bucket.category
                        } label: {
                            HStack {
                                Text(bucket.category)
                                    .foregroundStyle(
                                        isActive ? SutraTheme.copperAccent : Color.primary)
                                Spacer()
                                Text("\(bucket.fileCount) files")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .font(.callout)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            SutraSurfaceCard {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Type Distribution", systemImage: "doc.text.magnifyingglass")
                        .font(.headline)
                    Divider()
                    ForEach(proposal.typeDistribution.prefix(8)) { bucket in
                        let canFilterInSearch =
                            !bucket.extensionName.trimmingCharacters(in: .whitespacesAndNewlines)
                            .isEmpty && bucket.extensionName != "(no ext)"
                        Button {
                            if canFilterInSearch {
                                store.openSearch(query: "type:\(bucket.extensionName)")
                            }
                        } label: {
                            HStack {
                                Text(".\(bucket.extensionName)")
                                    .font(.system(.callout, design: .monospaced))
                                    .foregroundStyle(
                                        canFilterInSearch ? SutraTheme.copperAccent : Color.primary
                                    )
                                Spacer()
                                Text(
                                    "\(bucket.fileCount) • \(ByteCountFormatter.string(fromByteCount: bucket.totalBytes, countStyle: .file))"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!canFilterInSearch)
                        .help(
                            canFilterInSearch
                                ? "Search all .\(bucket.extensionName) files" : bucket.extensionName
                        )
                    }
                }
            }
        }
    }

    private func proposedMovesSection(_ proposal: FolderOrganizationProposal) -> some View {
        let trimmedFilter = moveFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let filteredMoves =
            trimmedFilter.isEmpty
            ? proposal.proposedMoves
            : proposal.proposedMoves.filter { move in
                move.filename.lowercased().contains(trimmedFilter)
                    || move.proposedCategory.lowercased().contains(trimmedFilter)
                    || move.proposedDestinationPath.lowercased().contains(trimmedFilter)
            }
        let displayedMoves = showAllMoves ? filteredMoves : Array(filteredMoves.prefix(40))

        return SutraSurfaceCard {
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

                HStack(spacing: 8) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .foregroundStyle(.secondary)
                    TextField(
                        "Filter by filename, category, or destination…", text: $moveFilterText
                    )
                    .textFieldStyle(.roundedBorder)
                    if filteredMoves.count > 40 {
                        Button(
                            showAllMoves
                                ? "Show First 40"
                                : "Show All (\(filteredMoves.count))"
                        ) {
                            showAllMoves.toggle()
                        }
                        .controlSize(.small)
                    }
                }

                Divider()

                if filteredMoves.isEmpty {
                    Text(
                        trimmedFilter.isEmpty
                            ? "No organization changes suggested."
                            : "No proposed moves match '\(moveFilterText)'."
                    )
                    .foregroundStyle(.secondary)
                } else {
                    ForEach(displayedMoves) { move in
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
                            Button {
                                if let error = quickLookService.togglePreview(
                                    forPath: move.sourcePath)
                                {
                                    store.errorMessage = error.userMessage
                                }
                            } label: {
                                Image(systemName: "eye")
                            }
                            .controlSize(.small)
                            .accessibilityLabel("Quick Look \(move.filename)")

                            Button("Finder") {
                                _ = store.revealInFinder(path: move.sourcePath)
                            }
                            .controlSize(.small)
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
                        Button {
                            if let error = quickLookService.togglePreview(forPath: file.path) {
                                store.errorMessage = error.userMessage
                            }
                        } label: {
                            Image(systemName: "eye")
                        }
                        .controlSize(.small)
                        .accessibilityLabel("Quick Look \(file.filename)")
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
