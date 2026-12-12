import SutraConfiguration
import SutraCore
import SwiftUI

/// Reusable `सूत्र • Sutra` lockup pairing `Kohinoor Devanagari`, `SF Pro`, and the Copper-Saffron focal dot.
struct SutraWordmarkView: View {
    enum Style {
        case hero
        case compact
        case sidebar
    }

    var style: Style = .hero
    var showIcon: Bool = true
    var showTagline: Bool = true

    var body: some View {
        HStack(alignment: .center, spacing: iconSpacing) {
            if showIcon {
                Image("SutraMark")
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: iconSize, height: iconSize)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: verticalTextSpacing) {
                HStack(alignment: .firstTextBaseline, spacing: dotSpacing) {
                    Text(SutraIdentity.devanagariName)
                        .font(SutraTheme.devanagariFont(size: titleSize * 1.06))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    Circle()
                        .fill(SutraTheme.copperAccent)
                        .frame(width: dotSize, height: dotSize)
                        .offset(y: -titleSize * 0.22)
                        .accessibilityHidden(true)

                    Text(SutraIdentity.productName)
                        .font(SutraTheme.latinWordmarkFont(size: titleSize))
                        .tracking(-0.6)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(SutraIdentity.productName)

                if showTagline {
                    Text(SutraIdentity.tagline)
                        .font(style == .hero ? .subheadline.weight(.medium) : .caption)
                        .foregroundStyle(SutraTheme.slateInk)

                    if style == .hero {
                        Text(SutraIdentity.categoryDescriptor.uppercased())
                            .font(.caption2.weight(.semibold))
                            .tracking(1.1)
                            .foregroundStyle(SutraTheme.copperAccent)
                    }
                }
            }
        }
    }

    private var iconSize: CGFloat {
        switch style {
        case .hero: return 54
        case .compact: return 36
        case .sidebar: return 22
        }
    }

    private var iconSpacing: CGFloat {
        switch style {
        case .hero: return 14
        case .compact: return 10
        case .sidebar: return 8
        }
    }

    private var titleSize: CGFloat {
        switch style {
        case .hero: return 26
        case .compact: return 19
        case .sidebar: return 14
        }
    }

    private var dotSize: CGFloat {
        switch style {
        case .hero: return 6
        case .compact: return 5
        case .sidebar: return 4
        }
    }

    private var dotSpacing: CGFloat {
        switch style {
        case .hero: return 9
        case .compact: return 7
        case .sidebar: return 5
        }
    }

    private var verticalTextSpacing: CGFloat {
        switch style {
        case .hero: return 2
        case .compact: return 1
        case .sidebar: return 0
        }
    }
}

/// Restrained native card container honoring Light and Dark mode hairline contrast.
struct SutraSurfaceCard<Content: View>: View {
    let padding: CGFloat
    @ViewBuilder let content: () -> Content

    init(padding: CGFloat = 14, @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding
        self.content = content
    }

    var body: some View {
        content()
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(SutraTheme.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(SutraTheme.hairlineBorder, lineWidth: 1)
            )
    }
}

/// Compact pill for statuses, counts, and keyboard hints.
struct SutraBadgePill: View {
    let text: String
    var symbolName: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let symbolName {
                Image(systemName: symbolName)
            }
            Text(text)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(0.11), in: Capsule())
    }
}

/// Shared metric summary card reused across Overview, Duplicates, Organizer, and Activity surfaces.
struct SutraMetricCard: View {
    let title: String
    let value: String
    var subtitle: String?
    var symbolName: String?
    var tint: Color = .secondary

    var body: some View {
        SutraSurfaceCard(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                if let symbolName {
                    HStack {
                        Image(systemName: symbolName)
                            .font(.callout)
                            .foregroundStyle(tint)
                            .accessibilityHidden(true)
                        Spacer()
                    }
                }
                Text(value)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(symbolName == nil ? tint : .primary)
                Text(title)
                    .font(.caption.weight(.medium))
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(subtitle.map { "\(value), \($0)" } ?? value)
    }
}

/// Represents a clickable filter or command suggestion chip in search surfaces.
struct OperatorChipItem: Identifiable, Equatable {
    let label: String
    let insertion: String
    var id: String { "\(label)|\(insertion)" }

    static func buildChips(
        roots: [ScanRoot] = [],
        tags: [TagCountSummary] = [],
        extensions: [String] = [],
        includeCommandChip: Bool = false
    ) -> [OperatorChipItem] {
        var items: [OperatorChipItem] = []
        var seenLabels: Set<String> = []

        if let firstExt = extensions.first, !firstExt.isEmpty {
            let label = "type:\(firstExt)"
            items.append(OperatorChipItem(label: label, insertion: "\(label) "))
            seenLabels.insert(label)
        } else {
            items.append(OperatorChipItem(label: "type:pdf", insertion: "type:pdf "))
            seenLabels.insert("type:pdf")
        }

        if let firstRoot = roots.first {
            let folderToken =
                firstRoot.displayName.contains(" ")
                ? "\"\(firstRoot.displayName)\""
                : firstRoot.displayName
            let label = "in:\(firstRoot.displayName)"
            if seenLabels.insert(label).inserted {
                items.append(OperatorChipItem(label: label, insertion: "in:\(folderToken) "))
            }
        } else {
            items.append(OperatorChipItem(label: "in:Downloads", insertion: "in:Downloads "))
            seenLabels.insert("in:Downloads")
        }

        if let firstTag = tags.first {
            let label = "tag:\(firstTag.tag)"
            if seenLabels.insert(label).inserted {
                items.append(OperatorChipItem(label: label, insertion: "\(label) "))
            }
        } else {
            items.append(
                OperatorChipItem(label: "after:2026-01-01", insertion: "after:2026-01-01 ")
            )
            seenLabels.insert("after:2026-01-01")
        }

        if includeCommandChip {
            items.append(OperatorChipItem(label: "> commands", insertion: ">"))
        }
        return items
    }
}

/// Shared clickable query-operator hint pills reused by Search Overlay and Main Search.
struct SutraOperatorChipRow: View {
    var chips: [OperatorChipItem]?
    var includeCommandChip: Bool = false
    let onInsert: (String) -> Void

    private var resolvedChips: [OperatorChipItem] {
        chips ?? OperatorChipItem.buildChips(includeCommandChip: includeCommandChip)
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(resolvedChips) { item in
                    chip(item.insertion, label: item.label)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func chip(_ insertion: String, label: String) -> some View {
        Button {
            onInsert(insertion)
        } label: {
            Text(label)
                .font(.system(.caption2, design: .monospaced).weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.quaternary.opacity(0.75), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Insert filter \(label)")
    }
}
