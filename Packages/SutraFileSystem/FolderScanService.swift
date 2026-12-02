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
            options ?? DiscoveryOptions(excludedDirectoryPaths: excludedPaths)

        let discovery = DirectoryDiscoverer.discover(
            rootURL: rootURL,
            options: discoveryOptions
        )

        let existingFiles = try await database.read { conn in
            try IndexedFileRepository.listFiles(forRootID: root.id, on: conn)
        }

        let now = Date()
        let plan = FileReconciler.reconcile(
            rootID: root.id,
            sessionID: sessionID,
            discovered: discovery.discoveredFiles,
            existing: existingFiles,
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
            deletedCount: plan.deletedCount,
            inaccessibleCount: plan.inaccessibleCount
        )

        try await database.write { conn in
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
}
