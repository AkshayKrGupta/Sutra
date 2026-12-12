import AppKit
import Observation
import SutraConfiguration
import SutraCore
import SwiftUI

/// AppKit `NSPanel` host and keyboard/action coordinator for Sutra's floating search overlay (`ADR-009`, `ADR-010`).
@MainActor
@Observable
final class SearchOverlayController {
    let state = SearchOverlayState()
    var lastHotKeyError: String?

    private var panel: NSPanel?
    private var hostingController: NSHostingController<AnyView>?
    private var resignKeyObserver: Any?
    private var searchTask: Task<Void, Never>?
    private var focusRequestToken: Int = 0

    private weak var store: SutraAppStore?
    private let quickLookService = QuickLookService()
    private var hotKeyManager: GlobalHotKeyManager?
    private let logger = SutraLogger(category: .app)

    func attach(to store: SutraAppStore) {
        guard self.store !== store else { return }
        self.store = store

        let manager = GlobalHotKeyManager { [weak self] in
            self?.toggle()
        }
        self.hotKeyManager = manager
        updateGlobalShortcut(store.preferences.searchShortcut)
    }

    func updateGlobalShortcut(_ shortcut: SearchShortcut?) {
        store?.updateSearchShortcut(shortcut)
        hotKeyManager?.updateShortcut(shortcut)
        lastHotKeyError = hotKeyManager?.lastRegistrationError
        refreshPanelContent()
    }

    func toggle() {
        if let panel, panel.isVisible {
            dismiss()
        } else {
            show()
        }
    }

    func show() {
        // Respect App Lock: never reveal indexed search overlay while locked.
        if let store, store.isAppLocked {
            bringMainWindowToFront()
            return
        }
        state.resetTransientUI()
        state.refreshDynamicMetadata(
            storagePaths: store?.storagePaths ?? .standard(),
            isIndexingPaused: store?.preferences.isIndexingPaused ?? false,
            isAppLockEnabled: store?.preferences.isAppLockEnabled ?? false
        )
        let panel = ensurePanel()
        focusRequestToken += 1
        refreshPanelContent()
        centerOnActiveScreen(panel)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        logger.info("Displayed floating search overlay")
    }

    func dismiss() {
        quickLookService.dismiss()
        state.resetTransientUI()
        panel?.orderOut(nil)
        logger.info("Dismissed floating search overlay")
    }

    // MARK: - Panel Setup

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }

        let created = SearchOverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 150),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.onCancel = { [weak self] in
            self?.dismiss()
        }
        created.isFloatingPanel = true
        created.level = .floating
        created.titleVisibility = .hidden
        created.titlebarAppearsTransparent = true
        created.isOpaque = false
        created.backgroundColor = .clear
        created.isMovableByWindowBackground = true
        created.hidesOnDeactivate = false
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let host = NSHostingController(rootView: makeRootView())
        host.sizingOptions = .preferredContentSize
        created.contentViewController = host
        self.hostingController = host
        self.panel = created

        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: created,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Keep the overlay visible when Quick Look takes key focus.
                if !self.quickLookService.isPanelVisible {
                    self.dismiss()
                }
            }
        }

        startQueryObservation()
        startSelectionObservation()
        return created
    }

    private func refreshPanelContent() {
        hostingController?.rootView = makeRootView()
    }

    private func makeRootView() -> AnyView {
        let appearanceMode = store?.preferences.appearanceMode ?? .system
        return AnyView(
            SearchOverlayView(
                state: state,
                focusRequestToken: focusRequestToken,
                shortcutHint: store?.preferences.searchShortcut?.displayString,
                appearanceMode: appearanceMode,
                onDismiss: { [weak self] in
                    self?.dismiss()
                },
                onAction: { [weak self] action, result in
                    self?.handleFileAction(action, result: result)
                },
                onExecuteCommand: { [weak self] kind in
                    self?.handleCommand(kind)
                },
                onOpenLocations: { [weak self] in
                    self?.navigateMainWindow(to: .locations)
                },
                onOpenCitation: { [weak self] citation in
                    self?.openCitation(citation)
                },
                onContinueAsk: { [weak self] question, response in
                    self?.continueAskInMainWindow(question: question, response: response)
                }
            )
            .preferredColorScheme(appearanceMode.swiftUIColorScheme)
        )
    }

    private func startQueryObservation() {
        withObservationTracking {
            _ = state.queryText
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleSearchUpdate()
                self?.startQueryObservation()
            }
        }
    }

    private func startSelectionObservation() {
        withObservationTracking {
            _ = state.selectedResultIndex
            _ = state.isInspectorPresented
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleSelectionOrInspectorChange()
                self?.startSelectionObservation()
            }
        }
    }

    private func handleSelectionOrInspectorChange() {
        quickLookService.updatePreviewIfVisible(forPath: state.selectedResult?.file.path)
        let storagePaths = store?.storagePaths ?? .standard()
        if state.isInspectorPresented {
            Task { @MainActor [weak self] in
                await self?.state.loadSelectedInspection(storagePaths: storagePaths)
            }
        }
    }

    private func scheduleSearchUpdate() {
        quickLookService.updatePreviewIfVisible(forPath: state.selectedResult?.file.path)
        searchTask?.cancel()
        searchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if !self.state.trimmedQuery.isEmpty && self.state.mode == .fileSearch {
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled else { return }
            } else if self.state.mode == .askMode && !self.state.askQuestionText.isEmpty {
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
            }
            let storagePaths = self.store?.storagePaths ?? .standard()
            if self.state.mode == .askMode {
                await self.state.performAsk(
                    storagePaths: storagePaths,
                    isOnDeviceAIEnabled: self.store?.preferences.isOnDeviceAIEnabled ?? false
                )
                return
            }
            await self.state.performSearch(storagePaths: storagePaths)
            self.quickLookService.updatePreviewIfVisible(
                forPath: self.state.selectedResult?.file.path)
        }
    }

    private func centerOnActiveScreen(_ panel: NSPanel) {
        let activeScreen =
            NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screenFrame = activeScreen?.visibleFrame else {
            panel.center()
            return
        }
        let x = screenFrame.midX - (panel.frame.width / 2)
        let y = screenFrame.midY + (screenFrame.height * 0.14)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    // MARK: - Actions & Commands

    private func handleFileAction(_ action: OverlayFileAction, result: SearchResult) {
        guard let store else { return }
        switch action {
        case .open:
            if let error = store.openFile(path: result.file.path) {
                state.errorMessage = error.userMessage
            } else {
                dismiss()
            }
        case .quickLook:
            if let error = quickLookService.togglePreview(forPath: result.file.path) {
                state.errorMessage = error.userMessage
            }
        case .revealInFinder:
            if let error = store.revealInFinder(path: result.file.path) {
                state.errorMessage = error.userMessage
            } else {
                dismiss()
            }
        case .copyPath:
            store.copyPathToClipboard(result.file.path)
            state.statusNotice = "Copied path for \(result.file.filename)"
        case .openInFullSearch:
            let query = state.trimmedQuery
            dismiss()
            Task { @MainActor in
                await store.handoffOverlaySearchToMainWindow(
                    query: query,
                    selectedFileID: result.file.id
                )
                self.bringMainWindowToFront()
            }
        }
    }

    private func handleCommand(_ kind: OverlayCommandItem.Kind) {
        guard let store else { return }
        switch kind {
        case .openMainWindow:
            navigateMainWindow(to: .overview)
        case .openFullSearch:
            let query = state.mode == .fileSearch ? state.trimmedQuery : ""
            dismiss()
            Task { @MainActor in
                await store.handoffOverlaySearchToMainWindow(query: query, selectedFileID: nil)
                self.bringMainWindowToFront()
            }
        case .openLocations:
            navigateMainWindow(to: .locations)
        case .openAskMyFiles:
            navigateMainWindow(to: .ask)
        case .openDuplicates:
            navigateMainWindow(to: .duplicates)
        case .openOrganizer:
            navigateMainWindow(to: .organizer)
        case .openActivity:
            navigateMainWindow(to: .activity)
        case .openSettings:
            navigateMainWindow(to: .settings)
        case .toggleAppearance:
            store.cycleAppearanceMode()
            refreshPanelContent()
            state.statusNotice = "Appearance: \(store.preferences.appearanceMode.displayName)"
        case .scanAllLocations:
            dismiss()
            Task { @MainActor in
                await store.scanAllRoots()
            }
        case .scanRoot(let rootID):
            dismiss()
            Task { @MainActor in
                await store.scanRoot(id: rootID)
            }
        case .retryFailedJobs:
            dismiss()
            Task { @MainActor in
                await store.retryFailedJobs()
            }
        case .pauseIndexing:
            dismiss()
            Task { @MainActor in
                await store.setIndexingPaused(true)
            }
        case .resumeIndexing:
            dismiss()
            Task { @MainActor in
                await store.setIndexingPaused(false)
            }
        case .lockApp:
            dismiss()
            store.lockApp()
            bringMainWindowToFront()
        case .copyDatabasePath:
            let dbPath = store.storagePaths.databaseFileURL.path(percentEncoded: false)
            store.copyPathToClipboard(dbPath)
            state.statusNotice = "Copied local database path"
        }
    }

    private func openCitation(_ citation: GroundedCitation) {
        guard let store else { return }
        if let error = store.openFile(path: citation.filePath) {
            state.errorMessage = error.userMessage
        } else {
            dismiss()
        }
    }

    private func continueAskInMainWindow(
        question: String,
        response: AskAnswerResponse?
    ) {
        guard let store else { return }
        dismiss()
        Task { @MainActor in
            await store.handoffOverlayAskToMainWindow(question: question, response: response)
            self.bringMainWindowToFront()
        }
    }

    private func navigateMainWindow(to section: MainSidebarSection) {
        dismiss()
        store?.requestedSidebarSection = section
        bringMainWindowToFront()
    }

    private func bringMainWindowToFront() {
        NSApp.activate(ignoringOtherApps: true)
        if let mainWindow = NSApp.windows.first(where: { !($0 is NSPanel) }) {
            mainWindow.makeKeyAndOrderFront(nil)
        }
    }
}

private final class SearchOverlayPanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool {
        true
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
