import Domain
import Foundation
import ServerAPI
import Store
import Sync
import Testing

/// Each test has a listener of its own, so it starts without playlists, and the Books other suites play as the shared
/// listener aren't In Progress here.
@Suite(
    "Want to Listen against the Docker Server",
    .enabled(if: IntegrationServer.isConfigured, "run scripts/integration-test.sh")
)
struct WantToListenIntegrationTests {
    /// A new listener, signed in with a synced Library.
    struct Signed {
        let database: AppDatabase
        let identity: ServerIdentity
        let auth: Auth
        let sync: LibrarySync
        let directory: URL
        let client = AudiobookshelfClient()

        func book(_ title: String) throws -> String {
            try #require(try database.libraryRows().first { $0.title == title }).id
        }

        func want(_ wants: Bool = true, _ bookIDs: String...) throws {
            for bookID in bookIDs { try database.setWantToListen(wants, forBook: bookID, at: Date()) }
        }

        /// The listener's playlists as the Server has them.
        func playlists() async throws -> [ServerPlaylist] {
            try await call { token throws(ServerAPIError) in
                try await client.playlists(inLibrary: identity.libraryID, on: identity.serverURL, accessToken: token)
            }
        }

        func create(_ name: String) async throws -> ServerPlaylist {
            try await call { token throws(ServerAPIError) in
                try await client.createPlaylist(
                    named: name, inLibrary: identity.libraryID, on: identity.serverURL, accessToken: token)
            }
        }

        func add(_ bookIDs: [String], to id: String) async throws -> ServerPlaylist {
            try await call { token throws(ServerAPIError) in
                try await client.addToPlaylist(id, bookIDs: bookIDs, on: identity.serverURL, accessToken: token)
            }
        }

        func remove(_ bookIDs: [String], from id: String) async throws -> ServerPlaylist {
            try await call { token throws(ServerAPIError) in
                try await client.removeFromPlaylist(id, bookIDs: bookIDs, on: identity.serverURL, accessToken: token)
            }
        }

        func read(_ id: String, etag: String?) async throws -> ServerPlaylist? {
            try await call { token throws(ServerAPIError) in
                try await client.playlist(id, etag: etag, on: identity.serverURL, accessToken: token)
            }
        }

        func call<T: Sendable>(_ request: @Sendable (String) async throws(ServerAPIError) -> T) async throws -> T {
            try await auth.authorized(request)
        }
    }

    func signIn() async throws -> Signed {
        let integration = try IntegrationServer.current()
        let listener = try await integration.makeListener()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let database = try AppDatabase.open(at: directory.appending(path: "logos.sqlite"))
        let tokens = InMemoryTokenStore()
        let client = AudiobookshelfClient()
        _ = try await SignIn(api: client, tokenStore: tokens, database: database, allowsPlainHTTPOnLoopback: true)
            .signIn(
                address: integration.baseURL.absoluteString, username: listener.username,
                password: listener.password)
        let identity = try #require(try database.serverIdentity())
        let auth = Auth(server: identity.serverURL, api: client, tokenStore: tokens, clock: SystemClock())
        let sync = LibrarySync(database: database, api: client, auth: auth, clock: SystemClock())
        let signed = Signed(
            database: database, identity: identity, auth: auth, sync: sync, directory: directory)
        #expect(await sync.sync(.launch) == .synced)
        return signed
    }

    @Test("An existing playlist is taken over by name, and changes go to it")
    func takesOver() async throws {
        let signed = try await signIn()
        defer { try? FileManager.default.removeItem(at: signed.directory) }
        let (dawn, silence) = (try signed.book("Second Dawn"), try signed.book("Plain Silence"))
        _ = try await signed.create("Road trip")
        let existing = try await signed.create("want to listen")
        _ = try await signed.create("Want to Listen")
        _ = try await signed.add([dawn], to: existing.id)

        #expect(await signed.sync.wantToListen.sync() == .synced)
        #expect(try signed.database.wantToListenBookIDs() == [dawn])
        #expect(try signed.database.wantToListenPlaylist()?.id == existing.id)

        try signed.want(true, silence)
        #expect(await signed.sync.wantToListen.send() == .synced)

        let playlists = try await signed.playlists()
        #expect(playlists.count == 3)
        #expect(playlists.first { $0.id == existing.id }?.bookIDs == [dawn, silence])
        #expect(try signed.database.unsentWantToListenChanges().isEmpty)
    }

    @Test("The playlist is made for the first Book, goes with the last one, and is made again")
    func createsAndEmpties() async throws {
        let signed = try await signIn()
        defer { try? FileManager.default.removeItem(at: signed.directory) }
        let list = signed.sync.wantToListen
        let (dawn, silence) = (try signed.book("Second Dawn"), try signed.book("Plain Silence"))

        try signed.want(true, dawn)
        #expect(await list.send() == .synced)
        let first = try #require(try await signed.playlists().first)
        #expect((first.name, first.bookIDs) == ("Want to Listen", [dawn]))

        try signed.want(false, dawn)
        #expect(await list.send() == .synced)
        #expect(try await signed.playlists().isEmpty)

        try signed.want(true, silence)
        #expect(await list.send() == .synced)
        let second = try await signed.playlists()
        #expect(second.map(\.bookIDs) == [[silence]])
        #expect(second.first?.id != first.id)
        #expect(try signed.database.wantToListenBookIDs() == [silence])
        #expect(try signed.database.unsentWantToListenChanges().isEmpty)
    }

    @Test("Repeated adds and removes change nothing, and a playlist deleted with its last Book answers 404")
    func repeats() async throws {
        let signed = try await signIn()
        defer { try? FileManager.default.removeItem(at: signed.directory) }
        let (dawn, silence) = (try signed.book("Second Dawn"), try signed.book("Plain Silence"))
        let id = try await signed.create("Want to Listen").id

        #expect(try await signed.add([dawn, silence], to: id).bookIDs == [dawn, silence])
        #expect(try await signed.add([dawn, silence], to: id).bookIDs == [dawn, silence])
        #expect(try await signed.remove([dawn], from: id).bookIDs == [silence])
        #expect(try await signed.remove([dawn], from: id).bookIDs == [silence])

        #expect(try await signed.remove([silence], from: id).bookIDs == [])
        await #expect(throws: AuthError.server(.unexpectedStatus(404))) { try await signed.remove([silence], from: id) }
        await #expect(throws: AuthError.server(.unexpectedStatus(404))) { try await signed.add([dawn], to: id) }
        await #expect(throws: AuthError.server(.unexpectedStatus(404))) { try await signed.read(id, etag: nil) }
    }

    @Test("A Book the Server doesn't have is dropped from the batch, and the others are added")
    func unknownBook() async throws {
        let signed = try await signIn()
        defer { try? FileManager.default.removeItem(at: signed.directory) }
        let (dawn, silence) = (try signed.book("Second Dawn"), try signed.book("Plain Silence"))

        try signed.want(true, dawn, UUID().uuidString.lowercased(), silence)
        #expect(await signed.sync.wantToListen.send() == .synced)

        #expect(try await signed.playlists().map(\.bookIDs) == [[dawn, silence]])
        #expect(try signed.database.unsentWantToListenChanges().isEmpty)
        #expect(try signed.database.wantToListenBookIDs() == [silence, dawn])
    }

    @Test("An unchanged list answers 304 to the ETag of a read or of a change, and a changed one comes whole")
    func unchanged() async throws {
        let signed = try await signIn()
        defer { try? FileManager.default.removeItem(at: signed.directory) }
        let list = signed.sync.wantToListen
        let (dawn, parts) = (try signed.book("Second Dawn"), try signed.book("Loose Parts"))

        // The ETag that came with the add is the one a read would have given.
        try signed.want(true, dawn)
        #expect(await list.send() == .synced)
        let followed = try #require(try signed.database.wantToListenPlaylist())
        #expect(followed.etag != nil)
        #expect(try await signed.read(followed.id, etag: followed.etag) == nil)
        #expect(try await signed.read(followed.id, etag: followed.etag) == nil)
        #expect(await list.sync() == .synced)
        #expect(try signed.database.wantToListenPlaylist() == followed)
        #expect(try signed.database.wantToListenBookIDs() == [dawn])

        // Another client adds a Book.
        _ = try await signed.add([parts], to: followed.id)
        let changed = try #require(try await signed.read(followed.id, etag: followed.etag))
        #expect(changed.bookIDs == [dawn, parts])
        #expect(changed.etag != followed.etag)
        #expect(await signed.sync.sync(.manual) == .synced)
        #expect(try signed.database.wantToListenBookIDs() == [parts, dawn])
        #expect(try signed.database.wantToListenPlaylist()?.etag == changed.etag)
    }
}

extension IntegrationServer {
    /// A new ordinary account with access to the fixture Library, for a test that needs a listener to itself.
    fileprivate func makeListener() async throws -> Account {
        let tokens = try await AudiobookshelfClient()
            .logIn(to: baseURL, username: admin.username, password: admin.password).tokens
        let listener = Account(username: "listener-\(UUID().uuidString.lowercased())", password: "listenerpass")
        var request = URLRequest(url: baseURL.appending(path: "api/users"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(tokens.accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "username": listener.username, "password": listener.password, "type": "user", "isActive": true,
            "permissions": ["accessAllLibraries": true],
        ])
        let (_, response) = try await session.data(for: request)
        try #require((response as? HTTPURLResponse)?.statusCode == 200)
        return listener
    }
}
