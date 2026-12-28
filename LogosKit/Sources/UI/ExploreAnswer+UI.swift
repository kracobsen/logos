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
    var buttonText: String {
        switch self {
        case .alreadyListened: "Listened"
        case .wantToListen, .notNow: title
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
