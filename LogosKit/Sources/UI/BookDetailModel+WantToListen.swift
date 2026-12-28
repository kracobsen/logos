import Foundation

/// Book detail's bookmark icon: adds the Book to Want to Listen, or takes it off.
public enum WantToListenToggle: Sendable, Hashable {
    case add
    case remove

    public var title: String {
        switch self {
        case .add: "Add to Want to Listen"
        case .remove: "Remove from Want to Listen"
        }
    }

    public var systemImage: String {
        switch self {
        case .add: "bookmark"
        case .remove: "bookmark.fill"
        }
    }
}

extension BookDetailModel {
    /// What the bookmark icon does now, or `nil` for no icon: a Book that's In Progress or Not on Server can't be on
    /// the list.
    public var wantToListenToggle: WantToListenToggle? {
        guard let detail, !detail.isNotOnServer, !progress.status.isStarted else { return nil }
        return isOnWantToListen ? .remove : .add
    }

    /// The bookmark icon was tapped.
    public func toggleWantToListen() {
        guard let toggle = wantToListenToggle else { return }
        do {
            try database.setWantToListen(toggle == .add, forBook: bookID, at: sync.clock.now)
        } catch {
            log.error("Couldn't change Want to Listen: \(String(describing: error), privacy: .public)")
        }
    }
}
