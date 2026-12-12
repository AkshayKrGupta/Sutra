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
    let ask: AskCoordinator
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
        self.search = SearchCoordinator(
            workspaceActions: workspaceActions,
            helperController: helperController
        )
        self.ask = AskCoordinator()
        self.maintenance = DuplicatesOrganizerCoordinator(helperController: helperController)
        self.security = SecurityPreferencesCoordinator(
            storagePaths: storagePaths,
            helperController: helperController,
            lockService: lockService
        )

        self.locations.attach(host: self)
        self.search.attach(host: self)
        self.ask.attach(host: self)
        self.maintenance.attach(host: self)
        self.security.attach(host: self)
    }

    // MARK: - Forwarded Observable Properties

    var roots: [ScanRoot] { locations.roots }
    var rootMetricsByID: [UUID: RootMetricsSummary] { locations.rootMetricsByID }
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
    var indexingProgress: IndexingProgressState {
        locations.progressState(isPaused: security.preferences.isIndexingPaused)
    }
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
    var selectedSortOrder: SearchSortOrder {
        get { search.selectedSortOrder }
        set { search.selectedSortOrder = newValue }
    }
    var searchResponse: SearchResponse? {
        get { search.searchResponse }
        set { search.searchResponse = newValue }
    }
    var requestedSearchSelectionID: UUID? {
        get { search.requestedSearchSelectionID }
        set { search.requestedSearchSelectionID = newValue }
    }
    var requestedMatchedPageNumber: Int? { search.requestedMatchedPageNumber }
    var smartCollections: [SmartCollection] { search.smartCollections }
    var activeSmartCollectionID: UUID? {
        get { search.activeSmartCollectionID }
        set { search.activeSmartCollectionID = newValue }
    }
    var interpretedQuery: InterpretedSearchQuery? { search.interpretedQuery }
    var isInterpretingQuery: Bool { search.isInterpretingQuery }
    var searchFocusTrigger: Int { search.searchFocusTrigger }
    var operatorChips: [OperatorChipItem] {
        OperatorChipItem.buildChips(
            roots: locations.roots,
            tags: search.topTags,
            extensions: search.topExtensions,
            includeCommandChip: false
        )
    }

    var duplicateReport: DuplicateAnalysisReport? { maintenance.duplicateReport }
    var isAnalyzingDuplicates: Bool { maintenance.isAnalyzingDuplicates }
    var duplicateKeepRule: DuplicateKeepRule {
        get { maintenance.duplicateKeepRule }
        set { maintenance.duplicateKeepRule = newValue }
    }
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

    func setBackgroundHelperEnabled(_ enabled: Bool) async {
        await locations.setBackgroundHelperEnabled(
            enabled,
            preferences: security.preferences,
            onSavePreferences: { [weak security] updated in security?.updatePreferences(updated) }
        )
    }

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

    func refreshHelperStatus() async { await locations.refreshHelperStatus() }
    func openLoginItemsSettings() { locations.openLoginItemsSettings() }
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

    func reloadFiles(pageSize: Int = 500) async { await search.reloadFiles(pageSize: pageSize) }
    func loadMoreFiles(pageSize: Int = 500) async { await search.loadMoreFiles(pageSize: pageSize) }
    func runSearch() async { await search.runSearch(roots: locations.roots) }
    func summaryForFile(id: UUID?) -> IndexedFileSummary? { search.summaryForFile(id: id) }
    func loadInspection(for fileID: UUID?) async { await search.loadInspection(for: fileID) }
    func matchedPageForFile(id: UUID?) -> Int? { search.matchedPageForFile(id: id) }
    func interpretSearchQuery() async {
        await search.interpretNaturalLanguageQuery(
            roots: locations.roots,
            preferences: security.preferences
        )
    }

    func openSmartCollection(_ collection: SmartCollection) async {
        await search.openSmartCollection(collection, roots: locations.roots)
        requestedSidebarSection = .search
    }

    func saveSmartCollection(
        name: String,
        rawQuery: String,
        symbolName: String = "folder.badge.magnifyingglass",
        rootID: UUID?
    ) async {
        await search.saveSmartCollection(
            name: name,
            rawQuery: rawQuery,
            symbolName: symbolName,
            rootID: rootID
        )
    }

    func deleteSmartCollection(id: UUID) async { await search.deleteSmartCollection(id: id) }
    func addTag(_ rawTag: String, toFileIDs fileIDs: [UUID], source: String = "manual") async {
        await search.addTag(rawTag, toFileIDs: fileIDs, source: source, roots: locations.roots)
    }
    func removeTag(_ tag: String, fromFileID fileID: UUID) async {
        await search.removeTag(tag, fromFileID: fileID, roots: locations.roots)
    }
    @discardableResult func revealInFinder(path: String) -> SutraError? {
        search.revealInFinder(path: path)
    }
    @discardableResult func openFile(path: String) -> SutraError? { search.openFile(path: path) }
    func copyPathToClipboard(_ path: String) { search.copyPathToClipboard(path) }

    var askTurns: [AskConversationTurn] { ask.turns }
    func submitAskQuestion() async {
        await ask.submitQuestion(
            preferences: security.preferences,
            smartCollections: search.smartCollections
        )
    }

    func handoffOverlayAskToMainWindow(
        question: String,
        response: AskAnswerResponse?
    ) async {
        requestedSidebarSection = .ask
        await ask.handoffFromOverlay(
            question: question,
            response: response,
            preferences: security.preferences,
            smartCollections: search.smartCollections
        )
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

    func focusSearchField() {
        requestedSidebarSection = .search
        search.searchFocusTrigger += 1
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
    func recommendedKeepFileID(
        in group: DuplicateGroup,
        resolutionHints: [UUID: Int] = [:]
    ) -> UUID? {
        maintenance.recommendedKeepFileID(in: group, resolutionHints: resolutionHints)
    }
    func selectNonKeepDuplicates(
        for category: DuplicateMatchKind,
        resolutionHints: [UUID: Int] = [:]
    ) {
        maintenance.selectNonKeepDuplicates(for: category, resolutionHints: resolutionHints)
    }
    func selectNonKeepExactDuplicates() { maintenance.selectNonKeepExactDuplicates() }
    func moveSelectedDuplicatesToTrash() async { await maintenance.moveSelectedDuplicatesToTrash() }
    func undoLastTrashBatch() async { await maintenance.undoLastTrashBatch() }
    func dismissTrashUndoToast() { maintenance.dismissTrashUndoToast() }
    func restoreJournalEntry(
        _ entry: FileOperationJournalEntry,
        allowCollisionRename: Bool = false
    ) async {
        await maintenance.restoreJournalEntry(entry, allowCollisionRename: allowCollisionRename)
    }
    func analyzeOrganizerFolder(rootID: UUID? = nil) async {
        await maintenance.analyzeOrganizerFolder(rootID: rootID, preferences: security.preferences)
    }
    func updateExclusionPatterns(rootID: UUID, patterns: [String]) async {
        await locations.updateExclusionPatterns(rootID: rootID, patterns: patterns)
    }
    func applySelectedOrganizerMoves(collisionPolicy: MoveCollisionPolicy) async {
        await maintenance.applySelectedOrganizerMoves(
            collisionPolicy: collisionPolicy, preferences: security.preferences)
    }
    func undoLastOrganizerMoveBatch() async {
        await maintenance.undoLastOrganizerMoveBatch(preferences: security.preferences)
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
            statusMessage = try AppDatabaseSupport.resetLocalIndexData(
                storagePaths: storagePaths,
                includePreferences: includePreferences
            )
            clearLoadedState()
            search.resetFiltersAndSearch()
            ask.clearHistory()
            maintenance.clearAll()
            if includePreferences { security.resetToDefaults() }
        } catch {
            recordError(
                error, fallbackCode: .configurationFailure,
                fallbackMessage: "Failed to reset local Sutra index data.")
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
        let snapshot = try await AppDatabaseSupport.loadStateSnapshot(
            using: db,
            storagePaths: storagePaths,
            rootFilter: search.selectedRootFilterID,
            statusFilter: search.selectedStatusFilter
        )
        locations.applySnapshot(
            health: snapshot.health,
            roots: snapshot.roots,
            rootMetricsByID: snapshot.rootMetricsByID,
            issues: snapshot.issues,
            issueFiles: snapshot.issueFiles,
            sessions: snapshot.sessions
        )
        search.applyLoadedFiles(snapshot.files)
        search.applyAuxiliaryMetadata(
            collections: snapshot.smartCollections,
            tags: snapshot.topTags,
            extensions: snapshot.topExtensions
        )
        maintenance.operationJournal = snapshot.journal
        if !search.searchQueryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await runSearch()
        }
    }

    func clearLoadedState() {
        locations.clear()
        search.clearForDatabaseEmpty()
    }

    func recordError(_ error: Error, fallbackCode: SutraErrorCode, fallbackMessage: String) {
        if let sutraError = error as? SutraError {
            errorMessage = sutraError.userMessage
            logger.error(sutraError)
            return
        }
        let wrapped = SutraError(
            code: fallbackCode,
            userMessage: "\(fallbackMessage) (\(error.localizedDescription))",
            diagnosticDetail: String(describing: error)
        )
        errorMessage = wrapped.userMessage
        logger.error(wrapped)
    }
}
