import Domain
import Foundation
import GRDB

/// Explore: what it needs to know about the Library, and the Not Now answers, which are kept on this device only
/// (ADR 0003).
extension AppDatabase {
    /// Migration `v10-not-now`.
    static func registerNotNowMigration(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v10-not-now") { db in
            // The Books set aside. An answer goes with its Book.
            try db.create(table: "notNow") { table in
                table.primaryKey("bookID", .text).references("book", onDelete: .cascade)
            }
        }
    }

    // MARK: What's offered

    /// What Explore offers now. Reads the whole Library: never call it on the main thread.
    public func exploreOffer() throws -> ExploreOffer {
        try pool.read(Self.fetchExploreOffer)
    }

    /// What Explore offers now, then again each time that changes. The Library is read again after every write to a
    /// Book or its progress (every second during playback), so follow it only while Explore is on screen.
    ///
    /// - Parameter bookIDs: the Books on the cards. The offer comes again when their details change, too.
    public func exploreOfferUpdates(
        withDetailsOf bookIDs: Set<String> = []
    ) -> some AsyncSequence<ExploreOffer, any Error> {
        observe { db in
            try ExploreReading(
                offer: Self.fetchExploreOffer(db), details: bookIDs.compactMap { try Self.fetchBookDetail(db, id: $0) })
        }.map(\.offer)
    }

    private struct ExploreReading: Sendable, Equatable {
        let offer: ExploreOffer
        let details: [BookDetail]
    }

    /// The Book as Explore sees it, or `nil` if the Library doesn't have it.
    public func exploreBook(_ bookID: String) throws -> ExploreBook? {
        try pool.read { db in try Self.fetchExploreBooks(db, bookID: bookID).first }
    }

    /// Whether a change to the Book may be made: there's no `check`, or it holds. Runs in the change's transaction.
    static func passes(_ check: ExploreBook.Check?, _ db: Database, bookID: String) throws -> Bool {
        guard let check else { return true }
        return try check(fetchExploreBooks(db, bookID: bookID).first)
    }

    @Sendable static func fetchExploreOffer(_ db: Database) throws -> ExploreOffer {
        try ExploreOffer(books: fetchExploreBooks(db))
    }

    /// Every Book in the Library, or the one asked for.
    private static func fetchExploreBooks(_ db: Database, bookID: String? = nil) throws -> [ExploreBook] {
        let arguments: StatementArguments = bookID.map { [$0] } ?? []
        let wantToListen = try Set(fetchWantToListenBookIDs(db))
        var series: [String: [SeriesMembership]] = [:]
        let memberships = try Row.fetchCursor(
            db,
            sql: """
                SELECT bookID, seriesID, name, sequence FROM bookSeries
                \(bookID == nil ? "" : "WHERE bookID = ?") ORDER BY position
                """,
            arguments: arguments)
        while let row = try memberships.next() {
            series[row["bookID"], default: []].append(
                SeriesMembership(seriesID: row["seriesID"], name: row["name"], sequence: row["sequence"]))
        }
        let books = try Row.fetchCursor(
            db,
            sql: """
                SELECT book.id, book.title, book.publishedYear, book.seriesName, book.notOnServer,
                    notNow.bookID IS NOT NULL AS isNotNow, progress.position, progress.lastChanged,
                    progress.isFinished
                FROM book
                LEFT JOIN notNow ON notNow.bookID = book.id
                LEFT JOIN progress ON progress.bookID = book.id
                \(bookID == nil ? "" : "WHERE book.id = ?")
                """,
            arguments: arguments
        ).map { row in
            let id: String = row["id"]
            let position: Double? = row["position"]
            return ExploreBook(
                id: id,
                title: row["title"],
                publishedYear: row["publishedYear"],
                seriesName: row["seriesName"],
                series: series[id] ?? [],
                progress: position.map {
                    BookProgress(
                        bookID: id, position: $0, lastChanged: Date(millisecondsSince1970: row["lastChanged"]),
                        isFinished: row["isFinished"])
                },
                isOnWantToListen: wantToListen.contains(id),
                isNotNow: row["isNotNow"],
                isNotOnServer: row["notOnServer"])
        }
        return try Array(books)
    }

    // MARK: Not Now

    /// Sets the Book aside until a reset, or takes that back. A Book on Want to Listen never gets an answer. Returns
    /// whether that changed anything.
    ///
    /// - Parameter check: what has to be true of the Book for it.
    @discardableResult
    public func setNotNow(_ isNotNow: Bool, forBook bookID: String, if check: ExploreBook.Check? = nil) throws -> Bool {
        try pool.write { db in
            guard try Self.passes(check, db, bookID: bookID) else { return false }
            if isNotNow {
                guard try !Self.isOnWantToListen(db, bookID: bookID) else { return false }
                try db.execute(
                    sql: "INSERT OR IGNORE INTO notNow (bookID) SELECT id FROM book WHERE id = ?", arguments: [bookID])
            } else {
                try Self.deleteNotNow(db, bookID: bookID)
            }
            return db.changesCount > 0
        }
    }

    /// Takes back every Not Now answer, so the Books are offered again.
    public func resetNotNow() throws {
        try pool.write { db in try db.execute(sql: "DELETE FROM notNow") }
    }

    /// Runs in every transaction that puts a Book on Want to Listen.
    static func deleteNotNow(_ db: Database, bookID: String) throws {
        try db.execute(sql: "DELETE FROM notNow WHERE bookID = ?", arguments: [bookID])
    }
}
