import Foundation
import SutraCore
import SutraPersistence
import SutraVision
import UniformTypeIdentifiers

/// Detects exact duplicates via size prefiltering + SHA-256, and visually similar images via
/// perceptual `dHash` candidates + Apple Vision feature print distance (`PID/TECHNICAL_DESIGN.md` section 9).
public struct DuplicateDetectionService: Sendable {
    private let hashService: ContentHashService
    private let visionFeatures: VisionFeatureService
    private let logger = SutraLogger(category: .persistence)

    public init(
        hashService: ContentHashService = ContentHashService(),
        visionFeatures: VisionFeatureService = VisionFeatureService()
    ) {
        self.hashService = hashService
        self.visionFeatures = visionFeatures
    }

    public func analyze(
        rootID: UUID? = nil,
        forceRecompute: Bool = false,
        in database: SutraDatabase
    ) async throws -> DuplicateAnalysisReport {
        let activeFiles = try await database.read { conn in
            try IndexedFileRepository.listSummaries(
                rootID: rootID,
                status: .active,
                limit: 100_000,
                on: conn
            ).map(\.file)
        }

        guard !activeFiles.isEmpty else {
            return DuplicateAnalysisReport()
        }

        var cachedHashes: [UUID: FileHashRecord] = [:]
        if !forceRecompute {
            cachedHashes = try await database.read { conn in
                var map: [UUID: FileHashRecord] = [:]
                for file in activeFiles {
                    if let record = try FileHashRepository.find(
                        fileID: file.id,
                        matchingRevision: file.identity.revisionToken,
                        on: conn
                    ) {
                        map[file.id] = record
                    }
                }
                return map
            }
        }

        let groupedBySize = Dictionary(grouping: activeFiles, by: \.sizeBytes)
        let exactCandidateIDs = Set(
            groupedBySize.values
                .filter { $0.count >= 2 }
                .flatMap { $0.map(\.id) }
        )
        let imageFiles = activeFiles.filter(Self.isImageFile)
        let imageIDs = Set(imageFiles.map(\.id))

        var updatedRecords: [FileHashRecord] = []
        var recordsByID = cachedHashes

        for file in activeFiles {
            let needsHash = exactCandidateIDs.contains(file.id) || imageIDs.contains(file.id)
            guard needsHash else { continue }
            let isImage = imageIDs.contains(file.id)

            let existing = recordsByID[file.id]
            let hasValidHash = existing != nil
            let hasValidImageSig = !isImage || (existing?.dHashHex != nil)

            if hasValidHash && hasValidImageSig {
                continue
            }

            let fileURL = URL(fileURLWithPath: file.path)
            guard FileManager.default.fileExists(atPath: file.path) else { continue }

            do {
                let sha256 = try existing?.sha256Hex ?? hashService.sha256Hex(at: fileURL)
                var dHashHex = existing?.dHashHex
                var featureData = existing?.featurePrintData

                if isImage && dHashHex == nil {
                    if let signature = try? visionFeatures.extractSignature(atImageURL: fileURL) {
                        dHashHex = signature.dHashHex
                        featureData = signature.featurePrintData
                    }
                }

                let record = FileHashRecord(
                    fileID: file.id,
                    fileRevisionToken: file.identity.revisionToken,
                    sizeBytes: file.sizeBytes,
                    sha256Hex: sha256,
                    dHashHex: dHashHex,
                    featurePrintData: featureData
                )
                recordsByID[file.id] = record
                updatedRecords.append(record)
            } catch let error as SutraError {
                logger.warning("Skipping candidate hash: \(error.userMessage)")
            } catch {
                logger.warning("Skipping candidate hash: \(error.localizedDescription)")
            }
        }

        if !updatedRecords.isEmpty {
            let recordsToPersist = updatedRecords
            try await database.write { conn in
                for record in recordsToPersist {
                    try FileHashRepository.upsert(record, on: conn)
                }
            }
        }

        let exactGroups = buildExactDuplicateGroups(
            candidates: activeFiles.filter { exactCandidateIDs.contains($0.id) },
            recordsByID: recordsByID
        )

        let (nearGroups, similarGroups) = buildImageSimilarityGroups(
            imageFiles: imageFiles,
            recordsByID: recordsByID
        )

        return DuplicateAnalysisReport(
            exactGroups: exactGroups,
            nearDuplicateGroups: nearGroups,
            visuallySimilarGroups: similarGroups,
            hashedCandidateCount: exactCandidateIDs.count,
            imageCandidateCount: imageFiles.count
        )
    }

    // MARK: - Clustering & Helpers

    private func buildExactDuplicateGroups(
        candidates: [IndexedFile],
        recordsByID: [UUID: FileHashRecord]
    ) -> [DuplicateGroup] {
        struct ExactKey: Hashable {
            let sizeBytes: Int64
            let sha256: String
        }

        var buckets: [ExactKey: [IndexedFile]] = [:]
        for file in candidates {
            guard let record = recordsByID[file.id] else { continue }
            let key = ExactKey(sizeBytes: file.sizeBytes, sha256: record.sha256Hex)
            buckets[key, default: []].append(file)
        }

        return buckets.compactMap { key, members in
            guard members.count >= 2 else { return nil }
            let sorted = sortDeterministicKeepFirst(members)
            let items = sorted.enumerated().map { index, file in
                DuplicateFileItem(file: file, isSuggestedKeep: index == 0)
            }
            let totalBytes = Int64(members.count) * key.sizeBytes
            let savings = Int64(max(0, members.count - 1)) * key.sizeBytes
            return DuplicateGroup(
                kind: .exactDuplicate,
                sha256: key.sha256,
                similarityScore: 1.0,
                totalBytes: totalBytes,
                potentialSavingsBytes: savings,
                items: items
            )
        }
        .sorted { $0.potentialSavingsBytes > $1.potentialSavingsBytes }
    }

    private func buildImageSimilarityGroups(
        imageFiles: [IndexedFile],
        recordsByID: [UUID: FileHashRecord]
    ) -> ([DuplicateGroup], [DuplicateGroup]) {
        // Deduplicate byte-identical copies from image clustering so exact duplicates remain cleanly separated.
        var representatives: [IndexedFile] = []
        var seenSHA256: Set<String> = []
        for file in sortDeterministicKeepFirst(imageFiles) {
            if let sha = recordsByID[file.id]?.sha256Hex {
                guard !seenSHA256.contains(sha) else { continue }
                seenSHA256.insert(sha)
            }
            representatives.append(file)
        }

        let count = representatives.count
        guard count >= 2 else { return ([], []) }

        var nearUF = DisjointSet(count: count)
        var nearScores: [UUID: [Double]] = [:]
        var similarEdges: [(Int, Int, Double)] = []

        for i in 0..<count {
            guard let sigA = recordsByID[representatives[i].id], let dHashA = sigA.dHashHex else {
                continue
            }
            for j in (i + 1)..<count {
                guard let sigB = recordsByID[representatives[j].id], let dHashB = sigB.dHashHex
                else {
                    continue
                }
                guard
                    let hamming = VisionFeatureService.hammingDistance(
                        between: dHashA, and: dHashB),
                    hamming <= 20
                else {
                    continue
                }

                let visualDistance: Float? =
                    if let dataA = sigA.featurePrintData, let dataB = sigB.featurePrintData {
                        VisionFeatureService.featureDistance(between: dataA, and: dataB)
                    } else {
                        nil
                    }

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
                let members = sortDeterministicKeepFirst(indices.map { representatives[$0] })
                let items = members.enumerated().map { idx, file in
                    DuplicateFileItem(file: file, isSuggestedKeep: idx == 0)
                }
                let avgScore =
                    members.flatMap { nearScores[$0.id] ?? [] }.reduce(0, +)
                    / Double(max(1, members.flatMap { nearScores[$0.id] ?? [] }.count))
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

        // Keep visually similar groups strictly separate and NEVER preselect any item for deletion.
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
                let members = sortDeterministicKeepFirst(indices.map { representatives[$0] })
                let items = members.map { DuplicateFileItem(file: $0, isSuggestedKeep: false) }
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

    private func sortDeterministicKeepFirst(_ files: [IndexedFile]) -> [IndexedFile] {
        files.sorted { lhs, rhs in
            let lhsDate = lhs.createdAt ?? lhs.modifiedAt ?? lhs.indexedAt
            let rhsDate = rhs.createdAt ?? rhs.modifiedAt ?? rhs.indexedAt
            if lhsDate != rhsDate {
                return lhsDate < rhsDate
            }
            if lhs.path.count != rhs.path.count {
                return lhs.path.count < rhs.path.count
            }
            return lhs.path < rhs.path
        }
    }

    static func isImageFile(_ file: IndexedFile) -> Bool {
        if let uti = UTType(file.uti), uti.conforms(to: .image) {
            return true
        }
        return [
            "png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "bmp", "webp",
        ].contains(file.fileExtension.lowercased())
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
