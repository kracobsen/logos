import Domain
import Foundation

/// The real ``ServerAPI``: audiobookshelf over `URLSession`.
///
/// Uses an ephemeral session with cookies off, so the Server's httpOnly refresh cookie never mixes with the tokens
/// ``Auth`` keeps.
public struct AudiobookshelfClient: ServerAPI {
    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 30
        self.init(session: URLSession(configuration: configuration))
    }

    /// Uses `session` as given. Prefer ``init()``; the session must not store cookies.
    public init(session: URLSession) {
        self.session = session
    }

    public func status(of server: URL) async throws(ServerAPIError) -> ServerStatus {
        try Responses.status(await send(Requests.status(server)))
    }

    public func logIn(to server: URL, username: String, password: String) async throws(ServerAPIError) -> SignedInUser {
        try Responses.signedInUser(await send(Requests.logIn(server, username: username, password: password)))
    }

    public func refresh(on server: URL, refreshToken: String) async throws(ServerAPIError) -> SignedInUser {
        try Responses.signedInUser(await send(Requests.refresh(server, refreshToken: refreshToken)))
    }

    public func logOut(on server: URL, refreshToken: String) async throws(ServerAPIError) {
        _ = try await send(Requests.logOut(server, refreshToken: refreshToken))
    }

    public func libraries(on server: URL, accessToken: String) async throws(ServerAPIError) -> [ServerLibrary] {
        try Responses.libraries(await send(Requests.libraries(server, accessToken: accessToken)))
    }

    public func books(inLibrary libraryID: String, on server: URL, accessToken: String) async throws(ServerAPIError)
        -> [ListedBook]
    {
        try Responses.books(await send(Requests.books(inLibrary: libraryID, on: server, accessToken: accessToken)))
    }

    public func bookData(for ids: [String], on server: URL, accessToken: String) async throws(ServerAPIError)
        -> [BookData]
    {
        try Responses.bookDataBatch(await send(Requests.bookDataBatch(ids, on: server, accessToken: accessToken)))
    }

    public func bookData(for id: String, on server: URL, accessToken: String) async throws(ServerAPIError) -> BookData {
        try Responses.bookData(await send(Requests.bookData(id, on: server, accessToken: accessToken)))
    }

    public func progress(on server: URL, accessToken: String) async throws(ServerAPIError) -> [FetchedProgress] {
        try Responses.progress(await send(Requests.progress(server, accessToken: accessToken)))
    }

    public func cover(ofBook bookID: String, on server: URL, accessToken: String) async throws(ServerAPIError) -> Data {
        try await send(Requests.cover(ofBook: bookID, on: server, accessToken: accessToken))
    }

    public func syncSessions(
        _ sessions: [OutboxSession], device: ClientDevice, libraryID: String, on server: URL, accessToken: String
    ) async throws(ServerAPIError) -> [SessionResult] {
        let request = Requests.syncSessions(
            sessions, device: device, libraryID: libraryID, on: server, accessToken: accessToken)
        return try Responses.sessionResults(await send(request))
    }

    public func updateFinished(_ change: FinishedChange, duration: Double, on server: URL, accessToken: String)
        async throws(ServerAPIError)
    {
        _ = try await send(Requests.updateFinished(change, duration: duration, on: server, accessToken: accessToken))
    }

    public func playlists(inLibrary libraryID: String, on server: URL, accessToken: String)
        async throws(ServerAPIError) -> [ServerPlaylist]
    {
        try Responses.playlists(
            await send(Requests.playlists(inLibrary: libraryID, on: server, accessToken: accessToken)))
    }

    public func playlist(_ id: String, etag: String?, on server: URL, accessToken: String)
        async throws(ServerAPIError) -> ServerPlaylist?
    {
        let (data, response) = try await answer(
            to: Requests.playlist(id, etag: etag, on: server, accessToken: accessToken), allowsNotModified: true)
        return response.statusCode == 304 ? nil : try Responses.playlist(data, etag: response.etag)
    }

    public func createPlaylist(named name: String, inLibrary libraryID: String, on server: URL, accessToken: String)
        async throws(ServerAPIError) -> ServerPlaylist
    {
        try await changedPlaylist(
            Requests.createPlaylist(named: name, inLibrary: libraryID, on: server, accessToken: accessToken))
    }

    public func addToPlaylist(_ id: String, bookIDs: [String], on server: URL, accessToken: String)
        async throws(ServerAPIError) -> ServerPlaylist
    {
        try await changedPlaylist(
            Requests.addToPlaylist(id, bookIDs: bookIDs, on: server, accessToken: accessToken))
    }

    public func removeFromPlaylist(_ id: String, bookIDs: [String], on server: URL, accessToken: String)
        async throws(ServerAPIError) -> ServerPlaylist
    {
        try await changedPlaylist(
            Requests.removeFromPlaylist(id, bookIDs: bookIDs, on: server, accessToken: accessToken))
    }

    /// Every playlist change answers with the whole playlist.
    private func changedPlaylist(_ request: URLRequest) async throws(ServerAPIError) -> ServerPlaylist {
        let (data, response) = try await answer(to: request)
        return try Responses.playlist(data, etag: response.etag)
    }

    private func send(_ request: URLRequest) async throws(ServerAPIError) -> Data {
        try await answer(to: request).data
    }

    /// - Parameter allowsNotModified: a 304 is an answer too, not an error.
    private func answer(to request: URLRequest, allowsNotModified: Bool = false) async throws(ServerAPIError)
        -> (data: Data, response: HTTPURLResponse)
    {
        // Paths only: never log the host, tokens or bodies.
        let endpoint = "\(request.httpMethod ?? "GET") \(request.url?.path() ?? "")"
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            let reason = error.loggableReason
            log.info("\(endpoint, privacy: .public) failed: \(reason, privacy: .public)")
            throw .unreachable(reason)
        }
        guard let http = response as? HTTPURLResponse else { throw .unreadableResponse }
        if allowsNotModified, http.statusCode == 304 { return (data, http) }
        if let error = Responses.error(forStatusCode: http.statusCode) {
            log.info("\(endpoint, privacy: .public) returned \(http.statusCode)")
            throw error
        }
        return (data, http)
    }
}

extension Error {
    /// The error's domain and code ("NSURLErrorDomain -1202"), for the log. Its description can name the host (a
    /// certificate error's does), and the host is never logged.
    var loggableReason: String {
        let error = self as NSError
        return "\(error.domain) \(error.code)"
    }
}

extension HTTPURLResponse {
    fileprivate var etag: String? { value(forHTTPHeaderField: "ETag") }
}
