import CoreGraphics
import Domain

/// How far the top card has been dragged, and what that means: left is Want to Listen, up is Already Listened, right
/// is Not Now, and down does nothing.
nonisolated public struct ExploreSwipe: Sendable, Hashable {
    /// How far the card has to go, in points, for letting go to give the answer.
    public static let distance: CGFloat = 100

    /// The answer the card leans towards, or `nil` when it has hardly moved or goes down.
    public let answer: ExploreAnswer?
    /// How far towards ``answer`` the card is, from 0 to 1.
    public let progress: Double

    public init(_ translation: CGSize) {
        let answer: ExploreAnswer?
        let moved: CGFloat
        if abs(translation.width) >= abs(translation.height) {
            moved = abs(translation.width)
            answer = translation.width < 0 ? .wantToListen : .notNow
        } else {
            moved = -translation.height
            answer = .alreadyListened
        }
        self.answer = moved > 8 ? answer : nil
        progress = moved > 8 ? min(moved / Self.distance, 1) : 0
    }

    /// The answer letting go now gives, or `nil` when the card goes back.
    public var givenAnswer: ExploreAnswer? { progress >= 1 ? answer : nil }
}
