import Testing

@testable import Sutra
@testable import SutraCore

@Suite("Sutra App Shell Tests")
struct SutraAppTests {
    @Test("Sidebar sections include core MVP surfaces")
    func sidebarSections() {
        let titles = MainSidebarSection.allCases.map(\.rawValue)
        #expect(
            titles == [
                "Overview",
                "Search",
                "Organizer",
                "Duplicates",
                "Locations",
                "Activity",
                "Settings",
            ])
    }
}
