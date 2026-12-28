import Domain
import Foundation
import Observation
import Playback
import Store

/// The Explore tab: a deck of cards that offers one Book at a time, and the three answers to it.
///
/// Everything an answer changes is written to the database at once (ADR 0001). The deck itself (the order, the card on
/// top, what Undo can take back) is held in memory and starts again with each app launch.
@Observable
public final class ExploreModel {
    /// What the screen shows.
    public enum Content: Sendable, Hashable {
        /// Nothing to show yet: the Library, or the first card's details, are still being read.
        case preparing
        case cards
        /// Every Book has been answered, or none can be offered.
        case noBooksLeft
        /// The Library is empty.
        case noBooksYet
    }

    private var deck = ExploreDeck()
    /// The details of the cards that are up, or could be soon, by Book id.
    private var loaded: [String: ExploreCard] = [:]
    /// How many ``follow()`` calls are running: a new one can start before the last one has ended.
    @ObservationIgnored private var following = 0
    /// The Library has been read since the listener opened Explore.
    private var isUpToDate = false
    /// Counts what the listener did to the deck, to tell which offers were read before it.
    @ObservationIgnored private var changes = 0
    @ObservationIgnored private var generator = SystemRandomNumberGenerator()

    @ObservationIgnored private let database: AppDatabase
    @ObservationIgnored private let clock: any Clock
    @ObservationIgnored private let player: Player?
    @ObservationIgnored private let covers: CoverImages?

    /// - Parameters:
    ///   - player: marks Books as Finished, as in Book detail.
    ///   - covers: where the cards' covers are decoded ahead of time.
    public init(database: AppDatabase, clock: any Clock, player: Player?, covers: CoverImages?) {
        self.database = database
        self.clock = clock
        self.player = player
        self.covers = covers
    }

    public var content: Content {
        guard let offer = deck.offer else { return .preparing }
        if deck.top != nil { return top == nil ? .preparing : .cards }
        guard offer.isLibraryEmpty else { return .noBooksLeft }
        // The first sync may have filled the Library since: that has to be read before saying there's nothing in it.
        return isUpToDate ? .noBooksYet : .preparing
    }

    /// The card on top, or `nil` when there is none (or its details are still being read).
    public var top: ExploreCard? { deck.top.flatMap { loaded[$0] } }

    /// The cards to draw, the top one first: as many as can be seen in the stack.
    public var cards: [ExploreCard] {
        var cards: [ExploreCard] = []
        for bookID in deck.bookIDs.prefix(Self.visibleCards) {
            // A card whose details are still being read holds back the ones under it, so the first is always the top.
            guard let card = loaded[bookID] else { break }
            cards.append(card)
        }
        return cards
    }

    private static let visibleCards = 3
    /// One more than can be seen: it shows up in the stack as soon as the top card is answered.
    private static let readyCards = visibleCards + 1

    // MARK: Getting ready

    /// Works out which Books to offer and gets the first cards ready. Call it after the first frame at launch; the
    /// reading is done off the main thread.
    public func prepare() async {
        guard deck.offer == nil else { return }
        do {
            let offer = try await Self.readOffer(from: database)
            guard deck.offer == nil else { return }
            deck.update(with: offer, keepsTop: false, using: &generator)
        } catch {
            log.error("Couldn't read what to offer: \(String(describing: error), privacy: .public)")
        }
        await getReady()
    }

    /// Keeps the cards in line with the Library while Explore is on screen: run it from when the listener opens
    /// Explore until they leave it (another tab, or the app goes to the background).
    ///
    /// The card on top is replaced only at the start, if its Book is no longer offered. From then on it stays until
    /// it's answered.
    public func follow() async {
        following += 1
        var isOpening = true
        while !Task.isCancelled {
            let started = changes
            let followed = Set(upcoming(Self.readyCards))
            do {
                for try await offer in database.exploreOfferUpdates(withDetailsOf: followed) {
                    // It may have been read before the listener's latest answer was written: start over, so that an
                    // answered card never comes back, and Undo never forgets an answer the offer doesn't know about.
                    guard changes == started else { break }
                    deck.update(with: offer, keepsTop: !isOpening, using: &generator)
                    isOpening = false
                    isUpToDate = true
                    await getReady(rereading: true)
                    // Other cards came up: follow the details of those.
                    guard followed.isSuperset(of: upcoming(Self.readyCards)) else { break }
                }
            } catch {
                log.error("Stopped following what to offer: \(String(describing: error), privacy: .public)")
                break
            }
        }
        following -= 1
        if following == 0 { isUpToDate = false }
        await getReady()
    }

    /// The listener changed the deck.
    private func deckChanged() {
        changes += 1
        Task { await getReady() }
    }

    /// The first cards and every one that could come up next: the ones underneath, the next in each Series after
    /// Already Listened, and the one Undo brings back.
    private func upcoming(_ count: Int) -> [String] {
        var bookIDs = Array(deck.bookIDs.prefix(count))
        if let top = deck.top, let offer = deck.offer { bookIDs += offer.booksAfterListening(to: top) }
        if let last = deck.answers.last { bookIDs.append(last.bookID) }
        return bookIDs
    }

    /// Reads the details of the upcoming cards and decodes their covers, so that no answer has to wait for the next
    /// card. While Explore isn't on screen, only the first card's cover is kept.
    ///
    /// - Parameter rereading: also the details read before: the Library may have changed.
    private func getReady(rereading: Bool = false) async {
        let bookIDs = upcoming(Self.readyCards).filter { rereading || loaded[$0] == nil }
        if !bookIDs.isEmpty {
            do {
                for card in try await ExploreCard.read(bookIDs, from: database) where loaded[card.id] != card {
                    loaded[card.id] = card
                }
            } catch {
                log.error("Couldn't read the cards: \(String(describing: error), privacy: .public)")
            }
        }
        // The deck may have moved on in the meantime.
        await covers?.keepReady(
            following > 0 ? upcoming(Self.visibleCards) : Array(deck.bookIDs.prefix(1)),
            maxPixelSize: ExploreCard.coverPixelSize)
    }

    /// Returns once the cover of the card on top is decoded: at once when it's ready, as it normally is, or when its Book
    /// has no cover.
    public func topCoverReady() async {
        guard let top, let covers, let version = covers.version(ofBook: top.id) else { return }
        _ = await covers.image(forBook: top.id, version: version, maxPixelSize: ExploreCard.coverPixelSize)
    }

    @concurrent
    nonisolated private static func readOffer(from database: AppDatabase) async throws -> ExploreOffer {
        try database.exploreOffer()
    }

    // MARK: Answers

    /// Gives the Book this answer, if it's the one on the top card, and brings up the next card.
    ///
    /// Returns whether the answer counted. The Book may have been started, Finished, put on Want to Listen or removed
    /// from the Server while its card was showing: then nothing is written, and there's nothing to undo.
    @discardableResult
    public func give(_ answer: ExploreAnswer, to bookID: String) -> Bool {
        guard deck.top == bookID else { return false }
        guard let given = write(answer, to: bookID) else {
            deck.moveOn()
            deckChanged()
            return false
        }
        deck.answer(given)
        deckChanged()
        return true
    }

    /// Writes the answer, unless the Book has one already. Returns what was written.
    private func write(_ answer: ExploreAnswer, to bookID: String) -> GivenAnswer? {
        let isUnanswered: ExploreBook.Check = { $0?.isUnanswered == true }
        do {
            switch answer {
            case .wantToListen:
                guard try database.setWantToListen(true, forBook: bookID, at: clock.now, if: isUnanswered) else {
                    return nil
                }
            case .alreadyListened:
                guard let progress = try setFinished(true, bookID: bookID, if: isUnanswered) else { return nil }
                return GivenAnswer(answer, bookID: bookID, progress: progress)
            case .notNow:
                guard try database.setNotNow(true, forBook: bookID, if: isUnanswered) else { return nil }
            }
            return GivenAnswer(answer, bookID: bookID)
        } catch {
            log.error("Couldn't answer a card: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Through the player, as in Book detail: it may have the Book loaded. Returns the Book's new progress, or `nil` if
    /// `check` didn't hold.
    private func setFinished(
        _ finished: Bool, bookID: String, if check: @escaping ExploreBook.Check
    ) throws -> BookProgress? {
        if let player {
            player.setFinished(finished, bookID: bookID, if: check)
        } else {
            try database.setFinished(finished, ofBook: bookID, at: clock.now, if: check)
        }
    }

    // MARK: Reset

    /// How many Not Now Books a reset offers again.
    public var notNowCount: Int { deck.offer?.notNowCount ?? 0 }

    /// "Offer 213 Not Now Books again"
    public var resetTitle: String { "Offer \(notNowCount) Not Now \(notNowCount == 1 ? "Book" : "Books") again" }

    /// Takes back every Not Now answer and shuffles the cards under the top one. Want to Listen and Finished stay.
    public func reset() {
        do {
            try database.resetNotNow()
        } catch {
            log.error("Couldn't reset the Not Now answers: \(String(describing: error), privacy: .public)")
        }
        deck.reshuffle(using: &generator)
        deckChanged()
    }

    // MARK: Undo

    /// "Undo Not Now, Dune", or `nil` when there's nothing to take back.
    public var undoTitle: String? {
        guard let last = deck.answers.last else { return nil }
        return ["Undo \(last.answer.title)", loaded[last.bookID]?.title].compactMap(\.self).joined(separator: ", ")
    }

    /// Takes back the latest answer whose Book hasn't changed since, and puts its card back on top. Returns what was
    /// taken back, or `nil` if there was nothing left to undo.
    @discardableResult
    public func undo() -> GivenAnswer? {
        defer { deckChanged() }
        while let last = deck.answers.last {
            // The deck can be behind, so the Store looks again: a Book that's being played by now keeps its position.
            let holds: ExploreBook.Check = { last.holds(for: $0) }
            let isUndone: Bool
            do {
                isUndone =
                    switch last.answer {
                    case .wantToListen:
                        try database.setWantToListen(false, forBook: last.bookID, at: clock.now, if: holds)
                    case .alreadyListened: try setFinished(false, bookID: last.bookID, if: holds) != nil
                    case .notNow: try database.setNotNow(false, forBook: last.bookID, if: holds)
                    }
            } catch {
                log.error("Couldn't undo an answer: \(String(describing: error), privacy: .public)")
                return nil
            }
            guard isUndone else {
                deck.dropLastAnswer()
                continue
            }
            deck.undoLastAnswer()
            return last
        }
        return nil
    }
}
