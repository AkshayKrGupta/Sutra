import AppKit
import Foundation
import Observation
import SutraAuthentication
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

/// Main-actor application state coordinating folder selection, scanning, extraction/OCR, and inspection.
@MainActor
@Observable
final class SutraAppStore {
    var roots: [ScanRoot] = []
    var files: [IndexedFileSummary] = []
    var recentSessions: [ScanSession] = []
    var failedOrSkippedJobs: [ProcessingJob] = []
    var failedJobFiles: [UUID: IndexedFile] = [:]
    var selectedInspection: FileInspectionDetail?
    var activeFileCount: Int = 0
    var extractedContentCount: Int = 0
    var queuedJobCount: Int = 0
    var completedJobCount: Int = 0
    var failedJobCount: Int = 0
    var skippedJobCount: Int = 0
    var selectedRootFilterID: UUID?
    var selectedStatusFilter: FileStatus?
    var hasMoreFiles: Bool = false
    var isLoadingMoreFiles: Bool = false
    var searchQueryText: String = ""
    var selectedSearchScope: SearchSourceScope = .all
    var searchResponse: SearchResponse?
    var preferences: SutraPreferences = .default
    var onboardingState = OnboardingState()
    var isOnboardingPresented: Bool = false
    var requestedSidebarSection: MainSidebarSection?
    var requestedSearchSelectionID: UUID?
    var isScanning: Bool = false
    var isSearching: Bool = false
    var helperStatus = HelperStatusDetail(
        state: .unavailable,
        requiresSystemSettingsApproval: false,
        statusSummary: "Not enabled (foreground fallback active)"
    )
    var isUpdatingHelper: Bool = false
    var duplicateReport: DuplicateAnalysisReport?
    var isAnalyzingDuplicates: Bool = false
    var selectedDuplicateFileIDs: Set<UUID> = []
    var organizerProposal: FolderOrganizationProposal?
    var selectedOrganizerRootID: UUID?
    var isAnalyzingOrganizer: Bool = false
    var operationJournal: [FileOperationJournalEntry] = []
    var isPerformingFileOperation: Bool = false
    var restoreConflictEntry: FileOperationJournalEntry?
    var isAppLocked: Bool = false
    var appLockError: String?
    var statusMessage: String?
    var errorMessage: String?

    let storagePaths: SutraStoragePaths
    let helperController: BackgroundHelperController
    private let lockService: AppLockService
    private let preferencesStore: SutraPreferencesStore
    private let onboardingStore: SutraOnboardingStore
    private var isUnlockingApp: Bool = false
    private let logger = SutraLogger(category: .app)

    init(
        storagePaths: SutraStoragePaths = .standard(),
        helperController: BackgroundHelperController = BackgroundHelperController(),
        lockService: AppLockService = AppLockService()
    ) {
        self.storagePaths = storagePaths
        self.helperController = helperController
        self.lockService = lockService
        self.preferencesStore = SutraPreferencesStore(storagePaths: storagePaths)
        self.onboardingStore = SutraOnboardingStore(storagePaths: storagePaths)
        if let saved = try? preferencesStore.load() {
            self.preferences = saved
            self.isAppLocked = saved.isAppLockEnabled
        }
        if let savedOnboarding = try? onboardingStore.load() {
            self.onboardingState = savedOnboarding
        }
        applyAppAppearance(preferences.appearanceMode)
    }

    func bootstrap() async {
        reloadPreferences()
        reloadOnboardingState()
        if !onboardingState.hasCompletedOnboarding && !onboardingState.wasSkipped {
            isOnboardingPresented = true
        }
        await refreshHelperStatus()
        await refreshFromDatabase(fallbackMessage: "Unable to open local Sutra database.")
    }

    func refreshHelperStatus() async {
        helperStatus = await helperController.currentStatus()
    }

    func setBackgroundHelperEnabled(_ enabled: Bool) async {
        isUpdatingHelper = true
        errorMessage = nil
        statusMessage = nil
        defer { isUpdatingHelper = false }

        do {
            helperStatus = try await helperController.setEnabled(enabled)
            var updated = preferences
            updated.isBackgroundHelperEnabled = enabled
            updatePreferences(updated)
            statusMessage =
                enabled
                ? "Background helper enabled (\(helperStatus.statusSummary))."
                : "Background helper disabled; local scans run in-process."
        } catch {
            recordError(
                error,
                fallbackCode: .ipcUnavailable,
                fallbackMessage: "Failed to update Background Helper registration."
            )
            helperStatus = await helperController.currentStatus()
        }
    }

    func openLoginItemsSettings() {
        BackgroundHelperController.openLoginItemsSettings()
    }

    func chooseAndAddFolder() async {
        guard
            let url = chooseDirectoryPanel(
                prompt: "Choose Folder",
                message:
                    "Sutra only prepares folders you explicitly choose. Originals stay in place.",
                directoryURL: nil
            )
        else {
            return
        }

        await addAndScanFolder(at: url)
    }

    func reauthorizeRoot(_ root: ScanRoot) async {
        let initialURL = URL(fileURLWithPath: root.path, isDirectory: true)
        let startDirectory =
            FileManager.default.fileExists(atPath: initialURL.path(percentEncoded: false))
            ? initialURL
            : initialURL.deletingLastPathComponent()
        guard
            let url = chooseDirectoryPanel(
                prompt: "Grant Access",
                message: "Select '\(root.displayName)' to restore access and refresh its index.",
                directoryURL: startDirectory
            )
        else {
            return
        }

        await addAndScanFolder(at: url)
        if errorMessage == nil {
            statusMessage = "Updated access and scanned '\(url.lastPathComponent)'."
        }
    }

    func handleDroppedFolderURLs(_ urls: [URL]) async {
        let directories = urls.filter { url in
            guard url.isFileURL else { return false }
            let isDir = try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory
            return isDir == true
        }
        guard !directories.isEmpty else {
            errorMessage = "Only folders can be dropped into Locations."
            return
        }
        for directory in directories {
            await addAndScanFolder(at: directory)
        }
        if errorMessage == nil {
            statusMessage =
                directories.count == 1
                ? "Added and scanned '\(directories[0].lastPathComponent)'."
                : "Added and scanned \(directories.count) dropped folders."
        }
    }

    private func chooseDirectoryPanel(
        prompt: String,
        message: String,
        directoryURL: URL?
    ) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = prompt
        panel.message = message
        panel.directoryURL = directoryURL

        guard panel.runModal() == .OK else {
            return nil
        }
        return panel.url
    }

    func addAndScanFolder(at url: URL) async {
        let storagePaths = self.storagePaths
        let isPaused = self.preferences.isIndexingPaused
        await performScanningOperation(
            fallbackMessage: "Failed to add or scan the selected folder."
        ) {
            let folderPath = url.path(percentEncoded: false)
            let addResponse = try await helperController.client.sendWithFallback(
                .addScanRoot(path: folderPath)
            ) { @Sendable in
                let root = try await Self.withWriterDatabase(storagePaths: storagePaths) { db in
                    let service = FolderScanService(database: db, storagePaths: storagePaths)
                    let bookmark = ScanRootValidator.createBookmarkData(for: url)
                    return try await service.addRoot(at: url, bookmarkData: bookmark)
                }
                return .scanRoots([root])
            }

            guard case .scanRoots(let addedRoots) = addResponse, let root = addedRoots.first else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response while adding folder location."
                )
            }

            let rootID = root.id
            _ = try await helperController.client.sendWithFallback(.startScan(rootID: rootID)) {
                @Sendable in
                try await Self.performLocalScan(
                    storagePaths: storagePaths,
                    isIndexingPaused: isPaused,
                    rootID: rootID
                )
            }
        }
    }

    func scanRoot(id: UUID) async {
        let storagePaths = self.storagePaths
        let isPaused = self.preferences.isIndexingPaused
        await performScanningOperation(fallbackMessage: "Folder scan failed.") {
            _ = try await helperController.client.sendWithFallback(.startScan(rootID: id)) {
                @Sendable in
                try await Self.performLocalScan(
                    storagePaths: storagePaths,
                    isIndexingPaused: isPaused,
                    rootID: id
                )
            }
        }
    }

    func scanAllRoots() async {
        let storagePaths = self.storagePaths
        let isPaused = self.preferences.isIndexingPaused
        await performScanningOperation(fallbackMessage: "Scan failed.") {
            _ = try await helperController.client.sendWithFallback(.startScan(rootID: nil)) {
                @Sendable in
                try await Self.performLocalScan(
                    storagePaths: storagePaths,
                    isIndexingPaused: isPaused,
                    rootID: nil
                )
            }
        }
    }

    func retryFailedJobs() async {
        let storagePaths = self.storagePaths
        let isPaused = self.preferences.isIndexingPaused
        await performScanningOperation(fallbackMessage: "Retry failed.") {
            _ = try await helperController.client.sendWithFallback(.retryFailedJobs) {
                @Sendable in
                try await Self.withWriterDatabase(storagePaths: storagePaths) { db in
                    _ = try await db.write { conn in
                        try ProcessingJobRepository.resetFailedJobs(on: conn)
                    }
                    if !isPaused {
                        let worker = ExtractionJobWorker(database: db)
                        _ = try await worker.processPendingJobs()
                    }
                }
                return .acknowledged(contractVersion: IPCContractVersion.current)
            }
            statusMessage = "Retried queued and failed extraction jobs."
        }
    }

    func removeRoot(id: UUID) async {
        let storagePaths = self.storagePaths
        errorMessage = nil
        do {
            _ = try await helperController.client.sendWithFallback(.removeScanRoot(rootID: id)) {
                @Sendable in
                try await Self.withWriterDatabase(storagePaths: storagePaths) { db in
                    let service = FolderScanService(database: db, storagePaths: storagePaths)
                    try await service.removeRoot(id: id)
                }
                return .acknowledged(contractVersion: IPCContractVersion.current)
            }
            if selectedRootFilterID == id {
                selectedRootFilterID = nil
            }
            selectedInspection = nil
            if let db = try openReadOnlyDatabaseIfPresent() {
                try await refresh(using: db)
            } else {
                clearLoadedState()
            }
        } catch {
            recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Failed to remove folder location."
            )
        }
    }

    func reloadFiles(pageSize: Int = 500) async {
        do {
            guard let db = try openReadOnlyDatabaseIfPresent() else {
                files = []
                hasMoreFiles = false
                return
            }
            let rootFilter = selectedRootFilterID
            let statusFilter = selectedStatusFilter
            let fetched = try await db.read { conn in
                try IndexedFileRepository.listSummaries(
                    rootID: rootFilter,
                    status: statusFilter,
                    limit: pageSize + 1,
                    offset: 0,
                    on: conn
                )
            }
            hasMoreFiles = fetched.count > pageSize
            files = Array(fetched.prefix(pageSize))
        } catch {
            recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Failed to load stored file metadata."
            )
        }
    }

    func loadMoreFiles(pageSize: Int = 500) async {
        guard !isLoadingMoreFiles, hasMoreFiles else { return }
        isLoadingMoreFiles = true
        defer { isLoadingMoreFiles = false }

        do {
            guard let db = try openReadOnlyDatabaseIfPresent() else {
                hasMoreFiles = false
                return
            }
            let rootFilter = selectedRootFilterID
            let statusFilter = selectedStatusFilter
            let currentOffset = files.count
            let fetched = try await db.read { conn in
                try IndexedFileRepository.listSummaries(
                    rootID: rootFilter,
                    status: statusFilter,
                    limit: pageSize + 1,
                    offset: currentOffset,
                    on: conn
                )
            }
            hasMoreFiles = fetched.count > pageSize
            let nextPage = Array(fetched.prefix(pageSize))
            let existingIDs = Set(files.map(\.id))
            files.append(contentsOf: nextPage.filter { !existingIDs.contains($0.id) })
        } catch {
            recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Failed to load additional stored files."
            )
        }
    }

    func runSearch() async {
        let trimmed = searchQueryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResponse = nil
            errorMessage = nil
            return
        }

        isSearching = true
        defer { isSearching = false }

        do {
            guard let db = try openReadOnlyDatabaseIfPresent() else {
                searchResponse = SearchResponse(
                    query: try SearchQueryParser.parse(trimmed),
                    results: [],
                    totalMatchedCount: 0,
                    durationMilliseconds: 0
                )
                errorMessage = nil
                return
            }
            let selectedRootPath = selectedRootFilterID.flatMap { id in
                roots.first(where: { $0.id == id })?.path
            }
            let response = try await SearchService().search(
                rawQuery: trimmed,
                folderOverride: selectedRootPath,
                scopeOverride: selectedSearchScope == .all ? nil : selectedSearchScope,
                limit: 100,
                in: db
            )
            searchResponse = response
            errorMessage = nil
        } catch {
            searchResponse = nil
            recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Search failed."
            )
        }
    }

    func summaryForFile(id: UUID?) -> IndexedFileSummary? {
        guard let id else { return nil }
        if let hit = searchResponse?.results.first(where: { $0.file.id == id }) {
            return IndexedFileSummary(file: hit.file, metadata: hit.metadata)
        }
        return files.first(where: { $0.id == id })
    }

    func loadInspection(for fileID: UUID?) async {
        guard let summary = summaryForFile(id: fileID) else {
            selectedInspection = nil
            return
        }
        do {
            guard let db = try openReadOnlyDatabaseIfPresent() else {
                selectedInspection = nil
                return
            }
            let detail = try await db.read { conn -> FileInspectionDetail in
                let content = try FileContentRepository.find(fileID: summary.id, on: conn)
                let pages = try FileContentRepository.listPages(fileID: summary.id, on: conn)
                return FileInspectionDetail(summary: summary, content: content, pages: pages)
            }
            selectedInspection = detail
        } catch {
            recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Failed to load extracted content."
            )
        }
    }

    /// Reveals a file in Finder if still present on disk, returning an actionable error otherwise.
    @discardableResult
    func revealInFinder(path: String) -> SutraError? {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            let error = missingFileError(for: url)
            recordError(error, fallbackCode: .indexUnavailable, fallbackMessage: error.userMessage)
            return error
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return nil
    }

    /// Opens a file with its default macOS app, checking disk existence and LaunchServices result.
    @discardableResult
    func openFile(path: String) -> SutraError? {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            let error = missingFileError(for: url)
            recordError(error, fallbackCode: .indexUnavailable, fallbackMessage: error.userMessage)
            return error
        }
        guard NSWorkspace.shared.open(url) else {
            let error = SutraError(
                code: .unsupportedOperation,
                userMessage:
                    "macOS could not open '\(url.lastPathComponent)'. Verify that a default application is configured for this file type."
            )
            recordError(
                error,
                fallbackCode: .unsupportedOperation,
                fallbackMessage: error.userMessage
            )
            return error
        }
        return nil
    }

    func copyPathToClipboard(_ path: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(path, forType: .string)
        statusMessage = "Copied path to clipboard."
    }

    func handoffOverlaySearchToMainWindow(query: String, selectedFileID: UUID?) async {
        selectedRootFilterID = nil
        selectedSearchScope = .all
        searchQueryText = query
        requestedSearchSelectionID = selectedFileID
        requestedSidebarSection = .search
        await runSearch()
        if let selectedFileID {
            await loadInspection(for: selectedFileID)
        }
    }

    /// Jumps to Search with a pre-filled query (for example from an Organizer bucket click).
    func openSearch(query: String) {
        selectedRootFilterID = nil
        selectedSearchScope = .all
        searchQueryText = query
        requestedSidebarSection = .search
    }

    /// Navigates to Search, clears search query filters if needed, and inspects a specific file by ID.
    func inspectFileInSearch(id: UUID) async {
        selectedRootFilterID = nil
        selectedStatusFilter = nil
        selectedSearchScope = .all
        searchQueryText = ""
        searchResponse = nil
        await reloadFiles()
        requestedSearchSelectionID = id
        requestedSidebarSection = .search
        await loadInspection(for: id)
    }

    func reloadPreferences() {
        do {
            preferences = try preferencesStore.load()
            applyAppAppearance(preferences.appearanceMode)
        } catch {
            recordError(
                error,
                fallbackCode: .configurationFailure,
                fallbackMessage: "Failed to load saved preferences."
            )
        }
    }

    func updateAppearanceMode(_ mode: AppAppearanceMode) {
        var next = preferences
        next.appearanceMode = mode
        updatePreferences(next)
        applyAppAppearance(mode)
    }

    func cycleAppearanceMode() {
        updateAppearanceMode(preferences.appearanceMode.nextMode)
    }

    func applyAppAppearance(_ mode: AppAppearanceMode) {
        NSApp?.appearance = mode.nsAppearance
    }

    func updateSearchShortcut(_ shortcut: SearchShortcut?) {
        var next = preferences
        next.searchShortcut = shortcut
        next.searchShortcutDescription = shortcut?.displayString
        updatePreferences(next)
    }

    func setIndexingPaused(_ paused: Bool) async {
        let storagePaths = self.storagePaths
        var nextPrefs = preferences
        nextPrefs.isIndexingPaused = paused
        let updatedSnapshot = nextPrefs
        errorMessage = nil
        do {
            let request: IPCRequest = paused ? .pauseProcessing : .resumeProcessing
            _ = try await helperController.client.sendWithFallback(request) { @Sendable in
                try SutraPreferencesStore(storagePaths: storagePaths).save(updatedSnapshot)
                return .acknowledged(contractVersion: IPCContractVersion.current)
            }
            preferences = updatedSnapshot
            try preferencesStore.save(updatedSnapshot)
            await refreshFromDatabase(
                fallbackMessage: "Failed to refresh after updating indexing state.")
        } catch {
            recordError(
                error,
                fallbackCode: .configurationFailure,
                fallbackMessage: "Failed to update indexing state."
            )
        }
    }

    func updatePreferences(_ updated: SutraPreferences) {
        preferences = updated
        do {
            try preferencesStore.save(updated)
            errorMessage = nil
        } catch {
            recordError(
                error,
                fallbackCode: .configurationFailure,
                fallbackMessage: "Failed to save preferences."
            )
        }
    }

    func reloadOnboardingState() {
        do {
            onboardingState = try onboardingStore.load()
        } catch {
            recordError(
                error,
                fallbackCode: .configurationFailure,
                fallbackMessage: "Failed to load onboarding state."
            )
        }
    }

    func completeOnboarding() {
        onboardingState.hasCompletedOnboarding = true
        onboardingState.wasSkipped = false
        onboardingState.currentStep = .ready
        isOnboardingPresented = false
        saveOnboardingState()
    }

    func skipOnboarding() {
        onboardingState.wasSkipped = true
        isOnboardingPresented = false
        saveOnboardingState()
    }

    func reopenOnboarding() {
        onboardingState.currentStep = .welcome
        isOnboardingPresented = true
    }

    private func saveOnboardingState() {
        do {
            try onboardingStore.save(onboardingState)
        } catch {
            recordError(
                error,
                fallbackCode: .configurationFailure,
                fallbackMessage: "Failed to save onboarding state."
            )
        }
    }

    private func performScanningOperation(
        fallbackMessage: String,
        operation: () async throws -> Void
    ) async {
        errorMessage = nil
        isScanning = true
        defer { isScanning = false }

        do {
            try await operation()
            if let db = try openReadOnlyDatabaseIfPresent() {
                try await refresh(using: db)
            } else {
                clearLoadedState()
            }
        } catch {
            recordError(error, fallbackCode: .databaseFailure, fallbackMessage: fallbackMessage)
        }
    }

    nonisolated private static func performLocalScan(
        storagePaths: SutraStoragePaths,
        isIndexingPaused: Bool,
        rootID: UUID?
    ) async throws -> IPCResponse {
        let sessions = try await withWriterDatabase(storagePaths: storagePaths) { db in
            let service = FolderScanService(database: db, storagePaths: storagePaths)
            let scanSessions: [ScanSession] =
                if let rootID {
                    [try await service.scanRoot(id: rootID, triggerKind: .manual)]
                } else {
                    try await service.scanAllActiveRoots(triggerKind: .manual)
                }
            if !isIndexingPaused {
                let worker = ExtractionJobWorker(database: db)
                _ = try await worker.processPendingJobs()
            }
            return scanSessions
        }
        return .activity(sessions)
    }

    private func refreshFromDatabase(fallbackMessage: String) async {
        do {
            if let db = try openReadOnlyDatabaseIfPresent() {
                try await refresh(using: db)
            } else {
                clearLoadedState()
            }
        } catch {
            recordError(error, fallbackCode: .databaseFailure, fallbackMessage: fallbackMessage)
        }
    }

    private func clearLoadedState() {
        activeFileCount = 0
        extractedContentCount = 0
        queuedJobCount = 0
        completedJobCount = 0
        failedJobCount = 0
        skippedJobCount = 0
        roots = []
        failedOrSkippedJobs = []
        failedJobFiles = [:]
        files = []
        hasMoreFiles = false
        recentSessions = []
    }

    private func missingFileError(for url: URL) -> SutraError {
        SutraError(
            code: .indexUnavailable,
            userMessage:
                "'\(url.lastPathComponent)' is no longer at that location. Scan again to reconcile moved or deleted files."
        )
    }

    private func recordError(
        _ error: Error,
        fallbackCode: SutraErrorCode,
        fallbackMessage: String
    ) {
        if let sutraError = error as? SutraError {
            errorMessage = sutraError.userMessage
            logger.error(sutraError)
        } else {
            let wrapped = SutraError(
                code: fallbackCode,
                userMessage: "\(fallbackMessage) (\(error.localizedDescription))",
                diagnosticDetail: String(describing: error)
            )
            errorMessage = wrapped.userMessage
            logger.error(wrapped)
        }
    }

    private func openReadOnlyDatabaseIfPresent() throws -> SutraDatabase? {
        let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: dbPath) else {
            return nil
        }
        return try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
    }

    nonisolated private static func withWriterDatabase<T>(
        storagePaths: SutraStoragePaths,
        _ body: @Sendable (SutraDatabase) async throws -> T
    ) async throws -> T {
        let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
        return try await body(db)
    }

    private func refresh(using db: SutraDatabase) async throws {
        let rootFilter = selectedRootFilterID
        let statusFilter = selectedStatusFilter
        let snapshot = try await db.read { conn in
            let health = try IndexDiagnosticsRepository.fetchSnapshot(on: conn)
            let roots = try ScanRootRepository.listAll(on: conn)
            let issues = try ProcessingJobRepository.listJobs(
                statuses: [.failed, .retryScheduled, .skipped],
                limit: 50,
                on: conn
            )
            var issueFiles: [UUID: IndexedFile] = [:]
            for issue in issues {
                if issueFiles[issue.fileID] == nil,
                    let file = try IndexedFileRepository.find(byID: issue.fileID, on: conn)
                {
                    issueFiles[issue.fileID] = file
                }
            }
            let files = try IndexedFileRepository.listSummaries(
                rootID: rootFilter,
                status: statusFilter,
                limit: 501,
                offset: 0,
                on: conn
            )
            let sessions = try ScanSessionRepository.listRecent(limit: 25, on: conn)
            let journal = try FileOperationJournalRepository.listRecent(limit: 50, on: conn)
            return (health, roots, issues, issueFiles, files, sessions, journal)
        }

        self.activeFileCount = snapshot.0.activeFileCount
        self.extractedContentCount = snapshot.0.extractedContentCount
        self.queuedJobCount = snapshot.0.queuedJobCount
        self.completedJobCount = snapshot.0.completedJobCount
        self.failedJobCount = snapshot.0.failedJobCount
        self.skippedJobCount = snapshot.0.skippedJobCount
        self.roots = snapshot.1
        self.failedOrSkippedJobs = snapshot.2
        self.failedJobFiles = snapshot.3
        self.hasMoreFiles = snapshot.4.count > 500
        self.files = Array(snapshot.4.prefix(500))
        self.recentSessions = snapshot.5
        self.operationJournal = snapshot.6

        if !searchQueryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await runSearch()
        }
    }

    // MARK: - M6 Duplicates, Organizer, Trash/Restore & App Lock

    func analyzeDuplicates(rootID: UUID? = nil, forceRecompute: Bool = false) async {
        guard
            FileManager.default.fileExists(
                atPath: storagePaths.databaseFileURL.path(percentEncoded: false))
        else {
            duplicateReport = DuplicateAnalysisReport()
            return
        }
        isAnalyzingDuplicates = true
        errorMessage = nil
        defer { isAnalyzingDuplicates = false }

        do {
            let storagePaths = self.storagePaths
            let response = try await helperController.client.sendWithFallback(
                .analyzeDuplicates(rootID: rootID, forceRecompute: forceRecompute)
            ) { @Sendable in
                let computed = try await Self.withWriterDatabase(storagePaths: storagePaths) { db in
                    try await DuplicateDetectionService().analyze(
                        rootID: rootID,
                        forceRecompute: forceRecompute,
                        in: db
                    )
                }
                return .duplicateReport(computed)
            }
            guard case .duplicateReport(let report) = response else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response during duplicate analysis."
                )
            }
            duplicateReport = report
            selectedDuplicateFileIDs.removeAll()
        } catch {
            recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Duplicate analysis failed."
            )
        }
    }

    func toggleDuplicateSelection(fileID: UUID) {
        if selectedDuplicateFileIDs.contains(fileID) {
            selectedDuplicateFileIDs.remove(fileID)
        } else {
            selectedDuplicateFileIDs.insert(fileID)
        }
    }

    /// Selects only non-keep items in confirmed exact duplicate groups (`ADR-005`).
    /// Visually similar images are never preselected.
    func selectNonKeepExactDuplicates() {
        guard let report = duplicateReport else { return }
        var ids: Set<UUID> = []
        for group in report.exactGroups {
            for item in group.items where !item.isSuggestedKeep {
                ids.insert(item.file.id)
            }
        }
        selectedDuplicateFileIDs = ids
    }

    func moveSelectedDuplicatesToTrash() async {
        let targetIDs = Array(selectedDuplicateFileIDs)
        guard !targetIDs.isEmpty else { return }

        isPerformingFileOperation = true
        errorMessage = nil
        defer { isPerformingFileOperation = false }

        let storagePaths = self.storagePaths
        do {
            let trashResponse = try await helperController.client.sendWithFallback(
                .moveToTrash(fileIDs: targetIDs)
            ) { @Sendable in
                let result = try await Self.withWriterDatabase(storagePaths: storagePaths) { db in
                    try await SafeFileOperationService().moveToTrash(
                        fileIDs: targetIDs,
                        in: db
                    )
                }
                return .fileOperations(result)
            }
            guard case .fileOperations(let entries) = trashResponse else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response while moving files to Trash."
                )
            }
            selectedDuplicateFileIDs.removeAll()
            statusMessage = "Moved \(entries.count) file(s) to macOS Trash."
            await refreshFromDatabase(
                fallbackMessage: "Failed to refresh index after Trash operation.")
            await analyzeDuplicates()
        } catch {
            recordError(
                error,
                fallbackCode: .operationConflict,
                fallbackMessage: "Failed to move selected files to Trash."
            )
            await refreshFromDatabase(
                fallbackMessage: "Failed to refresh operation journal.")
        }
    }

    func restoreJournalEntry(
        _ entry: FileOperationJournalEntry,
        allowCollisionRename: Bool = false
    ) async {
        isPerformingFileOperation = true
        errorMessage = nil
        restoreConflictEntry = nil
        defer { isPerformingFileOperation = false }

        let storagePaths = self.storagePaths
        let entryID = entry.id
        do {
            let response = try await helperController.client.sendWithFallback(
                .restoreOperation(operationID: entryID, allowCollisionRename: allowCollisionRename)
            ) { @Sendable in
                let restored = try await Self.withWriterDatabase(storagePaths: storagePaths) { db in
                    try await SafeFileOperationService().restore(
                        operationID: entryID,
                        allowCollisionRename: allowCollisionRename,
                        in: db
                    )
                }
                return .fileOperations([restored])
            }
            if case .fileOperations(let restored) = response, let restoredEntry = restored.first {
                statusMessage = "Restored '\(restoredEntry.filename)' from Trash."
            }
            await refreshFromDatabase(
                fallbackMessage: "Failed to refresh index after restoring file.")
            if duplicateReport != nil {
                await analyzeDuplicates()
            }
        } catch let error as SutraError
            where error.code == .operationConflict
            && !allowCollisionRename && error.userMessage.contains("already exists")
        {
            restoreConflictEntry = entry
        } catch {
            recordError(
                error,
                fallbackCode: .operationConflict,
                fallbackMessage: "Failed to restore '\(entry.filename)' from Trash."
            )
        }
    }

    func analyzeOrganizerFolder(rootID: UUID? = nil) async {
        guard
            FileManager.default.fileExists(
                atPath: storagePaths.databaseFileURL.path(percentEncoded: false))
        else {
            organizerProposal = nil
            return
        }
        isAnalyzingOrganizer = true
        errorMessage = nil
        defer { isAnalyzingOrganizer = false }

        let storagePaths = self.storagePaths
        let prefsSnapshot = self.preferences
        do {
            let response = try await helperController.client.sendWithFallback(
                .analyzeOrganizer(rootID: rootID)
            ) { @Sendable in
                let proposal = try await Self.withWriterDatabase(storagePaths: storagePaths) { db in
                    try await FolderOrganizerService().analyzeFolder(
                        rootID: rootID,
                        preferences: prefsSnapshot,
                        in: db
                    )
                }
                return .organizerProposal(proposal)
            }
            guard case .organizerProposal(let proposal) = response else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response during Organizer analysis."
                )
            }
            organizerProposal = proposal
        } catch {
            recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Folder organization analysis failed."
            )
        }
    }

    func setOnDeviceAIEnabled(_ enabled: Bool) {
        var next = preferences
        next.isOnDeviceAIEnabled = enabled
        updatePreferences(next)
    }

    func setAppLockEnabled(_ enabled: Bool) {
        var next = preferences
        next.isAppLockEnabled = enabled
        updatePreferences(next)
        if !enabled {
            isAppLocked = false
            appLockError = nil
        }
    }

    func setAutoLockTrigger(_ trigger: AppAutoLockTrigger) {
        var next = preferences
        next.autoLockTrigger = trigger
        updatePreferences(next)
    }

    func setShowMenuBarExtra(_ enabled: Bool) {
        var next = preferences
        next.showMenuBarExtra = enabled
        updatePreferences(next)
    }

    func lockApp() {
        guard preferences.isAppLockEnabled else { return }
        appLockError = nil
        isAppLocked = true
    }

    func handleAppDidResignActive() {
        guard preferences.isAppLockEnabled,
            preferences.autoLockTrigger == .onResignActive,
            !isUnlockingApp
        else {
            return
        }
        lockApp()
    }

    func handleSystemWillSleep() {
        guard preferences.isAppLockEnabled,
            preferences.autoLockTrigger == .onSystemSleep,
            !isUnlockingApp
        else {
            return
        }
        lockApp()
    }

    func refreshOnAppActivation() async {
        guard !isScanning, !isAppLocked else { return }
        await refreshHelperStatus()
        await refreshFromDatabase(fallbackMessage: "Unable to refresh index summary.")
    }

    func resetLocalIndex(includePreferences: Bool = false) async {
        guard !isScanning, !isPerformingFileOperation else { return }
        errorMessage = nil
        statusMessage = nil

        if helperStatus.state == .running || helperStatus.state == .enabled
            || helperStatus.state == .approved
        {
            _ = try? await helperController.setEnabled(false)
            await refreshHelperStatus()
        }

        do {
            let report = try SutraLocalDataMaintenance.resetLocalData(
                storagePaths: storagePaths,
                includePreferences: includePreferences,
                apply: true
            )
            clearLoadedState()
            selectedRootFilterID = nil
            selectedStatusFilter = nil
            selectedInspection = nil
            searchResponse = nil
            duplicateReport = nil
            selectedDuplicateFileIDs.removeAll()
            organizerProposal = nil
            selectedOrganizerRootID = nil
            operationJournal = []
            if includePreferences {
                preferences = .default
                onboardingState = OnboardingState()
                isAppLocked = false
                appLockError = nil
                applyAppAppearance(preferences.appearanceMode)
            }
            statusMessage =
                report.removedPaths.isEmpty
                ? "Local Sutra index was already empty."
                : "Cleared Sutra local index and caches. Original user files were not touched."
        } catch {
            recordError(
                error,
                fallbackCode: .configurationFailure,
                fallbackMessage: "Failed to reset local Sutra index data."
            )
        }
    }

    func unlockApp() async {
        appLockError = nil
        isUnlockingApp = true
        defer { isUnlockingApp = false }
        let result = await lockService.unlock()
        switch result {
        case .success:
            isAppLocked = false
            appLockError = nil
        case .failure(let error):
            appLockError = error.userMessage
        }
    }
}
