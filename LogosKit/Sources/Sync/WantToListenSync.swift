import Domain
import Foundation
import ServerAPI
import Store

/// How sending or fetching Want to Listen ended.
public enum WantToListenOutcome: Sendable, Hashable {
    /// The Server took the changes (or dropped the ones for Books it no longer has), and the list was fetched if that
    /// was asked for.
    case synced
    /// Nothing unsent, and no fetch asked for.
    case nothingToSend
    /// Signed out.
    case notNeeded
    case unreachable
    case needsSignIn
    /// The last sync found the Server too old: nothing was sent.
    case serverTooOld(found: String)
    /// The Server answered with an error or something unreadable. What it hadn't confirmed stays unsent.
    case failed
}

/// Keeps Want to Listen in step with its playlist on the Server (ADR 0003): sends this device's changes, and fetches
/// the list with each Library sync.
///
/// An actor of its own, sharing the sync's `Auth`, so a problem with the list never holds up listening sessions or
/// Finished changes. It follows the playlist by id. Without one it looks for the name, and it creates a playlist only
/// for a Book to add when none was found: creating isn't safe to repeat, so it always looks first.
///
/// Every reply is the whole list, about 19 KB per Book, so changes go together: ``sendInterval`` after the first
/// unsent one (``sendOnChanges()``), and at the other triggers (launch, foreground, background, network return, before
/// signing out). Failures are quiet and wait for the next trigger.
public actor WantToListenSync {
    /// How long changes are gathered before they're sent.
    public static let sendInterval: Duration = .seconds(60)

    private let database: AppDatabase
    private let api: any ServerAPI
    private let auth: Auth
    private let clock: any Clock
    private let connection: Connection?
    /// The last run asked for: each waits for the one before it.
    private var last: Task<WantToListenOutcome, Never>?
    private var timer: Task<Void, Never>?
    /// When changes were last sent, whatever came of it.
    private var lastSend: Date?

    /// - Parameter connection: when it says the Server is too old, nothing is sent or fetched.
    public init(
        database: AppDatabase, api: any ServerAPI, auth: Auth, clock: any Clock, connection: Connection? = nil
    ) {
        self.database = database
        self.api = api
        self.auth = auth
        self.clock = clock
        self.connection = connection
    }

    /// Sends the unsent changes. The rest of what the Server's reply shows waits for the next ``sync()``.
    @discardableResult
    public func send() async -> WantToListenOutcome {
        await enqueue(fetches: false)
    }

    /// The list's part of a Library sync: sends the unsent changes, then fetches the list unless a reply already gave
    /// it.
    ///
    /// Only after a successful progress fetch. A Book the listener finished in another client and then put on the list
    /// again would otherwise be on the list before it becomes Finished here, and be taken off.
    @discardableResult
    public func sync() async -> WantToListenOutcome {
        await enqueue(fetches: true)
    }

    /// Sends ``sendInterval`` after the first unsent change, together with the ones made meanwhile, until cancelled.
    public func sendOnChanges() async {
        var known: Set<WantToListenChange.ID> = []
        defer { stopTimer() }
        do {
            for try await changes in database.unsentWantToListenChangeUpdates() {
                let new = changes.first { !known.contains($0.id) }
                known = Set(changes.map(\.id))
                if changes.isEmpty {
                    stopTimer()  // sent by another trigger
                } else if timer == nil, let new {
                    startTimer(from: new.changedAt)
                }
            }
        } catch {
            log.error("Couldn't observe Want to Listen changes: \(String(describing: error), privacy: .public)")
        }
    }

    private func startTimer(from change: Date) {
        timer = Task { [clock] in
            var countedFrom: Date?
            repeat {
                countedFrom = lastSend
                do { try await clock.sleep(for: timeLeft(from: change)) } catch { return }
                guard !Task.isCancelled else { return }
            } while lastSend != countedFrom  // another trigger has sent since: a minute from then
            timer = nil
            await send()
        }
    }

    /// How long until a change made at `change` may be sent.
    private func timeLeft(from change: Date) -> Duration {
        // A change can be noticed late (left from before a relaunch), and is as old as the progress that made it.
        let due = max(change, lastSend ?? .distantPast).addingTimeInterval(
            TimeInterval(Self.sendInterval.components.seconds))
        return min(.seconds(max(due.timeIntervalSince(clock.now), 0)), Self.sendInterval)
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func enqueue(fetches: Bool) async -> WantToListenOutcome {
        let previous = last
        let task = Task {
            _ = await previous?.value
            return await run(fetches: fetches)
        }
        last = task
        return await task.value
    }

    private func run(fetches: Bool) async -> WantToListenOutcome {
        if let found = await connection?.tooOldVersion { return .serverTooOld(found: found) }
        let outcome: WantToListenOutcome
        do {
            guard let identity = try database.serverIdentity() else { return .notNeeded }
            let changes = try database.unsentWantToListenChanges()
            guard fetches || !changes.isEmpty else { return .nothingToSend }
            let exchange = Exchange(
                database: database, api: api, auth: auth, identity: identity, takesWholeList: fetches)
            if !changes.isEmpty {
                lastSend = clock.now
                try await exchange.send(changes)
            }
            if fetches { try await exchange.fetchUnlessGiven() }
            outcome = .synced
        } catch is SignedOut {
            outcome = .notNeeded
        } catch AuthError.needsSignIn {
            outcome = .needsSignIn
        } catch AuthError.server(.unreachable) {
            outcome = .unreachable
        } catch {
            log.info("Want to Listen failed: \(String(describing: error), privacy: .public)")
            outcome = .failed
        }
        log.info("Want to Listen: \(String(describing: outcome), privacy: .public)")
        return outcome
    }
}

/// Signed out, or in as someone else, while a request was under way: its reply isn't for this database any more.
private struct SignedOut: Error {}

/// One run's requests, in order, with each reply stored as it comes.
private final class Exchange {
    private let database: AppDatabase
    private let api: any ServerAPI
    private let auth: Auth
    private let identity: ServerIdentity
    /// Whether replies replace the stored list, or only confirm what was sent (see
    /// ``AppDatabase/confirmWantToListen(_:sent:)``).
    private let takesWholeList: Bool
    private var hasList = false

    init(
        database: AppDatabase, api: any ServerAPI, auth: Auth, identity: ServerIdentity, takesWholeList: Bool
    ) {
        self.database = database
        self.api = api
        self.auth = auth
        self.identity = identity
        self.takesWholeList = takesWholeList
    }

    /// Adds before removes: taking the last Book off deletes the playlist.
    func send(_ changes: [WantToListenChange]) async throws {
        let adds = changes.filter(\.isAdded)
        let removes = changes.filter { !$0.isAdded }
        if !adds.isEmpty { try await add(adds) }
        if !removes.isEmpty { try await remove(removes) }
    }

    /// Fetches the list, unless a reply to what was sent gave it. A playlist that's gone is looked for by name again.
    func fetchUnlessGiven() async throws {
        guard !hasList else { return }
        if let playlist = try database.wantToListenPlaylist() {
            do {
                let fetched = try await call { api, server, token throws(ServerAPIError) in
                    try await api.playlist(playlist.id, etag: playlist.etag, on: server, accessToken: token)
                }
                if let fetched { try store(fetched) }
                return
            } catch AuthError.server(.unexpectedStatus(404)) {
                try forget()
            }
        }
        if try await findByName() == nil { try forget() }
    }

    private func add(_ adds: [WantToListenChange]) async throws {
        if let playlist = try database.wantToListenPlaylist() {
            do {
                return try await add(adds, to: playlist.id)
            } catch AuthError.server(.unexpectedStatus(404)) {
                try forget()
            }
        }
        if let found = try await findByName() {
            return try await add(adds, to: found)
        }
        let identity = identity
        let created = try await call { api, server, token throws(ServerAPIError) in
            try await api.createPlaylist(
                named: WantToListen.playlistName, inLibrary: identity.libraryID, on: server, accessToken: token)
        }
        try store(created)
        try await add(adds, to: created.id)
    }

    /// One batch. A 400 means a Book in it is gone from the Server and none were added: they then go one at a time,
    /// and the ones turned down again are dropped.
    private func add(_ adds: [WantToListenChange], to id: String) async throws {
        do {
            try await addBatch(adds, to: id)
        } catch AuthError.server(.unexpectedStatus(400)) {
            for change in adds {
                do {
                    try await addBatch([change], to: id)
                } catch AuthError.server(.unexpectedStatus(400)) {
                    log.notice("Dropped a Want to Listen change: the Server doesn't have the Book")
                    try database.dropWantToListenChanges([change])
                }
            }
        }
    }

    private func addBatch(_ adds: [WantToListenChange], to id: String) async throws {
        let bookIDs = adds.map(\.bookID)
        let reply = try await call { api, server, token throws(ServerAPIError) in
            try await api.addToPlaylist(id, bookIDs: bookIDs, on: server, accessToken: token)
        }
        try store(reply, sent: adds)
    }

    /// Without a playlist (it's gone, or there never was one) there's nothing to take the Books off: done.
    private func remove(_ removes: [WantToListenChange]) async throws {
        var id = try database.wantToListenPlaylist()?.id
        if id == nil { id = try await findByName() }
        guard let id else { return try forget(sentRemoves: removes) }
        let bookIDs = removes.map(\.bookID)
        do {
            let reply = try await call { api, server, token throws(ServerAPIError) in
                try await api.removeFromPlaylist(id, bookIDs: bookIDs, on: server, accessToken: token)
            }
            try store(reply, sent: removes)
        } catch AuthError.server(.unexpectedStatus(404)) {
            try forget(sentRemoves: removes)
        }
    }

    /// Looks for the playlist by name, and takes over the one found. Returns its id.
    private func findByName() async throws -> String? {
        let identity = identity
        let playlists = try await call { api, server, token throws(ServerAPIError) in
            try await api.playlists(inLibrary: identity.libraryID, on: server, accessToken: token)
        }
        guard let found = WantToListen.playlist(in: playlists) else { return nil }
        try store(found)
        return found.id
    }

    private func store(_ playlist: ServerPlaylist, sent: [WantToListenChange] = []) throws {
        try checkSignedIn()
        if takesWholeList {
            try database.applyWantToListen(playlist, sent: sent)
            hasList = true
        } else {
            try database.confirmWantToListen(playlist, sent: sent)
        }
    }

    private func forget(sentRemoves: [WantToListenChange] = []) throws {
        try checkSignedIn()
        try database.forgetWantToListenPlaylist(sentRemoves: sentRemoves)
        hasList = false
    }

    private func checkSignedIn() throws {
        guard try database.serverIdentity() == identity else { throw SignedOut() }
    }

    private func call<T: Sendable>(
        _ request: @Sendable (any ServerAPI, URL, String) async throws(ServerAPIError) -> T
    ) async throws -> T {
        let (api, server) = (api, identity.serverURL)
        return try await auth.authorized { token throws(ServerAPIError) in try await request(api, server, token) }
    }
}
