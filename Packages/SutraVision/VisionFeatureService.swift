import CoreGraphics
import Foundation
import ImageIO
import SutraCore
import Vision

/// Perceptual 64-bit dHash and Apple Vision feature print extraction for visual similarity (`PID/TECHNICAL_DESIGN.md` section 9).
public struct ImageSignatureOutput: Sendable, Equatable {
    public let dHashHex: String
    public let featurePrintData: Data?

    public init(dHashHex: String, featurePrintData: Data?) {
        self.dHashHex = dHashHex
        self.featurePrintData = featurePrintData
    }
}

/// Computes perceptual image difference hashes (`dHash`) and Apple Vision feature prints without GUI dependencies.
public struct VisionFeatureService: Sendable {
    private let logger = SutraLogger(category: .vision)

    public init() {}

    /// Extracts a 64-bit perceptual difference hash (`dHash`) and archived `VNFeaturePrintObservation`.
    public func extractSignature(atImageURL url: URL) throws -> ImageSignatureOutput {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw SutraError(
                code: .ocrFailed,
                userMessage: "Unable to decode image for visual similarity analysis.",
                diagnosticDetail: SutraLogger.redactedPathSummary(for: url)
            )
        }
        return try extractSignature(in: cgImage)
    }

    public func extractSignature(in image: CGImage) throws -> ImageSignatureOutput {
        let dHashValue = Self.computeDHash(for: image)
        let dHashHex = String(format: "%016llx", dHashValue)

        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            logger.warning("Vision feature print extraction failed")
            logger.debugPrivate("visionFeatureError", sensitiveValue: error.localizedDescription)
            return ImageSignatureOutput(dHashHex: dHashHex, featurePrintData: nil)
        }

        guard let observation = request.results?.first as? VNFeaturePrintObservation else {
            return ImageSignatureOutput(dHashHex: dHashHex, featurePrintData: nil)
        }

        let archived = try? NSKeyedArchiver.archivedData(
            withRootObject: observation,
            requiringSecureCoding: true
        )
        return ImageSignatureOutput(dHashHex: dHashHex, featurePrintData: archived)
    }

    /// Computes normalized Hamming distance (0...64) between two 16-char hexadecimal `dHash` strings.
    public static func hammingDistance(between lhsHex: String, and rhsHex: String) -> Int? {
        guard let lhs = UInt64(lhsHex, radix: 16), let rhs = UInt64(rhsHex, radix: 16) else {
            return nil
        }
        return (lhs ^ rhs).nonzeroBitCount
    }

    /// Reads native pixel dimensions from image headers without decoding the full bitmap (`M11`).
    public static func imageDimensions(at url: URL) -> (width: Int, height: Int)? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0
        else {
            return nil
        }
        return (width, height)
    }

    /// Unarchives a cached `VNFeaturePrintObservation` payload once for reuse across candidate checks.
    public static func unarchiveFeaturePrint(_ data: Data) -> VNFeaturePrintObservation? {
        try? NSKeyedUnarchiver.unarchivedObject(
            ofClass: VNFeaturePrintObservation.self,
            from: data
        )
    }

    /// Computes visual feature distance between two already-unarchived `VNFeaturePrintObservation` objects.
    public static func featureDistance(
        between lhs: VNFeaturePrintObservation,
        and rhs: VNFeaturePrintObservation
    ) -> Float? {
        var distance: Float = 0
        do {
            try lhs.computeDistance(&distance, to: rhs)
            return distance
        } catch {
            return nil
        }
    }

    /// Computes visual feature distance between two archived `VNFeaturePrintObservation` payloads.
    public static func featureDistance(between lhsData: Data, and rhsData: Data) -> Float? {
        guard
            let lhs = unarchiveFeaturePrint(lhsData),
            let rhs = unarchiveFeaturePrint(rhsData)
        else {
            return nil
        }
        return featureDistance(between: lhs, and: rhs)
    }

    /// Computes a deterministic 64-bit perceptual difference hash (`9x8` grayscale gradient comparison).
    static func computeDHash(for image: CGImage) -> UInt64 {
        let width = 9
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height)

        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard
            let context = CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
        else {
            return 0
        }

        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var hash: UInt64 = 0
        var bitIndex = 0
        for row in 0..<height {
            let rowOffset = row * width
            for col in 0..<(width - 1) {
                if pixels[rowOffset + col] > pixels[rowOffset + col + 1] {
                    hash |= (UInt64(1) << bitIndex)
                }
                bitIndex += 1
            }
        }
        return hash
    }
}
