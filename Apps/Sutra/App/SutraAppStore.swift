import AppKit
import Foundation
import Observation
import SutraConfiguration
import SutraCore
import SutraFileSystem
import SutraPersistence
import SutraProcessing
import SutraSearch

/// Main-actor application state coordinating folder selection, scanning, extraction/OCR, and inspection.
@MainActor
@Observable
final class SutraAppStore {
    var roots: [ScanRoot] = []
    var files: [IndexedFileSummary] = []
    var recentSessions: [ScanSession] = []
    var failedOrSkippedJobs: [ProcessingJob] = []
    var selectedInspection: FileInspectionDetail?
    var activeFileCount: Int = 0
    var extractedContentCount: Int = 0
    var queuedJobCount: Int = 0
    var completedJobCount: Int = 0
    var failedJobCount: Int = 0
    var skippedJobCount: Int = 0
    var selectedRootFilterID: UUID?
    var selectedStatusFilter: FileStatus?
    var searchQueryText: String = ""
    var selectedSearchScope: SearchSourceScope = .all
    var searchResponse: SearchResponse?
    var preferences: SutraPreferences = .default
    var requestedSidebarSection: MainSidebarSection?
    var requestedSearchSelectionID: UUID?
    var isScanning: Bool = false
    var isSearching: Bool = false
    var errorMessage: String?

    let storagePaths: SutraStoragePaths
    private let preferencesStore: SutraPreferencesStore
    private var database: SutraDatabase?
    private let logger = SutraLogger(category: .app)

    init(storagePaths: SutraStoragePaths = .standard()) {
        self.storagePaths = storagePaths
        self.preferencesStore = SutraPreferencesStore(storagePaths: storagePaths)
        if let saved = try? preferencesStore.load() {
            self.preferences = saved
        }
    }

    func bootstrap() async {
        reloadPreferences()
        do {
            let db = try ensureDatabase()
            try await refresh(using: db)
        } catch let error as SutraError {
            errorMessage = error.userMessage
            logger.error(error)
        } catch {
            errorMessage = "Unable to open local Sutra database."
        }
    }

    func chooseAndAddFolder() async {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Choose Folder"
        panel.message =
            "Sutra only prepares folders you explicitly choose. Originals stay in place."

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        await addAndScanFolder(at: url)
    }

    func addAndScanFolder(at url: URL) async {
        await performScanningOperation(
            fallbackMessage: "Failed to add or scan the selected folder."
        ) { db in
            let service = FolderScanService(database: db, storagePaths: storagePaths)
            let bookmark = ScanRootValidator.createBookmarkData(for: url)
            let root = try await service.addRoot(at: url, bookmarkData: bookmark)
            _ = try await service.scanRoot(id: root.id, triggerKind: .manual)
            let worker = ExtractionJobWorker(database: db)
            _ = try await worker.processPendingJobs()
        }
    }

    func scanRoot(id: UUID) async {
        await performScanningOperation(fallbackMessage: "Folder scan failed.") { db in
            let service = FolderScanService(database: db, storagePaths: storagePaths)
            _ = try await service.scanRoot(id: id, triggerKind: .manual)
            let worker = ExtractionJobWorker(database: db)
            _ = try await worker.processPendingJobs()
        }
    }

    func scanAllRoots() async {
        await performScanningOperation(fallbackMessage: "Scan failed.") { db in
            let service = FolderScanService(database: db, storagePaths: storagePaths)
            _ = try await service.scanAllActiveRoots(triggerKind: .manual)
            let worker = ExtractionJobWorker(database: db)
            _ = try await worker.processPendingJobs()
        }
    }

    func retryFailedJobs() async {
        await performScanningOperation(fallbackMessage: "Retry failed.") { db in
            _ = try await db.write { conn in
                try ProcessingJobRepository.resetFailedJobs(on: conn)
            }
            let worker = ExtractionJobWorker(database: db)
            _ = try await worker.processPendingJobs()
        }
    }

    func removeRoot(id: UUID) async {
        errorMessage = nil
        do {
            let db = try ensureDatabase()
            let service = FolderScanService(database: db, storagePaths: storagePaths)
            try await service.removeRoot(id: id)
            if selectedRootFilterID == id {
                selectedRootFilterID = nil
            }
            selectedInspection = nil
            try await refresh(using: db)
        } catch let error as SutraError {
            errorMessage = error.userMessage
            logger.error(error)
        } catch {
            errorMessage = "Failed to remove folder location."
        }
    }

    func reloadFiles() async {
        do {
            let db = try ensureDatabase()
            let rootFilter = selectedRootFilterID
            let statusFilter = selectedStatusFilter
            files = try await db.read { conn in
                try IndexedFileRepository.listSummaries(
                    rootID: rootFilter,
                    status: statusFilter,
                    limit: 500,
                    on: conn
                )
            }
        } catch let error as SutraError {
            errorMessage = error.userMessage
        } catch {
            errorMessage = "Failed to load stored file metadata."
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
            let db = try ensureDatabase()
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
        } catch let error as SutraError {
            searchResponse = nil
            errorMessage = error.userMessage
            logger.error(error)
        } catch {
            searchResponse = nil
            errorMessage = "Search failed."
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
            let db = try ensureDatabase()
            let detail = try await db.read { conn -> FileInspectionDetail in
                let content = try FileContentRepository.find(fileID: summary.id, on: conn)
                let pages = try FileContentRepository.listPages(fileID: summary.id, on: conn)
                return FileInspectionDetail(summary: summary, content: content, pages: pages)
            }
            selectedInspection = detail
        } catch let error as SutraError {
            errorMessage = error.userMessage
        } catch {
            errorMessage = "Failed to load extracted content."
        }
    }

    func revealInFinder(path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openFile(path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.open(url)
    }

    func copyPathToClipboard(_ path: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(path, forType: .string)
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

    func reloadPreferences() {
        do {
            preferences = try preferencesStore.load()
        } catch let error as SutraError {
            errorMessage = error.userMessage
            logger.error(error)
        } catch {
            errorMessage = "Failed to load saved preferences."
        }
    }

    func updateSearchShortcut(_ shortcut: SearchShortcut?) {
        var next = preferences
        next.searchShortcut = shortcut
        next.searchShortcutDescription = shortcut?.displayString
        updatePreferences(next)
    }

    func updatePreferences(_ updated: SutraPreferences) {
        preferences = updated
        do {
            try preferencesStore.save(updated)
            errorMessage = nil
        } catch let error as SutraError {
            errorMessage = error.userMessage
            logger.error(error)
        } catch {
            errorMessage = "Failed to save preferences."
        }
    }

    private func performScanningOperation(
        fallbackMessage: String,
        operation: (SutraDatabase) async throws -> Void
    ) async {
        errorMessage = nil
        isScanning = true
        defer { isScanning = false }

        do {
            let db = try ensureDatabase()
            try await operation(db)
            try await refresh(using: db)
        } catch let error as SutraError {
            errorMessage = error.userMessage
            logger.error(error)
        } catch {
            errorMessage = fallbackMessage
        }
    }

    private func ensureDatabase() throws -> SutraDatabase {
        if let database {
            return database
        }
        let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
        self.database = db
        return db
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
            let files = try IndexedFileRepository.listSummaries(
                rootID: rootFilter,
                status: statusFilter,
                limit: 500,
                on: conn
            )
            let sessions = try ScanSessionRepository.listRecent(limit: 25, on: conn)
            return (health, roots, issues, files, sessions)
        }

        self.activeFileCount = snapshot.0.activeFileCount
        self.extractedContentCount = snapshot.0.extractedContentCount
        self.queuedJobCount = snapshot.0.queuedJobCount
        self.completedJobCount = snapshot.0.completedJobCount
        self.failedJobCount = snapshot.0.failedJobCount
        self.skippedJobCount = snapshot.0.skippedJobCount
        self.roots = snapshot.1
        self.failedOrSkippedJobs = snapshot.2
        self.files = snapshot.3
        self.recentSessions = snapshot.4

        if !searchQueryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await runSearch()
        }
    }
}
