import Domain
import SwiftUI

extension ExploreAnswer {
    /// The answer's name, also for VoiceOver and Voice Control.
    nonisolated public var title: String {
        switch self {
        case .wantToListen: "Want to Listen"
        case .alreadyListened: "Already Listened"
        case .notNow: "Not Now"
        }
    }

    /// The text under its button, where there's room for less.
    nonisolated var buttonText: String {
        switch self {
        case .alreadyListened: "Listened"
        case .wantToListen, .notNow: title
        }
    }

    /// What Voice Control takes for its button: the name, and the text that's on the screen if that's another.
    nonisolated public var voiceControlNames: [String] {
        buttonText == title ? [title] : [title, buttonText]
    }

    /// What VoiceOver says after the answer.
    nonisolated public var announcement: String {
        switch self {
        case .wantToListen: "Added to Want to Listen"
        case .alreadyListened: "Marked as Finished"
        case .notNow: "Not Now"
        }
    }

    /// What VoiceOver says after Undo took the answer back.
    nonisolated public var undoneAnnouncement: String {
        switch self {
        case .wantToListen: "Removed from Want to Listen"
        case .alreadyListened: "No longer Finished"
        case .notNow: "Not Now undone"
        }
    }

    var systemImage: String {
        switch self {
        case .wantToListen: "bookmark.fill"
        case .alreadyListened: "checkmark"
        case .notNow: "clock"
        }
    }

    var tint: Color {
        switch self {
        case .wantToListen: .green
        case .alreadyListened: .indigo
        case .notNow: .orange
        }
    }

    /// Where an answered card flies to, well off the screen: the way it's swiped.
    var exit: CGSize {
        switch self {
        case .wantToListen: CGSize(width: -600, height: 0)
        case .alreadyListened: CGSize(width: 0, height: -1000)
        case .notNow: CGSize(width: 600, height: 0)
        }
    }
}
