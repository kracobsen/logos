import Domain
import Foundation
import Testing

@Suite("Which Books Explore offers")
struct ExploreOfferTests {
    /// A never-started Book on the Server.
    ///
    /// - Parameter listed: the Series the Library list names, when that isn't the Series data the Book has.
    func book(
        _ id: String, in series: [SeriesMembership] = [], listed: String? = nil, position: TimeInterval? = nil,
        isFinished: Bool = false, isOnWantToListen: Bool = false, isNotNow: Bool = false, isNotOnServer: Bool = false
    ) -> ExploreBook {
        ExploreBook(
            id: id, title: id, publishedYear: nil,
            // As the Server writes it.
            seriesName: listed
                ?? series.map { one in one.sequence.map { "\(one.name) #\($0)" } ?? one.name }.joined(separator: ", "),
            series: series,
            progress: position.map {
                BookProgress(
                    bookID: id, position: $0, lastChanged: Date(timeIntervalSince1970: 1_800_000_000),
                    isFinished: isFinished)
            },
            isOnWantToListen: isOnWantToListen, isNotNow: isNotNow, isNotOnServer: isNotOnServer)
    }

    func saga(_ sequence: String?) -> SeriesMembership {
        SeriesMembership(seriesID: "saga", name: "Saga", sequence: sequence)
    }

    func offered(_ books: [ExploreBook]) -> [String] {
        ExploreOffer(books: books).bookIDs.sorted()
    }

    @Test("Books that were never started are offered, also one that's back at 0")
    func neverStarted() {
        #expect(offered([book("new"), book("back-at-0", position: 0)]) == ["back-at-0", "new"])
    }

    @Test("A Book that's started, Finished, on Want to Listen, Not Now or Not on Server isn't")
    func leftOut() {
        #expect(
            offered([
                book("started", position: 1), book("finished", position: 60, isFinished: true),
                book("finished-at-0", position: 0, isFinished: true), book("wanted", isOnWantToListen: true),
                book("not-now", isNotNow: true), book("not-on-server", isNotOnServer: true), book("new"),
            ]) == ["new"])
    }

    // MARK: Series

    @Test("Of a Series only the next Book is offered, sequences read as numbers")
    func nextInSeries() {
        #expect(offered([book("ten", in: [saga("10")]), book("two", in: [saga("2")])]) == ["two"])
        #expect(
            offered([
                book("one", in: [saga("1")], position: 60, isFinished: true), book("ten", in: [saga("10")]),
                book("two", in: [saga("2")]),
            ]) == ["two"])
    }

    @Test("A Series goes on from the furthest Book started: a novella skipped on the way doesn't hide the next one")
    func skippedNovella() {
        #expect(
            offered([
                book("one", in: [saga("1")], position: 60, isFinished: true), book("novella", in: [saga("1.5")]),
                book("two", in: [saga("2")], position: 60, isFinished: true), book("three", in: [saga("3")]),
                book("four", in: [saga("4")]),
            ]) == ["three"])
    }

    @Test("A Book in several Series is offered when it's the next one in any of them")
    func severalSeries() {
        let world = { SeriesMembership(seriesID: "world", name: "World", sequence: $0) }

        #expect(
            offered([
                book("prequel", in: [world("1")]), book("crossover", in: [world("2"), saga("1")]),
                book("sequel", in: [world("3"), saga("2")]),
            ]) == ["crossover", "prequel"])
    }

    @Test(
        "A Series is held back while its next Book is In Progress, on Want to Listen, Not Now or Not on Server",
        arguments: ["in progress", "want to listen", "not now", "not on server"])
    func heldBack(state: String) {
        let next = book(
            "one", in: [saga("1")], position: state == "in progress" ? 5 : nil,
            isOnWantToListen: state == "want to listen", isNotNow: state == "not now",
            isNotOnServer: state == "not on server")

        #expect(offered([next, book("two", in: [saga("2")]), book("alone")]) == ["alone"])
    }

    // MARK: Series data still arriving

    @Test("A Book whose Series data hasn't arrived isn't offered, and holds back the Series it names")
    func arriving() {
        #expect(
            offered([
                book("one", listed: "Saga #1"), book("two", in: [saga("2")]), book("other", listed: "Cycle"),
                book("alone"),
            ]) == ["alone"])
    }

    @Test("A Book that never gets its Series data hides no more than the Series it names")
    func unreadable() {
        let cycle = { SeriesMembership(seriesID: "cycle", name: "Cycle", sequence: $0) }
        let trilogy = { SeriesMembership(seriesID: "trilogy", name: "Trilogy", sequence: $0) }

        #expect(
            offered([
                book("unreadable", listed: "Saga #1, Cycle #3"), book("saga", in: [saga("2")]),
                book("cycle", in: [cycle("1")]), book("trilogy", in: [trilogy("1")]),
            ]) == ["trilogy"])
        #expect(
            offered([
                book("unreadable", listed: "Saga #1"), book("saga", in: [saga("2")]),
                book("cycle", in: [cycle("1")]), book("trilogy", in: [trilogy("1")]),
            ]) == ["cycle", "trilogy"])
    }

    @Test("A Book in a Series that's held back isn't offered, not even as the next one in another Series")
    func heldBackElsewhere() {
        let cycle = { SeriesMembership(seriesID: "cycle", name: "Cycle", sequence: $0) }

        #expect(
            offered([book("arriving", listed: "Saga #1"), book("both", in: [saga("2"), cycle("1")])]) == [])
    }

    @Test("A Book with data for only some of the Series it's listed in waits for the rest")
    func partlyArrived() {
        #expect(offered([book("one", in: [saga("1")], listed: "Saga #1, Cycle #1")]) == [])
    }

    @Test(
        "A Series name with a comma or a # in it is still one Series",
        arguments: ["Fire, Ice and Fog", "Agent #7", "Fire, Ice #7, and Fog"])
    func awkwardNames(name: String) {
        let awkward = { SeriesMembership(seriesID: "awkward", name: name, sequence: $0) }

        #expect(offered([book("one", in: [awkward("1")]), book("two", in: [awkward("2")])]) == ["one"])
        #expect(offered([book("loose", in: [awkward(nil)])]) == ["loose"])
        // It's also the Series a Book still waiting for its data holds back.
        #expect(offered([book("one", listed: "\(name) #1"), book("two", in: [awkward("2")])]) == [])
    }

    @Test("A sequence with a comma or a # in it doesn't hide its Book", arguments: ["1, 2", "1 #2", "1, 2 #3"])
    func awkwardSequences(sequence: String) {
        let cycle = SeriesMembership(seriesID: "cycle", name: "Cycle", sequence: "1")

        #expect(offered([book("omnibus", in: [saga(sequence)])]) == ["omnibus"])
        #expect(offered([book("omnibus", in: [saga(sequence), cycle])]) == ["omnibus"])
        // It still waits for the Series data it doesn't have.
        #expect(offered([book("omnibus", in: [saga(sequence)], listed: "Saga #\(sequence), Cycle #1")]) == [])
    }

    // MARK: After Already Listened

    @Test("After Already Listened comes the next Book in the Series, one after the other")
    func nextAfterListening() {
        let offer = ExploreOffer(books: [
            book("three", in: [saga("3")]), book("one", in: [saga("1")]), book("two", in: [saga("2")]), book("alone"),
        ])

        #expect(offer.booksAfterListening(to: "one") == ["two"])
        // Known before "two" is offered, so going through a Series quickly never waits.
        #expect(offer.booksAfterListening(to: "two") == ["three"])
        #expect(offer.booksAfterListening(to: "three") == [])
        #expect(offer.booksAfterListening(to: "alone") == [])
    }

    @Test("In several Series, the next Book in each comes up, once")
    func nextInEachSeries() {
        let world = { SeriesMembership(seriesID: "world", name: "World", sequence: $0) }
        let offer = ExploreOffer(books: [
            book("start", in: [saga("1"), world("1")]), book("world-2", in: [world("2")]),
            book("saga-2", in: [saga("2")]), book("both", in: [saga("3"), world("3")]),
        ])

        #expect(offer.booksAfterListening(to: "start") == ["saga-2", "world-2"])
        #expect(offer.booksAfterListening(to: "world-2") == ["both"])
    }

    @Test("A next Book that can't be offered doesn't come up")
    func nextNotOffered() {
        let offer = ExploreOffer(books: [
            book("one", in: [saga("1")]), book("two", in: [saga("2")], isNotNow: true), book("three", in: [saga("3")]),
        ])

        #expect(offer.booksAfterListening(to: "one") == [])
    }

    // MARK: Answers that still hold

    @Test("An answer holds until its Book changes: that's what Undo may take back")
    func holds() {
        let finished = book("a", position: 60, isFinished: true)
        let listened = GivenAnswer(.alreadyListened, bookID: "a", progress: finished.progress)
        #expect(listened.holds(for: finished))
        #expect(!listened.holds(for: book("a", position: 0)))  // cleared
        #expect(!listened.holds(for: book("a", position: 12)))  // playing again
        #expect(!listened.holds(for: book("a", position: 61, isFinished: true)))
        #expect(!listened.holds(for: nil))

        // Nothing was written after all.
        let unchanged = book("a", position: 0)
        #expect(!GivenAnswer(.alreadyListened, bookID: "a", progress: unchanged.progress).holds(for: unchanged))

        let wanted = GivenAnswer(.wantToListen, bookID: "a")
        #expect(wanted.holds(for: book("a", isOnWantToListen: true)))
        #expect(!wanted.holds(for: book("a")))

        let notNow = GivenAnswer(.notNow, bookID: "a")
        #expect(notNow.holds(for: book("a", isNotNow: true)))
        #expect(!notNow.holds(for: book("a")))
        #expect(!notNow.holds(for: book("a", position: 12, isNotNow: true)))  // started since
        #expect(!notNow.holds(for: book("a", isNotNow: true, isNotOnServer: true)))
    }

    @Test("The offer tells whether an answer still holds")
    func offerHolds() {
        let finished = book("finished", position: 60, isFinished: true)
        let offer = ExploreOffer(books: [
            finished, book("wanted", isOnWantToListen: true), book("not-now", isNotNow: true), book("new"),
        ])

        #expect(offer.holds(GivenAnswer(.alreadyListened, bookID: "finished", progress: finished.progress)))
        #expect(offer.holds(GivenAnswer(.wantToListen, bookID: "wanted")))
        #expect(offer.holds(GivenAnswer(.notNow, bookID: "not-now")))
        #expect(!offer.holds(GivenAnswer(.notNow, bookID: "new")))
        #expect(!offer.holds(GivenAnswer(.notNow, bookID: "gone")))
    }

    @Test("A Book playing on from one second to the next changes nothing about the offer")
    func playing() {
        let books = { (position: TimeInterval) in [book("playing", position: position), book("new")] }
        #expect(ExploreOffer(books: books(5)) == ExploreOffer(books: books(6)))
    }

    @Test("The Not Now Books are counted for the reset, without the ones started or gone from the Server since")
    func notNowCount() {
        #expect(
            ExploreOffer(books: [
                book("a", isNotNow: true), book("b", isNotNow: true), book("started", position: 9, isNotNow: true),
                book("gone", isNotNow: true, isNotOnServer: true), book("new"),
            ]).notNowCount == 2)
        #expect(ExploreOffer(books: [book("new")]).notNowCount == 0)
    }

    @Test("An empty Library is told apart from one with no Books left")
    func emptyLibrary() {
        #expect(ExploreOffer(books: []).isLibraryEmpty)
        #expect(!ExploreOffer(books: [book("a", isNotNow: true)]).isLibraryEmpty)
    }
}
