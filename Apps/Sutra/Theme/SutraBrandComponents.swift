import ImageIO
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

/// Decoded image thumbnail and native pixel dimensions loaded off the main actor via `ImageIO`.
struct SutraThumbnailAsset: Sendable {
    let cgImage: CGImage
    let pixelWidth: Int?
    let pixelHeight: Int?

    var formattedResolution: String? {
        guard let pixelWidth, let pixelHeight, pixelWidth > 0, pixelHeight > 0 else {
            return nil
        }
        return "\(pixelWidth) × \(pixelHeight)"
    }

    var pixelCount: Int? {
        guard let pixelWidth, let pixelHeight, pixelWidth > 0, pixelHeight > 0 else {
            return nil
        }
        return pixelWidth * pixelHeight
    }
}

/// Bounded off-main-actor thumbnail LRU cache with entry and decoded-byte memory budgets (`M11`).
actor SutraThumbnailLoader {
    static let shared = SutraThumbnailLoader()

    private struct CacheKey: Hashable {
        let path: String
        let maxPixelSize: Int
        let modifiedTime: TimeInterval
    }

    private struct CachedEntry {
        let asset: SutraThumbnailAsset
        let byteCost: Int
    }

    private var entriesByKey: [CacheKey: CachedEntry] = [:]
    private var lruOrder: [CacheKey] = []
    private let maxEntries: Int
    private let maxMemoryBytes: Int
    private(set) var currentMemoryBytes: Int = 0

    init(maxEntries: Int = 240, maxMemoryBytes: Int = 32 * 1024 * 1024) {
        self.maxEntries = max(1, maxEntries)
        self.maxMemoryBytes = max(1, maxMemoryBytes)
    }

    var currentEntryCount: Int {
        entriesByKey.count
    }

    func clear() {
        entriesByKey.removeAll()
        lruOrder.removeAll()
        currentMemoryBytes = 0
    }

    func thumbnail(
        for file: IndexedFile,
        maxPixelSize: Int = 160
    ) -> SutraThumbnailAsset? {
        guard
            SutraFileTypeClassifier.isImageFile(
                fileExtension: file.fileExtension,
                uti: file.uti
            )
        else {
            return nil
        }

        let mtime = file.modifiedAt?.timeIntervalSince1970 ?? 0
        let key = CacheKey(path: file.path, maxPixelSize: maxPixelSize, modifiedTime: mtime)
        if let cached = entriesByKey[key] {
            touch(key)
            return cached.asset
        }

        let url = URL(fileURLWithPath: file.path)
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else {
            return nil
        }

        var pixelWidth: Int?
        var pixelHeight: Int?
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            pixelWidth = properties[kCGImagePropertyPixelWidth] as? Int
            pixelHeight = properties[kCGImagePropertyPixelHeight] as? Int
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard
            let cgImage = CGImageSourceCreateThumbnailAtIndex(
                source, 0, thumbOptions as CFDictionary)
        else {
            return nil
        }

        let asset = SutraThumbnailAsset(
            cgImage: cgImage,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight
        )
        store(asset, for: key)
        return asset
    }

    private func touch(_ key: CacheKey) {
        if let existingIndex = lruOrder.firstIndex(of: key) {
            lruOrder.remove(at: existingIndex)
        }
        lruOrder.append(key)
    }

    private func store(_ asset: SutraThumbnailAsset, for key: CacheKey) {
        let byteCost = max(1, asset.cgImage.bytesPerRow * asset.cgImage.height)
        if let existing = entriesByKey[key] {
            currentMemoryBytes -= existing.byteCost
        }
        entriesByKey[key] = CachedEntry(asset: asset, byteCost: byteCost)
        currentMemoryBytes += byteCost
        touch(key)

        while entriesByKey.count > maxEntries || currentMemoryBytes > maxMemoryBytes,
            let oldestKey = lruOrder.first
        {
            lruOrder.removeFirst()
            if let removed = entriesByKey.removeValue(forKey: oldestKey) {
                currentMemoryBytes = max(0, currentMemoryBytes - removed.byteCost)
            }
        }
    }
}

/// Asynchronous downsampled thumbnail view for image files with crisp SF Symbol fallback.
struct SutraAsyncThumbnailView: View {
    let file: IndexedFile
    var size: CGFloat = 34
    var cornerRadius: CGFloat = 6
    var onLoadedResolution: ((String?) -> Void)?

    @State private var asset: SutraThumbnailAsset?

    private var taskKey: String {
        "\(file.path)|\(Int(size))|\(file.modifiedAt?.timeIntervalSince1970 ?? 0)"
    }

    var body: some View {
        Group {
            if let asset {
                Image(decorative: asset.cgImage, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(SutraTheme.hairlineBorder, lineWidth: 1)
                    )
            } else {
                Image(systemName: SearchMatchFormatting.fileSymbolName(for: file))
                    .font(size >= 60 ? .largeTitle : .title3)
                    .foregroundStyle(.secondary)
                    .frame(width: size, height: size)
                    .background(
                        .quaternary.opacity(0.4),
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    )
            }
        }
        .accessibilityHidden(true)
        .task(id: taskKey) {
            let maxPx = Int(max(size * 2.5, 96))
            let loaded = await SutraThumbnailLoader.shared.thumbnail(
                for: file,
                maxPixelSize: maxPx
            )
            guard !Task.isCancelled else { return }
            asset = loaded
            onLoadedResolution?(loaded?.formattedResolution)
        }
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
