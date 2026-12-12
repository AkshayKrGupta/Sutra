import AppKit
import PDFKit
import SutraCore
import SwiftUI

/// Rendered snapshot of a single PDF page with optional passage highlight metadata.
struct PDFPagePreviewAsset: Sendable {
    let cgImage: CGImage
    let pageNumber: Int
    let pageCount: Int
    let matchedSelectionCount: Int
}

/// Bounded off-main-actor PDF page thumbnail renderer supporting quoted-span box overlays.
actor PDFPageThumbnailLoader {
    static let shared = PDFPageThumbnailLoader()

    private struct CacheKey: Hashable {
        let path: String
        let pageNumber: Int
        let maxPixelHeight: Int
        let modifiedTime: TimeInterval
        let quotedSpan: String
    }

    private var entriesByKey: [CacheKey: PDFPagePreviewAsset] = [:]
    private var lruOrder: [CacheKey] = []
    private let maxEntries: Int

    init(maxEntries: Int = 64) {
        self.maxEntries = max(1, maxEntries)
    }

    func clear() {
        entriesByKey.removeAll()
        lruOrder.removeAll()
    }

    func renderPageThumbnail(
        for file: IndexedFile,
        pageNumber: Int,
        quotedSpan: String? = nil,
        maxPixelHeight: Int = 260
    ) -> PDFPagePreviewAsset? {
        guard Self.isPDFFile(file) else { return nil }
        let normalizedSpan = (quotedSpan ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let mtime = file.modifiedAt?.timeIntervalSince1970 ?? 0
        let key = CacheKey(
            path: file.path,
            pageNumber: max(1, pageNumber),
            maxPixelHeight: maxPixelHeight,
            modifiedTime: mtime,
            quotedSpan: normalizedSpan
        )
        if let cached = entriesByKey[key] {
            touch(key)
            return cached
        }

        let url = URL(fileURLWithPath: file.path)
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            return nil
        }

        let clampedPageIndex = min(max(0, pageNumber - 1), document.pageCount - 1)
        guard let page = document.page(at: clampedPageIndex) else {
            return nil
        }

        let mediaBox = page.bounds(for: .mediaBox)
        guard mediaBox.width > 0, mediaBox.height > 0 else {
            return nil
        }

        let scale = CGFloat(maxPixelHeight) / mediaBox.height
        let targetWidth = max(1, Int((mediaBox.width * scale).rounded()))
        let targetHeight = max(1, Int((mediaBox.height * scale).rounded()))
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        guard
            let cgContext = CGContext(
                data: nil,
                width: targetWidth,
                height: targetHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue
            )
        else {
            return nil
        }

        cgContext.setFillColor(NSColor.white.cgColor)
        cgContext.fill(CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))

        cgContext.saveGState()
        cgContext.scaleBy(x: scale, y: scale)
        cgContext.translateBy(x: -mediaBox.origin.x, y: -mediaBox.origin.y)
        page.draw(with: .mediaBox, to: cgContext)

        let highlightBounds = matchingBounds(
            in: document,
            page: page,
            quotedSpan: normalizedSpan
        )
        if !highlightBounds.isEmpty {
            cgContext.setFillColor(
                NSColor(SutraTheme.copperAccent).withAlphaComponent(0.24).cgColor)
            cgContext.setStrokeColor(
                NSColor(SutraTheme.copperAccent).withAlphaComponent(0.75).cgColor)
            cgContext.setLineWidth(1.5 / scale)
            for rect in highlightBounds {
                let padded = rect.insetBy(dx: -2, dy: -1)
                cgContext.fill(padded)
                cgContext.stroke(padded)
            }
        }
        cgContext.restoreGState()

        guard let cgImage = cgContext.makeImage() else {
            return nil
        }

        let asset = PDFPagePreviewAsset(
            cgImage: cgImage,
            pageNumber: clampedPageIndex + 1,
            pageCount: document.pageCount,
            matchedSelectionCount: highlightBounds.count
        )
        store(asset, for: key)
        return asset
    }

    private func matchingBounds(
        in document: PDFDocument,
        page: PDFPage,
        quotedSpan: String
    ) -> [CGRect] {
        let candidates = SnippetHighlightFormatting.quotedSpanCandidates(from: quotedSpan)
        guard !candidates.isEmpty else { return [] }

        var rects: [CGRect] = []
        for phrase in candidates {
            let matches = document.findString(
                phrase,
                withOptions: [.caseInsensitive, .diacriticInsensitive]
            )
            for selection in matches where selection.pages.contains(page) {
                for line in selection.selectionsByLine() where line.pages.contains(page) {
                    let bounds = line.bounds(for: page)
                    if !bounds.isEmpty {
                        rects.append(bounds)
                    }
                }
            }
            if !rects.isEmpty { break }
        }
        return rects
    }

    private func touch(_ key: CacheKey) {
        if let existing = lruOrder.firstIndex(of: key) {
            lruOrder.remove(at: existing)
        }
        lruOrder.append(key)
    }

    private func store(_ asset: PDFPagePreviewAsset, for key: CacheKey) {
        entriesByKey[key] = asset
        touch(key)
        while entriesByKey.count > maxEntries, let oldest = lruOrder.first {
            lruOrder.removeFirst()
            entriesByKey.removeValue(forKey: oldest)
        }
    }

    static func isPDFFile(_ file: IndexedFile) -> Bool {
        file.fileExtension.lowercased() == "pdf" || file.uti == "com.adobe.pdf"
    }
}

/// Inline cited-page visual snapshot card shown for PDFs inside `FileDetailPane`.
struct PDFCitedPagePreviewCard: View {
    let file: IndexedFile
    let pageNumber: Int
    var quotedSpan: String?
    let onOpenFile: () -> Void

    @State private var previewAsset: PDFPagePreviewAsset?

    private var taskKey: String {
        "\(file.path)|\(pageNumber)|\(quotedSpan ?? "")|\(file.modifiedAt?.timeIntervalSince1970 ?? 0)"
    }

    var body: some View {
        Group {
            if let previewAsset {
                GroupBox {
                    HStack(alignment: .top, spacing: 12) {
                        Button(action: onOpenFile) {
                            Image(decorative: previewAsset.cgImage, scale: 1)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: 150, maxHeight: 195)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(SutraTheme.hairlineBorder, lineWidth: 1)
                                )
                                .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                        }
                        .buttonStyle(.plain)
                        .help("Open \(file.filename)")
                        .accessibilityLabel(
                            "Preview of page \(previewAsset.pageNumber) of \(previewAsset.pageCount) in \(file.filename)"
                        )

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                SutraBadgePill(
                                    text:
                                        "Page \(previewAsset.pageNumber) of \(previewAsset.pageCount)",
                                    tint: SutraTheme.copperAccent
                                )
                                if previewAsset.matchedSelectionCount > 0 {
                                    SutraBadgePill(text: "Span Highlighted", tint: .green)
                                }
                            }

                            if let quotedSpan,
                                !quotedSpan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            {
                                Text("\"\(quotedSpan)\"")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(5)
                            } else {
                                Text(
                                    "Rendered local PDF snapshot for page \(previewAsset.pageNumber)."
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }

                            Spacer(minLength: 4)

                            Button("Open PDF", action: onOpenFile)
                                .controlSize(.small)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(4)
                }
            }
        }
        .task(id: taskKey) {
            let loaded = await PDFPageThumbnailLoader.shared.renderPageThumbnail(
                for: file,
                pageNumber: pageNumber,
                quotedSpan: quotedSpan
            )
            guard !Task.isCancelled else { return }
            previewAsset = loaded
        }
    }
}
