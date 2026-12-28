import Domain
import Foundation
import ServerAPI
import Testing

/// The fake Server's playlists, held to what audiobookshelf 2.37.1 does (section 3 and 4 of the playlist findings;
/// `WantToListenIntegrationTests` checks the same against the real one).
@Suite("The fake Server's playlists")
struct FakeServerPlaylistTests {
    let server = FakeServer(clock: TestClock(now: Date(timeIntervalSince1970: 1_800_000_000)))
    let token: String

    init() {
        token = server.issueTokens(for: .listener).tokens.accessToken
        server.books = ["a", "b", "c"].map { FakeServer.book($0, id: $0) }
    }

    func create(_ name: String = "Want to Listen") async throws -> ServerPlaylist {
        try await server.createPlaylist(
            named: name, inLibrary: "library-books", on: server.address, accessToken: token)
    }

    func add(_ books: [String], to id: String) async throws -> ServerPlaylist {
        try await server.addToPlaylist(id, bookIDs: books, on: server.address, accessToken: token)
    }

    func remove(_ books: [String], from id: String) async throws -> ServerPlaylist {
        try await server.removeFromPlaylist(id, bookIDs: books, on: server.address, accessToken: token)
    }

    func read(_ id: String, etag: String? = nil) async throws -> ServerPlaylist? {
        try await server.playlist(id, etag: etag, on: server.address, accessToken: token)
    }

    @Test("New Books go last, ones already there are skipped, and so are removes of ones that aren't")
    func batches() async throws {
        let id = try await create().id
        #expect(try await add(["b", "a"], to: id).bookIDs == ["b", "a"])
        #expect(try await add(["a", "c"], to: id).bookIDs == ["b", "a", "c"])
        #expect(try await remove(["a", "gone"], from: id).bookIDs == ["b", "c"])
        #expect(try await read(id)?.bookIDs == ["b", "c"])
    }

    @Test("Removing the last Book answers 200 with no Books and deletes the playlist")
    func deletesWhenEmptied() async throws {
        let id = try await create().id
        _ = try await add(["a"], to: id)

        #expect(try await remove(["a"], from: id).bookIDs == [])

        #expect(server.playlists.isEmpty)
        await #expect(throws: ServerAPIError.unexpectedStatus(404)) { try await read(id) }
        await #expect(throws: ServerAPIError.unexpectedStatus(404)) { try await add(["a"], to: id) }
        await #expect(throws: ServerAPIError.unexpectedStatus(404)) { try await remove(["a"], from: id) }
    }

    @Test("A playlist created empty stays, also when a remove finds nothing to take off")
    func emptyStays() async throws {
        let id = try await create().id
        _ = try await remove(["a"], from: id)
        #expect(try await read(id)?.bookIDs == [])
    }

    @Test("One unknown Book turns down the whole batch, and so does an empty batch")
    func turnsDownBatch() async throws {
        let id = try await create().id
        await #expect(throws: ServerAPIError.unexpectedStatus(400)) { try await add(["a", "gone"], to: id) }
        await #expect(throws: ServerAPIError.unexpectedStatus(400)) { try await add([], to: id) }
        await #expect(throws: ServerAPIError.unexpectedStatus(400)) { try await remove([], from: id) }
        #expect(try await read(id)?.bookIDs == [])
    }

    @Test("Creating again makes a second playlist with the same name")
    func createsAgain() async throws {
        let first = try await create()
        let second = try await create()
        #expect(first.id != second.id)
        #expect(server.playlists.count == 2)
        let listed = try await server.playlists(
            inLibrary: "library-books", on: server.address, accessToken: token)
        #expect(Set(listed.map(\.id)) == [first.id, second.id])
    }

    @Test("The last ETag gets a 304 (no playlist) until something on it changes; a change answers with the new one")
    func etag() async throws {
        let id = try await create().id
        let added = try await add(["a"], to: id)
        let read = try #require(try await read(id))
        #expect(read.etag != nil)
        #expect(added.etag == read.etag)
        #expect(try await self.read(id, etag: read.etag) == nil)

        _ = try await add(["b"], to: id)
        let changed = try #require(try await self.read(id, etag: read.etag))
        #expect(changed.bookIDs == ["a", "b"])

        // An edit to a listed Book is in the reply too, so it counts as a change.
        server.books = [FakeServer.book("a", id: "a", updatedAt: 1_800_000_000_000), FakeServer.book("b", id: "b")]
        #expect(try await self.read(id, etag: changed.etag) != nil)
    }

    @Test("A Book deleted from the Server leaves its playlists, and takes one it empties with it")
    func bookDeleted() async throws {
        let both = try await create().id
        _ = try await add(["a", "b"], to: both)
        let only = try await create().id
        _ = try await add(["a"], to: only)

        server.books.removeAll { $0.id == "a" }

        #expect(server.playlists.map(\.id) == [both])
        #expect(server.playlists.first?.bookIDs == ["b"])
    }
}
