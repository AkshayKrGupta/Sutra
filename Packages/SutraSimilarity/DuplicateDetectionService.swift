import Foundation
import SutraCore
import SutraPersistence
import SutraVision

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
            try loadAllActiveFiles(rootID: rootID, on: conn)
        }

        guard !activeFiles.isEmpty else {
            return DuplicateAnalysisReport()
        }

        var cachedHashes: [UUID: FileHashRecord] = [:]
        if !forceRecompute {
            let revisionsByID = Dictionary(
                uniqueKeysWithValues: activeFiles.map { ($0.id, $0.identity.revisionToken) }
            )
            cachedHashes = try await database.read { conn in
                try FileHashRepository.findByFileIDs(
                    activeFiles.map(\.id),
                    matchingRevisions: revisionsByID,
                    on: conn
                )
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
        var dimensionsByID: [UUID: (width: Int, height: Int)] = [:]

        for file in activeFiles {
            let isImage = imageIDs.contains(file.id)
            let needsHash = exactCandidateIDs.contains(file.id) || isImage
            guard needsHash else { continue }

            let fileURL = URL(fileURLWithPath: file.path)
            if isImage, let dims = VisionFeatureService.imageDimensions(at: fileURL) {
                dimensionsByID[file.id] = dims
            }

            let existing = recordsByID[file.id]
            let hasValidHash = existing != nil
            let hasValidImageSig = !isImage || (existing?.dHashHex != nil)

            if hasValidHash && hasValidImageSig {
                continue
            }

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
                logger.error(error)
                logger.warning("Skipping duplicate candidate hash (code=\(error.code.rawValue))")
            } catch {
                logger.warning("Skipping duplicate candidate hash due to filesystem error")
                logger.debugPrivate("hashError", sensitiveValue: error.localizedDescription)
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
            recordsByID: recordsByID,
            dimensionsByID: dimensionsByID
        )

        let (nearGroups, similarGroups) = buildImageSimilarityGroups(
            imageFiles: imageFiles,
            recordsByID: recordsByID,
            dimensionsByID: dimensionsByID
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

    private func loadAllActiveFiles(
        rootID: UUID?,
        on conn: SQLiteConnection
    ) throws -> [IndexedFile] {
        let pageSize = 10_000
        var offset = 0
        var all: [IndexedFile] = []
        while true {
            let batch = try IndexedFileRepository.listSummaries(
                rootID: rootID,
                status: .active,
                limit: pageSize,
                offset: offset,
                on: conn
            ).map(\.file)
            all.append(contentsOf: batch)
            if batch.count < pageSize {
                break
            }
            offset += pageSize
        }
        return all
    }

    private func buildExactDuplicateGroups(
        candidates: [IndexedFile],
        recordsByID: [UUID: FileHashRecord],
        dimensionsByID: [UUID: (width: Int, height: Int)]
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

        return
            buckets
            .filter { $0.value.count >= 2 }
            .map { key, members in
                let sorted = sortDeterministicKeepFirst(members)
                let items = sorted.enumerated().map { index, file in
                    let dims = dimensionsByID[file.id]
                    return DuplicateFileItem(
                        file: file,
                        isSuggestedKeep: index == 0,
                        pixelWidth: dims?.width,
                        pixelHeight: dims?.height
                    )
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

    public func buildImageSimilarityGroups(
        imageFiles: [IndexedFile],
        recordsByID: [UUID: FileHashRecord],
        dimensionsByID: [UUID: (width: Int, height: Int)] = [:]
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

        return ImageSimilarityClusterer.cluster(
            representatives: representatives,
            recordsByID: recordsByID,
            dimensionsByID: dimensionsByID,
            sortKeepFirst: sortDeterministicKeepFirst
        )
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
        SutraFileTypeClassifier.isImageFile(fileExtension: file.fileExtension, uti: file.uti)
    }
}
