import Foundation
import SutraCore
import UniformTypeIdentifiers

/// Indexes archive entry filenames and sizes (`.zip`, `.tar`, `.gz`) in memory
/// without unpacking payloads to disk or recursing into nested archives (`PRODUCT_SPEC.md` §11).
public struct ArchiveTOCExtractor: FileContentExtractor {
    public let identifier = "sutra.archive-toc"
    public let version = "1.0.0"

    private static let tarType =
        UTType("public.tar-archive")
        ?? UTType(importedAs: "public.tar-archive", conformingTo: .archive)

    public init() {}

    public func supports(_ type: UTType) -> Bool {
        type == .zip
            || type == .gzip
            || type == Self.tarType
            || type.identifier == "org.gnu.gnu-zip-archive"
            || type.identifier == "public.tar-archive"
    }

    public func extract(
        from file: IndexedFile,
        options: ExtractionOptions
    ) async throws -> ExtractedContent {
        let data = try ExtractionFileReader.readData(from: file, maxBytes: options.maxFileSizeBytes)
        let ext = file.fileExtension.lowercased()

        let tocLines: [String]
        let label: String
        if ext == "tar" || file.uti == "public.tar-archive" {
            tocLines = try parseTarEntries(from: data, maxEntries: options.maxArchiveEntries)
            label = "TAR Contents"
        } else if ext == "gz" || ext == "tgz" || UTType(file.uti) == .gzip {
            tocLines = parseGzipHeader(from: data)
            label = "Gzip Metadata"
        } else {
            let limits = BoundedZipArchiveReader.Limits(
                maxEntries: options.maxArchiveEntries,
                maxSingleEntryBytes: min(16 * 1024 * 1024, Int(options.maxArchiveExpandedBytes)),
                maxTotalExpandedBytes: Int(options.maxArchiveExpandedBytes)
            )
            let entries = try BoundedZipArchiveReader.parseCentralDirectory(
                from: data, limits: limits)
            var lines = ["ZIP Archive (\(entries.count) entries)"]
            for entry in entries {
                lines.append("\(entry.name) (\(entry.uncompressedSize) bytes)")
            }
            tocLines = lines
            label = "ZIP Contents"
        }

        let text = tocLines.joined(separator: "\n")
        let page = ExtractedPage(
            pageNumber: 1,
            label: label,
            text: text,
            sourceKind: .archiveTOC
        )
        return ExtractedContent(
            fullText: text,
            pages: [page],
            extractorID: identifier,
            extractorVersion: version,
            warnings: []
        )
    }

    private func parseTarEntries(from data: Data, maxEntries: Int) throws -> [String] {
        let bytes = Array(data)
        var offset = 0
        var entries: [String] = []

        while offset + 512 <= bytes.count {
            let header = bytes[offset..<(offset + 512)]
            if header.allSatisfy({ $0 == 0 }) {
                break
            }
            guard entries.count < maxEntries else {
                throw SutraError(
                    code: .archiveLimitExceeded,
                    userMessage: "TAR archive exceeds safe entry limit (\(maxEntries))."
                )
            }

            let name = decodeNullTerminatedString(Array(bytes[offset..<(offset + 100)]))
            let prefix = decodeNullTerminatedString(Array(bytes[(offset + 345)..<(offset + 500)]))
            let sizeText = decodeNullTerminatedString(Array(bytes[(offset + 124)..<(offset + 136)]))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let fileSize = Int(sizeText, radix: 8) ?? 0
            let fullName = prefix.isEmpty ? name : "\(prefix)/\(name)"

            if !fullName.isEmpty {
                entries.append("\(fullName) (\(fileSize) bytes)")
            }
            let paddedPayloadBytes = ((max(0, fileSize) + 511) / 512) * 512
            offset += 512 + paddedPayloadBytes
        }

        return ["TAR Archive (\(entries.count) entries)"] + entries
    }

    private func parseGzipHeader(from data: Data) -> [String] {
        let bytes = Array(data)
        guard bytes.count >= 10, bytes[0] == 0x1F, bytes[1] == 0x8B else {
            return ["Gzip Archive (\(bytes.count) compressed bytes)"]
        }

        let flags = bytes[3]
        var cursor = 10
        if (flags & 0x04) != 0, cursor + 2 <= bytes.count {
            let xlen = Int(bytes[cursor]) | (Int(bytes[cursor + 1]) << 8)
            cursor += 2 + xlen
        }
        var originalName: String?
        if (flags & 0x08) != 0, cursor < bytes.count {
            var nameBytes: [UInt8] = []
            while cursor < bytes.count, bytes[cursor] != 0 {
                nameBytes.append(bytes[cursor])
                cursor += 1
            }
            originalName = String(bytes: nameBytes, encoding: .utf8)
        }

        var lines = ["Gzip Archive (\(bytes.count) compressed bytes)"]
        if let originalName, !originalName.isEmpty {
            lines.append("Original filename: \(originalName)")
        }
        if bytes.count >= 4 {
            let trailerOffset = bytes.count - 4
            let isize =
                UInt32(bytes[trailerOffset])
                | (UInt32(bytes[trailerOffset + 1]) << 8)
                | (UInt32(bytes[trailerOffset + 2]) << 16)
                | (UInt32(bytes[trailerOffset + 3]) << 24)
            lines.append("Uncompressed trailer size: \(isize) bytes")
        }
        return lines
    }

    private func decodeNullTerminatedString(_ slice: [UInt8]) -> String {
        let trimmed = slice.prefix(while: { $0 != 0 })
        return String(decoding: trimmed, as: UTF8.self)
    }
}
