import Foundation
import Observation
import SutraConfiguration
import SutraCore
import SutraFileOperations
import SutraIPC
import SutraIntelligence
import SutraSimilarity

/// Coordinates exact duplicate & image similarity analysis, safe Trash/Restore journal, and Folder Organizer proposals.
@MainActor
@Observable
final class DuplicatesOrganizerCoordinator {
    var duplicateReport: DuplicateAnalysisReport?
    var isAnalyzingDuplicates: Bool = false
    var duplicateKeepRule: DuplicateKeepRule = .oldest
    var selectedDuplicateFileIDs: Set<UUID> = []
    var lastTrashedBatchID: UUID?
    var lastTrashedCount: Int = 0
    var organizerProposal: FolderOrganizationProposal?
    var selectedOrganizerRootID: UUID?
    var selectedOrganizerMoveIDs: Set<UUID> = []
    var flattenAlreadyOrganized: Bool = false
    var customOrganizerCategoryNames: [String: String] = [:]
    var isAnalyzingOrganizer: Bool = false
    var operationJournal: [FileOperationJournalEntry] = []
    var isPerformingFileOperation: Bool = false
    var restoreConflictEntry: FileOperationJournalEntry?
    var lastAppliedMoveBatchID: UUID?
    var lastAppliedMoveCount: Int = 0

    private let helperController: any BackgroundHelperControlling
    private weak var host: (any AppCoordinatorHost)?

    init(helperController: any BackgroundHelperControlling) {
        self.helperController = helperController
    }

    func attach(host: any AppCoordinatorHost) {
        self.host = host
    }

    func analyzeDuplicates(rootID: UUID? = nil, forceRecompute: Bool = false) async {
        guard let host else { return }
        guard AppDatabaseSupport.databaseExists(at: host.storagePaths) else {
            duplicateReport = DuplicateAnalysisReport()
            return
        }
        isAnalyzingDuplicates = true
        host.errorMessage = nil
        defer { isAnalyzingDuplicates = false }

        do {
            let storagePaths = host.storagePaths
            let response = try await helperController.client.sendWithFallback(
                .analyzeDuplicates(rootID: rootID, forceRecompute: forceRecompute)
            ) { @Sendable in
                let computed = try await AppDatabaseSupport.withWriterDatabase(
                    storagePaths: storagePaths
                ) { db in
                    try await DuplicateDetectionService().analyze(
                        rootID: rootID,
                        forceRecompute: forceRecompute,
                        in: db
                    )
                }
                return .duplicateReport(computed)
            }
            guard case .duplicateReport(let report) = response else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response during duplicate analysis."
                )
            }
            duplicateReport = report
            selectedDuplicateFileIDs.removeAll()
        } catch {
            host.recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Duplicate analysis failed."
            )
        }
    }

    func toggleDuplicateSelection(fileID: UUID) {
        if selectedDuplicateFileIDs.contains(fileID) {
            selectedDuplicateFileIDs.remove(fileID)
        } else {
            selectedDuplicateFileIDs.insert(fileID)
        }
    }

    func recommendedKeepFileID(
        in group: DuplicateGroup,
        resolutionHints: [UUID: Int] = [:]
    ) -> UUID? {
        duplicateKeepRule.recommendedKeepFileID(in: group, resolutionHints: resolutionHints)
    }

    /// Selects non-keep items in confirmed `.exactDuplicate` or `.nearDuplicate` groups using `duplicateKeepRule`.
    /// Visually similar images are never auto-selected (`ADR-014`).
    func selectNonKeepDuplicates(
        for category: DuplicateMatchKind,
        resolutionHints: [UUID: Int] = [:]
    ) {
        guard category != .visuallySimilar, let report = duplicateReport else { return }
        let groups: [DuplicateGroup] =
            switch category {
            case .exactDuplicate: report.exactGroups
            case .nearDuplicate: report.nearDuplicateGroups
            case .visuallySimilar: []
            }
        var ids: Set<UUID> = []
        for group in groups {
            let keepID = duplicateKeepRule.recommendedKeepFileID(
                in: group,
                resolutionHints: resolutionHints
            )
            for item in group.items where item.file.id != keepID {
                ids.insert(item.file.id)
            }
        }
        selectedDuplicateFileIDs = ids
    }

    /// Selects only non-keep items in confirmed exact duplicate groups (`ADR-014`).
    /// Visually similar images are never preselected.
    func selectNonKeepExactDuplicates() {
        selectNonKeepDuplicates(for: .exactDuplicate)
    }

    func moveSelectedDuplicatesToTrash() async {
        guard let host else { return }
        let targetIDs = Array(selectedDuplicateFileIDs)
        guard !targetIDs.isEmpty else { return }

        isPerformingFileOperation = true
        host.errorMessage = nil
        defer { isPerformingFileOperation = false }

        let storagePaths = host.storagePaths
        do {
            let trashResponse = try await helperController.client.sendWithFallback(
                .moveToTrash(fileIDs: targetIDs)
            ) { @Sendable in
                let result = try await AppDatabaseSupport.withWriterDatabase(
                    storagePaths: storagePaths
                ) { db in
                    try await SafeFileOperationService().moveToTrash(
                        fileIDs: targetIDs,
                        in: db
                    )
                }
                return .fileOperations(result)
            }
            guard case .fileOperations(let entries) = trashResponse else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response while moving files to Trash."
                )
            }
            let completed = entries.filter { $0.status == .completed }
            selectedDuplicateFileIDs.removeAll()
            lastTrashedBatchID = completed.first?.batchID
            lastTrashedCount = completed.count
            host.statusMessage = "Moved \(completed.count) file(s) to macOS Trash."
            await host.refreshFromDatabase(
                fallbackMessage: "Failed to refresh index after Trash operation."
            )
            await analyzeDuplicates()
        } catch {
            host.recordError(
                error,
                fallbackCode: .operationConflict,
                fallbackMessage: "Failed to move selected files to Trash."
            )
            await host.refreshFromDatabase(
                fallbackMessage: "Failed to refresh operation journal."
            )
        }
    }

    func restoreJournalEntry(
        _ entry: FileOperationJournalEntry,
        allowCollisionRename: Bool = false
    ) async {
        guard let host else { return }
        isPerformingFileOperation = true
        host.errorMessage = nil
        restoreConflictEntry = nil
        defer { isPerformingFileOperation = false }

        let storagePaths = host.storagePaths
        let entryID = entry.id
        do {
            let response = try await helperController.client.sendWithFallback(
                .restoreOperation(operationID: entryID, allowCollisionRename: allowCollisionRename)
            ) { @Sendable in
                let restored = try await AppDatabaseSupport.withWriterDatabase(
                    storagePaths: storagePaths
                ) { db in
                    try await SafeFileOperationService().restore(
                        operationID: entryID,
                        allowCollisionRename: allowCollisionRename,
                        in: db
                    )
                }
                return .fileOperations([restored])
            }
            if case .fileOperations(let restored) = response, let restoredEntry = restored.first {
                host.statusMessage = "Restored '\(restoredEntry.filename)' from Trash."
            }
            await host.refreshFromDatabase(
                fallbackMessage: "Failed to refresh index after restoring file."
            )
            if duplicateReport != nil {
                await analyzeDuplicates()
            }
        } catch let error as SutraError
            where error.code == .operationConflict
            && !allowCollisionRename && error.userMessage.contains("already exists")
        {
            restoreConflictEntry = entry
        } catch {
            host.recordError(
                error,
                fallbackCode: .operationConflict,
                fallbackMessage: "Failed to restore '\(entry.filename)' from Trash."
            )
        }
    }

    func analyzeOrganizerFolder(rootID: UUID? = nil, preferences: SutraPreferences) async {
        guard let host else { return }
        guard AppDatabaseSupport.databaseExists(at: host.storagePaths) else {
            organizerProposal = nil
            return
        }
        isAnalyzingOrganizer = true
        host.errorMessage = nil
        defer { isAnalyzingOrganizer = false }

        let storagePaths = host.storagePaths
        let flatten = flattenAlreadyOrganized
        do {
            let proposal: FolderOrganizationProposal
            if flatten {
                proposal = try await AppDatabaseSupport.withWriterDatabase(
                    storagePaths: storagePaths
                ) { db in
                    try await FolderOrganizerService().analyzeFolder(
                        rootID: rootID,
                        preferences: preferences,
                        flattenAlreadyOrganized: true,
                        in: db
                    )
                }
            } else {
                let response = try await helperController.client.sendWithFallback(
                    .analyzeOrganizer(rootID: rootID)
                ) { @Sendable in
                    let computed = try await AppDatabaseSupport.withWriterDatabase(
                        storagePaths: storagePaths
                    ) { db in
                        try await FolderOrganizerService().analyzeFolder(
                            rootID: rootID,
                            preferences: preferences,
                            in: db
                        )
                    }
                    return .organizerProposal(computed)
                }
                guard case .organizerProposal(let unwrapped) = response else {
                    throw SutraError(
                        code: .internalFailure,
                        userMessage: "Unexpected helper response during Organizer analysis."
                    )
                }
                proposal = unwrapped
            }
            organizerProposal = proposal
            selectedOrganizerMoveIDs.removeAll()
        } catch {
            host.recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Folder organization analysis failed."
            )
        }
    }

    func toggleOrganizerMoveSelection(fileID: UUID) {
        if selectedOrganizerMoveIDs.contains(fileID) {
            selectedOrganizerMoveIDs.remove(fileID)
        } else {
            selectedOrganizerMoveIDs.insert(fileID)
        }
    }

    func setCategorySelection(_ category: String, selected: Bool) {
        guard let proposal = organizerProposal else { return }
        let ids = proposal.proposedMoves.filter { $0.proposedCategory == category }.map(\.fileID)
        if selected {
            selectedOrganizerMoveIDs.formUnion(ids)
        } else {
            selectedOrganizerMoveIDs.subtract(ids)
        }
    }

    func resolvedDestinationPath(for move: ProposedFileMove) -> String {
        guard let proposal = organizerProposal,
            let overrideRaw = customOrganizerCategoryNames[move.proposedCategory]
        else {
            return move.proposedDestinationPath
        }
        let sanitizedFolder = overrideRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "..", with: "")
        guard !sanitizedFolder.isEmpty, sanitizedFolder != move.proposedCategory,
            proposal.rootPath != "All Indexed Folders"
        else {
            return move.proposedDestinationPath
        }
        return URL(fileURLWithPath: proposal.rootPath, isDirectory: true)
            .appending(path: sanitizedFolder, directoryHint: .isDirectory)
            .appending(path: move.filename)
            .path(percentEncoded: false)
    }

    func applySelectedOrganizerMoves(
        collisionPolicy: MoveCollisionPolicy,
        preferences: SutraPreferences
    ) async {
        guard let host, let proposal = organizerProposal else { return }
        let requests = proposal.proposedMoves
            .filter { selectedOrganizerMoveIDs.contains($0.fileID) }
            .map { move in
                FileMoveRequest(
                    fileID: move.fileID,
                    destinationPath: resolvedDestinationPath(for: move)
                )
            }
        guard !requests.isEmpty else { return }

        isPerformingFileOperation = true
        host.errorMessage = nil
        defer { isPerformingFileOperation = false }

        let storagePaths = host.storagePaths
        do {
            let response = try await helperController.client.sendWithFallback(
                .applyOrganizerMoves(requests: requests, collisionPolicy: collisionPolicy)
            ) { @Sendable in
                let entries = try await AppDatabaseSupport.withWriterDatabase(
                    storagePaths: storagePaths
                ) { db in
                    try await SafeFileOperationService().applyMoves(
                        requests: requests,
                        collisionPolicy: collisionPolicy,
                        in: db
                    )
                }
                return .fileOperations(entries)
            }
            guard case .fileOperations(let entries) = response else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response while applying Organizer moves."
                )
            }
            let completed = entries.filter { $0.status == .completed }
            lastAppliedMoveBatchID = completed.first?.batchID
            lastAppliedMoveCount = completed.count
            selectedOrganizerMoveIDs.removeAll()
            host.statusMessage = "Moved \(completed.count) file(s) into organized folders."
            await host.refreshFromDatabase(
                fallbackMessage: "Failed to refresh index after moving files."
            )
            await analyzeOrganizerFolder(rootID: selectedOrganizerRootID, preferences: preferences)
        } catch {
            host.recordError(
                error,
                fallbackCode: .operationConflict,
                fallbackMessage: "Failed to apply Organizer moves."
            )
        }
    }

    func undoLastOrganizerMoveBatch(preferences: SutraPreferences) async {
        guard let host, let batchID = lastAppliedMoveBatchID else { return }
        isPerformingFileOperation = true
        host.errorMessage = nil
        defer { isPerformingFileOperation = false }

        let storagePaths = host.storagePaths
        do {
            _ = try await helperController.client.sendWithFallback(
                .undoOperationBatch(batchID: batchID, allowCollisionRename: true)
            ) { @Sendable in
                let undone = try await AppDatabaseSupport.withWriterDatabase(
                    storagePaths: storagePaths
                ) { db in
                    try await SafeFileOperationService().undoBatch(
                        batchID: batchID,
                        allowCollisionRename: true,
                        in: db
                    )
                }
                return .fileOperations(undone)
            }
            lastAppliedMoveBatchID = nil
            lastAppliedMoveCount = 0
            host.statusMessage = "Undid recent Organizer move batch."
            await host.refreshFromDatabase(
                fallbackMessage: "Failed to refresh index after undoing moves."
            )
            await analyzeOrganizerFolder(rootID: selectedOrganizerRootID, preferences: preferences)
        } catch {
            host.recordError(
                error,
                fallbackCode: .operationConflict,
                fallbackMessage: "Failed to undo Organizer move batch."
            )
        }
    }

    func dismissTrashUndoToast() {
        lastTrashedBatchID = nil
        lastTrashedCount = 0
    }

    func undoLastTrashBatch() async {
        guard let host, let batchID = lastTrashedBatchID else { return }
        isPerformingFileOperation = true
        host.errorMessage = nil
        defer { isPerformingFileOperation = false }

        let storagePaths = host.storagePaths
        do {
            let response = try await helperController.client.sendWithFallback(
                .undoOperationBatch(batchID: batchID, allowCollisionRename: true)
            ) { @Sendable in
                let restored = try await AppDatabaseSupport.withWriterDatabase(
                    storagePaths: storagePaths
                ) { db in
                    try await SafeFileOperationService().undoBatch(
                        batchID: batchID,
                        allowCollisionRename: true,
                        in: db
                    )
                }
                return .fileOperations(restored)
            }
            let restoredCount =
                if case .fileOperations(let entries) = response { entries.count } else {
                    lastTrashedCount
                }
            dismissTrashUndoToast()
            host.statusMessage = "Restored \(restoredCount) file(s) from Trash."
            await host.refreshFromDatabase(
                fallbackMessage: "Failed to refresh index after undoing Trash batch."
            )
            if duplicateReport != nil {
                await analyzeDuplicates()
            }
        } catch {
            host.recordError(
                error,
                fallbackCode: .operationConflict,
                fallbackMessage: "Failed to undo recent Trash batch."
            )
        }
    }

    func clearAll() {
        duplicateReport = nil
        selectedDuplicateFileIDs.removeAll()
        lastTrashedBatchID = nil
        lastTrashedCount = 0
        organizerProposal = nil
        selectedOrganizerRootID = nil
        selectedOrganizerMoveIDs.removeAll()
        customOrganizerCategoryNames.removeAll()
        operationJournal = []
        restoreConflictEntry = nil
        lastAppliedMoveBatchID = nil
        lastAppliedMoveCount = 0
    }
}
