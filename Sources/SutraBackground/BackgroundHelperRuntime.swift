import Foundation
import SutraConfiguration
import SutraCore
import SutraFileOperations
import SutraFileSystem
import SutraIPC
import SutraIntelligence
import SutraPersistence
import SutraProcessing
import SutraSearch
import SutraSimilarity

/// Core daemon actor for `SutraBackground` owning database writes (`SQLiteWriterLease`),
/// `FSEvents` incremental monitoring, durable job recovery, and typed XPC request dispatch.
public actor BackgroundHelperRuntime: IPCRequestHandling {
    private let storagePaths: SutraStoragePaths
    private let preferencesStore: SutraPreferencesStore
    private let logger = SutraLogger(category: .background)
    private let fseventsDebounce: Duration

    private var database: SutraDatabase?
    private var watcher: FolderWatcherService?

    public init(
        storagePaths: SutraStoragePaths = .standard(),
        fseventsDebounce: Duration = .milliseconds(450)
    ) {
        self.storagePaths = storagePaths
        self.preferencesStore = SutraPreferencesStore(storagePaths: storagePaths)
        self.fseventsDebounce = fseventsDebounce
    }

    /// Opens the database with the single-writer lease, recovers interrupted work,
    /// starts `FSEvents` watching active roots, and drains pending extraction jobs if unpaused.
    public func start() async throws {
        let db = try ensureDatabase()
        let recovery = try await db.write { conn in
            let sessions = try ScanSessionRepository.markInterruptedSessions(on: conn)
            let jobs = try ProcessingJobRepository.recoverRunningJobs(on: conn)
            return (sessions, jobs)
        }
        if recovery.0 > 0 || recovery.1 > 0 {
            logger.notice(
                "Recovered interrupted background work: sessions=\(recovery.0) jobs=\(recovery.1)"
            )
        }

        let prefs = loadPreferencesSafely()
        await refreshWatcher(isPaused: prefs.isIndexingPaused)

        if !prefs.isIndexingPaused {
            let worker = ExtractionJobWorker(database: db)
            let summary = try await worker.processPendingJobs()
            if summary.processedCount > 0 {
                logger.info(
                    "Startup extraction pass: processed=\(summary.processedCount) extracted=\(summary.extractedCount) skipped=\(summary.skippedCount) failed=\(summary.failedCount)"
                )
            }
        }
    }

    public func stop() {
        watcher?.stop()
        watcher = nil
        database = nil
    }

    /// Runs a bounded one-shot pass (`--recover` / `--process`) sharing the exact same recovery logic.
    public func runOneShot(processPending: Bool) async throws {
        let db = try ensureDatabase()
        let recovery = try await db.write { conn in
            let sessions = try ScanSessionRepository.markInterruptedSessions(on: conn)
            let jobs = try ProcessingJobRepository.recoverRunningJobs(on: conn)
            return (sessions, jobs)
        }
        logger.info("Recovery complete sessions=\(recovery.0) jobs=\(recovery.1)")

        let prefs = loadPreferencesSafely()
        if processPending && !prefs.isIndexingPaused {
            let worker = ExtractionJobWorker(database: db)
            let summary = try await worker.processPendingJobs()
            logger.info(
                "Background extraction pass processed=\(summary.processedCount) extracted=\(summary.extractedCount) skipped=\(summary.skippedCount) failed=\(summary.failedCount)"
            )
        }
    }

    // MARK: - IPCRequestHandling

    public func handle(_ request: IPCRequest) async -> IPCResponse {
        do {
            let db = try ensureDatabase()
            switch request {
            case .getStatus:
                let prefs = loadPreferencesSafely()
                let snapshot = try await db.read { conn in
                    try IndexDiagnosticsRepository.fetchSnapshot(on: conn)
                }
                return .status(
                    RuntimeStatusSnapshot(
                        helperState: .running,
                        databasePath: storagePaths.databaseFileURL.path(percentEncoded: false),
                        isIndexingPaused: prefs.isIndexingPaused,
                        scanRootCount: snapshot.scanRootCount,
                        indexedFileCount: snapshot.activeFileCount
                    )
                )

            case .listScanRoots:
                let roots = try await db.read { conn in
                    try ScanRootRepository.listAll(on: conn)
                }
                return .scanRoots(roots)

            case .addScanRoot(let path):
                let scanner = FolderScanService(database: db, storagePaths: storagePaths)
                let root = try await scanner.addRoot(
                    at: URL(fileURLWithPath: path, isDirectory: true))
                await refreshWatcher(isPaused: loadPreferencesSafely().isIndexingPaused)
                return .scanRoots([root])

            case .removeScanRoot(let rootID):
                let scanner = FolderScanService(database: db, storagePaths: storagePaths)
                try await scanner.removeRoot(id: rootID)
                await refreshWatcher(isPaused: loadPreferencesSafely().isIndexingPaused)
                return .acknowledged(contractVersion: IPCContractVersion.current)

            case .updateRootExclusions(let rootID, let patterns):
                let scanner = FolderScanService(database: db, storagePaths: storagePaths)
                let result = try await scanner.updateExclusionPatterns(
                    rootID: rootID,
                    patterns: patterns
                )
                await refreshWatcher(isPaused: loadPreferencesSafely().isIndexingPaused)
                return .scanRoots([result.root])

            case .startScan(let maybeRootID):
                let scanner = FolderScanService(database: db, storagePaths: storagePaths)
                let sessions: [ScanSession]
                if let rootID = maybeRootID {
                    sessions = [try await scanner.scanRoot(id: rootID, triggerKind: .manual)]
                } else {
                    sessions = try await scanner.scanAllActiveRoots(triggerKind: .manual)
                }
                let prefs = loadPreferencesSafely()
                if !prefs.isIndexingPaused {
                    let worker = ExtractionJobWorker(database: db)
                    _ = try await worker.processPendingJobs()
                }
                await refreshWatcher(isPaused: prefs.isIndexingPaused)
                return .activity(sessions)

            case .pauseProcessing:
                var prefs = loadPreferencesSafely()
                prefs.isIndexingPaused = true
                try preferencesStore.save(prefs)
                await refreshWatcher(isPaused: true)
                return .acknowledged(contractVersion: IPCContractVersion.current)

            case .resumeProcessing:
                var prefs = loadPreferencesSafely()
                prefs.isIndexingPaused = false
                try preferencesStore.save(prefs)
                await refreshWatcher(isPaused: false)
                let worker = ExtractionJobWorker(database: db)
                _ = try await worker.processPendingJobs()
                return .acknowledged(contractVersion: IPCContractVersion.current)

            case .search(let query):
                let response = try await SearchService().search(query, in: db)
                return .searchResults(response)

            case .readActivity(let limit):
                let sessions = try await db.read { conn in
                    try ScanSessionRepository.listRecent(limit: max(1, min(limit, 200)), on: conn)
                }
                return .activity(sessions)

            case .moveToTrash(let fileIDs):
                let entries = try await SafeFileOperationService().moveToTrash(
                    fileIDs: fileIDs,
                    in: db
                )
                return .fileOperations(entries)

            case .restoreOperation(let operationID, let allowCollisionRename):
                let entry = try await SafeFileOperationService().restore(
                    operationID: operationID,
                    allowCollisionRename: allowCollisionRename,
                    in: db
                )
                return .fileOperations([entry])

            case .retryFailedJobs:
                _ = try await db.write { conn in
                    try ProcessingJobRepository.resetFailedJobs(on: conn)
                }
                if !loadPreferencesSafely().isIndexingPaused {
                    let worker = ExtractionJobWorker(database: db)
                    _ = try await worker.processPendingJobs()
                }
                return .acknowledged(contractVersion: IPCContractVersion.current)

            case .analyzeDuplicates(let rootID, let forceRecompute):
                let report = try await DuplicateDetectionService().analyze(
                    rootID: rootID,
                    forceRecompute: forceRecompute,
                    in: db
                )
                return .duplicateReport(report)

            case .analyzeOrganizer(let rootID):
                let prefs = loadPreferencesSafely()
                let proposal = try await FolderOrganizerService().analyzeFolder(
                    rootID: rootID,
                    preferences: prefs,
                    in: db
                )
                return .organizerProposal(proposal)

            case .applyOrganizerMoves(let requests, let collisionPolicy):
                let entries = try await SafeFileOperationService().applyMoves(
                    requests: requests,
                    collisionPolicy: collisionPolicy,
                    in: db
                )
                return .fileOperations(entries)

            case .undoOperationBatch(let batchID, let allowCollisionRename):
                let entries = try await SafeFileOperationService().undoBatch(
                    batchID: batchID,
                    allowCollisionRename: allowCollisionRename,
                    in: db
                )
                return .fileOperations(entries)

            case .addTag(let fileID, let tag, let source):
                let tags = try await SearchService().addTag(
                    tag,
                    toFileID: fileID,
                    source: source,
                    in: db
                )
                return .tags(tags)

            case .removeTag(let fileID, let tag):
                let tags = try await SearchService().removeTag(
                    tag,
                    fromFileID: fileID,
                    in: db
                )
                return .tags(tags)

            case .upsertSmartCollection(let collection):
                let collections = try await SearchService().saveSmartCollection(
                    collection,
                    in: db
                )
                return .smartCollections(collections)

            case .deleteSmartCollection(let id):
                let collections = try await SearchService().deleteSmartCollection(
                    id: id,
                    in: db
                )
                return .smartCollections(collections)
            }
        } catch let error as SutraError {
            logger.error(error)
            return .failure(code: error.code, message: error.userMessage)
        } catch {
            let wrapped = SutraError(
                code: .internalFailure,
                userMessage: "Background helper request failed: \(error.localizedDescription)",
                diagnosticDetail: String(describing: error)
            )
            logger.error(wrapped)
            return .failure(code: wrapped.code, message: wrapped.userMessage)
        }
    }

    // MARK: - FSEvents Handling

    func handleFSEventsChange(rootIDs: Set<UUID>) async {
        let prefs = loadPreferencesSafely()
        guard !prefs.isIndexingPaused else { return }

        do {
            let db = try ensureDatabase()
            let scanner = FolderScanService(database: db, storagePaths: storagePaths)
            for rootID in rootIDs {
                _ = try await scanner.scanRoot(id: rootID, triggerKind: .fsevents)
            }
            let worker = ExtractionJobWorker(database: db)
            _ = try await worker.processPendingJobs()
            await refreshWatcher(isPaused: false)
        } catch let error as SutraError {
            logger.error(error)
        } catch {
            logger.warning("Incremental FSEvents processing failed")
            logger.debugPrivate("fseventsError", sensitiveValue: error.localizedDescription)
        }
    }

    // MARK: - Private Helpers

    private func ensureDatabase() throws -> SutraDatabase {
        if let database {
            return database
        }
        let db = try SutraDatabase(
            databaseURL: storagePaths.databaseFileURL,
            mode: .readWrite
        )
        self.database = db
        return db
    }

    private func loadPreferencesSafely() -> SutraPreferences {
        do {
            return try preferencesStore.load()
        } catch let error as SutraError {
            logger.error(error)
            return .default
        } catch {
            logger.warning("Unable to read saved preferences; using defaults.")
            return .default
        }
    }

    private func refreshWatcher(isPaused: Bool) async {
        if isPaused {
            watcher?.updateWatchedRoots([])
            return
        }

        let db: SutraDatabase
        do {
            db = try ensureDatabase()
        } catch {
            return
        }

        let roots: [ScanRoot]
        do {
            roots = try await db.read { conn in
                try ScanRootRepository.listAll(on: conn)
            }
        } catch {
            return
        }

        if watcher == nil {
            let dbDirPath = storagePaths.databaseDirectory.path(percentEncoded: false)
            watcher = FolderWatcherService(
                debounceInterval: fseventsDebounce,
                excludedDirectoryPaths: [dbDirPath]
            ) { [weak self] rootIDs in
                await self?.handleFSEventsChange(rootIDs: rootIDs)
            }
        }
        watcher?.updateWatchedRoots(roots)
    }
}
