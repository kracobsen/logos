import XCTest

/// Explore on the 3000-Book fixture Library: opening it, and swiping, turning over and undoing cards (budgets in
/// `docs/performance-budgets.md`).
@MainActor
final class ExplorePerformanceTests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        Logos.seed("library3000")
    }

    /// Tap Explore → first card on screen, with its cover. Each run launches the app again: the order is shuffled at
    /// launch, and the first time a tab opens is the slowest.
    func testOpenExplore() {
        let app = Logos.app("library3000")
        measure(metrics: [Logos.budget("TapExploreToFirstCard")], options: .manual) {
            app.launch()
            XCTAssertTrue(app.miniPlayer.waitForExistence(timeout: 30), "The last-played Book wasn't restored")
            // Explore is prepared after the first frame, next to the launch sync. Both have no on-screen end.
            Thread.sleep(forTimeInterval: 4)
            startMeasuring()
            app.tabBars.buttons["Explore"].tap()
            XCTAssertTrue(app.exploreCard.waitForExistence(timeout: 10), "No card")
            stopMeasuring()
            app.terminate()
        }
    }

    /// Hitches while cards are swiped each way, turned over and back, and undone, and memory while doing it. The scroll
    /// metric doesn't see the cards. Every answer is undone, so each run finds the Library as the one before did.
    func testSwipeTurnAndUndoHitches() {
        let app = Logos.app("library3000")
        app.launch()
        app.openTab("Explore")
        XCTAssertTrue(app.exploreCard.waitForExistence(timeout: 10), "No card")
        let middle = app.exploreCard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let undo = app.button(startingWith: "Undo ")
        measure(
            metrics: [XCTHitchMetric(application: app), XCTMemoryMetric(application: app)], options: .fiveRuns
        ) {
            for swipe in [CGVector(dx: -160, dy: 0), CGVector(dx: 0, dy: -160), CGVector(dx: 160, dy: 0)] {
                middle.press(
                    forDuration: 0.05, thenDragTo: middle.withOffset(swipe), withVelocity: .fast,
                    thenHoldForDuration: 0)
                XCTAssertTrue(undo.waitForExistence(timeout: 5), "The swipe gave no answer")
            }
            middle.tap()
            XCTAssertTrue(app.exploreCardBack.waitForExistence(timeout: 5), "The card didn't turn over")
            middle.tap()
            XCTAssertTrue(app.exploreCardBack.waitForNonExistence(timeout: 5), "The card didn't turn back")
            for _ in 0..<3 { undo.tap() }
            XCTAssertTrue(undo.waitForNonExistence(timeout: 5), "Not every answer was undone")
        }
    }
}
