import Domain
import Foundation
import ServerAPI
import Store
import Sync
import Testing
import UI

extension InProgressModelTests {
    func want(_ id: String) throws {
        try database.setWantToListen(true, forBook: id, at: now)
    }

    @Test("Want to Listen shows at once, newest first; without Books on it there's no section")
    func wantToListenAtOnce() throws {
        #expect(InProgressModel(database: database, clock: TestClock(now: now)).wantToListen.isEmpty)
        try save("done", at: 3600, minutesAgo: 0, finished: true)
        try want("older")
        try want("done")

        let model = InProgressModel(database: database, clock: TestClock(now: now))

        #expect(model.wantToListen.map(\.title) == ["Done", "Older"])
        #expect(model.wantToListen.first?.authorName == "Ada Fixture")
        #expect(model.wantToListen.first?.duration == 3600)
        #expect(model.rows.isEmpty)
    }

    @Test("Want to Listen follows the Store: a Book that's started moves up to the Books in progress")
    func wantToListenFollows() async throws {
        try want("older")
        try want("newer")
        let model = InProgressModel(database: database, clock: TestClock(now: now))
        let observing = Task { await model.observe() }
        defer { observing.cancel() }

        try save("older", at: 1, minutesAgo: 0)
        await eventually { model.rows.map(\.id) == ["older"] }

        #expect(model.rows.map(\.id) == ["older"])
        #expect(model.wantToListen.map(\.id) == ["newer"])
    }

    @Test("Swiping a Book takes it off the list, as of now")
    func swipe() async throws {
        try want("older")
        try want("newer")
        let clock = TestClock(now: now.addingTimeInterval(60))
        let model = InProgressModel(database: database, clock: clock)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }

        model.removeFromWantToListen("older")
        await eventually { model.wantToListen.map(\.id) == ["newer"] }

        #expect(model.wantToListen.map(\.id) == ["newer"])
        let change = try #require(try database.unsentWantToListenChanges().last)
        #expect((change.bookID, change.isAdded, change.changedAt) == ("older", false, clock.now))
    }
}

extension BookDetailModelTests {
    @Test("Book detail's bookmark adds the Book to Want to Listen, then takes it off")
    func bookmark() async throws {
        try database.applyLibraryList([book()], syncedAt: clock.now)
        let model = library().detail(for: "first-light")
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        #expect(model.wantToListenToggle?.title == "Add to Want to Listen")
        #expect(model.wantToListenToggle?.systemImage == "bookmark")

        model.toggleWantToListen()
        await eventually { model.wantToListenToggle == .remove }
        #expect(model.wantToListenToggle?.title == "Remove from Want to Listen")
        #expect(model.wantToListenToggle?.systemImage == "bookmark.fill")
        #expect(try database.wantToListenBookIDs() == ["first-light"])
        #expect(try database.unsentWantToListenChanges().first?.changedAt == clock.now)
        // It opens that way too.
        #expect(library().detail(for: "first-light").wantToListenToggle == .remove)

        model.toggleWantToListen()
        await eventually { model.wantToListenToggle == .add }
        #expect(try database.wantToListenBookIDs().isEmpty)
    }

    @Test("There's no bookmark for a Book that's In Progress; there is for a Finished one")
    func noBookmarkInProgress() async throws {
        try database.applyLibraryList([book()], syncedAt: clock.now)
        let model = library().detail(for: "first-light")
        let observing = Task { await model.progress.observe() }
        defer { observing.cancel() }

        try database.saveProgress(
            BookProgress(bookID: "first-light", position: 5, lastChanged: clock.now, isFinished: false))
        await eventually { model.wantToListenToggle == nil }
        #expect(model.wantToListenToggle == nil)

        try database.setFinished(true, ofBook: "first-light", at: clock.now)
        await eventually { model.wantToListenToggle == .add }
        #expect(model.wantToListenToggle == .add)
    }

    @Test("There's no bookmark for a Book that's Not on Server")
    func noBookmarkNotOnServer() throws {
        try database.applyLibraryList([book()], syncedAt: clock.now)
        try database.queueDownload(ofBook: "first-light")
        _ = try database.startNextDownload()
        try database.finishDownload(ofBook: "first-light", at: clock.now)
        try database.applyLibraryList([], syncedAt: clock.now)

        #expect(library().detail(for: "first-light").wantToListenToggle == nil)
    }
}

extension ListeningReporterTests {
    var listAdds: Int {
        server.requests.filter { if case .addToPlaylist = $0 { true } else { false } }.count
    }

    @Test("Going to the background sends Want to Listen changes in the same background task")
    func listOnBackground() async throws {
        try database.setWantToListen(true, forBook: "first", at: clock.now)

        reporter(player()).enteredBackground()
        await eventually { tasks.ended == 1 }

        #expect(server.playlists.map(\.bookIDs) == [["first"]])
        #expect((tasks.begun, tasks.ended) == (1, 1))
    }

    @Test("Want to Listen changes made offline are sent when the network comes back")
    func listWhenNetworkReturns() async throws {
        let reporter = reporter(player())
        let running = Task { await reporter.run() }
        defer { running.cancel() }
        server.isReachable = { _ in false }
        connectivity.set(false)
        try database.setWantToListen(true, forBook: "first", at: clock.now)

        server.isReachable = { _ in true }
        connectivity.set(true)
        await eventually { listAdds == 1 }

        #expect(server.playlists.map(\.bookIDs) == [["first"]])
    }

    @Test("A Want to Listen change is sent a minute later without another trigger")
    func listAfterAMinute() async throws {
        let reporter = reporter(player())
        let running = Task { await reporter.run() }
        defer { running.cancel() }
        try database.setWantToListen(true, forBook: "first", at: clock.now)

        await clock.advance(by: .seconds(60))
        await eventually { listAdds == 1 }

        #expect(server.playlists.map(\.bookIDs) == [["first"]])
    }
}

extension SignOutModelTests {
    @Test("Signing out sends Want to Listen changes first, and counts the ones that couldn't be sent")
    func wantToListen() async throws {
        let app = try await SignedInApp()
        try app.database.setWantToListen(true, forBook: "first", at: app.clock.now)
        let model = app.signOutModel()

        await model.start()

        #expect(app.server.playlists.map(\.bookIDs) == [["first"]])
        #expect(model.step.unsentWantToListen == 0)
        model.cancel()

        app.server.isReachable = { _ in false }
        try app.database.setWantToListen(true, forBook: "second", at: app.clock.now)
        await model.start()
        #expect(model.step.unsentWantToListen == 1)
    }

    @Test("The confirmation names the Want to Listen changes that would be lost, with whatever else would be")
    func wantToListenMessage() {
        func message(sessions: Int = 0, finished: Int = 0, list: Int) -> String {
            SignOutModel.message(
                for: SignOutSummary(
                    downloadCount: 0, downloadBytes: 0, unsentSessionCount: sessions,
                    unsentFinishedChangeCount: finished, unsentWantToListenChangeCount: list))
        }
        #expect(message(list: 1).hasPrefix("1 Want to Listen change couldn't be sent to the Server and will be lost."))
        #expect(
            message(sessions: 2, finished: 1, list: 3).hasPrefix(
                "2 listening sessions, 1 Finished change and 3 Want to Listen changes couldn't be sent"))
        #expect(message(sessions: 1, finished: 2, list: 0).hasPrefix("1 listening session and 2 Finished changes"))
    }
}

extension SignOutModel.Step {
    fileprivate var unsentWantToListen: Int? {
        if case .confirming(let summary) = self { summary.unsentWantToListenChangeCount } else { nil }
    }
}
