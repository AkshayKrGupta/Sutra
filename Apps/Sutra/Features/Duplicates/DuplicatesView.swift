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
                        "Compare exact SHA-256 byte duplicates separately from perceptual/Vision visual similarity. Visually similar images are never preselected."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    Task { await store.analyzeDuplicates() }
                } label: {
                    Label(
                        store.isAnalyzingDuplicates ? "Analyzing…" : "Scan for Duplicates",
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isAnalyzingDuplicates || store.isPerformingFileOperation)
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
                title: "Exact Groups (SHA-256)",
                value: "\(report.exactGroups.count)",
                subtitle: ByteCountFormatter.string(
                    fromByteCount: exactSavings, countStyle: .file) + " reclaimable",
                tint: .green
            )
            SutraMetricCard(
                title: "Near-Duplicate Images",
                value: "\(report.nearDuplicateGroups.count)",
                subtitle: "dHash + Vision feature print",
                tint: SutraTheme.copperAccent
            )
            SutraMetricCard(
                title: "Visually Similar Images",
                value: "\(report.visuallySimilarGroups.count)",
                subtitle: "Manual review only",
                tint: .secondary
            )
        }
    }

    private func categoryPicker(report: DuplicateAnalysisReport) -> some View {
        HStack(spacing: 12) {
            Picker("Category", selection: $selectedCategory) {
                Text("Exact (\(report.exactGroups.count))")
                    .tag(DuplicateMatchKind.exactDuplicate)
                Text("Near-Duplicates (\(report.nearDuplicateGroups.count))")
                    .tag(DuplicateMatchKind.nearDuplicate)
                Text("Visually Similar (\(report.visuallySimilarGroups.count))")
                    .tag(DuplicateMatchKind.visuallySimilar)
            }
            .pickerStyle(.segmented)

            Spacer()

            if selectedCategory == .exactDuplicate && !report.exactGroups.isEmpty {
                Button("Select Non-Keep Copies") {
                    store.selectNonKeepExactDuplicates()
                }
                .controlSize(.small)
            }

            if !store.selectedDuplicateFileIDs.isEmpty {
                Button("Clear Selection") {
                    store.selectedDuplicateFileIDs.removeAll()
                }
                .controlSize(.small)

                Button("Move \(store.selectedDuplicateFileIDs.count) to Trash…", role: .destructive)
                {
                    isTrashConfirmationPresented = true
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
                .disabled(store.isPerformingFileOperation)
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
                    duplicateGroupCard(group)
                }
            }
        }
    }

    private func duplicateGroupCard(_ group: DuplicateGroup) -> some View {
        SutraSurfaceCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(group.kind.displayTitle)
                        .font(.headline)
                    if let sha = group.sha256 {
                        Text("SHA-256 \(sha.prefix(12))…")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    } else if let score = group.similarityScore {
                        Text("Similarity \(Int((score * 100).rounded()))%")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if group.potentialSavingsBytes > 0 {
                        SutraBadgePill(
                            text: "Save "
                                + ByteCountFormatter.string(
                                    fromByteCount: group.potentialSavingsBytes,
                                    countStyle: .file),
                            tint: .green
                        )
                    }
                }

                Divider()

                ForEach(group.items) { item in
                    HStack(spacing: 10) {
                        Button {
                            store.toggleDuplicateSelection(fileID: item.file.id)
                        } label: {
                            Image(
                                systemName: store.selectedDuplicateFileIDs.contains(item.file.id)
                                    ? "checkmark.square.fill" : "square"
                            )
                            .foregroundStyle(
                                store.selectedDuplicateFileIDs.contains(item.file.id)
                                    ? SutraTheme.copperAccent : .secondary
                            )
                        }
                        .buttonStyle(.plain)

                        DuplicateRowPreview(file: item.file)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.file.filename)
                                    .fontWeight(.medium)
                                if item.isSuggestedKeep && group.kind != .visuallySimilar {
                                    SutraBadgePill(text: "Suggested Keep", tint: .blue)
                                }
                            }
                            Text(item.file.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer()

                        Text(
                            ByteCountFormatter.string(
                                fromByteCount: item.file.sizeBytes, countStyle: .file)
                        )
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                        Button {
                            if let error = quickLookService.togglePreview(forPath: item.file.path) {
                                store.errorMessage = error.userMessage
                            }
                        } label: {
                            Image(systemName: "eye")
                        }
                        .controlSize(.small)
                        .help("Quick Look preview")
                        .accessibilityLabel("Quick Look \(item.file.filename)")

                        Button("Finder") {
                            _ = store.revealInFinder(path: item.file.path)
                        }
                        .controlSize(.small)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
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
                    Task { await store.analyzeDuplicates() }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var journalSection: some View {
        SutraSurfaceCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Recoverable File Operations Journal", systemImage: "trash")
                        .font(.headline)
                    Spacer()
                    Text("\(store.operationJournal.count) entry(s)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if store.operationJournal.isEmpty {
                    Text("No files have been moved to Trash through Sutra yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.operationJournal.prefix(15)) { entry in
                        HStack(spacing: 10) {
                            Image(
                                systemName: entry.operationKind == .moveToTrash
                                    ? "trash" : "arrow.uturn.backward"
                            )
                            .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.filename)
                                    .fontWeight(.medium)
                                Text(entry.sourcePath)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            SutraBadgePill(
                                text: entry.status.rawValue.capitalized,
                                tint: entry.status == .restored
                                    ? .blue
                                    : (entry.status == .completed ? .green : .orange)
                            )
                            if entry.operationKind == .moveToTrash && entry.status == .completed {
                                Button("Restore") {
                                    Task { await store.restoreJournalEntry(entry) }
                                }
                                .controlSize(.small)
                                .disabled(store.isPerformingFileOperation)
                            }
                        }
                        Divider()
                    }
                }
            }
        }
    }
}

private struct DuplicateRowPreview: View {
    let file: IndexedFile

    var body: some View {
        Group {
            if SutraFileTypeClassifier.isImageFile(
                fileExtension: file.fileExtension, uti: file.uti),
                let image = NSImage(contentsOfFile: file.path)
            {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(SutraTheme.hairlineBorder, lineWidth: 1)
                    )
            } else {
                Image(systemName: SearchMatchFormatting.fileSymbolName(for: file))
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }
}
