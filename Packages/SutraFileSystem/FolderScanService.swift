import Foundation
import SutraCore
import SutraPersistence

/// Coordinates root registration, recovery, folder scanning, and atomic persistence.
public struct FolderScanService: Sendable {
    private let database: SutraDatabase
    private let storagePaths: SutraStoragePaths
    private let logger = SutraLogger(category: .fileSystem)

    public init(
        database: SutraDatabase,
        storagePaths: SutraStoragePaths = .standard()
    ) {
        self.database = database
        self.storagePaths = storagePaths
    }

    /// Validates and registers a user-selected folder root.
    public func addRoot(
        at url: URL,
        bookmarkData: Data? = nil
    ) async throws -> ScanRoot {
        let validatedURL = try ScanRootValidator.canonicalizeAndValidate(url: url)
        let path = SutraStoragePaths.normalizedPath(for: validatedURL, resolvingSymlinks: true)
        let displayName = FileManager.default.displayName(atPath: path)
        let resolvedBookmark =
            bookmarkData ?? ScanRootValidator.createBookmarkData(for: validatedURL)
        let now = Date()

        return try await database.write { conn in
            if let existing = try ScanRootRepository.find(byPath: path, on: conn) {
                let updated = ScanRoot(
                    id: existing.id,
                    path: existing.path,
                    displayName: displayName,
                    bookmarkData: resolvedBookmark ?? existing.bookmarkData,
                    accessStatus: .accessible,
                    isPaused: existing.isPaused,
                    exclusionPatterns: existing.exclusionPatterns,
                    createdAt: existing.createdAt,
                    updatedAt: now,
                    lastScannedAt: existing.lastScannedAt,
                    lastScanStatus: existing.lastScanStatus
                )
                try ScanRootRepository.upsert(updated, on: conn)
                return updated
            }

            let root = ScanRoot(
                path: path,
                displayName: displayName,
                bookmarkData: resolvedBookmark,
                accessStatus: .accessible,
                isPaused: false,
                createdAt: now,
                updatedAt: now
            )
            try ScanRootRepository.upsert(root, on: conn)
            return root
        }
    }

    /// Removes a scan root (cascade-deleting indexed metadata for that root in SQLite).
    public func removeRoot(id: UUID) async throws {
        try await database.write { conn in
            guard try ScanRootRepository.find(byID: id, on: conn) != nil else {
                throw SutraError(
                    code: .invalidInput,
                    userMessage: "Scan root was not found."
                )
            }
            try SearchIndexRepository.removeFiles(forRootID: id, on: conn)
            try ScanRootRepository.remove(id: id, on: conn)
        }
    }

    /// Scans a registered root by ID, reconciles changes, and persists metadata atomically.
    public func scanRoot(
        id rootID: UUID,
        triggerKind: ScanTriggerKind = .manual,
        options: DiscoveryOptions? = nil
    ) async throws -> ScanSession {
        let maybeRoot = try await database.read { conn in
            try ScanRootRepository.find(byID: rootID, on: conn)
        }
        guard let root = maybeRoot else {
            throw SutraError(
                code: .invalidInput,
                userMessage: "Selected folder is not registered."
            )
        }

        // Recover any interrupted sessions/jobs before starting a new scan pass.
        try await database.write { conn in
            let recoveredSessions = try ScanSessionRepository.markInterruptedSessions(on: conn)
            let recoveredJobs = try ProcessingJobRepository.recoverRunningJobs(on: conn)
            if recoveredSessions > 0 || recoveredJobs > 0 {
                logger.notice(
                    "Recovered interrupted work: sessions=\(recoveredSessions) jobs=\(recoveredJobs)"
                )
            }
        }

        let sessionID = UUID()
        let startedAt = Date()
        let runningSession = ScanSession(
            id: sessionID,
            rootID: root.id,
            triggerKind: triggerKind,
            status: .running,
            startedAt: startedAt
        )
        try await database.write { conn in
            try ScanSessionRepository.insert(runningSession, on: conn)
        }

        let rootURL = URL(fileURLWithPath: root.path, isDirectory: true)
        let accessStatus = ScanRootValidator.assessAccess(at: rootURL)
        if accessStatus != .accessible {
            let finishedAt = Date()
            let errorMessage =
                switch accessStatus {
                case .permissionDenied:
                    "Folder permission denied."
                case .unmounted:
                    "Folder volume is not mounted."
                case .missing:
                    "Folder no longer exists at expected location."
                case .accessible:
                    ""
                }
            let failedSession = ScanSession(
                id: sessionID,
                rootID: root.id,
                triggerKind: triggerKind,
                status: .failed,
                startedAt: startedAt,
                finishedAt: finishedAt,
                errorSummary: errorMessage
            )
            try await database.write { conn in
                try ScanSessionRepository.complete(failedSession, on: conn)
                try ScanRootRepository.updateScanCompletion(
                    rootID: root.id,
                    accessStatus: accessStatus,
                    scannedAt: finishedAt,
                    scanStatus: ScanSessionStatus.failed.rawValue,
                    on: conn
                )
            }
            return failedSession
        }

        let excludedPaths: Set<String> = [
            SutraStoragePaths.normalizedPath(
                for: storagePaths.databaseDirectory,
                resolvingSymlinks: true
            )
        ]
        let discoveryOptions =
            options
            ?? DiscoveryOptions(
                excludedDirectoryPaths: excludedPaths,
                exclusionPatterns: root.exclusionPatterns
            )

        let discovery = DirectoryDiscoverer.discover(
            rootURL: rootURL,
            options: discoveryOptions
        )

        let existingFiles = try await database.read { conn in
            try IndexedFileRepository.listFiles(forRootID: root.id, on: conn)
        }
        let excludedExistingIDs = existingFiles.compactMap { file in
            ScanRootExclusionMatcher.isExcluded(
                path: file.path,
                underRootPath: root.path,
                patterns: discoveryOptions.exclusionPatterns
            ) ? file.id : nil
        }
        let excludedIDSet = Set(excludedExistingIDs)
        let retainedExistingFiles = existingFiles.filter { !excludedIDSet.contains($0.id) }

        let now = Date()
        let plan = FileReconciler.reconcile(
            rootID: root.id,
            sessionID: sessionID,
            discovered: discovery.discoveredFiles,
            existing: retainedExistingFiles,
            inaccessibleDirectories: discovery.inaccessibleDirectories,
            inaccessibleFiles: discovery.inaccessibleFiles,
            now: now
        )

        let finishedAt = Date()
        let completedSession = ScanSession(
            id: sessionID,
            rootID: root.id,
            triggerKind: triggerKind,
            status: .completed,
            startedAt: startedAt,
            finishedAt: finishedAt,
            discoveredCount: discovery.discoveredFiles.count,
            addedCount: plan.addedCount,
            updatedCount: plan.updatedCount,
            movedCount: plan.movedCount,
            deletedCount: plan.deletedCount + excludedExistingIDs.count,
            inaccessibleCount: plan.inaccessibleCount
        )

        try await database.write { conn in
            if !excludedExistingIDs.isEmpty {
                for excludedID in excludedExistingIDs {
                    try SearchIndexRepository.removeFile(fileID: excludedID, on: conn)
                }
                try IndexedFileRepository.removeFiles(ids: excludedExistingIDs, on: conn)
            }
            for summary in plan.upserts {
                try IndexedFileRepository.upsert(summary.file, metadata: summary.metadata, on: conn)
                try SearchIndexRepository.syncFile(fileID: summary.file.id, on: conn)
            }
            for fileID in plan.seenFileIDs {
                try IndexedFileRepository.markSeen(
                    fileID: fileID,
                    sessionID: sessionID,
                    updatedAt: now,
                    on: conn
                )
            }
            for update in plan.statusUpdates {
                try IndexedFileRepository.updateStatus(
                    fileID: update.fileID,
                    status: update.status,
                    updatedAt: now,
                    on: conn
                )
                try SearchIndexRepository.syncFile(fileID: update.fileID, on: conn)
            }
            for job in plan.jobsToEnqueue {
                try ProcessingJobRepository.enqueueOrRefresh(job, on: conn)
            }
            try ScanSessionRepository.complete(completedSession, on: conn)
            try ScanRootRepository.updateScanCompletion(
                rootID: root.id,
                accessStatus: .accessible,
                scannedAt: finishedAt,
                scanStatus: ScanSessionStatus.completed.rawValue,
                on: conn
            )
        }

        logger.info(
            "Scan completed: discovered=\(completedSession.discoveredCount) added=\(completedSession.addedCount) updated=\(completedSession.updatedCount) moved=\(completedSession.movedCount) deleted=\(completedSession.deletedCount)"
        )
        return completedSession
    }

    /// Scans all active (non-paused) registered roots sequentially.
    public func scanAllActiveRoots(
        triggerKind: ScanTriggerKind = .manual
    ) async throws -> [ScanSession] {
        let roots = try await database.read { conn in
            try ScanRootRepository.listAll(on: conn)
        }
        var sessions: [ScanSession] = []
        for root in roots where !root.isPaused {
            let session = try await scanRoot(id: root.id, triggerKind: triggerKind)
            sessions.append(session)
        }
        return sessions
    }

    /// Updates a scan root's exclusion patterns and prunes newly excluded entries from SQLite/FTS.
    public func updateExclusionPatterns(
        rootID: UUID,
        patterns: [String]
    ) async throws -> (root: ScanRoot, prunedCount: Int) {
        let normalized = ScanRootExclusionMatcher.normalizePatterns(patterns)
        let now = Date()
        return try await database.write { conn in
            guard let existing = try ScanRootRepository.find(byID: rootID, on: conn) else {
                throw SutraError(code: .invalidInput, userMessage: "Scan root was not found.")
            }
            try ScanRootRepository.updateExclusionPatterns(
                rootID: rootID,
                patterns: normalized,
                updatedAt: now,
                on: conn
            )
            let files = try IndexedFileRepository.listFiles(forRootID: rootID, on: conn)
            let excludedIDs = files.compactMap { file in
                ScanRootExclusionMatcher.isExcluded(
                    path: file.path,
                    underRootPath: existing.path,
                    patterns: normalized
                ) ? file.id : nil
            }
            for fileID in excludedIDs {
                try SearchIndexRepository.removeFile(fileID: fileID, on: conn)
            }
            if !excludedIDs.isEmpty {
                try IndexedFileRepository.removeFiles(ids: excludedIDs, on: conn)
            }
            let updatedRoot = ScanRoot(
                id: existing.id,
                path: existing.path,
                displayName: existing.displayName,
                bookmarkData: existing.bookmarkData,
                accessStatus: existing.accessStatus,
                isPaused: existing.isPaused,
                exclusionPatterns: normalized,
                createdAt: existing.createdAt,
                updatedAt: now,
                lastScannedAt: existing.lastScannedAt,
                lastScanStatus: existing.lastScanStatus
            )
            return (updatedRoot, excludedIDs.count)
        }
    }

    /// Summary of candidate exclusion matches under a root for UI preview.
    public struct ExclusionPreview: Sendable, Equatable {
        public let matchedCount: Int
        public let sampleRelativePaths: [String]

        public init(matchedCount: Int, sampleRelativePaths: [String]) {
            self.matchedCount = matchedCount
            self.sampleRelativePaths = sampleRelativePaths
        }
    }

    /// Counts files or directories under `rootPath` that match the candidate exclusion patterns
    /// and returns up to `sampleLimit` relative path examples.
    public static func previewExcludedPaths(
        rootPath: String,
        patterns: [String],
        sampleLimit: Int = 4,
        fileManager: FileManager = .default
    ) -> ExclusionPreview {
        let normalized = ScanRootExclusionMatcher.normalizePatterns(patterns)
        guard !normalized.isEmpty else {
            return ExclusionPreview(matchedCount: 0, sampleRelativePaths: [])
        }
        let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true)
        let canonicalRoot = SutraStoragePaths.normalizedPath(for: rootURL, resolvingSymlinks: true)
        guard
            let enumerator = fileManager.enumerator(
                at: URL(fileURLWithPath: canonicalRoot, isDirectory: true),
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            )
        else {
            return ExclusionPreview(matchedCount: 0, sampleRelativePaths: [])
        }
        var excludedCount = 0
        var samples: [String] = []
        let cap = max(0, sampleLimit)
        while let itemURL = enumerator.nextObject() as? URL {
            let itemPath = SutraStoragePaths.normalizedPath(for: itemURL, resolvingSymlinks: false)
            if ScanRootExclusionMatcher.isExcluded(
                path: itemPath,
                underRootPath: canonicalRoot,
                patterns: normalized
            ) {
                excludedCount += 1
                if samples.count < cap {
                    let rel = relativeDisplayPath(itemPath, underRootPath: canonicalRoot)
                    samples.append(rel)
                }
                if (try? itemURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    enumerator.skipDescendants()
                }
            }
        }
        return ExclusionPreview(matchedCount: excludedCount, sampleRelativePaths: samples)
    }

    /// Counts files or directories under `rootPath` that match the candidate exclusion patterns.
    public static func previewExcludedPathCount(
        rootPath: String,
        patterns: [String],
        fileManager: FileManager = .default
    ) -> Int {
        previewExcludedPaths(
            rootPath: rootPath,
            patterns: patterns,
            sampleLimit: 0,
            fileManager: fileManager
        ).matchedCount
    }

    private static func relativeDisplayPath(
        _ path: String, underRootPath rootPath: String
    ) -> String {
        guard path.hasPrefix(rootPath) else { return path }
        let suffix = path.dropFirst(rootPath.count)
        let trimmed = suffix.hasPrefix("/") ? suffix.dropFirst() : suffix
        return trimmed.isEmpty ? path : String(trimmed)
    }
}
