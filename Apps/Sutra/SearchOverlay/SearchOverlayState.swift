import Foundation
import Observation
import SutraConfiguration
import SutraCore
import SutraIntelligence
import SutraPersistence
import SutraSearch

/// Search modes defined in `ADR-010`.
enum OverlaySearchMode: Equatable, Sendable {
    case fileSearch
    case commandMode
    case askMode
}

/// Built-in and dynamic commands surfaced when typing `>` in the floating overlay.
struct OverlayCommandItem: Identifiable, Equatable, Sendable {
    enum Kind: Hashable, Sendable {
        case openMainWindow
        case openFullSearch
        case openAskMyFiles
        case openLocations
        case openDuplicates
        case openOrganizer
        case openActivity
        case openSettings
        case toggleAppearance
        case scanAllLocations
        case scanRoot(UUID)
        case retryFailedJobs
        case pauseIndexing
        case resumeIndexing
        case lockApp
        case copyDatabasePath
    }

    let kind: Kind
    let title: String
    let subtitle: String
    let symbolName: String
    let keywords: [String]

    var id: String {
        switch kind {
        case .scanRoot(let id): "scanRoot-\(id.uuidString)"
        default: "\(kind)"
        }
    }

    static let allCommands: [OverlayCommandItem] = [
        OverlayCommandItem(
            kind: .openFullSearch,
            title: "Open in Full Search",
            subtitle: "Expand results in the main window Search view",
            symbolName: "arrow.up.left.and.arrow.down.right",
            keywords: ["search", "expand", "window", "results"]
        ),
        OverlayCommandItem(
            kind: .openAskMyFiles,
            title: "Open Ask My Files",
            subtitle: "Ask grounded questions with page citations across indexed files",
            symbolName: "bubble.left.and.text.bubble.right",
            keywords: ["ask", "qa", "question", "citations", "ai"]
        ),
        OverlayCommandItem(
            kind: .scanAllLocations,
            title: "Scan All Locations",
            subtitle: "Discover changed files and run pending extraction",
            symbolName: "arrow.clockwise",
            keywords: ["scan", "refresh", "index", "folders"]
        ),
        OverlayCommandItem(
            kind: .pauseIndexing,
            title: "Pause Indexing",
            subtitle: "Pause background extraction and scheduled scans",
            symbolName: "pause.circle",
            keywords: ["pause", "indexing", "battery", "quiet"]
        ),
        OverlayCommandItem(
            kind: .resumeIndexing,
            title: "Resume Indexing",
            subtitle: "Resume background extraction and scheduled scans",
            symbolName: "play.circle",
            keywords: ["resume", "indexing", "start"]
        ),
        OverlayCommandItem(
            kind: .lockApp,
            title: "Lock Sutra",
            subtitle: "Lock Sutra behind Touch ID / macOS authentication",
            symbolName: "lock",
            keywords: ["lock", "security", "privacy", "touchid"]
        ),
        OverlayCommandItem(
            kind: .openLocations,
            title: "Manage Locations",
            subtitle: "Add or remove folders Sutra is allowed to read",
            symbolName: "externaldrive",
            keywords: ["folders", "locations", "roots"]
        ),
        OverlayCommandItem(
            kind: .openDuplicates,
            title: "Open Duplicate Finder",
            subtitle: "Review exact duplicates, similar images, and Trash recovery",
            symbolName: "square.on.square",
            keywords: ["duplicates", "similar", "images", "trash", "cleanup"]
        ),
        OverlayCommandItem(
            kind: .openOrganizer,
            title: "Open Folder Organizer",
            subtitle: "Analyze folder structure, large files, and category proposals",
            symbolName: "folder.badge.gearshape",
            keywords: ["organize", "organizer", "analyse", "categories", "cleanup"]
        ),
        OverlayCommandItem(
            kind: .openActivity,
            title: "Open Activity",
            subtitle: "Review recent scans and extraction issues",
            symbolName: "clock.arrow.circlepath",
            keywords: ["activity", "jobs", "queue", "failed"]
        ),
        OverlayCommandItem(
            kind: .retryFailedJobs,
            title: "Retry Failed Extraction Jobs",
            subtitle: "Re-run any failed document or OCR jobs",
            symbolName: "arrow.triangle.2.circlepath",
            keywords: ["retry", "ocr", "failed", "jobs"]
        ),
        OverlayCommandItem(
            kind: .openSettings,
            title: "Open Settings",
            subtitle: "Configure global search shortcut and local preferences",
            symbolName: "gearshape",
            keywords: ["settings", "shortcut", "hotkey", "preferences"]
        ),
        OverlayCommandItem(
            kind: .toggleAppearance,
            title: "Switch Light / Dark Appearance",
            subtitle: "Cycle between System, Light, and Dark modes",
            symbolName: "circle.lefthalf.filled",
            keywords: ["appearance", "theme", "light", "dark", "mode"]
        ),
        OverlayCommandItem(
            kind: .copyDatabasePath,
            title: "Copy Database Path",
            subtitle: "Copy Sutra's local SQLite index file path to the clipboard",
            symbolName: "doc.on.clipboard",
            keywords: ["database", "sqlite", "path", "copy", "debug"]
        ),
        OverlayCommandItem(
            kind: .openMainWindow,
            title: "Open Sutra Window",
            subtitle: "Bring the management window to the front",
            symbolName: "macwindow",
            keywords: ["window", "overview", "home"]
        ),
    ]
}

/// Actions exposed in the `⌘K` overlay action palette for the currently selected search result.
enum OverlayFileAction: String, CaseIterable, Identifiable, Sendable {
    case open
    case quickLook
    case revealInFinder
    case copyPath
    case openInFullSearch

    var id: String { rawValue }

    var title: String {
        switch self {
        case .open: "Open File"
        case .quickLook: "Quick Look"
        case .revealInFinder: "Reveal in Finder"
        case .copyPath: "Copy Path"
        case .openInFullSearch: "Open in Full Search"
        }
    }

    var shortcutHint: String {
        switch self {
        case .open: "↩"
        case .quickLook: "⌘Y"
        case .revealInFinder: "⌘↩"
        case .copyPath: "⌘C"
        case .openInFullSearch: "⇧⌘↩"
        }
    }

    var symbolName: String {
        switch self {
        case .open: "arrow.up.forward.app"
        case .quickLook: "eye"
        case .revealInFinder: "finder"
        case .copyPath: "doc.on.doc"
        case .openInFullSearch: "magnifyingglass"
        }
    }
}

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

        let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: dbPath),
            let db = try? SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
        else {
            availableCommands = baseCommands
            operatorChips = OperatorChipItem.buildChips(includeCommandChip: true)
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            if let meta = try? await db.read({ conn in
                (
                    try ScanRootRepository.listAll(on: conn),
                    try SearchIndexRepository.listAllTagsWithCounts(limit: 12, on: conn),
                    try SearchIndexRepository.topFileExtensions(limit: 6, on: conn)
                )
            }) {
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
        let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: dbPath),
            let db = try? SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
        else {
            selectedInspection = nil
            return
        }
        selectedInspection = try? await db.read { conn in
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

        let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: dbPath) else {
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
            let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
            let response = try await SearchService().search(rawQuery: trimmed, limit: 20, in: db)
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

        let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: dbPath) else {
            hasInitializedIndex = false
            askResponse = nil
            errorMessage = nil
            return
        }

        hasInitializedIndex = true
        isAsking = true
        defer { isAsking = false }

        do {
            let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
            askResponse = try await AskMyFilesService().ask(
                question: question,
                preferences: SutraPreferences(isOnDeviceAIEnabled: isOnDeviceAIEnabled),
                topK: 6,
                in: db
            )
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
