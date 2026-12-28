import Testing
import UI

@Suite("Tabs")
@MainActor
struct AppTabTests {
    @Test("the shell has five tabs in order: In Progress, Library, Series, Downloaded, Explore")
    func fiveTabsInOrder() {
        #expect(AppTab.allCases.map(\.title) == ["In Progress", "Library", "Series", "Downloaded", "Explore"])
    }
}
