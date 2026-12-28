import Domain
import Foundation
import Testing

@Suite("Want to Listen: the order, and which playlist it is")
struct WantToListenTests {
    func change(_ id: Int64, _ bookID: String, added: Bool) -> WantToListenChange {
        WantToListenChange(id: id, bookID: bookID, isAdded: added, changedAt: Date(timeIntervalSince1970: 0))
    }

    func playlist(_ id: String, _ name: String, createdAt: Int64) -> ServerPlaylist {
        ServerPlaylist(id: id, name: name, createdAt: createdAt, bookIDs: [])
    }

    @Test("Newest first: the playlist reversed")
    func reversed() {
        #expect(
            WantToListen.bookIDs(onServer: ["first", "second", "third"], changes: []) == ["third", "second", "first"])
    }

    @Test("Unsent adds come before the playlist, the last one added on top")
    func addsOnTop() {
        #expect(
            WantToListen.bookIDs(
                onServer: ["old"], changes: [change(1, "a", added: true), change(2, "b", added: true)])
                == ["b", "a", "old"])
    }

    @Test("A Book taken off is gone before the Server knows; one that was never on it changes nothing")
    func removed() {
        #expect(
            WantToListen.bookIDs(
                onServer: ["a", "b"], changes: [change(1, "a", added: false), change(2, "c", added: false)]) == ["b"])
    }

    @Test("A Book added again while the Server still has it shows once, on top")
    func addedAgain() {
        #expect(
            WantToListen.bookIDs(onServer: ["a", "b"], changes: [change(3, "a", added: true)]) == ["a", "b"])
    }

    @Test("The playlist is found by name, whatever its upper and lower case")
    func byName() {
        let found = WantToListen.playlist(in: [
            playlist("1", "Road trip", createdAt: 1), playlist("2", "want to LISTEN", createdAt: 2),
        ])
        #expect(found?.id == "2")
        #expect(WantToListen.playlist(in: [playlist("1", "Want to Listen to", createdAt: 1)]) == nil)
    }

    @Test("With several of that name, it's the one created first")
    func createdFirst() {
        let found = WantToListen.playlist(in: [
            playlist("newer", "Want to Listen", createdAt: 20), playlist("older", "Want to listen", createdAt: 10),
        ])
        #expect(found?.id == "older")
    }

    @Test("A Book that's on the playlist twice counts once")
    func duplicates() {
        let twice = ServerPlaylist(id: "1", name: "Want to Listen", createdAt: 1, bookIDs: ["a", "b", "a"])
        #expect(twice.bookIDs == ["a", "b"])
    }
}
