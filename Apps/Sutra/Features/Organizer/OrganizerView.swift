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
    @State private var isConfirmApplyPresented: Bool = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerCard

                if store.maintenance.lastAppliedMoveBatchID != nil {
                    undoMoveBanner
                }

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
        .sheet(isPresented: $isConfirmApplyPresented) {
            if let proposal = store.organizerProposal {
                let selectedPairs = proposal.proposedMoves
                    .filter { store.maintenance.selectedOrganizerMoveIDs.contains($0.fileID) }
                    .map {
                        (move: $0, destination: store.maintenance.resolvedDestinationPath(for: $0))
                    }
                OrganizerConfirmApplySheet(
                    moves: selectedPairs,
                    isApplying: store.isPerformingFileOperation,
                    onConfirm: { policy in
                        isConfirmApplyPresented = false
                        Task {
                            await store.applySelectedOrganizerMoves(collisionPolicy: policy)
                        }
                    },
                    onCancel: {
                        isConfirmApplyPresented = false
                    }
                )
            }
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

                    if store.organizerProposal != nil {
                        Button {
                            Task {
                                await store.analyzeOrganizerFolder(
                                    rootID: store.selectedOrganizerRootID)
                            }
                        } label: {
                            Label(
                                store.isAnalyzingOrganizer ? "Analyzing…" : "Re-Analyze",
                                systemImage: "arrow.clockwise"
                            )
                        }
                        .controlSize(.small)
                        .disabled(store.isAnalyzingOrganizer || store.roots.isEmpty)
                    }
                }

                if !store.roots.isEmpty {
                    HStack(spacing: 16) {
                        Picker("Target Folder", selection: $store.selectedOrganizerRootID) {
                            Text("All Indexed Folders").tag(UUID?.none)
                            ForEach(store.roots) { root in
                                Text(root.displayName).tag(UUID?.some(root.id))
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: 320)

                        Toggle(
                            "Include already-organized subfolders",
                            isOn: Binding(
                                get: { store.maintenance.flattenAlreadyOrganized },
                                set: { store.maintenance.flattenAlreadyOrganized = $0 }
                            )
                        )
                        .toggleStyle(.checkbox)
                    }
                }
            }
        }
    }

    private var undoMoveBanner: some View {
        SutraSurfaceCard(padding: 12) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .foregroundStyle(SutraTheme.copperAccent)
                Text(
                    "Applied \(store.maintenance.lastAppliedMoveCount) file move(s) to organized folders."
                )
                .font(.callout.weight(.medium))
                Spacer()
                Button("Undo Batch") {
                    Task {
                        await store.undoLastOrganizerMoveBatch()
                    }
                }
                .controlSize(.small)
                .disabled(store.isPerformingFileOperation)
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
                    ForEach(proposal.suggestedCategories.prefix(8)) { bucket in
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
        let grouped = Dictionary(grouping: filteredMoves, by: \.proposedCategory)
        let sortedCategories = grouped.keys.sorted()
        let selectedCount = store.maintenance.selectedOrganizerMoveIDs.count

        return SutraSurfaceCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Proposed Structure Plan", systemImage: "list.bullet.indent")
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
                    "Check individual files or categories, customize destination folder names if desired, and review exact paths before applying."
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

                    Button("Select All") {
                        store.maintenance.selectedOrganizerMoveIDs.formUnion(
                            filteredMoves.map(\.fileID))
                    }
                    .controlSize(.small)
                    .disabled(filteredMoves.isEmpty)

                    Button("Clear") {
                        store.maintenance.selectedOrganizerMoveIDs.removeAll()
                    }
                    .controlSize(.small)
                    .disabled(selectedCount == 0)

                    Button("Apply Selected Moves (\(selectedCount))…") {
                        isConfirmApplyPresented = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(selectedCount == 0 || store.isPerformingFileOperation)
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
                    ForEach(sortedCategories, id: \.self) { category in
                        let categoryMoves = grouped[category] ?? []
                        OrganizerMoveGroupCard(
                            category: category,
                            moves: categoryMoves,
                            initiallyExpanded: sortedCategories.count <= 3,
                            customFolderName: Binding(
                                get: {
                                    store.maintenance.customOrganizerCategoryNames[category]
                                        ?? category
                                },
                                set: {
                                    store.maintenance.customOrganizerCategoryNames[category] = $0
                                }
                            ),
                            selectedIDs: store.maintenance.selectedOrganizerMoveIDs,
                            resolvedDestination: { move in
                                store.maintenance.resolvedDestinationPath(for: move)
                            },
                            onToggleCategory: { selected in
                                store.maintenance.setCategorySelection(category, selected: selected)
                            },
                            onToggleMove: { id in
                                store.maintenance.toggleOrganizerMoveSelection(fileID: id)
                            },
                            onQuickLook: { path in
                                if let error = quickLookService.togglePreview(forPath: path) {
                                    store.errorMessage = error.userMessage
                                }
                            },
                            onRevealInFinder: { path in
                                _ = store.revealInFinder(path: path)
                            }
                        )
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
