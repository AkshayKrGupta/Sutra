import SutraConfiguration
import SutraCore
import SwiftUI

/// Sidebar sections defined in UI_UX_DESIGN.md section 6 (MVP scope).
public enum MainSidebarSection: String, CaseIterable, Identifiable, Sendable {
    case overview = "Overview"
    case search = "Search"
    case organizer = "Organizer"
    case duplicates = "Duplicates"
    case locations = "Locations"
    case activity = "Activity"
    case settings = "Settings"

    public var id: String {
        return rawValue
    }

    public var symbolName: String {
        switch self {
        case .overview:
            return "square.grid.2x2"
        case .search:
            return "magnifyingglass"
        case .organizer:
            return "folder.badge.gearshape"
        case .duplicates:
            return "square.on.square"
        case .locations:
            return "externaldrive"
        case .activity:
            return "clock.arrow.circlepath"
        case .settings:
            return "gearshape"
        }
    }
}

/// Finder-inspired main management window shell.
struct MainWindowView: View {
    @State private var selection: MainSidebarSection? = .overview
    @Bindable var store: SutraAppStore
    let hotKeyError: String?
    let onUpdateShortcut: (SearchShortcut?) -> Void
    let onOpenSearchOverlay: () -> Void

    var body: some View {
        NavigationSplitView {
            List(MainSidebarSection.allCases, selection: $selection) { section in
                Label(section.rawValue, systemImage: section.symbolName)
                    .tag(section)
            }
            .navigationTitle(SutraIdentity.productName)
        } detail: {
            let active = selection ?? .overview
            Group {
                switch active {
                case .overview:
                    OverviewView(store: store) { destination in
                        selection = destination
                    }
                case .search:
                    FilesMetadataView(store: store)
                case .locations:
                    LocationsView(store: store)
                case .activity:
                    ActivityView(store: store)
                case .settings:
                    SettingsView(
                        store: store,
                        hotKeyError: hotKeyError,
                        onUpdateShortcut: onUpdateShortcut
                    )
                case .organizer, .duplicates:
                    ContentUnavailableView {
                        Label(active.rawValue, systemImage: active.symbolName)
                    } description: {
                        Text(
                            "\(active.rawValue) is scheduled for an upcoming milestone. Use Locations and Search to add folders and inspect stored metadata."
                        )
                    } actions: {
                        Button("Open Search Overlay") {
                            onOpenSearchOverlay()
                        }
                    }
                }
            }
            .frame(minWidth: 580, minHeight: 420)
            .safeAreaInset(edge: .bottom) {
                if let errorMessage = store.errorMessage {
                    HStack {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Dismiss") {
                            store.errorMessage = nil
                        }
                    }
                    .padding(10)
                    .background(.bar)
                }
            }
        }
        .task {
            await store.bootstrap()
        }
        .sheet(isPresented: $store.isOnboardingPresented) {
            OnboardingView(store: store, onSelectShortcut: onUpdateShortcut)
        }
        .onChange(of: store.requestedSidebarSection) {
            guard let requested = store.requestedSidebarSection else { return }
            selection = requested
            store.requestedSidebarSection = nil
        }
    }
}
