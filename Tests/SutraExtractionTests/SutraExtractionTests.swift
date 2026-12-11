import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
import UniformTypeIdentifiers
import zlib

@testable import SutraCore
@testable import SutraExtraction

@Suite("SutraExtraction Document & Archive Safety Tests")
struct SutraExtractionTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "SutraExtractTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeIndexedFile(url: URL, uti: String) -> IndexedFile {
        let path = SutraStoragePaths.normalizedPath(for: url, resolvingSymlinks: false)
        let size =
            (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return IndexedFile(
            rootID: UUID(),
            identity: FileIdentity(revisionToken: "\(size):1"),
            path: path,
            filename: url.lastPathComponent,
            fileExtension: url.pathExtension.lowercased(),
            uti: uti,
            sizeBytes: size,
            createdAt: Date(),
            modifiedAt: Date()
        )
    }

    @Test("PlainText, Markdown, RTF, CSV, and JSON extractors handle fixture corpus cleanly")
    func textStructuredAndRTFExtractors() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let coordinator = ExtractionCoordinator()

        let txtURL = dir.appending(path: "notes.txt")
        try Data("Quarterly engineering roadmap".utf8).write(to: txtURL)
        let txtOutcome = try await coordinator.extract(
            from: makeIndexedFile(url: txtURL, uti: UTType.plainText.identifier)
        )
        guard case .extracted(let txtContent) = txtOutcome else {
            Issue.record("Expected TXT extraction")
            return
        }
        #expect(txtContent.fullText.contains("Quarterly engineering roadmap"))
        #expect(txtContent.pages.first?.sourceKind == .plainText)

        let mdURL = dir.appending(path: "guide.md")
        try Data("# Sutra Guide\nLocal-first search.".utf8).write(to: mdURL)
        let mdOutcome = try await coordinator.extract(
            from: makeIndexedFile(url: mdURL, uti: "net.daringfireball.markdown")
        )
        guard case .extracted(let mdContent) = mdOutcome else {
            Issue.record("Expected Markdown extraction")
            return
        }
        #expect(mdContent.pages.first?.sourceKind == .markdown)
        #expect(mdContent.fullText.contains("Local-first search."))

        let rtfURL = dir.appending(path: "memo.rtf")
        let rtfBody =
            #"{\rtf1\ansi{\fonttbl\f0 Helvetica;}{\colortbl;\red0\green0\blue0;}Hello \b Sutra\b0\par Line two \u8212? dash}"#
        try Data(rtfBody.utf8).write(to: rtfURL)
        let rtfOutcome = try await coordinator.extract(
            from: makeIndexedFile(url: rtfURL, uti: UTType.rtf.identifier)
        )
        guard case .extracted(let rtfContent) = rtfOutcome else {
            Issue.record("Expected RTF extraction")
            return
        }
        #expect(!rtfContent.fullText.contains("Helvetica"))
        #expect(rtfContent.fullText.contains("Hello"))
        #expect(rtfContent.fullText.contains("Line two"))
        #expect(rtfContent.pages.first?.sourceKind == .rtf)

        let csvURL = dir.appending(path: "expenses.csv")
        try Data("item,amount\nCoffee,5\n".utf8).write(to: csvURL)
        let csvOutcome = try await coordinator.extract(
            from: makeIndexedFile(url: csvURL, uti: UTType.commaSeparatedText.identifier)
        )
        guard case .extracted(let csvContent) = csvOutcome else {
            Issue.record("Expected CSV extraction")
            return
        }
        #expect(csvContent.pages.first?.sourceKind == .csv)
        #expect(csvContent.fullText.contains("Coffee,5"))

        let badJSONURL = dir.appending(path: "broken.json")
        try Data("{not valid json: \"hello\"".utf8).write(to: badJSONURL)
        let jsonOutcome = try await coordinator.extract(
            from: makeIndexedFile(url: badJSONURL, uti: UTType.json.identifier)
        )
        guard case .extracted(let jsonContent) = jsonOutcome else {
            Issue.record("Expected JSON fallback extraction")
            return
        }
        #expect(!jsonContent.warnings.isEmpty)
        #expect(jsonContent.fullText.contains("hello"))
    }

    @Test("PDFKit extracts embedded text and falls back to Vision OCR for scanned PDF pages")
    func pdfTextAndScannedPageOCR() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdfURL = dir.appending(path: "hybrid.pdf")
        try writeHybridPDF(
            to: pdfURL,
            embeddedText: "Embedded Page One Architecture Spec",
            scannedText: "SCANNED RECEIPT TOTAL 420"
        )

        let coordinator = ExtractionCoordinator()
        let outcome = try await coordinator.extract(
            from: makeIndexedFile(url: pdfURL, uti: UTType.pdf.identifier)
        )
        guard case .extracted(let content) = outcome else {
            Issue.record("Expected PDF extraction")
            return
        }

        #expect(content.pages.count == 2)
        #expect(content.pages[0].pageNumber == 1)
        #expect(content.pages[0].sourceKind == .pdfText)
        #expect(content.pages[0].text.contains("Embedded Page One"))

        #expect(content.pages[1].pageNumber == 2)
        #expect(content.pages[1].sourceKind == .ocrPDFPage)
        #expect(content.pages[1].text.uppercased().contains("SCANNED"))
    }

    @Test("Office extractor parses DOCX, PPTX slides, and XLSX sheets via bounded ZIP/XML")
    func officeOOXMLExtraction() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let coordinator = ExtractionCoordinator()

        // DOCX
        let docxURL = dir.appending(path: "proposal.docx")
        let wordXML = """
            <?xml version="1.0" encoding="UTF-8"?>
            <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
              <w:body>
                <w:p><w:r><w:t>Project Sutra Charter</w:t></w:r></w:p>
                <w:p><w:r><w:t>Offline local indexing</w:t></w:r></w:p>
              </w:body>
            </w:document>
            """
        try makeMinimalZip(entries: [("word/document.xml", Data(wordXML.utf8), true)])
            .write(to: docxURL)
        let docxOutcome = try await coordinator.extract(
            from: makeIndexedFile(
                url: docxURL,
                uti: "org.openxmlformats.wordprocessingml.document"
            )
        )
        guard case .extracted(let docxContent) = docxOutcome else {
            Issue.record("Expected DOCX extraction")
            return
        }
        #expect(docxContent.fullText.contains("Project Sutra Charter"))
        #expect(docxContent.pages.first?.sourceKind == .docx)

        // PPTX
        let pptxURL = dir.appending(path: "deck.pptx")
        let slide1 = """
            <?xml version="1.0" encoding="UTF-8"?>
            <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
              <p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>Slide One Overview</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld>
            </p:sld>
            """
        let slide2 = """
            <?xml version="1.0" encoding="UTF-8"?>
            <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
              <p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>Slide Two Roadmap</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld>
            </p:sld>
            """
        try makeMinimalZip(entries: [
            ("ppt/slides/slide2.xml", Data(slide2.utf8), true),
            ("ppt/slides/slide1.xml", Data(slide1.utf8), true),
        ]).write(to: pptxURL)
        let pptxOutcome = try await coordinator.extract(
            from: makeIndexedFile(
                url: pptxURL,
                uti: "org.openxmlformats.presentationml.presentation"
            )
        )
        guard case .extracted(let pptxContent) = pptxOutcome else {
            Issue.record("Expected PPTX extraction")
            return
        }
        #expect(pptxContent.pages.count == 2)
        #expect(pptxContent.pages[0].label == "Slide 1")
        #expect(pptxContent.pages[0].text.contains("Slide One Overview"))
        #expect(pptxContent.pages[1].label == "Slide 2")
        #expect(pptxContent.pages[1].text.contains("Slide Two Roadmap"))

        // XLSX
        let xlsxURL = dir.appending(path: "budget.xlsx")
        let sharedStrings = """
            <?xml version="1.0" encoding="UTF-8"?>
            <sst><si><t>Category</t></si><si><t>Hardware</t></si></sst>
            """
        let workbook = """
            <?xml version="1.0" encoding="UTF-8"?>
            <workbook><sheets><sheet name="Summary" sheetId="1"/></sheets></workbook>
            """
        let sheet1 = """
            <?xml version="1.0" encoding="UTF-8"?>
            <worksheet><sheetData>
              <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>
              <row r="2"><c r="A2"><v>1500</v></c></row>
            </sheetData></worksheet>
            """
        try makeMinimalZip(entries: [
            ("xl/sharedStrings.xml", Data(sharedStrings.utf8), true),
            ("xl/workbook.xml", Data(workbook.utf8), true),
            ("xl/worksheets/sheet1.xml", Data(sheet1.utf8), true),
        ]).write(to: xlsxURL)
        let xlsxOutcome = try await coordinator.extract(
            from: makeIndexedFile(
                url: xlsxURL,
                uti: "org.openxmlformats.spreadsheetml.sheet"
            )
        )
        guard case .extracted(let xlsxContent) = xlsxOutcome else {
            Issue.record("Expected XLSX extraction")
            return
        }
        #expect(xlsxContent.pages.first?.label == "Summary")
        #expect(xlsxContent.fullText.contains("Hardware"))
        #expect(xlsxContent.fullText.contains("1500"))
    }

    @Test("BoundedZipArchiveReader rejects archive bombs exceeding expanded byte limits")
    func rejectsArchiveBomb() throws {
        let largePayload = Data(repeating: UInt8(ascii: "A"), count: 128 * 1024)
        let zipData = try makeMinimalZip(entries: [
            ("word/document.xml", largePayload, true)
        ])

        let strictLimits = BoundedZipArchiveReader.Limits(
            maxEntries: 64,
            maxSingleEntryBytes: 32 * 1024,
            maxTotalExpandedBytes: 32 * 1024
        )

        do {
            _ = try BoundedZipArchiveReader.readEntries(
                fromArchiveData: zipData,
                matching: { _ in true },
                limits: strictLimits
            )
            Issue.record("Expected archive bomb to be rejected")
        } catch let error as SutraError {
            #expect(error.code == .archiveLimitExceeded)
        }
    }

    @Test("Unsupported binary returns unsupported outcome without crashing")
    func unsupportedBinarySkippedCleanly() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let binURL = dir.appending(path: "archive.bin")
        try Data([0x00, 0x01, 0x02, 0xFF]).write(to: binURL)

        let coordinator = ExtractionCoordinator()
        let outcome = try await coordinator.extract(
            from: makeIndexedFile(url: binURL, uti: UTType.data.identifier)
        )
        #expect(outcome == .unsupported)
    }

    @Test("Apple iWork, EML, and non-recursive ZIP/TAR/GZ TOC extractors succeed cleanly")
    func m10RicherFormatExtractors() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let coordinator = ExtractionCoordinator()

        // 1. Apple Pages archive containing XML & binary .iwa text runs
        let pagesData = try makeMinimalZip(entries: [
            (
                name: "index.xml",
                data: Data("<sl:document><p>Quarterly Board Memo</p></sl:document>".utf8),
                compress: true
            ),
            (
                name: "Index/Document.iwa",
                data: Data([0x00, 0x0A, 0x00, 0x00]) + Data("Revenue forecast 2026".utf8),
                compress: true
            ),
        ])
        let pagesURL = dir.appending(path: "memo.pages")
        try pagesData.write(to: pagesURL)
        let pagesOutcome = try await coordinator.extract(
            from: makeIndexedFile(url: pagesURL, uti: "com.apple.iwork.pages.sffpages")
        )
        guard case .extracted(let pagesContent) = pagesOutcome else {
            Issue.record("Expected iWork extraction")
            return
        }
        #expect(pagesContent.pages.first?.sourceKind == .iwork)
        #expect(pagesContent.fullText.contains("Quarterly Board Memo"))
        #expect(pagesContent.fullText.contains("Revenue forecast 2026"))

        // 2. RFC 5322 .eml with multipart HTML body
        let emlBody = """
            Subject: Contract Renewal\r
            From: alice@example.com\r
            To: bob@example.com\r
            Date: Fri, 11 Dec 2026 10:00:00 +0000\r
            Content-Type: multipart/alternative; boundary="sutra-boundary"\r
            \r
            --sutra-boundary\r
            Content-Type: text/html; charset=utf-8\r
            \r
            <p>Please review the <strong>signed renewal</strong> terms.</p>\r
            --sutra-boundary--\r
            """
        let emlURL = dir.appending(path: "renewal.eml")
        try Data(emlBody.utf8).write(to: emlURL)
        let emlOutcome = try await coordinator.extract(
            from: makeIndexedFile(url: emlURL, uti: UTType.emailMessage.identifier)
        )
        guard case .extracted(let emlContent) = emlOutcome else {
            Issue.record("Expected EML extraction")
            return
        }
        #expect(emlContent.pages.first?.sourceKind == .email)
        #expect(emlContent.fullText.contains("Subject: Contract Renewal"))
        #expect(emlContent.fullText.contains("From: alice@example.com"))
        #expect(emlContent.fullText.contains("signed renewal"))

        // 3. ZIP, TAR, and GZ archive TOC without disk extraction
        let zipData = try makeMinimalZip(entries: [
            (name: "src/main.swift", data: Data("print(1)".utf8), compress: true),
            (name: "nested/inner.zip", data: Data("nested".utf8), compress: false),
        ])
        let zipURL = dir.appending(path: "bundle.zip")
        try zipData.write(to: zipURL)
        let zipOutcome = try await coordinator.extract(
            from: makeIndexedFile(url: zipURL, uti: UTType.zip.identifier)
        )
        guard case .extracted(let zipContent) = zipOutcome else {
            Issue.record("Expected ZIP TOC extraction")
            return
        }
        #expect(zipContent.pages.first?.sourceKind == .archiveTOC)
        #expect(zipContent.fullText.contains("src/main.swift (8 bytes)"))
        #expect(zipContent.fullText.contains("nested/inner.zip"))

        let tarData = makeMinimalTar(entryName: "docs/readme.md", payload: Data("Hello TAR".utf8))
        let tarURL = dir.appending(path: "archive.tar")
        try tarData.write(to: tarURL)
        let tarOutcome = try await coordinator.extract(
            from: makeIndexedFile(url: tarURL, uti: "public.tar-archive")
        )
        guard case .extracted(let tarContent) = tarOutcome else {
            Issue.record("Expected TAR TOC extraction")
            return
        }
        #expect(tarContent.pages.first?.sourceKind == .archiveTOC)
        #expect(tarContent.fullText.contains("docs/readme.md (9 bytes)"))

        let gzData = makeMinimalGzip(originalFilename: "report.csv", uncompressedSize: 512)
        let gzURL = dir.appending(path: "report.csv.gz")
        try gzData.write(to: gzURL)
        let gzOutcome = try await coordinator.extract(
            from: makeIndexedFile(url: gzURL, uti: UTType.gzip.identifier)
        )
        guard case .extracted(let gzContent) = gzOutcome else {
            Issue.record("Expected GZ TOC extraction")
            return
        }
        #expect(gzContent.pages.first?.sourceKind == .archiveTOC)
        #expect(gzContent.fullText.contains("Original filename: report.csv"))
        #expect(gzContent.fullText.contains("512 bytes"))
    }

    // MARK: - Test Fixtures

    private func makeMinimalTar(entryName: String, payload: Data) -> Data {
        var header = [UInt8](repeating: 0, count: 512)
        let nameBytes = Array(entryName.utf8.prefix(100))
        header.replaceSubrange(0..<nameBytes.count, with: nameBytes)
        let octalSize = String(format: "%011o", payload.count)
        let sizeBytes = Array(octalSize.utf8)
        header.replaceSubrange(124..<(124 + sizeBytes.count), with: sizeBytes)
        header[156] = UInt8(ascii: "0")

        var tar = Data(header)
        tar.append(payload)
        let pad = (512 - (payload.count % 512)) % 512
        if pad > 0 { tar.append(Data(repeating: 0, count: pad)) }
        tar.append(Data(repeating: 0, count: 1024))
        return tar
    }

    private func makeMinimalGzip(originalFilename: String, uncompressedSize: UInt32) -> Data {
        var gz = Data([0x1F, 0x8B, 0x08, 0x08, 0, 0, 0, 0, 0, 0x03])
        gz.append(Data(originalFilename.utf8))
        gz.append(0x00)
        gz.append(contentsOf: [0x03, 0x00])  // minimal empty deflate block
        gz.appendUInt32(0)
        gz.appendUInt32(uncompressedSize)
        return gz
    }

    private func writeHybridPDF(
        to url: URL,
        embeddedText: String,
        scannedText: String
    ) throws {
        var pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(url: url as CFURL),
            let pdfContext = CGContext(consumer: consumer, mediaBox: &pageRect, nil)
        else {
            throw SutraError(code: .extractionFailed, userMessage: "Failed to create test PDF.")
        }

        // Page 1: real vector text
        pdfContext.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font
        ]
        let line1 = CTLineCreateWithAttributedString(
            NSAttributedString(string: embeddedText, attributes: attrs)
        )
        pdfContext.textPosition = CGPoint(x: 48, y: 700)
        CTLineDraw(line1, pdfContext)
        pdfContext.endPDFPage()

        // Page 2: rasterized image only (no embedded text)
        pdfContext.beginPDFPage(nil)
        if let raster = try? renderRasterText(scannedText) {
            pdfContext.draw(raster, in: CGRect(x: 40, y: 500, width: 530, height: 140))
        }
        pdfContext.endPDFPage()
        pdfContext.closePDF()
    }

    private func renderRasterText(_ text: String) throws -> CGImage {
        let width = 900
        let height = 220
        guard
            let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            throw SutraError(code: .ocrFailed, userMessage: "Failed to create bitmap.")
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 42, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(
                red: 0,
                green: 0,
                blue: 0,
                alpha: 1
            ),
        ]
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: attrs)
        )
        ctx.textPosition = CGPoint(x: 30, y: 90)
        CTLineDraw(line, ctx)
        guard let image = ctx.makeImage() else {
            throw SutraError(code: .ocrFailed, userMessage: "Failed to make CGImage.")
        }
        return image
    }

    private func makeMinimalZip(
        entries: [(name: String, data: Data, compress: Bool)]
    ) throws
        -> Data
    {
        var archive = Data()
        var centralDirectory = Data()

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let method: UInt16 = entry.compress ? 8 : 0
            let payload = entry.compress ? try rawDeflate(entry.data) : entry.data
            let crc = crc32(0, entry.data)
            let localOffset = UInt32(archive.count)

            // Local file header
            archive.appendUInt32(0x0403_4b50)
            archive.appendUInt16(20)
            archive.appendUInt16(0)
            archive.appendUInt16(method)
            archive.appendUInt16(0)
            archive.appendUInt16(0)
            archive.appendUInt32(crc)
            archive.appendUInt32(UInt32(payload.count))
            archive.appendUInt32(UInt32(entry.data.count))
            archive.appendUInt16(UInt16(nameData.count))
            archive.appendUInt16(0)
            archive.append(nameData)
            archive.append(payload)

            // Central directory header
            centralDirectory.appendUInt32(0x0201_4b50)
            centralDirectory.appendUInt16(20)
            centralDirectory.appendUInt16(20)
            centralDirectory.appendUInt16(0)
            centralDirectory.appendUInt16(method)
            centralDirectory.appendUInt16(0)
            centralDirectory.appendUInt16(0)
            centralDirectory.appendUInt32(crc)
            centralDirectory.appendUInt32(UInt32(payload.count))
            centralDirectory.appendUInt32(UInt32(entry.data.count))
            centralDirectory.appendUInt16(UInt16(nameData.count))
            centralDirectory.appendUInt16(0)
            centralDirectory.appendUInt16(0)
            centralDirectory.appendUInt16(0)
            centralDirectory.appendUInt16(0)
            centralDirectory.appendUInt32(0)
            centralDirectory.appendUInt32(localOffset)
            centralDirectory.append(nameData)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        archive.append(centralDirectory)

        // End of central directory
        archive.appendUInt32(0x0605_4b50)
        archive.appendUInt16(0)
        archive.appendUInt16(0)
        archive.appendUInt16(UInt16(entries.count))
        archive.appendUInt16(UInt16(entries.count))
        archive.appendUInt32(cdSize)
        archive.appendUInt32(cdOffset)
        archive.appendUInt16(0)
        return archive
    }

    private func rawDeflate(_ input: Data) throws -> Data {
        var stream = z_stream()
        let rc = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            -MAX_WBITS,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard rc == Z_OK else {
            throw SutraError(code: .extractionFailed, userMessage: "deflateInit2_ failed")
        }
        defer { deflateEnd(&stream) }

        var out = Data()
        let chunkSize = 16_384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        try input.withUnsafeBytes { rawIn in
            if let base = rawIn.bindMemory(to: Bytef.self).baseAddress {
                stream.next_in = UnsafeMutablePointer<Bytef>(mutating: base)
                stream.avail_in = uInt(rawIn.count)
            }
            repeat {
                try buffer.withUnsafeMutableBytes { rawOut in
                    guard let outPtr = rawOut.bindMemory(to: Bytef.self).baseAddress else { return }
                    stream.next_out = outPtr
                    stream.avail_out = uInt(chunkSize)
                    let status = deflate(&stream, Z_FINISH)
                    if status == Z_STREAM_ERROR {
                        throw SutraError(code: .extractionFailed, userMessage: "deflate error")
                    }
                    let have = chunkSize - Int(stream.avail_out)
                    if have > 0 {
                        out.append(outPtr, count: have)
                    }
                }
            } while stream.avail_out == 0
        }
        return out
    }

    private func crc32(_ seed: UInt32, _ data: Data) -> UInt32 {
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: Bytef.self).baseAddress else { return seed }
            return UInt32(zlib.crc32(uLong(seed), base, uInt(raw.count)))
        }
    }
}

extension Data {
    fileprivate mutating func appendUInt16(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    fileprivate mutating func appendUInt32(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
