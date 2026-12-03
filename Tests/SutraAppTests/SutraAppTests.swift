import Foundation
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
        #expect(overlayState.mode == .reservedAskMode)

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
}
