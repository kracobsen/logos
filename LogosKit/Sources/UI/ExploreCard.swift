import Domain
import Store

/// What a card in Explore shows on its two sides, worked out off the main thread before the card is needed.
nonisolated public struct ExploreCard: Sendable, Hashable, Identifiable {
    /// The Book.
    public let id: String
    public let title: String
    public let author: String
    /// `"Fixture Saga #1.5"`, or `"Saga #2, World #14"` in several Series. Empty in none.
    public let series: String
    /// `"7 h 5 min"`. Empty if the Server didn't say.
    public let duration: String
    public let narrator: String
    public let year: String
    /// `"Fiction, Classics"`
    public let genres: String
    /// As plain text; empty for none.
    public let description: String
    /// The description without its line breaks, for the front's one line.
    public let descriptionLine: String

    /// What VoiceOver reads for the front: title, author, Series and duration in words. Not the description, so that
    /// going through cards stays quick; it's an item of its own on the back.
    public let spoken: String

    /// The size its cover is decoded at: every pixel of the file, whatever room the card has for it.
    public static let coverPixelSize = CoverSize.width

    init(_ book: BookDetail) {
        id = book.id
        title = book.title
        author = book.authorName
        series = book.series.map(\.label).joined(separator: ", ")
        duration = book.duration > 0 ? BookDetailModel.duration(book.duration) : ""
        narrator = book.narratorName
        year = book.publishedYear ?? ""
        genres = book.genres.joined(separator: ", ")
        description = book.description.map(plainText(fromHTML:)) ?? ""
        descriptionLine = description.split(whereSeparator: \.isNewline).joined(separator: " ")
        spoken = [title, author, series, book.duration > 0 ? BookDetailModel.spokenDuration(book.duration) : ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The cards of these Books, without the ones the Library doesn't have.
    @concurrent
    static func read(_ bookIDs: [String], from database: AppDatabase) async throws -> [ExploreCard] {
        try bookIDs.compactMap { try database.bookDetail(id: $0).map(ExploreCard.init) }
    }
}
