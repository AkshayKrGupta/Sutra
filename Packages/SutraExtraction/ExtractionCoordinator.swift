import Foundation
import SutraCore
import SutraVision
import UniformTypeIdentifiers

/// Outcome of routing an `IndexedFile` through registered extractors.
public enum ExtractionOutcome: Sendable, Equatable {
    case extracted(ExtractedContent)
    case unsupported
}

/// Selects the appropriate `FileContentExtractor` for a file's `UTType` or extension.
public struct ExtractionCoordinator: Sendable {
    private static let canonicalTypesByExtension: [String: UTType] = {
        var table: [String: UTType] = [
            "txt": .plainText,
            "text": .plainText,
            "log": .plainText,
            "rtf": .rtf,
            "csv": .commaSeparatedText,
            "tsv": .tabSeparatedText,
            "json": .json,
            "pdf": .pdf,
            "jpg": .jpeg,
            "jpeg": .jpeg,
            "png": .png,
            "xml": .xml,
            "html": .html,
            "htm": .html,
            "eml": .emailMessage,
            "zip": .zip,
            "gz": .gzip,
            "tgz": .gzip,
        ]
        if let md = UTType("net.daringfireball.markdown") {
            table["md"] = md
            table["markdown"] = md
        }
        table["tar"] =
            UTType("public.tar-archive")
            ?? UTType(importedAs: "public.tar-archive", conformingTo: .archive)
        table["pages"] =
            UTType("com.apple.iwork.pages.sffpages")
            ?? UTType("com.apple.iwork.pages.pages")
            ?? UTType(importedAs: "com.apple.iwork.pages.sffpages", conformingTo: .zip)
        table["numbers"] =
            UTType("com.apple.iwork.numbers.sffnumbers")
            ?? UTType("com.apple.iwork.numbers.numbers")
            ?? UTType(importedAs: "com.apple.iwork.numbers.sffnumbers", conformingTo: .zip)
        table["key"] =
            UTType("com.apple.iwork.keynote.sffkey")
            ?? UTType("com.apple.iwork.keynote.key")
            ?? UTType(importedAs: "com.apple.iwork.keynote.sffkey", conformingTo: .zip)
        table["docx"] =
            UTType("org.openxmlformats.wordprocessingml.document")
            ?? UTType(
                importedAs: "org.openxmlformats.wordprocessingml.document", conformingTo: .zip)
        table["xlsx"] =
            UTType("org.openxmlformats.spreadsheetml.sheet")
            ?? UTType(importedAs: "org.openxmlformats.spreadsheetml.sheet", conformingTo: .zip)
        table["pptx"] =
            UTType("org.openxmlformats.presentationml.presentation")
            ?? UTType(
                importedAs: "org.openxmlformats.presentationml.presentation",
                conformingTo: .zip
            )
        if let heic = UTType("public.heic") {
            table["heic"] = heic
        }
        return table
    }()

    private let extractors: [any FileContentExtractor]

    public init(visionOCR: VisionOCRService = VisionOCRService()) {
        self.extractors = [
            RTFTextExtractor(),
            StructuredTextExtractor(),
            EmailDocumentExtractor(),
            PlainTextExtractor(),
            PDFTextExtractor(visionOCR: visionOCR),
            OfficeDocumentExtractor(),
            IWorkDocumentExtractor(),
            ArchiveTOCExtractor(),
            ImageOCRExtractor(visionOCR: visionOCR),
        ]
    }

    public init(extractors: [any FileContentExtractor]) {
        self.extractors = extractors
    }

    public func resolvedType(for file: IndexedFile) -> UTType {
        let ext = file.fileExtension.lowercased()
        if let canonical = Self.canonicalTypesByExtension[ext] {
            return canonical
        }
        if let stored = UTType(file.uti), !stored.isDynamic, stored != .data {
            return stored
        }
        if !ext.isEmpty, let byExt = UTType(filenameExtension: ext), !byExt.isDynamic {
            return byExt
        }
        return UTType(file.uti) ?? .data
    }

    public func supports(_ file: IndexedFile) -> Bool {
        let type = resolvedType(for: file)
        return extractors.contains(where: { $0.supports(type) })
    }

    public func extract(
        from file: IndexedFile,
        options: ExtractionOptions = ExtractionOptions()
    ) async throws -> ExtractionOutcome {
        let type = resolvedType(for: file)
        guard let extractor = extractors.first(where: { $0.supports(type) }) else {
            return .unsupported
        }
        let content = try await extractor.extract(from: file, options: options)
        return .extracted(content)
    }
}
