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

/// Finder-inspired main management window shell for M0.
struct MainWindowView: View {
    @State private var selection: MainSidebarSection? = .overview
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
            ContentUnavailableView {
                Label(active.rawValue, systemImage: active.symbolName)
            } description: {
                Text(
                    "\(SutraIdentity.productName) — \(SutraIdentity.tagline)\nProject foundation (\(SutraBuildInfo.current.milestone)) is ready. Local indexing and features begin in M1."
                )
            } actions: {
                Button("Open Search Overlay") {
                    onOpenSearchOverlay()
                }
            }
            .frame(minWidth: 480, minHeight: 360)
        }
    }
}
