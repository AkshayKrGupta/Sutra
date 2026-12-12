import SutraCore
import SutraSearch
import SwiftUI

/// Dedicated grounded Q&A workspace (`M12`) with scope filters, clickable page citations, and source inspector.
struct AskMyFilesView: View {
    @Bindable var store: SutraAppStore
    @Bindable var ask: AskCoordinator
    let onNavigate: (MainSidebarSection) -> Void

    @State private var expandedPassagesTurnIDs: Set<UUID> = []

    private var availableTypeOptions: [String] {
        var seen: Set<String> = []
        var items: [String] = []
        for ext in store.search.topExtensions + ["pdf", "txt", "md", "docx"] {
            let cleaned = ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !cleaned.isEmpty, seen.insert(cleaned).inserted {
                items.append(cleaned)
            }
        }
        return items
    }

    private var starterPrompts: [String] {
        let primaryFolder = store.roots.first?.displayName
        return [
            primaryFolder.map { "Summarize key topics in \($0)" }
                ?? "Summarize key topics across my files",
            "What dates, deadlines, or action items are mentioned?",
            "Find notes or receipts mentioning totals or payments",
        ]
    }

    var body: some View {
        Group {
            if store.roots.isEmpty {
                emptyRootsPrompt
            } else {
                HSplitView {
                    conversationColumn
                        .frame(minWidth: 420)

                    if store.ask.selectedCitation != nil {
                        sourceInspectorColumn
                            .frame(minWidth: 320, idealWidth: 360, maxWidth: 460)
                    }
                }
            }
        }
        .navigationTitle("Ask My Files")
    }

    private var conversationColumn: some View {
        VStack(spacing: 0) {
            scopeHeaderBar
            Divider()

            if store.askTurns.isEmpty {
                emptyConversationPrompt
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            ForEach(store.askTurns) { turn in
                                turnCard(turn)
                                    .id(turn.id)
                            }
                        }
                        .frame(maxWidth: 740, alignment: .leading)
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .onChange(of: store.askTurns.count) { _, _ in
                        if let lastID = store.askTurns.last?.id {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
            }

            Divider()
            composerBar
        }
    }

    private var scopeHeaderBar: some View {
        HStack(spacing: 10) {
            Picker("Folder", selection: $ask.selectedRootID) {
                Text("All Folders").tag(UUID?.none)
                ForEach(store.roots) { root in
                    Text(root.displayName).tag(Optional(root.id))
                }
            }
            .frame(maxWidth: 185)

            if !store.smartCollections.isEmpty {
                Picker("Collection", selection: $ask.selectedCollectionID) {
                    Text("All Collections").tag(UUID?.none)
                    ForEach(store.smartCollections) { collection in
                        Text(collection.name).tag(Optional(collection.id))
                    }
                }
                .frame(maxWidth: 185)
            }

            Menu {
                Button("All File Types") {
                    ask.typeFilterText = ""
                }
                Divider()
                ForEach(availableTypeOptions, id: \.self) { ext in
                    Button(".\(ext)") {
                        ask.typeFilterText = ext
                    }
                }
            } label: {
                Label(
                    ask.typeFilterText.isEmpty
                        ? "All Types"
                        : ".\(ask.typeFilterText.lowercased())",
                    systemImage: "doc"
                )
            }
            .controlSize(.small)
            .accessibilityLabel("Filter by file type")

            Spacer()

            if !store.askTurns.isEmpty {
                Button("Clear Chat") {
                    store.ask.clearHistory()
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.bar)
    }

    private func turnCard(_ turn: AskConversationTurn) -> some View {
        let response = turn.response
        let showPassages = expandedPassagesTurnIDs.contains(turn.id)

        return SutraSurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    Text(turn.question)
                        .font(.headline)
                    Spacer()
                    SutraBadgePill(
                        text: response.usedAppleFoundationModels
                            ? "On-Device AI" : "Local Excerpts",
                        symbolName: response.usedAppleFoundationModels
                            ? "sparkles" : "doc.text.magnifyingglass",
                        tint: response.usedAppleFoundationModels
                            ? SutraTheme.copperAccent : .secondary
                    )
                }

                if response.insufficientEvidence {
                    Label(
                        "Insufficient evidence in the currently scoped excerpts.",
                        systemImage: "info.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }

                Text(response.answerText)
                    .font(.body)
                    .textSelection(.enabled)

                if !response.citations.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Verified Citations")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        FlowTagWrapView(items: response.citations) { citation in
                            citationPill(citation)
                        }
                    }
                }

                if !response.passages.isEmpty {
                    HStack {
                        Button(
                            showPassages
                                ? "Hide Retrieved Passages (\(response.passages.count))"
                                : "Show Retrieved Passages (\(response.passages.count))"
                        ) {
                            if showPassages {
                                expandedPassagesTurnIDs.remove(turn.id)
                            } else {
                                expandedPassagesTurnIDs.insert(turn.id)
                            }
                        }
                        .buttonStyle(.link)
                        .font(.caption)

                        Spacer()

                        Text("\(response.durationMilliseconds) ms")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }

                    if showPassages {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(response.passages) { passage in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(
                                        "\(passage.filename) • \(passage.pageLabel ?? "Page \(passage.pageNumber)")"
                                    )
                                    .font(.caption.weight(.medium))
                                    Text(passage.excerpt)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(4)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    .quaternary.opacity(0.4),
                                    in: RoundedRectangle(cornerRadius: 8)
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    private func citationPill(_ citation: GroundedCitation) -> some View {
        let isSelected = store.ask.selectedCitation?.id == citation.id
        let pageText = citation.pageLabel ?? "Page \(citation.pageNumber)"
        return Button {
            if isSelected {
                store.ask.clearSelectedCitation()
            } else {
                Task { await store.ask.inspectCitation(citation) }
            }
        } label: {
            Label("\(citation.filename) • \(pageText)", systemImage: "doc.text")
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    isSelected
                        ? SutraTheme.copperAccent.opacity(0.22)
                        : Color.secondary.opacity(0.12),
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? SutraTheme.copperAccent : .primary)
        }
        .buttonStyle(.plain)
        .help(citation.quotedSpan)
        .accessibilityHint(
            isSelected ? "Hide cited source inspector" : "Open cited source at cited page"
        )
    }

    private var composerBar: some View {
        HStack(spacing: 10) {
            TextField(
                "Ask a question about your indexed files…",
                text: $ask.questionText
            )
            .textFieldStyle(.roundedBorder)
            .onSubmit {
                Task { await store.submitAskQuestion() }
            }

            Button {
                Task { await store.submitAskQuestion() }
            } label: {
                if store.ask.isAsking {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("Ask", systemImage: "arrow.up.circle.fill")
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(SutraTheme.copperAccent)
            .disabled(
                store.roots.isEmpty
                    || store.ask.isAsking
                    || store.ask.questionText.trimmingCharacters(in: .whitespacesAndNewlines)
                        .isEmpty
            )
        }
        .frame(maxWidth: 740)
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    @ViewBuilder
    private var sourceInspectorColumn: some View {
        if let citation = store.ask.selectedCitation,
            let inspection = store.ask.selectedCitedInspection
        {
            FileDetailPane(
                summary: inspection.summary,
                inspection: inspection,
                matchedPageNumber: citation.pageNumber,
                highlightTerms: store.askTurns.last.map {
                    HybridRetrievalService.extractSearchTerms(from: $0.question)
                } ?? [],
                quotedSpan: citation.quotedSpan,
                onOpenFile: { _ = store.openFile(path: citation.filePath) },
                onQuickLook: { _ = store.openFile(path: citation.filePath) },
                onRevealInFinder: { _ = store.revealInFinder(path: citation.filePath) },
                onCopyPath: { store.copyPathToClipboard(citation.filePath) },
                onAddTag: { tag, source in
                    await store.addTag(tag, toFileIDs: [citation.fileID], source: source)
                    await store.ask.inspectCitation(citation)
                },
                onRemoveTag: { tag in
                    await store.removeTag(tag, fromFileID: citation.fileID)
                    await store.ask.inspectCitation(citation)
                },
                onClose: {
                    store.ask.clearSelectedCitation()
                }
            )
        } else {
            VStack(spacing: 10) {
                ProgressView()
                Text("Loading cited source…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var emptyRootsPrompt: some View {
        ContentUnavailableView {
            Label("No Indexed Folders", systemImage: "folder.badge.questionmark")
        } description: {
            Text("Add and scan a folder in Locations to ask questions over your local files.")
        } actions: {
            Button("Go to Locations") {
                onNavigate(.locations)
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyConversationPrompt: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .font(.system(size: 36))
                    .foregroundStyle(SutraTheme.copperAccent)
                    .accessibilityHidden(true)

                VStack(spacing: 6) {
                    Text("Ask My Files")
                        .font(.title2.weight(.semibold))
                    Text(
                        "Ask questions about your local folders and get answers grounded in page-level excerpts with clickable citations."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Try asking")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(starterPrompts, id: \.self) { prompt in
                        Button {
                            ask.questionText = prompt
                            Task { await store.submitAskQuestion() }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "sparkle.magnifyingglass")
                                    .foregroundStyle(SutraTheme.copperAccent)
                                Text(prompt)
                                    .font(.callout)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(SutraTheme.cardFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(SutraTheme.hairlineBorder, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(store.ask.isAsking)
                        .accessibilityLabel("Ask: \(prompt)")
                    }
                }
                .frame(maxWidth: 480, alignment: .leading)
            }
            .padding(32)
            .frame(maxWidth: .infinity, minHeight: 320, alignment: .center)
        }
    }
}
