import Domain
import Foundation

extension Requests {
    /// `GET /api/libraries/:id/playlists`: without a `limit`, all of them.
    static func playlists(inLibrary libraryID: String, on server: URL, accessToken: String) -> URLRequest {
        let url = server.appending(path: "api/libraries").appending(path: libraryID).appending(path: "playlists")
        return authorized(URLRequest(url: url), accessToken)
    }

    /// `GET /api/playlists/:id`, as `If-None-Match` when there's an `etag`. The caller handles the 304 itself, so
    /// `URLSession`'s cache is left out: it would add its own condition, or answer 200 from its copy.
    static func playlist(_ id: String, etag: String?, on server: URL, accessToken: String) -> URLRequest {
        var request = authorized(
            URLRequest(url: server.appending(path: "api/playlists").appending(path: id)), accessToken)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        return request
    }

    /// `POST /api/playlists`, without Books.
    static func createPlaylist(named name: String, inLibrary libraryID: String, on server: URL, accessToken: String)
        -> URLRequest
    {
        authorized(
            json("POST", server.appending(path: "api/playlists"), ["name": name, "libraryId": libraryID]), accessToken)
    }

    /// `POST /api/playlists/:id/batch/add`.
    static func addToPlaylist(_ id: String, bookIDs: [String], on server: URL, accessToken: String) -> URLRequest {
        batch("add", id, bookIDs, on: server, accessToken: accessToken)
    }

    /// `POST /api/playlists/:id/batch/remove`.
    static func removeFromPlaylist(_ id: String, bookIDs: [String], on server: URL, accessToken: String)
        -> URLRequest
    {
        batch("remove", id, bookIDs, on: server, accessToken: accessToken)
    }

    private static func batch(
        _ action: String, _ id: String, _ bookIDs: [String], on server: URL, accessToken: String
    ) -> URLRequest {
        let url = server.appending(path: "api/playlists").appending(path: id).appending(path: "batch")
            .appending(path: action)
        return authorized(json("POST", url, ["items": bookIDs.map { ["libraryItemId": $0] }]), accessToken)
    }
}

extension Responses {
    /// A playlist as the Server sends it. The Books come expanded (files, tracks, Chapters); only their ids are read.
    private struct PlaylistBody: Decodable {
        struct Item: Decodable {
            let libraryItemId: String
            let episodeId: String?
        }
        let id: String
        let name: String
        let createdAt: Int64
        let items: [Item]

        /// Podcast episodes are left out.
        func playlist(etag: String?) -> ServerPlaylist {
            ServerPlaylist(
                id: id, name: name, createdAt: createdAt,
                bookIDs: items.filter { $0.episodeId == nil }.map(\.libraryItemId), etag: etag)
        }
    }

    /// Reads one playlist. Strict, like the Library list: if any item can't be read, the whole playlist can't, so
    /// it's never applied.
    static func playlist(_ data: Data, etag: String?) throws(ServerAPIError) -> ServerPlaylist {
        try decode(PlaylistBody.self, data).playlist(etag: etag)
    }

    /// Reads the Library's playlists, just as strictly: missing one would make Logos create it again.
    static func playlists(_ data: Data) throws(ServerAPIError) -> [ServerPlaylist] {
        struct Body: Decodable {
            let results: [PlaylistBody]
        }
        return try decode(Body.self, data).results.map { $0.playlist(etag: nil) }
    }
}
