import Domain
import Foundation
import Testing

@Suite("The deck of cards in Explore")
struct ExploreDeckTests {
    /// The same "random" numbers every time.
    struct Seeded: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    static let letters = "abcdefghijklmnopqrst".map(String.init)

    func book(
        _ id: String, saga: String? = nil, position: TimeInterval = 0, isFinished: Bool = false,
        isOnWantToListen: Bool = false, isNotNow: Bool = false
    ) -> ExploreBook {
        ExploreBook(
            id: id, title: id, publishedYear: nil, seriesName: saga.map { "Saga #\($0)" } ?? "",
            series: saga.map { [SeriesMembership(seriesID: "saga", name: "Saga", sequence: $0)] } ?? [],
            progress: BookProgress(
                bookID: id, position: position, lastChanged: Date(timeIntervalSince1970: 1_800_000_000),
                isFinished: isFinished),
            isOnWantToListen: isOnWantToListen, isNotNow: isNotNow, isNotOnServer: false)
    }

    func offer(_ ids: [String]) -> ExploreOffer { ExploreOffer(books: ids.map { book($0) }) }

    func deck(_ ids: [String], seed: UInt64 = 1) -> ExploreDeck {
        var deck = ExploreDeck()
        var generator = Seeded(state: seed)
        deck.update(with: offer(ids), using: &generator)
        return deck
    }

    // MARK: The order

    @Test("Every offered Book gets a card, in an order that differs from one launch to the next")
    func shuffled() {
        #expect(ExploreDeck().bookIDs.isEmpty)
        let orders = (1...5).map { deck(Self.letters, seed: $0).bookIDs }

        for order in orders { #expect(order.sorted() == Self.letters) }
        #expect(Set(orders).count == 5)
        #expect(!orders.contains(Self.letters))
    }

    @Test("Books that become available later go in at random places under the top card; the others keep their order")
    func laterBooks() {
        var positions: Set<Int> = []
        for seed in 1...30 {
            var generator = Seeded(state: UInt64(seed))
            var deck = deck(["a", "b", "c", "d"], seed: UInt64(seed))
            let before = deck.bookIDs

            deck.update(with: offer(["a", "b", "c", "d", "new"]), using: &generator)

            #expect(deck.bookIDs.filter { $0 != "new" } == before)
            positions.insert(deck.bookIDs.firstIndex(of: "new") ?? -1)
        }
        #expect(positions == [1, 2, 3, 4])
    }

    @Test("Cards underneath go when their Book is no longer offered; the top card stays")
    func removed() throws {
        var deck = deck(["a", "b", "c", "d"])
        var generator = Seeded(state: 1)
        let top = try #require(deck.top)
        let last = try #require(deck.bookIDs.last)

        deck.update(with: offer([last]), using: &generator)

        #expect(deck.bookIDs == [top, last])
    }

    @Test("When the listener comes back, the top card is replaced only if its Book is no longer offered")
    func comingBack() throws {
        var deck = deck(["a", "b", "c", "d"])
        var generator = Seeded(state: 1)
        let before = deck.bookIDs

        deck.update(with: offer(before + ["new"]), keepsTop: false, using: &generator)
        #expect(deck.top == before[0])
        #expect(deck.bookIDs.filter { $0 != "new" } == before)

        deck.update(with: offer(Array(before.dropFirst())), keepsTop: false, using: &generator)
        #expect(deck.bookIDs == Array(before.dropFirst()))
    }

    // MARK: Answering

    @Test("An answer brings up the card underneath")
    func answering() throws {
        var deck = deck(["a", "b", "c"])
        let before = deck.bookIDs

        deck.answer(GivenAnswer(.notNow, bookID: before[0]))
        #expect(deck.bookIDs == Array(before.dropFirst()))
        deck.answer(GivenAnswer(.wantToListen, bookID: before[1]))
        #expect(deck.top == before[2])
        #expect(deck.answers.map(\.bookID) == [before[0], before[1]])
        deck.answer(GivenAnswer(.notNow, bookID: before[2]))
        #expect(deck.top == nil)
    }

    @Test("After Already Listened the next Book in the Series comes up straight away, over the other cards")
    func seriesGoesOn() {
        var deck = ExploreDeck()
        var generator = Seeded(state: 1)
        let saga = (1...3).map { book("saga-\($0)", saga: "\($0)") }
        deck.update(with: ExploreOffer(books: saga), using: &generator)
        deck.update(with: ExploreOffer(books: saga + [book("other")]), using: &generator)
        #expect(deck.bookIDs == ["saga-1", "other"])

        deck.answer(GivenAnswer(.alreadyListened, bookID: "saga-1"))
        #expect(deck.bookIDs == ["saga-2", "other"])
        // Without waiting for the database in between.
        deck.answer(GivenAnswer(.alreadyListened, bookID: "saga-2"))
        #expect(deck.bookIDs == ["saga-3", "other"])
        deck.answer(GivenAnswer(.notNow, bookID: "saga-3"))
        #expect(deck.bookIDs == ["other"])
    }

    @Test("An outdated card only moves on: nothing comes up from its Series, and there's nothing to undo")
    func movingOn() {
        var deck = ExploreDeck()
        var generator = Seeded(state: 1)
        let saga = (1...2).map { book("saga-\($0)", saga: "\($0)") }
        deck.update(with: ExploreOffer(books: saga), using: &generator)
        deck.update(with: ExploreOffer(books: saga + [book("other")]), using: &generator)

        deck.moveOn()

        #expect(deck.bookIDs == ["other"])
        #expect(deck.answers.isEmpty)
    }

    // MARK: Undo

    @Test("Undo brings the answered cards back on top one at a time, the latest first")
    func undo() {
        var deck = deck(["a", "b", "c"])
        let before = deck.bookIDs
        deck.answer(GivenAnswer(.notNow, bookID: before[0]))
        deck.answer(GivenAnswer(.wantToListen, bookID: before[1]))

        deck.undoLastAnswer()
        #expect(deck.bookIDs == [before[1], before[2]])
        #expect(deck.answers == [GivenAnswer(.notNow, bookID: before[0])])
        deck.undoLastAnswer()
        #expect(deck.bookIDs == before)
        #expect(deck.answers.isEmpty)
        deck.undoLastAnswer()
        #expect(deck.bookIDs == before)
    }

    @Test("Undoing Already Listened takes the next Book in the Series away again")
    func undoInSeries() {
        var deck = ExploreDeck()
        var generator = Seeded(state: 1)
        deck.update(
            with: ExploreOffer(books: [book("one", saga: "1"), book("two", saga: "2"), book("three", saga: "3")]),
            using: &generator)
        deck.answer(GivenAnswer(.alreadyListened, bookID: "one"))
        deck.answer(GivenAnswer(.alreadyListened, bookID: "two"))

        deck.undoLastAnswer()
        #expect(deck.bookIDs == ["two"])
        deck.undoLastAnswer()
        #expect(deck.bookIDs == ["one"])
    }

    @Test("The next Book stays in the deck if it was there before, as the next one in another Series")
    func undoKeepsOffered() {
        let cycle = SeriesMembership(seriesID: "cycle", name: "Cycle", sequence: "1")
        let saga = { SeriesMembership(seriesID: "saga", name: "Saga", sequence: $0) }
        let books = [("one", [saga("1")]), ("both", [saga("2"), cycle])].map { id, series in
            ExploreBook(
                id: id, title: id, publishedYear: nil, seriesName: "", series: series, progress: nil,
                isOnWantToListen: false, isNotNow: false, isNotOnServer: false)
        }
        var deck = ExploreDeck()
        var generator = Seeded(state: 1)
        deck.update(with: ExploreOffer(books: [books[0]]), using: &generator)
        deck.update(with: ExploreOffer(books: books), using: &generator)
        #expect(deck.bookIDs == ["one", "both"])

        deck.answer(GivenAnswer(.alreadyListened, bookID: "one"))
        #expect(deck.bookIDs == ["both"])
        deck.undoLastAnswer()

        #expect(deck.bookIDs == ["one", "both"])
    }

    @Test("An answer drops out of Undo once its Book has changed since, whichever one it is")
    func dropsOut() {
        var deck = deck(["a", "b", "c", "d"])
        var generator = Seeded(state: 1)
        let finished = book("a", position: 60, isFinished: true)
        deck.answer(GivenAnswer(.alreadyListened, bookID: "a", progress: finished.progress))
        deck.answer(GivenAnswer(.notNow, bookID: "b"))
        deck.answer(GivenAnswer(.wantToListen, bookID: "c"))

        deck.update(
            with: ExploreOffer(books: [
                finished, book("b", isNotNow: true), book("c", isOnWantToListen: true), book("d"),
            ]), using: &generator)
        #expect(deck.answers.map(\.bookID) == ["a", "b", "c"])

        // The first is being played again, and the last was taken off the list.
        deck.update(
            with: ExploreOffer(books: [book("a", position: 12), book("b", isNotNow: true), book("c"), book("d")]),
            using: &generator)
        #expect(deck.answers.map(\.bookID) == ["b"])
    }

    @Test("An answer whose Book turns out to have changed is dropped without its card coming back")
    func drops() {
        var deck = deck(["a", "b", "c"])
        let before = deck.bookIDs
        deck.answer(GivenAnswer(.notNow, bookID: before[0]))
        deck.answer(GivenAnswer(.notNow, bookID: before[1]))

        deck.dropLastAnswer()

        #expect(deck.bookIDs == [before[2]])
        #expect(deck.answers.map(\.bookID) == [before[0]])
    }

    // MARK: Reset

    @Test("A reset shuffles the cards under the top card")
    func reshuffled() {
        var deck = deck(Self.letters)
        var generator = Seeded(state: 7)
        let before = deck.bookIDs

        deck.reshuffle(using: &generator)

        #expect(deck.top == before[0])
        #expect(deck.bookIDs != before)
        #expect(deck.bookIDs.sorted() == Self.letters)
    }
}
