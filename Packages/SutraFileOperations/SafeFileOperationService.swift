import Foundation
import SutraCore
import SutraFileSystem
import SutraPersistence

/// Executes user-approved, recoverable Trash and Restore operations with live file-identity
/// revalidation and durable SQLite journaling (`PID/TECHNICAL_DESIGN.md` section 10).
public struct SafeFileOperationService: Sendable {
    private let logger = SutraLogger(category: .persistence)

    public init() {}

    /// Revalidates every requested file on disk, moves items to macOS Trash, journals outcomes,
    /// and updates database + FTS5 status without permanently deleting any user data.
    public func moveToTrash(
        fileIDs: [UUID],
        in database: SutraDatabase
    ) async throws -> [FileOperationJournalEntry] {
        var uniqueIDs: [UUID] = []
        var seen: Set<UUID> = []
        for id in fileIDs where !seen.contains(id) {
            seen.insert(id)
            uniqueIDs.append(id)
        }
        guard !uniqueIDs.isEmpty else {
            throw SutraError(
                code: .invalidInput,
                userMessage: "Select at least one file before moving to Trash."
            )
        }

        let deduplicatedIDs = uniqueIDs
        let batchID = UUID()
        let targets = try await database.read { conn -> [(IndexedFile, ScanRoot)] in
            var loaded: [(IndexedFile, ScanRoot)] = []
            for fileID in deduplicatedIDs {
                guard let file = try IndexedFileRepository.find(byID: fileID, on: conn) else {
                    throw SutraError(
                        code: .indexUnavailable,
                        userMessage:
                            "One or more selected files are no longer in the Sutra index. Rescan before continuing."
                    )
                }
                guard file.status == .active else {
                    throw SutraError(
                        code: .operationConflict,
                        userMessage:
                            "'\(file.filename)' is not active in the index (status: \(file.status.rawValue))."
                    )
                }
                guard let root = try ScanRootRepository.find(byID: file.rootID, on: conn) else {
                    throw SutraError(
                        code: .rootOutsideScope,
                        userMessage:
                            "Folder scope for '\(file.filename)' is no longer registered."
                    )
                }
                loaded.append((file, root))
            }
            return loaded
        }

        // Validate scope + live identity/revision before trashing any item.
        for (file, root) in targets {
            try validateLiveIdentityAndScope(file: file, root: root)
        }

        var entries: [FileOperationJournalEntry] = []
        for (file, root) in targets {
            // Re-check right before Trash syscall in case an external process modified the file mid-batch.
            do {
                try validateLiveIdentityAndScope(file: file, root: root)
            } catch let error as SutraError {
                let conflictEntry = FileOperationJournalEntry(
                    batchID: batchID,
                    operationKind: .moveToTrash,
                    fileID: file.id,
                    filename: file.filename,
                    sourcePath: file.path,
                    expectedRevisionToken: file.identity.revisionToken,
                    status: .conflict,
                    errorDetail: error.userMessage,
                    completedAt: Date()
                )
                try? await database.write { conn in
                    try FileOperationJournalRepository.insert(conflictEntry, on: conn)
                }
                throw error
            }

            let sourceURL = URL(fileURLWithPath: file.path)
            var trashedURL: NSURL?
            do {
                try FileManager.default.trashItem(at: sourceURL, resultingItemURL: &trashedURL)
            } catch let error as NSError
                where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError
            {
                let missingError = SutraError(
                    code: .operationConflict,
                    userMessage:
                        "'\(file.filename)' is no longer at its indexed location. Rescan the folder first.",
                    diagnosticDetail: error.localizedDescription
                )
                let failed = FileOperationJournalEntry(
                    batchID: batchID,
                    operationKind: .moveToTrash,
                    fileID: file.id,
                    filename: file.filename,
                    sourcePath: file.path,
                    expectedRevisionToken: file.identity.revisionToken,
                    status: .conflict,
                    errorDetail: missingError.userMessage,
                    completedAt: Date()
                )
                try? await database.write { conn in
                    try FileOperationJournalRepository.insert(failed, on: conn)
                }
                throw missingError
            } catch {
                let trashError = SutraError(
                    code: .permissionDenied,
                    userMessage:
                        "Failed to move '\(file.filename)' to Trash: \(error.localizedDescription)",
                    diagnosticDetail: String(describing: error)
                )
                let failed = FileOperationJournalEntry(
                    batchID: batchID,
                    operationKind: .moveToTrash,
                    fileID: file.id,
                    filename: file.filename,
                    sourcePath: file.path,
                    expectedRevisionToken: file.identity.revisionToken,
                    status: .failed,
                    errorDetail: trashError.userMessage,
                    completedAt: Date()
                )
                try? await database.write { conn in
                    try FileOperationJournalRepository.insert(failed, on: conn)
                }
                logger.error(trashError)
                throw trashError
            }

            let finishedAt = Date()
            let entry = FileOperationJournalEntry(
                batchID: batchID,
                operationKind: .moveToTrash,
                fileID: file.id,
                filename: file.filename,
                sourcePath: file.path,
                trashURLString: trashedURL?.absoluteString,
                expectedRevisionToken: file.identity.revisionToken,
                status: .completed,
                completedAt: finishedAt
            )
            entries.append(entry)

            try await database.write { conn in
                try FileOperationJournalRepository.insert(entry, on: conn)
                try IndexedFileRepository.updateStatus(
                    fileID: file.id,
                    status: .trashed,
                    updatedAt: finishedAt,
                    on: conn
                )
                try FileHashRepository.delete(fileID: file.id, on: conn)
                try SearchIndexRepository.removeFile(fileID: file.id, on: conn)
            }
        }

        return entries
    }

    /// Restores a previously trashed file from its journaled Trash URL back to its original path
    /// (with explicit collision protection unless `allowCollisionRename` is true).
    public func restore(
        operationID: UUID,
        allowCollisionRename: Bool = false,
        in database: SutraDatabase
    ) async throws -> FileOperationJournalEntry {
        guard
            let original = try await database.read({ conn in
                try FileOperationJournalRepository.find(id: operationID, on: conn)
            })
        else {
            throw SutraError(
                code: .invalidInput,
                userMessage:
                    "No file operation journal entry matched ID '\(operationID.uuidString)'."
            )
        }

        guard original.operationKind == .moveToTrash else {
            throw SutraError(
                code: .unsupportedOperation,
                userMessage: "Only Move-to-Trash operations can be restored."
            )
        }

        guard original.status == .completed else {
            throw SutraError(
                code: .operationConflict,
                userMessage:
                    "'\(original.filename)' cannot be restored (current status: \(original.status.rawValue))."
            )
        }

        guard let trashURLString = original.trashURLString,
            let trashURL = URL(string: trashURLString),
            FileManager.default.fileExists(atPath: trashURL.path(percentEncoded: false))
        else {
            throw SutraError(
                code: .operationConflict,
                userMessage:
                    "'\(original.filename)' is no longer available in macOS Trash and cannot be automatically restored."
            )
        }

        let originalDestURL = URL(fileURLWithPath: original.sourcePath)
        let targetDestURL: URL
        if FileManager.default.fileExists(atPath: original.sourcePath) {
            guard allowCollisionRename else {
                throw SutraError(
                    code: .operationConflict,
                    userMessage:
                        "A file already exists at '\(originalDestURL.lastPathComponent)'. Rename or move it before restoring."
                )
            }
            targetDestURL = nonCollidingRestoreURL(for: originalDestURL)
        } else {
            targetDestURL = originalDestURL
        }

        let parentDir = targetDestURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parentDir.path(percentEncoded: false)) {
            try FileManager.default.createDirectory(
                at: parentDir, withIntermediateDirectories: true)
        }

        do {
            try FileManager.default.moveItem(at: trashURL, to: targetDestURL)
        } catch {
            let restoreError = SutraError(
                code: .permissionDenied,
                userMessage:
                    "Failed to restore '\(original.filename)' from Trash: \(error.localizedDescription)",
                diagnosticDetail: String(describing: error)
            )
            logger.error(restoreError)
            throw restoreError
        }

        let now = Date()
        let restoredEntry = FileOperationJournalEntry(
            batchID: UUID(),
            operationKind: .restoreFromTrash,
            fileID: original.fileID,
            filename: targetDestURL.lastPathComponent,
            sourcePath: trashURL.path(percentEncoded: false),
            destinationPath: targetDestURL.path(percentEncoded: false),
            trashURLString: trashURLString,
            expectedRevisionToken: original.expectedRevisionToken,
            status: .completed,
            createdAt: now,
            completedAt: now
        )

        try await database.write { conn in
            try FileOperationJournalRepository.updateStatus(
                id: original.id,
                status: .restored,
                completedAt: now,
                on: conn
            )
            try FileOperationJournalRepository.insert(restoredEntry, on: conn)

            if let fileID = original.fileID {
                if targetDestURL.path(percentEncoded: false) == original.sourcePath {
                    try IndexedFileRepository.updateStatus(
                        fileID: fileID,
                        status: .active,
                        updatedAt: now,
                        on: conn
                    )
                } else {
                    try updateRestoredPathAndStatus(
                        fileID: fileID,
                        newURL: targetDestURL,
                        updatedAt: now,
                        on: conn
                    )
                }
                try SearchIndexRepository.syncFile(fileID: fileID, on: conn)
            }
        }

        return restoredEntry
    }

    // MARK: - Helpers

    private func validateLiveIdentityAndScope(file: IndexedFile, root: ScanRoot) throws {
        let sourceURL = URL(fileURLWithPath: file.path)
        let normalizedSource = SutraStoragePaths.normalizedPath(
            for: sourceURL, resolvingSymlinks: true)
        let normalizedRoot = SutraStoragePaths.normalizedPath(
            for: URL(fileURLWithPath: root.path, isDirectory: true),
            resolvingSymlinks: true
        )
        let rootPrefix = normalizedRoot.hasSuffix("/") ? normalizedRoot : normalizedRoot + "/"
        guard normalizedSource == normalizedRoot || normalizedSource.hasPrefix(rootPrefix) else {
            throw SutraError(
                code: .rootOutsideScope,
                userMessage: "'\(file.filename)' resolves outside its registered folder boundary."
            )
        }

        guard let liveIdentity = FileIdentityResolver.captureLiveIdentity(at: sourceURL) else {
            throw SutraError(
                code: .operationConflict,
                userMessage:
                    "'\(file.filename)' no longer exists on disk at its expected path. Rescan before moving to Trash."
            )
        }

        if liveIdentity.revisionToken != file.identity.revisionToken {
            throw SutraError(
                code: .operationConflict,
                userMessage:
                    "'\(file.filename)' was modified on disk since the last scan. Rescan to confirm before moving to Trash."
            )
        }
        if let expectedRes = file.identity.resourceIdentifier,
            let liveRes = liveIdentity.resourceIdentifier,
            expectedRes != liveRes
        {
            throw SutraError(
                code: .operationConflict,
                userMessage:
                    "'\(file.filename)' was replaced by a different file on disk. Rescan before moving to Trash."
            )
        }
    }

    private func nonCollidingRestoreURL(for originalURL: URL) -> URL {
        let dir = originalURL.deletingLastPathComponent()
        let ext = originalURL.pathExtension
        let stem = originalURL.deletingPathExtension().lastPathComponent
        var attempt = 1
        while true {
            let suffix = attempt == 1 ? "Restored" : "Restored \(attempt)"
            let candidateName = ext.isEmpty ? "\(stem) (\(suffix))" : "\(stem) (\(suffix)).\(ext)"
            let candidate = dir.appending(path: candidateName)
            if !FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
                return candidate
            }
            attempt += 1
        }
    }

    private func updateRestoredPathAndStatus(
        fileID: UUID,
        newURL: URL,
        updatedAt: Date,
        on conn: SQLiteConnection
    ) throws {
        let stmt = try conn.prepare(
            """
            UPDATE files
            SET path = ?, filename = ?, status = ?, updated_at = ?
            WHERE id = ?;
            """
        )
        try stmt.bind(newURL.path(percentEncoded: false), at: 1)
        try stmt.bind(newURL.lastPathComponent, at: 2)
        try stmt.bind(FileStatus.active.rawValue, at: 3)
        try stmt.bind(updatedAt, at: 4)
        try stmt.bind(fileID.uuidString, at: 5)
        try stmt.step()
    }
}
