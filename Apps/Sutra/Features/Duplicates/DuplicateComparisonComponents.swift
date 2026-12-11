import SutraCore
import SwiftUI

/// Computes per-attribute metadata differences across items inside one duplicate cluster (`M11`).
struct DuplicateMetadataDiff: Equatable {
    let hasResolutionDiff: Bool
    let hasSizeDiff: Bool
    let hasModifiedDiff: Bool
    let hasFolderDiff: Bool

    init(items: [DuplicateFileItem], resolutions: [UUID: String]) {
        let resolvedDims = items.map {
            resolutions[$0.file.id] ?? $0.formattedResolution ?? ""
        }.filter { !$0.isEmpty }
        self.hasResolutionDiff = Set(resolvedDims).count > 1

        self.hasSizeDiff = Set(items.map(\.file.sizeBytes)).count > 1

        let timestamps = items.compactMap {
            $0.file.modifiedAt.map { Int($0.timeIntervalSince1970) }
        }
        self.hasModifiedDiff = Set(timestamps).count > 1

        let parentDirs = items.map {
            URL(fileURLWithPath: $0.file.path).deletingLastPathComponent().path(
                percentEncoded: false)
        }
        self.hasFolderDiff = Set(parentDirs).count > 1
    }

    var summaryBadges: [String] {
        var badges: [String] = []
        if hasResolutionDiff { badges.append("Resolution differs") }
        if hasSizeDiff { badges.append("Size differs") }
        if hasModifiedDiff { badges.append("Date differs") }
        if hasFolderDiff { badges.append("Folder differs") }
        return badges
    }
}

/// Side-by-side comparison cards highlighting resolution, size, date, and folder differences (`M11`).
struct DuplicateSideBySideStrip: View {
    let group: DuplicateGroup
    let recommendedKeepID: UUID?
    let selectedFileIDs: Set<UUID>
    let imageResolutions: [UUID: String]
    let onToggleSelection: (UUID) -> Void
    let onResolutionLoaded: (UUID, String?) -> Void
    let onOpenLoupe: () -> Void

    var body: some View {
        let diff = DuplicateMetadataDiff(items: group.items, resolutions: imageResolutions)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ForEach(diff.summaryBadges, id: \.self) { label in
                    SutraBadgePill(text: label, tint: SutraTheme.copperAccent)
                }
                if diff.summaryBadges.isEmpty {
                    Text("Identical metadata attributes across copies")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    onOpenLoupe()
                } label: {
                    Label("Open Loupe…", systemImage: "magnifyingglass")
                }
                .controlSize(.small)
            }

            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 12) {
                    ForEach(group.items) { item in
                        comparisonCard(for: item, diff: diff)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func comparisonCard(
        for item: DuplicateFileItem, diff: DuplicateMetadataDiff
    ) -> some View {
        let isSelected = selectedFileIDs.contains(item.file.id)
        let isKeep = item.file.id == recommendedKeepID && group.kind != .visuallySimilar
        let resolutionText = imageResolutions[item.file.id] ?? item.formattedResolution
        let folderName = URL(fileURLWithPath: item.file.path).deletingLastPathComponent()
            .lastPathComponent

        return VStack(alignment: .leading, spacing: 6) {
            SutraAsyncThumbnailView(file: item.file, size: 120, cornerRadius: 8) { resolution in
                onResolutionLoaded(item.file.id, resolution)
            }

            HStack(spacing: 4) {
                Text(item.file.filename)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                if isKeep {
                    SutraBadgePill(text: "Keep", tint: .blue)
                }
            }
            .frame(width: 136, alignment: .leading)

            HStack(spacing: 4) {
                diffLabel(
                    ByteCountFormatter.string(
                        fromByteCount: item.file.sizeBytes, countStyle: .file),
                    highlighted: diff.hasSizeDiff
                )
                if let resolutionText {
                    diffLabel(resolutionText, highlighted: diff.hasResolutionDiff)
                }
            }

            diffLabel(folderName, highlighted: diff.hasFolderDiff)

            if let modifiedAt = item.file.modifiedAt {
                diffLabel(
                    modifiedAt.formatted(date: .abbreviated, time: .shortened),
                    highlighted: diff.hasModifiedDiff
                )
            }

            Button {
                onToggleSelection(item.file.id)
            } label: {
                Label(
                    isSelected ? "Marked for Trash" : "Select",
                    systemImage: isSelected ? "checkmark.square.fill" : "square"
                )
                .font(.caption2)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private func diffLabel(_ text: String, highlighted: Bool) -> some View {
        Text(text)
            .font(.caption2)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, highlighted ? 5 : 0)
            .padding(.vertical, highlighted ? 2 : 0)
            .background(
                highlighted ? SutraTheme.copperAccent.opacity(0.14) : Color.clear,
                in: Capsule()
            )
            .foregroundStyle(highlighted ? SutraTheme.copperAccent : .secondary)
    }
}

/// Modal side-by-side image loupe and metadata diff inspector (`M11`).
struct DuplicateImageLoupeSheet: View {
    let group: DuplicateGroup
    let recommendedKeepID: UUID?
    @Binding var selectedFileIDs: Set<UUID>
    let imageResolutions: [UUID: String]
    let onQuickLook: (String) -> Void
    let onRevealInFinder: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var leftID: UUID
    @State private var rightID: UUID
    @State private var zoomScale: CGFloat = 1.0

    init(
        group: DuplicateGroup,
        recommendedKeepID: UUID?,
        selectedFileIDs: Binding<Set<UUID>>,
        imageResolutions: [UUID: String],
        onQuickLook: @escaping (String) -> Void,
        onRevealInFinder: @escaping (String) -> Void
    ) {
        self.group = group
        self.recommendedKeepID = recommendedKeepID
        self._selectedFileIDs = selectedFileIDs
        self.imageResolutions = imageResolutions
        self.onQuickLook = onQuickLook
        self.onRevealInFinder = onRevealInFinder

        let first = group.items.first { $0.file.id == recommendedKeepID } ?? group.items.first
        let second = group.items.first { $0.file.id != first?.file.id } ?? group.items.last
        _leftID = State(initialValue: first?.file.id ?? UUID())
        _rightID = State(initialValue: second?.file.id ?? UUID())
    }

    var body: some View {
        let leftItem = group.items.first { $0.file.id == leftID } ?? group.items.first
        let rightItem = group.items.first { $0.file.id == rightID } ?? group.items.last

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Side-by-Side Image Loupe")
                        .font(.title3.weight(.semibold))
                    Text(group.kind.displayTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Zoom", selection: $zoomScale) {
                    Text("Fit").tag(CGFloat(1.0))
                    Text("150%").tag(CGFloat(1.5))
                    Text("250%").tag(CGFloat(2.5))
                }
                .pickerStyle(.segmented)
                .frame(width: 190)

                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }

            if let leftItem, let rightItem {
                HStack(spacing: 14) {
                    loupePane(title: "Left Copy", selection: $leftID, item: leftItem)
                    loupePane(title: "Right Copy", selection: $rightID, item: rightItem)
                }
                metadataDiffGrid(left: leftItem, right: rightItem)
            }
        }
        .padding(20)
        .frame(minWidth: 820, minHeight: 580)
    }

    private func loupePane(
        title: String,
        selection: Binding<UUID>,
        item: DuplicateFileItem
    ) -> some View {
        let isSelected = selectedFileIDs.contains(item.file.id)
        let isKeep = item.file.id == recommendedKeepID && group.kind != .visuallySimilar

        return SutraSurfaceCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Picker(title, selection: selection) {
                        ForEach(group.items) { candidate in
                            Text(candidate.file.filename).tag(candidate.file.id)
                        }
                    }
                    .labelsHidden()
                    if isKeep {
                        SutraBadgePill(text: "Keep", tint: .blue)
                    }
                    Spacer()
                }

                ScrollView([.horizontal, .vertical]) {
                    SutraAsyncThumbnailView(
                        file: item.file,
                        size: 260 * zoomScale,
                        cornerRadius: 8
                    )
                    .frame(
                        minWidth: 340,
                        minHeight: 260,
                        alignment: .center
                    )
                }
                .frame(height: 260)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 8) {
                    Button {
                        if isSelected {
                            selectedFileIDs.remove(item.file.id)
                        } else {
                            selectedFileIDs.insert(item.file.id)
                        }
                    } label: {
                        Label(
                            isSelected ? "Marked for Trash" : "Mark for Trash",
                            systemImage: isSelected ? "checkmark.square.fill" : "square"
                        )
                    }
                    .controlSize(.small)

                    Spacer()

                    Button {
                        onQuickLook(item.file.path)
                    } label: {
                        Image(systemName: "eye")
                    }
                    .controlSize(.small)
                    .accessibilityLabel("Quick Look \(item.file.filename)")

                    Button("Finder") {
                        onRevealInFinder(item.file.path)
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private func metadataDiffGrid(left: DuplicateFileItem, right: DuplicateFileItem) -> some View {
        let diff = DuplicateMetadataDiff(items: [left, right], resolutions: imageResolutions)
        let leftRes = imageResolutions[left.file.id] ?? left.formattedResolution ?? "Unknown"
        let rightRes = imageResolutions[right.file.id] ?? right.formattedResolution ?? "Unknown"
        let leftFolder = URL(fileURLWithPath: left.file.path).deletingLastPathComponent()
            .path(percentEncoded: false)
        let rightFolder = URL(fileURLWithPath: right.file.path).deletingLastPathComponent()
            .path(percentEncoded: false)
        let leftSize = ByteCountFormatter.string(
            fromByteCount: left.file.sizeBytes, countStyle: .file)
        let rightSize = ByteCountFormatter.string(
            fromByteCount: right.file.sizeBytes, countStyle: .file)
        let leftDate =
            left.file.modifiedAt?.formatted(date: .abbreviated, time: .shortened) ?? "Unknown"
        let rightDate =
            right.file.modifiedAt?.formatted(date: .abbreviated, time: .shortened) ?? "Unknown"

        return SutraSurfaceCard(padding: 12) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                diffRow(
                    "Resolution", left: leftRes, right: rightRes, differs: diff.hasResolutionDiff)
                diffRow("Size", left: leftSize, right: rightSize, differs: diff.hasSizeDiff)
                diffRow("Modified", left: leftDate, right: rightDate, differs: diff.hasModifiedDiff)
                diffRow("Folder", left: leftFolder, right: rightFolder, differs: diff.hasFolderDiff)
            }
        }
    }

    private func diffRow(_ label: String, left: String, right: String, differs: Bool) -> some View {
        GridRow {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(differs ? SutraTheme.copperAccent : .secondary)
                .frame(width: 80, alignment: .leading)
            Text(left)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(differs ? .primary : .secondary)
            Text(right)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(differs ? .primary : .secondary)
        }
    }
}

/// Recoverable Trash & restore journal card rendered at the bottom of `DuplicatesView`.
struct DuplicateJournalCard: View {
    let entries: [FileOperationJournalEntry]
    let isPerformingOperation: Bool
    let onRestore: (FileOperationJournalEntry) -> Void
    let onQuickLook: (String) -> Void
    let onRevealInFinder: (String) -> Void

    var body: some View {
        SutraSurfaceCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Recoverable File Operations Journal", systemImage: "trash")
                        .font(.headline)
                    Spacer()
                    Text("\(entries.count) entry(s)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if entries.isEmpty {
                    Text("No files have been moved to Trash through Sutra yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(entries.prefix(15)) { entry in
                        journalRow(entry)
                        Divider()
                    }
                }
            }
        }
    }

    private func journalRow(_ entry: FileOperationJournalEntry) -> some View {
        HStack(spacing: 10) {
            Image(
                systemName: entry.operationKind == .moveToTrash ? "trash" : "arrow.uturn.backward"
            )
            .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.filename).fontWeight(.medium)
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
                    ? .blue : (entry.status == .completed ? .green : .orange)
            )
            if entry.operationKind == .moveToTrash && entry.status == .completed {
                Button("Restore") { onRestore(entry) }
                    .controlSize(.small)
                    .disabled(isPerformingOperation)
            } else if let activePath = existingJournalPath(for: entry) {
                Button {
                    onQuickLook(activePath)
                } label: {
                    Image(systemName: "eye")
                }
                .controlSize(.small)
                .accessibilityLabel("Quick Look \(entry.filename)")
                Button("Finder") { onRevealInFinder(activePath) }
                    .controlSize(.small)
            }
        }
    }

    private func existingJournalPath(for entry: FileOperationJournalEntry) -> String? {
        let candidate =
            entry.status == .restored
            ? (entry.destinationPath ?? entry.sourcePath)
            : entry.sourcePath
        return FileManager.default.fileExists(atPath: candidate) ? candidate : nil
    }
}
