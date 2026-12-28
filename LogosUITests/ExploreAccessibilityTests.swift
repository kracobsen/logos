import XCTest

/// Explore for listeners who use VoiceOver or larger text: which cards can be reached, and Apple's accessibility audit
/// on both sides of a card and on "No Books left", at the default and the largest text size.
///
/// They need no Server: run them with the `LogosUITests` scheme and
/// `-only-testing:LogosUITests/ExploreAccessibilityTests`. What VoiceOver says and where it goes after an answer, and
/// which actions a card has, can't be seen from here: that's on the manual checklist, on an iPhone.
@MainActor
final class ExploreAccessibilityTests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = true
    }

    /// Of the stack only the card on top can be reached, and of that card only the side that shows. Its back has the
    /// facts and the description as items of their own.
    func testOnlyTheSideThatShowsCanBeReached() {
        let app = openExplore("library75")
        let cards = app.exploreCards
        // The tree also lists what's hidden from VoiceOver, but that can't be hit.
        XCTAssertEqual(cards.count, 3, "Not enough cards to tell")
        XCTAssertEqual(cards.allElementsBoundByIndex.map(\.isHittable), [true, false, false], "On the front")

        app.exploreCard.tap()

        require(app.exploreCardBack, in: app, timeout: 5, "The card didn't turn over")
        XCTAssertEqual(cards.allElementsBoundByIndex.map(\.isHittable), [false, false, false], "On the back")
        for fact in ["Narrated by ", "Published in ", "Genres: "] {
            XCTAssertTrue(app.staticTexts[startingWith: fact].isHittable, "“\(fact)…” can't be reached")
        }

        app.exploreCardBack.tap()

        XCTAssertTrue(app.exploreCardBack.waitForNonExistence(timeout: 5), "The card didn't turn back")
        XCTAssertEqual(cards.allElementsBoundByIndex.map(\.isHittable), [true, false, false], "Turned back")
    }

    func testAuditAtTheDefaultTextSize() throws {
        try auditExplore(textSize: "UICTContentSizeCategoryL")
    }

    func testAuditAtTheLargestTextSize() throws {
        try auditExplore(textSize: "UICTContentSizeCategoryAccessibilityXXXL")
    }

    private func openExplore(_ mode: String, textSize: String? = nil) -> XCUIApplication {
        Logos.seed(mode)
        let app = Logos.app(mode)
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launch()
        app.openTab("Explore")
        require(app.exploreCard, in: app, timeout: 10, "No card")
        return app
    }

    private func auditExplore(textSize: String) throws {
        // The fixture Library of this size offers one Book, so it's the same card every time. The order is random.
        let app = openExplore("library68", textSize: textSize)
        let card = app.exploreCard.frame
        try audit(app, .front, card: card)

        app.exploreCard.tap()
        require(app.exploreCardBack, in: app, timeout: 5, "The card didn't turn over")
        try audit(app, .back, card: card)

        app.buttons["Not Now"].tap()
        require(app.staticTexts["No Books left"], in: app, timeout: 5, "More than one Book was offered")
        require(app.buttons["Offer 1 Not Now Book again"], in: app, timeout: 5, "No reset button")
        try audit(app, .noBooksLeft, card: card)
        app.buttons["Undo Not Now, The Dawn North"].tap()  // the next launch offers it again
        require(app.exploreCard, in: app, timeout: 5, "Undo didn't bring the card back")
    }

    /// What's on screen during an audit.
    private enum Part: String {
        case front = "the front"
        case back = "the back"
        case noBooksLeft = "“No Books left”"
    }

    private func audit(_ app: XCUIApplication, _ part: Part, card: CGRect) throws {
        let miniPlayer = app.miniPlayer.exists ? app.miniPlayer.frame : .null
        var found: [String] = []
        // Every issue is noted here and "handled" there: the audit's own failure doesn't say which element it is.
        try app.performAccessibilityAudit { issue in
            if !Self.isLeftOut(issue, on: part, miniPlayer: miniPlayer, card: card) {
                let element = issue.element.map { "“\($0.label.prefix(60))” at \($0.frame)" } ?? "no element"
                found.append("\(issue.compactDescription): \(element)")
            }
            return true
        }
        XCTAssertEqual(found, [], "On \(part.rawValue)")
    }

    /// What the audit finds that isn't a fault in Explore: as little as possible, each with its reason.
    private static func isLeftOut(
        _ issue: XCUIAccessibilityAuditIssue, on part: Part, miniPlayer: CGRect, card: CGRect
    ) -> Bool {
        let element = issue.element
        let frame = element?.frame ?? .null
        // By its middle: its lines stick out by a fraction of a point.
        let isInMiniPlayer = miniPlayer.contains(CGPoint(x: frame.midX, y: frame.midY))
        if issue.compactDescription == "Contrast nearly passed" {
            return isInMiniPlayer || hasSystemColour(element, on: part, card: card)
        }
        guard let element else { return false }
        // The texts under the buttons stop growing on purpose: holding a button shows its name large. And the audit
        // can't tell what's behind them, so it fails their contrast in plain black too (it's about 7:1).
        if ["Want to Listen", "Listened", "Not Now"].contains(element.label) {
            return [.dynamicType, .contrast].contains(issue.auditType)
        }
        guard [.contrast, .textClipped].contains(issue.auditType) else { return false }
        // The mini-player's text is cut off at the accessibility sizes, which also fails as contrast. Take this out
        // when https://github.com/kracobsen/logos/issues/84 is closed.
        if isInMiniPlayer { return true }
        // The description goes on below the edge of the card, which scrolls: out there it's clipped, and the audit
        // compares its colour with what's drawn instead.
        return part == .back && frame.minY < card.maxY && frame.maxY > card.maxY
    }

    /// Whether this is one of the texts in Explore in a colour of the system's own that's on the faint side, as in every
    /// tab. Those get darker with Increase Contrast. The audit doesn't always say which element it's about.
    private static func hasSystemColour(_ element: XCUIElement?, on part: Part, card: CGRect) -> Bool {
        switch part {
        case .front:
            // The author, the Series and the duration.
            element.map { card.contains($0.frame) } ?? true
        case .back:
            false
        case .noBooksLeft:
            // The line under it, and the reset button: the system's prominent button, like Continue on a Series page.
            element.map { $0.label.hasPrefix("You've been through") || $0.label.hasPrefix("Offer ") } ?? true
        }
    }
}
