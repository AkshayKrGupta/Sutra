import AppKit
import SutraCore
import SwiftUI

/// Duplicate Finder & Visual Similarity review surface (`PID/UI_UX_DESIGN.md` section 7).
///
/// Enforces strict separation between SHA-256 verified exact duplicates, near-duplicates,
/// and visually similar images without ever preselecting visually similar items for deletion.
struct DuplicatesView: View {
    @Bindable var store: SutraAppStore
    let onNavigate: (MainSidebarSection) -> Void

    @State private var selectedCategory: DuplicateMatchKind = .exactDuplicate
    @State private var isTrashConfirmationPresented = false
    @State private var quickLookService = QuickLookService()
    @State private var expandedComparisonGroupIDs: Set<UUID> = []
    @State private var loupeGroup: DuplicateGroup?
    @State private var imageResolutions: [UUID: String] = [:]

    private var resolutionPixelCounts: [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for (id, label) in imageResolutions {
            let parts = label.split(separator: "×").map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            if parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]), w > 0, h > 0 {
                counts[id] = w * h
            }
        }
        return counts
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerCard

                if let report = store.duplicateReport {
                    summaryMetrics(report: report)
                    categoryPicker(report: report)
                    activeCategorySection(report: report)
                } else {
                    emptyAnalysisPrompt
                }

                journalSection
            }
            .padding(24)
        }
        .navigationTitle("Duplicates")
        .sheet(item: $loupeGroup) { group in
            DuplicateImageLoupeSheet(
                group: group,
                recommendedKeepID: store.recommendedKeepFileID(
                    in: group,
                    resolutionHints: resolutionPixelCounts
                ),
                selectedFileIDs: $store.selectedDuplicateFileIDs,
                imageResolutions: imageResolutions,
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
        .safeAreaInset(edge: .bottom) {
            if store.maintenance.lastTrashedBatchID != nil && store.maintenance.lastTrashedCount > 0
            {
                trashUndoToastBanner
            }
        }
        .confirmationDialog(
            "Move \(store.selectedDuplicateFileIDs.count) selected file(s) to macOS Trash?",
            isPresented: $isTrashConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Move to Trash", role: .destructive) {
                Task { await store.moveSelectedDuplicatesToTrash() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Files are moved to macOS Trash (never permanently deleted) and recorded in the Sutra operation journal so they can be restored."
            )
        }
        .alert(
            "File Already Exists at Destination",
            isPresented: Binding(
                get: { store.restoreConflictEntry != nil },
                set: { if !$0 { store.restoreConflictEntry = nil } }
            ),
            presenting: store.restoreConflictEntry
        ) { entry in
            Button("Restore as Copy") {
                Task { await store.restoreJournalEntry(entry, allowCollisionRename: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text(
                "A file already exists where '\(entry.filename)' was located. Restore a separate copy with '(Restored)' added to its filename?"
            )
        }
    }

    private var headerCard: some View {
        SutraSurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Label("Duplicate Finder", systemImage: "square.on.square")
                                .font(.title3.weight(.semibold))
                            SutraBadgePill(
                                text: "Review-First",
                                symbolName: "hand.raised",
                                tint: SutraTheme.copperAccent
                            )
                        }
                        Text(
                            "Compare exact copies separately from near-duplicates and visually similar images. Visually similar images are never preselected."
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if store.duplicateReport != nil {
                        Button {
                            Task {
                                await store.analyzeDuplicates(
                                    rootID: store.selectedDuplicatesRootID)
                            }
                        } label: {
                            Label(
                                store.isAnalyzingDuplicates ? "Analyzing…" : "Re-Scan",
                                systemImage: "arrow.triangle.2.circlepath"
                            )
                        }
                        .controlSize(.small)
                        .disabled(store.isAnalyzingDuplicates || store.isPerformingFileOperation)
                    }
                }

                if !store.roots.isEmpty {
                    Picker("Folder Scope", selection: $store.selectedDuplicatesRootID) {
                        Text("All Indexed Folders").tag(UUID?.none)
                        ForEach(store.roots) { root in
                            Text(root.displayName).tag(UUID?.some(root.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: 320)
                }
            }
        }
    }

    private func summaryMetrics(report: DuplicateAnalysisReport) -> some View {
        let exactSavings = report.exactGroups.reduce(Int64(0)) { $0 + $1.potentialSavingsBytes }
        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 180), spacing: 12)],
            spacing: 12
        ) {
            SutraMetricCard(
                title: "Exact Copies",
                value: "\(report.exactGroups.count)",
                subtitle: ByteCountFormatter.string(
                    fromByteCount: exactSavings, countStyle: .file) + " reclaimable • verified",
                tint: .green
            )
            SutraMetricCard(
                title: "Near-Duplicates",
                value: "\(report.nearDuplicateGroups.count)",
                subtitle: "Visual & size match",
                tint: SutraTheme.copperAccent
            )
            SutraMetricCard(
                title: "Visually Similar",
                value: "\(report.visuallySimilarGroups.count)",
                subtitle: "Manual review only",
                tint: .secondary
            )
        }
    }

    private func categoryPicker(report: DuplicateAnalysisReport) -> some View {
        let canAutoSelectKeep =
            (selectedCategory == .exactDuplicate && !report.exactGroups.isEmpty)
            || (selectedCategory == .nearDuplicate && !report.nearDuplicateGroups.isEmpty)

        return VStack(alignment: .leading, spacing: 10) {
            Picker("Category", selection: $selectedCategory) {
                Text("Exact (\(report.exactGroups.count))")
                    .tag(DuplicateMatchKind.exactDuplicate)
                Text("Near-Duplicates (\(report.nearDuplicateGroups.count))")
                    .tag(DuplicateMatchKind.nearDuplicate)
                Text("Visually Similar (\(report.visuallySimilarGroups.count))")
                    .tag(DuplicateMatchKind.visuallySimilar)
            }
            .pickerStyle(.segmented)

            if canAutoSelectKeep || !store.selectedDuplicateFileIDs.isEmpty {
                HStack(spacing: 10) {
                    if canAutoSelectKeep {
                        Picker("Keep Rule", selection: $store.duplicateKeepRule) {
                            ForEach(DuplicateKeepRule.allCases) { rule in
                                Text(rule.displayName).tag(rule)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 170)

                        Button("Select Non-Keep Copies") {
                            store.selectNonKeepDuplicates(
                                for: selectedCategory,
                                resolutionHints: resolutionPixelCounts
                            )
                        }
                        .controlSize(.small)
                    }

                    Spacer()

                    if !store.selectedDuplicateFileIDs.isEmpty {
                        Button("Clear Selection") {
                            store.selectedDuplicateFileIDs.removeAll()
                        }
                        .controlSize(.small)

                        Button(
                            "Move \(store.selectedDuplicateFileIDs.count) to Trash…",
                            role: .destructive
                        ) {
                            isTrashConfirmationPresented = true
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .controlSize(.small)
                        .disabled(store.isPerformingFileOperation)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func activeCategorySection(report: DuplicateAnalysisReport) -> some View {
        let groups: [DuplicateGroup] =
            switch selectedCategory {
            case .exactDuplicate:
                report.exactGroups
            case .nearDuplicate:
                report.nearDuplicateGroups
            case .visuallySimilar:
                report.visuallySimilarGroups
            }

        if selectedCategory == .visuallySimilar {
            HStack(spacing: 10) {
                Image(systemName: "info.circle")
                    .foregroundStyle(SutraTheme.copperAccent)
                Text(
                    "Visually similar images are grouped by perceptual similarity and Apple Vision features. Similarity is not proof of identity — review every image before moving anything to Trash."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        }

        if groups.isEmpty {
            SutraSurfaceCard {
                Text(
                    "No \(selectedCategory.displayTitle.lowercased()) found across indexed folders."
                )
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 20)
            }
        } else {
            VStack(spacing: 12) {
                ForEach(groups) { group in
                    DuplicateGroupCard(
                        group: group,
                        recommendedKeepID: store.recommendedKeepFileID(
                            in: group,
                            resolutionHints: resolutionPixelCounts
                        ),
                        isComparing: expandedComparisonGroupIDs.contains(group.id),
                        imageResolutions: $imageResolutions,
                        store: store,
                        quickLookService: quickLookService,
                        onToggleCompare: {
                            if expandedComparisonGroupIDs.contains(group.id) {
                                expandedComparisonGroupIDs.remove(group.id)
                            } else {
                                expandedComparisonGroupIDs.insert(group.id)
                            }
                        },
                        onOpenLoupe: { loupeGroup = group }
                    )
                }
            }
        }
    }

    private var trashUndoToastBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "trash")
                .foregroundStyle(.secondary)
            Text("Moved \(store.maintenance.lastTrashedCount) file(s) to Trash")
                .font(.callout.weight(.medium))
            Spacer()
            Button("Undo") {
                Task { await store.undoLastTrashBatch() }
            }
            .buttonStyle(.borderedProminent)
            .tint(SutraTheme.copperAccent)
            .controlSize(.small)
            .disabled(store.isPerformingFileOperation)

            Button {
                store.dismissTrashUndoToast()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Dismiss Trash notification")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(SutraTheme.hairlineBorder, lineWidth: 1)
        )
        .shadow(radius: 6, y: 2)
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    private var emptyAnalysisPrompt: some View {
        ContentUnavailableView {
            Label("Run Duplicate Analysis", systemImage: "square.on.square")
        } description: {
            Text(
                store.roots.isEmpty
                    ? "Add and scan a folder in Locations first, then analyze exact SHA-256 duplicates and visually similar images."
                    : "Click Scan for Duplicates to compare sizes, SHA-256 digests, and Vision image signatures."
            )
        } actions: {
            if store.roots.isEmpty {
                Button("Go to Locations") {
                    onNavigate(.locations)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("Scan for Duplicates") {
                    Task { await store.analyzeDuplicates(rootID: store.selectedDuplicatesRootID) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isAnalyzingDuplicates)
            }
        }
    }

    private var journalSection: some View {
        DuplicateJournalCard(
            entries: store.operationJournal,
            isPerformingOperation: store.isPerformingFileOperation,
            onRestore: { entry in Task { await store.restoreJournalEntry(entry) } },
            onQuickLook: { path in
                if let error = quickLookService.togglePreview(forPath: path) {
                    store.errorMessage = error.userMessage
                }
            },
            onRevealInFinder: { path in _ = store.revealInFinder(path: path) }
        )
    }
}
