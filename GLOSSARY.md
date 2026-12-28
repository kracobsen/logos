# Logos

A personal iPhone client for an audiobookshelf server that plays audiobooks from local downloads only.

## Language

**Server**:
The single audiobookshelf instance the app is signed in to, with one user account.
_Avoid_: Backend, host, instance

**Library**:
The one audiobookshelf book library the app is pointed at, chosen at sign-in.
_Avoid_: Collection, catalogue (when meaning the server-side library)

**Book**:
A single audiobook in the Library; the unit you browse, download, and play.
_Avoid_: Title, item, library item, audiobook

**Series**:
An ordered group of Books as the Server reports it; a Book can belong to several Series, each with its own place in the reading order.
_Avoid_: Saga, collection, cycle

**Download**:
A whole Book (all of its audio files and its cover) kept on the device; it is downloaded only when every file is present and verified, and only a downloaded Book can be played.
_Avoid_: Offline copy, cached book, partial download

**Not on Server**:
A downloaded Book that the Server no longer lists; it stays on the device and playable until its Download is removed.
_Avoid_: Orphaned, deleted, missing book

**In Progress**:
A Book that has been started and not finished, whether or not it is downloaded.
_Avoid_: Continue listening, currently reading, started

**Finished**:
A Book that has been listened to its end (playback reached, or was left within the last 30 seconds of, its last Chapter) or marked as such by hand; playing it again starts from the beginning and makes it no longer Finished.
_Avoid_: Completed, done, read

**Want to Listen**:
The listener's one list of Books they've picked to listen to later, kept on the Server so other clients show it too. Being on it doesn't download a Book, and a Book leaves it on becoming In Progress or Finished; one that's already Finished can be put on it to hear again.
_Avoid_: Wishlist, up next, queue, playlist, collection

**Not Now**:
The listener's answer that sets a Book aside while looking for the next one, so it isn't offered again until they reset; putting the Book on Want to Listen clears it. It is known only to this device and changes nothing else about the Book.
_Avoid_: Maybe, skipped, dismissed, not interested

**Chapter**:
A named section of a Book, as the Server reports it; a Book the Server reports no Chapters for is a single Chapter. The unit the Sleep Timer counts.
_Avoid_: Track, file, part

**Sleep Timer**:
A request to stop playback at the end of the Xth Chapter from now, counting the Chapter currently playing as the first.
_Avoid_: Timer, sleep mode

**Listening session**:
One stretch of listening to one Book, as reported to the Server for its history and stats; it carries on across short pauses and ends on a long pause, a switch to another Book, Finished or a Sleep Timer stop.
_Avoid_: Play session, listen, playback session

**Finished change**:
A change to a Book's Finished, made on this device and stamped with when the listener made it, waiting to reach the Server; a later change to the same Book replaces it.
_Avoid_: Finished update, completion event

**Want to Listen change**:
A Book put on or taken off Want to Listen on this device, waiting to reach the Server; a later change to the same Book replaces it.
_Avoid_: List update, playlist edit

**Outbox**:
What this device holds for the Server and hasn't had acknowledged yet: listening sessions, Finished changes and Want to Listen changes. A Book with a listening session or a Finished change in the outbox is never overwritten by progress from the Server.
_Avoid_: Queue, pending sync, upload queue
