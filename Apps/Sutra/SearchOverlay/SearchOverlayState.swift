import Foundation
import Observation
import SutraConfiguration
import SutraCore
import SutraIntelligence
import SutraPersistence
import SutraSearch

/// Observable state machine driving the floating overlay (`ADR-009`, `ADR-010`).
@MainActor
@Observable
final class SearchOverlayState {
    var queryText: String = ""
    var results: [SearchResult] = []
    var totalMatchedCount: Int = 0
    var durationMilliseconds: Double = 0
    var selectedResultIndex: Int = 0
    var selectedCommandIndex: Int = 0
    var selectedActionIndex: Int = 0
    var isActionPalettePresented: Bool = false
    var isInspectorPresented: Bool = false
    var selectedInspection: FileInspectionDetail?
    var operatorChips: [OperatorChipItem] = OperatorChipItem.buildChips(includeCommandChip: true)
    var availableCommands: [OverlayCommandItem] = OverlayCommandItem.allCommands
    var isSearching: Bool = false
    var askResponse: AskAnswerResponse?
    var isAsking: Bool = false
    var errorMessage: String?
    var hasInitializedIndex: Bool = true
    var statusNotice: String?

    var mode: OverlaySearchMode {
        let trimmed = queryText.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix(">") { return .commandMode }
        if trimmed.hasPrefix("?") { return .askMode }
        return .fileSearch
    }

    var askQuestionText: String {
        guard mode == .askMode else { return "" }
        return String(trimmedQuery.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedQuery: String {
        queryText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var filteredCommands: [OverlayCommandItem] {
        guard mode == .commandMode else { return [] }
        let needle = String(trimmedQuery.dropFirst()).trimmingCharacters(in: .whitespaces)
            .lowercased()
        guard !needle.isEmpty else { return availableCommands }
        return availableCommands.filter { command in
            command.title.lowercased().contains(needle)
                || command.subtitle.lowercased().contains(needle)
                || command.keywords.contains(where: { $0.contains(needle) })
        }
    }

    var selectedResult: SearchResult? {
        guard mode == .fileSearch, results.indices.contains(selectedResultIndex) else { return nil }
        return results[selectedResultIndex]
    }

    var selectedCommand: OverlayCommandItem? {
        let commands = filteredCommands
        guard mode == .commandMode, commands.indices.contains(selectedCommandIndex) else {
            return nil
        }
        return commands[selectedCommandIndex]
    }

    func moveSelectionUp() {
        if isActionPalettePresented {
            selectedActionIndex = max(0, selectedActionIndex - 1)
            return
        }
        switch mode {
        case .fileSearch: selectedResultIndex = max(0, selectedResultIndex - 1)
        case .commandMode: selectedCommandIndex = max(0, selectedCommandIndex - 1)
        case .askMode: break
        }
    }

    func moveSelectionDown() {
        if isActionPalettePresented {
            selectedActionIndex = min(OverlayFileAction.allCases.count - 1, selectedActionIndex + 1)
            return
        }
        switch mode {
        case .fileSearch:
            guard !results.isEmpty else { return }
            selectedResultIndex = min(results.count - 1, selectedResultIndex + 1)
        case .commandMode:
            let commands = filteredCommands
            guard !commands.isEmpty else { return }
            selectedCommandIndex = min(commands.count - 1, selectedCommandIndex + 1)
        case .askMode: break
        }
    }

    func resetTransientUI() {
        isActionPalettePresented = false
        isInspectorPresented = false
        selectedInspection = nil
        askResponse = nil
        isAsking = false
        selectedActionIndex = 0
        statusNotice = nil
    }

    func refreshDynamicMetadata(
        storagePaths: SutraStoragePaths,
        isIndexingPaused: Bool,
        isAppLockEnabled: Bool
    ) {
        var baseCommands = OverlayCommandItem.allCommands.filter { command in
            switch command.kind {
            case .pauseIndexing: !isIndexingPaused
            case .resumeIndexing: isIndexingPaused
            case .lockApp: isAppLockEnabled
            default: true
            }
        }

        guard AppDatabaseSupport.databaseExists(at: storagePaths) else {
            availableCommands = baseCommands
            operatorChips = OperatorChipItem.buildChips(includeCommandChip: true)
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            if let meta = try? await AppDatabaseSupport.readOnly(
                storagePaths: storagePaths,
                { conn in
                    (
                        try ScanRootRepository.listAll(on: conn),
                        try SearchIndexRepository.listAllTagsWithCounts(limit: 12, on: conn),
                        try SearchIndexRepository.topFileExtensions(limit: 6, on: conn)
                    )
                })
            {
                self.operatorChips = OperatorChipItem.buildChips(
                    roots: meta.0,
                    tags: meta.1,
                    extensions: meta.2,
                    includeCommandChip: true
                )
                let rootScanCommands = meta.0.map { root in
                    OverlayCommandItem(
                        kind: .scanRoot(root.id),
                        title: "Scan \(root.displayName)",
                        subtitle: root.path,
                        symbolName: "folder.badge.questionmark",
                        keywords: ["scan", root.displayName.lowercased()]
                    )
                }
                baseCommands.insert(contentsOf: rootScanCommands, at: min(2, baseCommands.count))
                self.availableCommands = baseCommands
            }
        }
    }

    func loadSelectedInspection(storagePaths: SutraStoragePaths) async {
        guard isInspectorPresented, let hit = selectedResult else {
            selectedInspection = nil
            return
        }
        selectedInspection = try? await AppDatabaseSupport.readOnly(storagePaths: storagePaths) {
            conn in
            let content = try FileContentRepository.find(fileID: hit.file.id, on: conn)
            let pages = try FileContentRepository.listPages(fileID: hit.file.id, on: conn)
            let tags = try SearchIndexRepository.listTagRecords(fileID: hit.file.id, on: conn)
            let insight = try FileInsightRepository.find(
                fileID: hit.file.id,
                matchingRevision: hit.file.identity.revisionToken,
                on: conn
            )
            return FileInspectionDetail(
                summary: IndexedFileSummary(file: hit.file, metadata: hit.metadata),
                content: content,
                pages: pages,
                tags: tags,
                insight: insight
            )
        }
    }

    func performSearch(storagePaths: SutraStoragePaths) async {
        statusNotice = nil
        guard mode == .fileSearch else {
            results = []
            totalMatchedCount = 0
            selectedInspection = nil
            errorMessage = nil
            selectedCommandIndex = 0
            if mode != .askMode {
                askResponse = nil
            }
            return
        }
        askResponse = nil

        let trimmed = trimmedQuery
        guard !trimmed.isEmpty else {
            results = []
            totalMatchedCount = 0
            durationMilliseconds = 0
            selectedInspection = nil
            errorMessage = nil
            selectedResultIndex = 0
            return
        }

        guard AppDatabaseSupport.databaseExists(at: storagePaths) else {
            hasInitializedIndex = false
            results = []
            totalMatchedCount = 0
            selectedInspection = nil
            errorMessage = nil
            return
        }

        hasInitializedIndex = true
        isSearching = true
        defer { isSearching = false }

        do {
            guard
                let response = try await AppDatabaseSupport.withReadOnlyDatabase(
                    storagePaths: storagePaths,
                    { db in
                        try await SearchService().search(rawQuery: trimmed, limit: 20, in: db)
                    })
            else {
                hasInitializedIndex = false
                results = []
                totalMatchedCount = 0
                selectedInspection = nil
                errorMessage = nil
                return
            }
            results = response.results
            totalMatchedCount = response.totalMatchedCount
            durationMilliseconds = response.durationMilliseconds
            errorMessage = nil
            selectedResultIndex = results.isEmpty ? 0 : min(selectedResultIndex, results.count - 1)
            if isInspectorPresented {
                await loadSelectedInspection(storagePaths: storagePaths)
            }
        } catch let error as SutraError {
            results = []
            totalMatchedCount = 0
            selectedInspection = nil
            errorMessage = error.userMessage
        } catch {
            results = []
            totalMatchedCount = 0
            selectedInspection = nil
            errorMessage = "Unable to search local index."
        }
    }

    func performAsk(
        storagePaths: SutraStoragePaths,
        isOnDeviceAIEnabled: Bool
    ) async {
        statusNotice = nil
        guard mode == .askMode else { return }
        let question = askQuestionText
        guard !question.isEmpty else {
            askResponse = nil
            errorMessage = nil
            return
        }

        guard AppDatabaseSupport.databaseExists(at: storagePaths) else {
            hasInitializedIndex = false
            askResponse = nil
            errorMessage = nil
            return
        }

        hasInitializedIndex = true
        isAsking = true
        defer { isAsking = false }

        do {
            askResponse = try await AppDatabaseSupport.withReadOnlyDatabase(
                storagePaths: storagePaths
            ) { db in
                try await AskMyFilesService().ask(
                    question: question,
                    preferences: SutraPreferences(isOnDeviceAIEnabled: isOnDeviceAIEnabled),
                    topK: 6,
                    in: db
                )
            }
            errorMessage = nil
        } catch let error as SutraError {
            askResponse = nil
            errorMessage = error.userMessage
        } catch {
            askResponse = nil
            errorMessage = "Unable to retrieve grounded passages."
        }
    }
}
