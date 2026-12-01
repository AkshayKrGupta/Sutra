import SutraConfiguration
import SutraCore
import SutraIPC
import SwiftUI

@main
struct SutraApp: App {
    @State private var overlayController = SearchOverlayController()

    var body: some Scene {
        WindowGroup(SutraIdentity.productName) {
            MainWindowView(onOpenSearchOverlay: {
                overlayController.toggle()
            })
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
