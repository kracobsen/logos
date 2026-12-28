import Foundation

/// One Book as Explore sees it: what decides whether it's offered, and whether an answer to it still holds.
public struct ExploreBook: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let publishedYear: String?
    /// The Series the Library list names, as the Server writes them (``ListedBook/seriesName``).
    public let seriesName: String
    /// Its Series data, which arrives later than the list (sync stage 2).
    public let series: [SeriesMembership]
    /// `nil` when the Book has none.
    public let progress: BookProgress?
    /// On Want to Listen, unsent changes included.
    public let isOnWantToListen: Bool
    /// It has a Not Now answer.
    public let isNotNow: Bool
    public let isNotOnServer: Bool

    public init(
        id: String,
        title: String,
        publishedYear: String?,
        seriesName: String,
        series: [SeriesMembership],
        progress: BookProgress?,
        isOnWantToListen: Bool,
        isNotNow: Bool,
        isNotOnServer: Bool
    ) {
        self.id = id
        self.title = title
        self.publishedYear = publishedYear
        self.seriesName = seriesName
        self.series = series
        self.progress = progress
        self.isOnWantToListen = isOnWantToListen
        self.isNotNow = isNotNow
        self.isNotOnServer = isNotOnServer
    }

    /// Started at some point: it has a position, or it's Finished.
    public var isStarted: Bool { progress.map { $0.isFinished || $0.position > 0 } ?? false }

    /// The Book itself is open for an answer. An answer to a Book that isn't (any more) changes nothing.
    public var isUnanswered: Bool { !isStarted && !isOnWantToListen && !isNotNow && !isNotOnServer }

    /// What has to be true of a Book for a change to it to be made; it gets `nil` when the Library doesn't have the
    /// Book. The Store checks it in the transaction that writes the change, so nothing a sync writes can come between
    /// the two.
    public typealias Check = (ExploreBook?) -> Bool
}

/// Which Books Explore offers, worked out from the whole Library in one go.
public struct ExploreOffer: Sendable, Hashable {
    /// The Books to offer, in no particular order.
    public let bookIDs: Set<String>
    /// Book id -> the Books that come up after Already Listened.
    private let afterListening: [String: [String]]
    /// The Books an answer can hold for, by id. Not the ones being played, so that a new position every second
    /// leaves the offer as it was.
    private let answered: [String: ExploreBook]
    /// How many Not Now Books there are, for a reset.
    public let notNowCount: Int
    /// The Library has no Books at all (yet).
    public let isLibraryEmpty: Bool

    /// - Parameter books: every Book in the Library.
    public init(books: [ExploreBook]) {
        var series: [String: [SeriesBook]] = [:]
        for book in books {
            for membership in book.series {
                series[membership.seriesID, default: []].append(SeriesBook(book, in: membership))
            }
        }
        // Sync stage 2 is behind for a Book that's listed in a Series it has no data for. Nobody knows its place in the
        // reading order yet, so that Series is held back (by name: the list has no ids).
        var waiting: Set<String> = []
        var heldBack: Set<String> = []
        let seriesNames = SeriesNames(known: books.flatMap(\.series).map(\.name))
        for book in books where !book.seriesName.isEmpty {
            let missing = Set(seriesNames.names(in: book.seriesName, having: book.series))
                .subtracting(book.series.map(\.name))
            guard !missing.isEmpty else { continue }
            waiting.insert(book.id)
            heldBack.formUnion(missing)
        }
        let open = Set(
            books.filter { book in
                book.isUnanswered && !waiting.contains(book.id) && !book.series.contains { heldBack.contains($0.name) }
            }.map(\.id))

        let inOrder = series.mapValues { $0.inReadingOrder() }
        let next = Set(inOrder.values.compactMap { SeriesContinue.target(inReadingOrder: $0)?.book.id })
        bookIDs = Set(
            books.filter { open.contains($0.id) && ($0.series.isEmpty || next.contains($0.id)) }.map(\.id))

        var afterListening: [String: [String]] = [:]
        for book in books where open.contains(book.id) {
            var after: [String] = []
            for membership in book.series {
                let target = SeriesContinue.target(
                    inReadingOrder: inOrder[membership.seriesID] ?? [], listenedTo: book.id)
                guard let id = target?.book.id, open.contains(id), !after.contains(id) else { continue }
                after.append(id)
            }
            if !after.isEmpty { afterListening[book.id] = after }
        }
        self.afterListening = afterListening

        let answered = books.filter { $0.isOnWantToListen || $0.isNotNow || $0.progress?.isFinished == true }
            .filter { $0.progress?.isInProgress != true }
        self.answered = Dictionary(answered.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        notNowCount = answered.count { GivenAnswer(.notNow, bookID: $0.id).holds(for: $0) }
        isLibraryEmpty = books.isEmpty
    }

    /// The Books that come up straight away once this one is marked as listened to: the next in each of its Series.
    /// Known for a Book that isn't offered yet too, so a Series can be gone through without waiting.
    public func booksAfterListening(to bookID: String) -> [String] {
        afterListening[bookID] ?? []
    }

    /// Whether the answer's Book still is as the answer left it (``GivenAnswer/holds(for:)``).
    public func holds(_ given: GivenAnswer) -> Bool {
        given.holds(for: answered[given.bookID])
    }
}

extension SeriesBook {
    /// The Book's place in one of its Series, for finding the next one. (Whether it's downloaded plays no part.)
    fileprivate init(_ book: ExploreBook, in membership: SeriesMembership) {
        self.init(
            id: book.id, title: book.title, sequence: membership.sequence, publishedYear: book.publishedYear,
            position: book.progress?.position ?? 0, isFinished: book.progress?.isFinished ?? false,
            isDownloaded: false)
    }
}

/// Reads the Series names out of the Library list's display string, `"Fixture Saga #1.5, Other #2"`: each name,
/// followed by its sequence if it has one.
private struct SeriesNames {
    /// The known names that hold a separator themselves (`"Fire, Ice and Fog"`), longest first: read as a whole.
    private let awkward: [String]

    init(known: [String]) {
        awkward = Set(known).filter { $0.contains(", ") || $0.contains(" #") }.sorted { $0.count > $1.count }
    }

    /// - Parameter series: the Book's Series data. Where the text says the same, it's read as a whole: a sequence can
    ///   hold a separator too (`"Saga #1, 2"`).
    func names(in text: String, having series: [SeriesMembership]) -> [String] {
        var names: [String] = []
        var rest = Substring(text)
        while !rest.isEmpty {
            if let one = series.first(where: { rest.starts(with: $0.label, before: [", "]) }) {
                names.append(one.name)
                rest = rest.dropFirst(one.label.count + 2)
                continue
            }
            let known = awkward.first { rest.starts(with: $0, before: [", ", " #"]) }
            let separator = rest.dropFirst(known?.count ?? 0).firstRange(of: ", ")
            let entry = rest[..<(separator?.lowerBound ?? rest.endIndex)]
            names.append(known ?? String(entry[..<(entry.ranges(of: " #").last?.lowerBound ?? entry.endIndex)]))
            rest = separator.map { rest[$0.upperBound...] } ?? ""
        }
        return names
    }
}

extension Substring {
    /// Whether this starts with `text`, and one of the separators or the end comes after it.
    fileprivate func starts(with text: String, before separators: [String]) -> Bool {
        guard hasPrefix(text) else { return false }
        let after = dropFirst(text.count)
        return after.isEmpty || separators.contains { after.hasPrefix($0) }
    }
}
