import Domain
import Foundation
import ServerAPI
import Sync
import Testing

@testable import Store

/// The first syncs after the update that asks for bigger covers (migration `v8-refetch-covers`).
@Suite("Library sync: every cover again after the update")
struct CoverRefetchSyncTests {
    let books = (1...6).map { coveredBook("Book \($0)", id: "\($0)") }

    /// A signed-in Logos that synced its covers before the update.
    func synced() async throws -> (fixture: SignedInFixture, covers: CoverFiles) {
        let fixture = try await SignedInFixture()
        fixture.serve(books)
        let covers = try fixture.coverFiles()
        #expect(await fixture.librarySync(covers: covers).sync(.launch) == .synced)
        return (fixture, covers)
    }

    /// Opens `fixture`'s database as the updated Logos does. The migration changes data only, so taking it out of
    /// the applied ones gives the database as it was before the update.
    func updated(_ fixture: SignedInFixture, covers: CoverFiles) throws -> LibrarySync {
        try fixture.database.pool.write { db in
            try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = 'v8-refetch-covers'")
        }
        let database = try AppDatabase.open(at: fixture.directory.appending(path: "logos.sqlite"))
        return LibrarySync(
            database: database, api: fixture.server, auth: fixture.auth, clock: fixture.clock, covers: covers)
    }

    @Test("The first sync after the update fetches every cover again, once")
    func fetchesEveryCoverAgain() async throws {
        let (fixture, covers) = try await synced()
        fixture.serve(books, coverSuffix: "-900")
        let before = fixture.coverRequests.count
        let sync = try updated(fixture, covers: covers)

        #expect(await sync.sync(.launch) == .synced)
        #expect(await sync.sync(.manual) == .synced)

        #expect(fixture.coverRequests.dropFirst(before).sorted() == books.map(\.id))
        for book in books {
            #expect(try Data(contentsOf: covers.url(forBook: book.id)) == Data("cover-\(book.id)-900".utf8))
        }
    }

    @Test("An interrupted run keeps the old covers it didn't get to, still shown, and the next sync fetches only those")
    func interruptedRunCarriesOn() async throws {
        let (fixture, covers) = try await synced()
        fixture.serve(books, coverSuffix: "-900")
        let sync = try updated(fixture, covers: covers)
        fixture.server.beforeHandling { request throws(ServerAPIError) in
            if case .cover(_, let bookID, _) = request, !["1", "2"].contains(bookID) { throw .unreachable("offline") }
        }
        func old() throws -> [String] {
            try books.map(\.id).filter { try Data(contentsOf: covers.url(forBook: $0)) == Data("cover-\($0)".utf8) }
        }

        _ = await sync.sync(.launch)

        let left = try old()
        #expect(Set(left).isSuperset(of: ["3", "4", "5", "6"]))
        #expect(try Set(fixture.database.coverVersions().keys) == Set(books.map(\.id)))

        fixture.server.beforeHandling(nil)
        let before = fixture.coverRequests.count
        #expect(await sync.sync(.manual) == .synced)

        #expect(fixture.coverRequests.dropFirst(before).sorted() == left)
        #expect(try old().isEmpty)
    }

    @Test("A Not on Server Book keeps the cover it has, and isn't asked for")
    func notOnServerKeepsItsCover() async throws {
        let (fixture, covers) = try await synced()
        let gone = books[0]
        let track = AudioTrack(
            index: 1, ino: "443", relPath: "01.mp3", size: 10, duration: 40, startOffset: 0, mimeType: "audio/mpeg")
        try fixture.database.queueDownload(ofBook: gone.id)
        _ = try fixture.database.startNextDownload()
        try fixture.database.setDownloadFiles([track], ofBook: gone.id)
        try fixture.database.finishDownload(ofBook: gone.id, at: fixture.clock.now)
        fixture.serve(Array(books.dropFirst()), coverSuffix: "-900")
        let sync = try updated(fixture, covers: covers)
        let before = fixture.coverRequests.count

        #expect(await sync.sync(.launch) == .synced)

        #expect(try fixture.database.bookDetail(id: gone.id)?.isNotOnServer == true)
        #expect(!fixture.coverRequests.dropFirst(before).contains(gone.id))
        #expect(try Data(contentsOf: covers.url(forBook: gone.id)) == Data("cover-1".utf8))
        #expect(try fixture.database.coverVersions()[gone.id] == 0)
    }
}
