import Foundation
import SutraCore
import SutraSimilarity
import SwiftUI

/// Renders a single exact or visually similar duplicate group with comparison strip, Keep badge, and item actions.
struct DuplicateGroupCard: View {
    let group: DuplicateGroup
    let recommendedKeepID: UUID?
    let isComparing: Bool
    @Binding var imageResolutions: [UUID: String]
    let store: SutraAppStore
    let quickLookService: QuickLookService
    let onToggleCompare: () -> Void
    let onOpenLoupe: () -> Void

    var body: some View {
        let hasImages = group.items.contains {
            SutraFileTypeClassifier.isImageFile(
                fileExtension: $0.file.fileExtension, uti: $0.file.uti)
        }

        return SutraSurfaceCard(padding: 14) {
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
                    if hasImages && group.items.count >= 2 {
                        Button(isComparing ? "Hide Compare" : "Compare Side-by-Side") {
                            onToggleCompare()
                        }
                        .controlSize(.small)

                        Button("Loupe…") {
                            onOpenLoupe()
                        }
                        .controlSize(.small)
                    }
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

                if isComparing {
                    DuplicateSideBySideStrip(
                        group: group,
                        recommendedKeepID: recommendedKeepID,
                        selectedFileIDs: store.selectedDuplicateFileIDs,
                        imageResolutions: imageResolutions,
                        onToggleSelection: { store.toggleDuplicateSelection(fileID: $0) },
                        onResolutionLoaded: { id, resolution in
                            if let resolution {
                                imageResolutions[id] = resolution
                            }
                        },
                        onOpenLoupe: onOpenLoupe
                    )
                }

                Divider()

                ForEach(group.items) { item in
                    let isSelected = store.selectedDuplicateFileIDs.contains(item.file.id)
                    let isSuggestedKeep =
                        item.file.id == recommendedKeepID && group.kind != .visuallySimilar
                    HStack(spacing: 10) {
                        Button {
                            store.toggleDuplicateSelection(fileID: item.file.id)
                        } label: {
                            Image(
                                systemName: isSelected ? "checkmark.square.fill" : "square"
                            )
                            .foregroundStyle(isSelected ? SutraTheme.copperAccent : .secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(
                            isSelected
                                ? "Deselect \(item.file.filename)"
                                : "Select \(item.file.filename) for Trash"
                        )

                        SutraAsyncThumbnailView(file: item.file, size: 34, cornerRadius: 6) {
                            resolution in
                            if let resolution {
                                imageResolutions[item.file.id] = resolution
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.file.filename)
                                    .fontWeight(.medium)
                                if isSuggestedKeep {
                                    SutraBadgePill(text: "Suggested Keep", tint: .blue)
                                }
                                if let resolution =
                                    imageResolutions[item.file.id] ?? item.formattedResolution
                                {
                                    Text(resolution)
                                        .font(.caption2)
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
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
}
