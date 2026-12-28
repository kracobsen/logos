import Domain
import Foundation
import Testing

@testable import ServerAPI

@Suite("Playlists on the wire")
struct PlaylistRequestTests {
    let server = URL(string: "https://abs.example.com")!

    func body(_ request: URLRequest) throws -> [String: Any] {
        let data = try #require(request.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func playlist(_ items: String) -> Data {
        Data(
            #"""
            {"id":"p1","name":"Want to Listen","libraryId":"lib-1","userId":"u1","description":null,
             "lastUpdate":1791466306999,"createdAt":1791466306865,"items":[\#(items)]}
            """#.utf8)
    }

    // MARK: Requests

    @Test("The Library's playlists are one authenticated GET")
    func list() {
        let request = Requests.playlists(inLibrary: "lib-1", on: server, accessToken: "access-1")
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://abs.example.com/api/libraries/lib-1/playlists")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-1")
    }

    @Test("A playlist is asked for with the last ETag, past URLSession's own cache")
    func conditional() {
        let request = Requests.playlist("p1", etag: #"W/"abc""#, on: server, accessToken: "access-1")
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://abs.example.com/api/playlists/p1")
        #expect(request.value(forHTTPHeaderField: "If-None-Match") == #"W/"abc""#)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-1")
        #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
    }

    @Test("Without an ETag the playlist is asked for as it is")
    func unconditional() {
        let request = Requests.playlist("p1", etag: nil, on: server, accessToken: "access-1")
        #expect(request.value(forHTTPHeaderField: "If-None-Match") == nil)
        #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
    }

    @Test("A playlist is created empty, with its name and Library")
    func create() throws {
        let request = Requests.createPlaylist(
            named: "Want to Listen", inLibrary: "lib-1", on: server, accessToken: "access-1")
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://abs.example.com/api/playlists")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-1")
        #expect(try body(request) as? [String: String] == ["name": "Want to Listen", "libraryId": "lib-1"])
    }

    @Test("Adds and removes go in one batch, in the order given", arguments: ["add", "remove"])
    func batch(action: String) throws {
        let request =
            action == "add"
            ? Requests.addToPlaylist("p1", bookIDs: ["b", "a"], on: server, accessToken: "access-1")
            : Requests.removeFromPlaylist("p1", bookIDs: ["b", "a"], on: server, accessToken: "access-1")
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://abs.example.com/api/playlists/p1/batch/\(action)")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-1")
        #expect(
            try body(request) as? [String: [[String: String]]]
                == ["items": [["libraryItemId": "b"], ["libraryItemId": "a"]]])
    }

    // MARK: Replies

    @Test("A playlist's Books come in its order, with the reply's ETag")
    func reads() throws {
        let data = playlist(
            #"{"libraryItemId":"b","libraryItem":{"id":"b"}},{"libraryItemId":"a","libraryItem":{"id":"a"}}"#)
        #expect(
            try Responses.playlist(data, etag: #"W/"abc""#)
                == ServerPlaylist(
                    id: "p1", name: "Want to Listen", createdAt: 1_791_466_306_865, bookIDs: ["b", "a"],
                    etag: #"W/"abc""#))
    }

    @Test("A Book that's on it twice counts once, and podcast episodes are left out")
    func duplicatesAndEpisodes() throws {
        let data = playlist(
            #"""
            {"libraryItemId":"a"},{"libraryItemId":"pod","episodeId":"e1"},{"libraryItemId":"b"},
            {"libraryItemId":"a"}
            """#)
        #expect(try Responses.playlist(data, etag: nil).bookIDs == ["a", "b"])
    }

    @Test(
        "A playlist with anything that can't be read isn't read at all, so it's never applied",
        arguments: [#"{"libraryItemId":"a"},{"libraryItem":{}}"#, #"{"libraryItemId":"a"},{"libraryItemId":7}"#])
    func strict(items: String) {
        #expect(throws: ServerAPIError.unreadableResponse) {
            try Responses.playlist(playlist(items), etag: nil)
        }
        #expect(throws: ServerAPIError.unreadableResponse) { try Responses.playlist(Data("OK".utf8), etag: nil) }
    }

    @Test("The Library's playlists are read with their Books and when they were created")
    func readsList() throws {
        let one = String(decoding: playlist(#"{"libraryItemId":"a"}"#), as: UTF8.self)
        let data = Data(#"{"results":[\#(one)],"total":1,"limit":0,"page":0}"#.utf8)
        #expect(
            try Responses.playlists(data) == [
                ServerPlaylist(id: "p1", name: "Want to Listen", createdAt: 1_791_466_306_865, bookIDs: ["a"])
            ])
    }
}
