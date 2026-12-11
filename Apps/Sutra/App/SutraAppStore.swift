import Foundation
import Observation
import SutraAuthentication
import SutraConfiguration
import SutraCore
import SutraFileOperations
import SutraIPC
import SutraPersistence
import SutraSearch

/// Main-actor application state facade coordinating locations, search, duplicates/organizer, and security.
@MainActor
@Observable
final class SutraAppStore: AppCoordinatorHost {
    let locations: LocationsCoordinator
    let search: SearchCoordinator
    let maintenance: DuplicatesOrganizerCoordinator
    let security: SecurityPreferencesCoordinator

    var requestedSidebarSection: MainSidebarSection?
    var statusMessage: String?
    var errorMessage: String?

    let storagePaths: SutraStoragePaths
    let helperController: any BackgroundHelperControlling
    private let logger = SutraLogger(category: .app)

    init(
        storagePaths: SutraStoragePaths = .standard(),
        helperController: any BackgroundHelperControlling = BackgroundHelperController(),
        lockService: AppLockService = AppLockService(),
        folderPicker: any FolderPickerServicing = AppKitFolderPickerService(),
        workspaceActions: any WorkspaceFileActionServicing = AppKitWorkspaceFileActions()
    ) {
        self.storagePaths = storagePaths
        self.helperController = helperController
        self.locations = LocationsCoordinator(
            helperController: helperController,
            folderPicker: folderPicker
        )
        self.search = SearchCoordinator(workspaceActions: workspaceActions)
        self.maintenance = DuplicatesOrganizerCoordinator(helperController: helperController)
        self.security = SecurityPreferencesCoordinator(
            storagePaths: storagePaths,
            helperController: helperController,
            lockService: lockService
        )

        self.locations.attach(host: self)
        self.search.attach(host: self)
        self.maintenance.attach(host: self)
        self.security.attach(host: self)
    }

    // MARK: - Forwarded Observable Properties

    var roots: [ScanRoot] { locations.roots }
    var recentSessions: [ScanSession] { locations.recentSessions }
    var failedOrSkippedJobs: [ProcessingJob] { locations.failedOrSkippedJobs }
    var failedJobFiles: [UUID: IndexedFile] { locations.failedJobFiles }
    var activeFileCount: Int { locations.activeFileCount }
    var extractedContentCount: Int { locations.extractedContentCount }
    var queuedJobCount: Int { locations.queuedJobCount }
    var completedJobCount: Int { locations.completedJobCount }
    var failedJobCount: Int { locations.failedJobCount }
    var skippedJobCount: Int { locations.skippedJobCount }
    var isScanning: Bool { locations.isScanning }
    var helperStatus: HelperStatusDetail { locations.helperStatus }
    var isUpdatingHelper: Bool { locations.isUpdatingHelper }

    var files: [IndexedFileSummary] { search.files }
    var selectedInspection: FileInspectionDetail? { search.selectedInspection }
    var hasMoreFiles: Bool { search.hasMoreFiles }
    var isLoadingMoreFiles: Bool { search.isLoadingMoreFiles }
    var isSearching: Bool { search.isSearching }
    var selectedRootFilterID: UUID? {
        get { search.selectedRootFilterID }
        set { search.selectedRootFilterID = newValue }
    }
    var selectedStatusFilter: FileStatus? {
        get { search.selectedStatusFilter }
        set { search.selectedStatusFilter = newValue }
    }
    var searchQueryText: String {
        get { search.searchQueryText }
        set { search.searchQueryText = newValue }
    }
    var selectedSearchScope: SearchSourceScope {
        get { search.selectedSearchScope }
        set { search.selectedSearchScope = newValue }
    }
    var searchResponse: SearchResponse? {
        get { search.searchResponse }
        set { search.searchResponse = newValue }
    }
    var requestedSearchSelectionID: UUID? {
        get { search.requestedSearchSelectionID }
        set { search.requestedSearchSelectionID = newValue }
    }

    var duplicateReport: DuplicateAnalysisReport? { maintenance.duplicateReport }
    var isAnalyzingDuplicates: Bool { maintenance.isAnalyzingDuplicates }
    var selectedDuplicateFileIDs: Set<UUID> {
        get { maintenance.selectedDuplicateFileIDs }
        set { maintenance.selectedDuplicateFileIDs = newValue }
    }
    var organizerProposal: FolderOrganizationProposal? { maintenance.organizerProposal }
    var selectedOrganizerRootID: UUID? {
        get { maintenance.selectedOrganizerRootID }
        set { maintenance.selectedOrganizerRootID = newValue }
    }
    var isAnalyzingOrganizer: Bool { maintenance.isAnalyzingOrganizer }
    var operationJournal: [FileOperationJournalEntry] { maintenance.operationJournal }
    var isPerformingFileOperation: Bool { maintenance.isPerformingFileOperation }
    var restoreConflictEntry: FileOperationJournalEntry? {
        get { maintenance.restoreConflictEntry }
        set { maintenance.restoreConflictEntry = newValue }
    }

    var preferences: SutraPreferences { security.preferences }
    var onboardingState: OnboardingState { security.onboardingState }
    var isOnboardingPresented: Bool {
        get { security.isOnboardingPresented }
        set { security.isOnboardingPresented = newValue }
    }
    var isAppLocked: Bool {
        get { security.isAppLocked }
        set { security.isAppLocked = newValue }
    }
    var appLockError: String? { security.appLockError }

    // MARK: - Lifecycle & Cross-Coordinator Actions

    func bootstrap() async {
        security.bootstrapState()
        await refreshHelperStatus()
        await refreshFromDatabase(fallbackMessage: "Unable to open local Sutra database.")
    }

    func refreshOnAppActivation() async {
        guard !isScanning, !isAppLocked else { return }
        await refreshHelperStatus()
        await refreshFromDatabase(fallbackMessage: "Unable to refresh index summary.")
    }

    func refreshHelperStatus() async {
        await locations.refreshHelperStatus()
    }

    func setBackgroundHelperEnabled(_ enabled: Bool) async {
        await locations.setBackgroundHelperEnabled(
            enabled,
            preferences: security.preferences,
            onSavePreferences: { [weak security] updated in
                security?.updatePreferences(updated)
            }
        )
    }

    func openLoginItemsSettings() {
        locations.openLoginItemsSettings()
    }

    func chooseAndAddFolder() async {
        await locations.chooseAndAddFolder(isIndexingPaused: security.preferences.isIndexingPaused)
    }

    func reauthorizeRoot(_ root: ScanRoot) async {
        await locations.reauthorizeRoot(
            root,
            isIndexingPaused: security.preferences.isIndexingPaused
        )
    }

    func handleDroppedFolderURLs(_ urls: [URL]) async {
        await locations.handleDroppedFolderURLs(
            urls,
            isIndexingPaused: security.preferences.isIndexingPaused
        )
    }

    func addAndScanFolder(at url: URL) async {
        await locations.addAndScanFolder(
            at: url,
            isIndexingPaused: security.preferences.isIndexingPaused
        )
    }

    func scanRoot(id: UUID) async {
        await locations.scanRoot(id: id, isIndexingPaused: security.preferences.isIndexingPaused)
    }

    func scanAllRoots() async {
        await locations.scanAllRoots(isIndexingPaused: security.preferences.isIndexingPaused)
    }

    func retryFailedJobs() async {
        await locations.retryFailedJobs(isIndexingPaused: security.preferences.isIndexingPaused)
    }

    func removeRoot(id: UUID) async {
        await locations.removeRoot(id: id) { [weak search] removedID in
            if search?.selectedRootFilterID == removedID {
                search?.selectedRootFilterID = nil
            }
            search?.selectedInspection = nil
        }
    }

    // MARK: - Search & Inspection

    func reloadFiles(pageSize: Int = 500) async {
        await search.reloadFiles(pageSize: pageSize)
    }

    func loadMoreFiles(pageSize: Int = 500) async {
        await search.loadMoreFiles(pageSize: pageSize)
    }

    func runSearch() async {
        await search.runSearch(roots: locations.roots)
    }

    func summaryForFile(id: UUID?) -> IndexedFileSummary? {
        search.summaryForFile(id: id)
    }

    func loadInspection(for fileID: UUID?) async {
        await search.loadInspection(for: fileID)
    }

    @discardableResult
    func revealInFinder(path: String) -> SutraError? {
        search.revealInFinder(path: path)
    }

    @discardableResult
    func openFile(path: String) -> SutraError? {
        search.openFile(path: path)
    }

    func copyPathToClipboard(_ path: String) {
        search.copyPathToClipboard(path)
    }

    func handoffOverlaySearchToMainWindow(query: String, selectedFileID: UUID?) async {
        search.selectedRootFilterID = nil
        search.selectedSearchScope = .all
        search.searchQueryText = query
        search.requestedSearchSelectionID = selectedFileID
        requestedSidebarSection = .search
        await runSearch()
        if let selectedFileID {
            await loadInspection(for: selectedFileID)
        }
    }

    func openSearch(query: String) {
        search.selectedRootFilterID = nil
        search.selectedSearchScope = .all
        search.searchQueryText = query
        requestedSidebarSection = .search
    }

    func inspectFileInSearch(id: UUID) async {
        search.selectedRootFilterID = nil
        search.selectedStatusFilter = nil
        search.selectedSearchScope = .all
        search.searchQueryText = ""
        search.searchResponse = nil
        await reloadFiles()
        search.requestedSearchSelectionID = id
        requestedSidebarSection = .search
        await loadInspection(for: id)
    }

    // MARK: - Preferences, Onboarding & App Lock

    func reloadPreferences() { security.reloadPreferences() }
    func updateAppearanceMode(_ mode: AppAppearanceMode) { security.updateAppearanceMode(mode) }
    func cycleAppearanceMode() { security.cycleAppearanceMode() }
    func applyAppAppearance(_ mode: AppAppearanceMode) { security.applyAppAppearance(mode) }
    func updateSearchShortcut(_ shortcut: SearchShortcut?) {
        security.updateSearchShortcut(shortcut)
    }
    func setIndexingPaused(_ paused: Bool) async { await security.setIndexingPaused(paused) }
    func updatePreferences(_ updated: SutraPreferences) { security.updatePreferences(updated) }
    func reloadOnboardingState() { security.reloadOnboardingState() }
    func completeOnboarding() { security.completeOnboarding() }
    func skipOnboarding() { security.skipOnboarding() }
    func reopenOnboarding() { security.reopenOnboarding() }
    func setOnDeviceAIEnabled(_ enabled: Bool) { security.setOnDeviceAIEnabled(enabled) }
    func setAppLockEnabled(_ enabled: Bool) { security.setAppLockEnabled(enabled) }
    func setAutoLockTrigger(_ trigger: AppAutoLockTrigger) { security.setAutoLockTrigger(trigger) }
    func setShowMenuBarExtra(_ enabled: Bool) { security.setShowMenuBarExtra(enabled) }
    func lockApp() { security.lockApp() }
    func handleAppDidResignActive() { security.handleAppDidResignActive() }
    func handleSystemWillSleep() { security.handleSystemWillSleep() }
    func unlockApp() async { await security.unlockApp() }

    // MARK: - Duplicates, Organizer & Operations

    func analyzeDuplicates(rootID: UUID? = nil, forceRecompute: Bool = false) async {
        await maintenance.analyzeDuplicates(rootID: rootID, forceRecompute: forceRecompute)
    }

    func toggleDuplicateSelection(fileID: UUID) {
        maintenance.toggleDuplicateSelection(fileID: fileID)
    }

    func selectNonKeepExactDuplicates() {
        maintenance.selectNonKeepExactDuplicates()
    }

    func moveSelectedDuplicatesToTrash() async {
        await maintenance.moveSelectedDuplicatesToTrash()
    }

    func restoreJournalEntry(
        _ entry: FileOperationJournalEntry,
        allowCollisionRename: Bool = false
    ) async {
        await maintenance.restoreJournalEntry(entry, allowCollisionRename: allowCollisionRename)
    }

    func analyzeOrganizerFolder(rootID: UUID? = nil) async {
        await maintenance.analyzeOrganizerFolder(
            rootID: rootID,
            preferences: security.preferences
        )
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
            search.resetFiltersAndSearch()
            maintenance.clearAll()
            if includePreferences {
                security.resetToDefaults()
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

    // MARK: - AppCoordinatorHost

    func refreshFromDatabase(fallbackMessage: String) async {
        do {
            if let db = try AppDatabaseSupport.openReadOnlyIfPresent(storagePaths: storagePaths) {
                try await refreshAllState(using: db)
            } else {
                clearLoadedState()
            }
        } catch {
            recordError(error, fallbackCode: .databaseFailure, fallbackMessage: fallbackMessage)
        }
    }

    func refreshAllState(using db: SutraDatabase) async throws {
        let rootFilter = search.selectedRootFilterID
        let statusFilter = search.selectedStatusFilter
        let snapshot = try await db.read { conn in
            let health = try IndexDiagnosticsRepository.fetchSnapshot(on: conn)
            let roots = try ScanRootRepository.listAll(on: conn)
            let issues = try ProcessingJobRepository.listJobs(
                statuses: [.failed, .retryScheduled, .skipped],
                limit: 50,
                on: conn
            )
            let issueFiles = try IndexedFileRepository.findByFileIDs(
                issues.map(\.fileID),
                on: conn
            )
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

        locations.applySnapshot(
            health: snapshot.0,
            roots: snapshot.1,
            issues: snapshot.2,
            issueFiles: snapshot.3,
            sessions: snapshot.5
        )
        search.applyLoadedFiles(snapshot.4)
        maintenance.operationJournal = snapshot.6

        if !search.searchQueryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await runSearch()
        }
    }

    func clearLoadedState() {
        locations.clear()
        search.clearForDatabaseEmpty()
    }

    func recordError(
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
}
