import Foundation
import SutraCore

extension OfficeDocumentExtractor {
    func extractPPTX(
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

    func extractXLSX(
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

        let sharedStrings: [String] =
            if let ssData = entries["xl/sharedStrings.xml"] {
                try XLSXSharedStringsParser.parse(xmlData: ssData)
            } else {
                []
            }

        let sheetNames: [String] =
            if let wbData = entries["xl/workbook.xml"] {
                (try? XLSXWorkbookParser.parseSheetNames(xmlData: wbData)) ?? []
            } else {
                []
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
        let local = ooxmlLocalName(elementName)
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
        let local = ooxmlLocalName(elementName)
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
        let local = ooxmlLocalName(elementName)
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
        let local = ooxmlLocalName(elementName)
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
        if ooxmlLocalName(elementName) == "sheet", let name = attributeDict["name"] {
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
        let local = ooxmlLocalName(elementName)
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
        let local = ooxmlLocalName(elementName)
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
