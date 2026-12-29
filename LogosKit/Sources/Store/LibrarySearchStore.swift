import Domain
import Foundation
import GRDB

/// The reads behind the Library tab's sort, filter and search: every Book's progress, and every Series.
extension AppDatabase {
    /// Every stored progress, by Book id (including Books no longer in the Library).
    public func progressByBook() throws -> [String: BookProgress] {
        try pool.read(Self.fetchProgressByBook)
    }

    /// Every progress by Book id now, then again after each change.
    public func progressByBookUpdates() -> AsyncThrowingStream<[String: BookProgress], any Error> {
        observe(Self.fetchProgressByBook)
    }

    /// Every Series with a Book in the Library, by id.
    public func librarySeries() throws -> [LibrarySeries] {
        try pool.read(Self.fetchLibrarySeries)
    }

    /// Every Series now, then again after each change.
    public func librarySeriesUpdates() -> AsyncThrowingStream<[LibrarySeries], any Error> {
        observe(Self.fetchLibrarySeries)
    }

    @Sendable static func fetchProgressByBook(_ db: Database) throws -> [String: BookProgress] {
        var byBook: [String: BookProgress] = [:]
        for record in try ProgressRecord.fetchAll(db) {
            byBook[record.bookID] = record.progress
        }
        return byBook
    }

    /// Named after its most recently updated Book, as in the Series tab.
    @Sendable static func fetchLibrarySeries(_ db: Database) throws -> [LibrarySeries] {
        var names: [String: String] = [:]
        var bookIDs: [String: Set<String>] = [:]
        let rows = try Row.fetchCursor(
            db,
            sql: """
                SELECT bookSeries.seriesID, bookSeries.name, bookSeries.bookID
                FROM bookSeries JOIN book ON book.id = bookSeries.bookID
                ORDER BY book.updatedAt DESC
                """
        )
        while let row = try rows.next() {
            let seriesID: String = row["seriesID"]
            if names[seriesID] == nil { names[seriesID] = row["name"] }
            bookIDs[seriesID, default: []].insert(row["bookID"])
        }
        // By id, so the same Series always make the same value and an observation sees no change.
        return bookIDs.map { LibrarySeries(id: $0, name: names[$0] ?? "", bookIDs: $1) }.sorted { $0.id < $1.id }
    }
}
