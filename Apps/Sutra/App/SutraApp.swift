import SutraConfiguration
import SutraCore
import SutraIPC
import SwiftUI

@main
struct SutraApp: App {
    @State private var overlayController = SearchOverlayController()
    @State private var store = SutraAppStore()

    var body: some Scene {
        WindowGroup(SutraIdentity.productName) {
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
                Button("Toggle Search Overlay") {
                    overlayController.attach(to: store)
                    overlayController.toggle()
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            }
        }
    }
}
