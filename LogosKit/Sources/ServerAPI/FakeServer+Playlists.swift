import CryptoKit
import Domain
import Foundation

/// Playlists as audiobookshelf 2.37.1 keeps them: names aren't unique, a playlist is deleted with its last Book, and
/// a batch add with a Book the Server doesn't have adds none.
extension FakeServer {
    /// One of the signed-in user's playlists.
    public struct Playlist: Sendable, Hashable {
        public var id: String
        public var name: String
        public var libraryID: String
        /// ms since 1970.
        public var createdAt: Int64
        /// In the playlist's order. The Server doesn't stop a Book from being on it twice.
        public var bookIDs: [String]

        public init(
            id: String, name: String = WantToListen.playlistName, libraryID: String = "library-books",
            createdAt: Int64 = 1_700_000_000_000, bookIDs: [String]
        ) {
            self.id = id
            self.name = name
            self.libraryID = libraryID
            self.createdAt = createdAt
            self.bookIDs = bookIDs
        }
    }

    /// The signed-in user's playlists. Set it to change them as another client would. Default: none.
    public var playlists: [Playlist] {
        get { state.withLock { $0.playlists } }
        set { state.withLock { $0.playlists = newValue } }
    }

    /// Like 2.37.1: by name.
    public func playlists(inLibrary libraryID: String, on server: URL, accessToken: String)
        async throws(ServerAPIError) -> [ServerPlaylist]
    {
        try await receive(.playlists(server, libraryID: libraryID, accessToken: accessToken), at: server)
        return try state.withLock { (state) throws(ServerAPIError) -> [ServerPlaylist] in
            try authenticate(accessToken, in: state)
            return state.playlists.filter { $0.libraryID == libraryID }
                .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
                .map { Self.reply($0, etag: nil) }
        }
    }

    public func playlist(_ id: String, etag: String?, on server: URL, accessToken: String)
        async throws(ServerAPIError) -> ServerPlaylist?
    {
        try await receive(.playlist(server, id: id, etag: etag, accessToken: accessToken), at: server)
        return try state.withLock { (state) throws(ServerAPIError) -> ServerPlaylist? in
            try authenticate(accessToken, in: state)
            let playlist = state.playlists[try index(of: id, in: state)]
            let current = Self.etag(of: playlist, in: state)
            return etag == current ? nil : Self.reply(playlist, etag: current)
        }
    }

    /// Like 2.37.1: always a new one, whatever its name.
    public func createPlaylist(named name: String, inLibrary libraryID: String, on server: URL, accessToken: String)
        async throws(ServerAPIError) -> ServerPlaylist
    {
        try await receive(
            .createPlaylist(server, name: name, libraryID: libraryID, accessToken: accessToken), at: server)
        return try state.withLock { (state) throws(ServerAPIError) -> ServerPlaylist in
            try authenticate(accessToken, in: state)
            state.createdPlaylists += 1
            let playlist = Playlist(
                id: "playlist-\(state.createdPlaylists)", name: name, libraryID: libraryID,
                createdAt: clock.now.millisecondsSince1970, bookIDs: [])
            state.playlists.append(playlist)
            return Self.reply(playlist, etag: Self.etag(of: playlist, in: state))
        }
    }

    /// Like 2.37.1: 404 if the playlist is gone; 400, adding none, for an empty batch or a Book the Server doesn't
    /// have. Books already on it are skipped, but the same Book twice in one batch goes on twice.
    public func addToPlaylist(_ id: String, bookIDs: [String], on server: URL, accessToken: String)
        async throws(ServerAPIError) -> ServerPlaylist
    {
        try await receive(
            .addToPlaylist(server, id: id, bookIDs: bookIDs, accessToken: accessToken), at: server)
        return try state.withLock { (state) throws(ServerAPIError) -> ServerPlaylist in
            try authenticate(accessToken, in: state)
            let index = try index(of: id, in: state)
            let known = Set(state.books.map(\.id))
            guard !bookIDs.isEmpty, known.isSuperset(of: bookIDs) else { throw .unexpectedStatus(400) }
            let already = Set(state.playlists[index].bookIDs)
            state.playlists[index].bookIDs += bookIDs.filter { !already.contains($0) }
            return Self.reply(state.playlists[index], etag: Self.etag(of: state.playlists[index], in: state))
        }
    }

    /// Like 2.37.1: 404 if the playlist is gone, 400 for an empty batch. Each remove takes one copy of the Book off,
    /// and Books that aren't on it are skipped. A playlist this empties is deleted, and still answered with.
    public func removeFromPlaylist(_ id: String, bookIDs: [String], on server: URL, accessToken: String)
        async throws(ServerAPIError) -> ServerPlaylist
    {
        try await receive(
            .removeFromPlaylist(server, id: id, bookIDs: bookIDs, accessToken: accessToken), at: server)
        return try state.withLock { (state) throws(ServerAPIError) -> ServerPlaylist in
            try authenticate(accessToken, in: state)
            let index = try index(of: id, in: state)
            guard !bookIDs.isEmpty else { throw .unexpectedStatus(400) }
            var playlist = state.playlists[index]
            for bookID in bookIDs {
                guard let copy = playlist.bookIDs.firstIndex(of: bookID) else { continue }
                playlist.bookIDs.remove(at: copy)
            }
            let hasChanged = playlist != state.playlists[index]
            state.playlists[index] = playlist
            if hasChanged, playlist.bookIDs.isEmpty { state.playlists.remove(at: index) }
            return Self.reply(playlist, etag: Self.etag(of: playlist, in: state))
        }
    }

    /// Books deleted from the Server leave every playlist, and one left empty is deleted.
    static func takeOffPlaylists(_ bookIDs: Set<String>, in state: inout State) {
        guard !bookIDs.isEmpty else { return }
        state.playlists = state.playlists.compactMap { playlist in
            guard playlist.bookIDs.contains(where: bookIDs.contains) else { return playlist }
            var playlist = playlist
            playlist.bookIDs.removeAll(where: bookIDs.contains)
            return playlist.bookIDs.isEmpty ? nil : playlist
        }
    }

    private func index(of id: String, in state: State) throws(ServerAPIError) -> Int {
        guard let index = state.playlists.firstIndex(where: { $0.id == id }) else { throw .unexpectedStatus(404) }
        return index
    }

    private static func reply(_ playlist: Playlist, etag: String?) -> ServerPlaylist {
        ServerPlaylist(
            id: playlist.id, name: playlist.name, createdAt: playlist.createdAt, bookIDs: playlist.bookIDs,
            etag: etag)
    }

    /// Like Express's: a hash of the whole reply. The Books are in it with their data, so editing one changes it.
    private static func etag(of playlist: Playlist, in state: State) -> String {
        let versions = playlist.bookIDs.map { id in
            "\(id)@\(state.books.first { $0.id == id }?.updatedAt ?? 0)"
        }
        let reply = ([playlist.id, playlist.name] + versions).joined(separator: "\n")
        return #"W/"\#(Insecure.SHA1.hash(data: Data(reply.utf8)).map { String(format: "%02x", $0) }.joined())""#
    }
}
