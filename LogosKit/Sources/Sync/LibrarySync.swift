import Domain
import Foundation
import ServerAPI
import Store

/// What started a sync.
public enum SyncTrigger: Sendable, Hashable {
    /// The app launched (sync after the first frame).
    case launch
    /// The app came back to the foreground. Syncs only if the last successful sync is older than
    /// ``LibrarySync/foregroundInterval``.
    case foreground
    /// The user chose Refresh.
    case manual
}

/// How a sync ended. Only ``synced`` changed anything; every other outcome leaves the Store as it was.
public enum SyncOutcome: Sendable, Hashable {
    /// The Library list was applied.
    case synced
    /// Nothing to do: signed out, or a foreground return soon after the last successful sync.
    case notNeeded
    /// The Server couldn't be reached (offline, DNS, timeout...).
    case unreachable
    /// The Server runs a version below 2.36 (or one that can't be read). Syncing stops until it's upgraded.
    case serverTooOld(found: String)
    /// The Server rejected the sign-in. Sync pauses until the user signs in again.
    case needsSignIn
    /// The Server answered, but with an error, an empty list or one that can't be read. Nothing was applied.
    case failed
}

/// The catalogue sync: keeps the Store's Library in step with the Server.
///
/// One actor, so the work runs off the main thread, and triggers that arrive while a sync runs share it rather than
/// starting another. Each sync:
/// 1. rechecks the Server version (`/status`) and stops below 2.36;
/// 2. stage 1: fetches the full Library list and applies it to the Store in one transaction, deleting Books the
///    Server no longer lists. An empty, failed or undecodable list is never applied.
///    Then it fetches progress, sends the Want to Listen changes and, if the progress fetch worked, fetches that list
///    (``WantToListenSync``).
/// 3. stage 2: fetches full Book data for every Book that's behind (`LibrarySync+BookData.swift`);
/// 4. stage 3: fetches covers that are behind (`CoverSync`).
///
/// Sync never throws and never blocks the UI:
/// failures are logged and reported as a ``SyncOutcome``.
public actor LibrarySync {
    /// A foreground return syncs only if the last successful sync is older than this.
    public static let foregroundInterval: Duration = .seconds(15 * 60)

    let database: AppDatabase
    let api: any ServerAPI
    let auth: Auth
    /// The sync's Clock, for the UI's timed messages too.
    public nonisolated let clock: any Clock
    private var running: Task<SyncOutcome, Never>?
    private let coverSync: CoverSync?
    /// The progress fetch, sharing this sync's `Auth`. Each sync runs it after stage 1; a foreground return runs it
    /// even when the Library isn't due.
    public nonisolated let progress: ProgressSync
    /// The listening-sessions outbox, sharing this sync's `Auth`; it runs a progress fetch after each send.
    public nonisolated let outbox: SessionOutbox
    /// Want to Listen, sharing this sync's `Auth`. Each sync sends its changes, and fetches it after a successful
    /// progress fetch.
    public nonisolated let wantToListen: WantToListenSync
    /// Needs sign-in and Server too old, signing in again and the token side of signing out, sharing this sync's
    /// `Auth`.
    public nonisolated let connection: Connection

    /// - Parameter covers: where stage 3 keeps covers. Without it, covers aren't synced.
    public init(database: AppDatabase, api: any ServerAPI, auth: Auth, clock: any Clock, covers: CoverFiles? = nil) {
        self.database = database
        self.api = api
        self.auth = auth
        self.clock = clock
        coverSync = covers.map { CoverSync(database: database, api: api, auth: auth, covers: $0) }
        connection = Connection(database: database, auth: auth)
        progress = ProgressSync(database: database, api: api, auth: auth, connection: connection)
        outbox = SessionOutbox(
            database: database, api: api, auth: auth, clock: clock, progress: progress, connection: connection)
        wantToListen = WantToListenSync(
            database: database, api: api, auth: auth, clock: clock, connection: connection)
    }

    /// Syncs, or joins the sync already running.
    public func sync(_ trigger: SyncTrigger) async -> SyncOutcome {
        if let running { return await running.value }
        if trigger == .foreground, !isDueOnForeground() {
            // Progress has no 15-minute gate: every return to the foreground picks it up. Want to Listen is only sent.
            _ = await progress.fetch()
            await wantToListen.send()
            return .notNeeded
        }
        let task = Task { await run() }
        running = task
        let outcome = await task.value
        running = nil
        log.info(
            "Sync (\(String(describing: trigger), privacy: .public)): \(String(describing: outcome), privacy: .public)")
        return outcome
    }

    private func isDueOnForeground() -> Bool {
        do {
            guard let last = try database.lastLibrarySync() else { return true }
            return clock.now.timeIntervalSince(last) > Self.foregroundInterval.seconds
        } catch {
            log.error("Couldn't read the last sync time: \(String(describing: error), privacy: .public)")
            return true
        }
    }

    private func run() async -> SyncOutcome {
        let identity: ServerIdentity
        let isFirstSync: Bool
        do {
            guard let signedIn = try database.serverIdentity() else { return .notNeeded }
            identity = signedIn
            isFirstSync = try database.lastLibrarySync() == nil
        } catch {
            log.error("Couldn't read the sync state: \(String(describing: error), privacy: .public)")
            return .failed
        }
        let interval = Signposts.begin(isFirstSync ? .firstSync : .syncWithNoChanges)
        defer { interval.end() }

        if let stop = await checkVersion(of: identity.serverURL) { return stop }
        let outcome = await applyList(of: identity)
        if outcome == .synced || outcome == .failed {
            // After stage 1 (so Books new in this list get their progress too) and before the slower stages.
            if case .fetched = await progress.fetch() {
                await wantToListen.sync()
            } else {
                // Only fetching the list needs the progress; the changes don't.
                await wantToListen.send()
            }
        }
        guard outcome == .synced else { return outcome }
        // Stage 2: full Book data. Only a rejected sign-in changes the outcome.
        if let stop = await fetchFullData(of: identity) { return stop }
        // Stage 3: covers. Failures leave them behind for the next sync; they don't change the outcome.
        await coverSync?.run(on: identity.serverURL)
        return outcome
    }

    /// `nil` if the Server may be synced with, otherwise why not.
    private func checkVersion(of server: URL) async -> SyncOutcome? {
        do {
            let status = try await api.status(of: server)
            guard status.isSupported else {
                log.notice("Server version \(status.reportedVersion, privacy: .public) is below 2.36: not syncing")
                await connection.serverVersionChecked(tooOld: status.reportedVersion)
                return .serverTooOld(found: status.reportedVersion)
            }
            await connection.serverVersionChecked(tooOld: nil)
            return nil
        } catch .unreachable {
            return .unreachable
        } catch {
            log.info("Status failed: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }

    /// Stage 1.
    private func applyList(of identity: ServerIdentity) async -> SyncOutcome {
        let books: [ListedBook]
        do {
            let api = api
            books = try await auth.authorized { token throws(ServerAPIError) in
                try await api.books(inLibrary: identity.libraryID, on: identity.serverURL, accessToken: token)
            }
        } catch .needsSignIn {
            return .needsSignIn
        } catch .server(.unreachable) {
            return .unreachable
        } catch {
            log.info("The Library list failed: \(String(describing: error), privacy: .public)")
            return .failed
        }
        guard !books.isEmpty else {
            log.notice("The Server sent an empty Library list: not applied")
            return .failed
        }
        do {
            // Signed out (or in as someone else) meanwhile: the list isn't for this database any more.
            guard try database.serverIdentity() == identity else { return .notNeeded }
            let applied = try database.applyLibraryList(books, syncedAt: clock.now)
            log.info("Applied \(books.count) Books, removed \(applied.removedBookIDs.count)")
            return .synced
        } catch {
            log.error("Couldn't apply the Library list: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }
}

extension Duration {
    fileprivate var seconds: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}
