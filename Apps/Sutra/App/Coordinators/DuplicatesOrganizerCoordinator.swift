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
    var selectedDuplicatesRootID: UUID?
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

    let helperController: any BackgroundHelperControlling
    weak var host: (any AppCoordinatorHost)?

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
            await analyzeDuplicates(rootID: selectedDuplicatesRootID)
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
                await analyzeDuplicates(rootID: selectedDuplicatesRootID)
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
                await analyzeDuplicates(rootID: selectedDuplicatesRootID)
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
        selectedDuplicatesRootID = nil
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
