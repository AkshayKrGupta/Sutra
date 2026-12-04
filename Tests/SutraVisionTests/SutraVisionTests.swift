import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import SutraCore
@testable import SutraVision

@Suite("SutraVision OCR Tests")
struct SutraVisionTests {
    @Test("Vision text recognition availability reports true on supported macOS")
    func visionAvailability() {
        #expect(VisionOCRService.isAvailable())
    }

    @Test("Vision OCR recognizes rendered English text from PNG image")
    func recognizeTextInRenderedPNG() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "SutraVisionTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let imageURL = tempDir.appending(path: "sample-ocr.png")
        let image = try renderTextImage(text: "SUTRA INVOICE 2026")
        try writePNG(image, to: imageURL)

        let ocr = VisionOCRService()
        let output = try ocr.recognizeText(atImageURL: imageURL, level: .accurate)
        let normalized = output.text.uppercased()
        #expect(normalized.contains("SUTRA"))
        #expect(normalized.contains("INVOICE"))
        #expect(output.recognitionLevel == "accurate")
    }

    private func renderTextImage(text: String) throws -> CGImage {
        let width = 900
        let height = 240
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
            throw SutraError(code: .ocrFailed, userMessage: "Failed to allocate bitmap context.")
        }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 48, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(
                red: 0,
                green: 0,
                blue: 0,
                alpha: 1
            ),
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        ctx.textPosition = CGPoint(x: 40, y: 95)
        CTLineDraw(line, ctx)

        guard let cgImage = ctx.makeImage() else {
            throw SutraError(code: .ocrFailed, userMessage: "Failed to render CGImage.")
        }
        return cgImage
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        guard
            let dest = CGImageDestinationCreateWithURL(
                url as CFURL,
                UTType.png.identifier as CFString,
                1,
                nil
            )
        else {
            throw SutraError(code: .ocrFailed, userMessage: "Failed to create PNG destination.")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw SutraError(code: .ocrFailed, userMessage: "Failed to finalize PNG.")
        }
    }

    @Test(
        "VisionFeatureService extracts matching dHash and close feature prints for near-identical images"
    )
    func visionFeatureSimilarity() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "SutraVisionFeat-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let urlA = tempDir.appending(path: "a.png")
        let urlB = tempDir.appending(path: "b.png")
        let urlC = tempDir.appending(path: "c.png")

        try writePNG(try renderTextImage(text: "QUARTERLY REPORT 2026"), to: urlA)
        try writePNG(try renderTextImage(text: "QUARTERLY REPORT 2026."), to: urlB)
        try writePNG(try renderSolidBlockImage(), to: urlC)

        let service = VisionFeatureService()
        let sigA = try service.extractSignature(atImageURL: urlA)
        let sigB = try service.extractSignature(atImageURL: urlB)
        let sigC = try service.extractSignature(atImageURL: urlC)

        let hamAB = VisionFeatureService.hammingDistance(between: sigA.dHashHex, and: sigB.dHashHex)
        #expect((hamAB ?? 64) <= 10)

        if let dataA = sigA.featurePrintData, let dataB = sigB.featurePrintData,
            let dataC = sigC.featurePrintData
        {
            let distAB = try #require(
                VisionFeatureService.featureDistance(between: dataA, and: dataB))
            let distAC = try #require(
                VisionFeatureService.featureDistance(between: dataA, and: dataC))
            #expect(distAB < distAC)
        } else {
            Issue.record("Expected archived Vision feature print data for generated PNGs")
        }
    }

    private func renderSolidBlockImage() throws -> CGImage {
        let width = 900
        let height = 240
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
            throw SutraError(code: .ocrFailed, userMessage: "Failed to allocate bitmap context.")
        }
        ctx.setFillColor(CGColor(red: 0.1, green: 0.25, blue: 0.55, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 0.9, green: 0.4, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: 120, y: 40, width: 660, height: 160))
        guard let cgImage = ctx.makeImage() else {
            throw SutraError(code: .ocrFailed, userMessage: "Failed to render CGImage.")
        }
        return cgImage
    }
}
