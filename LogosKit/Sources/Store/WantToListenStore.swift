import Domain
import Foundation
import GRDB

/// A `wantToListenChange` row: a Book put on or taken off Want to Listen, waiting to reach the Server. One per Book
/// at most; a later change replaces it, with a new `id`.
struct WantToListenChangeRecord: Codable, FetchableRecord, TableRecord {
    static let databaseTableName = "wantToListenChange"

    var id: Int64
    var bookID: String
    var isAdded: Bool
    var changedAt: Int64  // ms since 1970

    var change: WantToListenChange {
        WantToListenChange(
            id: id, bookID: bookID, isAdded: isAdded, changedAt: Date(millisecondsSince1970: changedAt))
    }
}

/// Want to Listen (ADR 0003): the last list fetched from the Server, with this device's unsent changes on top.
///
/// None of its tables refer to `book`: the list can name a Book the Library doesn't have yet.
extension AppDatabase {
    /// Migration `v9-want-to-listen`.
    static func registerWantToListenMigration(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v9-want-to-listen") { db in
            // One row at most (id is always 1): the playlist Logos follows, and the ETag of the list as stored.
            try db.create(table: "wantToListenPlaylist") { table in
                table.primaryKey("id", .integer).check { $0 == 1 }
                table.column("playlistID", .text).notNull()
                table.column("etag", .text)
            }
            // The playlist's Books, in its order.
            try db.create(table: "wantToListenBook") { table in
                table.primaryKey("bookID", .text)
                table.column("position", .integer).notNull()
            }
            // `id` gives the order the changes were made in. Never used again, so it also tells a change from a later
            // one for the same Book.
            try db.create(table: "wantToListenChange") { table in
                table.autoIncrementedPrimaryKey("id")
                table.column("bookID", .text).notNull().unique()
                table.column("isAdded", .boolean).notNull()
                table.column("changedAt", .integer).notNull()
            }
        }
    }

    // MARK: The list as the listener sees it

    /// The Books on the list, newest first, unsent changes included. It can name Books the Library doesn't have.
    public func wantToListenBookIDs() throws -> [String] {
        try pool.read(Self.fetchWantToListenBookIDs)
    }

    /// Whether the Book is on the list, unsent changes included.
    public func isOnWantToListen(_ bookID: String) throws -> Bool {
        try pool.read { db in try Self.isOnWantToListen(db, bookID: bookID) }
    }

    /// Whether the Book is on the list now, then again after each change.
    public func isOnWantToListenUpdates(ofBook bookID: String) -> AsyncThrowingStream<Bool, any Error> {
        observe { db in try Self.isOnWantToListen(db, bookID: bookID) }
    }

    /// The In Progress tab's rows.
    public func inProgressLists() throws -> InProgressLists {
        try pool.read(Self.fetchInProgressLists)
    }

    /// The In Progress tab's rows now, then again after each change.
    public func inProgressListsUpdates() -> AsyncThrowingStream<InProgressLists, any Error> {
        observe(Self.fetchInProgressLists)
    }

    @Sendable static func fetchWantToListenBookIDs(_ db: Database) throws -> [String] {
        let onServer = try String.fetchAll(db, sql: "SELECT bookID FROM wantToListenBook ORDER BY position")
        return try WantToListen.bookIDs(onServer: onServer, changes: fetchWantToListenChanges(db))
    }

    /// Prepared once per connection: it runs on every position write while a Book plays.
    static func isOnWantToListen(_ db: Database, bookID: String) throws -> Bool {
        let statement = try db.cachedStatement(
            sql: """
                SELECT IFNULL(
                    (SELECT isAdded FROM wantToListenChange WHERE bookID = :bookID),
                    EXISTS (SELECT 1 FROM wantToListenBook WHERE bookID = :bookID))
                """)
        return try Bool.fetchOne(statement, arguments: ["bookID": bookID]) ?? false
    }

    @Sendable private static func fetchInProgressLists(_ db: Database) throws -> InProgressLists {
        try InProgressLists(inProgress: fetchInProgressRows(db), wantToListen: fetchWantToListenRows(db))
    }

    /// Books that are Not on Server, or not in the Library (yet), are left out.
    private static func fetchWantToListenRows(_ db: Database) throws -> [WantToListenRow] {
        let bookIDs = try fetchWantToListenBookIDs(db)
        guard !bookIDs.isEmpty else { return [] }
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT id, title, authorName, duration FROM book
                WHERE NOT notOnServer AND id IN (\(databaseQuestionMarks(count: bookIDs.count)))
                """,
            arguments: StatementArguments(bookIDs)
        ).map { row in
            WantToListenRow(
                id: row["id"], title: row["title"], authorName: row["authorName"], duration: row["duration"])
        }
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        return bookIDs.compactMap { byID[$0] }
    }

    // MARK: Changes

    /// Puts the Book on the list or takes it off, as of `date`. The change waits in the outbox to be sent, replacing
    /// an earlier one for the Book. Does nothing if the list already is that way, or for adding a Book that's
    /// In Progress or Not on Server: those can't be on it. Returns whether that changed anything.
    ///
    /// - Parameter check: what has to be true of the Book for it.
    @discardableResult
    public func setWantToListen(
        _ wants: Bool, forBook bookID: String, at date: Date, if check: ExploreBook.Check? = nil
    ) throws -> Bool {
        try pool.write { db in
            guard try Self.passes(check, db, bookID: bookID),
                try Self.isOnWantToListen(db, bookID: bookID) != wants
            else { return false }
            if wants {
                guard try Self.fetchProgress(db, bookID: bookID)?.isInProgress != true,
                    try Bool.fetchOne(db, sql: "SELECT notOnServer FROM book WHERE id = ?", arguments: [bookID])
                        != true
                else { return false }
            }
            try Self.queueWantToListenChange(db, bookID: bookID, isAdded: wants, at: date)
            return true
        }
    }

    /// Takes the Book off the list if this progress write starts it, or makes it Finished when it wasn't. Runs in the
    /// transaction of every progress write, local or fetched.
    static func leaveWantToListen(_ db: Database, after progress: BookProgress, wasFinished: Bool) throws {
        guard progress.isInProgress || (progress.isFinished && !wasFinished),
            try isOnWantToListen(db, bookID: progress.bookID)
        else { return }
        try queueWantToListenChange(db, bookID: progress.bookID, isAdded: false, at: progress.lastChanged)
    }

    /// Deletes a Book's unsent change (with the Book itself, when its Download is removed while Not on Server).
    static func deleteWantToListenChange(_ db: Database, bookID: String) throws {
        try db.execute(sql: "DELETE FROM wantToListenChange WHERE bookID = ?", arguments: [bookID])
    }

    private static func queueWantToListenChange(_ db: Database, bookID: String, isAdded: Bool, at date: Date) throws {
        try deleteWantToListenChange(db, bookID: bookID)
        if isAdded { try deleteNotNow(db, bookID: bookID) }
        try db.execute(
            sql: "INSERT INTO wantToListenChange (bookID, isAdded, changedAt) VALUES (?, ?, ?)",
            arguments: [bookID, isAdded, date.millisecondsSince1970])
    }

    // MARK: Sending and fetching

    /// The playlist Logos follows, or `nil` when it hasn't found or made one (or it's gone).
    public func wantToListenPlaylist() throws -> WantToListenPlaylist? {
        try pool.read { db in
            try Row.fetchOne(db, sql: "SELECT playlistID, etag FROM wantToListenPlaylist WHERE id = 1")
                .map { WantToListenPlaylist(id: $0["playlistID"], etag: $0["etag"]) }
        }
    }

    /// The changes the Server hasn't confirmed, in the order they were made.
    public func unsentWantToListenChanges() throws -> [WantToListenChange] {
        try pool.read(Self.fetchWantToListenChanges)
    }

    /// The unsent changes now, then again after each change to them.
    public func unsentWantToListenChangeUpdates() -> AsyncThrowingStream<[WantToListenChange], any Error> {
        observe(Self.fetchWantToListenChanges)
    }

    /// Makes the Server's list the stored one, after a successful progress fetch. A Book on it that's In Progress
    /// here is taken off, as a change to send. The ones on it lose their Not Now answer.
    ///
    /// - Parameter sent: the changes the Server had when it answered. The ones the list shows leave the outbox,
    ///   unless they were changed again since.
    public func applyWantToListen(_ playlist: ServerPlaylist, sent: [WantToListenChange] = []) throws {
        try pool.write { db in
            try Self.saveWantToListen(
                db, WantToListenPlaylist(id: playlist.id, etag: playlist.etag), bookIDs: playlist.bookIDs)
            try Self.deleteWantToListenChanges(db, sent.filter { $0.isShown(by: playlist) })
            for bookID in try Self.fetchWantToListenBookIDs(db) {
                try Self.deleteNotNow(db, bookID: bookID)
                guard let progress = try Self.fetchProgress(db, bookID: bookID), progress.isInProgress else { continue }
                try Self.queueWantToListenChange(db, bookID: bookID, isAdded: false, at: progress.lastChanged)
            }
        }
    }

    /// Takes over what the `sent` changes did to the Server's list, and nothing else in the reply. For a send without
    /// a progress fetch before it: a Book finished in another client and then put on the list there would otherwise
    /// come in before its progress, and leave the list when that arrives.
    ///
    /// If something else had changed too, the `ETag` is left out, so the next fetch gets the whole list.
    public func confirmWantToListen(_ playlist: ServerPlaylist, sent: [WantToListenChange]) throws {
        try pool.write { db in
            let shown = sent.filter { $0.isShown(by: playlist) }
            var bookIDs = try String.fetchAll(db, sql: "SELECT bookID FROM wantToListenBook ORDER BY position")
            for change in shown {
                if !change.isAdded {
                    bookIDs.removeAll { $0 == change.bookID }
                } else if !bookIDs.contains(change.bookID) {
                    bookIDs.append(change.bookID)
                }
            }
            let etag = bookIDs == playlist.bookIDs ? playlist.etag : nil
            try Self.saveWantToListen(db, WantToListenPlaylist(id: playlist.id, etag: etag), bookIDs: bookIDs)
            try Self.deleteWantToListenChanges(db, shown)
        }
    }

    /// The playlist is gone from the Server (or there never was one): the list is empty but for the unsent adds, and
    /// `sentRemoves` are done.
    public func forgetWantToListenPlaylist(sentRemoves: [WantToListenChange] = []) throws {
        try pool.write { db in
            try db.execute(sql: "DELETE FROM wantToListenPlaylist")
            try db.execute(sql: "DELETE FROM wantToListenBook")
            try Self.deleteWantToListenChanges(db, sentRemoves)
        }
    }

    /// Gives up on changes the Server will never take (their Books are gone), unless they were changed again since.
    public func dropWantToListenChanges(_ changes: [WantToListenChange]) throws {
        try pool.write { db in try Self.deleteWantToListenChanges(db, changes) }
    }

    @Sendable private static func fetchWantToListenChanges(_ db: Database) throws -> [WantToListenChange] {
        try WantToListenChangeRecord.order(Column("id")).fetchAll(db).map(\.change)
    }

    private static func saveWantToListen(_ db: Database, _ playlist: WantToListenPlaylist, bookIDs: [String]) throws {
        try db.execute(
            sql: """
                INSERT INTO wantToListenPlaylist (id, playlistID, etag) VALUES (1, ?, ?)
                ON CONFLICT(id) DO UPDATE SET playlistID = excluded.playlistID, etag = excluded.etag
                """,
            arguments: [playlist.id, playlist.etag])
        try db.execute(sql: "DELETE FROM wantToListenBook")
        for (position, bookID) in bookIDs.enumerated() {
            try db.execute(
                sql: "INSERT INTO wantToListenBook (bookID, position) VALUES (?, ?)", arguments: [bookID, position])
        }
    }

    /// By `id`: a Book changed again since has another one, and keeps it.
    private static func deleteWantToListenChanges(_ db: Database, _ changes: [WantToListenChange]) throws {
        for change in changes {
            try db.execute(sql: "DELETE FROM wantToListenChange WHERE id = ?", arguments: [change.id])
        }
    }
}

extension WantToListenChange {
    /// The added Book is on the Server's list, or the removed one isn't.
    fileprivate func isShown(by playlist: ServerPlaylist) -> Bool {
        playlist.bookIDs.contains(bookID) == isAdded
    }
}
