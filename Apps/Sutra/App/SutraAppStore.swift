import AppKit
import Foundation
import Observation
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
    var isScanning: Bool = false
    var isSearching: Bool = false
    var errorMessage: String?

    let storagePaths: SutraStoragePaths
    private var database: SutraDatabase?
    private let logger = SutraLogger(category: .app)

    init(storagePaths: SutraStoragePaths = .standard()) {
        self.storagePaths = storagePaths
    }

    func bootstrap() async {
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
            errorMessage = error.userMessage
            logger.error(error)
        } catch {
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
            let roots = try ScanRootRepository.listAll(on: conn)
            let activeCount = try IndexedFileRepository.count(status: .active, on: conn)
            let extractedCount = try FileContentRepository.count(on: conn)
            let queued = try ProcessingJobRepository.count(status: .queued, on: conn)
            let completed = try ProcessingJobRepository.count(status: .completed, on: conn)
            let failed = try ProcessingJobRepository.count(status: .failed, on: conn)
            let skipped = try ProcessingJobRepository.count(status: .skipped, on: conn)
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
            return (
                roots,
                activeCount,
                extractedCount,
                queued,
                completed,
                failed,
                skipped,
                issues,
                files,
                sessions
            )
        }

        self.roots = snapshot.0
        self.activeFileCount = snapshot.1
        self.extractedContentCount = snapshot.2
        self.queuedJobCount = snapshot.3
        self.completedJobCount = snapshot.4
        self.failedJobCount = snapshot.5
        self.skippedJobCount = snapshot.6
        self.failedOrSkippedJobs = snapshot.7
        self.files = snapshot.8
        self.recentSessions = snapshot.9

        if !searchQueryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await runSearch()
        }
    }
}
