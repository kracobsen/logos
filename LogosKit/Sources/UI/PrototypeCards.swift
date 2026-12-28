// PROTOTYPE: throwaway, never merge. Lives on branch `prototype/card-screen`.
//
// Question (https://github.com/kracobsen/logos/issues/78): how should the card screen look and feel? It offers one Book
// at a time, and each gets one of three answers: Want to Listen, already listened, Not Now.
//
// Three variants inside the real tab shell, switchable from the black pill (‹ / ›), or `scripts/prototype.sh A|B|C`:
//
// A · Card stack:   opens full screen from a button in the Library tab. Swipe left / right / up, or three buttons in
//                   the same places. Tap turns the card over. An Undo button takes back answers one by one.
// B · Explore feed: a tab of its own. One Book per page with its description to read. Scrolling on *is* Not Now;
//                   the other two are buttons. Scrolling back is the undo.
// C · In Progress:  no screen at all. One card under the In Progress list, plain buttons, no gestures. A line under
//                   the card says what was done, with Undo.
// Round 2:
// D · A's cards in B's place: the card stack with its swipes and buttons, in the Explore tab beside the player.
//
// Answers live in memory only: nothing reaches the database, the player or the Server. A test launch offers made-up
// Books with drawn covers; signed in to a real Server, it offers that Library's Books (read only).

import Domain
import Observation
import Store
import SwiftUI
import UIKit

@Observable
final class PrototypeCards {
    enum Variant: String, CaseIterable {
        case a = "A"
        case b = "B"
        case c = "C"
        case d = "D"

        var name: String {
            switch self {
            case .a: "Card stack"
            case .b: "Explore feed"
            case .c: "In Progress card"
            case .d: "Cards in Explore tab"
            }
        }

        var tab: AppTab {
            switch self {
            case .a: .library
            case .b, .d: .explore
            case .c: .inProgress
            }
        }
    }

    enum Answer: Hashable {
        case wantToListen, alreadyListened, notNow

        var label: String {
            switch self {
            case .wantToListen: "Want to Listen"
            case .alreadyListened: "Already Listened"
            case .notNow: "Not Now"
            }
        }

        var systemImage: String {
            switch self {
            case .wantToListen: "bookmark.fill"
            case .alreadyListened: "checkmark"
            case .notNow: "clock"
            }
        }

        var tint: Color {
            switch self {
            case .wantToListen: .green
            case .alreadyListened: .indigo
            case .notNow: .orange
            }
        }

        /// What the undo line says was done.
        var done: String {
            switch self {
            case .wantToListen: "Added to Want to Listen"
            case .alreadyListened: "Marked as Finished"
            case .notNow: "Not Now"
            }
        }
    }

    struct Card: Identifiable, Hashable {
        let id: String
        let title: String
        let author: String
        let narrator: String
        /// "Barsoom #1", or empty.
        let series: String
        /// In seconds.
        let duration: Double
        let year: String?
        let genres: [String]
        let isFake: Bool
        let hasCover: Bool

        var length: String { BookDetailModel.duration(duration) }
        /// "Barsoom #1 · 7 h 5 min"
        var meta: String { [series, length].filter { !$0.isEmpty }.joined(separator: " · ") }
    }

    var variant: Variant
    /// This session's Books in the order they're offered, answered or not.
    private(set) var deck: [Card] = []
    private(set) var answers: [String: Answer] = [:]
    /// Answered Books, latest last: what Undo takes back.
    private(set) var history: [String] = []

    let usesFakes: Bool
    @ObservationIgnored private let database: AppDatabase
    @ObservationIgnored private var descriptions: [String: String] = [:]
    /// Book id -> the next Book of its Series, offered once this one is marked as listened.
    @ObservationIgnored private var following: [String: Card] = [:]
    @ObservationIgnored private var all: [Card] = []

    private static var made: PrototypeCards?

    /// One for the process: RootView is made many times.
    static func shared(database: AppDatabase) -> PrototypeCards {
        if let made { return made }
        let cards = PrototypeCards(database: database)
        made = cards
        return cards
    }

    private init(database: AppDatabase) {
        self.database = database
        let environment = ProcessInfo.processInfo.environment
        usesFakes = !(environment["LOGOS_TEST_LAUNCH"] ?? "").isEmpty
        variant = environment["PROTOTYPE_VARIANT"].flatMap(Variant.init) ?? .d
        restart()
    }

    // MARK: Deck

    var remaining: [Card] { deck.filter { answers[$0.id] == nil } }
    var lastAnswer: (card: Card, answer: Answer)? {
        guard let id = history.last, let card = card(id), let answer = answers[id] else { return nil }
        return (card, answer)
    }
    func count(_ answer: Answer) -> Int { answers.values.count { $0 == answer } }
    func card(_ id: String) -> Card? { deck.first { $0.id == id } }

    var stateLine: String {
        "\(remaining.count) left · \(count(.wantToListen)) want · \(count(.alreadyListened)) listened · "
            + "\(count(.notNow)) not now"
    }

    /// A fresh session with every Book again, as if nothing had been answered.
    func restart() {
        if usesFakes {
            (all, following, descriptions) = PrototypeFakes.make()
        } else {
            (all, following) = readLibrary()
        }
        answers = [:]
        history = []
        deck = all
    }

    /// The reset: only the Not Now Books come back, in a new random order.
    func resetNotNow() {
        let back = deck.filter { answers[$0.id] == .notNow }.shuffled()
        let open = remaining
        answers = [:]
        history = []
        deck = open + back
    }

    /// Prototype shortcut, to see the end without answering everything.
    func skipToLastTwo() {
        for card in remaining.dropLast(2) { answer(card, .notNow) }
    }

    func answer(_ card: Card, _ answer: Answer) {
        clear(card)
        answers[card.id] = answer
        history.append(card.id)
        // Of a Series only the next unfinished Book is offered: having listened to this one, the next comes right up.
        if answer == .alreadyListened, let next = following[card.id], self.card(next.id) == nil,
            let index = deck.firstIndex(of: card)
        {
            deck.insert(next, at: index + 1)
        }
    }

    func clear(_ card: Card) {
        guard let old = answers.removeValue(forKey: card.id) else { return }
        history.removeAll { $0 == card.id }
        if old == .alreadyListened, let next = following[card.id], answers[next.id] == nil {
            deck.removeAll { $0.id == next.id }
        }
    }

    @discardableResult
    func undo() -> (card: Card, answer: Answer)? {
        guard let last = lastAnswer else { return nil }
        clear(last.card)
        return last
    }

    func description(of card: Card) -> String? {
        if let known = descriptions[card.id] { return known.isEmpty ? nil : known }
        guard !usesFakes else { return nil }
        let html = (try? database.bookDetail(id: card.id))??.description
        let text = html.map(plainText(fromHTML:)) ?? ""
        descriptions[card.id] = text
        return text.isEmpty ? nil : text
    }

    // MARK: A real Library, read only

    private func readLibrary() -> ([Card], [String: Card]) {
        guard let rows = try? database.libraryRows(), let progress = try? database.progressByBook(),
            let series = try? database.librarySeries()
        else { return ([], [:]) }
        let cards = Dictionary(
            uniqueKeysWithValues: rows.filter { !$0.isNotOnServer }.map { row in
                (
                    row.id,
                    Card(
                        id: row.id, title: row.title, author: row.authorName, narrator: row.narratorName,
                        series: row.seriesName, duration: row.duration, year: nil, genres: [], isFake: false,
                        hasCover: true)
                )
            })
        var held: Set<String> = []
        var following: [String: Card] = [:]
        for one in series {
            let unfinished = one.bookIDs.filter { progress[$0]?.isFinished != true }
            held.formUnion(unfinished.dropFirst())
            for (id, next) in zip(unfinished, unfinished.dropFirst()) { following[id] = cards[next] }
        }
        let offered = cards.values.filter { card in
            guard !held.contains(card.id) else { return false }
            guard let progress = progress[card.id] else { return true }
            return !progress.isFinished && !progress.isInProgress
        }
        return (offered.shuffled(), following)
    }
}

// MARK: - Cover

/// The Book's cover: drawn at 600 px for a made-up Book (what the Server sends, so a big card shows how soft that is),
/// the real one otherwise.
struct PrototypeCover: View {
    let card: PrototypeCards.Card
    let side: CGFloat
    var cornerRadius: CGFloat = 8

    var body: some View {
        if card.isFake {
            Group {
                if card.hasCover {
                    Image(uiImage: PrototypeFakes.cover(card)).resizable().scaledToFill()
                } else {
                    Color(uiColor: .systemGray5)
                }
            }
            .frame(width: side, height: side)
            .clipShape(.rect(cornerRadius: cornerRadius))
            .accessibilityHidden(true)
        } else {
            CoverView(bookID: card.id, side: side, cornerRadius: cornerRadius)
        }
    }
}

/// Everything about the Book. Stands in for Book detail.
struct PrototypeDetailSheet: View {
    let card: PrototypeCards.Card
    let description: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                PrototypeCover(card: card, side: 200).frame(maxWidth: .infinity)
                Text(card.title).font(.title2.bold())
                PrototypeFacts(card: card)
                Text(description ?? "No description").foregroundStyle(description == nil ? .secondary : .primary)
            }
            .padding(24)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// Author, narrator, Series, duration, year and genres on lines of their own.
struct PrototypeFacts: View {
    let card: PrototypeCards.Card

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(card.author, systemImage: "person")
            Label(card.narrator, systemImage: "waveform")
            if !card.series.isEmpty { Label(card.series, systemImage: "square.stack") }
            Label([card.length, card.year].compactMap(\.self).joined(separator: " · "), systemImage: "clock")
            if !card.genres.isEmpty { Label(card.genres.joined(separator: ", "), systemImage: "tag") }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
}

/// No Books left: what came of it, and the reset.
struct PrototypeNoBooksLeft: View {
    let cards: PrototypeCards

    var body: some View {
        ContentUnavailableView {
            Label("No Books left", systemImage: "books.vertical")
        } description: {
            Text("You've been through every Book you haven't started.")
        } actions: {
            if cards.count(.notNow) > 0 {
                Button("Offer \(cards.count(.notNow)) Not Now Books again") {
                    withAnimation { cards.resetNotNow() }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

// MARK: - Switcher (not part of the design)

struct PrototypeSwitcher: View {
    let cards: PrototypeCards
    let onSwitch: (PrototypeCards.Variant) -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button("Previous variant", systemImage: "chevron.left") { step(-1) }
                .frame(width: 44, height: 40)
            Menu {
                Button("Start again with every Book") { cards.restart() }
                Button("Skip to the last two Books") { cards.skipToLastTwo() }
            } label: {
                VStack(spacing: 0) {
                    Text("\(cards.variant.rawValue) · \(cards.variant.name)").font(.footnote.bold())
                    Text(cards.stateLine).font(.caption2.monospacedDigit())
                }
                .frame(minWidth: 220)
            }
            Button("Next variant", systemImage: "chevron.right") { step(1) }
                .frame(width: 44, height: 40)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .foregroundStyle(.yellow)
        .background(.black, in: .capsule)
        .overlay(Capsule().strokeBorder(.yellow.opacity(0.6)))
        .dynamicTypeSize(.large)
        .padding(.bottom, 4)
    }

    private func step(_ by: Int) {
        let variants = PrototypeCards.Variant.allCases
        let index = variants.firstIndex(of: cards.variant) ?? 0
        let next = variants[(index + by + variants.count) % variants.count]
        cards.variant = next
        onSwitch(next)
    }
}
