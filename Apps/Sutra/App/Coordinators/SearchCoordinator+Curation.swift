import Foundation
import SutraCore
import SutraIPC
import SutraPersistence
import SutraSearch

extension SearchCoordinator {
    // MARK: - Tag Management

    func addTag(
        _ rawTag: String,
        toFileIDs fileIDs: [UUID],
        source: String = "manual",
        roots: [ScanRoot]
    ) async {
        let normalized = rawTag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let host, !normalized.isEmpty, !fileIDs.isEmpty else { return }

        do {
            for fileID in fileIDs {
                _ = try await sendWriteCommand(
                    .addTag(fileID: fileID, tag: normalized, source: source),
                    storagePaths: host.storagePaths
                ) { db in
                    .tags(
                        try await SearchService().addTag(
                            normalized,
                            toFileID: fileID,
                            source: source,
                            in: db
                        )
                    )
                }
            }
            host.statusMessage = "Added tag '\(normalized)'."
            await refreshAfterTagMutation(
                affectedFileIDs: Set(fileIDs),
                roots: roots,
                storagePaths: host.storagePaths
            )
        } catch {
            host.recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Failed to add tag."
            )
        }
    }

    func removeTag(_ tag: String, fromFileID fileID: UUID, roots: [ScanRoot]) async {
        guard let host else { return }
        do {
            _ = try await sendWriteCommand(
                .removeTag(fileID: fileID, tag: tag),
                storagePaths: host.storagePaths
            ) { db in
                .tags(try await SearchService().removeTag(tag, fromFileID: fileID, in: db))
            }
            host.statusMessage = "Removed tag '\(tag)'."
            await refreshAfterTagMutation(
                affectedFileIDs: [fileID],
                roots: roots,
                storagePaths: host.storagePaths
            )
        } catch {
            host.recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Failed to remove tag."
            )
        }
    }

    // MARK: - Smart Collections

    func saveSmartCollection(
        name: String,
        rawQuery: String,
        symbolName: String = "folder.badge.magnifyingglass",
        rootID: UUID?
    ) async {
        guard let host else { return }
        let nextOrder = (smartCollections.map(\.sortOrder).max() ?? -1) + 1
        let collection = SmartCollection(
            name: name,
            symbolName: symbolName,
            rawQuery: rawQuery,
            rootID: rootID,
            sortOrder: nextOrder
        )

        do {
            let response = try await sendWriteCommand(
                .upsertSmartCollection(collection),
                storagePaths: host.storagePaths
            ) { db in
                .smartCollections(try await SearchService().saveSmartCollection(collection, in: db))
            }
            if case .smartCollections(let list) = response {
                smartCollections = list
                activeSmartCollectionID = list.first(where: { $0.id == collection.id })?.id
            }
            host.statusMessage = "Saved Smart Collection '\(collection.name)'."
        } catch {
            host.recordError(
                error,
                fallbackCode: .invalidInput,
                fallbackMessage: "Failed to save Smart Collection."
            )
        }
    }

    func deleteSmartCollection(id: UUID) async {
        guard let host else { return }
        do {
            let response = try await sendWriteCommand(
                .deleteSmartCollection(id: id),
                storagePaths: host.storagePaths
            ) { db in
                .smartCollections(try await SearchService().deleteSmartCollection(id: id, in: db))
            }
            if case .smartCollections(let list) = response {
                smartCollections = list
            }
            if activeSmartCollectionID == id {
                activeSmartCollectionID = nil
            }
            host.statusMessage = "Removed Smart Collection."
        } catch {
            host.recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Failed to remove Smart Collection."
            )
        }
    }

    // MARK: - Private Helpers

    private func sendWriteCommand(
        _ command: IPCRequest,
        storagePaths: SutraStoragePaths,
        fallback: @escaping @Sendable (SutraDatabase) async throws -> IPCResponse
    ) async throws -> IPCResponse {
        try await helperController.client.sendWithFallback(command) { @Sendable in
            try await AppDatabaseSupport.withWriterDatabase(storagePaths: storagePaths, fallback)
        }
    }

    private func refreshAfterTagMutation(
        affectedFileIDs: Set<UUID>,
        roots: [ScanRoot],
        storagePaths: SutraStoragePaths
    ) async {
        if let db = try? AppDatabaseSupport.openReadOnlyIfPresent(storagePaths: storagePaths),
            let meta = try? await db.read({ conn in
                (
                    try SearchIndexRepository.listAllTagsWithCounts(limit: 12, on: conn),
                    try SearchIndexRepository.topFileExtensions(limit: 6, on: conn)
                )
            })
        {
            topTags = meta.0
            topExtensions = meta.1
        }
        if let currentID = selectedInspection?.summary.id, affectedFileIDs.contains(currentID) {
            await loadInspection(for: currentID)
        }
        if !searchQueryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await runSearch(roots: roots)
        }
    }
}
