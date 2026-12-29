import Domain
import Foundation

/// Why ``Auth`` couldn't make an authenticated call.
public enum AuthError: Error, Sendable, Hashable {
    /// No tokens, or the Server rejected the refresh token and there was no saved password that still works. Only
    /// the listener signing in again helps.
    case needsSignIn
    /// The call (or a refresh it needed) failed. Not a sign-in problem; try again at the next trigger.
    case server(ServerAPIError)
    /// The rotated pair couldn't be saved, so it wasn't used.
    case tokenStoreFailed
}

/// Owns the tokens. Every authenticated call gets its access token from here.
///
/// - A 401, or less than 5 minutes left on the access token, triggers one shared refresh that every concurrent
///   caller waits on. A call is retried once after a refresh caused by its 401.
/// - The rotated pair is saved to the token store before any request uses it.
/// - A refresh that fails on the network (or is rate-limited) is tried again at the next trigger, never in a loop.
///   If it was only refreshing ahead of time, the still-valid token is used meanwhile.
/// - A refresh the Server rejects (401) is followed, in the same shared refresh, by signing in again with the saved
///   ``SignInCredentials``. If that can't reach the Server, it is tried again at the next trigger.
/// - Needs sign-in comes only when there are no saved credentials, the Server rejects them (they are then
///   forgotten), or they now sign in as another Server user. From then on calls fail without reaching the Server.
/// - Lifetimes come from the JWT's `exp`; a token without a readable `exp` is refreshed only on a 401.
public actor Auth {
    /// Refresh ahead of time when less than this is left on the access token.
    public static let refreshMargin: Duration = .seconds(5 * 60)

    private let server: URL
    private let api: any ServerAPI
    private let tokenStore: any TokenStore
    private let clock: any Clock

    private var tokens: TokenPair?
    private var refreshing: Task<TokenPair, any Error>?
    /// True once the Server has rejected the refresh token (or there are no tokens): Needs sign-in. Only
    /// ``signedInAgain(with:credentials:)`` leaves it.
    public private(set) var needsSignIn = false {
        didSet {
            guard needsSignIn != oldValue else { return }
            for continuation in watchers.values { continuation.yield(needsSignIn) }
        }
    }
    private var watchers: [UUID: AsyncStream<Bool>.Continuation] = [:]

    public init(server: URL, api: any ServerAPI, tokenStore: any TokenStore, clock: any Clock) {
        self.server = server
        self.api = api
        self.tokenStore = tokenStore
        self.clock = clock
    }

    /// Runs `call` with a valid access token, refreshing first or after a 401 as needed.
    public func authorized<T: Sendable>(
        _ call: @Sendable (String) async throws(ServerAPIError) -> T
    ) async throws(AuthError) -> T {
        let current = try await usableTokens()
        do {
            return try await call(current.accessToken)
        } catch .unauthorized {
            let refreshed = try await refreshed(replacing: current)
            do {
                return try await call(refreshed.accessToken)
            } catch {
                throw .server(error)
            }
        } catch {
            throw .server(error)
        }
    }

    /// An access token for a request that carries it by itself (a background file transfer), refreshed first if
    /// less than `validity` is left on it. A failed ahead-of-time refresh falls back to the still-valid token.
    public func accessToken(validFor validity: Duration) async throws(AuthError) -> String {
        try await usableTokens(margin: validity).accessToken
    }

    /// A replacement for `rejected`, an access token the Server answered with 401: the one another caller already
    /// got, or one shared refresh.
    public func accessToken(replacingRejected rejected: String) async throws(AuthError) -> String {
        if needsSignIn { throw .needsSignIn }
        let current = try storedTokens()
        guard current.accessToken == rejected else { return current.accessToken }
        return try await refreshed(replacing: current).accessToken
    }

    /// Whether Auth is in Needs sign-in: the current state, then every change, until the stream is dropped.
    public func needsSignInUpdates() -> AsyncStream<Bool> {
        let (stream, continuation) = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        watchers[id] = continuation
        continuation.yield(needsSignIn)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.stopWatching(id) }
        }
        return stream
    }

    private func stopWatching(_ id: UUID) {
        watchers[id] = nil
    }

    /// The listener signed in again as the same user (the caller has checked that): the new pair is saved, then
    /// used, and Needs sign-in ends. If it can't be saved, nothing changes. The credentials are saved too, for
    /// signing in again by itself next time; if they can't be, signing in still counts.
    public func signedInAgain(with pair: TokenPair, credentials: SignInCredentials) throws(AuthError) {
        do {
            try tokenStore.save(pair)
        } catch {
            log.error("Couldn't save the tokens from signing in again: \(String(describing: error), privacy: .public)")
            throw .tokenStoreFailed
        }
        do {
            try tokenStore.saveCredentials(credentials)
        } catch {
            log.error("Couldn't save the credentials: \(String(describing: error), privacy: .public)")
        }
        refreshing?.cancel()
        refreshing = nil
        tokens = pair
        needsSignIn = false
        log.notice("Signed in again")
    }

    /// Signing out: the stored pair and the credentials are cleared, then comes a best-effort `POST /logout` with the
    /// refresh token (so the Server revokes it). Cleared first, so nothing is left if Logos is quit while it waits for
    /// the Server. From then on every call fails with ``AuthError/needsSignIn`` without reaching the Server.
    public func signOut() async {
        let refreshToken = tokens?.refreshToken ?? (try? tokenStore.load())?.refreshToken
        needsSignIn = true
        tokens = nil
        refreshing?.cancel()
        refreshing = nil
        do {
            try tokenStore.clear()
        } catch {
            log.error("Couldn't clear the tokens and credentials: \(String(describing: error), privacy: .public)")
        }
        guard let refreshToken else { return }
        do {
            try await api.logOut(on: server, refreshToken: refreshToken)
        } catch {
            log.info("Logout failed (best effort): \(String(describing: error), privacy: .public)")
        }
    }

    /// The current pair, refreshed first if the access token is close to expiry.
    private func usableTokens(margin: Duration = refreshMargin) async throws(AuthError) -> TokenPair {
        if needsSignIn { throw .needsSignIn }
        let current = try storedTokens()
        guard let expiry = current.accessTokenExpiry,
            expiry.timeIntervalSince(clock.now) < margin.timeInterval
        else { return current }
        do {
            return try await refreshed(replacing: current)
        } catch .server(let error) where expiry > clock.now {
            if needsSignIn { throw .needsSignIn }  // signed out meanwhile, which stopped the refresh
            log.info(
                "Refreshing ahead of time failed (\(String(describing: error), privacy: .public)); using the current token"
            )
            return current
        }
    }

    private func storedTokens() throws(AuthError) -> TokenPair {
        if let tokens { return tokens }
        let stored: TokenPair?
        do {
            stored = try tokenStore.load()
        } catch {
            log.error("Couldn't read the tokens: \(String(describing: error), privacy: .public)")
            throw .tokenStoreFailed
        }
        guard let stored else {
            needsSignIn = true
            throw .needsSignIn
        }
        tokens = stored
        return stored
    }

    /// A pair newer than `stale`: the one another caller already got, the refresh in flight, or a new refresh.
    private func refreshed(replacing stale: TokenPair) async throws(AuthError) -> TokenPair {
        if needsSignIn { throw .needsSignIn }
        if let tokens, tokens != stale { return tokens }
        let task: Task<TokenPair, any Error>
        if let refreshing {
            task = refreshing
        } else {
            task = Task { [server, api, tokenStore] in
                let user: SignedInUser
                do {
                    user = try await api.refresh(on: server, refreshToken: stale.refreshToken)
                } catch ServerAPIError.unauthorized {
                    user = try await Self.signInWithSavedCredentials(on: server, api: api, tokenStore: tokenStore)
                }
                // Signed out or in again meanwhile: this pair must not overwrite what's stored now.
                try Task.checkCancellation()
                do {
                    try tokenStore.save(user.tokens)
                } catch {
                    log.error("Couldn't save the rotated tokens: \(String(describing: error), privacy: .public)")
                    throw AuthError.tokenStoreFailed
                }
                return user.tokens
            }
            refreshing = task
        }
        do {
            let pair = try await task.value
            finish(task, with: pair)
            return pair
        } catch let error as AuthError {
            finish(task, with: nil)
            throw error
        } catch ServerAPIError.unauthorized {
            guard refreshing == task else { throw .server(.unauthorized) }  // stale: from before signing in again
            finish(task, with: nil)
            log.notice("The Server rejected the refresh token, and there's no saved password that works: needs sign-in")
            needsSignIn = true
            throw .needsSignIn
        } catch let error as ServerAPIError {
            finish(task, with: nil)
            log.info("Refresh failed: \(String(describing: error), privacy: .public)")
            throw .server(error)
        } catch {
            finish(task, with: nil)
            throw .server(.unreachable(String(describing: error)))
        }
    }

    /// The Server rejected the refresh token: signs in with the saved credentials instead. Throws `unauthorized`
    /// (needs sign-in) when there are none, when the Server rejects them (they are then forgotten), or when they now
    /// sign in as another Server user (that login is revoked). Any other failure is tried again at the next trigger.
    private static func signInWithSavedCredentials(
        on server: URL, api: any ServerAPI, tokenStore: any TokenStore
    ) async throws -> SignedInUser {
        let saved: SignInCredentials?
        do {
            saved = try tokenStore.loadCredentials()
        } catch {
            log.error("Couldn't read the credentials: \(String(describing: error), privacy: .public)")
            saved = nil
        }
        guard let saved else { throw ServerAPIError.unauthorized }
        let user: SignedInUser
        do {
            user = try await api.logIn(to: server, username: saved.username, password: saved.password)
        } catch ServerAPIError.unauthorized {
            log.notice("The Server rejected the saved password: forgetting it")
            // Signed out or in again meanwhile: the credentials stored now aren't the rejected ones.
            try Task.checkCancellation()
            do {
                try tokenStore.clearCredentials()
            } catch {
                log.error("Couldn't clear the credentials: \(String(describing: error), privacy: .public)")
            }
            throw ServerAPIError.unauthorized
        }
        guard user.id == saved.userID else {
            log.notice("The saved password now signs in as another user: refused")
            try? await api.logOut(on: server, refreshToken: user.tokens.refreshToken)
            throw ServerAPIError.unauthorized
        }
        log.notice("Signed in again with the saved password")
        return user
    }

    private func finish(_ task: Task<TokenPair, any Error>, with pair: TokenPair?) {
        guard refreshing == task else { return }
        refreshing = nil
        if let pair { tokens = pair }
    }
}

extension Duration {
    fileprivate var timeInterval: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}
