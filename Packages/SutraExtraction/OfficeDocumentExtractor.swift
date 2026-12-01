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

    // MARK: - PPTX

    private func extractPPTX(
        from archiveData: Data,
        limits: BoundedZipArchiveReader.Limits
    ) throws -> ExtractedContent {
        let entries = try BoundedZipArchiveReader.readEntries(
            fromArchiveData: archiveData,
            matching: { name in
                (name.hasPrefix("ppt/slides/slide") && name.hasSuffix(".xml"))
                    || (name.hasPrefix("ppt/notesSlides/notesSlide") && name.hasSuffix(".xml"))
            },
            limits: limits
        )

        let slideEntries = entries.keys
            .compactMap { name -> (number: Int, name: String)? in
                guard
                    let number = Self.extractTrailingNumber(
                        in: name,
                        prefix: "ppt/slides/slide",
                        suffix: ".xml"
                    )
                else {
                    return nil
                }
                return (number, name)
            }
            .sorted { $0.number < $1.number }

        var pages: [ExtractedPage] = []
        for slide in slideEntries {
            guard let xml = entries[slide.name] else { continue }
            var text = try PresentationXMLTextParser.parse(xmlData: xml)
            let notesKey = "ppt/notesSlides/notesSlide\(slide.number).xml"
            if let notesData = entries[notesKey],
                let notesText = try? PresentationXMLTextParser.parse(xmlData: notesData),
                !notesText.isEmpty
            {
                text = text.isEmpty ? notesText : "\(text)\n\(notesText)"
            }
            pages.append(
                ExtractedPage(
                    pageNumber: slide.number,
                    label: "Slide \(slide.number)",
                    text: text,
                    sourceKind: .pptx
                )
            )
        }

        let fullText = pages.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        return ExtractedContent(
            fullText: fullText,
            pages: pages,
            extractorID: identifier,
            extractorVersion: version
        )
    }

    // MARK: - XLSX

    private func extractXLSX(
        from archiveData: Data,
        limits: BoundedZipArchiveReader.Limits
    ) throws -> ExtractedContent {
        let entries = try BoundedZipArchiveReader.readEntries(
            fromArchiveData: archiveData,
            matching: { name in
                name == "xl/sharedStrings.xml"
                    || name == "xl/workbook.xml"
                    || (name.hasPrefix("xl/worksheets/sheet") && name.hasSuffix(".xml"))
            },
            limits: limits
        )

        let sharedStrings: [String]
        if let ssData = entries["xl/sharedStrings.xml"] {
            sharedStrings = try XLSXSharedStringsParser.parse(xmlData: ssData)
        } else {
            sharedStrings = []
        }

        let sheetNames: [String]
        if let wbData = entries["xl/workbook.xml"] {
            sheetNames = (try? XLSXWorkbookParser.parseSheetNames(xmlData: wbData)) ?? []
        } else {
            sheetNames = []
        }

        let sheetEntries = entries.keys
            .compactMap { name -> (number: Int, name: String)? in
                guard
                    let number = Self.extractTrailingNumber(
                        in: name,
                        prefix: "xl/worksheets/sheet",
                        suffix: ".xml"
                    )
                else {
                    return nil
                }
                return (number, name)
            }
            .sorted { $0.number < $1.number }

        var pages: [ExtractedPage] = []
        for sheet in sheetEntries {
            guard let xml = entries[sheet.name] else { continue }
            let sheetText = try XLSXWorksheetParser.parse(
                xmlData: xml,
                sharedStrings: sharedStrings
            )
            let label =
                (sheet.number - 1 < sheetNames.count && sheet.number >= 1)
                ? sheetNames[sheet.number - 1]
                : "Sheet \(sheet.number)"

            pages.append(
                ExtractedPage(
                    pageNumber: sheet.number,
                    label: label,
                    text: sheetText,
                    sourceKind: .xlsx
                )
            )
        }

        let fullText = pages.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        return ExtractedContent(
            fullText: fullText,
            pages: pages,
            extractorID: identifier,
            extractorVersion: version
        )
    }

    private static func extractTrailingNumber(
        in value: String,
        prefix: String,
        suffix: String
    ) -> Int? {
        guard value.hasPrefix(prefix), value.hasSuffix(suffix) else { return nil }
        let start = value.index(value.startIndex, offsetBy: prefix.count)
        let end = value.index(value.endIndex, offsetBy: -suffix.count)
        guard start < end else { return nil }
        return Int(value[start..<end])
    }
}

// MARK: - OOXML XML Parsers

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
        let local = localName(elementName)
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
        let local = localName(elementName)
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

private final class PresentationXMLTextParser: NSObject, XMLParserDelegate {
    private var lines: [String] = []
    private var currentParagraph = ""
    private var currentRun = ""
    private var inTextElement = false

    static func parse(xmlData: Data) throws -> String {
        let delegate = PresentationXMLTextParser()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse() else {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Failed to parse PowerPoint slide XML."
            )
        }
        return delegate.lines.joined(separator: "\n")
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = localName(elementName)
        if local == "p" {
            currentParagraph = ""
        } else if local == "t" {
            currentRun = ""
            inTextElement = true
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
        let local = localName(elementName)
        if local == "t" {
            currentParagraph.append(currentRun)
            currentRun = ""
            inTextElement = false
        } else if local == "p" {
            let trimmed = currentParagraph.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                lines.append(trimmed)
            }
            currentParagraph = ""
        }
    }
}

private final class XLSXSharedStringsParser: NSObject, XMLParserDelegate {
    private var strings: [String] = []
    private var currentSI = ""
    private var inText = false

    static func parse(xmlData: Data) throws -> [String] {
        let delegate = XLSXSharedStringsParser()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse() else {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Failed to parse XLSX shared strings."
            )
        }
        return delegate.strings
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = localName(elementName)
        if local == "si" {
            currentSI = ""
        } else if local == "t" {
            inText = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText {
            currentSI.append(string)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = localName(elementName)
        if local == "t" {
            inText = false
        } else if local == "si" {
            strings.append(currentSI)
            currentSI = ""
        }
    }
}

private final class XLSXWorkbookParser: NSObject, XMLParserDelegate {
    private var sheetNames: [String] = []

    static func parseSheetNames(xmlData: Data) throws -> [String] {
        let delegate = XLSXWorkbookParser()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse() else { return [] }
        return delegate.sheetNames
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if localName(elementName) == "sheet", let name = attributeDict["name"] {
            sheetNames.append(name)
        }
    }
}

private final class XLSXWorksheetParser: NSObject, XMLParserDelegate {
    private let sharedStrings: [String]
    private var rows: [String] = []
    private var currentRow: [String] = []
    private var currentCellType: String?
    private var currentValue = ""
    private var captureValue = false

    init(sharedStrings: [String]) {
        self.sharedStrings = sharedStrings
    }

    static func parse(xmlData: Data, sharedStrings: [String]) throws -> String {
        let delegate = XLSXWorksheetParser(sharedStrings: sharedStrings)
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse() else {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Failed to parse XLSX worksheet XML."
            )
        }
        return delegate.rows.joined(separator: "\n")
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = localName(elementName)
        if local == "row" {
            currentRow = []
        } else if local == "c" {
            currentCellType = attributeDict["t"]
            currentValue = ""
        } else if local == "v" || local == "t" {
            captureValue = true
            currentValue = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if captureValue {
            currentValue.append(string)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = localName(elementName)
        if local == "v" || local == "t" {
            captureValue = false
        } else if local == "c" {
            let trimmed = currentValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if currentCellType == "s", let index = Int(trimmed), index >= 0,
                index < sharedStrings.count
            {
                currentRow.append(sharedStrings[index])
            } else if !trimmed.isEmpty {
                currentRow.append(trimmed)
            }
            currentCellType = nil
            currentValue = ""
        } else if local == "row" {
            if !currentRow.isEmpty {
                rows.append(currentRow.joined(separator: "\t"))
            }
            currentRow = []
        }
    }
}

private func localName(_ elementName: String) -> String {
    if let colonIndex = elementName.lastIndex(of: ":") {
        return String(elementName[elementName.index(after: colonIndex)...])
    }
    return elementName
}
