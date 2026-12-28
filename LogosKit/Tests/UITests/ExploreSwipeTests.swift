import CoreGraphics
import Domain
import Testing
import UI

@Suite("Swiping a card in Explore")
struct ExploreSwipeTests {
    @Test(
        "Left is Want to Listen, up is Already Listened, right is Not Now",
        arguments: [
            (CGSize(width: -120, height: 0), ExploreAnswer.wantToListen),
            (CGSize(width: 0, height: -120), .alreadyListened),
            (CGSize(width: 120, height: 0), .notNow), (CGSize(width: -130, height: -90), .wantToListen),
            (CGSize(width: 90, height: -130), .alreadyListened), (CGSize(width: 130, height: 90), .notNow),
        ])
    func directions(translation: CGSize, answer: ExploreAnswer) {
        let swipe = ExploreSwipe(translation)
        #expect(swipe.answer == answer)
        #expect(swipe.givenAnswer == answer)
    }

    @Test("Letting go gives the answer from 100 pt; before that the card only leans towards it")
    func distance() {
        #expect(ExploreSwipe(CGSize(width: -100, height: 0)).givenAnswer == .wantToListen)

        let short = ExploreSwipe(CGSize(width: -99, height: 0))
        #expect(short.answer == .wantToListen)
        #expect(short.givenAnswer == nil)
        #expect(short.progress == 0.99)
        #expect(ExploreSwipe(CGSize(width: 0, height: -50)).progress == 0.5)
        #expect(ExploreSwipe(CGSize(width: 300, height: 0)).progress == 1)
    }

    @Test("Down does nothing, however far, and neither does a card that's hardly moved")
    func nothing() {
        #expect(ExploreSwipe(CGSize(width: 0, height: 300)).answer == nil)
        #expect(ExploreSwipe(CGSize(width: -120, height: 300)).givenAnswer == nil)
        #expect(ExploreSwipe(.zero).answer == nil)
        #expect(ExploreSwipe(CGSize(width: 5, height: 0)).answer == nil)
    }
}
