import Domain

/// The tap Explore → first card signpost: begun when the tab is chosen, ended when the first card is on screen with its
/// cover (or when there are no cards to show).
final class ExploreSignpost {
    private var interval: SignpostInterval?

    func begin() {
        end()
        interval = Signposts.begin(.tapExploreToFirstCard)
    }

    /// Ends the interval; later calls do nothing.
    func end() {
        interval?.end()
        interval = nil
    }
}
