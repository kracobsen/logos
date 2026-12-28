import Domain
import Foundation
import GRDB
import Testing

@testable import Store

@Suite("Want to Listen in the Store")
struct WantToListenStoreTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var url: URL { directory.appending(path: "logos.sqlite") }

    func open(books: [String] = ["a", "b", "c"]) throws -> AppDatabase {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let database = try AppDatabase.open(at: url)
        try database.applyLibraryList(books.map { listedBook($0.uppercased(), id: $0) }, syncedAt: start)
        return database
    }

    func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    func playlist(_ bookIDs: [String], id: String = "p1", etag: String? = "tag") -> ServerPlaylist {
        ServerPlaylist(id: id, name: "Want to Listen", createdAt: 1, bookIDs: bookIDs, etag: etag)
    }

    func fetched(_ bookID: String, _ position: Double, finished: Bool = false, at seconds: TimeInterval = 60)
        -> FetchedProgress
    {
        FetchedProgress(
            bookID: bookID, position: position, isFinished: finished,
            lastUpdate: at(seconds).millisecondsSince1970)
    }

    func download(_ id: String, in database: AppDatabase) throws {
        try database.queueDownload(ofBook: id)
        _ = try database.startNextDownload()
        try database.finishDownload(ofBook: id, at: start)
    }

    /// What's waiting to be sent, as "+a" and "-b", oldest first.
    func unsent(_ database: AppDatabase) throws -> [String] {
        try database.unsentWantToListenChanges().map { ($0.isAdded ? "+" : "-") + $0.bookID }
    }

    // MARK: Onto and off the list by hand

    @Test("Books added show newest first, each waiting to be sent in the order it was added")
    func adds() throws {
        let database = try open()
        try database.setWantToListen(true, forBook: "a", at: at(1))
        try database.setWantToListen(true, forBook: "b", at: at(2))

        #expect(try database.wantToListenBookIDs() == ["b", "a"])
        #expect(try unsent(database) == ["+a", "+b"])
        #expect(try database.unsentWantToListenChanges().map(\.changedAt) == [at(1), at(2)])
        #expect(try database.isOnWantToListen("a"))
        #expect(try !database.isOnWantToListen("c"))
    }

    @Test("Taking a Book off replaces the unsent add; what's already so changes nothing")
    func replaces() throws {
        let database = try open()
        try database.setWantToListen(true, forBook: "a", at: at(1))
        try database.setWantToListen(true, forBook: "a", at: at(2))
        #expect(try database.unsentWantToListenChanges().map(\.changedAt) == [at(1)])

        try database.setWantToListen(false, forBook: "a", at: at(3))
        try database.setWantToListen(false, forBook: "a", at: at(4))
        try database.setWantToListen(false, forBook: "b", at: at(4))

        #expect(try database.wantToListenBookIDs().isEmpty)
        #expect(try unsent(database) == ["-a"])
        #expect(try database.unsentWantToListenChanges().map(\.changedAt) == [at(3)])
    }

    @Test("Unsent changes lie on top of the Server's list")
    func onTopOfServer() throws {
        let database = try open()
        try database.applyWantToListen(playlist(["a", "b"]))
        try database.setWantToListen(false, forBook: "a", at: at(1))
        try database.setWantToListen(true, forBook: "c", at: at(2))

        #expect(try database.wantToListenBookIDs() == ["c", "b"])
        #expect(try unsent(database) == ["-a", "+c"])
    }

    @Test("The list and its unsent changes survive a relaunch")
    func persists() throws {
        let database = try open()
        try database.applyWantToListen(playlist(["a"]))
        try database.setWantToListen(true, forBook: "b", at: at(1))

        let reopened = try AppDatabase.open(at: url)

        #expect(try reopened.wantToListenBookIDs() == ["b", "a"])
        #expect(try reopened.wantToListenPlaylist() == WantToListenPlaylist(id: "p1", etag: "tag"))
    }

    @Test("A Book that's In Progress or Not on Server can't be put on the list")
    func cannotAdd() throws {
        let database = try open()
        try database.saveProgress(BookProgress(bookID: "a", position: 5, lastChanged: at(0), isFinished: false))
        try download("b", in: database)
        try database.applyLibraryList([listedBook("A", id: "a"), listedBook("C", id: "c")], syncedAt: start)

        try database.setWantToListen(true, forBook: "a", at: at(1))
        try database.setWantToListen(true, forBook: "b", at: at(1))

        #expect(try database.wantToListenBookIDs().isEmpty)
        #expect(try unsent(database).isEmpty)
    }

    // MARK: Leaving by itself

    @Test("Playing a Book takes it off, as a change to send, whether the Server knows it's on the list or not")
    func leavesWhenPlayed() throws {
        let database = try open()
        try database.applyWantToListen(playlist(["a"]))
        try database.setWantToListen(true, forBook: "b", at: at(1))

        for book in ["a", "b", "c"] {
            try database.saveProgress(
                BookProgress(bookID: book, position: 1, lastChanged: at(10), isFinished: false), listening: true)
        }

        #expect(try database.wantToListenBookIDs().isEmpty)
        #expect(try unsent(database) == ["-a", "-b"])
        #expect(try database.unsentWantToListenChanges().map(\.changedAt) == [at(10), at(10)])
    }

    @Test("Marking a Book as Finished takes it off")
    func leavesWhenFinished() throws {
        let database = try open()
        try database.applyWantToListen(playlist(["a", "b"]))

        try database.setFinished(true, ofBook: "a", at: at(1))

        #expect(try database.wantToListenBookIDs() == ["b"])
        #expect(try unsent(database) == ["-a"])
    }

    @Test("A Book that was already Finished can be added and stays, until it's played")
    func alreadyFinishedStays() throws {
        let database = try open()
        try database.setFinished(true, ofBook: "a", at: at(1))
        try database.setWantToListen(true, forBook: "a", at: at(2))

        // Finished again (no change), and Play on a Finished Book first puts it at 0.
        try database.setFinished(true, ofBook: "a", at: at(3))
        #expect(try database.wantToListenBookIDs() == ["a"])
        try database.saveProgress(
            BookProgress(bookID: "a", position: 0, lastChanged: at(4), isFinished: false), listening: true)
        #expect(try database.wantToListenBookIDs() == ["a"])

        try database.saveProgress(
            BookProgress(bookID: "a", position: 1, lastChanged: at(5), isFinished: false), listening: true)
        #expect(try database.wantToListenBookIDs().isEmpty)
    }

    @Test("A Book started or finished in another client leaves when its progress arrives; others stay")
    func leavesWhenFetched() throws {
        let database = try open(books: ["a", "b", "c", "d"])
        try database.setFinished(true, ofBook: "c", at: at(1))
        try database.applyWantToListen(playlist(["a", "b", "c", "d"]))

        try database.applyFetchedProgress([
            fetched("a", 500), fetched("b", 3600, finished: true), fetched("d", 0),
        ])

        #expect(try database.wantToListenBookIDs() == ["d", "c"])
        #expect(try unsent(database) == ["-a", "-b"])
    }

    @Test("An unsent list change doesn't stop progress from being applied to its Book")
    func doesNotHoldProgress() throws {
        let database = try open()
        try database.setWantToListen(true, forBook: "a", at: at(1))

        #expect(try database.applyFetchedProgress([fetched("a", 500)]).changedBookIDs == ["a"])
        #expect(try database.progress(ofBook: "a")?.position == 500)
    }

    @Test("A fetched list with a Book that's In Progress here takes it off again; one that's Finished stays")
    func fetchedListChecked() throws {
        let database = try open()
        try database.saveProgress(BookProgress(bookID: "a", position: 5, lastChanged: at(0), isFinished: false))
        try database.setFinished(true, ofBook: "b", at: at(0))

        try database.applyWantToListen(playlist(["a", "b", "c"]))

        #expect(try database.wantToListenBookIDs() == ["c", "b"])
        #expect(try unsent(database) == ["-a"])
    }

    // MARK: The Server's replies

    @Test("A fetched list replaces the last one, and says which playlist and ETag it was")
    func applies() throws {
        let database = try open()
        #expect(try database.wantToListenPlaylist() == nil)
        try database.applyWantToListen(playlist(["a", "b"]))
        try database.applyWantToListen(playlist(["c", "a"], etag: "newer"))

        #expect(try database.wantToListenBookIDs() == ["a", "c"])
        #expect(try database.wantToListenPlaylist() == WantToListenPlaylist(id: "p1", etag: "newer"))
    }

    @Test("A change leaves the outbox when the reply shows it, and stays when it doesn't")
    func confirmsShown() throws {
        let database = try open()
        try database.applyWantToListen(playlist(["b"]))
        try database.setWantToListen(true, forBook: "a", at: at(1))
        try database.setWantToListen(false, forBook: "b", at: at(2))
        let sent = try database.unsentWantToListenChanges()

        try database.applyWantToListen(playlist(["b", "a"]), sent: sent)

        #expect(try unsent(database) == ["-b"])
        #expect(try database.wantToListenBookIDs() == ["a"])
    }

    @Test("A change made again since it was sent stays, also when it's the same change")
    func changedSince() throws {
        let database = try open()
        try database.setWantToListen(true, forBook: "a", at: at(1))
        let sent = try database.unsentWantToListenChanges()
        try database.setWantToListen(false, forBook: "a", at: at(1))
        try database.setWantToListen(true, forBook: "a", at: at(1))

        try database.applyWantToListen(playlist(["a"]), sent: sent)

        #expect(try unsent(database) == ["+a"])
    }

    @Test("A reply that only confirms takes over what was sent, not what others changed, and asks for the list again")
    func confirmsOnly() throws {
        let database = try open()
        try database.applyWantToListen(playlist(["a"]))
        try database.setWantToListen(true, forBook: "b", at: at(1))
        let sent = try database.unsentWantToListenChanges()

        try database.confirmWantToListen(playlist(["a", "elsewhere", "b"], etag: "newer"), sent: sent)

        #expect(try unsent(database).isEmpty)
        #expect(try database.wantToListenBookIDs() == ["b", "a"])
        #expect(try database.wantToListenPlaylist() == WantToListenPlaylist(id: "p1", etag: nil))
    }

    @Test("A reply that only confirms keeps its ETag when nothing else had changed")
    func confirmsKeepsETag() throws {
        let database = try open()
        try database.applyWantToListen(playlist(["a", "b"]))
        try database.setWantToListen(false, forBook: "a", at: at(1))
        try database.setWantToListen(true, forBook: "c", at: at(1))

        try database.confirmWantToListen(
            playlist(["b", "c"], etag: "newer"), sent: database.unsentWantToListenChanges())

        #expect(try unsent(database).isEmpty)
        #expect(try database.wantToListenPlaylist() == WantToListenPlaylist(id: "p1", etag: "newer"))
    }

    @Test("A playlist that's gone leaves an empty list and no id; unsent adds stay, and the removes sent are done")
    func gone() throws {
        let database = try open()
        try database.applyWantToListen(playlist(["a", "b"]))
        try database.setWantToListen(false, forBook: "a", at: at(1))
        let sent = try database.unsentWantToListenChanges()
        try database.setWantToListen(true, forBook: "c", at: at(2))

        try database.forgetWantToListenPlaylist(sentRemoves: sent)

        #expect(try database.wantToListenPlaylist() == nil)
        #expect(try database.wantToListenBookIDs() == ["c"])
        #expect(try unsent(database) == ["+c"])
    }

    @Test("A Book gone from the Server is dropped from the unsent changes, unless it was changed since")
    func drops() throws {
        let database = try open()
        try database.setWantToListen(true, forBook: "a", at: at(1))
        try database.setWantToListen(true, forBook: "b", at: at(1))
        let sent = try database.unsentWantToListenChanges()
        try database.setWantToListen(false, forBook: "b", at: at(2))

        try database.dropWantToListenChanges(sent)

        #expect(try unsent(database) == ["-b"])
    }

    // MARK: Books the Library doesn't have

    @Test("The list can name a Book the Library doesn't have yet: it shows once the Book arrives")
    func unknownBook() throws {
        let database = try open(books: ["a"])
        try database.applyWantToListen(playlist(["a", "later"]))
        #expect(try database.inProgressLists().wantToListen.map(\.id) == ["a"])
        #expect(try database.wantToListenBookIDs() == ["later", "a"])

        try database.applyLibraryList([listedBook("A", id: "a"), listedBook("Later", id: "later")], syncedAt: start)

        #expect(try database.inProgressLists().wantToListen.map(\.id) == ["later", "a"])
    }

    @Test("A Not on Server Book isn't shown, and removing its Download deletes its unsent change")
    func notOnServer() throws {
        let database = try open()
        try download("a", in: database)
        try database.setWantToListen(true, forBook: "a", at: at(1))
        try database.setWantToListen(true, forBook: "b", at: at(1))
        try database.applyLibraryList([listedBook("B", id: "b")], syncedAt: start)
        #expect(try database.inProgressLists().wantToListen.map(\.id) == ["b"])
        #expect(try unsent(database) == ["+a", "+b"])

        #expect(try database.discardDownload(ofBook: "a"))

        #expect(try unsent(database) == ["+b"])
    }

    // MARK: Reading

    @Test("The In Progress tab's two lists come together: a Book started moves from one to the other in one update")
    func lists() async throws {
        let database = try open()
        try database.applyWantToListen(playlist(["a", "b"]))
        var updates = database.inProgressListsUpdates().makeAsyncIterator()
        let before = try #require(try await updates.next())
        #expect(before.inProgress.isEmpty)
        #expect(
            before.wantToListen == [
                WantToListenRow(id: "b", title: "B", authorName: "Ada Fixture", duration: 3600.5),
                WantToListenRow(id: "a", title: "A", authorName: "Ada Fixture", duration: 3600.5),
            ])

        try database.saveProgress(
            BookProgress(bookID: "a", position: 1, lastChanged: at(1), isFinished: false), listening: true)

        let after = try #require(try await updates.next())
        #expect(after.inProgress.map(\.id) == ["a"])
        #expect(after.wantToListen.map(\.id) == ["b"])
    }

    @Test("Whether a Book is on the list, and the unsent changes, are observed")
    func observed() async throws {
        let database = try open()
        var isOn = database.isOnWantToListenUpdates(ofBook: "a").makeAsyncIterator()
        var changes = database.unsentWantToListenChangeUpdates().makeAsyncIterator()
        #expect(try await isOn.next() == false)
        #expect(try await changes.next()?.isEmpty == true)

        try database.setWantToListen(true, forBook: "a", at: at(1))

        #expect(try await isOn.next() == true)
        #expect(try await changes.next()?.map(\.bookID) == ["a"])
    }

    // MARK: Migration

    @Test("A database from before Want to Listen migrates, keeping its Books and progress, with an empty list")
    func migrates() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let pool = try DatabasePool(path: url.path(percentEncoded: false))
            try AppDatabase.migrator.migrate(pool, upTo: "v7-server-too-old")
            try pool.write { db in
                try ListedBookRecord(listedBook("Kept", id: "kept")).insert(db)
                try ProgressRecord(
                    BookProgress(bookID: "kept", position: 3600, lastChanged: start, isFinished: true)
                ).insert(db)
            }
        }

        let database = try AppDatabase.open(at: url)

        #expect(try database.libraryRows().map(\.id) == ["kept"])
        #expect(try database.progress(ofBook: "kept")?.isFinished == true)
        #expect(try database.wantToListenBookIDs().isEmpty)
        #expect(try database.wantToListenPlaylist() == nil)
        try database.setWantToListen(true, forBook: "kept", at: at(1))
        #expect(try database.inProgressLists().wantToListen.map(\.id) == ["kept"])
    }
}
