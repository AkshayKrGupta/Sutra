import AppKit
import Foundation
import SutraCore
import SutraIPC

/// Abstracts folder selection panels (`NSOpenPanel`) so `LocationsCoordinator` can be tested cleanly.
@MainActor
protocol FolderPickerServicing {
    func chooseDirectory(
        prompt: String,
        message: String,
        directoryURL: URL?
    ) -> URL?
}

@MainActor
struct AppKitFolderPickerService: FolderPickerServicing {
    func chooseDirectory(
        prompt: String,
        message: String,
        directoryURL: URL?
    ) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = prompt
        panel.message = message
        panel.directoryURL = directoryURL

        guard panel.runModal() == .OK else {
            return nil
        }
        return panel.url
    }
}

/// Abstracts desktop file/clipboard actions (`NSWorkspace`, `NSPasteboard`) for testability.
@MainActor
protocol WorkspaceFileActionServicing {
    func fileExists(atPath path: String) -> Bool
    func openFile(at url: URL) -> Bool
    func revealInFinder(urls: [URL])
    func copyToClipboard(_ string: String)
}

@MainActor
struct AppKitWorkspaceFileActions: WorkspaceFileActionServicing {
    func fileExists(atPath path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    func openFile(at url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }

    func revealInFinder(urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func copyToClipboard(_ string: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
    }
}

/// Abstracts `BackgroundHelperController` so app coordinators can be tested with fake helpers.
protocol BackgroundHelperControlling: Sendable {
    var client: SutraXPCClient { get }
    func currentStatus() async -> HelperStatusDetail
    func setEnabled(_ enabled: Bool) async throws -> HelperStatusDetail
    @MainActor func openLoginItemsSettings()
}

extension BackgroundHelperController: BackgroundHelperControlling {
    @MainActor
    func openLoginItemsSettings() {
        BackgroundHelperController.openLoginItemsSettings()
    }
}
