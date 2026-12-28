import Domain
import Foundation
import GRDB

/// A `progress` row: one Book's progress.
///
/// Deliberately not a foreign key to `book`: local progress is never deleted because the Server lacks it, so it
/// outlives its Book leaving the Library and is there again if the same id comes back.
struct ProgressRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "progress"

    var bookID: String
    var position: Double
    var lastChanged: Int64  // ms since 1970, when the user acted
    var isFinished: Bool

    init(_ progress: BookProgress) {
        bookID = progress.bookID
        position = progress.position
        lastChanged = progress.lastChanged.millisecondsSince1970
        isFinished = progress.isFinished
    }

    var progress: BookProgress {
        BookProgress(
            bookID: bookID,
            position: position,
            lastChanged: Date(millisecondsSince1970: lastChanged),
            isFinished: isFinished
        )
    }

    /// Migration `v3-progress`.
    static func createTable(_ db: Database) throws {
        try db.create(table: "progress") { table in
            table.primaryKey("bookID", .text)
            table.column("position", .double).notNull()
            table.column("lastChanged", .integer).notNull()
            table.column("isFinished", .boolean).notNull()
        }
        try db.create(index: "progress_lastChanged", on: "progress", columns: ["lastChanged"])
    }
}

/// What applying fetched progress changed.
public struct AppliedProgress: Sendable, Hashable {
    /// The Books whose progress the fetch replaced.
    public let changedBookIDs: Set<String>
}

extension AppDatabase {
    /// Saves one Book's progress, replacing what was there.
    public func saveProgress(_ progress: BookProgress) throws {
        try pool.write { db in _ = try Self.writeProgress(progress, db) }
    }

    /// Writes one Book's progress, and takes it off Want to Listen if that starts or finishes it. Returns whether it
    /// was Finished before.
    static func writeProgress(_ progress: BookProgress, _ db: Database) throws -> Bool {
        let wasFinished =
            try Bool.fetchOne(db, sql: "SELECT isFinished FROM progress WHERE bookID = ?", arguments: [progress.bookID])
            ?? false
        try ProgressRecord(progress).upsert(db)
        try leaveWantToListen(db, after: progress, wasFinished: wasFinished)
        return wasFinished
    }

    /// The Book's progress, or `nil` if it has none.
    public func progress(ofBook bookID: String) throws -> BookProgress? {
        try pool.read { db in try Self.fetchProgress(db, bookID: bookID) }
    }

    /// The Book's progress now, then again after each change.
    public func progressUpdates(ofBook bookID: String) -> AsyncThrowingStream<BookProgress?, any Error> {
        observe { db in try Self.fetchProgress(db, bookID: bookID) }
    }

    /// Applies progress fetched from the Server in one transaction, by ``ProgressMerge``: last-writer-wins on when the
    /// user acted, and only real changes are written. Records for Books not in the Library are ignored, and so are
    /// Books with unsent sessions or a Finished change. Nothing is ever deleted.
    @discardableResult
    public func applyFetchedProgress(_ records: [FetchedProgress]) throws -> AppliedProgress {
        let adopted = try pool.write { db in
            let books = try Set(String.fetchAll(db, sql: "SELECT id FROM book"))
            var local: [String: BookProgress] = [:]
            for record in try ProgressRecord.fetchAll(db) {
                local[record.bookID] = record.progress
            }
            // A Book with unsent sessions or a Finished change keeps its local progress; it's compared again once
            // they're confirmed. A Want to Listen change doesn't hold it.
            let unsent = try Self.bookIDsWithUnsentEntries(db)
            var adopted: [String: BookProgress] = [:]
            for fetched in records where books.contains(fetched.bookID) && !unsent.contains(fetched.bookID) {
                guard let progress = ProgressMerge.adopting(fetched, over: local[fetched.bookID]) else { continue }
                try ProgressRecord(progress).upsert(db)
                try Self.leaveWantToListen(
                    db, after: progress, wasFinished: local[fetched.bookID]?.isFinished ?? false)
                local[fetched.bookID] = progress
                adopted[fetched.bookID] = progress
            }
            return adopted
        }
        if !adopted.isEmpty {
            fetchedProgress.send(adopted.values.sorted { $0.bookID < $1.bookID })
        }
        return AppliedProgress(changedBookIDs: Set(adopted.keys))
    }

    /// The In Progress Books in the Library (started, not Finished), most recently changed first.
    public func inProgressRows() throws -> [InProgressRow] {
        try pool.read(Self.fetchInProgressRows)
    }

    /// The In Progress rows now, then again after each change.
    public func inProgressRowUpdates() -> AsyncThrowingStream<[InProgressRow], any Error> {
        observe(Self.fetchInProgressRows)
    }

    static func fetchProgress(_ db: Database, bookID: String) throws -> BookProgress? {
        try ProgressRecord.fetchOne(db, key: bookID)?.progress
    }

    @Sendable static func fetchInProgressRows(_ db: Database) throws -> [InProgressRow] {
        try Row.fetchAll(
            db,
            sql: """
                SELECT book.id, book.title, book.authorName, book.duration, book.notOnServer, progress.position,
                    progress.lastChanged
                FROM progress JOIN book ON book.id = progress.bookID
                WHERE progress.isFinished = 0 AND progress.position > 0
                ORDER BY progress.lastChanged DESC, book.id
                """
        ).map { row in
            InProgressRow(
                id: row["id"],
                title: row["title"],
                authorName: row["authorName"],
                duration: row["duration"],
                position: row["position"],
                lastChanged: Date(millisecondsSince1970: row["lastChanged"]),
                isNotOnServer: row["notOnServer"]
            )
        }
    }
}
