import Domain
import Foundation
import GRDB
import Testing

@testable import Store

@Suite("Migration v8-refetch-covers: every cover is fetched again at 900 px")
struct CoverMigrationTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    var url: URL { directory.appending(path: "logos.sqlite") }

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// A database from before the migration, holding `books` with their cover versions, opened by this Logos.
    func migrated(_ books: [(book: ListedBook, coverVersion: Int64?, notOnServer: Bool)]) throws -> AppDatabase {
        do {
            let pool = try DatabasePool(path: url.path(percentEncoded: false))
            try AppDatabase.migrator.migrate(pool, upTo: "v7-server-too-old")
            try pool.write { db in
                for (book, coverVersion, notOnServer) in books {
                    try ListedBookRecord(book).insert(db)
                    try db.execute(
                        sql: "UPDATE book SET coverVersion = ?, notOnServer = ? WHERE id = ?",
                        arguments: [coverVersion, notOnServer, book.id])
                }
            }
        }
        return try AppDatabase.open(at: url)
    }

    @Test("Covers already on the phone are behind again, and still shown until the new ones replace them")
    func storedCoversAreBehind() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = try migrated([
            (listedBook("One", updatedAt: 5), 5, false),
            (listedBook("Two", updatedAt: 6), 6, false),
        ])

        #expect(
            Set(try database.coversBehind()) == [
                CoverToFetch(bookID: "One", version: 5, hasCover: true),
                CoverToFetch(bookID: "Two", version: 6, hasCover: true),
            ])
        // 0, not NULL: a Book without a version shows no cover.
        #expect(try database.coverVersions() == ["One": 0, "Two": 0])
    }

    @Test("A cover not fetched yet stays that way, and a Not on Server Book keeps showing the one it has")
    func otherBooks() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = try migrated([
            (listedBook("Not fetched", updatedAt: 5), nil, false),
            (listedBook("Not on Server", updatedAt: 6), 6, true),
        ])

        #expect(try database.coversBehind() == [CoverToFetch(bookID: "Not fetched", version: 5, hasCover: true)])
        #expect(try database.coverVersions() == ["Not on Server": 0])
    }
}
