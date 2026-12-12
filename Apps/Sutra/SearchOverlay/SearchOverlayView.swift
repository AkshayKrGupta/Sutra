import AppKit
import SutraConfiguration
import SutraCore
import SutraSearch
import SwiftUI

/// Live, keyboard-first search, command, and quick-action UI hosted inside `SearchOverlayController`.
struct SearchOverlayView: View {
    @Bindable var state: SearchOverlayState
    let focusRequestToken: Int
    let shortcutHint: String?
    let appearanceMode: AppAppearanceMode
    let onDismiss: () -> Void
    let onAction: (OverlayFileAction, SearchResult) -> Void
    let onExecuteCommand: (OverlayCommandItem.Kind) -> Void
    let onOpenLocations: () -> Void
    let onOpenCitation: (GroundedCitation) -> Void
    let onContinueAsk: (String, AskAnswerResponse?) -> Void

    @FocusState private var focusedRegion: FocusRegion?

    private enum FocusRegion: Hashable {
        case searchField
        case resultsList
    }

    private var overlayWidth: CGFloat {
        (state.isInspectorPresented && state.mode == .fileSearch && state.selectedResult != nil)
            ? 920 : 680
    }

    private var highlightTerms: [String] {
        (try? SearchQueryParser.parse(state.trimmedQuery).terms) ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            searchInputBar
            Divider()
            bodyContent
            footerBar
        }
        .frame(width: overlayWidth)
        .background(.ultraThickMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(SutraTheme.hairlineBorder, lineWidth: 1)
        )
        .preferredColorScheme(appearanceMode.swiftUIColorScheme)
        .onChange(of: focusRequestToken) {
            focusedRegion = .searchField
        }
        .onAppear {
            focusedRegion = .searchField
        }
        .onKeyPress(.upArrow) {
            state.moveSelectionUp()
            return .handled
        }
        .onKeyPress(.downArrow) {
            state.moveSelectionDown()
            return .handled
        }
        .onKeyPress(.tab) {
            if state.mode == .fileSearch, !state.results.isEmpty, !state.isActionPalettePresented {
                focusedRegion = focusedRegion == .searchField ? .resultsList : .searchField
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.escape) {
            if state.isActionPalettePresented {
                state.isActionPalettePresented = false
            } else {
                onDismiss()
            }
            return .handled
        }
        .onKeyPress(keys: [.return]) { press in
            handleReturnKey(modifiers: press.modifiers)
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "kKyYcCiI")) { press in
            handleCharacterShortcut(press)
        }
        .onKeyPress(.space) {
            guard focusedRegion == .resultsList,
                !state.isActionPalettePresented,
                let result = state.selectedResult
            else {
                return .ignored
            }
            onAction(.quickLook, result)
            return .handled
        }
    }

    private var searchInputBar: some View {
        HStack(spacing: 10) {
            Image("SutraMark")
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)

            Image(systemName: leadingIconName)
                .font(.title3)
                .foregroundStyle(state.mode == .commandMode ? SutraTheme.copperAccent : .secondary)

            TextField(
                "Search by name, file type or anything written inside your documents.",
                text: $state.queryText
            )
            .textFieldStyle(.plain)
            .font(.title3)
            .focused($focusedRegion, equals: .searchField)

            if state.isSearching || state.isAsking {
                ProgressView()
                    .controlSize(.small)
            } else if !state.queryText.isEmpty {
                Button {
                    state.queryText = ""
                    state.resetTransientUI()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear query")
            }

            if let shortcutHint {
                Text(shortcutHint)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    @ViewBuilder
    private var bodyContent: some View {
        if let errorMessage = state.errorMessage {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(16)
        } else if state.isActionPalettePresented, let result = state.selectedResult {
            SearchOverlayActionPaletteView(
                result: result,
                selectedActionIndex: state.selectedActionIndex,
                onBack: { state.isActionPalettePresented = false },
                onSelectAction: { action in
                    state.isActionPalettePresented = false
                    onAction(action, result)
                }
            )
        } else {
            switch state.mode {
            case .fileSearch:
                fileSearchBody
            case .commandMode:
                SearchOverlayCommandModeView(
                    commands: state.filteredCommands,
                    selectedCommandIndex: $state.selectedCommandIndex,
                    onExecuteCommand: onExecuteCommand
                )
            case .askMode:
                SearchOverlayAskModeView(
                    queryText: state.queryText,
                    isAsking: state.isAsking,
                    response: state.askResponse,
                    hasInitializedIndex: state.hasInitializedIndex,
                    onOpenLocations: onOpenLocations,
                    onOpenCitation: onOpenCitation,
                    onContinueInAskMyFiles: {
                        onContinueAsk(state.askQuestionText, state.askResponse)
                    }
                )
            }
        }
    }

    @ViewBuilder
    private var fileSearchBody: some View {
        if state.trimmedQuery.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text(SutraIdentity.devanagariName)
                        .font(SutraTheme.devanagariFont(size: 13))
                        .foregroundStyle(SutraTheme.copperAccent)
                    Text("Try filters or commands:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                SutraOperatorChipRow(chips: state.operatorChips, includeCommandChip: true) {
                    insertion in
                    state.queryText = insertion
                    focusedRegion = .searchField
                }

                Text(
                    "Prefix `?` to Ask My Files or `>` for commands. Press Esc to dismiss."
                )
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        } else if !state.hasInitializedIndex {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No indexed folders yet")
                        .fontWeight(.medium)
                    Text("Add one or more folders in Locations to begin indexing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open Locations", action: onOpenLocations)
                    .buttonStyle(.borderedProminent)
            }
            .padding(16)
        } else if state.results.isEmpty {
            Text(state.isSearching ? "Searching…" : "No matching files found.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        } else {
            HStack(alignment: .top, spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(state.results.enumerated()), id: \.element.id) {
                                index, hit in
                                SearchOverlayResultRow(
                                    hit: hit,
                                    isSelected: index == state.selectedResultIndex,
                                    onSelect: {
                                        state.selectedResultIndex = index
                                        focusedRegion = .resultsList
                                    },
                                    onOpen: {
                                        state.selectedResultIndex = index
                                        onAction(.open, hit)
                                    }
                                )
                                .id(hit.id)
                            }
                        }
                        .padding(10)
                    }
                    .frame(maxHeight: 340)
                    .focused($focusedRegion, equals: .resultsList)
                    .focusable()
                    .focusEffectDisabled()
                    .onChange(of: state.selectedResultIndex) {
                        if let target = state.selectedResult {
                            proxy.scrollTo(target.id, anchor: .center)
                        }
                    }
                }

                if state.isInspectorPresented, let selected = state.selectedResult {
                    Divider()
                    SearchOverlayPreviewPane(
                        result: selected,
                        inspection: state.selectedInspection,
                        highlightTerms: highlightTerms
                    )
                }
            }
        }
    }

    private var footerBar: some View {
        SearchOverlayFooterBar(
            state: state,
            onAction: onAction,
            onExecuteCommand: onExecuteCommand
        )
    }

    private var leadingIconName: String {
        switch state.mode {
        case .fileSearch: "magnifyingglass"
        case .commandMode: "chevron.right"
        case .askMode: "questionmark.circle"
        }
    }

    private func handleReturnKey(modifiers: EventModifiers) -> KeyPress.Result {
        if state.isActionPalettePresented, let result = state.selectedResult {
            let action = OverlayFileAction.allCases[state.selectedActionIndex]
            state.isActionPalettePresented = false
            onAction(action, result)
            return .handled
        }

        switch state.mode {
        case .commandMode:
            guard let command = state.selectedCommand else { return .ignored }
            onExecuteCommand(command.kind)
            return .handled
        case .fileSearch:
            guard let hit = state.selectedResult else {
                if !state.trimmedQuery.isEmpty, modifiers.contains(.command) {
                    onExecuteCommand(.openFullSearch)
                    return .handled
                }
                return .ignored
            }
            if modifiers.contains(.command) && modifiers.contains(.shift) {
                onAction(.openInFullSearch, hit)
            } else if modifiers.contains(.command) {
                onAction(.revealInFinder, hit)
            } else {
                onAction(.open, hit)
            }
            return .handled
        case .askMode:
            if !state.askQuestionText.isEmpty {
                onContinueAsk(state.askQuestionText, state.askResponse)
            }
            return .handled
        }
    }

    private var hasActiveSearchFieldTextSelection: Bool {
        guard focusedRegion == .searchField,
            let textView = NSApp.keyWindow?.firstResponder as? NSTextView
        else {
            return false
        }
        return textView.selectedRange().length > 0
    }

    private func handleCharacterShortcut(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.contains(.command), state.mode == .fileSearch else {
            return .ignored
        }
        switch press.characters.lowercased() {
        case "k":
            if state.selectedResult != nil {
                state.selectedActionIndex = 0
                state.isActionPalettePresented.toggle()
                return .handled
            }
        case "i":
            if state.selectedResult != nil {
                state.isInspectorPresented.toggle()
                return .handled
            }
        case "y":
            if let hit = state.selectedResult {
                onAction(.quickLook, hit)
                return .handled
            }
        case "c":
            if !hasActiveSearchFieldTextSelection, let hit = state.selectedResult {
                onAction(.copyPath, hit)
                return .handled
            }
        default:
            break
        }
        return .ignored
    }
}
