import AppKit
import QuickLookUI
import SutraCore

/// Coordinates `QLPreviewPanel` for native macOS Quick Look previews from the overlay and main window.
@MainActor
final class QuickLookService: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private var previewURL: URL?
    var onVisibilityChanged: ((Bool) -> Void)?

    var isPanelVisible: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
    }

    @discardableResult
    func togglePreview(forPath path: String) -> SutraError? {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            return SutraError(
                code: .indexUnavailable,
                userMessage:
                    "'\(url.lastPathComponent)' could not be found on disk. Scan again to reconcile moved or deleted files."
            )
        }

        guard let panel = QLPreviewPanel.shared() else {
            return SutraError(
                code: .unsupportedOperation,
                userMessage: "Quick Look preview panel is currently unavailable."
            )
        }

        if panel.isVisible && previewURL == url {
            panel.orderOut(nil)
            onVisibilityChanged?(false)
            return nil
        }

        previewURL = url
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
        onVisibilityChanged?(true)
        return nil
    }

    func updatePreviewIfVisible(forPath path: String?) {
        guard isPanelVisible else { return }
        guard let path else {
            dismiss()
            return
        }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            return
        }
        previewURL = url
        QLPreviewPanel.shared()?.reloadData()
    }

    func dismiss() {
        guard QLPreviewPanel.sharedPreviewPanelExists() else { return }
        let panel = QLPreviewPanel.shared()
        if panel?.isVisible == true {
            panel?.orderOut(nil)
        }
        onVisibilityChanged?(false)
    }

    // MARK: - QLPreviewPanelDataSource

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated {
            previewURL == nil ? 0 : 1
        }
    }

    nonisolated func previewPanel(
        _ panel: QLPreviewPanel!, previewItemAt index: Int
    ) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated {
            previewURL as NSURL?
        }
    }
}
