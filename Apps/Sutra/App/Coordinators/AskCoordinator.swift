import Foundation
import Observation
import SutraConfiguration
import SutraCore
import SutraIntelligence
import SutraPersistence
import SutraSearch

/// Coordinates Ask My Files grounded Q&A turns, scope filters, and cited-page inspection (`M12`).
@MainActor
@Observable
final class AskCoordinator {
    var questionText: String = ""
    var selectedRootID: UUID?
    var selectedCollectionID: UUID?
    var typeFilterText: String = ""
    var turns: [AskConversationTurn] = []
    var isAsking: Bool = false
    var selectedCitation: GroundedCitation?
    var selectedCitedInspection: FileInspectionDetail?

    private weak var host: (any AppCoordinatorHost)?

    func attach(host: any AppCoordinatorHost) {
        self.host = host
    }

    func submitQuestion(
        preferences: SutraPreferences,
        smartCollections: [SmartCollection]
    ) async {
        guard let host else { return }
        let trimmed = questionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard
            let db = try? AppDatabaseSupport.openReadOnlyIfPresent(storagePaths: host.storagePaths)
        else {
            host.errorMessage = "Add and scan a folder in Locations before asking questions."
            return
        }

        isAsking = true
        host.errorMessage = nil
        defer { isAsking = false }

        var folderFilter: String?
        var tagFilter: String?
        var resolvedTypeFilter = typeFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedRootID = selectedRootID

        if let selectedCollectionID,
            let collection = smartCollections.first(where: { $0.id == selectedCollectionID }),
            let parsed = try? SearchQueryParser.parse(collection.rawQuery)
        {
            if let rootID = collection.rootID {
                resolvedRootID = resolvedRootID ?? rootID
            }
            if folderFilter == nil { folderFilter = parsed.folderFilter }
            if tagFilter == nil { tagFilter = parsed.tagFilter }
            if resolvedTypeFilter.isEmpty, let type = parsed.typeFilter {
                resolvedTypeFilter = type
            }
        }

        do {
            let response = try await AskMyFilesService().ask(
                question: trimmed,
                preferences: preferences,
                rootID: resolvedRootID,
                folderFilter: folderFilter,
                typeFilter: resolvedTypeFilter.isEmpty ? nil : resolvedTypeFilter,
                tagFilter: tagFilter,
                topK: 8,
                in: db
            )
            turns.append(AskConversationTurn(question: trimmed, response: response))
            questionText = ""
            if let firstCitation = response.citations.first {
                await inspectCitation(firstCitation)
            } else {
                selectedCitation = nil
                selectedCitedInspection = nil
            }
        } catch {
            host.recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Ask My Files failed to retrieve grounded passages."
            )
        }
    }

    func inspectCitation(_ citation: GroundedCitation) async {
        selectedCitation = citation
        guard let host,
            let db = try? AppDatabaseSupport.openReadOnlyIfPresent(storagePaths: host.storagePaths)
        else {
            selectedCitedInspection = nil
            return
        }

        let fileID = citation.fileID
        selectedCitedInspection = try? await db.read { conn in
            guard let summary = try IndexedFileRepository.findSummary(byID: fileID, on: conn) else {
                return nil
            }
            let content = try FileContentRepository.find(fileID: fileID, on: conn)
            let pages = try FileContentRepository.listPages(fileID: fileID, on: conn)
            let tags = try SearchIndexRepository.listTagRecords(fileID: fileID, on: conn)
            let insight = try FileInsightRepository.find(
                fileID: fileID,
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
    }

    func handoffFromOverlay(
        question: String,
        response: AskAnswerResponse?,
        preferences: SutraPreferences,
        smartCollections: [SmartCollection]
    ) async {
        let cleaned = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        if let response {
            turns.append(AskConversationTurn(question: cleaned, response: response))
            questionText = ""
            if let firstCitation = response.citations.first {
                await inspectCitation(firstCitation)
            }
        } else {
            questionText = cleaned
            await submitQuestion(preferences: preferences, smartCollections: smartCollections)
        }
    }

    func clearHistory() {
        turns.removeAll()
        selectedCitation = nil
        selectedCitedInspection = nil
    }
}
