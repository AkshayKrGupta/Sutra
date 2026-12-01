import Foundation
import SutraCore
import UniformTypeIdentifiers

/// Pure-Swift RTF text extractor (zero AppKit dependency).
///
/// Strips non-content destinations (`fonttbl`, `colortbl`, `stylesheet`, `info`, `pict`,
/// `object`, `fldinst`, etc.), preserves paragraph/line breaks and tabs, and decodes
/// `\'hh` and `\uN` escapes.
public struct RTFTextExtractor: FileContentExtractor {
    public let identifier = "sutra.rtf"
    public let version = "1.0.0"

    private static let skippedDestinations: Set<String> = [
        "fonttbl",
        "colortbl",
        "stylesheet",
        "info",
        "pict",
        "object",
        "header",
        "footer",
        "headerl",
        "headerr",
        "headerf",
        "footerl",
        "footerr",
        "footerf",
        "footnote",
        "listtable",
        "listoverridetable",
        "revtbl",
        "rsidtbl",
        "generator",
        "xmlnstbl",
        "themedata",
        "colorschememapping",
        "latentstyles",
        "datastore",
        "fldinst",
    ]

    public init() {}

    public func supports(_ type: UTType) -> Bool {
        type.conforms(to: .rtf)
    }

    public func extract(
        from file: IndexedFile,
        options: ExtractionOptions
    ) async throws -> ExtractedContent {
        let data = try ExtractionFileReader.readData(from: file, maxBytes: options.maxFileSizeBytes)
        let text = Self.extractPlainText(fromRTFData: data)
        let page = ExtractedPage(
            pageNumber: 1,
            label: "Document",
            text: text,
            sourceKind: .rtf
        )
        return ExtractedContent(
            fullText: text,
            pages: [page],
            extractorID: identifier,
            extractorVersion: version
        )
    }

    static func extractPlainText(fromRTFData data: Data) -> String {
        let bytes = Array(data)
        let count = bytes.count
        var index = 0

        struct GroupState {
            var ucSkip: Int
            var ignorable: Bool
        }

        var stack: [GroupState] = [GroupState(ucSkip: 1, ignorable: false)]
        var output = ""
        var skipFallbackChars = 0

        func currentState() -> GroupState {
            stack.last ?? GroupState(ucSkip: 1, ignorable: false)
        }

        while index < count {
            let byte = bytes[index]

            if byte == UInt8(ascii: "{") {
                stack.append(currentState())
                index += 1
                continue
            }

            if byte == UInt8(ascii: "}") {
                if stack.count > 1 {
                    stack.removeLast()
                }
                index += 1
                continue
            }

            if byte == UInt8(ascii: "\r") || byte == UInt8(ascii: "\n") {
                index += 1
                continue
            }

            if byte == UInt8(ascii: "\\") {
                index += 1
                guard index < count else { break }
                let next = bytes[index]

                // Ignorable destination marker \*
                if next == UInt8(ascii: "*") {
                    if !stack.isEmpty {
                        stack[stack.count - 1].ignorable = true
                    }
                    index += 1
                    continue
                }

                // Hex escape \'hh
                if next == UInt8(ascii: "'") {
                    index += 1
                    if index + 1 < count,
                        let hexString = String(bytes: bytes[index..<(index + 2)], encoding: .ascii),
                        let hexByte = UInt8(hexString, radix: 16)
                    {
                        index += 2
                        if skipFallbackChars > 0 {
                            skipFallbackChars -= 1
                        } else if !currentState().ignorable,
                            let scalar = UnicodeScalar(Int(hexByte))
                        {
                            output.append(Character(scalar))
                        }
                    }
                    continue
                }

                // Escaped literal characters \\, \{, \}
                if next == UInt8(ascii: "\\") || next == UInt8(ascii: "{")
                    || next == UInt8(ascii: "}")
                {
                    index += 1
                    if skipFallbackChars > 0 {
                        skipFallbackChars -= 1
                    } else if !currentState().ignorable {
                        output.append(Character(UnicodeScalar(next)))
                    }
                    continue
                }

                // Non-breaking space \~ or soft hyphen \- or line break
                if next == UInt8(ascii: "~") {
                    index += 1
                    if !currentState().ignorable { output.append(" ") }
                    continue
                }
                if next == UInt8(ascii: "_") || next == UInt8(ascii: "-") {
                    index += 1
                    continue
                }

                // Control word: ASCII letters followed by optional signed integer parameter
                var wordBytes: [UInt8] = []
                while index < count,
                    (bytes[index] >= UInt8(ascii: "a") && bytes[index] <= UInt8(ascii: "z"))
                        || (bytes[index] >= UInt8(ascii: "A")
                            && bytes[index] <= UInt8(ascii: "Z"))
                {
                    wordBytes.append(bytes[index])
                    index += 1
                }

                var paramString = ""
                if index < count,
                    bytes[index] == UInt8(ascii: "-")
                        || (bytes[index] >= UInt8(ascii: "0") && bytes[index] <= UInt8(ascii: "9"))
                {
                    var paramBytes: [UInt8] = [bytes[index]]
                    index += 1
                    while index < count,
                        bytes[index] >= UInt8(ascii: "0") && bytes[index] <= UInt8(ascii: "9")
                    {
                        paramBytes.append(bytes[index])
                        index += 1
                    }
                    paramString = String(bytes: paramBytes, encoding: .ascii) ?? ""
                }

                // Consume single optional delimiter space after control word
                if index < count, bytes[index] == UInt8(ascii: " ") {
                    index += 1
                }

                let word = String(bytes: wordBytes, encoding: .ascii) ?? ""
                if Self.skippedDestinations.contains(word) {
                    if !stack.isEmpty {
                        stack[stack.count - 1].ignorable = true
                    }
                    continue
                }

                if word == "uc", let ucVal = Int(paramString), !stack.isEmpty {
                    stack[stack.count - 1].ucSkip = max(0, ucVal)
                    continue
                }

                if word == "u", let rawCode = Int(paramString) {
                    let codePoint = rawCode < 0 ? rawCode + 65536 : rawCode
                    if !currentState().ignorable, let scalar = UnicodeScalar(codePoint) {
                        output.append(Character(scalar))
                    }
                    skipFallbackChars = currentState().ucSkip
                    continue
                }

                if currentState().ignorable {
                    continue
                }

                switch word {
                case "par", "line":
                    output.append("\n")
                case "tab":
                    output.append("\t")
                case "emdash":
                    output.append("—")
                case "endash":
                    output.append("–")
                case "lquote":
                    output.append("‘")
                case "rquote":
                    output.append("’")
                case "ldblquote":
                    output.append("“")
                case "rdblquote":
                    output.append("”")
                case "bullet":
                    output.append("•")
                default:
                    break
                }
                continue
            }

            // Plain byte character
            index += 1
            if skipFallbackChars > 0 {
                skipFallbackChars -= 1
                continue
            }
            if !currentState().ignorable, byte >= 0x20 || byte == 0x09 {
                output.append(Character(UnicodeScalar(byte)))
            }
        }

        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
