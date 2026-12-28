# Want to Listen is a playlist on the Server

Want to Listen is kept as an audiobookshelf playlist of that name, so that other clients show it too and it survives signing out or a new phone. A playlist is the only list the Server keeps per user. The Server's list is the real one: Logos keeps a copy for offline use and applies its own unsent changes on top. The Not Now answers stay on the phone, because the Server has no place meant for them.

## Considered Options

- **Only on the phone.** Rejected: signing out would delete the list, and no other client could show it.
- **A collection.** Rejected: everyone with access to the Library sees it, and an ordinary account isn't allowed to change it.
- **Not Now on the Server too**, as a second playlist or a flag on each Book's progress. Rejected: the first shows the Books you've set aside in every other client, and the second creates progress for Books you've never started.

## Consequences

- The Server deletes a playlist with its last Book, so a list deleted elsewhere looks the same as an emptied one. Logos treats both as empty and makes a new playlist for the next Book.
- The Server doesn't say when the list changed, so a Book added offline can come back after it was removed elsewhere.
- Every read and every change returns the whole list, about 19 KB per Book, so Logos sends changes together instead of one at a time.
- The listener can rename or reorder the playlist in other clients. Logos follows it by id and keeps its order.
