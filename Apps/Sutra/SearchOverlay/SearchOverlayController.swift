import AppKit
import SutraCore
import SwiftUI

/// AppKit `NSPanel` host for Sutra's floating search overlay (ADR-009).
@MainActor
final class SearchOverlayController {
    private var panel: NSPanel?
    private let logger = SutraLogger(category: .app)

    func toggle() {
        if let panel, panel.isVisible {
            dismiss()
        } else {
            show()
        }
    }

    func show() {
        let panel = ensurePanel()
        centerOnActiveScreen(panel)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        logger.info("Displayed floating search overlay shell")
    }

    func dismiss() {
        panel?.orderOut(nil)
        logger.info("Dismissed floating search overlay shell")
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }

        let created = SearchOverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 140),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        created.isFloatingPanel = true
        created.level = .floating
        created.titleVisibility = .hidden
        created.titlebarAppearsTransparent = true
        created.isMovableByWindowBackground = true
        created.hidesOnDeactivate = true
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        created.contentViewController = NSHostingController(
            rootView: SearchOverlayPlaceholderView(onDismiss: { [weak self] in
                self?.dismiss()
            })
        )
        self.panel = created
        return created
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
        let y = screenFrame.midY + (screenFrame.height * 0.12)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

private final class SearchOverlayPanel: NSPanel {
    override var canBecomeKey: Bool {
        return true
    }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }
}

private struct SearchOverlayPlaceholderView: View {
    @State private var query = ""
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(
                    "Search by name, file type or anything written inside your documents.",
                    text: $query
                )
                .textFieldStyle(.plain)
                .font(.title3)
                .onSubmit {
                    onDismiss()
                }
            }
            Divider()
            Text(
                "M0 overlay shell — deterministic search arrives in M3, full overlay interactions in M4."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 640)
        .background(.ultraThickMaterial)
    }
}
