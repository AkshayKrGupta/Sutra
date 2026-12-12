import Foundation
import SutraCore
import SutraPersistence

extension SutraAppStore: AppCoordinatorHost {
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
