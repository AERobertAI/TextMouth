# Library sync: removals and folder landings
<!-- id: library-sync-removals; keys: removal, held removal, folder deletion, receipts; src: TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Services/Sync/SyncEngine.swift -->

Part of [Library sync](library-sync.md).

## Where children land after a folder deletion
<!-- id: library-sync-automatic-landings; keys: automaticLandings, SyncFolderPlan, parent, move, B133; src: TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Models/Sync/SyncFolderPlan.swift, TextMouth/Models/Sync/SyncProjection.swift -->

Deleting a folder can move a book or subfolder without anyone choosing a new destination.
Before the baseline forgets the old parents, `SyncEngine.automaticLandings` follows them up through folders absent from the current projection.
It checks absence even when the launch hold protects the missing folder after a restart.
If the destination is the nearest surviving ancestor or the root reached that way, only the baseline takes the move.
Sending it as a fresh edit could outweigh another device's removal of the child.
A move to a different destination still travels.

## Book removal receipts
<!-- id: library-sync-removal-receipts; keys: B136, B212, Removals, followingWhatWasHere, followingItsRow, Recently Deleted, presence, removalIDs; src: TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Services/Sync/SyncLocalFiles.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/ViewModels/LibraryViewModel+FolderManagement.swift, TextMouth/ViewModels/RecentlyDeletedBooks.swift -->

With sync active and a device identity on disk, `SyncCenter.removing` asks for a local receipt before each book removal, including books removed with a folder.
So it does while a launch still looks whether the library may sync (`SyncCenter.installing`, B228).
Each question about a removal asks `maySendRemovals(from:)`, which is true just when a receipt would be written, and not `status.isOn`, which is false until then (B314).
A removal from sync already has a stamp and makes no new sync receipt.
Neither does that of a book whose [package another row names](shared-packages.md#with-sync-on).
On iPhone, Recently Deleted keeps its own separate receipts for the packages.
On a syncing Mac, `saveRemoval` waits for the index write before the local command returns.

`SyncLocalFiles.removing` dates the request with the saved clock and writes it atomically.
A failed removal discards the receipt.
If the first write fails, removal still proceeds and a successful removal gets one more write attempt.
If both writes fail, the debug log records a `SYNC_RUN` warning and sync sends no removal.

`SyncCenter` takes the request IDs with the library on the main actor.
A separate ID per request keeps an earlier recording from clearing a second removal of the same book.
Both apps pass a set even when empty, so `SyncEngine.record` discards all book removals inferred from missing rows.
It accepts a receipt only when the filename, device ID and incarnation match.
The full library baseline must show the book present, the projection must lack it and its ID must be absent from `unreadableBookIDs`.

For each eligible book the latest request supplies the stamp for the usual null `presence` entry.
`followingWhatWasHere` moves that stamp past the entries this device wrote for the book, such as a place recorded while removal was under way, and past every value its baseline holds.
A device whose clock is over a day ahead gives such values stamps that no other clock follows, so without this its books would come back.
How far past an entry it goes depends on the key ([stamps](library-sync.md#stamps-and-the-clock)).
At launch a newer live `presence` keeps a leftover receipt at its original time so a recovery still wins, unless that `presence` is over a day ahead of the request.
A later change on another device can still bring back a book.
After recording succeeds the engine retires the receipts it read, including those for books still present, except for [held removals](#holding-a-large-removal).
An interrupted append leaves the receipts for the next run.

## Holding a large removal
<!-- id: library-sync-holding-removals; keys: massRemovalLimit, heldBookIDs, awaitingConfirmation, Sync Now, Stop Syncing, B136; src: TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Services/Sync/SyncLocalFiles.swift, TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Models/Sync/SyncProjection.swift, TextMouth/Models/Sync/SyncApplier.swift -->

`massRemoval` counts books and feeds separately against their baseline counts.
It holds more than 20 removals in one recording, or more than half when the baseline has at least four of that kind.
Copies of a feed at the same address follow the original deletion and do not count towards the limit.

Only book receipts carry a `held` flag across launches.
An earlier batch stays held even if some books return, and its removals do not count towards the next batch.
A later single removal can therefore go through.
`heldBookIDs` contains only books with eligible receipts.
`SyncLaunchHold.settle` preserves their baseline entries for confirmation.
`SyncMerge.apply` passes over those IDs when adding books, so neither a placeholder, a scheduled web book nor a return from Recently Deleted undoes the hold.

Sync Now confirms only the keys held at the press (`heldKeys`), for that run alone.
The run reads the other devices first, then records the removals and sends them, since an older choice made on a clock days ahead could otherwise bring a book back.
If that read had a problem (`SyncCenter.problem(of:)`), they stay held and Sync Now says why (`outcomeLine`).
Confirmed book removals take fresh stamps when recorded so reading on another device during the wait does not undo them.
They, and the removals of folders and feeds, follow every entry the registers hold for the row (`followingItsRow`).
Stop Syncing discards the held book receipts.
Joining the same store again lets the merge put back books still available there.
