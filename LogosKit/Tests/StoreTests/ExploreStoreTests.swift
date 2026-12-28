import Domain
import Foundation
import GRDB
import Testing

@testable import Store

@Suite("Explore in the Store")
struct ExploreStoreTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var url: URL { directory.appending(path: "logos.sqlite") }

    func open(books: [String] = ["a", "b", "c"]) throws -> AppDatabase {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let database = try AppDatabase.open(at: url)
        try database.applyLibraryList(books.map { listedBook($0.uppercased(), id: $0) }, syncedAt: start)
        return database
    }

    func offered(_ database: AppDatabase) throws -> [String] {
        try database.exploreOffer().bookIDs.sorted()
    }

    func download(_ id: String, in database: AppDatabase) throws {
        try database.queueDownload(ofBook: id)
        _ = try database.startNextDownload()
        try database.finishDownload(ofBook: id, at: start)
    }

    // MARK: Not Now

    @Test("A Not Now Book isn't offered until its answer is taken back")
    func notNow() throws {
        let database = try open()

        try database.setNotNow(true, forBook: "a")
        try database.setNotNow(true, forBook: "a")
        #expect(try offered(database) == ["b", "c"])
        #expect(try database.exploreBook("a")?.isNotNow == true)
        #expect(try database.exploreOffer().notNowCount == 1)

        try database.setNotNow(false, forBook: "a")
        #expect(try offered(database) == ["a", "b", "c"])
        #expect(try database.exploreBook("a")?.isNotNow == false)
    }

    @Test("A Book put on Want to Listen loses its Not Now answer, whoever put it there, and can't get a new one")
    func clearedByTheList() throws {
        let database = try open(books: ["here", "elsewhere", "untouched"])
        for id in ["here", "elsewhere", "untouched"] { try database.setNotNow(true, forBook: id) }

        try database.setWantToListen(true, forBook: "here", at: start)
        try database.applyWantToListen(
            ServerPlaylist(id: "p1", name: "Want to Listen", createdAt: 1, bookIDs: ["elsewhere"]))

        #expect(try database.exploreBook("here")?.isNotNow == false)
        #expect(try database.exploreBook("elsewhere")?.isNotNow == false)
        #expect(try database.exploreBook("untouched")?.isNotNow == true)
        try database.setNotNow(true, forBook: "here")
        #expect(try database.exploreBook("here")?.isNotNow == false)
        // Off the list again, it's offered.
        try database.setWantToListen(false, forBook: "here", at: start)
        #expect(try offered(database) == ["here"])
    }

    @Test("A reset takes back every Not Now answer, and leaves Want to Listen and Finished alone")
    func reset() throws {
        let database = try open(books: ["a", "b", "wanted", "finished", "started"])
        for id in ["a", "b", "started"] { try database.setNotNow(true, forBook: id) }
        try database.setWantToListen(true, forBook: "wanted", at: start)
        try database.setFinished(true, ofBook: "finished", at: start)
        try database.saveProgress(BookProgress(bookID: "started", position: 5, lastChanged: start, isFinished: false))

        try database.resetNotNow()

        #expect(try offered(database) == ["a", "b"])
        #expect(try database.exploreBook("started")?.isNotNow == false)
        #expect(try database.wantToListenBookIDs() == ["wanted"])
        #expect(try database.progress(ofBook: "finished")?.isFinished == true)
    }

    @Test("A Not Now answer goes with its Book: when the Server no longer lists it, or its last Download is removed")
    func deletedWithBook() throws {
        let database = try open(books: ["stays", "gone", "downloaded"])
        try download("downloaded", in: database)
        for id in ["stays", "gone", "downloaded"] { try database.setNotNow(true, forBook: id) }

        try database.applyLibraryList([listedBook("stays")], syncedAt: start)
        _ = try database.discardDownload(ofBook: "downloaded")
        try database.applyLibraryList(["stays", "gone", "downloaded"].map { listedBook($0) }, syncedAt: start)

        #expect(try offered(database) == ["downloaded", "gone"])
        // An answer for a Book that isn't there is no error either.
        try database.setNotNow(true, forBook: "unknown")
    }

    @Test("The migration keeps what's there: Books, progress and Want to Listen")
    func migration() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let pool = try DatabasePool(path: url.path(percentEncoded: false))
            try AppDatabase.migrator.migrate(pool, upTo: "v9-want-to-listen")
            try pool.write { db in
                for id in ["finished", "wanted", "new"] { try ListedBookRecord(listedBook(id)).insert(db) }
                try ProgressRecord(
                    BookProgress(bookID: "finished", position: 9, lastChanged: start, isFinished: true)
                ).insert(db)
                try db.execute(sql: "INSERT INTO wantToListenBook (bookID, position) VALUES ('wanted', 0)")
            }
        }

        let database = try AppDatabase.open(at: url)

        #expect(try offered(database) == ["new"])
        try database.setNotNow(true, forBook: "new")
        #expect(try offered(database) == [])
        #expect(try database.wantToListenBookIDs() == ["wanted"])
        #expect(try database.progress(ofBook: "finished")?.isFinished == true)
    }

    // MARK: Checked changes

    @Test("A change with a check on the Book is made only if the check holds, and says whether it was")
    func checked() throws {
        let database = try open(books: ["a", "b", "c", "d"])
        let progress = BookProgress(bookID: "d", position: 60, lastChanged: start, isFinished: true)
        let never: ExploreBook.Check = { _ in false }
        #expect(try database.setFinished(true, ofBook: "a", at: start, if: never) == nil)
        #expect(try !database.setWantToListen(true, forBook: "b", at: start, if: never))
        #expect(try !database.setNotNow(true, forBook: "c", if: never))
        #expect(try !database.saveProgress(progress, listening: false, if: never))
        #expect(try offered(database) == ["a", "b", "c", "d"])
        #expect(try database.pendingFinishedChanges().isEmpty)
        #expect(try database.unsentWantToListenChanges().isEmpty)

        // The check gets the Book as it is.
        let unanswered: ExploreBook.Check = { $0?.isUnanswered == true }
        let finished = try #require(try database.setFinished(true, ofBook: "a", at: start, if: unanswered))
        #expect(try database.progress(ofBook: "a") == finished)
        #expect(finished.isFinished)
        #expect(try database.setWantToListen(true, forBook: "b", at: start, if: unanswered))
        #expect(try database.setNotNow(true, forBook: "c", if: unanswered))
        #expect(try database.saveProgress(progress, listening: false, if: unanswered))
        #expect(try offered(database) == [])
        #expect(try database.setFinished(false, ofBook: "a", at: start, if: unanswered) == nil)
        #expect(try database.progress(ofBook: "a") == finished)
        #expect(try !database.setNotNow(true, forBook: "unknown"))
    }

    // MARK: What's offered

    @Test("Started, Finished and Want to Listen Books (unsent changes included) and ones Not on Server aren't offered")
    func leftOut() throws {
        let database = try open(books: ["new", "started", "finished", "listed", "added", "removed", "downloaded"])
        try database.saveProgress(
            BookProgress(bookID: "started", position: 5, lastChanged: start, isFinished: false))
        try database.setFinished(true, ofBook: "finished", at: start)
        try database.applyWantToListen(
            ServerPlaylist(id: "p1", name: "Want to Listen", createdAt: 1, bookIDs: ["listed", "removed"]))
        try database.setWantToListen(true, forBook: "added", at: start)
        try database.setWantToListen(false, forBook: "removed", at: start)
        try download("downloaded", in: database)
        #expect(try offered(database) == ["downloaded", "new", "removed"])

        try database.applyLibraryList(
            ["new", "started", "finished", "listed", "added", "removed"].map { listedBook($0, id: $0) },
            syncedAt: start)
        #expect(try offered(database) == ["new", "removed"])
        #expect(try database.exploreBook("downloaded")?.isNotOnServer == true)
        #expect(try database.exploreBook("added")?.isOnWantToListen == true)
        #expect(
            try database.exploreBook("finished")?.progress
                == BookProgress(bookID: "finished", position: 3600.5, lastChanged: start, isFinished: true))
        #expect(try database.exploreBook("unknown") == nil)
    }

    @Test("Of a Series the next Book is offered, the same one the Series page continues with")
    func series() throws {
        let database = try open(books: [])
        let saga = { SeriesMembership(seriesID: "saga", name: "Saga", sequence: $0) }
        let books = [("ten", "10"), ("two", "2"), ("one", "1")].map { (id: String, sequence: String) in
            bookData(listedBook(id, seriesName: "Saga #\(sequence)"), series: [saga(sequence)])
        }
        try database.applyLibraryList(books.map(\.book), syncedAt: start)
        // The list has arrived, the Series data hasn't.
        #expect(try offered(database) == [])

        try database.applyBookData(books)
        #expect(try offered(database) == ["one"])
        #expect(try database.exploreOffer().booksAfterListening(to: "one") == ["two"])

        try database.setFinished(true, ofBook: "one", at: start)
        #expect(try offered(database) == ["two"])
        #expect(try database.seriesPage(id: "saga")?.continueTarget?.book.id == "two")
    }

    @Test("The offer follows the Library, progress, Want to Listen and Not Now")
    func follows() async throws {
        let database = try open(books: ["a", "b", "c", "d"])
        var offers = database.exploreOfferUpdates().makeAsyncIterator()
        #expect(try await offers.next()?.bookIDs == ["a", "b", "c", "d"])

        try database.setNotNow(true, forBook: "a")
        #expect(try await offers.next()?.bookIDs == ["b", "c", "d"])
        try database.setWantToListen(true, forBook: "b", at: start)
        #expect(try await offers.next()?.bookIDs == ["c", "d"])
        try database.setFinished(true, ofBook: "c", at: start)
        #expect(try await offers.next()?.bookIDs == ["d"])
        try database.applyLibraryList(["d", "e"].map { listedBook($0) }, syncedAt: start)
        #expect(try await offers.next()?.bookIDs == ["d", "e"])
    }
}
