import Foundation
import SutraCore
import SutraFileSystem
import SutraPersistence

extension SafeFileOperationService {
    /// Executes user-approved Folder Organizer file moves inside registered `ScanRoot` boundaries,
    /// recording reversible `.move` entries in `file_operations_journal` and syncing SQLite + FTS5.
    public func applyMoves(
        requests: [FileMoveRequest],
        collisionPolicy: MoveCollisionPolicy = .renameWithSuffix,
        in database: SutraDatabase
    ) async throws -> [FileOperationJournalEntry] {
        var uniqueRequests: [FileMoveRequest] = []
        var seenIDs: Set<UUID> = []
        for req in requests where seenIDs.insert(req.fileID).inserted {
            uniqueRequests.append(req)
        }
        guard !uniqueRequests.isEmpty else {
            throw SutraError(
                code: .invalidInput,
                userMessage: "Select at least one proposed move before applying."
            )
        }

        let resolvedRequests = uniqueRequests
        let batchID = UUID()
        let loaded = try await database.read { conn -> [(IndexedFile, ScanRoot, URL)] in
            var items: [(IndexedFile, ScanRoot, URL)] = []
            for req in resolvedRequests {
                guard let file = try IndexedFileRepository.find(byID: req.fileID, on: conn) else {
                    throw SutraError(
                        code: .indexUnavailable,
                        userMessage: "A selected file is no longer in Sutra's index. Rescan first."
                    )
                }
                guard file.status == .active else {
                    throw SutraError(
                        code: .operationConflict,
                        userMessage:
                            "'\(file.filename)' is not active (status: \(file.status.rawValue))."
                    )
                }
                guard let root = try ScanRootRepository.find(byID: file.rootID, on: conn) else {
                    throw SutraError(
                        code: .rootOutsideScope,
                        userMessage: "Folder scope for '\(file.filename)' is no longer registered."
                    )
                }
                let destURL = URL(fileURLWithPath: req.destinationPath)
                let rootURL = URL(fileURLWithPath: root.path, isDirectory: true)
                guard SutraStoragePaths.isURL(destURL, insideDirectory: rootURL) else {
                    throw SutraError(
                        code: .rootOutsideScope,
                        userMessage:
                            "Destination for '\(file.filename)' must remain inside '\(root.displayName)'."
                    )
                }
                items.append((file, root, destURL))
            }
            return items
        }

        // Validate every source file before touching disk.
        for (file, root, _) in loaded {
            try validateLiveIdentityAndScope(file: file, root: root)
        }

        var entries: [FileOperationJournalEntry] = []
        for (file, root, requestedDestURL) in loaded {
            if let entry = try await executeSingleMove(
                file: file,
                root: root,
                requestedDestURL: requestedDestURL,
                batchID: batchID,
                collisionPolicy: collisionPolicy,
                in: database
            ) {
                entries.append(entry)
            }
        }
        return entries
    }

    /// Reverses all `.completed` `.move` or `.moveToTrash` operations belonging to `batchID`.
    public func undoBatch(
        batchID: UUID,
        allowCollisionRename: Bool = true,
        in database: SutraDatabase
    ) async throws -> [FileOperationJournalEntry] {
        let completedEntries = try await database.read { conn in
            try FileOperationJournalRepository.listRecent(limit: 500, on: conn).filter {
                $0.batchID == batchID
                    && ($0.operationKind == .move || $0.operationKind == .moveToTrash)
                    && $0.status == .completed
            }
        }
        guard !completedEntries.isEmpty else {
            throw SutraError(
                code: .invalidInput,
                userMessage: "No completed move or Trash operations were found for that batch."
            )
        }
        var results: [FileOperationJournalEntry] = []
        for entry in completedEntries {
            switch entry.operationKind {
            case .move:
                results.append(
                    try await undoMoveOperation(
                        original: entry,
                        allowCollisionRename: allowCollisionRename,
                        in: database
                    )
                )
            case .moveToTrash:
                results.append(
                    try await restore(
                        operationID: entry.id,
                        allowCollisionRename: allowCollisionRename,
                        in: database
                    )
                )
            case .restoreFromTrash, .undoMove:
                break
            }
        }
        return results
    }

    func undoMoveOperation(
        original: FileOperationJournalEntry,
        allowCollisionRename: Bool,
        in database: SutraDatabase
    ) async throws -> FileOperationJournalEntry {
        guard original.status == .completed else {
            throw SutraError(
                code: .operationConflict,
                userMessage:
                    "'\(original.filename)' move cannot be undone (status: \(original.status.rawValue))."
            )
        }
        guard let movedPath = original.destinationPath,
            FileManager.default.fileExists(atPath: movedPath)
        else {
            throw SutraError(
                code: .operationConflict,
                userMessage: "Moved file '\(original.filename)' is no longer at its moved location."
            )
        }

        let movedURL = URL(fileURLWithPath: movedPath)
        let originalURL = URL(fileURLWithPath: original.sourcePath)
        let restoreDestURL: URL
        if FileManager.default.fileExists(atPath: original.sourcePath) {
            guard allowCollisionRename else {
                throw SutraError(
                    code: .operationConflict,
                    userMessage: "A file already exists at '\(originalURL.lastPathComponent)'."
                )
            }
            restoreDestURL = nonCollidingMoveURL(for: originalURL)
        } else {
            restoreDestURL = originalURL
        }

        let parent = restoreDestURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parent.path(percentEncoded: false)) {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        try FileManager.default.moveItem(at: movedURL, to: restoreDestURL)

        let now = Date()
        let undoEntry = FileOperationJournalEntry(
            batchID: original.batchID,
            operationKind: .undoMove,
            fileID: original.fileID,
            filename: restoreDestURL.lastPathComponent,
            sourcePath: movedPath,
            destinationPath: restoreDestURL.path(percentEncoded: false),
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
            try FileOperationJournalRepository.insert(undoEntry, on: conn)
            if let fileID = original.fileID {
                try updateRestoredPathAndStatus(
                    fileID: fileID,
                    newURL: restoreDestURL,
                    updatedAt: now,
                    on: conn
                )
                try SearchIndexRepository.syncFile(fileID: fileID, on: conn)
            }
        }
        return undoEntry
    }

    private func executeSingleMove(
        file: IndexedFile,
        root: ScanRoot,
        requestedDestURL: URL,
        batchID: UUID,
        collisionPolicy: MoveCollisionPolicy,
        in database: SutraDatabase
    ) async throws -> FileOperationJournalEntry? {
        try validateLiveIdentityAndScope(file: file, root: root)

        let normalizedDest = SutraStoragePaths.normalizedPath(
            for: requestedDestURL,
            resolvingSymlinks: false
        )
        if normalizedDest == file.path {
            return nil
        }

        let resolvedDestURL: URL
        if FileManager.default.fileExists(atPath: normalizedDest) {
            switch collisionPolicy {
            case .skip:
                let conflictEntry = FileOperationJournalEntry(
                    batchID: batchID,
                    operationKind: .move,
                    fileID: file.id,
                    filename: file.filename,
                    sourcePath: file.path,
                    destinationPath: normalizedDest,
                    expectedRevisionToken: file.identity.revisionToken,
                    status: .conflict,
                    errorDetail: "Skipped: destination file already exists.",
                    completedAt: Date()
                )
                try await database.write { conn in
                    try FileOperationJournalRepository.insert(conflictEntry, on: conn)
                }
                return conflictEntry
            case .renameWithSuffix:
                resolvedDestURL = nonCollidingMoveURL(for: requestedDestURL)
            }
        } else {
            resolvedDestURL = requestedDestURL
        }

        let parentDir = resolvedDestURL.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parentDir.path(percentEncoded: false)) {
            try FileManager.default.createDirectory(
                at: parentDir, withIntermediateDirectories: true)
        }

        let sourceURL = URL(fileURLWithPath: file.path)
        try FileManager.default.moveItem(at: sourceURL, to: resolvedDestURL)

        let now = Date()
        let entry = FileOperationJournalEntry(
            batchID: batchID,
            operationKind: .move,
            fileID: file.id,
            filename: resolvedDestURL.lastPathComponent,
            sourcePath: file.path,
            destinationPath: resolvedDestURL.path(percentEncoded: false),
            expectedRevisionToken: file.identity.revisionToken,
            status: .completed,
            completedAt: now
        )
        try await database.write { conn in
            try FileOperationJournalRepository.insert(entry, on: conn)
            try updateRestoredPathAndStatus(
                fileID: file.id,
                newURL: resolvedDestURL,
                updatedAt: now,
                on: conn
            )
            try SearchIndexRepository.syncFile(fileID: file.id, on: conn)
        }
        return entry
    }

    private func nonCollidingMoveURL(for url: URL) -> URL {
        let dir = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let stem = url.deletingPathExtension().lastPathComponent
        var attempt = 2
        while true {
            let name = ext.isEmpty ? "\(stem) (\(attempt))" : "\(stem) (\(attempt)).\(ext)"
            let candidate = dir.appending(path: name)
            if !FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
                return candidate
            }
            attempt += 1
        }
    }
}
