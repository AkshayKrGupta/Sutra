import AppKit
import CoreText
import Foundation
import PDFKit
import SutraAuthentication
import SutraFileOperations
import SutraFileSystem
import SutraIPC
import SutraIntelligence
import SutraPersistence
import SutraProcessing
import SutraSimilarity
import Testing

@testable import Sutra
@testable import SutraConfiguration
@testable import SutraCore

@Suite("Sutra App Shell and Store Tests")
struct SutraAppTests {
    @Test("Sidebar sections include core MVP surfaces")
    func sidebarSections() {
        let titles = MainSidebarSection.allCases.map(\.rawValue)
        #expect(
            titles == [
                "Overview",
                "Search",
                "Ask My Files",
                "Organizer",
                "Duplicates",
                "Locations",
                "Activity",
                "Settings",
            ]
        )
    }

    @Test("App store adds and scans a selected folder and loads stored metadata")
    @MainActor
    func storeFolderScanAndRemoval() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraAppStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try Data("invoice payment verification".utf8).write(
            to: folder.appending(path: "invoice.txt"))

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let store = SutraAppStore(storagePaths: storage)
        await store.addAndScanFolder(at: folder)

        #expect(store.errorMessage == nil)
        #expect(store.roots.count == 1)
        #expect(store.activeFileCount == 1)
        #expect(store.extractedContentCount == 1)
        #expect(store.completedJobCount == 1)
        #expect(store.files.first?.file.filename == "invoice.txt")
        #expect(store.recentSessions.first?.status == .completed)

        store.searchQueryText = "verification type:txt"
        await store.runSearch()
        #expect(store.errorMessage == nil)
        #expect(store.searchResponse?.totalMatchedCount == 1)
        #expect(store.searchResponse?.results.first?.file.filename == "invoice.txt")

        await store.loadInspection(for: store.files.first?.id)
        #expect(store.selectedInspection?.content?.fullText == "invoice payment verification")

        if let rootID = store.roots.first?.id {
            await store.removeRoot(id: rootID)
        }
        #expect(store.roots.isEmpty)
        #expect(store.activeFileCount == 0)
    }

    @Test("Overlay state switches modes, navigates selection, and hands off to main Search view")
    @MainActor
    func overlayModesSelectionAndHandoff() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraOverlayTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Docs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try Data("alpha receipt".utf8).write(to: folder.appending(path: "alpha.txt"))
        try Data("beta receipt".utf8).write(to: folder.appending(path: "beta.txt"))

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let store = SutraAppStore(storagePaths: storage)
        await store.addAndScanFolder(at: folder)

        // Shortcut and appearance preferences persist via store.
        store.updateSearchShortcut(.optionSpace)
        store.updateAppearanceMode(.dark)
        let reloadedStore = SutraAppStore(storagePaths: storage)
        #expect(reloadedStore.preferences.searchShortcut == .optionSpace)
        #expect(reloadedStore.preferences.appearanceMode == .dark)

        store.cycleAppearanceMode()
        #expect(store.preferences.appearanceMode == .system)

        let overlayState = SearchOverlayState()
        #expect(overlayState.mode == .fileSearch)

        overlayState.queryText = "? why is it missing"
        #expect(overlayState.mode == .askMode)

        overlayState.queryText = ">settings"
        #expect(overlayState.mode == .commandMode)
        #expect(overlayState.filteredCommands.first?.kind == .openSettings)

        overlayState.queryText = "receipt"
        await overlayState.performSearch(storagePaths: storage)
        #expect(overlayState.results.count == 2)
        #expect(overlayState.selectedResultIndex == 0)

        overlayState.moveSelectionDown()
        #expect(overlayState.selectedResultIndex == 1)
        overlayState.moveSelectionDown()
        #expect(overlayState.selectedResultIndex == 1)
        overlayState.moveSelectionUp()
        #expect(overlayState.selectedResultIndex == 0)

        let selectedID = overlayState.selectedResult?.file.id
        await store.handoffOverlaySearchToMainWindow(query: "receipt", selectedFileID: selectedID)
        #expect(store.requestedSidebarSection == .search)
        #expect(store.searchQueryText == "receipt")
        #expect(store.selectedInspection?.summary.id == selectedID)

        // Missing file actions report actionable errors instead of failing silently.
        let missingPath = folder.appending(path: "deleted.pdf").path(percentEncoded: false)
        let openError = store.openFile(path: missingPath)
        #expect(openError?.code == .indexUnavailable)
        #expect(store.errorMessage?.contains("deleted.pdf") == true)

        let revealError = store.revealInFinder(path: missingPath)
        #expect(revealError?.code == .indexUnavailable)

        // Onboarding completion & skip persist without blocking relaunch.
        store.completeOnboarding()
        let relaunched = SutraAppStore(storagePaths: storage)
        await relaunched.bootstrap()
        #expect(relaunched.onboardingState.hasCompletedOnboarding)
        #expect(!relaunched.isOnboardingPresented)
    }

    @Test("App store routes mutations through XPC when a helper server is reachable")
    @MainActor
    func storeRoutesViaXPCWhenHelperAvailable() async throws {
        actor RecordingHelperHandler: IPCRequestHandling {
            let storage: SutraStoragePaths
            let db: SutraDatabase
            private(set) var recordedRequests: [IPCRequest] = []

            init(storage: SutraStoragePaths) throws {
                self.storage = storage
                self.db = try SutraDatabase(
                    databaseURL: storage.databaseFileURL, mode: .readWrite)
            }

            func handle(_ request: IPCRequest) async -> IPCResponse {
                recordedRequests.append(request)
                do {
                    switch request {
                    case .getStatus:
                        let snapshot = try await db.read { conn in
                            try IndexDiagnosticsRepository.fetchSnapshot(on: conn)
                        }
                        return .status(
                            RuntimeStatusSnapshot(
                                helperState: .running,
                                databasePath: storage.databaseFileURL.path(percentEncoded: false),
                                scanRootCount: snapshot.scanRootCount,
                                indexedFileCount: snapshot.activeFileCount
                            )
                        )
                    case .addScanRoot(let path):
                        let scanner = FolderScanService(database: db, storagePaths: storage)
                        let root = try await scanner.addRoot(
                            at: URL(fileURLWithPath: path, isDirectory: true))
                        return .scanRoots([root])
                    case .startScan(let maybeRootID):
                        let scanner = FolderScanService(database: db, storagePaths: storage)
                        let session = try await scanner.scanRoot(
                            id: try #require(maybeRootID),
                            triggerKind: .manual
                        )
                        _ = try await ExtractionJobWorker(database: db).processPendingJobs()
                        return .activity([session])
                    case .pauseProcessing, .resumeProcessing:
                        return .acknowledged(contractVersion: IPCContractVersion.current)
                    default:
                        return .failure(code: .unsupportedOperation, message: "Unsupported")
                    }
                } catch {
                    return .failure(code: .internalFailure, message: error.localizedDescription)
                }
            }
        }

        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraAppXPCTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Docs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try Data("helper mediated invoice".utf8).write(to: folder.appending(path: "invoice.txt"))

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let handler = try RecordingHelperHandler(storage: storage)
        let server = SutraXPCServer(anonymousWithHandler: handler)
        server.resume()
        defer { server.invalidate() }

        let controller = BackgroundHelperController(
            client: SutraXPCClient(endpoint: server.endpoint)
        )
        let store = SutraAppStore(storagePaths: storage, helperController: controller)
        await store.refreshHelperStatus()
        #expect(store.helperStatus.state == .running)

        await store.addAndScanFolder(at: folder)
        #expect(store.errorMessage == nil)
        #expect(store.roots.count == 1)
        #expect(store.activeFileCount == 1)

        await store.setIndexingPaused(true)
        #expect(store.preferences.isIndexingPaused)
        await store.setIndexingPaused(false)
        #expect(!store.preferences.isIndexingPaused)

        let requests = await handler.recordedRequests
        #expect(requests.contains(.addScanRoot(path: folder.path(percentEncoded: false))))
        #expect(requests.contains(.pauseProcessing))
        #expect(requests.contains(.resumeProcessing))
    }

    @Test(
        "App store M6 coordinates duplicates, safe Trash/Restore, organizer proposals, and App Lock"
    )
    @MainActor
    func storeM6DuplicatesOrganizerAndAppLock() async throws {
        struct MockLockEvaluator: LocalAuthenticationEvaluating {
            func evaluateDeviceOwnerAuthentication(localizedReason: String) async throws {}
        }

        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraAppM6Tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Workspace", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let copy1 = folder.appending(path: "receipt-1.txt")
        let copy2 = folder.appending(path: "receipt-2.txt")
        try Data("duplicate receipt bytes".utf8).write(to: copy1)
        try Data("duplicate receipt bytes".utf8).write(to: copy2)

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let store = SutraAppStore(
            storagePaths: storage,
            lockService: AppLockService(evaluator: MockLockEvaluator())
        )
        await store.addAndScanFolder(at: folder)

        // Exact duplicates + non-keep selection
        await store.analyzeDuplicates()
        #expect(store.duplicateReport?.exactGroups.count == 1)
        store.selectNonKeepExactDuplicates()
        #expect(store.selectedDuplicateFileIDs.count == 1)

        // Move selected duplicate to Trash, then verify collision-safe restore prompt + restore
        await store.moveSelectedDuplicatesToTrash()
        #expect(store.operationJournal.count == 1)
        #expect(store.activeFileCount == 1)
        #expect(store.statusMessage?.contains("Trash") == true)

        if let trashedEntry = store.operationJournal.first {
            defer {
                if let trashStr = trashedEntry.trashURLString, let url = URL(string: trashStr) {
                    try? FileManager.default.removeItem(at: url)
                }
            }
            // Place a replacement file at original path to trigger conflict prompt cleanly
            let replacementURL = URL(fileURLWithPath: trashedEntry.sourcePath)
            try Data("new file at original path".utf8).write(to: replacementURL)
            await store.restoreJournalEntry(trashedEntry)
            #expect(store.restoreConflictEntry?.id == trashedEntry.id)

            // Confirming Restore Copy renames without overwriting replacement
            await store.restoreJournalEntry(trashedEntry, allowCollisionRename: true)
            #expect(store.restoreConflictEntry == nil)
            #expect(store.activeFileCount == 2)
            #expect(store.statusMessage?.contains("Restored") == true)
        }

        // Organizer proposal
        await store.analyzeOrganizerFolder()
        #expect(store.organizerProposal?.totalFiles == 2)
        #expect(
            store.organizerProposal?.suggestedCategories.contains {
                $0.category == "Finance & Receipts"
            } == true
        )

        // Optional App Lock lock/unlock lifecycle
        store.setAppLockEnabled(true)
        store.lockApp()
        #expect(store.isAppLocked)
        await store.unlockApp()
        #expect(!store.isAppLocked)
    }

    @Test(
        "UX polish supports drag-and-drop folders, auto-lock triggers, drill-down search, and async thumbnails"
    )
    @MainActor
    func uxPolishFlowsAndThumbnails() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraUXPolishTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let dropFolder = base.appending(path: "DroppedFolder", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dropFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let looseFile = base.appending(path: "not-a-folder.txt")
        try Data("plain text".utf8).write(to: looseFile)

        // Generate a real 64x48 PNG inside the dropped folder to exercise async thumbnail loading.
        let imageURL = dropFolder.appending(path: "sample.png")
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 64,
            pixelsHigh: 48,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        let pngData = try #require(rep?.representation(using: .png, properties: [:]))
        try pngData.write(to: imageURL)

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let store = SutraAppStore(storagePaths: storage)

        // Non-directory drops report an actionable error without adding a root.
        await store.handleDroppedFolderURLs([looseFile])
        #expect(store.errorMessage?.contains("Only folders") == true)
        #expect(store.roots.isEmpty)

        // Dropping a valid folder adds, scans, and clears the error.
        await store.handleDroppedFolderURLs([dropFolder])
        #expect(store.errorMessage == nil)
        #expect(store.roots.count == 1)
        #expect(store.activeFileCount == 1)

        // Async thumbnail loader produces downsampled CGImage and pixel dimensions.
        let indexedImage = try #require(store.files.first?.file)
        let loadedThumb = await SutraThumbnailLoader.shared.thumbnail(
            for: indexedImage, maxPixelSize: 64)
        #expect(loadedThumb?.formattedResolution == "64 × 48")

        // Organizer -> Search drill-down sets search query & target sidebar section.
        store.openSearch(query: "type:png")
        #expect(store.searchQueryText == "type:png")
        #expect(store.requestedSidebarSection == .search)

        // Auto-lock triggers respect user selection.
        store.setAppLockEnabled(true)
        store.isAppLocked = false
        store.setAutoLockTrigger(.onResignActive)
        store.handleAppDidResignActive()
        #expect(store.isAppLocked)

        store.isAppLocked = false
        store.setAutoLockTrigger(.onSystemSleep)
        store.handleAppDidResignActive()
        #expect(!store.isAppLocked)
        store.handleSystemWillSleep()
        #expect(store.isAppLocked)

        // Add additional files to test incremental pagination and clean index reset.
        try Data("alpha".utf8).write(to: dropFolder.appending(path: "a.txt"))
        try Data("beta".utf8).write(to: dropFolder.appending(path: "b.txt"))
        await store.scanAllRoots()
        #expect(store.activeFileCount == 3)

        await store.reloadFiles(pageSize: 2)
        #expect(store.files.count == 2)
        #expect(store.hasMoreFiles)
        await store.loadMoreFiles(pageSize: 2)
        #expect(store.files.count == 3)
        #expect(!store.hasMoreFiles)

        await store.resetLocalIndex(includePreferences: false)
        #expect(store.activeFileCount == 0)
        #expect(store.roots.isEmpty)
        #expect(!store.hasMoreFiles)
        #expect(
            FileManager.default.fileExists(
                atPath: dropFolder.appending(path: "a.txt").path(percentEncoded: false))
        )
    }

    @Test(
        "App store delegates folder picking, workspace actions, and helper control through protocol seams"
    )
    @MainActor
    func coordinatorProtocolSeamsUnitTest() async throws {
        @MainActor
        final class MockFolderPicker: FolderPickerServicing {
            var nextURL: URL?
            private(set) var prompts: [String] = []
            func chooseDirectory(prompt: String, message: String, directoryURL: URL?) -> URL? {
                prompts.append(prompt)
                return nextURL
            }
        }

        @MainActor
        final class MockWorkspaceActions: WorkspaceFileActionServicing {
            var existingPaths: Set<String> = []
            var openResult = true
            private(set) var openedURLs: [URL] = []
            private(set) var revealedURLs: [URL] = []
            private(set) var copiedStrings: [String] = []

            func fileExists(atPath path: String) -> Bool {
                existingPaths.contains(path)
            }
            func openFile(at url: URL) -> Bool {
                openedURLs.append(url)
                return openResult
            }
            func revealInFinder(urls: [URL]) {
                revealedURLs.append(contentsOf: urls)
            }
            func copyToClipboard(_ string: String) {
                copiedStrings.append(string)
            }
        }

        struct MockHelperController: BackgroundHelperControlling {
            let client: SutraXPCClient
            let status: HelperStatusDetail

            func currentStatus() async -> HelperStatusDetail { status }
            func setEnabled(_ enabled: Bool) async throws -> HelperStatusDetail {
                HelperStatusDetail(
                    state: enabled ? .enabled : .unavailable,
                    requiresSystemSettingsApproval: false,
                    statusSummary: enabled ? "Enabled" : "Disabled"
                )
            }
            @MainActor func openLoginItemsSettings() {}
        }

        let base = FileManager.default.temporaryDirectory
            .appending(
                path: "SutraCoordinatorSeams-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Sample", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let fileURL = folder.appending(path: "note.txt")
        try Data("protocol seam verification".utf8).write(to: fileURL)

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let picker = MockFolderPicker()
        picker.nextURL = folder
        let workspace = MockWorkspaceActions()
        workspace.existingPaths.insert(fileURL.path(percentEncoded: false))
        let helper = MockHelperController(
            client: SutraXPCClient(machServiceName: "dev.sutra.test.unavailable"),
            status: HelperStatusDetail(
                state: .unavailable,
                requiresSystemSettingsApproval: false,
                statusSummary: "Mock unavailable"
            )
        )

        let store = SutraAppStore(
            storagePaths: storage,
            helperController: helper,
            folderPicker: picker,
            workspaceActions: workspace
        )

        await store.chooseAndAddFolder()
        #expect(picker.prompts == ["Choose Folder"])
        #expect(store.roots.count == 1)
        #expect(store.activeFileCount == 1)

        let filePath = fileURL.path(percentEncoded: false)
        #expect(store.openFile(path: filePath) == nil)
        #expect(workspace.openedURLs == [fileURL])
        #expect(store.revealInFinder(path: filePath) == nil)
        #expect(workspace.revealedURLs == [fileURL])
        store.copyPathToClipboard(filePath)
        #expect(workspace.copiedStrings == [filePath])

        await store.setBackgroundHelperEnabled(true)
        #expect(store.helperStatus.state == .enabled)
        #expect(store.preferences.isBackgroundHelperEnabled)
    }

    @Test("SnippetHighlightFormatting parses bracket highlights and page text matches")
    func snippetHighlightFormattingTest() {
        let segments = SnippetHighlightFormatting.parseBracketSegments(
            "Quarterly [tax] summary and [invoice] 2026 [unclosed"
        )
        #expect(segments.filter(\.isHighlighted).map(\.text) == ["tax", "invoice"])
        #expect(segments.map(\.text).joined() == "Quarterly tax summary and invoice 2026 [unclosed")

        let snippetAttr = SnippetHighlightFormatting.attributedSnippet(from: "Hello [world]!")
        #expect(String(snippetAttr.characters) == "Hello world!")

        let pageAttr = SnippetHighlightFormatting.attributedPageText(
            "Invoice alpha and Beta contract",
            highlightingTerms: ["invoice", "beta"]
        )
        #expect(String(pageAttr.characters) == "Invoice alpha and Beta contract")
    }

    @Test("App store supports tags, Smart Collections, sort order, and NL query interpretation")
    @MainActor
    func m9TagsCollectionsAndSearchTest() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraM9App-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Docs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let alphaURL = folder.appending(path: "alpha.txt")
        let betaURL = folder.appending(path: "beta.txt")
        try Data("alpha quarterly budget report".utf8).write(to: alphaURL)
        try Data("beta invoice receipt summary extended details".utf8).write(to: betaURL)

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let store = SutraAppStore(
            storagePaths: storage,
            helperController: BackgroundHelperController(
                client: SutraXPCClient(machServiceName: "dev.sutra.test.unavailable")
            )
        )

        await store.addAndScanFolder(at: folder)
        #expect(store.activeFileCount == 2)
        #expect(!store.smartCollections.isEmpty)

        guard let alphaID = store.files.first(where: { $0.file.filename == "alpha.txt" })?.id else {
            Issue.record("Expected alpha.txt in loaded files")
            return
        }

        await store.addTag("finance", toFileIDs: [alphaID])
        await store.loadInspection(for: alphaID)
        #expect(store.selectedInspection?.tags.map(\.tag) == ["finance"])
        #expect(store.operatorChips.contains(where: { $0.label == "tag:finance" }))

        await store.saveSmartCollection(name: "Finance Txt", rawQuery: "tag:finance", rootID: nil)
        guard let saved = store.smartCollections.first(where: { $0.name == "Finance Txt" }) else {
            Issue.record("Expected saved Smart Collection")
            return
        }

        await store.openSmartCollection(saved)
        #expect(store.activeSmartCollectionID == saved.id)
        #expect(store.searchResponse?.results.map(\.file.filename) == ["alpha.txt"])

        store.selectedRootFilterID = nil
        store.searchQueryText = "type:txt"
        store.selectedSortOrder = .sizeDescending
        await store.runSearch()
        #expect(store.searchResponse?.results.first?.file.filename == "beta.txt")

        store.searchQueryText = "pdf files from last 7 days about invoice"
        await store.interpretSearchQuery()
        #expect(store.interpretedQuery != nil)
        #expect(store.searchQueryText.contains("type:pdf"))

        await store.removeTag("finance", fromFileID: alphaID)
        #expect(store.selectedInspection?.tags.isEmpty == true)

        await store.deleteSmartCollection(id: saved.id)
        #expect(!store.smartCollections.contains(where: { $0.id == saved.id }))
    }

    @Test("SearchOverlayState v2 supports inline inspection, dynamic chips, and expanded commands")
    @MainActor
    func searchOverlayV2StateTest() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraOverlayV2-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Notes", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try Data("quarterly budget receipt for macbook".utf8)
            .write(to: folder.appending(path: "budget.txt"))

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let store = SutraAppStore(
            storagePaths: storage,
            helperController: BackgroundHelperController(
                client: SutraXPCClient(machServiceName: "dev.sutra.test.unavailable")
            )
        )
        await store.addAndScanFolder(at: folder)
        if let fileID = store.files.first?.id {
            await store.addTag("receipt", toFileIDs: [fileID])
        }

        let overlay = SearchOverlayState()
        overlay.refreshDynamicMetadata(
            storagePaths: storage,
            isIndexingPaused: false,
            isAppLockEnabled: true
        )
        try await Task.sleep(for: .milliseconds(120))

        #expect(overlay.operatorChips.contains(where: { $0.label == "in:Notes" }))
        #expect(overlay.operatorChips.contains(where: { $0.label == "tag:receipt" }))

        overlay.queryText = ">pause"
        #expect(overlay.filteredCommands.contains(where: { $0.kind == .pauseIndexing }))
        overlay.queryText = ">lock"
        #expect(overlay.filteredCommands.contains(where: { $0.kind == .lockApp }))
        overlay.queryText = ">scan notes"
        #expect(
            overlay.filteredCommands.contains(where: {
                if case .scanRoot = $0.kind { return true }
                return false
            })
        )

        overlay.queryText = "budget"
        overlay.isInspectorPresented = true
        await overlay.performSearch(storagePaths: storage)
        #expect(overlay.results.count == 1)
        #expect(overlay.selectedInspection?.tags.map(\.tag) == ["receipt"])
        #expect(overlay.selectedInspection?.pages.isEmpty == false)
    }

    @Test("App store supports root metrics, exclusion updates, Organizer apply, and batch undo")
    @MainActor
    func m10ExclusionsAndOrganizerApplyUndoTest() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraM10App-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let receiptURL = folder.appending(path: "invoice-q1.txt")
        let scratchURL = folder.appending(path: "debug.log")
        try Data("invoice payment receipt".utf8).write(to: receiptURL)
        try Data("debug trace entry".utf8).write(to: scratchURL)

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let store = SutraAppStore(
            storagePaths: storage,
            helperController: BackgroundHelperController(
                client: SutraXPCClient(machServiceName: "dev.sutra.test.unavailable")
            )
        )
        await store.addAndScanFolder(at: folder)
        let root = try #require(store.roots.first)

        // Per-root metrics reflect 2 active files and coverage
        let metrics = try #require(store.rootMetricsByID[root.id])
        #expect(metrics.activeFileCount == 2)
        #expect(metrics.coveragePercent == 100)

        // Adding *.log exclusion prunes debug.log immediately
        await store.updateExclusionPatterns(
            rootID: root.id, patterns: root.exclusionPatterns + ["*.log"])
        #expect(store.activeFileCount == 1)

        // Organizer analysis, custom destination folder name, apply, and batch undo
        await store.analyzeOrganizerFolder(rootID: root.id)
        let move = try #require(store.organizerProposal?.proposedMoves.first)
        store.maintenance.customOrganizerCategoryNames[move.proposedCategory] = "Taxes 2026"
        store.maintenance.toggleOrganizerMoveSelection(fileID: move.fileID)

        await store.applySelectedOrganizerMoves(collisionPolicy: .renameWithSuffix)
        #expect(store.maintenance.lastAppliedMoveBatchID != nil)
        #expect(store.maintenance.lastAppliedMoveCount == 1)

        let movedPath = URL(fileURLWithPath: root.path, isDirectory: true)
            .appending(path: "Taxes 2026/\(move.filename)").path(percentEncoded: false)
        #expect(FileManager.default.fileExists(atPath: movedPath))

        await store.undoLastOrganizerMoveBatch()
        #expect(store.maintenance.lastAppliedMoveBatchID == nil)
        #expect(!FileManager.default.fileExists(atPath: movedPath))
        #expect(FileManager.default.fileExists(atPath: move.sourcePath))
    }

    @Test(
        "Onboarding wizard defines 4 steps and IndexingProgressState formats active/paused progress"
    )
    @MainActor
    func m10OnboardingStepsAndIndexingProgressTest() {
        #expect(
            OnboardingView.Step.allCases.map(\.title) == [
                "Welcome & Privacy",
                "Choose Folders",
                "Quick Search Shortcut",
                "Optional AI, Helper & Lock",
            ]
        )

        let activeProgress = IndexingProgressState(
            completedCount: 142,
            totalCount: 380,
            pendingCount: 238,
            isScanning: true,
            isPaused: false
        )
        #expect(activeProgress.isVisible)
        #expect(activeProgress.statusLine == "Preparing 142 / 380 files…")
        #expect(activeProgress.fractionCompleted > 0.37 && activeProgress.fractionCompleted < 0.38)

        let pausedProgress = IndexingProgressState(
            completedCount: 10,
            totalCount: 15,
            pendingCount: 5,
            isScanning: false,
            isPaused: true
        )
        #expect(pausedProgress.statusLine == "Indexing paused • 5 queued")
    }

    @Test(
        "M11 Duplicate keep rules select exact/near copies cleanly, block visuallySimilar, compute metadata diffs, and undo Trash batch"
    )
    @MainActor
    func m11DuplicateKeepRulesMetadataDiffAndTrashUndoTest() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraM11DupApp-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folderA = base.appending(path: "FolderA", directoryHint: .isDirectory)
        let folderB = base.appending(path: "FolderB/Nested", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let oldFileURL = folderA.appending(path: "copy-a.txt")
        let newFileURL = folderB.appending(path: "copy-b.txt")
        let payload = Data("identical-archive-payload-for-m11".utf8)
        try payload.write(to: oldFileURL)
        try payload.write(to: newFileURL)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)],
            ofItemAtPath: oldFileURL.path(percentEncoded: false)
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_100_000)],
            ofItemAtPath: newFileURL.path(percentEncoded: false)
        )

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let store = SutraAppStore(
            storagePaths: storage,
            helperController: BackgroundHelperController(
                client: SutraXPCClient(machServiceName: "dev.sutra.test.unavailable")
            )
        )
        await store.addAndScanFolder(at: base)
        await store.analyzeDuplicates()

        let exactGroup = try #require(store.duplicateReport?.exactGroups.first)
        #expect(exactGroup.items.count == 2)

        // Metadata diff detects differing folder and modified timestamp
        let diff = DuplicateMetadataDiff(items: exactGroup.items, resolutions: [:])
        #expect(diff.hasFolderDiff)
        #expect(diff.hasModifiedDiff)
        #expect(!diff.hasSizeDiff)

        // Keep Newest selects oldFileURL for Trash
        store.maintenance.duplicateKeepRule = .newest
        store.selectNonKeepDuplicates(for: .exactDuplicate)
        let oldID = try #require(
            exactGroup.items.first { $0.file.filename == "copy-a.txt" }?.file.id
        )
        let newID = try #require(
            exactGroup.items.first { $0.file.filename == "copy-b.txt" }?.file.id
        )
        #expect(store.selectedDuplicateFileIDs == [oldID])

        // Visually similar selection must remain blocked (`ADR-014`)
        store.selectedDuplicateFileIDs.removeAll()
        store.selectNonKeepDuplicates(for: .visuallySimilar)
        #expect(store.selectedDuplicateFileIDs.isEmpty)

        // Move non-keep duplicate to Trash -> undo toast state populated -> undo restores it cleanly
        store.selectNonKeepDuplicates(for: .exactDuplicate)
        await store.moveSelectedDuplicatesToTrash()
        #expect(store.maintenance.lastTrashedBatchID != nil)
        #expect(store.maintenance.lastTrashedCount == 1)
        #expect(!FileManager.default.fileExists(atPath: oldFileURL.path(percentEncoded: false)))

        await store.undoLastTrashBatch()
        #expect(store.maintenance.lastTrashedBatchID == nil)
        #expect(store.maintenance.lastTrashedCount == 0)
        #expect(FileManager.default.fileExists(atPath: oldFileURL.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: newFileURL.path(percentEncoded: false)))
        _ = newID
    }

    @Test("SutraThumbnailLoader enforces decoded-byte LRU memory budget")
    func m11ThumbnailLoaderMemoryBudgetTest() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraThumbMem-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let rootID = UUID()
        var files: [IndexedFile] = []
        for idx in 0..<3 {
            let url = base.appending(path: "img-\(idx).png")
            let ctx = CGContext(
                data: nil,
                width: 64,
                height: 64,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.setFillColor(CGColor(red: 0.2 * CGFloat(idx + 1), green: 0.4, blue: 0.6, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            let image = ctx.makeImage()!
            let dest = CGImageDestinationCreateWithURL(
                url as CFURL, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(dest, image, nil)
            CGImageDestinationFinalize(dest)

            files.append(
                IndexedFile(
                    rootID: rootID,
                    identity: FileIdentity(revisionToken: "t:\(idx)"),
                    path: url.path(percentEncoded: false),
                    filename: "img-\(idx).png",
                    fileExtension: "png",
                    uti: "public.png",
                    sizeBytes: 500,
                    createdAt: nil,
                    modifiedAt: nil
                )
            )
        }

        // Each 64x64 RGBA thumbnail (~16,384 bytes) triggers LRU eviction under a 20,000-byte cap.
        let loader = SutraThumbnailLoader(maxEntries: 10, maxMemoryBytes: 20_000)
        for file in files {
            _ = await loader.thumbnail(for: file, maxPixelSize: 64)
        }
        let entries = await loader.currentEntryCount
        let memoryBytes = await loader.currentMemoryBytes
        #expect(entries == 1)
        #expect(memoryBytes <= 20_000)
    }

    @Test(
        "M12 Overlay ? Ask mode retrieves grounded citations, hands off to Ask My Files, and inspects cited page"
    )
    @MainActor
    func m12AskMyFilesAndOverlayAskModeTest() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraM12AskApp-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Handbook", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try Data("Incident escalation contacts: pager rotation on-call SRE lead.".utf8)
            .write(to: folder.appending(path: "escalation.txt"))

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let store = SutraAppStore(
            storagePaths: storage,
            helperController: BackgroundHelperController(
                client: SutraXPCClient(machServiceName: "dev.sutra.test.unavailable")
            )
        )
        await store.addAndScanFolder(at: folder)

        // Overlay `?` mode retrieves grounded answer + citations
        let overlay = SearchOverlayState()
        overlay.queryText = "? who handles incident escalation"
        #expect(overlay.mode == .askMode)
        await overlay.performAsk(storagePaths: storage, isOnDeviceAIEnabled: false)
        let overlayAsk = try #require(overlay.askResponse)
        #expect(!overlayAsk.insufficientEvidence)
        #expect(overlayAsk.citations.first?.filename == "escalation.txt")
        #expect(overlayAsk.citations.first?.pageNumber == 1)

        // Continue handoff populates MainWindow Ask workspace and inspects cited source page
        await store.handoffOverlayAskToMainWindow(
            question: overlay.askQuestionText,
            response: overlayAsk
        )
        #expect(store.requestedSidebarSection == .ask)
        #expect(store.askTurns.count == 1)
        #expect(store.ask.selectedCitation?.filename == "escalation.txt")
        #expect(
            store.ask.selectedCitedInspection?.pages.first?.text.contains("on-call SRE") == true)

        // Direct AskMyFiles submit with empty/unmatched type filter surfaces insufficient evidence
        store.ask.typeFilterText = "pdf"
        store.ask.questionText = "escalation rotation"
        await store.submitAskQuestion()
        #expect(store.askTurns.count == 2)
        #expect(store.askTurns.last?.response.insufficientEvidence == true)
    }

    @Test("Quoted-span highlight styling and PDF page thumbnail renderer mark cited passages")
    func quotedSpanHighlightAndPDFPageThumbnailPreviewTest() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraPDFPreview-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let pageText = "Quarterly tax withholding schedule for Sutra Corp."
        let attributed = SnippetHighlightFormatting.attributedPageText(
            pageText,
            highlightingTerms: ["withholding"],
            quotedSpan: "Quarterly tax withholding schedule…"
        )
        let hasSpanBackground = attributed.runs.contains { $0.backgroundColor != nil }
        #expect(hasSpanBackground)

        let pdfURL = base.appending(path: "tax-schedule.pdf")
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(url: pdfURL as CFURL),
            let pdfContext = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else {
            Issue.record("Failed to initialize CoreGraphics PDF context")
            return
        }
        pdfContext.beginPDFPage(nil)
        let attrLine = NSAttributedString(
            string: pageText,
            attributes: [.font: NSFont.systemFont(ofSize: 16)]
        )
        let ctLine = CTLineCreateWithAttributedString(attrLine)
        pdfContext.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(ctLine, pdfContext)
        pdfContext.endPDFPage()
        pdfContext.closePDF()

        let file = IndexedFile(
            rootID: UUID(),
            identity: FileIdentity(revisionToken: "pdf:1"),
            path: pdfURL.path(percentEncoded: false),
            filename: "tax-schedule.pdf",
            fileExtension: "pdf",
            uti: "com.adobe.pdf",
            sizeBytes: 1024,
            createdAt: nil,
            modifiedAt: nil
        )
        let loader = PDFPageThumbnailLoader(maxEntries: 8)
        let asset = await loader.renderPageThumbnail(
            for: file,
            pageNumber: 1,
            quotedSpan: "Quarterly tax withholding"
        )
        let unwrapped = try #require(asset)
        #expect(unwrapped.pageNumber == 1)
        #expect(unwrapped.pageCount == 1)
        #expect(unwrapped.matchedSelectionCount >= 1)
    }

    @Test("Redacted store diagnostics report and VoiceOver accessibility invariants hold")
    @MainActor
    func diagnosticsReportAndAccessibilityInvariantsTest() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraDiagApp-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "SecretTaxFolder", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try Data("Top secret account balance 554433".utf8).write(
            to: folder.appending(path: "PrivateStatement.txt")
        )

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let store = SutraAppStore(
            storagePaths: storage,
            helperController: BackgroundHelperController(
                client: SutraXPCClient(machServiceName: "dev.sutra.test.unavailable")
            )
        )
        await store.addAndScanFolder(at: folder)

        let report = await store.buildRedactedDiagnosticsReport()
        let jsonData = try DiagnosticsExportService.encodePrettyJSON(report)
        let jsonText = String(decoding: jsonData, as: UTF8.self)
        #expect(report.roots.totalRoots == 1)
        #expect(report.roots.accessibleRoots == 1)
        #expect(report.indexCounts.activeFiles == 1)
        #expect(!jsonText.contains("SecretTaxFolder"))
        #expect(!jsonText.contains("PrivateStatement"))
        #expect(!jsonText.contains("554433"))

        // VoiceOver & navigation metadata invariants
        #expect(
            MainSidebarSection.allCases.allSatisfy {
                !$0.rawValue.isEmpty && !$0.symbolName.isEmpty
            })
        #expect(
            OverlayCommandItem.allCommands.allSatisfy {
                !$0.title.isEmpty && !$0.subtitle.isEmpty && !$0.symbolName.isEmpty
            }
        )
        #expect(
            OverlayFileAction.allCases.allSatisfy {
                !$0.title.isEmpty && !$0.shortcutHint.isEmpty && !$0.symbolName.isEmpty
            }
        )
    }

    @Test(
        "M14 live preparation state tracks running/retry jobs, phases, per-root pending counts, and Ask citation toggle"
    )
    @MainActor
    func m14LiveProgressAndCitationClearTest() async throws {
        // 1. IndexingProgressState phase transitions
        let discovering = IndexingProgressState(
            completedCount: 0,
            totalCount: 0,
            pendingCount: 0,
            isScanning: true,
            isPaused: false,
            activeRootName: "Documents"
        )
        #expect(discovering.phase == .discovering)
        #expect(discovering.isVisible)
        #expect(discovering.detailLine.contains("Documents"))

        let preparing = IndexingProgressState(
            completedCount: 40,
            totalCount: 100,
            pendingCount: 60,
            isScanning: false,
            isPaused: false,
            activeRootName: "Downloads"
        )
        #expect(preparing.phase == .preparing)
        #expect(preparing.isVisible)
        #expect(preparing.statusLine == "Preparing 40 / 100 files…")

        let attention = IndexingProgressState(
            completedCount: 98,
            totalCount: 98,
            pendingCount: 0,
            isScanning: false,
            isPaused: false,
            failedCount: 2
        )
        #expect(attention.phase == .attention)
        #expect(!attention.isVisible)
        #expect(attention.detailLine.contains("2 file(s)"))

        // 2. LocationsCoordinator aggregates queued + running + retryScheduled jobs & active session
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraM14Progress-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Projects", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try Data("project spec notes".utf8).write(to: folder.appending(path: "spec.txt"))

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let store = SutraAppStore(
            storagePaths: storage,
            helperController: BackgroundHelperController(
                client: SutraXPCClient(machServiceName: "dev.sutra.test.unavailable")
            )
        )
        await store.setIndexingPaused(true)
        await store.addAndScanFolder(at: folder)

        // While paused after scan, the extraction job remains pending in SQLite and per-root metrics reflect it.
        let root = try #require(store.roots.first)
        let pendingMetrics = try #require(store.rootMetricsByID[root.id])
        #expect(pendingMetrics.pendingJobCount == 1)
        #expect(pendingMetrics.isPreparing)
        #expect(store.pendingJobCount == 1)
        #expect(store.indexingProgress.phase == .paused)

        // Resuming processes the queued job and clears pending counts.
        await store.setIndexingPaused(false)
        await store.scanAllRoots()
        let readyMetrics = try #require(store.rootMetricsByID[root.id])
        #expect(readyMetrics.pendingJobCount == 0)
        #expect(!readyMetrics.isPreparing)
        #expect(store.indexingProgress.phase == .idle)

        // 3. AskCoordinator citation clear resets split-view selection cleanly.
        store.ask.questionText = "project spec"
        await store.submitAskQuestion()
        #expect(store.ask.selectedCitation != nil)
        store.ask.clearSelectedCitation()
        #expect(store.ask.selectedCitation == nil)
        #expect(store.ask.selectedCitedInspection == nil)

        // 4. Duplicate folder scope tracks root selection and resets when that root is removed.
        store.selectedDuplicatesRootID = root.id
        await store.analyzeDuplicates(rootID: store.selectedDuplicatesRootID)
        #expect(store.duplicateReport != nil)
        await store.removeRoot(id: root.id)
        #expect(store.selectedDuplicatesRootID == nil)
    }
}
