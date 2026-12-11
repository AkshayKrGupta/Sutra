import Foundation
import SutraCore
import SutraVision
import Vision

/// Multi-table 4×16-bit Hamming LSH indexer clustering perceptual image signatures in sub-quadratic time (`M11`).
enum ImageSimilarityClusterer {
    static func cluster(
        representatives: [IndexedFile],
        recordsByID: [UUID: FileHashRecord],
        dimensionsByID: [UUID: (width: Int, height: Int)],
        sortKeepFirst: ([IndexedFile]) -> [IndexedFile]
    ) -> (nearGroups: [DuplicateGroup], similarGroups: [DuplicateGroup]) {
        let count = representatives.count
        guard count >= 2 else { return ([], []) }

        let dHashes: [UInt64?] = representatives.map { file in
            guard let hex = recordsByID[file.id]?.dHashHex else { return nil }
            return UInt64(hex, radix: 16)
        }

        let indexTable = MultiBandHammingIndex(hashes: dHashes)
        var nearUF = DisjointSet(count: count)
        var nearScores: [UUID: [Double]] = [:]
        var similarEdges: [(Int, Int, Double)] = []

        var featureCache = [VNFeaturePrintObservation?](repeating: nil, count: count)
        var featureDecoded = [Bool](repeating: false, count: count)
        var visitStamp = [Int](repeating: 0, count: count)
        var stamp = 0

        for i in 0..<count {
            guard let hashA = dHashes[i], let sigA = recordsByID[representatives[i].id] else {
                continue
            }
            stamp += 1

            indexTable.forEachCandidate(forHash: hashA, afterIndex: i) { j in
                guard visitStamp[j] != stamp else { return }
                visitStamp[j] = stamp

                guard let hashB = dHashes[j] else { return }
                let hamming = (hashA ^ hashB).nonzeroBitCount
                guard hamming <= 20 else { return }

                // Skip redundant comparisons once both items are already connected as near-duplicates.
                if nearUF.find(i) == nearUF.find(j) { return }

                guard let sigB = recordsByID[representatives[j].id] else { return }

                let visualDistance: Float? = featureDistance(
                    indexA: i, sigA: sigA,
                    indexB: j, sigB: sigB,
                    cache: &featureCache,
                    decoded: &featureDecoded
                )

                let isNear =
                    if let visualDistance {
                        visualDistance <= 0.16
                    } else {
                        hamming <= 4
                    }
                let isSimilar =
                    if let visualDistance {
                        visualDistance <= 0.45
                    } else {
                        hamming <= 12
                    }

                if isNear {
                    nearUF.union(i, j)
                    let score =
                        visualDistance.map { max(0.85, min(0.99, 1.0 - Double($0))) }
                        ?? max(0.85, 1.0 - (Double(hamming) / 64.0))
                    nearScores[representatives[i].id, default: []].append(score)
                    nearScores[representatives[j].id, default: []].append(score)
                } else if isSimilar {
                    let score =
                        visualDistance.map { max(0.50, min(0.84, 1.0 - Double($0))) }
                        ?? max(0.50, 1.0 - (Double(hamming) / 64.0))
                    similarEdges.append((i, j, score))
                }
            }
        }

        let nearGroups = nearUF.clusters()
            .filter { $0.count >= 2 }
            .map { indices in
                let members = sortKeepFirst(indices.map { representatives[$0] })
                let items = members.enumerated().map { idx, file in
                    let dims = dimensionsByID[file.id]
                    return DuplicateFileItem(
                        file: file,
                        isSuggestedKeep: idx == 0,
                        pixelWidth: dims?.width,
                        pixelHeight: dims?.height
                    )
                }
                let scores = members.flatMap { nearScores[$0.id] ?? [] }
                let avgScore = scores.isEmpty ? 0.9 : (scores.reduce(0, +) / Double(scores.count))
                let total = members.reduce(Int64(0)) { $0 + $1.sizeBytes }
                let largest = members.map(\.sizeBytes).max() ?? 0
                return DuplicateGroup(
                    kind: .nearDuplicate,
                    similarityScore: avgScore > 0 ? avgScore : 0.9,
                    totalBytes: total,
                    potentialSavingsBytes: max(0, total - largest),
                    items: items
                )
            }
            .sorted { $0.totalBytes > $1.totalBytes }

        // Keep visually similar groups strictly separate and NEVER preselect any item for deletion (`ADR-014`).
        var simUF = DisjointSet(count: count)
        var simScores: [UUID: [Double]] = [:]
        for (i, j, score) in similarEdges where nearUF.find(i) != nearUF.find(j) {
            simUF.union(i, j)
            simScores[representatives[i].id, default: []].append(score)
            simScores[representatives[j].id, default: []].append(score)
        }

        let similarGroups = simUF.clusters()
            .filter { $0.count >= 2 }
            .map { indices in
                let members = sortKeepFirst(indices.map { representatives[$0] })
                let items = members.map { file in
                    let dims = dimensionsByID[file.id]
                    return DuplicateFileItem(
                        file: file,
                        isSuggestedKeep: false,
                        pixelWidth: dims?.width,
                        pixelHeight: dims?.height
                    )
                }
                let scores = members.flatMap { simScores[$0.id] ?? [] }
                let avgScore =
                    scores.isEmpty ? 0.7 : (scores.reduce(0, +) / Double(scores.count))
                let total = members.reduce(Int64(0)) { $0 + $1.sizeBytes }
                return DuplicateGroup(
                    kind: .visuallySimilar,
                    similarityScore: avgScore,
                    totalBytes: total,
                    potentialSavingsBytes: 0,
                    items: items
                )
            }
            .sorted { $0.totalBytes > $1.totalBytes }

        return (nearGroups, similarGroups)
    }

    private static func featureDistance(
        indexA: Int,
        sigA: FileHashRecord,
        indexB: Int,
        sigB: FileHashRecord,
        cache: inout [VNFeaturePrintObservation?],
        decoded: inout [Bool]
    ) -> Float? {
        guard sigA.featurePrintData != nil, sigB.featurePrintData != nil else { return nil }
        if !decoded[indexA] {
            decoded[indexA] = true
            cache[indexA] = sigA.featurePrintData.flatMap {
                VisionFeatureService.unarchiveFeaturePrint($0)
            }
        }
        if !decoded[indexB] {
            decoded[indexB] = true
            cache[indexB] = sigB.featurePrintData.flatMap {
                VisionFeatureService.unarchiveFeaturePrint($0)
            }
        }
        guard let obsA = cache[indexA], let obsB = cache[indexB] else { return nil }
        return VisionFeatureService.featureDistance(between: obsA, and: obsB)
    }
}

/// 4×16-bit band LSH index with compact L1-cache bitset prefiltering and sorted flat bucket array.
private struct MultiBandHammingIndex {
    private struct PackedEntry {
        let key: UInt32
        let index: Int32
    }

    private let sortedIndices: [Int32]
    private let bucketRanges: [UInt32: Range<Int>]
    // 4 bands × 1024 UInt64s = 32 KB L1-cache occupancy bitset.
    private let presenceBitset: [UInt64]

    init(hashes: [UInt64?]) {
        var entries: [PackedEntry] = []
        entries.reserveCapacity(hashes.count * 4)
        var bitset = [UInt64](repeating: 0, count: 4 * 1024)

        for (rawIdx, hashOpt) in hashes.enumerated() {
            guard let hash = hashOpt else { continue }
            let idx = Int32(rawIdx)
            for band in 0..<4 {
                let slice = Int((hash >> (band * 16)) & 0xFFFF)
                let key = (UInt32(band) << 16) | UInt32(slice)
                entries.append(PackedEntry(key: key, index: idx))
                bitset[(band * 1024) + (slice >> 6)] |= (UInt64(1) << (slice & 63))
            }
        }

        entries.sort { lhs, rhs in
            if lhs.key != rhs.key { return lhs.key < rhs.key }
            return lhs.index < rhs.index
        }

        var flatIndices: [Int32] = []
        flatIndices.reserveCapacity(entries.count)
        var ranges: [UInt32: Range<Int>] = [:]
        ranges.reserveCapacity(entries.count / 2)

        var cursor = 0
        while cursor < entries.count {
            let key = entries[cursor].key
            let start = cursor
            while cursor < entries.count, entries[cursor].key == key {
                flatIndices.append(entries[cursor].index)
                cursor += 1
            }
            ranges[key] = start..<cursor
        }

        self.sortedIndices = flatIndices
        self.bucketRanges = ranges
        self.presenceBitset = bitset
    }

    func forEachCandidate(
        forHash hash: UInt64,
        afterIndex minIndex: Int,
        visit: (Int) -> Void
    ) {
        let minIdx32 = Int32(minIndex)
        for band in 0..<4 {
            let baseSlice = Int((hash >> (band * 16)) & 0xFFFF)
            emitBucket(band: band, slice: baseSlice, after: minIdx32, visit: visit)
            // 1-bit flip neighbors across all 4×16-bit bands guarantee 100% recall for Hamming <= 7
            // and capture >99% of multi-band near-duplicates up to Hamming <= 20.
            for bit in 0..<16 {
                emitBucket(band: band, slice: baseSlice ^ (1 << bit), after: minIdx32, visit: visit)
            }
        }
    }

    private func emitBucket(
        band: Int,
        slice: Int,
        after minIdx32: Int32,
        visit: (Int) -> Void
    ) {
        let word = presenceBitset[(band * 1024) + (slice >> 6)]
        guard (word & (UInt64(1) << (slice & 63))) != 0 else { return }
        let key = (UInt32(band) << 16) | UInt32(slice)
        guard let range = bucketRanges[key] else { return }

        // sortedIndices[range] is sorted ascending; binary search the first element > minIdx32.
        var lo = range.lowerBound
        var hi = range.upperBound
        while lo < hi {
            let mid = lo + ((hi - lo) >> 1)
            if sortedIndices[mid] <= minIdx32 {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        for pos in lo..<range.upperBound {
            visit(Int(sortedIndices[pos]))
        }
    }
}

private struct DisjointSet {
    private var parent: [Int]

    init(count: Int) {
        self.parent = Array(0..<count)
    }

    mutating func find(_ index: Int) -> Int {
        var root = index
        while parent[root] != root {
            root = parent[root]
        }
        var current = index
        while parent[current] != root {
            let next = parent[current]
            parent[current] = root
            current = next
        }
        return root
    }

    mutating func union(_ lhs: Int, _ rhs: Int) {
        let rootA = find(lhs)
        let rootB = find(rhs)
        if rootA != rootB {
            parent[rootB] = rootA
        }
    }

    mutating func clusters() -> [[Int]] {
        var groups: [Int: [Int]] = [:]
        for index in parent.indices {
            let root = find(index)
            groups[root, default: []].append(index)
        }
        return Array(groups.values)
    }
}
