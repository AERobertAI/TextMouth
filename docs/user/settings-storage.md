# Settings: the Storage tab
<!-- id: settings-storage-tab; keys: Storage settings, data directory, library folder, disk space, maintenance; src: TextMouth/Views/Settings/StorageSettingsView.swift, TextMouth/ViewModels/SettingsViewModel.swift -->

Part of [TextMouth's documentation](../../README.md).

Of this tab, the iPhone's Settings has Sync, Removal Behavior, and a Storage section, after Removal Behavior.
That section has Library Statistics, Library Maintenance, and Audio Editing.
[Files Not Imported](import-progress-and-errors.md#a-file-sent-to-the-iphone-that-wasnt-imported) follows the statistics when a file sent to the iPhone could not be imported.
Share Logs…, in its About section, stands for the Logs group (see [Library logs](library-logs.md#choosing-where-the-logs-go)).
Its library stays in the app's own folder, which the Files app doesn't show.
Library Maintenance includes Retry Saving and Rebuild Directory.
[Keep encrypted text for protected books](book-passwords.md#keeping-the-text-for-next-time) follows Library Maintenance on the iPhone and is in Library Maintenance on the Mac.
On the iPhone, the switch for originals of converted audio comes next (see Import Behavior below).

## Recently Deleted on the iPhone
<!-- id: iphone-recently-deleted; keys: Recover, Keep Removed Books For, Delete Permanently; src: TextMouth/Platform/iOS/Views/Library/PhoneLibraryEditBar.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Platform/iOS/Views/Library/PhoneRecentlyDeleted.swift, TextMouth/Platform/iOS/Views/Settings/PhoneLibraryStorageRows.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouth/Phone/RecentlyDeletedWording.swift, TextMouth/Services/RecentlyDeleted.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift -->

- In Settings under Removal Behavior, Confirm before removing a book controls removal from a single book's row.
  Its hint and the text below the settings explain that sync can also delete the book on other devices.
  Edit Mode and Find Duplicate Books always ask.
- Keep Removed Books For starts at 30 days.
  Choose 7, 30 or 90 days, or Until I Delete Them.
  A longer choice also holds for the books already in Recently Deleted.
  A shorter one counts only for books you remove from then on.
- If TextMouth closed while you were deciding [which copy to keep](duplicate-books.md#a-duplicates-new-copy-waits-in-the-library), the new copy comes here on the first launch more than a day later.
  It stays until you recover it or delete it yourself.
- When a book's time is up, TextMouth still keeps it for one more week, and the row counts those days.
  So a wrong date on the iPhone can't empty the list at once.
- Removed books still take up space.
  Find Recently Deleted under Library Statistics in Storage, or at the end of the main Library list when it holds anything and you are outside search and Edit Mode.
  VoiceOver says how many books and how much space they take.
- On a book's row, listen for the time left and size.
  Double tap for a menu, or use VoiceOver's Actions rotor.
  Recover brings the book back with its reading place, bookmarks and notes, and tells you where it went.
  If its folder is gone, look at the top level of the Library.
  A missing file can't be recovered from the book's details alone.
- Delete Permanently… asks first and can't be undone.
  More offers Recover All and Delete All Permanently….
  A damaged entry without the book's details offers only deletion.
- If a book was erased while changes to its text or manifest were unsaved, the changes are at the end, under Unsaved Drafts.
  Double tap a draft to share a copy or discard it.
  Delete All Permanently… and the time limit leave drafts alone.
- Removing a feed download frees its space without putting it here.
  See [Saving space on the iPhone](syncing-on-iphone.md#saving-space-on-the-iphone) for what happens on your other devices.

## Storage Directory
<!-- id: storage-directory; keys: data directory, library location, dataDirectoryPath, Status, newer version of TextMouth, library.json, feed index; src: TextMouth/Views/Settings/StorageSettingsView.swift, TextMouth/ViewModels/SettingsViewModel.swift -->

The Storage tab's Storage Directory group shows where the library is (see [Where TextMouth keeps your library](where-your-library-lives.md)) and its Status.
Under the Status, when any are kept, it shows how many books this TextMouth cannot read because a newer one wrote them, as in "1 book in this library needs a newer version of TextMouth.
It is kept as it is, but not shown." or "3 books in this library need a newer version of TextMouth.
They are kept as they are, but not shown."
The count joins the books of library.json to those of the feeds' indexes, and the group says nothing when there are none.

### Retry Saving and Rebuild Directory
<!-- id: storage-retry-rebuild; keys: Retry Saving, Rebuild Directory, Library Maintenance, unsaved changes; src: TextMouth/Views/Settings/StorageSettingsView.swift, TextMouth/Platform/iOS/Views/Settings/PhoneLibraryStorageRows.swift, TextMouth/Services/PersistenceFailureCenter.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift -->

When a save fails, Storage Directory on the Mac and Library Maintenance on the iPhone say which changes are unsaved and why.
When a save can be tried again, choose Retry Saving, even after dismissing the notice in the Library.
VoiceOver says which changes were saved or what still needs attention.

Rebuild Directory, which VoiceOver calls "Rebuild TextMouth directory", is in the same place.
It asks before restoring the library's folders, moving older books into packages and finding books missing from the list.
Books and reading positions are kept, and copies in Recently Deleted stay there.
VoiceOver says what the rebuild is waiting for, then the number of books in the library or what went wrong.
On the iPhone you can leave Settings and come back to read the result.

## Audio Editing storage
<!-- id: audio-editing-storage; keys: original audio, recordingOriginalPolicy, recordingOriginalDays, useInstalledFFmpeg, filter presets, Filter Presets; src: TextMouth/Platform/iOS/Views/Settings/PhoneAudioEditingSettings.swift, TextMouth/Views/Settings/AudioEditingSettingsSection.swift, TextMouth/Views/Settings/AudioFilterPresetsView.swift, TextMouth/Models/AudioEditWording.swift -->

The Storage tab's Audio Editing group sets how long the original audio of recordings and edited audiobooks is kept, and whether an installed ffmpeg runs the audio editor's filters.
It also sets whether the editor previews a filter before applying it and plays half a second after each move, and, through Filter Presets…, the editor's filter presets (see [Editing audio](editing-audio.md)).
The iPhone's Storage section has the same group without the ffmpeg switch.
There, Original audio opens a list of the three choices.
Choose Keep for a number of days and swipe up or down on Days to keep an original to change the number.

## Import Behavior
<!-- id: import-behavior; keys: importDeleteBehavior, keepsOriginalOfConvertedAudio, .convertedOriginals, Keep Original, Delete After Import, Ask Each Time, Ogg; src: TextMouth/Views/Settings/StorageSettingsView.swift, TextMouth/Models/ConvertedOriginalWording.swift, TextMouth/Models/OriginalFileDeletionWording.swift, TextMouth/Models/ImportDecision.swift -->

The Storage tab's Import Behavior group sets what happens to the original file after an import (After Importing a Book: Keep Original, the default, Delete After Import, or Ask Each Time; see [Adding books](adding-books.md)).
It also has Keep originals of converted audio, off by default, a switch whose hint VoiceOver reads as "Keeps each audio file an import converts, such as Ogg or AC-3, inside the book's package."
Its caption under the switch changes with it.
Off, it says "Audio that TextMouth converts at import keeps only the converted file."
On, it says "TextMouth keeps the original file of audio it converts at import.
An original takes about as much disk space as its converted file, or twice as much when uncompressed.
Export offers it as the Original file.
A feed episode's original is not kept: it can be downloaded again."
The kept original is in the book's package, in a hidden folder named .convertedOriginals.
An import keeps one only while the switch is on, and turning it on later brings back none.
[A book already in the library](helper-programs.md#converting-audio-already-in-the-library) also keeps one with the switch off, when part of its sound was lost or its conversion was interrupted.
Export's Original file offers it, with the hint "The book's file as imported; for an audiobook, its audio files before TextMouth converted them."
(see [Exporting books](exporting-books.md)). config.json holds the switch as keepsOriginalOfConvertedAudio (see [Editing settings in config.json](config-json.md)).
On the iPhone, the Storage section of Settings has the same switch and caption, off at first, followed by the row "Space used by originals of converted audio on this iPhone", whose value is their size.
The switch affects future conversions only.
An original goes with its book's package, so export it first if you will delete the book or replace it with a new copy.

## Removal Behavior and Library Statistics
<!-- id: removal-behavior-statistics; keys: Confirm before removing a book, Move to Trash instead of deleting, Remove from Library Only, confirmBeforeDelete, moveToTrashInsteadOfDeleting, Library Statistics; src: TextMouth/Views/Settings/StorageSettingsView.swift, TextMouth/Models/RemovalWording.swift -->

On the Mac, the Storage tab's Removal Behavior group has two checkboxes, both on by default:

- Confirm before removing a book asks first, and offers Remove from Library Only, which keeps the files.
  If you select books and feed downloads together, the question counts them separately.
  Remove from Library Only leaves the downloads open and lets their audio conversions finish.
  When it is off, removing a book deletes its files at once, as the next checkbox says.
  The hint and the text below the checkboxes warn that [sync can also delete the book on other devices](syncing-your-library.md#saving-space-on-this-mac).
- Move to Trash instead of deleting sends a deleted book's files to the Trash.
  When it is off, they are deleted permanently and cannot be recovered.

Library Statistics, on the Mac and the iPhone, counts the library's books, its feeds, when there are any, its folders, and the books kept in packages.

### When something changes before a removal
<!-- id: change-before-removal; keys: waiting, unsaved edits, sync turned on, replaced book, B297, B313; src: TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/ViewModels/LibraryViewModel+FolderManagement.swift, TextMouth/ViewModels/LibraryViewModel+RemovalPreparation.swift, TextMouth/Views/Feeds/FeedCommandRunner.swift -->

A removal can wait: for your answer, for unsaved edits, for a conversion to stop, or for an import to end.
On both apps it removes only what its question named, and only as the question said:
- If the Trash setting or sync changed since, nothing goes, and you hear "The library changed.
  Check your selection and try again."
- A book that Replace Existing gave new files meanwhile stays, and so does an episode you moved into the library.
  The alert names each that stays.
- Delete Folder… counts its books when it first asks.
  A book that came into the folder later stays, and the folder with it.
  On the iPhone, nothing goes if Keep Removed Books For changed since.

This holds for a feed and its downloads too.

## Find Duplicate Books
<!-- id: find-duplicate-books; keys: duplicates, MD5, same ISBN, same title, same author, Scan for Duplicates, Next Groups, skipped in the cloud; src: TextMouth/Views/Settings/DuplicateFinderView.swift, TextMouth/ViewModels/DuplicateFinderModel.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/Views/Settings/StorageSettingsView.swift -->

The Storage tab's Find Duplicate Books… groups the library's books, never a feed's episodes and articles, by the criteria you check: Identical File (MD5), checked as the sheet opens, Same ISBN, Same Title, and Same Author.
Checked criteria combine, so Same Title with Same Author groups by both, and no separate Same Title & Author is offered; a book without an author is left out while Same Author is checked, so check Same Title alone to find two copies of it.
Case and the kind of apostrophe, double quotation mark, or space make no other title or author.
- Scan for Duplicates says how many duplicate groups it found, or that it found none.
- Identical File (MD5) compares the files themselves, not a checksum noted earlier, so two different books are never listed as the same file.
  When that takes more than a second, as with long audiobooks, you hear "Comparing files...", and Scan for Duplicates becomes Stop Comparing.
- An audiobook in several files counts as the same when its audio files are the same, whatever titles you gave its chapters.
- Two copies converted from the same recording as you added them, such as an Ogg file, are not identical files.
  Check Same Title to find them.
When no book has what the checked criteria compare, it says "No books could be compared by the selected criteria".
Same ISBN compares the numbers however they are written: with or without hyphens, spaces, or "ISBN" in front, and a 10-digit number matches the 13-digit one of the same book.
A number whose check digit is wrong matches only the same text, and a placeholder such as all zeros matches nothing.
Same ISBN also compares synced EPUBs you haven't opened on this device, once their files are here.
It says how many books in the cloud were skipped: download those and scan again.
That goes for Identical File (MD5) too: a book whose file isn't on this device is never listed as identical.
While it reads the files, the criteria are dimmed.
Each group's heading names the criteria and what its books share, as in "Same Title and Same Author" over "Moby-Dick by Herman Melville".
Each row speaks the book's title, author, format, folder, and the date it was added, which tells two copies apart, and the list keeps every row of the page it shows, so VoiceOver's cursor stays put in it.
The row goes on with what only that copy has, such as "2 bookmarks" or "edited text".
It ends with what its row in the Library says: whether it is in the Reading List, new or Now Reading, or in the cloud, and how far you have read it, which tells the copy you are reading from the others.
The groups are shown a page at a time: whole groups listing at most 40 books in all, or one larger group on a page of its own.
While there is more than one page, a line above the list, shown and spoken alike, says which groups are shown, as in "Showing groups 1 to 5 of 116", and Previous Groups and Next Groups, each dimmed where there is no page to turn to, turn the page and announce the new line.
Each page opens at its top.
Before the first scan, the sheet says "Check the criteria above, then Scan for Duplicates."

### Removing the copies you select
<!-- id: find-duplicate-books-removing; keys: remove duplicates, every copy selected, library changed, sync, confirm before removing; src: TextMouth/ViewModels/DuplicateFinderModel.swift, TextMouth/Views/Settings/DuplicateFinderView.swift, TextMouth/Models/RemovalWording.swift -->

The books you check, on every page, are moved to the Trash or deleted together, as Removal Behavior says, after asking when it says to.
The Mac's button for it comes with a scan's results, and is dimmed while no book is checked.
On the Mac with confirmation off, the selected books go at once, even if you checked every copy.
When TextMouth asks, the question begins with any group in which you checked every book, as in "You selected every book in the group “Atlas”, so none of them stays in your library."
While sync is on, it also says "Sync is on, so what you remove here is also deleted on your other devices."
If you confirm a warning that you selected every copy in a group, the whole group leaves your library.
If you leave a copy unchecked, TextMouth checks that you can still read or download a copy after removal.
If the only files you have or can download would go, nothing is removed and TextMouth names the group.
If a book is incomplete, this also protects the tracks, braille volumes or edited text you still have.
If every copy has already lost its files, you can still remove the rows.

Neither app removes anything when the list you chose from is no longer right:

- a sync has taken the copy that was to stay,
- a sync has brought another edition of a book in the group,
- a book's file has changed on this device since the scan,
- a new scan no longer lists a book you selected,
- or sync was turned on or off while the question was open.

You hear "The library changed.
Check your selection and try again.", and a new scan shows what is left.
On the Mac, TextMouth checks the list even when you have turned off the question.
If sync changes while TextMouth is asking, you can check which devices will lose the books before you try again.
On the Mac after a removal, the list shows the page now holding the group that headed the page you were on.

### Find Duplicate Books on the iPhone
<!-- id: find-duplicate-books-iphone; keys: iPhone duplicates, book switch, Recently Deleted, Remove books from the library; src: TextMouth/Platform/iOS/Views/Settings/PhoneDuplicateFinderView.swift, TextMouth/ViewModels/DuplicateFinderModel.swift -->

On the iPhone, Find Duplicate Books… is in the Storage section of Settings, with the same criteria and the same scan.
Its list has no pages: each group is a heading, and each book a switch that selects it.
A book's row says what the Mac's says.
The button before the groups is dimmed until you select a book.
It names what will go, as in "Remove 2 books from the library".
Each book's row also offers that action.
The iPhone asks first and puts removed books in [Recently Deleted](#recently-deleted-on-the-iphone).
Its question ends by saying what [stops or closes](removing-books.md#removing-a-book-that-is-in-use) with the books you selected.

## Redo Text Extraction
<!-- id: redo-text-extraction; keys: re-read text, reextract, Library Maintenance, text encoding, edited text; src: TextMouth/ViewModels/TextExtractionProgress.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/Views/Settings/StorageSettingsView.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Platform/iOS/Views/Settings/PhoneLibraryStorageRows.swift -->

The Storage tab's Redo Text Extraction…, in its Library Maintenance group, and in the Storage section of the iPhone's Settings, reads every text book's file again after asking first.
When that would replace text you changed with Edit Text, the question says in how many books: "The changes you made with Edit Text in 2 books are replaced by the text of the books' files."
TextMouth saves your text under [Kept Copies](kept-copies.md) first.
What it did stays under its button until the next time, also once Settings has been closed.
On the iPhone, locking it or switching apps may pause the work until you return, and if TextMouth quits, you run it again; the books already done keep their new text.
You can move books to other folders and remove books meanwhile.
On the iPhone, look for “Text extraction progress” near the top of the Library or in Storage settings.
It tells you how many books are done, including when TextMouth updates books as it opens.
See [A book's package](book-packages.md), under content.md, and [Editing a book's text](editing-book-text.md) for what it does to text you edited.
VoiceOver calls the button "Redo text extraction".
When some pages of a scanned PDF, a picture, or a comic come back with clearly fewer words than before, the book stays as it was until you choose its text.
TextMouth says how many pages, and in which books, and offers three buttons:
- Use Better Pages takes the new text, but keeps the old text of those pages.
- Use All New Text takes the new text of every page.
- Change Nothing, or Escape on the Mac, leaves the books as they were.

If you have left Storage settings by then, VoiceOver says how many books wait, and TextMouth asks when you open one of them or come back to Storage settings.
Until you answer, the new text waits in [Held Text Readings](this-macs-folders.md#held-text-readings).
Removing the book, also with Remove from Library Only, throws it away.

If any books couldn't be read again, the status line gives the count, the first three titles at most and how many more there are.
A title over 60 characters keeps its beginning and end.
Those books keep their text, and the debug log says why for each.
It waits while TextMouth reads any book's file again in another encoding, with the Text Encoding pop-up in Book Settings (see [Book Settings](book-information.md)).
It starts nothing, and the status line under its button says, and VoiceOver announces once, "TextMouth is reading “Moby-Dick” again in another encoding.
Try again when that finishes.", naming that book.
Choose it again once the re-read has ended.

## Sync
<!-- id: storage-sync-section; keys: Set Up Sync, Join Sync Folder, Sync Now, Stop Syncing, iCloud Drive; src: TextMouth/Platform/macOS/Views/SyncSettingsSection.swift, TextMouth/Views/Settings/StorageSettingsView.swift -->

The Sync group, after Library maintenance, sets up, joins, runs, and stops the sync of your library with your iPhone through iCloud Drive.
Its status line and buttons are described in [Syncing your library between your devices](syncing-your-library.md).
