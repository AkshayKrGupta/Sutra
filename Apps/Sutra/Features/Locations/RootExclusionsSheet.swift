import SutraCore
import SutraFileSystem
import SwiftUI

/// Modal editor for inspecting, adding, resetting, and saving per-root exclusion patterns.
struct RootExclusionsSheet: View {
    let root: ScanRoot
    let onSave: ([String]) -> Void
    let onCancel: () -> Void

    @State private var draftPatterns: [String]
    @State private var newPatternText: String = ""
    @State private var previewIgnoredCount: Int = 0
    @State private var previewSamples: [String] = []
    @State private var isPreviewLoading: Bool = false

    init(
        root: ScanRoot,
        onSave: @escaping ([String]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.root = root
        self.onSave = onSave
        self.onCancel = onCancel
        _draftPatterns = State(initialValue: root.exclusionPatterns)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Excluded Patterns — \(root.displayName)")
                .font(.headline)

            Text(
                "Matching folders and files are skipped during full scans and live FSEvents monitoring, and newly matched items are removed from the index."
            )
            .font(.caption)
            .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                TextField("e.g. node_modules, *.tmp, build/*", text: $newPatternText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addDraftPattern)
                Button("Add", action: addDraftPattern)
                    .disabled(
                        newPatternText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if draftPatterns.isEmpty {
                Text("No exclusion patterns configured.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(draftPatterns, id: \.self) { pattern in
                            HStack {
                                Text(pattern)
                                    .font(.system(.callout, design: .monospaced))
                                Spacer()
                                Button {
                                    draftPatterns.removeAll { $0 == pattern }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove pattern \(pattern)")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                .quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
                .frame(maxHeight: 170)
            }

            HStack {
                if isPreviewLoading {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Counting matching items…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    SutraBadgePill(
                        text: "\(previewIgnoredCount) matching item(s) on disk",
                        symbolName: "eye.slash",
                        tint: SutraTheme.copperAccent
                    )
                }
                Spacer()
                Button("Reset Defaults") {
                    draftPatterns = ScanRootExclusionMatcher.defaultPatterns
                }
                .controlSize(.small)
            }

            if !isPreviewLoading, !previewSamples.isEmpty {
                Text("Matches: \(previewSamples.joined(separator: ", "))")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                Button("Save Exclusions") {
                    onSave(ScanRootExclusionMatcher.normalizePatterns(draftPatterns))
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 440)
        .task(id: draftPatterns) {
            isPreviewLoading = true
            let rootPath = root.path
            let patterns = draftPatterns
            let preview = await Task.detached(priority: .utility) {
                FolderScanService.previewExcludedPaths(rootPath: rootPath, patterns: patterns)
            }.value
            guard !Task.isCancelled else { return }
            previewIgnoredCount = preview.matchedCount
            previewSamples = preview.sampleRelativePaths
            isPreviewLoading = false
        }
    }

    private func addDraftPattern() {
        let updated = ScanRootExclusionMatcher.normalizePatterns(draftPatterns + [newPatternText])
        draftPatterns = updated
        newPatternText = ""
    }
}
