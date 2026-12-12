import AppKit
import SutraConfiguration
import SutraCore
import SutraIPC
import SwiftUI

@main
struct SutraApp: App {
    @State private var overlayController = SearchOverlayController()
    @State private var store = SutraAppStore()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup(SutraIdentity.productName, id: "main") {
            MainWindowView(
                store: store,
                hotKeyError: overlayController.lastHotKeyError,
                onUpdateShortcut: { shortcut in
                    overlayController.updateGlobalShortcut(shortcut)
                },
                onOpenSearchOverlay: {
                    overlayController.toggle()
                }
            )
            .onAppear {
                overlayController.attach(to: store)
            }
        }
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Find in Sutra") {
                    store.focusSearchField()
                }
                .keyboardShortcut("f", modifiers: [.command])

                Button("Toggle Search Overlay") {
                    overlayController.attach(to: store)
                    overlayController.toggle()
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])

                Divider()

                ForEach(Array(MainSidebarSection.allCases.enumerated()), id: \.element.id) {
                    index, section in
                    Button(section.rawValue) {
                        store.requestedSidebarSection = section
                    }
                    .keyboardShortcut(
                        KeyEquivalent(Character("\(index + 1)")),
                        modifiers: [.command]
                    )
                }

                if store.preferences.isAppLockEnabled {
                    Divider()
                    Button("Lock Sutra") {
                        store.lockApp()
                    }
                    .keyboardShortcut("l", modifiers: [.command, .control])
                }
            }
        }

        MenuBarExtra(
            SutraIdentity.productName,
            image: "MenuBarIcon",
            isInserted: Binding(
                get: { store.preferences.showMenuBarExtra },
                set: { store.setShowMenuBarExtra($0) }
            )
        ) {
            SutraMenuBarMenuContent(
                store: store,
                onQuickSearch: {
                    overlayController.attach(to: store)
                    overlayController.show()
                },
                onOpenWindow: {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                }
            )
        }
        .menuBarExtraStyle(.menu)
    }
}

private struct SutraMenuBarMenuContent: View {
    @Bindable var store: SutraAppStore
    let onQuickSearch: () -> Void
    let onOpenWindow: () -> Void

    var body: some View {
        Text(menuSummaryLine)
            .font(.caption)

        Button("Quick Search (\(store.preferences.searchShortcut?.displayString ?? "⇧⌘K"))") {
            onQuickSearch()
        }

        Button("Open Sutra Window") {
            onOpenWindow()
        }

        Divider()

        if store.isAppLocked {
            Button("Unlock Sutra…") {
                onOpenWindow()
            }
        } else {
            Button(store.isScanning ? "Scanning Folders…" : "Scan All Folders") {
                Task { await store.scanAllRoots() }
            }
            .disabled(store.roots.isEmpty || store.isScanning)

            Button(
                store.preferences.isIndexingPaused
                    ? "Resume Automatic Indexing" : "Pause Automatic Indexing"
            ) {
                Task { await store.setIndexingPaused(!store.preferences.isIndexingPaused) }
            }

            if store.preferences.isAppLockEnabled {
                Button("Lock Sutra") {
                    store.lockApp()
                }
            }
        }

        Divider()

        Button("Quit Sutra") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: [.command])
    }

    private var menuSummaryLine: String {
        if store.isAppLocked {
            return "Sutra • Locked"
        }
        if store.indexingProgress.isVisible && !store.indexingProgress.isPaused {
            let status = store.indexingProgress.statusLine
            return status.isEmpty ? "Sutra • Preparing files…" : "Sutra • \(status)"
        }
        return "Sutra • \(store.activeFileCount) files across \(store.roots.count) location(s)"
    }
}
