import CoreGraphics
import Foundation
import ImageIO
import NaturalLanguage
import SutraCore
import Vision

/// Output from Vision text recognition on an image or rendered PDF page.
public struct OCROutput: Sendable, Equatable {
    public let text: String
    public let recognitionLevel: String
    public let detectedLanguage: String?
    public let warnings: [String]

    public init(
        text: String,
        recognitionLevel: String,
        detectedLanguage: String? = nil,
        warnings: [String] = []
    ) {
        self.text = text
        self.recognitionLevel = recognitionLevel
        self.detectedLanguage = detectedLanguage
        self.warnings = warnings
    }
}

/// On-device Apple Vision OCR wrapper (`PID/TECHNICAL_DESIGN.md` section 4).
///
/// Strictly independent of Apple Foundation Models (`ADR-007`) and free of GUI frameworks.
public struct VisionOCRService: Sendable {
    private let logger = SutraLogger(category: .vision)

    public init() {}

    /// Reports whether Apple Vision text recognition is supported in the current runtime.
    public static func isAvailable() -> Bool {
        let request = VNRecognizeTextRequest()
        return !((try? request.supportedRecognitionLanguages()) ?? []).isEmpty
    }

    public func recognizeText(
        atImageURL url: URL,
        level: OCRRecognitionLevel = .accurate
    ) throws -> OCROutput {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw SutraError(
                code: .ocrFailed,
                userMessage: "Unable to decode image for text recognition.",
                diagnosticDetail: SutraLogger.redactedPathSummary(for: url)
            )
        }
        return try recognizeText(in: cgImage, level: level)
    }

    public func recognizeText(
        in image: CGImage,
        level: OCRRecognitionLevel = .accurate
    ) throws -> OCROutput {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level == .fast ? .fast : .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            let sutraError = SutraError(
                code: .ocrFailed,
                userMessage: "Vision text recognition failed.",
                diagnosticDetail: String(describing: error)
            )
            logger.error(sutraError)
            throw sutraError
        }

        let observations = request.results ?? []
        let lines = observations.compactMap { observation in
            observation.topCandidates(1).first?.string
        }
        let text = lines.joined(separator: "\n")
        let detectedLanguage = detectLanguage(for: text)

        return OCROutput(
            text: text,
            recognitionLevel: level.rawValue,
            detectedLanguage: detectedLanguage
        )
    }

    private func detectLanguage(for text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        return recognizer.dominantLanguage?.rawValue
    }
}
