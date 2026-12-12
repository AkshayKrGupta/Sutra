import Foundation
import Testing

@testable import SutraCore
@testable import SutraFileSystem
@testable import SutraPersistence

@Suite("SutraFileSystem Discovery & Reconciliation Tests")
struct SutraFileSystemTests {
    private func makeSandbox() throws -> (workspace: URL, storagePaths: SutraStoragePaths) {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraFSTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let rootDir = base.appending(path: "UserFolder", directoryHint: .isDirectory)
        let appSupport = base.appending(path: "AppSupport", directoryHint: .isDirectory)
        let caches = base.appending(path: "Caches", directoryHint: .isDirectory)

        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        return (
            base,
            SutraStoragePaths(applicationSupportDirectory: appSupport, cachesDirectory: caches)
        )
    }

    @Test("Validator rejects full-disk and system roots per ADR-003")
    func rejectsFullDiskRoots() {
        do {
            _ = try ScanRootValidator.canonicalizeAndValidate(
                url: URL(fileURLWithPath: "/", isDirectory: true)
            )
            Issue.record("Expected '/' root to be rejected")
        } catch let error as SutraError {
            #expect(error.code == .rootOutsideScope)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        do {
            _ = try ScanRootValidator.canonicalizeAndValidate(
                url: URL(fileURLWithPath: "/System", isDirectory: true)
            )
            Issue.record("Expected '/System' root to be rejected")
        } catch let error as SutraError {
            #expect(error.code == .rootOutsideScope)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("Folder scan discovers metadata, reconciles renames/deletes/restores, and skips symlinks")
    func fullScanAndReconciliationLifecycle() async throws {
        let (base, storagePaths) = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let rootDir = base.appending(path: "UserFolder", directoryHint: .isDirectory)
        let outsideDir = base.appending(path: "OutsideFolder", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)

        let alphaURL = rootDir.appending(path: "alpha.txt")
        let betaURL = rootDir.appending(path: "beta.md")
        let outsideSecretURL = outsideDir.appending(path: "outside.txt")
        let symlinkURL = rootDir.appending(path: "escape-link")

        try Data("hello alpha".utf8).write(to: alphaURL)
        try Data("# beta".utf8).write(to: betaURL)
        try Data("should never be scanned".utf8).write(to: outsideSecretURL)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: outsideDir)

        let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
        let service = FolderScanService(database: db, storagePaths: storagePaths)

        let root = try await service.addRoot(at: rootDir)
        let firstScan = try await service.scanRoot(id: root.id)
        #expect(firstScan.status == .completed)
        #expect(firstScan.discoveredCount == 2)
        #expect(firstScan.addedCount == 2)
        #expect(firstScan.movedCount == 0)

        let initialFiles = try await db.read { conn in
            try IndexedFileRepository.listSummaries(rootID: root.id, on: conn)
        }
        #expect(initialFiles.count == 2)
        #expect(initialFiles.allSatisfy { $0.file.identity.hasPersistentSystemIdentity })
        let alphaID = try #require(
            initialFiles.first(where: { $0.file.filename == "alpha.txt" })?.file.id
        )

        // Idempotent rescan with no changes.
        let secondScan = try await service.scanRoot(id: root.id)
        #expect(secondScan.discoveredCount == 2)
        #expect(secondScan.addedCount == 0)
        #expect(secondScan.updatedCount == 0)
        #expect(secondScan.movedCount == 0)
        #expect(secondScan.deletedCount == 0)

        // Rename alpha.txt -> alpha-renamed.txt and delete beta.md.
        let renamedURL = rootDir.appending(path: "alpha-renamed.txt")
        try FileManager.default.moveItem(at: alphaURL, to: renamedURL)
        try FileManager.default.removeItem(at: betaURL)

        let thirdScan = try await service.scanRoot(id: root.id)
        #expect(thirdScan.discoveredCount == 1)
        #expect(thirdScan.movedCount == 1)
        #expect(thirdScan.deletedCount == 1)

        let afterMove = try await db.read { conn in
            try IndexedFileRepository.listSummaries(rootID: root.id, on: conn)
        }
        let renamedRecord = try #require(
            afterMove.first(where: { $0.file.filename == "alpha-renamed.txt" })
        )
        #expect(renamedRecord.file.id == alphaID)
        #expect(renamedRecord.file.status == .active)

        let missingRecord = try #require(
            afterMove.first(where: { $0.file.filename == "beta.md" })
        )
        #expect(missingRecord.file.status == .missing)

        // Modify renamed file content and verify revision update.
        try Data("hello alpha with updated content!".utf8).write(to: renamedURL)
        let fourthScan = try await service.scanRoot(id: root.id)
        #expect(fourthScan.updatedCount == 1)
    }

    @Test("Permission-denied subdirectory preserves existing files as inaccessible")
    func permissionDeniedSubdirectory() async throws {
        let (base, storagePaths) = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let rootDir = base.appending(path: "UserFolder", directoryHint: .isDirectory)
        let lockedSubdir = rootDir.appending(path: "Locked", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: lockedSubdir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: lockedSubdir.path(percentEncoded: false)
            )
        }

        let openFile = rootDir.appending(path: "open.txt")
        let lockedFile = lockedSubdir.appending(path: "private.txt")
        try Data("open".utf8).write(to: openFile)
        try Data("private".utf8).write(to: lockedFile)

        let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
        let service = FolderScanService(database: db, storagePaths: storagePaths)
        let root = try await service.addRoot(at: rootDir)

        _ = try await service.scanRoot(id: root.id)

        // Revoke read/execute permissions on Locked/.
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o000],
            ofItemAtPath: lockedSubdir.path(percentEncoded: false)
        )

        let lockedScan = try await service.scanRoot(id: root.id)
        #expect(lockedScan.status == .completed)
        #expect(lockedScan.inaccessibleCount >= 1)

        let files = try await db.read { conn in
            try IndexedFileRepository.listSummaries(rootID: root.id, on: conn)
        }
        let openRecord = try #require(files.first(where: { $0.file.filename == "open.txt" }))
        let lockedRecord = try #require(files.first(where: { $0.file.filename == "private.txt" }))
        #expect(openRecord.file.status == .active)
        #expect(lockedRecord.file.status == .inaccessible)
    }

    @Test("FolderWatcherService detects file creation via FSEvents and batches owning root")
    func fseventsWatcherDetectsChanges() async throws {
        let (workspace, storagePaths) = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: workspace) }

        let rootDir = workspace.appending(path: "UserFolder", directoryHint: .isDirectory)
        let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
        let service = FolderScanService(database: db, storagePaths: storagePaths)
        let root = try await service.addRoot(at: rootDir)

        actor EventCollector {
            var observed: [Set<UUID>] = []
            func append(_ ids: Set<UUID>) {
                observed.append(ids)
            }
            func allIDs() -> Set<UUID> {
                observed.reduce(into: Set<UUID>()) { $0.formUnion($1) }
            }
        }

        let collector = EventCollector()
        let watcher = FolderWatcherService(
            debounceInterval: .milliseconds(120),
            excludedDirectoryPaths: [storagePaths.databaseDirectory.path(percentEncoded: false)]
        ) { changedRootIDs in
            await collector.append(changedRootIDs)
        }
        defer { watcher.stop() }

        watcher.updateWatchedRoots([root])
        try await Task.sleep(for: .milliseconds(150))

        try Data("new fsevents note".utf8).write(to: rootDir.appending(path: "created.txt"))

        var detected = false
        for _ in 0..<25 {
            let ids = await collector.allIDs()
            if ids.contains(root.id) {
                detected = true
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(detected)
    }

    @Test("FileReconciler preserves trashed status instead of overwriting with missing on rescan")
    func reconcilerPreservesTrashedStatus() async throws {
        let (workspace, storagePaths) = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: workspace) }

        let rootDir = workspace.appending(path: "UserFolder", directoryHint: .isDirectory)
        let trashedFile = rootDir.appending(path: "trashed.txt")
        try Data("to be trashed".utf8).write(to: trashedFile)

        let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
        let service = FolderScanService(database: db, storagePaths: storagePaths)
        let root = try await service.addRoot(at: rootDir)
        _ = try await service.scanRoot(id: root.id)

        let filesBefore = try await db.read { conn in
            try IndexedFileRepository.listFiles(forRootID: root.id, on: conn)
        }
        let target = try #require(filesBefore.first)
        try await db.write { conn in
            try IndexedFileRepository.updateStatus(
                fileID: target.id, status: .trashed, updatedAt: Date(), on: conn)
        }
        try FileManager.default.removeItem(at: trashedFile)

        let rescan = try await service.scanRoot(id: root.id)
        #expect(rescan.deletedCount == 0)

        let reloaded = try await db.read { conn in
            try IndexedFileRepository.find(byID: target.id, on: conn)
        }
        #expect(reloaded?.status == .trashed)
    }

    @Test("Exclusion patterns skip node_modules/globs during scan and prune newly excluded files")
    func exclusionRulesDiscoveryAndPruning() async throws {
        let (workspace, storagePaths) = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: workspace) }

        let rootDir = workspace.appending(path: "UserFolder", directoryHint: .isDirectory)
        let nodeModules = rootDir.appending(path: "node_modules/pkg", directoryHint: .isDirectory)
        let docsDir = rootDir.appending(path: "Docs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: nodeModules, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)

        try Data("package index".utf8).write(to: nodeModules.appending(path: "index.js"))
        try Data("scratch".utf8).write(to: rootDir.appending(path: "draft.tmp"))
        try Data("keep me".utf8).write(to: docsDir.appending(path: "keep.txt"))
        try Data("debug log".utf8).write(to: docsDir.appending(path: "trace.log"))

        let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
        let service = FolderScanService(database: db, storagePaths: storagePaths)
        let root = try await service.addRoot(at: rootDir)

        // Default exclusions skip node_modules and *.tmp during initial discovery.
        let scan1 = try await service.scanRoot(id: root.id)
        #expect(scan1.discoveredCount == 2)

        let preview = FolderScanService.previewExcludedPathCount(
            rootPath: root.path,
            patterns: root.exclusionPatterns + ["*.log"]
        )
        #expect(preview >= 3)

        let detailedPreview = FolderScanService.previewExcludedPaths(
            rootPath: root.path,
            patterns: root.exclusionPatterns + ["*.log"],
            sampleLimit: 4
        )
        #expect(detailedPreview.matchedCount == preview)
        #expect(!detailedPreview.sampleRelativePaths.isEmpty)
        #expect(detailedPreview.sampleRelativePaths.count <= 4)

        // Updating exclusions prunes trace.log immediately from files & FTS.
        let update = try await service.updateExclusionPatterns(
            rootID: root.id,
            patterns: root.exclusionPatterns + ["*.log"]
        )
        #expect(update.prunedCount == 1)
        #expect(update.root.exclusionPatterns.contains("*.log"))

        let remaining = try await db.read { conn in
            try IndexedFileRepository.listFiles(forRootID: root.id, on: conn)
        }
        #expect(remaining.map(\.filename) == ["keep.txt"])
    }
}
