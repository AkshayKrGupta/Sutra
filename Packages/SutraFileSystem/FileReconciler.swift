import Foundation
import SutraCore

private struct SystemIdentityKey: Hashable {
    let volumeID: String
    let resourceID: String
}

/// Pure reconciliation output describing database mutations for a root scan pass.
public struct ReconciliationPlan: Sendable, Equatable {
    public let upserts: [IndexedFileSummary]
    public let seenFileIDs: [UUID]
    public let statusUpdates: [(fileID: UUID, status: FileStatus)]
    public let jobsToEnqueue: [ProcessingJob]
    public let addedCount: Int
    public let updatedCount: Int
    public let movedCount: Int
    public let deletedCount: Int
    public let inaccessibleCount: Int

    public init(
        upserts: [IndexedFileSummary],
        seenFileIDs: [UUID],
        statusUpdates: [(fileID: UUID, status: FileStatus)],
        jobsToEnqueue: [ProcessingJob],
        addedCount: Int,
        updatedCount: Int,
        movedCount: Int,
        deletedCount: Int,
        inaccessibleCount: Int
    ) {
        self.upserts = upserts
        self.seenFileIDs = seenFileIDs
        self.statusUpdates = statusUpdates
        self.jobsToEnqueue = jobsToEnqueue
        self.addedCount = addedCount
        self.updatedCount = updatedCount
        self.movedCount = movedCount
        self.deletedCount = deletedCount
        self.inaccessibleCount = inaccessibleCount
    }

    public static func == (lhs: ReconciliationPlan, rhs: ReconciliationPlan) -> Bool {
        lhs.upserts == rhs.upserts
            && lhs.seenFileIDs == rhs.seenFileIDs
            && lhs.jobsToEnqueue == rhs.jobsToEnqueue
            && lhs.addedCount == rhs.addedCount
            && lhs.updatedCount == rhs.updatedCount
            && lhs.movedCount == rhs.movedCount
            && lhs.deletedCount == rhs.deletedCount
            && lhs.inaccessibleCount == rhs.inaccessibleCount
            && lhs.statusUpdates.count == rhs.statusUpdates.count
            && zip(lhs.statusUpdates, rhs.statusUpdates).allSatisfy {
                $0.fileID == $1.fileID && $0.status == $1.status
            }
    }
}

/// Deterministic reconciliation of discovered files against persisted records.
///
/// Handles unchanged files, content/metadata modifications, renames/moves via
/// `(volumeID, resourceID)`, path replacements, missing/deleted files, and
/// permission-inaccessible subtrees without dropping file history prematurely.
public enum FileReconciler {
    public static func reconcile(
        rootID: UUID,
        sessionID: UUID,
        discovered: [DiscoveredFileSnapshot],
        existing: [IndexedFile],
        inaccessibleDirectories: [String],
        inaccessibleFiles: [String],
        now: Date = Date()
    ) -> ReconciliationPlan {
        var byIdentity: [SystemIdentityKey: IndexedFile] = [:]
        var byPath: [String: IndexedFile] = [:]
        for record in existing {
            if let vol = record.identity.volumeIdentifier,
                let res = record.identity.resourceIdentifier
            {
                byIdentity[SystemIdentityKey(volumeID: vol, resourceID: res)] = record
            }
            byPath[record.path] = record
        }

        var matchedExistingIDs: Set<UUID> = []
        var upserts: [IndexedFileSummary] = []
        var seenFileIDs: [UUID] = []
        var jobsToEnqueue: [ProcessingJob] = []

        var addedCount = 0
        var updatedCount = 0
        var movedCount = 0

        for item in discovered {
            let identityMatched: IndexedFile? =
                if let vol = item.identity.volumeIdentifier,
                    let res = item.identity.resourceIdentifier
                {
                    byIdentity[SystemIdentityKey(volumeID: vol, resourceID: res)]
                } else {
                    nil
                }

            let matched: IndexedFile?
            if let identityMatched, !matchedExistingIDs.contains(identityMatched.id) {
                matched = identityMatched
            } else if let pathMatched = byPath[item.path],
                !matchedExistingIDs.contains(pathMatched.id)
            {
                matched = pathMatched
            } else {
                matched = nil
            }

            if let existingRecord = matched {
                matchedExistingIDs.insert(existingRecord.id)

                let wasMovedOrRenamed = existingRecord.path != item.path
                let revisionChanged =
                    existingRecord.identity.revisionToken != item.identity.revisionToken
                let identityReplaced =
                    existingRecord.identity.hasPersistentSystemIdentity
                    && item.identity.hasPersistentSystemIdentity
                    && (existingRecord.identity.volumeIdentifier != item.identity.volumeIdentifier
                        || existingRecord.identity.resourceIdentifier
                            != item.identity.resourceIdentifier)
                let recoveredFromNonActive = existingRecord.status != .active

                if wasMovedOrRenamed {
                    movedCount += 1
                } else if revisionChanged || identityReplaced || recoveredFromNonActive {
                    updatedCount += 1
                }

                if wasMovedOrRenamed || revisionChanged || identityReplaced
                    || recoveredFromNonActive
                {
                    let updatedFile = IndexedFile(
                        id: existingRecord.id,
                        rootID: rootID,
                        identity: item.identity,
                        path: item.path,
                        filename: item.filename,
                        fileExtension: item.fileExtension,
                        uti: item.uti,
                        sizeBytes: item.sizeBytes,
                        createdAt: item.createdAt,
                        modifiedAt: item.modifiedAt,
                        status: .active,
                        lastSeenSessionID: sessionID,
                        indexedAt: existingRecord.indexedAt,
                        updatedAt: now
                    )
                    let metadata = makeMetadata(fileID: existingRecord.id, from: item)
                    upserts.append(IndexedFileSummary(file: updatedFile, metadata: metadata))

                    if revisionChanged || identityReplaced {
                        jobsToEnqueue.append(
                            ProcessingJob(
                                fileID: existingRecord.id,
                                jobType: .textExtraction,
                                priority: 2,
                                status: .queued,
                                fileRevisionToken: item.identity.revisionToken,
                                createdAt: now,
                                updatedAt: now
                            )
                        )
                    }
                } else {
                    seenFileIDs.append(existingRecord.id)
                }
            } else {
                addedCount += 1
                let fileID = UUID()
                let newFile = IndexedFile(
                    id: fileID,
                    rootID: rootID,
                    identity: item.identity,
                    path: item.path,
                    filename: item.filename,
                    fileExtension: item.fileExtension,
                    uti: item.uti,
                    sizeBytes: item.sizeBytes,
                    createdAt: item.createdAt,
                    modifiedAt: item.modifiedAt,
                    status: .active,
                    lastSeenSessionID: sessionID,
                    indexedAt: now,
                    updatedAt: now
                )
                let metadata = makeMetadata(fileID: fileID, from: item)
                upserts.append(IndexedFileSummary(file: newFile, metadata: metadata))
                jobsToEnqueue.append(
                    ProcessingJob(
                        fileID: fileID,
                        jobType: .textExtraction,
                        priority: 2,
                        status: .queued,
                        fileRevisionToken: item.identity.revisionToken,
                        createdAt: now,
                        updatedAt: now
                    )
                )
            }
        }

        let inaccessibleFileSet = Set(inaccessibleFiles)
        var statusUpdates: [(fileID: UUID, status: FileStatus)] = []
        var deletedCount = 0
        var inaccessibleCount = 0

        for record in existing where !matchedExistingIDs.contains(record.id) {
            let underInaccessibleDir = inaccessibleDirectories.contains { dirPath in
                record.path == dirPath || record.path.hasPrefix(dirPath + "/")
            }
            let isInaccessible = underInaccessibleDir || inaccessibleFileSet.contains(record.path)

            if isInaccessible {
                inaccessibleCount += 1
                if record.status != .inaccessible {
                    statusUpdates.append((fileID: record.id, status: .inaccessible))
                }
            } else {
                if record.status != .missing && record.status != .trashed {
                    deletedCount += 1
                    statusUpdates.append((fileID: record.id, status: .missing))
                }
            }
        }

        inaccessibleCount += inaccessibleFiles.count

        return ReconciliationPlan(
            upserts: upserts,
            seenFileIDs: seenFileIDs,
            statusUpdates: statusUpdates,
            jobsToEnqueue: jobsToEnqueue,
            addedCount: addedCount,
            updatedCount: updatedCount,
            movedCount: movedCount,
            deletedCount: deletedCount,
            inaccessibleCount: inaccessibleCount
        )
    }

    private static func makeMetadata(
        fileID: UUID,
        from snapshot: DiscoveredFileSnapshot
    ) -> FileMetadataRecord {
        FileMetadataRecord(
            fileID: fileID,
            localizedKind: snapshot.localizedKind,
            isDirectory: snapshot.isDirectory,
            isPackage: snapshot.isPackage,
            isHidden: snapshot.isHidden,
            isSymbolicLink: snapshot.isSymbolicLink,
            contentTypeDescription: snapshot.contentTypeDescription
        )
    }
}
