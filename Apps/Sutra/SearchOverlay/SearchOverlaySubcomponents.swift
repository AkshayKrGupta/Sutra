import Foundation
import SutraCore
import SutraSearch
import SwiftUI

/// Selectable row inside the floating search overlay's file results list.
struct SearchOverlayResultRow: View {
    let hit: SearchResult
    let isSelected: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void

    var body: some View {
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
                .fill(isSelected ? SutraTheme.copperAccent.opacity(0.14) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onOpen)
        .onTapGesture(perform: onSelect)
    }
}

/// Action and shortcut legend footer bar displayed along the bottom edge of the floating overlay.
struct SearchOverlayFooterBar: View {
    @Bindable var state: SearchOverlayState
    let onAction: (OverlayFileAction, SearchResult) -> Void
    let onExecuteCommand: (OverlayCommandItem.Kind) -> Void

    var body: some View {
        HStack(spacing: 12) {
            if let notice = state.statusNotice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if state.mode == .fileSearch, let hit = state.selectedResult {
                Button("Open ↩") { onAction(.open, hit) }
                Button("Quick Look ⌘Y") { onAction(.quickLook, hit) }
                Button(state.isInspectorPresented ? "Hide Preview ⌘I" : "Preview ⌘I") {
                    state.isInspectorPresented.toggle()
                }
                Button("Copy Path ⌘C") { onAction(.copyPath, hit) }
                Button("Actions ⌘K") { state.isActionPalettePresented.toggle() }
            } else if state.mode == .commandMode {
                Text("↑↓ Select • ↩ Run command • Esc Dismiss")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if state.mode == .askMode {
                Text("Ask My Files • ↩ Continue in Ask tab • Esc Dismiss")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Esc Dismiss • ? Ask • > Commands")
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
}
