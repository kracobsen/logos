import Foundation

/// A playlist on the Server, as Logos reads it: Want to Listen is one (ADR 0003).
public struct ServerPlaylist: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    /// The Server's ms since 1970.
    public let createdAt: Int64
    /// The Books in the playlist's order (new ones go last), each once.
    public let bookIDs: [String]
    /// The reply's `ETag`, for asking whether the playlist has changed since. `nil` when the reply had none, or
    /// wasn't the playlist's own.
    public let etag: String?

    public init(id: String, name: String, createdAt: Int64, bookIDs: [String], etag: String? = nil) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        var seen = Set<String>()
        self.bookIDs = bookIDs.filter { seen.insert($0).inserted }
        self.etag = etag
    }
}

/// A Book put on or taken off Want to Listen on this device, waiting in the outbox to reach the Server.
///
/// A Book has at most one: a later change replaces it. Unlike a ``FinishedChange``, it never stops progress from the
/// Server from being applied to its Book.
public struct WantToListenChange: Sendable, Hashable, Identifiable {
    /// Counts up with every change and is never used again, so a change made since has another one.
    public let id: Int64
    public let bookID: String
    /// Put on the list, or taken off it.
    public let isAdded: Bool
    /// When the listener added or removed the Book, or started or finished it. Kept to the millisecond.
    public let changedAt: Date

    public init(id: Int64, bookID: String, isAdded: Bool, changedAt: Date) {
        self.id = id
        self.bookID = bookID
        self.isAdded = isAdded
        self.changedAt = changedAt
    }
}

/// The rules for Want to Listen.
public enum WantToListen {
    /// The name of the playlist Logos takes over or creates.
    public static let playlistName = "Want to Listen"

    /// The Books on the list as the listener sees it, newest first: the unsent adds, then the Server's playlist
    /// reversed, without the ones taken off since.
    ///
    /// - Parameter changes: the unsent changes, oldest first.
    public static func bookIDs(onServer: [String], changes: [WantToListenChange]) -> [String] {
        let changed = Set(changes.map(\.bookID))
        return changes.reversed().filter(\.isAdded).map(\.bookID)
            + onServer.reversed().filter { !changed.contains($0) }
    }

    /// The playlist to take over when Logos doesn't follow one yet: the one with the name, ignoring upper and lower
    /// case; of several, the one created first.
    public static func playlist(in playlists: [ServerPlaylist]) -> ServerPlaylist? {
        playlists.filter { $0.name.caseInsensitiveCompare(playlistName) == .orderedSame }
            .min { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }
}

/// One Want to Listen row in the In Progress tab.
public struct WantToListenRow: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let authorName: String
    /// In seconds; 0 if the Server didn't say.
    public let duration: TimeInterval

    public init(id: String, title: String, authorName: String, duration: TimeInterval) {
        self.id = id
        self.title = title
        self.authorName = authorName
        self.duration = duration
    }
}

/// What the In Progress tab shows, read in one go: a Book that's started moves from the one list to the other without
/// ever being in both, or in neither.
public struct InProgressLists: Sendable, Hashable {
    /// Started, unfinished Books, most recently changed first.
    public let inProgress: [InProgressRow]
    /// Want to Listen, newest first.
    public let wantToListen: [WantToListenRow]

    public init(inProgress: [InProgressRow] = [], wantToListen: [WantToListenRow] = []) {
        self.inProgress = inProgress
        self.wantToListen = wantToListen
    }
}

/// The playlist on the Server that Logos follows as Want to Listen, by id.
public struct WantToListenPlaylist: Sendable, Hashable, Identifiable {
    public let id: String
    /// The `ETag` of the list as it's stored. `nil` asks for the whole list the next time.
    public let etag: String?

    public init(id: String, etag: String?) {
        self.id = id
        self.etag = etag
    }
}
