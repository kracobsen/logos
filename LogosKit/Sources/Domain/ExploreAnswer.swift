import Foundation

/// The three answers to a Book in Explore.
public enum ExploreAnswer: Sendable, Hashable, CaseIterable {
    /// Puts the Book on Want to Listen.
    case wantToListen
    /// Marks the Book as Finished.
    case alreadyListened
    /// Sets the Book aside until a reset.
    case notNow
}

/// An answer the listener gave, with what it wrote: what Undo takes back.
public struct GivenAnswer: Sendable, Hashable {
    public let answer: ExploreAnswer
    public let bookID: String
    /// The progress Already Listened wrote; `nil` for the other answers, which write none.
    public let progress: BookProgress?

    public init(_ answer: ExploreAnswer, bookID: String, progress: BookProgress? = nil) {
        self.answer = answer
        self.bookID = bookID
        self.progress = progress
    }

    /// Whether the Book still is as this answer left it. If not, it has changed since, and Undo leaves it alone.
    ///
    /// - Parameter book: the Book as it is now; `nil` when the Library no longer has it.
    public func holds(for book: ExploreBook?) -> Bool {
        guard let book, !book.isNotOnServer else { return false }
        switch answer {
        case .wantToListen: return book.isOnWantToListen
        case .alreadyListened: return book.progress?.isFinished == true && book.progress == progress
        case .notNow: return book.isNotNow && !book.isStarted
        }
    }
}
