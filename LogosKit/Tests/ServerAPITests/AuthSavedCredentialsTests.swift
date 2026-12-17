import Domain
import Foundation
import ServerAPI
import Testing

@Suite("Auth: signing in again with the saved password")
struct AuthSavedCredentialsTests {
    let clock = TestClock(now: Date(timeIntervalSince1970: 1_800_000_000))
    let server: FakeServer
    let tokens = InMemoryTokenStore()

    init() {
        server = FakeServer(clock: clock)
    }

    /// Signed in as the listener, with the password saved as signing in saves it.
    func signedIn() async throws {
        let pair = try await server.logIn(to: server.address, username: "listener", password: "listenerpass").tokens
        try tokens.save(pair)
        try tokens.saveCredentials(.listener)
    }

    func auth() -> Auth {
        Auth(server: server.address, api: server, tokenStore: tokens, clock: clock)
    }

    func call(_ auth: Auth) async throws(AuthError) -> String {
        let server = server
        return try await auth.authorized { token throws(ServerAPIError) in
            _ = try await server.libraries(on: server.address, accessToken: token)
            return token
        }
    }

    /// The Server rejects every token Logos holds, as when the refresh token has expired.
    func rejectTokens() {
        server.revokeAccessTokens()
        server.revokeRefreshTokens()
    }

    var logIns: Int {
        server.requests.filter { if case .logIn = $0 { true } else { false } }.count
    }

    @Test("A rejected refresh signs in with the saved password: the call goes through and the new pair is saved")
    func signsInAgain() async throws {
        try await signedIn()
        let auth = auth()
        rejectTokens()

        let token = try await call(auth)

        #expect(logIns == 2)
        #expect(await !auth.needsSignIn)
        #expect(try tokens.load()?.accessToken == token)
        #expect(try tokens.loadCredentials() == .listener)
    }

    @Test("Concurrent calls share one sign-in with the saved password")
    func sharedSignIn() async throws {
        try await signedIn()
        let auth = auth()
        rejectTokens()

        async let first = call(auth)
        async let second = call(auth)
        let both = try await [first, second]

        #expect(both[0] == both[1])
        #expect(logIns == 2)
    }

    @Test("A changed password is needs sign-in, and the saved one is forgotten")
    func changedPassword() async throws {
        try await signedIn()
        let auth = auth()
        rejectTokens()
        server.changePassword(of: .listener, to: "newpass")

        await #expect(throws: AuthError.needsSignIn) { try await call(auth) }

        #expect(await auth.needsSignIn)
        #expect(try tokens.loadCredentials() == nil)
    }

    @Test("A saved password that now signs in as another user is needs sign-in, and that login is revoked")
    func anotherUser() async throws {
        try await signedIn()
        let auth = auth()
        rejectTokens()
        server.accounts = [FakeServer.Account(id: "user-recreated", username: "listener", password: "listenerpass")]

        await #expect(throws: AuthError.needsSignIn) { try await call(auth) }

        #expect(await auth.needsSignIn)
        guard case .logOut = server.requests.last else {
            Issue.record("The other user's login wasn't revoked: \(server.requests)")
            return
        }
    }

    @Test("Without a saved password, a rejected refresh is needs sign-in without trying to log in")
    func noSavedPassword() async throws {
        try await signedIn()
        try tokens.clearCredentials()
        let auth = auth()
        rejectTokens()

        await #expect(throws: AuthError.needsSignIn) { try await call(auth) }

        #expect(logIns == 1)
    }

    @Test("If signing in with the saved password can't reach the Server, it's tried again at the next call")
    func unreachableTriedAgain() async throws {
        try await signedIn()
        let auth = auth()
        rejectTokens()
        server.isReachable = { request in if case .logIn = request { false } else { true } }

        await #expect(throws: AuthError.self) { try await call(auth) }
        #expect(await !auth.needsSignIn)
        #expect(try tokens.loadCredentials() == .listener)

        server.isReachable = { _ in true }
        _ = try await call(auth)
        #expect(await !auth.needsSignIn)
    }

    @Test("Signing in again saves the credentials it used")
    func signedInAgainSavesCredentials() async throws {
        try await signedIn()
        try tokens.clearCredentials()
        let auth = auth()
        let fresh = try await server.logIn(to: server.address, username: "listener", password: "listenerpass").tokens

        try await auth.signedInAgain(with: fresh, credentials: .listener)

        #expect(try tokens.loadCredentials() == .listener)
    }

    @Test("Signing out forgets the saved password")
    func signOutForgets() async throws {
        try await signedIn()
        await auth().signOut()
        #expect(try tokens.loadCredentials() == nil)
    }
}
