import Foundation

/// What the player shows for a position: elapsed and left in the current Chapter (for the Chapter-scoped scrubber),
/// and how far through the whole Book it is. All in Book seconds, except the `…AtSpeed` times, which are the
/// wall-clock seconds playing them takes (or took) at ``speed``.
public struct PlaybackTimes: Sendable, Hashable {
    /// Held to the Book.
    public let position: Double
    public let chapter: Chapter
    public let bookDuration: Double
    /// The speed playing runs at (1 = normal).
    public let speed: Double

    /// - Parameter chapter: the Chapter to show, whatever the position: while the listener drags the scrubber it stays
    ///   the one the drag began in, also at its very end (which is where the next one starts). Without it, the one the
    ///   position is in.
    public init(
        position: Double, chapters: ChapterList, bookDuration: Double, speed: Double = 1, in chapter: Chapter? = nil
    ) {
        self.position = min(max(position, 0), max(bookDuration, 0))
        self.chapter = chapter ?? chapters.chapter(at: self.position)
        self.bookDuration = bookDuration
        self.speed = speed > 0 && speed.isFinite ? speed : 1
    }

    public var chapterElapsed: Double { min(max(position - chapter.start, 0), chapter.duration) }
    public var chapterLeft: Double { max(chapter.end - position, 0) }
    /// 0...1 through the Chapter.
    public var chapterFraction: Double { chapter.duration > 0 ? chapterElapsed / chapter.duration : 0 }
    public var bookLeft: Double { max(bookDuration - position, 0) }
    /// 0...1 through the Book.
    public var bookFraction: Double { bookDuration > 0 ? position / bookDuration : 0 }

    /// The real time the Chapter so far takes at ``speed``.
    public var chapterElapsedAtSpeed: Double { chapterElapsed / speed }
    /// The real time the rest of the Chapter takes at ``speed``.
    public var chapterLeftAtSpeed: Double { chapterLeft / speed }
    /// The real time the rest of the Book takes at ``speed``.
    public var bookLeftAtSpeed: Double { bookLeft / speed }
}
