/// The cards in Explore, held in memory from one app launch to the next: the order they come in, and the answers Undo
/// can take back. Everything an answer changes is in the database (ADR 0001); this only keeps the listener's place.
public struct ExploreDeck: Sendable {
    /// The Books in the order they're offered. The first is the card on top.
    public private(set) var bookIDs: [String] = []
    private var given: [Given] = []
    /// What the cards were last brought in line with; `nil` before the first time.
    public private(set) var offer: ExploreOffer?

    private struct Given: Sendable {
        let answer: GivenAnswer
        /// The Books that came up because of it and had no card before.
        let broughtUp: [String]
    }

    public init() {}

    /// The answers Undo can take back, latest last.
    public var answers: [GivenAnswer] { given.map(\.answer) }

    /// The Book on the top card, or `nil` when there are no cards.
    public var top: String? { bookIDs.first }

    /// Brings the cards in line with what's offered now. The first time, that's every Book in random order; from then
    /// on the cards keep their order, and Books that became available go in at random places under the top card.
    /// Answers whose Book has changed since drop out of Undo.
    ///
    /// - Parameter keepsTop: the top card stays even if its Book is no longer offered: the listener is looking at it.
    ///   `false` when they come back to Explore.
    public mutating func update(
        with offer: ExploreOffer, keepsTop: Bool = true, using generator: inout some RandomNumberGenerator
    ) {
        self.offer = offer
        given.removeAll { !offer.holds($0.answer) }
        let top = bookIDs.first.flatMap { keepsTop || offer.bookIDs.contains($0) ? $0 : nil }
        let under = bookIDs.filter { $0 != top && offer.bookIDs.contains($0) }
        // Sorted first: a set's own order differs from one launch to the next, also with the same generator.
        let new = offer.bookIDs.subtracting(bookIDs).sorted().shuffled(using: &generator)
        bookIDs = (top.map { [$0] } ?? []) + Self.merge(new, into: under, using: &generator)
    }

    // MARK: Answering

    /// The top card's Book got this answer: the next card comes up. After Already Listened, that's the next Book in
    /// each of its Series.
    public mutating func answer(_ answer: GivenAnswer) {
        bookIDs.removeAll { $0 == answer.bookID }
        var next: [String] = []
        if answer.answer == .alreadyListened, let offer { next = offer.booksAfterListening(to: answer.bookID) }
        given.append(Given(answer: answer, broughtUp: next.filter { !bookIDs.contains($0) }))
        bookIDs = next + bookIDs.filter { !next.contains($0) }
    }

    /// The top card was outdated, so its answer counted for nothing: the next card comes up.
    public mutating func moveOn() {
        guard !bookIDs.isEmpty else { return }
        bookIDs.removeFirst()
    }

    /// Takes back the latest answer: its card comes back on top, and the Books it brought up go away again.
    public mutating func undoLastAnswer() {
        guard let last = given.popLast() else { return }
        bookIDs =
            [last.answer.bookID]
            + bookIDs.filter { $0 != last.answer.bookID && !last.broughtUp.contains($0) }
    }

    /// The latest answer's Book has changed since: Undo leaves it alone and goes on to the answer before it.
    public mutating func dropLastAnswer() {
        _ = given.popLast()
    }

    /// Shuffles the cards again, except the one on top (for a reset).
    public mutating func reshuffle(using generator: inout some RandomNumberGenerator) {
        bookIDs = bookIDs.prefix(1) + bookIDs.dropFirst().shuffled(using: &generator)
    }

    /// Both lists in one, each in its own order, with every way to mix them equally likely.
    private static func merge(
        _ new: [String], into cards: [String], using generator: inout some RandomNumberGenerator
    ) -> [String] {
        guard !new.isEmpty, !cards.isEmpty else { return cards + new }
        var merged: [String] = []
        merged.reserveCapacity(new.count + cards.count)
        var (new, cards) = (new[...], cards[...])
        while !new.isEmpty || !cards.isEmpty {
            let takesNew = Int.random(in: 0..<(new.count + cards.count), using: &generator) < new.count
            merged.append(takesNew ? new.removeFirst() : cards.removeFirst())
        }
        return merged
    }
}
