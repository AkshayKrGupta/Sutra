import CoreGraphics
import Foundation
import PDFKit
import SutraCore
import SutraVision
import UniformTypeIdentifiers

/// Extracts embedded text from PDFs via PDFKit, falling back to Vision OCR per page
/// when usable embedded text is absent (`PID/TECHNICAL_DESIGN.md` section 3).
public struct PDFTextExtractor: FileContentExtractor {
    public let identifier = "sutra.pdfkit"
    public let version = "1.0.0"

    private let visionOCR: VisionOCRService
    private let minUsableEmbeddedCharacters = 16
    private let maxRenderDimension: CGFloat = 2048

    public init(visionOCR: VisionOCRService = VisionOCRService()) {
        self.visionOCR = visionOCR
    }

    public func supports(_ type: UTType) -> Bool {
        type.conforms(to: .pdf)
    }

    public func extract(
        from file: IndexedFile,
        options: ExtractionOptions
    ) async throws -> ExtractedContent {
        let url = URL(fileURLWithPath: file.path)
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        let actualSize = Int64(values?.fileSize ?? Int(file.sizeBytes))
        if actualSize > options.maxFileSizeBytes {
            throw SutraError(
                code: .extractionFailed,
                userMessage:
                    "PDF exceeds extraction size limit (\(options.maxFileSizeBytes) bytes)."
            )
        }

        guard let document = PDFDocument(url: url) else {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Failed to open PDF document."
            )
        }

        if document.isLocked {
            return ExtractedContent(
                fullText: "",
                pages: [],
                extractorID: identifier,
                extractorVersion: version,
                warnings: ["PDF is password-protected or locked."]
            )
        }

        var pages: [ExtractedPage] = []
        var warnings: [String] = []
        let totalPages = document.pageCount

        for pageIndex in 0..<totalPages {
            guard let page = document.page(at: pageIndex) else { continue }
            let pageNumber = pageIndex + 1
            let embedded = (page.string ?? "")
                .replacingOccurrences(of: "\r\n", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            let nonWhitespaceCount = embedded.unicodeScalars.filter {
                !CharacterSet.whitespacesAndNewlines.contains($0)
            }.count

            if nonWhitespaceCount >= minUsableEmbeddedCharacters || !options.enableOCR {
                pages.append(
                    ExtractedPage(
                        pageNumber: pageNumber,
                        label: "Page \(pageNumber)",
                        text: embedded,
                        sourceKind: .pdfText
                    )
                )
            } else if let rendered = renderPageToImage(page) {
                do {
                    let ocr = try visionOCR.recognizeText(
                        in: rendered,
                        level: options.ocrRecognitionLevel
                    )
                    let trimmedOCR = ocr.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalText = trimmedOCR.isEmpty ? embedded : trimmedOCR
                    let sourceKind: ExtractedSourceKind =
                        trimmedOCR.isEmpty ? .pdfText : .ocrPDFPage
                    pages.append(
                        ExtractedPage(
                            pageNumber: pageNumber,
                            label: "Page \(pageNumber)",
                            text: finalText,
                            sourceKind: sourceKind,
                            recognitionLevel: sourceKind == .ocrPDFPage
                                ? ocr.recognitionLevel : nil,
                            detectedLanguage: sourceKind == .ocrPDFPage ? ocr.detectedLanguage : nil
                        )
                    )
                } catch let error as SutraError {
                    warnings.append("Page \(pageNumber) OCR failed: \(error.userMessage)")
                    pages.append(
                        ExtractedPage(
                            pageNumber: pageNumber,
                            label: "Page \(pageNumber)",
                            text: embedded,
                            sourceKind: .pdfText
                        )
                    )
                }
            } else {
                warnings.append("Page \(pageNumber) could not be rasterized for OCR.")
                pages.append(
                    ExtractedPage(
                        pageNumber: pageNumber,
                        label: "Page \(pageNumber)",
                        text: embedded,
                        sourceKind: .pdfText
                    )
                )
            }
        }

        let fullText = pages.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        return ExtractedContent(
            fullText: fullText,
            pages: pages,
            extractorID: identifier,
            extractorVersion: version,
            warnings: warnings
        )
    }

    private func renderPageToImage(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 1, bounds.height > 1 else { return nil }

        let targetScale: CGFloat = 2.0
        let longestEdge = max(bounds.width, bounds.height) * targetScale
        let clampedScale =
            longestEdge > maxRenderDimension
            ? maxRenderDimension / max(bounds.width, bounds.height)
            : targetScale

        let pixelWidth = max(1, Int((bounds.width * clampedScale).rounded()))
        let pixelHeight = max(1, Int((bounds.height * clampedScale).rounded()))

        guard
            let context = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            return nil
        }

        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        context.scaleBy(x: clampedScale, y: clampedScale)
        page.draw(with: .mediaBox, to: context)
        return context.makeImage()
    }
}
