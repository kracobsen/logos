import Domain
import Foundation
import ServerAPI
import Store
import Sync
import Synchronization
import Testing

extension SignedInFixture {
    func wantToListenSync() -> WantToListenSync {
        WantToListenSync(database: database, api: server, auth: auth, clock: clock)
    }

    func want(_ bookIDs: String...) throws {
        for bookID in bookIDs { try database.setWantToListen(true, forBook: bookID, at: roundedNow) }
    }

    func unwant(_ bookIDs: String...) throws {
        for bookID in bookIDs { try database.setWantToListen(false, forBook: bookID, at: roundedNow) }
    }

    /// A playlist made in another client.
    func haveList(_ bookIDs: [String], id: String = "p1", name: String = "Want to Listen", createdAt: Int64 = 1) {
        server.playlists.append(
            FakeServer.Playlist(id: id, name: name, createdAt: createdAt, bookIDs: bookIDs))
    }

    /// What the Server's list has, in its order.
    var serverList: [String]? { server.playlists.first?.bookIDs }

    /// The playlist requests the Server got, in order.
    var listRequestLog: [String] {
        server.requests.compactMap { request in
            switch request {
            case .playlists: "find"
            case .playlist(_, let id, _, _): "get \(id)"
            case .createPlaylist: "create"
            case .addToPlaylist(_, _, let bookIDs, _): "add \(bookIDs.joined(separator: ","))"
            case .removeFromPlaylist(_, _, let bookIDs, _): "remove \(bookIDs.joined(separator: ","))"
            default: nil
            }
        }
    }

    var unsentList: [String] {
        get throws { try database.unsentWantToListenChanges().map { ($0.isAdded ? "+" : "-") + $0.bookID } }
    }
}

@Suite("Want to Listen sync")
struct WantToListenSyncTests {
    // MARK: Which playlist

    @Test("The first Book added makes the playlist, after looking for one by name")
    func creates() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b"])
        fixture.haveList(["b"], id: "other", name: "Road trip")
        let list = fixture.wantToListenSync()

        // Nothing to add: nothing is made.
        #expect(await list.sync() == .synced)
        #expect(fixture.listRequestLog == ["find"])

        try fixture.want("a", "b")
        #expect(await list.send() == .synced)

        #expect(fixture.listRequestLog.dropFirst() == ["find", "create", "add a,b"])
        let made = try #require(fixture.server.playlists.last)
        #expect((made.name, made.bookIDs) == ("Want to Listen", ["a", "b"]))
        #expect(try fixture.unsentList.isEmpty)
        #expect(try fixture.database.wantToListenBookIDs() == ["b", "a"])
    }

    @Test("An existing playlist of that name is taken over, and followed by id when it's renamed")
    func takesOver() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b", "c"])
        fixture.haveList(["c"], id: "newer", name: "Want to Listen", createdAt: 20)
        fixture.haveList(["a", "b"], id: "older", name: "want to listen", createdAt: 10)
        let list = fixture.wantToListenSync()

        #expect(await list.sync() == .synced)
        #expect(try fixture.database.wantToListenBookIDs() == ["b", "a"])

        fixture.server.playlists[1].name = "Next up"
        try fixture.want("c")
        #expect(await list.send() == .synced)

        #expect(fixture.listRequestLog == ["find", "add c"])
        #expect(fixture.server.playlists.map(\.bookIDs) == [["c"], ["a", "b", "c"]])
    }

    @Test("A playlist that's gone empties the list, and the name is looked for again")
    func goneOnFetch() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b"])
        fixture.haveList(["a"])
        let list = fixture.wantToListenSync()
        #expect(await list.sync() == .synced)

        fixture.server.playlists = []
        #expect(await list.sync() == .synced)
        #expect(try fixture.database.wantToListenBookIDs().isEmpty)
        #expect(fixture.listRequestLog.suffix(2) == ["get p1", "find"])

        fixture.haveList(["b"], id: "p2")
        #expect(await list.sync() == .synced)
        #expect(try fixture.database.wantToListenBookIDs() == ["b"])
    }

    @Test("Adding to a playlist that's gone makes a new one with only the new Book")
    func goneOnAdd() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b"])
        fixture.haveList(["a"])
        let list = fixture.wantToListenSync()
        #expect(await list.sync() == .synced)
        fixture.server.playlists = []

        try fixture.want("b")
        #expect(await list.send() == .synced)

        #expect(fixture.listRequestLog.suffix(4) == ["add b", "find", "create", "add b"])
        #expect(fixture.serverList == ["b"])
        #expect(try fixture.database.wantToListenBookIDs() == ["b"])
    }

    @Test("Taking off the last Book deletes the playlist; the next add makes one again")
    func emptied() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b"])
        fixture.haveList(["a"])
        let list = fixture.wantToListenSync()
        #expect(await list.sync() == .synced)

        try fixture.unwant("a")
        #expect(await list.send() == .synced)
        #expect(fixture.server.playlists.isEmpty)
        #expect(try fixture.unsentList.isEmpty)

        try fixture.want("b")
        #expect(await list.send() == .synced)
        #expect(fixture.server.playlists.map(\.bookIDs) == [["b"]])
    }

    // MARK: Sending

    @Test("One batch add in the order the Books were added, then one batch remove")
    func batches() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b", "c"])
        fixture.haveList(["a"])
        let list = fixture.wantToListenSync()
        #expect(await list.sync() == .synced)

        try fixture.unwant("a")
        try fixture.want("c", "b")
        #expect(await list.send() == .synced)

        #expect(fixture.listRequestLog.suffix(2) == ["add c,b", "remove a"])
        #expect(fixture.server.playlists.map(\.id) == ["p1"])
        #expect(fixture.serverList == ["c", "b"])
        #expect(try fixture.unsentList.isEmpty)
        #expect(try fixture.database.wantToListenBookIDs() == ["b", "c"])
    }

    @Test("Without changes nothing is sent; with only removes there's no batch add, and no playlist is made for them")
    func neverEmpty() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a"])
        let list = fixture.wantToListenSync()
        #expect(await list.send() == .nothingToSend)
        #expect(fixture.listRequestLog.isEmpty)

        try fixture.want("a")
        try fixture.unwant("a")
        #expect(await list.send() == .synced)
        #expect(fixture.listRequestLog == ["find"])
        #expect(try fixture.unsentList.isEmpty)
    }

    @Test("A lost reply is harmless: sending again leaves one copy and one playlist")
    func repeated() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b"])
        fixture.haveList(["b"])
        let list = fixture.wantToListenSync()
        #expect(await list.sync() == .synced)
        try fixture.want("a")
        try fixture.unwant("b")
        // The Server did both, but its replies never arrived.
        fixture.server.playlists[0].bookIDs = ["a"]

        #expect(await list.send() == .synced)

        #expect(fixture.serverList == ["a"])
        #expect(try fixture.unsentList.isEmpty)
        #expect(try fixture.database.wantToListenBookIDs() == ["a"])
    }

    @Test("A remove from a playlist that's gone is done")
    func removeFromGone() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b"])
        fixture.haveList(["a", "b"])
        let list = fixture.wantToListenSync()
        #expect(await list.sync() == .synced)
        fixture.server.playlists = []

        try fixture.unwant("a")
        #expect(await list.send() == .synced)

        #expect(fixture.listRequestLog.last == "remove a")
        #expect(try fixture.unsentList.isEmpty)
        #expect(try fixture.database.wantToListenBookIDs().isEmpty)
    }

    @Test("A Book that's gone from the Server is dropped, and the others in its batch go one at a time")
    func unknownBook() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b", "c"])
        fixture.haveList(["a"])
        let list = fixture.wantToListenSync()
        #expect(await list.sync() == .synced)
        try fixture.want("b", "c")
        fixture.server.books.removeAll { $0.id == "b" }

        #expect(await list.send() == .synced)

        #expect(fixture.listRequestLog.suffix(3) == ["add b,c", "add b", "add c"])
        #expect(fixture.serverList == ["a", "c"])
        #expect(try fixture.unsentList.isEmpty)
        #expect(try fixture.database.wantToListenBookIDs() == ["c", "a"])
    }

    @Test("A change made while its Book is being sent goes with the next send")
    func changedMeanwhile() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b"])
        fixture.haveList(["b"])
        let list = fixture.wantToListenSync()
        #expect(await list.sync() == .synced)
        try fixture.want("a")
        let (database, now) = (fixture.database, fixture.roundedNow)
        fixture.server.beforeHandling { request throws(ServerAPIError) in
            if case .addToPlaylist = request { _ = try? database.setWantToListen(false, forBook: "a", at: now) }
        }

        #expect(await list.send() == .synced)
        #expect(fixture.serverList == ["b", "a"])
        #expect(try fixture.unsentList == ["-a"])
        #expect(try fixture.database.wantToListenBookIDs() == ["b"])

        fixture.server.beforeHandling(nil)
        #expect(await list.send() == .synced)
        #expect(fixture.serverList == ["b"])
    }

    @Test(
        "A send that fails keeps the changes for the next trigger",
        arguments: [
            (ServerAPIError.unreachable("offline"), WantToListenOutcome.unreachable),
            (.unexpectedStatus(500), .failed), (.unreadableResponse, .failed),
        ])
    func failures(error: ServerAPIError, outcome: WantToListenOutcome) async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a"])
        fixture.haveList([])
        let list = fixture.wantToListenSync()
        try fixture.want("a")
        fixture.server.beforeHandling { request throws(ServerAPIError) in
            if case .addToPlaylist = request { throw error }
        }

        #expect(await list.send() == outcome)
        #expect(try fixture.unsentList == ["+a"])
        #expect(try fixture.database.wantToListenBookIDs() == ["a"])

        fixture.server.beforeHandling(nil)
        #expect(await list.send() == .synced)
        #expect(fixture.serverList == ["a"])
    }

    @Test("Needs sign-in and Server too old stop sending, and signed out there's nothing to do")
    func stopped() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a"])
        try fixture.want("a")
        fixture.server.version = "2.35.0"
        let sync = fixture.librarySync()
        #expect(await sync.sync(.manual) == .serverTooOld(found: "2.35.0"))
        #expect(await sync.wantToListen.send() == .serverTooOld(found: "2.35.0"))

        await fixture.auth.signOut()
        #expect(await fixture.wantToListenSync().send() == .needsSignIn)
        #expect(fixture.listRequestLog.isEmpty)
        #expect(try fixture.unsentList == ["+a"])

        try fixture.database.wipe()
        #expect(await fixture.wantToListenSync().send() == .notNeeded)
    }

    @Test("A reply that arrives after signing out isn't stored")
    func signedOutMeanwhile() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a"])
        fixture.haveList(["a"])
        let database = fixture.database
        fixture.server.beforeHandling { request throws(ServerAPIError) in
            if case .playlists = request { try? database.wipe() }
        }

        #expect(await fixture.wantToListenSync().sync() == .notNeeded)
        #expect(try fixture.database.wantToListenPlaylist() == nil)
    }

    // MARK: Fetching

    @Test("Changes made in another client show up, with the last ETag asked for")
    func fetches() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b", "c"])
        fixture.haveList(["a", "b"])
        let list = fixture.wantToListenSync()
        #expect(await list.sync() == .synced)
        #expect(await list.sync() == .synced)  // by id, which gives the ETag

        fixture.server.playlists[0].bookIDs = ["c", "b"]
        #expect(await list.sync() == .synced)
        #expect(try fixture.database.wantToListenBookIDs() == ["b", "c"])

        #expect(await list.sync() == .synced)
        #expect(try fixture.database.wantToListenBookIDs() == ["b", "c"])
        #expect(fixture.listRequestLog == ["find", "get p1", "get p1", "get p1"])
        let etags = fixture.server.requests.compactMap { request -> String? in
            if case .playlist(_, _, let etag, _) = request { etag ?? "none" } else { nil }
        }
        #expect(etags.first == "none")
        #expect(!etags.dropFirst().contains("none"))
        #expect(Set(etags).count == 3)
    }

    @Test("Changes go first, and a list their reply gave isn't fetched again, nor the next time when nothing changed")
    func sendsFirst() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b", "c"])
        fixture.haveList(["a"])
        let list = fixture.wantToListenSync()
        #expect(await list.sync() == .synced)
        fixture.server.playlists[0].bookIDs = ["a", "c"]  // added in another client

        try fixture.want("b")
        #expect(await list.sync() == .synced)

        #expect(fixture.listRequestLog == ["find", "add b"])
        #expect(try fixture.database.wantToListenBookIDs() == ["b", "c", "a"])
    }

    @Test("A list that fails or can't be read is never applied", arguments: [500, 0])
    func failedFetch(status: Int) async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b"])
        fixture.haveList(["a"])
        let list = fixture.wantToListenSync()
        #expect(await list.sync() == .synced)
        fixture.server.playlists[0].bookIDs = ["b"]
        fixture.server.beforeHandling { request throws(ServerAPIError) in
            if case .playlist = request { throw status == 0 ? .unreadableResponse : .unexpectedStatus(status) }
        }

        #expect(await list.sync() == .failed)

        #expect(try fixture.database.wantToListenBookIDs() == ["a"])
    }

    // MARK: With the Library sync

    @Test("Each Library sync fetches the list, after the progress fetch")
    func withLibrarySync() async throws {
        let fixture = try await SignedInFixture(books: [FakeServer.book("a", id: "a")])
        fixture.haveList(["a"])

        #expect(await fixture.librarySync().sync(.launch) == .synced)

        #expect(try fixture.database.wantToListenBookIDs() == ["a"])
        let progress = try #require(
            fixture.server.requests.firstIndex { if case .progress = $0 { true } else { false } })
        let find = try #require(
            fixture.server.requests.firstIndex { if case .playlists = $0 { true } else { false } })
        #expect(progress < find)
    }

    @Test("The list waits for a sync whose progress fetch works")
    func onlyAfterProgress() async throws {
        let fixture = try await SignedInFixture(books: [FakeServer.book("a", id: "a")])
        fixture.haveList(["a"])
        fixture.server.beforeHandling { request throws(ServerAPIError) in
            if case .progress = request { throw .unexpectedStatus(500) }
        }

        #expect(await fixture.librarySync().sync(.launch) == .synced)

        #expect(fixture.listRequestLog.isEmpty)
    }

    @Test("A sync whose progress fetch fails still sends the changes, and takes nothing else from the list")
    func sendsWithoutProgress() async throws {
        let fixture = try await SignedInFixture(books: ["a", "b"].map { FakeServer.book($0, id: $0) })
        fixture.haveList([])
        let sync = fixture.librarySync()
        #expect(await sync.sync(.launch) == .synced)
        try fixture.want("a")
        fixture.server.playlists[0].bookIDs = ["b"]  // added in another client
        fixture.server.beforeHandling { request throws(ServerAPIError) in
            if case .progress = request { throw .unexpectedStatus(500) }
        }
        await fixture.clock.advance(by: .seconds(16 * 60))

        #expect(await sync.sync(.foreground) == .synced)

        #expect(fixture.serverList == ["b", "a"])
        #expect(try fixture.unsentList.isEmpty)
        #expect(try fixture.database.wantToListenBookIDs() == ["a"])
    }

    @Test("Coming back to the foreground soon after a sync sends changes, without fetching the list")
    func foreground() async throws {
        let fixture = try await SignedInFixture(books: [FakeServer.book("a", id: "a")])
        fixture.haveList([])
        let sync = fixture.librarySync()
        #expect(await sync.sync(.launch) == .synced)

        #expect(await sync.sync(.foreground) == .notNeeded)
        #expect(fixture.listRequestLog == ["find"])

        try fixture.want("a")
        #expect(await sync.sync(.foreground) == .notNeeded)
        #expect(fixture.listRequestLog == ["find", "add a"])
    }

    @Test("A Book finished in another client and then put on the list again stays on it")
    func finishedThenListed() async throws {
        let fixture = try await SignedInFixture(books: ["a", "b"].map { FakeServer.book($0, id: $0) })
        fixture.haveList([])
        let sync = fixture.librarySync()
        #expect(await sync.sync(.launch) == .synced)
        fixture.server.progress = [
            FetchedProgress(bookID: "a", position: 3600, isFinished: true, lastUpdate: fixture.ms(60))
        ]
        fixture.server.playlists[0].bookIDs = ["a"]

        // A send's reply already shows the Book, before its progress has been fetched.
        try fixture.want("b")
        #expect(await sync.wantToListen.send() == .synced)
        #expect(await sync.sync(.manual) == .synced)

        #expect(try fixture.database.progress(ofBook: "a")?.isFinished == true)
        #expect(try fixture.database.wantToListenBookIDs() == ["b", "a"])
        #expect(try fixture.unsentList.isEmpty)
        #expect(fixture.serverList == ["a", "b"])
    }

    @Test("A Book started in another client leaves the list here, and then on the Server")
    func startedElsewhere() async throws {
        let fixture = try await SignedInFixture(books: ["a", "b"].map { FakeServer.book($0, id: $0) })
        fixture.haveList(["a", "b"])
        let sync = fixture.librarySync()
        #expect(await sync.sync(.launch) == .synced)
        fixture.server.progress = [
            FetchedProgress(bookID: "a", position: 500, isFinished: false, lastUpdate: fixture.ms(60))
        ]

        #expect(await sync.sync(.manual) == .synced)

        #expect(try fixture.database.wantToListenBookIDs() == ["b"])
        #expect(fixture.serverList == ["b"])
    }

    @Test("A problem with the list doesn't hold up listening sessions or Finished changes")
    func doesNotHoldOutbox() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b"])
        try fixture.want("b")
        try fixture.database.setFinished(true, ofBook: "a", at: fixture.roundedNow)
        let sync = fixture.librarySync()
        // The Server never answers for the list.
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        fixture.server.beforeHandling { request throws(ServerAPIError) in
            if case .playlists = request { for await _ in gate {} }
        }
        let stuck = Task { await sync.wantToListen.send() }

        #expect(await sync.outbox.send() == .sent(delivered: 1, rejected: 0))

        open.finish()
        #expect(await stuck.value == .synced)
    }

    // MARK: A minute after a change

    /// The times the Server got a playlist change.
    final class SendTimes: Sendable {
        private let times = Mutex<[Date]>([])
        var all: [Date] { times.withLock { $0 } }

        /// - Parameter duringFirst: runs while the first change is under way.
        init(_ fixture: SignedInFixture, duringFirst: @escaping @Sendable () throws(ServerAPIError) -> Void = {}) {
            let clock = fixture.clock
            fixture.server.beforeHandling { [weak self] request throws(ServerAPIError) in
                switch request {
                case .addToPlaylist, .removeFromPlaylist:
                    let count = self?.times.withLock { times in
                        times.append(clock.now)
                        return times.count
                    }
                    if count == 1 { try duringFirst() }
                default: break
                }
            }
        }
    }

    func eventually(_ condition: () throws -> Bool) async rethrows {
        for _ in 0..<1000 where try !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// The change has been noticed, and the minute is running.
    func timerStarted(_ fixture: SignedInFixture) async {
        await eventually { fixture.clock.sleeperCount == 1 }
    }

    @Test("Changes are sent together, 60 seconds after the first of them, and at most once a minute")
    func afterAMinute() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b", "c"])
        fixture.haveList([])
        let list = fixture.wantToListenSync()
        #expect(await list.sync() == .synced)
        let times = SendTimes(fixture)
        let start = fixture.clock.now
        let running = Task { await list.sendOnChanges() }
        defer { running.cancel() }

        try fixture.want("a")
        await timerStarted(fixture)
        await fixture.clock.advance(by: .seconds(30))
        try fixture.want("b")
        await fixture.clock.advance(by: .seconds(29))
        #expect(times.all.isEmpty)
        await fixture.clock.advance(by: .seconds(1))
        await eventually { fixture.serverList == ["a", "b"] }
        #expect(times.all == [start.addingTimeInterval(60)])
        await eventually { (try? fixture.unsentList.isEmpty) == true }

        await fixture.clock.advance(by: .seconds(10))
        try fixture.want("c")
        await timerStarted(fixture)
        await fixture.clock.advance(by: .seconds(59))
        #expect(times.all.count == 1)
        await fixture.clock.advance(by: .seconds(1))
        await eventually { fixture.serverList == ["a", "b", "c"] }
        #expect(times.all == [start.addingTimeInterval(60), start.addingTimeInterval(130)])
    }

    @Test("A change made while another trigger is sending waits a full minute from that send")
    func addedDuringRefresh() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b"])
        fixture.haveList([])
        let list = fixture.wantToListenSync()
        #expect(await list.sync() == .synced)
        let start = fixture.clock.now
        let (database, refreshed) = (fixture.database, fixture.roundedNow.addingTimeInterval(50))
        let times = SendTimes(fixture) { () throws(ServerAPIError) in
            _ = try? database.setWantToListen(true, forBook: "b", at: refreshed)
        }
        let running = Task { await list.sendOnChanges() }
        defer { running.cancel() }
        try fixture.want("a")
        await timerStarted(fixture)
        await fixture.clock.advance(by: .seconds(50))

        #expect(await list.sync() == .synced)
        #expect(try fixture.unsentList == ["+b"])
        await fixture.clock.advance(by: .seconds(10))
        await timerStarted(fixture)
        await fixture.clock.advance(by: .seconds(49))
        #expect(times.all == [start.addingTimeInterval(50)])
        await fixture.clock.advance(by: .seconds(1))
        await eventually { fixture.serverList == ["a", "b"] }

        #expect(times.all == [start.addingTimeInterval(50), start.addingTimeInterval(110)])
    }

    @Test("A failed send isn't tried again until the next trigger or change")
    func failedSendWaits() async throws {
        let fixture = try await SignedInFixture()
        try fixture.haveBooks(["a", "b"])
        fixture.haveList([])
        let list = fixture.wantToListenSync()
        #expect(await list.sync() == .synced)
        fixture.server.isReachable = { _ in false }
        let running = Task { await list.sendOnChanges() }
        defer { running.cancel() }

        try fixture.want("a")
        await timerStarted(fixture)
        await fixture.clock.advance(by: .seconds(60))
        await eventually { fixture.listRequestLog.count == 2 }
        await fixture.clock.advance(by: .seconds(600))
        #expect(fixture.listRequestLog == ["find", "add a"])

        fixture.server.isReachable = { _ in true }
        try fixture.want("b")
        await timerStarted(fixture)
        await fixture.clock.advance(by: .seconds(60))
        await eventually { fixture.serverList == ["a", "b"] }
        #expect(fixture.serverList == ["a", "b"])
    }
}
