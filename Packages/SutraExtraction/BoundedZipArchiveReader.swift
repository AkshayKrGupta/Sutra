import Foundation
import SutraCore
import zlib

/// Minimal, bounded PKZIP reader using system `zlib` for OOXML (DOCX/XLSX/PPTX) extraction.
///
/// Enforces entry-count, single-entry byte caps, cumulative expanded-byte caps, and
/// streaming decompression bounds to defend against archive bombs (`PID/TECHNICAL_DESIGN.md` section 3).
/// Never recursively unpacks nested archives.
public enum BoundedZipArchiveReader {
    public struct EntryMetadata: Sendable, Equatable {
        public let name: String
        public let compressionMethod: UInt16
        public let compressedSize: Int
        public let uncompressedSize: Int
        public let localHeaderOffset: Int
    }

    public struct Limits: Sendable, Equatable {
        public let maxEntries: Int
        public let maxSingleEntryBytes: Int
        public let maxTotalExpandedBytes: Int

        public init(
            maxEntries: Int = 512,
            maxSingleEntryBytes: Int = 16 * 1024 * 1024,
            maxTotalExpandedBytes: Int = 64 * 1024 * 1024
        ) {
            self.maxEntries = maxEntries
            self.maxSingleEntryBytes = maxSingleEntryBytes
            self.maxTotalExpandedBytes = maxTotalExpandedBytes
        }
    }

    /// Reads and validates Central Directory metadata, then extracts only requested entries
    /// while strictly bounding cumulative inflated bytes.
    public static func readEntries(
        fromArchiveData data: Data,
        matching predicate: (String) -> Bool,
        limits: Limits = Limits()
    ) throws -> [String: Data] {
        let directory = try parseCentralDirectory(from: data, limits: limits)
        var results: [String: Data] = [:]
        var cumulativeBytes = 0

        for entry in directory where predicate(entry.name) {
            if entry.name.lowercased().hasSuffix(".zip") {
                continue
            }
            let remainingBudget = limits.maxTotalExpandedBytes - cumulativeBytes
            let entryCap = min(limits.maxSingleEntryBytes, remainingBudget)
            guard entryCap >= 0 else {
                throw SutraError(
                    code: .archiveLimitExceeded,
                    userMessage: "Archive exceeds maximum safe expanded size."
                )
            }
            let payload = try extractEntry(entry, from: data, maxOutputBytes: entryCap)
            cumulativeBytes += payload.count
            results[entry.name] = payload
        }

        return results
    }

    public static func parseCentralDirectory(
        from data: Data,
        limits: Limits = Limits()
    ) throws -> [EntryMetadata] {
        let bytes = Array(data)
        guard bytes.count >= 22 else {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Archive is truncated or not a valid ZIP file."
            )
        }

        // Scan backwards up to 64 KiB + 22 bytes for End of Central Directory (PK\x05\x06)
        let minSearch = max(0, bytes.count - 65_557)
        var eocdOffset: Int?
        var idx = bytes.count - 22
        while idx >= minSearch {
            if bytes[idx] == 0x50 && bytes[idx + 1] == 0x4B && bytes[idx + 2] == 0x05
                && bytes[idx + 3] == 0x06
            {
                let commentLength = Int(readUInt16(bytes, at: idx + 20))
                if idx + 22 + commentLength == bytes.count {
                    eocdOffset = idx
                    break
                }
            }
            idx -= 1
        }

        guard let eocdOffset else {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Unable to locate ZIP central directory."
            )
        }

        let totalEntries = Int(readUInt16(bytes, at: eocdOffset + 10))
        let centralDirSize = Int(readUInt32(bytes, at: eocdOffset + 12))
        let centralDirOffset = Int(readUInt32(bytes, at: eocdOffset + 16))

        guard totalEntries <= limits.maxEntries else {
            throw SutraError(
                code: .archiveLimitExceeded,
                userMessage:
                    "Archive contains more entries than the safe limit (\(limits.maxEntries))."
            )
        }
        guard centralDirOffset >= 0, centralDirOffset + centralDirSize <= eocdOffset else {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Archive central directory bounds are invalid."
            )
        }

        var entries: [EntryMetadata] = []
        var cursor = centralDirOffset
        var declaredExpandedTotal = 0

        for _ in 0..<totalEntries {
            guard cursor + 46 <= centralDirOffset + centralDirSize else {
                throw SutraError(
                    code: .extractionFailed,
                    userMessage: "Archive central directory entry is truncated."
                )
            }
            guard
                bytes[cursor] == 0x50 && bytes[cursor + 1] == 0x4B
                    && bytes[cursor + 2] == 0x01 && bytes[cursor + 3] == 0x02
            else {
                throw SutraError(
                    code: .extractionFailed,
                    userMessage: "Invalid ZIP central directory signature."
                )
            }

            let method = readUInt16(bytes, at: cursor + 10)
            let compressedSize = Int(readUInt32(bytes, at: cursor + 20))
            let uncompressedSize = Int(readUInt32(bytes, at: cursor + 24))
            let nameLength = Int(readUInt16(bytes, at: cursor + 28))
            let extraLength = Int(readUInt16(bytes, at: cursor + 30))
            let commentLength = Int(readUInt16(bytes, at: cursor + 32))
            let localHeaderOffset = Int(readUInt32(bytes, at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLength
            guard nameEnd + extraLength + commentLength <= centralDirOffset + centralDirSize else {
                throw SutraError(
                    code: .extractionFailed,
                    userMessage: "Archive entry header extends past central directory."
                )
            }

            let name = String(bytes: bytes[nameStart..<nameEnd], encoding: .utf8) ?? ""
            if isSafeEntryPath(name) {
                if uncompressedSize > limits.maxSingleEntryBytes {
                    throw SutraError(
                        code: .archiveLimitExceeded,
                        userMessage: "Archive entry exceeds safe expanded size limit."
                    )
                }
                declaredExpandedTotal += uncompressedSize
                if declaredExpandedTotal > limits.maxTotalExpandedBytes {
                    throw SutraError(
                        code: .archiveLimitExceeded,
                        userMessage: "Archive exceeds safe total expanded size limit."
                    )
                }
                entries.append(
                    EntryMetadata(
                        name: name,
                        compressionMethod: method,
                        compressedSize: compressedSize,
                        uncompressedSize: uncompressedSize,
                        localHeaderOffset: localHeaderOffset
                    )
                )
            }

            cursor = nameEnd + extraLength + commentLength
        }

        return entries
    }

    private static func extractEntry(
        _ entry: EntryMetadata,
        from data: Data,
        maxOutputBytes: Int
    ) throws -> Data {
        let bytes = Array(data)
        let offset = entry.localHeaderOffset
        guard offset >= 0, offset + 30 <= bytes.count else {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Archive local file header is out of bounds."
            )
        }
        guard
            bytes[offset] == 0x50 && bytes[offset + 1] == 0x4B && bytes[offset + 2] == 0x03
                && bytes[offset + 3] == 0x04
        else {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Invalid ZIP local file header signature."
            )
        }

        let nameLength = Int(readUInt16(bytes, at: offset + 26))
        let extraLength = Int(readUInt16(bytes, at: offset + 28))
        let dataStart = offset + 30 + nameLength + extraLength
        let dataEnd = dataStart + entry.compressedSize
        guard dataStart >= 0, dataEnd <= bytes.count else {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Archive compressed payload is truncated."
            )
        }

        let compressedSlice = Data(bytes[dataStart..<dataEnd])
        switch entry.compressionMethod {
        case 0:
            guard compressedSlice.count <= maxOutputBytes else {
                throw SutraError(
                    code: .archiveLimitExceeded,
                    userMessage: "Archive entry exceeds safe expanded size limit."
                )
            }
            return compressedSlice
        case 8:
            return try inflateRawDeflate(compressedSlice, maxOutputBytes: maxOutputBytes)
        default:
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Unsupported ZIP compression method \(entry.compressionMethod)."
            )
        }
    }

    private static func inflateRawDeflate(_ input: Data, maxOutputBytes: Int) throws -> Data {
        if input.isEmpty {
            return Data()
        }

        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            -MAX_WBITS,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw SutraError(
                code: .extractionFailed,
                userMessage: "Failed to initialize zlib decompressor."
            )
        }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 65_536
        var chunk = [UInt8](repeating: 0, count: chunkSize)

        try input.withUnsafeBytes { rawInput in
            guard let basePtr = rawInput.bindMemory(to: Bytef.self).baseAddress else {
                return
            }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: basePtr)
            stream.avail_in = uInt(rawInput.count)

            while true {
                let produced: Int = try chunk.withUnsafeMutableBytes { rawChunk in
                    guard let outPtr = rawChunk.bindMemory(to: Bytef.self).baseAddress else {
                        return 0
                    }
                    stream.next_out = outPtr
                    stream.avail_out = uInt(chunkSize)

                    let rc = inflate(&stream, Z_NO_FLUSH)
                    let bytesWritten = chunkSize - Int(stream.avail_out)

                    if output.count + bytesWritten > maxOutputBytes {
                        throw SutraError(
                            code: .archiveLimitExceeded,
                            userMessage:
                                "Decompressed entry exceeded safe bound (possible archive bomb)."
                        )
                    }

                    if rc != Z_OK && rc != Z_STREAM_END {
                        throw SutraError(
                            code: .extractionFailed,
                            userMessage: "Corrupt compressed entry in archive (zlib rc=\(rc))."
                        )
                    }

                    if bytesWritten > 0 {
                        output.append(outPtr, count: bytesWritten)
                    }

                    if rc == Z_STREAM_END {
                        return -1
                    }
                    return bytesWritten
                }

                if produced == -1 {
                    break
                }
            }
        }

        return output
    }

    private static func isSafeEntryPath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/") else { return false }
        let components = path.split(separator: "/")
        return !components.contains("..")
    }

    private static func readUInt16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}
