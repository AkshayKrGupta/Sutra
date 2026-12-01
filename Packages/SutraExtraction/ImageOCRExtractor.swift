import Foundation
import SutraCore
import SutraVision
import UniformTypeIdentifiers

/// Performs Vision OCR on supported image formats (`JPEG`, `PNG`, `HEIC`).
public struct ImageOCRExtractor: FileContentExtractor {
    public let identifier = "sutra.vision-image-ocr"
    public let version = "1.0.0"

    private static let heicType = UTType("public.heic")
    private let visionOCR: VisionOCRService

    public init(visionOCR: VisionOCRService = VisionOCRService()) {
        self.visionOCR = visionOCR
    }

    public func supports(_ type: UTType) -> Bool {
        if type.conforms(to: .jpeg) || type.conforms(to: .png) {
            return true
        }
        if let heic = Self.heicType, type.conforms(to: heic) {
            return true
        }
        return false
    }

    public func extract(
        from file: IndexedFile,
        options: ExtractionOptions
    ) async throws -> ExtractedContent {
        guard options.enableOCR else {
            return ExtractedContent(
                fullText: "",
                pages: [],
                extractorID: identifier,
                extractorVersion: version,
                warnings: ["OCR disabled by options."]
            )
        }

        let url = URL(fileURLWithPath: file.path)
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        let actualSize = Int64(values?.fileSize ?? Int(file.sizeBytes))
        if actualSize > options.maxFileSizeBytes {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Image exceeds size limit (\(options.maxFileSizeBytes) bytes)."
            )
        }

        let ocr = try visionOCR.recognizeText(atImageURL: url, level: options.ocrRecognitionLevel)
        let trimmed = ocr.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let page = ExtractedPage(
            pageNumber: 1,
            label: "Image",
            text: trimmed,
            sourceKind: .ocrImage,
            recognitionLevel: ocr.recognitionLevel,
            detectedLanguage: ocr.detectedLanguage
        )

        return ExtractedContent(
            fullText: trimmed,
            pages: [page],
            extractorID: identifier,
            extractorVersion: version,
            warnings: ocr.warnings
        )
    }
}
