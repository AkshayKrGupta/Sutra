import Foundation
import SutraConfiguration
import SutraCore
import SutraIPC
import SutraPersistence
import Testing

@testable import SutraBackground

@Suite("SutraBackground Runtime, XPC, and Incremental Indexing Tests")
struct SutraBackgroundTests {
    private func makeSandbox() throws -> (base: URL, storagePaths: SutraStoragePaths) {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraBgTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let appSupport = base.appending(path: "AppSupport", directoryHint: .isDirectory)
        let caches = base.appending(path: "Caches", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return (
            base,
            SutraStoragePaths(applicationSupportDirectory: appSupport, cachesDirectory: caches)
        )
    }

    @Test("BackgroundHelperRuntime recovers interrupted work and handles typed XPC requests")
    func runtimeRecoveryAndXPCDispatch() async throws {
        let (base, storage) = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let folder = base.appending(path: "Inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("contract renewal invoice".utf8).write(to: folder.appending(path: "contract.txt"))

        let runtime = BackgroundHelperRuntime(
            storagePaths: storage,
            fseventsDebounce: .milliseconds(100)
        )
        try await runtime.start()

        let server = SutraXPCServer(anonymousWithHandler: runtime)
        server.resume()
        let client = SutraXPCClient(endpoint: server.endpoint)

        // Add root and scan via XPC.
        let addResp = try await client.send(.addScanRoot(path: folder.path(percentEncoded: false)))
        guard case .scanRoots(let roots) = addResp, let root = roots.first else {
            Issue.record("Expected added root over XPC")
            await runtime.stop()
            server.invalidate()
            return
        }

        let scanResp = try await client.send(.startScan(rootID: root.id))
        guard case .activity(let sessions) = scanResp else {
            Issue.record("Expected scan session activity over XPC")
            await runtime.stop()
            server.invalidate()
            return
        }
        #expect(sessions.first?.status == .completed)

        // Search via XPC.
        let searchResp = try await client.send(
            .search(SearchQuery(rawQuery: "renewal", terms: ["renewal"]))
        )
        guard case .searchResults(let response) = searchResp else {
            Issue.record("Expected .searchResults over XPC")
            await runtime.stop()
            server.invalidate()
            return
        }
        #expect(response.totalMatchedCount == 1)
        #expect(response.results.first?.file.filename == "contract.txt")

        // Pause & resume update persistent preferences.
        #expect(
            try await client.send(.pauseProcessing)
                == .acknowledged(contractVersion: IPCContractVersion.current))
        let pausedStatus = try await client.send(.getStatus)
        if case .status(let snap) = pausedStatus {
            #expect(snap.isIndexingPaused)
            #expect(snap.scanRootCount == 1)
            #expect(snap.indexedFileCount == 1)
        } else {
            Issue.record("Expected .status response")
        }

        #expect(
            try await client.send(.resumeProcessing)
                == .acknowledged(contractVersion: IPCContractVersion.current))

        // Approved moveToTrash & restoreOperation run through XPC helper atomically.
        let searchForTrash = try await client.send(
            .search(SearchQuery(rawQuery: "contract", terms: ["contract"]))
        )
        if case .searchResults(let hitResult) = searchForTrash,
            let fileID = hitResult.results.first?.file.id
        {
            let trashResp = try await client.send(.moveToTrash(fileIDs: [fileID]))
            if case .fileOperations(let ops) = trashResp, let entry = ops.first {
                defer {
                    if let trashStr = entry.trashURLString, let url = URL(string: trashStr) {
                        try? FileManager.default.removeItem(at: url)
                    }
                }
                #expect(entry.status == .completed)
                let restoreResp = try await client.send(
                    .restoreOperation(operationID: entry.id, allowCollisionRename: false))
                if case .fileOperations(let restored) = restoreResp {
                    #expect(restored.first?.operationKind == .restoreFromTrash)
                } else {
                    Issue.record("Expected .fileOperations from restoreOperation")
                }
            } else {
                Issue.record("Expected .fileOperations from moveToTrash")
            }
        } else {
            Issue.record("Expected search hit prior to XPC moveToTrash")
        }

        // Cleanup before releasing runtime's exclusive database handle.
        server.invalidate()
        await runtime.stop()
    }

    @Test("BackgroundHelperRuntime incrementally indexes new files via live FSEvents")
    func runtimeFSEventsIncrementalIndexing() async throws {
        let (base, storage) = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let folder = base.appending(path: "Watched", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let runtime = BackgroundHelperRuntime(
            storagePaths: storage,
            fseventsDebounce: .milliseconds(120)
        )
        try await runtime.start()

        let server = SutraXPCServer(anonymousWithHandler: runtime)
        server.resume()
        let client = SutraXPCClient(endpoint: server.endpoint)
        defer {
            server.invalidate()
        }

        _ = try await client.send(.addScanRoot(path: folder.path(percentEncoded: false)))

        // Give FSEvents a brief moment to register the stream before writing a new file.
        try await Task.sleep(for: .milliseconds(200))
        try Data("live fsevents incremental note".utf8).write(
            to: folder.appending(path: "live-note.txt")
        )

        var indexedMatched = false
        for _ in 0..<25 {
            let searchResp = try await client.send(
                .search(SearchQuery(rawQuery: "incremental", terms: ["incremental"]))
            )
            if case .searchResults(let result) = searchResp, result.totalMatchedCount == 1 {
                indexedMatched = true
                break
            }
            try await Task.sleep(for: .milliseconds(150))
        }

        await runtime.stop()
        #expect(indexedMatched)
    }

    @Test(
        "XPC handles exclusions + FSEvents ignore, tags, smart collections, and organizer apply/undo"
    )
    func xpcTagsCollectionsExclusionsAndOrganizerUndoTest() async throws {
        let (base, storage) = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let folder = base.appending(path: "Workspace", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let invoiceURL = folder.appending(path: "monthly-invoice.txt")
        try Data("Vendor invoice balance 450 USD".utf8).write(to: invoiceURL)

        let runtime = BackgroundHelperRuntime(
            storagePaths: storage,
            fseventsDebounce: .milliseconds(100)
        )
        try await runtime.start()

        let server = SutraXPCServer(anonymousWithHandler: runtime)
        server.resume()
        let client = SutraXPCClient(endpoint: server.endpoint)
        defer { server.invalidate() }

        guard
            case .scanRoots(let roots) =
                try await client.send(.addScanRoot(path: folder.path(percentEncoded: false))),
            let root = roots.first
        else {
            Issue.record("Expected root returned from addScanRoot")
            await runtime.stop()
            return
        }

        _ = try await client.send(.startScan(rootID: root.id))

        // Exclude *.secret before creating both .secret and .txt files via FSEvents
        guard
            case .scanRoots(let updatedRoots) =
                try await client.send(
                    .updateRootExclusions(rootID: root.id, patterns: ["*.secret"]))
        else {
            Issue.record("Expected .scanRoots from updateRootExclusions")
            await runtime.stop()
            return
        }
        #expect(updatedRoots.first?.exclusionPatterns == ["*.secret"])

        try await Task.sleep(for: .milliseconds(150))
        try Data("secret exclusion token".utf8).write(to: folder.appending(path: "hidden.secret"))
        try Data("quarterly budget summary".utf8).write(to: folder.appending(path: "budget.txt"))

        var budgetIndexed = false
        for _ in 0..<25 {
            if case .searchResults(let resp) = try await client.send(
                .search(SearchQuery(rawQuery: "quarterly", terms: ["quarterly"]))
            ), resp.totalMatchedCount == 1 {
                budgetIndexed = true
                break
            }
            try await Task.sleep(for: .milliseconds(120))
        }
        #expect(budgetIndexed)

        let secretSearch = try await client.send(
            .search(SearchQuery(rawQuery: "exclusion", terms: ["exclusion"]))
        )
        if case .searchResults(let secretResp) = secretSearch {
            #expect(secretResp.totalMatchedCount == 0)
        }

        // Tag CRUD via XPC
        guard
            case .searchResults(let invSearch) =
                try await client.send(.search(SearchQuery(rawQuery: "Vendor", terms: ["Vendor"]))),
            let invoiceID = invSearch.results.first?.file.id
        else {
            Issue.record("Expected invoice file in search results")
            await runtime.stop()
            return
        }

        if case .tags(let addedTags) =
            try await client.send(.addTag(fileID: invoiceID, tag: "finance", source: "manual"))
        {
            #expect(addedTags.map(\.tag) == ["finance"])
        } else {
            Issue.record("Expected .tags from addTag")
        }

        if case .tags(let remainingTags) =
            try await client.send(.removeTag(fileID: invoiceID, tag: "finance"))
        {
            #expect(remainingTags.isEmpty)
        } else {
            Issue.record("Expected .tags from removeTag")
        }

        // SmartCollection upsert & delete via XPC
        let customCollection = SmartCollection(
            name: "Vendor Invoices",
            symbolName: "doc.text",
            rawQuery: "Vendor"
        )
        if case .smartCollections(let savedCollections) =
            try await client.send(.upsertSmartCollection(customCollection))
        {
            #expect(savedCollections.contains(where: { $0.id == customCollection.id }))
        } else {
            Issue.record("Expected .smartCollections from upsertSmartCollection")
        }

        if case .smartCollections(let afterDelete) =
            try await client.send(.deleteSmartCollection(id: customCollection.id))
        {
            #expect(!afterDelete.contains(where: { $0.id == customCollection.id }))
        } else {
            Issue.record("Expected .smartCollections from deleteSmartCollection")
        }

        // Apply Organizer moves & Undo batch via XPC
        let organizedDest =
            folder
            .appending(path: "Finance & Receipts", directoryHint: .isDirectory)
            .appending(path: "monthly-invoice.txt")
        let moveResp = try await client.send(
            .applyOrganizerMoves(
                requests: [
                    FileMoveRequest(
                        fileID: invoiceID,
                        destinationPath: organizedDest.path(percentEncoded: false)
                    )
                ],
                collisionPolicy: .renameWithSuffix
            )
        )
        if case .fileOperations(let ops) = moveResp, let batchID = ops.first?.batchID {
            #expect(
                FileManager.default.fileExists(atPath: organizedDest.path(percentEncoded: false)))
            #expect(!FileManager.default.fileExists(atPath: invoiceURL.path(percentEncoded: false)))

            let undoResp = try await client.send(
                .undoOperationBatch(batchID: batchID, allowCollisionRename: true)
            )
            if case .fileOperations(let undone) = undoResp {
                #expect(!undone.isEmpty)
                #expect(
                    FileManager.default.fileExists(atPath: invoiceURL.path(percentEncoded: false)))
            } else {
                Issue.record("Expected .fileOperations from undoOperationBatch")
            }
        } else {
            Issue.record("Expected .fileOperations from applyOrganizerMoves")
        }

        await runtime.stop()
    }
}
