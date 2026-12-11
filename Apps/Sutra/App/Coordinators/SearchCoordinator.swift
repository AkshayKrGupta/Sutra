import Foundation
import Observation
import SutraCore
import SutraPersistence
import SutraSearch

/// Coordinates search queries, paginated file metadata browsing, detailed inspection, and desktop file actions.
@MainActor
@Observable
final class SearchCoordinator {
    var files: [IndexedFileSummary] = []
    var selectedInspection: FileInspectionDetail?
    var selectedRootFilterID: UUID?
    var selectedStatusFilter: FileStatus?
    var hasMoreFiles: Bool = false
    var isLoadingMoreFiles: Bool = false
    var searchQueryText: String = ""
    var selectedSearchScope: SearchSourceScope = .all
    var searchResponse: SearchResponse?
    var requestedSearchSelectionID: UUID?
    var isSearching: Bool = false

    private let workspaceActions: any WorkspaceFileActionServicing
    private weak var host: (any AppCoordinatorHost)?

    init(workspaceActions: any WorkspaceFileActionServicing) {
        self.workspaceActions = workspaceActions
    }

    func attach(host: any AppCoordinatorHost) {
        self.host = host
    }

    func reloadFiles(pageSize: Int = 500) async {
        guard let host else { return }
        do {
            guard
                let db = try AppDatabaseSupport.openReadOnlyIfPresent(
                    storagePaths: host.storagePaths)
            else {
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
            host.recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Failed to load stored file metadata."
            )
        }
    }

    func loadMoreFiles(pageSize: Int = 500) async {
        guard let host, !isLoadingMoreFiles, hasMoreFiles else { return }
        isLoadingMoreFiles = true
        defer { isLoadingMoreFiles = false }

        do {
            guard
                let db = try AppDatabaseSupport.openReadOnlyIfPresent(
                    storagePaths: host.storagePaths)
            else {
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
            host.recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Failed to load additional stored files."
            )
        }
    }

    func runSearch(roots: [ScanRoot]) async {
        guard let host else { return }
        let trimmed = searchQueryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResponse = nil
            host.errorMessage = nil
            return
        }

        isSearching = true
        defer { isSearching = false }

        do {
            guard
                let db = try AppDatabaseSupport.openReadOnlyIfPresent(
                    storagePaths: host.storagePaths)
            else {
                searchResponse = SearchResponse(
                    query: try SearchQueryParser.parse(trimmed),
                    results: [],
                    totalMatchedCount: 0,
                    durationMilliseconds: 0
                )
                host.errorMessage = nil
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
            host.errorMessage = nil
        } catch {
            searchResponse = nil
            host.recordError(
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
        guard let host, let summary = summaryForFile(id: fileID) else {
            selectedInspection = nil
            return
        }
        do {
            guard
                let db = try AppDatabaseSupport.openReadOnlyIfPresent(
                    storagePaths: host.storagePaths)
            else {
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
            host.recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Failed to load extracted content."
            )
        }
    }

    @discardableResult
    func revealInFinder(path: String) -> SutraError? {
        let url = URL(fileURLWithPath: path)
        guard workspaceActions.fileExists(atPath: url.path(percentEncoded: false)) else {
            let error = missingFileError(for: url)
            host?.recordError(
                error,
                fallbackCode: .indexUnavailable,
                fallbackMessage: error.userMessage
            )
            return error
        }
        workspaceActions.revealInFinder(urls: [url])
        return nil
    }

    @discardableResult
    func openFile(path: String) -> SutraError? {
        let url = URL(fileURLWithPath: path)
        guard workspaceActions.fileExists(atPath: url.path(percentEncoded: false)) else {
            let error = missingFileError(for: url)
            host?.recordError(
                error,
                fallbackCode: .indexUnavailable,
                fallbackMessage: error.userMessage
            )
            return error
        }
        guard workspaceActions.openFile(at: url) else {
            let error = SutraError(
                code: .unsupportedOperation,
                userMessage:
                    "macOS could not open '\(url.lastPathComponent)'. Verify that a default application is configured for this file type."
            )
            host?.recordError(
                error,
                fallbackCode: .unsupportedOperation,
                fallbackMessage: error.userMessage
            )
            return error
        }
        return nil
    }

    func copyPathToClipboard(_ path: String) {
        workspaceActions.copyToClipboard(path)
        host?.statusMessage = "Copied path to clipboard."
    }

    func applyLoadedFiles(_ loaded: [IndexedFileSummary], pageSize: Int = 500) {
        hasMoreFiles = loaded.count > pageSize
        files = Array(loaded.prefix(pageSize))
    }

    func clearForDatabaseEmpty() {
        files = []
        hasMoreFiles = false
    }

    func resetFiltersAndSearch() {
        selectedRootFilterID = nil
        selectedStatusFilter = nil
        selectedInspection = nil
        searchResponse = nil
        files = []
        hasMoreFiles = false
    }

    private func missingFileError(for url: URL) -> SutraError {
        SutraError(
            code: .indexUnavailable,
            userMessage:
                "'\(url.lastPathComponent)' is no longer at that location. Scan again to reconcile moved or deleted files."
        )
    }
}
