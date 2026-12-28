import Domain
import Foundation
import Playback
import ServerAPI
import Store
import Sync
import Testing
import UI

@Suite("Explore")
@MainActor
struct ExploreModelTests {
    let clock = TestClock(now: Date(timeIntervalSince1970: 1_800_000_000))
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let database: AppDatabase
    let covers: CoverImages
    let coverFiles: CoverFiles
    let player: Player

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = try AppDatabase.open(at: directory.appending(path: "logos.sqlite"))
        coverFiles = try CoverFiles(directory: directory.appending(path: "Covers"))
        covers = CoverImages(database: database, files: coverFiles)
        player = Player(
            database: database, files: try DownloadFiles(directory: directory.appending(path: "Downloads")),
            audio: FakeAudioPlayer(), clock: clock)
    }

    func book(
        _ id: String, saga: String? = nil, duration: Double = 3600, description: String? = nil,
        genres: [String] = [], narrator: String = ""
    ) -> BookData {
        BookData(
            book: ListedBook(
                id: id, mediaID: "media-\(id)", title: id.capitalized, subtitle: nil, authorName: "Ada Fixture",
                authorNameLF: "Fixture, Ada", narratorName: narrator, seriesName: saga.map { "Saga #\($0)" } ?? "",
                description: description, publishedYear: "2001", genres: genres,
                addedAt: Date(timeIntervalSince1970: 0), updatedAt: 5, duration: duration, size: 1, hasCover: true),
            chapters: [], tracks: [],
            series: saga.map { [SeriesMembership(seriesID: "saga", name: "Saga", sequence: $0)] } ?? [])
    }

    /// Makes these the Library's Books, with their Series data.
    func store(_ books: [BookData]) throws {
        try database.applyLibraryList(books.map(\.book), syncedAt: clock.now)
        try database.applyBookData(books)
    }

    func model() -> ExploreModel {
        ExploreModel(database: database, clock: clock, player: player, covers: covers)
    }

    /// A model that's ready to show its cards.
    func prepared() async -> ExploreModel {
        let model = model()
        await model.prepare()
        return model
    }

    func eventually(_ condition: () throws -> Bool) async rethrows {
        for _ in 0..<200 where try !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: The cards

    @Test("The card on top has the Book's details for both sides")
    func card() async throws {
        try store([
            book(
                "dune", saga: "1", duration: 7 * 3600 + 5 * 60, description: "<p>Sand &amp; spice.</p><p>Worms.</p>",
                genres: ["Fiction", "Classics"], narrator: "Nell Narrator")
        ])

        let card = try #require(await prepared().top)

        #expect(card.title == "Dune")
        #expect(card.author == "Ada Fixture")
        #expect(card.series == "Saga #1")
        #expect(card.duration == "7 h 5 min")
        #expect(card.descriptionLine == "Sand & spice. Worms.")
        #expect(card.narrator == "Nell Narrator")
        #expect(card.year == "2001")
        #expect(card.genres == "Fiction, Classics")
        #expect(card.description == "Sand & spice.\n\nWorms.")
    }

    @Test("A card reads title, author, Series and duration in words, and leaves out the description")
    func spokenCard() async throws {
        try store([book("dune", saga: "1.5", duration: 7 * 3600 + 5 * 60, description: "Sand and spice.")])

        let card = try #require(await prepared().top)

        #expect(card.spoken == "Dune, Ada Fixture, Saga #1.5, 7 hours, 5 minutes")
    }

    @Test(
        "The duration that's read is the one that's shown, and what a Book doesn't have is left out",
        arguments: [
            (3600, "1 h 0 min", "Dune, Ada Fixture, 1 hour"),
            (3661, "1 h 1 min", "Dune, Ada Fixture, 1 hour, 1 minute"),
            (2 * 3600 - 20, "2 h 0 min", "Dune, Ada Fixture, 2 hours"),
            (45 * 60, "45 min", "Dune, Ada Fixture, 45 minutes"),
            (0, "", "Dune, Ada Fixture"),
        ] as [(Double, String, String)])
    func spokenDuration(seconds: Double, shown: String, spoken: String) async throws {
        try store([book("dune", duration: seconds)])

        let card = try #require(await prepared().top)

        #expect(card.duration == shown)
        #expect(card.spoken == spoken)
    }

    @Test("Before it's prepared there are no cards, and nothing is said about the Library either")
    func preparing() async throws {
        try store([book("a")])
        let model = model()
        #expect(model.content == .preparing)
        #expect(model.top == nil)

        await model.prepare()

        #expect(model.content == .cards)
    }

    // MARK: Answers

    @Test("Each answer is written at once and brings up the next card")
    func answers() async throws {
        try store([book("a"), book("b"), book("c")])
        let model = await prepared()

        let wanted = try #require(model.top?.id)
        #expect(model.give(.wantToListen, to: wanted))
        #expect(try database.wantToListenBookIDs() == [wanted])
        #expect(try database.unsentWantToListenChanges().first?.changedAt == clock.now)

        let later = try #require(model.top?.id)
        #expect(later != wanted)
        #expect(model.give(.notNow, to: later))
        #expect(try database.exploreBook(later)?.isNotNow == true)
        #expect(try database.progress(ofBook: later) == nil)

        let listened = try #require(model.top?.id)
        #expect(Set([wanted, later, listened]).count == 3)
        #expect(model.give(.alreadyListened, to: listened))
        #expect(
            try database.progress(ofBook: listened)
                == BookProgress(bookID: listened, position: 3600, lastChanged: clock.now, isFinished: true))
        #expect(model.content == .noBooksLeft)
    }

    /// What can happen to the Book on the top card while it's showing.
    enum Change: CaseIterable {
        case started, finished, putOnWantToListen, removedFromServer, notOnServer
    }

    func make(_ change: Change, to bookID: String) throws {
        let others = try database.libraryRows().map(\.id).filter { $0 != bookID }
        switch change {
        case .started:
            try database.applyFetchedProgress([
                FetchedProgress(
                    bookID: bookID, position: 700, isFinished: false, lastUpdate: clock.now.millisecondsSince1970)
            ])
        case .finished: try database.setFinished(true, ofBook: bookID, at: clock.now - 60)
        case .putOnWantToListen: try database.setWantToListen(true, forBook: bookID, at: clock.now - 60)
        case .removedFromServer: try database.applyLibraryList(others.map { book($0).book }, syncedAt: clock.now)
        case .notOnServer:
            try database.queueDownload(ofBook: bookID)
            _ = try database.startNextDownload()
            try database.finishDownload(ofBook: bookID, at: clock.now)
            try database.applyLibraryList(others.map { book($0).book }, syncedAt: clock.now)
        }
    }

    @Test(
        "An answer to an outdated card writes nothing, isn't in Undo, and only moves on to the next card",
        arguments: Change.allCases, ExploreAnswer.allCases)
    func outdated(change: Change, answer: ExploreAnswer) async throws {
        try store([book("a"), book("b")])
        let model = await prepared()
        let top = try #require(model.top?.id)
        try make(change, to: top)
        let before = try database.exploreBook(top)
        let unsent = try database.unsentWantToListenChanges()

        #expect(!model.give(answer, to: top))

        #expect(try database.exploreBook(top) == before)
        #expect(try database.unsentWantToListenChanges() == unsent)
        #expect(model.undoTitle == nil)
        #expect(model.content == .cards)
        #expect(model.top?.id != top)
    }

    @Test(
        "An answer given while a sync is writing the Book's new position changes nothing",
        arguments: ExploreAnswer.allCases)
    func answerDuringWrite(answer: ExploreAnswer) async throws {
        try store([book("a"), book("b")])
        let model = await prepared()
        let top = try #require(model.top?.id)
        let playing = BookProgress(bookID: top, position: 700, lastChanged: clock.now + 60, isFinished: false)

        let counted = try await database.whileWriting(playing) { model.give(answer, to: top) }

        #expect(!counted)
        #expect(try database.progress(ofBook: top) == playing)
        #expect(try database.exploreBook(top)?.isNotNow == false)
        #expect(try database.unsentWantToListenChanges().isEmpty)
        #expect(model.undoTitle == nil)
        #expect(model.top?.id != top)
    }

    @Test("An answer counts only for the card on top: a second swipe on the same card doesn't land on the next one")
    func onlyTheTopCard() async throws {
        try store([book("a"), book("b"), book("c")])
        let model = await prepared()
        let first = try #require(model.top?.id)
        model.give(.wantToListen, to: first)
        let second = try #require(model.top?.id)

        #expect(!model.give(.notNow, to: first))

        #expect(model.top?.id == second)
        #expect(try database.exploreOffer().notNowCount == 0)
    }

    @Test("Undo names the answer it takes back and the Book")
    func undoTitle() async throws {
        try store([book("dune")])
        let model = await prepared()
        #expect(model.undoTitle == nil)

        model.give(.notNow, to: "dune")

        #expect(model.undoTitle == "Undo Not Now, Dune")
    }

    // MARK: Following the database

    /// Explore on screen, until the task is cancelled.
    func onScreen(_ model: ExploreModel) -> Task<Void, Never> {
        Task { await model.follow() }
    }

    @Test("While Explore is on screen the card on top stays, and the ones underneath follow the Library")
    func topStays() async throws {
        try store([book("a"), book("b"), book("c"), book("aside")])
        try database.setNotNow(true, forBook: "aside")
        let model = await prepared()
        let showing = onScreen(model)
        defer { showing.cancel() }
        let before = model.cards.map(\.id)
        try #require(before.count == 3)
        // Once it hears about this, Explore is open: the card on top has been checked.
        try database.setNotNow(false, forBook: "aside")
        try database.setFinished(true, ofBook: "aside", at: clock.now)
        await eventually { model.notNowCount == 0 }

        try make(.started, to: before[0])
        try make(.finished, to: before[1])
        await eventually { model.cards.count == 2 }

        #expect(model.cards.map(\.id) == [before[0], before[2]])
    }

    @Test("A Book that arrives while a card is showing goes in underneath")
    func arrives() async throws {
        try store([book("a")])
        let model = await prepared()
        let showing = onScreen(model)
        defer { showing.cancel() }

        try store([book("a"), book("b")])
        await eventually { model.cards.count == 2 }

        #expect(model.cards.map(\.id) == ["a", "b"])
    }

    @Test("A sync that changes nothing but the Books' details changes their cards, also the one that's showing")
    func detailsFollow() async throws {
        try store([book("a"), book("b"), book("aside")])
        try database.setNotNow(true, forBook: "aside")
        let model = await prepared()
        let showing = onScreen(model)
        defer { showing.cancel() }
        // Once it hears about this, Explore is open.
        try database.setFinished(true, ofBook: "aside", at: clock.now)
        await eventually { model.notNowCount == 0 }
        #expect(model.cards.map(\.duration) == ["1 h 0 min", "1 h 0 min"])

        try store([book("a", duration: 7200), book("b", duration: 7200), book("aside")])
        await eventually { model.cards.map(\.duration) == ["2 h 0 min", "2 h 0 min"] }
        #expect(model.cards.map(\.duration) == ["2 h 0 min", "2 h 0 min"])

        // A card that came up since is followed too.
        model.give(.notNow, to: try #require(model.top?.id))
        await eventually { model.notNowCount == 1 }
        try store([book("a", duration: 10800), book("b", duration: 10800), book("aside")])
        await eventually { model.top?.duration == "3 h 0 min" }
        #expect(model.top?.duration == "3 h 0 min")
    }

    @Test("When the listener comes back to Explore, a card whose Book is no longer offered is replaced")
    func comingBack() async throws {
        try store([book("a"), book("b"), book("c")])
        let model = await prepared()
        let before = model.cards.map(\.id)
        let first = onScreen(model)
        first.cancel()
        await first.value

        try make(.started, to: before[0])
        // Not on screen, so nothing is followed.
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.cards.map(\.id) == before)

        let second = onScreen(model)
        defer { second.cancel() }
        await eventually { model.top?.id == before[1] }
        #expect(model.cards.map(\.id) == Array(before.dropFirst()))
    }

    @Test("Opened before it was prepared, Explore gets its cards on its own")
    func openedEarly() async throws {
        try store([book("a"), book("b")])
        let model = model()
        let showing = onScreen(model)
        defer { showing.cancel() }

        await eventually { model.cards.count == 2 }
        await model.prepare()

        #expect(Set(model.cards.map(\.id)) == ["a", "b"])
    }

    @Test("Going through many cards quickly, no answered card comes back and every answer can be undone")
    func quickly() async throws {
        let ids = (1...40).map { "book-\($0)" }
        try store(ids.map { book($0) })
        let model = await prepared()
        let showing = onScreen(model)
        defer { showing.cancel() }

        var answered: [String] = []
        while answered.count < ids.count {
            await eventually { model.top != nil }
            let id = try #require(model.top?.id)
            #expect(model.give(answered.count.isMultiple(of: 2) ? .notNow : .wantToListen, to: id))
            answered.append(id)
            // Now and then long enough for the database to catch up.
            if answered.count.isMultiple(of: 5) { try await Task.sleep(for: .milliseconds(15)) }
        }

        #expect(answered.sorted() == ids.sorted())
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.content == .noBooksLeft)
        #expect(model.undoTitle?.hasSuffix(", \(answered[39].capitalized)") == true)
    }

    // MARK: The reset and the empty states

    @Test("The reset offers the Not Now Books again under the card on top, and touches nothing else")
    func reset() async throws {
        try store(["a", "b", "c", "d", "wanted", "listened"].map { book($0) })
        try database.setWantToListen(true, forBook: "wanted", at: clock.now)
        try database.setFinished(true, ofBook: "listened", at: clock.now)
        let model = await prepared()
        let showing = onScreen(model)
        defer { showing.cancel() }
        #expect(model.notNowCount == 0)
        for _ in 1...3 { model.give(.notNow, to: try #require(model.top?.id)) }
        await eventually { model.notNowCount == 3 }
        #expect(model.resetTitle == "Offer 3 Not Now Books again")
        let top = try #require(model.top?.id)

        model.reset()
        await eventually { model.cards.count == 3 }

        #expect(model.top?.id == top)
        #expect(model.notNowCount == 0)
        #expect(model.undoTitle == nil)
        #expect(try database.exploreOffer().bookIDs == ["a", "b", "c", "d"])
        #expect(try database.wantToListenBookIDs() == ["wanted"])
        #expect(try database.progress(ofBook: "listened")?.isFinished == true)
    }

    @Test("With no Books left, the reset brings the cards back")
    func resetAtTheEnd() async throws {
        try store([book("a")])
        let model = await prepared()
        let showing = onScreen(model)
        defer { showing.cancel() }
        model.give(.notNow, to: "a")
        #expect(model.content == .noBooksLeft)
        await eventually { model.notNowCount == 1 }
        #expect(model.resetTitle == "Offer 1 Not Now Book again")

        model.reset()
        await eventually { model.content == .cards }

        #expect(model.top?.id == "a")
    }

    @Test("An empty Library says so, until its first Books arrive")
    func emptyLibrary() async throws {
        let model = await prepared()
        let showing = onScreen(model)
        defer { showing.cancel() }
        await eventually { model.content == .noBooksYet }
        #expect(model.content == .noBooksYet)

        try store([book("a")])
        await eventually { model.content == .cards }

        #expect(model.top?.id == "a")
    }

    @Test("“No Books yet” never shows over Books that came in while the listener was in another tab")
    func filledMeanwhile() async throws {
        let model = await prepared()  // just signed in: the first sync has only begun
        try store([book("a")])
        #expect(model.content == .preparing)
        let first = onScreen(model)
        await eventually { model.content != .preparing }
        #expect(model.content == .cards)
        first.cancel()
        await first.value
    }

    @Test("Nor when it was right the last time Explore was open")
    func filledBetweenVisits() async throws {
        let model = await prepared()
        let first = onScreen(model)
        await eventually { model.content == .noBooksYet }
        #expect(model.content == .noBooksYet)
        first.cancel()
        await first.value

        try store([book("a")])
        #expect(model.content == .preparing)
        let second = onScreen(model)
        defer { second.cancel() }
        await eventually { model.content != .preparing }

        #expect(model.content == .cards)
    }

    // MARK: Launch

    @Test("A signed-in launch has Explore, which reads nothing until it's prepared after the first frame")
    func launch() async throws {
        try store([book("a")])
        let makeSync = { (identity: ServerIdentity) -> LibrarySync in
            let server = FakeServer(clock: clock)
            let auth = Auth(server: identity.serverURL, api: server, tokenStore: InMemoryTokenStore(), clock: clock)
            return LibrarySync(database: database, api: server, auth: auth, clock: clock)
        }
        let signedOut = LaunchModel(database: database, makeLibrarySync: makeSync, covers: coverFiles)
        #expect(signedOut.explore == nil)
        #expect(signedOut.coverImages == nil)

        try database.saveServerIdentity(
            ServerIdentity(
                serverURL: URL(string: "https://abs.example.com")!, userID: "u", username: "listener",
                libraryID: "library-books", libraryName: "Audiobooks"))
        let launch = LaunchModel(database: database, makeLibrarySync: makeSync, player: player, covers: coverFiles)
        #expect(launch.coverImages != nil)
        let explore = try #require(launch.explore)
        #expect(explore.content == .preparing)

        await explore.prepare()
        #expect(explore.top?.id == "a")
    }

    // MARK: Undo

    @Test("Undo takes back one answer at a time, latest first, and puts its card back on top")
    func undo() async throws {
        try store([book("a"), book("b"), book("c")])
        let model = await prepared()
        let ids = model.cards.map(\.id)
        model.give(.wantToListen, to: ids[0])
        model.give(.alreadyListened, to: ids[1])
        model.give(.notNow, to: ids[2])
        #expect(model.content == .noBooksLeft)

        #expect(model.undo()?.answer == .notNow)
        #expect(model.top?.id == ids[2])
        #expect(try database.exploreBook(ids[2])?.isNotNow == false)

        await clock.advance(by: .seconds(5))
        #expect(model.undo() == GivenAnswer(.alreadyListened, bookID: ids[1], progress: finished(ids[1], ago: 5)))
        #expect(model.top?.id == ids[1])
        #expect(
            try database.progress(ofBook: ids[1])
                == BookProgress(bookID: ids[1], position: 0, lastChanged: clock.now, isFinished: false))

        #expect(model.undo()?.answer == .wantToListen)
        #expect(model.top?.id == ids[0])
        #expect(try database.wantToListenBookIDs().isEmpty)
        #expect(model.undoTitle == nil)
        #expect(model.undo() == nil)
        #expect(try database.exploreOffer().bookIDs == Set(ids))
    }

    func finished(_ bookID: String, ago seconds: TimeInterval) -> BookProgress {
        BookProgress(bookID: bookID, position: 3600, lastChanged: clock.now - seconds, isFinished: true)
    }

    @Test("A Book marked as listened and then played keeps its position: Undo goes on to the answer before it")
    func undoNeverLosesPlace() async throws {
        try store([book("a"), book("b"), book("c")])
        let model = await prepared()
        let ids = model.cards.map(\.id)
        model.give(.notNow, to: ids[0])
        model.give(.alreadyListened, to: ids[1])
        let playing = BookProgress(bookID: ids[1], position: 700, lastChanged: clock.now + 60, isFinished: false)
        try database.saveProgress(playing)

        // Explore hasn't heard about it, so Undo has to look.
        #expect(model.undo() == GivenAnswer(.notNow, bookID: ids[0]))

        #expect(try database.progress(ofBook: ids[1]) == playing)
        #expect(model.top?.id == ids[0])
        #expect(model.undo() == nil)
        #expect(try database.progress(ofBook: ids[1]) == playing)
    }

    @Test(
        "Undo while a sync is writing the Book's new position leaves the Book alone",
        arguments: ExploreAnswer.allCases)
    func undoDuringWrite(answer: ExploreAnswer) async throws {
        try store([book("a")])
        let model = await prepared()
        #expect(model.give(answer, to: "a"))
        let playing = BookProgress(bookID: "a", position: 700, lastChanged: clock.now + 60, isFinished: false)

        let undone = try await database.whileWriting(playing) { model.undo() }

        #expect(undone == nil)
        #expect(try database.progress(ofBook: "a") == playing)
        #expect(try database.exploreBook("a")?.isNotNow == (answer == .notNow))
        #expect(model.undoTitle == nil)
        #expect(model.content == .noBooksLeft)
    }

    @Test("While Explore is on screen, an answer drops out of Undo as soon as its Book changes")
    func undoFollows() async throws {
        try store([book("a"), book("b"), book("c")])
        let model = await prepared()
        let showing = onScreen(model)
        defer { showing.cancel() }
        let ids = model.cards.map(\.id)
        model.give(.notNow, to: ids[0])
        model.give(.wantToListen, to: ids[1])
        #expect(model.undoTitle == "Undo Want to Listen, \(ids[1].capitalized)")

        try database.setWantToListen(false, forBook: ids[1], at: clock.now)
        await eventually { model.undoTitle?.contains("Not Now") == true }

        #expect(model.undoTitle == "Undo Not Now, \(ids[0].capitalized)")
    }

    // MARK: The next card is ready

    /// Stores the Books, each with a cover on the phone, and prepares a model that knows about them.
    func preparedWithCovers(_ books: [BookData]) async throws -> (model: ExploreModel, isReady: (String) -> Bool) {
        try store(books)
        for data in books {
            try coverFiles.save(CoverImagesTests.jpeg, forBook: data.book.id)
            try database.setCoverVersion(data.book.updatedAt, forBook: data.book.id)
        }
        let covers = CoverImages(database: database, files: coverFiles)
        let model = ExploreModel(database: database, clock: clock, player: player, covers: covers)
        await model.prepare()
        return (
            model, { covers.cachedImage(forBook: $0, maxPixelSize: ExploreCard.coverPixelSize) != nil }
        )
    }

    @Test("The first card's cover is decoded before Explore is opened, and the next one's while it's showing")
    func coverUnderneath() async throws {
        let (model, isReady) = try await preparedWithCovers([book("a"), book("b"), book("c")])
        let ids = model.cards.map(\.id)
        #expect(isReady(ids[0]))
        #expect(!isReady(ids[1]))

        let showing = onScreen(model)
        defer { showing.cancel() }
        await eventually { isReady(ids[1]) }

        #expect(isReady(ids[1]))
    }

    @Test("Opening Explore is over once the first card's cover can be drawn, or at once if its Book has none")
    func topCoverReady() async throws {
        let (model, isReady) = try await preparedWithCovers([book("a"), book("b")])
        model.give(.notNow, to: try #require(model.top?.id))
        let top = try #require(model.top?.id)
        #expect(!isReady(top))

        await model.topCoverReady()

        #expect(isReady(top))
        await self.model().topCoverReady()  // no card yet
        await prepared().topCoverReady()  // its covers haven't arrived
    }

    @Test("After Already Listened the next Book in the Series is there at once, with its cover; Undo takes it away")
    func nextInSeries() async throws {
        let (model, isReady) = try await preparedWithCovers(
            [book("one", saga: "1"), book("two", saga: "2"), book("three", saga: "3")])
        let showing = onScreen(model)
        defer { showing.cancel() }
        #expect(model.cards.map(\.id) == ["one"])
        await eventually { isReady("two") }

        model.give(.alreadyListened, to: "one")
        // At once: nothing has been read from the database in between.
        #expect(model.top?.title == "Two")
        #expect(isReady("two"))
        await eventually { isReady("three") }
        #expect(isReady("three"))
        #expect(isReady("one"))  // for Undo

        model.undo()
        #expect(model.cards.map(\.id) == ["one"])
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.cards.map(\.id) == ["one"])
    }
}

extension AppDatabase {
    /// Runs `action` while someone else, a sync say, is in the middle of writing `progress`: what `action` reads is from
    /// before that, and what it writes comes after it.
    @MainActor
    func whileWriting<T>(_ progress: BookProgress, _ action: () -> T) async throws -> T {
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let acting = DispatchSemaphore(value: 0)
        let writing = Task.detached {
            try saveProgress(progress, listening: false) { _ in
                start.finish()
                acting.wait()
                Thread.sleep(forTimeInterval: 0.05)  // time for `action` to read
                return true
            }
        }
        for await _ in started {}
        acting.signal()
        let result = action()
        #expect(try await writing.value)
        return result
    }
}

extension DownloadsModelTests {
    /// The Book loaded in the player, paused at its start, on the top card in Explore.
    func exploreWithLoadedBook(_ audio: FakeAudioPlayer) async throws -> (ExploreModel, Player) {
        await downloaded("first")
        let player = try player(audio)
        await player.play(bookID: "first")
        player.pause()
        for id in try database.bookIDs() where id != "first" { try database.setNotNow(true, forBook: id) }
        let explore = ExploreModel(database: database, clock: clock, player: player, covers: nil)
        await explore.prepare()
        #expect(explore.top?.id == "first")
        return (explore, player)
    }

    @Test("Already Listened goes through the player, so a Book that's loaded there is Finished there too; so does Undo")
    func alreadyListenedThroughPlayer() async throws {
        let (explore, player) = try await exploreWithLoadedBook(FakeAudioPlayer())

        #expect(explore.give(.alreadyListened, to: "first"))
        #expect(player.isFinished)

        #expect(explore.undo()?.answer == .alreadyListened)
        #expect(!player.isFinished)
        #expect(player.position == 0)
    }

    @Test("A Book marked as listened and then played from the mini-player keeps its position when Undo is tapped")
    func undoAfterPlaying() async throws {
        let audio = FakeAudioPlayer()
        let (explore, player) = try await exploreWithLoadedBook(audio)
        explore.give(.alreadyListened, to: "first")
        player.play()
        // Once the player is back at the start.
        await eventually {
            audio.advance(to: 12)
            return player.position == 12
        }
        player.pause()

        #expect(explore.undo() == nil)

        #expect(player.position == 12)
        #expect(try database.progress(ofBook: "first")?.position == 12)
    }

    @Test("Undo while a sync is writing the position of the Book loaded in the player leaves both alone")
    func loadedDuringWrite() async throws {
        let (explore, player) = try await exploreWithLoadedBook(FakeAudioPlayer())
        explore.give(.alreadyListened, to: "first")
        let elsewhere = BookProgress(bookID: "first", position: 700, lastChanged: clock.now + 60, isFinished: false)

        let undone = try await database.whileWriting(elsewhere) { explore.undo() }

        #expect(undone == nil)
        #expect(try database.progress(ofBook: "first") == elsewhere)
        // Nothing moved in the player either: it hears about the new position itself (`observePickUps()`).
        #expect(player.isFinished)
    }

    @Test("An answer while a sync is writing the position of the Book loaded in the player changes nothing")
    func loadedAnswerDuringWrite() async throws {
        let (explore, player) = try await exploreWithLoadedBook(FakeAudioPlayer())
        let elsewhere = BookProgress(bookID: "first", position: 700, lastChanged: clock.now + 60, isFinished: false)

        let counted = try await database.whileWriting(elsewhere) { explore.give(.alreadyListened, to: "first") }

        #expect(!counted)
        #expect(try database.progress(ofBook: "first") == elsewhere)
        #expect(!player.isFinished)
        #expect(player.position == 0)
    }
}
