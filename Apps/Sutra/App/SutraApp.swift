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
                onOpenSearchOverlay: {
                    overlayController.toggle()
                }
            )
        }
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Toggle Search Overlay") {
                    overlayController.toggle()
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            }
        }
    }
}
