import ImageIO
import SutraCore
import SwiftUI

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
