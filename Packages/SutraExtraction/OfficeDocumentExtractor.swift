import Foundation
import SutraCore
import UniformTypeIdentifiers

/// Extracts text from OOXML Office documents (DOCX, XLSX, PPTX) using bounded ZIP/XML parsing.
public struct OfficeDocumentExtractor: FileContentExtractor {
    public let identifier = "sutra.office-ooxml"
    public let version = "1.0.0"

    private static let docxType =
        UTType("org.openxmlformats.wordprocessingml.document")
        ?? UTType(importedAs: "org.openxmlformats.wordprocessingml.document", conformingTo: .zip)
    private static let xlsxType =
        UTType("org.openxmlformats.spreadsheetml.sheet")
        ?? UTType(importedAs: "org.openxmlformats.spreadsheetml.sheet", conformingTo: .zip)
    private static let pptxType =
        UTType("org.openxmlformats.presentationml.presentation")
        ?? UTType(importedAs: "org.openxmlformats.presentationml.presentation", conformingTo: .zip)

    public init() {}

    public func supports(_ type: UTType) -> Bool {
        let id = type.identifier
        if id == "org.openxmlformats.wordprocessingml.document"
            || id == "org.openxmlformats.spreadsheetml.sheet"
            || id == "org.openxmlformats.presentationml.presentation"
        {
            return true
        }
        if type.conforms(to: Self.docxType) { return true }
        if type.conforms(to: Self.xlsxType) { return true }
        if type.conforms(to: Self.pptxType) { return true }
        return false
    }

    public func extract(
        from file: IndexedFile,
        options: ExtractionOptions
    ) async throws -> ExtractedContent {
        let archiveData = try ExtractionFileReader.readData(
            from: file,
            maxBytes: options.maxFileSizeBytes
        )
        let limits = BoundedZipArchiveReader.Limits(
            maxEntries: options.maxArchiveEntries,
            maxSingleEntryBytes: min(16 * 1024 * 1024, Int(options.maxArchiveExpandedBytes)),
            maxTotalExpandedBytes: Int(options.maxArchiveExpandedBytes)
        )

        let ext = file.fileExtension.lowercased()
        let resolvedUTI = UTType(file.uti)
        let kind: ExtractedSourceKind
        if ext == "xlsx"
            || file.uti == "org.openxmlformats.spreadsheetml.sheet"
            || resolvedUTI?.conforms(to: Self.xlsxType) == true
        {
            kind = .xlsx
        } else if ext == "pptx"
            || file.uti == "org.openxmlformats.presentationml.presentation"
            || resolvedUTI?.conforms(to: Self.pptxType) == true
        {
            kind = .pptx
        } else {
            kind = .docx
        }

        switch kind {
        case .docx:
            return try extractDOCX(from: archiveData, limits: limits)
        case .pptx:
            return try extractPPTX(from: archiveData, limits: limits)
        case .xlsx:
            return try extractXLSX(from: archiveData, limits: limits)
        default:
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Unsupported Office document variant."
            )
        }
    }

    // MARK: - DOCX

    private func extractDOCX(
        from archiveData: Data,
        limits: BoundedZipArchiveReader.Limits
    ) throws -> ExtractedContent {
        let entries = try BoundedZipArchiveReader.readEntries(
            fromArchiveData: archiveData,
            matching: { name in
                name == "word/document.xml"
                    || (name.hasPrefix("word/header") && name.hasSuffix(".xml"))
                    || (name.hasPrefix("word/footer") && name.hasSuffix(".xml"))
            },
            limits: limits
        )

        guard let docXML = entries["word/document.xml"] else {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "DOCX archive is missing word/document.xml."
            )
        }

        var parts: [String] = []
        let bodyText = try WordXMLTextParser.parse(xmlData: docXML)
        if !bodyText.isEmpty {
            parts.append(bodyText)
        }

        let extraNames = entries.keys
            .filter { $0 != "word/document.xml" }
            .sorted()
        for name in extraNames {
            if let data = entries[name], let text = try? WordXMLTextParser.parse(xmlData: data),
                !text.isEmpty
            {
                parts.append(text)
            }
        }

        let fullText = parts.joined(separator: "\n")
        let page = ExtractedPage(
            pageNumber: 1,
            label: "Document",
            text: fullText,
            sourceKind: .docx
        )
        return ExtractedContent(
            fullText: fullText,
            pages: [page],
            extractorID: identifier,
            extractorVersion: version
        )
    }
}

// MARK: - Word XML Parser

private final class WordXMLTextParser: NSObject, XMLParserDelegate {
    private var paragraphs: [String] = []
    private var currentParagraph = ""
    private var currentRun = ""
    private var inTextElement = false

    static func parse(xmlData: Data) throws -> String {
        let delegate = WordXMLTextParser()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse() else {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Failed to parse Word XML content."
            )
        }
        return delegate.paragraphs.joined(separator: "\n")
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = ooxmlLocalName(elementName)
        if local == "p" {
            currentParagraph = ""
        } else if local == "t" {
            currentRun = ""
            inTextElement = true
        } else if local == "tab" {
            currentParagraph.append("\t")
        } else if local == "br" {
            currentParagraph.append("\n")
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inTextElement {
            currentRun.append(string)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = ooxmlLocalName(elementName)
        if local == "t" {
            currentParagraph.append(currentRun)
            currentRun = ""
            inTextElement = false
        } else if local == "p" {
            let trimmed = currentParagraph.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                paragraphs.append(trimmed)
            }
            currentParagraph = ""
        }
    }
}

func ooxmlLocalName(_ elementName: String) -> String {
    if let colonIndex = elementName.lastIndex(of: ":") {
        return String(elementName[elementName.index(after: colonIndex)...])
    }
    return elementName
}
