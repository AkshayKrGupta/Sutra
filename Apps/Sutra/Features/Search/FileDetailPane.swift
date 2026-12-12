import Foundation
import SutraCore
import SwiftUI

/// Detailed inspection pane for a selected indexed file or search hit, including tags,
/// cached on-device insights, and matched-page navigation with styled term highlights.
struct FileDetailPane: View {
    let summary: IndexedFileSummary
    let inspection: FileInspectionDetail?
    var matchedPageNumber: Int?
    var highlightTerms: [String] = []
    var quotedSpan: String?
    let onOpenFile: () -> Void
    let onQuickLook: () -> Void
    let onRevealInFinder: () -> Void
    let onCopyPath: () -> Void
    var onAddTag: ((String, String) async -> Void)?
    var onRemoveTag: ((String) async -> Void)?
    var onClose: (() -> Void)? = nil

    @State private var newTagText: String = ""
    @State private var showAllPages: Bool = false
    @State private var expandedPageIDs: Set<UUID> = []

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    headerSection
                    actionButtonsSection
                    Divider()
                    tagsSection
                    if let insight = inspection?.insight {
                        Divider()
                        insightSection(insight)
                    }
                    Divider()
                    metadataSection
                    if let content = inspection?.content {
                        Divider()
                        extractedContentSection(content)
                    }
                }
                .padding(16)
            }
            .onChange(of: summary.id) { _, _ in
                showAllPages = false
                expandedPageIDs.removeAll()
                newTagText = ""
            }
            .onChange(of: matchedPageNumber) { _, newValue in
                scrollToMatchedPage(newValue, using: proxy)
            }
            .onChange(of: inspection?.pages.count) { _, _ in
                scrollToMatchedPage(matchedPageNumber, using: proxy)
            }
        }
    }

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 10) {
            SutraAsyncThumbnailView(file: summary.file, size: 42, cornerRadius: 8)

            VStack(alignment: .leading, spacing: 3) {
                Text(summary.file.filename)
                    .font(.title3.weight(.semibold))
                Text(summary.metadata?.localizedKind ?? summary.file.uti)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close inspector")
                .accessibilityLabel("Close inspector")
            }
        }
    }

    private var actionButtonsSection: some View {
        HStack(spacing: 8) {
            Button("Open", action: onOpenFile)
                .buttonStyle(.borderedProminent)
            Button("Quick Look", action: onQuickLook)
            Button("Reveal in Finder", action: onRevealInFinder)
            Button("Copy Path", action: onCopyPath)
        }
        .controlSize(.small)
    }

    private var tagsSection: some View {
        let existingTags = inspection?.tags ?? []
        let existingTagNames = Set(existingTags.map { $0.tag.lowercased() })
        let suggested = (inspection?.insight?.suggestedTags ?? []).filter {
            !existingTagNames.contains($0.lowercased())
        }

        return VStack(alignment: .leading, spacing: 8) {
            Text("Tags")
                .font(.headline)

            if existingTags.isEmpty {
                Text("No tags assigned yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                FlowTagWrapView(items: existingTags) { record in
                    existingTagPill(record)
                }
            }

            if onAddTag != nil {
                HStack(spacing: 6) {
                    TextField("Add tag…", text: $newTagText)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout)
                        .onSubmit {
                            submitManualTag()
                        }
                    Button("Add") {
                        submitManualTag()
                    }
                    .controlSize(.small)
                    .disabled(
                        newTagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }

            if !suggested.isEmpty, onAddTag != nil {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Suggested from On-Device Insight")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    FlowTagWrapView(items: suggested.map { SuggestedTagItem(name: $0) }) { item in
                        Button {
                            Task { await onAddTag?(item.name, "ai") }
                        } label: {
                            Label(item.name, systemImage: "plus")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    SutraTheme.copperAccent.opacity(0.14),
                                    in: Capsule()
                                )
                                .foregroundStyle(SutraTheme.copperAccent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add suggested tag \(item.name)")
                    }
                }
            }
        }
    }

    private func existingTagPill(_ record: FileTagRecord) -> some View {
        HStack(spacing: 4) {
            if record.source == "ai" {
                Image(systemName: "sparkles")
                    .font(.caption2)
                    .foregroundStyle(SutraTheme.copperAccent)
            }
            Text("#\(record.tag)")
                .font(.caption.weight(.medium))
            if let onRemoveTag {
                Button {
                    Task { await onRemoveTag(record.tag) }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove tag \(record.tag)")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quaternary.opacity(0.75), in: Capsule())
    }

    private func insightSection(_ insight: FileInsightRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label("On-Device Insight", systemImage: "sparkles")
                    .font(.headline)
                    .foregroundStyle(SutraTheme.copperAccent)
                SutraBadgePill(text: insight.category, tint: SutraTheme.copperAccent)
                Spacer()
                Text(insight.providerKind)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(insight.summary)
                .font(.callout)
                .textSelection(.enabled)
        }
    }

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            metadataRow("Status", summary.file.status.rawValue.capitalized)
            metadataRow("Path", summary.file.path, monospaced: true)
            metadataRow(
                "Size",
                ByteCountFormatter.string(fromByteCount: summary.file.sizeBytes, countStyle: .file)
            )
            if let modified = summary.file.modifiedAt {
                metadataRow("Modified", modified.formatted(date: .abbreviated, time: .shortened))
            }
            if let created = summary.file.createdAt {
                metadataRow("Created", created.formatted(date: .abbreviated, time: .shortened))
            }
            DisclosureGroup("Technical Details") {
                VStack(alignment: .leading, spacing: 8) {
                    metadataRow("UTI", summary.file.uti, monospaced: true)
                    metadataRow("Revision Token", summary.file.identity.revisionToken, monospaced: true)
                    metadataRow(
                        "System Identity",
                        summary.file.identity.hasPersistentSystemIdentity
                            ? "Volume + Resource ID stored" : "Path-based fallback"
                    )
                    metadataRow("Internal ID", summary.file.id.uuidString, monospaced: true)
                }
                .padding(.top, 6)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
        }
    }

    private func extractedContentSection(_ content: FileContentRecord) -> some View {
        let pages = inspection?.pages ?? []
        let displayedPages = showAllPages ? pages : Array(pages.prefix(8))

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Extracted Content")
                    .font(.headline)
                Spacer()
                if pages.count > 8 {
                    Button(showAllPages ? "Show Fewer Pages" : "Show All \(pages.count) Pages") {
                        showAllPages.toggle()
                    }
                    .controlSize(.small)
                    .buttonStyle(.link)
                }
            }
            Text(
                "\(content.status.rawValue.capitalized) • \(content.pageCount) page(s) • \(content.characterCount) characters (\(content.extractorID))"
            )
            .font(.caption)
            .foregroundStyle(.secondary)

            if !content.warnings.isEmpty {
                ForEach(content.warnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            if PDFPageThumbnailLoader.isPDFFile(summary.file) {
                PDFCitedPagePreviewCard(
                    file: summary.file,
                    pageNumber: matchedPageNumber ?? 1,
                    quotedSpan: quotedSpan,
                    onOpenFile: onOpenFile
                )
            }

            ForEach(displayedPages) { page in
                pageCard(page)
                    .id("page-\(page.pageNumber)")
            }
        }
    }

    private func pageCard(_ page: FilePageRecord) -> some View {
        let isMatched = matchedPageNumber == page.pageNumber
        let isExpanded = expandedPageIDs.contains(page.id)
        let isTruncated = page.text.count > 600 && !isExpanded
        let rawText = isTruncated ? String(page.text.prefix(600)) + "…" : page.text

        return GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(page.label ?? "Page \(page.pageNumber)")
                        .font(.caption.weight(.semibold))
                    if isMatched {
                        SutraBadgePill(text: "Match", tint: SutraTheme.copperAccent)
                    }
                    Spacer()
                    Text(pageProvenanceLabel(page))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if page.text.isEmpty {
                    Text("(No readable text on this page)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Text(
                        SnippetHighlightFormatting.attributedPageText(
                            rawText,
                            highlightingTerms: highlightTerms,
                            quotedSpan: isMatched ? quotedSpan : nil
                        )
                    )
                    .font(.callout)
                    .textSelection(.enabled)
                }

                if page.text.count > 600 {
                    Button(isExpanded ? "Show Less" : "Show Full Text (\(page.text.count) chars)") {
                        if isExpanded {
                            expandedPageIDs.remove(page.id)
                        } else {
                            expandedPageIDs.insert(page.id)
                        }
                    }
                    .font(.caption2)
                    .buttonStyle(.link)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isMatched ? SutraTheme.copperAccent : Color.clear,
                    lineWidth: isMatched ? 1.5 : 0
                )
        )
    }

    private func submitManualTag() {
        let trimmed = newTagText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        newTagText = ""
        Task { await onAddTag?(trimmed, "manual") }
    }

    private func scrollToMatchedPage(_ pageNumber: Int?, using proxy: ScrollViewProxy) {
        guard let pageNumber,
            let pages = inspection?.pages,
            pages.contains(where: { $0.pageNumber == pageNumber })
        else { return }
        if !showAllPages,
            let idx = pages.firstIndex(where: { $0.pageNumber == pageNumber }),
            idx >= 8
        {
            showAllPages = true
        }
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo("page-\(pageNumber)", anchor: .top)
        }
    }

    private func pageProvenanceLabel(_ page: FilePageRecord) -> String {
        var parts = [page.sourceKind.rawValue]
        if let level = page.recognitionLevel {
            parts.append("OCR:\(level)")
        }
        if let lang = page.detectedLanguage {
            parts.append(lang)
        }
        return parts.joined(separator: " • ")
    }

    @ViewBuilder
    private func metadataRow(
        _ label: String,
        _ value: String,
        monospaced: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(monospaced ? .system(.caption, design: .monospaced) : .callout)
                .textSelection(.enabled)
        }
    }
}

private struct SuggestedTagItem: Identifiable {
    let name: String
    var id: String { name }
}

struct FlowTagWrapView<Item: Identifiable, Content: View>: View {
    let items: [Item]
    let content: (Item) -> Content

    var body: some View {
        TagFlowLayout(spacing: 6) {
            ForEach(items) { item in
                content(item)
            }
        }
    }
}

private struct TagFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 360
        return arrange(subviews: subviews, maxWidth: maxWidth).totalSize
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let arrangement = arrange(subviews: subviews, maxWidth: bounds.width)
        for (index, origin) in arrangement.origins.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                proposal: .unspecified
            )
        }
    }

    private func arrange(
        subviews: Subviews,
        maxWidth: CGFloat
    ) -> (origins: [CGPoint], totalSize: CGSize) {
        var origins: [CGPoint] = []
        var cursorX: CGFloat = 0
        var cursorY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if cursorX > 0 && cursorX + size.width > maxWidth {
                cursorX = 0
                cursorY += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: cursorX, y: cursorY))
            cursorX += size.width + spacing
            usedWidth = max(usedWidth, cursorX - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (origins, CGSize(width: usedWidth, height: cursorY + rowHeight))
    }
}
