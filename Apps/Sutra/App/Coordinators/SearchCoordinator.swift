import Foundation
import Observation
import SutraConfiguration
import SutraCore
import SutraIPC
import SutraIntelligence
import SutraPersistence
import SutraSearch

/// Coordinates search queries, sorting, tags, Smart Collections, metadata browsing, and detailed inspection.
@MainActor
@Observable
final class SearchCoordinator {
    var files: [IndexedFileSummary] = []
    var selectedInspection: FileInspectionDetail?
    var requestedMatchedPageNumber: Int?
    var selectedRootFilterID: UUID?
    var selectedStatusFilter: FileStatus?
    var hasMoreFiles: Bool = false
    var isLoadingMoreFiles: Bool = false
    var searchQueryText: String = ""
    var selectedSearchScope: SearchSourceScope = .all
    var selectedSortOrder: SearchSortOrder = .relevance
    var searchResponse: SearchResponse?
    var requestedSearchSelectionID: UUID?
    var isSearching: Bool = false

    var smartCollections: [SmartCollection] = []
    var activeSmartCollectionID: UUID?
    var topTags: [TagCountSummary] = []
    var topExtensions: [String] = []
    var interpretedQuery: InterpretedSearchQuery?
    var isInterpretingQuery: Bool = false
    var searchFocusTrigger: Int = 0

    private let workspaceActions: any WorkspaceFileActionServicing
    let helperController: any BackgroundHelperControlling
    weak var host: (any AppCoordinatorHost)?

    init(
        workspaceActions: any WorkspaceFileActionServicing,
        helperController: any BackgroundHelperControlling
    ) {
        self.workspaceActions = workspaceActions
        self.helperController = helperController
    }

    func attach(host: any AppCoordinatorHost) {
        self.host = host
    }

    func reloadFiles(pageSize: Int = 500) async {
        do {
            guard let page = try await fetchFileSummariesPage(limit: pageSize + 1, offset: 0) else {
                files = []
                hasMoreFiles = false
                return
            }
            hasMoreFiles = page.count > pageSize
            files = Array(page.prefix(pageSize))
        } catch {
            host?.recordError(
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
            guard
                let page = try await fetchFileSummariesPage(
                    limit: pageSize + 1, offset: files.count)
            else {
                hasMoreFiles = false
                return
            }
            hasMoreFiles = page.count > pageSize
            let nextPage = Array(page.prefix(pageSize))
            let existingIDs = Set(files.map(\.id))
            files.append(contentsOf: nextPage.filter { !existingIDs.contains($0.id) })
        } catch {
            host?.recordError(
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
            interpretedQuery = nil
            activeSmartCollectionID = nil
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
                    query: try SearchQueryParser.parse(trimmed, sortOrder: selectedSortOrder),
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
            searchResponse = try await SearchService().search(
                rawQuery: trimmed,
                folderOverride: selectedRootPath,
                scopeOverride: selectedSearchScope == .all ? nil : selectedSearchScope,
                sortOrder: selectedSortOrder,
                limit: 100,
                in: db
            )
            host.errorMessage = nil
        } catch {
            searchResponse = nil
            host.recordError(
                error, fallbackCode: .databaseFailure, fallbackMessage: "Search failed.")
        }
    }

    func openSmartCollection(_ collection: SmartCollection, roots: [ScanRoot]) async {
        activeSmartCollectionID = collection.id
        selectedRootFilterID = collection.rootID
        selectedSearchScope = .all
        interpretedQuery = nil
        searchQueryText = collection.rawQuery
        await runSearch(roots: roots)
    }

    func interpretNaturalLanguageQuery(
        roots: [ScanRoot],
        preferences: SutraPreferences
    ) async {
        guard let host else { return }
        let trimmed = searchQueryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isInterpretingQuery = true
        defer { isInterpretingQuery = false }

        do {
            let interpreted = try await SearchQueryInterpreter().interpret(
                trimmed,
                preferences: preferences,
                knownRoots: roots.map(\.displayName)
            )
            interpretedQuery = interpreted
            if !interpreted.translatedQueryString.isEmpty {
                searchQueryText = interpreted.translatedQueryString
                await runSearch(roots: roots)
            }
        } catch {
            host.recordError(
                error,
                fallbackCode: .invalidInput,
                fallbackMessage: "Could not interpret natural-language query."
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

    func matchedPageForFile(id: UUID?) -> Int? {
        guard let id else { return nil }
        if let hit = searchResponse?.results.first(where: { $0.file.id == id }),
            let pageNumber = hit.matchedPageNumber
        {
            return pageNumber
        }
        return requestedMatchedPageNumber
    }

    func loadInspection(for fileID: UUID?) async {
        guard let host, let summary = summaryForFile(id: fileID) else {
            selectedInspection = nil
            return
        }
        requestedMatchedPageNumber =
            searchResponse?.results.first(where: { $0.file.id == fileID })?
            .matchedPageNumber
        do {
            guard
                let db = try AppDatabaseSupport.openReadOnlyIfPresent(
                    storagePaths: host.storagePaths)
            else {
                selectedInspection = nil
                return
            }
            selectedInspection = try await db.read { conn -> FileInspectionDetail in
                let content = try FileContentRepository.find(fileID: summary.id, on: conn)
                let pages = try FileContentRepository.listPages(fileID: summary.id, on: conn)
                let tags = try SearchIndexRepository.listTagRecords(fileID: summary.id, on: conn)
                let insight = try FileInsightRepository.find(
                    fileID: summary.id,
                    matchingRevision: summary.file.identity.revisionToken,
                    on: conn
                )
                return FileInspectionDetail(
                    summary: summary,
                    content: content,
                    pages: pages,
                    tags: tags,
                    insight: insight
                )
            }
        } catch {
            host.recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Failed to load extracted content."
            )
        }
    }

    // MARK: - Workspace File Actions

    @discardableResult
    func revealInFinder(path: String) -> SutraError? {
        switch existingFileURL(for: path) {
        case .success(let url):
            workspaceActions.revealInFinder(urls: [url])
            return nil
        case .failure(let error):
            return error
        }
    }

    @discardableResult
    func openFile(path: String) -> SutraError? {
        let url: URL
        switch existingFileURL(for: path) {
        case .success(let resolved):
            url = resolved
        case .failure(let error):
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

    func applyAuxiliaryMetadata(
        collections: [SmartCollection],
        tags: [TagCountSummary],
        extensions: [String]
    ) {
        self.smartCollections = collections
        self.topTags = tags
        self.topExtensions = extensions
    }

    func clearForDatabaseEmpty() {
        files = []
        hasMoreFiles = false
        topTags = []
        topExtensions = []
    }

    func resetFiltersAndSearch() {
        selectedRootFilterID = nil
        selectedStatusFilter = nil
        selectedSortOrder = .relevance
        selectedInspection = nil
        requestedMatchedPageNumber = nil
        activeSmartCollectionID = nil
        interpretedQuery = nil
        searchResponse = nil
        files = []
        hasMoreFiles = false
        smartCollections = []
        topTags = []
        topExtensions = []
    }

    // MARK: - Private Helpers

    private func fetchFileSummariesPage(
        limit: Int, offset: Int
    ) async throws -> [IndexedFileSummary]? {
        guard let host,
            let db = try AppDatabaseSupport.openReadOnlyIfPresent(storagePaths: host.storagePaths)
        else {
            return nil
        }
        let rootFilter = selectedRootFilterID
        let statusFilter = selectedStatusFilter
        return try await db.read { conn in
            try IndexedFileRepository.listSummaries(
                rootID: rootFilter,
                status: statusFilter,
                limit: limit,
                offset: offset,
                on: conn
            )
        }
    }

    private func existingFileURL(for path: String) -> Result<URL, SutraError> {
        let url = URL(fileURLWithPath: path)
        guard workspaceActions.fileExists(atPath: url.path(percentEncoded: false)) else {
            let error = SutraError(
                code: .indexUnavailable,
                userMessage:
                    "'\(url.lastPathComponent)' is no longer at that location. Scan again to reconcile moved or deleted files."
            )
            host?.recordError(
                error,
                fallbackCode: .indexUnavailable,
                fallbackMessage: error.userMessage
            )
            return .failure(error)
        }
        return .success(url)
    }
}
