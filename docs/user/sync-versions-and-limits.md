# Sync: older versions and limits
<!-- id: sync-versions-and-limits; keys: sync, downgrade, older TextMouth, not synced; src: TextMouth/Models/Sync/SyncProjection.swift -->

Part of [TextMouth's documentation](../../README.md).

The rest of sync is in [Syncing your library between your devices](syncing-your-library.md).

## Older versions
<!-- id: sync-older-versions; keys: version 0.6.0, later TextMouth, placeholder, episodes; src: TextMouthProductionTests/SyncOlderVersionsTests.swift, TextMouthProductionTests/SyncFeedTests.swift, TextMouth/Parsers/BookFormat.swift -->

A TextMouth before version 0.6.0 reads the library as before and ignores the sync files, but it can't open a book that is only in the cloud.
Update every device before you set up sync.
A TextMouth that finds a folder made by a later one leaves it alone and says "A later TextMouth made this sync folder.
Update TextMouth to use it."

A caption book (a .vtt or .srt file added as a book, see [Caption files as books](reads-text-files.md#caption-files-as-books)) needs 0.6.10 on every device.
An LRC or TTML one, and a FictionBook, need 0.6.11.
A [saved email or mailbox](formats-list.md#text-files) needs 0.6.14.
An older TextMouth hides such a book and syncs without it.
After you go back to an older version, sync can drop the book from the Reading List.

For an episode's or article's place, bookmarks, played mark and deletion to travel, use TextMouth 0.6.20 or later on both devices.
TextMouth 0.6.19 still syncs subscriptions and ignores those changes to individual episodes.
Once you update it, the next sync brings them.

0.6.22 keeps every author and more details of a book.
Update every device together: 0.6.21 keeps one line of authors and doesn't get the further names or the new details.
A password set on a 0.6.21 device leaves details synced before in the sync folder until a newer device syncs.

0.6.23 also syncs a folder's choices under [Listening in Folder Settings](library-window.md#the-folder-settings-sheet).
Open the next book in goes only from Mac to Mac.
If you had chosen differently on two devices before, each keeps its own choice until you change it on either.
If sync combines two folders, the older folder's choices count.
A choice that only the other one had stays on its device.

## What isn't synced yet
<!-- id: sync-not-yet; keys: settings, feeds, statistics, sorts, views, Dropbox, text edits, books imported on both; src: TextMouth/Models/Sync/SyncFolderPlan.swift, TextMouth/Models/Sync/SyncProjection.swift, TextMouth/Models/Sync/SyncApplier.swift; status: incomplete; issues: FR134 -->

- Settings, the feeds' global settings, statistics, sorts, views, folders' sort options, and the manual order stay on each device.
  A folder's sort order follows it when a rename or move arrives from another device.
- Only iCloud Drive is used; Dropbox and Google Drive aren't.
- Nothing is deleted from the TextMouth Sync folder, and books that are the same on two devices aren't folded together there.
- A book imported on both devices before they synced stays one book on each, but its place and bookmarks don't pass between them.
  If you edit the sound in one copy and save it, both devices can then have the original and the edited copy.
