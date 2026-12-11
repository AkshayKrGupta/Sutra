import Accelerate
import Foundation
import NaturalLanguage
import SutraCore

/// Splits extracted `FilePageRecord` entries into page-aligned overlapping token chunks (`M12`).
public enum PageTextChunker: Sendable {
    public static let defaultMaxWordsPerChunk = 240
    public static let defaultOverlapWords = 45
    public static let maxChunksPerFile = 400

    public static func chunkPages(
        fileID: UUID,
        pages: [FilePageRecord],
        revisionToken: String,
        maxWords: Int = defaultMaxWordsPerChunk,
        overlapWords: Int = defaultOverlapWords
    ) -> [ContentChunkRecord] {
        var chunks: [ContentChunkRecord] = []
        let stepWords = max(1, maxWords - overlapWords)

        for page in pages {
            let trimmed = page.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            var wordRanges: [Range<String.Index>] = []
            trimmed.enumerateSubstrings(
                in: trimmed.startIndex..<trimmed.endIndex,
                options: [.byWords, .substringNotRequired]
            ) { _, substringRange, _, _ in
                wordRanges.append(substringRange)
            }

            if wordRanges.isEmpty {
                chunks.append(
                    ContentChunkRecord(
                        fileID: fileID,
                        pageNumber: page.pageNumber,
                        pageLabel: page.label,
                        chunkIndex: 0,
                        sourceKind: page.sourceKind,
                        text: trimmed,
                        tokenCount: 1,
                        fileRevisionToken: revisionToken
                    )
                )
            } else {
                var startIdx = 0
                var chunkIdx = 0
                while startIdx < wordRanges.count && chunks.count < maxChunksPerFile {
                    let endIdx = min(wordRanges.count, startIdx + maxWords)
                    let sliceRange =
                        wordRanges[startIdx].lowerBound..<wordRanges[endIdx - 1].upperBound
                    let excerpt = String(trimmed[sliceRange]).trimmingCharacters(
                        in: .whitespacesAndNewlines
                    )
                    if !excerpt.isEmpty {
                        chunks.append(
                            ContentChunkRecord(
                                fileID: fileID,
                                pageNumber: page.pageNumber,
                                pageLabel: page.label,
                                chunkIndex: chunkIdx,
                                sourceKind: page.sourceKind,
                                text: excerpt,
                                tokenCount: endIdx - startIdx,
                                fileRevisionToken: revisionToken
                            )
                        )
                        chunkIdx += 1
                    }
                    if endIdx >= wordRanges.count {
                        break
                    }
                    startIdx += stepWords
                }
            }
            if chunks.count >= maxChunksPerFile {
                break
            }
        }
        return chunks
    }
}

/// On-device text vector generator using `NaturalLanguage` sentence embeddings (with deterministic
/// character-trigram projection fallback) and `Accelerate` L2 normalization / cosine dot products (`M12`).
public struct LocalEmbeddingService: @unchecked Sendable {
    private static let fallbackDimension = 256
    private let lock = NSLock()
    private let nlEmbedding: NLEmbedding?

    public let activeModelID: String

    public init() {
        let sentence = NLEmbedding.sentenceEmbedding(for: .english)
        self.nlEmbedding = sentence
        self.activeModelID = sentence != nil ? "nl-sentence-en" : "hashed-trigram-v1"
    }

    public func embed(_ text: String) -> [Float] {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return [] }

        if let nlEmbedding {
            lock.lock()
            let doubleVec = nlEmbedding.vector(for: String(normalized.prefix(1500)))
            lock.unlock()
            if let doubleVec, !doubleVec.isEmpty {
                return Self.normalizeL2(doubleVec.map(Float.init))
            }
        }
        return Self.hashedTrigramEmbedding(for: normalized)
    }

    public static func cosineSimilarity(_ lhs: [Float], _ rhs: [Float]) -> Float {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return 0 }
        var dot: Float = 0
        vDSP_dotpr(lhs, 1, rhs, 1, &dot, vDSP_Length(lhs.count))
        return dot
    }

    private static func normalizeL2(_ raw: [Float]) -> [Float] {
        guard !raw.isEmpty else { return [] }
        var sumSq: Float = 0
        vDSP_svesq(raw, 1, &sumSq, vDSP_Length(raw.count))
        let norm = sqrt(sumSq)
        guard norm > 1e-6 else { return raw }
        var divisor = norm
        var normalized = [Float](repeating: 0, count: raw.count)
        vDSP_vsdiv(raw, 1, &divisor, &normalized, 1, vDSP_Length(raw.count))
        return normalized
    }

    /// Deterministic L2-normalized signed random-projection over words and character trigrams.
    private static func hashedTrigramEmbedding(for text: String) -> [Float] {
        let lower = text.lowercased()
        var buckets = [Float](repeating: 0, count: fallbackDimension)

        let words = lower.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }
        for word in words {
            accumulateFeature(word, weight: 2.0, into: &buckets)
            let chars = Array(word)
            if chars.count >= 3 {
                for i in 0...(chars.count - 3) {
                    let trigram = String(chars[i..<(i + 3)])
                    accumulateFeature(trigram, weight: 1.0, into: &buckets)
                }
            }
        }
        return normalizeL2(buckets)
    }

    private static func accumulateFeature(
        _ token: String, weight: Float, into buckets: inout [Float]
    ) {
        // FNV-1a 64-bit hash -> bucket index + sign
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in token.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        let bucket = Int(hash % UInt64(fallbackDimension))
        let sign: Float = ((hash >> 63) == 0) ? 1.0 : -1.0
        buckets[bucket] += sign * weight
    }
}
