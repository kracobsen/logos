import Domain
import Testing
import UI

@Suite("What Explore's answers are called, and what VoiceOver says about them")
struct ExploreAnswerTextTests {
    @Test(
        "After an answer VoiceOver says what it did, and after Undo what it took back",
        arguments: [
            (.wantToListen, "Added to Want to Listen", "Removed from Want to Listen"),
            (.alreadyListened, "Marked as Finished", "No longer Finished"),
            (.notNow, "Not Now", "Not Now undone"),
        ] as [(ExploreAnswer, String, String)])
    func announcements(answer: ExploreAnswer, given: String, undone: String) {
        #expect(answer.announcement == given)
        #expect(answer.undoneAnnouncement == undone)
    }

    @Test("Voice Control takes the name of an answer, and the shorter text under its button")
    func names() {
        #expect(ExploreAnswer.alreadyListened.voiceControlNames == ["Already Listened", "Listened"])
        #expect(ExploreAnswer.wantToListen.voiceControlNames == ["Want to Listen"])
        #expect(ExploreAnswer.notNow.voiceControlNames == ["Not Now"])
    }
}
