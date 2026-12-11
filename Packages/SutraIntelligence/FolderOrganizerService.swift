import Foundation
import SutraConfiguration
import SutraCore
import SutraPersistence
import SutraSimilarity

/// Generates read-only folder analysis, category breakdown, duplicate summaries, and
/// reviewable non-autonomous organization proposals (`PID/PRODUCT_SPEC.md` section 6.3).
public struct FolderOrganizerService: Sendable {
    private let intelligence: IntelligenceProvider
    private let duplicates: DuplicateDetectionService

    public init(
        intelligence: IntelligenceProvider = IntelligenceProvider(),
        duplicates: DuplicateDetectionService = DuplicateDetectionService()
    ) {
        self.intelligence = intelligence
        self.duplicates = duplicates
    }

    public func analyzeFolder(
        rootID: UUID? = nil,
        preferences: SutraPreferences,
        flattenAlreadyOrganized: Bool = false,
        persistInsights: Bool = true,
        in database: SutraDatabase
    ) async throws -> FolderOrganizationProposal {
        let (resolvedRoot, activeFiles) = try await database.read {
            conn -> (ScanRoot?, [IndexedFile]) in
            let root: ScanRoot? =
                if let rootID {
                    try ScanRootRepository.find(byID: rootID, on: conn)
                } else {
                    try ScanRootRepository.listAll(on: conn).first
                }
            let files = try IndexedFileRepository.listSummaries(
                rootID: root?.id ?? rootID,
                status: .active,
                limit: 100_000,
                on: conn
            ).map(\.file)
            return (root, files)
        }

        let targetRootPath = resolvedRoot?.path ?? "All Indexed Folders"
        let duplicateReport = try await duplicates.analyze(
            rootID: resolvedRoot?.id ?? rootID,
            in: database
        )
        let duplicateCount = duplicateReport.exactGroups.reduce(0) { $0 + $1.items.count }
        let duplicateSavings = duplicateReport.exactGroups.reduce(Int64(0)) {
            $0 + $1.potentialSavingsBytes
        }

        // Type distribution
        let groupedByExt = Dictionary(grouping: activeFiles) { file in
            file.fileExtension.isEmpty ? "(no extension)" : file.fileExtension.lowercased()
        }
        let typeDistribution = groupedByExt.map { ext, items in
            TypeBucketSummary(
                extensionName: ext,
                fileCount: items.count,
                totalBytes: items.reduce(Int64(0)) { $0 + $1.sizeBytes }
            )
        }
        .sorted { lhs, rhs in
            if lhs.totalBytes != rhs.totalBytes {
                return lhs.totalBytes > rhs.totalBytes
            }
            return lhs.fileCount > rhs.fileCount
        }

        // Largest files (>= 1 MB preferred, or top 10 overall)
        let largeFiles = Array(
            activeFiles
                .sorted { $0.sizeBytes > $1.sizeBytes }
                .prefix(10)
        )

        // Cached or generated insights for files
        var categoryCounts: [String: (count: Int, bytes: Int64)] = [:]
        var proposedMoves: [ProposedFileMove] = []
        var newInsights: [FileInsightRecord] = []
        var usedAFM = false

        let revisionsByID = Dictionary(
            uniqueKeysWithValues: activeFiles.map { ($0.id, $0.identity.revisionToken) }
        )
        let cachedAndExcerpts = try await database.read {
            conn -> ([UUID: FileInsightRecord], [UUID: String]) in
            let allIDs = activeFiles.map(\.id)
            let insightsMap = try FileInsightRepository.findByFileIDs(
                allIDs,
                matchingRevisions: revisionsByID,
                on: conn
            )
            let missingInsightIDs = allIDs.filter { insightsMap[$0] == nil }
            let excerptsMap = try FileContentRepository.findExcerptsByFileIDs(
                missingInsightIDs,
                maxLength: 600,
                on: conn
            )
            return (insightsMap, excerptsMap)
        }

        for file in activeFiles {
            let insight: FileInsightRecord
            if let existing = cachedAndExcerpts.0[file.id] {
                insight = existing
            } else {
                let generated = await intelligence.analyzeFile(
                    file,
                    extractedExcerpt: cachedAndExcerpts.1[file.id],
                    preferences: preferences
                )
                insight = generated
                newInsights.append(generated)
            }

            if insight.providerKind == "apple-foundation-models" {
                usedAFM = true
            }

            let existingBucket = categoryCounts[insight.category] ?? (0, 0)
            categoryCounts[insight.category] = (
                existingBucket.count + 1,
                existingBucket.bytes + file.sizeBytes
            )

            if let rootPath = resolvedRoot?.path {
                let alreadyOrganized = Self.isAlreadyUnderCategoryDirectory(
                    filePath: file.path,
                    rootPath: rootPath,
                    category: insight.category
                )
                let targetDir = URL(fileURLWithPath: rootPath, isDirectory: true)
                    .appending(path: insight.category, directoryHint: .isDirectory)
                let proposedDest = targetDir.appending(path: file.filename)
                    .path(percentEncoded: false)
                if file.path != proposedDest && (!alreadyOrganized || flattenAlreadyOrganized) {
                    proposedMoves.append(
                        ProposedFileMove(
                            fileID: file.id,
                            filename: file.filename,
                            sourcePath: file.path,
                            proposedCategory: insight.category,
                            proposedDestinationPath: proposedDest,
                            reason: "Grouped under \(insight.category) (\(insight.providerKind))",
                            insightSummary: insight.summary,
                            isAlreadyOrganized: alreadyOrganized
                        )
                    )
                }
            }
        }

        if persistInsights && !newInsights.isEmpty {
            let recordsToPersist = newInsights
            try await database.write { conn in
                for record in recordsToPersist {
                    try FileInsightRepository.upsert(record, on: conn)
                }
            }
        }

        let categories = categoryCounts.map { category, stats in
            OrganizerCategoryBucket(
                category: category,
                fileCount: stats.count,
                totalBytes: stats.bytes
            )
        }
        .sorted { $0.fileCount > $1.fileCount }

        let totalBytes = activeFiles.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let providerDesc =
            usedAFM
            ? "Apple Foundation Models (with deterministic fallback)"
            : (preferences.isOnDeviceAIEnabled
                ? "Deterministic rules (Apple Intelligence unavailable)"
                : "Deterministic local rules (On-device AI off)")

        return FolderOrganizationProposal(
            rootID: resolvedRoot?.id ?? rootID,
            rootPath: targetRootPath,
            totalFiles: activeFiles.count,
            totalBytes: totalBytes,
            typeDistribution: typeDistribution,
            largeFiles: largeFiles,
            duplicateFileCount: duplicateCount,
            duplicateReclaimableBytes: duplicateSavings,
            suggestedCategories: categories,
            proposedMoves: proposedMoves,
            providerDescription: providerDesc
        )
    }

    static func isAlreadyUnderCategoryDirectory(
        filePath: String,
        rootPath: String,
        category: String
    ) -> Bool {
        let relative: String
        if filePath.hasPrefix(rootPath + "/") {
            relative = String(filePath.dropFirst(rootPath.count + 1))
        } else {
            relative = filePath
        }
        let dirComponents = relative.split(separator: "/").dropLast()
        let normalizedCategory = category.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return dirComponents.contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedCategory
        }
    }
}
