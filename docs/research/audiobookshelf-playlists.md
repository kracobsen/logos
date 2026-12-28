# audiobookshelf playlists and collections for one personal list

Research for [#77](https://github.com/kracobsen/logos/issues/77). Question: what can the Server offer for storing one personal list of Books, Want to Listen, and could anything per user hold the Not Now answers? This gives facts and costs. The choice is made in [#79](https://github.com/kracobsen/logos/issues/79).

**Sources and trust.** Everything comes from the Server source at tag [`v2.37.1`](https://github.com/advplyr/audiobookshelf/tree/v2.37.1) (commit `3563d49`), plus the two libraries it locks where their defaults matter: Sequelize 6.35.2 and Express 4.18.2. **All of it was read, none of it was observed on a running Server.** The published docs at [api.audiobookshelf.org](https://api.audiobookshelf.org/) say they are out of date; section 7 lists where they differ.

**Server versions.** Nothing here differs between v2.36.0 and v2.37.1. `PlaylistController`, `CollectionController`, `MeController`, `UserController`, `ApiRouter`, `ApiCacheManager`, `PlaybackSessionManager` and the `Playlist*`, `Collection*`, `User` and `MediaProgress` models are byte-identical in the two tags, and both lock the same Sequelize and Express versions. Some of the other files cited did change, but not in the lines cited.

Links use `S/` for `https://github.com/advplyr/audiobookshelf/blob/v2.37.1/`. Vocabulary follows `GLOSSARY.md`. The Server calls a Book a "library item", and wherever a Book is named below, its id is the **library item id**.

---

## 1. Summary

- **A playlist is the per-user list.** It belongs to one user and one Library, only its owner can read or change it, and it needs no permission beyond access to the Library.
- **A collection is shared.** It has no owner. Everyone with access to the Library sees it, and changing it needs the `update` permission, which ordinary users lack by default.
- **The batch playlist endpoints are safe to retry; the single-Book ones are not.** Batch add skips Books already there and batch remove skips Books already gone, both with 200. The single forms answer 400 and 404.
- **A playlist disappears with its last Book**, whether a client removes the Book or the Book is deleted from the Server. The next add needs a new playlist, with a new id.
- **Nothing says when the list last changed.** `lastUpdate` moves only when the name or description changes. Changes are per Book, though, so a late offline change touches only the Books it names.
- **There is no per-user settings store.** Not Now could only go in something meant for another purpose: a second playlist, a progress flag, bookmarks, or the hidden-Series list.

## 2. Who owns it, who sees it, what permission it needs

| | Playlist | Collection |
|---|---|---|
| Belongs to | One user and one Library ([S/server/models/Playlist.js#L214-L238](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/Playlist.js#L214-L238)) | One Library. There is no user column ([S/server/models/Collection.js#L164-L185](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/Collection.js#L164-L185)) |
| Who sees it | Only the owner. Anyone else gets 403, admins included ([S/server/controllers/PlaylistController.js#L575-L593](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L575-L593)) | Everyone with access to the Library, minus Books hidden from them by tag or explicit-content limits ([S/server/models/Collection.js#L77-L111](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/Collection.js#L77-L111)) |
| Create | Access to the Library ([S/server/controllers/PlaylistController.js#L40-L43](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L40-L43)) | `update` permission and access to the Library ([S/server/controllers/CollectionController.js#L433-L456](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/CollectionController.js#L433-L456)) |
| Add, rename, reorder | Owner | `update` |
| Remove a Book | Owner | Batch remove (`POST`) needs `update`. The single `DELETE …/book/:id` checks no permission at all, although its comment says it needs `update` (same middleware) |
| Delete the list | Owner | `delete` |
| Can it be empty? | Yes if created empty, but it is deleted when its last Book is removed (section 4) | Can't be created empty ([S/server/controllers/CollectionController.js#L48-L51](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/CollectionController.js#L48-L51)), but stays when its last Book is removed |

Default permissions: `update` is on for root and admin only, and `delete` for root only ([S/server/models/User.js#L169-L183](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/User.js#L169-L183)). A `user` or `guest` account can therefore use playlists but not create or add to collections.

Playlist names aren't unique, and the Server gives no way to mark a playlist as belonging to an app. Logos could find its list again only by id or by name. The playlist also shows up in the web client and any other client that lists playlists, where the listener can rename, reorder, play or delete it.

## 3. Playlist endpoints

Routes: ([S/server/routers/ApiRouter.js#L159-L168](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/routers/ApiRouter.js#L159-L168)) and, for the per-Library list, ([S/server/routers/ApiRouter.js#L81](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/routers/ApiRouter.js#L81)).

| Action | Request | Answer |
|---|---|---|
| List | `GET /api/libraries/:id/playlists` → `{ results, total, limit, page }` ([S/server/controllers/LibraryController.js#L853-L870](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/LibraryController.js#L853-L870)) | The user's playlists in that Library, by name. `limit` and `page` count playlists, not Books. `GET /api/playlists` also works but is marked deprecated ([S/server/controllers/PlaylistController.js#L127-L144](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L127-L144)) |
| Read one | `GET /api/playlists/:id` | 200, 403 (not the owner), 404 |
| Create | `POST /api/playlists` with `{ libraryId, name, description?, items?: [{ libraryItemId }] }` ([S/server/controllers/PlaylistController.js#L29-L125](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L29-L125)) | 200 with the playlist. 400 if any Book is unknown or in another Library |
| **Batch add** | `POST /api/playlists/:id/batch/add` with `{ items: [{ libraryItemId }] }` ([S/server/controllers/PlaylistController.js#L394-L454](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L394-L454)) | 200. Books already there are skipped. **400 for the whole request if any Book no longer exists** |
| **Batch remove** | `POST /api/playlists/:id/batch/remove`, same body ([S/server/controllers/PlaylistController.js#L463-L502](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L463-L502)) | 200. Books not on the list are skipped, including ones the Server no longer has |
| Add one | `POST /api/playlists/:id/item` with `{ libraryItemId }` ([S/server/controllers/PlaylistController.js#L283-L338](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L283-L338)) | 200. **400** `Item already in playlist` |
| Remove one | `DELETE /api/playlists/:id/item/:libraryItemId` ([S/server/controllers/PlaylistController.js#L347-L385](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L347-L385)) | 200. **404** `Media item not found in playlist` |
| Rename, describe, reorder | `PATCH /api/playlists/:id` with `{ name?, description?, items? }` ([S/server/controllers/PlaylistController.js#L166-L256](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L166-L256)) | 200. `items` only reorders: 400 unless it has as many entries as the list. An empty `description` is ignored, so it can be replaced but not cleared |
| Delete | `DELETE /api/playlists/:id` ([S/server/controllers/PlaylistController.js#L265-L272](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L265-L272)) | 200, then 404 if repeated |

The source notes that the web client and the official mobile apps use only the batch forms ([S/server/controllers/PlaylistController.js#L274-L282](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L274-L282)). Error bodies are plain text, not JSON.

**Shape.** `{ id, name, libraryId, userId, description, lastUpdate, createdAt, items: [{ libraryItemId, libraryItem }] }` ([S/server/models/Playlist.js#L335-L376](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/Playlist.js#L335-L376)). `items` is in list order, and new Books go last. The Server stores when each Book was added but doesn't return it ([S/server/models/PlaylistMediaItem.js#L36-L54](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/PlaylistMediaItem.js#L36-L54)), so "newest first" means reversing the array.

**Size.** Every read and every change (except delete) returns the whole playlist with each Book **expanded**: audio files, tracks, chapters and library files ([S/server/models/LibraryItem.js#L1032-L1041](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/LibraryItem.js#L1032-L1041)), ([S/server/models/Book.js#L679-L687](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/Book.js#L679-L687)). There is no minified form, so cost grows with the list even when adding one Book. This wasn't measured.

**Ways to get a Book on the list twice.** No database rule prevents it, and the checks compare only with what was already stored:

- the same Book twice in one create or batch-add request ([S/server/controllers/PlaylistController.js#L414-L427](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L414-L427))
- two adds of the same Book running at the same time

One remove takes away one copy.

**Creating isn't safe to retry.** The client can't choose the id, so a retry after a lost response makes a second playlist with the same name.

## 4. When Books leave

**The last Book is removed.** Both remove endpoints delete the playlist and send `playlist_removed` ([S/server/controllers/PlaylistController.js#L375-L384](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L375-L384)), ([S/server/controllers/PlaylistController.js#L490-L501](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L490-L501)). The response is still 200 with a normal-looking playlist whose `items` is empty. That is the only sign in the response that the id is now dead. Two results:

- A retried remove that had already emptied the list gets 404 `Playlist not found`. For a remove, that means done.
- An add queued against the old id gets 404 and needs a new playlist.

**An empty playlist can exist.** Create accepts a missing or empty `items`; Sequelize's `bulkCreate` returns early for an empty array ([model.js#L2644-L2647](https://github.com/sequelize/sequelize/blob/v6.35.2/src/model.js#L2644-L2647)). Nothing deletes it until a removal empties it: a batch remove that matches nothing leaves it alone, and so does the startup cleanup ([S/server/Database.js#L717-L737](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/Database.js#L717-L737)). This doesn't give a permanent id, because adding a Book and removing it again still deletes the playlist.

**A Book is deleted from the Server.** Every deletion route (one item, batch, items with issues, a Library folder, a whole Library) goes through `handleDeleteLibraryItem`, which takes the Book off every user's playlists, closes the gap in the order, and deletes any playlist left empty ([S/server/routers/ApiRouter.js#L373-L407](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/routers/ApiRouter.js#L373-L407)), ([S/server/models/Playlist.js#L172-L208](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/Playlist.js#L172-L208)). The Book's progress is deleted too. If the same files are added again later, they become a new item that isn't on the list.

**A Book's files go missing.** A scan only sets `isMissing: true` ([S/server/scanner/LibraryScanner.js#L182-L200](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/scanner/LibraryScanner.js#L182-L200)). The Book stays on the playlist with that flag.

**The account is deleted.** Its playlists go with it ([S/server/controllers/UserController.js#L377-L385](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/UserController.js#L377-L385)).

## 5. Conflicts and late changes

**No usable timestamp or version.**

- `lastUpdate` is the playlist row's `updatedAt`. Adding and removing Books writes only the `playlistMediaItems` rows, so `lastUpdate` doesn't move. Only a new name or description saves the playlist row ([S/server/controllers/PlaylistController.js#L191-L201](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L191-L201)).
- There is no revision number, and no write takes a precondition such as `If-Match`.
- Express adds a weak `ETag` to JSON responses by default and answers 304 to a matching `If-None-Match` ([application.js#L82](https://github.com/expressjs/express/blob/4.18.2/lib/application.js#L82), [response.js#L178-L210](https://github.com/expressjs/express/blob/4.18.2/lib/response.js#L178-L210)), and the Server doesn't turn that off. It saves the download when nothing changed. It is a hash of the whole body, so an edit to any listed Book's metadata changes it too, and a proxy may drop it.
- The socket events `playlist_added`, `playlist_updated` and `playlist_removed` go to the owner's connected clients only ([S/server/SocketAuthority.js#L67-L78](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/SocketAuthority.js#L67-L78)). Missed events aren't replayed. Logos has no socket connection today.

So the way to see another client's change is to fetch the list and compare the Book ids with the last set fetched.

**What an offline change sent late does**, using the batch endpoints:

| Late change | Meanwhile on the Server | Result |
|---|---|---|
| Add a Book | Other Books added or removed | Both changes stand |
| Add a Book | The same Book was added, then removed elsewhere | It comes back. The Server can't tell that the add is older |
| Remove a Book | The same Book was removed and added again elsewhere | It is removed |
| Add several Books | One of them was deleted from the Server | 400, and **none** are added |
| Add or remove | The playlist is gone (emptied or deleted) | 404 |
| Add, when the playlist is gone, from two devices | Each creates its own | Two playlists with the same name |
| Rename, describe | Renamed elsewhere | The late one wins |
| Reorder | A Book was added or removed elsewhere | 400 `Length mismatch`. If one was added and another removed, the length matches and the order is overwritten |

No add or remove ever replaces the whole list, so nothing outside the named Books is lost.

**Side effect on the Server.** Any playlist, collection or user write clears the Server's whole API cache, for all users. Progress writes clear only a small part ([S/server/managers/ApiCacheManager.js#L55-L64](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/managers/ApiCacheManager.js#L55-L64)). The next full Library list after such a write is built from the database again.

## 6. Where Not Now could go

Apart from playlists and listening sessions, an ordinary user writes their own data only through the `/api/me` routes ([S/server/routers/ApiRouter.js#L173-L195](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/routers/ApiRouter.js#L173-L195)). They cover progress, bookmarks, hidden Series, password, sign-in sessions and e-reader devices. **There is no route for free-form settings.** The user record has a free-form `extraData` field, but no route lets a client write to it freely, and the admin route rejects it by name ([S/server/controllers/UserController.js#L216-L224](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/UserController.js#L216-L224)).

### Options

**A second playlist, "Not Now".** Everything in sections 2 to 5 applies.
- *Fits:* one request resets it (delete the playlist). Offline adds merge.
- *Costs:* a visible playlist of rejected Books in every other client. It is likely to be the longer list, and each answer returns all of it, expanded.

**The progress flag `hideFromContinueListening`**, set on a Book that was never started. Written with `PATCH /api/me/progress/:libraryItemId` or the batch form ([S/server/controllers/MeController.js#L275-L319](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/MeController.js#L275-L319)), and read from `GET /api/me/progress`, which Logos already fetches.
- *Fits:* one true/false per Book, safe to repeat, and small. The new record has position 0 and isn't Finished ([S/server/models/User.js#L800-L826](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/User.js#L800-L826)), so the Server still counts the Book as not started ([S/server/utils/queries/libraryItemsBookFilters.js#L114-L126](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/utils/queries/libraryItemsBookFilters.js#L114-L126)) and Logos wouldn't show it as In Progress. The flag clears itself when the position changes ([S/server/models/MediaProgress.js#L214-L217](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/MediaProgress.js#L214-L217)). The record goes when the Book does.
- *Costs:*
  - It creates a progress record for every Book answered. Its `startedAt` is the time of the answer, not of any listening ([S/server/models/MediaProgress.js#L172-L174](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/MediaProgress.js#L172-L174)).
  - The flag already means "hidden from Continue Listening". Other clients set it on started Books, so Logos would have to read it as Not Now only on Books at position 0 and not Finished.
  - Setting it moves the progress record's `lastUpdate`. If another device listened to the Book offline before that and reports it afterwards, the Server keeps the session but doesn't update the position ([S/server/managers/PlaybackSessionManager.js#L230-L234](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/managers/PlaybackSessionManager.js#L230-L234)). Sending `lastUpdate` avoids this for an existing record ([S/server/models/MediaProgress.js#L252-L264](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/MediaProgress.js#L252-L264)), but it is ignored when the record is new.
  - Reset means a batch write naming every Book. The batch answers 200 even when some entries fail.

**The progress field `ebookLocation`.** A free string on the same record. It has all the costs above, doesn't clear itself, and holds the reading position for Books that include an ebook.

**Bookmarks.** Per user and per Book, with a number `time` and any non-empty `title` ([S/server/controllers/MeController.js#L327-L424](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/MeController.js#L327-L424)). One marked bookmark per Book, or one bookmark holding the whole set as text, would both be accepted.
- *Fits:* adding the same `time` twice is safe ([S/server/models/User.js#L853-L875](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/User.js#L853-L875)). All are read at once with `GET /api/me/bookmarks`.
- *Costs:* they show as bookmarks in other clients. There is no batch form, so a reset is one request per Book. When a Book is deleted its bookmarks stay, and the remove route then answers 404, so they can't be cleaned up. Holding the whole set in one bookmark makes every write replace the set, so the last device to write wins.

**Hidden Series (`seriesHideFromContinueListening`).** A per-user list of Series ids, changed with `GET /api/me/series/:id/remove-from-continue-listening` and `…/readd-to-continue-listening` ([S/server/controllers/MeController.js#L532-L562](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/MeController.js#L532-L562)).
- *Fits:* a Series-wide "not now" is close to what the map wants for Book 1 of a Series. Both calls are safe to repeat.
- *Costs:* it holds only Series, so a Book outside a Series needs another home. It removes the Series from the Continue Series shelf in other clients ([S/server/utils/queries/libraryItemsBookFilters.js#L729-L736](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/utils/queries/libraryItemsBookFilters.js#L729-L736)), and Logos couldn't tell its own entries from ones the listener set elsewhere. Reset is one request per Series.

**The playlist's `description`.** Free text, not length-checked, on the Want to Listen playlist ([S/server/controllers/PlaylistController.js#L183-L201](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L183-L201)).
- *Fits:* it could carry the Not Now ids, or a timestamp of Logos's own. Saving it does move `lastUpdate`.
- *Costs:* the web client shows it as text. Each write replaces it, so the last device wins. It is lost whenever the list empties.

**Tags.** Not per user. A tag is part of the Book's metadata, so every user sees it. Setting one needs `update` ([S/server/controllers/LibraryItemController.js#L1238-L1246](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/LibraryItemController.js#L1238-L1246)) and counts as an edit to the Book ([S/server/controllers/LibraryItemController.js#L269-L281](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/LibraryItemController.js#L269-L281)). Admins can also use tags to limit what an account sees ([S/server/models/User.js#L658-L667](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/User.js#L658-L667)), so tags already have a second job.

**E-reader devices.** Any user can write entries with `POST /api/me/ereader-devices`, but they live in the Server's email settings and need a name and email address ([S/server/controllers/MeController.js#L595-L639](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/MeController.js#L595-L639)). Not a workable home.

### Side by side

| | Holds | Requests to reset | Two devices offline | Seen in other clients |
|---|---|---|---|---|
| On the phone only | Anything | None | Each keeps its own | No. Lost at sign-out today |
| Second playlist | Books | 1 | Merges | Yes, as a playlist |
| `hideFromContinueListening` | Books | 1 batch naming every Book | Merges | Hardly: a progress record at 0 |
| Bookmark per Book | Books | 1 per Book | Merges | Yes, as bookmarks |
| Hidden Series | Series only | 1 per Series | Merges | Yes: Continue Series changes |
| Playlist `description` | Text | 1 | Last write wins | Yes, as text |
| Tags | Books, for all users | 1: a batch edit naming every Book, or deleting the tag as an admin | Last write wins, per Book | Yes, to everyone |

"Merges" means answers for different Books are all kept. A reset on one device doesn't stop another device's queued answers from arriving afterwards.

### What syncing Want to Listen as a playlist would take

- Remembering the playlist id, and finding or creating the playlist when the id is gone.
- Queued adds and removes for each Book, sent in batches, with 404 on a remove counted as done and 400 on an add retried without the deleted Books.
- Fetching the list and comparing ids to pick up changes from other clients.
- A rule for two playlists with the same name.

## 7. Where the published docs differ

- They give 500 for an empty batch `items` array. The source answers 400 ([S/server/controllers/PlaylistController.js#L395-L397](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/controllers/PlaylistController.js#L395-L397)).
- They list a `coverPath` parameter for create and update. The source ignores it; playlists have no cover column.
- They don't mark `GET /api/playlists` as deprecated.
- They do agree that a playlist is deleted when it becomes empty.

Two points in the earlier [API research](https://github.com/kracobsen/logos/blob/research/abs-api/docs/research/audiobookshelf-api.md) (section 7 and section 3) also need correcting:

- It says a `lastUpdate` sent with a progress `PATCH` is ignored. For an existing record the Server does apply it ([S/server/models/MediaProgress.js#L252-L264](https://github.com/advplyr/audiobookshelf/blob/v2.37.1/server/models/MediaProgress.js#L252-L264)). Logos already sends it.
- It says no `ETag` or 304 handling was found for JSON routes. None is written in the Server, but Express does it by default (section 5).

## 8. Not settled

- How large a playlist response is for a realistic list, since every change returns all of it.
- How the official mobile apps and other clients show an empty playlist or a progress record at position 0. Only the Server and its web client are in this source.
