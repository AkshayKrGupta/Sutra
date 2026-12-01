import AppKit
import Foundation
import Observation
import SutraCore
import SutraFileSystem
import SutraPersistence

/// Main-actor application state coordinating M1 folder selection, scanning, and metadata inspection.
@MainActor
@Observable
final class SutraAppStore {
    var roots: [ScanRoot] = []
    var files: [IndexedFileSummary] = []
    var recentSessions: [ScanSession] = []
    var activeFileCount: Int = 0
    var selectedRootFilterID: UUID?
    var selectedStatusFilter: FileStatus?
    var isScanning: Bool = false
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
        errorMessage = nil
        isScanning = true
        defer { isScanning = false }

        do {
            let db = try ensureDatabase()
            let service = FolderScanService(database: db, storagePaths: storagePaths)
            let bookmark = ScanRootValidator.createBookmarkData(for: url)
            let root = try await service.addRoot(at: url, bookmarkData: bookmark)
            _ = try await service.scanRoot(id: root.id, triggerKind: .manual)
            try await refresh(using: db)
        } catch let error as SutraError {
            errorMessage = error.userMessage
            logger.error(error)
        } catch {
            errorMessage = "Failed to add or scan the selected folder."
        }
    }

    func scanRoot(id: UUID) async {
        errorMessage = nil
        isScanning = true
        defer { isScanning = false }

        do {
            let db = try ensureDatabase()
            let service = FolderScanService(database: db, storagePaths: storagePaths)
            _ = try await service.scanRoot(id: id, triggerKind: .manual)
            try await refresh(using: db)
        } catch let error as SutraError {
            errorMessage = error.userMessage
            logger.error(error)
        } catch {
            errorMessage = "Folder scan failed."
        }
    }

    func scanAllRoots() async {
        errorMessage = nil
        isScanning = true
        defer { isScanning = false }

        do {
            let db = try ensureDatabase()
            let service = FolderScanService(database: db, storagePaths: storagePaths)
            _ = try await service.scanAllActiveRoots(triggerKind: .manual)
            try await refresh(using: db)
        } catch let error as SutraError {
            errorMessage = error.userMessage
            logger.error(error)
        } catch {
            errorMessage = "Scan failed."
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

    func revealInFinder(path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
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
            let files = try IndexedFileRepository.listSummaries(
                rootID: rootFilter,
                status: statusFilter,
                limit: 500,
                on: conn
            )
            let sessions = try ScanSessionRepository.listRecent(limit: 25, on: conn)
            return (roots, activeCount, files, sessions)
        }

        self.roots = snapshot.0
        self.activeFileCount = snapshot.1
        self.files = snapshot.2
        self.recentSessions = snapshot.3
    }
}
