import SutraCore
import SwiftUI

/// Live Ask My Files panel rendered inside `SearchOverlayView` when the query starts with `?` (`M12`).
struct SearchOverlayAskModeView: View {
    let queryText: String
    let isAsking: Bool
    let response: AskAnswerResponse?
    let hasInitializedIndex: Bool
    let onOpenLocations: () -> Void
    let onOpenCitation: (GroundedCitation) -> Void
    let onContinueInAskMyFiles: () -> Void

    private var questionBody: String {
        let trimmed = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("?") else { return trimmed }
        return String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !hasInitializedIndex {
                HStack {
                    Text("Index a folder in Locations before asking questions.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Locations", action: onOpenLocations)
                        .buttonStyle(.borderedProminent)
                }
            } else if questionBody.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "questionmark.circle")
                        .font(.title3)
                        .foregroundStyle(SutraTheme.copperAccent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Ask My Files (`?`)")
                            .fontWeight(.medium)
                        Text(
                            "Type a question after `?` for local hybrid passage retrieval and grounded citations."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            } else if isAsking && response == nil {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Retrieving grounded passages…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else if let response {
                HStack {
                    SutraBadgePill(
                        text: response.usedAppleFoundationModels
                            ? "On-Device AI" : "Local Excerpts",
                        symbolName: response.usedAppleFoundationModels
                            ? "sparkles" : "doc.text.magnifyingglass",
                        tint: response.usedAppleFoundationModels
                            ? SutraTheme.copperAccent : .secondary
                    )
                    if response.insufficientEvidence {
                        SutraBadgePill(text: "Insufficient Evidence", tint: .orange)
                    }
                    Spacer()
                    Button("Continue in Ask My Files", action: onContinueInAskMyFiles)
                        .buttonStyle(.link)
                        .font(.caption)
                }

                ScrollView {
                    Text(response.answerText)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 200)

                if !response.citations.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(response.citations) { citation in
                                Button {
                                    onOpenCitation(citation)
                                } label: {
                                    Label(
                                        "\(citation.filename) • p.\(citation.pageNumber)",
                                        systemImage: "doc.text"
                                    )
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
                                .help(citation.quotedSpan)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
    }
}
