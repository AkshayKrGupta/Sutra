import SutraConfiguration
import SutraCore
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

    @FocusState private var focusedRegion: FocusRegion?

    private enum FocusRegion: Hashable {
        case searchField
        case resultsList
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            searchInputBar
            Divider()
            bodyContent
            footerBar
        }
        .frame(width: 680)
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
        .onKeyPress(characters: CharacterSet(charactersIn: "kKyYcC")) { press in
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

            if state.isSearching {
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
            actionPaletteList(for: result)
        } else {
            switch state.mode {
            case .fileSearch:
                fileSearchBody
            case .commandMode:
                commandModeBody
            case .reservedAskMode:
                reservedAskModeBody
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

                HStack(spacing: 6) {
                    operatorHintChip("type:pdf ", label: "type:pdf")
                    operatorHintChip("in:Downloads ", label: "in:Downloads")
                    operatorHintChip("after:2026-01-01 ", label: "after:2026-01-01")
                    operatorHintChip(">", label: "> commands")
                    Spacer()
                }

                Text(
                    "Prefix `?` is reserved for future Ask My Files. Press Esc to dismiss."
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
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(state.results.enumerated()), id: \.element.id) { index, hit in
                            let isSelected = index == state.selectedResultIndex
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(isSelected ? SutraTheme.copperAccent : Color.clear)
                                    .frame(width: 3)
                                    .padding(.vertical, 3)

                                FileResultRow(
                                    file: hit.file,
                                    snippet: hit.snippet,
                                    matchBadge: SearchMatchFormatting.matchBadgeText(for: hit),
                                    symbolName: SearchMatchFormatting.fileSymbolName(for: hit.file)
                                )
                            }
                            .padding(.leading, 4)
                            .padding(.trailing, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(
                                        isSelected
                                            ? SutraTheme.copperAccent.opacity(0.14)
                                            : Color.clear
                                    )
                            )
                            .contentShape(Rectangle())
                            .id(hit.id)
                            .onTapGesture(count: 2) {
                                state.selectedResultIndex = index
                                onAction(.open, hit)
                            }
                            .onTapGesture {
                                state.selectedResultIndex = index
                                focusedRegion = .resultsList
                            }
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
        }
    }

    @ViewBuilder
    private var commandModeBody: some View {
        let commands = state.filteredCommands
        if commands.isEmpty {
            Text("No matching commands.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        } else {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                        let isSelected = index == state.selectedCommandIndex
                        HStack(spacing: 10) {
                            Image(systemName: command.symbolName)
                                .frame(width: 20)
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(command.title)
                                    .fontWeight(.medium)
                                Text(command.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if isSelected {
                                Text("↩")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            state.selectedCommandIndex = index
                            onExecuteCommand(command.kind)
                        }
                    }
                }
                .padding(10)
            }
            .frame(maxHeight: 300)
        }
    }

    private var reservedAskModeBody: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.title3)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text("Ask My Files is planned for a later milestone")
                    .fontWeight(.medium)
                Text("Remove `?` for fast local keyword search, or use `>` for commands.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(16)
    }

    private func actionPaletteList(for result: SearchResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Actions for \(result.file.filename)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Back (Esc)") {
                    state.isActionPalettePresented = false
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)

            ForEach(Array(OverlayFileAction.allCases.enumerated()), id: \.element.id) {
                index, action in
                let isSelected = index == state.selectedActionIndex
                HStack(spacing: 10) {
                    Image(systemName: action.symbolName)
                        .frame(width: 18)
                        .foregroundStyle(.secondary)
                    Text(action.title)
                    Spacer()
                    Text(action.shortcutHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    state.isActionPalettePresented = false
                    onAction(action, result)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
        }
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            if let notice = state.statusNotice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if state.mode == .fileSearch, let hit = state.selectedResult {
                Button("Open ↩") { onAction(.open, hit) }
                Button("Quick Look ⌘Y") { onAction(.quickLook, hit) }
                Button("Reveal ⌘↩") { onAction(.revealInFinder, hit) }
                Button("Copy Path") { onAction(.copyPath, hit) }
                Button("Actions ⌘K") { state.isActionPalettePresented.toggle() }
            } else if state.mode == .commandMode {
                Text("↑↓ Select • ↩ Run command • Esc Dismiss")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Esc Dismiss • > Commands")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if state.mode == .fileSearch, !state.trimmedQuery.isEmpty {
                if !state.results.isEmpty {
                    Text("\(state.results.count) of \(state.totalMatchedCount)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Button("Open in Full Search") {
                    if let hit = state.selectedResult {
                        onAction(.openInFullSearch, hit)
                    } else {
                        onExecuteCommand(.openFullSearch)
                    }
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
        .buttonStyle(.borderless)
        .font(.caption)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.35))
    }

    private var leadingIconName: String {
        switch state.mode {
        case .fileSearch: "magnifyingglass"
        case .commandMode: "chevron.right"
        case .reservedAskMode: "questionmark.circle"
        }
    }

    private func operatorHintChip(_ insertion: String, label: String) -> some View {
        Button {
            state.queryText = insertion
            focusedRegion = .searchField
        } label: {
            Text(label)
                .font(.system(.caption2, design: .monospaced).weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.quaternary.opacity(0.75), in: Capsule())
        }
        .buttonStyle(.plain)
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
        case .reservedAskMode:
            return .handled
        }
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
        case "y":
            if let hit = state.selectedResult {
                onAction(.quickLook, hit)
                return .handled
            }
        case "c":
            if focusedRegion == .resultsList, let hit = state.selectedResult {
                onAction(.copyPath, hit)
                return .handled
            }
        default:
            break
        }
        return .ignored
    }
}
