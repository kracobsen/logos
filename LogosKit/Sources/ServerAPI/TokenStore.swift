import Foundation
import Security
import Synchronization

/// What signing in used, kept so ``Auth`` can sign in again by itself when the Server rejects the refresh token.
public struct SignInCredentials: Sendable, Hashable, Codable {
    public let username: String
    public let password: String
    /// The Server user it signed in as. Signing in again as anyone else is refused.
    public let userID: String

    public init(username: String, password: String, userID: String) {
        self.username = username
        self.password = password
        self.userID = userID
    }
}

/// The token store seam under ``Auth``: ``KeychainTokenStore`` in the app, ``InMemoryTokenStore`` in tests.
///
/// It holds the token pair and the ``SignInCredentials`` signing in used. ``Auth`` signs in again with them when the
/// Server rejects the refresh token, so the listener types the password again only after it changes.
public protocol TokenStore: Sendable {
    func load() throws -> TokenPair?
    func save(_ tokens: TokenPair) throws
    func loadCredentials() throws -> SignInCredentials?
    func saveCredentials(_ credentials: SignInCredentials) throws
    func clearCredentials() throws
    /// Removes the pair and the credentials.
    func clear() throws
}

/// Stores the token pair and the credentials in the Keychain, as two items readable after first unlock (background
/// Downloads refresh too) and on this device only (so a backup restored to another device needs one sign-in).
public struct KeychainTokenStore: TokenStore {
    public struct KeychainError: Error, Hashable {
        public let status: OSStatus
    }

    private let tokens: KeychainItem
    private let credentials: KeychainItem

    public init(service: String = "Logos", account: String = "tokens", credentialsAccount: String = "credentials") {
        tokens = KeychainItem(service: service, account: account)
        credentials = KeychainItem(service: service, account: credentialsAccount)
    }

    public func load() throws -> TokenPair? {
        try tokens.load(TokenPair.self)
    }

    public func save(_ tokens: TokenPair) throws {
        try self.tokens.save(tokens)
    }

    public func loadCredentials() throws -> SignInCredentials? {
        try credentials.load(SignInCredentials.self)
    }

    public func saveCredentials(_ credentials: SignInCredentials) throws {
        try self.credentials.save(credentials)
    }

    public func clearCredentials() throws {
        try credentials.clear()
    }

    public func clear() throws {
        // The password goes even if the tokens can't be removed.
        let clearedTokens = Result { try tokens.clear() }
        try credentials.clear()
        try clearedTokens.get()
    }
}

/// One generic-password Keychain item holding a JSON value.
private struct KeychainItem {
    let service: String
    let account: String

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func load<Value: Decodable>(_: Value.Type) throws -> Value? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw KeychainTokenStore.KeychainError(status: status)
        }
        return try JSONDecoder().decode(Value.self, from: data)
    }

    func save(_ value: some Encodable) throws {
        let data = try JSONEncoder().encode(value)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainTokenStore.KeychainError(status: status) }
    }

    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainTokenStore.KeychainError(status: status)
        }
    }
}

/// A token store in memory, for tests.
public final class InMemoryTokenStore: TokenStore {
    public struct SaveFailed: Error {}

    private struct State {
        var tokens: TokenPair?
        var credentials: SignInCredentials?
        var failSaves = false
    }

    private let state: Mutex<State>

    public init(_ tokens: TokenPair? = nil, credentials: SignInCredentials? = nil) {
        state = Mutex(State(tokens: tokens, credentials: credentials))
    }

    /// When true, ``save(_:)`` and ``saveCredentials(_:)`` throw, as a full or locked Keychain would.
    public var failSaves: Bool {
        get { state.withLock { $0.failSaves } }
        set { state.withLock { $0.failSaves = newValue } }
    }

    public func load() throws -> TokenPair? {
        state.withLock { $0.tokens }
    }

    public func save(_ tokens: TokenPair) throws {
        try state.withLock { state in
            if state.failSaves { throw SaveFailed() }
            state.tokens = tokens
        }
    }

    public func loadCredentials() throws -> SignInCredentials? {
        state.withLock { $0.credentials }
    }

    public func saveCredentials(_ credentials: SignInCredentials) throws {
        try state.withLock { state in
            if state.failSaves { throw SaveFailed() }
            state.credentials = credentials
        }
    }

    public func clearCredentials() throws {
        state.withLock { $0.credentials = nil }
    }

    public func clear() throws {
        state.withLock {
            $0.tokens = nil
            $0.credentials = nil
        }
    }
}
