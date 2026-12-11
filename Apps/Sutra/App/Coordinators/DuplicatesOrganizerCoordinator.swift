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
    var selectedDuplicateFileIDs: Set<UUID> = []
    var organizerProposal: FolderOrganizationProposal?
    var selectedOrganizerRootID: UUID?
    var isAnalyzingOrganizer: Bool = false
    var operationJournal: [FileOperationJournalEntry] = []
    var isPerformingFileOperation: Bool = false
    var restoreConflictEntry: FileOperationJournalEntry?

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

    /// Selects only non-keep items in confirmed exact duplicate groups (`ADR-014`).
    /// Visually similar images are never preselected.
    func selectNonKeepExactDuplicates() {
        guard let report = duplicateReport else { return }
        var ids: Set<UUID> = []
        for group in report.exactGroups {
            for item in group.items where !item.isSuggestedKeep {
                ids.insert(item.file.id)
            }
        }
        selectedDuplicateFileIDs = ids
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
            selectedDuplicateFileIDs.removeAll()
            host.statusMessage = "Moved \(entries.count) file(s) to macOS Trash."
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
        do {
            let response = try await helperController.client.sendWithFallback(
                .analyzeOrganizer(rootID: rootID)
            ) { @Sendable in
                let proposal = try await AppDatabaseSupport.withWriterDatabase(
                    storagePaths: storagePaths
                ) { db in
                    try await FolderOrganizerService().analyzeFolder(
                        rootID: rootID,
                        preferences: preferences,
                        in: db
                    )
                }
                return .organizerProposal(proposal)
            }
            guard case .organizerProposal(let proposal) = response else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response during Organizer analysis."
                )
            }
            organizerProposal = proposal
        } catch {
            host.recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Folder organization analysis failed."
            )
        }
    }

    func clearAll() {
        duplicateReport = nil
        selectedDuplicateFileIDs.removeAll()
        organizerProposal = nil
        selectedOrganizerRootID = nil
        operationJournal = []
        restoreConflictEntry = nil
    }
}
